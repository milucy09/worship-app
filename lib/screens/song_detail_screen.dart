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
import '../core/song_key_memory.dart';
import '../models/song.dart';
import '../widgets/premium_gate.dart';
import '../widgets/zoomable_chord_sheet_view.dart';
import 'qr_share_screen.dart';
import 'song_editor_screen.dart';
import 'video_practice_screen.dart';
import 'youtube_practice_screen.dart';

enum SongViewMode {
  lyricsAndChords,
  chordsOnly,
  keyProgression,
}

enum LiveContentMode {
  lyricsAndChords,
  chordsOnly,
  keyProgression,
}

class SongDetailScreen extends StatefulWidget {
  const SongDetailScreen({
    super.key,
    required this.songUid,
    this.initialKey,
    this.isLiveMode = false,
  });

  final String songUid;
  final String? initialKey;
  final bool isLiveMode;

  @override
  State<SongDetailScreen> createState() => _SongDetailScreenState();
}

class _SongDetailScreenState extends State<SongDetailScreen> {
  final AudioPlayer _player = AudioPlayer();
  final SongKeyMemory _songKeyMemory = SongKeyMemory();

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<PlayerState>? _stateSub;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  String? _activeSongUid;
  String? _loadedPath;
  String? _audioError;
  String? _targetKey;

  bool _loadingSavedKey = false;
  bool _playing = false;
  bool _loopTrack = false;
  bool _abLoopEnabled = false;

  Duration? _loopA;
  Duration? _loopB;

  SongViewMode _viewMode = SongViewMode.lyricsAndChords;
  LiveContentMode _liveContentMode = LiveContentMode.lyricsAndChords;

  @override
  void initState() {
    super.initState();

    _positionSub = _player.positionStream.listen((position) {
      if (_abLoopEnabled &&
          _loopA != null &&
          _loopB != null &&
          position >= _loopB!) {
        _player.seek(_loopA!);
      }

      if (mounted) {
        setState(() {
          _position = position;
        });
      }
    });

    _durationSub = _player.durationStream.listen((duration) {
      if (mounted) {
        setState(() {
          _duration = duration ?? Duration.zero;
        });
      }
    });

    _stateSub = _player.playerStateStream.listen((state) {
      if (mounted) {
        setState(() {
          _playing = state.playing;
        });
      }
    });
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _durationSub?.cancel();
    _stateSub?.cancel();
    _player.dispose();
    super.dispose();
  }

  void _prepareTargetKey({
    required String songUid,
    required String fallbackKey,
  }) {
    if (_activeSongUid == songUid) {
      return;
    }

    _activeSongUid = songUid;
    _targetKey = fallbackKey;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadSavedTransposeKey(
        songUid: songUid,
        fallbackKey: fallbackKey,
      );
    });
  }

  Future<void> _loadSavedTransposeKey({
    required String songUid,
    required String fallbackKey,
  }) async {
    if (_loadingSavedKey) {
      return;
    }

    _loadingSavedKey = true;

    try {
      final savedKey = await _songKeyMemory.loadKey(songUid);

      if (!mounted || _activeSongUid != songUid) {
        return;
      }

      setState(() {
        _targetKey = savedKey ?? fallbackKey;
      });
    } finally {
      _loadingSavedKey = false;
    }
  }

  Future<void> _changeTargetKey({
    required String songUid,
    required String key,
  }) async {
    setState(() {
      _targetKey = key;
    });

    await _songKeyMemory.saveKey(
      songUid: songUid,
      key: key,
    );
  }

  Future<void> _ensureAudio(String? path) async {
    if (_loadedPath == path) {
      return;
    }

    _loadedPath = path;
    _audioError = null;
    _position = Duration.zero;
    _duration = Duration.zero;
    _loopA = null;
    _loopB = null;
    _loopTrack = false;
    _abLoopEnabled = false;

    await _player.stop();
    await _player.setLoopMode(LoopMode.off);

    if (path == null || path.isEmpty) {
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

  void _openVideoPractice({
    required BuildContext context,
    required WorshipSong song,
    required String targetKey,
    required String displayedContent,
    required String chordsOnlyContent,
    required SettingsController settings,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VideoPracticeScreen(
          songTitle: song.title,
          artist: song.artist,
          keyName: targetKey,
          displayedContent: displayedContent,
          chordsOnlyContent: chordsOnlyContent,
          fontSize: settings.fontSize,
          chordColor: settings.chordColor,
        ),
      ),
    );
  }

  Future<void> _openYoutubePractice({
    required BuildContext context,
    required WorshipSong song,
    required String targetKey,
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
        final updatedContent = _upsertYoutubeUrl(
          content: song.content,
          youtubeUrl: youtubeUrl,
        );

        final updatedSong = song.copyWith(
          content: SongContentNormalizer.normalize(updatedContent),
          updatedAt: DateTime.now(),
        );

        await context.read<AppStore>().saveSong(updatedSong);

        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('YouTube URL saved to this song.'),
            ),
          );
        }
      }
    }

    if (!context.mounted) return;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => YoutubePracticeScreen(
          songTitle: song.title,
          artist: song.artist,
          keyName: targetKey,
          youtubeUrl: youtubeUrl!,
          displayedContent: displayedContent,
          chordsOnlyContent: chordsOnlyContent,
          fontSize: settings.fontSize,
          chordColor: settings.chordColor,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final settings = context.watch<SettingsController>();

    final song = store.songByUid(widget.songUid);

    if (song == null) {
      return const Scaffold(
        body: Center(
          child: Text('Song not found.'),
        ),
      );
    }

    _prepareTargetKey(
      songUid: song.uid,
      fallbackKey: widget.initialKey ?? song.originalKey,
    );

    if (!widget.isLiveMode && _loadedPath != song.audioPath) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _ensureAudio(song.audioPath),
      );
    }

    final targetKey = _targetKey ?? widget.initialKey ?? song.originalKey;

    final normalizedContent = SongContentNormalizer.normalize(song.content);
    final savedYoutubeUrl = _extractYoutubeUrl(normalizedContent);
    final lyricsOnlyContent = _removeYoutubeUrlLine(normalizedContent);

    final displayedContent = ChordTransposer.transposeText(
      lyricsOnlyContent,
      fromKey: song.originalKey,
      toKey: targetKey,
      preferFlats: settings.preferFlats,
    );

    final chordsOnlyContent = _extractChordsOnly(displayedContent);

    final notes = settings.preferFlats
        ? ChordTransposer.flatNotes
        : ChordTransposer.sharpNotes;

    if (widget.isLiveMode) {
      return _buildLiveMode(
        context: context,
        song: song,
        songUid: song.uid,
        title: song.title,
        originalKey: song.originalKey,
        targetKey: targetKey,
        notes: notes,
        displayedContent: displayedContent,
        chordsOnlyContent: chordsOnlyContent,
        settings: settings,
        savedYoutubeUrl: savedYoutubeUrl,
      );
    }

    return _buildNormalMode(
      context: context,
      song: song,
      targetKey: targetKey,
      notes: notes,
      displayedContent: displayedContent,
      chordsOnlyContent: chordsOnlyContent,
      settings: settings,
      savedYoutubeUrl: savedYoutubeUrl,
    );
  }

  Widget _buildLiveMode({
    required BuildContext context,
    required WorshipSong song,
    required String songUid,
    required String title,
    required String originalKey,
    required String targetKey,
    required List<String> notes,
    required String displayedContent,
    required String chordsOnlyContent,
    required SettingsController settings,
    required String? savedYoutubeUrl,
  }) {
    final currentIndex = _safeNoteIndex(targetKey, notes);

    final keyChords = _buildMajorKeyChords(
      key: targetKey,
      notes: notes,
    );

    final progressionContent = _extractProgressionBySection(displayedContent);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              'Live key: $targetKey • Original: $originalKey',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: savedYoutubeUrl == null
                ? 'Add YouTube practice'
                : 'Open YouTube practice',
            onPressed: () async {
              final allowed = await PremiumGate.requirePremium(
                context,
                feature: PremiumFeature.youtubePractice,
              );

              if (!allowed || !context.mounted) return;

              _openYoutubePractice(
                context: context,
                song: song,
                targetKey: targetKey,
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
            tooltip: 'Practice video',
            onPressed: () async {
              final allowed = await PremiumGate.requirePremium(
                context,
                feature: PremiumFeature.videoPractice,
              );

              if (!allowed || !context.mounted) return;

              _openVideoPractice(
                context: context,
                song: song,
                targetKey: targetKey,
                displayedContent: displayedContent,
                chordsOnlyContent: chordsOnlyContent,
                settings: settings,
              );
            },
            icon: const Icon(Icons.videocam_outlined),
          ),
          IconButton(
            tooltip: 'Transpose down',
            onPressed: () {
              final index = _safeNoteIndex(targetKey, notes);
              final newIndex = (index - 1 + notes.length) % notes.length;

              _changeTargetKey(
                songUid: songUid,
                key: notes[newIndex],
              );
            },
            icon: const Icon(Icons.remove_circle_outline),
          ),
          DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: notes[currentIndex],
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

                _changeTargetKey(
                  songUid: songUid,
                  key: value,
                );
              },
            ),
          ),
          IconButton(
            tooltip: 'Transpose up',
            onPressed: () {
              final index = _safeNoteIndex(targetKey, notes);
              final newIndex = (index + 1) % notes.length;

              _changeTargetKey(
                songUid: songUid,
                key: notes[newIndex],
              );
            },
            icon: const Icon(Icons.add_circle_outline),
          ),
          PopupMenuButton<String>(
            onSelected: (value) async {
              if (value == 'original') {
                await _changeTargetKey(
                  songUid: songUid,
                  key: originalKey,
                );
              }

              if (value == 'edit') {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SongEditorScreen(song: song),
                  ),
                );
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'edit',
                child: Text('Edit song'),
              ),
              PopupMenuItem(
                value: 'original',
                child: Text('Back to original $originalKey'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            child: _buildLiveViewSelector(),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 120),
              child: _buildLiveSelectedView(
                context: context,
                displayedContent: displayedContent,
                chordsOnlyContent: chordsOnlyContent,
                settings: settings,
                targetKey: targetKey,
                keyChords: keyChords,
                progressionContent: progressionContent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLiveViewSelector() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SegmentedButton<LiveContentMode>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment<LiveContentMode>(
            value: LiveContentMode.lyricsAndChords,
            icon: Icon(Icons.library_music),
            label: Text('Lyrics + Chords'),
          ),
          ButtonSegment<LiveContentMode>(
            value: LiveContentMode.chordsOnly,
            icon: Icon(Icons.grid_view),
            label: Text('Chords Only'),
          ),
          ButtonSegment<LiveContentMode>(
            value: LiveContentMode.keyProgression,
            icon: Icon(Icons.account_tree_outlined),
            label: Text('Key + Progression'),
          ),
        ],
        selected: <LiveContentMode>{_liveContentMode},
        onSelectionChanged: (selection) {
          if (selection.isEmpty) return;

          setState(() {
            _liveContentMode = selection.first;
          });
        },
      ),
    );
  }

  Widget _buildLiveSelectedView({
    required BuildContext context,
    required String displayedContent,
    required String chordsOnlyContent,
    required SettingsController settings,
    required String targetKey,
    required List<String> keyChords,
    required String progressionContent,
  }) {
    switch (_liveContentMode) {
      case LiveContentMode.lyricsAndChords:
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
          fontSize: settings.fontSize + 1,
          chordColor: settings.chordColor,
        );

      case LiveContentMode.chordsOnly:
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
          fontSize: settings.fontSize + 1,
          chordColor: settings.chordColor,
        );

      case LiveContentMode.keyProgression:
        return _buildLiveProgressionPanel(
          context: context,
          targetKey: targetKey,
          keyChords: keyChords,
          progressionContent: progressionContent,
        );
    }
  }

  Widget _buildLiveProgressionPanel({
    required BuildContext context,
    required String targetKey,
    required List<String> keyChords,
    required String progressionContent,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Chords in Key of $targetKey',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Text(
              'Common chords in this key.',
              style: Theme.of(context).textTheme.labelSmall,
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
            if (progressionContent.trim().isNotEmpty) ...[
              const Divider(height: 26),
              Text(
                'Song Chord Progression',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              Text(
                'Actual chords used in this song.',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              const SizedBox(height: 10),
              SelectableText(
                progressionContent,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      height: 1.45,
                      fontWeight: FontWeight.w500,
                    ),
              ),
            ] else ...[
              const Divider(height: 26),
              const Text('No chord progression found in this song.'),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildNormalMode({
    required BuildContext context,
    required WorshipSong song,
    required String targetKey,
    required List<String> notes,
    required String displayedContent,
    required String chordsOnlyContent,
    required SettingsController settings,
    required String? savedYoutubeUrl,
  }) {
    final keyChords = _buildMajorKeyChords(
      key: targetKey,
      notes: notes,
    );

    final progressionContent = _extractProgressionBySection(displayedContent);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              song.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              song.artist.isEmpty
                  ? 'Key $targetKey'
                  : '${song.artist} • Key $targetKey',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: savedYoutubeUrl == null
                ? 'Add YouTube practice'
                : 'Open YouTube practice',
            onPressed: () async {
              final allowed = await PremiumGate.requirePremium(
                context,
                feature: PremiumFeature.youtubePractice,
              );

              if (!allowed || !context.mounted) return;

              _openYoutubePractice(
                context: context,
                song: song,
                targetKey: targetKey,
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
            tooltip: 'Practice video',
            onPressed: () async {
              final allowed = await PremiumGate.requirePremium(
                context,
                feature: PremiumFeature.videoPractice,
              );

              if (!allowed || !context.mounted) return;

              _openVideoPractice(
                context: context,
                song: song,
                targetKey: targetKey,
                displayedContent: displayedContent,
                chordsOnlyContent: chordsOnlyContent,
                settings: settings,
              );
            },
            icon: const Icon(Icons.videocam_outlined),
          ),
          IconButton(
            tooltip: 'Share song QR',
            onPressed: () async {
              final allowed = await PremiumGate.requirePremium(
                context,
                feature: PremiumFeature.qrShare,
              );

              if (!allowed || !context.mounted) return;

              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => QrShareScreen(song: song),
                ),
              );
            },
            icon: const Icon(Icons.qr_code_2),
          ),
          PopupMenuButton<String>(
            onSelected: (value) async {
              if (value == 'edit') {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SongEditorScreen(song: song),
                  ),
                );
              }

              if (value == 'delete') {
                final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (dialogContext) {
                    return AlertDialog(
                      title: const Text('Delete song?'),
                      content: Text(
                        'Delete “${song.title}” from this device?',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () {
                            Navigator.pop(dialogContext, false);
                          },
                          child: const Text('Cancel'),
                        ),
                        FilledButton(
                          onPressed: () {
                            Navigator.pop(dialogContext, true);
                          },
                          child: const Text('Delete'),
                        ),
                      ],
                    );
                  },
                );

                if (confirmed == true && context.mounted) {
                  await context.read<AppStore>().deleteSong(song);

                  if (context.mounted) {
                    Navigator.of(context).pop();
                  }
                }
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'edit',
                child: Text('Edit song'),
              ),
              PopupMenuItem(
                value: 'delete',
                child: Text('Delete song'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          _buildCompactKeyBar(
            context: context,
            songUid: song.uid,
            songOriginalKey: song.originalKey,
            targetKey: targetKey,
            notes: notes,
            hasAudio: song.audioPath != null,
          ),
          if (song.audioPath != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
              child: _buildAudioExpansion(context),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: _buildViewSelector(),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 28),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
                  child: _buildSelectedView(
                    displayedContent: displayedContent,
                    chordsOnlyContent: chordsOnlyContent,
                    settings: settings,
                    context: context,
                    targetKey: targetKey,
                    keyChords: keyChords,
                    progressionContent: progressionContent,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactKeyBar({
    required BuildContext context,
    required String songUid,
    required String songOriginalKey,
    required String targetKey,
    required List<String> notes,
    required bool hasAudio,
  }) {
    final currentIndex = _safeNoteIndex(targetKey, notes);

    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Row(
          children: [
            Chip(
              visualDensity: VisualDensity.compact,
              label: Text('Key: $targetKey'),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: 'Transpose down',
              onPressed: () {
                final index = _safeNoteIndex(targetKey, notes);
                final newIndex = (index - 1 + notes.length) % notes.length;

                _changeTargetKey(
                  songUid: songUid,
                  key: notes[newIndex],
                );
              },
              icon: const Icon(Icons.remove),
            ),
            const SizedBox(width: 4),
            DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: notes[currentIndex],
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

                  _changeTargetKey(
                    songUid: songUid,
                    key: value,
                  );
                },
              ),
            ),
            const SizedBox(width: 4),
            IconButton.filledTonal(
              tooltip: 'Transpose up',
              onPressed: () {
                final index = _safeNoteIndex(targetKey, notes);
                final newIndex = (index + 1) % notes.length;

                _changeTargetKey(
                  songUid: songUid,
                  key: notes[newIndex],
                );
              },
              icon: const Icon(Icons.add),
            ),
            const SizedBox(width: 8),
            if (targetKey != songOriginalKey)
              TextButton.icon(
                onPressed: () {
                  _changeTargetKey(
                    songUid: songUid,
                    key: songOriginalKey,
                  );
                },
                icon: const Icon(Icons.restore, size: 18),
                label: Text('Original $songOriginalKey'),
              ),
            if (hasAudio)
              const Padding(
                padding: EdgeInsets.only(left: 4),
                child: Icon(Icons.audio_file, size: 20),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildAudioExpansion(BuildContext context) {
    return Card(
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 14),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        leading: const Icon(Icons.audio_file),
        title: const Text('Practice track'),
        children: [
          _buildAudioPlayer(context),
        ],
      ),
    );
  }

  Widget _buildViewSelector() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SegmentedButton<SongViewMode>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment<SongViewMode>(
            value: SongViewMode.lyricsAndChords,
            icon: Icon(Icons.library_music),
            label: Text('Lyrics + Chords'),
          ),
          ButtonSegment<SongViewMode>(
            value: SongViewMode.chordsOnly,
            icon: Icon(Icons.grid_view),
            label: Text('Chords Only'),
          ),
          ButtonSegment<SongViewMode>(
            value: SongViewMode.keyProgression,
            icon: Icon(Icons.account_tree_outlined),
            label: Text('Key + Progression'),
          ),
        ],
        selected: <SongViewMode>{_viewMode},
        onSelectionChanged: (selection) {
          if (selection.isEmpty) return;

          setState(() {
            _viewMode = selection.first;
          });
        },
      ),
    );
  }

  Widget _buildSelectedView({
    required BuildContext context,
    required String displayedContent,
    required String chordsOnlyContent,
    required SettingsController settings,
    required String targetKey,
    required List<String> keyChords,
    required String progressionContent,
  }) {
    switch (_viewMode) {
      case SongViewMode.lyricsAndChords:
        return ZoomableChordSheetView(
          content: displayedContent,
          fontSize: settings.fontSize,
          chordColor: settings.chordColor,
        );

      case SongViewMode.chordsOnly:
        if (chordsOnlyContent.trim().isEmpty) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 36),
            child: Center(
              child: Text('No recognizable chords were found.'),
            ),
          );
        }

        return ZoomableChordSheetView(
          content: chordsOnlyContent,
          fontSize: settings.fontSize,
          chordColor: settings.chordColor,
        );

      case SongViewMode.keyProgression:
        return _buildLiveProgressionPanel(
          context: context,
          targetKey: targetKey,
          keyChords: keyChords,
          progressionContent: progressionContent,
        );
    }
  }

  Widget _buildAudioPlayer(BuildContext context) {
    if (_audioError != null) {
      return Card(
        color: Theme.of(context).colorScheme.errorContainer,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(_audioError!),
        ),
      );
    }

    final maxMs = _duration.inMilliseconds <= 0
        ? 1.0
        : _duration.inMilliseconds.toDouble();

    final positionMs =
        _position.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Row(
              children: [
                IconButton.filled(
                  onPressed: () async {
                    if (_playing) {
                      await _player.pause();
                      return;
                    }

                    if (_player.processingState == ProcessingState.completed) {
                      await _player.seek(Duration.zero);
                    }

                    await _player.play();
                  },
                  icon: Icon(
                    _playing ? Icons.pause : Icons.play_arrow,
                  ),
                ),
                Expanded(
                  child: Slider(
                    min: 0,
                    max: maxMs,
                    value: positionMs,
                    onChanged: (value) {
                      _player.seek(
                        Duration(milliseconds: value.round()),
                      );
                    },
                  ),
                ),
                Text('${_format(_position)} / ${_format(_duration)}'),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                PopupMenuButton<double>(
                  tooltip: 'Playback speed',
                  onSelected: (speed) {
                    _player.setSpeed(speed);
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 0.5, child: Text('0.5× speed')),
                    PopupMenuItem(value: 0.75, child: Text('0.75× speed')),
                    PopupMenuItem(value: 1.0, child: Text('1.0× speed')),
                    PopupMenuItem(value: 1.25, child: Text('1.25× speed')),
                    PopupMenuItem(value: 1.5, child: Text('1.5× speed')),
                  ],
                  child: const Chip(
                    avatar: Icon(Icons.speed, size: 18),
                    label: Text('Speed'),
                  ),
                ),
                FilterChip(
                  selected: _loopTrack,
                  onSelected: (value) async {
                    setState(() {
                      _loopTrack = value;
                    });

                    await _player.setLoopMode(
                      value ? LoopMode.one : LoopMode.off,
                    );
                  },
                  avatar: const Icon(Icons.repeat, size: 18),
                  label: const Text('Loop track'),
                ),
                ActionChip(
                  avatar: const Icon(Icons.first_page, size: 18),
                  label:
                      Text(_loopA == null ? 'Set A' : 'A ${_format(_loopA!)}'),
                  onPressed: () {
                    setState(() {
                      _loopA = _position;

                      if (_loopB != null && _loopB! <= _position) {
                        _loopB = null;
                        _abLoopEnabled = false;
                      }
                    });
                  },
                ),
                ActionChip(
                  avatar: const Icon(Icons.last_page, size: 18),
                  label:
                      Text(_loopB == null ? 'Set B' : 'B ${_format(_loopB!)}'),
                  onPressed: () {
                    if (_loopA == null || _position <= _loopA!) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Set point A first, then move forward and set point B.',
                          ),
                        ),
                      );
                      return;
                    }

                    setState(() {
                      _loopB = _position;
                    });
                  },
                ),
                FilterChip(
                  selected: _abLoopEnabled,
                  onSelected: _loopA != null && _loopB != null
                      ? (value) {
                          setState(() {
                            _abLoopEnabled = value;
                          });

                          if (value) {
                            _player.seek(_loopA!);
                          }
                        }
                      : null,
                  avatar: const Icon(Icons.repeat_one, size: 18),
                  label: const Text('A–B loop'),
                ),
                ActionChip(
                  avatar: const Icon(Icons.clear, size: 18),
                  label: const Text('Clear A–B'),
                  onPressed: _loopA == null && _loopB == null
                      ? null
                      : () {
                          setState(() {
                            _loopA = null;
                            _loopB = null;
                            _abLoopEnabled = false;
                          });
                        },
                ),
              ],
            ),
          ],
        ),
      ),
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
      title: const Text('YouTube Practice Video'),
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
                labelText: 'YouTube URL',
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
              title: const Text('Save URL to this song'),
              subtitle: const Text(
                'Next time, the YouTube button will open directly.',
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