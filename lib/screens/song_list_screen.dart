import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_store.dart';
import '../core/local_audio_match_service.dart';
import '../core/song_content_normalizer.dart';
import '../models/local_audio_match.dart';
import '../models/song.dart';
import 'qr_scan_screen.dart';
import 'song_detail_screen.dart';
import 'song_editor_screen.dart';

class SongListScreen extends StatefulWidget {
  const SongListScreen({super.key});

  @override
  State<SongListScreen> createState() => _SongListScreenState();
}

class _SongListScreenState extends State<SongListScreen> {
  final _searchController = TextEditingController();
  final _audioMatchService = const LocalAudioMatchService();
  String _query = '';
  String? _matchingSongUid;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _canonicalTitle(String value) {
    return SongContentNormalizer.cleanTitle(value)
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
  }

  String _canonicalArtist(String value) {
    final clean =
        value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    return clean.isEmpty ? 'unknown-ministry' : clean;
  }

  List<WorshipSong> _exactDuplicatesFor(
    WorshipSong song,
    List<WorshipSong> allSongs,
  ) {
    final title = _canonicalTitle(song.title);
    final artist = _canonicalArtist(song.artist);
    if (title.isEmpty) return const [];

    return allSongs.where((item) {
      if (item.uid == song.uid) return false;
      return _canonicalTitle(item.title) == title &&
          _canonicalArtist(item.artist) == artist;
    }).toList();
  }

  Set<String> _sectionsInContent(String content) {
    final sections = <String>{};
    final pattern = RegExp(
      r'^\s*\[?\s*(intro|verse(?:\s*\d+)?|pre[\s-]?chorus|chorus|instrumental|bridge|outro)\s*\]?\s*:?\s*$',
      caseSensitive: false,
      multiLine: true,
    );

    for (final match in pattern.allMatches(content)) {
      final raw = (match.group(1) ?? '').toLowerCase().replaceAll('-', ' ');
      if (raw.startsWith('verse')) {
        sections.add('Verse');
      } else if (raw.startsWith('pre')) {
        sections.add('Pre-Chorus');
      } else if (raw == 'intro') {
        sections.add('Intro');
      } else if (raw == 'chorus') {
        sections.add('Chorus');
      } else if (raw == 'instrumental') {
        sections.add('Instrumental');
      } else if (raw == 'bridge') {
        sections.add('Bridge');
      } else if (raw == 'outro') {
        sections.add('Outro');
      }
    }

    return sections;
  }

  List<String> _missingLyricsSections(WorshipSong song) {
    final sections = _sectionsInContent(song.content);
    const expected = [
      'Intro',
      'Verse',
      'Pre-Chorus',
      'Chorus',
      'Instrumental',
      'Bridge',
      'Outro',
    ];
    return expected.where((section) => !sections.contains(section)).toList();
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

  List<String> _songMetaParts(WorshipSong song) {
    return [
      if (song.artist.trim().isNotEmpty) song.artist.trim(),
      'Key ${song.originalKey}',
      if (_hasTrustedBpm(song)) '${song.bpm} BPM',
      if (_hasTrustedTimeSignature(song)) song.timeSignature.trim(),
      song.audioPath == null ? 'No audio' : 'Audio attached',
    ];
  }

  String _qualityWarning(WorshipSong song, List<WorshipSong> allSongs) {
    final warnings = <String>[];
    final duplicateCount = _exactDuplicatesFor(song, allSongs).length;
    if (duplicateCount > 0) {
      warnings.add('Possible duplicate');
    }

    final missing = _missingLyricsSections(song);
    if (missing.isNotEmpty) {
      warnings.add(
          "Missing: ${missing.take(3).join(', ')}${missing.length > 3 ? '...' : ''}");
    }

    return warnings.join(' • ');
  }

  Future<void> _showSongLibraryCheck(List<WorshipSong> allSongs) async {
    final duplicateGroups = <String, List<WorshipSong>>{};

    for (final song in allSongs) {
      final title = _canonicalTitle(song.title);
      final artist = _canonicalArtist(song.artist);
      if (title.isEmpty) continue;
      duplicateGroups.putIfAbsent('$title::$artist', () => []).add(song);
    }

    final duplicates = duplicateGroups.values
        .where((items) => items.length > 1)
        .map((items) => items.toList())
        .toList();

    final incomplete = allSongs
        .where((song) => _missingLyricsSections(song).isNotEmpty)
        .toList();

    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Song library check'),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                      'Duplicate title + same artist/ministry: ${duplicates.length}'),
                  const SizedBox(height: 6),
                  const Text(
                    'Same title with different artist/ministry is allowed.',
                  ),
                  if (duplicates.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    ...duplicates.take(8).map((items) {
                      final first = items.first;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          '• ${SongContentNormalizer.cleanTitle(first.title)} — ${first.artist.trim().isEmpty ? 'Unknown ministry' : first.artist.trim()} (${items.length})',
                        ),
                      );
                    }),
                  ],
                  const Divider(height: 24),
                  Text('Songs missing lyric sections: ${incomplete.length}'),
                  const SizedBox(height: 6),
                  const Text(
                    'Expected: Intro, Verse, Pre-Chorus, Chorus, Instrumental, Bridge, Outro.',
                  ),
                  if (incomplete.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    ...incomplete.take(10).map((song) {
                      final missing = _missingLyricsSections(song);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          '• ${SongContentNormalizer.cleanTitle(song.title)} — missing ${missing.join(', ')}',
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _findAndAttachAudio(WorshipSong song) async {
    if (_matchingSongUid != null) return;

    setState(() {
      _matchingSongUid = song.uid;
    });

    try {
      final matches = await _audioMatchService.findMatchesForSong(song);

      if (!mounted) return;

      if (matches.isEmpty) {
        await _showNoLocalAudioDialog(song);
        return;
      }

      final selected = await _showMatchDialog(song: song, matches: matches);
      if (selected == null || !mounted) return;

      final updated = song.copyWith(
        audioPath: selected.path,
        updatedAt: DateTime.now(),
      );

      await context.read<AppStore>().saveSong(updated);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Attached ${selected.fileName} to ${song.title}.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to find local audio: $error')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _matchingSongUid = null;
        });
      }
    }
  }

  Future<void> _autoAttachMissingAudio(List<WorshipSong> songs) async {
    final missing = songs.where((song) => song.audioPath == null).toList();

    if (missing.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('All visible songs already have audio.')),
      );
      return;
    }

    var attached = 0;

    for (final song in missing) {
      if (!mounted) return;

      setState(() {
        _matchingSongUid = song.uid;
      });

      final match = await _audioMatchService.bestMatchForSong(song);
      if (match == null || !match.isStrongMatch) continue;

      await context.read<AppStore>().saveSong(
            song.copyWith(
              audioPath: match.path,
              updatedAt: DateTime.now(),
            ),
          );
      attached++;
    }

    if (!mounted) return;

    setState(() {
      _matchingSongUid = null;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Auto-attached audio for $attached song(s).'),
      ),
    );
  }

  Future<LocalAudioMatch?> _showMatchDialog({
    required WorshipSong song,
    required List<LocalAudioMatch> matches,
  }) {
    return showDialog<LocalAudioMatch>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Attach local audio?'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  song.title,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Choose the correct local MP3/audio file from your phone or computer.',
                ),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: matches.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final match = matches[index];
                      return ListTile(
                        leading: const Icon(Icons.audio_file),
                        title: Text(
                          match.fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${match.scoreLabel} • ${match.reason}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => Navigator.pop(context, match),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showNoLocalAudioDialog(WorshipSong song) {
    final searchUri = _audioMatchService.buildLegalSearchUri(song);

    return showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('No local audio found'),
          content: SelectableText(
            'No matching MP3/audio was found on this device.\n\n'
            'For copyright safety, the app will not automatically download copyrighted MP3/audio. '
            'Download or purchase audio legally, then attach it manually.\n\n'
            'Legal search link:\n$searchUri',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final query = _query.trim().toLowerCase();
    final songs = store.songs.where((song) {
      if (query.isEmpty) return true;
      final haystack = [
        song.title,
        song.artist,
        song.originalKey,
        song.tags.join(' '),
        song.content,
      ].join(' ').toLowerCase();
      return haystack.contains(query);
    }).toList();

    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: SearchBar(
                    controller: _searchController,
                    hintText: 'Search title, artist, lyrics, chord or tag',
                    leading: const Icon(Icons.search),
                    trailing: [
                      if (_query.isNotEmpty)
                        IconButton(
                          tooltip: 'Clear',
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close),
                        ),
                    ],
                    onChanged: (value) => setState(() => _query = value),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Check duplicates and lyric sections',
                  onPressed: () => _showSongLibraryCheck(store.songs),
                  icon: const Icon(Icons.fact_check_outlined),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Auto attach local audio for visible songs',
                  onPressed: _matchingSongUid == null
                      ? () => _autoAttachMissingAudio(songs)
                      : null,
                  icon: const Icon(Icons.library_music_outlined),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Scan song QR',
                  onPressed: () async {
                    final imported =
                        await Navigator.of(context).push<WorshipSong>(
                      MaterialPageRoute(builder: (_) => const QrScanScreen()),
                    );
                    if (imported == null || !context.mounted) return;
                    await context.read<AppStore>().saveSong(imported);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('${imported.title} imported.')),
                    );
                  },
                  icon: const Icon(Icons.qr_code_scanner),
                ),
              ],
            ),
          ),
          Expanded(
            child: songs.isEmpty
                ? const _EmptySongs()
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                    itemCount: songs.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final song = songs[index];
                      final matching = _matchingSongUid == song.uid;
                      final meta = _songMetaParts(song).join(' • ');
                      final warning = _qualityWarning(song, store.songs);

                      return Card(
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          leading: CircleAvatar(
                            child: Text(song.originalKey),
                          ),
                          title: Text(
                            song.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                meta,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (warning.isNotEmpty)
                                Text(
                                  warning,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                            ],
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (song.audioPath == null)
                                IconButton(
                                  tooltip: 'Find local audio',
                                  onPressed: matching
                                      ? null
                                      : () => _findAndAttachAudio(song),
                                  icon: matching
                                      ? const SizedBox.square(
                                          dimension: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.audio_file_outlined),
                                ),
                              const Icon(Icons.chevron_right),
                            ],
                          ),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  SongDetailScreen(songUid: song.uid),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const SongEditorScreen()),
        ),
        icon: const Icon(Icons.add),
        label: const Text('Add song'),
      ),
    );
  }
}

class _EmptySongs extends StatelessWidget {
  const _EmptySongs();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.music_note,
              size: 72,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              'No songs found',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            const Text(
              'Add a song or scan a QR code from another worship-team member.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
