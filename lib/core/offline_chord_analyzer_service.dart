import 'package:flutter/services.dart';

import '../models/chord_timeline_marker.dart';
import '../models/song.dart';

class OfflineChordAnalysisResult {
  const OfflineChordAnalysisResult({
    required this.durationMs,
    required this.markers,
    this.mode = 'offline',
    this.detectedBpm = 0,
    this.timelineBpm = 0,
    this.estimatedBars = 0,
    this.detectedKey = '',
    this.bpmConfidence = 0,
    this.keyConfidence = 0,
    this.blockDensity = '',
    this.blockMs = 0,
  });

  final int durationMs;
  final List<ChordTimelineMarker> markers;
  final String mode;
  final double detectedBpm;
  final double timelineBpm;
  final int estimatedBars;
  final String detectedKey;
  final double bpmConfidence;
  final double keyConfidence;
  final String blockDensity;
  final double blockMs;

  bool get hasDetectedGrid => timelineBpm > 0 && estimatedBars > 0;
  bool get hasDetectedKey => detectedKey.trim().isNotEmpty;
}

class OfflineChordAnalyzerService {
  static const MethodChannel _channel = MethodChannel(
    'worship_team_chords/offline_chord_analyzer',
  );

  Future<OfflineChordAnalysisResult> analyzeSong(
    WorshipSong song, {
    String blockDensity = 'detailed',
  }) async {
    final audioPath = song.audioPath?.trim();

    if (audioPath == null || audioPath.isEmpty) {
      throw StateError(
        'This song has no attached MP3/audio. Attach MP3/audio first.',
      );
    }

    final raw = await _channel.invokeMethod<dynamic>(
      'analyze',
      <String, dynamic>{
        'audioPath': audioPath,
        'songUid': song.uid,
        'key': song.originalKey,
        'bpm': song.bpm <= 0 ? 72 : song.bpm,
        'beatsPerBar': _beatsPerBar(song.timeSignature),
        'blockDensity': blockDensity,
      },
    );

    if (raw is! Map) {
      throw StateError('Offline analyzer returned an invalid response.');
    }

    final map = Map<dynamic, dynamic>.from(raw);
    final markerItems = _asList(map['markers']);
    final markers = <ChordTimelineMarker>[];

    for (final item in markerItems) {
      final markerMap = item is Map ? Map<dynamic, dynamic>.from(item) : <dynamic, dynamic>{};

      final marker = ChordTimelineMarker(
        id: _asString(
          markerMap['id'],
          fallback: 'offline_${song.uid}_${_asInt(markerMap['timeMs'])}_${_asString(markerMap['chord'])}',
        ),
        timeMs: _asInt(markerMap['timeMs']),
        chord: _asString(markerMap['chord']),
        note: _asString(markerMap['note']),
        confidence: markerMap.containsKey('confidence')
            ? _asDouble(markerMap['confidence'])
            : null,
        source: _asString(markerMap['source'], fallback: 'offline'),
      );

      if (marker.chord.trim().isNotEmpty) {
        markers.add(marker);
      }
    }

    markers.sort((left, right) => left.timeMs.compareTo(right.timeMs));

    return OfflineChordAnalysisResult(
      durationMs: _asInt(map['durationMs']),
      markers: markers,
      mode: _asString(map['mode'], fallback: 'offline_native'),
      detectedBpm: _asDouble(map['detectedBpm']),
      timelineBpm: _asDouble(map['timelineBpm']),
      estimatedBars: _asInt(map['estimatedBars']),
      detectedKey: _asString(map['detectedKey']),
      bpmConfidence: _asDouble(map['bpmConfidence']),
      keyConfidence: _asDouble(map['keyConfidence']),
      blockDensity: _asString(map['blockDensity']),
      blockMs: _asDouble(map['blockMs']),
    );
  }

  int _beatsPerBar(String timeSignature) {
    final first = timeSignature.split('/').first.trim();
    final parsed = int.tryParse(first);

    if (parsed == null || parsed <= 0 || parsed > 12) return 4;
    return parsed;
  }

  static List<dynamic> _asList(dynamic value) {
    if (value is List) return value;
    return <dynamic>[];
  }

  static int _asInt(dynamic value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.round();
    if (value is String) return int.tryParse(value.trim()) ?? fallback;
    return fallback;
  }

  static double _asDouble(dynamic value, {double fallback = 0}) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim()) ?? fallback;
    return fallback;
  }

  static String _asString(dynamic value, {String fallback = ''}) {
    if (value == null) return fallback;
    final text = value.toString().trim();
    return text.isEmpty ? fallback : text;
  }
}
