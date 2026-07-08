import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/chord_timeline_marker.dart';
import '../models/song.dart';

class AudioChordAnalysisResult {
  const AudioChordAnalysisResult({
    required this.detectedBpm,
    required this.durationMs,
    required this.markers,
  });

  final int detectedBpm;
  final int durationMs;
  final List<ChordTimelineMarker> markers;
}

class AudioChordAnalysisService {
  AudioChordAnalysisService({
    required this.baseUrl,
  });

  final String baseUrl;

  Future<AudioChordAnalysisResult> analyzeSong(WorshipSong song) async {
    final audioPath = song.audioPath;

    if (audioPath == null || audioPath.trim().isEmpty) {
      throw StateError('This song has no attached MP3/audio.');
    }

    final file = File(audioPath);

    if (!await file.exists()) {
      throw StateError('Attached MP3/audio file was not found.');
    }

    final uri = Uri.parse('$baseUrl/analyze-chords');

    final request = http.MultipartRequest('POST', uri)
      ..fields['songUid'] = song.uid
      ..fields['bpm'] = song.bpm.toString()
      ..fields['beatsPerBar'] = _beatsPerBar(song.timeSignature).toString()
      ..fields['mode'] = 'worship'
      ..files.add(
        await http.MultipartFile.fromPath(
          'file',
          file.path,
        ),
      );

    final streamedResponse = await request.send();
    final body = await streamedResponse.stream.bytesToString();

    if (streamedResponse.statusCode < 200 ||
        streamedResponse.statusCode >= 300) {
      throw StateError('Audio analyzer failed: $body');
    }

    final decoded = jsonDecode(body);

    if (decoded is! Map<String, dynamic>) {
      throw StateError('Invalid analyzer response.');
    }

    final rawMarkers = decoded['markers'];
    final markers = <ChordTimelineMarker>[];

    if (rawMarkers is List) {
      for (final item in rawMarkers) {
        if (item is Map) {
          final map = Map<String, dynamic>.from(item);

          final chord = (map['chord'] as String?)?.trim() ?? '';

          if (chord.isEmpty) continue;

          markers.add(
            ChordTimelineMarker(
              id: (map['id'] as String?) ??
                  DateTime.now().microsecondsSinceEpoch.toString(),
              timeMs: (map['timeMs'] as num?)?.toInt() ?? 0,
              chord: chord,
              note: (map['note'] as String?) ?? '',
            ),
          );
        }
      }
    }

    markers.sort((a, b) => a.timeMs.compareTo(b.timeMs));

    return AudioChordAnalysisResult(
      detectedBpm: (decoded['detectedBpm'] as num?)?.toInt() ?? song.bpm,
      durationMs: (decoded['durationMs'] as num?)?.toInt() ?? 0,
      markers: markers,
    );
  }

  int _beatsPerBar(String timeSignature) {
    final first = timeSignature.split('/').first.trim();
    final parsed = int.tryParse(first);

    if (parsed == null || parsed <= 0 || parsed > 12) {
      return 4;
    }

    return parsed;
  }
}
