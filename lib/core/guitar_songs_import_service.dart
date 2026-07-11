import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/song.dart';
import 'song_content_normalizer.dart';
import 'worship_song_quality_service.dart';

class GuitarSongsImportItem {
  GuitarSongsImportItem({
    required this.song,
    required this.score,
    required this.reasons,
    required this.isFavorite,
    required this.isSelected,
  });

  final WorshipSong song;
  final int score;
  final List<String> reasons;
  final bool isFavorite;

  bool isSelected;

  bool get isHighConfidence => score >= 10;

  bool get needsReview => score >= 6 && score < 10;
}

class GuitarSongsScanResult {
  const GuitarSongsScanResult({
    required this.fileName,
    required this.totalSongs,
    required this.items,
  });

  final String fileName;
  final int totalSongs;
  final List<GuitarSongsImportItem> items;

  int get highConfidenceCount =>
      items.where((item) => item.isHighConfidence).length;

  int get needsReviewCount => items.where((item) => item.needsReview).length;

  int get selectedCount => items.where((item) => item.isSelected).length;
}

class GuitarSongsImportService {
  static const int _scanBatchSize = 35;
  static const int _retainedPreviewLimit = 900;

  static const XTypeGroup _gs3TypeGroup = XTypeGroup(
    label: 'Guitar Songs backup',
    extensions: <String>['gs3'],
    mimeTypes: <String>[
      'application/gzip',
      'application/octet-stream',
    ],
  );

  static const List<int> _sqliteHeader = <int>[
    0x53, // S
    0x51, // Q
    0x4C, // L
    0x69, // i
    0x74, // t
    0x65, // e
    0x20, // space
    0x66, // f
    0x6F, // o
    0x72, // r
    0x6D, // m
    0x61, // a
    0x74, // t
    0x20, // space
    0x33, // 3
    0x00,
  ];

  Future<GuitarSongsScanResult?> pickAndScan({
    void Function(int scanned, int total)? onProgress,
    bool Function()? shouldCancel,
  }) async {
    final XFile? selectedFile = await openFile(
      acceptedTypeGroups: const <XTypeGroup>[
        _gs3TypeGroup,
      ],
    );

    if (selectedFile == null) {
      return null;
    }

    if (selectedFile.path.isEmpty) {
      throw StateError(
        'The selected .gs3 file did not provide a usable path.',
      );
    }

    return scanFile(
      selectedFile.path,
      fileName: selectedFile.name,
      onProgress: onProgress,
      shouldCancel: shouldCancel,
    );
  }

  Future<GuitarSongsScanResult> scanFile(
    String gs3Path, {
    required String fileName,
    void Function(int scanned, int total)? onProgress,
    bool Function()? shouldCancel,
  }) async {
    final sourceFile = File(gs3Path);

    if (!await sourceFile.exists()) {
      throw StateError(
        'The selected Guitar Songs backup was not found.',
      );
    }

    final extractedDatabase = await _extractDatabase(
      sourceFile,
    );

    Database? database;

    try {
      database = await openReadOnlyDatabase(
        extractedDatabase.path,
        singleInstance: false,
      );

      await _validateDatabase(database);

      final countRows = await database.rawQuery('''
        SELECT COUNT(*) AS total
        FROM GS_SONGS2
        WHERE COALESCE(song_hidden, 0) = 0
      ''');

      final int totalSongs = Sqflite.firstIntValue(countRows) ?? 0;

      final items = <GuitarSongsImportItem>[];

      var offset = 0;
      var scanned = 0;

      while (offset < totalSongs) {
        if (shouldCancel?.call() == true) {
          break;
        }
        final rows = await database.rawQuery(
          '''
          SELECT
            s.song_guid_lo_id,
            s.song_guid_hi_id,
            s.song_name,
            s.text,
            s.comments,
            s.song_notation,
            COALESCE(
              GROUP_CONCAT(DISTINCT a.author_name),
              ''
            ) AS author_name,
            MAX(
              COALESCE(e.se_is_fav, 0)
            ) AS is_favorite
          FROM GS_SONGS2 s

          LEFT JOIN GS_SA sa
            ON sa.song_guid_lo_id =
                 s.song_guid_lo_id
           AND sa.song_guid_hi_id =
                 s.song_guid_hi_id

          LEFT JOIN GS_AUTHORS2 a
            ON a.author_guid_lo_id =
                 sa.author_guid_lo_id
           AND a.author_guid_hi_id =
                 sa.author_guid_hi_id

          LEFT JOIN GS_SONG_EXT e
            ON e.se_guid_lo_id =
                 s.song_guid_lo_id
           AND e.se_guid_hi_id =
                 s.song_guid_hi_id

          WHERE COALESCE(s.song_hidden, 0) = 0

          GROUP BY
            s.song_guid_lo_id,
            s.song_guid_hi_id

          ORDER BY
            s.song_name COLLATE NOCASE

          LIMIT ? OFFSET ?
          ''',
          <Object>[
            _scanBatchSize,
            offset,
          ],
        );

        if (rows.isEmpty) {
          break;
        }

        for (var rowIndex = 0; rowIndex < rows.length; rowIndex++) {
          if (shouldCancel?.call() == true) {
            break;
          }

          final item = _convertRow(rows[rowIndex]);

          // Keep only likely worship matches.
          if (item != null) {
            items.add(item);
          }

          // Keep memory stable on low-RAM Android phones. The full .gs3 file is
          // still scanned, but the preview keeps the strongest matches only.
          if (items.length > _retainedPreviewLimit + 120) {
            _trimPreviewItems(items);
          }

          // Keep the UI responsive on phones when backups contain 60k+ songs.
          if (rowIndex % 10 == 0) {
            await Future<void>.delayed(Duration.zero);
          }
        }

        scanned += rows.length;
        offset += rows.length;

        onProgress?.call(
          scanned.clamp(0, totalSongs),
          totalSongs,
        );

        if (shouldCancel?.call() == true) {
          break;
        }

        // Yield between batches to keep Android/iOS responsive when a backup
        // contains tens of thousands of songs.
        await Future<void>.delayed(const Duration(milliseconds: 3));
      }

      _trimPreviewItems(items);

      items.sort((a, b) {
        final scoreComparison = b.score.compareTo(a.score);

        if (scoreComparison != 0) {
          return scoreComparison;
        }

        return a.song.title.toLowerCase().compareTo(
              b.song.title.toLowerCase(),
            );
      });

      return GuitarSongsScanResult(
        fileName: fileName,
        totalSongs: totalSongs,
        items: items,
      );
    } finally {
      await database?.close();

      try {
        if (await extractedDatabase.exists()) {
          await extractedDatabase.delete();
        }
      } catch (_) {
        // Temporary file cleanup failure is not fatal.
      }
    }
  }

  void _trimPreviewItems(List<GuitarSongsImportItem> items) {
    if (items.length <= _retainedPreviewLimit) {
      return;
    }

    items.sort((a, b) {
      final scoreComparison = b.score.compareTo(a.score);
      if (scoreComparison != 0) return scoreComparison;
      return a.song.title.toLowerCase().compareTo(b.song.title.toLowerCase());
    });

    items.removeRange(_retainedPreviewLimit, items.length);
  }

  GuitarSongsImportItem? _convertRow(
    Map<String, Object?> row,
  ) {
    final title = (row['song_name'] as String? ?? '').trim();

    final artist =
        (row['author_name'] as String? ?? '').replaceAll(',', ', ').trim();

    final rawContent = row['text'] as String? ?? '';

    if (title.isEmpty || rawContent.trim().isEmpty) {
      return null;
    }

    final classification = _classifyWorshipSong(
      title: title,
      artist: artist,
      lyrics: rawContent,
    );

    // Below 6 is treated as not worship-related.
    if (classification.score < 6) {
      return null;
    }

    final content = _prepareSongContent(rawContent);

    final originalKey = _detectOriginalKey(content);

    final highId = row['song_guid_hi_id'].toString();

    final lowId = row['song_guid_lo_id'].toString();

    final isFavorite = (row['is_favorite'] as int? ?? 0) == 1;

    final now = DateTime.now();

    final tags = <String>{
      'Imported',
      'Guitar Songs',
      if (classification.score >= 10) 'Praise & Worship',
      if (isFavorite) 'Favorite',
    }.toList();

    final song = WorshipSong(
      // Deterministic ID prevents duplicate imports.
      uid: 'gs3_${highId}_$lowId',
      title: title,
      artist: artist,
      originalKey: originalKey,
      bpm: 0,
      timeSignature: '',
      content: content,
      tags: tags,
      audioPath: null,
      createdAt: now,
      updatedAt: now,
    );

    return GuitarSongsImportItem(
      song: song,
      score: classification.score,
      reasons: classification.reasons,
      isFavorite: isFavorite,
      isSelected: classification.score >= 10,
    );
  }

  Future<File> _extractDatabase(
    File sourceFile,
  ) async {
    final temporaryDirectory = await getTemporaryDirectory();

    final outputFile = File(
      p.join(
        temporaryDirectory.path,
        'guitar_songs_import_'
        '${DateTime.now().microsecondsSinceEpoch}.db',
      ),
    );

    final outputSink = outputFile.openWrite();

    var databaseFound = false;
    var pending = <int>[];

    try {
      await for (final chunk in sourceFile.openRead().transform(gzip.decoder)) {
        if (databaseFound) {
          outputSink.add(chunk);
          continue;
        }

        final combined = <int>[
          ...pending,
          ...chunk,
        ];

        final headerIndex = _indexOfBytes(
          combined,
          _sqliteHeader,
        );

        if (headerIndex >= 0) {
          databaseFound = true;

          outputSink.add(
            combined.sublist(headerIndex),
          );

          pending = <int>[];
        } else {
          final keepCount = _sqliteHeader.length - 1;

          if (combined.length > keepCount) {
            pending = combined.sublist(
              combined.length - keepCount,
            );
          } else {
            pending = combined;
          }
        }
      }

      await outputSink.flush();
    } finally {
      await outputSink.close();
    }

    if (!databaseFound) {
      if (await outputFile.exists()) {
        await outputFile.delete();
      }

      throw const FormatException(
        'No embedded Guitar Songs SQLite '
        'database was found in this .gs3 file.',
      );
    }

    return outputFile;
  }

  Future<void> _validateDatabase(
    Database database,
  ) async {
    final tables = await database.rawQuery('''
      SELECT name
      FROM sqlite_master
      WHERE type = 'table'
        AND name IN (
          'GS_SONGS2',
          'GS_SA',
          'GS_AUTHORS2',
          'GS_SONG_EXT'
        )
    ''');

    final names = tables.map((row) => row['name']).whereType<String>().toSet();

    const requiredTables = <String>{
      'GS_SONGS2',
      'GS_SA',
      'GS_AUTHORS2',
      'GS_SONG_EXT',
    };

    if (!names.containsAll(requiredTables)) {
      throw const FormatException(
        'The selected file is not a supported '
        'Guitar Songs backup.',
      );
    }
  }

  String _prepareSongContent(String rawContent) {
    final lines =
        rawContent.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');

    final sectionPattern = RegExp(
      r'^\s*('
      r'intro|'
      r'verse(?:\s*\d+)?|'
      r'pre[\s-]?chorus|'
      r'chorus(?:\s*\d+)?|'
      r'refrain|'
      r'bridge(?:\s*\d+)?|'
      r'instrumental|'
      r'interlude|'
      r'solo|'
      r'tag|'
      r'ending|'
      r'outro'
      r')\s*:?\s*$',
      caseSensitive: false,
    );

    final preparedLines = lines.map((line) {
      final match = sectionPattern.firstMatch(line);

      if (match == null) {
        return line;
      }

      final section = _formatSection(
        match.group(1) ?? 'Section',
      );

      return '[$section]';
    }).join('\n');

    return SongContentNormalizer.normalize(
      preparedLines,
    );
  }

  String _formatSection(String value) {
    final normalized = value.trim();

    if (RegExp(
      r'^pre[\s-]?chorus$',
      caseSensitive: false,
    ).hasMatch(normalized)) {
      return 'Pre-Chorus';
    }

    return normalized.split(RegExp(r'\s+')).map((word) {
      if (word.isEmpty) {
        return word;
      }

      return '${word[0].toUpperCase()}'
          '${word.substring(1).toLowerCase()}';
    }).join(' ');
  }

  String _detectOriginalKey(String content) {
    final match = RegExp(
      r'\{([A-Ga-g](?:#|b)?)'
      r'[^{}]*\}',
    ).firstMatch(content);

    final root = match?.group(1);

    if (root == null || root.isEmpty) {
      return 'C';
    }

    return '${root[0].toUpperCase()}'
        '${root.substring(1)}';
  }

  _WorshipClassification _classifyWorshipSong({
    required String title,
    required String artist,
    required String lyrics,
  }) {
    final normalizedTitle = title.toLowerCase();
    final normalizedArtist = artist.toLowerCase();

    // Limit classification text for faster scanning.
    final normalizedLyrics = lyrics.length > 12000
        ? lyrics.substring(0, 12000).toLowerCase()
        : lyrics.toLowerCase();

    var score = 0;
    final reasons = <String>[];

    final seed = WorshipSongQualityService.artistSeedFor(artist);
    if (seed != null) {
      score += 10;
      reasons.add(
        'Known worship artist/ministry: ${seed.name}',
      );
    } else {
      const knownArtists = <String>[
        'hillsong',
        'elevation worship',
        'bethel music',
        'jesus culture',
        'victory worship',
        'musikatha',
        'papuri',
        'planetshakers',
        'don moen',
        'chris tomlin',
        'matt redman',
        'kari jobe',
        'phil wickham',
        'passion',
        'feast worship',
        'hope filipino worship',
        'every nation music',
        'gateway worship',
        'new life worship',
        'city harvest church',
      ];

      for (final knownArtist in knownArtists) {
        if (normalizedArtist.contains(knownArtist)) {
          score += 10;
          reasons.add(
            'Known worship artist: $knownArtist',
          );
          break;
        }
      }
    }

    const strongTitlePhrases = <String>[
      'how great is our god',
      'what a beautiful name',
      'here i am to worship',
      'great are you lord',
      'lord i need you',
      'goodness of god',
      'blessed be your name',
      'worthy is the lamb',
      'holy forever',
      'king of kings',
      'praise the lord',
      'worship you',
      'dakilang katapatan',
      'pupurihin ka',
      'sambahin ka',
      'ikaw ang tunay na diyos',
      'papuri kay yahweh',
      'lilim',
      'tanging kailangan',
    ];

    for (final phrase in strongTitlePhrases) {
      if (normalizedTitle.contains(phrase)) {
        score += 8;
        reasons.add(
          'Worship title phrase: $phrase',
        );
        break;
      }
    }

    const worshipTerms = <String>[
      'jesus',
      'hesus',
      'lord',
      'panginoon',
      'god',
      'diyos',
      'christ',
      'kristo',
      'yahweh',
      'holy spirit',
      'espiritu santo',
      'worship',
      'pagsamba',
      'sambahin',
      'sasambahin',
      'praise',
      'papuri',
      'pupurihin',
      'hallelujah',
      'aleluya',
      'hosanna',
      'savior',
      'tagapagligtas',
      'salvation',
      'kaligtasan',
      'cross',
      'krus',
      'resurrection',
      'muling nabuhay',
    ];

    var titleTermHits = 0;
    var lyricTermHits = 0;

    for (final term in worshipTerms) {
      if (normalizedTitle.contains(term)) {
        titleTermHits++;
      }

      if (normalizedLyrics.contains(term)) {
        lyricTermHits++;
      }
    }

    final titleScore = (titleTermHits * 2).clamp(0, 6);

    final lyricsScore = lyricTermHits.clamp(0, 8);

    if (titleScore > 0) {
      score += titleScore;
      reasons.add(
        '$titleTermHits worship term(s) in title',
      );
    }

    if (lyricsScore > 0) {
      score += lyricsScore;
      reasons.add(
        '$lyricTermHits worship term(s) in lyrics',
      );
    }

    final directWorshipPattern = RegExp(
      r'\b('
      r'i worship you|'
      r'we worship you|'
      r'i praise you|'
      r'we praise you|'
      r'you are holy|'
      r'you are worthy|'
      r'sasambahin ka|'
      r'pupurihin ka|'
      r'ikaw ang panginoon|'
      r'ikaw ang diyos'
      r')\b',
      caseSensitive: false,
    );

    if (directWorshipPattern.hasMatch(
      normalizedLyrics,
    )) {
      score += 5;
      reasons.add(
        'Contains direct worship language',
      );
    }

    return _WorshipClassification(
      score: score,
      reasons: reasons,
    );
  }

  int _indexOfBytes(
    List<int> source,
    List<int> pattern,
  ) {
    if (pattern.isEmpty || source.length < pattern.length) {
      return -1;
    }

    final maximum = source.length - pattern.length;

    for (var start = 0; start <= maximum; start++) {
      var matches = true;

      for (var index = 0; index < pattern.length; index++) {
        if (source[start + index] != pattern[index]) {
          matches = false;
          break;
        }
      }

      if (matches) {
        return start;
      }
    }

    return -1;
  }
}

class _WorshipClassification {
  const _WorshipClassification({
    required this.score,
    required this.reasons,
  });

  final int score;
  final List<String> reasons;
}
