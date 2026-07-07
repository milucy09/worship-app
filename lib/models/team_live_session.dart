import 'package:cloud_firestore/cloud_firestore.dart';

class TeamLiveLineupEntrySnapshot {
  const TeamLiveLineupEntrySnapshot({
    required this.songUid,
    this.leader = '',
    this.keyOverride = '',
  });

  final String songUid;
  final String leader;
  final String keyOverride;

  Map<String, Object?> toMap() {
    return {
      'songUid': songUid,
      'leader': leader,
      'keyOverride': keyOverride,
    };
  }

  factory TeamLiveLineupEntrySnapshot.fromMap(Map<String, dynamic> map) {
    return TeamLiveLineupEntrySnapshot(
      songUid: (map['songUid'] as String?) ?? '',
      leader: (map['leader'] as String?) ?? '',
      keyOverride: (map['keyOverride'] as String?) ?? '',
    );
  }
}

class TeamLiveSongSnapshot {
  const TeamLiveSongSnapshot({
    required this.uid,
    required this.title,
    required this.artist,
    required this.originalKey,
    required this.content,
  });

  final String uid;
  final String title;
  final String artist;
  final String originalKey;
  final String content;

  Map<String, Object?> toMap() {
    return {
      'uid': uid,
      'title': title,
      'artist': artist,
      'originalKey': originalKey,
      'content': content,
    };
  }

  factory TeamLiveSongSnapshot.fromMap(Map<String, dynamic> map) {
    return TeamLiveSongSnapshot(
      uid: (map['uid'] as String?) ?? '',
      title: (map['title'] as String?) ?? 'Untitled Song',
      artist: (map['artist'] as String?) ?? '',
      originalKey: (map['originalKey'] as String?) ?? 'C',
      content: (map['content'] as String?) ?? '',
    );
  }
}

class TeamLiveSession {
  const TeamLiveSession({
    required this.sessionCode,
    required this.lineupUid,
    required this.lineupName,
    required this.leaderName,
    required this.currentIndex,
    required this.liveKey,
    required this.viewMode,
    required this.fontSize,
    required this.focusLiveMode,
    required this.isActive,
    required this.updatedAt,
    this.entriesSnapshot = const <TeamLiveLineupEntrySnapshot>[],
    this.songsSnapshot = const <TeamLiveSongSnapshot>[],
  });

  final String sessionCode;
  final String lineupUid;
  final String lineupName;
  final String leaderName;
  final int currentIndex;
  final String liveKey;
  final String viewMode;
  final double fontSize;
  final bool focusLiveMode;
  final bool isActive;
  final DateTime? updatedAt;
  final List<TeamLiveLineupEntrySnapshot> entriesSnapshot;
  final List<TeamLiveSongSnapshot> songsSnapshot;

  Map<String, Object?> toMap({
    bool useServerTimestamp = false,
  }) {
    return {
      'sessionCode': sessionCode,
      'lineupUid': lineupUid,
      'lineupName': lineupName,
      'leaderName': leaderName,
      'currentIndex': currentIndex,
      'liveKey': liveKey,
      'viewMode': viewMode,
      'fontSize': fontSize,
      'focusLiveMode': focusLiveMode,
      'isActive': isActive,
      'entriesSnapshot': entriesSnapshot.map((entry) => entry.toMap()).toList(),
      'songsSnapshot': songsSnapshot.map((song) => song.toMap()).toList(),
      'updatedAt': useServerTimestamp
          ? FieldValue.serverTimestamp()
          : updatedAt?.toIso8601String(),
    };
  }

  factory TeamLiveSession.fromMap(Map<String, dynamic> map) {
    final rawUpdatedAt = map['updatedAt'];

    DateTime? parsedUpdatedAt;

    if (rawUpdatedAt is Timestamp) {
      parsedUpdatedAt = rawUpdatedAt.toDate();
    } else if (rawUpdatedAt is String) {
      parsedUpdatedAt = DateTime.tryParse(rawUpdatedAt);
    }

    final rawEntries = map['entriesSnapshot'];
    final rawSongs = map['songsSnapshot'];

    final entries = <TeamLiveLineupEntrySnapshot>[];
    final songs = <TeamLiveSongSnapshot>[];

    if (rawEntries is Iterable) {
      for (final item in rawEntries) {
        if (item is Map) {
          entries.add(
            TeamLiveLineupEntrySnapshot.fromMap(
              Map<String, dynamic>.from(item),
            ),
          );
        }
      }
    }

    if (rawSongs is Iterable) {
      for (final item in rawSongs) {
        if (item is Map) {
          songs.add(
            TeamLiveSongSnapshot.fromMap(
              Map<String, dynamic>.from(item),
            ),
          );
        }
      }
    }

    return TeamLiveSession(
      sessionCode: (map['sessionCode'] as String?) ?? '',
      lineupUid: (map['lineupUid'] as String?) ?? '',
      lineupName: (map['lineupName'] as String?) ?? 'Live Lineup',
      leaderName: (map['leaderName'] as String?) ?? 'Leader',
      currentIndex: (map['currentIndex'] as num?)?.toInt() ?? 0,
      liveKey: (map['liveKey'] as String?) ?? 'C',
      viewMode: (map['viewMode'] as String?) ?? 'lyricsAndChords',
      fontSize: (map['fontSize'] as num?)?.toDouble() ?? 22,
      focusLiveMode: (map['focusLiveMode'] as bool?) ?? true,
      isActive: (map['isActive'] as bool?) ?? true,
      updatedAt: parsedUpdatedAt,
      entriesSnapshot: entries,
      songsSnapshot: songs,
    );
  }
}
