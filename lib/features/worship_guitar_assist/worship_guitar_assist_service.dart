import 'models/caged_suggestion.dart';
import 'models/chord_suggestion.dart';
import 'models/worship_instrument_guide.dart';

class WorshipGuitarAssistService {
  const WorshipGuitarAssistService();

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

  static const Map<String, String> _flatToSharp = <String, String>{
    'DB': 'C#',
    'EB': 'D#',
    'GB': 'F#',
    'AB': 'G#',
    'BB': 'A#',
  };

  WorshipSongAnalysis analyzeSongContent({
    required String key,
    required String content,
  }) {
    final normalizedKey = normalizeKey(key);
    final sectionProgressions = extractSectionProgressions(content);
    final cleanSectionProgressions = <String, List<String>>{};

    for (final entry in sectionProgressions.entries) {
      final cleaned = <String>[];

      for (final chord in entry.value) {
        final clean = cleanWorshipChord(chord);

        if (clean.isEmpty) continue;
        if (cleaned.isEmpty || cleaned.last != clean) {
          cleaned.add(clean);
        }
      }

      if (cleaned.isNotEmpty) {
        cleanSectionProgressions[entry.key] = cleaned;
      }
    }

    final sourceSections = cleanSectionProgressions.isEmpty
        ? <String, List<String>>{
            'Song': defaultProgressionForKey(normalizedKey),
          }
        : cleanSectionProgressions;

    final progression = <String>[];

    for (final chords in sourceSections.values) {
      for (final chord in chords) {
        if (progression.isEmpty || progression.last != chord) {
          progression.add(chord);
        }
      }
    }

    final uniqueChords = <String>[];

    for (final chord in progression) {
      final clean = normalizeChord(chord);
      if (clean.isNotEmpty && !uniqueChords.contains(clean)) {
        uniqueChords.add(clean);
      }
    }

    return WorshipSongAnalysis(
      key: normalizedKey,
      sections: sourceSections.keys.toList(),
      progression: progression,
      uniqueChords: uniqueChords,
      sectionProgressions: sourceSections,
      rawSectionProgressions: sectionProgressions,
    );
  }

  Map<String, List<String>> extractSectionProgressions(String content) {
    final normalized = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final result = <String, List<String>>{};
    var currentSection = 'Song';

    void addChords(String section, List<String> chords) {
      if (chords.isEmpty) return;

      result.putIfAbsent(section, () => <String>[]);

      for (final chord in chords) {
        final clean = normalizeChord(chord);
        if (clean.isEmpty) continue;

        if (result[section]!.isEmpty || result[section]!.last != clean) {
          result[section]!.add(clean);
        }
      }
    }

    for (final rawLine in normalized.split('\n')) {
      final trimmedRight = rawLine.trimRight();
      final line = trimmedRight.trim();

      if (line.isEmpty) continue;
      if (line.startsWith('@youtube:')) continue;

      final sectionWithInline = _sectionWithInlineChords(line);

      if (sectionWithInline != null) {
        currentSection = sectionWithInline.section;
        result.putIfAbsent(currentSection, () => <String>[]);
        addChords(currentSection, sectionWithInline.chords);
        continue;
      }

      final section = sectionNameFromLine(line);

      if (section != null) {
        currentSection = section;
        result.putIfAbsent(currentSection, () => <String>[]);
        continue;
      }

      addChords(currentSection, extractChordsFromLine(trimmedRight));
    }

    result.removeWhere((_, chords) => chords.isEmpty);
    return result;
  }

  String? sectionNameFromLine(String line) {
    final bracketMatch = RegExp(r'^\s*\[([^\]]+)\]\s*$').firstMatch(line);
    final angleMatch = RegExp(r'^\s*<([^>]+)>\s*$').firstMatch(line);
    final colonMatch = RegExp(
      r'^\s*([A-Za-z][A-Za-z\s\-]*(?:\s+\d+)?)\s*:\s*$',
    ).firstMatch(line);

    final raw =
        bracketMatch?.group(1) ?? angleMatch?.group(1) ?? colonMatch?.group(1);

    if (raw == null) return null;

    return _normalizeSectionName(raw);
  }

  List<String> extractChordsFromLine(String line) {
    final braceChords = <String>[];
    final bracePattern = RegExp(r'\{\s*([^{}]+)\s*\}');

    for (final match in bracePattern.allMatches(line)) {
      final raw = match.group(1)?.trim();
      if (raw == null || raw.isEmpty) continue;

      final chord = normalizeChord(raw);

      if (isValidChord(chord)) {
        braceChords.add(chord);
      }
    }

    if (braceChords.isNotEmpty) {
      return _removeAdjacentDuplicates(braceChords);
    }

    return _extractPlainChordRow(line);
  }

  List<ChordSuggestion> suggestBetterChords({
    required String key,
    required List<String> progression,
    Map<String, List<String>>? sectionProgressions,
  }) {
    final suggestions = <ChordSuggestion>[];
    final source =
        sectionProgressions ?? <String, List<String>>{'Song': progression};
    final allRules = <_Rule>[
      ..._rulesForKey(key),
      ..._allCommonRulesExceptKey(key),
    ];

    for (final entry in source.entries) {
      final section = entry.key;
      final sectionProgression = entry.value.map(cleanWorshipChord).toList();

      for (final rule in allRules) {
        final matches = _findSequenceMatches(
          progression: sectionProgression,
          target: rule.original,
        );

        for (final _ in matches) {
          suggestions.add(
            ChordSuggestion(
              originalProgression: rule.original.join(' - '),
              suggestedProgression: rule.suggested.join(' - '),
              reason: rule.reason,
              difficulty: rule.difficulty,
              type: 'Better Chords',
              section: section,
            ),
          );
        }
      }
    }

    if (suggestions.isEmpty) {
      suggestions.addAll(_fallbackBetterSuggestions(key, source));
    }

    return _dedupeSuggestions(suggestions);
  }

  List<ChordSuggestion> suggestPassingChords({
    required String key,
    required List<String> progression,
    Map<String, List<String>>? sectionProgressions,
  }) {
    final suggestions = <ChordSuggestion>[];
    final source =
        sectionProgressions ?? <String, List<String>>{'Song': progression};
    final rules = <_Rule>[
      ..._passingRulesForKey(key),
      ..._allCommonPassingRulesExceptKey(key),
      ..._genericPassingRules(),
    ];

    for (final entry in source.entries) {
      final section = entry.key;
      final sectionProgression = entry.value.map(cleanWorshipChord).toList();

      for (final rule in rules) {
        final matches = _findSequenceMatches(
          progression: sectionProgression,
          target: rule.original,
        );

        for (final _ in matches) {
          suggestions.add(
            ChordSuggestion(
              originalProgression: rule.original.join(' - '),
              suggestedProgression: rule.suggested.join(' - '),
              reason: rule.reason,
              difficulty: rule.difficulty,
              type: 'Passing Chord',
              section: section,
            ),
          );
        }
      }
    }

    return _dedupeSuggestions(suggestions);
  }

  List<ChordSuggestion> suggestWorshipColorChords({
    required String key,
    required List<String> chords,
  }) {
    final output = <ChordSuggestion>[];
    final unique = _uniqueNormalized(chords.map(cleanWorshipChord));

    for (final chord in unique.take(18)) {
      final color = worshipColorForChord(chord);
      if (color == null || color == chord) continue;

      output.add(
        ChordSuggestion(
          originalProgression: chord,
          suggestedProgression: color,
          reason:
              'Use $color for intro, verse, soft chorus, pad feel, or a gentle worship build. Keep $chord as the readable main chart chord.',
          difficulty: color.contains('7') || color.contains('/')
              ? 'Intermediate'
              : 'Beginner',
          type: 'Worship Color Chord',
        ),
      );
    }

    return output;
  }

  List<ChordSuggestion> suggestCleanModeChords({
    required List<String> chords,
    required String key,
  }) {
    final output = <ChordSuggestion>[];
    final unique = _uniqueNormalized(chords);

    for (final chord in unique.take(24)) {
      final cleaned = cleanWorshipChord(chord);
      final colorOption = worshipColorForChord(cleaned) ?? chord;
      final warning = warningForChordInKey(chord: cleaned, key: key);

      if (cleaned == chord && warning == null) continue;

      output.add(
        ChordSuggestion(
          originalProgression: chord,
          suggestedProgression: cleaned,
          reason:
              'Worship Clean Mode keeps the readable chord for live worship charts while preserving the detected chord as a color option.',
          difficulty: warning == null ? 'Beginner' : 'Check',
          type: 'Worship Clean Mode',
          detectedChord: chord,
          cleanChord: cleaned,
          worshipColorOption: colorOption == cleaned ? chord : colorOption,
          warning: warning,
        ),
      );
    }

    return output;
  }

  List<CagedSuggestion> suggestCagedPositions({
    required String key,
    required List<String> chords,
  }) {
    final output = <CagedSuggestion>[];
    final unique = _uniqueNormalized(chords.map(cleanWorshipChord));

    for (final chord in unique.take(10)) {
      output.addAll(_cagedForChord(chord));
    }

    return output;
  }

  List<WorshipInstrumentGuide> generateBandArrangement({
    required String key,
    required int bpm,
    required List<String> sections,
    required Map<String, List<String>> sectionProgressions,
  }) {
    final output = <WorshipInstrumentGuide>[];

    final source = sectionProgressions.isEmpty
        ? <String, List<String>>{'Song': defaultProgressionForKey(key)}
        : sectionProgressions;

    for (final entry in source.entries) {
      final section = entry.key;
      final progression = entry.value.map(cleanWorshipChord).toList();
      final lower = section.toLowerCase();
      final isChorus = lower.contains('chorus') || lower.contains('refrain');
      final isVerse = lower.contains('verse');
      final isBridge = lower.contains('bridge');
      final isIntro = lower.contains('intro') || lower.contains('instrumental');
      final isOutro = lower.contains('outro') || lower.contains('ending');
      final slow = bpm <= 86;
      final progressionText =
          progression.isEmpty ? '' : progression.join(' - ');
      final bassLine = _bassLineFromProgression(progression);

      output.add(
        WorshipInstrumentGuide(
          section: section,
          progression: progressionText,
          rhythmGuitar: _rhythmGuide(
            isVerse: isVerse,
            isChorus: isChorus,
            isBridge: isBridge,
            isIntro: isIntro,
            isOutro: isOutro,
            slow: slow,
          ),
          leadGuitar: _leadGuide(
            isVerse: isVerse,
            isChorus: isChorus,
            isBridge: isBridge,
            isIntro: isIntro,
            isOutro: isOutro,
          ),
          bass: bassLine.isEmpty
              ? 'Play simple roots and lock with the kick drum.'
              : 'Follow roots/slash notes: $bassLine. Lock with the kick drum.',
          keyboard: _keyboardGuide(
            isVerse: isVerse,
            isChorus: isChorus,
            isBridge: isBridge,
            isIntro: isIntro,
            isOutro: isOutro,
          ),
          drums: _drumsGuide(
            isVerse: isVerse,
            isChorus: isChorus,
            isBridge: isBridge,
            isIntro: isIntro,
            isOutro: isOutro,
            slow: slow,
          ),
        ),
      );
    }

    return output;
  }

  String normalizeKey(String key) {
    final clean = key.trim().replaceAll('♯', '#').replaceAll('♭', 'b');
    if (clean.isEmpty) return 'C';

    final root = clean.substring(0, 1).toUpperCase();
    final accidental = clean.length > 1 ? clean.substring(1) : '';
    final normalized = '$root$accidental';

    return _flatToSharp[normalized.toUpperCase()] ?? normalized;
  }

  String normalizeChord(String value) {
    var chord = value
        .trim()
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll('♯', '#')
        .replaceAll('♭', 'b')
        .replaceAll('–', '-')
        .replaceAll('—', '-')
        .replaceAll(RegExp(r'\s+'), '');

    if (chord.isEmpty) return '';

    if (RegExp(r'^N\.?C\.?$', caseSensitive: false).hasMatch(chord)) {
      return 'N.C.';
    }

    chord = chord.replaceAll(RegExp(r'[,;]+$'), '');

    final slashParts = chord.split('/');
    final main = _cleanChordPart(slashParts.first);

    if (slashParts.length > 1) {
      final bass = normalizeKey(slashParts[1]);
      return '$main/$bass';
    }

    return main;
  }

  bool isValidChord(String chord) {
    final clean = normalizeChord(chord);

    return RegExp(
      r'^(?:[A-G](?:#|b)?(?:(?:maj|min|dim|aug|sus|add|m)\d*|\d+)?(?:/[A-G](?:#|b)?)?|N\.?C\.?)$',
      caseSensitive: false,
    ).hasMatch(clean);
  }

  String cleanWorshipChord(String chord) {
    final normalized = normalizeChord(chord);
    if (normalized.isEmpty || normalized == 'N.C.') return normalized;

    final slash =
        normalized.contains('/') ? '/${normalized.split('/').last}' : '';
    final main = normalized.split('/').first;
    final match = RegExp(r'^([A-G](?:#|b)?)(.*)$').firstMatch(main);
    if (match == null) return normalized;

    final root = normalizeKey(match.group(1) ?? main);
    final quality = (match.group(2) ?? '').toLowerCase();

    final minor = quality.startsWith('m') && !quality.startsWith('maj');

    if (minor) {
      return '${root}m$slash';
    }

    if (quality.contains('sus') || quality.contains('add')) {
      return '$root$slash';
    }

    if (quality == '2' || quality == '4') {
      return '$root$slash';
    }

    if (quality == 'maj7' || quality == '7') {
      return '$root$slash';
    }

    return normalized;
  }

  String? warningForChordInKey({
    required String chord,
    required String key,
  }) {
    final clean = cleanWorshipChord(chord);
    if (clean.isEmpty || clean == 'N.C.') return null;

    final root = clean.split('/').first;
    final bass = clean.contains('/') ? clean.split('/').last : null;
    final diatonic = _diatonicTriadsForKey(key);
    final diatonicRoots =
        diatonic.map((item) => item.replaceAll(RegExp(r'm|dim'), '')).toSet();

    if (!diatonic.contains(root)) {
      return '$root is outside the common chords in key of ${normalizeKey(key)}. Please verify before saving.';
    }

    if (bass != null && !diatonicRoots.contains(bass)) {
      return '$clean uses a bass note outside the key. Please verify the slash chord.';
    }

    return null;
  }

  String? worshipColorForChord(String chord) {
    final normalized = cleanWorshipChord(chord).split('/').first;
    final match = RegExp(r'^([A-G](?:#|b)?)(.*)$').firstMatch(normalized);
    if (match == null) return null;

    final root = normalizeKey(match.group(1) ?? normalized);
    final quality = (match.group(2) ?? '').toLowerCase();
    final minor = quality.startsWith('m') && !quality.startsWith('maj');

    if (minor) return '${root}m7';

    switch (root) {
      case 'C':
        return 'Cadd9';
      case 'D':
        return 'Dadd9';
      case 'E':
        return 'Esus4 / Eadd9';
      case 'F':
        return 'Fmaj7';
      case 'F#':
        return 'F#sus4';
      case 'G':
        return 'Gadd9';
      case 'A':
        return 'Asus4 / Aadd9';
      case 'B':
        return 'Bsus4';
      default:
        return '${root}add9';
    }
  }

  List<String> majorScaleNotes(String key) {
    final rootIndex = noteIndex(key);
    if (rootIndex < 0) return <String>[];

    const intervals = <int>[0, 2, 4, 5, 7, 9, 11];

    return intervals
        .map((interval) => _sharpNotes[(rootIndex + interval) % 12])
        .toList();
  }

  int noteIndex(String note) {
    final normalized = normalizeKey(note);
    return _sharpNotes.indexWhere((item) => item == normalized);
  }

  List<String> chordTones(String chord) {
    final clean = cleanWorshipChord(chord).split('/').first;
    final match = RegExp(r'^([A-G](?:#|b)?)(.*)$').firstMatch(clean);
    if (match == null) return <String>[];

    final root = normalizeKey(match.group(1) ?? clean);
    final quality = (match.group(2) ?? '').toLowerCase();
    final rootIndex = noteIndex(root);
    if (rootIndex < 0) return <String>[root];

    final minor = quality.startsWith('m') && !quality.startsWith('maj');
    final dim = quality.contains('dim');

    final intervals = dim
        ? <int>[0, 3, 6]
        : minor
            ? <int>[0, 3, 7]
            : <int>[0, 4, 7];

    return intervals
        .map((interval) => _sharpNotes[(rootIndex + interval) % 12])
        .toList();
  }

  List<String> defaultProgressionForKey(String key) {
    switch (normalizeKey(key)) {
      case 'C':
        return <String>['C', 'G', 'Am', 'F'];
      case 'G':
        return <String>['G', 'D', 'Em', 'C'];
      case 'D':
        return <String>['D', 'A', 'Bm', 'G'];
      case 'E':
        return <String>['E', 'B', 'C#m', 'A'];
      case 'A':
        return <String>['A', 'E', 'F#m', 'D'];
      case 'F':
        return <String>['F', 'C', 'Dm', 'A#'];
      default:
        return _diatonicTriadsForKey(key).take(6).toList();
    }
  }

  List<String> _diatonicTriadsForKey(String key) {
    final rootIndex = noteIndex(key);
    if (rootIndex < 0) return <String>[];

    const intervals = <int>[0, 2, 4, 5, 7, 9, 11];
    const qualities = <String>['', 'm', 'm', '', '', 'm', 'dim'];

    return List<String>.generate(intervals.length, (index) {
      final note = _sharpNotes[(rootIndex + intervals[index]) % 12];
      return '$note${qualities[index]}';
    });
  }

  List<_Rule> _rulesForKey(String key) {
    switch (normalizeKey(key)) {
      case 'C':
        return const <_Rule>[
          _Rule(
              ['C', 'G', 'Am', 'F'],
              ['C', 'G/B', 'Am', 'F'],
              'G/B connects C to Am with smooth bass movement: C → B → A.',
              'Beginner'),
          _Rule(['F', 'G', 'C'], ['F', 'Gsus4', 'G', 'C'],
              'Gsus4 adds worship tension before resolving to C.', 'Beginner'),
          _Rule(['C', 'F'], ['C', 'C/E', 'F'],
              'C/E creates a smoother lift into F.', 'Beginner'),
        ];
      case 'G':
        return const <_Rule>[
          _Rule(
              ['G', 'D', 'Em', 'C'],
              ['G', 'D/F#', 'Em', 'C'],
              'D/F# creates smooth descending bass movement: G → F# → E.',
              'Beginner'),
          _Rule(
              ['G', 'C'],
              ['G', 'G/B', 'C'],
              'G/B lifts into C with a worship-style passing bass note.',
              'Beginner'),
          _Rule(['C', 'D', 'G'], ['C', 'Dsus4', 'D', 'G'],
              'Dsus4 builds tension before resolving back to G.', 'Beginner'),
        ];
      case 'D':
        return const <_Rule>[
          _Rule([
            'D',
            'A',
            'Bm',
            'G'
          ], [
            'D',
            'A/C#',
            'Bm',
            'G'
          ], 'A/C# connects D to Bm smoothly using descending bass movement: D → C# → B.',
              'Beginner'),
          _Rule(['D', 'G'], ['D', 'D/F#', 'G'],
              'D/F# creates a smooth lift from D into G.', 'Beginner'),
          _Rule(
              ['G', 'A', 'D'],
              ['G', 'Asus4', 'A', 'D'],
              'Asus4 creates worship tension before resolving to D.',
              'Beginner'),
        ];
      case 'E':
        return const <_Rule>[
          _Rule([
            'E',
            'B',
            'C#m',
            'A'
          ], [
            'E',
            'B/D#',
            'C#m',
            'A'
          ], 'B/D# connects E to C#m with descending bass movement: E → D# → C#.',
              'Beginner'),
          _Rule(['E', 'A'], ['E', 'E/G#', 'A'],
              'E/G# creates a smooth lift from E into A.', 'Beginner'),
          _Rule(['A', 'B', 'E'], ['A', 'Bsus4', 'B', 'E'],
              'Bsus4 adds worship tension before resolving to E.', 'Beginner'),
        ];
      case 'A':
        return const <_Rule>[
          _Rule([
            'A',
            'E',
            'F#m',
            'D'
          ], [
            'A',
            'E/G#',
            'F#m',
            'D'
          ], 'E/G# connects A to F#m using descending bass movement: A → G# → F#.',
              'Beginner'),
          _Rule(['A', 'D'], ['A', 'A/C#', 'D'],
              'A/C# creates a smooth lift from A into D.', 'Beginner'),
          _Rule(['D', 'E', 'A'], ['D', 'Esus4', 'E', 'A'],
              'Esus4 adds worship tension before resolving to A.', 'Beginner'),
        ];
      case 'F':
        return const <_Rule>[
          _Rule(
              ['F', 'C', 'Dm', 'A#'],
              ['F', 'C/E', 'Dm', 'A#'],
              'C/E connects F to Dm with descending bass movement: F → E → D.',
              'Beginner'),
          _Rule(['F', 'A#'], ['F', 'F/A', 'A#'],
              'F/A creates a smooth lift from F into Bb/A#.', 'Beginner'),
          _Rule(
              ['A#', 'C', 'F'],
              ['A#', 'Csus4', 'C', 'F'],
              'Csus4 creates worship tension before resolving to F.',
              'Beginner'),
        ];
      default:
        return const <_Rule>[];
    }
  }

  List<_Rule> _passingRulesForKey(String key) {
    switch (normalizeKey(key)) {
      case 'C':
        return const <_Rule>[
          _Rule(['C', 'Am'], ['C', 'G/B', 'Am'],
              'G/B creates a descending bass line from C to Am.', 'Beginner'),
        ];
      case 'G':
        return const <_Rule>[
          _Rule(['G', 'Em'], ['G', 'D/F#', 'Em'],
              'D/F# connects G to Em with smooth bass movement.', 'Beginner'),
        ];
      case 'D':
        return const <_Rule>[
          _Rule(['D', 'Bm'], ['D', 'A/C#', 'Bm'],
              'A/C# connects D to Bm with smooth bass movement.', 'Beginner'),
        ];
      case 'E':
        return const <_Rule>[
          _Rule(['E', 'C#m'], ['E', 'B/D#', 'C#m'],
              'B/D# connects E to C#m with smooth bass movement.', 'Beginner'),
        ];
      case 'A':
        return const <_Rule>[
          _Rule(['A', 'F#m'], ['A', 'E/G#', 'F#m'],
              'E/G# connects A to F#m with smooth bass movement.', 'Beginner'),
        ];
      case 'F':
        return const <_Rule>[
          _Rule(['F', 'Dm'], ['F', 'C/E', 'Dm'],
              'C/E connects F to Dm with smooth bass movement.', 'Beginner'),
        ];
      default:
        return const <_Rule>[];
    }
  }

  List<_Rule> _allCommonRulesExceptKey(String key) {
    final active = normalizeKey(key);
    final output = <_Rule>[];
    for (final item in <String>['C', 'G', 'D', 'E', 'A', 'F']) {
      if (item == active) continue;
      output.addAll(_rulesForKey(item));
    }
    return output;
  }

  List<_Rule> _allCommonPassingRulesExceptKey(String key) {
    final active = normalizeKey(key);
    final output = <_Rule>[];
    for (final item in <String>['C', 'G', 'D', 'E', 'A', 'F']) {
      if (item == active) continue;
      output.addAll(_passingRulesForKey(item));
    }
    return output;
  }

  List<_Rule> _genericPassingRules() {
    return const <_Rule>[
      _Rule(['C', 'F'], ['C', 'C/E', 'F'], 'C/E creates a smooth lift into F.',
          'Beginner'),
      _Rule(['D', 'G'], ['D', 'D/F#', 'G'],
          'D/F# creates a smooth lift into G.', 'Beginner'),
      _Rule(['E', 'A'], ['E', 'E/G#', 'A'],
          'E/G# creates a smooth lift into A.', 'Beginner'),
      _Rule(['G', 'C'], ['G', 'G/B', 'C'], 'G/B creates a smooth lift into C.',
          'Beginner'),
      _Rule(['A', 'D'], ['A', 'A/C#', 'D'],
          'A/C# creates a smooth lift into D.', 'Beginner'),
    ];
  }

  List<ChordSuggestion> _fallbackBetterSuggestions(
    String key,
    Map<String, List<String>> sectionProgressions,
  ) {
    final suggestions = <ChordSuggestion>[];

    for (final entry in sectionProgressions.entries.take(3)) {
      final chords = entry.value.map(cleanWorshipChord).toList();
      if (chords.length < 3) continue;

      final suggested = <String>[];

      for (var index = 0; index < chords.length; index++) {
        final chord = chords[index];
        final next = index + 1 < chords.length ? chords[index + 1] : null;

        suggested.add(chord);

        if (next == null) continue;

        final passing = _passingBetween(chord, next);
        if (passing != null && !suggested.contains(passing)) {
          suggested.add(passing);
        }
      }

      if (suggested.join('|') == chords.join('|')) continue;

      suggestions.add(
        ChordSuggestion(
          originalProgression: _shortProgression(chords),
          suggestedProgression: _shortProgression(suggested),
          reason:
              'This keeps the original chords but adds a simple worship passing chord when the movement naturally leads to the next chord.',
          difficulty: 'Beginner',
          type: 'Better Chords',
          section: entry.key,
        ),
      );
    }

    if (suggestions.isEmpty) {
      final defaultProgression = defaultProgressionForKey(key);
      final defaultSuggested = _defaultSuggestedForKey(key);

      if (defaultSuggested.isNotEmpty) {
        suggestions.add(
          ChordSuggestion(
            originalProgression: defaultProgression.join(' - '),
            suggestedProgression: defaultSuggested.join(' - '),
            reason:
                'Common worship option for key of ${normalizeKey(key)}. Use as a reference if your song section uses this movement.',
            difficulty: 'Beginner',
            type: 'Better Chords',
            section: 'Reference',
          ),
        );
      }
    }

    return suggestions;
  }

  List<String> _defaultSuggestedForKey(String key) {
    switch (normalizeKey(key)) {
      case 'C':
        return <String>['C', 'G/B', 'Am', 'F'];
      case 'G':
        return <String>['G', 'D/F#', 'Em', 'C'];
      case 'D':
        return <String>['D', 'A/C#', 'Bm', 'G'];
      case 'E':
        return <String>['E', 'B/D#', 'C#m', 'A'];
      case 'A':
        return <String>['A', 'E/G#', 'F#m', 'D'];
      case 'F':
        return <String>['F', 'C/E', 'Dm', 'A#'];
      default:
        return <String>[];
    }
  }

  String? _passingBetween(String from, String to) {
    final a = cleanWorshipChord(from);
    final b = cleanWorshipChord(to);

    if (a == 'C' && b == 'F') return 'C/E';
    if (a == 'D' && b == 'G') return 'D/F#';
    if (a == 'E' && b == 'A') return 'E/G#';
    if (a == 'G' && b == 'C') return 'G/B';
    if (a == 'A' && b == 'D') return 'A/C#';
    if (a == 'C' && b == 'Am') return 'G/B';
    if (a == 'G' && b == 'Em') return 'D/F#';
    if (a == 'D' && b == 'Bm') return 'A/C#';
    if (a == 'E' && b == 'C#m') return 'B/D#';
    if (a == 'A' && b == 'F#m') return 'E/G#';
    if (a == 'F' && b == 'Dm') return 'C/E';

    return null;
  }

  List<CagedSuggestion> _cagedForChord(String chord) {
    final clean = cleanWorshipChord(chord).split('/').first;
    final match = RegExp(r'^([A-G](?:#|b)?)(.*)$').firstMatch(clean);
    final root = match?.group(1) ?? clean;
    final quality = (match?.group(2) ?? '').toLowerCase();
    final minor = quality.startsWith('m') && !quality.startsWith('maj');

    if (minor) {
      return <CagedSuggestion>[
        CagedSuggestion(
          chord: clean,
          shape: 'Am shape',
          fretPosition: 'Low to middle neck',
          useCase:
              'Common minor bar shape. Good for rhythm layering and acoustic worship.',
        ),
        CagedSuggestion(
          chord: clean,
          shape: 'Em shape',
          fretPosition: 'Middle neck',
          useCase:
              'Good for stronger worship build, swells, and second-guitar voicing.',
        ),
        CagedSuggestion(
          chord: clean,
          shape: 'Triads',
          fretPosition: 'Strings 1, 2, and 3',
          useCase:
              'Good for lead guitar fills, high worship lines, and delay picking.',
        ),
      ];
    }

    final openUse = switch (root) {
      'C' =>
        'Open C shape is good for warm rhythm guitar and acoustic worship.',
      'D' =>
        'Open D shape is good for rhythm guitar and simple worship strumming.',
      'E' =>
        'Open E shape is strong for rhythm guitar and bigger praise sections.',
      'G' =>
        'Open G shape is good for full rhythm guitar and acoustic worship.',
      'A' =>
        'Open A shape is useful for rhythm guitar and simple worship songs.',
      _ =>
        'Use nearby CAGED shapes to avoid playing the same voicing as the other guitar.',
    };

    return <CagedSuggestion>[
      CagedSuggestion(
        chord: clean,
        shape: 'Open / common shape',
        fretPosition: 'Low neck',
        useCase: openUse,
      ),
      CagedSuggestion(
        chord: clean,
        shape: 'A shape',
        fretPosition: 'Middle neck',
        useCase: 'Fuller worship strumming and second-guitar voicing.',
      ),
      CagedSuggestion(
        chord: clean,
        shape: 'E shape',
        fretPosition: 'Middle to high neck',
        useCase: 'Good for lead guitar, swells, and bigger choruses.',
      ),
      CagedSuggestion(
        chord: clean,
        shape: 'D shape / triads',
        fretPosition: 'High strings',
        useCase:
            'Good for melodic fills, hooks, and lead guitar worship lines.',
      ),
    ];
  }

  List<int> _findSequenceMatches({
    required List<String> progression,
    required List<String> target,
  }) {
    if (progression.length < target.length || target.isEmpty) {
      return <int>[];
    }

    final normalizedProgression = progression.map(cleanWorshipChord).toList();
    final normalizedTarget = target.map(cleanWorshipChord).toList();
    final matches = <int>[];

    for (var start = 0;
        start <= normalizedProgression.length - normalizedTarget.length;
        start++) {
      var ok = true;

      for (var index = 0; index < normalizedTarget.length; index++) {
        if (normalizedProgression[start + index] != normalizedTarget[index]) {
          ok = false;
          break;
        }
      }

      if (ok) matches.add(start);
    }

    return matches;
  }

  List<ChordSuggestion> _dedupeSuggestions(List<ChordSuggestion> suggestions) {
    final output = <ChordSuggestion>[];
    final seen = <String>{};

    for (final suggestion in suggestions) {
      final key =
          '${suggestion.type}|${suggestion.section}|${suggestion.originalProgression}|${suggestion.suggestedProgression}|${suggestion.detectedChord}|${suggestion.cleanChord}';
      if (seen.add(key)) {
        output.add(suggestion);
      }
    }

    return output;
  }

  List<String> _extractPlainChordRow(String line) {
    var cleaned = line
        .replaceAll('|', ' ')
        .replaceAll('¦', ' ')
        .replaceAll('–', ' ')
        .replaceAll('—', ' ')
        .replaceAll('-', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (cleaned.isEmpty) return <String>[];

    cleaned = cleaned.replaceAll(RegExp(r'^\d+[.)]\s*'), '');

    final tokens = cleaned.split(' ');
    final chords = <String>[];

    for (final token in tokens) {
      final cleanToken = token.trim();
      if (cleanToken.isEmpty || _isRepeatToken(cleanToken)) continue;

      final chord = normalizeChord(cleanToken);
      if (!isValidChord(chord)) {
        return <String>[];
      }

      chords.add(chord);
    }

    if (chords.length < 2 && !RegExp(r'^\s*[A-G](?:#|b)?').hasMatch(cleaned)) {
      return <String>[];
    }

    return _removeAdjacentDuplicates(chords);
  }

  _InlineSection? _sectionWithInlineChords(String line) {
    final match = RegExp(
      r'^\s*([A-Za-z][A-Za-z\s\-]*(?:\s+\d+)?)\s*:\s*(.+)$',
    ).firstMatch(line);

    if (match == null) return null;

    final section = _normalizeSectionName(match.group(1) ?? '');
    if (section == null) return null;

    final chords = extractChordsFromLine(match.group(2) ?? '');

    return _InlineSection(section, chords);
  }

  String? _normalizeSectionName(String raw) {
    final clean = raw
        .trim()
        .replaceAll('_', ' ')
        .replaceAll('-', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .toLowerCase();

    final match = RegExp(
      r'^(intro|verse|pre chorus|chorus|refrain|instrumental|interlude|bridge|tag|vamp|breakdown|build|solo|outro|ending|final chorus)(\s+\d+)?$',
    ).firstMatch(clean);

    if (match == null) return null;

    final section = match.group(1) ?? '';
    final number = (match.group(2) ?? '').trim();

    String withNumber(String base) => number.isEmpty ? base : '$base $number';

    switch (section) {
      case 'intro':
        return withNumber('Intro');
      case 'verse':
        return withNumber('Verse');
      case 'pre chorus':
        return withNumber('Pre-Chorus');
      case 'chorus':
        return withNumber('Chorus');
      case 'final chorus':
        return 'Final Chorus';
      case 'refrain':
        return withNumber('Refrain');
      case 'instrumental':
        return withNumber('Instrumental');
      case 'interlude':
        return withNumber('Interlude');
      case 'bridge':
        return withNumber('Bridge');
      case 'tag':
        return withNumber('Tag');
      case 'vamp':
        return withNumber('Vamp');
      case 'breakdown':
        return withNumber('Breakdown');
      case 'build':
        return withNumber('Build');
      case 'solo':
        return withNumber('Solo');
      case 'outro':
        return withNumber('Outro');
      case 'ending':
        return withNumber('Ending');
      default:
        return null;
    }
  }

  String _cleanChordPart(String value) {
    final match = RegExp(r'^([A-Ga-g](?:#|b)?)(.*)$').firstMatch(value.trim());
    if (match == null) return value.trim();

    final root = normalizeKey(match.group(1) ?? 'C');
    var quality = match.group(2) ?? '';

    quality = quality.replaceFirst(RegExp(r'^min', caseSensitive: false), 'm');
    quality =
        quality.replaceFirst(RegExp(r'^major', caseSensitive: false), 'maj');
    quality = quality.replaceFirst(RegExp(r'^M7$'), 'maj7');

    if (quality == 'sus') quality = 'sus4';

    return '$root$quality';
  }

  List<String> _removeAdjacentDuplicates(List<String> chords) {
    final output = <String>[];

    for (final chord in chords) {
      if (output.isEmpty || output.last != chord) {
        output.add(chord);
      }
    }

    return output;
  }

  List<String> _uniqueNormalized(Iterable<String> chords) {
    final output = <String>[];

    for (final chord in chords) {
      final clean = normalizeChord(chord);
      if (clean.isNotEmpty && !output.contains(clean)) {
        output.add(clean);
      }
    }

    return output;
  }

  String _bassLineFromProgression(List<String> progression) {
    if (progression.isEmpty) return '';

    return progression
        .map((chord) {
          final clean = cleanWorshipChord(chord);
          if (clean.contains('/')) return clean.split('/').last;
          return clean.replaceAll(RegExp(r'm|dim|maj|sus|add|\d'), '');
        })
        .where((note) => note.trim().isNotEmpty)
        .join(' - ');
  }

  String _shortProgression(List<String> chords) {
    if (chords.length <= 8) return chords.join(' - ');
    return '${chords.take(8).join(' - ')} ...';
  }

  String _rhythmGuide({
    required bool isVerse,
    required bool isChorus,
    required bool isBridge,
    required bool isIntro,
    required bool isOutro,
    required bool slow,
  }) {
    if (isIntro)
      return slow
          ? 'Light picking or soft down strums. Leave space for lead guitar hook.'
          : 'Tight strumming. Keep it clean and locked with drums.';
    if (isVerse)
      return 'Soft down strums, light fingerpicking, or palm-muted pattern. Keep the foundation clear.';
    if (isChorus)
      return 'Full strumming. Stay locked with bass and drums. Avoid unnecessary fills.';
    if (isBridge)
      return 'Start soft, then build with down strums or palm-muted eighth notes.';
    if (isOutro)
      return 'Return to lighter strumming or hold final chords cleanly.';
    return 'Support the chord foundation. Play simpler when vocals are active.';
  }

  String _leadGuide({
    required bool isVerse,
    required bool isChorus,
    required bool isBridge,
    required bool isIntro,
    required bool isOutro,
  }) {
    if (isIntro)
      return 'Use delay picking, simple hook, or high triads based on chord tones.';
    if (isVerse)
      return 'Ambient swells or short fills between vocal lines only.';
    if (isChorus)
      return 'Octave line, high triads, or simple melodic hook. Do not fight the vocal melody.';
    if (isBridge)
      return 'Start with swells, then build into stronger melodic lines.';
    if (isOutro) return 'Simple hook, swell, or sustained final note.';
    return 'Use chord tones, triads, and CAGED positions. Fill only in empty vocal spaces.';
  }

  String _keyboardGuide({
    required bool isVerse,
    required bool isChorus,
    required bool isBridge,
    required bool isIntro,
    required bool isOutro,
  }) {
    if (isVerse) return 'Soft pad. Keep low notes light so bass has space.';
    if (isChorus)
      return 'Fuller chords, higher voicings, and pad plus piano support.';
    if (isBridge)
      return 'Start with pad, then add piano movement as the band builds.';
    if (isIntro)
      return 'Soft pad or simple piano arpeggio. Let guitar hook breathe.';
    if (isOutro) return 'Pad or gentle sustained chords for a clean ending.';
    return 'Use inversions and pads. Avoid clashing with lead guitar melodies.';
  }

  String _drumsGuide({
    required bool isVerse,
    required bool isChorus,
    required bool isBridge,
    required bool isIntro,
    required bool isOutro,
    required bool slow,
  }) {
    if (isVerse)
      return slow
          ? 'Light cymbal, soft kick, or cross-stick. Do not overpower vocals.'
          : 'Tight hi-hat and controlled kick/snare.';
    if (isChorus) return 'Full groove. Support the lift without rushing.';
    if (isBridge)
      return 'Build with toms or hi-hat, then open into the next chorus.';
    if (isIntro)
      return slow
          ? 'No drums or light cymbal/kick only.'
          : 'Start with a solid but controlled groove.';
    if (isOutro) return 'Reduce dynamics and land the ending clearly.';
    return 'Follow dynamics, lock with bass, and fill only before important transitions.';
  }

  bool _isRepeatToken(String token) {
    final clean = token.trim().toLowerCase();
    return RegExp(r'^\(?\d+x\)?$').hasMatch(clean) ||
        RegExp(r'^x\d+$').hasMatch(clean) ||
        clean == 'repeat' ||
        clean == 'times';
  }
}

class WorshipSongAnalysis {
  const WorshipSongAnalysis({
    required this.key,
    required this.sections,
    required this.progression,
    required this.uniqueChords,
    required this.sectionProgressions,
    required this.rawSectionProgressions,
  });

  final String key;
  final List<String> sections;
  final List<String> progression;
  final List<String> uniqueChords;
  final Map<String, List<String>> sectionProgressions;
  final Map<String, List<String>> rawSectionProgressions;

  String get progressionText => progression.join(' - ');

  String get shortProgressionText {
    if (progression.length <= 12) return progression.join(' - ');
    return '${progression.take(12).join(' - ')} ...';
  }
}

class _Rule {
  const _Rule(
    this.original,
    this.suggested,
    this.reason,
    this.difficulty,
  );

  final List<String> original;
  final List<String> suggested;
  final String reason;
  final String difficulty;
}

class _InlineSection {
  const _InlineSection(this.section, this.chords);

  final String section;
  final List<String> chords;
}
