class SongContentNormalizer {
  SongContentNormalizer._();

  static final RegExp _sectionPattern = RegExp(
    r'<\s*('
    r'intro|'
    r'verse(?:\s*\d+)?|'
    r'pre[\s-]?chorus|'
    r'chorus(?:\s*\d+)?|'
    r'bridge(?:\s*\d+)?|'
    r'refrain|'
    r'instrumental|'
    r'interlude|'
    r'solo|'
    r'tag|'
    r'ending|'
    r'outro'
    r')\s*:?\s*>',
    caseSensitive: false,
  );

  static final RegExp _plainSectionLinePattern = RegExp(
    r'^\s*'
    r'(intro|'
    r'verse(?:\s*\d+)?|'
    r'pre[\s-]?chorus|'
    r'chorus(?:\s*\d+)?|'
    r'bridge(?:\s*\d+)?|'
    r'refrain|'
    r'instrumental|'
    r'interlude|'
    r'solo|'
    r'tag|'
    r'ending|'
    r'outro)'
    r'\s*:?\s*$',
    caseSensitive: false,
  );

  static final RegExp _angleChordPattern = RegExp(
    r'<\s*('
    r'[A-Ga-g](?:#|b)?'
    r'(?:(?:maj|min|dim|aug|sus|add|m)\d*|\d+)?'
    r'(?:\([^<>]*\))?'
    r'(?:/[A-Ga-g](?:#|b)?)?'
    r')\s*>',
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

  static String cleanTitle(String input) {
    var title = input
        .replaceAll('\r\n', ' ')
        .replaceAll('\r', ' ')
        .replaceAll('\n', ' ')
        .trim();

    if (title.isEmpty) {
      return 'Untitled Song';
    }

    final isTenThousandReasons = RegExp(
      r'^\s*10,?000\s+reasons?\b',
      caseSensitive: false,
    ).hasMatch(title);

    // Remove import codes like:
    // 03e>>
    // 03t>>
    // 03|
    // 055 [JVBC]
    title = title.replaceFirst(
      RegExp(r'^\s*\d+[a-zA-Z]*\s*(?:>>+|>|\|)+\s*'),
      '',
    );

    title = title.replaceFirst(
      RegExp(r'^\s*\d+\s*\[[^\]]*\]\s*'),
      '',
    );

    // Remove title tags like [JVBC], [LYRICS], [CHORDS].
    title = title.replaceAll(
      RegExp(r'\s*\[[^\]]*\]\s*'),
      ' ',
    );

    // Remove stray arrows from imported titles.
    title = title.replaceAll(
      RegExp(r'>+'),
      ' ',
    );

    // Remove leading numbering like:
    // 1. Title
    // 2 - Title
    // 03_ Title
    // 055 Title
    // But preserve 10000 Reasons / 10,000 Reasons.
    if (!isTenThousandReasons) {
      title = title.replaceFirst(
        RegExp(r'^\s*\d+\s*[\.\-\_\)\|:]+\s*'),
        '',
      );

      title = title.replaceFirst(
        RegExp(r'^\s*\d{1,3}\s+'),
        '',
      );
    }

    title = title.replaceAll(RegExp(r'\s{2,}'), ' ').trim();

    if (title.isEmpty) {
      return 'Untitled Song';
    }

    return title;
  }

  static String normalize(String input) {
    var content = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

    // <Verse 1> becomes [Verse 1].
    content = content.replaceAllMapped(
      _sectionPattern,
      (match) {
        final section = _formatSectionName(
          match.group(1) ?? '',
        );

        return '[$section]';
      },
    );

    // <G>, <Em7>, and <D/F#> become chord tokens.
    content = content.replaceAllMapped(
      _angleChordPattern,
      (match) {
        final chord = match.group(1)!.replaceAll(' ', '');

        return '{$chord}';
      },
    );

    final normalizedLines = content.split('\n').map(_normalizeLine).toList();

    return normalizedLines
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  static String _normalizeLine(String originalLine) {
    var line = originalLine.trimRight();

    final plainSectionMatch = _plainSectionLinePattern.firstMatch(line);

    if (plainSectionMatch != null) {
      final section = _formatSectionName(
        plainSectionMatch.group(1) ?? '',
      );

      return '[$section]';
    }

    // Remove markers such as:
    // > G D Em C <>
    line = line.replaceFirst(
      RegExp(r'^\s*>\s*'),
      '',
    );

    line = line.replaceFirst(
      RegExp(r'\s*<>\s*$'),
      '',
    );

    line = line.replaceAll('<>', '');

    // Remove any remaining stray angle brackets.
    line = line.replaceAll(RegExp(r'[<>]'), '');

    if (_isChordOnlyLine(line)) {
      return _wrapChordLine(line);
    }

    return line;
  }

  static bool _isChordOnlyLine(String line) {
    final trimmed = line.trim();

    if (trimmed.isEmpty) {
      return false;
    }

    // Do not treat section headings as chord lines.
    if (RegExp(r'^\[[^\]]+\]$').hasMatch(trimmed)) {
      return false;
    }

    final tokens = trimmed.split(RegExp(r'\s+'));
    var chordCount = 0;

    for (final token in tokens) {
      if (_isSeparator(token)) {
        continue;
      }

      final chord = _extractChordFromToken(token);

      if (chord == null || !_validChordPattern.hasMatch(chord)) {
        return false;
      }

      chordCount++;
    }

    return chordCount > 0;
  }

  static String _wrapChordLine(String line) {
    return line.replaceAllMapped(
      RegExp(r'\S+'),
      (match) {
        final token = match.group(0)!;

        if (_isSeparator(token)) {
          return token;
        }

        // Keep existing {G} tokens unchanged.
        if (token.startsWith('{') && token.endsWith('}')) {
          return token;
        }

        final prefix = RegExp(r'^[|:]+').stringMatch(token) ?? '';
        final suffix = RegExp(r'[|:]+$').stringMatch(token) ?? '';

        final start = prefix.length;
        final end = token.length - suffix.length;

        if (start >= end) {
          return token;
        }

        final chord = token.substring(start, end);

        if (!_validChordPattern.hasMatch(chord)) {
          return token;
        }

        return '$prefix{$chord}$suffix';
      },
    );
  }

  static String? _extractChordFromToken(String token) {
    if (_isSeparator(token)) {
      return null;
    }

    if (token.startsWith('{') && token.endsWith('}')) {
      return token.substring(1, token.length - 1).trim();
    }

    final prefix = RegExp(r'^[|:]+').stringMatch(token) ?? '';
    final suffix = RegExp(r'[|:]+$').stringMatch(token) ?? '';

    final start = prefix.length;
    final end = token.length - suffix.length;

    if (start >= end) {
      return null;
    }

    return token.substring(start, end);
  }

  static bool _isSeparator(String token) {
    return RegExp(r'^[|:]+$').hasMatch(token);
  }

  static String _formatSectionName(String value) {
    final normalized = value.trim();

    if (RegExp(
      r'^pre[\s-]?chorus$',
      caseSensitive: false,
    ).hasMatch(normalized)) {
      return 'Pre-Chorus';
    }

    return normalized.split(RegExp(r'\s+')).map((word) {
      if (word.isEmpty) {
        return word;
      }

      return '${word[0].toUpperCase()}'
          '${word.substring(1).toLowerCase()}';
    }).join(' ');
  }
}
