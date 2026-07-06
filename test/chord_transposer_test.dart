import 'package:flutter_test/flutter_test.dart';
import 'package:worship_team_chords/core/chord_transposer.dart';

void main() {
  test('transposes inline chords including slash bass notes', () {
    final result = ChordTransposer.transposeText(
      '[Verse]\n{G}Grace {D/F#}flows {Em7}down',
      fromKey: 'G',
      toKey: 'A',
      preferFlats: false,
    );
    expect(result, '[Verse]\n{A}Grace {E/G#}flows {F#m7}down');
  });

  test('uses flats when requested', () {
    expect(
      ChordTransposer.transposeChord('A', 1, true),
      'Bb',
    );
  });
}
