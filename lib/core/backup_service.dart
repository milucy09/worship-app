import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:archive/archive.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/lineup.dart';
import '../models/song.dart';

class BackupPayload {
  const BackupPayload({
    required this.songs,
    required this.lineups,
  });

  final List<WorshipSong> songs;
  final List<WorshipLineup> lineups;
}

class BackupService {
  static const XTypeGroup _backupTypeGroup = XTypeGroup(
    label: 'Worship Team Chords backup',
    extensions: <String>[
      'wtbackup',
      'zip',
    ],
    mimeTypes: <String>[
      'application/zip',
      'application/octet-stream',
    ],
  );

  Future<String> exportBackup({
    required List<WorshipSong> songs,
    required List<WorshipLineup> lineups,
    bool includeAudio = false,
  }) async {
    final archive = Archive();
    final songJson = <Map<String, dynamic>>[];

    for (final song in songs) {
      final json = song.toJson(
        includeLocalAudioPath: false,
      );

      final audioPath = song.audioPath;

      // Audio files can make backups very large and can close/crash the app
      // on phones while ZIP encoding happens in memory. The normal Create
      // Backup action is now lightweight by default: songs + lineups only.
      if (includeAudio && audioPath != null && audioPath.isNotEmpty) {
        final file = File(audioPath);

        if (await file.exists()) {
          final filename = '${song.uid}${p.extension(audioPath)}';

          final archivePath = 'audio/$filename';
          final bytes = await file.readAsBytes();

          archive.addFile(
            ArchiveFile.bytes(
              archivePath,
              bytes,
            ),
          );

          json['backupAudioName'] = filename;
        }
      }

      songJson.add(json);
    }

    final manifest = <String, dynamic>{
      'format': 'worship-team-backup',
      'version': 2,
      'createdAt': DateTime.now().toIso8601String(),
      'includesAudio': includeAudio,
      'songs': songJson,
      'lineups': lineups.map((item) => item.toJson()).toList(),
    };

    final manifestBytes = utf8.encode(
      jsonEncode(manifest),
    );

    archive.addFile(
      ArchiveFile.bytes(
        'manifest.json',
        manifestBytes,
      ),
    );

    final encoded = ZipEncoder().encode(archive);

    final tempDir = await getTemporaryDirectory();

    final timestamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .replaceAll('.', '-');

    final path = p.join(
      tempDir.path,
      'worship_team_backup_$timestamp.wtbackup',
    );

    await File(path).writeAsBytes(encoded);

    await SharePlus.instance.share(
      ShareParams(
        subject: 'Worship Team Chords backup',
        text: includeAudio
            ? 'Backup containing songs, lineups and attached practice audio.'
            : 'Backup containing songs and lineups. Local MP3/audio files are not included to keep the backup safe and lightweight.',
        files: <XFile>[
          XFile(path),
        ],
        sharePositionOrigin: const Rect.fromLTWH(0, 0, 1, 1),
      ),
    );

    return path;
  }

  Future<BackupPayload?> pickAndReadBackup() async {
    final XFile? selectedFile = await openFile(
      acceptedTypeGroups: const <XTypeGroup>[
        _backupTypeGroup,
      ],
    );

    // The user closed the file picker.
    if (selectedFile == null) {
      return null;
    }

    final String path = selectedFile.path;

    if (path.isEmpty) {
      throw StateError(
        'The selected backup did not expose a local path.',
      );
    }

    final bytes = await File(path).readAsBytes();

    final archive = ZipDecoder().decodeBytes(bytes);

    ArchiveFile? manifestFile;

    for (final file in archive) {
      if (file.name == 'manifest.json') {
        manifestFile = file;
        break;
      }
    }

    if (manifestFile == null) {
      throw const FormatException(
        'manifest.json was not found in the backup.',
      );
    }

    final manifest = jsonDecode(
      utf8.decode(manifestFile.content),
    ) as Map<String, dynamic>;

    if (manifest['format'] != 'worship-team-backup') {
      throw const FormatException(
        'This is not a Worship Team Chords backup.',
      );
    }

    final appDir = await getApplicationDocumentsDirectory();

    final audioDir = Directory(
      p.join(appDir.path, 'audio'),
    );

    await audioDir.create(recursive: true);

    final songs = <WorshipSong>[];

    final rawSongs = (manifest['songs'] as List<dynamic>?) ?? const <dynamic>[];

    for (final raw in rawSongs) {
      final json = Map<String, dynamic>.from(
        raw as Map,
      );

      final backupAudioName = json.remove('backupAudioName') as String?;

      if (backupAudioName != null) {
        ArchiveFile? audioEntry;

        for (final entry in archive) {
          if (entry.name == 'audio/$backupAudioName') {
            audioEntry = entry;
            break;
          }
        }

        if (audioEntry != null) {
          final destination = p.join(
            audioDir.path,
            backupAudioName,
          );

          await File(destination).writeAsBytes(
            audioEntry.content,
          );

          json['audioPath'] = destination;
        }
      }

      songs.add(
        WorshipSong.fromJson(json),
      );
    }

    final rawLineups =
        (manifest['lineups'] as List<dynamic>?) ?? const <dynamic>[];

    final lineups = rawLineups
        .map(
          (raw) => WorshipLineup.fromJson(
            Map<String, dynamic>.from(
              raw as Map,
            ),
          ),
        )
        .toList();

    return BackupPayload(
      songs: songs,
      lineups: lineups,
    );
  }
}
