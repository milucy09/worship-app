import 'dart:convert';

class WorshipSong {
  final String uid;
  final String title;
  final String artist;
  final String originalKey;
  final int bpm;
  final String timeSignature;
  final String content;
  final List<String> tags;
  final String? audioPath;
  final DateTime createdAt;
  final DateTime updatedAt;

  const WorshipSong({
    required this.uid,
    required this.title,
    required this.artist,
    required this.originalKey,
    required this.bpm,
    required this.timeSignature,
    required this.content,
    required this.tags,
    required this.audioPath,
    required this.createdAt,
    required this.updatedAt,
  });

  WorshipSong copyWith({
    String? uid,
    String? title,
    String? artist,
    String? originalKey,
    int? bpm,
    String? timeSignature,
    String? content,
    List<String>? tags,
    String? audioPath,
    bool clearAudioPath = false,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return WorshipSong(
      uid: uid ?? this.uid,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      originalKey: originalKey ?? this.originalKey,
      bpm: bpm ?? this.bpm,
      timeSignature: timeSignature ?? this.timeSignature,
      content: content ?? this.content,
      tags: tags ?? this.tags,
      audioPath: clearAudioPath ? null : (audioPath ?? this.audioPath),
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  static String _safeString(Object? value, String fallback) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? fallback : text;
  }

  static int _safeInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  static String? _safeNullableString(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  static List<String> _safeTags(Object? raw) {
    try {
      if (raw is List) {
        return raw
            .map((item) => item.toString().trim())
            .where((item) => item.isNotEmpty)
            .toList();
      }
      final decoded = jsonDecode(raw?.toString() ?? '[]');
      if (decoded is List) {
        return decoded
            .map((item) => item.toString().trim())
            .where((item) => item.isNotEmpty)
            .toList();
      }
    } catch (_) {
      // Ignore corrupt tags and keep the song loadable.
    }
    return const <String>[];
  }

  Map<String, Object?> toDbMap() => {
        'uid': uid,
        'title': title,
        'artist': artist,
        'original_key': originalKey,
        'bpm': bpm,
        'time_signature': timeSignature,
        'content': content,
        'tags_json': jsonEncode(tags),
        'audio_path': audioPath,
        'created_at': createdAt.toIso8601String(),
        'updated_at': updatedAt.toIso8601String(),
      };

  factory WorshipSong.fromDbMap(Map<String, Object?> map) {
    final now = DateTime.now();
    final uid = _safeString(
      map['uid'],
      'safe_${now.microsecondsSinceEpoch}',
    );

    return WorshipSong(
      uid: uid,
      title: _safeString(map['title'], 'Untitled Song'),
      artist: _safeString(map['artist'], ''),
      originalKey: _safeString(map['original_key'], 'C'),
      bpm: _safeInt(map['bpm']),
      timeSignature: _safeString(map['time_signature'], ''),
      content: _safeString(map['content'], ''),
      tags: _safeTags(map['tags_json']),
      audioPath: _safeNullableString(map['audio_path']),
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? '') ?? now,
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? '') ?? now,
    );
  }

  Map<String, dynamic> toJson({bool includeLocalAudioPath = true}) => {
        'uid': uid,
        'title': title,
        'artist': artist,
        'originalKey': originalKey,
        'bpm': bpm,
        'timeSignature': timeSignature,
        'content': content,
        'tags': tags,
        if (includeLocalAudioPath) 'audioPath': audioPath,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
      };

  factory WorshipSong.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now();
    return WorshipSong(
      uid: _safeString(json['uid'], 'safe_${now.microsecondsSinceEpoch}'),
      title: _safeString(json['title'], 'Untitled Song'),
      artist: _safeString(json['artist'], ''),
      originalKey: _safeString(json['originalKey'], 'C'),
      bpm: _safeInt(json['bpm']),
      timeSignature: _safeString(json['timeSignature'], ''),
      content: _safeString(json['content'], ''),
      tags: _safeTags(json['tags']),
      audioPath: _safeNullableString(json['audioPath']),
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ?? now,
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? '') ?? now,
    );
  }
}
