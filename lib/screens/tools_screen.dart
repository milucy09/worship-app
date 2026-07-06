import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../core/app_store.dart';
import '../core/practice_audio_controller.dart';
import '../core/premium_controller.dart';
import '../core/tuner_controller.dart';
import '../models/song.dart';
import '../widgets/premium_gate.dart';
import 'singer_key_finder_screen.dart';

class ToolsScreen extends StatefulWidget {
  const ToolsScreen({super.key});

  @override
  State<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends State<ToolsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  int _selectedIndex = 0;

  @override
  void initState() {
    super.initState();

    _tabController = TabController(
      length: 5,
      vsync: this,
    );

    _tabController.addListener(_handleTabChange);
  }

  @override
  void dispose() {
    _tabController.removeListener(_handleTabChange);
    _tabController.dispose();
    super.dispose();
  }

  void _handleTabChange() {
    if (_selectedIndex == _tabController.index) {
      return;
    }

    setState(() {
      _selectedIndex = _tabController.index;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: const [
            Tab(icon: Icon(Icons.graphic_eq), text: 'Tuner'),
            Tab(icon: Icon(Icons.timer), text: 'Metronome'),
            Tab(icon: Icon(Icons.piano), text: 'Accompany'),
            Tab(icon: Icon(Icons.record_voice_over), text: 'Singer Key'),
            Tab(icon: Icon(Icons.timeline), text: 'Timeline'),
          ],
        ),
        Expanded(
          child: KeyedSubtree(
            key: ValueKey<int>(_selectedIndex),
            child: _buildSelectedPanel(),
          ),
        ),
      ],
    );
  }

  Widget _buildSelectedPanel() {
    final premium = context.watch<PremiumController>();

    switch (_selectedIndex) {
      case 0:
        return const _TunerPanel();
      case 1:
        return const _MetronomePanel();
      case 2:
        return const _AccompanimentPanel();
      case 3:
        if (!premium.premiumUnlocked) {
          return const _LockedToolPanel(
            feature: PremiumFeature.singerKeyFinder,
            title: 'Singer Key Finder',
            message:
                'Find the safest key for the singer by comparing singer range and song melody range.',
          );
        }

        return const _SingerKeyFinderToolPanel();
      case 4:
        if (!premium.premiumUnlocked) {
          return const _LockedToolPanel(
            feature: PremiumFeature.timeline,
            title: 'Timeline / Audio Tools',
            message:
                'Use attached audio files with timeline practice tools and future chord detection.',
          );
        }

        return const _TimelineToolPanel();
      default:
        return const _TunerPanel();
    }
  }
}

class _SearchTextField extends StatelessWidget {
  const _SearchTextField({
    required this.controller,
    required this.hintText,
    required this.query,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final String hintText;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      decoration: InputDecoration(
        hintText: hintText,
        prefixIcon: const Icon(Icons.search),
        suffixIcon: query.isEmpty
            ? null
            : IconButton(
                tooltip: 'Clear',
                onPressed: onClear,
                icon: const Icon(Icons.close),
              ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
        ),
      ),
    );
  }
}

class _NumberStepper extends StatelessWidget {
  const _NumberStepper({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.suffix = '',
    this.smallStep = 1,
    this.bigStep = 10,
  });

  final String label;
  final int value;
  final int min;
  final int max;
  final String suffix;
  final int smallStep;
  final int bigStep;
  final ValueChanged<int> onChanged;

  void _changeBy(int delta) {
    final next = (value + delta).clamp(min, max).toInt();

    if (next != value) {
      onChanged(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
        child: Column(
          children: [
            Text(
              label,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            Text(
              '$value',
              style: Theme.of(context).textTheme.displayMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
            if (suffix.isNotEmpty)
              Text(
                suffix,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: value <= min ? null : () => _changeBy(-bigStep),
                  icon: const Icon(Icons.keyboard_double_arrow_left),
                  label: Text('-$bigStep'),
                ),
                FilledButton.tonalIcon(
                  onPressed: value <= min ? null : () => _changeBy(-smallStep),
                  icon: const Icon(Icons.remove),
                  label: Text('-$smallStep'),
                ),
                FilledButton.tonalIcon(
                  onPressed: value >= max ? null : () => _changeBy(smallStep),
                  icon: const Icon(Icons.add),
                  label: Text('+$smallStep'),
                ),
                FilledButton.tonalIcon(
                  onPressed: value >= max ? null : () => _changeBy(bigStep),
                  icon: const Icon(Icons.keyboard_double_arrow_right),
                  label: Text('+$bigStep'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LockedToolPanel extends StatelessWidget {
  const _LockedToolPanel({
    required this.feature,
    required this.title,
    required this.message,
  });

  final PremiumFeature feature;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Text(
          title,
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 12),
        PremiumLockedCard(
          feature: feature,
          message: message,
        ),
      ],
    );
  }
}

class _SingerKeyFinderToolPanel extends StatefulWidget {
  const _SingerKeyFinderToolPanel();

  @override
  State<_SingerKeyFinderToolPanel> createState() =>
      _SingerKeyFinderToolPanelState();
}

class _SingerKeyFinderToolPanelState extends State<_SingerKeyFinderToolPanel> {
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final query = _query.trim().toLowerCase();

    final songs = List<WorshipSong>.from(
      store.songs.where((song) {
        if (query.isEmpty) return true;

        final haystack = [
          song.title,
          song.artist,
          song.originalKey,
          song.tags.join(' '),
        ].join(' ').toLowerCase();

        return haystack.contains(query);
      }),
    )..sort(
        (a, b) => a.title.toLowerCase().compareTo(
              b.title.toLowerCase(),
            ),
      );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Text(
          'Singer Key Finder',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 6),
        const Text(
          'Choose a song, enter the singer range and song melody range, then the app will suggest the safest key for the singer.',
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'How Suggest Best Key works',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                const Text(
                  'It compares the singer comfortable range against the song melody range in every possible key. The best key is the one where the melody fits safely inside the singer range.',
                ),
                const SizedBox(height: 10),
                const Text(
                  'Audio analyzer is not connected yet. For now, this works by manually entering notes like A3, C#4, Bb4, or D5.',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        _SearchTextField(
          controller: _search,
          hintText: 'Search song',
          query: _query,
          onChanged: (value) {
            setState(() {
              _query = value;
            });
          },
          onClear: () {
            _search.clear();
            setState(() {
              _query = '';
            });
          },
        ),
        const SizedBox(height: 16),
        Text(
          'Choose song',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (store.songs.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'No songs yet. Add songs first before using Singer Key Finder.',
              ),
            ),
          )
        else if (songs.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('No matching songs found.'),
            ),
          )
        else
          ...songs.map(
            (song) => Card(
              child: ListTile(
                leading: CircleAvatar(
                  child: Text(song.originalKey),
                ),
                title: Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  song.artist.isEmpty
                      ? 'Original key: ${song.originalKey}'
                      : '${song.artist} • Key: ${song.originalKey}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => SingerKeyFinderScreen(
                        song: song,
                        currentKey: song.originalKey,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _TunerPanel extends StatelessWidget {
  const _TunerPanel();

  @override
  Widget build(BuildContext context) {
    final tuner = context.watch<TunerController>();
    final cents = tuner.cents;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Text(
          'Guitar & Bass Tuner',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 4),
        const Text(
          'Optimized for open guitar and bass strings. Pluck one string at a time and mute the others.',
        ),
        const SizedBox(height: 16),
        SegmentedButton<TunerInstrument>(
          showSelectedIcon: true,
          segments: const [
            ButtonSegment(
              value: TunerInstrument.guitar,
              icon: Icon(Icons.music_note),
              label: Text('Guitar'),
            ),
            ButtonSegment(
              value: TunerInstrument.bass4,
              label: Text('Bass 4'),
            ),
            ButtonSegment(
              value: TunerInstrument.bass5,
              label: Text('Bass 5'),
            ),
          ],
          selected: {tuner.instrument},
          onSelectionChanged: (value) => tuner.setInstrument(value.first),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Automatically detect the string'),
          subtitle: const Text(
            'Turn off to select a specific string manually.',
          ),
          value: tuner.autoString,
          onChanged: tuner.setAutoString,
        ),
        if (!tuner.autoString)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var i = 0; i < tuner.currentTargets.length; i++)
                ChoiceChip(
                  label: Text(tuner.currentTargets[i].label),
                  selected: tuner.manualStringIndex == i,
                  onSelected: (_) => tuner.setManualStringIndex(i),
                ),
            ],
          ),
        const SizedBox(height: 24),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                Text(
                  tuner.detectedString,
                  style: Theme.of(context).textTheme.displayLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
                const SizedBox(height: 8),
                Text(
                  tuner.frequency == null
                      ? 'Pluck a string'
                      : '${tuner.frequency!.toStringAsFixed(2)} Hz',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 22),
                SizedBox(
                  height: 130,
                  child: CustomPaint(
                    painter: _TunerGaugePainter(
                      cents: cents,
                      colorScheme: Theme.of(context).colorScheme,
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
                Text(
                  cents == null
                      ? '—'
                      : cents.abs() <= 3
                          ? 'IN TUNE'
                          : cents < 0
                              ? '${cents.abs().toStringAsFixed(0)} cents flat'
                              : '${cents.toStringAsFixed(0)} cents sharp',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: cents != null && cents.abs() <= 3
                            ? Colors.green
                            : null,
                      ),
                ),
              ],
            ),
          ),
        ),
        if (tuner.error != null) ...[
          const SizedBox(height: 12),
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(tuner.error!),
            ),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: tuner.running ? tuner.stop : tuner.start,
          icon: Icon(tuner.running ? Icons.stop : Icons.play_arrow),
          label: Text(tuner.running ? 'Stop tuner' : 'Start guitar/bass tuner'),
        ),
        const SizedBox(height: 12),
        const Text(
          'The phone needs an audio input to hear the instrument. Use the built-in input or connect your guitar/bass through a compatible USB or Lightning audio interface for cleaner detection.',
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

class _TunerGaugePainter extends CustomPainter {
  _TunerGaugePainter({
    required this.cents,
    required this.colorScheme,
  });

  final double? cents;
  final ColorScheme colorScheme;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.9);
    final radius = math.min(size.width * 0.42, size.height * 0.82);
    final tickPaint = Paint()
      ..color = colorScheme.outline
      ..strokeWidth = 2;

    for (var i = -5; i <= 5; i++) {
      final angle = -math.pi / 2 + i * (math.pi / 12);
      final inner = Offset(
        center.dx + math.cos(angle) * (radius - (i == 0 ? 18 : 10)),
        center.dy + math.sin(angle) * (radius - (i == 0 ? 18 : 10)),
      );
      final outer = Offset(
        center.dx + math.cos(angle) * radius,
        center.dy + math.sin(angle) * radius,
      );

      canvas.drawLine(inner, outer, tickPaint);
    }

    final value = (cents ?? 0).clamp(-50.0, 50.0);
    final angle = -math.pi / 2 + (value / 50) * (math.pi / 4);
    final needlePaint = Paint()
      ..color = cents != null && cents!.abs() <= 3
          ? Colors.green
          : colorScheme.primary
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;

    final needleEnd = Offset(
      center.dx + math.cos(angle) * (radius - 12),
      center.dy + math.sin(angle) * (radius - 12),
    );

    canvas.drawLine(center, needleEnd, needlePaint);
    canvas.drawCircle(center, 8, needlePaint);
  }

  @override
  bool shouldRepaint(covariant _TunerGaugePainter oldDelegate) {
    return oldDelegate.cents != cents || oldDelegate.colorScheme != colorScheme;
  }
}

class _MetronomePanel extends StatelessWidget {
  const _MetronomePanel();

  @override
  Widget build(BuildContext context) {
    final metronome = context.watch<MetronomeController>();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Text(
          'Metronome',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 16),
        _NumberStepper(
          label: 'Tempo',
          value: metronome.bpm,
          min: 30,
          max: 240,
          suffix: 'BPM',
          smallStep: 1,
          bigStep: 10,
          onChanged: metronome.setBpm,
        ),
        const SizedBox(height: 16),
        Text(
          'Beats per bar',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final value in const [2, 3, 4, 5, 6, 7, 8, 9, 10, 12])
              ChoiceChip(
                label: Text('$value'),
                selected: metronome.beatsPerBar == value,
                onSelected: (_) {
                  metronome.setBeatsPerBar(value);
                },
              ),
          ],
        ),
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < metronome.beatsPerBar; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 80),
                margin: const EdgeInsets.all(4),
                width: i == 0 ? 28 : 20,
                height: i == 0 ? 28 : 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: metronome.running && metronome.beat == i
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.surfaceContainerHighest,
                ),
              ),
          ],
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: metronome.running ? metronome.stop : metronome.start,
          icon: Icon(metronome.running ? Icons.stop : Icons.play_arrow),
          label: Text(metronome.running ? 'Stop' : 'Start metronome'),
        ),
      ],
    );
  }
}

class _AccompanimentPanel extends StatefulWidget {
  const _AccompanimentPanel();

  @override
  State<_AccompanimentPanel> createState() => _AccompanimentPanelState();
}

class _AccompanimentPanelState extends State<_AccompanimentPanel> {
  final TextEditingController _progression = TextEditingController(
    text: 'C G Am F',
  );

  @override
  void dispose() {
    _progression.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accompaniment = context.watch<AccompanimentController>();

    final currentChord = accompaniment.progression.isEmpty
        ? '—'
        : accompaniment.progression[
            accompaniment.currentBar % accompaniment.progression.length];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Text(
          'Practice Accompaniment',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 4),
        const Text(
          'A simple offline practice band. Enter one chord per bar, then choose keyboard or guitar with an optional drum groove.',
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _progression,
          enabled: !accompaniment.running,
          decoration: const InputDecoration(
            labelText: 'Chord progression',
            hintText: 'G D Em C',
            helperText: 'Separate chords with spaces, commas, or bars.',
            border: OutlineInputBorder(),
          ),
          onChanged: accompaniment.setProgressionFromText,
        ),
        const SizedBox(height: 12),
        SegmentedButton<AccompanimentInstrument>(
          showSelectedIcon: true,
          segments: const [
            ButtonSegment(
              value: AccompanimentInstrument.keyboard,
              icon: Icon(Icons.piano),
              label: Text('Keyboard'),
            ),
            ButtonSegment(
              value: AccompanimentInstrument.guitar,
              icon: Icon(Icons.music_note),
              label: Text('Guitar'),
            ),
          ],
          selected: {accompaniment.instrument},
          onSelectionChanged: accompaniment.running
              ? null
              : (value) => accompaniment.setInstrument(value.first),
        ),
        const SizedBox(height: 12),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Drum beat'),
          value: accompaniment.drumsEnabled,
          onChanged: accompaniment.setDrumsEnabled,
        ),
        const SizedBox(height: 12),
        _NumberStepper(
          label: 'Tempo',
          value: accompaniment.bpm,
          min: 40,
          max: 180,
          suffix: 'BPM',
          smallStep: 1,
          bigStep: 10,
          onChanged: accompaniment.setBpm,
        ),
        const SizedBox(height: 18),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const Text('CURRENT CHORD'),
                const SizedBox(height: 8),
                Text(
                  currentChord,
                  style: Theme.of(context).textTheme.displayMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
                Text(
                  'Bar ${accompaniment.currentBar + 1} • Beat ${accompaniment.currentBeat + 1}',
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: accompaniment.running
              ? accompaniment.stop
              : () {
                  accompaniment.setProgressionFromText(_progression.text);
                  accompaniment.start();
                },
          icon: Icon(accompaniment.running ? Icons.stop : Icons.play_arrow),
          label: Text(
            accompaniment.running
                ? 'Stop accompaniment'
                : 'Start accompaniment',
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'The built-in guitar and keyboard parts are lightweight practice sounds, not studio-quality backing tracks. Replace the bundled samples later for production release.',
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}

class _TimelineToolPanel extends StatefulWidget {
  const _TimelineToolPanel();

  @override
  State<_TimelineToolPanel> createState() => _TimelineToolPanelState();
}

class _TimelineToolPanelState extends State<_TimelineToolPanel> {
  final AudioPlayer _player = AudioPlayer();
  final TextEditingController _search = TextEditingController();

  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<PlayerState>? _stateSub;

  WorshipSong? _selectedSong;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  String _query = '';
  String? _loadedPath;
  String? _error;

  bool _playing = false;

  @override
  void initState() {
    super.initState();

    _positionSub = _player.positionStream.listen((position) {
      if (!mounted) return;

      setState(() {
        _position = position;
      });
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
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _durationSub?.cancel();
    _stateSub?.cancel();
    _player.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadSong(WorshipSong song) async {
    final path = song.audioPath;

    setState(() {
      _selectedSong = song;
      _error = null;
      _loadedPath = null;
      _position = Duration.zero;
      _duration = Duration.zero;
      _playing = false;
    });

    await _player.stop();

    if (!mounted) return;

    if (path == null || path.isEmpty) {
      setState(() {
        _error = 'This song has no attached audio.';
      });
      return;
    }

    try {
      final file = File(path);

      if (!await file.exists()) {
        throw StateError('Attached audio file was not found.');
      }

      await _player.setFilePath(path);

      if (!mounted) return;

      setState(() {
        _loadedPath = path;
      });
    } catch (error) {
      if (!mounted) return;

      setState(() {
        _loadedPath = null;
        _error = error.toString();
      });
    }
  }

  Future<void> _togglePlay() async {
    if (_selectedSong == null || _loadedPath == null || _error != null) {
      return;
    }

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
    if (_duration.inMilliseconds <= 0) {
      return;
    }

    final targetMs = (_position + offset).inMilliseconds.clamp(
          0,
          _duration.inMilliseconds,
        );

    await _player.seek(
      Duration(milliseconds: targetMs.toInt()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<AppStore>();
    final query = _query.trim().toLowerCase();

    final songsWithAudio = store.songs.where((song) {
      if (song.audioPath == null || song.audioPath!.isEmpty) {
        return false;
      }

      if (query.isEmpty) {
        return true;
      }

      final haystack = [
        song.title,
        song.artist,
        song.originalKey,
        song.tags.join(' '),
      ].join(' ').toLowerCase();

      return haystack.contains(query);
    }).toList()
      ..sort(
        (a, b) => a.title.toLowerCase().compareTo(
              b.title.toLowerCase(),
            ),
      );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Text(
          'Chord Timeline',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 6),
        const Text(
          'Choose a song with attached audio. This tool shows the audio progress timeline. Automatic chord detection can be connected later.',
        ),
        const SizedBox(height: 12),
        _SearchTextField(
          controller: _search,
          hintText: 'Search songs with audio',
          query: _query,
          onChanged: (value) {
            setState(() {
              _query = value;
            });
          },
          onClear: () {
            _search.clear();
            setState(() {
              _query = '';
            });
          },
        ),
        const SizedBox(height: 12),
        if (_selectedSong != null) _buildTimelineCard(context),
        const SizedBox(height: 12),
        Text(
          'Songs with audio',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (songsWithAudio.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'No songs with attached audio found. Attach MP3/audio in Edit Song first.',
              ),
            ),
          )
        else
          ...songsWithAudio.map(
            (song) => Card(
              child: ListTile(
                leading: CircleAvatar(
                  child: Text(song.originalKey),
                ),
                title: Text(
                  song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  song.artist.isEmpty
                      ? 'Key: ${song.originalKey} • Audio attached'
                      : '${song.artist} • Key: ${song.originalKey}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.chevron_right),
                selected: _selectedSong?.uid == song.uid,
                onTap: () {
                  _loadSong(song);
                },
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildTimelineCard(BuildContext context) {
    final song = _selectedSong!;

    final progress = _duration.inMilliseconds <= 0
        ? 0.0
        : (_position.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0);

    final canSeek = _loadedPath != null && _duration.inMilliseconds > 0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Icon(
              Icons.timeline,
              size: 48,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 8),
            Text(
              song.title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              song.artist.isEmpty
                  ? 'Key: ${song.originalKey}'
                  : '${song.artist} • Key: ${song.originalKey}',
              textAlign: TextAlign.center,
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ] else ...[
              const SizedBox(height: 18),
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 8),
              Text('${_format(_position)} / ${_format(_duration)}'),
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: canSeek
                        ? () => _seekBy(const Duration(seconds: -10))
                        : null,
                    icon: const Icon(Icons.replay_10),
                    label: const Text('10s'),
                  ),
                  FilledButton.icon(
                    onPressed: _loadedPath == null ? null : _togglePlay,
                    icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                    label: Text(_playing ? 'Pause' : 'Play audio'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: canSeek
                        ? () => _seekBy(const Duration(seconds: 10))
                        : null,
                    icon: const Icon(Icons.forward_10),
                    label: const Text('10s'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'Detected chord timeline will appear here once automatic chord analysis is connected.',
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _format(Duration duration) {
    final totalHours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');

    if (totalHours > 0) {
      return '${totalHours.toString().padLeft(2, '0')}:$minutes:$seconds';
    }

    return '$minutes:$seconds';
  }
}