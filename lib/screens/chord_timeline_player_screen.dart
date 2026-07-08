import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../core/audio_chord_analysis_service.dart';
import '../core/chord_timeline_store.dart';
import '../core/song_content_normalizer.dart';
import '../models/chord_timeline_marker.dart';
import '../models/song.dart';
import '../core/verified_chord_sheet_parser.dart';

enum _TimelineBottomMode {
  fullScreen,
  timeline,
  keyboard,
  guitar,
  settings,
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
    defaultValue: 'http://127.0.0.1:8000',
  );

  final AudioPlayer _player = AudioPlayer();
  final ChordTimelineStore _store = ChordTimelineStore();
  final ScrollController _timelineScrollController = ScrollController();

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<PlayerState>? _stateSub;

  List<ChordTimelineMarker> _markers = <ChordTimelineMarker>[];

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration? _loopA;
  Duration? _loopB;

  bool _loading = true;
  bool _playing = false;
  bool _focusMode = false;
  bool _abLoopEnabled = false;

  String _loadingText = 'Loading audio...';
  String? _error;
  String? _analysisError;

  DateTime _lastAutoScroll = DateTime.fromMillisecondsSinceEpoch(0);

  _TimelineBottomMode _bottomMode = _TimelineBottomMode.guitar;

  int get _beatsPerBar {
    final first = widget.song.timeSignature.split('/').first.trim();
    final parsed = int.tryParse(first);

    if (parsed == null || parsed <= 0 || parsed > 12) {
      return 4;
    }

    return parsed;
  }

  double get _beatMs {
    final bpm = widget.song.bpm <= 0 ? 72 : widget.song.bpm;
    return 60000 / bpm;
  }

  double get _barMs => _beatMs * _beatsPerBar;

  int get _currentBar {
    if (_barMs <= 0) return 0;
    return (_position.inMilliseconds / _barMs).floor();
  }

  int get _currentBeat {
    if (_beatMs <= 0 || _barMs <= 0) return 0;
    return ((_position.inMilliseconds % _barMs) / _beatMs).floor();
  }

  int get _totalBars {
    final durationBars = _duration.inMilliseconds <= 0 || _barMs <= 0
        ? 16
        : (_duration.inMilliseconds / _barMs).ceil() + 1;

    final markerBars = _markers.isEmpty || _barMs <= 0
        ? 0
        : (_markers.last.timeMs / _barMs).ceil() + 2;

    return math.max(
      16,
      math.max(durationBars, markerBars),
    );
  }

  @override
  void initState() {
    super.initState();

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

  Future<void> _initialize() async {
    setState(() {
      _loading = true;
      _loadingText = 'Loading audio...';
      _error = null;
      _analysisError = null;
    });

    try {
      final savedMarkers = await _store.loadMarkers(widget.song.uid);
      savedMarkers.sort((a, b) => a.timeMs.compareTo(b.timeMs));

      final audioPath = widget.song.audioPath;

      if (audioPath == null || audioPath.trim().isEmpty) {
        throw StateError(
          'This song has no attached MP3/audio. Attach MP3/audio in Edit Song first.',
        );
      }

      final file = File(audioPath);

      if (!await file.exists()) {
        throw StateError('Attached audio file was not found.');
      }

      final loadedDuration = await _player.setFilePath(audioPath);

      if (!mounted) return;

      setState(() {
        _duration = loadedDuration ?? Duration.zero;
        _markers = savedMarkers;
      });

      if (savedMarkers.isEmpty) {
        await _analyzeMp3AndSave(showSnackbar: false);
        return;
      }

      if (!mounted) return;

      setState(() {
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _analyzeMp3AndSave({
    bool showSnackbar = true,
  }) async {
    setState(() {
      _loading = true;
      _loadingText = 'Detecting sections...';
      _analysisError = null;
    });

    try {
      final service = AudioChordAnalysisService(
        baseUrl: _audioAnalyzerBaseUrl,
      );

      final result = await service.analyzeSong(widget.song);
      final markers = result.markers
        ..sort((a, b) => a.timeMs.compareTo(b.timeMs));

      if (markers.isEmpty) {
        await _store.clearMarkers(widget.song.uid);

        if (!mounted) return;

        setState(() {
          _markers = <ChordTimelineMarker>[];
          _analysisError =
              'Analyzer finished, but no chord blocks were detected. Try a clearer MP3/audio file.';
          _loading = false;
        });

        if (showSnackbar && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No chords detected from this MP3.'),
            ),
          );
        }

        return;
      }

      await _store.saveMarkers(
        songUid: widget.song.uid,
        markers: markers,
      );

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
              'Detected ${markers.length} chord block(s) from MP3 audio.',
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _analysisError =
            'MP3 analysis failed. Make sure the Python analyzer is running at $_audioAnalyzerBaseUrl.\n\n$error';
        _loading = false;
      });

      if (showSnackbar && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('MP3 chord analysis failed. Check analyzer server.'),
          ),
        );
      }
    }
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
    await _store.saveMarkers(
      songUid: widget.song.uid,
      markers: _markers,
    );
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

  List<ChordTimelineMarker> _markersForCell({
    required int barIndex,
    required int beatIndex,
  }) {
    final startMs = (barIndex * _barMs + beatIndex * _beatMs).floor();
    final endMs = (barIndex * _barMs + (beatIndex + 1) * _beatMs).floor();

    return _markers.where((marker) {
      return marker.timeMs >= startMs && marker.timeMs < endMs;
    }).toList();
  }

  void _autoScrollTimeline(Duration position) {
    if (!_playing) return;
    if (!_timelineScrollController.hasClients) return;
    if (_barMs <= 0) return;

    final now = DateTime.now();

    if (now.difference(_lastAutoScroll).inMilliseconds < 650) {
      return;
    }

    _lastAutoScroll = now;

    final barIndex = (position.inMilliseconds / _barMs).floor();
    final targetOffset = (barIndex * 92.0) - 70.0;

    final maxOffset = _timelineScrollController.position.maxScrollExtent;
    final safeOffset = targetOffset.clamp(0.0, maxOffset);

    _timelineScrollController.animateTo(
      safeOffset,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
    );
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

  Future<void> _addMarkerAtCurrentTime() async {
    final result = await _showMarkerSheet(
      initialTime: _position,
    );

    if (result == null) return;

    setState(() {
      _markers.add(result);
      _markers.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    });

    await _saveMarkers();
  }

  Future<void> _editMarker(ChordTimelineMarker marker) async {
    final result = await _showMarkerSheet(
      existing: marker,
      initialTime: Duration(milliseconds: marker.timeMs),
    );

    if (result == null) return;

    setState(() {
      final index = _markers.indexWhere((item) => item.id == marker.id);

      if (index >= 0) {
        _markers[index] = result;
      }

      _markers.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    });

    await _saveMarkers();
  }

  Future<ChordTimelineMarker?> _showMarkerSheet({
    ChordTimelineMarker? existing,
    required Duration initialTime,
  }) {
    return Navigator.of(context).push<ChordTimelineMarker>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _MarkerEditorPage(
          existing: existing,
          initialTime: initialTime,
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

    await _store.clearMarkers(widget.song.uid);
  }

  Future<void> _copyChordsBySection() async {
    final verifiedSheetText = VerifiedChordSheetParser.formatChordsBySection(
      widget.song.content,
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
            'No verified chord sheet found. Add chords like {G}, {D/F#}, {Em}, {C} in Edit Song.',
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

    final match = RegExp(
      r'^(intro|verse|pre chorus|chorus|refrain|instrumental|interlude|bridge|tag|vamp|breakdown|build|solo|outro|ending)(\s+\d+)?$',
    ).firstMatch(lower);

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

  @override
  Widget build(BuildContext context) {
    final title = SongContentNormalizer.cleanTitle(widget.song.title);
    final currentMarker = _currentMarker();
    final currentChord = currentMarker?.chord ?? '—';

    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: _focusMode
          ? null
          : AppBar(
              title: const Text('Chord Timeline'),
              actions: [
                IconButton(
                  tooltip: 'Analyze MP3 audio',
                  onPressed: _loading
                      ? null
                      : () => _analyzeMp3AndSave(showSnackbar: true),
                  icon: const Icon(Icons.auto_awesome),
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
                    if (value == 'analyze') {
                      _analyzeMp3AndSave(showSnackbar: true);
                    }

                    if (value == 'copy_by_section') {
                      _copyChordsBySection();
                    }

                    if (value == 'clear') {
                      _clearAllMarkers();
                    }

                    if (value == 'clear_loop') {
                      _clearAbLoop();
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'analyze',
                      child: Row(
                        children: [
                          Icon(Icons.auto_awesome),
                          SizedBox(width: 12),
                          Text('Analyze MP3 audio'),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'copy_by_section',
                      child: Row(
                        children: [
                          Icon(Icons.copy_all_outlined),
                          SizedBox(width: 12),
                          Text('Copy chords by section'),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'clear_loop',
                      child: Row(
                        children: [
                          Icon(Icons.repeat),
                          SizedBox(width: 12),
                          Text('Clear A-B loop'),
                        ],
                      ),
                    ),
                    PopupMenuItem(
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
                      _buildPlayerHeader(title),
                      _buildTransportControls(),
                      _buildCurrentChordStrip(
                        currentChord: currentChord,
                        currentMarker: currentMarker,
                      ),
                      Expanded(
                        child: _buildTimelineArea(
                          currentChord: currentChord,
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
                  _loadingText == 'Detecting sections...'
                      ? 'Analyzing MP3 audio and creating chord blocks.'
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

  Widget _buildPlayerHeader(String title) {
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
                          if (widget.song.artist.trim().isNotEmpty)
                            widget.song.artist.trim(),
                          'Key: ${widget.song.originalKey}',
                          '${widget.song.bpm} BPM',
                          '${_markers.length} blocks',
                        ].join(' • '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall,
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
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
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
                              : 'MP3 analysis issue',
                          textAlign: TextAlign.center,
                          style:
                              Theme.of(context).textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w900,
                                  ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _analysisError ??
                              'Tap Analyze MP3 audio to detect chords from the attached song.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: () =>
                              _analyzeMp3AndSave(showSnackbar: true),
                          icon: const Icon(Icons.auto_awesome),
                          label: const Text('Analyze MP3 Audio'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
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
              final cellMarkers = _markersForCell(
                barIndex: barIndex,
                beatIndex: beatIndex,
              );

              final marker = cellMarkers.isEmpty ? null : cellMarkers.first;
              final isCurrentBeat =
                  barIndex == _currentBar && beatIndex == _currentBeat;

              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(
                    right: beatIndex == _beatsPerBar - 1 ? 0 : 3,
                  ),
                  child: _TimelineBeatCell(
                    marker: marker,
                    selected: isCurrentBeat,
                    onTap: marker == null
                        ? () {
                            final timeMs =
                                (barIndex * _barMs + beatIndex * _beatMs)
                                    .round();

                            _seekTo(Duration(milliseconds: timeMs));
                          }
                        : () => _seekToMarker(marker),
                    onLongPress: marker == null
                        ? null
                        : () {
                            _editMarker(marker);
                          },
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
    required ChordTimelineMarker? currentMarker,
  }) {
    switch (_bottomMode) {
      case _TimelineBottomMode.fullScreen:
        return const SizedBox.shrink();

      case _TimelineBottomMode.timeline:
        return _buildMarkerSummaryPanel();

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
                  'No chord markers yet.\nTap Analyze MP3 audio or tap the red button while the song plays.',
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
                            marker.chord,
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
      height: 135,
      child: Card(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
          child: Column(
            children: [
              Row(
                children: [
                  const SizedBox(width: 52),
                  Expanded(
                    child: Text(
                      currentChord,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                    ),
                  ),
                  const SizedBox(
                    width: 52,
                    child: Text(
                      'Capo: 0',
                      textAlign: TextAlign.right,
                    ),
                  ),
                ],
              ),
              if ((currentMarker?.note ?? '').trim().isNotEmpty)
                Text(
                  currentMarker!.note,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              Expanded(
                child: _GuitarChordDiagram(
                  chord: currentChord,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSettingsPanel() {
    return SizedBox(
      height: 132,
      child: Card(
        margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: Column(
            children: [
              Row(
                children: [
                  const Icon(Icons.settings, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Play Settings',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Analyzer: $_audioAnalyzerBaseUrl',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 2),
              Text(
                'A: ${_loopA == null ? "--:--" : _format(_loopA!)}  •  B: ${_loopB == null ? "--:--" : _format(_loopB!)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const Spacer(),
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
                        icon: const Icon(Icons.auto_awesome, size: 18),
                        label: const FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('Analyze'),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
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
                label: 'Full\nScreen',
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
                label: 'Time\nLine',
                selected: _bottomMode == _TimelineBottomMode.timeline,
                onTap: () {
                  setState(() {
                    _focusMode = false;
                    _bottomMode = _TimelineBottomMode.timeline;
                  });
                },
              ),
              _BottomModeButton(
                icon: Icons.piano,
                label: 'Key\nboard',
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
                label: 'Play\nSettings',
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

class _MarkerEditorPage extends StatefulWidget {
  const _MarkerEditorPage({
    required this.existing,
    required this.initialTime,
  });

  final ChordTimelineMarker? existing;
  final Duration initialTime;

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
                    decoration: const InputDecoration(
                      labelText: 'Chord',
                      hintText: 'G, D/F#, Em, Asus4',
                      prefixIcon: Icon(Icons.music_note),
                      border: OutlineInputBorder(),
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
    required this.onTap,
    required this.onLongPress,
  });

  final ChordTimelineMarker? marker;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final hasMarker = marker != null;

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Container(
        height: 58,
        padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
        decoration: BoxDecoration(
          color: hasMarker
              ? const Color(0xFF73511F)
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
                        style: const TextStyle(
                          color: Colors.white,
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
                color: selected ? colorScheme.primary : colorScheme.onSurface,
              ),
              const SizedBox(height: 2),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: TextStyle(
                  fontSize: 11,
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
    final root = _rootFromChord(chord);

    final whitePaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final whiteBorderPaint = Paint()
      ..color = Colors.black.withOpacity(0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    final blackPaint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill;

    final blackBorderPaint = Paint()
      ..color = Colors.white.withOpacity(0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    final rootPaint = Paint()
      ..color = colorScheme.primary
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
          Offset(rect.center.dx, size.height * 0.72),
          math.min(10, keyWidth * 0.18),
          rootPaint,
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

    return root.substring(0, 1).toUpperCase() +
        (root.length > 1 ? root.substring(1) : '');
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

  @override
  bool shouldRepaint(covariant _KeyboardPainter oldDelegate) {
    return oldDelegate.colorScheme != colorScheme || oldDelegate.chord != chord;
  }
}

class _GuitarChordDiagram extends StatelessWidget {
  const _GuitarChordDiagram({
    required this.chord,
  });

  final String chord;

  static const Map<String, List<int>> _shapes = {
    'C': [-1, 3, 2, 0, 1, 0],
    'D': [-1, -1, 0, 2, 3, 2],
    'E': [0, 2, 2, 1, 0, 0],
    'F': [1, 3, 3, 2, 1, 1],
    'G': [3, 2, 0, 0, 3, 3],
    'A': [-1, 0, 2, 2, 2, 0],
    'B': [-1, 2, 4, 4, 4, 2],
    'C#': [-1, 4, 6, 6, 6, 4],
    'Db': [-1, 4, 6, 6, 6, 4],
    'Eb': [-1, 6, 8, 8, 8, 6],
    'F#': [2, 4, 4, 3, 2, 2],
    'Gb': [2, 4, 4, 3, 2, 2],
    'Ab': [4, 6, 6, 5, 4, 4],
    'Bb': [-1, 1, 3, 3, 3, 1],
    'Am': [-1, 0, 2, 2, 1, 0],
    'Bm': [-1, 2, 4, 4, 3, 2],
    'Cm': [-1, 3, 5, 5, 4, 3],
    'Dm': [-1, -1, 0, 2, 3, 1],
    'Em': [0, 2, 2, 0, 0, 0],
    'Fm': [1, 3, 3, 1, 1, 1],
    'F#m': [2, 4, 4, 2, 2, 2],
    'Gm': [3, 5, 5, 3, 3, 3],
    'A#m': [-1, 1, 3, 3, 2, 1],
    'Bbm': [-1, 1, 3, 3, 2, 1],
    'C7': [-1, 3, 2, 3, 1, 0],
    'D7': [-1, -1, 0, 2, 1, 2],
    'E7': [0, 2, 0, 1, 0, 0],
    'G7': [3, 2, 0, 0, 0, 1],
    'A7': [-1, 0, 2, 0, 2, 0],
    'B7': [-1, 2, 1, 2, 0, 2],
    'Cmaj7': [-1, 3, 2, 0, 0, 0],
    'Dmaj7': [-1, -1, 0, 2, 2, 2],
    'Emaj7': [0, 2, 1, 1, 0, 0],
    'Fmaj7': [-1, -1, 3, 2, 1, 0],
    'Gmaj7': [3, 2, 0, 0, 0, 2],
    'Amaj7': [-1, 0, 2, 1, 2, 0],
    'Am7': [-1, 0, 2, 0, 1, 0],
    'Bm7': [-1, 2, 4, 2, 3, 2],
    'Cm7': [-1, 3, 5, 3, 4, 3],
    'Dm7': [-1, -1, 0, 2, 1, 1],
    'Em7': [0, 2, 0, 0, 0, 0],
    'F#m7': [2, 4, 2, 2, 2, 2],
    'Csus4': [-1, 3, 3, 0, 1, 1],
    'Dsus4': [-1, -1, 0, 2, 3, 3],
    'Esus4': [0, 2, 2, 2, 0, 0],
    'Gsus4': [3, 3, 0, 0, 1, 3],
    'Asus4': [-1, 0, 2, 2, 3, 0],
    'Bsus4': [-1, 2, 4, 4, 5, 2],
    'Csus2': [-1, 3, 0, 0, 1, 3],
    'Dsus2': [-1, -1, 0, 2, 3, 0],
    'Esus2': [0, 2, 4, 4, 0, 0],
    'Gsus2': [3, 0, 0, 0, 3, 3],
    'Asus2': [-1, 0, 2, 2, 0, 0],
    'Cadd9': [-1, 3, 2, 0, 3, 3],
    'Dadd9': [-1, -1, 0, 2, 3, 0],
    'Eadd9': [0, 2, 4, 1, 0, 0],
    'Gadd9': [3, 0, 0, 2, 0, 3],
    'Aadd9': [-1, 0, 2, 2, 0, 0],
    'D/F#': [2, 0, 0, 2, 3, 2],
    'G/B': [-1, 2, 0, 0, 3, 3],
    'C/E': [0, 3, 2, 0, 1, 0],
    'A/C#': [-1, 4, 2, 2, 2, 0],
    'F/A': [-1, 0, 3, 2, 1, 1],
    'Am/G': [3, 0, 2, 2, 1, 0],
    'C/G': [3, 3, 2, 0, 1, 0],
    'E/G#': [4, 2, 2, 1, 0, 0],
    'B/D#': [-1, 6, 4, 4, 4, 2],
    'D/A': [-1, 0, 0, 2, 3, 2],
    'G/D': [-1, -1, 0, 0, 3, 3],
    'N.C.': [-1, -1, -1, -1, -1, -1],
  };

  @override
  Widget build(BuildContext context) {
    final cleanChord = _cleanChordName(chord);
    final shape = _shapeFor(cleanChord);

    return CustomPaint(
      painter: _GuitarChordDiagramPainter(
        chord: cleanChord,
        shape: shape,
        colorScheme: Theme.of(context).colorScheme,
      ),
      child: const SizedBox.expand(),
    );
  }

  List<int> _shapeFor(String chordName) {
    if (_shapes.containsKey(chordName)) {
      return _shapes[chordName]!;
    }

    final mainChord = chordName.split('/').first;

    if (_shapes.containsKey(mainChord)) {
      return _shapes[mainChord]!;
    }

    final match = RegExp(
      r'^([A-G](?:#|b)?)(.*)$',
      caseSensitive: false,
    ).firstMatch(mainChord);

    if (match == null) {
      return _shapes['C']!;
    }

    final root = _normalizeRoot(match.group(1) ?? 'C');
    final quality = (match.group(2) ?? '').toLowerCase();

    final isMinor = quality.startsWith('m') && !quality.startsWith('maj');
    final isMajor7 =
        quality.contains('maj7') || quality.contains('m7+') || quality == '△7';
    final isMinor7 = isMinor && quality.contains('7');
    final isSeven = quality.contains('7');
    final isSus2 = quality.contains('sus2');
    final isSus4 = quality.contains('sus4') || quality == 'sus';
    final isAdd9 = quality.contains('add9') || quality.contains('add2');

    if (isSus2 && _shapes.containsKey('${root}sus2')) {
      return _shapes['${root}sus2']!;
    }

    if (isSus4 && _shapes.containsKey('${root}sus4')) {
      return _shapes['${root}sus4']!;
    }

    if (isAdd9 && _shapes.containsKey('${root}add9')) {
      return _shapes['${root}add9']!;
    }

    if (isMajor7 && _shapes.containsKey('${root}maj7')) {
      return _shapes['${root}maj7']!;
    }

    if (isMinor7 && _shapes.containsKey('${root}m7')) {
      return _shapes['${root}m7']!;
    }

    if (isSeven && _shapes.containsKey('${root}7')) {
      return _shapes['${root}7']!;
    }

    if (isMinor && _shapes.containsKey('${root}m')) {
      return _shapes['${root}m']!;
    }

    return _shapes[root] ?? _shapes['C']!;
  }

  String _cleanChordName(String value) {
    var trimmed = value
        .trim()
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll('♯', '#')
        .replaceAll('♭', 'b');

    if (trimmed.isEmpty || trimmed == '—') {
      return 'C';
    }

    if (RegExp(r'^N\.?C\.?$', caseSensitive: false).hasMatch(trimmed)) {
      return 'N.C.';
    }

    trimmed = trimmed.replaceAll(RegExp(r'\s+'), '');

    final slashParts = trimmed.split('/');
    final main = _cleanSingleChordPart(slashParts.first);

    if (slashParts.length > 1) {
      final bass = _normalizeRoot(slashParts[1]);
      return '$main/$bass';
    }

    return main;
  }

  String _cleanSingleChordPart(String value) {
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

  String _normalizeRoot(String value) {
    final clean = value.trim().replaceAll('♯', '#').replaceAll('♭', 'b');

    if (clean.isEmpty) return 'C';

    final root = clean.substring(0, 1).toUpperCase();
    final accidental = clean.length > 1 ? clean.substring(1) : '';

    return '$root$accidental';
  }
}

class _GuitarChordDiagramPainter extends CustomPainter {
  const _GuitarChordDiagramPainter({
    required this.chord,
    required this.shape,
    required this.colorScheme,
  });

  final String chord;
  final List<int> shape;
  final ColorScheme colorScheme;

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = colorScheme.onSurface
      ..strokeWidth = 1.7;

    final dotPaint = Paint()
      ..color = colorScheme.primary
      ..style = PaintingStyle.fill;

    final mutedTextStyle = TextStyle(
      color: colorScheme.error,
      fontSize: 12,
      fontWeight: FontWeight.w900,
    );

    final openTextStyle = TextStyle(
      color: colorScheme.onSurface,
      fontSize: 13,
      fontWeight: FontWeight.w900,
    );

    final fretTextStyle = TextStyle(
      color: colorScheme.onSurfaceVariant,
      fontSize: 11,
      fontWeight: FontWeight.w800,
    );

    final textPainter = TextPainter(
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    );

    final positiveFrets = shape.where((fret) => fret > 0).toList();
    final maxFret = positiveFrets.isEmpty ? 1 : positiveFrets.reduce(math.max);
    final minFret = positiveFrets.isEmpty ? 1 : positiveFrets.reduce(math.min);
    final baseFret = maxFret > 4 ? minFret : 1;

    final left = size.width * 0.2;
    final right = size.width * 0.82;
    final top = size.height * 0.16;
    final bottom = size.height * 0.88;

    final stringGap = (right - left) / 5;
    final fretGap = (bottom - top) / 4;

    if (baseFret > 1) {
      textPainter.text = TextSpan(
        text: '$baseFret',
        style: fretTextStyle,
      );
      textPainter.layout();
      textPainter.paint(
        canvas,
        Offset(left - 28, top + fretGap * 0.35),
      );
    }

    for (var stringIndex = 0; stringIndex < 6; stringIndex++) {
      final x = left + stringGap * stringIndex;

      canvas.drawLine(
        Offset(x, top),
        Offset(x, bottom),
        linePaint,
      );
    }

    for (var fret = 0; fret <= 4; fret++) {
      final y = top + fretGap * fret;

      canvas.drawLine(
        Offset(left, y),
        Offset(right, y),
        linePaint,
      );
    }

    final nutPaint = Paint()
      ..color = colorScheme.onSurface
      ..strokeWidth = baseFret == 1 ? 4 : 2;

    canvas.drawLine(
      Offset(left, top),
      Offset(right, top),
      nutPaint,
    );

    for (var stringIndex = 0; stringIndex < shape.length; stringIndex++) {
      final fret = shape[stringIndex];
      final x = left + stringGap * stringIndex;

      if (fret == -1) {
        textPainter.text = TextSpan(
          text: 'x',
          style: mutedTextStyle,
        );
        textPainter.layout();
        textPainter.paint(
          canvas,
          Offset(x - textPainter.width / 2, top - 24),
        );
        continue;
      }

      if (fret == 0) {
        textPainter.text = TextSpan(
          text: 'o',
          style: openTextStyle,
        );
        textPainter.layout();
        textPainter.paint(
          canvas,
          Offset(x - textPainter.width / 2, top - 24),
        );
        continue;
      }

      final visibleFret = fret - baseFret + 1;

      if (visibleFret < 1 || visibleFret > 4) {
        continue;
      }

      final y = top + fretGap * (visibleFret - 0.5);

      canvas.drawCircle(
        Offset(x, y),
        math.min(8, stringGap * 0.22),
        dotPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GuitarChordDiagramPainter oldDelegate) {
    return oldDelegate.chord != chord ||
        oldDelegate.shape != shape ||
        oldDelegate.colorScheme != colorScheme;
  }
}
