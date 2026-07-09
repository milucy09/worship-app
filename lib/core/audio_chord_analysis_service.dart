import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/chord_timeline_marker.dart';
import '../models/song.dart';

class AudioChordAnalysisResult {
  const AudioChordAnalysisResult({
    required this.durationMs,
    required this.markers,
    this.detectedBpm,
    this.timelineBpm,
    this.rawBpm,
    this.estimatedBars,
    this.detectedKey,
    this.keyConfidence,
    this.beatConfidence,
    this.engine,
    this.mode,
  });

  final int durationMs;
  final List<ChordTimelineMarker> markers;

  final double? detectedBpm;
  final double? timelineBpm;
  final double? rawBpm;
  final int? estimatedBars;
  final String? detectedKey;
  final int? keyConfidence;
  final int? beatConfidence;
  final String? engine;
  final String? mode;
}

class AudioChordAnalysisService {
  AudioChordAnalysisService({
    required this.baseUrl,
  });

  final String baseUrl;

  Future<AudioChordAnalysisResult> analyzeSong(
    WorshipSong song, {
    bool worshipCleanMode = true,
    int highConfidence = 90,
    int? beatsPerBarOverride,
    double? bpmOverride,
  }) async {
    final audioPath = song.audioPath;

    if (audioPath == null || audioPath.trim().isEmpty) {
      throw StateError('This song has no attached MP3/audio file.');
    }

    final file = File(audioPath);

    if (!await file.exists()) {
      throw StateError('Attached audio file was not found.');
    }

    final uri = Uri.parse('${_cleanBaseUrl(baseUrl)}/analyze');
    final request = http.MultipartRequest('POST', uri);

    request.files.add(
      await http.MultipartFile.fromPath(
        'file',
        file.path,
      ),
    );

    request.fields.addAll({
      'songUid': song.uid,
      'key': song.originalKey,
      'bpm': '${bpmOverride ?? song.bpm}',
      'beatsPerBar':
          '${beatsPerBarOverride ?? _beatsPerBar(song.timeSignature)}',
      'worshipCleanMode': '$worshipCleanMode',
      'highConfidence': '$highConfidence',
    });

    final streamed = await request.send().timeout(
          const Duration(minutes: 8),
        );

    final response = await http.Response.fromStream(streamed);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        'Audio analyzer failed with HTTP ${response.statusCode}.\n${response.body}',
      );
    }

    final decoded = jsonDecode(response.body);

    if (decoded is! Map<String, dynamic>) {
      throw StateError('Audio analyzer returned invalid JSON.');
    }

    if (decoded['ok'] == false) {
      throw StateError(
        '${decoded['message'] ?? decoded['error'] ?? 'Analyzer failed.'}',
      );
    }

    final rawMarkers = decoded['markers'];

    if (rawMarkers is! List) {
      throw StateError('Audio analyzer response has no markers list.');
    }

    final markers = rawMarkers.map((item) {
      final map = Map<String, dynamic>.from(item as Map);

      final timeMs = _asInt(map['timeMs']);
      final chord = '${map['chord'] ?? ''}'.trim();
      final note = '${map['note'] ?? ''}'.trim();

      return ChordTimelineMarker(
        id: '${map['id'] ?? 'server_${song.uid}_$timeMs'}',
        timeMs: timeMs,
        chord: chord.isEmpty ? song.originalKey : chord,
        note: note.isEmpty ? 'Server Draft' : note,
      );
    }).toList()
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    return AudioChordAnalysisResult(
      durationMs: _asInt(decoded['durationMs']),
      markers: markers,
      detectedBpm: _asDoubleOrNull(decoded['detectedBpm']),
      timelineBpm: _asDoubleOrNull(decoded['timelineBpm']),
      rawBpm: _asDoubleOrNull(decoded['rawBpm']),
      estimatedBars: _asIntOrNull(decoded['estimatedBars']),
      detectedKey:
          decoded['detectedKey'] == null ? null : '${decoded['detectedKey']}',
      keyConfidence: _asIntOrNull(decoded['keyConfidence']),
      beatConfidence: _asIntOrNull(decoded['beatConfidence']),
      engine: decoded['engine'] == null ? null : '${decoded['engine']}',
      mode: decoded['mode'] == null ? null : '${decoded['mode']}',
    );
  }

  static String _cleanBaseUrl(String value) {
    final clean = value.trim();

    if (clean.endsWith('/')) {
      return clean.substring(0, clean.length - 1);
    }

    return clean;
  }

  static int _beatsPerBar(String timeSignature) {
    final first = timeSignature.split('/').first.trim();
    final parsed = int.tryParse(first);

    if (parsed == null || parsed <= 0 || parsed > 12) {
      return 4;
    }

    return parsed;
  }

  static int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is double) return value.round();
    if (value is num) return value.round();

    return int.tryParse('$value') ?? 0;
  }

  static int? _asIntOrNull(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is double) return value.round();
    if (value is num) return value.round();

    return int.tryParse('$value');
  }

  static double? _asDoubleOrNull(dynamic value) {
    if (value == null) return null;
    if (value is double) return value;
    if (value is int) return value.toDouble();
    if (value is num) return value.toDouble();

    return double.tryParse('$value');
  }
}
