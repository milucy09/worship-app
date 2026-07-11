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
        includeAudio: false,
      );

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Backup created and opened for sharing. MP3/audio files are skipped for safer backup.',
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

      final report = await context.read<AppStore>().mergeImport(
            songs: payload.songs,
            lineups: payload.lineups,
          );

      if (!mounted) {
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(report.summary),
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

    return LayoutBuilder(
      builder: (context, constraints) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
          children: [
            _buildAppearanceCard(context, settings),
            const SizedBox(height: 8),
            _buildBackupCard(context),
            const SizedBox(height: 8),
            _buildOfflineCard(context),
          ],
        );
      },
    );
  }

  Widget _buildAppearanceCard(
    BuildContext context,
    SettingsController settings,
  ) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.palette_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Appearance',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                ),
                Text(
                  '${settings.fontSize.round()}px',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ],
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<ThemeMode>(
              initialValue: settings.themeMode,
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Theme',
                prefixIcon: Icon(Icons.dark_mode_outlined),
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
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(Icons.format_size, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Slider(
                    min: 8,
                    max: 34,
                    divisions: 22,
                    value: settings.fontSize.clamp(8.0, 34.0),
                    onChanged: settings.setFontSize,
                  ),
                ),
              ],
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const Icon(Icons.color_lens_outlined, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final color in _colors)
                        InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () {
                            settings.setChordColor(color);
                          },
                          child: Container(
                            width: 30,
                            height: 30,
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
                            child: settings.chordColor.toARGB32() ==
                                    color.toARGB32()
                                ? const Icon(
                                    Icons.check,
                                    color: Colors.white,
                                    size: 16,
                                  )
                                : null,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            SwitchListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              contentPadding: EdgeInsets.zero,
              title: const Text('Display flat chords (♭)'),
              subtitle: Text(
                settings.preferFlats
                    ? 'Examples: Db, Eb, Gb, Ab, Bb'
                    : 'Currently using sharp chords: C#, D#, F#, G#, A#',
              ),
              value: settings.preferFlats,
              onChanged: settings.setPreferFlats,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBackupCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.backup_outlined),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Backup & Import',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : _exportBackup,
                  icon: const Icon(Icons.ios_share, size: 18),
                  label: const Text('Create backup'),
                ),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _importBackup,
                  icon: const Icon(Icons.restore, size: 18),
                  label: const Text('Import backup'),
                ),
                FilledButton.icon(
                  onPressed: _busy ? null : _openGuitarSongsImporter,
                  icon: const Icon(Icons.library_music, size: 18),
                  label: const Text('.gs3 songs'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'GS3 import filters praise/worship songs, blocks exact duplicates, and marks alternate arrangements for owner review.',
            ),
            if (_busy) ...[
              const SizedBox(height: 10),
              const LinearProgressIndicator(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildOfflineCard(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final store = context.watch<AppStore>();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.offline_bolt_outlined),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Offline-first: songs and lineups stay on this device. Lite Mode keeps startup, imports, and scrolling safer on low-memory phones.',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            SwitchListTile(
              dense: true,
              visualDensity: VisualDensity.compact,
              contentPadding: EdgeInsets.zero,
              title: const Text('Lite Mode for low-memory phones'),
              subtitle: Text(
                settings.lowResourceMode
                    ? 'ON: smaller import batches, safer startup, smoother compact lists.'
                    : 'OFF: normal mode for stronger phones/tablets.',
              ),
              value: settings.lowResourceMode,
              onChanged: settings.setLowResourceMode,
            ),
            if (store.startupWarning != null) ...[
              const SizedBox(height: 6),
              Text(
                store.startupWarning!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.secondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
