import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/song.dart';
import 'models/caged_suggestion.dart';
import 'models/chord_suggestion.dart';
import 'models/worship_instrument_guide.dart';
import 'widgets/caged_card.dart';
import 'widgets/chord_suggestion_card.dart';
import 'widgets/instrument_guide_card.dart';
import 'worship_guitar_assist_service.dart';

class WorshipGuitarAssistScreen extends StatefulWidget {
  const WorshipGuitarAssistScreen({
    super.key,
    required this.song,
    this.targetKey,
    this.displayedContent,
  });

  final WorshipSong song;
  final String? targetKey;
  final String? displayedContent;

  @override
  State<WorshipGuitarAssistScreen> createState() =>
      _WorshipGuitarAssistScreenState();
}

class _WorshipGuitarAssistScreenState extends State<WorshipGuitarAssistScreen> {
  final WorshipGuitarAssistService _service =
      const WorshipGuitarAssistService();

  bool _worshipCleanMode = true;
  bool _showRawProgression = false;
  String _suggestionLevel = 'Worship Smooth';

  late WorshipSongAnalysis _analysis;
  late List<ChordSuggestion> _betterChords;
  late List<ChordSuggestion> _passingChords;
  late List<ChordSuggestion> _colorChords;
  late List<ChordSuggestion> _cleanModeChords;
  late List<CagedSuggestion> _caged;
  late List<WorshipInstrumentGuide> _arrangement;

  String get _activeKey => _service.normalizeKey(
        widget.targetKey ?? widget.song.originalKey,
      );

  String get _activeContent => widget.displayedContent ?? widget.song.content;

  @override
  void initState() {
    super.initState();
    _generate();
  }

  @override
  void didUpdateWidget(covariant WorshipGuitarAssistScreen oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.song.uid != widget.song.uid ||
        oldWidget.targetKey != widget.targetKey ||
        oldWidget.displayedContent != widget.displayedContent) {
      _generate();
    }
  }

  void _generate() {
    _analysis = _service.analyzeSongContent(
      key: _activeKey,
      content: _activeContent,
    );

    _betterChords = _service.suggestBetterChords(
      key: _activeKey,
      progression: _analysis.progression,
      sectionProgressions: _analysis.sectionProgressions,
    );

    _passingChords = _service.suggestPassingChords(
      key: _activeKey,
      progression: _analysis.progression,
      sectionProgressions: _analysis.sectionProgressions,
    );

    _colorChords = _service.suggestWorshipColorChords(
      key: _activeKey,
      chords: _analysis.uniqueChords,
    );

    _cleanModeChords = _service.suggestCleanModeChords(
      key: _activeKey,
      chords: _analysis.rawSectionProgressions.values
          .expand((item) => item)
          .toList(),
    );

    _caged = _service.suggestCagedPositions(
      key: _activeKey,
      chords: _analysis.uniqueChords,
    );

    _arrangement = _service.generateBandArrangement(
      key: _activeKey,
      bpm: widget.song.bpm,
      sections: _analysis.sections,
      sectionProgressions: _analysis.sectionProgressions,
    );
  }

  Future<void> _copyText(String text, String message) async {
    await Clipboard.setData(ClipboardData(text: text));

    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _previewSuggestion(ChordSuggestion suggestion) {
    showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(suggestion.type),
          content: SingleChildScrollView(
            child: SelectableText(suggestion.copyText),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
            FilledButton.icon(
              onPressed: () async {
                await _copyText(
                  suggestion.copyText,
                  'Copied suggestion.',
                );

                if (context.mounted) {
                  Navigator.pop(context);
                }
              },
              icon: const Icon(Icons.copy_all_outlined),
              label: const Text('Copy'),
            ),
          ],
        );
      },
    );
  }

  void _keepOriginal() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Kept original chords. No changes applied.'),
      ),
    );
  }

  void _comingSoonApply() {
    showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Safe Apply is next phase'),
          content: const Text(
            'This version is perfected as preview/copy only. It does not overwrite lyrics, verified chords, or timeline markers. Next phase can add Apply to Section, Save as New Version, and Undo.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 10,
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Worship Guitar Assist',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                '${_cleanTitle(widget.song.title)} • Key $_activeKey • ${widget.song.bpm} BPM',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Copy summary',
              onPressed: () {
                _copyText(
                  _buildSummaryText(),
                  'Copied Worship Guitar Assist summary.',
                );
              },
              icon: const Icon(Icons.copy_all_outlined),
            ),
          ],
          bottom: const TabBar(
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Better'),
              Tab(text: 'Passing'),
              Tab(text: 'Color'),
              Tab(text: 'CAGED'),
              Tab(text: 'Rhythm'),
              Tab(text: 'Lead'),
              Tab(text: 'Bass'),
              Tab(text: 'Keyboard'),
              Tab(text: 'Drums'),
              Tab(text: 'Full Band'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            _buildBetterChordsTab(),
            _buildPassingChordsTab(),
            _buildColorChordsTab(),
            _buildCagedTab(),
            _buildInstrumentTab('rhythm'),
            _buildLeadTab(),
            _buildInstrumentTab('bass'),
            _buildInstrumentTab('keyboard'),
            _buildInstrumentTab('drums'),
            _buildFullBandTab(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderCard() {
    final scale = _service.majorScaleNotes(_activeKey);
    final progressionText = _showRawProgression
        ? _analysis.progressionText
        : _analysis.shortProgressionText;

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
                  Icons.church,
                  size: 20,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _cleanTitle(widget.song.title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    setState(() {
                      _showRawProgression = !_showRawProgression;
                    });
                  },
                  icon: Icon(
                    _showRawProgression ? Icons.compress : Icons.expand,
                    size: 18,
                  ),
                  label: Text(_showRawProgression ? 'Short' : 'All'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _HeaderPill(text: 'Key $_activeKey'),
                _HeaderPill(text: '${widget.song.bpm} BPM'),
                _HeaderPill(text: widget.song.timeSignature),
                _HeaderPill(text: '${_analysis.sections.length} sections'),
                _HeaderPill(text: '${_analysis.uniqueChords.length} chords'),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              'Clean Progression',
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
            ),
            const SizedBox(height: 4),
            SelectableText(
              progressionText.isEmpty
                  ? 'No progression detected.'
                  : progressionText,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    height: 1.35,
                    fontWeight: FontWeight.w700,
                  ),
            ),
            if (scale.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Scale: ${scale.join(' - ')}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 10),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final chord in _analysis.uniqueChords.take(14))
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      chord,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                if (_analysis.uniqueChords.length > 14)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text('+${_analysis.uniqueChords.length - 14}'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSuggestionSettingsCard() {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Suggestion Settings',
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Worship Clean Mode'),
              subtitle: const Text(
                'Simplifies Dadd9 → D, Asus4 → A, Em7 → Em. Original color chords are still shown.',
              ),
              value: _worshipCleanMode,
              onChanged: (value) {
                setState(() {
                  _worshipCleanMode = value;
                });
              },
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'Simple', label: Text('Simple')),
                  ButtonSegment(value: 'Worship Smooth', label: Text('Smooth')),
                  ButtonSegment(value: 'Advanced', label: Text('Advanced')),
                ],
                selected: {_suggestionLevel},
                onSelectionChanged: (value) {
                  setState(() {
                    _suggestionLevel = value.first;
                  });
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBetterChordsTab() {
    final items = _filteredSuggestions(_betterChords);

    return _buildSuggestionList(
      intro:
          'Better Chords suggests smoother worship versions of your section progressions. It is preview/copy only and does not overwrite lyrics.',
      suggestions: items,
      emptyText:
          'No better chord suggestion matched. Try checking Chords Only format or verified chord sheet.',
      includeSettings: true,
    );
  }

  Widget _buildPassingChordsTab() {
    final items = _filteredSuggestions(_passingChords);

    return _buildSuggestionList(
      intro:
          'Passing Chords finds slash chords like A/C#, D/F#, G/B, and C/E for smoother bass movement.',
      suggestions: items,
      emptyText:
          'No passing chord rule matched yet. The song may already be simple and clean.',
      includeSettings: true,
    );
  }

  Widget _buildColorChordsTab() {
    final suggestions = <ChordSuggestion>[
      if (_worshipCleanMode) ..._cleanModeChords,
      ..._filteredSuggestions(_colorChords),
    ];

    return _buildSuggestionList(
      intro:
          'Color Chords gives add9, sus, and minor 7 options. Worship Clean Mode keeps the main chart readable.',
      suggestions: suggestions,
      emptyText: 'No color chord suggestions found.',
      includeSettings: true,
    );
  }

  Widget _buildSuggestionList({
    required String intro,
    required List<ChordSuggestion> suggestions,
    required String emptyText,
    bool includeSettings = false,
  }) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        _buildHeaderCard(),
        if (includeSettings) _buildSuggestionSettingsCard(),
        _InfoCard(text: intro),
        if (suggestions.isEmpty)
          _EmptyCard(message: emptyText)
        else
          for (final suggestion in suggestions)
            ChordSuggestionCard(
              suggestion: suggestion,
              onCopy: () => _copyText(
                suggestion.copyText,
                'Copied suggestion.',
              ),
              onPreview: () => _previewSuggestion(suggestion),
              onKeepOriginal: _keepOriginal,
            ),
        _SafeApplyCard(onTap: _comingSoonApply),
      ],
    );
  }

  Widget _buildCagedTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        _buildHeaderCard(),
        const _InfoCard(
          text:
              'CAGED helps guitarists find the same chord in different places on the fretboard. Rhythm and lead guitar should not always play the same chord shape.',
        ),
        if (_caged.isEmpty)
          const _EmptyCard(message: 'No CAGED suggestions found.')
        else
          for (final item in _caged)
            CagedCard(
              suggestion: item,
              onCopy: () => _copyText(item.copyText, 'Copied CAGED tip.'),
            ),
      ],
    );
  }

  Widget _buildInstrumentTab(String instrument) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        _buildHeaderCard(),
        _InstrumentIntroCard(instrument: instrument, bpm: widget.song.bpm),
        for (final guide in _arrangement)
          InstrumentGuideCard(
            guide: guide,
            focusInstrument: instrument,
            onCopy: () => _copyText(
              guide.copyText,
              'Copied ${guide.section} guide.',
            ),
          ),
      ],
    );
  }

  Widget _buildLeadTab() {
    final scale = _service.majorScaleNotes(_activeKey);

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        _buildHeaderCard(),
        Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Lead Guitar Notes',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
                const SizedBox(height: 8),
                Text('Use $_activeKey major scale: ${scale.join(' - ')}'),
                const SizedBox(height: 10),
                for (final chord in _analysis.uniqueChords.take(8))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(
                      '$chord chord tones: ${_service.chordTones(chord).join(' - ')}',
                    ),
                  ),
                const SizedBox(height: 8),
                const Text(
                  'Rule: Do not play too much during singing parts. Fill only in spaces between vocal lines.',
                ),
              ],
            ),
          ),
        ),
        for (final guide in _arrangement)
          InstrumentGuideCard(
            guide: guide,
            focusInstrument: 'lead',
            onCopy: () => _copyText(
              guide.copyText,
              'Copied ${guide.section} lead guide.',
            ),
          ),
      ],
    );
  }

  Widget _buildFullBandTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        _buildHeaderCard(),
        const _InfoCard(
          text:
              'Full Band Arrangement shows how rhythm guitar, lead guitar, bass, keyboard, and drums can play together without clashing.',
        ),
        for (final guide in _arrangement)
          InstrumentGuideCard(
            guide: guide,
            focusInstrument: 'full band',
            onCopy: () => _copyText(
              guide.copyText,
              'Copied ${guide.section} full band guide.',
            ),
          ),
      ],
    );
  }

  List<ChordSuggestion> _filteredSuggestions(
      List<ChordSuggestion> suggestions) {
    if (_suggestionLevel == 'Advanced') return suggestions;

    if (_suggestionLevel == 'Simple') {
      return suggestions
          .where((item) => item.difficulty.toLowerCase().contains('beginner'))
          .take(8)
          .toList();
    }

    return suggestions.take(14).toList();
  }

  String _buildSummaryText() {
    final buffer = StringBuffer();

    buffer.writeln('WORSHIP GUITAR ASSIST');
    buffer.writeln(_cleanTitle(widget.song.title));
    buffer.writeln('Key: $_activeKey');
    buffer.writeln('BPM: ${widget.song.bpm}');
    buffer.writeln('Clean Progression: ${_analysis.progressionText}');
    buffer.writeln('');

    if (_betterChords.isNotEmpty) {
      buffer.writeln('BETTER CHORDS');
      for (final item in _betterChords.take(8)) {
        buffer.writeln(
            '- ${item.section ?? 'Song'}: ${item.originalProgression} → ${item.suggestedProgression}');
      }
      buffer.writeln('');
    }

    if (_passingChords.isNotEmpty) {
      buffer.writeln('PASSING CHORDS');
      for (final item in _passingChords.take(8)) {
        buffer.writeln(
            '- ${item.section ?? 'Song'}: ${item.originalProgression} → ${item.suggestedProgression}');
      }
      buffer.writeln('');
    }

    if (_colorChords.isNotEmpty) {
      buffer.writeln('WORSHIP COLOR CHORDS');
      for (final item in _colorChords.take(12)) {
        buffer.writeln(
            '- ${item.originalProgression} → ${item.suggestedProgression}');
      }
      buffer.writeln('');
    }

    buffer.writeln('FULL BAND ARRANGEMENT');
    for (final guide in _arrangement) {
      buffer.writeln(guide.copyText);
      buffer.writeln('');
    }

    return buffer.toString().trim();
  }

  String _cleanTitle(String title) {
    return title.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}

class _HeaderPill extends StatelessWidget {
  const _HeaderPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.info_outline,
              size: 18,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  const _EmptyCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            const Icon(Icons.lightbulb_outline, size: 34),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

class _SafeApplyCard extends StatelessWidget {
  const _SafeApplyCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(top: 2, bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.verified_user_outlined,
                  size: 19,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Text(
                  'Safe Apply Notice',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'This version is preview/copy only. It does not overwrite lyrics, verified chords, or timeline markers.',
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: onTap,
              icon: const Icon(Icons.help_outline),
              label: const Text('Why no Apply yet?'),
            ),
          ],
        ),
      ),
    );
  }
}

class _InstrumentIntroCard extends StatelessWidget {
  const _InstrumentIntroCard({
    required this.instrument,
    required this.bpm,
  });

  final String instrument;
  final int bpm;

  @override
  Widget build(BuildContext context) {
    final title = switch (instrument) {
      'rhythm' => 'Rhythm Guitar Guide',
      'bass' => 'Bass Guitar Guide',
      'keyboard' => 'Keyboard Guide',
      'drums' => 'Drums Guide',
      _ => 'Instrument Guide',
    };

    final text = switch (instrument) {
      'rhythm' => bpm <= 86
          ? 'For slow worship, use light down strums, fingerpicking, or soft builds. Keep space for vocals and lead guitar.'
          : 'For praise songs, keep the strumming steady and locked with drums and bass.',
      'bass' =>
        'Bass should focus on roots, timing, slash-chord bass notes, and locking with the kick drum.',
      'keyboard' =>
        'Keyboard should support harmony with pads, inversions, and simple voicings without fighting guitars.',
      'drums' =>
        'Drums should follow dynamics, support the worship leader, and avoid overpowering the vocals.',
      _ => 'Use simple parts that support the whole band.',
    };

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
            ),
            const SizedBox(height: 6),
            Text(text),
          ],
        ),
      ),
    );
  }
}
