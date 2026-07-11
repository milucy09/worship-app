import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_store.dart';
import '../core/local_audio_match_service.dart';
import '../core/song_content_normalizer.dart';
import '../core/worship_song_quality_service.dart';
import '../models/local_audio_match.dart';
import '../models/lineup.dart';
import '../models/song.dart';
import 'qr_scan_screen.dart';
import 'song_detail_screen.dart';
import 'song_editor_screen.dart';

enum _SongLibraryMode { songs, ministries }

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
  int _visibleSongLimit = 80;
  _SongLibraryMode _libraryMode = _SongLibraryMode.songs;
  String? _selectedMinistry;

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

  List<List<WorshipSong>> _duplicateGroups(List<WorshipSong> allSongs) {
    final groups = <String, List<WorshipSong>>{};

    for (final song in allSongs) {
      final title = _canonicalTitle(song.title);
      final artist = _canonicalArtist(song.artist);
      if (title.isEmpty) continue;
      groups.putIfAbsent('$title::$artist', () => <WorshipSong>[]).add(song);
    }

    return groups.values
        .where((items) => items.length > 1)
        .map((items) => items.toList())
        .toList()
      ..sort((a, b) => SongContentNormalizer.cleanTitle(a.first.title)
          .toLowerCase()
          .compareTo(
              SongContentNormalizer.cleanTitle(b.first.title).toLowerCase()));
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
    final store = context.read<AppStore>();
    var currentSongs = List<WorshipSong>.from(allSongs);

    if (!mounted) return;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final duplicates = _duplicateGroups(currentSongs);
            final incomplete = currentSongs
                .where((song) => _missingLyricsSections(song).isNotEmpty)
                .toList();

            Future<void> deleteDuplicate(WorshipSong duplicate) async {
              await store.deleteSong(duplicate);
              currentSongs = List<WorshipSong>.from(store.songs);
              if (!mounted) return;
              setDialogState(() {});
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'Deleted duplicate: ${SongContentNormalizer.cleanTitle(duplicate.title)}',
                  ),
                ),
              );
            }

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
                        'Duplicate title + same artist/ministry: ${duplicates.length}',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w900,
                            ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Same title with different artist/ministry is allowed.',
                      ),
                      if (duplicates.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        ...duplicates.take(10).map((items) {
                          final first = items.first;
                          final extras = items.skip(1).toList();

                          return Card(
                            margin: const EdgeInsets.only(bottom: 8),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    SongContentNormalizer.cleanTitle(
                                        first.title),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  Text(
                                    first.artist.trim().isEmpty
                                        ? 'Unknown ministry'
                                        : first.artist.trim(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      const Icon(Icons.check_circle_outline,
                                          size: 17),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text(
                                          'Keeping 1 copy • ${extras.length} duplicate(s) can be deleted',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  ...extras.take(4).map(
                                        (duplicate) => ListTile(
                                          dense: true,
                                          visualDensity: VisualDensity.compact,
                                          contentPadding: EdgeInsets.zero,
                                          leading: const Icon(
                                              Icons.copy_all_outlined),
                                          title: Text(
                                            duplicate.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          subtitle: Text(
                                            duplicate.artist.trim().isEmpty
                                                ? 'Unknown ministry'
                                                : duplicate.artist.trim(),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          trailing: IconButton.filledTonal(
                                            tooltip: 'Delete duplicate',
                                            icon: const Icon(
                                                Icons.delete_outline),
                                            onPressed: () =>
                                                deleteDuplicate(duplicate),
                                          ),
                                        ),
                                      ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ],
                      const Divider(height: 24),
                      Text(
                        'Songs missing lyric sections: ${incomplete.length}',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w900,
                            ),
                      ),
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
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('OK'),
                ),
              ],
            );
          },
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
        content: Text('Strict auto-attached audio for $attached song(s).'),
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
                  'Only exact full-title matches are shown. Partial matches are rejected for safety.',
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
            'No exact full-title MP3/audio match was found on this device.\n\n'
            'For safety, the app rejects partial matches like Beautiful → Beautiful Saviour. '
            'Rename the correct file to match the full song title, or attach it manually after checking.\n\n'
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

  Future<void> _openSongEditor({String? artist}) async {
    await Navigator.of(context).push<WorshipSong>(
      MaterialPageRoute(
        builder: (_) => SongEditorScreen(initialArtist: artist),
      ),
    );
  }

  Future<void> _editSong(WorshipSong song) async {
    await Navigator.of(context).push<WorshipSong>(
      MaterialPageRoute(
        builder: (_) => SongEditorScreen(song: song),
      ),
    );
  }

  Future<bool> _confirmDeleteSong(WorshipSong song) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete song?'),
          content: Text(
            'Delete "${SongContentNormalizer.cleanTitle(song.title)}" from your song library?\n\nThis will also remove it from saved lineups.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete'),
            ),
          ],
        );
      },
    );

    return confirmed == true;
  }

  Future<void> _deleteSong(WorshipSong song) async {
    final confirmed = await _confirmDeleteSong(song);
    if (!confirmed || !mounted) return;

    await context.read<AppStore>().deleteSong(song);
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Deleted ${SongContentNormalizer.cleanTitle(song.title)}.',
        ),
      ),
    );
  }

  Future<void> _addSongToExistingLineup(WorshipSong song) async {
    final store = context.read<AppStore>();
    final lineups = store.lineups;

    if (lineups.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No existing lineups yet. Create a lineup first.'),
        ),
      );
      return;
    }

    final selected = await showDialog<WorshipLineup>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Add to existing lineup'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: lineups.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final lineup = lineups[index];
                final alreadyAdded = lineup.entries.any(
                  (entry) => entry.songUid == song.uid,
                );

                return ListTile(
                  dense: true,
                  enabled: !alreadyAdded,
                  leading: Icon(
                    alreadyAdded
                        ? Icons.check_circle_outline
                        : Icons.playlist_add,
                  ),
                  title: Text(
                    lineup.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    alreadyAdded
                        ? 'Already in this lineup'
                        : '${lineup.entries.length} song(s)',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: alreadyAdded
                      ? null
                      : () => Navigator.pop(context, lineup),
                );
              },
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

    if (selected == null || !mounted) return;

    try {
      await context.read<AppStore>().addSongToExistingLineup(
            lineup: selected,
            song: song,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Added ${SongContentNormalizer.cleanTitle(song.title)} to ${selected.name}.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    }
  }

  Future<void> _scanSongQr() async {
    final imported = await Navigator.of(context).push<WorshipSong>(
      MaterialPageRoute(builder: (_) => const QrScanScreen()),
    );
    if (imported == null || !mounted) return;
    try {
      await context.read<AppStore>().saveSong(imported);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${imported.title} imported.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    }
  }

  Future<void> _showAddMinistryDialog() async {
    final controller = TextEditingController(
      text: _libraryMode == _SongLibraryMode.ministries ? _query.trim() : '',
    );

    try {
      final name = await showDialog<String>(
        context: context,
        builder: (context) {
          return AlertDialog(
            title: const Text('Add artist/ministry'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Band, artist, or ministry name',
                    hintText: 'Example: MMIM Worship',
                    prefixIcon: Icon(Icons.groups_outlined),
                  ),
                  onSubmitted: (value) => Navigator.pop(context, value),
                ),
                const SizedBox(height: 10),
                const Text(
                  'This creates a folder in Artist / Ministry. You can add songs inside it after saving.',
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, controller.text),
                icon: const Icon(Icons.add),
                label: const Text('Add'),
              ),
            ],
          );
        },
      );

      final clean = name?.replaceAll(RegExp(r'\s+'), ' ').trim() ?? '';
      if (clean.isEmpty || !mounted) return;

      await context.read<AppStore>().addCustomArtistMinistry(clean);
      if (!mounted) return;

      setState(() {
        _libraryMode = _SongLibraryMode.ministries;
        _selectedMinistry = clean;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$clean added to Artist / Ministry.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.toString())),
      );
    } finally {
      controller.dispose();
    }
  }

  Widget _buildSongsList({
    required BuildContext context,
    required List<WorshipSong> songs,
    required List<WorshipSong> allSongs,
  }) {
    if (songs.isEmpty) return const _EmptySongs();

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 88),
      cacheExtent: context.read<AppStore>().lowResourceMode ? 250 : 1200,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      addAutomaticKeepAlives: false,
      addRepaintBoundaries: true,
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: songs.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        return _buildSongTile(
          context: context,
          song: songs[index],
          allSongs: allSongs,
        );
      },
    );
  }

  Widget _buildSongTile({
    required BuildContext context,
    required WorshipSong song,
    required List<WorshipSong> allSongs,
  }) {
    final matching = _matchingSongUid == song.uid;
    final meta = _songMetaParts(song).join(' • ');
    final warning = _qualityWarning(song, allSongs);

    return Dismissible(
      key: ValueKey('song-${song.uid}'),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) => _confirmDeleteSong(song),
      onDismissed: (_) async {
        await context.read<AppStore>().deleteSong(song);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Deleted ${SongContentNormalizer.cleanTitle(song.title)}.',
            ),
          ),
        );
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.error,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(
          Icons.delete_outline,
          color: Theme.of(context).colorScheme.onError,
        ),
      ),
      child: Card(
        margin: EdgeInsets.zero,
        child: ListTile(
          dense: true,
          visualDensity: VisualDensity.compact,
          minLeadingWidth: 34,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 2,
          ),
          leading: CircleAvatar(
            radius: 17,
            child: Text(
              song.originalKey,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
            ),
          ),
          title: Text(
            song.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                meta,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
              if (warning.isNotEmpty)
                Text(
                  warning,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 11,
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
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 34,
                    height: 34,
                  ),
                  onPressed: matching ? null : () => _findAndAttachAudio(song),
                  icon: matching
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.audio_file_outlined, size: 20),
                ),
              PopupMenuButton<String>(
                tooltip: 'Song options',
                icon: const Icon(Icons.more_vert, size: 20),
                onSelected: (value) {
                  switch (value) {
                    case 'edit':
                      _editSong(song);
                      break;
                    case 'lineup':
                      _addSongToExistingLineup(song);
                      break;
                    case 'delete':
                      _deleteSong(song);
                      break;
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(
                    value: 'edit',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.edit_outlined),
                      title: Text('Edit song'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'lineup',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.playlist_add),
                      title: Text('Add to existing lineup'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                      dense: true,
                      leading: Icon(Icons.delete_outline),
                      title: Text('Delete song'),
                    ),
                  ),
                ],
              ),
              const Icon(Icons.chevron_right, size: 20),
            ],
          ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => SongDetailScreen(songUid: song.uid),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMinistryView({
    required BuildContext context,
    required AppStore store,
    required List<WorshipSong> allSongs,
  }) {
    final groups = WorshipSongQualityService.groupByArtist(allSongs);
    final query = _query.trim().toLowerCase();

    if (_selectedMinistry != null) {
      final selected = _selectedMinistry!;
      final selectedSongs = groups[selected] ?? const <WorshipSong>[];
      final seed = WorshipSongQualityService.artistSeedFor(selected);

      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Card(
              margin: EdgeInsets.zero,
              child: ListTile(
                dense: true,
                visualDensity: VisualDensity.compact,
                leading: IconButton(
                  tooltip: 'Back to ministries',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _selectedMinistry = null),
                  icon: const Icon(Icons.arrow_back),
                ),
                title: Text(
                  selected,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
                subtitle: Text(
                  seed == null
                      ? 'Custom artist/ministry • ${selectedSongs.length} song(s)'
                      : '${seed.region} • ${seed.language} • ${seed.ministryType} • ${selectedSongs.length} song(s)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: FilledButton.tonalIcon(
                  onPressed: () => _openSongEditor(artist: selected),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Add song'),
                ),
              ),
            ),
          ),
          if (seed != null && seed.sampleSongs.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: SizedBox(
                height: 34,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: seed.sampleSongs.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (context, index) => Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(seed.sampleSongs[index]),
                  ),
                ),
              ),
            ),
          Expanded(
            child: selectedSongs.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'No imported songs yet for $selected.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : _buildSongsList(
                    context: context,
                    songs: selectedSongs,
                    allSongs: allSongs,
                  ),
          ),
        ],
      );
    }

    final names = <String>{
      ...WorshipSongQualityService.artistSeeds.map((seed) => seed.name),
      ...store.customArtistMinistries,
      ...groups.keys,
    }.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    final filteredNames = names.where((name) {
      if (query.isEmpty) return true;
      final seed = WorshipSongQualityService.artistSeedFor(name);
      final haystack = [
        name,
        seed?.region ?? '',
        seed?.language ?? '',
        seed?.ministryType ?? '',
        seed?.sampleSongs.join(' ') ?? '',
      ].join(' ').toLowerCase();
      return haystack.contains(query);
    }).toList();

    if (filteredNames.isEmpty) {
      return const Center(child: Text('No ministry/artist found.'));
    }

    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 88),
      cacheExtent: context.read<AppStore>().lowResourceMode ? 250 : 1200,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      addAutomaticKeepAlives: false,
      addRepaintBoundaries: true,
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: filteredNames.length,
      separatorBuilder: (_, __) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final name = filteredNames[index];
        final seed = WorshipSongQualityService.artistSeedFor(name);
        final count = groups[name]?.length ?? 0;
        final isKnown = seed != null;

        final isCustom = !isKnown &&
            store.customArtistMinistries.any(
              (item) =>
                  WorshipSongQualityService.canonicalArtist(item) ==
                  WorshipSongQualityService.canonicalArtist(name),
            );

        return Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            minLeadingWidth: 34,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 2,
            ),
            leading: CircleAvatar(
              radius: 17,
              child: Icon(
                isKnown ? Icons.church_outlined : Icons.groups_outlined,
                size: 19,
              ),
            ),
            title: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            subtitle: Text(
              isKnown
                  ? '${seed.region} • ${seed.language} • $count song(s)'
                  : '${isCustom ? 'Custom artist/ministry' : 'From songs'} • $count song(s)',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Add song for this ministry',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                    width: 36,
                    height: 36,
                  ),
                  onPressed: () => _openSongEditor(artist: name),
                  icon: const Icon(Icons.add, size: 20),
                ),
                const Icon(Icons.chevron_right, size: 20),
              ],
            ),
            onTap: () => setState(() => _selectedMinistry = name),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final query = _query.trim().toLowerCase();
    final filteredSongs = store.songs.where((song) {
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

    final effectiveLimit = store.lowResourceMode
        ? _visibleSongLimit.clamp(40, 5000).toInt()
        : filteredSongs.length;
    final songs = filteredSongs.take(effectiveLimit).toList();

    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 46,
                    child: SearchBar(
                      controller: _searchController,
                      hintText: 'Search songs, artist, lyrics, tag',
                      leading: IconButton(
                        tooltip: 'Scan song QR / barcode',
                        onPressed: _scanSongQr,
                        icon: const Icon(Icons.qr_code_scanner),
                      ),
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
                      onChanged: (value) => setState(() {
                        _query = value;
                        _visibleSongLimit = 80;
                      }),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  tooltip: 'Check duplicates and lyric sections',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _showSongLibraryCheck(store.songs),
                  icon: const Icon(Icons.fact_check_outlined),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  tooltip: 'Add artist/ministry',
                  visualDensity: VisualDensity.compact,
                  onPressed: _showAddMinistryDialog,
                  icon: const Icon(Icons.group_add_outlined),
                ),
                const SizedBox(width: 6),
                IconButton.filledTonal(
                  tooltip: 'Auto attach local audio for visible songs',
                  visualDensity: VisualDensity.compact,
                  onPressed: _matchingSongUid == null
                      ? () => _autoAttachMissingAudio(songs)
                      : null,
                  icon: const Icon(Icons.library_music_outlined),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: SegmentedButton<_SongLibraryMode>(
                    style: SegmentedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                    ),
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: _SongLibraryMode.songs,
                        icon: Icon(Icons.music_note_outlined),
                        label: Text('Songs'),
                      ),
                      ButtonSegment(
                        value: _SongLibraryMode.ministries,
                        icon: Icon(Icons.groups_outlined),
                        label: Text('Artist/Ministry'),
                      ),
                    ],
                    selected: {_libraryMode},
                    onSelectionChanged: (value) {
                      setState(() {
                        _libraryMode = value.first;
                        _selectedMinistry = null;
                      });
                    },
                  ),
                ),
              ],
            ),
          ),
          if (store.startupWarning != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Material(
                color: Theme.of(context).colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      const Icon(Icons.mobile_friendly_outlined, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          store.startupWarning!,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (_libraryMode == _SongLibraryMode.songs &&
              filteredSongs.length > songs.length)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: OutlinedButton.icon(
                onPressed: () => setState(() {
                  _visibleSongLimit += store.lowResourceMode ? 80 : 250;
                }),
                icon: const Icon(Icons.expand_more),
                label: Text(
                  'Show more songs (${songs.length}/${filteredSongs.length})',
                ),
              ),
            ),
          Expanded(
            child: _libraryMode == _SongLibraryMode.songs
                ? _buildSongsList(
                    context: context,
                    songs: songs,
                    allSongs: store.songs,
                  )
                : _buildMinistryView(
                    context: context,
                    store: store,
                    allSongs: store.songs,
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.small(
        tooltip: _libraryMode == _SongLibraryMode.ministries &&
                _selectedMinistry == null
            ? 'Add artist/ministry'
            : 'Add song',
        onPressed: _libraryMode == _SongLibraryMode.ministries &&
                _selectedMinistry == null
            ? _showAddMinistryDialog
            : () => _openSongEditor(
                  artist: _libraryMode == _SongLibraryMode.ministries
                      ? _selectedMinistry
                      : null,
                ),
        child: Icon(
          _libraryMode == _SongLibraryMode.ministries &&
                  _selectedMinistry == null
              ? Icons.group_add_outlined
              : Icons.add,
        ),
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
