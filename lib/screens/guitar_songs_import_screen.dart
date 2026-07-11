import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_store.dart';
import '../core/guitar_songs_import_service.dart';
import '../core/worship_song_quality_service.dart';
import '../models/song.dart';

class GuitarSongsImportScreen extends StatefulWidget {
  const GuitarSongsImportScreen({super.key});

  @override
  State<GuitarSongsImportScreen> createState() =>
      _GuitarSongsImportScreenState();
}

class _GuitarSongsImportScreenState extends State<GuitarSongsImportScreen> {
  static const int _importBatchSize = 50;

  final GuitarSongsImportService _importService = GuitarSongsImportService();
  final TextEditingController _searchController = TextEditingController();

  GuitarSongsScanResult? _scanResult;

  bool _scanning = false;
  bool _importing = false;
  bool _cancelRequested = false;
  bool _showNeedsReview = true;
  bool _showDuplicates = false;

  int _scannedSongs = 0;
  int _totalSongs = 0;
  int _importedSongs = 0;
  int _importTotal = 0;

  String _search = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _chooseAndScan() async {
    if (_scanning || _importing) return;

    FocusManager.instance.primaryFocus?.unfocus();

    setState(() {
      _scanning = true;
      _cancelRequested = false;
      _scanResult = null;
      _scannedSongs = 0;
      _totalSongs = 0;
      _importedSongs = 0;
      _importTotal = 0;
      _search = '';
      _searchController.clear();
    });

    try {
      final result = await _importService.pickAndScan(
        shouldCancel: () => _cancelRequested || !mounted,
        onProgress: (scanned, total) {
          if (!mounted) return;
          setState(() {
            _scannedSongs = scanned;
            _totalSongs = total;
          });
        },
      );

      if (_cancelRequested) {
        return;
      }

      if (result == null || !mounted) return;

      final existingSongs = context.read<AppStore>().songs;
      for (final item in result.items) {
        if (_isExactDuplicate(item.song, existingSongs)) {
          item.isSelected = false;
        }
      }

      setState(() {
        _scanResult = result;
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to read the .gs3 backup: $error')),
      );
    } finally {
      if (mounted) {
        setState(() => _scanning = false);
      }
    }
  }

  Future<void> _importSelected() async {
    final result = _scanResult;
    if (result == null || _importing) return;

    FocusManager.instance.primaryFocus?.unfocus();

    final initialExistingSongs = context.read<AppStore>().songs;
    final selectedCount =
        _selectedNonDuplicateCount(result, initialExistingSongs);

    if (selectedCount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Select at least one non-duplicate song to import.'),
        ),
      );
      return;
    }

    setState(() {
      _importing = true;
      _cancelRequested = false;
      _importedSongs = 0;
      _importTotal = selectedCount;
    });

    var acceptedTotal = 0;
    var skippedDuplicateTotal = 0;
    var skippedNonWorshipTotal = 0;
    var incompleteLyricsTotal = 0;
    var sanitizedTimingTotal = 0;

    try {
      final store = context.read<AppStore>();
      final batch = <WorshipSong>[];

      Future<void> flushBatch() async {
        if (_cancelRequested || batch.isEmpty) return;

        final currentBatch = List<WorshipSong>.from(batch);
        batch.clear();

        final report = await store.mergeImport(
          songs: currentBatch,
          lineups: const [],
        );

        acceptedTotal += report.acceptedSongs;
        skippedDuplicateTotal += report.skippedDuplicates;
        skippedNonWorshipTotal += report.skippedNonWorship;
        incompleteLyricsTotal += report.incompleteLyrics;
        sanitizedTimingTotal += report.sanitizedTiming;

        if (!mounted) return;
        setState(() {
          _importedSongs += currentBatch.length;
        });

        // Yield to Android/iOS UI thread so large imports do not freeze/crash.
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }

      for (final item in result.items) {
        if (_cancelRequested) break;
        if (!item.isSelected) continue;
        if (_isExactDuplicate(item.song, store.songs)) continue;

        batch.add(item.song);
        if (batch.length >= _importBatchSize) {
          await flushBatch();
          // Let Android/iOS process touches and back/cancel events.
          await Future<void>.delayed(const Duration(milliseconds: 12));
        }
      }

      await flushBatch();

      if (!mounted) return;

      if (!_cancelRequested) {
        for (final item in result.items) {
          item.isSelected = false;
        }
      }

      setState(() {
        _importedSongs = _cancelRequested ? _importedSongs : _importTotal;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _cancelRequested
                ? 'Import cancelled. Imported $acceptedTotal song(s) before stopping.'
                : 'Import done: $acceptedTotal accepted, '
                    '$skippedDuplicateTotal duplicate(s) skipped, '
                    '$skippedNonWorshipTotal non-worship skipped, '
                    '$incompleteLyricsTotal need lyric review, '
                    '$sanitizedTimingTotal timing cleared.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Song import failed: $error')),
      );
    } finally {
      if (mounted) {
        setState(() => _importing = false);
      }
    }
  }

  void _selectHighConfidence(List<WorshipSong> existingSongs) {
    final result = _scanResult;
    if (result == null) return;

    setState(() {
      for (final item in result.items) {
        item.isSelected = item.isHighConfidence &&
            !_isExactDuplicate(item.song, existingSongs);
      }
    });
  }

  void _clearSelection() {
    final result = _scanResult;
    if (result == null) return;

    setState(() {
      for (final item in result.items) {
        item.isSelected = false;
      }
    });
  }

  void _selectOwnerReview(List<WorshipSong> existingSongs) {
    final result = _scanResult;
    if (result == null) return;

    setState(() {
      for (final item in result.items) {
        item.isSelected = _needsOwnerReview(item.song, existingSongs) &&
            !_isExactDuplicate(item.song, existingSongs);
      }
    });
  }

  List<GuitarSongsImportItem> _visibleItems(List<WorshipSong> existingSongs) {
    final result = _scanResult;
    if (result == null) return const [];

    final query = _search.toLowerCase().trim();

    return result.items.where((item) {
      final exactDuplicate = _isExactDuplicate(item.song, existingSongs);

      if (!_showDuplicates && exactDuplicate) return false;

      if (!_showNeedsReview &&
          (item.needsReview || _needsOwnerReview(item.song, existingSongs))) {
        return false;
      }

      if (query.isEmpty) return true;

      return item.song.title.toLowerCase().contains(query) ||
          item.song.artist.toLowerCase().contains(query) ||
          item.reasons.join(' ').toLowerCase().contains(query);
    }).toList();
  }

  bool _isExactDuplicate(
    WorshipSong song,
    List<WorshipSong> existingSongs,
  ) {
    return existingSongs.any(
      (existing) =>
          WorshipSongQualityService.hasSameTitleAndArtist(song, existing) &&
          WorshipSongQualityService.isSameArrangement(song, existing),
    );
  }

  bool _needsOwnerReview(
    WorshipSong song,
    List<WorshipSong> existingSongs,
  ) {
    return existingSongs.any((existing) {
      final sameTitle = WorshipSongQualityService.canonicalTitle(song.title) ==
          WorshipSongQualityService.canonicalTitle(existing.title);
      if (!sameTitle) return false;

      final sameArtist =
          WorshipSongQualityService.canonicalArtist(song.artist) ==
              WorshipSongQualityService.canonicalArtist(existing.artist);

      if (!sameArtist) return true;

      return !WorshipSongQualityService.isSameArrangement(song, existing);
    });
  }

  int _selectedNonDuplicateCount(
    GuitarSongsScanResult result,
    List<WorshipSong> existingSongs,
  ) {
    return result.items
        .where((item) => item.isSelected)
        .where((item) => !_isExactDuplicate(item.song, existingSongs))
        .length;
  }

  int _exactDuplicateCount(
    GuitarSongsScanResult result,
    List<WorshipSong> existingSongs,
  ) {
    return result.items
        .where((item) => _isExactDuplicate(item.song, existingSongs))
        .length;
  }

  int _ownerReviewCount(
    GuitarSongsScanResult result,
    List<WorshipSong> existingSongs,
  ) {
    return result.items
        .where((item) => _needsOwnerReview(item.song, existingSongs))
        .where((item) => !_isExactDuplicate(item.song, existingSongs))
        .length;
  }

  @override
  Widget build(BuildContext context) {
    final result = _scanResult;
    final existingSongs = context.watch<AppStore>().songs;

    return WillPopScope(
      onWillPop: () async {
        if (_scanning || _importing) {
          setState(() => _cancelRequested = true);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Cancelling import task...')),
          );
          return false;
        }
        return true;
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          leading: IconButton(
            tooltip: _scanning || _importing ? 'Cancel' : 'Back',
            icon:
                Icon(_scanning || _importing ? Icons.close : Icons.arrow_back),
            onPressed: () {
              if (_scanning || _importing) {
                setState(() => _cancelRequested = true);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Cancelling import task...')),
                );
                return;
              }
              Navigator.of(context).maybePop();
            },
          ),
          title: const Text('Import Guitar Songs'),
        ),
        body: result == null
            ? _buildStartScreen(context)
            : _buildResultsScreen(context, result, existingSongs),
      ),
    );
  }

  Widget _buildStartScreen(BuildContext context) {
    final progress =
        _totalSongs <= 0 ? null : (_scannedSongs / _totalSongs).clamp(0.0, 1.0);

    return SafeArea(
      child: ListView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                children: [
                  Icon(
                    Icons.library_music,
                    size: 54,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Guitar Songs Backup Import',
                    style: Theme.of(context).textTheme.titleLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Choose a .gs3 backup. The app scans for praise and worship songs, blocks exact duplicates, and marks possible alternate arrangements for owner review.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _scanning ? null : _chooseAndScan,
                    icon: const Icon(Icons.folder_open),
                    label: const Text('Choose .gs3 backup'),
                  ),
                  if (_scanning) ...[
                    const SizedBox(height: 16),
                    LinearProgressIndicator(value: progress),
                    const SizedBox(height: 10),
                    Text(
                      _totalSongs <= 0
                          ? 'Extracting Guitar Songs database...'
                          : 'Scanning $_scannedSongs of $_totalSongs songs...',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => setState(() => _cancelRequested = true),
                      icon: const Icon(Icons.close),
                      label: const Text('Cancel scan'),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(14),
              child: Text(
                'Review before importing. Same title + same artist/ministry + same lyrics is blocked. Same title with different artist/ministry or different arrangement is marked for owner review.',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultsScreen(
    BuildContext context,
    GuitarSongsScanResult result,
    List<WorshipSong> existingSongs,
  ) {
    final visibleItems = _visibleItems(existingSongs);
    final selectedCount = _selectedNonDuplicateCount(result, existingSongs);

    return SafeArea(
      top: false,
      child: Column(
        children: [
          Expanded(
            child: CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                  sliver: SliverToBoxAdapter(
                    child: _buildResultsSummaryCard(
                      context,
                      result,
                      existingSongs,
                    ),
                  ),
                ),
                if (visibleItems.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: Text('No matching songs found.')),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => _buildSongImportTile(
                          context,
                          visibleItems[index],
                          existingSongs,
                        ),
                        childCount: visibleItems.length,
                      ),
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 10)),
              ],
            ),
          ),
          _buildImportBottomBar(selectedCount: selectedCount),
        ],
      ),
    );
  }

  Widget _buildResultsSummaryCard(
    BuildContext context,
    GuitarSongsScanResult result,
    List<WorshipSong> existingSongs,
  ) {
    final duplicateCount = _exactDuplicateCount(result, existingSongs);
    final ownerReviewCount = _ownerReviewCount(result, existingSongs);
    final selectedCount = _selectedNonDuplicateCount(result, existingSongs);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              result.fileName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _countChip('Scanned', result.totalSongs),
                _countChip('Detected worship', result.items.length),
                _countChip('High', result.highConfidenceCount),
                _countChip(
                    'Review', result.needsReviewCount + ownerReviewCount),
                _countChip('Duplicate', duplicateCount),
                Chip(
                  avatar: const Icon(Icons.check, size: 16),
                  visualDensity: VisualDensity.compact,
                  label: Text('Selected: $selectedCount'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Search detected songs',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (value) => setState(() => _search = value),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                FilterChip(
                  visualDensity: VisualDensity.compact,
                  label: const Text('Needs review'),
                  selected: _showNeedsReview,
                  onSelected: (value) =>
                      setState(() => _showNeedsReview = value),
                ),
                FilterChip(
                  visualDensity: VisualDensity.compact,
                  label: const Text('Show duplicates'),
                  selected: _showDuplicates,
                  onSelected: (value) =>
                      setState(() => _showDuplicates = value),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _selectHighConfidence(existingSongs),
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('Select high confidence'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _selectOwnerReview(existingSongs),
                  icon: const Icon(Icons.rule),
                  label: const Text('Select owner review'),
                ),
                OutlinedButton.icon(
                  onPressed: _clearSelection,
                  icon: const Icon(Icons.clear_all),
                  label: const Text('Clear'),
                ),
                OutlinedButton.icon(
                  onPressed: _scanning || _importing ? null : _chooseAndScan,
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Change file'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _countChip(String label, int value) {
    return Chip(
      visualDensity: VisualDensity.compact,
      label: Text('$label: $value'),
    );
  }

  Widget _buildSongImportTile(
    BuildContext context,
    GuitarSongsImportItem item,
    List<WorshipSong> existingSongs,
  ) {
    final exactDuplicate = _isExactDuplicate(item.song, existingSongs);
    final ownerReview = _needsOwnerReview(item.song, existingSongs);
    final selected = exactDuplicate ? false : item.isSelected;

    final status = exactDuplicate
        ? 'Blocked duplicate • Already in library'
        : ownerReview
            ? 'Owner review • Same title or alternate arrangement'
            : item.isHighConfidence
                ? 'High confidence • Score ${item.score}'
                : 'Needs review • Score ${item.score}';

    final icon = exactDuplicate
        ? Icons.block
        : ownerReview
            ? Icons.rule
            : item.isHighConfidence
                ? Icons.verified
                : Icons.help_outline;

    return Card(
      child: CheckboxListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        value: selected,
        onChanged: exactDuplicate || _importing
            ? null
            : (value) => setState(() => item.isSelected = value ?? false),
        title: Text(
          item.song.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (item.song.artist.isNotEmpty)
              Text(
                item.song.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            const SizedBox(height: 2),
            Text(status),
            if (item.reasons.isNotEmpty)
              Text(
                item.reasons.join(' • '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        secondary: Icon(icon),
        isThreeLine: true,
      ),
    );
  }

  Widget _buildImportBottomBar({required int selectedCount}) {
    final progress = _importTotal <= 0
        ? null
        : (_importedSongs / _importTotal).clamp(0.0, 1.0);

    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          border: Border(
            top:
                BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_importing) ...[
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 6),
              Text(
                'Importing $_importedSongs of $_importTotal selected song(s)...',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
            ],
            if (_importing)
              OutlinedButton.icon(
                onPressed: () => setState(() => _cancelRequested = true),
                icon: const Icon(Icons.close),
                label: const Text('Cancel import'),
              ),
            const SizedBox(height: 6),
            FilledButton.icon(
              onPressed:
                  _importing || selectedCount == 0 ? null : _importSelected,
              icon: _importing
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.download),
              label: Text(
                _importing
                    ? 'Importing safely...'
                    : 'Import $selectedCount selected song${selectedCount == 1 ? '' : 's'}',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
