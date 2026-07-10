import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/chord_timeline_marker.dart';

class ChordTimelineStore {
  static const String _folderName = 'saved_chord_timelines';

  Future<Directory> _directory() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/$_folderName');

    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    return dir;
  }

  String _safeFileName(String value) {
    final clean = value.trim().isEmpty ? 'unknown_song' : value.trim();

    return clean
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')
        .replaceAll(RegExp(r'_+'), '_');
  }

  Future<File> _fileForSong(String songUid) async {
    final dir = await _directory();
    return File('${dir.path}/${_safeFileName(songUid)}.json');
  }

  Future<List<ChordTimelineMarker>> loadMarkers(String songUid) async {
    try {
      final file = await _fileForSong(songUid);

      if (!await file.exists()) {
        return <ChordTimelineMarker>[];
      }

      final raw = await file.readAsString();

      if (raw.trim().isEmpty) {
        return <ChordTimelineMarker>[];
      }

      final decoded = jsonDecode(raw);
      final List<dynamic> items;

      if (decoded is List) {
        items = decoded;
      } else if (decoded is Map && decoded['markers'] is List) {
        items = decoded['markers'] as List;
      } else {
        return <ChordTimelineMarker>[];
      }

      final markers = <ChordTimelineMarker>[];

      for (final item in items) {
        if (item is! Map) continue;

        final map = Map<String, dynamic>.from(item);
        final timeMs = _toInt(map['timeMs']);
        final chord = '${map['chord'] ?? ''}'.trim();

        if (chord.isEmpty) continue;

        final note = '${map['note'] ?? ''}'.trim();
        final id = '${map['id'] ?? 'marker_${songUid}_$timeMs'}'.trim();

        markers.add(
          ChordTimelineMarker(
            id: id.isEmpty ? 'marker_${songUid}_$timeMs' : id,
            timeMs: timeMs,
            chord: chord,
            note: note,
          ),
        );
      }

      markers.sort((a, b) => a.timeMs.compareTo(b.timeMs));

      return markers;
    } catch (_) {
      return <ChordTimelineMarker>[];
    }
  }

  Future<void> saveMarkers({
    required String songUid,
    required List<ChordTimelineMarker> markers,
  }) async {
    final file = await _fileForSong(songUid);
    final sortedMarkers = [...markers]
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    final data = <String, dynamic>{
      'version': 2,
      'songUid': songUid,
      'updatedAt': DateTime.now().toIso8601String(),
      'markers': sortedMarkers.map(_markerToJson).toList(),
    };

    final tempFile = File('${file.path}.tmp');

    await tempFile.writeAsString(
      const JsonEncoder.withIndent('  ').convert(data),
      flush: true,
    );

    if (await file.exists()) {
      await file.delete();
    }

    await tempFile.rename(file.path);
  }

  Future<void> clearMarkers(String songUid) async {
    final file = await _fileForSong(songUid);

    if (await file.exists()) {
      await file.delete();
    }
  }

  Map<String, dynamic> _markerToJson(ChordTimelineMarker marker) {
    return <String, dynamic>{
      'id': marker.id,
      'timeMs': marker.timeMs,
      'chord': marker.chord,
      'note': marker.note,
    };
  }

  int _toInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.round();

    return int.tryParse('${value ?? ''}') ?? 0;
  }
}
