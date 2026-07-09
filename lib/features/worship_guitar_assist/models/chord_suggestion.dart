class ChordSuggestion {
  const ChordSuggestion({
    required this.originalProgression,
    required this.suggestedProgression,
    required this.reason,
    required this.difficulty,
    required this.type,
    this.section,
    this.detectedChord,
    this.cleanChord,
    this.worshipColorOption,
    this.warning,
  });

  final String originalProgression;
  final String suggestedProgression;
  final String reason;
  final String difficulty;
  final String type;
  final String? section;
  final String? detectedChord;
  final String? cleanChord;
  final String? worshipColorOption;
  final String? warning;

  bool get isCleanMode => detectedChord != null && cleanChord != null;
  bool get hasWarning => (warning ?? '').trim().isNotEmpty;

  String get copyText {
    final buffer = StringBuffer();

    buffer.writeln('Type: $type');

    if ((section ?? '').trim().isNotEmpty) {
      buffer.writeln('Section: $section');
    }

    if (isCleanMode) {
      buffer.writeln('Detected: $detectedChord');
      buffer.writeln('Clean Version: $cleanChord');

      if ((worshipColorOption ?? '').trim().isNotEmpty) {
        buffer.writeln('Worship Color Option: $worshipColorOption');
      }
    } else {
      buffer.writeln('Original: $originalProgression');
      buffer.writeln('Suggested: $suggestedProgression');
    }

    if (hasWarning) {
      buffer.writeln('Warning: $warning');
    }

    buffer.writeln('Why: $reason');
    buffer.writeln('Difficulty: $difficulty');

    return buffer.toString().trim();
  }
}
