import 'dart:math' as math;

import '../models/chord_timeline_marker.dart';

class ChordAnalysisAlignmentService {
  const ChordAnalysisAlignmentService._();

  static List<ChordTimelineMarker> mergeBestAccuracy({
    required List<ChordTimelineMarker> serverMarkers,
    required List<ChordTimelineMarker> offlineMarkers,
    required String songKey,
    required int bpm,
    required int beatsPerBar,
    bool worshipCleanMode = true,
    int highConfidence = 90,
  }) {
    final beatMs = _beatMs(bpm);
    final toleranceMs = math.max(700, (beatMs * 0.65).round());

    final server = alignSingleAnalyzer(
      markers: serverMarkers,
      songKey: songKey,
      bpm: bpm,
      beatsPerBar: beatsPerBar,
      sourceName: 'Server',
      worshipCleanMode: worshipCleanMode,
    );

    final offline = alignSingleAnalyzer(
      markers: offlineMarkers,
      songKey: songKey,
      bpm: bpm,
      beatsPerBar: beatsPerBar,
      sourceName: 'Offline',
      worshipCleanMode: worshipCleanMode,
    );

    final usedOffline = <String>{};
    final merged = <ChordTimelineMarker>[];

    for (final serverMarker in server) {
      final nearestOffline = _nearestUnusedMarker(
        target: serverMarker,
        candidates: offline,
        usedIds: usedOffline,
        toleranceMs: toleranceMs,
      );

      if (nearestOffline == null) {
        merged.add(
          _fromSingle(
            marker: serverMarker,
            songKey: songKey,
            sourceName: 'Server',
            highConfidence: highConfidence,
          ),
        );
        continue;
      }

      usedOffline.add(nearestOffline.id);

      merged.add(
        _mergePair(
          server: serverMarker,
          offline: nearestOffline,
          songKey: songKey,
          highConfidence: highConfidence,
        ),
      );
    }

    for (final offlineMarker in offline) {
      if (usedOffline.contains(offlineMarker.id)) continue;

      merged.add(
        _fromSingle(
          marker: offlineMarker,
          songKey: songKey,
          sourceName: 'Offline',
          highConfidence: highConfidence,
        ),
      );
    }

    merged.sort((a, b) => a.timeMs.compareTo(b.timeMs));

    return _removeWeakDuplicates(
      merged,
      beatMs: beatMs,
    );
  }

  static List<ChordTimelineMarker> alignSingleAnalyzer({
    required List<ChordTimelineMarker> markers,
    required String songKey,
    required int bpm,
    required int beatsPerBar,
    required String sourceName,
    bool worshipCleanMode = true,
  }) {
    if (markers.isEmpty) return <ChordTimelineMarker>[];

    final beatMs = _beatMs(bpm);
    final sorted = [...markers]..sort((a, b) => a.timeMs.compareTo(b.timeMs));
    final aligned = <ChordTimelineMarker>[];

    String? previousChord;

    for (final marker in sorted) {
      final normalized = normalizeChord(
        marker.chord,
        worshipCleanMode: worshipCleanMode,
      );

      if (normalized.isEmpty || normalized == '—') continue;

      final confidence = confidenceFromNote(marker.note);
      final keyScore = _keyFitScore(
        chord: normalized,
        songKey: songKey,
      );

      var finalConfidence = confidence;

      if (keyScore >= 90) {
        finalConfidence += 4;
      } else if (keyScore >= 75) {
        finalConfidence += 2;
      } else if (keyScore < 45) {
        finalConfidence -= 10;
      }

      if (previousChord != null && _sameChord(previousChord!, normalized)) {
        finalConfidence += 2;
      }

      finalConfidence = finalConfidence.clamp(1, 99);

      final quantizedMs = _quantizeToBeat(
        marker.timeMs,
        beatMs,
      );

      final status = finalConfidence >= 90
          ? 'High Confidence • $sourceName $finalConfidence%'
          : finalConfidence >= 75
              ? 'Good Draft • $sourceName $finalConfidence%'
              : 'Needs Review • $sourceName $finalConfidence%';

      final keyWarning = keyScore < 45 ? ' • outside key check' : '';

      aligned.add(
        ChordTimelineMarker(
          id: '${sourceName.toLowerCase()}_${marker.id}_$quantizedMs',
          timeMs: quantizedMs,
          chord: normalized,
          note: '$status$keyWarning',
        ),
      );

      previousChord = normalized;
    }

    aligned.sort((a, b) => a.timeMs.compareTo(b.timeMs));

    return _removeWeakDuplicates(
      aligned,
      beatMs: beatMs,
    );
  }

  static ChordTimelineMarker _mergePair({
    required ChordTimelineMarker server,
    required ChordTimelineMarker offline,
    required String songKey,
    required int highConfidence,
  }) {
    final serverChord = server.chord.trim();
    final offlineChord = offline.chord.trim();
    final serverConfidence = confidenceFromNote(server.note);
    final offlineConfidence = confidenceFromNote(offline.note);
    final timeMs = ((server.timeMs + offline.timeMs) / 2).round();

    if (_sameChord(serverChord, offlineChord)) {
      final consensusConfidence = math.min(
        99,
        math.max(serverConfidence, offlineConfidence) + 5,
      );

      return ChordTimelineMarker(
        id: 'consensus_${server.id}_${offline.id}_$timeMs',
        timeMs: timeMs,
        chord: serverChord,
        note: 'Consensus • $consensusConfidence% • Server + Offline agree',
      );
    }

    final serverScore = _selectionScore(
      chord: serverChord,
      confidence: serverConfidence,
      songKey: songKey,
    );

    final offlineScore = _selectionScore(
      chord: offlineChord,
      confidence: offlineConfidence,
      songKey: songKey,
    );

    final winner = serverScore >= offlineScore ? server : offline;
    final loser = serverScore >= offlineScore ? offline : server;
    final winnerName = serverScore >= offlineScore ? 'Server' : 'Offline';
    final loserName = serverScore >= offlineScore ? 'Offline' : 'Server';
    final winnerConfidence = confidenceFromNote(winner.note);
    final loserConfidence = confidenceFromNote(loser.note);

    if (winnerConfidence >= highConfidence) {
      return ChordTimelineMarker(
        id: 'high_${winner.id}_${loser.id}_$timeMs',
        timeMs: timeMs,
        chord: winner.chord,
        note:
            'High Confidence • $winnerName $winnerConfidence% selected • $loserName suggested ${loser.chord} $loserConfidence%',
      );
    }

    final confidenceGap = (winnerConfidence - loserConfidence).abs();

    if (winnerConfidence >= 82 && confidenceGap >= 12) {
      return ChordTimelineMarker(
        id: 'good_${winner.id}_${loser.id}_$timeMs',
        timeMs: timeMs,
        chord: winner.chord,
        note:
            'Good Draft • $winnerName $winnerConfidence% selected • $loserName suggested ${loser.chord} $loserConfidence%',
      );
    }

    return ChordTimelineMarker(
      id: 'review_${server.id}_${offline.id}_$timeMs',
      timeMs: timeMs,
      chord: winner.chord,
      note:
          'Needs Review • Server $serverChord $serverConfidence% • Offline $offlineChord $offlineConfidence%',
    );
  }

  static ChordTimelineMarker _fromSingle({
    required ChordTimelineMarker marker,
    required String songKey,
    required String sourceName,
    required int highConfidence,
  }) {
    final confidence = confidenceFromNote(marker.note);
    final keyScore = _keyFitScore(chord: marker.chord, songKey: songKey);

    if (confidence >= highConfidence) {
      return ChordTimelineMarker(
        id: 'single_high_${marker.id}',
        timeMs: marker.timeMs,
        chord: marker.chord,
        note: 'High Confidence • $sourceName $confidence%',
      );
    }

    if (confidence >= 75 && keyScore >= 65) {
      return ChordTimelineMarker(
        id: 'single_good_${marker.id}',
        timeMs: marker.timeMs,
        chord: marker.chord,
        note: 'Good Draft • $sourceName $confidence%',
      );
    }

    return ChordTimelineMarker(
      id: 'single_review_${marker.id}',
      timeMs: marker.timeMs,
      chord: marker.chord,
      note: 'Needs Review • $sourceName $confidence%',
    );
  }

  static ChordTimelineMarker? _nearestUnusedMarker({
    required ChordTimelineMarker target,
    required List<ChordTimelineMarker> candidates,
    required Set<String> usedIds,
    required int toleranceMs,
  }) {
    ChordTimelineMarker? best;
    var bestDistance = toleranceMs + 1;

    for (final candidate in candidates) {
      if (usedIds.contains(candidate.id)) continue;

      final distance = (candidate.timeMs - target.timeMs).abs();

      if (distance <= toleranceMs && distance < bestDistance) {
        best = candidate;
        bestDistance = distance;
      }
    }

    return best;
  }

  static List<ChordTimelineMarker> _removeWeakDuplicates(
    List<ChordTimelineMarker> markers, {
    required int beatMs,
  }) {
    if (markers.isEmpty) return <ChordTimelineMarker>[];

    final sorted = [...markers]..sort((a, b) => a.timeMs.compareTo(b.timeMs));
    final output = <ChordTimelineMarker>[];

    for (final marker in sorted) {
      if (output.isEmpty) {
        output.add(marker);
        continue;
      }

      final previous = output.last;
      final close = (marker.timeMs - previous.timeMs).abs() <= beatMs * 0.55;
      final same = _sameChord(marker.chord, previous.chord);

      if (close && same) {
        final previousConfidence = confidenceFromNote(previous.note);
        final markerConfidence = confidenceFromNote(marker.note);

        if (markerConfidence > previousConfidence) {
          output[output.length - 1] = marker;
        }

        continue;
      }

      output.add(marker);
    }

    return output;
  }

  static int _selectionScore({
    required String chord,
    required int confidence,
    required String songKey,
  }) {
    final keyFit = _keyFitScore(
      chord: chord,
      songKey: songKey,
    );

    return (confidence * 0.72 + keyFit * 0.28).round();
  }

  static int _keyFitScore({
    required String chord,
    required String songKey,
  }) {
    final normalizedChord = normalizeChord(
      chord,
      worshipCleanMode: false,
    );
    final root = _root(normalizedChord);

    if (root == null) return 50;

    final suffix = _suffix(normalizedChord).toLowerCase();
    final minor = suffix.startsWith('m') && !suffix.startsWith('maj');
    final keyRoot = _root(songKey) ?? 'C';
    final keyIndex = _noteIndex(keyRoot) ?? 0;
    final rootIndex = _noteIndex(root) ?? 0;
    final interval = ((rootIndex - keyIndex) % 12 + 12) % 12;

    // Major-key worship bias:
    // I, IV, V, vi, ii, iii are strongly accepted.
    // V/V, bVII, sus/add variants are allowed as worship color chords.
    if (!minor && interval == 0) return 98; // I
    if (!minor && interval == 5) return 96; // IV
    if (!minor && interval == 7) return 96; // V
    if (minor && interval == 9) return 95; // vi
    if (minor && interval == 2) return 90; // ii
    if (minor && interval == 4) return 86; // iii
    if (!minor && interval == 2) return 82; // V/V, common worship lift
    if (!minor && interval == 10) return 72; // bVII borrowed
    if (!minor && interval == 9) return 58; // VI major borrowed
    if (minor && interval == 5) return 60; // iv minor borrowed

    return 38;
  }

  static String normalizeChord(
    String value, {
    required bool worshipCleanMode,
  }) {
    var clean = value
        .trim()
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll('♯', '#')
        .replaceAll('♭', 'b');

    if (clean.isEmpty || clean == '—') return clean;

    final slashParts = clean.split('/');
    final main = slashParts.first.trim();
    final bass = slashParts.length > 1 ? slashParts.last.trim() : '';

    final match = RegExp(r'^([A-Ga-g](?:#|b)?)(.*)$').firstMatch(main);

    if (match == null) return clean;

    final root = _normalizePitch(_formatRoot(match.group(1) ?? 'C'));
    var suffix = (match.group(2) ?? '').trim();

    suffix = _normalizeSuffix(suffix);

    if (worshipCleanMode) {
      suffix = _cleanWorshipSuffix(suffix);
    }

    final normalizedBass = bass.isEmpty
        ? ''
        : '/${_normalizePitch(_formatRoot(bass))}';

    return '$root$suffix$normalizedBass';
  }

  static int confidenceFromNote(String note) {
    final matches = RegExp(r'(\d{1,3})\s*%').allMatches(note).toList();

    if (matches.isEmpty) return 72;

    final values = matches
        .map((match) => int.tryParse(match.group(1) ?? '') ?? 72)
        .map((value) => value.clamp(1, 99))
        .toList();

    return values.reduce(math.max);
  }

  static int _beatMs(int bpm) {
    final safeBpm = bpm <= 0 ? 72 : bpm;
    return (60000 / safeBpm).round();
  }

  static int _quantizeToBeat(int timeMs, int beatMs) {
    if (beatMs <= 0) return timeMs;
    return (timeMs / beatMs).round() * beatMs;
  }

  static bool _sameChord(String first, String second) {
    return normalizeChord(first, worshipCleanMode: true) ==
        normalizeChord(second, worshipCleanMode: true);
  }

  static String? _root(String chord) {
    final match = RegExp(r'^([A-G](?:#|b)?)').firstMatch(chord.trim());
    if (match == null) return null;
    return _normalizePitch(match.group(1) ?? 'C');
  }

  static String _suffix(String chord) {
    final match = RegExp(r'^[A-G](?:#|b)?([^/]*)').firstMatch(chord.trim());
    return match?.group(1) ?? '';
  }

  static String _formatRoot(String value) {
    final clean = value.trim();
    if (clean.isEmpty) return 'C';
    return clean.substring(0, 1).toUpperCase() +
        (clean.length > 1 ? clean.substring(1) : '');
  }

  static String _normalizePitch(String note) {
    switch (note) {
      case 'Db':
        return 'C#';
      case 'Eb':
        return 'D#';
      case 'Gb':
        return 'F#';
      case 'Ab':
        return 'G#';
      case 'Bb':
        return 'A#';
      default:
        return note;
    }
  }

  static int? _noteIndex(String note) {
    switch (_normalizePitch(note)) {
      case 'C':
        return 0;
      case 'C#':
        return 1;
      case 'D':
        return 2;
      case 'D#':
        return 3;
      case 'E':
        return 4;
      case 'F':
        return 5;
      case 'F#':
        return 6;
      case 'G':
        return 7;
      case 'G#':
        return 8;
      case 'A':
        return 9;
      case 'A#':
        return 10;
      case 'B':
        return 11;
      default:
        return null;
    }
  }

  static String _normalizeSuffix(String suffix) {
    final clean = suffix
        .trim()
        .replaceAll(' ', '')
        .replaceAll('Δ', 'maj')
        .toLowerCase();

    if (clean.isEmpty) return '';
    if (clean == 'm' || clean == 'min' || clean == 'minor') return 'm';
    if (clean == '7' || clean == 'dom7') return '7';
    if (clean == 'm7' || clean == 'min7' || clean == 'minor7') return 'm7';
    if (clean == 'maj7' || clean == 'ma7' || clean == 'major7') {
      return 'maj7';
    }
    if (clean == 'sus2') return 'sus2';
    if (clean == 'sus' || clean == 'sus4') return 'sus4';
    if (clean == 'add9' || clean == 'add2' || clean == '2') return 'add9';
    if (clean == '5' || clean == 'power') return '5';

    if (clean.startsWith('m') && clean.contains('7')) return 'm7';
    if (clean.startsWith('maj')) return 'maj7';
    if (clean.contains('sus2')) return 'sus2';
    if (clean.contains('sus')) return 'sus4';
    if (clean.contains('add9') || clean.contains('add2')) return 'add9';
    if (clean.contains('7')) return '7';

    return '';
  }

  static String _cleanWorshipSuffix(String suffix) {
    switch (suffix) {
      case 'm7':
        return 'm';
      case 'maj7':
      case '7':
      case 'sus2':
      case 'sus4':
      case 'add9':
        return '';
      default:
        return suffix;
    }
  }
}
