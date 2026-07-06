import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_store.dart';
import '../core/backup_service.dart';
import '../core/settings_controller.dart';
import 'guitar_songs_import_screen.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final BackupService _backupService = BackupService();

  bool _busy = false;

  static const List<Color> _colors = [
    Color(0xFF8B5CF6),
    Color(0xFF2563EB),
    Color(0xFFDC2626),
    Color(0xFF059669),
    Color(0xFFD97706),
    Color(0xFFDB2777),
  ];

  Future<void> _exportBackup() async {
    setState(() {
      _busy = true;
    });

    try {
      final store = context.read<AppStore>();

      await _backupService.exportBackup(
        songs: store.songs,
        lineups: store.lineups,
      );

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Backup created and opened for sharing.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Backup failed: $error'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _importBackup() async {
    setState(() {
      _busy = true;
    });

    try {
      final payload = await _backupService.pickAndReadBackup();

      if (payload == null || !mounted) {
        return;
      }

      await context.read<AppStore>().mergeImport(
            songs: payload.songs,
            lineups: payload.lineups,
          );

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Imported ${payload.songs.length} songs and '
            '${payload.lineups.length} lineups.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Import failed: $error'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _openGuitarSongsImporter() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const GuitarSongsImportScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        16,
        8,
        16,
        32,
      ),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Appearance',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 14),
                DropdownButtonFormField<ThemeMode>(
                  initialValue: settings.themeMode,
                  decoration: const InputDecoration(
                    labelText: 'Theme',
                    prefixIcon: Icon(Icons.palette_outlined),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: ThemeMode.system,
                      child: Text('Follow system'),
                    ),
                    DropdownMenuItem(
                      value: ThemeMode.light,
                      child: Text('Light'),
                    ),
                    DropdownMenuItem(
                      value: ThemeMode.dark,
                      child: Text('Dark'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      settings.setThemeMode(value);
                    }
                  },
                ),
                const SizedBox(height: 18),
                Text(
                  'Lyrics font size: '
                  '${settings.fontSize.round()}',
                ),
                Slider(
                  min: 8,
                  max: 34,
                  divisions: 22,
                  value: settings.fontSize.clamp(8.0, 34.0),
                  onChanged: settings.setFontSize,
                ),
                const SizedBox(height: 8),
                const Text('Chord text color'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final color in _colors)
                      InkWell(
                        borderRadius: BorderRadius.circular(30),
                        onTap: () {
                          settings.setChordColor(color);
                        },
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: settings.chordColor.toARGB32() ==
                                      color.toARGB32()
                                  ? Theme.of(context).colorScheme.onSurface
                                  : Colors.transparent,
                              width: 3,
                            ),
                          ),
                          child:
                              settings.chordColor.toARGB32() == color.toARGB32()
                                  ? const Icon(
                                      Icons.check,
                                      color: Colors.white,
                                    )
                                  : null,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Display flat chords (♭)',
                  ),
                  subtitle: Text(
                    settings.preferFlats
                        ? 'Examples: Db, Eb, Gb, Ab, Bb'
                        : 'Currently displaying sharp '
                            'chords: C#, D#, F#, G#, A#',
                  ),
                  value: settings.preferFlats,
                  onChanged: settings.setPreferFlats,
                ),
              ],
            ),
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
                  'Backup & Import',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                const Text(
                  'The full Worship Team backup includes '
                  'songs, lyrics, chords, lineups, leaders, '
                  'live keys, and attached MP3/audio files.',
                ),
                const SizedBox(height: 14),
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : _exportBackup,
                  icon: const Icon(Icons.backup_outlined),
                  label: const Text(
                    'Create and share backup',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _importBackup,
                  icon: const Icon(Icons.restore),
                  label: const Text(
                    'Import Worship Team backup',
                  ),
                ),
                const SizedBox(height: 18),
                const Divider(),
                const SizedBox(height: 10),
                Text(
                  'External song importer',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                const Text(
                  'Import selected Praise and Worship songs '
                  'from a Guitar Songs .gs3 backup. '
                  'High-confidence worship songs will be '
                  'automatically selected for review.',
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _busy ? null : _openGuitarSongsImporter,
                  icon: const Icon(Icons.library_music),
                  label: const Text(
                    'Import Guitar Songs backup (.gs3)',
                  ),
                ),
                if (_busy) ...[
                  const SizedBox(height: 14),
                  const LinearProgressIndicator(),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Offline-first',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
                SizedBox(height: 6),
                Text(
                  'Songs and lineups are stored locally. '
                  'QR sharing works device-to-device, and '
                  'no account or internet connection is '
                  'required for the core worship-team '
                  'features.',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
