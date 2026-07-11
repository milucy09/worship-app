import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_store.dart';
import '../core/local_audio_match_service.dart';
import '../core/practice_audio_controller.dart';
import '../core/premium_controller.dart';
import '../core/tuner_controller.dart';
import '../models/song.dart';
import '../widgets/premium_gate.dart';
import 'chord_timeline_player_screen.dart';
import 'singer_key_finder_screen.dart';

class ToolsScreen extends StatefulWidget {
  const ToolsScreen({super.key});

  @override
  State<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends State<ToolsScreen> {
  int _selectedIndex = 0;

  static const List<_ToolTabData> _tabs = [
    _ToolTabData(icon: Icons.graphic_eq, label: 'Tuner'),
    _ToolTabData(icon: Icons.timer, label: 'Metro'),
    _ToolTabData(icon: Icons.piano, label: 'Accomp'),
    _ToolTabData(icon: Icons.record_voice_over, label: 'Singer'),
    _ToolTabData(icon: Icons.timeline, label: 'Timeline'),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Material(
          color: Theme.of(context).colorScheme.surface,
          elevation: 1,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
              child: Row(
                children: List.generate(_tabs.length, (index) {
                  final tab = _tabs[index];

                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: _ToolTabButton(
                        icon: tab.icon,
                        label: tab.label,
                        selected: _selectedIndex == index,
                        onTap: () {
                          setState(() {
                            _selectedIndex = index;
                          });
                        },
                      ),
                    ),
                  );
                }),
              ),
            ),
          ),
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
            title: 'Chord Timeline Player',
            message:
                'Use attached MP3/audio files, add chord markers, use A-B loop, and show guitar chord diagrams while practicing.',
          );
        }

        return const _TimelineToolPanel();

      default:
        return const _TunerPanel();
    }
  }
}

class _ToolTabData {
  const _ToolTabData({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;
}

class _ToolTabButton extends StatelessWidget {
  const _ToolTabButton({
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

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 54,
        padding: const EdgeInsets.symmetric(
          horizontal: 2,
          vertical: 6,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          color: selected
              ? colorScheme.primaryContainer
              : colorScheme.surfaceContainerHighest,
          border: Border.all(
            color: selected ? colorScheme.primary : colorScheme.outlineVariant,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 18,
              color:
                  selected ? colorScheme.primary : colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w900 : FontWeight.w700,
                  color: selected
                      ? colorScheme.onPrimaryContainer
                      : colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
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
        isDense: true,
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
          borderRadius: BorderRadius.circular(16),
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
          ),
          const SizedBox(height: 10),
          PremiumLockedCard(
            feature: feature,
            message: message,
          ),
        ],
      ),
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

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                Icons.record_voice_over,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Singer Key Finder',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                'Choose a song, enter singer range, then the app suggests the safest key.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
          const SizedBox(height: 8),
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
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                'Choose song',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const Spacer(),
              Text(
                '${songs.length}',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: store.songs.isEmpty
                ? const _CompactInfoCard(
                    icon: Icons.music_note,
                    message:
                        'No songs yet. Add songs first before using Singer Key Finder.',
                  )
                : songs.isEmpty
                    ? const _CompactInfoCard(
                        icon: Icons.search_off,
                        message: 'No matching songs found.',
                      )
                    : ListView.separated(
                        padding: EdgeInsets.zero,
                        itemCount: songs.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 6),
                        itemBuilder: (context, index) {
                          final song = songs[index];

                          return Card(
                            child: ListTile(
                              dense: true,
                              visualDensity: VisualDensity.compact,
                              leading: CircleAvatar(
                                radius: 18,
                                child: Text(
                                  song.originalKey,
                                  style: const TextStyle(fontSize: 12),
                                ),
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
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class _TunerPanel extends StatelessWidget {
  const _TunerPanel();

  @override
  Widget build(BuildContext context) {
    final tuner = context.watch<TunerController>();
    final cents = tuner.cents;

    final statusText = tuner.error ??
        (tuner.running
            ? 'Listening... pluck one open string near the phone mic.'
            : 'Tap Start, then pluck one open guitar/bass string.');

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                Icons.graphic_eq,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Guitar & Bass Tuner',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SegmentedButton<TunerInstrument>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: TunerInstrument.guitar,
                icon: Icon(Icons.music_note, size: 18),
                label: Text('Gtr'),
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
          SwitchListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            contentPadding: EdgeInsets.zero,
            title: const Text('Auto detect string'),
            value: tuner.autoString,
            onChanged: tuner.setAutoString,
          ),
          if (!tuner.autoString)
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 6,
              runSpacing: 4,
              children: [
                for (var i = 0; i < tuner.currentTargets.length; i++)
                  ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(tuner.currentTargets[i].label),
                    selected: tuner.manualStringIndex == i,
                    onSelected: (_) => tuner.setManualStringIndex(i),
                  ),
              ],
            ),
          const SizedBox(height: 6),
          Expanded(
            child: Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  children: [
                    Text(
                      tuner.detectedString,
                      maxLines: 1,
                      style:
                          Theme.of(context).textTheme.displayMedium?.copyWith(
                                fontWeight: FontWeight.w900,
                              ),
                    ),
                    Text(
                      tuner.frequency == null
                          ? 'Pluck a string'
                          : '${tuner.frequency!.toStringAsFixed(2)} Hz',
                      maxLines: 1,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Expanded(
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
                      maxLines: 1,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: cents != null && cents.abs() <= 3
                                ? Colors.green
                                : null,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      statusText,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tuner.error == null
                            ? null
                            : Theme.of(context).colorScheme.error,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: tuner.running ? tuner.stop : tuner.start,
              icon: Icon(tuner.running ? Icons.stop : Icons.play_arrow),
              label: Text(tuner.running ? 'Stop tuner' : 'Start tuner'),
            ),
          ),
        ],
      ),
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

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                Icons.timer,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Metronome',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                children: [
                  const Text('TEMPO'),
                  Text(
                    '${metronome.bpm}',
                    style: Theme.of(context).textTheme.displayLarge?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                  ),
                  const Text('BPM'),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.tonal(
                          onPressed: metronome.bpm <= 30
                              ? null
                              : () => metronome.setBpm(metronome.bpm - 10),
                          child: const Text('-10'),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: FilledButton.tonal(
                          onPressed: metronome.bpm <= 30
                              ? null
                              : () => metronome.setBpm(metronome.bpm - 1),
                          child: const Text('-1'),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: FilledButton.tonal(
                          onPressed: metronome.bpm >= 240
                              ? null
                              : () => metronome.setBpm(metronome.bpm + 1),
                          child: const Text('+1'),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: FilledButton.tonal(
                          onPressed: metronome.bpm >= 240
                              ? null
                              : () => metronome.setBpm(metronome.bpm + 10),
                          child: const Text('+10'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Beats per bar',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final value in const [2, 3, 4, 5, 6, 7, 8, 9, 10, 12])
                ChoiceChip(
                  visualDensity: VisualDensity.compact,
                  label: Text('$value'),
                  selected: metronome.beatsPerBar == value,
                  onSelected: (_) {
                    metronome.setBeatsPerBar(value);
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Center(
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var i = 0; i < metronome.beatsPerBar; i++)
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 80),
                      width: i == 0 ? 34 : 26,
                      height: i == 0 ? 34 : 26,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: metronome.running && metronome.beat == i
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest,
                      ),
                    ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: metronome.running ? metronome.stop : metronome.start,
              icon: Icon(metronome.running ? Icons.stop : Icons.play_arrow),
              label: Text(metronome.running ? 'Stop' : 'Start metronome'),
            ),
          ),
        ],
      ),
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

    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: EdgeInsets.fromLTRB(12, 10, 12, keyboardOpen ? 24 : 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  Icons.piano,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Practice Accompaniment',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _progression,
              enabled: !accompaniment.running,
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Chord progression',
                hintText: 'G D Em C',
                helperText: 'Separate chords with spaces, commas, or bars.',
                border: OutlineInputBorder(),
              ),
              onChanged: accompaniment.setProgressionFromText,
            ),
            const SizedBox(height: 8),
            SegmentedButton<AccompanimentInstrument>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: AccompanimentInstrument.keyboard,
                  icon: Icon(Icons.piano, size: 18),
                  label: Text('Keys'),
                ),
                ButtonSegment(
                  value: AccompanimentInstrument.guitar,
                  icon: Icon(Icons.music_note, size: 18),
                  label: Text('Guitar'),
                ),
              ],
              selected: {accompaniment.instrument},
              onSelectionChanged: accompaniment.running
                  ? null
                  : (value) => accompaniment.setInstrument(value.first),
            ),
            SwitchListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              contentPadding: EdgeInsets.zero,
              title: const Text('Drum beat'),
              value: accompaniment.drumsEnabled,
              onChanged: accompaniment.setDrumsEnabled,
            ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    const Text(
                      'Tempo',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      onPressed: accompaniment.bpm <= 40
                          ? null
                          : () => accompaniment.setBpm(accompaniment.bpm - 10),
                      icon: const Icon(Icons.keyboard_double_arrow_left),
                    ),
                    IconButton.filledTonal(
                      onPressed: accompaniment.bpm <= 40
                          ? null
                          : () => accompaniment.setBpm(accompaniment.bpm - 1),
                      icon: const Icon(Icons.remove),
                    ),
                    Expanded(
                      child: Text(
                        '${accompaniment.bpm} BPM',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w900,
                            ),
                      ),
                    ),
                    IconButton.filledTonal(
                      onPressed: accompaniment.bpm >= 180
                          ? null
                          : () => accompaniment.setBpm(accompaniment.bpm + 1),
                      icon: const Icon(Icons.add),
                    ),
                    IconButton.filledTonal(
                      onPressed: accompaniment.bpm >= 180
                          ? null
                          : () => accompaniment.setBpm(accompaniment.bpm + 10),
                      icon: const Icon(Icons.keyboard_double_arrow_right),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: keyboardOpen ? 92 : 132,
              child: Card(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('CURRENT CHORD'),
                        const SizedBox(height: 6),
                        Flexible(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              currentChord,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context)
                                  .textTheme
                                  .displayMedium
                                  ?.copyWith(
                                    fontWeight: FontWeight.w900,
                                  ),
                            ),
                          ),
                        ),
                        Text(
                          'Bar ${accompaniment.currentBar + 1} • Beat ${accompaniment.currentBeat + 1}',
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: accompaniment.running
                    ? accompaniment.stop
                    : () {
                        accompaniment.setProgressionFromText(_progression.text);
                        accompaniment.start();
                      },
                icon:
                    Icon(accompaniment.running ? Icons.stop : Icons.play_arrow),
                label: Text(
                  accompaniment.running ? 'Stop accompaniment' : 'Start',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimelineToolPanel extends StatefulWidget {
  const _TimelineToolPanel();

  @override
  State<_TimelineToolPanel> createState() => _TimelineToolPanelState();
}

class _TimelineToolPanelState extends State<_TimelineToolPanel> {
  final TextEditingController _search = TextEditingController();
  final LocalAudioMatchService _audioMatchService =
      const LocalAudioMatchService();

  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _openTimeline(BuildContext context, WorshipSong song) {
    final audioPath = song.audioPath ?? '';
    if (!_audioMatchService.isStrictAudioFileMatch(song, audioPath)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Audio mismatch blocked for ${song.title}. Reattach the exact MP3/audio file.',
          ),
        ),
      );
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChordTimelinePlayerScreen(song: song),
      ),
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

      if (!_audioMatchService.isStrictAudioFileMatch(song, song.audioPath!)) {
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

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Column(
        children: [
          Row(
            children: [
              Icon(
                Icons.timeline,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Chord Timeline Player',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text(
                'Choose a song with MP3/audio. Add chord markers while the song plays, then use it for practice with A-B loop and guitar chord diagram.',
              ),
            ),
          ),
          const SizedBox(height: 8),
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
          const SizedBox(height: 8),
          Row(
            children: [
              Text(
                'Songs with audio',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const Spacer(),
              Text(
                '${songsWithAudio.length}',
                style: Theme.of(context).textTheme.labelMedium,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Expanded(
            child: songsWithAudio.isEmpty
                ? const _CompactInfoCard(
                    icon: Icons.audio_file_outlined,
                    message:
                        'No songs with attached audio found. Attach MP3/audio in Edit Song first.',
                  )
                : ListView.separated(
                    padding: EdgeInsets.zero,
                    itemCount: songsWithAudio.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final song = songsWithAudio[index];

                      return Card(
                        child: ListTile(
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          leading: CircleAvatar(
                            radius: 18,
                            child: Text(
                              song.originalKey,
                              style: const TextStyle(fontSize: 12),
                            ),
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
                          onTap: () => _openTimeline(context, song),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _CompactInfoCard extends StatelessWidget {
  const _CompactInfoCard({
    required this.icon,
    required this.message,
  });

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 44,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 10),
              Text(
                message,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
