import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../core/app_store.dart';
import '../core/audio_file_service.dart';
import '../core/local_audio_match_service.dart';
import '../core/song_content_normalizer.dart';
import '../models/local_audio_match.dart';
import '../models/song.dart';

class SongEditorScreen extends StatefulWidget {
  const SongEditorScreen({super.key, this.song, this.initialArtist});

  final WorshipSong? song;
  final String? initialArtist;

  @override
  State<SongEditorScreen> createState() => _SongEditorScreenState();
}

class _SongEditorScreenState extends State<SongEditorScreen> {
  static const _keys = [
    'C',
    'C#',
    'Db',
    'D',
    'D#',
    'Eb',
    'E',
    'F',
    'F#',
    'Gb',
    'G',
    'G#',
    'Ab',
    'A',
    'A#',
    'Bb',
    'B',
  ];

  final _formKey = GlobalKey<FormState>();
  final _audioService = AudioFileService();
  final _audioMatchService = const LocalAudioMatchService();
  late final TextEditingController _title;
  late final TextEditingController _artist;
  late final TextEditingController _bpm;
  late final TextEditingController _timeSignature;
  late final TextEditingController _tags;
  late final TextEditingController _content;
  late final String _uid;
  late String _key;
  String? _audioPath;
  bool _saving = false;
  bool _findingAudio = false;

  @override
  void initState() {
    super.initState();
    final song = widget.song;
    _uid = song?.uid ?? const Uuid().v4();
    _title = TextEditingController(text: song?.title ?? '');
    _artist = TextEditingController(
      text: song?.artist ?? widget.initialArtist ?? '',
    );
    _bpm = TextEditingController(text: _initialBpmText(song));
    _timeSignature = TextEditingController(
      text: _initialTimeSignatureText(song),
    );
    _tags = TextEditingController(text: song?.tags.join(', ') ?? '');
    _content = TextEditingController(
      text: song?.content ??
          '''[Intro]
{C}  {G/B}  {Am7}  {F}

[Verse 1]
{C}Type the lyrics here
{F}Put chords inside curly braces

[Pre-Chorus]
{Am7}Add the pre-chorus lyrics

[Chorus]
{C}Add the chorus lyrics

[Instrumental]
{C}  {G/B}  {Am7}  {F}

[Bridge]
{F}Add the bridge lyrics

[Outro]
{C}''',
    );
    _key = song?.originalKey ?? 'C';
    _audioPath = song?.audioPath;
  }

  @override
  void dispose() {
    _title.dispose();
    _artist.dispose();
    _bpm.dispose();
    _timeSignature.dispose();
    _tags.dispose();
    _content.dispose();
    super.dispose();
  }

  String _initialBpmText(WorshipSong? song) {
    if (song == null || song.bpm <= 0) return '';
    if (song.bpm == 72 && !_contentHasBpmMetadata(song.content)) return '';
    return song.bpm.toString();
  }

  String _initialTimeSignatureText(WorshipSong? song) {
    if (song == null) return '';
    final value = song.timeSignature.trim();
    if (value.isEmpty) return '';
    if (value == '4/4' && !_contentHasTimeSignatureMetadata(song.content)) {
      return '';
    }
    return value;
  }

  String _canonicalTitle(String value) {
    return SongContentNormalizer.cleanTitle(value)
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
  }

  String _canonicalArtist(String value) {
    final clean =
        value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
    return clean.isEmpty ? 'unknown-ministry' : clean;
  }

  WorshipSong? _sameTitleSameArtistDuplicate({
    required List<WorshipSong> songs,
    required String title,
    required String artist,
  }) {
    final cleanTitle = _canonicalTitle(title);
    final cleanArtist = _canonicalArtist(artist);
    if (cleanTitle.isEmpty) return null;

    for (final song in songs) {
      if (song.uid == _uid) continue;
      if (_canonicalTitle(song.title) == cleanTitle &&
          _canonicalArtist(song.artist) == cleanArtist) {
        return song;
      }
    }

    return null;
  }

  bool _contentHasBpmMetadata(String content) {
    return RegExp(
      r'(^|\n)\s*\[?\s*(bpm|tempo)\s*:\s*\d+',
      caseSensitive: false,
    ).hasMatch(content);
  }

  bool _contentHasTimeSignatureMetadata(String content) {
    return RegExp(
      r'(^|\n)\s*\[?\s*(time\s*signature|meter|time)\s*:\s*\d+\s*/\s*\d+',
      caseSensitive: false,
    ).hasMatch(content);
  }

  Set<String> _sectionsInContent(String content) {
    final sections = <String>{};
    final pattern = RegExp(
      r'^\s*\[?\s*(intro|verse(?:\s*\d+)?|pre[\s-]?chorus|chorus|instrumental|bridge|outro)\s*\]?\s*:?\s*$',
      caseSensitive: false,
      multiLine: true,
    );

    for (final match in pattern.allMatches(content)) {
      final raw = (match.group(1) ?? '').toLowerCase().replaceAll('-', ' ');
      if (raw.startsWith('verse')) {
        sections.add('Verse');
      } else if (raw.startsWith('pre')) {
        sections.add('Pre-Chorus');
      } else if (raw == 'intro') {
        sections.add('Intro');
      } else if (raw == 'chorus') {
        sections.add('Chorus');
      } else if (raw == 'instrumental') {
        sections.add('Instrumental');
      } else if (raw == 'bridge') {
        sections.add('Bridge');
      } else if (raw == 'outro') {
        sections.add('Outro');
      }
    }

    return sections;
  }

  List<String> _missingLyricsSections(String content) {
    final sections = _sectionsInContent(content);
    const expected = [
      'Intro',
      'Verse',
      'Pre-Chorus',
      'Chorus',
      'Instrumental',
      'Bridge',
      'Outro',
    ];
    return expected.where((section) => !sections.contains(section)).toList();
  }

  Future<bool> _confirmIncompleteLyricsIfNeeded() async {
    final missing = _missingLyricsSections(_content.text);
    if (missing.isEmpty) return true;

    final result = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Lyrics sections incomplete'),
          content: Text(
            "This song is missing: ${missing.join(', ')}.\n\n"
            'Expected sections: Intro, Verse, Pre-Chorus, Chorus, Instrumental, Bridge, Outro.\n\n'
            'Save anyway?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Review'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Save anyway'),
            ),
          ],
        );
      },
    );

    return result == true;
  }

  Future<void> _pickAudio() async {
    try {
      final path = await _audioService.pickAndStoreMp3(_uid);
      if (path == null || !mounted) return;
      setState(() => _audioPath = path);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to attach audio: $error')),
      );
    }
  }

  Future<void> _findLocalAudio() async {
    final title = _title.text.trim();

    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter the song title first.')),
      );
      return;
    }

    setState(() => _findingAudio = true);

    try {
      final now = DateTime.now();
      final draftSong = WorshipSong(
        uid: _uid,
        title: title,
        artist: _artist.text.trim(),
        originalKey: _key,
        bpm: int.tryParse(_bpm.text.trim()) ?? 0,
        timeSignature: _timeSignature.text.trim(),
        content: _content.text.trimRight(),
        tags: _tags.text
            .split(',')
            .map((item) => item.trim())
            .where((item) => item.isNotEmpty)
            .toSet()
            .toList(),
        audioPath: _audioPath,
        createdAt: widget.song?.createdAt ?? now,
        updatedAt: now,
      );

      final matches = await _audioMatchService.findMatchesForSong(draftSong);

      if (!mounted) return;

      if (matches.isEmpty) {
        await _showNoLocalAudioDialog(draftSong);
        return;
      }

      final selected = await _showMatchDialog(
        song: draftSong,
        matches: matches,
      );

      if (selected == null || !mounted) return;

      setState(() {
        _audioPath = selected.path;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Attached ${selected.fileName}.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to find local audio: $error')),
      );
    } finally {
      if (mounted) setState(() => _findingAudio = false);
    }
  }

  Future<LocalAudioMatch?> _showMatchDialog({
    required WorshipSong song,
    required List<LocalAudioMatch> matches,
  }) {
    return showDialog<LocalAudioMatch>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Attach local audio?'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(song.title),
                const SizedBox(height: 8),
                const Text('Choose the correct local MP3/audio file.'),
                const SizedBox(height: 12),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: matches.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final match = matches[index];
                      return ListTile(
                        leading: const Icon(Icons.audio_file),
                        title: Text(
                          match.fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text('${match.scoreLabel} • ${match.reason}'),
                        onTap: () => Navigator.pop(context, match),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _showNoLocalAudioDialog(WorshipSong song) {
    final searchUri = _audioMatchService.buildLegalSearchUri(song);

    return showDialog<void>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('No local audio found'),
          content: SelectableText(
            'No exact full-title MP3/audio match was found on this device.\n\n'
            'For safety, the app rejects partial matches like Beautiful → Beautiful Saviour. '
            'Rename the correct file to match the full song title, or attach it manually after checking.\n\n'
            'Legal search link:\n$searchUri',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final title = _title.text.trim();
    final artist = _artist.text.trim();
    final duplicate = _sameTitleSameArtistDuplicate(
      songs: context.read<AppStore>().songs,
      title: title,
      artist: artist,
    );

    if (duplicate != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            "Duplicate found: ${duplicate.title} — ${duplicate.artist.trim().isEmpty ? 'Unknown ministry' : duplicate.artist}. Same title with different artist/ministry is allowed.",
          ),
        ),
      );
      return;
    }

    final canSave = await _confirmIncompleteLyricsIfNeeded();
    if (!canSave || !mounted) return;

    setState(() => _saving = true);

    try {
      final now = DateTime.now();
      final existing = widget.song;
      final song = WorshipSong(
        uid: _uid,
        title: title,
        artist: artist,
        originalKey: _key,
        bpm: int.tryParse(_bpm.text.trim()) ?? 0,
        timeSignature: _timeSignature.text.trim(),
        content: _content.text.trimRight(),
        tags: _tags.text
            .split(',')
            .map((item) => item.trim())
            .where((item) => item.isNotEmpty)
            .toSet()
            .toList(),
        audioPath: _audioPath,
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,
      );
      await context.read<AppStore>().saveSong(song);
      if (!mounted) return;
      Navigator.of(context).pop(song);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Unable to save song: $error')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.song == null ? 'Add Song' : 'Edit Song'),
        actions: [
          TextButton.icon(
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save),
            label: const Text('Save'),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            TextFormField(
              controller: _title,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Song title',
                prefixIcon: Icon(Icons.music_note),
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter the song title.'
                  : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _artist,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Artist / ministry',
                prefixIcon: Icon(Icons.person_outline),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _key,
                    decoration:
                        const InputDecoration(labelText: 'Original key'),
                    items: _keys
                        .map((key) =>
                            DropdownMenuItem(value: key, child: Text(key)))
                        .toList(),
                    onChanged: (value) => setState(() => _key = value ?? _key),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _bpm,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'BPM',
                      hintText: 'Blank until verified',
                    ),
                    validator: (value) {
                      final clean = (value ?? '').trim();
                      if (clean.isEmpty) return null;
                      final bpm = int.tryParse(clean);
                      if (bpm == null || bpm < 20 || bpm > 300) return '20–300';
                      return null;
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _timeSignature,
                    decoration: const InputDecoration(
                      labelText: 'Time',
                      hintText: 'Blank until verified',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _tags,
              decoration: const InputDecoration(
                labelText: 'Tags',
                hintText: 'praise, worship, communion',
                prefixIcon: Icon(Icons.sell_outlined),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('Practice track',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text(
                      _audioPath == null
                          ? 'No MP3/audio attached'
                          : p.basename(_audioPath!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: _pickAudio,
                          icon: const Icon(Icons.audio_file),
                          label: Text(_audioPath == null
                              ? 'Attach MP3'
                              : 'Replace audio'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: _findingAudio ? null : _findLocalAudio,
                          icon: _findingAudio
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.manage_search),
                          label: const Text('Find local audio'),
                        ),
                        if (_audioPath != null)
                          TextButton.icon(
                            onPressed: () => setState(() => _audioPath = null),
                            icon: const Icon(Icons.remove_circle_outline),
                            label: const Text('Remove'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Lyrics and chords',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            const Text(
              'Use [Verse], [Chorus], [Bridge], etc. for sections. Put chords in {curly braces}, for example {G}, {Em7}, or {D/F#}.',
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _content,
              minLines: 20,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              style: const TextStyle(fontFamily: 'monospace'),
              decoration: const InputDecoration(
                alignLabelWithHint: true,
                hintText: '[Verse 1]\n{G}Lyrics here...',
              ),
              validator: (value) => value == null || value.trim().isEmpty
                  ? 'Enter lyrics and chords.'
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
