class ChordTransposer {
  static const List<String> sharpNotes = [
    'C',
    'C#',
    'D',
    'D#',
    'E',
    'F',
    'F#',
    'G',
    'G#',
    'A',
    'A#',
    'B',
  ];

  static const List<String> flatNotes = [
    'C',
    'Db',
    'D',
    'Eb',
    'E',
    'F',
    'Gb',
    'G',
    'Ab',
    'A',
    'Bb',
    'B',
  ];

  static final RegExp _notePattern = RegExp(r'^([A-Ga-g])([#b]?)(.*)$');
  static final RegExp _chordTokenPattern = RegExp(r'\{([^{}]+)\}');

  static int noteIndex(String note) {
    final normalized = note.trim();
    final sharpIndex = sharpNotes.indexOf(normalized);
    if (sharpIndex >= 0) return sharpIndex;
    final flatIndex = flatNotes.indexOf(normalized);
    if (flatIndex >= 0) return flatIndex;
    throw FormatException('Unsupported note: $note');
  }

  static int interval(String fromKey, String toKey) {
    return (noteIndex(toKey) - noteIndex(fromKey)) % 12;
  }

  static String transposeText(
    String source, {
    required String fromKey,
    required String toKey,
    required bool preferFlats,
  }) {
    final semitones = interval(fromKey, toKey);
    return source.replaceAllMapped(_chordTokenPattern, (match) {
      final chord = match.group(1)!;
      return '{${transposeChord(chord, semitones, preferFlats)}}';
    });
  }

  static String transposeChord(
    String chord,
    int semitones,
    bool preferFlats,
  ) {
    final trimmed = chord.trim();
    if (trimmed.isEmpty || trimmed == 'N.C.' || trimmed == 'NC') {
      return trimmed;
    }

    final slashParts = trimmed.split('/');
    final main = _transposeSingle(slashParts.first, semitones, preferFlats);
    if (slashParts.length == 1) return main;

    final bass = _transposeSingle(slashParts[1], semitones, preferFlats);
    return '$main/$bass';
  }

  static String _transposeSingle(
    String value,
    int semitones,
    bool preferFlats,
  ) {
    final match = _notePattern.firstMatch(value);
    if (match == null) return value;

    final root = '${match.group(1)!.toUpperCase()}${match.group(2)!}';
    final suffix = match.group(3)!;
    final notes = preferFlats ? flatNotes : sharpNotes;
    final index = noteIndex(root);
    final transposed = notes[(index + semitones) % 12];
    return '$transposed$suffix';
  }

  static List<String> extractChordProgression(String source) {
    final seen = <String>[];
    for (final match in _chordTokenPattern.allMatches(source)) {
      final chord = match.group(1)!.trim();
      if (chord.isNotEmpty && chord != 'N.C.' && chord != 'NC') {
        seen.add(chord);
      }
    }
    return seen;
  }

  static String normalizeForSample(String chord) {
    final main = chord.split('/').first.trim();
    final match = _notePattern.firstMatch(main);
    if (match == null) return 'C';
    final root = '${match.group(1)!.toUpperCase()}${match.group(2)!}';
    final suffix = match.group(3)!.toLowerCase();
    final rootName = sharpNotes[noteIndex(root)].replaceAll('#', 's');
    final minor = suffix.startsWith('m') && !suffix.startsWith('maj');
    return '${rootName}_${minor ? 'min' : 'maj'}';
  }
}
