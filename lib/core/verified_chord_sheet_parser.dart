class VerifiedChordSheetParser {
  VerifiedChordSheetParser._();

  static final RegExp _braceChordPattern = RegExp(
    r'\{\s*([^{}]+)\s*\}',
    caseSensitive: false,
  );

  static final RegExp _validChordPattern = RegExp(
    r'^(?:'
    r'[A-G](?:#|b)?'
    r'(?:(?:maj|min|dim|aug|sus|add|m)\d*|\d+)?'
    r'(?:\([^)]*\))?'
    r'(?:/[A-G](?:#|b)?)?'
    r'|N\.?C\.?'
    r')$',
    caseSensitive: false,
  );

  static String formatChordsBySection(String content) {
    final sections = parse(content);

    if (sections.isEmpty) return '';

    final output = <String>[];

    for (final section in sections) {
      if (section.rows.isEmpty) continue;

      output.add('${section.name}:');

      final compressedRows = _compressRepeatedRows(section.rows);

      for (final row in compressedRows) {
        output.add(row);
      }

      output.add('');
    }

    return output.join('\n').trim();
  }

  static List<VerifiedChordSection> parse(String content) {
    final normalized = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

    final sections = <VerifiedChordSection>[];
    VerifiedChordSection? currentSection;

    void startSection(String name) {
      if (currentSection != null && currentSection!.rows.isNotEmpty) {
        sections.add(currentSection!);
      }

      currentSection = VerifiedChordSection(name);
    }

    for (final rawLine in normalized.split('\n')) {
      final line = rawLine.trim();

      if (line.isEmpty) continue;

      final sectionName = _sectionNameFromLine(line);

      if (sectionName != null) {
        startSection(sectionName);
        continue;
      }

      final chords = _extractChordsFromLine(line);

      if (chords.isEmpty) continue;

      currentSection ??= VerifiedChordSection('SONG');

      final cleanedRow = _removeAdjacentDuplicates(chords);

      if (cleanedRow.isNotEmpty) {
        currentSection!.rows.add(cleanedRow);
      }
    }

    if (currentSection != null && currentSection!.rows.isNotEmpty) {
      sections.add(currentSection!);
    }

    return sections;
  }

  static String? _sectionNameFromLine(String line) {
    final bracketMatch = RegExp(r'^\s*\[([^\]]+)\]\s*$').firstMatch(line);
    final angleMatch = RegExp(r'^\s*<([^>]+)>\s*$').firstMatch(line);
    final colonMatch = RegExp(r'^\s*([A-Za-z][A-Za-z\s\-]*(?:\s+\d+)?)\s*:\s*$')
        .firstMatch(line);

    final raw =
        bracketMatch?.group(1) ?? angleMatch?.group(1) ?? colonMatch?.group(1);

    if (raw == null) return null;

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

    switch (section) {
      case 'intro':
        return number.isEmpty ? 'INTRO' : 'INTRO $number';
      case 'verse':
        return number.isEmpty ? 'VERSE' : 'VERSE $number';
      case 'pre chorus':
        return number.isEmpty ? 'PRE-CHORUS' : 'PRE-CHORUS $number';
      case 'chorus':
        return number.isEmpty ? 'CHORUS' : 'CHORUS $number';
      case 'final chorus':
        return 'FINAL CHORUS';
      case 'refrain':
        return number.isEmpty ? 'REFRAIN' : 'REFRAIN $number';
      case 'instrumental':
        return number.isEmpty ? 'INSTRUMENTAL' : 'INSTRUMENTAL $number';
      case 'interlude':
        return number.isEmpty ? 'INTERLUDE' : 'INTERLUDE $number';
      case 'bridge':
        return number.isEmpty ? 'BRIDGE' : 'BRIDGE $number';
      case 'tag':
        return number.isEmpty ? 'TAG' : 'TAG $number';
      case 'vamp':
        return number.isEmpty ? 'VAMP' : 'VAMP $number';
      case 'breakdown':
        return number.isEmpty ? 'BREAKDOWN' : 'BREAKDOWN $number';
      case 'build':
        return number.isEmpty ? 'BUILD' : 'BUILD $number';
      case 'solo':
        return number.isEmpty ? 'SOLO' : 'SOLO $number';
      case 'outro':
        return number.isEmpty ? 'OUTRO' : 'OUTRO $number';
      case 'ending':
        return number.isEmpty ? 'ENDING' : 'ENDING $number';
      default:
        return null;
    }
  }

  static List<String> _extractChordsFromLine(String line) {
    final braceChords = <String>[];

    for (final match in _braceChordPattern.allMatches(line)) {
      final raw = match.group(1);

      if (raw == null) continue;

      final chord = _cleanChord(raw);

      if (_isValidChord(chord)) {
        braceChords.add(chord);
      }
    }

    if (braceChords.isNotEmpty) {
      return braceChords;
    }

    return _extractPlainChordRow(line);
  }

  static List<String> _extractPlainChordRow(String line) {
    final cleaned = line
        .replaceAll('|', ' ')
        .replaceAll('¦', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (cleaned.isEmpty) return [];

    final tokens = cleaned.split(' ');
    final chords = <String>[];

    var validLikeChordRow = true;

    for (final token in tokens) {
      final cleanToken = token.trim();

      if (cleanToken.isEmpty) continue;

      if (_isRepeatToken(cleanToken)) {
        continue;
      }

      final chord = _cleanChord(cleanToken);

      if (!_isValidChord(chord)) {
        validLikeChordRow = false;
        break;
      }

      chords.add(chord);
    }

    if (!validLikeChordRow || chords.isEmpty) {
      return [];
    }

    return chords;
  }

  static bool _isRepeatToken(String token) {
    final clean = token.trim().toLowerCase();

    return RegExp(r'^\(?\d+x\)?$').hasMatch(clean) ||
        clean == 'x2' ||
        clean == 'x3' ||
        clean == 'x4' ||
        clean == 'repeat' ||
        clean == 'times';
  }

  static bool _isValidChord(String chord) {
    return _validChordPattern.hasMatch(chord);
  }

  static String _cleanChord(String value) {
    var chord = value
        .trim()
        .replaceAll('♯', '#')
        .replaceAll('♭', 'b')
        .replaceAll(RegExp(r'\s+'), '');

    if (RegExp(r'^N\.?C\.?$', caseSensitive: false).hasMatch(chord)) {
      return 'N.C.';
    }

    final slashParts = chord.split('/');
    final main = _cleanSingleChordPart(slashParts.first);

    if (slashParts.length > 1) {
      final bass = _normalizeRoot(slashParts[1]);
      return '$main/$bass';
    }

    return main;
  }

  static String _cleanSingleChordPart(String value) {
    final match = RegExp(
      r'^([A-Ga-g](?:#|b)?)(.*)$',
    ).firstMatch(value.trim());

    if (match == null) {
      return value.trim();
    }

    final root = _normalizeRoot(match.group(1) ?? 'C');
    var quality = match.group(2) ?? '';

    quality = quality.replaceFirst(
      RegExp(r'^min', caseSensitive: false),
      'm',
    );

    quality = quality.replaceFirst(
      RegExp(r'^major', caseSensitive: false),
      'maj',
    );

    quality = quality.replaceFirst(
      RegExp(r'^M7$'),
      'maj7',
    );

    return '$root$quality';
  }

  static String _normalizeRoot(String value) {
    final clean = value.trim().replaceAll('♯', '#').replaceAll('♭', 'b');

    if (clean.isEmpty) return 'C';

    final root = clean.substring(0, 1).toUpperCase();
    final accidental = clean.length > 1 ? clean.substring(1) : '';

    return '$root$accidental';
  }

  static List<String> _removeAdjacentDuplicates(List<String> chords) {
    final output = <String>[];

    for (final chord in chords) {
      if (output.isEmpty || output.last != chord) {
        output.add(chord);
      }
    }

    return output;
  }

  static List<String> _compressRepeatedRows(List<List<String>> rows) {
    final output = <String>[];

    var index = 0;

    while (index < rows.length) {
      final currentRow = rows[index];
      var repeatCount = 1;

      while (index + repeatCount < rows.length &&
          _sameChordRow(currentRow, rows[index + repeatCount])) {
        repeatCount++;
      }

      final rowText = currentRow.join('  ');

      if (repeatCount > 1) {
        output.add('$rowText (${repeatCount}x)');
      } else {
        output.add(rowText);
      }

      index += repeatCount;
    }

    return output;
  }

  static bool _sameChordRow(List<String> first, List<String> second) {
    if (first.length != second.length) return false;

    for (var index = 0; index < first.length; index++) {
      if (first[index] != second[index]) {
        return false;
      }
    }

    return true;
  }
}

class VerifiedChordSection {
  VerifiedChordSection(this.name);

  final String name;
  final List<List<String>> rows = <List<String>>[];
}
