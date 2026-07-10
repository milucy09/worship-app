class ChordTimelineMarker {
  const ChordTimelineMarker({
    required this.id,
    required this.timeMs,
    required this.chord,
    this.note = '',
    this.durationMs,
    this.confidence,
    this.source = '',
    this.verified = false,
    this.continued = false,
  });

  final String id;
  final int timeMs;
  final String chord;
  final String note;

  /// Optional length of the block. Older saved data may not have this.
  final int? durationMs;

  /// Optional analyzer confidence from 0.0 to 1.0 or 0 to 100.
  final double? confidence;

  /// Example: manual, server, offline, learned, verified.
  final String source;

  /// True only after the user confirms/corrects the marker.
  final bool verified;

  /// UI-only flag. Used to show the currently active chord in empty cells.
  /// It is not required for saved marker data.
  final bool continued;

  int? get endTimeMs {
    final value = durationMs;
    if (value == null || value <= 0) return null;
    return timeMs + value;
  }

  bool get hasDuration => durationMs != null && durationMs! > 0;
  bool get isAnalyzerDraft =>
      !verified && source != 'manual' && source != 'verified';

  ChordTimelineMarker copyWith({
    String? id,
    int? timeMs,
    String? chord,
    String? note,
    int? durationMs,
    bool clearDurationMs = false,
    double? confidence,
    bool clearConfidence = false,
    String? source,
    bool? verified,
    bool? continued,
  }) {
    return ChordTimelineMarker(
      id: id ?? this.id,
      timeMs: timeMs ?? this.timeMs,
      chord: chord ?? this.chord,
      note: note ?? this.note,
      durationMs: clearDurationMs ? null : (durationMs ?? this.durationMs),
      confidence: clearConfidence ? null : (confidence ?? this.confidence),
      source: source ?? this.source,
      verified: verified ?? this.verified,
      continued: continued ?? this.continued,
    );
  }

  Map<String, Object?> toJson() {
    return <String, Object?>{
      'id': id,
      'timeMs': timeMs,
      'chord': chord,
      'note': note,
      if (durationMs != null) 'durationMs': durationMs,
      if (confidence != null) 'confidence': confidence,
      if (source.isNotEmpty) 'source': source,
      if (verified) 'verified': verified,
    };
  }

  Map<String, Object?> toMap() => toJson();

  factory ChordTimelineMarker.fromMap(Map<String, dynamic> map) {
    return ChordTimelineMarker.fromJson(map);
  }

  factory ChordTimelineMarker.fromJson(Map<String, dynamic> json) {
    return ChordTimelineMarker(
      id: _asString(json['id'],
          fallback: DateTime.now().microsecondsSinceEpoch.toString()),
      timeMs: _asInt(json['timeMs']),
      chord: _asString(json['chord']),
      note: _asString(json['note']),
      durationMs:
          json.containsKey('durationMs') ? _asInt(json['durationMs']) : null,
      confidence:
          json.containsKey('confidence') ? _asDouble(json['confidence']) : null,
      source: _asString(json['source']),
      verified: json['verified'] == true,
    );
  }

  static int _asInt(dynamic value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.round();
    if (value is String) return int.tryParse(value.trim()) ?? fallback;
    return fallback;
  }

  static double _asDouble(dynamic value, {double fallback = 0}) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim()) ?? fallback;
    return fallback;
  }

  static String _asString(dynamic value, {String fallback = ''}) {
    if (value == null) return fallback;
    final text = value.toString().trim();
    return text.isEmpty ? fallback : text;
  }
}
