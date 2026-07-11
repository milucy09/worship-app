import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../core/app_store.dart';
import '../core/settings_controller.dart';
import '../models/lineup.dart';
import '../models/song.dart';
import '../services/team_live_sync_service.dart';
import 'live_lineup_player_screen.dart';
import 'song_detail_screen.dart';
import 'song_editor_screen.dart';
import 'team_live_join_screen.dart';
import '../models/team_live_session.dart';

class LineupsScreen extends StatelessWidget {
  const LineupsScreen({super.key});

  String _initialKeyForLineup({
    required BuildContext context,
    required WorshipLineup lineup,
  }) {
    if (lineup.entries.isEmpty) {
      return 'C';
    }

    final store = context.read<AppStore>();
    final firstEntry = lineup.entries.first;
    final firstSong = store.songByUid(firstEntry.songUid);

    if (firstEntry.keyOverride.trim().isNotEmpty) {
      return firstEntry.keyOverride;
    }

    return firstSong?.originalKey ?? 'C';
  }

  void _openLiveLineup(
    BuildContext context,
    WorshipLineup lineup,
  ) {
    if (lineup.entries.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add songs first before opening live mode.'),
        ),
      );
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LiveLineupPlayerScreen(
          lineup: lineup,
        ),
      ),
    );
  }

  Future<void> _startTeamLive(
    BuildContext context,
    WorshipLineup lineup,
  ) async {
    if (lineup.entries.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add songs first before starting Team Live.'),
        ),
      );
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    try {
      final settings = context.read<SettingsController>();
      final store = context.read<AppStore>();
      final syncService = TeamLiveSyncService();

      final entriesSnapshot = lineup.entries
          .map(
            (entry) => TeamLiveLineupEntrySnapshot(
              songUid: entry.songUid,
              leader: entry.leader,
              keyOverride: entry.keyOverride,
            ),
          )
          .toList();

      final songsSnapshot = <TeamLiveSongSnapshot>[];

      for (final entry in lineup.entries) {
        final song = store.songByUid(entry.songUid);

        if (song == null) {
          continue;
        }

        songsSnapshot.add(
          TeamLiveSongSnapshot(
            uid: song.uid,
            title: song.title,
            artist: song.artist,
            originalKey: song.originalKey,
            content: song.content,
          ),
        );
      }

      if (songsSnapshot.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Unable to start Team Live. No songs found.'),
          ),
        );
        return;
      }

      messenger.showSnackBar(
        const SnackBar(
          content: Text('Starting Team Live session...'),
          duration: Duration(seconds: 1),
        ),
      );

      final session = await syncService.createSession(
        lineupUid: lineup.uid,
        lineupName: lineup.name,
        leaderName: 'Leader',
        currentIndex: 0,
        liveKey: _initialKeyForLineup(
          context: context,
          lineup: lineup,
        ),
        viewMode: 'lyricsAndChords',
        fontSize: settings.fontSize,
        focusLiveMode: true,
        entriesSnapshot: entriesSnapshot,
        songsSnapshot: songsSnapshot,
      );

      if (!context.mounted) return;

      navigator.push(
        MaterialPageRoute(
          builder: (_) => LiveLineupPlayerScreen(
            lineup: lineup,
            teamLiveSessionCode: session.sessionCode,
            isTeamLiveLeader: true,
          ),
        ),
      );
    } catch (error) {
      if (!context.mounted) return;

      messenger.showSnackBar(
        SnackBar(
          content: Text('Unable to start Team Live: $error'),
        ),
      );
    }
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WorshipLineup lineup,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Delete lineup?'),
          content: Text('Delete “${lineup.name}”?'),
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
      await context.read<AppStore>().deleteLineup(lineup);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();

    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Row(
                  children: [
                    Icon(
                      Icons.groups_2_outlined,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'Team Live Sync',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const TeamLiveJoinScreen(),
                          ),
                        );
                      },
                      icon: const Icon(Icons.login),
                      label: const Text('Join'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: store.lineups.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Text(
                        'Create a praise-and-worship lineup, arrange the songs in order, and assign each song leader and live key.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                    itemCount: store.lineups.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final lineup = store.lineups[index];

                      return Card(
                        child: ListTile(
                          contentPadding: const EdgeInsets.all(16),
                          leading: const CircleAvatar(
                            child: Icon(Icons.church),
                          ),
                          title: Text(
                            lineup.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            '${DateFormat.yMMMd().format(lineup.serviceDate)} • '
                            '${lineup.entries.length} '
                            'song${lineup.entries.length == 1 ? '' : 's'}',
                          ),
                          trailing: PopupMenuButton<String>(
                            onSelected: (value) async {
                              if (value == 'live') {
                                _openLiveLineup(context, lineup);
                              }

                              if (value == 'team_live') {
                                await _startTeamLive(context, lineup);
                              }

                              if (value == 'edit') {
                                await Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => LineupEditorScreen(
                                      lineup: lineup,
                                    ),
                                  ),
                                );
                              }

                              if (value == 'delete') {
                                await _confirmDelete(context, lineup);
                              }
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'live',
                                child: Text('Open live mode'),
                              ),
                              PopupMenuItem(
                                value: 'team_live',
                                child: Text('Start Team Live'),
                              ),
                              PopupMenuDivider(),
                              PopupMenuItem(
                                value: 'edit',
                                child: Text('Edit lineup'),
                              ),
                              PopupMenuItem(
                                value: 'delete',
                                child: Text('Delete'),
                              ),
                            ],
                          ),
                          onTap: () {
                            _openLiveLineup(context, lineup);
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
              builder: (_) => const LineupEditorScreen(),
            ),
          );
        },
        icon: const Icon(Icons.playlist_add),
        label: const Text('New lineup'),
      ),
    );
  }
}

class LineupEditorScreen extends StatefulWidget {
  const LineupEditorScreen({
    super.key,
    this.lineup,
  });

  final WorshipLineup? lineup;

  @override
  State<LineupEditorScreen> createState() => _LineupEditorScreenState();
}

class _LineupEditorScreenState extends State<LineupEditorScreen> {
  static const List<String> _keys = [
    'C',
    'C#',
    'Db',
    'D',
    'D#',
    'Eb',
    'E',
    'F',
    'F#',
    'Gb',
    'G',
    'G#',
    'Ab',
    'A',
    'A#',
    'Bb',
    'B',
  ];

  late final TextEditingController _name;
  late final TextEditingController _notes;

  late DateTime _date;
  late List<LineupEntry> _entries;

  bool _saving = false;

  @override
  void initState() {
    super.initState();

    _name = TextEditingController(
      text: widget.lineup?.name ?? 'Sunday Worship',
    );

    _notes = TextEditingController(
      text: widget.lineup?.notes ?? '',
    );

    _date = widget.lineup?.serviceDate ?? DateTime.now();

    _entries = List<LineupEntry>.from(
      widget.lineup?.entries ?? const <LineupEntry>[],
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final value = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime.now().subtract(
        const Duration(days: 3650),
      ),
      lastDate: DateTime.now().add(
        const Duration(days: 3650),
      ),
    );

    if (value != null) {
      setState(() {
        _date = value;
      });
    }
  }

  Future<WorshipSong?> _pickSongFromLibrary({
    required String title,
    String? currentSongUid,
  }) async {
    final store = context.read<AppStore>();

    return showModalBottomSheet<WorshipSong>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) {
        var query = '';

        return StatefulBuilder(
          builder: (context, setSheetState) {
            final search = query.toLowerCase().trim();
            final filteredSongs = store.songs.where((song) {
              if (search.isEmpty) {
                return true;
              }

              return song.title.toLowerCase().contains(search) ||
                  song.artist.toLowerCase().contains(search) ||
                  song.originalKey.toLowerCase().contains(search) ||
                  song.tags.join(' ').toLowerCase().contains(search);
            }).toList()
              ..sort(
                (a, b) => a.title.toLowerCase().compareTo(
                      b.title.toLowerCase(),
                    ),
              );

            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom,
              ),
              child: DraggableScrollableSheet(
                expand: false,
                initialChildSize: 0.88,
                minChildSize: 0.50,
                maxChildSize: 0.96,
                builder: (context, scrollController) {
                  return Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    title,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(fontWeight: FontWeight.w900),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Close',
                                  onPressed: () => Navigator.pop(context),
                                  icon: const Icon(Icons.close),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              autofocus: true,
                              decoration: const InputDecoration(
                                labelText: 'Search song title, artist, or key',
                                prefixIcon: Icon(Icons.search),
                              ),
                              onChanged: (value) {
                                setSheetState(() {
                                  query = value;
                                });
                              },
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: filteredSongs.isEmpty
                            ? const Center(
                                child: Text('No songs found.'),
                              )
                            : ListView.builder(
                                controller: scrollController,
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                itemCount: filteredSongs.length,
                                itemBuilder: (context, index) {
                                  final song = filteredSongs[index];
                                  final isCurrent = song.uid == currentSongUid;

                                  final alreadyAdded = _entries.any(
                                    (entry) =>
                                        entry.songUid == song.uid && !isCurrent,
                                  );

                                  return ListTile(
                                    enabled: !alreadyAdded && !isCurrent,
                                    leading: CircleAvatar(
                                      child: Text(song.originalKey),
                                    ),
                                    title: Text(
                                      song.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      song.artist.isEmpty
                                          ? 'Unknown artist / ministry'
                                          : song.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    trailing: isCurrent
                                        ? const Chip(
                                            label: Text('Current'),
                                          )
                                        : alreadyAdded
                                            ? const Chip(
                                                label: Text('Added'),
                                              )
                                            : const Icon(
                                                Icons.check_circle_outline),
                                    onTap: alreadyAdded || isCurrent
                                        ? null
                                        : () {
                                            Navigator.pop(context, song);
                                          },
                                  );
                                },
                              ),
                      ),
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _addSong() async {
    final selectedSong = await _pickSongFromLibrary(
      title: 'Add song to lineup',
    );

    if (selectedSong == null) {
      return;
    }

    setState(() {
      _entries.add(
        LineupEntry(
          songUid: selectedSong.uid,
          keyOverride: selectedSong.originalKey,
        ),
      );
    });
  }

  Future<void> _editEntry({
    required int index,
    required LineupEntry entry,
    required WorshipSong? song,
  }) async {
    final leaderController = TextEditingController(text: entry.leader);
    var selectedSong =
        song ?? context.read<AppStore>().songByUid(entry.songUid);
    var selectedSongUid = entry.songUid;
    var selectedKey = entry.keyOverride.isEmpty
        ? selectedSong?.originalKey ?? 'C'
        : entry.keyOverride;

    final updatedEntry = await showDialog<LineupEntry>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final selectedTitle = selectedSong?.title ?? 'Missing song';
            final selectedArtist = selectedSong?.artist.trim() ?? '';

            return AlertDialog(
              title: const Text('Edit lineup song'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: Theme.of(context).dividerColor,
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.music_note_outlined),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  selectedTitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  selectedArtist.isEmpty
                                      ? 'Unknown artist / ministry'
                                      : selectedArtist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              final replacement = await _pickSongFromLibrary(
                                title: 'Change song in lineup',
                                currentSongUid: selectedSongUid,
                              );

                              if (replacement == null) {
                                return;
                              }

                              setDialogState(() {
                                selectedSong = replacement;
                                selectedSongUid = replacement.uid;
                                selectedKey = replacement.originalKey;
                              });
                            },
                            icon: const Icon(Icons.swap_horiz),
                            label: const Text('Change song'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.tonalIcon(
                            onPressed: selectedSong == null
                                ? null
                                : () async {
                                    await Navigator.of(context)
                                        .push<WorshipSong>(
                                      MaterialPageRoute(
                                        builder: (_) => SongEditorScreen(
                                          song: selectedSong,
                                        ),
                                      ),
                                    );

                                    if (!context.mounted) return;

                                    final refreshed = context
                                        .read<AppStore>()
                                        .songByUid(selectedSongUid);

                                    if (refreshed != null) {
                                      setDialogState(() {
                                        selectedSong = refreshed;
                                        selectedKey = selectedKey.isEmpty
                                            ? refreshed.originalKey
                                            : selectedKey;
                                      });
                                    }
                                  },
                            icon: const Icon(Icons.edit_note),
                            label: const Text('Edit lyrics/chords'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: leaderController,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: 'Song leader',
                        prefixIcon: Icon(Icons.person_outline),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: selectedKey,
                      decoration: const InputDecoration(
                        labelText: 'Live key',
                        prefixIcon: Icon(Icons.music_note),
                      ),
                      items: _keys
                          .map(
                            (key) => DropdownMenuItem(
                              value: key,
                              child: Text(key),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value == null) return;

                        setDialogState(() {
                          selectedKey = value;
                        });
                      },
                    ),
                    if (selectedSong != null) ...[
                      const SizedBox(height: 10),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Original key: ${selectedSong!.originalKey}',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () {
                    Navigator.pop(dialogContext);
                  },
                  child: const Text('Cancel'),
                ),
                FilledButton.icon(
                  onPressed: () {
                    Navigator.pop(
                      dialogContext,
                      LineupEntry(
                        songUid: selectedSongUid,
                        leader: leaderController.text.trim(),
                        keyOverride: selectedKey,
                      ),
                    );
                  },
                  icon: const Icon(Icons.save),
                  label: const Text('Apply'),
                ),
              ],
            );
          },
        );
      },
    );

    leaderController.dispose();

    if (updatedEntry == null) {
      return;
    }

    setState(() {
      _entries[index] = updatedEntry;
    });
  }

  void _removeEntry(int index) {
    setState(() {
      _entries.removeAt(index);
    });
  }

  void _moveEntryUp(int index) {
    if (index <= 0) return;

    setState(() {
      final item = _entries.removeAt(index);
      _entries.insert(index - 1, item);
    });
  }

  void _moveEntryDown(int index) {
    if (index >= _entries.length - 1) return;

    setState(() {
      final item = _entries.removeAt(index);
      _entries.insert(index + 1, item);
    });
  }

  void _reorderEntries(int oldIndex, int newIndex) {
    setState(() {
      if (newIndex > oldIndex) {
        newIndex -= 1;
      }

      final item = _entries.removeAt(oldIndex);
      _entries.insert(newIndex, item);
    });
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter a lineup name.'),
        ),
      );
      return;
    }

    setState(() {
      _saving = true;
    });

    try {
      final store = context.read<AppStore>();

      final lineup = WorshipLineup(
        uid: widget.lineup?.uid ?? store.newUid(),
        name: _name.text.trim(),
        serviceDate: _date,
        notes: _notes.text.trim(),
        entries: List<LineupEntry>.from(_entries),
      );

      await store.saveLineup(lineup);

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Lineup saved.'),
        ),
      );

      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to save lineup: $error'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  Widget _buildEntryCard({
    required BuildContext context,
    required int index,
    required LineupEntry entry,
    required WorshipSong? song,
  }) {
    final title = song?.title ?? 'Missing song';
    final artist = song?.artist ?? '';

    final liveKey = entry.keyOverride.isEmpty
        ? song?.originalKey ?? 'C'
        : entry.keyOverride;

    final leader = entry.leader.trim();

    return ReorderableDelayedDragStartListener(
      key: ValueKey(entry.songUid),
      index: index,
      child: Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          contentPadding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
          leading: CircleAvatar(
            radius: 16,
            child: Text('${index + 1}'),
          ),
          title: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            [
              if (artist.isNotEmpty) artist,
              'Live key: $liveKey',
              if (leader.isNotEmpty) 'Leader: $leader',
              'Long press card to drag',
            ].join(' • '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'move_up') {
                _moveEntryUp(index);
              }

              if (value == 'move_down') {
                _moveEntryDown(index);
              }

              if (value == 'edit') {
                _editEntry(
                  index: index,
                  entry: entry,
                  song: song,
                );
              }

              if (value == 'open' && song != null) {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SongDetailScreen(
                      songUid: song.uid,
                      initialKey: liveKey,
                      isLiveMode: true,
                    ),
                  ),
                );
              }

              if (value == 'edit_content' && song != null) {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SongEditorScreen(song: song),
                  ),
                );
              }

              if (value == 'remove') {
                _removeEntry(index);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                enabled: index > 0,
                value: 'move_up',
                child: const Text('Move up'),
              ),
              PopupMenuItem(
                enabled: index < _entries.length - 1,
                value: 'move_down',
                child: const Text('Move down'),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'edit',
                child: Text('Edit song / leader / key'),
              ),
              const PopupMenuItem(
                value: 'open',
                child: Text('Open live song'),
              ),
              const PopupMenuItem(
                value: 'edit_content',
                child: Text('Edit lyrics/chords'),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: 'remove',
                child: Text('Remove from lineup'),
              ),
            ],
          ),
          onTap: () {
            _editEntry(
              index: index,
              entry: entry,
              song: song,
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.lineup == null ? 'New Lineup' : 'Edit Lineup',
        ),
        actions: [
          TextButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save),
            label: const Text('Save'),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(
                labelText: 'Lineup name',
                prefixIcon: Icon(Icons.queue_music),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_month),
                    label: Text(
                      DateFormat.yMMMd().format(_date),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton.tonalIcon(
                  onPressed: _addSong,
                  icon: const Icon(Icons.add),
                  label: const Text('Add song'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _notes,
              maxLines: 2,
              decoration: const InputDecoration(
                labelText: 'Service notes',
                prefixIcon: Icon(Icons.notes),
              ),
            ),
            const SizedBox(height: 12),
            if (_entries.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      const Icon(Icons.touch_app),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Long press any song card and drag it. You can also use Move up / Move down in the 3-dot menu.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (_entries.isNotEmpty) const SizedBox(height: 8),
            Expanded(
              child: _entries.isEmpty
                  ? const Center(
                      child: Text('Add songs to this lineup.'),
                    )
                  : ReorderableListView.builder(
                      buildDefaultDragHandles: false,
                      itemCount: _entries.length,
                      onReorder: _reorderEntries,
                      proxyDecorator: (child, index, animation) {
                        return Material(
                          elevation: 8,
                          color: Colors.transparent,
                          borderRadius: BorderRadius.circular(16),
                          child: child,
                        );
                      },
                      itemBuilder: (context, index) {
                        final entry = _entries[index];
                        final song = store.songByUid(entry.songUid);

                        return _buildEntryCard(
                          context: context,
                          index: index,
                          entry: entry,
                          song: song,
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
