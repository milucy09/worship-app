class ChordTimelineMarker {
  const ChordTimelineMarker({
    required this.id,
    required this.timeMs,
    required this.chord,
    this.note = '',
  });

  final String id;
  final int timeMs;
  final String chord;
  final String note;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'timeMs': timeMs,
      'chord': chord,
      'note': note,
    };
  }

  factory ChordTimelineMarker.fromJson(Map<String, dynamic> json) {
    return ChordTimelineMarker(
      id: (json['id'] as String?) ?? '',
      timeMs: (json['timeMs'] as num?)?.toInt() ?? 0,
      chord: (json['chord'] as String?) ?? '',
      note: (json['note'] as String?) ?? '',
    );
  }

  ChordTimelineMarker copyWith({
    String? id,
    int? timeMs,
    String? chord,
    String? note,
  }) {
    return ChordTimelineMarker(
      id: id ?? this.id,
      timeMs: timeMs ?? this.timeMs,
      chord: chord ?? this.chord,
      note: note ?? this.note,
    );
  }
}
