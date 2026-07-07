import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/team_live_session.dart';

class TeamLiveSyncService {
  TeamLiveSyncService({
    FirebaseFirestore? firestore,
  }) : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  static const String collectionName = 'team_live_sessions';

  CollectionReference<Map<String, dynamic>> get _sessions {
    return _firestore.collection(collectionName);
  }

  String normalizeCode(String value) {
    return value.trim().toUpperCase().replaceAll(' ', '');
  }

  String _generateCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final random = Random.secure();

    return List<String>.generate(
      6,
      (_) => chars[random.nextInt(chars.length)],
    ).join();
  }

  Future<String> generateAvailableCode() async {
    for (var attempt = 0; attempt < 10; attempt++) {
      final code = _generateCode();
      final doc = await _sessions.doc(code).get();

      if (!doc.exists) {
        return code;
      }
    }

    throw StateError('Unable to create a unique Team Live code. Try again.');
  }

  Future<TeamLiveSession> createSession({
    required String lineupUid,
    required String lineupName,
    required String leaderName,
    required int currentIndex,
    required String liveKey,
    required String viewMode,
    required double fontSize,
    required bool focusLiveMode,
    List<TeamLiveLineupEntrySnapshot> entriesSnapshot =
        const <TeamLiveLineupEntrySnapshot>[],
    List<TeamLiveSongSnapshot> songsSnapshot = const <TeamLiveSongSnapshot>[],
  }) async {
    final code = await generateAvailableCode();

    final session = TeamLiveSession(
      sessionCode: code,
      lineupUid: lineupUid,
      lineupName: lineupName,
      leaderName: leaderName.trim().isEmpty ? 'Leader' : leaderName.trim(),
      currentIndex: currentIndex,
      liveKey: liveKey,
      viewMode: viewMode,
      fontSize: fontSize,
      focusLiveMode: focusLiveMode,
      isActive: true,
      updatedAt: DateTime.now(),
      entriesSnapshot: entriesSnapshot,
      songsSnapshot: songsSnapshot,
    );

    await _sessions.doc(code).set(
          session.toMap(useServerTimestamp: true),
        );

    return session;
  }

  Future<TeamLiveSession?> getSession(String sessionCode) async {
    final code = normalizeCode(sessionCode);

    if (code.isEmpty) {
      return null;
    }

    final doc = await _sessions.doc(code).get();

    if (!doc.exists || doc.data() == null) {
      return null;
    }

    return TeamLiveSession.fromMap(doc.data()!);
  }

  Stream<TeamLiveSession?> watchSession(String sessionCode) {
    final code = normalizeCode(sessionCode);

    if (code.isEmpty) {
      return const Stream<TeamLiveSession?>.empty();
    }

    return _sessions.doc(code).snapshots().map((snapshot) {
      final data = snapshot.data();

      if (!snapshot.exists || data == null) {
        return null;
      }

      return TeamLiveSession.fromMap(data);
    });
  }

  Future<void> updateSession({
    required String sessionCode,
    int? currentIndex,
    String? liveKey,
    String? viewMode,
    double? fontSize,
    bool? focusLiveMode,
    bool? isActive,
  }) async {
    final code = normalizeCode(sessionCode);

    if (code.isEmpty) {
      return;
    }

    final updates = <String, Object?>{
      'updatedAt': FieldValue.serverTimestamp(),
    };

    if (currentIndex != null) {
      updates['currentIndex'] = currentIndex;
    }

    if (liveKey != null) {
      updates['liveKey'] = liveKey;
    }

    if (viewMode != null) {
      updates['viewMode'] = viewMode;
    }

    if (fontSize != null) {
      updates['fontSize'] = fontSize;
    }

    if (focusLiveMode != null) {
      updates['focusLiveMode'] = focusLiveMode;
    }

    if (isActive != null) {
      updates['isActive'] = isActive;
    }

    await _sessions.doc(code).set(
          updates,
          SetOptions(merge: true),
        );
  }

  Future<void> endSession(String sessionCode) async {
    await updateSession(
      sessionCode: sessionCode,
      isActive: false,
    );
  }

  Future<void> deleteSession(String sessionCode) async {
    final code = normalizeCode(sessionCode);

    if (code.isEmpty) {
      return;
    }

    await _sessions.doc(code).delete();
  }
}
