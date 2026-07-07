import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_store.dart';
import '../core/song_content_normalizer.dart';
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
  String _query = '';
  bool _cleaning = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _cleanImportedSongs() async {
    setState(() {
      _cleaning = true;
    });

    try {
      final store = context.read<AppStore>();
      final songs = List<WorshipSong>.from(store.songs);
      final now = DateTime.now();

      var cleanedCount = 0;

      for (final song in songs) {
        final cleanedTitle = SongContentNormalizer.cleanTitle(song.title);
        final cleanedContent = SongContentNormalizer.normalize(song.content);

        final titleChanged = cleanedTitle != song.title;
        final contentChanged = cleanedContent != song.content;

        if (!titleChanged && !contentChanged) {
          continue;
        }

        await store.saveSong(
          song.copyWith(
            title: cleanedTitle,
            content: cleanedContent,
            updatedAt: now,
          ),
        );

        cleanedCount++;
      }

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            cleanedCount == 0
                ? 'No imported song cleanup needed.'
                : 'Cleaned $cleanedCount imported song(s).',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to clean imported songs: $error'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _cleaning = false;
        });
      }
    }
  }

  Future<void> _importFromQr() async {
    final imported = await Navigator.of(context).push<WorshipSong>(
      MaterialPageRoute(
        builder: (_) => const QrScanScreen(),
      ),
    );

    if (imported == null || !mounted) {
      return;
    }

    final cleaned = imported.copyWith(
      title: SongContentNormalizer.cleanTitle(imported.title),
      content: SongContentNormalizer.normalize(imported.content),
      updatedAt: DateTime.now(),
    );

    await context.read<AppStore>().saveSong(cleaned);

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${cleaned.title} imported.'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final query = _query.trim().toLowerCase();

    final songs = store.songs.where((song) {
      if (query.isEmpty) return true;

      final cleanedTitle = SongContentNormalizer.cleanTitle(song.title);

      final haystack = [
        cleanedTitle,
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

                            setState(() {
                              _query = '';
                            });
                          },
                          icon: const Icon(Icons.close),
                        ),
                    ],
                    onChanged: (value) {
                      setState(() {
                        _query = value;
                      });
                    },
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Clean imported song titles and sections',
                  onPressed: _cleaning ? null : _cleanImportedSongs,
                  icon: _cleaning
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cleaning_services),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Scan song QR',
                  onPressed: _importFromQr,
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
                      final displayTitle =
                          SongContentNormalizer.cleanTitle(song.title);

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
                            displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            [
                              if (song.artist.isNotEmpty) song.artist,
                              '${song.bpm} BPM',
                              song.timeSignature,
                              if (song.audioPath != null) 'MP3 attached',
                            ].join(' • '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => SongDetailScreen(
                                  songUid: song.uid,
                                ),
                              ),
                            );
                          },
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => const SongEditorScreen(),
            ),
          );
        },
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
