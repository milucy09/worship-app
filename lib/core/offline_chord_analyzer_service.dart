import 'dart:io';

import 'package:flutter/services.dart';

import '../models/chord_timeline_marker.dart';
import '../models/song.dart';

class OfflineChordAnalysisResult {
  const OfflineChordAnalysisResult({
    required this.durationMs,
    required this.markers,
    required this.mode,
  });

  final int durationMs;
  final List<ChordTimelineMarker> markers;
  final String mode;
}

class OfflineChordAnalyzerService {
  static const MethodChannel _channel = MethodChannel(
    'worship_team_chords/offline_chord_analyzer',
  );

  Future<OfflineChordAnalysisResult> analyzeSong(WorshipSong song) async {
    if (!Platform.isAndroid) {
      throw UnsupportedError(
        'Offline analyzer is currently available on Android only.',
      );
    }

    final audioPath = song.audioPath;

    if (audioPath == null || audioPath.trim().isEmpty) {
      throw StateError('This song has no attached MP3/audio file.');
    }

    final file = File(audioPath);

    if (!await file.exists()) {
      throw StateError('Attached audio file was not found.');
    }

    final response = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'analyze',
      <String, dynamic>{
        'audioPath': audioPath,
        'songUid': song.uid,
        'key': song.originalKey,
        'bpm': song.bpm,
        'beatsPerBar': _beatsPerBar(song.timeSignature),
      },
    );

    if (response == null) {
      throw StateError('Offline analyzer returned no response.');
    }

    final rawMarkers = (response['markers'] as List?) ?? <dynamic>[];

    final markers = rawMarkers.map((item) {
      final map = Map<dynamic, dynamic>.from(item as Map);

      final timeMs = _asInt(map['timeMs']);
      final chord = '${map['chord'] ?? ''}'.trim();
      final note = '${map['note'] ?? 'Offline Draft'}'.trim();

      return ChordTimelineMarker(
        id: '${map['id'] ?? 'offline_${song.uid}_$timeMs'}',
        timeMs: timeMs,
        chord: chord.isEmpty ? song.originalKey : chord,
        note: note.isEmpty ? 'Offline Draft' : note,
      );
    }).toList()
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    return OfflineChordAnalysisResult(
      durationMs: _asInt(response['durationMs']),
      markers: markers,
      mode: '${response['mode'] ?? 'offline_lite'}',
    );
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
}