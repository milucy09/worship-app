import 'dart:async';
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
    this.beatsPerBar,
    this.detectedTimeSignature,
    this.firstBeatMs,
    this.beatMs,
    this.barMs,
    this.timingConfidence,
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
  final int? beatsPerBar;
  final String? detectedTimeSignature;

  /// Chordify-style timing metadata from the server.
  /// firstBeatMs = the first reliable beat/downbeat detected in the audio.
  /// beatMs/barMs = beat/bar grid spacing used by the analyzer.
  /// timingConfidence = 0-100 confidence score.
  final int? firstBeatMs;
  final double? beatMs;
  final double? barMs;
  final int? timingConfidence;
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

    final fileSizeBytes = await file.length();
    final fileSizeMb = fileSizeBytes / (1024 * 1024);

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
      'forceBpmDetection': 'true',
      'clientFileSizeMb': fileSizeMb.toStringAsFixed(2),
      'timingSyncMode': 'true',
    });

    final streamed = await request.send().timeout(
      const Duration(minutes: 20),
      onTimeout: () {
        throw TimeoutException(
          'Cloud analyzer did not finish within 20 minutes. '
          'Audio file is ${fileSizeMb.toStringAsFixed(1)} MB. '
          'Use Wi-Fi, a smaller/compressed MP3, or the local PC analyzer.',
        );
      },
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
        durationMs: _asIntOrNull(map['durationMs']),
        confidence: _asDoubleOrNull(map['confidence']),
        source: '${map['source'] ?? 'Server'}'.trim(),
        verified: map['verified'] == true,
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
      beatsPerBar: _asIntOrNull(
        decoded['detectedBeatsPerBar'] ?? decoded['beatsPerBar'],
      ),
      detectedTimeSignature: decoded['detectedTimeSignature'] == null
          ? null
          : '${decoded['detectedTimeSignature']}',
      firstBeatMs: _asIntOrNull(
        decoded['firstBeatMs'] ??
            decoded['gridStartMs'] ??
            decoded['firstDownbeatMs'],
      ),
      beatMs: _asDoubleOrNull(decoded['beatMs']),
      barMs: _asDoubleOrNull(decoded['barMs']),
      timingConfidence: _asIntOrNull(decoded['timingConfidence']),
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
