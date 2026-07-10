import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/chord_timeline_marker.dart';

class ChordTimelineAnalysisSnapshot {
  const ChordTimelineAnalysisSnapshot({
    required this.songUid,
    required this.markers,
    required this.savedAt,
    this.durationMs = 0,
    this.detectedBpm,
    this.detectedBarCount,
    this.detectedKey,
    this.detectedKeyConfidence,
    this.detectedAnalyzerEngine,
    this.bpmAnalysisNote,
    this.targetBarCountOverride,
    this.verificationStatus,
  });

  final String songUid;
  final List<ChordTimelineMarker> markers;
  final DateTime savedAt;
  final int durationMs;
  final double? detectedBpm;
  final int? detectedBarCount;
  final String? detectedKey;
  final double? detectedKeyConfidence;
  final String? detectedAnalyzerEngine;
  final String? bpmAnalysisNote;
  final int? targetBarCountOverride;
  final String? verificationStatus;

  bool get hasMarkers => markers.isNotEmpty;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'songUid': songUid,
      'markers': markers
          .map((marker) => marker.copyWith(continued: false).toJson())
          .toList(),
      'savedAt': savedAt.toIso8601String(),
      'durationMs': durationMs,
      if (detectedBpm != null) 'detectedBpm': detectedBpm,
      if (detectedBarCount != null) 'detectedBarCount': detectedBarCount,
      if (_hasText(detectedKey)) 'detectedKey': detectedKey,
      if (detectedKeyConfidence != null)
        'detectedKeyConfidence': detectedKeyConfidence,
      if (_hasText(detectedAnalyzerEngine))
        'detectedAnalyzerEngine': detectedAnalyzerEngine,
      if (_hasText(bpmAnalysisNote)) 'bpmAnalysisNote': bpmAnalysisNote,
      if (targetBarCountOverride != null)
        'targetBarCountOverride': targetBarCountOverride,
      if (_hasText(verificationStatus))
        'verificationStatus': verificationStatus,
    };
  }

  factory ChordTimelineAnalysisSnapshot.fromJson(Map<String, dynamic> json) {
    final rawMarkers = json['markers'];
    final markers = <ChordTimelineMarker>[];

    if (rawMarkers is List) {
      for (final item in rawMarkers) {
        if (item is Map) {
          markers.add(
            ChordTimelineMarker.fromJson(
              Map<String, dynamic>.from(item),
            ),
          );
        }
      }
    }

    markers.sort((left, right) => left.timeMs.compareTo(right.timeMs));

    return ChordTimelineAnalysisSnapshot(
      songUid: _asString(json['songUid']),
      markers: markers,
      savedAt: DateTime.tryParse(_asString(json['savedAt'])) ?? DateTime.now(),
      durationMs: _asInt(json['durationMs']),
      detectedBpm: _optionalDouble(json['detectedBpm']),
      detectedBarCount: _optionalInt(json['detectedBarCount']),
      detectedKey: _optionalString(json['detectedKey']),
      detectedKeyConfidence: _optionalDouble(json['detectedKeyConfidence']),
      detectedAnalyzerEngine: _optionalString(json['detectedAnalyzerEngine']),
      bpmAnalysisNote: _optionalString(json['bpmAnalysisNote']),
      targetBarCountOverride: _optionalInt(json['targetBarCountOverride']),
      verificationStatus: _optionalString(json['verificationStatus']),
    );
  }

  static bool _hasText(String? value) =>
      value != null && value.trim().isNotEmpty;

  static String _asString(dynamic value, {String fallback = ''}) {
    if (value == null) return fallback;
    final text = value.toString().trim();
    return text.isEmpty ? fallback : text;
  }

  static String? _optionalString(dynamic value) {
    final text = _asString(value);
    return text.isEmpty ? null : text;
  }

  static int _asInt(dynamic value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.round();
    if (value is String) return int.tryParse(value.trim()) ?? fallback;
    return fallback;
  }

  static int? _optionalInt(dynamic value) {
    if (value == null) return null;
    final parsed = _asInt(value, fallback: -1);
    return parsed < 0 ? null : parsed;
  }

  static double? _optionalDouble(dynamic value) {
    if (value == null) return null;
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }
}

class ChordTimelineAnalysisCache {
  static const String _prefix = 'chord_timeline_analysis_snapshot_v1_';

  Future<void> saveSnapshot({
    required String songUid,
    required ChordTimelineAnalysisSnapshot snapshot,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      _key(songUid),
      jsonEncode(snapshot.toJson()),
    );
  }

  Future<ChordTimelineAnalysisSnapshot?> loadSnapshot(String songUid) async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_key(songUid));

    if (raw == null || raw.trim().isEmpty) return null;

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return ChordTimelineAnalysisSnapshot.fromJson(
        Map<String, dynamic>.from(decoded),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> clearSnapshot(String songUid) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove(_key(songUid));
  }

  String _key(String songUid) => '$_prefix$songUid';
}
