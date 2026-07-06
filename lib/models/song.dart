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
    return WorshipSong(
      uid: map['uid']! as String,
      title: map['title']! as String,
      artist: (map['artist'] as String?) ?? '',
      originalKey: (map['original_key'] as String?) ?? 'C',
      bpm: (map['bpm'] as int?) ?? 72,
      timeSignature: (map['time_signature'] as String?) ?? '4/4',
      content: (map['content'] as String?) ?? '',
      tags: List<String>.from(
        jsonDecode((map['tags_json'] as String?) ?? '[]') as List<dynamic>,
      ),
      audioPath: map['audio_path'] as String?,
      createdAt: DateTime.tryParse((map['created_at'] as String?) ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse((map['updated_at'] as String?) ?? '') ??
          DateTime.now(),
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
    return WorshipSong(
      uid: json['uid'] as String,
      title: (json['title'] as String?) ?? 'Untitled Song',
      artist: (json['artist'] as String?) ?? '',
      originalKey: (json['originalKey'] as String?) ?? 'C',
      bpm: (json['bpm'] as num?)?.toInt() ?? 72,
      timeSignature: (json['timeSignature'] as String?) ?? '4/4',
      content: (json['content'] as String?) ?? '',
      tags: List<String>.from((json['tags'] as List<dynamic>?) ?? const []),
      audioPath: json['audioPath'] as String?,
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse((json['updatedAt'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}
