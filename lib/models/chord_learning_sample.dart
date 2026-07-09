class ChordLearningSample {
  const ChordLearningSample({
    required this.id,
    required this.songUid,
    required this.songTitle,
    required this.songKey,
    required this.detectedChord,
    required this.correctedChord,
    required this.source,
    required this.timeMs,
    required this.bpm,
    required this.beatsPerBar,
    required this.originalConfidence,
    required this.learnedConfidence,
    required this.uses,
    required this.verified,
    required this.createdAtMs,
    required this.updatedAtMs,
    this.analyzerNote = '',
  });

  final String id;
  final String songUid;
  final String songTitle;
  final String songKey;
  final String detectedChord;
  final String correctedChord;
  final String source;
  final int timeMs;
  final int bpm;
  final int beatsPerBar;
  final int originalConfidence;
  final int learnedConfidence;
  final int uses;
  final bool verified;
  final int createdAtMs;
  final int updatedAtMs;
  final String analyzerNote;

  bool get isCorrection => detectedChord.trim() != correctedChord.trim();

  ChordLearningSample copyWith({
    String? id,
    String? songUid,
    String? songTitle,
    String? songKey,
    String? detectedChord,
    String? correctedChord,
    String? source,
    int? timeMs,
    int? bpm,
    int? beatsPerBar,
    int? originalConfidence,
    int? learnedConfidence,
    int? uses,
    bool? verified,
    int? createdAtMs,
    int? updatedAtMs,
    String? analyzerNote,
  }) {
    return ChordLearningSample(
      id: id ?? this.id,
      songUid: songUid ?? this.songUid,
      songTitle: songTitle ?? this.songTitle,
      songKey: songKey ?? this.songKey,
      detectedChord: detectedChord ?? this.detectedChord,
      correctedChord: correctedChord ?? this.correctedChord,
      source: source ?? this.source,
      timeMs: timeMs ?? this.timeMs,
      bpm: bpm ?? this.bpm,
      beatsPerBar: beatsPerBar ?? this.beatsPerBar,
      originalConfidence: originalConfidence ?? this.originalConfidence,
      learnedConfidence: learnedConfidence ?? this.learnedConfidence,
      uses: uses ?? this.uses,
      verified: verified ?? this.verified,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      analyzerNote: analyzerNote ?? this.analyzerNote,
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'songUid': songUid,
      'songTitle': songTitle,
      'songKey': songKey,
      'detectedChord': detectedChord,
      'correctedChord': correctedChord,
      'source': source,
      'timeMs': timeMs,
      'bpm': bpm,
      'beatsPerBar': beatsPerBar,
      'originalConfidence': originalConfidence,
      'learnedConfidence': learnedConfidence,
      'uses': uses,
      'verified': verified,
      'createdAtMs': createdAtMs,
      'updatedAtMs': updatedAtMs,
      'analyzerNote': analyzerNote,
    };
  }

  factory ChordLearningSample.fromJson(Map<String, dynamic> json) {
    return ChordLearningSample(
      id: '${json['id'] ?? ''}',
      songUid: '${json['songUid'] ?? ''}',
      songTitle: '${json['songTitle'] ?? ''}',
      songKey: '${json['songKey'] ?? ''}',
      detectedChord: '${json['detectedChord'] ?? ''}',
      correctedChord: '${json['correctedChord'] ?? ''}',
      source: '${json['source'] ?? 'manual'}',
      timeMs: _asInt(json['timeMs']),
      bpm: _asInt(json['bpm']),
      beatsPerBar: _asInt(json['beatsPerBar']),
      originalConfidence:
          _asInt(json['originalConfidence']).clamp(1, 99).toInt(),
      learnedConfidence: _asInt(json['learnedConfidence']).clamp(1, 99).toInt(),
      uses: _asInt(json['uses']).clamp(1, 999999).toInt(),
      verified: json['verified'] == true,
      createdAtMs: _asInt(json['createdAtMs']),
      updatedAtMs: _asInt(json['updatedAtMs']),
      analyzerNote: '${json['analyzerNote'] ?? ''}',
    );
  }

  static int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.round();
    return int.tryParse('$value') ?? 0;
  }
}
