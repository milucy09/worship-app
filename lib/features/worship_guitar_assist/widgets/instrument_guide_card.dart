import 'package:flutter/material.dart';

import '../models/worship_instrument_guide.dart';

class InstrumentGuideCard extends StatelessWidget {
  const InstrumentGuideCard({
    super.key,
    required this.guide,
    this.focusInstrument,
    required this.onCopy,
  });

  final WorshipInstrumentGuide guide;
  final String? focusInstrument;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final focus = focusInstrument?.toLowerCase().trim();

    final rows = <_InstrumentRow>[
      _InstrumentRow('Rhythm Guitar', guide.rhythmGuitar, Icons.music_note),
      _InstrumentRow('Lead Guitar', guide.leadGuitar, Icons.graphic_eq),
      _InstrumentRow('Bass', guide.bass, Icons.speaker),
      _InstrumentRow('Keyboard', guide.keyboard, Icons.piano),
      _InstrumentRow('Drums', guide.drums, Icons.album),
    ].where((row) {
      if (focus == null || focus.isEmpty || focus == 'full band') return true;
      return row.title.toLowerCase().contains(focus);
    }).toList();

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.groups_2_outlined,
                  size: 20,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    guide.section,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Copy arrangement',
                  onPressed: onCopy,
                  icon: const Icon(Icons.copy_all_outlined),
                ),
              ],
            ),
            if (guide.progression.trim().isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                guide.progression,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
            const SizedBox(height: 10),
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(row.icon, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: RichText(
                        text: TextSpan(
                          style: theme.textTheme.bodyMedium,
                          children: [
                            TextSpan(
                              text: '${row.title}: ',
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            TextSpan(text: row.description),
                          ],
                        ),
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
}

class _InstrumentRow {
  const _InstrumentRow(this.title, this.description, this.icon);

  final String title;
  final String description;
  final IconData icon;
}
