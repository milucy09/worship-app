import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:permission_handler/permission_handler.dart';

import '../models/local_audio_match.dart';
import '../models/song.dart';

class LocalAudioMatchService {
  const LocalAudioMatchService();

  static const Set<String> _audioExtensions = <String>{
    '.mp3',
    '.m4a',
    '.aac',
    '.wav',
    '.flac',
    '.ogg',
    '.opus',
  };

  Future<List<LocalAudioMatch>> findMatchesForSong(
    WorshipSong song, {
    int limit = 8,
  }) async {
    final title = song.title.trim();
    final artist = song.artist.trim();

    if (title.isEmpty) return <LocalAudioMatch>[];

    await _requestAudioPermissionIfNeeded();

    final roots = await _candidateRoots();
    final files = <File>[];

    for (final root in roots) {
      if (!await root.exists()) continue;
      await for (final file in _walkAudioFiles(root)) {
        files.add(file);
        if (files.length >= 1600) break;
      }
      if (files.length >= 1600) break;
    }

    final matches = <LocalAudioMatch>[];

    for (final file in files) {
      final stat = await _safeStat(file);
      final name = _baseName(file.path);
      final score = _scoreFileName(
        fileName: name,
        title: title,
        artist: artist,
      );

      if (score < 0.42) continue;

      matches.add(
        LocalAudioMatch(
          path: file.path,
          fileName: name,
          score: score,
          reason: _reasonForScore(score),
          sizeBytes: stat?.size ?? 0,
          modifiedAt: stat?.modified,
        ),
      );
    }

    matches.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      return a.fileName.compareTo(b.fileName);
    });

    return matches.take(limit).toList();
  }

  Future<LocalAudioMatch?> bestMatchForSong(WorshipSong song) async {
    final matches = await findMatchesForSong(song, limit: 1);
    if (matches.isEmpty) return null;
    final match = matches.first;
    if (!match.isPossibleMatch) return null;
    return match;
  }

  Uri buildLegalSearchUri(WorshipSong song) {
    final query = [
      song.title.trim(),
      if (song.artist.trim().isNotEmpty) song.artist.trim(),
      'official audio',
    ].where((item) => item.isNotEmpty).join(' ');

    return Uri.https('www.google.com', '/search', <String, String>{
      'q': query,
    });
  }

  Future<void> _requestAudioPermissionIfNeeded() async {
    if (!Platform.isAndroid) return;

    try {
      final audioStatus = await Permission.audio.request();
      if (audioStatus.isGranted || audioStatus.isLimited) return;
      await Permission.storage.request();
    } catch (_) {
      // Some Android/permission_handler combinations may not expose all media
      // permissions. The scanner still tries app-readable folders below.
    }
  }

  Future<List<Directory>> _candidateRoots() async {
    final roots = <String>{};

    if (Platform.isAndroid) {
      roots.addAll(<String>{
        '/storage/emulated/0/Music',
        '/storage/emulated/0/Download',
        '/storage/emulated/0/Downloads',
        '/storage/emulated/0/Documents',
        '/storage/emulated/0/Recordings',
        '/sdcard/Music',
        '/sdcard/Download',
        '/sdcard/Downloads',
      });
    } else if (Platform.isWindows) {
      final profile = Platform.environment['USERPROFILE'];
      if (profile != null && profile.trim().isNotEmpty) {
        roots.addAll(<String>{
          '$profile\\Music',
          '$profile\\Downloads',
          '$profile\\Documents',
        });
      }
    } else if (Platform.isMacOS || Platform.isLinux) {
      final home = Platform.environment['HOME'];
      if (home != null && home.trim().isNotEmpty) {
        roots.addAll(<String>{
          '$home/Music',
          '$home/Downloads',
          '$home/Documents',
        });
      }
    }

    return roots.map(Directory.new).toList();
  }

  Stream<File> _walkAudioFiles(Directory root) async* {
    final queue = <Directory>[root];
    var visited = 0;

    while (queue.isNotEmpty && visited < 280) {
      final current = queue.removeAt(0);
      visited++;

      Stream<FileSystemEntity> listing;
      try {
        listing = current.list(followLinks: false);
      } catch (_) {
        continue;
      }

      await for (final entity in listing) {
        if (entity is File) {
          if (_isAudioFile(entity.path)) yield entity;
        } else if (entity is Directory) {
          final name = _baseName(entity.path).toLowerCase();
          if (_shouldSkipDirectory(name)) continue;
          queue.add(entity);
        }
      }
    }
  }

  bool _isAudioFile(String path) {
    final lower = path.toLowerCase();
    return _audioExtensions.any(lower.endsWith);
  }

  bool _shouldSkipDirectory(String name) {
    return name.startsWith('.') ||
        name == 'android' ||
        name == 'data' ||
        name == 'obb' ||
        name == 'cache' ||
        name == 'thumbnails';
  }

  Future<FileStat?> _safeStat(File file) async {
    try {
      return await file.stat();
    } catch (_) {
      return null;
    }
  }

  double _scoreFileName({
    required String fileName,
    required String title,
    required String artist,
  }) {
    final nameNoExt = _removeExtension(fileName);
    final nameTokens = _tokens(nameNoExt);
    final titleTokens = _tokens(title);
    final artistTokens = _tokens(artist);

    if (titleTokens.isEmpty) return 0;

    final titleCoverage = _coverage(titleTokens, nameTokens);
    final nameCoverage = _coverage(nameTokens, {...titleTokens, ...artistTokens});
    final artistBonus = artistTokens.isEmpty ? 0.0 : _coverage(artistTokens, nameTokens) * 0.14;
    final compactTitle = _compact(title);
    final compactName = _compact(nameNoExt);
    final containsBonus = compactTitle.isNotEmpty && compactName.contains(compactTitle) ? 0.18 : 0.0;
    final editBonus = 0.16 * (1.0 - _normalizedEditDistance(compactTitle, compactName));

    final score = titleCoverage * 0.56 +
        nameCoverage * 0.14 +
        artistBonus +
        containsBonus +
        editBonus;

    return score.clamp(0.0, 1.0).toDouble();
  }

  String _reasonForScore(double score) {
    if (score >= 0.88) return 'Very strong title match';
    if (score >= 0.76) return 'Strong title match';
    if (score >= 0.60) return 'Possible title match';
    return 'Weak possible match';
  }

  Set<String> _tokens(String value) {
    final normalized = value
        .toLowerCase()
        .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ')
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();

    if (normalized.isEmpty) return <String>{};

    const stop = <String>{
      'the',
      'a',
      'an',
      'and',
      'or',
      'of',
      'official',
      'audio',
      'lyrics',
      'lyric',
      'video',
      'live',
      'mp3',
      'music',
      'worship',
      'remastered',
    };

    return normalized
        .split(RegExp(r'\s+'))
        .where((token) => token.length > 1)
        .where((token) => !stop.contains(token))
        .toSet();
  }

  double _coverage(Set<String> requiredTokens, Set<String> candidateTokens) {
    if (requiredTokens.isEmpty) return 0;
    var hits = 0;
    for (final token in requiredTokens) {
      if (candidateTokens.contains(token)) hits++;
    }
    return hits / requiredTokens.length;
  }

  String _compact(String value) {
    return value
        .toLowerCase()
        .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), '');
  }

  double _normalizedEditDistance(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 1.0;
    final longer = math.max(a.length, b.length);
    if (longer == 0) return 0.0;
    return _levenshtein(a, b) / longer;
  }

  int _levenshtein(String a, String b) {
    final rows = a.length + 1;
    final cols = b.length + 1;
    final dp = List.generate(rows, (_) => List<int>.filled(cols, 0));

    for (var i = 0; i < rows; i++) dp[i][0] = i;
    for (var j = 0; j < cols; j++) dp[0][j] = j;

    for (var i = 1; i < rows; i++) {
      for (var j = 1; j < cols; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        dp[i][j] = math.min(
          math.min(dp[i - 1][j] + 1, dp[i][j - 1] + 1),
          dp[i - 1][j - 1] + cost,
        );
      }
    }

    return dp[a.length][b.length];
  }

  String _removeExtension(String fileName) {
    final index = fileName.lastIndexOf('.');
    if (index <= 0) return fileName;
    return fileName.substring(0, index);
  }

  String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final index = normalized.lastIndexOf('/');
    if (index < 0) return normalized;
    return normalized.substring(index + 1);
  }
}
