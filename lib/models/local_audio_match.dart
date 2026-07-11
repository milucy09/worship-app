class LocalAudioMatch {
  const LocalAudioMatch({
    required this.path,
    required this.fileName,
    required this.score,
    required this.reason,
    this.sizeBytes = 0,
    this.modifiedAt,
  });

  final String path;
  final String fileName;
  final double score;
  final String reason;
  final int sizeBytes;
  final DateTime? modifiedAt;

  bool get isStrongMatch => score >= 0.94;
  bool get isPossibleMatch => score >= 0.90;

  String get scoreLabel => '${(score * 100).round()}% match';

  Map<String, Object?> toJson() => <String, Object?>{
        'path': path,
        'fileName': fileName,
        'score': score,
        'reason': reason,
        'sizeBytes': sizeBytes,
        'modifiedAt': modifiedAt?.toIso8601String(),
      };

  factory LocalAudioMatch.fromJson(Map<String, Object?> json) {
    return LocalAudioMatch(
      path: (json['path'] as String?) ?? '',
      fileName: (json['fileName'] as String?) ?? '',
      score: ((json['score'] as num?) ?? 0).toDouble(),
      reason: (json['reason'] as String?) ?? '',
      sizeBytes: ((json['sizeBytes'] as num?) ?? 0).toInt(),
      modifiedAt: DateTime.tryParse((json['modifiedAt'] as String?) ?? ''),
    );
  }
}
