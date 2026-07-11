import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_store.dart';
import '../core/chord_transposer.dart';
import '../core/settings_controller.dart';
import '../core/song_content_normalizer.dart';
import '../core/youtube_video_link_helper.dart';
import '../models/lineup.dart';
import '../models/song.dart';
import '../models/team_live_session.dart';
import '../services/team_live_sync_service.dart';
import '../widgets/zoomable_chord_sheet_view.dart';

enum _FollowerViewMode {
  lyricsAndChords,
  chordsOnly,
  keyProgression,
}

class TeamLiveFollowerScreen extends StatefulWidget {
  const TeamLiveFollowerScreen({
    super.key,
    required this.sessionCode,
  });

  final String sessionCode;

  @override
  State<TeamLiveFollowerScreen> createState() => _TeamLiveFollowerScreenState();
}

class _TeamLiveFollowerScreenState extends State<TeamLiveFollowerScreen> {
  final TeamLiveSyncService _syncService = TeamLiveSyncService();

  StreamSubscription<TeamLiveSession?>? _sessionSub;

  TeamLiveSession? _session;
  String? _error;
  bool _savingToDevice = false;

  @override
  void initState() {
    super.initState();

    _sessionSub = _syncService.watchSession(widget.sessionCode).listen(
      (session) {
        if (!mounted) return;

        setState(() {
          _session = session;
          _error = null;
        });
      },
      onError: (error) {
        if (!mounted) return;

        setState(() {
          _error = error.toString();
        });
      },
    );
  }

  @override
  void dispose() {
    _sessionSub?.cancel();
    super.dispose();
  }

  _FollowerViewMode _viewModeFromString(String value) {
    switch (value) {
      case 'chordsOnly':
        return _FollowerViewMode.chordsOnly;
      case 'keyProgression':
        return _FollowerViewMode.keyProgression;
      case 'lyricsAndChords':
      default:
        return _FollowerViewMode.lyricsAndChords;
    }
  }

  Future<void> _saveSnapshotToDevice(TeamLiveSession session) async {
    if (session.entriesSnapshot.isEmpty || session.songsSnapshot.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No Team Live snapshot available to save.'),
        ),
      );
      return;
    }

    setState(() {
      _savingToDevice = true;
    });

    try {
      final store = context.read<AppStore>();
      final now = DateTime.now();

      final savedSongUids = <String, String>{};

      for (final songSnapshot in session.songsSnapshot) {
        final snapshotUid = songSnapshot.uid.trim();

        if (snapshotUid.isEmpty) {
          continue;
        }

        final existingSong = store.songByUid(snapshotUid);

        final songToSave = existingSong == null
            ? WorshipSong(
                uid: snapshotUid,
                title: songSnapshot.title.trim().isEmpty
                    ? 'Untitled Song'
                    : songSnapshot.title.trim(),
                artist: songSnapshot.artist.trim(),
                originalKey: songSnapshot.originalKey.trim().isEmpty
                    ? 'C'
                    : songSnapshot.originalKey.trim(),
                bpm: 72,
                timeSignature: '4/4',
                content: SongContentNormalizer.normalize(
                  songSnapshot.content,
                ),
                tags: const ['team-live'],
                audioPath: null,
                createdAt: now,
                updatedAt: now,
              )
            : existingSong.copyWith(
                title: songSnapshot.title.trim().isEmpty
                    ? existingSong.title
                    : songSnapshot.title.trim(),
                artist: songSnapshot.artist.trim(),
                originalKey: songSnapshot.originalKey.trim().isEmpty
                    ? existingSong.originalKey
                    : songSnapshot.originalKey.trim(),
                content: SongContentNormalizer.normalize(
                  songSnapshot.content,
                ),
                tags: _mergeTags(
                  existingSong.tags,
                  'team-live',
                ),
                updatedAt: now,
              );

        await store.saveSong(songToSave);
        savedSongUids[snapshotUid] = songToSave.uid;
      }

      final savedEntries = <LineupEntry>[];

      for (final entrySnapshot in session.entriesSnapshot) {
        final savedSongUid = savedSongUids[entrySnapshot.songUid];

        if (savedSongUid == null) {
          continue;
        }

        savedEntries.add(
          LineupEntry(
            songUid: savedSongUid,
            leader: entrySnapshot.leader,
            keyOverride: entrySnapshot.keyOverride,
          ),
        );
      }

      if (savedEntries.isEmpty) {
        throw StateError('No songs were saved from this Team Live session.');
      }

      final savedLineup = WorshipLineup(
        uid: store.newUid(),
        name: _uniqueLineupName(
          store: store,
          baseName: session.lineupName,
        ),
        serviceDate: DateTime.now(),
        notes: 'Saved from Team Live code ${session.sessionCode}',
        entries: savedEntries,
      );

      await store.saveLineup(savedLineup);

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved "${savedLineup.name}" to this device.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to save Team Live lineup: $error'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _savingToDevice = false;
        });
      }
    }
  }

  List<String> _mergeTags(List<String> currentTags, String newTag) {
    final tags = <String>[];

    for (final tag in currentTags) {
      final cleaned = tag.trim();

      if (cleaned.isNotEmpty && !tags.contains(cleaned)) {
        tags.add(cleaned);
      }
    }

    if (!tags.contains(newTag)) {
      tags.add(newTag);
    }

    return tags;
  }

  String _uniqueLineupName({
    required AppStore store,
    required String baseName,
  }) {
    final cleanedBaseName =
        baseName.trim().isEmpty ? 'Team Live Lineup' : baseName.trim();

    final baseCopyName = '$cleanedBaseName - Team Live Copy';

    var candidate = baseCopyName;
    var counter = 2;

    while (store.lineups.any(
        (lineup) => lineup.name.toLowerCase() == candidate.toLowerCase())) {
      candidate = '$baseCopyName $counter';
      counter++;
    }

    return candidate;
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;

    if (_error != null) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Team Live'),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'Unable to follow Team Live:\n$_error',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    if (session == null) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Team Live'),
        ),
        body: const Center(
          child: CircularProgressIndicator(),
        ),
      );
    }

    if (!session.isActive) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Team Live Ended'),
        ),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'The leader ended this Team Live session.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    return _buildFollowerView(
      context: context,
      session: session,
    );
  }

  Widget _buildFollowerView({
    required BuildContext context,
    required TeamLiveSession session,
  }) {
    final settings = context.watch<SettingsController>();

    final entries = session.entriesSnapshot;
    final songsByUid = <String, TeamLiveSongSnapshot>{
      for (final song in session.songsSnapshot) song.uid: song,
    };

    if (entries.isEmpty || songsByUid.isEmpty) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('Team Live'),
        ),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'This Team Live session has no song snapshot. Ask the leader to start a new Team Live session.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    final safeIndex = session.currentIndex
        .clamp(
          0,
          entries.length - 1,
        )
        .toInt();

    final entry = entries[safeIndex];
    final song = songsByUid[entry.songUid];

    final songTitle = song?.title ?? 'Missing song';
    final originalKey = song?.originalKey ?? 'C';

    final liveKey = session.liveKey.trim().isEmpty
        ? entry.keyOverride.trim().isEmpty
            ? originalKey
            : entry.keyOverride
        : session.liveKey;

    final notes = settings.preferFlats
        ? ChordTransposer.flatNotes
        : ChordTransposer.sharpNotes;

    final normalizedContent = SongContentNormalizer.normalize(
      song?.content ?? '',
    );

    final lyricsOnlyContent =
        YoutubeVideoLinkHelper.removeMetadataLines(normalizedContent);

    final displayedContent = song == null
        ? ''
        : ChordTransposer.transposeText(
            lyricsOnlyContent,
            fromKey: originalKey,
            toKey: liveKey,
            preferFlats: settings.preferFlats,
          );

    final chordsOnlyContent = _extractChordsOnly(displayedContent);

    final keyChords = _buildMajorKeyChords(
      key: liveKey,
      notes: notes,
    );

    final progressionContent = _extractProgressionBySection(displayedContent);
    final viewMode = _viewModeFromString(session.viewMode);
    final fontSize = session.fontSize.clamp(10, 100).toDouble();

    return Scaffold(
      appBar: session.focusLiveMode
          ? null
          : AppBar(
              titleSpacing: 0,
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Team Live Follower'),
                  Text(
                    'Code: ${session.sessionCode}',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
              actions: [
                IconButton(
                  tooltip: 'Save Lineup to My Device',
                  onPressed: _savingToDevice
                      ? null
                      : () {
                          _saveSnapshotToDevice(session);
                        },
                  icon: _savingToDevice
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_done),
                ),
              ],
            ),
      body: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Material(
              elevation: 2,
              color: Theme.of(context).colorScheme.surface,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                child: Row(
                  children: [
                    Icon(
                      Icons.groups_2,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Following ${session.leaderName} • ${session.sessionCode}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      tooltip: 'Save Lineup to My Device',
                      onPressed: _savingToDevice
                          ? null
                          : () {
                              _saveSnapshotToDevice(session);
                            },
                      icon: _savingToDevice
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.download_done),
                    ),
                  ],
                ),
              ),
            ),
          ),
          _buildSongHeader(
            context: context,
            song: song,
            entry: entry,
            songIndex: safeIndex,
            liveKey: liveKey,
            totalSongs: entries.length,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
            child: _buildSmallViewLabel(
              context: context,
              viewMode: viewMode,
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 100),
              child: _buildSelectedView(
                context: context,
                viewMode: viewMode,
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
          _buildBottomInfo(
            context: context,
            songTitle: songTitle,
            currentIndex: safeIndex,
            totalSongs: entries.length,
          ),
        ],
      ),
    );
  }

  Widget _buildSongHeader({
    required BuildContext context,
    required TeamLiveSongSnapshot? song,
    required TeamLiveLineupEntrySnapshot entry,
    required int songIndex,
    required String liveKey,
    required int totalSongs,
  }) {
    final leader = entry.leader.trim();

    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        child: Row(
          children: [
            CircleAvatar(
              child: Text('${songIndex + 1}'),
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
                          fontWeight: FontWeight.w900,
                        ),
                  ),
                  Text(
                    [
                      if ((song?.artist ?? '').trim().isNotEmpty) song!.artist,
                      'Live key: $liveKey',
                      if (leader.isNotEmpty) 'Leader: $leader',
                      'Song ${songIndex + 1}/$totalSongs',
                    ].join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSmallViewLabel({
    required BuildContext context,
    required _FollowerViewMode viewMode,
  }) {
    final label = switch (viewMode) {
      _FollowerViewMode.lyricsAndChords => 'Lyrics + Chords',
      _FollowerViewMode.chordsOnly => 'Chords Only',
      _FollowerViewMode.keyProgression => 'Key + Progression',
    };

    final icon = switch (viewMode) {
      _FollowerViewMode.lyricsAndChords => Icons.library_music,
      _FollowerViewMode.chordsOnly => Icons.grid_view,
      _FollowerViewMode.keyProgression => Icons.account_tree_outlined,
    };

    return Chip(
      avatar: Icon(icon, size: 18),
      label: Text(label),
    );
  }

  Widget _buildSelectedView({
    required BuildContext context,
    required _FollowerViewMode viewMode,
    required String displayedContent,
    required String chordsOnlyContent,
    required SettingsController settings,
    required String liveKey,
    required List<String> keyChords,
    required String progressionContent,
    required double fontSize,
  }) {
    switch (viewMode) {
      case _FollowerViewMode.lyricsAndChords:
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
          minFontSize: 10,
          maxFontSize: 100,
          showControls: false,
          chordColor: settings.chordColor,
        );

      case _FollowerViewMode.chordsOnly:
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
          minFontSize: 10,
          maxFontSize: 100,
          showControls: false,
          chordColor: settings.chordColor,
        );

      case _FollowerViewMode.keyProgression:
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

  Widget _buildBottomInfo({
    required BuildContext context,
    required String songTitle,
    required int currentIndex,
    required int totalSongs,
  }) {
    return SafeArea(
      top: false,
      child: Material(
        elevation: 8,
        color: Theme.of(context).colorScheme.surface,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Text(
            '$songTitle ${currentIndex + 1}/$totalSongs',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
          ),
        ),
      ),
    );
  }

  String _removeYoutubeUrlLine(String content) {
    final pattern = RegExp(
      r'^\s*@youtube\s*:\s*\S+\s*\n?',
      caseSensitive: false,
      multiLine: true,
    );

    return content.replaceAll(pattern, '').trimLeft();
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
}
