import '../core/chord_transposer.dart';

class VocalKeySuggestion {
  const VocalKeySuggestion({
    required this.key,
    required this.lowNote,
    required this.highNote,
    required this.score,
    required this.status,
  });

  final String key;
  final String lowNote;
  final String highNote;
  final int score;
  final String status;
}

class VocalKeyHelper {
  VocalKeyHelper._();

  static const List<String> _sharpNotes = <String>[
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

  static const List<String> _flatNotes = <String>[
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

  static const Map<String, int> _noteBase = <String, int>{
    'C': 0,
    'B#': 0,
    'C#': 1,
    'DB': 1,
    'D': 2,
    'D#': 3,
    'EB': 3,
    'E': 4,
    'FB': 4,
    'E#': 5,
    'F': 5,
    'F#': 6,
    'GB': 6,
    'G': 7,
    'G#': 8,
    'AB': 8,
    'A': 9,
    'A#': 10,
    'BB': 10,
    'B': 11,
    'CB': 11,
  };

  static int? noteToMidi(String input) {
    final trimmed = input.trim();

    if (trimmed.isEmpty) {
      return null;
    }

    final match = RegExp(r'^([A-Ga-g])([#bB]?)(-?\d+)$').firstMatch(trimmed);

    if (match == null) {
      return null;
    }

    final name = '${match.group(1)!.toUpperCase()}${match.group(2) ?? ''}'
        .toUpperCase();

    final octave = int.tryParse(match.group(3)!);

    if (octave == null) {
      return null;
    }

    final base = _noteBase[name];

    if (base == null) {
      return null;
    }

    return (octave + 1) * 12 + base;
  }

  static String midiToNote(
    int midi, {
    required bool preferFlats,
  }) {
    final octave = (midi ~/ 12) - 1;
    final noteIndex = midi % 12;
    final note = preferFlats ? _flatNotes[noteIndex] : _sharpNotes[noteIndex];

    return '$note$octave';
  }

  static List<VocalKeySuggestion> suggestKeys({
    required String originalKey,
    required String singerLowNote,
    required String singerHighNote,
    required String songLowNote,
    required String songHighNote,
    required bool preferFlats,
  }) {
    final singerLow = noteToMidi(singerLowNote);
    final singerHigh = noteToMidi(singerHighNote);
    final songLow = noteToMidi(songLowNote);
    final songHigh = noteToMidi(songHighNote);

    if (singerLow == null ||
        singerHigh == null ||
        songLow == null ||
        songHigh == null) {
      return const <VocalKeySuggestion>[];
    }

    final notes = preferFlats ? ChordTransposer.flatNotes : ChordTransposer.sharpNotes;
    final originalIndex = _safeKeyIndex(originalKey, notes);

    final suggestions = <VocalKeySuggestion>[];

    for (var targetIndex = 0; targetIndex < notes.length; targetIndex++) {
      final semitoneShift = targetIndex - originalIndex;

      final shiftedLow = songLow + semitoneShift;
      final shiftedHigh = songHigh + semitoneShift;

      var score = 100;

      if (shiftedLow < singerLow) {
        score -= (singerLow - shiftedLow) * 15;
      }

      if (shiftedHigh > singerHigh) {
        score -= (shiftedHigh - singerHigh) * 20;
      }

      final topMargin = singerHigh - shiftedHigh;
      final bottomMargin = shiftedLow - singerLow;

      if (topMargin >= 2 && bottomMargin >= 1) {
        score += 10;
      }

      if (topMargin < 0 || bottomMargin < 0) {
        score -= 30;
      }

      score = score.clamp(0, 100);

      final status = _statusForScore(score);

      suggestions.add(
        VocalKeySuggestion(
          key: notes[targetIndex],
          lowNote: midiToNote(
            shiftedLow,
            preferFlats: preferFlats,
          ),
          highNote: midiToNote(
            shiftedHigh,
            preferFlats: preferFlats,
          ),
          score: score,
          status: status,
        ),
      );
    }

    suggestions.sort((a, b) => b.score.compareTo(a.score));

    return suggestions;
  }

  static int _safeKeyIndex(String key, List<String> notes) {
    final directIndex = notes.indexOf(key);

    if (directIndex >= 0) {
      return directIndex;
    }

    final transposerIndex = ChordTransposer.noteIndex(key);

    if (transposerIndex >= 0 && transposerIndex < notes.length) {
      return transposerIndex;
    }

    return 0;
  }

  static String _statusForScore(int score) {
    if (score >= 90) {
      return 'Best';
    }

    if (score >= 75) {
      return 'Good';
    }

    if (score >= 55) {
      return 'Possible';
    }

    return 'Hard';
  }
}