import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/chord_timeline_marker.dart';

class ChordTimelineStore {
  static const String _prefix = 'chord_timeline_markers_v1_';

  Future<List<ChordTimelineMarker>> loadMarkers(String songUid) async {
    final key = _storageKey(songUid);

    if (key == null) return const <ChordTimelineMarker>[];

    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(key);

    if (raw == null || raw.trim().isEmpty) {
      return const <ChordTimelineMarker>[];
    }

    try {
      final decoded = jsonDecode(raw);
      final markers = _markersFromDecodedJson(decoded)
          .where((marker) => marker.chord.trim().isNotEmpty)
          .toList()
        ..sort((left, right) => left.timeMs.compareTo(right.timeMs));

      return markers;
    } catch (_) {
      return const <ChordTimelineMarker>[];
    }
  }

  Future<Map<String, dynamic>?> loadMetadata(String songUid) async {
    final key = _storageKey(songUid);

    if (key == null) return null;

    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(key);

    if (raw == null || raw.trim().isEmpty) return null;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;

      final metadata = decoded['metadata'];
      if (metadata is Map) {
        final output = Map<String, dynamic>.from(metadata);
        if (decoded['savedAt'] != null) {
          output['savedAt'] = decoded['savedAt'];
        }
        return output;
      }

      return <String, dynamic>{
        if (decoded['savedAt'] != null) 'savedAt': decoded['savedAt'],
        if (decoded['bpm'] != null) 'bpm': decoded['bpm'],
        if (decoded['timeSignature'] != null)
          'timeSignature': decoded['timeSignature'],
        if (decoded['detectedKey'] != null)
          'detectedKey': decoded['detectedKey'],
        if (decoded['targetBars'] != null) 'targetBars': decoded['targetBars'],
        if (decoded['durationMs'] != null) 'durationMs': decoded['durationMs'],
        if (decoded['gridStartOffsetMs'] != null)
          'gridStartOffsetMs': decoded['gridStartOffsetMs'],
        if (decoded['beatMs'] != null) 'beatMs': decoded['beatMs'],
        if (decoded['barMs'] != null) 'barMs': decoded['barMs'],
        if (decoded['timingConfidence'] != null)
          'timingConfidence': decoded['timingConfidence'],
      };
    } catch (_) {
      return null;
    }
  }

  Future<void> saveMarkers({
    required String songUid,
    required List<ChordTimelineMarker> markers,
    int? bpm,
    String? timeSignature,
    String? detectedKey,
    int? targetBars,
    int? durationMs,
    int? gridStartOffsetMs,
    double? beatMs,
    double? barMs,
    int? timingConfidence,
  }) async {
    final key = _storageKey(songUid);

    if (key == null) return;

    final sorted =
        markers.where((marker) => marker.chord.trim().isNotEmpty).map((marker) {
      return marker.copyWith(continued: false);
    }).toList()
          ..sort((left, right) => left.timeMs.compareTo(right.timeMs));

    final metadata = <String, Object?>{
      if (bpm != null) 'bpm': bpm,
      if (timeSignature != null && timeSignature.trim().isNotEmpty)
        'timeSignature': timeSignature.trim(),
      if (detectedKey != null && detectedKey.trim().isNotEmpty)
        'detectedKey': detectedKey.trim(),
      if (targetBars != null) 'targetBars': targetBars,
      if (durationMs != null && durationMs > 0) 'durationMs': durationMs,
      if (gridStartOffsetMs != null && gridStartOffsetMs >= 0)
        'gridStartOffsetMs': gridStartOffsetMs,
      if (beatMs != null && beatMs > 0) 'beatMs': beatMs,
      if (barMs != null && barMs > 0) 'barMs': barMs,
      if (timingConfidence != null) 'timingConfidence': timingConfidence,
    };

    final payload = <String, Object?>{
      'songUid': songUid,
      'savedAt': DateTime.now().toIso8601String(),
      'metadata': metadata,
      'markers': sorted.map((marker) => marker.toJson()).toList(),
    };

    final preferences = await SharedPreferences.getInstance();

    await preferences.setString(
      key,
      jsonEncode(payload),
    );
  }

  Future<void> clearMarkers(String songUid) async {
    final key = _storageKey(songUid);

    if (key == null) return;

    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(key);
  }

  List<ChordTimelineMarker> _markersFromDecodedJson(Object? decoded) {
    Object? rawMarkers = decoded;

    if (decoded is Map) {
      rawMarkers = decoded['markers'];
    }

    if (rawMarkers is! List) {
      return const <ChordTimelineMarker>[];
    }

    final markers = <ChordTimelineMarker>[];

    for (final item in rawMarkers) {
      if (item is Map) {
        markers.add(
          ChordTimelineMarker.fromJson(
            Map<String, dynamic>.from(item),
          ),
        );
      }
    }

    return markers;
  }

  String? _storageKey(String songUid) {
    final clean = songUid.trim();

    if (clean.isEmpty) return null;

    return '$_prefix${_safeKey(clean)}';
  }

  String _safeKey(String value) {
    return value
        .trim()
        .replaceAll(RegExp(r'[^a-zA-Z0-9_#-]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');
  }
}
