import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

class TimelineChordData {
  final int startMs;
  final int endMs;
  final String chord;
  final bool edited;
  final String source;

  const TimelineChordData({
    required this.startMs,
    required this.endMs,
    required this.chord,
    this.edited = false,
    this.source = 'analysis',
  });

  TimelineChordData copyWith({
    int? startMs,
    int? endMs,
    String? chord,
    bool? edited,
    String? source,
  }) {
    return TimelineChordData(
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      chord: chord ?? this.chord,
      edited: edited ?? this.edited,
      source: source ?? this.source,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'startMs': startMs,
      'endMs': endMs,
      'chord': chord,
      'edited': edited,
      'source': source,
    };
  }

  factory TimelineChordData.fromJson(Map<String, dynamic> json) {
    return TimelineChordData(
      startMs: _toInt(json['startMs']),
      endMs: _toInt(json['endMs']),
      chord: (json['chord'] ?? 'N').toString(),
      edited: json['edited'] == true,
      source: (json['source'] ?? 'analysis').toString(),
    );
  }

  static int _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}

class ChordTimelineSavedData {
  final String songId;
  final String songTitle;
  final String analyzerType;
  final int durationMs;
  final DateTime updatedAt;
  final List<TimelineChordData> chords;

  const ChordTimelineSavedData({
    required this.songId,
    required this.songTitle,
    required this.analyzerType,
    required this.durationMs,
    required this.updatedAt,
    required this.chords,
  });

  Map<String, dynamic> toJson() {
    return {
      'songId': songId,
      'songTitle': songTitle,
      'analyzerType': analyzerType,
      'durationMs': durationMs,
      'updatedAt': updatedAt.toIso8601String(),
      'chords': chords.map((e) => e.toJson()).toList(),
    };
  }

  factory ChordTimelineSavedData.fromJson(Map<String, dynamic> json) {
    return ChordTimelineSavedData(
      songId: (json['songId'] ?? '').toString(),
      songTitle: (json['songTitle'] ?? '').toString(),
      analyzerType: (json['analyzerType'] ?? 'saved').toString(),
      durationMs: TimelineChordData._toInt(json['durationMs']),
      updatedAt: DateTime.tryParse((json['updatedAt'] ?? '').toString()) ??
          DateTime.now(),
      chords: ((json['chords'] as List?) ?? [])
          .whereType<Map>()
          .map((item) {
            return TimelineChordData.fromJson(
              Map<String, dynamic>.from(item),
            );
          })
          .toList(),
    );
  }
}

class ChordTimelineStorageService {
  ChordTimelineStorageService._();

  static final ChordTimelineStorageService instance =
      ChordTimelineStorageService._();

  Future<Directory> _storageDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/saved_chord_timelines');

    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    return dir;
  }

  String _safeFileName(String value) {
    return value.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  }

  Future<File> _file(String songId) async {
    final dir = await _storageDirectory();
    return File('${dir.path}/${_safeFileName(songId)}.json');
  }

  Future<ChordTimelineSavedData?> load(String songId) async {
    try {
      final file = await _file(songId);

      if (!await file.exists()) return null;

      final raw = await file.readAsString();

      if (raw.trim().isEmpty) return null;

      final decoded = jsonDecode(raw);

      if (decoded is! Map) return null;

      final data = ChordTimelineSavedData.fromJson(
        Map<String, dynamic>.from(decoded),
      );

      if (data.chords.isEmpty) return null;

      return data;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(ChordTimelineSavedData data) async {
    final file = await _file(data.songId);

    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(data.toJson()),
      flush: true,
    );
  }

  Future<void> delete(String songId) async {
    final file = await _file(songId);

    if (await file.exists()) {
      await file.delete();
    }
  }
}