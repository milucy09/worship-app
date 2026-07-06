import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_store.dart';
import '../core/guitar_songs_import_service.dart';

class GuitarSongsImportScreen extends StatefulWidget {
  const GuitarSongsImportScreen({super.key});

  @override
  State<GuitarSongsImportScreen> createState() =>
      _GuitarSongsImportScreenState();
}

class _GuitarSongsImportScreenState extends State<GuitarSongsImportScreen> {
  final GuitarSongsImportService _importService = GuitarSongsImportService();

  final TextEditingController _searchController = TextEditingController();

  GuitarSongsScanResult? _scanResult;

  bool _scanning = false;
  bool _importing = false;
  bool _showNeedsReview = true;

  int _scannedSongs = 0;
  int _totalSongs = 0;

  String _search = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _chooseAndScan() async {
    if (_scanning || _importing) {
      return;
    }

    setState(() {
      _scanning = true;
      _scanResult = null;
      _scannedSongs = 0;
      _totalSongs = 0;
    });

    try {
      final result = await _importService.pickAndScan(
        onProgress: (scanned, total) {
          if (!mounted) {
            return;
          }

          setState(() {
            _scannedSongs = scanned;
            _totalSongs = total;
          });
        },
      );

      if (result == null || !mounted) {
        return;
      }

      setState(() {
        _scanResult = result;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Unable to read the .gs3 backup: $error',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _scanning = false;
        });
      }
    }
  }

  Future<void> _importSelected() async {
    final result = _scanResult;

    if (result == null || _importing) {
      return;
    }

    final selectedSongs = result.items
        .where((item) => item.isSelected)
        .map((item) => item.song)
        .toList();

    if (selectedSongs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Select at least one song to import.',
          ),
        ),
      );

      return;
    }

    setState(() {
      _importing = true;
    });

    try {
      await context.read<AppStore>().mergeImport(
        songs: selectedSongs,
        lineups: const [],
      );

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Imported ${selectedSongs.length} '
            'Praise and Worship songs.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Song import failed: $error',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _importing = false;
        });
      }
    }
  }

  void _selectHighConfidence() {
    final result = _scanResult;

    if (result == null) {
      return;
    }

    setState(() {
      for (final item in result.items) {
        item.isSelected = item.isHighConfidence;
      }
    });
  }

  void _clearSelection() {
    final result = _scanResult;

    if (result == null) {
      return;
    }

    setState(() {
      for (final item in result.items) {
        item.isSelected = false;
      }
    });
  }

  List<GuitarSongsImportItem> _visibleItems() {
    final result = _scanResult;

    if (result == null) {
      return const [];
    }

    final query = _search.toLowerCase().trim();

    return result.items.where((item) {
      if (!_showNeedsReview && item.needsReview) {
        return false;
      }

      if (query.isEmpty) {
        return true;
      }

      return item.song.title.toLowerCase().contains(query) ||
          item.song.artist.toLowerCase().contains(query);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final result = _scanResult;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Import Guitar Songs',
        ),
      ),
      body: result == null
          ? _buildStartScreen(context)
          : _buildResultsScreen(
              context,
              result,
            ),
    );
  }

  Widget _buildStartScreen(BuildContext context) {
    final progress =
        _totalSongs <= 0 ? null : (_scannedSongs / _totalSongs).clamp(0.0, 1.0);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Icon(
                  Icons.library_music,
                  size: 64,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  'Guitar Songs Backup Import',
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Choose a .gs3 backup. The app will '
                  'scan its song catalog and automatically '
                  'select high-confidence Praise and '
                  'Worship songs.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _scanning ? null : _chooseAndScan,
                  icon: const Icon(
                    Icons.folder_open,
                  ),
                  label: const Text(
                    'Choose .gs3 backup',
                  ),
                ),
                if (_scanning) ...[
                  const SizedBox(height: 20),
                  LinearProgressIndicator(
                    value: progress,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _totalSongs <= 0
                        ? 'Extracting Guitar Songs database...'
                        : 'Scanning $_scannedSongs '
                            'of $_totalSongs songs...',
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'The worship detector is an assistant, '
              'not a perfect authority. Review the '
              'selected songs before importing them.',
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildResultsScreen(
    BuildContext context,
    GuitarSongsScanResult result,
  ) {
    final visibleItems = _visibleItems();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    result.fileName,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Chip(
                        label: Text(
                          'Scanned: '
                          '${result.totalSongs}',
                        ),
                      ),
                      Chip(
                        label: Text(
                          'High confidence: '
                          '${result.highConfidenceCount}',
                        ),
                      ),
                      Chip(
                        label: Text(
                          'Needs review: '
                          '${result.needsReviewCount}',
                        ),
                      ),
                      Chip(
                        avatar: const Icon(Icons.check),
                        label: Text(
                          'Selected: '
                          '${result.selectedCount}',
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _searchController,
                    decoration: const InputDecoration(
                      labelText: 'Search detected songs',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (value) {
                      setState(() {
                        _search = value;
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Show songs that need review',
                    ),
                    subtitle: const Text(
                      'These matches have lower confidence.',
                    ),
                    value: _showNeedsReview,
                    onChanged: (value) {
                      setState(() {
                        _showNeedsReview = value;
                      });
                    },
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _selectHighConfidence,
                        icon: const Icon(
                          Icons.auto_awesome,
                        ),
                        label: const Text(
                          'Select high confidence',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _clearSelection,
                        icon: const Icon(
                          Icons.clear_all,
                        ),
                        label: const Text(
                          'Clear selection',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _scanning ? null : _chooseAndScan,
                        icon: const Icon(
                          Icons.folder_open,
                        ),
                        label: const Text(
                          'Choose another file',
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: visibleItems.isEmpty
              ? const Center(
                  child: Text(
                    'No matching songs found.',
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(
                    16,
                    0,
                    16,
                    100,
                  ),
                  itemCount: visibleItems.length,
                  itemBuilder: (context, index) {
                    final item = visibleItems[index];

                    return Card(
                      child: CheckboxListTile(
                        value: item.isSelected,
                        onChanged: (value) {
                          setState(() {
                            item.isSelected = value ?? false;
                          });
                        },
                        title: Text(
                          item.song.title,
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (item.song.artist.isNotEmpty)
                              Text(item.song.artist),
                            const SizedBox(height: 3),
                            Text(
                              item.isHighConfidence
                                  ? 'High confidence • '
                                      'Score ${item.score}'
                                  : 'Needs review • '
                                      'Score ${item.score}',
                            ),
                            if (item.reasons.isNotEmpty)
                              Text(
                                item.reasons.join(' • '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ],
                        ),
                        secondary: item.isFavorite
                            ? const Icon(
                                Icons.star,
                                color: Colors.amber,
                              )
                            : Icon(
                                item.isHighConfidence
                                    ? Icons.verified
                                    : Icons.help_outline,
                              ),
                        isThreeLine: true,
                      ),
                    );
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _importing || result.selectedCount == 0
                    ? null
                    : _importSelected,
                icon: _importing
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                        ),
                      )
                    : const Icon(Icons.download),
                label: Text(
                  _importing
                      ? 'Importing songs...'
                      : 'Import '
                          '${result.selectedCount} '
                          'selected songs',
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
