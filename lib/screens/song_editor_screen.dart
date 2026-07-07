import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../core/app_store.dart';
import '../core/audio_file_service.dart';
import '../core/song_content_normalizer.dart';
import '../models/song.dart';

class SongEditorScreen extends StatefulWidget {
  const SongEditorScreen({
    super.key,
    this.song,
  });

  final WorshipSong? song;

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

  @override
  void initState() {
    super.initState();

    final song = widget.song;

    _uid = song?.uid ?? const Uuid().v4();

    _title = TextEditingController(
      text: song == null ? '' : SongContentNormalizer.cleanTitle(song.title),
    );

    _artist = TextEditingController(
      text: song?.artist ?? '',
    );

    _bpm = TextEditingController(
      text: (song?.bpm ?? 72).toString(),
    );

    _timeSignature = TextEditingController(
      text: song?.timeSignature ?? '4/4',
    );

    _tags = TextEditingController(
      text: song?.tags.join(', ') ?? '',
    );

    _content = TextEditingController(
      text: song == null
          ? '''[Intro]
{C}  {G/B}  {Am7}  {F}

[Verse 1]
{C}Type or paste lyrics here
{F}The app can auto-detect chord lines

[Pre-Chorus]
{Am7}Add the pre-chorus lyrics

[Chorus]
{C}Add the chorus lyrics

[Bridge]
{F}Add the bridge lyrics

[Outro]
{C}'''
          : SongContentNormalizer.normalize(
              song.content,
              songTitle: song.title,
              artist: song.artist,
            ),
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

  Future<void> _pickAudio() async {
    try {
      final path = await _audioService.pickAndStoreMp3(_uid);

      if (path == null || !mounted) {
        return;
      }

      setState(() {
        _audioPath = path;
      });
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to attach audio: $error'),
        ),
      );
    }
  }

  void _analyzeAndClean({
    bool showMessage = true,
  }) {
    final analysis = SongContentNormalizer.analyze(_content.text);

    final currentTitle = _title.text.trim();
    final currentArtist = _artist.text.trim();

    final nextTitle = currentTitle.isEmpty || currentTitle == 'Untitled Song'
        ? SongContentNormalizer.cleanTitle(analysis.title ?? currentTitle)
        : SongContentNormalizer.cleanTitle(currentTitle);

    final nextArtist = currentArtist.isEmpty
        ? (analysis.artist ?? currentArtist).trim()
        : currentArtist;

    final shouldUseDetectedKey = analysis.originalKey != null &&
        analysis.originalKey!.trim().isNotEmpty &&
        (widget.song == null || _key == 'C');

    final cleanedContent = SongContentNormalizer.normalize(
      _content.text,
      songTitle: nextTitle,
      artist: nextArtist,
    );

    setState(() {
      if (nextTitle.trim().isNotEmpty && nextTitle.trim() != 'Untitled Song') {
        _title.text = nextTitle.trim();
      }

      if (nextArtist.trim().isNotEmpty) {
        _artist.text = nextArtist.trim();
      }

      if (shouldUseDetectedKey && _keys.contains(analysis.originalKey)) {
        _key = analysis.originalKey!;
      }

      _content.text = cleanedContent;
      _content.selection = TextSelection.fromPosition(
        TextPosition(
          offset: _content.text.length,
        ),
      );
    });

    if (showMessage && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Song analyzed and cleaned.'),
        ),
      );
    }
  }

  Future<void> _save() async {
    _analyzeAndClean(showMessage: false);

    if (!_formKey.currentState!.validate()) {
      return;
    }

    setState(() {
      _saving = true;
    });

    try {
      final now = DateTime.now();
      final existing = widget.song;

      final cleanTitle = SongContentNormalizer.cleanTitle(
        _title.text.trim(),
      );

      final cleanArtist = _artist.text.trim();

      final song = WorshipSong(
        uid: _uid,
        title: cleanTitle,
        artist: cleanArtist,
        originalKey: _key,
        bpm: int.tryParse(_bpm.text.trim()) ?? 72,
        timeSignature: _timeSignature.text.trim().isEmpty
            ? '4/4'
            : _timeSignature.text.trim(),
        content: SongContentNormalizer.normalize(
          _content.text,
          songTitle: cleanTitle,
          artist: cleanArtist,
        ),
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

      if (!mounted) {
        return;
      }

      Navigator.of(context).pop(song);
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Unable to save song: $error'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.song != null;

    return Scaffold(
      appBar: AppBar(
        title: Text(isEditing ? 'Edit Song' : 'Add Song'),
        actions: [
          IconButton(
            tooltip: 'Analyze / clean lyrics',
            onPressed: _saving
                ? null
                : () {
                    _analyzeAndClean();
                  },
            icon: const Icon(Icons.auto_fix_high),
          ),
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
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Enter the song title.';
                }

                return null;
              },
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
                    initialValue: _key,
                    decoration: const InputDecoration(
                      labelText: 'Original key',
                    ),
                    items: _keys
                        .map(
                          (key) => DropdownMenuItem(
                            value: key,
                            child: Text(key),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      setState(() {
                        _key = value ?? _key;
                      });
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    controller: _bpm,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'BPM',
                    ),
                    validator: (value) {
                      final bpm = int.tryParse(value ?? '');

                      if (bpm == null || bpm < 20 || bpm > 300) {
                        return '20–300';
                      }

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
                    Text(
                      'Practice track',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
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
                          label: Text(
                            _audioPath == null ? 'Attach MP3' : 'Replace audio',
                          ),
                        ),
                        if (_audioPath != null)
                          TextButton.icon(
                            onPressed: () {
                              setState(() {
                                _audioPath = null;
                              });
                            },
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
            Row(
              children: [
                Text(
                  'Lyrics and chords',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: _saving
                      ? null
                      : () {
                          _analyzeAndClean();
                        },
                  icon: const Icon(Icons.auto_fix_high),
                  label: const Text('Clean'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Paste raw lyrics/chords. The app can auto-detect Intro, Verse, Pre-Chorus, Chorus, Bridge, Refrain, Instrumental, Outro, and chord-only lines.',
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _content,
              minLines: 20,
              maxLines: null,
              keyboardType: TextInputType.multiline,
              style: const TextStyle(
                fontFamily: 'monospace',
              ),
              decoration: const InputDecoration(
                alignLabelWithHint: true,
                hintText:
                    'Paste here:\nWala Kang Katulad Chords by Musikatha\nKey: D\n\nVerse\nD        A\nAwitin ko man...',
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Enter lyrics and chords.';
                }

                return null;
              },
            ),
          ],
        ),
      ),
    );
  }
}
