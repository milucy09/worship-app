import 'dart:convert';

class LineupEntry {
  final String songUid;
  final String leader;
  final String keyOverride;

  const LineupEntry({
    required this.songUid,
    this.leader = '',
    this.keyOverride = '',
  });

  LineupEntry copyWith({
    String? songUid,
    String? leader,
    String? keyOverride,
  }) {
    return LineupEntry(
      songUid: songUid ?? this.songUid,
      leader: leader ?? this.leader,
      keyOverride: keyOverride ?? this.keyOverride,
    );
  }

  Map<String, dynamic> toJson() => {
        'songUid': songUid,
        'leader': leader,
        'keyOverride': keyOverride,
      };

  factory LineupEntry.fromJson(Map<String, dynamic> json) {
    return LineupEntry(
      songUid: json['songUid'] as String,
      leader: (json['leader'] as String?) ?? '',
      keyOverride: (json['keyOverride'] as String?) ?? '',
    );
  }
}

class WorshipLineup {
  final String uid;
  final String name;
  final DateTime serviceDate;
  final String notes;
  final List<LineupEntry> entries;

  const WorshipLineup({
    required this.uid,
    required this.name,
    required this.serviceDate,
    required this.notes,
    required this.entries,
  });

  WorshipLineup copyWith({
    String? uid,
    String? name,
    DateTime? serviceDate,
    String? notes,
    List<LineupEntry>? entries,
  }) {
    return WorshipLineup(
      uid: uid ?? this.uid,
      name: name ?? this.name,
      serviceDate: serviceDate ?? this.serviceDate,
      notes: notes ?? this.notes,
      entries: entries ?? this.entries,
    );
  }

  Map<String, Object?> toDbMap() => {
        'uid': uid,
        'name': name,
        'service_date': serviceDate.toIso8601String(),
        'notes': notes,
        'entries_json': jsonEncode(entries.map((e) => e.toJson()).toList()),
      };

  factory WorshipLineup.fromDbMap(Map<String, Object?> map) {
    final rawEntries = jsonDecode(
      (map['entries_json'] as String?) ?? '[]',
    ) as List<dynamic>;
    return WorshipLineup(
      uid: map['uid']! as String,
      name: (map['name'] as String?) ?? 'Lineup',
      serviceDate:
          DateTime.tryParse((map['service_date'] as String?) ?? '') ??
              DateTime.now(),
      notes: (map['notes'] as String?) ?? '',
      entries: rawEntries
          .map((e) => LineupEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'name': name,
        'serviceDate': serviceDate.toIso8601String(),
        'notes': notes,
        'entries': entries.map((e) => e.toJson()).toList(),
      };

  factory WorshipLineup.fromJson(Map<String, dynamic> json) {
    return WorshipLineup(
      uid: json['uid'] as String,
      name: (json['name'] as String?) ?? 'Lineup',
      serviceDate:
          DateTime.tryParse((json['serviceDate'] as String?) ?? '') ??
              DateTime.now(),
      notes: (json['notes'] as String?) ?? '',
      entries: ((json['entries'] as List<dynamic>?) ?? const [])
          .map((e) => LineupEntry.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}
