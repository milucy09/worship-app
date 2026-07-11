import 'dart:async';
import 'dart:io';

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

  /// Strict validator used by Auto Attach and Chord Timeline.
  ///
  /// It intentionally rejects partial first-word matches. Example:
  /// Song title: "Beautiful" and file: "Beautiful Saviour - Hillsong.mp3"
  /// will be rejected because the full title segment is not exactly Beautiful.
  bool isStrictAudioFileMatch(WorshipSong song, String path) {
    if (path.trim().isEmpty) return false;
    final score = _scoreFileName(
      fileName: _baseName(path),
      title: song.title,
      artist: song.artist,
    );
    return score >= 0.90;
  }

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
        if (files.length >= 2000) break;
      }
      if (files.length >= 2000) break;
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

      // Strict mode: do not show first-word or loose fuzzy matches.
      if (score < 0.90) continue;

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

    // Auto attach must be near-certain.
    if (match.score < 0.94) return null;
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

    while (queue.isNotEmpty && visited < 320) {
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
    final match = _strictAudioNameMatch(
      fileName: fileName,
      title: title,
      artist: artist,
    );

    if (!match.titleMatches) return 0.0;

    final artistName = _normalizeWords(artist);
    if (artistName.isEmpty) {
      return match.hasExtraWords ? 0.92 : 0.96;
    }

    if (match.artistMatches) return 1.0;

    // Exact song title with no artist in filename is still acceptable for manual
    // attach, but not preferred over title+artist matches.
    if (!match.hasCandidateArtistInfo && !match.hasExtraWords) return 0.94;

    // If the file has another artist/ministry text and it does not match the
    // song artist, reject it. This prevents wrong attachments.
    return 0.0;
  }

  _StrictAudioNameMatch _strictAudioNameMatch({
    required String fileName,
    required String title,
    required String artist,
  }) {
    final base = _removeExtension(fileName);
    final normalizedTitle = _normalizeWords(title);
    final normalizedArtist = _normalizeWords(artist);
    final normalizedBase = _normalizeWords(base);

    if (normalizedTitle.isEmpty || normalizedBase.isEmpty) {
      return const _StrictAudioNameMatch();
    }

    if (normalizedBase == normalizedTitle) {
      return const _StrictAudioNameMatch(
        titleMatches: true,
      );
    }

    if (normalizedArtist.isNotEmpty) {
      if (normalizedBase == '$normalizedTitle $normalizedArtist') {
        return const _StrictAudioNameMatch(
          titleMatches: true,
          artistMatches: true,
          hasCandidateArtistInfo: true,
        );
      }
      if (normalizedBase == '$normalizedArtist $normalizedTitle') {
        return const _StrictAudioNameMatch(
          titleMatches: true,
          artistMatches: true,
          hasCandidateArtistInfo: true,
        );
      }
    }

    final segments = _splitTitleArtistSegments(base);
    final normalizedSegments = segments
        .map(_normalizeWords)
        .where((segment) => segment.isNotEmpty)
        .toList();

    if (normalizedSegments.isEmpty) {
      return const _StrictAudioNameMatch();
    }

    if (normalizedSegments.first == normalizedTitle) {
      final rest = normalizedSegments.skip(1).join(' ').trim();
      return _StrictAudioNameMatch(
        titleMatches: true,
        artistMatches: normalizedArtist.isNotEmpty &&
            rest.isNotEmpty &&
            _artistSegmentMatches(rest, normalizedArtist),
        hasCandidateArtistInfo: rest.isNotEmpty,
        hasExtraWords: rest.isNotEmpty,
      );
    }

    if (normalizedArtist.isNotEmpty && normalizedSegments.length >= 2) {
      final firstLooksLikeArtist = _artistSegmentMatches(
        normalizedSegments.first,
        normalizedArtist,
      );
      final secondLooksLikeTitle = normalizedSegments[1] == normalizedTitle;

      if (firstLooksLikeArtist && secondLooksLikeTitle) {
        return const _StrictAudioNameMatch(
          titleMatches: true,
          artistMatches: true,
          hasCandidateArtistInfo: true,
          hasExtraWords: true,
        );
      }
    }

    return const _StrictAudioNameMatch();
  }

  bool _artistSegmentMatches(String candidate, String artist) {
    if (candidate == artist) return true;
    final candidateTokens =
        candidate.split(' ').where((item) => item.isNotEmpty).toSet();
    final artistTokens =
        artist.split(' ').where((item) => item.isNotEmpty).toSet();
    if (artistTokens.isEmpty) return false;
    var hits = 0;
    for (final token in artistTokens) {
      if (candidateTokens.contains(token)) hits++;
    }
    return hits / artistTokens.length >= 0.75;
  }

  List<String> _splitTitleArtistSegments(String base) {
    return base
        .split(RegExp(r'\s+[-–—]\s+|\s+\|\s+|\s+by\s+', caseSensitive: false))
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList();
  }

  String _reasonForScore(double score) {
    if (score >= 0.99) return 'Exact full title and artist/ministry match';
    if (score >= 0.94) return 'Exact full title match';
    if (score >= 0.90) return 'Exact title match, please confirm';
    return 'Rejected loose match';
  }

  String _normalizeWords(String value) {
    var working = value.toLowerCase();

    // Keep contents inside parentheses/brackets, but remove the symbols.
    working = working
        .replaceAll('&', ' and ')
        .replaceAll(RegExp(r'[\[\](){}]'), ' ')
        .replaceAllMapped(
          RegExp(r'(\d),(\d)'),
          (match) => '${match.group(1)}${match.group(2)}',
        )
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();

    if (working.isEmpty) return '';

    const noisyTokens = <String>{
      'official',
      'audio',
      'lyrics',
      'lyric',
      'video',
      'mp3',
      'hq',
      'hd',
      'remastered',
      'cover',
    };

    final tokens = working
        .split(RegExp(r'\s+'))
        .where((token) => token.isNotEmpty)
        .where((token) => !noisyTokens.contains(token))
        .toList();

    return tokens.join(' ');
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

class _StrictAudioNameMatch {
  const _StrictAudioNameMatch({
    this.titleMatches = false,
    this.artistMatches = false,
    this.hasCandidateArtistInfo = false,
    this.hasExtraWords = false,
  });

  final bool titleMatches;
  final bool artistMatches;
  final bool hasCandidateArtistInfo;
  final bool hasExtraWords;
}
