import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../core/app_store.dart';
import '../core/chord_transposer.dart';
import '../core/settings_controller.dart';
import '../core/song_content_normalizer.dart';
import '../core/song_key_memory.dart';
import '../core/youtube_video_link_helper.dart';
import '../features/worship_guitar_assist/worship_guitar_assist_screen.dart';
import '../models/song.dart';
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
  static const double _minFontSize = 10;
  static const double _maxFontSize = 100;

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

  bool _showAudioPanel = false;
  bool _showKeyPanel = false;
  bool _showFontPanel = false;
  bool _focusMode = false;

  Duration? _loopA;
  Duration? _loopB;

  double? _songFontSize;

  SongViewMode _viewMode = SongViewMode.lyricsAndChords;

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
    _player.dispose();
    super.dispose();
  }

  double _fontSizeFrom(SettingsController settings) {
    _songFontSize ??= settings.fontSize
        .clamp(
          _minFontSize,
          _maxFontSize,
        )
        .toDouble();

    return _songFontSize!;
  }

  void _setSongFontSize(double value) {
    setState(() {
      _songFontSize = value
          .clamp(
            _minFontSize,
            _maxFontSize,
          )
          .toDouble();
    });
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
    if (_loadingSavedKey) return;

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

  void _togglePanel(String panel) {
    setState(() {
      if (panel == 'audio') {
        _showAudioPanel = !_showAudioPanel;
        _showKeyPanel = false;
        _showFontPanel = false;
      }

      if (panel == 'key') {
        _showKeyPanel = !_showKeyPanel;
        _showAudioPanel = false;
        _showFontPanel = false;
      }

      if (panel == 'font') {
        _showFontPanel = !_showFontPanel;
        _showAudioPanel = false;
        _showKeyPanel = false;
      }
    });
  }

  void _openWorshipGuitarAssist({
    required BuildContext context,
    required WorshipSong song,
    required String targetKey,
    required String displayedContent,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WorshipGuitarAssistScreen(
          song: song,
          targetKey: targetKey,
          displayedContent: displayedContent,
        ),
      ),
    );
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
          songTitle: SongContentNormalizer.cleanTitle(song.title),
          artist: song.artist,
          keyName: targetKey,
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
            songTitle: SongContentNormalizer.cleanTitle(song.title),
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
          songTitle: SongContentNormalizer.cleanTitle(song.title),
          artist: song.artist,
          keyName: targetKey,
          youtubeUrl: youtubeUrl!,
          displayedContent: displayedContent,
          chordsOnlyContent: chordsOnlyContent,
          fontSize: _fontSizeFrom(settings),
          chordColor: settings.chordColor,
        ),
      ),
    );
  }

  Future<void> _confirmDeleteSong({
    required BuildContext context,
    required WorshipSong song,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete song?'),
          content: Text(
            'Delete “${SongContentNormalizer.cleanTitle(song.title)}” from this device?',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext, false);
              },
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(dialogContext, true);
              },
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete'),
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

  bool _contentHasBpmMetadata(String content) {
    return RegExp(
      r'(^|\n)\s*\[?\s*(bpm|tempo)\s*:\s*\d+',
      caseSensitive: false,
    ).hasMatch(content);
  }

  bool _contentHasTimeSignatureMetadata(String content) {
    return RegExp(
      r'(^|\n)\s*\[?\s*(time\s*signature|meter|time)\s*:\s*\d+\s*/\s*\d+',
      caseSensitive: false,
    ).hasMatch(content);
  }

  bool _hasTrustedBpm(WorshipSong song) {
    if (song.bpm <= 0) return false;
    if (song.bpm == 72 && !_contentHasBpmMetadata(song.content)) return false;
    return true;
  }

  bool _hasTrustedTimeSignature(WorshipSong song) {
    final value = song.timeSignature.trim();
    if (value.isEmpty) return false;
    if (value == '4/4' && !_contentHasTimeSignatureMetadata(song.content)) {
      return false;
    }
    return true;
  }

  List<String> _songHeaderParts(WorshipSong song) {
    return [
      if (song.artist.trim().isNotEmpty) song.artist.trim(),
      'Original ${song.originalKey}',
      if (_hasTrustedBpm(song)) '${song.bpm} BPM',
      if (_hasTrustedTimeSignature(song)) song.timeSignature.trim(),
    ];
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

    if (_loadedPath != song.audioPath) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _ensureAudio(song.audioPath),
      );
    }

    final displayTitle = SongContentNormalizer.cleanTitle(song.title);
    final targetKey = _targetKey ?? widget.initialKey ?? song.originalKey;
    final fontSize = _fontSizeFrom(settings);

    final normalizedContent = SongContentNormalizer.normalize(song.content);
    final savedYoutubeUrl =
        YoutubeVideoLinkHelper.extractFromSong(song) ??
            YoutubeVideoLinkHelper.extract(normalizedContent);
    final lyricsOnlyContent = YoutubeVideoLinkHelper.removeMetadataLines(normalizedContent);

    final displayedContent = _safeTransposeText(
      SongContentNormalizer.normalizeUnsupportedEnharmonicChords(
        lyricsOnlyContent,
      ),
      fromKey: _safeMusicKey(song.originalKey),
      toKey: _safeMusicKey(targetKey),
      preferFlats: settings.preferFlats,
    );

    final chordsOnlyContent = _extractChordsOnly(displayedContent);

    final notes = settings.preferFlats
        ? ChordTransposer.flatNotes
        : ChordTransposer.sharpNotes;

    final keyChords = _buildMajorKeyChords(
      key: targetKey,
      notes: notes,
    );

    final progressionContent = _extractProgressionBySection(displayedContent);

    return Scaffold(
      appBar: _focusMode
          ? null
          : AppBar(
              titleSpacing: 0,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    song.artist.trim().isEmpty
                        ? 'Key $targetKey'
                        : '${song.artist} • Key $targetKey',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
              actions: _buildTopActions(
                context: context,
                song: song,
                targetKey: targetKey,
                displayedContent: displayedContent,
                chordsOnlyContent: chordsOnlyContent,
                settings: settings,
                savedYoutubeUrl: savedYoutubeUrl,
              ),
            ),
      body: SafeArea(
        child: Column(
          children: [
            if (_focusMode)
              _buildFocusTopBar(
                context: context,
                song: song,
                title: displayTitle,
                targetKey: targetKey,
                displayedContent: displayedContent,
                chordsOnlyContent: chordsOnlyContent,
                settings: settings,
                savedYoutubeUrl: savedYoutubeUrl,
              ),
            _buildSongHeader(
              context: context,
              song: song,
              title: displayTitle,
              targetKey: targetKey,
            ),
            if (_showAudioPanel) _buildAudioPanel(context),
            if (_showKeyPanel)
              _buildKeyPanel(
                context: context,
                song: song,
                targetKey: targetKey,
                notes: notes,
              ),
            if (_showFontPanel)
              _buildFontPanel(
                context: context,
                settings: settings,
                fontSize: fontSize,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
              child: _buildViewSelector(),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 100),
                child: _buildSelectedView(
                  context: context,
                  displayedContent: displayedContent,
                  chordsOnlyContent: chordsOnlyContent,
                  settings: settings,
                  targetKey: targetKey,
                  keyChords: keyChords,
                  progressionContent: progressionContent,
                  fontSize: fontSize,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildTopActions({
    required BuildContext context,
    required WorshipSong song,
    required String targetKey,
    required String displayedContent,
    required String chordsOnlyContent,
    required SettingsController settings,
    required String? savedYoutubeUrl,
  }) {
    final hasAudio = (song.audioPath ?? '').trim().isNotEmpty;

    return [
      _toolbarIcon(
        tooltip: 'MP3 / Audio',
        selected: _showAudioPanel,
        icon: hasAudio ? Icons.audio_file : Icons.audio_file_outlined,
        onPressed: () {
          _togglePanel('audio');
        },
      ),
      _toolbarIcon(
        tooltip: 'Key',
        selected: _showKeyPanel,
        icon: Icons.music_note,
        onPressed: () {
          _togglePanel('key');
        },
      ),
      _toolbarIcon(
        tooltip: savedYoutubeUrl == null
            ? 'Add YouTube video link'
            : 'Open YouTube video',
        icon: savedYoutubeUrl == null
            ? Icons.smart_display_outlined
            : Icons.smart_display,
        onPressed: () {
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
      ),
      _toolbarIcon(
        tooltip: 'Practice recording',
        icon: Icons.videocam_outlined,
        onPressed: () {
          _openVideoPractice(
            context: context,
            song: song,
            targetKey: targetKey,
            displayedContent: displayedContent,
            chordsOnlyContent: chordsOnlyContent,
            settings: settings,
          );
        },
      ),
      _toolbarIcon(
        tooltip: 'Font / Chord Color',
        selected: _showFontPanel,
        icon: Icons.format_size,
        onPressed: () {
          _togglePanel('font');
        },
      ),
      _toolbarIcon(
        tooltip: _focusMode ? 'Exit focus' : 'Focus mode',
        icon: _focusMode ? Icons.fullscreen_exit : Icons.fullscreen,
        onPressed: () {
          setState(() {
            _focusMode = !_focusMode;
          });
        },
      ),
      PopupMenuButton<String>(
        onSelected: (value) async {
          if (value == 'assist') {
            _openWorshipGuitarAssist(
              context: context,
              song: song,
              targetKey: targetKey,
              displayedContent: displayedContent,
            );
          }

          if (value == 'qr') {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => QrShareScreen(song: song),
              ),
            );
          }

          if (value == 'edit') {
            await Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => SongEditorScreen(song: song),
              ),
            );
          }

          if (value == 'delete') {
            await _confirmDeleteSong(
              context: context,
              song: song,
            );
          }
        },
        itemBuilder: (_) => const [
          PopupMenuItem(
            value: 'assist',
            child: Row(
              children: [
                Icon(Icons.auto_awesome),
                SizedBox(width: 12),
                Text('Worship Guitar Assist'),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'qr',
            child: Row(
              children: [
                Icon(Icons.qr_code_2),
                SizedBox(width: 12),
                Text('Share song QR'),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'edit',
            child: Row(
              children: [
                Icon(Icons.edit_outlined),
                SizedBox(width: 12),
                Text('Edit song'),
              ],
            ),
          ),
          PopupMenuItem(
            value: 'delete',
            child: Row(
              children: [
                Icon(Icons.delete_outline),
                SizedBox(width: 12),
                Text('Delete song'),
              ],
            ),
          ),
        ],
      ),
    ];
  }

  Widget _toolbarIcon({
    required String tooltip,
    required IconData icon,
    required VoidCallback onPressed,
    bool selected = false,
  }) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon),
      style: selected
          ? IconButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
              foregroundColor: Theme.of(context).colorScheme.onPrimaryContainer,
            )
          : null,
    );
  }

  Widget _buildFocusTopBar({
    required BuildContext context,
    required WorshipSong song,
    required String title,
    required String targetKey,
    required String displayedContent,
    required String chordsOnlyContent,
    required SettingsController settings,
    required String? savedYoutubeUrl,
  }) {
    return Material(
      elevation: 2,
      color: Theme.of(context).colorScheme.surface,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Exit focus',
            onPressed: () {
              setState(() {
                _focusMode = false;
              });
            },
            icon: const Icon(Icons.fullscreen_exit),
          ),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSongHeader({
    required BuildContext context,
    required WorshipSong song,
    required String title,
    required String targetKey,
  }) {
    return Card(
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Row(
          children: [
            CircleAvatar(
              child: Text(
                targetKey,
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 12,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                  ),
                  Text(
                    _songHeaderParts(song).join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAudioPanel(BuildContext context) {
    return Card(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: _buildAudioPlayer(context),
      ),
    );
  }

  Widget _buildKeyPanel({
    required BuildContext context,
    required WorshipSong song,
    required String targetKey,
    required List<String> notes,
  }) {
    final currentIndex = _safeNoteIndex(targetKey, notes);
    final safeValue = notes[currentIndex];

    return Card(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 6),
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
                    'Live key: $targetKey',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  tooltip: 'Close key',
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
                    final nextIndex =
                        (currentIndex - 1 + notes.length) % notes.length;

                    _changeTargetKey(
                      songUid: song.uid,
                      key: notes[nextIndex],
                    );
                  },
                  icon: const Icon(Icons.remove),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: safeValue,
                    decoration: const InputDecoration(
                      labelText: 'Change key',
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

                      _changeTargetKey(
                        songUid: song.uid,
                        key: value,
                      );
                    },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Transpose up',
                  onPressed: () {
                    final nextIndex = (currentIndex + 1) % notes.length;

                    _changeTargetKey(
                      songUid: song.uid,
                      key: notes[nextIndex],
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
                  label: Text('Original ${song.originalKey}'),
                  onPressed: () {
                    _changeTargetKey(
                      songUid: song.uid,
                      key: song.originalKey,
                    );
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
    final colorChoices = <Color>[
      Colors.blue,
      Colors.green,
      Colors.orange,
      Colors.red,
      Colors.purple,
      Colors.teal,
      Colors.black,
      Colors.white,
    ];

    return Card(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 6),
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
                    'Text / chord color',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                IconButton(
                  tooltip: 'Close font settings',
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
                    _setSongFontSize(fontSize - 10);
                  },
                  icon: const Icon(Icons.keyboard_double_arrow_left),
                ),
                IconButton.filledTonal(
                  tooltip: 'Smaller -1',
                  onPressed: () {
                    _setSongFontSize(fontSize - 1);
                  },
                  icon: const Icon(Icons.text_decrease),
                ),
                Expanded(
                  child: Slider(
                    min: _minFontSize,
                    max: _maxFontSize,
                    divisions: 90,
                    value: fontSize
                        .clamp(
                          _minFontSize,
                          _maxFontSize,
                        )
                        .toDouble(),
                    label: '${fontSize.round()}px',
                    onChanged: _setSongFontSize,
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: 'Bigger +1',
                  onPressed: () {
                    _setSongFontSize(fontSize + 1);
                  },
                  icon: const Icon(Icons.text_increase),
                ),
                IconButton.filledTonal(
                  tooltip: 'Bigger +10',
                  onPressed: () {
                    _setSongFontSize(fontSize + 10);
                  },
                  icon: const Icon(Icons.keyboard_double_arrow_right),
                ),
              ],
            ),
            const Divider(height: 22),
            Row(
              children: [
                const Icon(Icons.palette_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Chord color',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: colorChoices.map((color) {
                final selected = settings.chordColor == color;

                return InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: () {
                    settings.setChordColor(color);
                  },
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color,
                      border: Border.all(
                        width: selected ? 3 : 1,
                        color: selected
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.outline,
                      ),
                    ),
                    child: selected
                        ? Icon(
                            Icons.check,
                            size: 18,
                            color: color.computeLuminance() > 0.5
                                ? Colors.black
                                : Colors.white,
                          )
                        : null,
                  ),
                );
              }).toList(),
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
            value: SongViewMode.lyricsAndChords,
            icon: Icons.library_music,
            label: 'Lyrics\n+ Chords',
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _buildSmallModeButton(
            value: SongViewMode.chordsOnly,
            icon: Icons.grid_view,
            label: 'Chords\nOnly',
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _buildSmallModeButton(
            value: SongViewMode.keyProgression,
            icon: Icons.account_tree_outlined,
            label: 'Key\n+ Prog.',
          ),
        ),
      ],
    );
  }

  Widget _buildSmallModeButton({
    required SongViewMode value,
    required IconData icon,
    required String label,
  }) {
    final selected = _viewMode == value;

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () {
        setState(() {
          _viewMode = value;
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(
          horizontal: 4,
          vertical: 8,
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
              size: 18,
              color: selected
                  ? Theme.of(context).colorScheme.primary
                  : Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 3),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                height: 1.0,
                fontWeight: selected ? FontWeight.w900 : FontWeight.w700,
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
    required String targetKey,
    required List<String> keyChords,
    required String progressionContent,
    required double fontSize,
  }) {
    switch (_viewMode) {
      case SongViewMode.lyricsAndChords:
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
          onFontSizeChanged: _setSongFontSize,
          chordColor: settings.chordColor,
        );

      case SongViewMode.chordsOnly:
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
          onFontSizeChanged: _setSongFontSize,
          chordColor: settings.chordColor,
        );

      case SongViewMode.keyProgression:
        return _buildProgressionPanel(
          context: context,
          targetKey: targetKey,
          keyChords: keyChords,
          progressionContent: progressionContent,
        );
    }
  }

  Widget _buildProgressionPanel({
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
                          fontWeight: FontWeight.w800,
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
                      fontWeight: FontWeight.w600,
                    ),
              ),
          ],
        ),
      ),
    );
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

    if (_loadedPath == null || _loadedPath!.trim().isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Text('No MP3/audio attached to this song.'),
      );
    }

    final maxMs = _duration.inMilliseconds <= 0
        ? 1.0
        : _duration.inMilliseconds.toDouble();

    final positionMs =
        _position.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();

    return Column(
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
              label: const Text('Loop'),
            ),
            ActionChip(
              avatar: const Icon(Icons.first_page, size: 18),
              label: Text(_loopA == null ? 'Set A' : 'A ${_format(_loopA!)}'),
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
              label: Text(_loopB == null ? 'Set B' : 'B ${_format(_loopB!)}'),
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
              label: const Text('A–B'),
            ),
          ],
        ),
      ],
    );
  }

  String? _extractYoutubeUrl(String content) {
    final match = RegExp(
      r'^\s*@youtube\s*:\s*(\S+)\s*$',
      caseSensitive: false,
      multiLine: true,
    ).firstMatch(content);

    return match?.group(1)?.trim();
  }

  String _removeYoutubeUrlLine(String content) {
    final pattern = RegExp(
      r'^\s*@youtube\s*:\s*\S+\s*$',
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
      if (sectionLines.isEmpty) return;

      if (result.isNotEmpty) {
        result.add('');
      }

      result.add('$currentSection:');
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

      if (chords.isNotEmpty) {
        sectionLines.add(chords.join('  '));
      }
    }

    saveSection();

    return result.join('\n').trim();
  }

  String _safeTransposeText(
    String content, {
    required String fromKey,
    required String toKey,
    required bool preferFlats,
  }) {
    try {
      return ChordTransposer.transposeText(
        content,
        fromKey: fromKey,
        toKey: toKey,
        preferFlats: preferFlats,
      );
    } on FormatException {
      return content;
    } catch (_) {
      return content;
    }
  }

  String _safeMusicKey(String key) {
    final clean = key.trim();
    switch (clean.toUpperCase()) {
      case 'B#':
        return 'C';
      case 'E#':
        return 'F';
      case 'CB':
        return 'B';
      case 'FB':
        return 'E';
      default:
        return clean.isEmpty ? 'C' : clean;
    }
  }

  int _safeNoteIndex(String key, List<String> notes) {
    final exactIndex = notes.indexWhere(
      (note) => note.toLowerCase() == key.toLowerCase(),
    );

    if (exactIndex >= 0) return exactIndex;

    int chromaticIndex = -1;
    try {
      chromaticIndex = ChordTransposer.noteIndex(_safeMusicKey(key));
    } on FormatException {
      chromaticIndex = 0;
    } catch (_) {
      chromaticIndex = 0;
    }

    if (chromaticIndex >= 0 && chromaticIndex < notes.length) {
      return chromaticIndex;
    }

    return 0;
  }

  String _format(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');

    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:$minutes:$seconds';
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
  final TextEditingController _urlController = TextEditingController();
  bool _saveToSong = true;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  void _submit() {
    final url = _urlController.text.trim();

    if (url.isEmpty) return;

    if (!YoutubeVideoLinkHelper.isValidYoutubeUrl(url)) {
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
        url: url,
        saveToSong: _saveToSong,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.artist.trim().isEmpty
        ? widget.songTitle
        : '${widget.songTitle} - ${widget.artist}';

    return AlertDialog(
      title: const Text('YouTube Video Link'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _urlController,
            autofocus: true,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'YouTube Video URL',
              hintText: 'https://youtube.com/...',
              prefixIcon: Icon(Icons.smart_display_outlined),
            ),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            value: _saveToSong,
            contentPadding: EdgeInsets.zero,
            onChanged: (value) {
              setState(() {
                _saveToSong = value ?? true;
              });
            },
            title: const Text('Save this video link to the song'),
            controlAffinity: ListTileControlAffinity.leading,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.pop(context);
          },
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: _submit,
          icon: const Icon(Icons.save),
          label: const Text('Save & Open'),
        ),
      ],
    );
  }
}
