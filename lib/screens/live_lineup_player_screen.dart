import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../core/app_store.dart';
import '../core/chord_transposer.dart';
import '../core/premium_controller.dart';
import '../core/settings_controller.dart';
import '../core/song_content_normalizer.dart';
import '../core/youtube_video_link_helper.dart';
import '../models/lineup.dart';
import '../models/song.dart';
import '../services/team_live_sync_service.dart';
import '../widgets/premium_gate.dart';
import '../widgets/zoomable_chord_sheet_view.dart';
import 'video_practice_screen.dart';
import 'youtube_practice_screen.dart';

enum LiveLineupViewMode {
  lyricsAndChords,
  chordsOnly,
  keyProgression,
}

class LiveLineupPlayerScreen extends StatefulWidget {
  const LiveLineupPlayerScreen({
    super.key,
    required this.lineup,
    this.teamLiveSessionCode,
    this.isTeamLiveLeader = false,
  });

  final WorshipLineup lineup;
  final String? teamLiveSessionCode;
  final bool isTeamLiveLeader;

  @override
  State<LiveLineupPlayerScreen> createState() => _LiveLineupPlayerScreenState();
}

class _LiveLineupPlayerScreenState extends State<LiveLineupPlayerScreen> {
  static const double _minFontSize = 10;
  static const double _maxFontSize = 100;

  final AudioPlayer _player = AudioPlayer();
  final TeamLiveSyncService _syncService = TeamLiveSyncService();

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<PlayerState>? _stateSub;

  final Map<int, String> _liveKeyOverrides = <int, String>{};

  int _currentIndex = 0;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  String? _activeSongUid;
  String? _loadedPath;
  String? _audioError;

  bool _playing = false;
  bool _showAudioPanel = false;
  bool _showKeyPanel = false;
  bool _showFontPanel = false;
  bool _focusLiveMode = false;

  double? _liveFontSize;

  LiveLineupViewMode _viewMode = LiveLineupViewMode.lyricsAndChords;

  bool get _isTeamLiveLeader {
    return widget.isTeamLiveLeader &&
        widget.teamLiveSessionCode != null &&
        widget.teamLiveSessionCode!.trim().isNotEmpty;
  }

  @override
  void initState() {
    super.initState();

    if (_isTeamLiveLeader) {
      _focusLiveMode = true;
    }

    _positionSub = _player.positionStream.listen((position) {
      if (!mounted) return;

      setState(() {
        _position = position;
      });
    });

    _durationSub = _player.durationStream.listen((duration) {
      if (!mounted) return;

      setState(() {
        _duration = duration ?? Duration.zero;
      });
    });

    _stateSub = _player.playerStateStream.listen((state) {
      if (!mounted) return;

      setState(() {
        _playing = state.playing;
      });
    });
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _durationSub?.cancel();
    _stateSub?.cancel();

    if (_isTeamLiveLeader) {
      unawaited(
        _syncService.endSession(widget.teamLiveSessionCode!).catchError(
              (_) {},
            ),
      );
    }

    _player.dispose();
    super.dispose();
  }

  String _viewModeToString(LiveLineupViewMode mode) {
    switch (mode) {
      case LiveLineupViewMode.chordsOnly:
        return 'chordsOnly';
      case LiveLineupViewMode.keyProgression:
        return 'keyProgression';
      case LiveLineupViewMode.lyricsAndChords:
        return 'lyricsAndChords';
    }
  }

  void _syncLeaderState({
    int? currentIndex,
    String? liveKey,
    String? viewMode,
    double? fontSize,
    bool? focusLiveMode,
  }) {
    if (!_isTeamLiveLeader) return;

    unawaited(
      _syncService
          .updateSession(
            sessionCode: widget.teamLiveSessionCode!,
            currentIndex: currentIndex,
            liveKey: liveKey,
            viewMode: viewMode,
            fontSize: fontSize,
            focusLiveMode: focusLiveMode,
          )
          .catchError((_) {}),
    );
  }

  double _clampFontSize(num value) {
    return value.clamp(_minFontSize, _maxFontSize).toDouble();
  }

  double _fontSizeFrom(SettingsController settings) {
    _liveFontSize ??= _clampFontSize(settings.fontSize);
    return _liveFontSize!;
  }

  void _setLiveFontSize(double value) {
    final nextFontSize = _clampFontSize(value);

    setState(() {
      _liveFontSize = nextFontSize;
    });

    _syncLeaderState(fontSize: nextFontSize);
  }

  void _resetLiveFontSize(SettingsController settings) {
    _setLiveFontSize(settings.fontSize);
  }

  String _liveKeyFor({
    required int index,
    required LineupEntry entry,
    required WorshipSong? song,
  }) {
    final sessionKey = _liveKeyOverrides[index];

    if (sessionKey != null && sessionKey.trim().isNotEmpty) {
      return sessionKey;
    }

    if (entry.keyOverride.trim().isNotEmpty) {
      return entry.keyOverride;
    }

    return song?.originalKey ?? 'C';
  }

  String _liveKeyForIndex({
    required int index,
    required AppStore store,
  }) {
    if (index < 0 || index >= widget.lineup.entries.length) {
      return 'C';
    }

    final entry = widget.lineup.entries[index];
    final song = store.songByUid(entry.songUid);

    return _liveKeyFor(
      index: index,
      entry: entry,
      song: song,
    );
  }

  void _setCurrentLiveKey(String key) {
    setState(() {
      _liveKeyOverrides[_currentIndex] = key;
    });

    _syncLeaderState(liveKey: key);
  }

  void _resetCurrentLiveKey() {
    final store = context.read<AppStore>();

    setState(() {
      _liveKeyOverrides.remove(_currentIndex);
    });

    _syncLeaderState(
      liveKey: _liveKeyForIndex(
        index: _currentIndex,
        store: store,
      ),
    );
  }

  void _transposeCurrentKey({
    required List<String> notes,
    required String currentKey,
    required int delta,
  }) {
    final currentIndex = _safeNoteIndex(currentKey, notes);
    final nextIndex = (currentIndex + delta + notes.length) % notes.length;

    _setCurrentLiveKey(notes[nextIndex]);
  }

  Future<void> _loadAudioForSong(WorshipSong? song) async {
    final songUid = song?.uid;
    final path = song?.audioPath;

    if (_activeSongUid == songUid && _loadedPath == path) {
      return;
    }

    _activeSongUid = songUid;
    _loadedPath = path;
    _audioError = null;
    _position = Duration.zero;
    _duration = Duration.zero;
    _playing = false;

    await _player.stop();

    if (song == null || path == null || path.isEmpty) {
      if (mounted) {
        setState(() {});
      }
      return;
    }

    try {
      final file = File(path);

      if (!await file.exists()) {
        throw StateError('Attached audio file was not found.');
      }

      await _player.setFilePath(path);
    } catch (error) {
      _audioError = error.toString();
    }

    if (mounted) {
      setState(() {});
    }
  }

  void _goToIndex(int index) {
    if (index < 0 || index >= widget.lineup.entries.length) {
      return;
    }

    final store = context.read<AppStore>();
    final nextLiveKey = _liveKeyForIndex(
      index: index,
      store: store,
    );

    setState(() {
      _currentIndex = index;
    });

    _syncLeaderState(
      currentIndex: index,
      liveKey: nextLiveKey,
    );
  }

  Future<void> _togglePlay() async {
    if (_loadedPath == null || _audioError != null) {
      return;
    }

    if (_playing) {
      await _player.pause();
      return;
    }

    if (_player.processingState == ProcessingState.completed) {
      await _player.seek(Duration.zero);
    }

    await _player.play();
  }

  Future<void> _seekBy(Duration offset) async {
    if (_duration.inMilliseconds <= 0) {
      return;
    }

    final targetMs = (_position + offset).inMilliseconds.clamp(
          0,
          _duration.inMilliseconds,
        );

    await _player.seek(
      Duration(milliseconds: targetMs.toInt()),
    );
  }

  void _setViewMode(LiveLineupViewMode mode) {
    setState(() {
      _viewMode = mode;
    });

    _syncLeaderState(
      viewMode: _viewModeToString(mode),
    );
  }

  void _setFocusLiveMode(bool value) {
    setState(() {
      _focusLiveMode = value;

      if (_focusLiveMode) {
        _showAudioPanel = false;
        _showKeyPanel = false;
        _showFontPanel = false;
      }
    });

    _syncLeaderState(focusLiveMode: value);
  }

  void _openVideoPractice({
    required BuildContext context,
    required WorshipSong song,
    required String liveKey,
    required String displayedContent,
    required String chordsOnlyContent,
    required SettingsController settings,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VideoPracticeScreen(
          songTitle: song.title,
          artist: song.artist,
          keyName: liveKey,
          displayedContent: displayedContent,
          chordsOnlyContent: chordsOnlyContent,
          fontSize: _fontSizeFrom(settings),
          chordColor: settings.chordColor,
        ),
      ),
    );
  }

  Future<void> _openYoutubePractice({
    required BuildContext context,
    required WorshipSong song,
    required String liveKey,
    required String displayedContent,
    required String chordsOnlyContent,
    required SettingsController settings,
    required String? savedYoutubeUrl,
  }) async {
    var youtubeUrl = savedYoutubeUrl;

    if (youtubeUrl == null || youtubeUrl.trim().isEmpty) {
      final result = await showDialog<_YoutubeUrlResult>(
        context: context,
        builder: (_) {
          return _YoutubeUrlDialog(
            songTitle: song.title,
            artist: song.artist,
          );
        },
      );

      if (result == null || result.url.trim().isEmpty || !context.mounted) {
        return;
      }

      youtubeUrl = result.url.trim();

      if (result.saveToSong) {
        final cleanLyricsContent = SongContentNormalizer.normalize(
          YoutubeVideoLinkHelper.removeMetadataLines(song.content),
          songTitle: song.title,
          artist: song.artist,
        );

        final updatedContent = YoutubeVideoLinkHelper.upsert(
          content: cleanLyricsContent,
          youtubeUrl: youtubeUrl,
        );

        final updatedSong = song.copyWith(
          content: updatedContent,
          tags: YoutubeVideoLinkHelper.upsertSongTags(
            tags: song.tags,
            youtubeUrl: youtubeUrl,
          ),
          updatedAt: DateTime.now(),
        );

        try {
          await context.read<AppStore>().saveSong(updatedSong);

          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('YouTube Video Link saved to this song.'),
              ),
            );
          }
        } catch (error) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Could not save YouTube Video Link: $error'),
              ),
            );
          }
        }
      }
    }

    if (!context.mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => YoutubePracticeScreen(
          songTitle: song.title,
          artist: song.artist,
          keyName: liveKey,
          youtubeUrl: youtubeUrl!,
          displayedContent: displayedContent,
          chordsOnlyContent: chordsOnlyContent,
          fontSize: _fontSizeFrom(settings),
          chordColor: settings.chordColor,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final settings = context.watch<SettingsController>();

    if (widget.lineup.entries.isEmpty) {
      return Scaffold(
        appBar: AppBar(
          title: Text(widget.lineup.name),
        ),
        body: const Center(
          child: Text('This lineup has no songs.'),
        ),
      );
    }

    final entry = widget.lineup.entries[_currentIndex];
    final song = store.songByUid(entry.songUid);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadAudioForSong(song);
    });

    final songTitle = song?.title ?? 'Missing song';

    final liveKey = _liveKeyFor(
      index: _currentIndex,
      entry: entry,
      song: song,
    );

    final leader = entry.leader.trim();

    final notes = settings.preferFlats
        ? ChordTransposer.flatNotes
        : ChordTransposer.sharpNotes;

    final normalizedContent = SongContentNormalizer.normalize(
      song?.content ?? '',
    );

    final savedYoutubeUrl = song == null
        ? null
        : (YoutubeVideoLinkHelper.extractFromSong(song) ??
            YoutubeVideoLinkHelper.extract(normalizedContent));
    final lyricsOnlyContent = YoutubeVideoLinkHelper.removeMetadataLines(normalizedContent);

    final displayedContent = song == null
        ? ''
        : ChordTransposer.transposeText(
            lyricsOnlyContent,
            fromKey: song.originalKey,
            toKey: liveKey,
            preferFlats: settings.preferFlats,
          );

    final chordsOnlyContent = _extractChordsOnly(displayedContent);

    final keyChords = _buildMajorKeyChords(
      key: liveKey,
      notes: notes,
    );

    final progressionContent = _extractProgressionBySection(displayedContent);
    final currentFontSize = _fontSizeFrom(settings);
    final hasAudio = (song?.audioPath ?? '').isNotEmpty;
    final originalKey = song?.originalKey ?? 'C';
    final lineupKey =
        entry.keyOverride.isEmpty ? originalKey : entry.keyOverride;

    return Scaffold(
      appBar: _focusLiveMode
          ? null
          : AppBar(
              titleSpacing: 0,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.lineup.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    _isTeamLiveLeader
                        ? 'Team Live Code: ${widget.teamLiveSessionCode} • Song ${_currentIndex + 1}/${widget.lineup.entries.length}'
                        : 'Song ${_currentIndex + 1}/${widget.lineup.entries.length}',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
              actions: [
                IconButton(
                  tooltip:
                      _showAudioPanel ? 'Hide MP3 / Audio' : 'Show MP3 / Audio',
                  color: _showAudioPanel
                      ? Theme.of(context).colorScheme.primary
                      : null,
                  onPressed: () {
                    setState(() {
                      _showAudioPanel = !_showAudioPanel;
                    });
                  },
                  icon: Icon(
                    hasAudio ? Icons.audio_file : Icons.audio_file_outlined,
                  ),
                ),
                IconButton(
                  tooltip:
                      _showKeyPanel ? 'Hide key changer' : 'Show key changer',
                  color: _showKeyPanel
                      ? Theme.of(context).colorScheme.primary
                      : null,
                  onPressed: () {
                    setState(() {
                      _showKeyPanel = !_showKeyPanel;
                    });
                  },
                  icon: const Icon(Icons.music_note),
                ),
                IconButton(
                  tooltip: savedYoutubeUrl == null
                      ? 'Add YouTube video link'
                      : 'Open YouTube video',
                  onPressed: song == null
                      ? null
                      : () async {
                          final allowed = await PremiumGate.requirePremium(
                            context,
                            feature: PremiumFeature.youtubePractice,
                          );

                          if (!allowed || !context.mounted) return;

                          _openYoutubePractice(
                            context: context,
                            song: song,
                            liveKey: liveKey,
                            displayedContent: displayedContent,
                            chordsOnlyContent: chordsOnlyContent,
                            settings: settings,
                            savedYoutubeUrl: savedYoutubeUrl,
                          );
                        },
                  icon: Icon(
                    savedYoutubeUrl == null
                        ? Icons.smart_display_outlined
                        : Icons.smart_display,
                  ),
                ),
                IconButton(
                  tooltip: 'Practice recording',
                  onPressed: song == null
                      ? null
                      : () async {
                          final allowed = await PremiumGate.requirePremium(
                            context,
                            feature: PremiumFeature.videoPractice,
                          );

                          if (!allowed || !context.mounted) return;

                          _openVideoPractice(
                            context: context,
                            song: song,
                            liveKey: liveKey,
                            displayedContent: displayedContent,
                            chordsOnlyContent: chordsOnlyContent,
                            settings: settings,
                          );
                        },
                  icon: const Icon(Icons.videocam_outlined),
                ),
                IconButton(
                  tooltip: _showFontPanel
                      ? 'Hide font size tools'
                      : 'Show font size tools',
                  color: _showFontPanel
                      ? Theme.of(context).colorScheme.primary
                      : null,
                  onPressed: () {
                    setState(() {
                      _showFontPanel = !_showFontPanel;
                    });
                  },
                  icon: const Icon(Icons.format_size),
                ),
                IconButton(
                  tooltip: 'Live focus',
                  onPressed: () {
                    _setFocusLiveMode(true);
                  },
                  icon: const Icon(Icons.fullscreen),
                ),
              ],
            ),
      body: _focusLiveMode
          ? _buildFocusLiveBody(
              context: context,
              songTitle: songTitle,
              displayedContent: displayedContent,
              chordsOnlyContent: chordsOnlyContent,
              settings: settings,
              liveKey: liveKey,
              keyChords: keyChords,
              progressionContent: progressionContent,
              fontSize: currentFontSize,
            )
          : Column(
              children: [
                if (_isTeamLiveLeader) _buildTeamLiveBanner(context),
                _buildSongHeader(
                  context: context,
                  song: song,
                  liveKey: liveKey,
                  leader: leader,
                  hasAudio: hasAudio,
                  hasYoutube: savedYoutubeUrl != null,
                ),
                if (_showAudioPanel) _buildAudioPanel(context),
                if (_showKeyPanel)
                  _buildKeyPanel(
                    context: context,
                    notes: notes,
                    liveKey: liveKey,
                    originalKey: originalKey,
                    lineupKey: lineupKey,
                  ),
                if (_showFontPanel)
                  _buildFontPanel(
                    context: context,
                    settings: settings,
                    fontSize: currentFontSize,
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                  child: _buildViewSelector(),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 100),
                    child: _buildSelectedView(
                      context: context,
                      displayedContent: displayedContent,
                      chordsOnlyContent: chordsOnlyContent,
                      settings: settings,
                      liveKey: liveKey,
                      keyChords: keyChords,
                      progressionContent: progressionContent,
                      fontSize: currentFontSize,
                    ),
                  ),
                ),
                _buildBottomControls(
                  context,
                  songTitle: songTitle,
                ),
              ],
            ),
    );
  }

  Widget _buildTeamLiveBanner(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          children: [
            const Icon(Icons.groups_2),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Team Live Code: ${widget.teamLiveSessionCode}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            TextButton.icon(
              onPressed: () async {
                await _syncService.endSession(widget.teamLiveSessionCode!);

                if (!context.mounted) return;

                Navigator.of(context).pop();
              },
              icon: const Icon(Icons.stop_circle_outlined),
              label: const Text('End'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFocusLiveBody({
    required BuildContext context,
    required String songTitle,
    required String displayedContent,
    required String chordsOnlyContent,
    required SettingsController settings,
    required String liveKey,
    required List<String> keyChords,
    required String progressionContent,
    required double fontSize,
  }) {
    return Column(
      children: [
        SafeArea(
          bottom: false,
          child: Material(
            color: Theme.of(context).colorScheme.surface,
            elevation: 2,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
              child: Row(
                children: [
                  IconButton.filledTonal(
                    tooltip: 'Exit live focus',
                    onPressed: () {
                      _setFocusLiveMode(false);
                    },
                    icon: const Icon(Icons.fullscreen_exit),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(
                          child: _buildSmallModeButton(
                            value: LiveLineupViewMode.lyricsAndChords,
                            icon: Icons.library_music,
                            label: 'Lyrics\n+ Chords',
                          ),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: _buildSmallModeButton(
                            value: LiveLineupViewMode.chordsOnly,
                            icon: Icons.grid_view,
                            label: 'Chords\nOnly',
                          ),
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: _buildSmallModeButton(
                            value: LiveLineupViewMode.keyProgression,
                            icon: Icons.account_tree_outlined,
                            label: 'Key\n+ Prog.',
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_isTeamLiveLeader)
          Material(
            color: Theme.of(context).colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 5, 12, 5),
              child: Row(
                children: [
                  const Icon(Icons.groups_2, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Team Live Code: ${widget.teamLiveSessionCode}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 110),
            child: _buildSelectedView(
              context: context,
              displayedContent: displayedContent,
              chordsOnlyContent: chordsOnlyContent,
              settings: settings,
              liveKey: liveKey,
              keyChords: keyChords,
              progressionContent: progressionContent,
              fontSize: fontSize,
            ),
          ),
        ),
        _buildMiniBottomControls(
          context,
          songTitle: songTitle,
        ),
      ],
    );
  }

  Widget _buildSongHeader({
    required BuildContext context,
    required WorshipSong? song,
    required String liveKey,
    required String leader,
    required bool hasAudio,
    required bool hasYoutube,
  }) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        child: Row(
          children: [
            CircleAvatar(
              child: Text('${_currentIndex + 1}'),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    song?.title ?? 'Missing song',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                  Text(
                    [
                      if ((song?.artist ?? '').isNotEmpty) song!.artist,
                      'Live key: $liveKey',
                      if (leader.isNotEmpty) 'Leader: $leader',
                    ].join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ],
              ),
            ),
            if (hasAudio)
              const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Icon(Icons.audio_file, size: 18),
              ),
            if (hasYoutube)
              const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Icon(Icons.smart_display, size: 18),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildAudioPanel(BuildContext context) {
    final hasAudio = _loadedPath != null && _loadedPath!.isNotEmpty;

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
        child: Column(
          children: [
            Row(
              children: [
                const Icon(Icons.audio_file),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Practice MP3 / Audio',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: 'Close audio',
                  onPressed: () {
                    setState(() {
                      _showAudioPanel = false;
                    });
                  },
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            if (_audioError != null)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  _audioError!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              )
            else if (!hasAudio)
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 4, 12, 8),
                child: Text(
                  'No attached MP3/audio for this song. Attach MP3/audio in Edit Song first.',
                  textAlign: TextAlign.center,
                ),
              )
            else ...[
              LinearProgressIndicator(
                value: _duration.inMilliseconds <= 0
                    ? 0
                    : (_position.inMilliseconds / _duration.inMilliseconds)
                        .clamp(0.0, 1.0),
              ),
              const SizedBox(height: 8),
              Text('${_format(_position)} / ${_format(_duration)}'),
              const SizedBox(height: 8),
              Row(
                children: [
                  IconButton.filled(
                    onPressed: _togglePlay,
                    icon: Icon(
                      _playing ? Icons.pause : Icons.play_arrow,
                    ),
                  ),
                  Expanded(
                    child: Slider(
                      min: 0,
                      max: _duration.inMilliseconds <= 0
                          ? 1
                          : _duration.inMilliseconds.toDouble(),
                      value: _position.inMilliseconds
                          .clamp(
                            0,
                            _duration.inMilliseconds <= 0
                                ? 1
                                : _duration.inMilliseconds,
                          )
                          .toDouble(),
                      onChanged: (value) {
                        _player.seek(
                          Duration(milliseconds: value.round()),
                        );
                      },
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: () {
                      _seekBy(const Duration(seconds: -10));
                    },
                    icon: const Icon(Icons.replay_10),
                    label: const Text('10s'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: () {
                      _seekBy(const Duration(seconds: 10));
                    },
                    icon: const Icon(Icons.forward_10),
                    label: const Text('10s'),
                  ),
                  PopupMenuButton<double>(
                    tooltip: 'Playback speed',
                    onSelected: (speed) {
                      _player.setSpeed(speed);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 0.75,
                        child: Text('0.75× speed'),
                      ),
                      PopupMenuItem(
                        value: 1.0,
                        child: Text('1.0× speed'),
                      ),
                      PopupMenuItem(
                        value: 1.25,
                        child: Text('1.25× speed'),
                      ),
                      PopupMenuItem(
                        value: 1.5,
                        child: Text('1.5× speed'),
                      ),
                    ],
                    child: const Chip(
                      avatar: Icon(Icons.speed, size: 18),
                      label: Text('Speed'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildKeyPanel({
    required BuildContext context,
    required List<String> notes,
    required String liveKey,
    required String originalKey,
    required String lineupKey,
  }) {
    final selectedKey = notes.contains(liveKey) ? liveKey : notes.first;

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          children: [
            Row(
              children: [
                const Icon(Icons.music_note),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Live key: $liveKey',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  tooltip: 'Close key changer',
                  onPressed: () {
                    setState(() {
                      _showKeyPanel = false;
                    });
                  },
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Row(
              children: [
                IconButton.filledTonal(
                  tooltip: 'Transpose down',
                  onPressed: () {
                    _transposeCurrentKey(
                      notes: notes,
                      currentKey: liveKey,
                      delta: -1,
                    );
                  },
                  icon: const Icon(Icons.remove),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: selectedKey,
                    decoration: const InputDecoration(
                      labelText: 'Change live key',
                      prefixIcon: Icon(Icons.tune),
                    ),
                    items: notes
                        .map(
                          (key) => DropdownMenuItem(
                            value: key,
                            child: Text(key),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value == null) return;
                      _setCurrentLiveKey(value);
                    },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Transpose up',
                  onPressed: () {
                    _transposeCurrentKey(
                      notes: notes,
                      currentKey: liveKey,
                      delta: 1,
                    );
                  },
                  icon: const Icon(Icons.add),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.restore, size: 18),
                  label: Text('Lineup key $lineupKey'),
                  onPressed: _resetCurrentLiveKey,
                ),
                ActionChip(
                  avatar: const Icon(Icons.music_note, size: 18),
                  label: Text('Original $originalKey'),
                  onPressed: () {
                    _setCurrentLiveKey(originalKey);
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFontPanel({
    required BuildContext context,
    required SettingsController settings,
    required double fontSize,
  }) {
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          children: [
            Row(
              children: [
                const Icon(Icons.format_size),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Font size: ${fontSize.round()}px',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                TextButton(
                  onPressed: () {
                    _resetLiveFontSize(settings);
                  },
                  child: const Text('Reset'),
                ),
                IconButton(
                  tooltip: 'Close font tools',
                  onPressed: () {
                    setState(() {
                      _showFontPanel = false;
                    });
                  },
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Row(
              children: [
                IconButton.filledTonal(
                  tooltip: 'Smaller -10',
                  onPressed: () {
                    _setLiveFontSize(fontSize - 10);
                  },
                  icon: const Icon(Icons.keyboard_double_arrow_left),
                ),
                IconButton.filledTonal(
                  tooltip: 'Smaller -1',
                  onPressed: () {
                    _setLiveFontSize(fontSize - 1);
                  },
                  icon: const Icon(Icons.text_decrease),
                ),
                Expanded(
                  child: Slider(
                    min: _minFontSize,
                    max: _maxFontSize,
                    divisions: 90,
                    value: _clampFontSize(fontSize),
                    label: '${fontSize.round()}px',
                    onChanged: _setLiveFontSize,
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: 'Bigger +1',
                  onPressed: () {
                    _setLiveFontSize(fontSize + 1);
                  },
                  icon: const Icon(Icons.text_increase),
                ),
                IconButton.filledTonal(
                  tooltip: 'Bigger +10',
                  onPressed: () {
                    _setLiveFontSize(fontSize + 10);
                  },
                  icon: const Icon(Icons.keyboard_double_arrow_right),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildViewSelector() {
    return Row(
      children: [
        Expanded(
          child: _buildSmallModeButton(
            value: LiveLineupViewMode.lyricsAndChords,
            icon: Icons.library_music,
            label: 'Lyrics\n+ Chords',
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _buildSmallModeButton(
            value: LiveLineupViewMode.chordsOnly,
            icon: Icons.grid_view,
            label: 'Chords\nOnly',
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _buildSmallModeButton(
            value: LiveLineupViewMode.keyProgression,
            icon: Icons.account_tree_outlined,
            label: 'Key\n+ Prog.',
          ),
        ),
      ],
    );
  }

  Widget _buildSmallModeButton({
    required LiveLineupViewMode value,
    required IconData icon,
    required String label,
  }) {
    final selected = _viewMode == value;

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () {
        _setViewMode(value);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(
          horizontal: 4,
          vertical: 7,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: selected
              ? Theme.of(context).colorScheme.primaryContainer
              : Theme.of(context).colorScheme.surfaceContainerHighest,
          border: Border.all(
            color: selected
                ? Theme.of(context).colorScheme.primary
                : Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 2),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                height: 1.0,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected
                    ? Theme.of(context).colorScheme.onPrimaryContainer
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectedView({
    required BuildContext context,
    required String displayedContent,
    required String chordsOnlyContent,
    required SettingsController settings,
    required String liveKey,
    required List<String> keyChords,
    required String progressionContent,
    required double fontSize,
  }) {
    switch (_viewMode) {
      case LiveLineupViewMode.lyricsAndChords:
        if (displayedContent.trim().isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(
              child: Text('No lyrics or chords found.'),
            ),
          );
        }

        return ZoomableChordSheetView(
          content: displayedContent,
          fontSize: fontSize,
          minFontSize: _minFontSize,
          maxFontSize: _maxFontSize,
          showControls: false,
          onFontSizeChanged: _setLiveFontSize,
          chordColor: settings.chordColor,
        );

      case LiveLineupViewMode.chordsOnly:
        if (chordsOnlyContent.trim().isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(
              child: Text('No recognizable chords were found.'),
            ),
          );
        }

        return ZoomableChordSheetView(
          content: chordsOnlyContent,
          fontSize: fontSize,
          minFontSize: _minFontSize,
          maxFontSize: _maxFontSize,
          showControls: false,
          onFontSizeChanged: _setLiveFontSize,
          chordColor: settings.chordColor,
        );

      case LiveLineupViewMode.keyProgression:
        return _buildProgressionPanel(
          context: context,
          liveKey: liveKey,
          keyChords: keyChords,
          progressionContent: progressionContent,
        );
    }
  }

  Widget _buildProgressionPanel({
    required BuildContext context,
    required String liveKey,
    required List<String> keyChords,
    required String progressionContent,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Chords in Key of $liveKey',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: keyChords
                  .map(
                    (chord) => Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        chord,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const Divider(height: 26),
            Text(
              'Song Chord Progression',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 10),
            if (progressionContent.trim().isEmpty)
              const Text('No chord progression found in this song.')
            else
              SelectableText(
                progressionContent,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      height: 1.45,
                      fontWeight: FontWeight.w500,
                    ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomControls(
    BuildContext context, {
    required String songTitle,
  }) {
    final canGoPrevious = _currentIndex > 0;
    final canGoNext = _currentIndex < widget.lineup.entries.length - 1;

    return SafeArea(
      top: false,
      child: Material(
        elevation: 8,
        color: Theme.of(context).colorScheme.surface,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
          child: Row(
            children: [
              IconButton.filledTonal(
                tooltip: 'Previous song',
                onPressed: canGoPrevious
                    ? () {
                        _goToIndex(_currentIndex - 1);
                      }
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Expanded(
                child: Text(
                  '$songTitle ${_currentIndex + 1}/${widget.lineup.entries.length}',
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
              ),
              IconButton.filled(
                tooltip: 'Next song',
                onPressed: canGoNext
                    ? () {
                        _goToIndex(_currentIndex + 1);
                      }
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMiniBottomControls(
    BuildContext context, {
    required String songTitle,
  }) {
    return _buildBottomControls(
      context,
      songTitle: songTitle,
    );
  }

  String? _extractYoutubeUrl(String content) {
    final pattern = RegExp(
      r'^\s*@youtube\s*:\s*(\S+)\s*$',
      caseSensitive: false,
      multiLine: true,
    );

    final match = pattern.firstMatch(content);

    return match?.group(1)?.trim();
  }

  String _removeYoutubeUrlLine(String content) {
    final pattern = RegExp(
      r'^\s*@youtube\s*:\s*\S+\s*\n?',
      caseSensitive: false,
      multiLine: true,
    );

    return content.replaceAll(pattern, '').trimLeft();
  }

  String _upsertYoutubeUrl({
    required String content,
    required String youtubeUrl,
  }) {
    final cleanedUrl = youtubeUrl.trim();

    final pattern = RegExp(
      r'^\s*@youtube\s*:\s*\S+\s*$',
      caseSensitive: false,
      multiLine: true,
    );

    final normalizedContent = content.trim();

    if (pattern.hasMatch(normalizedContent)) {
      return normalizedContent.replaceFirst(
        pattern,
        '@youtube: $cleanedUrl',
      );
    }

    return '@youtube: $cleanedUrl\n\n$normalizedContent';
  }

  String _extractChordsOnly(String content) {
    final sectionPattern = RegExp(r'^\s*\[([^\]]+)\]\s*$');
    final chordPattern = RegExp(r'\{([^{}]+)\}');

    final result = <String>[];
    final sectionChordLines = <String>[];

    var currentSection = 'Chords';

    void saveCurrentSection() {
      if (sectionChordLines.isEmpty) return;

      if (result.isNotEmpty) {
        result.add('');
      }

      result.add('[$currentSection]');
      result.addAll(sectionChordLines);
      sectionChordLines.clear();
    }

    for (final rawLine in content.split('\n')) {
      final line = rawLine.trimRight();
      final trimmed = line.trim();

      final sectionMatch = sectionPattern.firstMatch(trimmed);

      if (sectionMatch != null) {
        saveCurrentSection();
        currentSection = sectionMatch.group(1)?.trim() ?? 'Section';
        continue;
      }

      final chordMatches = chordPattern.allMatches(line).toList();

      if (chordMatches.isEmpty) continue;

      final chordLine = chordMatches
          .map((match) {
            final chord = match.group(1)?.trim() ?? '';
            return '{$chord}';
          })
          .where((chord) => chord != '{}')
          .join('  ');

      if (chordLine.isNotEmpty) {
        sectionChordLines.add(chordLine);
      }
    }

    saveCurrentSection();

    return result.join('\n').trim();
  }

  List<String> _buildMajorKeyChords({
    required String key,
    required List<String> notes,
  }) {
    final rootIndex = _safeNoteIndex(key, notes);

    const intervals = <int>[0, 2, 4, 5, 7, 9, 11, 12];
    const qualities = <String>['', 'm', 'm', '', '', 'm', 'dim', ''];

    return List<String>.generate(intervals.length, (index) {
      final note = notes[(rootIndex + intervals[index]) % notes.length];
      return '$note${qualities[index]}';
    });
  }

  String _extractProgressionBySection(String content) {
    final sectionPattern = RegExp(r'^\s*\[([^\]]+)\]\s*$');
    final chordPattern = RegExp(r'\{([^{}]+)\}');

    final result = <String>[];
    final sectionLines = <String>[];

    var currentSection = 'Progression';

    void saveSection() {
      if (sectionLines.isEmpty) {
        return;
      }

      if (result.isNotEmpty) {
        result.add('');
      }

      result.add(currentSection.toUpperCase());
      result.addAll(sectionLines);
      sectionLines.clear();
    }

    for (final rawLine in content.split('\n')) {
      final line = rawLine.trimRight();
      final trimmed = line.trim();

      final sectionMatch = sectionPattern.firstMatch(trimmed);

      if (sectionMatch != null) {
        saveSection();
        currentSection = sectionMatch.group(1)?.trim() ?? 'Section';
        continue;
      }

      final chords = chordPattern
          .allMatches(line)
          .map((match) => match.group(1)?.trim() ?? '')
          .where((chord) => chord.isNotEmpty)
          .toList();

      if (chords.isEmpty) {
        continue;
      }

      final cleanedChords = <String>[];

      for (final chord in chords) {
        if (cleanedChords.isEmpty || cleanedChords.last != chord) {
          cleanedChords.add(chord);
        }
      }

      final chordLine = cleanedChords.join('  ');

      if (chordLine.isNotEmpty && !sectionLines.contains(chordLine)) {
        sectionLines.add(chordLine);
      }
    }

    saveSection();

    return result.join('\n').trim();
  }

  int _safeNoteIndex(String key, List<String> notes) {
    final directIndex = notes.indexOf(key);

    if (directIndex >= 0) {
      return directIndex;
    }

    final transposerIndex = ChordTransposer.noteIndex(key);

    if (transposerIndex >= 0 && transposerIndex < notes.length) {
      return transposerIndex;
    }

    return 0;
  }

  String _format(Duration duration) {
    final totalHours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');

    if (totalHours > 0) {
      return '${totalHours.toString().padLeft(2, '0')}:$minutes:$seconds';
    }

    return '$minutes:$seconds';
  }
}

class _YoutubeUrlResult {
  const _YoutubeUrlResult({
    required this.url,
    required this.saveToSong,
  });

  final String url;
  final bool saveToSong;
}

class _YoutubeUrlDialog extends StatefulWidget {
  const _YoutubeUrlDialog({
    required this.songTitle,
    required this.artist,
  });

  final String songTitle;
  final String artist;

  @override
  State<_YoutubeUrlDialog> createState() => _YoutubeUrlDialogState();
}

class _YoutubeUrlDialogState extends State<_YoutubeUrlDialog> {
  final TextEditingController _controller = TextEditingController();

  bool _saveToSong = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _open() {
    final value = _controller.text.trim();

    if (value.isEmpty) {
      return;
    }

    if (!YoutubeVideoLinkHelper.isValidYoutubeUrl(value)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please paste a valid YouTube video URL.'),
        ),
      );
      return;
    }

    Navigator.pop(
      context,
      _YoutubeUrlResult(
        url: value,
        saveToSong: _saveToSong,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final searchText = [
      widget.songTitle,
      if (widget.artist.trim().isNotEmpty) widget.artist,
      'worship lyrics chords',
    ].join(' ');

    return AlertDialog(
      title: const Text('YouTube Video Link'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _open(),
              decoration: const InputDecoration(
                labelText: 'YouTube Video URL',
                hintText: 'https://www.youtube.com/watch?v=...',
                prefixIcon: Icon(Icons.smart_display_outlined),
              ),
            ),
            const SizedBox(height: 10),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _saveToSong,
              onChanged: (value) {
                setState(() {
                  _saveToSong = value ?? true;
                });
              },
              title: const Text('Save video link to this song'),
              subtitle: const Text(
                'Next time, the YouTube button will open this saved video directly.',
              ),
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Search suggestion: $searchText',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.pop(context);
          },
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _open,
          icon: const Icon(Icons.save),
          label: const Text('Save & Open'),
        ),
      ],
    );
  }
}
