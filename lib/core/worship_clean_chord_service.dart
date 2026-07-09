import '../models/chord_timeline_marker.dart';

class WorshipCleanChordService {
  const WorshipCleanChordService._();

  static List<ChordTimelineMarker> applyMode({
    required List<ChordTimelineMarker> markers,
    required String key,
    required bool enabled,
  }) {
    if (enabled) {
      return cleanMarkers(
        markers: markers,
        key: key,
      );
    }

    return restoreRawMarkers(markers);
  }

  static List<ChordTimelineMarker> cleanMarkers({
    required List<ChordTimelineMarker> markers,
    required String key,
  }) {
    final output = markers.map((marker) {
      final clean = cleanChord(
        marker.chord,
        key: key,
      );

      final note = _mergeNote(
        originalNote: marker.note,
        cleanResult: clean,
      );

      return ChordTimelineMarker(
        id: marker.id,
        timeMs: marker.timeMs,
        chord: clean.chord,
        note: note,
      );
    }).toList()
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    return output;
  }

  static List<ChordTimelineMarker> restoreRawMarkers(
    List<ChordTimelineMarker> markers,
  ) {
    final output = markers.map((marker) {
      final raw = _rawChordFromNote(marker.note);

      if (raw == null || raw.trim().isEmpty) {
        return marker;
      }

      return ChordTimelineMarker(
        id: marker.id,
        timeMs: marker.timeMs,
        chord: raw.trim(),
        note: _removeCleanNote(marker.note),
      );
    }).toList()
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    return output;
  }

  static WorshipCleanChordResult cleanChord(
    String value, {
    required String key,
  }) {
    final raw = value.trim();

    if (raw.isEmpty || raw == '—') {
      return WorshipCleanChordResult(
        rawChord: raw,
        chord: raw,
        changed: false,
        warning: null,
      );
    }

    final parsed = _parseChord(raw);

    if (parsed == null) {
      return WorshipCleanChordResult(
        rawChord: raw,
        chord: raw,
        changed: false,
        warning: 'Check • unusual chord name',
      );
    }

    final suffix = parsed.suffix.toLowerCase().replaceAll(' ', '');
    final isMinor = _isMinorSuffix(suffix);
    final isDimOrAug = suffix.contains('dim') ||
        suffix.contains('aug') ||
        suffix.contains('°') ||
        suffix.contains('ø') ||
        suffix.contains('b5');

    final root = parsed.root;
    final bass = parsed.bass;

    final simplifiedBase = isMinor ? '${root}m' : root;
    final simplified = bass == null ? simplifiedBase : '$simplifiedBase/$bass';

    final shouldSimplify = _shouldSimplifySuffix(suffix);
    final cleanedChord = shouldSimplify ? simplified : raw;

    final warning = _buildWarning(
      key: key,
      root: root,
      isMinor: isMinor,
      isDimOrAug: isDimOrAug,
    );

    return WorshipCleanChordResult(
      rawChord: raw,
      chord: cleanedChord,
      changed: cleanedChord != raw,
      warning: warning,
    );
  }

  static _ParsedChord? _parseChord(String raw) {
    final normalized = raw
        .trim()
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll('♯', '#')
        .replaceAll('♭', 'b');

    final match = RegExp(
      r'^([A-Ga-g](?:#|b)?)(.*?)(?:/([A-Ga-g](?:#|b)?))?$',
    ).firstMatch(normalized);

    if (match == null) return null;

    final root = _formatRoot(match.group(1) ?? '');
    final suffix = match.group(2) ?? '';
    final bassRaw = match.group(3);
    final bass = bassRaw == null ? null : _formatRoot(bassRaw);

    if (root.isEmpty) return null;

    return _ParsedChord(
      root: root,
      suffix: suffix,
      bass: bass,
    );
  }

  static bool _isMinorSuffix(String suffix) {
    if (suffix.isEmpty) return false;
    if (suffix.startsWith('maj')) return false;
    if (suffix.startsWith('m')) return true;
    if (suffix.startsWith('min')) return true;

    return false;
  }

  static bool _shouldSimplifySuffix(String suffix) {
    if (suffix.isEmpty) return false;

    if (suffix == 'm') return false;
    if (suffix == 'min') return true;
    if (suffix == 'minor') return true;

    return suffix.contains('add') ||
        suffix.contains('sus') ||
        suffix.contains('maj') ||
        suffix.contains('min') ||
        suffix.contains('7') ||
        suffix.contains('9') ||
        suffix.contains('11') ||
        suffix.contains('13') ||
        suffix == '2' ||
        suffix == '4' ||
        suffix == '5';
  }

  static String? _buildWarning({
    required String key,
    required String root,
    required bool isMinor,
    required bool isDimOrAug,
  }) {
    if (isDimOrAug) {
      return 'Check • diminished/augmented chord';
    }

    final keyIndex = _noteIndex(key);
    final rootIndex = _noteIndex(root);

    if (keyIndex == null || rootIndex == null) {
      return null;
    }

    final degree = (rootIndex - keyIndex) % 12;
    final fixedDegree = degree < 0 ? degree + 12 : degree;

    switch (fixedDegree) {
      case 0:
      case 5:
      case 7:
        if (isMinor) {
          return 'Check • borrowed minor chord';
        }
        return null;

      case 2:
      case 4:
      case 9:
        if (!isMinor) {
          return 'Check • borrowed major chord';
        }
        return null;

      case 11:
        return 'Check • leading-tone chord';

      default:
        return 'Check • outside key';
    }
  }

  static String _mergeNote({
    required String originalNote,
    required WorshipCleanChordResult cleanResult,
  }) {
    final parts = <String>[];

    final cleanedOriginal = _removeCleanNote(originalNote);

    if (cleanedOriginal.trim().isNotEmpty) {
      parts.add(cleanedOriginal.trim());
    }

    if (cleanResult.changed) {
      parts.add('Cleaned from ${cleanResult.rawChord}');
    }

    if (cleanResult.warning != null &&
        cleanResult.warning!.trim().isNotEmpty) {
      parts.add(cleanResult.warning!.trim());
    }

    return _uniqueParts(parts).join(' • ');
  }

  static List<String> _uniqueParts(List<String> parts) {
    final seen = <String>{};
    final output = <String>[];

    for (final part in parts) {
      final clean = part.trim();

      if (clean.isEmpty) continue;

      final key = clean.toLowerCase();

      if (seen.contains(key)) continue;

      seen.add(key);
      output.add(clean);
    }

    return output;
  }

  static String? _rawChordFromNote(String note) {
    final match = RegExp(
      r'Cleaned from\s+([^•\n\r]+)',
      caseSensitive: false,
    ).firstMatch(note);

    return match?.group(1)?.trim();
  }

  static String _removeCleanNote(String note) {
    final parts = note
        .split('•')
        .map((item) => item.trim())
        .where((item) {
          final lower = item.toLowerCase();

          if (lower.startsWith('cleaned from')) return false;

          return item.isNotEmpty;
        })
        .toList();

    return parts.join(' • ');
  }

  static String _formatRoot(String value) {
    final clean = value
        .trim()
        .replaceAll('♯', '#')
        .replaceAll('♭', 'b');

    if (clean.isEmpty) return '';

    final first = clean.substring(0, 1).toUpperCase();
    final accidental = clean.length > 1 ? clean.substring(1) : '';

    return '$first$accidental';
  }

  static int? _noteIndex(String note) {
    final clean = note
        .trim()
        .replaceAll('♯', '#')
        .replaceAll('♭', 'b')
        .replaceAll(RegExp(r'[^A-Ga-g#b]'), '')
        .toLowerCase();

    switch (clean) {
      case 'c':
        return 0;
      case 'c#':
      case 'db':
        return 1;
      case 'd':
        return 2;
      case 'd#':
      case 'eb':
        return 3;
      case 'e':
        return 4;
      case 'f':
        return 5;
      case 'f#':
      case 'gb':
        return 6;
      case 'g':
        return 7;
      case 'g#':
      case 'ab':
        return 8;
      case 'a':
        return 9;
      case 'a#':
      case 'bb':
        return 10;
      case 'b':
        return 11;
      default:
        return null;
    }
  }
}

class WorshipCleanChordResult {
  const WorshipCleanChordResult({
    required this.rawChord,
    required this.chord,
    required this.changed,
    required this.warning,
  });

  final String rawChord;
  final String chord;
  final bool changed;
  final String? warning;
}

class _ParsedChord {
  const _ParsedChord({
    required this.root,
    required this.suffix,
    required this.bass,
  });

  final String root;
  final String suffix;
  final String? bass;
}