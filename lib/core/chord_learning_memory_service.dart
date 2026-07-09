import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../models/chord_learning_sample.dart';
import '../models/chord_timeline_marker.dart';
import 'chord_analysis_alignment_service.dart';

class ChordLearningMemoryService {
  const ChordLearningMemoryService(
      {this.storageFileName = 'chord_learning_memory.json'});

  final String storageFileName;

  Future<int> sampleCount({String? audioPath}) async {
    final samples = await loadSamples(audioPath: audioPath);
    return samples.length;
  }

  Future<List<ChordLearningSample>> loadSamples({String? audioPath}) async {
    final file = await _resolveFile(audioPath: audioPath);

    if (!await file.exists()) return <ChordLearningSample>[];

    try {
      final decoded = jsonDecode(await file.readAsString());
      final list = decoded is List ? decoded : <dynamic>[];

      return list
          .whereType<Map>()
          .map((item) =>
              ChordLearningSample.fromJson(Map<String, dynamic>.from(item)))
          .where((item) =>
              item.detectedChord.trim().isNotEmpty &&
              item.correctedChord.trim().isNotEmpty)
          .toList();
    } catch (_) {
      return <ChordLearningSample>[];
    }
  }

  Future<void> clear({String? audioPath}) async {
    final file = await _resolveFile(audioPath: audioPath);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<ChordLearningSample> learnCorrection({
    required String songUid,
    required String songTitle,
    required String songKey,
    required String detectedChord,
    required String correctedChord,
    required String source,
    required int timeMs,
    required int bpm,
    required int beatsPerBar,
    required int originalConfidence,
    required bool verified,
    required String analyzerNote,
    String? audioPath,
  }) async {
    final normalizedDetected =
        normalizeChord(detectedChord, worshipCleanMode: false);
    final normalizedCorrected =
        normalizeChord(correctedChord, worshipCleanMode: false);
    final normalizedKey =
        normalizeChord(songKey, worshipCleanMode: false).split('/').first;

    final samples = await loadSamples(audioPath: audioPath);
    final now = DateTime.now().millisecondsSinceEpoch;

    final existingIndex = samples.indexWhere((sample) {
      return _sameKey(sample.songKey, normalizedKey) &&
          _sameChord(sample.detectedChord, normalizedDetected) &&
          _sameChord(sample.correctedChord, normalizedCorrected);
    });

    final learnedConfidence = _learnedConfidence(
      originalConfidence: originalConfidence,
      previousUses: existingIndex >= 0 ? samples[existingIndex].uses : 0,
      correction: !_sameChord(normalizedDetected, normalizedCorrected),
      verified: verified,
    );

    final ChordLearningSample saved;

    if (existingIndex >= 0) {
      final current = samples[existingIndex];
      saved = current.copyWith(
        songUid: songUid,
        songTitle: songTitle,
        source: source,
        timeMs: timeMs,
        bpm: bpm,
        beatsPerBar: beatsPerBar,
        originalConfidence:
            math.max(current.originalConfidence, originalConfidence),
        learnedConfidence:
            math.max(current.learnedConfidence, learnedConfidence),
        uses: current.uses + 1,
        verified: current.verified || verified,
        updatedAtMs: now,
        analyzerNote: analyzerNote,
      );
      samples[existingIndex] = saved;
    } else {
      saved = ChordLearningSample(
        id: 'learn_${now}_${samples.length}',
        songUid: songUid,
        songTitle: songTitle,
        songKey: normalizedKey,
        detectedChord: normalizedDetected,
        correctedChord: normalizedCorrected,
        source: source,
        timeMs: timeMs,
        bpm: bpm,
        beatsPerBar: beatsPerBar,
        originalConfidence: originalConfidence.clamp(1, 99).toInt(),
        learnedConfidence: learnedConfidence,
        uses: 1,
        verified: verified,
        createdAtMs: now,
        updatedAtMs: now,
        analyzerNote: analyzerNote,
      );
      samples.add(saved);
    }

    await _saveSamples(samples, audioPath: audioPath);
    return saved;
  }

  Future<ChordLearningSample> learnVerified({
    required String songUid,
    required String songTitle,
    required String songKey,
    required String chord,
    required String source,
    required int timeMs,
    required int bpm,
    required int beatsPerBar,
    required int originalConfidence,
    required String analyzerNote,
    String? audioPath,
  }) {
    return learnCorrection(
      songUid: songUid,
      songTitle: songTitle,
      songKey: songKey,
      detectedChord: chord,
      correctedChord: chord,
      source: source,
      timeMs: timeMs,
      bpm: bpm,
      beatsPerBar: beatsPerBar,
      originalConfidence: originalConfidence,
      verified: true,
      analyzerNote: analyzerNote,
      audioPath: audioPath,
    );
  }

  Future<List<ChordTimelineMarker>> applyToMarkers({
    required List<ChordTimelineMarker> markers,
    required String songUid,
    required String songTitle,
    required String songKey,
    required int bpm,
    required int beatsPerBar,
    required String sourceName,
    required bool worshipCleanMode,
    String? audioPath,
  }) async {
    if (markers.isEmpty) return markers;

    final samples = await loadSamples(audioPath: audioPath);
    if (samples.isEmpty) return markers;

    final key =
        normalizeChord(songKey, worshipCleanMode: false).split('/').first;
    final sortedSamples = [...samples]..sort((a, b) {
        final confidence = b.learnedConfidence.compareTo(a.learnedConfidence);
        if (confidence != 0) return confidence;
        return b.uses.compareTo(a.uses);
      });

    return markers.map((marker) {
      if (_isVerified(marker.note)) return marker;

      final markerChord = normalizeChord(marker.chord, worshipCleanMode: false);
      final baseConfidence =
          ChordAnalysisAlignmentService.confidenceFromNote(marker.note);

      final correction = _firstSampleWhere(sortedSamples, (sample) {
        return _sameKey(sample.songKey, key) &&
            _sameChord(sample.detectedChord, markerChord) &&
            !_sameChord(sample.correctedChord, markerChord);
      });

      if (correction != null) {
        final confidence = math
            .max(
              baseConfidence,
              math.min(98, correction.learnedConfidence + correction.uses * 2),
            )
            .round();
        final correctedChord = normalizeChord(
          correction.correctedChord,
          worshipCleanMode: worshipCleanMode,
        );

        return ChordTimelineMarker(
          id: 'learned_${marker.id}',
          timeMs: marker.timeMs,
          chord: correctedChord,
          note: _mergeNote(
            'Learned Suggestion • $confidence% • corrected ${marker.chord} → $correctedChord',
            marker.note,
          ),
        );
      }

      final verifiedMatch = _firstSampleWhere(sortedSamples, (sample) {
        return _sameKey(sample.songKey, key) &&
            _sameChord(sample.correctedChord, markerChord) &&
            sample.verified;
      });

      if (verifiedMatch != null) {
        final confidence = math
            .max(
              baseConfidence,
              math.min(
                  97, verifiedMatch.learnedConfidence + verifiedMatch.uses),
            )
            .round();

        if (confidence <= baseConfidence) return marker;

        return ChordTimelineMarker(
          id: 'learned_${marker.id}',
          timeMs: marker.timeMs,
          chord: marker.chord,
          note: _mergeNote(
            'Learned High Confidence • $confidence%',
            marker.note,
          ),
        );
      }

      return marker;
    }).toList()
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));
  }

  static String normalizeChord(String chord, {required bool worshipCleanMode}) {
    return ChordAnalysisAlignmentService.normalizeChord(
      chord,
      worshipCleanMode: worshipCleanMode,
    );
  }

  static ChordLearningSample? _firstSampleWhere(
    List<ChordLearningSample> samples,
    bool Function(ChordLearningSample sample) test,
  ) {
    for (final sample in samples) {
      if (test(sample)) return sample;
    }
    return null;
  }

  Future<void> _saveSamples(
    List<ChordLearningSample> samples, {
    String? audioPath,
  }) async {
    final file = await _resolveFile(audioPath: audioPath);
    await file.parent.create(recursive: true);

    final encoded = const JsonEncoder.withIndent('  ').convert(
      samples.map((sample) => sample.toJson()).toList(),
    );

    await file.writeAsString(encoded);
  }

  Future<File> _resolveFile({String? audioPath}) async {
    final candidates = <Directory>[];

    if (Platform.isAndroid) {
      candidates
          .add(Directory('/data/user/0/com.example.worship_team_chords/files'));
      candidates
          .add(Directory('/data/data/com.example.worship_team_chords/files'));
    }

    final appData = Platform.environment['APPDATA'];
    if (appData != null && appData.trim().isNotEmpty) {
      candidates.add(Directory('$appData/WorshipTeamChords'));
    }

    final home =
        Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    if (home != null && home.trim().isNotEmpty) {
      candidates.add(Directory('$home/.worship_team_chords'));
    }

    if (audioPath != null && audioPath.trim().isNotEmpty) {
      final parent = File(audioPath).parent;
      candidates.add(parent);
    }

    candidates.add(Directory.systemTemp);

    for (final directory in candidates) {
      try {
        if (!await directory.exists()) {
          await directory.create(recursive: true);
        }
        final probe = File('${directory.path}/.learning_write_test');
        await probe.writeAsString('ok');
        await probe.delete();
        return File('${directory.path}/$storageFileName');
      } catch (_) {
        continue;
      }
    }

    return File('${Directory.systemTemp.path}/$storageFileName');
  }

  static bool _sameChord(String first, String second) {
    return normalizeChord(first, worshipCleanMode: true) ==
        normalizeChord(second, worshipCleanMode: true);
  }

  static bool _sameKey(String first, String second) {
    return normalizeChord(first, worshipCleanMode: true).split('/').first ==
        normalizeChord(second, worshipCleanMode: true).split('/').first;
  }

  static bool _isVerified(String note) {
    return note.toLowerCase().contains('verified');
  }

  static int _learnedConfidence({
    required int originalConfidence,
    required int previousUses,
    required bool correction,
    required bool verified,
  }) {
    final boost = (correction ? 12 : 7) + (verified ? 8 : 0) + previousUses * 2;
    return (originalConfidence + boost).clamp(75, 99).toInt();
  }

  static String _mergeNote(String learnedNote, String originalNote) {
    final original = _stripRepeatedLearning(originalNote);
    if (original.isEmpty) return learnedNote;
    return '$learnedNote • $original';
  }

  static String _stripRepeatedLearning(String note) {
    final parts = note
        .split('•')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .where((part) {
      final lower = part.toLowerCase();
      if (lower.startsWith('learned')) return false;
      if (lower.startsWith('corrected ')) return false;
      return true;
    }).toList();

    return parts.join(' • ');
  }
}
