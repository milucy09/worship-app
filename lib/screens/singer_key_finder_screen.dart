import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/chord_transposer.dart';
import '../core/settings_controller.dart';
import '../core/vocal_key_helper.dart';
import '../models/song.dart';

class SingerKeyFinderScreen extends StatefulWidget {
  const SingerKeyFinderScreen({
    super.key,
    required this.song,
    required this.currentKey,
  });

  final WorshipSong song;
  final String currentKey;

  @override
  State<SingerKeyFinderScreen> createState() => _SingerKeyFinderScreenState();
}

class _SingerKeyFinderScreenState extends State<SingerKeyFinderScreen> {
  late final TextEditingController _singerName;
  late final TextEditingController _singerLow;
  late final TextEditingController _singerHigh;
  late final TextEditingController _songLow;
  late final TextEditingController _songHigh;

  List<VocalKeySuggestion> _suggestions = const <VocalKeySuggestion>[];

  @override
  void initState() {
    super.initState();

    _singerName = TextEditingController(text: 'Lead Singer');
    _singerLow = TextEditingController(text: 'A3');
    _singerHigh = TextEditingController(text: 'D5');
    _songLow = TextEditingController(text: 'E4');
    _songHigh = TextEditingController(text: 'E5');

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _calculate();
    });
  }

  @override
  void dispose() {
    _singerName.dispose();
    _singerLow.dispose();
    _singerHigh.dispose();
    _songLow.dispose();
    _songHigh.dispose();
    super.dispose();
  }

  void _calculate() {
    final settings = context.read<SettingsController>();

    final suggestions = VocalKeyHelper.suggestKeys(
      originalKey: widget.song.originalKey,
      singerLowNote: _singerLow.text,
      singerHighNote: _singerHigh.text,
      songLowNote: _songLow.text,
      songHighNote: _songHigh.text,
      preferFlats: settings.preferFlats,
    );

    setState(() {
      _suggestions = suggestions;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final notes = settings.preferFlats
        ? ChordTransposer.flatNotes
        : ChordTransposer.sharpNotes;

    final best = _suggestions.isEmpty ? null : _suggestions.first;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Singer Key Finder'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.song.title,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Original key: ${widget.song.originalKey} • Current key: ${widget.currentKey}',
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'This tool suggests the best key based on singer range and melody range.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _singerName,
            decoration: const InputDecoration(
              labelText: 'Singer name',
              prefixIcon: Icon(Icons.person),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _singerLow,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Singer low note',
                    hintText: 'A3',
                  ),
                  onChanged: (_) => _calculate(),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _singerHigh,
                  textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(
                    labelText: 'Singer high note',
                    hintText: 'D5',
                  ),
                  onChanged: (_) => _calculate(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Song melody range',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Enter the lowest and highest melody note in the original song key.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _songLow,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(
                            labelText: 'Song low note',
                            hintText: 'E4',
                          ),
                          onChanged: (_) => _calculate(),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          controller: _songHigh,
                          textCapitalization: TextCapitalization.characters,
                          decoration: const InputDecoration(
                            labelText: 'Song high note',
                            hintText: 'E5',
                          ),
                          onChanged: (_) => _calculate(),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _calculate,
            icon: const Icon(Icons.auto_awesome),
            label: const Text('Suggest best key'),
          ),
          if (best != null) ...[
            const SizedBox(height: 12),
            Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Text(
                      'Recommended key',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      best.key,
                      style:
                          Theme.of(context).textTheme.displaySmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${best.status} • Song range becomes ${best.lowNote} - ${best.highNote}',
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            'All key suggestions',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (_suggestions.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Enter valid notes like A3, C#4, Bb4, D5.',
                ),
              ),
            )
          else
            ..._suggestions.map(
              (suggestion) {
                final isCurrentKey = suggestion.key == widget.currentKey;
                final isKnownKey = notes.contains(suggestion.key);

                return Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      child: Text(suggestion.key),
                    ),
                    title: Text(
                      '${suggestion.status} • Score ${suggestion.score}',
                    ),
                    subtitle: Text(
                      'Melody range in ${suggestion.key}: ${suggestion.lowNote} - ${suggestion.highNote}',
                    ),
                    trailing: isCurrentKey
                        ? const Chip(label: Text('Current'))
                        : isKnownKey
                            ? null
                            : const Icon(Icons.warning_amber),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}