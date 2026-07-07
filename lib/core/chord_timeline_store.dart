import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/chord_timeline_marker.dart';

class ChordTimelineStore {
  static String _keyForSong(String songUid) {
    return 'chord_timeline_markers_$songUid';
  }

  Future<List<ChordTimelineMarker>> loadMarkers(String songUid) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyForSong(songUid));

    if (raw == null || raw.trim().isEmpty) {
      return const <ChordTimelineMarker>[];
    }

    try {
      final decoded = jsonDecode(raw);

      if (decoded is! List) {
        return const <ChordTimelineMarker>[];
      }

      final markers = decoded
          .whereType<Map>()
          .map(
            (item) => ChordTimelineMarker.fromJson(
              Map<String, dynamic>.from(item),
            ),
          )
          .where((marker) => marker.chord.trim().isNotEmpty)
          .toList()
        ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

      return markers;
    } catch (_) {
      return const <ChordTimelineMarker>[];
    }
  }

  Future<void> saveMarkers({
    required String songUid,
    required List<ChordTimelineMarker> markers,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    final sorted = List<ChordTimelineMarker>.from(markers)
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    final raw = jsonEncode(
      sorted.map((marker) => marker.toJson()).toList(),
    );

    await prefs.setString(_keyForSong(songUid), raw);
  }

  Future<void> clearMarkers(String songUid) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyForSong(songUid));
  }
}
