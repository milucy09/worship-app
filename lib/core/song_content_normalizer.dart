class SongPasteAnalysis {
  const SongPasteAnalysis({
    this.title,
    this.artist,
    this.originalKey,
  });

  final String? title;
  final String? artist;
  final String? originalKey;

  bool get hasAny =>
      (title != null && title!.trim().isNotEmpty) ||
      (artist != null && artist!.trim().isNotEmpty) ||
      (originalKey != null && originalKey!.trim().isNotEmpty);
}

class SongContentNormalizer {
  SongContentNormalizer._();

  static final RegExp _angleSectionPattern = RegExp(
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
    r'outro|'
    r'coda'
    r')\s*:?\s*>',
    caseSensitive: false,
  );

  static final RegExp _plainSectionPattern = RegExp(
    r'^\s*\[?\s*('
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
    r'outro|'
    r'coda'
    r')\s*\]?\s*:?\s*$',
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

  static final RegExp _metadataLinePattern = RegExp(
    r'^\s*('
    r'difficulty\s*:|'
    r'tuning\s*:|'
    r'tempo\s*:|'
    r'bpm\s*:|'
    r'capo\s*:|'
    r'key\s*:|'
    r'artist\s*:|'
    r'album\s*:|'
    r'page\s+\d+\s*/\s*\d+|'
    r'\(.*capo.*\)'
    r')',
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

    title = title.replaceFirst(
      RegExp(r'^\s*\d+[a-zA-Z]*\s*(?:>>+|>|\|)+\s*'),
      '',
    );

    title = title.replaceFirst(
      RegExp(r'^\s*\d+\s*\[[^\]]*\]\s*'),
      '',
    );

    title = title.replaceAll(
      RegExp(r'\s*\[[^\]]*\]\s*'),
      ' ',
    );

    title = title.replaceAll(
      RegExp(r'>+'),
      ' ',
    );

    title = title.replaceFirst(
      RegExp(
        r'\s+chords?\s+by\s+.+$',
        caseSensitive: false,
      ),
      '',
    );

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

  static SongPasteAnalysis analyze(String input) {
    String? title;
    String? artist;
    String? originalKey;

    final lines =
        input.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');

    for (var i = 0; i < lines.length && i < 20; i++) {
      final line = lines[i].trim();

      if (line.isEmpty) {
        continue;
      }

      final keyMatch = RegExp(
        r'^\s*key\s*:\s*([A-G](?:#|b)?)\s*$',
        caseSensitive: false,
      ).firstMatch(line);

      if (keyMatch != null) {
        originalKey = _normalizeKey(keyMatch.group(1)!);
        continue;
      }

      final chordsByMatch = RegExp(
        r'^\s*(.*?)\s+chords?\s+by\s+(.+?)\s*$',
        caseSensitive: false,
      ).firstMatch(line);

      if (chordsByMatch != null) {
        title ??= cleanTitle(chordsByMatch.group(1) ?? '');
        artist ??= _cleanArtist(chordsByMatch.group(2) ?? '');
        continue;
      }

      final titleDashArtist = _parseDashHeader(line);

      if (titleDashArtist != null) {
        title ??= titleDashArtist.$2;
        artist ??= titleDashArtist.$1;
        continue;
      }

      if (title == null &&
          i <= 3 &&
          !_isMetadataLine(line) &&
          !_isChordIndexHeading(line) &&
          _sectionFromLine(line) == null &&
          !_isChordOnlyLine(line)) {
        title = cleanTitle(line);
      }
    }

    return SongPasteAnalysis(
      title: title,
      artist: artist,
      originalKey: originalKey,
    );
  }

  static String normalize(
    String input, {
    String? songTitle,
    String? artist,
  }) {
    var content = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

    final analyzed = analyze(input);
    final effectiveTitle = cleanTitle(
      (songTitle == null || songTitle.trim().isEmpty)
          ? (analyzed.title ?? '')
          : songTitle,
    );

    final effectiveArtist = ((artist == null || artist.trim().isEmpty)
            ? (analyzed.artist ?? '')
            : artist)
        .trim();

    content = content.replaceAllMapped(
      _angleSectionPattern,
      (match) {
        final section = _formatSectionName(match.group(1) ?? '');
        return '[$section]';
      },
    );

    content = content.replaceAllMapped(
      _angleChordPattern,
      (match) {
        final chord = match.group(1)!.replaceAll(' ', '');
        return '{${_normalizeEnharmonicChord(chord)}}';
      },
    );

    final cleanedLines = <String>[];
    final lines = content.split('\n');

    var skippingChordIndex = false;
    var previousWasBlank = false;

    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trimRight();
      final trimmed = line.trim();

      final section = _sectionFromLine(trimmed);

      if (section != null) {
        skippingChordIndex = false;

        if (cleanedLines.isNotEmpty && cleanedLines.last.trim().isNotEmpty) {
          cleanedLines.add('');
        }

        cleanedLines.add(section);
        previousWasBlank = false;
        continue;
      }

      if (trimmed.isEmpty) {
        if (!previousWasBlank && cleanedLines.isNotEmpty) {
          cleanedLines.add('');
          previousWasBlank = true;
        }
        continue;
      }

      if (_isChordIndexHeading(trimmed)) {
        skippingChordIndex = true;
        continue;
      }

      if (skippingChordIndex) {
        if (_isChordOnlyLine(trimmed)) {
          continue;
        }

        skippingChordIndex = false;
      }

      if (_isMetadataLine(trimmed)) {
        continue;
      }

      if (_isHeaderLikeLine(
        trimmed,
        index: i,
        songTitle: effectiveTitle,
        artist: effectiveArtist,
      )) {
        continue;
      }

      line = _removeImportedLineMarkers(line);

      if (_isChordOnlyLine(line)) {
        cleanedLines.add(_wrapChordLine(line));
        previousWasBlank = false;
        continue;
      }

      cleanedLines.add(line);
      previousWasBlank = false;
    }

    return normalizeUnsupportedEnharmonicChords(
      cleanedLines.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim(),
    );
  }

  static String normalizeUnsupportedEnharmonicChords(String input) {
    return input.replaceAllMapped(
      RegExp(r'\{([^}]+)\}'),
      (match) => '{${_normalizeEnharmonicChord(match.group(1) ?? '')}}',
    );
  }

  static String _normalizeEnharmonicChord(String chord) {
    final clean = chord.trim();
    if (clean.isEmpty) return clean;
    if (RegExp(r'^N\.?C\.?$', caseSensitive: false).hasMatch(clean)) {
      return 'N.C.';
    }

    final slashIndex = clean.indexOf('/');
    if (slashIndex < 0) {
      return _normalizeChordLead(clean);
    }

    final lead = clean.substring(0, slashIndex);
    final bass = clean.substring(slashIndex + 1);
    return '${_normalizeChordLead(lead)}/${_normalizeChordBass(bass)}';
  }

  static String _normalizeChordLead(String value) {
    final match = RegExp(r'^([A-Ga-g])([#b]?)(.*)$').firstMatch(value.trim());
    if (match == null) return value.trim();
    final normalizedRoot = _normalizeEnharmonicNote(
      '${match.group(1)!.toUpperCase()}${match.group(2) ?? ''}',
    );
    return '$normalizedRoot${match.group(3) ?? ''}';
  }

  static String _normalizeChordBass(String value) {
    final match = RegExp(r'^([A-Ga-g])([#b]?)(.*)$').firstMatch(value.trim());
    if (match == null) return value.trim();
    final normalizedRoot = _normalizeEnharmonicNote(
      '${match.group(1)!.toUpperCase()}${match.group(2) ?? ''}',
    );
    return '$normalizedRoot${match.group(3) ?? ''}';
  }

  static String _normalizeEnharmonicNote(String note) {
    switch (note.trim().toUpperCase()) {
      case 'B#':
        return 'C';
      case 'E#':
        return 'F';
      case 'CB':
        return 'B';
      case 'FB':
        return 'E';
      default:
        final clean = note.trim();
        if (clean.isEmpty) return clean;
        return '${clean.substring(0, 1).toUpperCase()}${clean.length > 1 ? clean.substring(1) : ''}';
    }
  }

  static (String, String)? _parseDashHeader(String line) {
    if (!line.contains('-')) {
      return null;
    }

    final cleaned = line.trim();

    if (_isMetadataLine(cleaned)) {
      return null;
    }

    final parts = cleaned.split('-');

    if (parts.length < 2) {
      return null;
    }

    final left = parts.sublist(0, parts.length - 1).join('-').trim();
    final right = parts.last.trim();

    if (left.isEmpty || right.isEmpty) {
      return null;
    }

    if (_isChordOnlyLine(left) || _isChordOnlyLine(right)) {
      return null;
    }

    return (_cleanArtist(left), cleanTitle(right));
  }

  static String _cleanArtist(String value) {
    return value
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .replaceAll(RegExp(r'\s+chords?$', caseSensitive: false), '')
        .trim();
  }

  static String _normalizeKey(String value) {
    final key = value.trim();

    if (key.isEmpty) {
      return 'C';
    }

    final root = key.substring(0, 1).toUpperCase();
    final accidental = key.length > 1 ? key.substring(1) : '';

    return '$root$accidental';
  }

  static bool _isHeaderLikeLine(
    String line, {
    required int index,
    required String songTitle,
    required String artist,
  }) {
    if (index > 10) {
      return false;
    }

    final normalizedLine = _normalizeForCompare(line);
    final normalizedTitle = _normalizeForCompare(songTitle);
    final normalizedArtist = _normalizeForCompare(artist);

    if (normalizedLine.isEmpty) {
      return false;
    }

    if (normalizedTitle.isNotEmpty && normalizedLine == normalizedTitle) {
      return true;
    }

    if (normalizedArtist.isNotEmpty && normalizedLine == normalizedArtist) {
      return true;
    }

    if (normalizedTitle.isNotEmpty &&
        normalizedArtist.isNotEmpty &&
        normalizedLine.contains(normalizedTitle) &&
        normalizedLine.contains(normalizedArtist)) {
      return true;
    }

    if (RegExp(
      r'\bchords?\s+by\b',
      caseSensitive: false,
    ).hasMatch(line)) {
      return true;
    }

    if (RegExp(
      r'^\s*\(.*capo.*\)\s*$',
      caseSensitive: false,
    ).hasMatch(line)) {
      return true;
    }

    return false;
  }

  static String _normalizeForCompare(String value) {
    return value
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
  }

  static bool _isMetadataLine(String line) {
    if (_metadataLinePattern.hasMatch(line)) {
      return true;
    }

    if (RegExp(
      r'^\s*capo\s+\d+\s*$',
      caseSensitive: false,
    ).hasMatch(line)) {
      return true;
    }

    return false;
  }

  static bool _isChordIndexHeading(String line) {
    return RegExp(
      r'^\s*chords?(?:\s+used)?\s*:?\s*$',
      caseSensitive: false,
    ).hasMatch(line);
  }

  static String _removeImportedLineMarkers(String line) {
    var output = line;

    output = output.replaceFirst(
      RegExp(r'^\s*>\s*'),
      '',
    );

    output = output.replaceFirst(
      RegExp(r'\s*<>\s*$'),
      '',
    );

    output = output.replaceAll('<>', '');

    output = output.replaceAll(RegExp(r'[<>]'), '');

    return output.trimRight();
  }

  static String? _sectionFromLine(String line) {
    final match = _plainSectionPattern.firstMatch(line);

    if (match == null) {
      return null;
    }

    final section = _formatSectionName(match.group(1) ?? '');

    return '[$section]';
  }

  static bool _isChordOnlyLine(String line) {
    final trimmed = line.trim();

    if (trimmed.isEmpty) {
      return false;
    }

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

        return '$prefix{${_normalizeEnharmonicChord(chord)}}$suffix';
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

    final verseMatch = RegExp(
      r'^verse\s*(\d+)$',
      caseSensitive: false,
    ).firstMatch(normalized);

    if (verseMatch != null) {
      return 'Verse ${verseMatch.group(1)}';
    }

    final chorusMatch = RegExp(
      r'^chorus\s*(\d+)$',
      caseSensitive: false,
    ).firstMatch(normalized);

    if (chorusMatch != null) {
      return 'Chorus ${chorusMatch.group(1)}';
    }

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
