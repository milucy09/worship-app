class CagedSuggestion {
  const CagedSuggestion({
    required this.chord,
    required this.shape,
    required this.fretPosition,
    required this.useCase,
  });

  final String chord;
  final String shape;
  final String fretPosition;
  final String useCase;

  String get copyText {
    return [
      'Chord: $chord',
      'Shape: $shape',
      'Position: $fretPosition',
      'Use Case: $useCase',
    ].join('\n');
  }
}
