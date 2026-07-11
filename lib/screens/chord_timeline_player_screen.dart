import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../core/audio_chord_analysis_service.dart';
import '../core/analyzer_auto_mode_service.dart';
import '../core/app_store.dart';
import '../core/chord_analysis_alignment_service.dart';
import '../core/chord_learning_memory_service.dart';
import '../core/chord_timeline_store.dart';
import '../core/local_audio_match_service.dart';
import '../core/offline_chord_analyzer_service.dart';
import '../core/song_content_normalizer.dart';
import '../core/worship_clean_chord_service.dart';
import '../models/chord_timeline_marker.dart';
import '../models/song.dart';

enum _TimelineBottomMode {
  fullScreen,
  timeline,
  staff,
  keyboard,
  guitar,
  settings,
}

enum _AnalyzerRunMode {
  auto,
  best,
  server,
  offline,
}

enum _TempoAnalysisMode {
  half,
  original,
  doubleTempo,
}

class ChordTimelinePlayerScreen extends StatefulWidget {
  const ChordTimelinePlayerScreen({
    super.key,
    required this.song,
  });

  final WorshipSong song;

  @override
  State<ChordTimelinePlayerScreen> createState() =>
      _ChordTimelinePlayerScreenState();
}

class _ChordTimelinePlayerScreenState extends State<ChordTimelinePlayerScreen> {
  static const String _audioAnalyzerBaseUrl = String.fromEnvironment(
    'AUDIO_ANALYZER_URL',
    defaultValue: 'https://audio-chord-analyzer-api.onrender.com',
  );

  final AudioPlayer _player = AudioPlayer();
  final ChordTimelineStore _store = ChordTimelineStore();
  final ChordLearningMemoryService _learningMemory =
      const ChordLearningMemoryService();
  final AnalyzerAutoModeService _autoAnalyzer = const AnalyzerAutoModeService();
  final ScrollController _timelineScrollController = ScrollController();

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<PlayerState>? _stateSub;

  late WorshipSong _song;
  List<ChordTimelineMarker> _markers = <ChordTimelineMarker>[];

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration? _loopA;
  Duration? _loopB;

  bool _loading = true;
  bool _playing = false;
  bool _focusMode = false;
  bool _abLoopEnabled = false;
  bool _worshipCleanMode = true;
  bool _melodySuppressor = false;

  double _volume = 1.0;
  double _playbackSpeed = 1.0;
  int _transposeSteps = 0;
  int? _meterOverride;
  int? _targetBarCountOverride;

  bool _autoDetectBpmBeforeAnalyze = true;
  double? _detectedBpm;
  int? _detectedBarCount;
  String? _detectedKey;
  double? _detectedKeyConfidence;
  String? _detectedAnalyzerEngine;
  String? _bpmAnalysisNote;

  // Phase 4U: Chordify-style timing sync.
  // The analyzer can return the real first beat/downbeat, beat length and bar
  // length. We use these for the highlighted beat/bar and for snapping chord
  // blocks to the audio grid.
  int _gridStartOffsetMs = 0;
  double? _analyzerBeatMs;
  double? _analyzerBarMs;
  int? _timingConfidence;

  int _learningSampleCount = 0;
  int _learningSuggestionCount = 0;

  bool _lastServerAvailable = false;
  bool _lastOfflineAvailable = false;
  String _autoAnalyzerStatus = 'Auto analyzer not checked yet.';
  String _verificationStatus = 'Draft timeline';

  _TempoAnalysisMode _tempoAnalysisMode = _TempoAnalysisMode.original;
  _AnalyzerRunMode _lastAnalyzerMode = _AnalyzerRunMode.auto;

  String _loadingText = 'Loading audio...';
  String? _error;
  String? _analysisError;

  DateTime _lastAutoScroll = DateTime.fromMillisecondsSinceEpoch(0);

  _TimelineBottomMode _bottomMode = _TimelineBottomMode.guitar;

  int get _beatsPerBar {
    if (_meterOverride != null) {
      return _meterOverride!;
    }

    final first = _song.timeSignature.split('/').first.trim();
    final parsed = int.tryParse(first);

    if (parsed == null || parsed <= 0 || parsed > 12) {
      return 4;
    }

    return parsed;
  }

  double get _effectiveBpm {
    final targetBars = _targetBarCountOverride;

    if (targetBars != null &&
        targetBars > 0 &&
        _duration.inMilliseconds > 0 &&
        _beatsPerBar > 0) {
      final computedBpm =
          targetBars * _beatsPerBar * 60000 / _duration.inMilliseconds;

      return computedBpm.clamp(30.0, 260.0).toDouble();
    }

    final base = _song.bpm <= 0 ? 72.0 : _song.bpm.toDouble();

    switch (_tempoAnalysisMode) {
      case _TempoAnalysisMode.half:
        return math.max(30.0, base / 2.0);
      case _TempoAnalysisMode.original:
        return base;
      case _TempoAnalysisMode.doubleTempo:
        return math.min(260.0, base * 2.0);
    }
  }

  double get _beatMs {
    final serverBeatMs = _analyzerBeatMs;
    if (serverBeatMs != null && serverBeatMs >= 180 && serverBeatMs <= 2400) {
      return serverBeatMs;
    }
    return 60000 / _effectiveBpm;
  }

  double get _barMs {
    final serverBarMs = _analyzerBarMs;
    if (serverBarMs != null && serverBarMs >= 600 && serverBarMs <= 20000) {
      return serverBarMs;
    }
    return _beatMs * _beatsPerBar;
  }

  int _gridPositionMs(Duration position) {
    return math.max(0, position.inMilliseconds - _gridStartOffsetMs);
  }

  String get _analysisKeyGuide {
    final detected = _detectedKey?.trim();
    final confidence = _detectedKeyConfidence ?? 0.0;

    if (detected != null && detected.isNotEmpty && confidence >= 0.55) {
      return detected;
    }

    return _song.originalKey;
  }

  int get _currentBar {
    if (_barMs <= 0) return 0;
    return (_gridPositionMs(_position) / _barMs).floor();
  }

  int get _currentBeat {
    if (_beatMs <= 0 || _barMs <= 0) return 0;
    return ((_gridPositionMs(_position) % _barMs) / _beatMs).floor();
  }

  int get _totalBars {
    final effectiveDurationMs = math.max(
      0,
      _duration.inMilliseconds - _gridStartOffsetMs,
    );

    final durationBars = effectiveDurationMs <= 0 || _barMs <= 0
        ? 16
        : (effectiveDurationMs / _barMs).ceil() + 1;

    final markerBars = _markers.isEmpty || _barMs <= 0
        ? 0
        : (_markers.last.timeMs / _barMs).ceil() + 2;

    return math.max(
      16,
      math.max(durationBars, markerBars),
    );
  }

  int get _verifiedBlockCount {
    return _markers.where((marker) => _noteHasVerified(marker.note)).length;
  }

  @override
  void initState() {
    super.initState();

    _song = widget.song;

    _positionSub = _player.positionStream.listen((position) {
      if (_abLoopEnabled &&
          _loopA != null &&
          _loopB != null &&
          position >= _loopB!) {
        _player.seek(_loopA!);
      }

      if (!mounted) return;

      setState(() {
        _position = position;
      });

      _autoScrollTimeline(position);
    });

    _durationSub = _player.durationStream.listen((duration) {
      if (!mounted) return;

      setState(() {
        _duration = duration ?? Duration.zero;
      });
    });

    _stateSub = _player.playerStateStream.listen((state) {
      if (!mounted) return;

      setState(() {
        _playing = state.playing;
      });
    });

    _initialize();
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _durationSub?.cancel();
    _stateSub?.cancel();
    _timelineScrollController.dispose();
    _player.dispose();
    super.dispose();
  }

  List<String> get _timelineStoreKeys {
    final keys = <String>[];

    void addKey(String value) {
      final clean = value.trim();
      if (clean.isEmpty) return;
      if (!keys.contains(clean)) keys.add(clean);
    }

    // UID is the canonical key. Title/key-based keys are fallback only.
    // This prevents old title/key saves from restoring the first analysis.
    addKey(_song.uid);

    final cleanTitle = SongContentNormalizer.cleanTitle(_song.title)
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');

    final cleanArtist = _song.artist
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');

    final cleanKey = _song.originalKey
        .toLowerCase()
        .trim()
        .replaceAll(RegExp(r'[^a-z0-9#b]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_|_$'), '');

    if (cleanTitle.isNotEmpty) {
      addKey('timeline_${cleanTitle}_${cleanArtist}_$cleanKey');
      addKey('timeline_${cleanTitle}_${cleanArtist}');
      addKey('timeline_$cleanTitle');
    }

    return keys;
  }

  Future<List<ChordTimelineMarker>> _loadSavedMarkers() async {
    List<ChordTimelineMarker> bestMarkers = const <ChordTimelineMarker>[];
    Map<String, dynamic>? bestMetadata;
    var bestSavedAtMs = -1;
    var fallbackRank = 0;

    for (final key in _timelineStoreKeys) {
      final markers = await _store.loadMarkers(key);

      if (markers.isEmpty) {
        fallbackRank++;
        continue;
      }

      final metadata = await _store.loadMetadata(key);
      final savedAtMs = _metadataSavedAtMs(metadata);
      final rankScore = savedAtMs > 0 ? savedAtMs : -fallbackRank;

      if (bestMarkers.isEmpty || rankScore > bestSavedAtMs) {
        bestMarkers = markers;
        bestMetadata = metadata;
        bestSavedAtMs = rankScore;
      }

      fallbackRank++;
    }

    if (bestMarkers.isNotEmpty) {
      _applySavedTimelineMetadata(bestMetadata);
      return bestMarkers;
    }

    return const <ChordTimelineMarker>[];
  }

  int _metadataSavedAtMs(Map<String, dynamic>? metadata) {
    if (metadata == null) return 0;
    final savedAt = '${metadata['savedAt'] ?? ''}'.trim();
    if (savedAt.isEmpty) return 0;
    return DateTime.tryParse(savedAt)?.millisecondsSinceEpoch ?? 0;
  }

  Future<void> _persistMarkers(
    List<ChordTimelineMarker> markers, {
    bool updateSongMetadata = true,
  }) async {
    final sorted = markers
        .where((marker) => marker.chord.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    final bpm = _effectiveBpm.round().clamp(30, 260).toInt();
    final timeSignature = '${_beatsPerBar}/4';
    final targetBars = _targetBarCountOverride ?? _totalBars;
    final key = _analysisKeyGuide.trim().isEmpty
        ? _song.originalKey
        : _analysisKeyGuide.trim();

    for (final storeKey in _timelineStoreKeys) {
      await _store.saveMarkers(
        songUid: storeKey,
        markers: sorted,
        bpm: bpm,
        timeSignature: timeSignature,
        detectedKey: key,
        targetBars: targetBars,
        durationMs: _duration.inMilliseconds,
        gridStartOffsetMs: _gridStartOffsetMs,
        beatMs: _analyzerBeatMs,
        barMs: _analyzerBarMs,
        timingConfidence: _timingConfidence,
      );
    }

    if (updateSongMetadata && sorted.isNotEmpty) {
      await _saveDetectedMetadataToSong(
        bpm: bpm,
        timeSignature: timeSignature,
        detectedKey: key,
      );
    }
  }

  void _applySavedTimelineMetadata(Map<String, dynamic>? metadata) {
    if (metadata == null) return;

    final savedBpm = _asIntOrNull(metadata['bpm']);
    final savedBars = _asIntOrNull(metadata['targetBars']);
    final savedDuration = _asIntOrNull(metadata['durationMs']);
    final savedGridStart = _asIntOrNull(metadata['gridStartOffsetMs']);
    final savedBeatMs = _asDoubleOrNull(metadata['beatMs']);
    final savedBarMs = _asDoubleOrNull(metadata['barMs']);
    final savedTimingConfidence = _asIntOrNull(metadata['timingConfidence']);
    final savedKey = '${metadata['detectedKey'] ?? ''}'.trim();
    final savedTimeSignature = '${metadata['timeSignature'] ?? ''}'.trim();
    final savedBeats = _beatsPerBarFromSignature(savedTimeSignature);

    if (savedBpm != null && savedBpm >= 30 && savedBpm <= 260) {
      _detectedBpm = savedBpm.toDouble();
    }

    if (savedBars != null && savedBars > 0) {
      _targetBarCountOverride = savedBars.clamp(1, 999).toInt();
      _detectedBarCount = _targetBarCountOverride;
    }

    if (savedBeats != null) {
      _meterOverride = savedBeats;
    }

    if (savedDuration != null && savedDuration > 0) {
      _duration = Duration(milliseconds: savedDuration);
    }

    if (savedGridStart != null && savedGridStart >= 0) {
      _gridStartOffsetMs = savedGridStart.clamp(0, 120000).toInt();
    }

    if (savedBeatMs != null && savedBeatMs >= 180 && savedBeatMs <= 2400) {
      _analyzerBeatMs = savedBeatMs;
    }

    if (savedBarMs != null && savedBarMs >= 600 && savedBarMs <= 20000) {
      _analyzerBarMs = savedBarMs;
    }

    if (savedTimingConfidence != null) {
      _timingConfidence = savedTimingConfidence.clamp(0, 100).toInt();
    }

    if (savedKey.isNotEmpty) {
      _detectedKey = savedKey;
      _detectedKeyConfidence ??= 0.90;
    }
  }

  int? _asIntOrNull(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.round();
    return int.tryParse(value.toString().trim());
  }

  double? _asDoubleOrNull(Object? value) {
    if (value == null) return null;
    if (value is double) return value;
    if (value is num) return value.toDouble();
    return double.tryParse(value.toString().trim());
  }

  int? _beatsPerBarFromSignature(String value) {
    final first = value.split('/').first.trim();
    final parsed = int.tryParse(first);
    if (parsed == null || parsed <= 0 || parsed > 12) return null;
    return parsed;
  }

  Future<void> _saveDetectedMetadataToSong({
    required int bpm,
    required String timeSignature,
    required String detectedKey,
  }) async {
    if (!mounted) return;

    final cleanKey =
        detectedKey.trim().isEmpty ? _song.originalKey : detectedKey.trim();

    final updatedContent = _upsertTimelineMetadataInContent(
      content: _song.content,
      key: cleanKey,
      bpm: bpm,
      timeSignature: timeSignature,
    );

    final updatedSong = _song.copyWith(
      originalKey: cleanKey,
      bpm: bpm,
      timeSignature: timeSignature,
      content: SongContentNormalizer.normalize(updatedContent),
      updatedAt: DateTime.now(),
    );

    _song = updatedSong;

    try {
      await context.read<AppStore>().saveSong(updatedSong);
    } catch (_) {
      // Timeline metadata is still saved in ChordTimelineStore above.
    }
  }

  String _upsertTimelineMetadataInContent({
    required String content,
    required String key,
    required int bpm,
    required String timeSignature,
  }) {
    final lines = content.replaceAll('\r\n', '\n').split('\n');

    final body = lines.where((line) {
      final clean = line.trim().toLowerCase();
      if (clean.isEmpty) return true;

      final normalized = clean
          .replaceAll('[', '')
          .replaceAll(']', '')
          .replaceAll(RegExp(r'\s+'), ' ');

      if (normalized.startsWith('key:')) return false;
      if (normalized.startsWith('bpm:')) return false;
      if (normalized.startsWith('tempo:')) return false;
      if (normalized.startsWith('time signature:')) return false;
      if (normalized.startsWith('meter:')) return false;
      if (normalized.startsWith('detected key:')) return false;
      if (normalized.startsWith('detected bpm:')) return false;

      return true;
    }).toList();

    while (body.isNotEmpty && body.first.trim().isEmpty) {
      body.removeAt(0);
    }

    return <String>[
      '[Key: $key]',
      '[BPM: $bpm]',
      '[Time Signature: $timeSignature]',
      '',
      ...body,
    ].join('\n').trimRight();
  }

  Future<void> _clearPersistedMarkers() async {
    for (final key in _timelineStoreKeys) {
      await _store.clearMarkers(key);
    }
  }

  Future<void> _initialize() async {
    setState(() {
      _loading = true;
      _loadingText = 'Loading audio...';
      _error = null;
      _analysisError = null;
    });

    try {
      final savedMarkers = _applyWorshipCleanMode(
        await _loadSavedMarkers(),
      )..sort((a, b) => a.timeMs.compareTo(b.timeMs));

      final audioPath = _song.audioPath;

      if (audioPath == null || audioPath.trim().isEmpty) {
        throw StateError(
          'This song has no attached MP3/audio. Attach MP3/audio in Edit Song first.',
        );
      }

      if (!const LocalAudioMatchService()
          .isStrictAudioFileMatch(_song, audioPath)) {
        throw StateError(
          'Attached audio filename does not exactly match "${_song.title}". Reattach the correct MP3/audio file.',
        );
      }

      final file = File(audioPath);

      if (!await file.exists()) {
        throw StateError('Attached audio file was not found.');
      }

      await _player.setVolume(_volume);
      await _player.setSpeed(_playbackSpeed);

      final loadedDuration = await _player.setFilePath(audioPath);

      if (!mounted) return;

      setState(() {
        _duration = loadedDuration ?? Duration.zero;
        _markers = savedMarkers;
        _loading = false;
      });

      await _refreshLearningStats();

      // Do not auto-run full analysis on screen open.
      // Cloud analysis on Render can be slow for full songs, and auto-running it
      // makes the screen look frozen. The user can tap Auto Best or Server.
      if (savedMarkers.isEmpty) {
        _inspectAutoAnalyzerSilently();
      }
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _inspectAutoAnalyzerSilently() async {
    try {
      await _inspectAutoAnalyzer();
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _lastServerAvailable = false;
        _autoAnalyzerStatus = 'Cloud analyzer not checked/offline';
      });
    }
  }

  List<ChordTimelineMarker> _applyWorshipCleanMode(
    List<ChordTimelineMarker> markers,
  ) {
    return WorshipCleanChordService.applyMode(
      markers: markers,
      key: _song.originalKey,
      enabled: _worshipCleanMode,
    );
  }

  Future<void> _refreshLearningStats() async {
    final count = await _learningMemory.sampleCount(
      audioPath: _song.audioPath,
    );

    if (!mounted) return;

    setState(() {
      _learningSampleCount = count;
    });
  }

  Future<AnalyzerAutoModeReport> _inspectAutoAnalyzer() async {
    final report = await _autoAnalyzer.inspect(
      baseUrl: _audioAnalyzerBaseUrl,
      isAndroid: Platform.isAndroid,
      learningSampleCount: _learningSampleCount,
    );

    if (!mounted) return report;

    setState(() {
      _lastServerAvailable = report.serverAvailable;
      _lastOfflineAvailable = report.offlineAvailable;
      _autoAnalyzerStatus = report.message;
    });

    return report;
  }

  Future<void> _runSmartAutoAnalyzerAndSave({
    bool showSnackbar = true,
  }) async {
    setState(() {
      _loading = true;
      _loadingText = 'Checking cloud analyzer...';
      _analysisError = null;
      _lastAnalyzerMode = _AnalyzerRunMode.server;
    });

    await _refreshLearningStats();

    AnalyzerAutoModeReport? report;

    try {
      report = await _inspectAutoAnalyzer();
    } catch (_) {
      report = null;
    }

    if (!mounted) return;

    final serverReady = report?.serverAvailable ?? false;
    final offlineReady = report?.offlineAvailable ?? false;

    setState(() {
      _lastServerAvailable = serverReady;
      _lastOfflineAvailable = offlineReady;
      _autoAnalyzerStatus = serverReady
          ? 'Cloud analyzer ready'
          : offlineReady
              ? 'Cloud unavailable • offline ready'
              : 'Analyzer unavailable';
    });

    // Auto Best is cloud-first now.
    // Your phone offline analyzer can fail with MediaCodec CodecException, so
    // automatic Server + Offline Best Accuracy is avoided here.
    if (serverReady) {
      await _analyzeMp3AndSave(showSnackbar: showSnackbar);
      return;
    }

    if (!mounted) return;

    setState(() {
      _analysisError = 'Cloud analyzer is not ready.\n\n'
          'Server URL: $_audioAnalyzerBaseUrl\n\n'
          'Open the Render URL or /health once, then tap Server again. '
          'Use Offline only manually if your phone supports the audio codec.';
      _loading = false;
    });

    if (showSnackbar && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cloud analyzer is not ready. Try Server again.'),
        ),
      );
    }
  }

  Future<void> _verifyCurrentTimeline() async {
    if (_markers.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No chord blocks to verify yet.')),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Mark timeline as verified?'),
          content: Text(
            'This will mark all ${_markers.length} chord block(s) as Verified 99% and save them into local learning memory. Use this only after reviewing the timeline.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.verified_outlined),
              label: const Text('Verify timeline'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;

    setState(() {
      _loading = true;
      _loadingText = 'Saving verified timeline...';
      _analysisError = null;
    });

    final verifiedMarkers = <ChordTimelineMarker>[];

    for (final marker in _markers) {
      final confidence = ChordAnalysisAlignmentService.confidenceFromNote(
        marker.note,
      );
      final note = _appendLearningVerifiedNote(marker.note, 'Verified 99%');
      final verifiedMarker = _copyMarkerWith(marker, note: note);

      verifiedMarkers.add(verifiedMarker);

      await _learningMemory.learnVerified(
        songUid: _song.uid,
        songTitle: SongContentNormalizer.cleanTitle(_song.title),
        songKey: _analysisKeyGuide,
        chord: verifiedMarker.chord,
        source: _sourceFromAnalyzerNote(marker.note),
        timeMs: verifiedMarker.timeMs,
        bpm: _effectiveBpm.round(),
        beatsPerBar: _beatsPerBar,
        originalConfidence: math.max(confidence, 90),
        analyzerNote: marker.note,
        audioPath: _song.audioPath,
      );
    }

    await _persistMarkers(verifiedMarkers);
    await _refreshLearningStats();

    if (!mounted) return;

    setState(() {
      _markers = verifiedMarkers;
      _verificationStatus =
          'Verified 99% • ${verifiedMarkers.length} chord blocks saved';
      _loading = false;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Verified ${verifiedMarkers.length} chord block(s) and saved learning memory.',
        ),
      ),
    );
  }

  Future<List<ChordTimelineMarker>> _applyLearningToAnalyzerMarkers({
    required List<ChordTimelineMarker> markers,
    required String sourceName,
  }) async {
    final learned = await _learningMemory.applyToMarkers(
      markers: markers,
      songUid: _song.uid,
      songTitle: SongContentNormalizer.cleanTitle(_song.title),
      songKey: _analysisKeyGuide,
      bpm: _effectiveBpm.round(),
      beatsPerBar: _beatsPerBar,
      sourceName: sourceName,
      worshipCleanMode: _worshipCleanMode,
      audioPath: _song.audioPath,
    );

    final learnedCount = learned.where((marker) {
      return marker.note.toLowerCase().contains('learned');
    }).length;

    if (mounted) {
      setState(() {
        _learningSuggestionCount = learnedCount;
      });
    }

    return learned;
  }

  Future<ChordTimelineMarker> _learnFromMarkerEdit({
    required ChordTimelineMarker before,
    required ChordTimelineMarker after,
  }) async {
    final beforeChord = ChordLearningMemoryService.normalizeChord(
      before.chord,
      worshipCleanMode: false,
    );
    final afterChord = ChordLearningMemoryService.normalizeChord(
      after.chord,
      worshipCleanMode: false,
    );

    final chordChanged = beforeChord != afterChord;
    final markedVerified = _noteHasVerified(after.note);

    if (!chordChanged && !markedVerified) {
      return after;
    }

    final source = _sourceFromAnalyzerNote(before.note);
    final confidence = ChordAnalysisAlignmentService.confidenceFromNote(
      before.note,
    );

    if (chordChanged) {
      await _learningMemory.learnCorrection(
        songUid: _song.uid,
        songTitle: SongContentNormalizer.cleanTitle(_song.title),
        songKey: _analysisKeyGuide,
        detectedChord: before.chord,
        correctedChord: after.chord,
        source: source,
        timeMs: after.timeMs,
        bpm: _effectiveBpm.round(),
        beatsPerBar: _beatsPerBar,
        originalConfidence: confidence,
        verified: true,
        analyzerNote: before.note,
        audioPath: _song.audioPath,
      );
    } else {
      await _learningMemory.learnVerified(
        songUid: _song.uid,
        songTitle: SongContentNormalizer.cleanTitle(_song.title),
        songKey: _analysisKeyGuide,
        chord: after.chord,
        source: source,
        timeMs: after.timeMs,
        bpm: _effectiveBpm.round(),
        beatsPerBar: _beatsPerBar,
        originalConfidence: confidence,
        analyzerNote: before.note,
        audioPath: _song.audioPath,
      );
    }

    await _refreshLearningStats();

    final note = _appendLearningVerifiedNote(
      after.note,
      chordChanged ? 'Verified 99% • Learned correction' : 'Verified 99%',
    );

    return _copyMarkerWith(after, note: note);
  }

  Future<ChordTimelineMarker> _learnFromNewVerifiedMarker(
    ChordTimelineMarker marker,
  ) async {
    if (!_noteHasVerified(marker.note)) return marker;

    await _learningMemory.learnVerified(
      songUid: _song.uid,
      songTitle: SongContentNormalizer.cleanTitle(_song.title),
      songKey: _analysisKeyGuide,
      chord: marker.chord,
      source: 'Manual',
      timeMs: marker.timeMs,
      bpm: _effectiveBpm.round(),
      beatsPerBar: _beatsPerBar,
      originalConfidence: 99,
      analyzerNote: marker.note,
      audioPath: _song.audioPath,
    );

    await _refreshLearningStats();
    return marker;
  }

  Future<void> _applyLearningToCurrentTimeline() async {
    if (_markers.isEmpty) return;

    final learned = await _applyLearningToAnalyzerMarkers(
      markers: _markers,
      sourceName: 'Timeline',
    );

    setState(() {
      _markers = learned;
    });

    await _saveMarkers();

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _learningSuggestionCount <= 0
              ? 'Learning memory checked. No matching corrections yet.'
              : 'Applied $_learningSuggestionCount learned suggestion(s).',
        ),
      ),
    );
  }

  Future<void> _clearLearningMemory() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Clear learning memory?'),
          content: const Text(
            'This removes locally saved chord corrections and verified samples. Your saved song timeline markers will not be deleted.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context, true),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Clear'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;

    await _learningMemory.clear(audioPath: _song.audioPath);
    await _refreshLearningStats();

    if (!mounted) return;

    setState(() {
      _learningSuggestionCount = 0;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Learning memory cleared.')),
    );
  }

  bool _noteHasVerified(String note) {
    return note.toLowerCase().contains('verified');
  }

  String _sourceFromAnalyzerNote(String note) {
    final lower = note.toLowerCase();
    if (lower.contains('server + offline') || lower.contains('consensus')) {
      return 'Consensus';
    }
    if (lower.contains('server')) return 'Server';
    if (lower.contains('offline')) return 'Offline';
    if (lower.contains('manual')) return 'Manual';
    return 'Timeline';
  }

  String _appendLearningVerifiedNote(String current, String addition) {
    final clean = current.trim();
    final lower = clean.toLowerCase();

    if (lower.contains(addition.toLowerCase())) return clean;
    if (clean.isEmpty) return addition;
    if (lower.contains('verified 99%')) return clean;

    return '$clean • $addition';
  }

  Future<void> _setWorshipCleanMode(bool value) async {
    final updatedMarkers = WorshipCleanChordService.applyMode(
      markers: _markers,
      key: _song.originalKey,
      enabled: value,
    );

    setState(() {
      _worshipCleanMode = value;
      _markers = updatedMarkers;
    });

    await _saveMarkers();

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          value
              ? 'Worship Clean Mode ON. Chords simplified for worship team.'
              : 'Worship Clean Mode OFF. Raw chords restored when available.',
        ),
      ),
    );
  }

  Future<void> _setVolume(double value) async {
    setState(() {
      _volume = value.clamp(0.0, 1.0).toDouble();
    });

    await _player.setVolume(_volume);
  }

  Future<void> _setPlaybackSpeed(double value) async {
    setState(() {
      _playbackSpeed = value.clamp(0.50, 1.50).toDouble();
    });

    await _player.setSpeed(_playbackSpeed);
  }

  void _setTranspose(int value) {
    setState(() {
      _transposeSteps = value.clamp(-12, 12).toInt();
    });
  }

  void _clearTargetBarCount() {
    setState(() {
      _targetBarCountOverride = null;
    });
  }

  void _nudgeTargetBarCount(int delta) {
    final current = _targetBarCountOverride ?? _totalBars;

    setState(() {
      _targetBarCountOverride = (current + delta).clamp(1, 999).toInt();
    });
  }

  Future<void> _showTargetBarCountDialog() async {
    final controller = TextEditingController(
      text: '${_targetBarCountOverride ?? _totalBars}',
    );

    final result = await showDialog<int>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Set timeline bars'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Some analyzers show more bars when they detect a faster timeline tempo. If the saved song BPM is too slow, the timeline will show fewer bars.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Target bar count',
                  hintText: 'Example: 155',
                  helperText:
                      'This recalculates the timeline BPM without changing audio speed.',
                  border: const OutlineInputBorder(),
                  prefixIcon: const Icon(Icons.view_timeline_outlined),
                  suffixText: '${_effectiveBpm.round()} BPM',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 0),
              child: const Text('Auto'),
            ),
            FilledButton.icon(
              onPressed: () {
                final parsed = int.tryParse(controller.text.trim());
                Navigator.pop(context, parsed);
              },
              icon: const Icon(Icons.check),
              label: const Text('Apply'),
            ),
          ],
        );
      },
    );

    controller.dispose();

    if (result == null) return;

    setState(() {
      if (result <= 0) {
        _targetBarCountOverride = null;
      } else {
        _targetBarCountOverride = result.clamp(1, 999).toInt();
      }
    });
  }

  Future<void> _analyzeBpmGridFromAudio({
    bool showSnackbar = true,
  }) async {
    setState(() {
      _loading = true;
      _loadingText = 'Analyzing BPM and timeline grid...';
      _analysisError = null;
    });

    _AnalyzerDraftResult? serverResult;
    _AnalyzerDraftResult? offlineResult;
    Object? serverError;
    Object? offlineError;

    try {
      if (mounted) {
        setState(() {
          _loadingText = 'Checking BPM from server analyzer...';
        });
      }

      serverResult = await _runServerAnalyzerDraft();
    } catch (error) {
      serverError = error;
    }

    if (Platform.isAndroid) {
      try {
        if (mounted) {
          setState(() {
            _loadingText = 'Checking BPM from offline analyzer...';
          });
        }

        offlineResult = await _runOfflineAnalyzerDraft();
      } catch (error) {
        offlineError = error;
      }
    }

    if (!mounted) return;

    final applied = _autoApplyBpmGridFromDrafts(
      serverResult: serverResult,
      offlineResult: offlineResult,
    );

    if (!applied) {
      setState(() {
        _analysisError = [
          'BPM/Grid analysis failed.',
          if (serverError != null) 'Server: $serverError',
          if (offlineError != null) 'Offline: $offlineError',
          if (!Platform.isAndroid) 'Offline analyzer runs on Android only.',
          'Tip: You can still set Timeline Bars manually, for example 155.',
        ].join('\n\n');
        _loading = false;
      });

      if (showSnackbar && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not detect BPM/grid automatically.'),
          ),
        );
      }
      return;
    }

    if (!mounted) return;

    setState(() {
      _loading = false;
    });

    if (showSnackbar && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _bpmAnalysisNote ?? 'Detected BPM/grid successfully.',
          ),
        ),
      );
    }
  }

  bool _autoApplyBpmGridFromAnalyzerResult({
    required List<ChordTimelineMarker> markers,
    required int durationMs,
    required String sourceName,
    double? detectedBpm,
    double? timelineBpm,
    int? estimatedBars,
    String? detectedKey,
    double? gridConfidence,
    double? keyConfidence,
    String? engine,
    int? detectedBeatsPerBar,
  }) {
    if (!_autoDetectBpmBeforeAnalyze) return false;

    final effectiveDurationMs = math.max(
      durationMs,
      _duration.inMilliseconds,
    );

    final analyzerBeatsPerBar = detectedBeatsPerBar == null
        ? null
        : detectedBeatsPerBar.clamp(1, 12).toInt();
    final inferredBeatsPerBar = analyzerBeatsPerBar ??
        _inferBeatsPerBarFromMarkers(
          markers: markers,
          durationMs: effectiveDurationMs,
          fallback: _beatsPerBar,
        );

    _meterOverride = inferredBeatsPerBar;

    final metadataEstimate = _estimateFromAnalyzerMetadata(
      detectedBpm: detectedBpm,
      timelineBpm: timelineBpm,
      estimatedBars: estimatedBars,
      durationMs: effectiveDurationMs,
      beatsPerBar: inferredBeatsPerBar,
      confidence: gridConfidence,
    );

    if (metadataEstimate != null) {
      _applyBpmGridEstimate(
        estimate: metadataEstimate,
        sourceName: sourceName,
        detectedKey: detectedKey,
        keyConfidence: keyConfidence,
        engine: engine,
      );
      return true;
    }

    final estimate = _estimateBpmGrid(
      markers: markers,
      durationMs: effectiveDurationMs,
      beatsPerBar: _beatsPerBar,
    );

    if (estimate == null) return false;

    _applyBpmGridEstimate(
      estimate: estimate,
      sourceName: sourceName,
      detectedKey: detectedKey,
      keyConfidence: keyConfidence,
      engine: engine,
    );
    return true;
  }

  bool _autoApplyBpmGridFromDrafts({
    required _AnalyzerDraftResult? serverResult,
    required _AnalyzerDraftResult? offlineResult,
  }) {
    if (!_autoDetectBpmBeforeAnalyze) return false;

    final metadataCandidate = _bestMetadataCandidateFromDrafts(
      serverResult: serverResult,
      offlineResult: offlineResult,
    );

    if (metadataCandidate != null) {
      _applyBpmGridEstimate(
        estimate: metadataCandidate.estimate,
        sourceName: metadataCandidate.sourceName,
        detectedKey: metadataCandidate.detectedKey,
        keyConfidence: metadataCandidate.keyConfidence,
        engine: metadataCandidate.engine,
      );
      return true;
    }

    final allMarkers = <ChordTimelineMarker>[
      ...?serverResult?.markers,
      ...?offlineResult?.markers,
    ]..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    final durationMs = math.max(
      math.max(serverResult?.durationMs ?? 0, offlineResult?.durationMs ?? 0),
      _duration.inMilliseconds,
    );

    final estimate = _estimateBpmGrid(
      markers: allMarkers,
      durationMs: durationMs,
      beatsPerBar: _beatsPerBar,
    );

    if (estimate == null) return false;

    _applyBpmGridEstimate(
      estimate: estimate,
      sourceName: serverResult != null && offlineResult != null
          ? 'Server + Offline timing'
          : serverResult != null
              ? 'Server timing'
              : 'Offline timing',
    );
    return true;
  }

  _AnalyzerGridCandidate? _bestMetadataCandidateFromDrafts({
    required _AnalyzerDraftResult? serverResult,
    required _AnalyzerDraftResult? offlineResult,
  }) {
    final candidates = <_AnalyzerGridCandidate>[];

    void addCandidate(_AnalyzerDraftResult? result) {
      if (result == null) return;

      final estimate = _estimateFromAnalyzerMetadata(
        detectedBpm: result.detectedBpm,
        timelineBpm: result.timelineBpm,
        estimatedBars: result.estimatedBars,
        durationMs: math.max(result.durationMs, _duration.inMilliseconds),
        beatsPerBar: _beatsPerBar,
        confidence: result.gridConfidence,
      );

      if (estimate == null) return;

      candidates.add(
        _AnalyzerGridCandidate(
          sourceName: '${result.source} metadata',
          estimate: estimate,
          detectedKey: result.detectedKey,
          keyConfidence: result.keyConfidence,
          engine: result.engine,
        ),
      );
    }

    addCandidate(serverResult);
    addCandidate(offlineResult);

    if (candidates.isEmpty) return null;

    if (candidates.length >= 2) {
      final first = candidates[0];
      final second = candidates[1];
      final bpmGap = (first.estimate.bpm - second.estimate.bpm).abs();
      final barGap = (first.estimate.barCount - second.estimate.barCount).abs();

      if (bpmGap <= 4.0 && barGap <= 4) {
        final confidence = math.min(
          0.99,
          math.max(first.estimate.confidence, second.estimate.confidence) +
              0.08,
        );
        final mergedBpm = (first.estimate.bpm + second.estimate.bpm) / 2.0;
        final mergedBars =
            ((first.estimate.barCount + second.estimate.barCount) / 2).round();
        final chosenKey = _chooseDetectedKey(first, second);

        return _AnalyzerGridCandidate(
          sourceName: 'Server + Offline metadata agree',
          estimate: _BpmGridEstimate(
            bpm: mergedBpm,
            barCount: mergedBars,
            confidence: confidence,
            score: math.min(first.estimate.score, second.estimate.score),
          ),
          detectedKey: chosenKey,
          keyConfidence: math.max(
            first.keyConfidence ?? 0.0,
            second.keyConfidence ?? 0.0,
          ),
          engine: [first.engine, second.engine]
              .whereType<String>()
              .where((item) => item.trim().isNotEmpty)
              .join(' + '),
        );
      }
    }

    candidates.sort(
      (a, b) => b.estimate.confidence.compareTo(a.estimate.confidence),
    );

    return candidates.first;
  }

  String? _chooseDetectedKey(
    _AnalyzerGridCandidate first,
    _AnalyzerGridCandidate second,
  ) {
    final firstKey = first.detectedKey?.trim();
    final secondKey = second.detectedKey?.trim();

    if (firstKey != null &&
        firstKey.isNotEmpty &&
        secondKey != null &&
        secondKey.isNotEmpty &&
        firstKey == secondKey) {
      return firstKey;
    }

    final firstConfidence = first.keyConfidence ?? 0.0;
    final secondConfidence = second.keyConfidence ?? 0.0;

    if (firstConfidence >= secondConfidence) return firstKey;
    return secondKey;
  }

  _BpmGridEstimate? _estimateFromAnalyzerMetadata({
    required double? detectedBpm,
    required double? timelineBpm,
    required int? estimatedBars,
    required int durationMs,
    required int beatsPerBar,
    required double? confidence,
  }) {
    final bpm = _validBpm(timelineBpm) ?? _validBpm(detectedBpm);

    if (bpm == null || beatsPerBar <= 0) return null;

    final barMs = 60000 / bpm * beatsPerBar;
    final bars = estimatedBars != null && estimatedBars > 0
        ? estimatedBars
        : durationMs > 0
            ? math.max(1, (durationMs / barMs).round()).toInt()
            : null;

    if (bars == null || bars <= 0) return null;

    final confidenceValue = (confidence ?? 0.78).clamp(0.50, 0.99).toDouble();

    return _BpmGridEstimate(
      bpm: bpm,
      barCount: bars.clamp(1, 999).toInt(),
      confidence: confidenceValue,
      score: 1.0 - confidenceValue,
    );
  }

  double? _validBpm(double? value) {
    if (value == null || value.isNaN || value.isInfinite) return null;
    if (value < 30.0 || value > 260.0) return null;
    return value;
  }

  double? _percentToRatio(int? value) {
    if (value == null) return null;
    return (value / 100.0).clamp(0.0, 1.0).toDouble();
  }

  double? _safeRatio(double? value) {
    if (value == null || value.isNaN || value.isInfinite) return null;
    if (value > 1.0) return (value / 100.0).clamp(0.0, 1.0).toDouble();
    return value.clamp(0.0, 1.0).toDouble();
  }

  int _inferBeatsPerBarFromMarkers({
    required List<ChordTimelineMarker> markers,
    required int durationMs,
    required int fallback,
  }) {
    final safeFallback =
        fallback == 3 || fallback == 4 || fallback == 6 ? fallback : 4;

    if (markers.length < 6 || durationMs <= 0) {
      return safeFallback;
    }

    final times = markers
        .map((marker) => marker.timeMs)
        .where((timeMs) => timeMs > 0 && timeMs < durationMs)
        .toList()
      ..sort();

    if (times.length < 6) return safeFallback;

    final intervals = <int>[];
    for (var index = 1; index < times.length; index++) {
      final delta = times[index] - times[index - 1];
      if (delta >= 900 && delta <= 18000) {
        intervals.add(delta);
      }
    }

    if (intervals.isEmpty) return safeFallback;

    double scoreFor(int beats) {
      final bpm = _validBpm(_detectedBpm) ?? _validBpm(_effectiveBpm) ?? 72.0;
      final beatMs = 60000.0 / bpm;
      final barMs = beatMs * beats;
      var score = 0.0;

      for (final delta in intervals) {
        final bars = delta / barMs;
        score += (bars - bars.round()).abs();
      }

      if (beats == safeFallback) score -= 0.04;
      if (beats == 4) score -= 0.03;
      return score / intervals.length;
    }

    final candidates = <int>[3, 4, 6];
    candidates.sort((a, b) => scoreFor(a).compareTo(scoreFor(b)));
    return candidates.first;
  }

  void _applyBpmGridEstimate({
    required _BpmGridEstimate estimate,
    required String sourceName,
    String? detectedKey,
    double? keyConfidence,
    String? engine,
  }) {
    if (!mounted) return;

    final detectedBars = estimate.barCount.clamp(1, 999).toInt();
    final cleanKey = detectedKey?.trim();
    final cleanEngine = engine?.trim();
    final safeKeyConfidence = _safeRatio(keyConfidence);

    setState(() {
      _targetBarCountOverride = detectedBars;
      _detectedBpm = estimate.bpm;
      _detectedBarCount = detectedBars;
      if (cleanKey != null && cleanKey.isNotEmpty) {
        _detectedKey = cleanKey;
        _detectedKeyConfidence = safeKeyConfidence;
      }
      if (cleanEngine != null && cleanEngine.isNotEmpty) {
        _detectedAnalyzerEngine = cleanEngine;
      }
      _tempoAnalysisMode = _TempoAnalysisMode.original;
      _bpmAnalysisNote =
          '$sourceName detected ${estimate.bpm.toStringAsFixed(1)} BPM • '
          '$detectedBars bars • ${(estimate.confidence * 100).round()}% grid confidence'
          '${cleanKey == null || cleanKey.isEmpty ? '' : ' • key $cleanKey'}';
    });
  }

  void _applyAnalyzerTimingSync({
    required String sourceName,
    int? firstBeatMs,
    double? beatMs,
    double? barMs,
    int? timingConfidence,
  }) {
    final cleanFirstBeat = firstBeatMs == null
        ? null
        : firstBeatMs.clamp(0, math.max(0, _duration.inMilliseconds)).toInt();
    final cleanBeatMs =
        beatMs == null || beatMs < 180 || beatMs > 2400 ? null : beatMs;
    final cleanBarMs =
        barMs == null || barMs < 600 || barMs > 20000 ? null : barMs;
    final cleanConfidence = timingConfidence == null
        ? null
        : timingConfidence.clamp(0, 100).toInt();

    if (cleanFirstBeat == null && cleanBeatMs == null && cleanBarMs == null) {
      return;
    }

    setState(() {
      if (cleanFirstBeat != null) _gridStartOffsetMs = cleanFirstBeat;
      if (cleanBeatMs != null) _analyzerBeatMs = cleanBeatMs;
      if (cleanBarMs != null) _analyzerBarMs = cleanBarMs;
      if (cleanConfidence != null) _timingConfidence = cleanConfidence;

      final syncText = [
        'Timing Sync',
        if (cleanFirstBeat != null)
          'first beat ${_format(Duration(milliseconds: cleanFirstBeat))}',
        if (cleanBeatMs != null)
          '${(60000 / cleanBeatMs).toStringAsFixed(1)} BPM grid',
        if (cleanConfidence != null) '$cleanConfidence% confidence',
      ].join(' • ');

      if (_bpmAnalysisNote == null || _bpmAnalysisNote!.trim().isEmpty) {
        _bpmAnalysisNote = '$sourceName $syncText';
      } else if (!_bpmAnalysisNote!.contains('Timing Sync')) {
        _bpmAnalysisNote = '$_bpmAnalysisNote • $syncText';
      }
    });
  }

  List<ChordTimelineMarker> _snapMarkerListToCurrentGrid(
    List<ChordTimelineMarker> markers,
  ) {
    if (markers.isEmpty || _beatMs <= 0) return markers;

    final snapped = <ChordTimelineMarker>[];
    final usedTimes = <int>{};

    for (final marker in markers) {
      final gridPosition = (marker.timeMs - _gridStartOffsetMs) / _beatMs;
      var snappedTime = math
          .max(
            0,
            _gridStartOffsetMs + (gridPosition.round() * _beatMs).round(),
          )
          .toInt();

      while (usedTimes.contains(snappedTime)) {
        snappedTime += math.max(1, (_beatMs / 2).round());
      }
      usedTimes.add(snappedTime);

      snapped.add(marker.copyWith(timeMs: snappedTime));
    }

    return snapped..sort((a, b) => a.timeMs.compareTo(b.timeMs));
  }

  Future<void> _shiftTimelineMarkers(int deltaMs) async {
    if (_markers.isEmpty) return;

    final shifted = _markers.map((marker) {
      final nextMs = math.max(0, marker.timeMs + deltaMs).toInt();
      return marker.copyWith(
        timeMs: nextMs,
        note: marker.note.trim().isEmpty
            ? 'Timing adjusted ${deltaMs > 0 ? '+' : ''}$deltaMs ms'
            : '${marker.note} • Timing ${deltaMs > 0 ? '+' : ''}$deltaMs ms',
      );
    }).toList()
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    setState(() {
      _markers = shifted;
    });

    await _persistMarkers(_markers);
  }

  Future<void> _snapMarkersToBeatGrid() async {
    if (_markers.isEmpty || _beatMs <= 0) return;

    final snapped = <ChordTimelineMarker>[];
    final usedTimes = <int>{};

    for (final marker in _markers) {
      final gridPosition = (marker.timeMs - _gridStartOffsetMs) / _beatMs;
      final snappedTime = math
          .max(
            0,
            _gridStartOffsetMs + (gridPosition.round() * _beatMs).round(),
          )
          .toInt();

      // Avoid collapsing two different chord blocks into the exact same beat.
      var safeTime = snappedTime;
      while (usedTimes.contains(safeTime)) {
        safeTime += math.max(1, (_beatMs / 2).round());
      }
      usedTimes.add(safeTime);

      snapped.add(
        marker.copyWith(
          timeMs: safeTime,
          note: marker.note.trim().isEmpty
              ? 'Snapped to beat grid'
              : '${marker.note} • Snapped to beat grid',
        ),
      );
    }

    snapped.sort((a, b) => a.timeMs.compareTo(b.timeMs));

    setState(() {
      _markers = snapped;
    });

    await _persistMarkers(_markers);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Chord blocks snapped to beat grid.')),
    );
  }

  Future<void> _setCurrentPositionAsFirstBeat() async {
    final currentMs = _position.inMilliseconds.clamp(0, 120000).toInt();

    setState(() {
      _gridStartOffsetMs = currentMs;
      _timingConfidence = 100;
      _bpmAnalysisNote = [
        _bpmAnalysisNote ?? 'Manual Timing Sync',
        'First beat set at ${_format(Duration(milliseconds: currentMs))}',
      ].join(' • ');
    });

    await _persistMarkers(_markers, updateSongMetadata: false);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
            'First beat set at ${_format(Duration(milliseconds: currentMs))}.'),
      ),
    );
  }

  Future<void> _showTimingSyncSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) {
        final bpmText =
            _beatMs <= 0 ? '—' : (60000 / _beatMs).toStringAsFixed(1);
        final confidence =
            _timingConfidence == null ? 'Draft' : '${_timingConfidence}%';

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Timing Sync',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
                const SizedBox(height: 6),
                Text(
                  'First beat ${_format(Duration(milliseconds: _gridStartOffsetMs))} • $bpmText BPM grid • $confidence',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () async {
                        Navigator.pop(context);
                        await _analyzeBpmGridFromAudio(showSnackbar: true);
                      },
                      icon: const Icon(Icons.auto_awesome_motion),
                      label: const Text('Auto Detect'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () async {
                        Navigator.pop(context);
                        await _setCurrentPositionAsFirstBeat();
                      },
                      icon: const Icon(Icons.flag_circle_outlined),
                      label: const Text('Tap First Beat'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () async {
                        Navigator.pop(context);
                        await _snapMarkersToBeatGrid();
                      },
                      icon: const Icon(Icons.grid_4x4),
                      label: const Text('Snap to Beat'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        Navigator.pop(context);
                        await _shiftTimelineMarkers(-120);
                      },
                      icon: const Icon(Icons.keyboard_double_arrow_left),
                      label: const Text('Earlier 120ms'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        Navigator.pop(context);
                        await _shiftTimelineMarkers(120);
                      },
                      icon: const Icon(Icons.keyboard_double_arrow_right),
                      label: const Text('Later 120ms'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Use this when chords are correct but change early/late. Auto Detect gets the grid, Tap First Beat calibrates the song start, Snap to Beat locks chord blocks to the beat like Chordify-style playback.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  _BpmGridEstimate? _estimateBpmGrid({
    required List<ChordTimelineMarker> markers,
    required int durationMs,
    required int beatsPerBar,
  }) {
    if (durationMs <= 0 || beatsPerBar <= 0) return null;

    final usableTimes = markers
        .map((marker) => marker.timeMs)
        .where((timeMs) => timeMs > 2500 && timeMs < durationMs - 1500)
        .toSet()
        .toList()
      ..sort();

    if (usableTimes.length < 4) {
      final savedBpm = _song.bpm <= 0 ? 72.0 : _song.bpm.toDouble();
      final bars = math
          .max(
            1,
            (durationMs / (60000 / savedBpm * beatsPerBar)).round(),
          )
          .toInt();

      return _BpmGridEstimate(
        bpm: savedBpm,
        barCount: bars,
        confidence: 0.45,
        score: 999,
      );
    }

    _BpmGridEstimate? best;

    for (var bpmTimesTwo = 110; bpmTimesTwo <= 360; bpmTimesTwo++) {
      final bpm = bpmTimesTwo / 2.0;
      final beatMs = 60000 / bpm;
      final barMs = beatMs * beatsPerBar;

      var gridScore = 0.0;
      var intervalScore = 0.0;
      var countedIntervals = 0;

      for (final timeMs in usableTimes) {
        final beatPosition = timeMs / beatMs;
        final beatDistance = (beatPosition - beatPosition.round()).abs();

        final barPosition = timeMs / barMs;
        final barDistance = (barPosition - barPosition.round()).abs();

        gridScore += math.min(beatDistance, barDistance * beatsPerBar * 0.72);
      }

      gridScore = gridScore / usableTimes.length;

      for (var index = 1; index < usableTimes.length; index++) {
        final delta = usableTimes[index] - usableTimes[index - 1];

        if (delta < 900 || delta > 18000) continue;

        final beats = delta / beatMs;
        final beatDistance = (beats - beats.round()).abs();

        final bars = delta / barMs;
        final barDistance = (bars - bars.round()).abs();

        intervalScore +=
            math.min(beatDistance, barDistance * beatsPerBar * 0.65);
        countedIntervals++;
      }

      if (countedIntervals > 0) {
        intervalScore = intervalScore / countedIntervals;
      } else {
        intervalScore = 0.35;
      }

      final barCount = math.max(1, (durationMs / barMs).round()).toInt();
      final durationBpm = barCount * beatsPerBar * 60000 / durationMs;
      final durationPenalty = (durationBpm - bpm).abs() / 180.0;

      final worshipRangePenalty = bpm < 68 || bpm > 156 ? 0.16 : 0.0;

      final savedBpm = _song.bpm <= 0 ? bpm : _song.bpm.toDouble();
      final savedDouble = savedBpm * 2;
      final savedHalf = savedBpm / 2;
      final familyBonus = [savedBpm, savedDouble, savedHalf].any(
        (candidate) => (candidate - bpm).abs() <= 5,
      )
          ? -0.035
          : 0.0;

      final totalScore = gridScore * 0.56 +
          intervalScore * 0.34 +
          durationPenalty * 0.10 +
          worshipRangePenalty +
          familyBonus;

      if (best == null || totalScore < best.score) {
        final confidence =
            (1.0 - (totalScore * 1.65)).clamp(0.50, 0.99).toDouble();
        best = _BpmGridEstimate(
          bpm: bpm,
          barCount: barCount,
          confidence: confidence,
          score: totalScore,
        );
      }
    }

    return best;
  }

  Future<void> _toggleMelodySuppressor(bool value) async {
    setState(() {
      _melodySuppressor = value;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          value
              ? 'Melody Suppressor UI is ON. Real vocal/melody removal will be connected in a later DSP update.'
              : 'Melody Suppressor OFF.',
        ),
      ),
    );
  }

  Future<void> _analyzeMp3AndSave({
    bool showSnackbar = true,
  }) async {
    setState(() {
      _loading = true;
      _loadingText = 'Uploading audio to cloud analyzer...';
      _analysisError = null;
      _lastAnalyzerMode = _AnalyzerRunMode.server;
    });

    try {
      final service = AudioChordAnalysisService(
        baseUrl: _audioAnalyzerBaseUrl,
      );

      final result = await service.analyzeSong(_song);

      _autoApplyBpmGridFromAnalyzerResult(
        markers: result.markers,
        durationMs: result.durationMs,
        sourceName: 'Server',
        detectedBpm: result.detectedBpm,
        timelineBpm: result.timelineBpm,
        estimatedBars: result.estimatedBars,
        detectedKey: result.detectedKey,
        gridConfidence: _percentToRatio(result.beatConfidence),
        keyConfidence: _percentToRatio(result.keyConfidence),
        engine: result.engine ?? result.mode,
        detectedBeatsPerBar: result.beatsPerBar,
      );

      _applyAnalyzerTimingSync(
        sourceName: 'Server',
        firstBeatMs: result.firstBeatMs,
        beatMs: result.beatMs,
        barMs: result.barMs,
        timingConfidence: result.timingConfidence,
      );

      final alignedMarkers = ChordAnalysisAlignmentService.alignSingleAnalyzer(
        markers: result.markers,
        songKey: _analysisKeyGuide,
        bpm: _effectiveBpm.round(),
        beatsPerBar: _beatsPerBar,
        sourceName: 'Server',
        worshipCleanMode: _worshipCleanMode,
      )..sort((a, b) => a.timeMs.compareTo(b.timeMs));

      final markers = await _applyLearningToAnalyzerMarkers(
        markers: _snapMarkerListToCurrentGrid(alignedMarkers),
        sourceName: 'Server',
      );

      if (markers.isEmpty) {
        if (!mounted) return;

        setState(() {
          _analysisError =
              'Server analyzer finished, but no chord blocks were detected.';
          _loading = false;
        });

        if (showSnackbar && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No chords detected from server analyzer.'),
            ),
          );
        }

        return;
      }

      await _persistMarkers(markers);

      if (!mounted) return;

      setState(() {
        _markers = markers;
        _duration = result.durationMs > 0
            ? Duration(milliseconds: result.durationMs)
            : _duration;
        _position = Duration.zero;
        _loopA = null;
        _loopB = null;
        _abLoopEnabled = false;
        _loading = false;
      });

      await _player.seek(Duration.zero);

      if (showSnackbar && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Server detected ${markers.length} chord block(s).',
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;

      final audioPath = _song.audioPath;
      var audioSizeText = 'unknown size';

      if (audioPath != null && audioPath.trim().isNotEmpty) {
        try {
          final bytes = await File(audioPath).length();
          audioSizeText = '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
        } catch (_) {
          audioSizeText = 'unknown size';
        }
      }

      if (!mounted) return;

      setState(() {
        _analysisError = 'Cloud analyzer did not finish.\n\n'
            'Server health can be ready, but the full /analyze upload/process '
            'can still timeout when the MP3 is large or the connection is slow.\n\n'
            'Current server:\n$_audioAnalyzerBaseUrl\n\n'
            'Audio file: $audioSizeText\n\n'
            'Best options:\n'
            '1. Use Wi-Fi and tap Server again.\n'
            '2. Use the local PC analyzer URL for faster testing.\n'
            '3. Optimize the Python Render analyzer for shorter processing.\n\n'
            'Error:\n$error';
        _loading = false;
      });

      if (showSnackbar && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Cloud analyzer timed out. Use Wi-Fi/local server, then tap Server again.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _analyzeOfflineAndSave({
    bool showSnackbar = true,
  }) async {
    if (!Platform.isAndroid) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Offline analyzer is available on Android only.'),
        ),
      );
      return;
    }

    setState(() {
      _loading = true;
      _loadingText = 'Analyzing offline on this phone...';
      _analysisError = null;
      _lastAnalyzerMode = _AnalyzerRunMode.offline;
    });

    try {
      final service = OfflineChordAnalyzerService();
      final result = await service.analyzeSong(_song);

      _autoApplyBpmGridFromAnalyzerResult(
        markers: result.markers,
        durationMs: result.durationMs,
        sourceName: 'Offline',
        detectedBpm: result.detectedBpm,
        timelineBpm: result.timelineBpm,
        estimatedBars: result.estimatedBars,
        detectedKey: result.detectedKey,
        gridConfidence: _safeRatio(result.bpmConfidence),
        keyConfidence: _safeRatio(result.keyConfidence),
        engine: result.mode,
        detectedBeatsPerBar: null,
      );

      final alignedMarkers = ChordAnalysisAlignmentService.alignSingleAnalyzer(
        markers: result.markers,
        songKey: _analysisKeyGuide,
        bpm: _effectiveBpm.round(),
        beatsPerBar: _beatsPerBar,
        sourceName: 'Offline',
        worshipCleanMode: _worshipCleanMode,
      )..sort((a, b) => a.timeMs.compareTo(b.timeMs));

      final markers = await _applyLearningToAnalyzerMarkers(
        markers: _snapMarkerListToCurrentGrid(alignedMarkers),
        sourceName: 'Offline',
      );

      if (markers.isEmpty) {
        if (!mounted) return;

        setState(() {
          _analysisError =
              'Offline analyzer finished, but no chord blocks were detected.';
          _loading = false;
        });

        if (showSnackbar && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Offline analyzer found no chords.'),
            ),
          );
        }

        return;
      }

      await _persistMarkers(markers);

      if (!mounted) return;

      setState(() {
        _markers = markers;
        _duration = result.durationMs > 0
            ? Duration(milliseconds: result.durationMs)
            : _duration;
        _position = Duration.zero;
        _loopA = null;
        _loopB = null;
        _abLoopEnabled = false;
        _loading = false;
      });

      await _player.seek(Duration.zero);

      if (showSnackbar && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Offline draft created with ${markers.length} chord block(s).',
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _analysisError = 'Offline analyzer failed.\n\n$error\n\n'
            'You can still use manual markers or verified chords.';
        _loading = false;
      });

      if (showSnackbar && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Offline analyzer failed.'),
          ),
        );
      }
    }
  }

  Future<_AnalyzerDraftResult> _runServerAnalyzerDraft() async {
    final service = AudioChordAnalysisService(
      baseUrl: _audioAnalyzerBaseUrl,
    );

    final result = await service.analyzeSong(_song);
    final markers = [...result.markers]
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    return _AnalyzerDraftResult(
      source: 'Server',
      durationMs: result.durationMs,
      markers: markers,
      detectedBpm: result.detectedBpm,
      timelineBpm: result.timelineBpm,
      estimatedBars: result.estimatedBars,
      detectedKey: result.detectedKey,
      gridConfidence: _percentToRatio(result.beatConfidence),
      keyConfidence: _percentToRatio(result.keyConfidence),
      engine: result.engine ?? result.mode,
    );
  }

  Future<_AnalyzerDraftResult> _runOfflineAnalyzerDraft() async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('Offline analyzer is available on Android only.');
    }

    final service = OfflineChordAnalyzerService();
    final result = await service.analyzeSong(_song);
    final markers = [...result.markers]
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    return _AnalyzerDraftResult(
      source: 'Offline',
      durationMs: result.durationMs,
      markers: markers,
      detectedBpm: result.detectedBpm,
      timelineBpm: result.timelineBpm,
      estimatedBars: result.estimatedBars,
      detectedKey: result.detectedKey,
      gridConfidence: _safeRatio(result.bpmConfidence),
      keyConfidence: _safeRatio(result.keyConfidence),
      engine: result.mode,
    );
  }

  Future<void> _analyzeBestAccuracyAndSave({
    bool showSnackbar = true,
  }) async {
    setState(() {
      _loading = true;
      _loadingText = 'Running Best Accuracy analysis...';
      _analysisError = null;
      _lastAnalyzerMode = _AnalyzerRunMode.best;
    });

    _AnalyzerDraftResult? serverResult;
    _AnalyzerDraftResult? offlineResult;
    Object? serverError;
    Object? offlineError;

    try {
      if (mounted) {
        setState(() {
          _loadingText = 'Running server analyzer...';
        });
      }

      serverResult = await _runServerAnalyzerDraft();
    } catch (error) {
      serverError = error;
    }

    if (Platform.isAndroid) {
      try {
        if (mounted) {
          setState(() {
            _loadingText = 'Running offline analyzer on this phone...';
          });
        }

        offlineResult = await _runOfflineAnalyzerDraft();
      } catch (error) {
        offlineError = error;
      }
    }

    if (!mounted) return;

    if (serverResult == null && offlineResult == null) {
      setState(() {
        _analysisError = [
          'Best Accuracy analysis failed.',
          if (serverError != null) 'Server: $serverError',
          if (offlineError != null) 'Offline: $offlineError',
          if (!Platform.isAndroid) 'Offline analyzer runs on Android only.',
        ].join('\n\n');
        _loading = false;
      });

      if (showSnackbar && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Best Accuracy analysis failed.'),
          ),
        );
      }

      return;
    }

    if (mounted) {
      setState(() {
        _loadingText = 'Detecting BPM/grid from analyzer timing...';
      });
    }

    _autoApplyBpmGridFromDrafts(
      serverResult: serverResult,
      offlineResult: offlineResult,
    );

    if (mounted) {
      setState(() {
        _loadingText = 'Comparing and merging analyzer results...';
      });
    }

    final mergedMarkers = ChordAnalysisAlignmentService.mergeBestAccuracy(
      serverMarkers: serverResult?.markers ?? <ChordTimelineMarker>[],
      offlineMarkers: offlineResult?.markers ?? <ChordTimelineMarker>[],
      songKey: _analysisKeyGuide,
      bpm: _effectiveBpm.round(),
      beatsPerBar: _beatsPerBar,
      worshipCleanMode: _worshipCleanMode,
      highConfidence: 90,
    );

    final learnedMergedMarkers = await _applyLearningToAnalyzerMarkers(
      markers: mergedMarkers,
      sourceName: 'Best Accuracy',
    );

    final durationMs = math.max(
      serverResult?.durationMs ?? 0,
      offlineResult?.durationMs ?? 0,
    );

    final sourceText = serverResult != null && offlineResult != null
        ? 'Server + Offline Consensus'
        : serverResult != null
            ? 'Server only'
            : 'Offline only';

    await _saveAnalyzerOutput(
      markers: learnedMergedMarkers,
      durationMs: durationMs,
      snackbarText:
          '$sourceText created ${learnedMergedMarkers.length} merged chord block(s).',
      emptyMessage: '$sourceText finished, but no chord blocks were detected.',
      showSnackbar: showSnackbar,
    );
  }

  Future<void> _saveAnalyzerOutput({
    required List<ChordTimelineMarker> markers,
    required int durationMs,
    required String snackbarText,
    required String emptyMessage,
    required bool showSnackbar,
  }) async {
    final sortedMarkers = markers
        .where((marker) => marker.chord.trim().isNotEmpty)
        .toList()
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    if (sortedMarkers.isEmpty) {
      if (!mounted) return;

      setState(() {
        _analysisError = emptyMessage;
        _loading = false;
      });

      if (showSnackbar && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(emptyMessage)),
        );
      }

      return;
    }

    await _persistMarkers(sortedMarkers);

    if (!mounted) return;

    setState(() {
      _markers = sortedMarkers;
      _verificationStatus = 'Draft timeline • review before verifying';
      _duration =
          durationMs > 0 ? Duration(milliseconds: durationMs) : _duration;
      _position = Duration.zero;
      _loopA = null;
      _loopB = null;
      _abLoopEnabled = false;
      _loading = false;
    });

    await _player.seek(Duration.zero);

    if (showSnackbar && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(snackbarText)),
      );
    }
  }

  List<ChordTimelineMarker> _mergeAnalyzerDrafts({
    required List<ChordTimelineMarker> serverMarkers,
    required List<ChordTimelineMarker> offlineMarkers,
  }) {
    final server = [...serverMarkers]
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));
    final offline = [...offlineMarkers]
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    if (server.isEmpty) {
      return _tagSingleAnalyzerMarkers(
        markers: offline,
        source: 'Offline',
        fallbackConfidence: 78,
      );
    }

    if (offline.isEmpty) {
      return _tagSingleAnalyzerMarkers(
        markers: server,
        source: 'Server',
        fallbackConfidence: 82,
      );
    }

    final usedOfflineIndexes = <int>{};
    final output = <ChordTimelineMarker>[];
    final toleranceMs = _mergeToleranceMs;

    for (final serverMarker in server) {
      var bestOfflineIndex = -1;
      var bestDistance = toleranceMs + 1;

      for (var index = 0; index < offline.length; index++) {
        if (usedOfflineIndexes.contains(index)) continue;

        final distance = (offline[index].timeMs - serverMarker.timeMs).abs();

        if (distance <= toleranceMs && distance < bestDistance) {
          bestDistance = distance;
          bestOfflineIndex = index;
        }
      }

      if (bestOfflineIndex >= 0) {
        usedOfflineIndexes.add(bestOfflineIndex);
        output.add(
          _mergeMarkerPair(
            serverMarker: serverMarker,
            offlineMarker: offline[bestOfflineIndex],
          ),
        );
      } else {
        output.add(
          _mergeSingleMarker(
            marker: serverMarker,
            source: 'Server',
            fallbackConfidence: 82,
          ),
        );
      }
    }

    for (var index = 0; index < offline.length; index++) {
      if (usedOfflineIndexes.contains(index)) continue;

      output.add(
        _mergeSingleMarker(
          marker: offline[index],
          source: 'Offline',
          fallbackConfidence: 78,
        ),
      );
    }

    output.sort((a, b) => a.timeMs.compareTo(b.timeMs));

    final cleaned = <ChordTimelineMarker>[];

    for (final marker in output) {
      if (cleaned.isNotEmpty &&
          _sameChordForConsensus(cleaned.last.chord, marker.chord) &&
          (marker.timeMs - cleaned.last.timeMs).abs() <=
              math.max(450, (_beatMs * 0.50).round())) {
        continue;
      }

      cleaned.add(marker);
    }

    return cleaned;
  }

  int get _mergeToleranceMs {
    final beat = _beatMs.isFinite ? _beatMs.round() : 750;
    return math.max(800, math.min(2600, (beat * 1.25).round())).toInt();
  }

  List<ChordTimelineMarker> _tagSingleAnalyzerMarkers({
    required List<ChordTimelineMarker> markers,
    required String source,
    required int fallbackConfidence,
  }) {
    return markers.map((marker) {
      return _mergeSingleMarker(
        marker: marker,
        source: source,
        fallbackConfidence: fallbackConfidence,
      );
    }).toList();
  }

  ChordTimelineMarker _mergeSingleMarker({
    required ChordTimelineMarker marker,
    required String source,
    required int fallbackConfidence,
  }) {
    final confidence = _confidenceFromNote(
      marker.note,
      fallback: fallbackConfidence,
    );

    final label = confidence >= 90
        ? '$source High Confidence • $confidence%'
        : '$source Draft • $confidence% • Needs Review';

    final remainingNote = _stripAnalyzerMetadata(marker.note);

    return _copyMarkerWith(
      marker,
      id: '${_shortSource(source)}_${_song.uid}_${marker.timeMs}',
      note: remainingNote.isEmpty ? label : '$label • $remainingNote',
    );
  }

  ChordTimelineMarker _mergeMarkerPair({
    required ChordTimelineMarker serverMarker,
    required ChordTimelineMarker offlineMarker,
  }) {
    final serverConfidence = _confidenceFromNote(
      serverMarker.note,
      fallback: 82,
    );
    final offlineConfidence = _confidenceFromNote(
      offlineMarker.note,
      fallback: 78,
    );

    final sameChord = _sameChordForConsensus(
      serverMarker.chord,
      offlineMarker.chord,
    );

    if (sameChord) {
      final confidence = math.min(
        99,
        math.max(serverConfidence, offlineConfidence) + 5,
      );
      final timeMs = ((serverMarker.timeMs + offlineMarker.timeMs) / 2).round();

      return ChordTimelineMarker(
        id: 'consensus_${_song.uid}_$timeMs',
        timeMs: timeMs,
        chord: serverMarker.chord.trim().isEmpty
            ? offlineMarker.chord
            : serverMarker.chord,
        note: 'Consensus • $confidence% • Server + Offline agree',
      );
    }

    final chooseServer = _shouldChooseServerChord(
      serverConfidence: serverConfidence,
      offlineConfidence: offlineConfidence,
    );

    final selected = chooseServer ? serverMarker : offlineMarker;
    final other = chooseServer ? offlineMarker : serverMarker;
    final selectedSource = chooseServer ? 'Server' : 'Offline';
    final otherSource = chooseServer ? 'Offline' : 'Server';
    final selectedConfidence =
        chooseServer ? serverConfidence : offlineConfidence;
    final otherConfidence = chooseServer ? offlineConfidence : serverConfidence;
    final timeMs = ((serverMarker.timeMs + offlineMarker.timeMs) / 2).round();

    final needsReview = serverConfidence < 90 ||
        offlineConfidence < 90 ||
        (serverConfidence - offlineConfidence).abs() <= 5;

    final label = needsReview
        ? 'Needs Review • $selectedSource $selectedConfidence% selected'
        : 'High Confidence • $selectedSource $selectedConfidence% selected';

    return ChordTimelineMarker(
      id: 'merged_${_song.uid}_$timeMs',
      timeMs: timeMs,
      chord: selected.chord,
      note: '$label • $otherSource suggested ${other.chord} $otherConfidence%',
    );
  }

  bool _shouldChooseServerChord({
    required int serverConfidence,
    required int offlineConfidence,
  }) {
    if (serverConfidence >= 90 && offlineConfidence < 90) return true;
    if (offlineConfidence >= 90 && serverConfidence < 90) return false;
    if ((serverConfidence - offlineConfidence).abs() >= 6) {
      return serverConfidence > offlineConfidence;
    }

    return true;
  }

  int _confidenceFromNote(
    String note, {
    required int fallback,
  }) {
    final match = RegExp(r'(\d{1,3})\s*%').firstMatch(note);

    if (match == null) return fallback.clamp(1, 99);

    final parsed = int.tryParse(match.group(1) ?? '');

    if (parsed == null) return fallback.clamp(1, 99);

    return parsed.clamp(1, 99);
  }

  String _stripAnalyzerMetadata(String note) {
    final clean = note.trim();

    if (clean.isEmpty) return '';

    final parts = clean
        .split('•')
        .map((part) => part.trim())
        .where((part) => part.isNotEmpty)
        .where((part) {
      final lower = part.toLowerCase();

      if (lower.contains('%')) return false;
      if (lower.contains('draft')) return false;
      if (lower.contains('confidence')) return false;
      if (lower.contains('needs review')) return false;
      if (lower == 'server') return false;
      if (lower == 'offline') return false;
      if (lower.contains('server suggested')) return false;
      if (lower.contains('offline suggested')) return false;
      if (lower.contains('server + offline')) return false;
      if (lower.contains('consensus')) return false;

      return true;
    }).toList();

    return parts.join(' • ');
  }

  bool _sameChordForConsensus(String first, String second) {
    return _normalizeChordForConsensus(first) ==
        _normalizeChordForConsensus(second);
  }

  String _normalizeChordForConsensus(String chord) {
    final clean = chord
        .trim()
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll('♯', '#')
        .replaceAll('♭', 'b')
        .split('/')
        .first;

    final match = RegExp(r'^([A-Ga-g](?:#|b)?)(.*)$').firstMatch(clean);

    if (match == null) return clean.toUpperCase();

    final root = _normalizePitchForConsensus(match.group(1) ?? 'C');
    final suffix = (match.group(2) ?? '').toLowerCase().trim();

    if (suffix.startsWith('m') && !suffix.startsWith('maj')) return '${root}m';
    if (suffix.contains('sus') || suffix.contains('add')) return root;
    if (suffix.contains('7') || suffix.contains('9') || suffix.contains('11')) {
      return suffix.startsWith('m') ? '${root}m' : root;
    }

    return root;
  }

  String _normalizePitchForConsensus(String note) {
    final clean = note.trim().replaceAll('♯', '#').replaceAll('♭', 'b');

    if (clean.isEmpty) return 'C';

    final fixed = clean.substring(0, 1).toUpperCase() +
        (clean.length > 1 ? clean.substring(1) : '');

    switch (fixed) {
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
        return fixed;
    }
  }

  String _shortSource(String source) {
    return source.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');
  }

  ChordTimelineMarker _copyMarkerWith(
    ChordTimelineMarker marker, {
    String? id,
    int? timeMs,
    String? chord,
    String? note,
  }) {
    return ChordTimelineMarker(
      id: id ?? marker.id,
      timeMs: timeMs ?? marker.timeMs,
      chord: chord ?? marker.chord,
      note: note ?? marker.note,
    );
  }

  Future<void> _togglePlay() async {
    if (_error != null) return;

    if (_playing) {
      await _player.pause();
      return;
    }

    if (_player.processingState == ProcessingState.completed) {
      await _player.seek(Duration.zero);
    }

    await _player.play();
  }

  Future<void> _seekBy(Duration offset) async {
    if (_duration.inMilliseconds <= 0) return;

    final nextMs = (_position + offset).inMilliseconds.clamp(
          0,
          _duration.inMilliseconds,
        );

    await _player.seek(
      Duration(milliseconds: nextMs.toInt()),
    );
  }

  Future<void> _seekTo(Duration position) async {
    if (_duration.inMilliseconds <= 0) return;

    final nextMs = position.inMilliseconds.clamp(
      0,
      _duration.inMilliseconds,
    );

    await _player.seek(
      Duration(milliseconds: nextMs.toInt()),
    );
  }

  Future<void> _seekToMarker(ChordTimelineMarker marker) async {
    await _seekTo(
      Duration(milliseconds: marker.timeMs),
    );
  }

  Future<void> _saveMarkers() async {
    await _persistMarkers(_markers);
  }

  ChordTimelineMarker? _currentMarker() {
    if (_markers.isEmpty) return null;

    final currentMs = _position.inMilliseconds;
    ChordTimelineMarker? current;

    for (final marker in _markers) {
      if (marker.timeMs <= currentMs) {
        current = marker;
      } else {
        break;
      }
    }

    return current;
  }

  ChordTimelineMarker? _nextMarker() {
    final currentMs = _position.inMilliseconds;

    for (final marker in _markers) {
      if (marker.timeMs > currentMs) {
        return marker;
      }
    }

    return null;
  }

  ChordTimelineMarker? _markerForCell({
    required int barIndex,
    required int beatIndex,
  }) {
    final startMs =
        (_gridStartOffsetMs + barIndex * _barMs + beatIndex * _beatMs).floor();
    final endMs =
        (_gridStartOffsetMs + barIndex * _barMs + (beatIndex + 1) * _beatMs)
            .floor();

    ChordTimelineMarker? carriedMarker;

    for (final marker in _markers) {
      if (marker.timeMs >= startMs && marker.timeMs < endMs) {
        return marker;
      }

      if (marker.timeMs <= startMs) {
        carriedMarker = marker;
        continue;
      }

      if (marker.timeMs >= endMs) break;
    }

    // Keep the active chord visible even when the analyzer did not create
    // an exact marker for this beat cell. This makes the middle/end of long
    // songs easier to follow without creating fake saved markers.
    return carriedMarker;
  }

  bool _cellHasExactMarker({
    required int barIndex,
    required int beatIndex,
  }) {
    final startMs =
        (_gridStartOffsetMs + barIndex * _barMs + beatIndex * _beatMs).floor();
    final endMs =
        (_gridStartOffsetMs + barIndex * _barMs + (beatIndex + 1) * _beatMs)
            .floor();

    for (final marker in _markers) {
      if (marker.timeMs >= startMs && marker.timeMs < endMs) return true;
      if (marker.timeMs >= endMs) break;
    }

    return false;
  }

  void _autoScrollTimeline(Duration position) {
    if (!_playing) return;
    if (!_timelineScrollController.hasClients) return;
    if (_barMs <= 0) return;

    final now = DateTime.now();

    if (now.difference(_lastAutoScroll).inMilliseconds < 120) {
      return;
    }

    _lastAutoScroll = now;

    final barIndex = (_gridPositionMs(position) / _barMs)
        .floor()
        .clamp(0, math.max(0, _totalBars - 1));

    final scrollPosition = _timelineScrollController.position;
    final viewportHeight = scrollPosition.viewportDimension;

    // Existing old UI row height is around 88-96px.
    // Keep the current bar slightly above center so the next chords are visible.
    const estimatedBarRowHeight = 92.0;
    final targetOffset =
        (barIndex * estimatedBarRowHeight) - (viewportHeight * 0.35);

    final safeOffset = targetOffset.clamp(
      scrollPosition.minScrollExtent,
      scrollPosition.maxScrollExtent,
    );

    if ((safeOffset - _timelineScrollController.offset).abs() < 8) return;

    // Use jumpTo instead of animateTo. Repeated animateTo calls queue/delay
    // and make the marker fall behind from the middle to the end of the song.
    _timelineScrollController.jumpTo(safeOffset.toDouble());
  }

  Future<void> _handleAbLoopButton() async {
    if (_loopA == null) {
      setState(() {
        _loopA = _position;
        _loopB = null;
        _abLoopEnabled = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Point A set at ${_format(_position)}.'),
        ),
      );
      return;
    }

    if (_loopB == null) {
      if (_position <= _loopA!) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Move forward after point A, then tap A-B again.'),
          ),
        );
        return;
      }

      setState(() {
        _loopB = _position;
        _abLoopEnabled = true;
      });

      await _player.seek(_loopA!);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'A-B loop set: ${_format(_loopA!)} to ${_format(_loopB!)}.',
          ),
        ),
      );
      return;
    }

    setState(() {
      _abLoopEnabled = !_abLoopEnabled;
    });

    if (_abLoopEnabled) {
      await _player.seek(_loopA!);
    }
  }

  void _clearAbLoop() {
    setState(() {
      _loopA = null;
      _loopB = null;
      _abLoopEnabled = false;
    });
  }

  Future<void> _editBeatCell({
    required int barIndex,
    required int beatIndex,
  }) async {
    final timeMs =
        (_gridStartOffsetMs + barIndex * _barMs + beatIndex * _beatMs).round();

    final exactMarker = _exactMarkerForCell(
      barIndex: barIndex,
      beatIndex: beatIndex,
    );

    if (exactMarker != null) {
      await _editMarker(exactMarker);
      return;
    }

    final carriedMarker = _markerForCell(
      barIndex: barIndex,
      beatIndex: beatIndex,
    );

    final seedMarker = carriedMarker == null
        ? null
        : _copyMarkerWith(
            carriedMarker,
            id: 'manual_${_song.uid}_$timeMs',
            timeMs: timeMs,
            note: carriedMarker.note.trim().isEmpty ||
                    carriedMarker.note.toLowerCase().contains('continued')
                ? 'Manual override'
                : carriedMarker.note,
          );

    final result = await _showMarkerSheet(
      existing: seedMarker,
      initialTime: Duration(milliseconds: timeMs),
      displayTransposeSteps: _transposeSteps,
    );

    if (result == null) return;

    final markerToAdd = await _learnFromNewVerifiedMarker(result);

    setState(() {
      _markers.add(markerToAdd);
      _markers.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    });

    await _saveMarkers();

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Beat chord saved.'),
      ),
    );
  }

  ChordTimelineMarker? _exactMarkerForCell({
    required int barIndex,
    required int beatIndex,
  }) {
    final startMs = (barIndex * _barMs + beatIndex * _beatMs).floor();
    final endMs = (barIndex * _barMs + (beatIndex + 1) * _beatMs).floor();

    for (final marker in _markers) {
      if (marker.timeMs >= startMs && marker.timeMs < endMs) {
        return marker;
      }

      if (marker.timeMs >= endMs) break;
    }

    return null;
  }

  Future<void> _addMarkerAtCurrentTime() async {
    final result = await _showMarkerSheet(
      initialTime: _position,
      displayTransposeSteps: _transposeSteps,
    );

    if (result == null) return;

    final markerToAdd = await _learnFromNewVerifiedMarker(result);

    setState(() {
      _markers.add(markerToAdd);
      _markers.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    });

    await _saveMarkers();
  }

  Future<void> _editMarker(ChordTimelineMarker marker) async {
    final result = await _showMarkerSheet(
      existing: marker,
      initialTime: Duration(milliseconds: marker.timeMs),
      displayTransposeSteps: _transposeSteps,
    );

    if (result == null) return;

    final markerToSave = await _learnFromMarkerEdit(
      before: marker,
      after: result,
    );

    setState(() {
      final index = _markers.indexWhere((item) => item.id == marker.id);

      if (index >= 0) {
        _markers[index] = markerToSave;
      }

      _markers.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    });

    await _saveMarkers();
  }

  Future<ChordTimelineMarker?> _showMarkerSheet({
    ChordTimelineMarker? existing,
    required Duration initialTime,
    required int displayTransposeSteps,
  }) {
    return Navigator.of(context).push<ChordTimelineMarker>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _MarkerEditorPage(
          existing: existing,
          initialTime: initialTime,
          displayTransposeSteps: displayTransposeSteps,
        ),
      ),
    );
  }

  Future<void> _clearAllMarkers() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Clear all markers?'),
          content: const Text(
            'This will remove all saved chord timeline markers for this song.',
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context, false);
              },
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              onPressed: () {
                Navigator.pop(context, true);
              },
              icon: const Icon(Icons.delete_outline),
              label: const Text('Clear'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;

    setState(() {
      _markers.clear();
      _analysisError = null;
    });

    await _clearPersistedMarkers();
  }

  Future<void> _copyChordsBySection() async {
    final verifiedSheetText = _formatVerifiedChordsBySectionFromContent(
      _song.content,
    );

    if (verifiedSheetText.trim().isNotEmpty) {
      await Clipboard.setData(
        ClipboardData(text: verifiedSheetText),
      );

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Copied verified chord sheet by section.'),
        ),
      );
      return;
    }

    final text = _buildChordsBySectionText();

    if (text.trim().isEmpty) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No verified sections yet. Long press a chord marker, set Intro/Verse/Chorus/Bridge/Outro, then copy again.',
          ),
        ),
      );
      return;
    }

    await Clipboard.setData(
      ClipboardData(text: text),
    );

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Copied verified timeline chords by section.'),
      ),
    );
  }

  Future<void> _showReanalysisSettingsDialog() async {
    var analyzerMode = _lastAnalyzerMode;
    var tempoMode = _tempoAnalysisMode;
    var meter = _meterOverride ?? _beatsPerBar;
    var clean = _worshipCleanMode;
    var autoDetectBpm = _autoDetectBpmBeforeAnalyze;

    final action = await showDialog<String>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Re-analysis Settings'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Analyzer',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                    ),
                    const SizedBox(height: 6),
                    SegmentedButton<_AnalyzerRunMode>(
                      segments: const [
                        ButtonSegment(
                          value: _AnalyzerRunMode.auto,
                          icon: Icon(Icons.smart_toy_outlined),
                          label: Text('Auto'),
                        ),
                        ButtonSegment(
                          value: _AnalyzerRunMode.best,
                          icon: Icon(Icons.auto_awesome),
                          label: Text('Best'),
                        ),
                        ButtonSegment(
                          value: _AnalyzerRunMode.server,
                          icon: Icon(Icons.cloud_sync_outlined),
                          label: Text('Cloud'),
                        ),
                        ButtonSegment(
                          value: _AnalyzerRunMode.offline,
                          icon: Icon(Icons.phone_android),
                          label: Text('Phone'),
                        ),
                      ],
                      selected: {analyzerMode},
                      showSelectedIcon: false,
                      onSelectionChanged: (selected) {
                        setDialogState(() {
                          analyzerMode = selected.first;
                        });
                      },
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Tempo Analysis',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                    ),
                    const SizedBox(height: 6),
                    SegmentedButton<_TempoAnalysisMode>(
                      segments: const [
                        ButtonSegment(
                          value: _TempoAnalysisMode.half,
                          label: Text('1/2'),
                        ),
                        ButtonSegment(
                          value: _TempoAnalysisMode.original,
                          label: Text('Original'),
                        ),
                        ButtonSegment(
                          value: _TempoAnalysisMode.doubleTempo,
                          label: Text('x2'),
                        ),
                      ],
                      selected: {tempoMode},
                      showSelectedIcon: false,
                      onSelectionChanged: (selected) {
                        setDialogState(() {
                          tempoMode = selected.first;
                        });
                      },
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Meter',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                    ),
                    const SizedBox(height: 6),
                    SegmentedButton<int>(
                      segments: const [
                        ButtonSegment(value: 3, label: Text('3')),
                        ButtonSegment(value: 4, label: Text('4')),
                        ButtonSegment(value: 6, label: Text('6')),
                      ],
                      selected: {meter == 3 || meter == 6 ? meter : 4},
                      showSelectedIcon: false,
                      onSelectionChanged: (selected) {
                        setDialogState(() {
                          meter = selected.first;
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    SwitchListTile.adaptive(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: autoDetectBpm,
                      onChanged: (value) {
                        setDialogState(() {
                          autoDetectBpm = value;
                        });
                      },
                      title: const Text('Analyze BPM / grid first'),
                      subtitle: Text(
                        autoDetectBpm
                            ? 'Auto-adjust BPM/bars before chord alignment.'
                            : 'Use saved BPM or manual Timeline Bars.',
                      ),
                    ),
                    const SizedBox(height: 4),
                    SwitchListTile.adaptive(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: clean,
                      onChanged: (value) {
                        setDialogState(() {
                          clean = value;
                        });
                      },
                      title: const Text('Worship Clean Mode'),
                      subtitle: Text(
                        clean
                            ? 'Simplify chords for worship team.'
                            : 'Keep raw detected chords.',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Phase 4H detects BPM/key/meter from the audio and saves the result into the song metadata after analysis.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, 'cancel'),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, 'apply'),
                  child: const Text('Apply Only'),
                ),
                FilledButton.icon(
                  onPressed: () => Navigator.pop(context, 'reanalyze'),
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('Re-analyze'),
                ),
              ],
            );
          },
        );
      },
    );

    if (action == null || action == 'cancel') return;

    setState(() {
      _lastAnalyzerMode = analyzerMode;
      _tempoAnalysisMode = tempoMode;
      _meterOverride = meter;
      _autoDetectBpmBeforeAnalyze = autoDetectBpm;
    });

    if (_worshipCleanMode != clean) {
      await _setWorshipCleanMode(clean);
    }

    if (action == 'apply') {
      await _persistMarkers(_markers);
    }

    if (action == 'reanalyze') {
      if (analyzerMode == _AnalyzerRunMode.auto) {
        await _runSmartAutoAnalyzerAndSave(showSnackbar: true);
      } else if (analyzerMode == _AnalyzerRunMode.best) {
        await _analyzeBestAccuracyAndSave(showSnackbar: true);
      } else if (analyzerMode == _AnalyzerRunMode.offline) {
        await _analyzeOfflineAndSave(showSnackbar: true);
      } else {
        await _analyzeMp3AndSave(showSnackbar: true);
      }
    }
  }

  String _formatVerifiedChordsBySectionFromContent(String content) {
    final lines = content.replaceAll('\r\n', '\n').split('\n');

    final sections = <String, List<List<String>>>{};
    String currentSection = 'SONG';

    for (final originalLine in lines) {
      final line = originalLine.trim();

      if (line.isEmpty) continue;

      final sectionWithContent = RegExp(
        r'^\s*(intro|verse|pre[-\s]?chorus|chorus|final chorus|refrain|instrumental|interlude|bridge|tag|vamp|breakdown|build|solo|outro|ending)(\s+\d+)?\s*:\s*(.*)$',
        caseSensitive: false,
      ).firstMatch(line);

      if (sectionWithContent != null) {
        currentSection = _normalizeSectionLabel(
          '${sectionWithContent.group(1) ?? ''}${sectionWithContent.group(2) ?? ''}',
        );

        final rest = (sectionWithContent.group(3) ?? '').trim();

        if (rest.isNotEmpty) {
          final chords = _extractChordRow(rest);

          if (chords.isNotEmpty) {
            sections.putIfAbsent(currentSection, () => <List<String>>[]);
            sections[currentSection]!.add(chords);
          }
        }

        continue;
      }

      final bracketSection = RegExp(
        r'^\s*[\[\(]\s*(intro|verse|pre[-\s]?chorus|chorus|final chorus|refrain|instrumental|interlude|bridge|tag|vamp|breakdown|build|solo|outro|ending)(\s+\d+)?\s*[\]\)]\s*$',
        caseSensitive: false,
      ).firstMatch(line);

      if (bracketSection != null) {
        currentSection = _normalizeSectionLabel(
          '${bracketSection.group(1) ?? ''}${bracketSection.group(2) ?? ''}',
        );
        sections.putIfAbsent(currentSection, () => <List<String>>[]);
        continue;
      }

      final chords = _extractChordRow(line);

      if (chords.isNotEmpty) {
        sections.putIfAbsent(currentSection, () => <List<String>>[]);
        sections[currentSection]!.add(chords);
      }
    }

    sections.removeWhere((_, rows) => rows.isEmpty);

    if (sections.isEmpty) return '';

    final output = <String>[];

    for (final entry in sections.entries) {
      if (entry.value.isEmpty) continue;

      output.add('${entry.key}:');

      final compressed = _compressRepeatedRows(entry.value);

      for (final row in compressed) {
        output.add(row);
      }

      output.add('');
    }

    return output.join('\n').trim();
  }

  List<String> _extractChordRow(String line) {
    final inlineChordMatches = RegExp(
      r'\{([^}]+)\}',
    ).allMatches(line).map((match) => match.group(1)?.trim() ?? '').where(
      (item) {
        return _isChordToken(item);
      },
    ).toList();

    if (inlineChordMatches.isNotEmpty) {
      return _removeConsecutiveDuplicates(inlineChordMatches);
    }

    final normalized = line
        .replaceAll('|', ' ')
        .replaceAll(',', ' ')
        .replaceAll('–', '-')
        .replaceAll('—', '-')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (normalized.isEmpty) return <String>[];

    final tokens = normalized.split(' ');

    if (tokens.isEmpty) return <String>[];

    final chordTokens = tokens.where(_isChordToken).toList();

    if (chordTokens.isEmpty) return <String>[];

    final ratio = chordTokens.length / tokens.length;

    if (ratio < 0.65) {
      return <String>[];
    }

    return _removeConsecutiveDuplicates(chordTokens);
  }

  List<String> _removeConsecutiveDuplicates(List<String> values) {
    final output = <String>[];

    for (final value in values) {
      final clean = value.trim();

      if (clean.isEmpty) continue;

      if (output.isEmpty || output.last != clean) {
        output.add(clean);
      }
    }

    return output;
  }

  bool _isChordToken(String value) {
    final clean = value.trim();

    if (clean.isEmpty) return false;

    return RegExp(
      r'^[A-G](?:#|b)?(?:m|min|maj|dim|aug|sus|add|M)?(?:\d+)?(?:[#b]?\d+)?(?:sus\d*)?(?:add\d*)?(?:/[A-G](?:#|b)?)?$',
      caseSensitive: false,
    ).hasMatch(clean);
  }

  String _normalizeSectionLabel(String value) {
    final clean = value
        .trim()
        .replaceAll('_', ' ')
        .replaceAll('-', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .toLowerCase();

    final numberMatch = RegExp(r'\s+(\d+)$').firstMatch(clean);
    final number = numberMatch == null ? '' : ' ${numberMatch.group(1)}';

    final base = clean.replaceAll(RegExp(r'\s+\d+$'), '');

    switch (base) {
      case 'intro':
        return 'INTRO$number';
      case 'verse':
        return 'VERSE$number';
      case 'pre chorus':
        return 'PRE-CHORUS$number';
      case 'chorus':
        return 'CHORUS$number';
      case 'final chorus':
        return 'FINAL CHORUS';
      case 'refrain':
        return 'REFRAIN$number';
      case 'instrumental':
        return 'INSTRUMENTAL$number';
      case 'interlude':
        return 'INTERLUDE$number';
      case 'bridge':
        return 'BRIDGE$number';
      case 'tag':
        return 'TAG$number';
      case 'vamp':
        return 'VAMP$number';
      case 'breakdown':
        return 'BREAKDOWN$number';
      case 'build':
        return 'BUILD$number';
      case 'solo':
        return 'SOLO$number';
      case 'outro':
        return 'OUTRO$number';
      case 'ending':
        return 'ENDING$number';
      default:
        return value.trim().toUpperCase();
    }
  }

  String _buildChordsBySectionText({
    int barsPerRow = 4,
  }) {
    if (_markers.isEmpty) return '';

    final sections = _buildCopiedSections(
      barsPerRow: barsPerRow,
    );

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

  List<_CopiedChordSection> _buildCopiedSections({
    required int barsPerRow,
  }) {
    final sortedMarkers = [..._markers]
      ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

    final sections = <_CopiedChordSection>[];

    _CopiedChordSection? currentSection;
    var currentSectionStartBar = 0;

    void startSection({
      required String name,
      required int barIndex,
    }) {
      if (currentSection != null && currentSection!.rows.isNotEmpty) {
        sections.add(currentSection!);
      }

      currentSection = _CopiedChordSection(name);
      currentSectionStartBar = barIndex;
    }

    void addChordToCurrentSection({
      required ChordTimelineMarker marker,
      required int barIndex,
    }) {
      if (currentSection == null) return;

      final relativeBar = math.max(0, barIndex - currentSectionStartBar);
      final rowIndex = relativeBar ~/ barsPerRow;

      while (currentSection!.rows.length <= rowIndex) {
        currentSection!.rows.add(<String>[]);
      }

      final row = currentSection!.rows[rowIndex];
      final chord = marker.chord.trim();

      if (chord.isEmpty) return;

      if (row.isEmpty || row.last != chord) {
        row.add(chord);
      }
    }

    for (final marker in sortedMarkers) {
      final barIndex = _barMs <= 0 ? 0 : (marker.timeMs / _barMs).floor();
      final sectionName = _sectionNameFromMarkerNote(marker.note);

      if (sectionName != null) {
        if (currentSection == null || currentSection!.name != sectionName) {
          startSection(
            name: sectionName,
            barIndex: barIndex,
          );
        }
      }

      if (currentSection == null) {
        continue;
      }

      addChordToCurrentSection(
        marker: marker,
        barIndex: barIndex,
      );
    }

    if (currentSection != null && currentSection!.rows.isNotEmpty) {
      sections.add(currentSection!);
    }

    for (final section in sections) {
      section.rows.removeWhere((row) => row.isEmpty);
    }

    sections.removeWhere((section) => section.rows.isEmpty);

    return sections;
  }

  List<String> _compressRepeatedRows(List<List<String>> rows) {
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

  bool _sameChordRow(List<String> first, List<String> second) {
    if (first.length != second.length) return false;

    for (var index = 0; index < first.length; index++) {
      if (first[index] != second[index]) {
        return false;
      }
    }

    return true;
  }

  String? _sectionNameFromMarkerNote(String note) {
    final clean = note
        .trim()
        .replaceAll('_', ' ')
        .replaceAll('-', ' ')
        .replaceAll(RegExp(r'\s+'), ' ');

    if (clean.isEmpty) return null;

    final lower = clean.toLowerCase();

    if (lower.startsWith('draft ')) return null;
    if (lower.startsWith('offline draft')) return null;
    if (lower.contains('needs verification')) return null;
    if (lower.contains('cleaned from')) return null;
    if (lower.contains('outside key')) return null;
    if (lower.contains('borrowed')) return null;

    final firstPart = clean.split('•').first.trim().toLowerCase();

    final match = RegExp(
      r'^(intro|verse|pre chorus|chorus|final chorus|refrain|instrumental|interlude|bridge|tag|vamp|breakdown|build|solo|outro|ending)(\s+\d+)?$',
    ).firstMatch(firstPart);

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

  String _displayChord(String chord) {
    if (_transposeSteps == 0) return chord;
    return _transposeChord(chord, _transposeSteps);
  }

  String _displayKey(String key) {
    if (_transposeSteps == 0) return key;
    return _transposeChord(key, _transposeSteps);
  }

  @override
  Widget build(BuildContext context) {
    final title = SongContentNormalizer.cleanTitle(_song.title);
    final currentMarker = _currentMarker();
    final nextMarker = _nextMarker();
    final currentChord = _displayChord(currentMarker?.chord ?? '—');
    final nextChord =
        nextMarker == null ? '—' : _displayChord(nextMarker.chord);

    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: _focusMode
          ? null
          : AppBar(
              title: const Text('Chord Timeline'),
              actions: [
                IconButton(
                  tooltip: 'Auto Best Analyzer',
                  onPressed: _loading
                      ? null
                      : () => _runSmartAutoAnalyzerAndSave(showSnackbar: true),
                  icon: const Icon(Icons.auto_awesome),
                ),
                IconButton(
                  tooltip: 'Re-analysis settings',
                  onPressed: _loading ? null : _showReanalysisSettingsDialog,
                  icon: const Icon(Icons.tune),
                ),
                IconButton(
                  tooltip: 'Analyze MP3 audio with server',
                  onPressed: _loading
                      ? null
                      : () => _analyzeMp3AndSave(showSnackbar: true),
                  icon: const Icon(Icons.cloud_sync_outlined),
                ),
                if (Platform.isAndroid)
                  IconButton(
                    tooltip: 'Analyze offline on phone',
                    onPressed: _loading
                        ? null
                        : () => _analyzeOfflineAndSave(showSnackbar: true),
                    icon: const Icon(Icons.phone_android),
                  ),
                IconButton(
                  tooltip: 'Fullscreen',
                  onPressed: () {
                    setState(() {
                      _focusMode = true;
                      _bottomMode = _TimelineBottomMode.fullScreen;
                    });
                  },
                  icon: const Icon(Icons.fullscreen),
                ),
                PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'reanalyze_settings') {
                      _showReanalysisSettingsDialog();
                    }

                    if (value == 'auto_best') {
                      _runSmartAutoAnalyzerAndSave(showSnackbar: true);
                    }

                    if (value == 'detect_bpm') {
                      _analyzeBpmGridFromAudio(showSnackbar: true);
                    }

                    if (value == 'analyze_best') {
                      _analyzeBestAccuracyAndSave(showSnackbar: true);
                    }

                    if (value == 'analyze') {
                      _analyzeMp3AndSave(showSnackbar: true);
                    }

                    if (value == 'analyze_offline') {
                      _analyzeOfflineAndSave(showSnackbar: true);
                    }

                    if (value == 'toggle_clean_mode') {
                      _setWorshipCleanMode(!_worshipCleanMode);
                    }

                    if (value == 'copy_by_section') {
                      _copyChordsBySection();
                    }

                    if (value == 'verify_timeline') {
                      _verifyCurrentTimeline();
                    }

                    if (value == 'clear') {
                      _clearAllMarkers();
                    }

                    if (value == 'clear_loop') {
                      _clearAbLoop();
                    }
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(
                      value: 'reanalyze_settings',
                      child: Row(
                        children: [
                          Icon(Icons.tune),
                          SizedBox(width: 12),
                          Text('Re-analysis Settings'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'detect_bpm',
                      child: Row(
                        children: [
                          Icon(Icons.speed),
                          SizedBox(width: 12),
                          Text('Analyze BPM / Bars'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'auto_best',
                      child: Row(
                        children: [
                          Icon(Icons.smart_toy_outlined),
                          SizedBox(width: 12),
                          Text('Auto Best Analyzer'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'analyze_best',
                      child: Row(
                        children: [
                          Icon(Icons.auto_awesome),
                          SizedBox(width: 12),
                          Text('Analyze Best Accuracy'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'analyze',
                      child: Row(
                        children: [
                          Icon(Icons.cloud_sync_outlined),
                          SizedBox(width: 12),
                          Text('Analyze MP3 audio - Server'),
                        ],
                      ),
                    ),
                    if (Platform.isAndroid)
                      const PopupMenuItem(
                        value: 'analyze_offline',
                        child: Row(
                          children: [
                            Icon(Icons.phone_android),
                            SizedBox(width: 12),
                            Text('Analyze Offline'),
                          ],
                        ),
                      ),
                    PopupMenuItem(
                      value: 'toggle_clean_mode',
                      child: Row(
                        children: [
                          Icon(
                            _worshipCleanMode
                                ? Icons.cleaning_services
                                : Icons.cleaning_services_outlined,
                          ),
                          const SizedBox(width: 12),
                          Text(
                            _worshipCleanMode
                                ? 'Worship Clean Mode: ON'
                                : 'Worship Clean Mode: OFF',
                          ),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'verify_timeline',
                      child: Row(
                        children: [
                          Icon(Icons.verified_outlined),
                          SizedBox(width: 12),
                          Text('Mark timeline as verified'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'copy_by_section',
                      child: Row(
                        children: [
                          Icon(Icons.copy_all_outlined),
                          SizedBox(width: 12),
                          Text('Copy chords by section'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'clear_loop',
                      child: Row(
                        children: [
                          Icon(Icons.repeat),
                          SizedBox(width: 12),
                          Text('Clear A-B loop'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'clear',
                      child: Row(
                        children: [
                          Icon(Icons.delete_outline),
                          SizedBox(width: 12),
                          Text('Clear all markers'),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
      body: _loading
          ? _buildLoading()
          : _error != null
              ? _buildError()
              : SafeArea(
                  child: Column(
                    children: [
                      if (_focusMode) _buildFocusTopBar(title),
                      _buildPlayerHeader(
                        title: title,
                        currentChord: currentChord,
                        nextChord: nextChord,
                      ),
                      _buildTransportControls(),
                      _buildCurrentChordStrip(
                        currentChord: currentChord,
                        nextChord: nextChord,
                        currentMarker: currentMarker,
                      ),
                      Expanded(
                        child: _buildTimelineArea(
                          currentChord: currentChord,
                          nextChord: nextChord,
                          currentMarker: currentMarker,
                        ),
                      ),
                      _buildBottomNavigation(),
                    ],
                  ),
                ),
    );
  }

  Widget _buildLoading() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 18),
                Text(
                  _loadingText,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
                const SizedBox(height: 8),
                Text(
                  _loadingText.contains('offline')
                      ? 'This may take a while. The phone is analyzing the audio without internet.'
                      : _loadingText.contains('server')
                          ? 'The app is sending the MP3/audio to the analyzer server.'
                          : 'Preparing Chord Timeline Player.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFocusTopBar(String title) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 2,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Exit fullscreen',
            onPressed: () {
              setState(() {
                _focusMode = false;
                _bottomMode = _TimelineBottomMode.guitar;
              });
            },
            icon: const Icon(Icons.fullscreen_exit),
          ),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 54,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(height: 12),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: _initialize,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Retry'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlayerHeader({
    required String title,
    required String currentChord,
    required String nextChord,
  }) {
    final maxMs = _duration.inMilliseconds <= 0
        ? 1.0
        : _duration.inMilliseconds.toDouble();

    final value = _position.inMilliseconds.clamp(0, maxMs.toInt()).toDouble();

    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    color: Theme.of(context).colorScheme.primaryContainer,
                  ),
                  child: Icon(
                    Icons.album,
                    size: 19,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            Theme.of(context).textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w900,
                                ),
                      ),
                      Text(
                        [
                          if (_song.artist.trim().isNotEmpty)
                            _song.artist.trim(),
                          'Key: ${_displayKey(_song.originalKey)}',
                          '${_effectiveBpm.round()} BPM',
                          if (_detectedBpm != null)
                            'Detected ${_detectedBpm!.toStringAsFixed(1)}',
                          if (_detectedKey != null &&
                              _detectedKey!.trim().isNotEmpty)
                            'Detected key $_detectedKey',
                          'Meter $_beatsPerBar',
                          '$_totalBars bars${_targetBarCountOverride == null ? '' : ' target'}',
                          '${_markers.length} blocks',
                          _worshipCleanMode ? 'Clean ON' : 'Raw',
                        ].join(' • '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  constraints: const BoxConstraints(minWidth: 76),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    color: Theme.of(context).colorScheme.secondaryContainer,
                  ),
                  child: Column(
                    children: [
                      Text(
                        currentChord,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w900,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSecondaryContainer,
                            ),
                      ),
                      Text(
                        'Next: $nextChord',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSecondaryContainer,
                            ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            SizedBox(
              height: 34,
              child: Row(
                children: [
                  SizedBox(
                    width: 42,
                    child: Text(
                      _format(_position),
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 8,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 14,
                        ),
                      ),
                      child: Slider(
                        min: 0,
                        max: maxMs,
                        value: value,
                        onChanged: (next) {
                          _player.seek(
                            Duration(milliseconds: next.round()),
                          );
                        },
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 42,
                    child: Text(
                      _format(_duration),
                      textAlign: TextAlign.right,
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransportControls() {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: SizedBox(
        height: 42,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 2),
          child: Row(
            children: [
              Expanded(
                child: IconButton(
                  tooltip: 'Back 10 seconds',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  onPressed: () {
                    _seekBy(const Duration(seconds: -10));
                  },
                  iconSize: 27,
                  icon: const Icon(Icons.keyboard_double_arrow_left),
                ),
              ),
              Expanded(
                child: IconButton(
                  tooltip: _playing ? 'Pause' : 'Play',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  onPressed: _togglePlay,
                  iconSize: 32,
                  icon: Icon(
                    _playing ? Icons.pause : Icons.play_arrow,
                  ),
                ),
              ),
              Expanded(
                child: IconButton(
                  tooltip: 'Forward 10 seconds',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  onPressed: () {
                    _seekBy(const Duration(seconds: 10));
                  },
                  iconSize: 27,
                  icon: const Icon(Icons.keyboard_double_arrow_right),
                ),
              ),
              Expanded(
                child: IconButton(
                  tooltip: 'Add chord marker',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  onPressed: _addMarkerAtCurrentTime,
                  iconSize: 30,
                  icon: const Icon(
                    Icons.circle,
                    color: Colors.red,
                  ),
                ),
              ),
              Expanded(
                child: TextButton(
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.zero,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _handleAbLoopButton,
                  onLongPress: _clearAbLoop,
                  child: Text(
                    _abLoopEnabled ? 'A↻B' : 'A-B',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: IconButton(
                  tooltip: _focusMode ? 'Exit fullscreen' : 'Fullscreen',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  onPressed: () {
                    setState(() {
                      _focusMode = !_focusMode;
                      _bottomMode = _focusMode
                          ? _TimelineBottomMode.fullScreen
                          : _TimelineBottomMode.guitar;
                    });
                  },
                  iconSize: 26,
                  icon: Icon(
                    _focusMode ? Icons.keyboard_arrow_down : Icons.expand_less,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCurrentChordStrip({
    required String currentChord,
    required String nextChord,
    required ChordTimelineMarker? currentMarker,
  }) {
    return Container(
      width: double.infinity,
      height: 42,
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 5),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        color: Theme.of(context).colorScheme.primaryContainer,
      ),
      child: Row(
        children: [
          Text(
            currentChord,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w900,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              [
                'Bar ${_currentBar + 1}',
                'Beat ${_currentBeat + 1}',
                'Next $nextChord',
                if ((currentMarker?.note ?? '').trim().isNotEmpty)
                  currentMarker!.note.trim(),
              ].join(' • '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimelineArea({
    required String currentChord,
    required String nextChord,
    required ChordTimelineMarker? currentMarker,
  }) {
    if (_bottomMode == _TimelineBottomMode.fullScreen) {
      return _buildTimelineGrid(extraBottomPadding: 8);
    }

    return Column(
      children: [
        Expanded(
          child: _buildTimelineGrid(extraBottomPadding: 8),
        ),
        _buildBottomPanel(
          currentChord: currentChord,
          nextChord: nextChord,
          currentMarker: currentMarker,
        ),
      ],
    );
  }

  Widget _buildTimelineGrid({
    required double extraBottomPadding,
  }) {
    return Container(
      color: Theme.of(context).colorScheme.surface,
      child: _markers.isEmpty
          ? LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    20,
                    20,
                    20,
                    extraBottomPadding + 20,
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: math.max(0, constraints.maxHeight - 40),
                    ),
                    child: Center(
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.auto_awesome, size: 46),
                              const SizedBox(height: 10),
                              Text(
                                _analysisError == null
                                    ? 'No chord blocks yet.'
                                    : 'Analysis issue',
                                textAlign: TextAlign.center,
                                style: Theme.of(context)
                                    .textTheme
                                    .titleMedium
                                    ?.copyWith(
                                      fontWeight: FontWeight.w900,
                                    ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _analysisError ??
                                    'Tap Server to analyze with your Render cloud analyzer. Tap Offline only if this phone supports the audio codec.',
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                alignment: WrapAlignment.center,
                                children: [
                                  FilledButton.icon(
                                    onPressed: () =>
                                        _runSmartAutoAnalyzerAndSave(
                                      showSnackbar: true,
                                    ),
                                    icon: const Icon(Icons.auto_awesome),
                                    label: const Text('Auto Best'),
                                  ),
                                  FilledButton.tonalIcon(
                                    onPressed: () =>
                                        _analyzeMp3AndSave(showSnackbar: true),
                                    icon: const Icon(Icons.cloud_sync_outlined),
                                    label: const Text('Server'),
                                  ),
                                  if (Platform.isAndroid)
                                    FilledButton.tonalIcon(
                                      onPressed: () => _analyzeOfflineAndSave(
                                        showSnackbar: true,
                                      ),
                                      icon: const Icon(Icons.phone_android),
                                      label: const Text('Offline'),
                                    ),
                                  OutlinedButton.icon(
                                    onPressed: _showReanalysisSettingsDialog,
                                    icon: const Icon(Icons.tune),
                                    label: const Text('Settings'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            )
          : ListView.builder(
              controller: _timelineScrollController,
              padding: EdgeInsets.fromLTRB(6, 4, 6, extraBottomPadding),
              itemCount: _totalBars,
              itemBuilder: (context, barIndex) {
                return _buildBarRow(barIndex);
              },
            ),
    );
  }

  Widget _buildBarRow(int barIndex) {
    final isCurrentBar = barIndex == _currentBar;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${barIndex + 1}',
            style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  color: isCurrentBar
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.outline,
                  fontWeight: isCurrentBar ? FontWeight.w900 : FontWeight.w600,
                ),
          ),
          Row(
            children: List.generate(_beatsPerBar, (beatIndex) {
              final marker = _markerForCell(
                barIndex: barIndex,
                beatIndex: beatIndex,
              );
              final exactMarker = _cellHasExactMarker(
                barIndex: barIndex,
                beatIndex: beatIndex,
              );

              final displayMarker = marker == null
                  ? null
                  : ChordTimelineMarker(
                      id: marker.id,
                      timeMs: marker.timeMs,
                      chord: _displayChord(marker.chord),
                      note: exactMarker ? marker.note : 'continued',
                    );
              final isCurrentBeat =
                  barIndex == _currentBar && beatIndex == _currentBeat;

              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    right: beatIndex == _beatsPerBar - 1 ? 0 : 3,
                  ),
                  child: _TimelineBeatCell(
                    marker: displayMarker,
                    selected: isCurrentBeat,
                    carried: marker != null && !exactMarker,
                    onTap: () {
                      final timeMs = (_gridStartOffsetMs +
                              barIndex * _barMs +
                              beatIndex * _beatMs)
                          .round();

                      _seekTo(Duration(milliseconds: timeMs));
                    },
                    onLongPress: () => _editBeatCell(
                      barIndex: barIndex,
                      beatIndex: beatIndex,
                    ),
                    onDoubleTap: () => _editBeatCell(
                      barIndex: barIndex,
                      beatIndex: beatIndex,
                    ),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomPanel({
    required String currentChord,
    required String nextChord,
    required ChordTimelineMarker? currentMarker,
  }) {
    switch (_bottomMode) {
      case _TimelineBottomMode.fullScreen:
        return const SizedBox.shrink();

      case _TimelineBottomMode.timeline:
        return _buildMarkerSummaryPanel();

      case _TimelineBottomMode.staff:
        return _buildStaffPanel(
          currentChord: currentChord,
          nextChord: nextChord,
        );

      case _TimelineBottomMode.keyboard:
        return _buildKeyboardPanel(currentChord);

      case _TimelineBottomMode.guitar:
        return _buildGuitarPanel(
          currentChord: currentChord,
          currentMarker: currentMarker,
        );

      case _TimelineBottomMode.settings:
        return _buildSettingsPanel();
    }
  }

  Widget _buildMarkerSummaryPanel() {
    return SizedBox(
      height: 150,
      child: Card(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: _markers.isEmpty
            ? const Center(
                child: Text(
                  'No chord markers yet.\nUse Server, Offline, or tap the red button while the song plays.',
                  textAlign: TextAlign.center,
                ),
              )
            : ListView.separated(
                padding: const EdgeInsets.all(8),
                scrollDirection: Axis.horizontal,
                itemCount: _markers.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final marker = _markers[index];

                  return InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _seekToMarker(marker),
                    onLongPress: () => _editMarker(marker),
                    child: Container(
                      width: 112,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            _format(Duration(milliseconds: marker.timeMs)),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _displayChord(marker.chord),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .headlineMedium
                                ?.copyWith(fontWeight: FontWeight.w900),
                          ),
                          if (marker.note.trim().isNotEmpty)
                            Text(
                              marker.note,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }

  Widget _buildStaffPanel({
    required String currentChord,
    required String nextChord,
  }) {
    return SizedBox(
      height: 150,
      child: Card(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(Icons.queue_music, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Staff Notation',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                    ),
                  ),
                  Text(
                    'Next: $nextChord',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ],
              ),
              Expanded(
                child: CustomPaint(
                  painter: _StaffNotationPainter(
                    colorScheme: Theme.of(context).colorScheme,
                    currentChord: currentChord,
                    nextChord: nextChord,
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildKeyboardPanel(String currentChord) {
    return SizedBox(
      height: 145,
      child: Card(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
          child: Column(
            children: [
              Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: Theme.of(context).colorScheme.primaryContainer,
                ),
                alignment: Alignment.center,
                child: Text(
                  currentChord,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w900,
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                      ),
                ),
              ),
              const SizedBox(height: 6),
              Expanded(
                child: CustomPaint(
                  painter: _KeyboardPainter(
                    colorScheme: Theme.of(context).colorScheme,
                    chord: currentChord,
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGuitarPanel({
    required String currentChord,
    required ChordTimelineMarker? currentMarker,
  }) {
    return SizedBox(
      height: 185,
      child: Card(
        margin: const EdgeInsets.fromLTRB(0, 0, 0, 0),
        elevation: 0,
        color: const Color(0xFF101010),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.zero,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: _GuitarChordDiagram(
            chord: currentChord,
            note: currentMarker?.note ?? '',
            capo: 0,
          ),
        ),
      ),
    );
  }

  Widget _buildTimelineBarsRow() {
    final targetLabel = _targetBarCountOverride == null
        ? 'Auto $_totalBars'
        : 'Target $_targetBarCountOverride';

    return Container(
      margin: const EdgeInsets.only(top: 2, bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
      ),
      child: Row(
        children: [
          const Icon(Icons.view_timeline_outlined, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Timeline Bars',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
                Text(
                  '$targetLabel • ${_effectiveBpm.round()} BPM grid',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Less bars',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            onPressed: () => _nudgeTargetBarCount(-1),
            icon: const Icon(Icons.remove_circle_outline),
          ),
          IconButton(
            tooltip: 'Set bars',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            onPressed: _showTargetBarCountDialog,
            icon: const Icon(Icons.edit_note),
          ),
          IconButton(
            tooltip: 'More bars',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            onPressed: () => _nudgeTargetBarCount(1),
            icon: const Icon(Icons.add_circle_outline),
          ),
          TextButton(
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed:
                _targetBarCountOverride == null ? null : _clearTargetBarCount,
            child: const Text('Auto'),
          ),
        ],
      ),
    );
  }

  Widget _buildBpmAnalysisCard() {
    final detectedText = _bpmAnalysisNote == null
        ? 'Auto-detects BPM/grid from analyzer metadata before aligning chords.'
        : [
            _bpmAnalysisNote!,
            if (_detectedAnalyzerEngine != null &&
                _detectedAnalyzerEngine!.trim().isNotEmpty)
              'Engine: $_detectedAnalyzerEngine',
          ].join(' • ');

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: Theme.of(context).colorScheme.secondaryContainer,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.speed,
                size: 20,
                color: Theme.of(context).colorScheme.onSecondaryContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Analyze BPM / Bars',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w900,
                            color: Theme.of(context)
                                .colorScheme
                                .onSecondaryContainer,
                          ),
                    ),
                    Text(
                      detectedText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: Theme.of(context)
                                .colorScheme
                                .onSecondaryContainer,
                          ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              SizedBox(
                height: 30,
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _loading
                      ? null
                      : () => _analyzeBpmGridFromAudio(showSnackbar: true),
                  icon: const Icon(Icons.analytics_outlined, size: 16),
                  label: const Text('Run'),
                ),
              ),
            ],
          ),
          SwitchListTile.adaptive(
            dense: true,
            contentPadding: EdgeInsets.zero,
            value: _autoDetectBpmBeforeAnalyze,
            onChanged: (value) {
              setState(() {
                _autoDetectBpmBeforeAnalyze = value;
              });
            },
            title: const Text(
              'Use detected BPM before chord alignment',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              _autoDetectBpmBeforeAnalyze
                  ? 'ON: Best/Server/Offline analysis can adjust BPM grid first.'
                  : 'OFF: keep saved song BPM or manual bar target.',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimingSyncCard() {
    final bpmText = _beatMs <= 0 ? '—' : (60000 / _beatMs).toStringAsFixed(1);
    final confidenceText =
        _timingConfidence == null ? 'Draft' : '${_timingConfidence}%';

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: Theme.of(context).colorScheme.primaryContainer,
      ),
      child: Row(
        children: [
          Icon(
            Icons.sync_alt,
            size: 20,
            color: Theme.of(context).colorScheme.onPrimaryContainer,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Timing Sync',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                      ),
                ),
                Text(
                  'First beat ${_format(Duration(milliseconds: _gridStartOffsetMs))} • $bpmText BPM • $confidenceText',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                      ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            height: 30,
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                visualDensity: VisualDensity.compact,
              ),
              onPressed: _showTimingSyncSheet,
              icon: const Icon(Icons.tune, size: 16),
              label: const Text('Sync'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLearningMemoryCard() {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: Theme.of(context).colorScheme.tertiaryContainer,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.psychology_alt_outlined,
                size: 20,
                color: Theme.of(context).colorScheme.onTertiaryContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Learning Memory',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w900,
                            color: Theme.of(context)
                                .colorScheme
                                .onTertiaryContainer,
                          ),
                    ),
                    Text(
                      '$_learningSampleCount saved sample(s) • $_learningSuggestionCount applied suggestion(s)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: Theme.of(context)
                                .colorScheme
                                .onTertiaryContainer,
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 32,
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed:
                        _loading ? null : _applyLearningToCurrentTimeline,
                    icon: const Icon(Icons.auto_fix_high, size: 16),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Apply'),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 32,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _learningSampleCount <= 0 || _loading
                        ? null
                        : _clearLearningMemory,
                    icon: const Icon(Icons.delete_outline, size: 16),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Clear'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAutoAnalyzerCard() {
    final verifiedText = _markers.isEmpty
        ? 'No timeline yet'
        : '$_verifiedBlockCount/${_markers.length} verified blocks';

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: Theme.of(context).colorScheme.primaryContainer,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                Icons.smart_toy_outlined,
                size: 20,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Smart Auto Analyzer',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w900,
                            color: Theme.of(context)
                                .colorScheme
                                .onPrimaryContainer,
                          ),
                    ),
                    Text(
                      '$_autoAnalyzerStatus • $verifiedText',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: Theme.of(context)
                                .colorScheme
                                .onPrimaryContainer,
                          ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 32,
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _loading
                        ? null
                        : () =>
                            _runSmartAutoAnalyzerAndSave(showSnackbar: true),
                    icon: const Icon(Icons.auto_awesome, size: 16),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Auto Best'),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SizedBox(
                  height: 32,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _loading || _markers.isEmpty
                        ? null
                        : _verifyCurrentTimeline,
                    icon: const Icon(Icons.verified_outlined, size: 16),
                    label: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Verify'),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(
                _lastServerAvailable ? Icons.cloud_done : Icons.cloud_off,
                size: 15,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  _lastServerAvailable
                      ? 'Server ready'
                      : 'Server not checked/offline',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                      ),
                ),
              ),
              Icon(
                _lastOfflineAvailable
                    ? Icons.phone_android
                    : Icons.phone_disabled,
                size: 15,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  _lastOfflineAvailable
                      ? 'Offline ready'
                      : 'Offline unavailable here',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                      ),
                ),
              ),
            ],
          ),
          if (_verificationStatus.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _verificationStatus,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: Theme.of(context).colorScheme.onPrimaryContainer,
                    ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSettingsPanel() {
    return SizedBox(
      height: 328,
      child: Card(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          children: [
            Row(
              children: [
                const Icon(Icons.settings, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Detailed Play Settings',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                  ),
                ),
                SizedBox(
                  height: 32,
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: _showReanalysisSettingsDialog,
                    icon: const Icon(Icons.tune, size: 16),
                    label: const Text('Details'),
                  ),
                ),
              ],
            ),
            _buildAutoAnalyzerCard(),
            _buildTimelineBarsRow(),
            _buildBpmAnalysisCard(),
            _buildTimingSyncCard(),
            _buildLearningMemoryCard(),
            _buildSliderRow(
              icon: Icons.volume_up,
              label: 'Volume',
              valueLabel: '${(_volume * 100).round()}%',
              value: _volume,
              min: 0,
              max: 1,
              divisions: 10,
              onChanged: _setVolume,
            ),
            _buildSliderRow(
              icon: Icons.speed,
              label: 'Tempo',
              valueLabel: '${(_playbackSpeed * 100).round()}%',
              value: _playbackSpeed,
              min: 0.50,
              max: 1.50,
              divisions: 20,
              onChanged: _setPlaybackSpeed,
            ),
            _buildTransposeRow(),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _melodySuppressor,
              onChanged: _toggleMelodySuppressor,
              title: const Text(
                'Melody Suppressor',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: const Text(
                'Experimental UI. Real melody removal comes later.',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              secondary: const Icon(Icons.graphic_eq),
            ),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: _worshipCleanMode,
              onChanged: (value) {
                _setWorshipCleanMode(value);
              },
              title: const Text(
                'Worship Clean Mode',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                _worshipCleanMode
                    ? 'ON: simplify Dadd9, Asus4, Em7, Bm7'
                    : 'OFF: show raw analyzer chords when available',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              secondary: Icon(
                _worshipCleanMode
                    ? Icons.cleaning_services
                    : Icons.cleaning_services_outlined,
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 36,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  visualDensity: VisualDensity.compact,
                ),
                onPressed: () =>
                    _runSmartAutoAnalyzerAndSave(showSnackbar: true),
                icon: const Icon(Icons.auto_awesome, size: 18),
                label: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('Auto Best Analyzer'),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 34,
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: _clearAbLoop,
                      icon: const Icon(Icons.repeat, size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Clear A-B'),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 34,
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: () => _analyzeMp3AndSave(showSnackbar: true),
                      icon: const Icon(Icons.cloud_sync_outlined, size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Server'),
                      ),
                    ),
                  ),
                ),
                if (Platform.isAndroid) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 34,
                      child: FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () =>
                            _analyzeOfflineAndSave(showSnackbar: true),
                        icon: const Icon(Icons.phone_android, size: 18),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Offline'),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Server: $_audioAnalyzerBaseUrl',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSliderRow({
    required IconData icon,
    required String label,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
  }) {
    return SizedBox(
      height: 42,
      child: Row(
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          SizedBox(
            width: 72,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          Expanded(
            child: Slider(
              min: min,
              max: max,
              divisions: divisions,
              value: value,
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 48,
            child: Text(
              valueLabel,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTransposeRow() {
    return SizedBox(
      height: 42,
      child: Row(
        children: [
          const Icon(Icons.swap_vert_circle_outlined, size: 20),
          const SizedBox(width: 8),
          const SizedBox(
            width: 72,
            child: Text(
              'Transpose',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            onPressed: () => _setTranspose(_transposeSteps - 1),
            icon: const Icon(Icons.remove_circle_outline),
          ),
          Expanded(
            child: Slider(
              min: -12,
              max: 12,
              divisions: 24,
              value: _transposeSteps.toDouble(),
              onChanged: (value) => _setTranspose(value.round()),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            onPressed: () => _setTranspose(_transposeSteps + 1),
            icon: const Icon(Icons.add_circle_outline),
          ),
          SizedBox(
            width: 36,
            child: Text(
              _transposeSteps == 0
                  ? '0'
                  : _transposeSteps > 0
                      ? '+$_transposeSteps'
                      : '$_transposeSteps',
              textAlign: TextAlign.right,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomNavigation() {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 6,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
          child: Row(
            children: [
              _BottomModeButton(
                icon: _focusMode
                    ? Icons.fullscreen_exit
                    : Icons.open_in_full_outlined,
                label: 'Full',
                selected: _bottomMode == _TimelineBottomMode.fullScreen,
                onTap: () {
                  setState(() {
                    _focusMode = !_focusMode;
                    _bottomMode = _focusMode
                        ? _TimelineBottomMode.fullScreen
                        : _TimelineBottomMode.guitar;
                  });
                },
              ),
              _BottomModeButton(
                icon: Icons.view_timeline_outlined,
                label: 'Line',
                selected: _bottomMode == _TimelineBottomMode.timeline,
                onTap: () {
                  setState(() {
                    _focusMode = false;
                    _bottomMode = _TimelineBottomMode.timeline;
                  });
                },
              ),
              _BottomModeButton(
                icon: Icons.queue_music,
                label: 'Staff',
                selected: _bottomMode == _TimelineBottomMode.staff,
                onTap: () {
                  setState(() {
                    _focusMode = false;
                    _bottomMode = _TimelineBottomMode.staff;
                  });
                },
              ),
              _BottomModeButton(
                icon: Icons.piano,
                label: 'Keys',
                selected: _bottomMode == _TimelineBottomMode.keyboard,
                onTap: () {
                  setState(() {
                    _focusMode = false;
                    _bottomMode = _TimelineBottomMode.keyboard;
                  });
                },
              ),
              _BottomModeButton(
                icon: Icons.music_note,
                label: 'Guitar',
                selected: _bottomMode == _TimelineBottomMode.guitar,
                onTap: () {
                  setState(() {
                    _focusMode = false;
                    _bottomMode = _TimelineBottomMode.guitar;
                  });
                },
              ),
              _BottomModeButton(
                icon: Icons.tune,
                label: 'Tools',
                selected: _bottomMode == _TimelineBottomMode.settings,
                onTap: () {
                  setState(() {
                    _focusMode = false;
                    _bottomMode = _TimelineBottomMode.settings;
                  });
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _format(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');

    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:$minutes:$seconds';
    }

    return '$minutes:$seconds';
  }
}

class _CopiedChordSection {
  _CopiedChordSection(this.name);

  final String name;
  final List<List<String>> rows = <List<String>>[];
}

class _AnalyzerDraftResult {
  const _AnalyzerDraftResult({
    required this.source,
    required this.durationMs,
    required this.markers,
    this.detectedBpm,
    this.timelineBpm,
    this.estimatedBars,
    this.detectedKey,
    this.gridConfidence,
    this.keyConfidence,
    this.engine,
  });

  final String source;
  final int durationMs;
  final List<ChordTimelineMarker> markers;
  final double? detectedBpm;
  final double? timelineBpm;
  final int? estimatedBars;
  final String? detectedKey;
  final double? gridConfidence;
  final double? keyConfidence;
  final String? engine;
}

class _AnalyzerGridCandidate {
  const _AnalyzerGridCandidate({
    required this.sourceName,
    required this.estimate,
    required this.detectedKey,
    required this.keyConfidence,
    required this.engine,
  });

  final String sourceName;
  final _BpmGridEstimate estimate;
  final String? detectedKey;
  final double? keyConfidence;
  final String? engine;
}

class _BpmGridEstimate {
  const _BpmGridEstimate({
    required this.bpm,
    required this.barCount,
    required this.confidence,
    required this.score,
  });

  final double bpm;
  final int barCount;
  final double confidence;
  final double score;
}

class _MarkerEditorPage extends StatefulWidget {
  const _MarkerEditorPage({
    required this.existing,
    required this.initialTime,
    required this.displayTransposeSteps,
  });

  final ChordTimelineMarker? existing;
  final Duration initialTime;
  final int displayTransposeSteps;

  @override
  State<_MarkerEditorPage> createState() => _MarkerEditorPageState();
}

class _MarkerEditorPageState extends State<_MarkerEditorPage> {
  static const List<String> _sectionChoices = [
    'Intro',
    'Verse',
    'Verse 1',
    'Verse 2',
    'Pre-Chorus',
    'Chorus',
    'Final Chorus',
    'Refrain',
    'Instrumental',
    'Interlude',
    'Bridge',
    'Tag',
    'Vamp',
    'Breakdown',
    'Build',
    'Solo',
    'Outro',
    'Ending',
  ];

  late final TextEditingController _chordController;
  late final TextEditingController _noteController;
  late Duration _markerTime;

  @override
  void initState() {
    super.initState();

    _chordController = TextEditingController(
      text: widget.existing?.chord ?? '',
    );

    _noteController = TextEditingController(
      text: widget.existing?.note ?? '',
    );

    _markerTime = Duration(
      milliseconds:
          widget.existing?.timeMs ?? widget.initialTime.inMilliseconds,
    );
  }

  @override
  void dispose() {
    _chordController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _changeTimeBy(int milliseconds) {
    setState(() {
      _markerTime = Duration(
        milliseconds: (_markerTime.inMilliseconds + milliseconds)
            .clamp(0, 999999999)
            .toInt(),
      );
    });
  }

  void _setSection(String section) {
    setState(() {
      _noteController.text = section;
    });
  }

  void _clearSection() {
    setState(() {
      _noteController.clear();
    });
  }

  String _cleanSelectedSection(String value) {
    final clean = value
        .trim()
        .replaceAll('_', ' ')
        .replaceAll('-', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .toLowerCase();

    if (clean.startsWith('draft ')) {
      return '';
    }

    if (clean.startsWith('offline draft')) {
      return '';
    }

    switch (clean) {
      case 'intro':
        return 'Intro';
      case 'verse':
        return 'Verse';
      case 'verse 1':
        return 'Verse 1';
      case 'verse 2':
        return 'Verse 2';
      case 'pre chorus':
        return 'Pre-Chorus';
      case 'chorus':
        return 'Chorus';
      case 'final chorus':
        return 'Final Chorus';
      case 'refrain':
        return 'Refrain';
      case 'instrumental':
        return 'Instrumental';
      case 'interlude':
        return 'Interlude';
      case 'bridge':
        return 'Bridge';
      case 'tag':
        return 'Tag';
      case 'vamp':
        return 'Vamp';
      case 'breakdown':
        return 'Breakdown';
      case 'build':
        return 'Build';
      case 'solo':
        return 'Solo';
      case 'outro':
        return 'Outro';
      case 'ending':
        return 'Ending';
      default:
        return '';
    }
  }

  void _saveAsVerified() {
    final clean = _noteController.text.trim();
    final lower = clean.toLowerCase();

    if (lower.contains('verified 99%')) {
      _save();
      return;
    }

    _noteController.text =
        clean.isEmpty ? 'Verified 99%' : '$clean • Verified 99%';
    _save();
  }

  void _save() {
    final chord = _chordController.text.trim();

    if (chord.isEmpty) return;

    Navigator.pop(
      context,
      ChordTimelineMarker(
        id: widget.existing?.id ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        timeMs: _markerTime.inMilliseconds,
        chord: chord,
        note: _noteController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    final selectedSection = _cleanSelectedSection(_noteController.text);

    return Scaffold(
      appBar: AppBar(
        title: Text(editing ? 'Edit chord marker' : 'Add chord marker'),
        actions: [
          IconButton(
            tooltip: 'Save',
            onPressed: _save,
            icon: const Icon(Icons.save),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Time: ${_formatDuration(_markerTime)}',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: () => _changeTimeBy(-1000),
                          icon: const Icon(Icons.remove),
                          label: const Text('1s'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.tonalIcon(
                          onPressed: () => _changeTimeBy(1000),
                          icon: const Icon(Icons.add),
                          label: const Text('1s'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _chordController,
                    autofocus: true,
                    textCapitalization: TextCapitalization.characters,
                    decoration: InputDecoration(
                      labelText: 'Chord',
                      hintText: 'G, D/F#, Em, Asus4',
                      helperText: widget.displayTransposeSteps == 0
                          ? null
                          : 'Timeline is visually transposed by ${widget.displayTransposeSteps}. Save the original chord here.',
                      prefixIcon: const Icon(Icons.music_note),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Verified Section',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final section in _sectionChoices)
                        ChoiceChip(
                          label: Text(section),
                          selected: selectedSection == section,
                          onSelected: (_) => _setSection(section),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _noteController,
                    decoration: const InputDecoration(
                      labelText: 'Section / note',
                      hintText: 'Intro, Verse 1, Chorus, Bridge, Outro',
                      prefixIcon: Icon(Icons.notes),
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) {
                      setState(() {});
                    },
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _clearSection,
                    icon: const Icon(Icons.clear),
                    label: const Text('Clear section / note'),
                  ),
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: _save,
                    icon: const Icon(Icons.save),
                    label: const Text('Save marker'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _saveAsVerified,
                    icon: const Icon(Icons.verified_outlined),
                    label: const Text('Save as Verified 99%'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');

    return '$minutes:$seconds';
  }
}

class _TimelineBeatCell extends StatelessWidget {
  const _TimelineBeatCell({
    required this.marker,
    required this.selected,
    required this.carried,
    required this.onTap,
    required this.onLongPress,
    required this.onDoubleTap,
  });

  final ChordTimelineMarker? marker;
  final bool selected;
  final bool carried;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onDoubleTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasMarker = marker != null;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      onDoubleTap: onDoubleTap,
      child: Container(
        height: 58,
        padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
        decoration: BoxDecoration(
          color: hasMarker
              ? carried
                  ? const Color(0xFF4A3921)
                  : const Color(0xFF73511F)
              : colorScheme.surfaceContainerHighest,
          border: Border.all(
            width: selected ? 3 : 1,
            color: selected ? colorScheme.primary : colorScheme.outlineVariant,
          ),
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: hasMarker
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        marker!.chord,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            Theme.of(context).textTheme.headlineSmall?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w900,
                                ),
                      ),
                    ),
                    if (marker!.note.trim().isNotEmpty)
                      Text(
                        marker!.note,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: carried ? Colors.white70 : Colors.white,
                          fontSize: 11,
                        ),
                      ),
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}

class _BottomModeButton extends StatelessWidget {
  const _BottomModeButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 21,
                color: selected ? colorScheme.primary : colorScheme.onSurface,
              ),
              const SizedBox(height: 2),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.0,
                  fontWeight: FontWeight.w900,
                  color: selected ? colorScheme.primary : colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StaffNotationPainter extends CustomPainter {
  const _StaffNotationPainter({
    required this.colorScheme,
    required this.currentChord,
    required this.nextChord,
  });

  final ColorScheme colorScheme;
  final String currentChord;
  final String nextChord;

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = colorScheme.onSurface.withValues(alpha: 0.58)
      ..strokeWidth = 1.1;

    final notePaint = Paint()
      ..color = colorScheme.primary
      ..style = PaintingStyle.fill;

    final nextPaint = Paint()
      ..color = colorScheme.secondary
      ..style = PaintingStyle.fill;

    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    );

    final top = size.height * 0.22;
    final gap = size.height * 0.105;

    for (var i = 0; i < 5; i++) {
      final y = top + gap * i;
      canvas.drawLine(Offset(8, y), Offset(size.width - 8, y), linePaint);
    }

    textPainter.text = TextSpan(
      text: '𝄞',
      style: TextStyle(
        color: colorScheme.onSurface,
        fontSize: 32,
        fontWeight: FontWeight.w800,
      ),
    );
    textPainter.layout();
    textPainter.paint(canvas, Offset(12, top - gap * 0.65));

    _drawChordNotes(
      canvas: canvas,
      size: size,
      chord: currentChord,
      xStart: size.width * 0.34,
      paint: notePaint,
      label: 'Now',
    );

    _drawChordNotes(
      canvas: canvas,
      size: size,
      chord: nextChord,
      xStart: size.width * 0.68,
      paint: nextPaint,
      label: 'Next',
    );
  }

  void _drawChordNotes({
    required Canvas canvas,
    required Size size,
    required String chord,
    required double xStart,
    required Paint paint,
    required String label,
  }) {
    final tones = _chordTones(chord).toList();
    final top = size.height * 0.22;
    final gap = size.height * 0.105;
    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    );

    textPainter.text = TextSpan(
      text: '$label: $chord',
      style: TextStyle(
        color: colorScheme.onSurface,
        fontSize: 11,
        fontWeight: FontWeight.w900,
      ),
    );
    textPainter.layout(maxWidth: size.width * 0.30);
    textPainter.paint(
      canvas,
      Offset(xStart - textPainter.width / 2, 0),
    );

    for (var i = 0; i < tones.length; i++) {
      final note = tones[i];
      final y = _staffY(note, top, gap);
      final x = xStart + i * 18;
      final rect = Rect.fromCenter(
        center: Offset(x, y),
        width: 17,
        height: 11,
      );
      canvas.drawOval(rect, paint);
    }
  }

  double _staffY(String note, double top, double gap) {
    const order = {
      'C': 5.0,
      'C#': 5.0,
      'D': 4.5,
      'D#': 4.5,
      'E': 4.0,
      'F': 3.5,
      'F#': 3.5,
      'G': 3.0,
      'G#': 3.0,
      'A': 2.5,
      'A#': 2.5,
      'B': 2.0,
    };

    return top + (order[note] ?? 3.0) * gap;
  }

  Set<String> _chordTones(String value) {
    final root = _rootFromChord(value);
    final rootIndex = _noteIndex(root) ?? 0;
    final lower = value.toLowerCase();
    final minor = lower.contains('m') && !lower.contains('maj');

    final intervals = <int>[0, minor ? 3 : 4, 7];

    if (lower.contains('7')) {
      intervals.add(10);
    }

    return intervals.map((interval) => _noteName(rootIndex + interval)).toSet();
  }

  String _rootFromChord(String value) {
    final clean = value
        .trim()
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll('♯', '#')
        .replaceAll('♭', 'b');

    final match = RegExp(r'^([A-Ga-g](?:#|b)?)').firstMatch(clean);

    if (match == null) return 'C';

    final root = match.group(1)!;
    final formatted = root.substring(0, 1).toUpperCase() +
        (root.length > 1 ? root.substring(1) : '');

    return _normalizePitch(formatted);
  }

  String _normalizePitch(String note) {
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

  int? _noteIndex(String note) {
    const notes = {
      'C': 0,
      'C#': 1,
      'D': 2,
      'D#': 3,
      'E': 4,
      'F': 5,
      'F#': 6,
      'G': 7,
      'G#': 8,
      'A': 9,
      'A#': 10,
      'B': 11,
    };

    return notes[_normalizePitch(note)];
  }

  String _noteName(int index) {
    const notes = [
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

    final fixed = ((index % 12) + 12) % 12;
    return notes[fixed];
  }

  @override
  bool shouldRepaint(covariant _StaffNotationPainter oldDelegate) {
    return oldDelegate.colorScheme != colorScheme ||
        oldDelegate.currentChord != currentChord ||
        oldDelegate.nextChord != nextChord;
  }
}

class _KeyboardPainter extends CustomPainter {
  const _KeyboardPainter({
    required this.colorScheme,
    required this.chord,
  });

  final ColorScheme colorScheme;
  final String chord;

  static const List<String> _whiteNotes = [
    'C',
    'D',
    'E',
    'F',
    'G',
    'A',
    'B',
    'C',
  ];

  static const Map<int, String> _blackNotes = {
    0: 'C#',
    1: 'D#',
    3: 'F#',
    4: 'G#',
    5: 'A#',
  };

  @override
  void paint(Canvas canvas, Size size) {
    final tones = _tonesFromChord(chord);
    final root = _rootFromChord(chord);

    final whitePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final whiteBorderPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    final blackPaint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill;

    final blackBorderPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    final rootPaint = Paint()
      ..color = colorScheme.primary
      ..style = PaintingStyle.fill;

    final tonePaint = Paint()
      ..color = colorScheme.secondary
      ..style = PaintingStyle.fill;

    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    );

    const whiteKeyCount = 8;
    final keyWidth = size.width / whiteKeyCount;

    for (var i = 0; i < whiteKeyCount; i++) {
      final rect = Rect.fromLTWH(
        i * keyWidth,
        0,
        keyWidth,
        size.height,
      );

      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(3)),
        whitePaint,
      );

      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(3)),
        whiteBorderPaint,
      );

      final note = _whiteNotes[i];

      if (_samePitch(note, root)) {
        canvas.drawCircle(
          Offset(rect.center.dx, size.height * 0.70),
          math.min(11, keyWidth * 0.19),
          rootPaint,
        );
      } else if (tones.any((tone) => _samePitch(tone, note))) {
        canvas.drawCircle(
          Offset(rect.center.dx, size.height * 0.70),
          math.min(8, keyWidth * 0.15),
          tonePaint,
        );
      }

      textPainter.text = TextSpan(
        text: note,
        style: const TextStyle(
          color: Colors.black,
          fontSize: 10,
          fontWeight: FontWeight.w900,
        ),
      );
      textPainter.layout();
      textPainter.paint(
        canvas,
        Offset(
          rect.center.dx - textPainter.width / 2,
          size.height - 18,
        ),
      );
    }

    for (final entry in _blackNotes.entries) {
      final index = entry.key;
      final note = entry.value;

      final rect = Rect.fromLTWH(
        (index + 0.68) * keyWidth,
        0,
        keyWidth * 0.58,
        size.height * 0.60,
      );

      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(4)),
        blackPaint,
      );

      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(4)),
        blackBorderPaint,
      );

      if (_samePitch(note, root)) {
        canvas.drawCircle(
          Offset(rect.center.dx, rect.height * 0.58),
          math.min(8, keyWidth * 0.15),
          rootPaint,
        );
      } else if (tones.any((tone) => _samePitch(tone, note))) {
        canvas.drawCircle(
          Offset(rect.center.dx, rect.height * 0.58),
          math.min(6, keyWidth * 0.12),
          tonePaint,
        );
      }

      textPainter.text = TextSpan(
        text: note,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 8,
          fontWeight: FontWeight.w900,
        ),
      );
      textPainter.layout();
      textPainter.paint(
        canvas,
        Offset(
          rect.center.dx - textPainter.width / 2,
          rect.height - 16,
        ),
      );
    }
  }

  Set<String> _tonesFromChord(String value) {
    final root = _rootFromChord(value);
    final rootIndex = _noteIndex(root);

    if (rootIndex == null) {
      return {'C', 'E', 'G'};
    }

    final lower = value.toLowerCase();
    final minor = lower.contains('m') && !lower.contains('maj');

    final intervals = <int>[
      0,
      minor ? 3 : 4,
      7,
    ];

    if (lower.contains('7')) {
      intervals.add(10);
    }

    return intervals.map((interval) {
      return _noteName(rootIndex + interval);
    }).toSet();
  }

  String _rootFromChord(String value) {
    final clean = value
        .trim()
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll('♯', '#')
        .replaceAll('♭', 'b');

    final match = RegExp(
      r'^([A-Ga-g](?:#|b)?)',
    ).firstMatch(clean);

    if (match == null) {
      return 'C';
    }

    final root = match.group(1)!;

    return _normalizePitch(
      root.substring(0, 1).toUpperCase() +
          (root.length > 1 ? root.substring(1) : ''),
    );
  }

  bool _samePitch(String a, String b) {
    return _normalizePitch(a) == _normalizePitch(b);
  }

  String _normalizePitch(String note) {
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

  int? _noteIndex(String note) {
    final clean = _normalizePitch(note);

    switch (clean) {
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

  String _noteName(int index) {
    const notes = [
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

    final fixed = ((index % 12) + 12) % 12;

    return notes[fixed];
  }

  @override
  bool shouldRepaint(covariant _KeyboardPainter oldDelegate) {
    return oldDelegate.colorScheme != colorScheme || oldDelegate.chord != chord;
  }
}

class _GuitarChordDiagram extends StatelessWidget {
  const _GuitarChordDiagram({
    required this.chord,
    required this.note,
    required this.capo,
  });

  final String chord;
  final String note;
  final int capo;

  static const Map<String, _GuitarChordShape> _shapes = {
    // C family
    'C': _GuitarChordShape(frets: [-1, 3, 2, 0, 1, 0]),
    'Cm': _GuitarChordShape(frets: [-1, 3, 5, 5, 4, 3], baseFret: 3),
    'C7': _GuitarChordShape(frets: [-1, 3, 2, 3, 1, 0]),
    'Cm7': _GuitarChordShape(frets: [-1, 3, 5, 3, 4, 3], baseFret: 3),
    'Cmaj7': _GuitarChordShape(frets: [-1, 3, 2, 0, 0, 0]),
    'Csus2': _GuitarChordShape(frets: [-1, 3, 0, 0, 1, 3]),
    'Csus4': _GuitarChordShape(frets: [-1, 3, 3, 0, 1, 1]),
    'Cadd9': _GuitarChordShape(frets: [-1, 3, 2, 0, 3, 0]),
    'C5': _GuitarChordShape(frets: [-1, 3, 5, 5, -1, -1], baseFret: 3),

    'C#': _GuitarChordShape(frets: [-1, 4, 6, 6, 6, 4], baseFret: 4),
    'C#m': _GuitarChordShape(frets: [-1, 4, 6, 6, 5, 4], baseFret: 4),
    'C#7': _GuitarChordShape(frets: [-1, 4, 6, 4, 6, 4], baseFret: 4),
    'C#m7': _GuitarChordShape(frets: [-1, 4, 6, 4, 5, 4], baseFret: 4),
    'C#maj7': _GuitarChordShape(frets: [-1, 4, 6, 5, 6, 4], baseFret: 4),
    'C#sus2': _GuitarChordShape(frets: [-1, 4, 6, 6, 4, 4], baseFret: 4),
    'C#sus4': _GuitarChordShape(frets: [-1, 4, 6, 6, 7, 4], baseFret: 4),
    'C#add9': _GuitarChordShape(frets: [-1, 4, 6, 6, 4, 4], baseFret: 4),
    'C#5': _GuitarChordShape(frets: [-1, 4, 6, 6, -1, -1], baseFret: 4),

    'Db': _GuitarChordShape(frets: [-1, 4, 6, 6, 6, 4], baseFret: 4),
    'Dbm': _GuitarChordShape(frets: [-1, 4, 6, 6, 5, 4], baseFret: 4),
    'Db7': _GuitarChordShape(frets: [-1, 4, 6, 4, 6, 4], baseFret: 4),
    'Dbm7': _GuitarChordShape(frets: [-1, 4, 6, 4, 5, 4], baseFret: 4),
    'Dbmaj7': _GuitarChordShape(frets: [-1, 4, 6, 5, 6, 4], baseFret: 4),
    'Dbsus2': _GuitarChordShape(frets: [-1, 4, 6, 6, 4, 4], baseFret: 4),
    'Dbsus4': _GuitarChordShape(frets: [-1, 4, 6, 6, 7, 4], baseFret: 4),
    'Dbadd9': _GuitarChordShape(frets: [-1, 4, 6, 6, 4, 4], baseFret: 4),
    'Db5': _GuitarChordShape(frets: [-1, 4, 6, 6, -1, -1], baseFret: 4),

    // D family
    'D': _GuitarChordShape(frets: [-1, -1, 0, 2, 3, 2]),
    'Dm': _GuitarChordShape(frets: [-1, -1, 0, 2, 3, 1]),
    'D7': _GuitarChordShape(frets: [-1, -1, 0, 2, 1, 2]),
    'Dm7': _GuitarChordShape(frets: [-1, -1, 0, 2, 1, 1]),
    'Dmaj7': _GuitarChordShape(frets: [-1, -1, 0, 2, 2, 2]),
    'Dsus2': _GuitarChordShape(frets: [-1, -1, 0, 2, 3, 0]),
    'Dsus4': _GuitarChordShape(frets: [-1, -1, 0, 2, 3, 3]),
    'Dadd9': _GuitarChordShape(frets: [-1, -1, 0, 2, 3, 0]),
    'D5': _GuitarChordShape(frets: [-1, -1, 0, 2, 3, -1]),

    'D#': _GuitarChordShape(frets: [-1, 6, 8, 8, 8, 6], baseFret: 6),
    'D#m': _GuitarChordShape(frets: [-1, 6, 8, 8, 7, 6], baseFret: 6),
    'D#7': _GuitarChordShape(frets: [-1, 6, 8, 6, 8, 6], baseFret: 6),
    'D#m7': _GuitarChordShape(frets: [-1, 6, 8, 6, 7, 6], baseFret: 6),
    'D#maj7': _GuitarChordShape(frets: [-1, 6, 8, 7, 8, 6], baseFret: 6),
    'D#sus2': _GuitarChordShape(frets: [-1, 6, 8, 8, 6, 6], baseFret: 6),
    'D#sus4': _GuitarChordShape(frets: [-1, 6, 8, 8, 9, 6], baseFret: 6),
    'D#add9': _GuitarChordShape(frets: [-1, 6, 8, 8, 6, 6], baseFret: 6),
    'D#5': _GuitarChordShape(frets: [-1, 6, 8, 8, -1, -1], baseFret: 6),

    'Eb': _GuitarChordShape(frets: [-1, 6, 8, 8, 8, 6], baseFret: 6),
    'Ebm': _GuitarChordShape(frets: [-1, 6, 8, 8, 7, 6], baseFret: 6),
    'Eb7': _GuitarChordShape(frets: [-1, 6, 8, 6, 8, 6], baseFret: 6),
    'Ebm7': _GuitarChordShape(frets: [-1, 6, 8, 6, 7, 6], baseFret: 6),
    'Ebmaj7': _GuitarChordShape(frets: [-1, 6, 8, 7, 8, 6], baseFret: 6),
    'Ebsus2': _GuitarChordShape(frets: [-1, 6, 8, 8, 6, 6], baseFret: 6),
    'Ebsus4': _GuitarChordShape(frets: [-1, 6, 8, 8, 9, 6], baseFret: 6),
    'Ebadd9': _GuitarChordShape(frets: [-1, 6, 8, 8, 6, 6], baseFret: 6),
    'Eb5': _GuitarChordShape(frets: [-1, 6, 8, 8, -1, -1], baseFret: 6),

    // E family
    'E': _GuitarChordShape(frets: [0, 2, 2, 1, 0, 0]),
    'Em': _GuitarChordShape(frets: [0, 2, 2, 0, 0, 0]),
    'E7': _GuitarChordShape(frets: [0, 2, 0, 1, 0, 0]),
    'Em7': _GuitarChordShape(frets: [0, 2, 2, 0, 3, 0]),
    'Emaj7': _GuitarChordShape(frets: [0, 2, 1, 1, 0, 0]),
    'Esus2': _GuitarChordShape(frets: [0, 2, 4, 4, 0, 0]),
    'Esus4': _GuitarChordShape(frets: [0, 2, 2, 2, 0, 0]),
    'Eadd9': _GuitarChordShape(frets: [0, 2, 2, 1, 0, 2]),
    'E5': _GuitarChordShape(frets: [0, 2, 2, -1, -1, -1]),

    // F family
    'F': _GuitarChordShape(frets: [1, 3, 3, 2, 1, 1]),
    'Fm': _GuitarChordShape(frets: [1, 3, 3, 1, 1, 1]),
    'F7': _GuitarChordShape(frets: [1, 3, 1, 2, 1, 1]),
    'Fm7': _GuitarChordShape(frets: [1, 3, 1, 1, 1, 1]),
    'Fmaj7': _GuitarChordShape(frets: [-1, -1, 3, 2, 1, 0]),
    'Fsus2': _GuitarChordShape(frets: [1, 3, 3, 0, 1, 1]),
    'Fsus4': _GuitarChordShape(frets: [1, 3, 3, 3, 1, 1]),
    'Fadd9': _GuitarChordShape(frets: [1, 3, 3, 2, 1, 3]),
    'F5': _GuitarChordShape(frets: [1, 3, 3, -1, -1, -1]),

    'F#': _GuitarChordShape(frets: [2, 4, 4, 3, 2, 2], baseFret: 2),
    'F#m': _GuitarChordShape(frets: [2, 4, 4, 2, 2, 2], baseFret: 2),
    'F#7': _GuitarChordShape(frets: [2, 4, 2, 3, 2, 2], baseFret: 2),
    'F#m7': _GuitarChordShape(frets: [2, 4, 2, 2, 2, 2], baseFret: 2),
    'F#maj7': _GuitarChordShape(frets: [2, 4, 3, 3, 2, 2], baseFret: 2),
    'F#sus2': _GuitarChordShape(frets: [2, 4, 4, 1, 2, 2], baseFret: 2),
    'F#sus4': _GuitarChordShape(frets: [2, 4, 4, 4, 2, 2], baseFret: 2),
    'F#add9': _GuitarChordShape(frets: [2, 4, 4, 3, 2, 4], baseFret: 2),
    'F#5': _GuitarChordShape(frets: [2, 4, 4, -1, -1, -1], baseFret: 2),

    'Gb': _GuitarChordShape(frets: [2, 4, 4, 3, 2, 2], baseFret: 2),
    'Gbm': _GuitarChordShape(frets: [2, 4, 4, 2, 2, 2], baseFret: 2),
    'Gb7': _GuitarChordShape(frets: [2, 4, 2, 3, 2, 2], baseFret: 2),
    'Gbm7': _GuitarChordShape(frets: [2, 4, 2, 2, 2, 2], baseFret: 2),
    'Gbmaj7': _GuitarChordShape(frets: [2, 4, 3, 3, 2, 2], baseFret: 2),
    'Gbsus2': _GuitarChordShape(frets: [2, 4, 4, 1, 2, 2], baseFret: 2),
    'Gbsus4': _GuitarChordShape(frets: [2, 4, 4, 4, 2, 2], baseFret: 2),
    'Gbadd9': _GuitarChordShape(frets: [2, 4, 4, 3, 2, 4], baseFret: 2),
    'Gb5': _GuitarChordShape(frets: [2, 4, 4, -1, -1, -1], baseFret: 2),

    // G family
    'G': _GuitarChordShape(frets: [3, 2, 0, 0, 0, 3]),
    'Gm': _GuitarChordShape(frets: [3, 5, 5, 3, 3, 3], baseFret: 3),
    'G7': _GuitarChordShape(frets: [3, 2, 0, 0, 0, 1]),
    'Gm7': _GuitarChordShape(frets: [3, 5, 3, 3, 3, 3], baseFret: 3),
    'Gmaj7': _GuitarChordShape(frets: [3, 2, 0, 0, 0, 2]),
    'Gsus2': _GuitarChordShape(frets: [3, 0, 0, 0, 3, 3]),
    'Gsus4': _GuitarChordShape(frets: [3, 3, 0, 0, 1, 3]),
    'Gadd9': _GuitarChordShape(frets: [3, 2, 0, 2, 0, 3]),
    'G5': _GuitarChordShape(frets: [3, 5, 5, -1, -1, -1], baseFret: 3),

    'G#': _GuitarChordShape(frets: [4, 6, 6, 5, 4, 4], baseFret: 4),
    'G#m': _GuitarChordShape(frets: [4, 6, 6, 4, 4, 4], baseFret: 4),
    'G#7': _GuitarChordShape(frets: [4, 6, 4, 5, 4, 4], baseFret: 4),
    'G#m7': _GuitarChordShape(frets: [4, 6, 4, 4, 4, 4], baseFret: 4),
    'G#maj7': _GuitarChordShape(frets: [4, 6, 5, 5, 4, 4], baseFret: 4),
    'G#sus2': _GuitarChordShape(frets: [4, 6, 6, 3, 4, 4], baseFret: 4),
    'G#sus4': _GuitarChordShape(frets: [4, 6, 6, 6, 4, 4], baseFret: 4),
    'G#add9': _GuitarChordShape(frets: [4, 6, 6, 5, 4, 6], baseFret: 4),
    'G#5': _GuitarChordShape(frets: [4, 6, 6, -1, -1, -1], baseFret: 4),

    'Ab': _GuitarChordShape(frets: [4, 6, 6, 5, 4, 4], baseFret: 4),
    'Abm': _GuitarChordShape(frets: [4, 6, 6, 4, 4, 4], baseFret: 4),
    'Ab7': _GuitarChordShape(frets: [4, 6, 4, 5, 4, 4], baseFret: 4),
    'Abm7': _GuitarChordShape(frets: [4, 6, 4, 4, 4, 4], baseFret: 4),
    'Abmaj7': _GuitarChordShape(frets: [4, 6, 5, 5, 4, 4], baseFret: 4),
    'Absus2': _GuitarChordShape(frets: [4, 6, 6, 3, 4, 4], baseFret: 4),
    'Absus4': _GuitarChordShape(frets: [4, 6, 6, 6, 4, 4], baseFret: 4),
    'Abadd9': _GuitarChordShape(frets: [4, 6, 6, 5, 4, 6], baseFret: 4),
    'Ab5': _GuitarChordShape(frets: [4, 6, 6, -1, -1, -1], baseFret: 4),

    // A family
    'A': _GuitarChordShape(frets: [-1, 0, 2, 2, 2, 0]),
    'Am': _GuitarChordShape(frets: [-1, 0, 2, 2, 1, 0]),
    'A7': _GuitarChordShape(frets: [-1, 0, 2, 0, 2, 0]),
    'Am7': _GuitarChordShape(frets: [-1, 0, 2, 0, 1, 0]),
    'Amaj7': _GuitarChordShape(frets: [-1, 0, 2, 1, 2, 0]),
    'Asus2': _GuitarChordShape(frets: [-1, 0, 2, 2, 0, 0]),
    'Asus4': _GuitarChordShape(frets: [-1, 0, 2, 2, 3, 0]),
    'Aadd9': _GuitarChordShape(frets: [-1, 0, 2, 4, 2, 0]),
    'A5': _GuitarChordShape(frets: [-1, 0, 2, 2, -1, -1]),

    'A#': _GuitarChordShape(frets: [-1, 1, 3, 3, 3, 1], baseFret: 1),
    'A#m': _GuitarChordShape(frets: [-1, 1, 3, 3, 2, 1], baseFret: 1),
    'A#7': _GuitarChordShape(frets: [-1, 1, 3, 1, 3, 1], baseFret: 1),
    'A#m7': _GuitarChordShape(frets: [-1, 1, 3, 1, 2, 1], baseFret: 1),
    'A#maj7': _GuitarChordShape(frets: [-1, 1, 3, 2, 3, 1], baseFret: 1),
    'A#sus2': _GuitarChordShape(frets: [-1, 1, 3, 3, 1, 1], baseFret: 1),
    'A#sus4': _GuitarChordShape(frets: [-1, 1, 3, 3, 4, 1], baseFret: 1),
    'A#add9': _GuitarChordShape(frets: [-1, 1, 3, 3, 1, 1], baseFret: 1),
    'A#5': _GuitarChordShape(frets: [-1, 1, 3, 3, -1, -1], baseFret: 1),

    'Bb': _GuitarChordShape(frets: [-1, 1, 3, 3, 3, 1], baseFret: 1),
    'Bbm': _GuitarChordShape(frets: [-1, 1, 3, 3, 2, 1], baseFret: 1),
    'Bb7': _GuitarChordShape(frets: [-1, 1, 3, 1, 3, 1], baseFret: 1),
    'Bbm7': _GuitarChordShape(frets: [-1, 1, 3, 1, 2, 1], baseFret: 1),
    'Bbmaj7': _GuitarChordShape(frets: [-1, 1, 3, 2, 3, 1], baseFret: 1),
    'Bbsus2': _GuitarChordShape(frets: [-1, 1, 3, 3, 1, 1], baseFret: 1),
    'Bbsus4': _GuitarChordShape(frets: [-1, 1, 3, 3, 4, 1], baseFret: 1),
    'Bbadd9': _GuitarChordShape(frets: [-1, 1, 3, 3, 1, 1], baseFret: 1),
    'Bb5': _GuitarChordShape(frets: [-1, 1, 3, 3, -1, -1], baseFret: 1),

    // B family
    'B': _GuitarChordShape(frets: [-1, 2, 4, 4, 4, 2], baseFret: 2),
    'Bm': _GuitarChordShape(frets: [-1, 2, 4, 4, 3, 2], baseFret: 2),
    'B7': _GuitarChordShape(frets: [-1, 2, 1, 2, 0, 2]),
    'Bm7': _GuitarChordShape(frets: [-1, 2, 4, 2, 3, 2], baseFret: 2),
    'Bmaj7': _GuitarChordShape(frets: [-1, 2, 4, 3, 4, 2], baseFret: 2),
    'Bsus2': _GuitarChordShape(frets: [-1, 2, 4, 4, 2, 2], baseFret: 2),
    'Bsus4': _GuitarChordShape(frets: [-1, 2, 4, 4, 5, 2], baseFret: 2),
    'Badd9': _GuitarChordShape(frets: [-1, 2, 4, 4, 2, 2], baseFret: 2),
    'B5': _GuitarChordShape(frets: [-1, 2, 4, 4, -1, -1], baseFret: 2),
  };

  @override
  Widget build(BuildContext context) {
    final parsed = _parseChord(chord);
    final shapeKey = _normalizedShapeKey(parsed.displayChord);
    final fallbackKey = _fallbackShapeKey(parsed.displayChord);
    final shape = _shapes[shapeKey] ?? _shapes[fallbackKey];

    return Column(
      children: [
        SizedBox(
          height: 48,
          child: Row(
            children: [
              const SizedBox(width: 54),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      parsed.displayChord,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 24,
                          ),
                    ),
                    if (parsed.bassNote != null)
                      Text(
                        'on ${parsed.bassNote}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          height: 0.8,
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox(
                width: 64,
                child: Text(
                  'Capo: $capo',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (shape == null)
          Expanded(
            child: Center(
              child: Text(
                'No diagram for ${parsed.displayChord}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white70,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          )
        else
          Expanded(
            child: CustomPaint(
              painter: _GuitarChordDiagramPainter(
                chord: shapeKey,
                shape: shape,
              ),
              child: const SizedBox.expand(),
            ),
          ),
      ],
    );
  }

  static _ParsedGuitarChord _parseChord(String value) {
    final clean = value
        .trim()
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll('♯', '#')
        .replaceAll('♭', 'b');

    final parts = clean.split('/');
    final mainChord =
        parts.isEmpty || parts.first.trim().isEmpty ? 'C' : parts.first.trim();

    final bassNote = parts.length > 1 && parts.last.trim().isNotEmpty
        ? _normalizeRoot(parts.last.trim())
        : null;

    return _ParsedGuitarChord(
      displayChord: _formatMainChord(mainChord),
      bassNote: bassNote,
    );
  }

  static String _formatMainChord(String value) {
    final match = RegExp(
      r'^([A-Ga-g](?:#|b)?)(.*)$',
    ).firstMatch(value.trim());

    if (match == null) return value.trim().isEmpty ? 'C' : value.trim();

    final root = _normalizeRoot(match.group(1) ?? 'C');
    final suffix = match.group(2) ?? '';

    return '$root$suffix';
  }

  static String _normalizedShapeKey(String value) {
    final clean = value
        .trim()
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll('♯', '#')
        .replaceAll('♭', 'b')
        .split('/')
        .first;

    final match = RegExp(
      r'^([A-Ga-g](?:#|b)?)(.*)$',
    ).firstMatch(clean);

    if (match == null) return 'C';

    final root = _normalizeRoot(match.group(1) ?? 'C');
    final suffix = (match.group(2) ?? '').trim();

    return '$root${_normalizeSuffix(suffix)}';
  }

  static String _fallbackShapeKey(String value) {
    final clean = value
        .trim()
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll('♯', '#')
        .replaceAll('♭', 'b')
        .split('/')
        .first;

    final match = RegExp(
      r'^([A-Ga-g](?:#|b)?)(.*)$',
    ).firstMatch(clean);

    if (match == null) return 'C';

    final root = _normalizeRoot(match.group(1) ?? 'C');
    final suffix = (match.group(2) ?? '').toLowerCase().trim();

    final minor = suffix.startsWith('m') && !suffix.startsWith('maj');

    return '$root${minor ? 'm' : ''}';
  }

  static String _normalizeSuffix(String suffix) {
    final clean =
        suffix.trim().replaceAll(' ', '').replaceAll('Δ', 'maj').toLowerCase();

    if (clean.isEmpty) return '';

    if (clean == 'm' || clean == 'min' || clean == 'minor') return 'm';

    if (clean == '7' || clean == 'dom7') return '7';

    if (clean == 'm7' || clean == 'min7' || clean == 'minor7') {
      return 'm7';
    }

    if (clean == 'maj7' || clean == 'ma7' || clean == 'm7+') {
      return 'maj7';
    }

    if (clean == 'sus2') return 'sus2';
    if (clean == 'sus' || clean == 'sus4') return 'sus4';

    if (clean == 'add9' || clean == 'add2' || clean == '2') {
      return 'add9';
    }

    if (clean == '5' || clean == 'power') return '5';

    if (clean.startsWith('m') && clean.contains('7')) return 'm7';
    if (clean.startsWith('maj')) return 'maj7';
    if (clean.contains('sus2')) return 'sus2';
    if (clean.contains('sus')) return 'sus4';
    if (clean.contains('add9') || clean.contains('add2')) return 'add9';
    if (clean.contains('7')) return '7';

    return '';
  }

  static String _normalizeRoot(String value) {
    final clean = value.trim();

    if (clean.isEmpty) return 'C';

    return clean.substring(0, 1).toUpperCase() +
        (clean.length > 1 ? clean.substring(1) : '');
  }
}

class _ParsedGuitarChord {
  const _ParsedGuitarChord({
    required this.displayChord,
    required this.bassNote,
  });

  final String displayChord;
  final String? bassNote;
}

class _GuitarChordShape {
  const _GuitarChordShape({
    required this.frets,
    this.baseFret = 1,
  });

  final List<int> frets;
  final int baseFret;
}

class _GuitarChordDiagramPainter extends CustomPainter {
  const _GuitarChordDiagramPainter({
    required this.chord,
    required this.shape,
  });

  final String chord;
  final _GuitarChordShape shape;

  @override
  void paint(Canvas canvas, Size size) {
    if (shape.frets.length != 6) return;

    final boardWidth = math.min(size.width * 0.82, 290.0);
    final boardHeight = size.height * 0.78;

    final left = (size.width - boardWidth) / 2;
    final right = left + boardWidth;
    final top = size.height * 0.16;
    final bottom = top + boardHeight;

    final stringGap = boardHeight / 5;
    final fretGap = boardWidth / 4;

    final stringPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.78)
      ..strokeWidth = 1.2;

    final fretPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.62)
      ..strokeWidth = 1.1;

    final dotPaint = Paint()
      ..color = const Color(0xFFFF6D24)
      ..style = PaintingStyle.fill;

    final dotBorderPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.90)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;

    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    );

    for (var string = 0; string < 6; string++) {
      final y = top + string * stringGap;

      canvas.drawLine(
        Offset(left, y),
        Offset(right, y),
        stringPaint,
      );
    }

    for (var fret = 0; fret <= 4; fret++) {
      final x = left + fret * fretGap;

      canvas.drawLine(
        Offset(x, top),
        Offset(x, bottom),
        fretPaint,
      );

      if (fret < 4) {
        textPainter.text = TextSpan(
          text: '${shape.baseFret + fret}',
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 10,
            fontWeight: FontWeight.w800,
          ),
        );
        textPainter.layout();
        textPainter.paint(
          canvas,
          Offset(
            x + fretGap / 2 - textPainter.width / 2,
            top - 18,
          ),
        );
      }
    }

    for (var string = 0; string < 6; string++) {
      final fret = shape.frets[string];
      final y = top + string * stringGap;

      if (fret == -1) {
        _drawStringMark(
          canvas: canvas,
          center: Offset(left - 17, y),
          text: '×',
          color: Colors.white70,
        );
        continue;
      }

      if (fret == 0) {
        _drawOpenCircle(
          canvas: canvas,
          center: Offset(left - 17, y),
        );
        continue;
      }

      final relativeFret = fret - shape.baseFret + 1;

      if (relativeFret < 1 || relativeFret > 4) continue;

      final x = left + (relativeFret - 0.5) * fretGap;
      final radius = math.min(8.5, stringGap * 0.30);

      canvas.drawCircle(
        Offset(x, y),
        radius,
        dotPaint,
      );

      canvas.drawCircle(
        Offset(x, y),
        radius,
        dotBorderPaint,
      );
    }
  }

  void _drawOpenCircle({
    required Canvas canvas,
    required Offset center,
  }) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    canvas.drawCircle(center, 4.1, paint);
  }

  void _drawStringMark({
    required Canvas canvas,
    required Offset center,
    required String text,
    required Color color,
  }) {
    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: 13,
          fontWeight: FontWeight.w900,
        ),
      ),
    );

    textPainter.layout();
    textPainter.paint(
      canvas,
      Offset(
        center.dx - textPainter.width / 2,
        center.dy - textPainter.height / 2,
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _GuitarChordDiagramPainter oldDelegate) {
    return oldDelegate.chord != chord || oldDelegate.shape != shape;
  }
}

String _transposeChord(String chord, int semitones) {
  final clean = chord.trim();

  if (clean.isEmpty || clean == '—') return chord;

  return clean.split(RegExp(r'(\s+)')).map((part) {
    if (part.trim().isEmpty) return part;
    return _transposeChordToken(part, semitones);
  }).join();
}

String _transposeChordToken(String token, int semitones) {
  final match = RegExp(
    r'^([A-Ga-g](?:#|b)?)([^/]*)(?:/([A-Ga-g](?:#|b)?))?$',
  ).firstMatch(token.trim());

  if (match == null) return token;

  final root = match.group(1) ?? '';
  final suffix = match.group(2) ?? '';
  final bass = match.group(3);

  final transposedRoot = _transposeNote(root, semitones);
  final transposedBass = bass == null ? null : _transposeNote(bass, semitones);

  return '$transposedRoot$suffix${transposedBass == null ? '' : '/$transposedBass'}';
}

String _transposeNote(String note, int semitones) {
  final index = _noteIndex(note);

  if (index == null) return note;

  const notes = [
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

  final next = ((index + semitones) % 12 + 12) % 12;

  return notes[next];
}

int? _noteIndex(String note) {
  final clean =
      note.trim().replaceAll('♯', '#').replaceAll('♭', 'b').toLowerCase();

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
