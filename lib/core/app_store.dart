import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/lineup.dart';
import '../models/song.dart';
import 'database_service.dart';
import 'device_compatibility_service.dart';
import 'song_content_normalizer.dart';
import 'worship_song_quality_service.dart';

class AppStore extends ChangeNotifier {
  AppStore(this._databaseService);

  static const _customArtistMinistriesPrefsKey = 'custom_artist_ministries_v1';

  final DatabaseService _databaseService;
  final Uuid _uuid = const Uuid();

  bool _ready = false;
  bool _lowResourceMode = false;
  String? _startupWarning;
  int _startupTotalSongs = 0;
  int _visibleSongCap = 0;
  List<WorshipSong> _songs = const [];
  List<WorshipLineup> _lineups = const [];
  List<String> _customArtistMinistries = const [];
  SongImportQcReport? _lastImportReport;

  bool get ready => _ready;
  bool get lowResourceMode => _lowResourceMode;
  String? get startupWarning => _startupWarning;
  int get startupTotalSongs => _startupTotalSongs;
  int get visibleSongCap => _visibleSongCap;
  List<WorshipSong> get songs => List.unmodifiable(_songs);
  List<WorshipLineup> get lineups => List.unmodifiable(_lineups);
  List<String> get customArtistMinistries =>
      List.unmodifiable(_customArtistMinistries);
  SongImportQcReport? get lastImportReport => _lastImportReport;

  Future<void> initialize({bool lowResourceMode = false}) async {
    _lowResourceMode = lowResourceMode;
    final profile = DeviceCompatibilityService.detectStartupProfile();
    _visibleSongCap = lowResourceMode
        ? profile.startupVisibleSongCap
        : profile.startupVisibleSongCap.clamp(3000, 8000).toInt();

    try {
      await _loadCustomArtistMinistries();
    } catch (error) {
      _startupWarning =
          'Custom artist/ministry list could not load. Lite Mode stayed active.';
      debugPrint('Artist/ministry startup warning: $error');
      _customArtistMinistries = const [];
    }

    try {
      final loadedSongs = await _databaseService.loadSongs();
      _startupTotalSongs = loadedSongs.length;
      _songs = _sanitizeSongsForStartup(loadedSongs);

      if (_lowResourceMode && _songs.length > _visibleSongCap) {
        _startupWarning =
            'Lite Mode loaded the first $_visibleSongCap of $_startupTotalSongs songs for safer startup on this device.';
        _songs = _songs.take(_visibleSongCap).toList(growable: true);
      }
    } catch (error, stackTrace) {
      _startupWarning =
          'Song library could not fully load. The app opened in safe mode. Error: $error';
      debugPrint('Song library startup failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      _songs = const [];
    }

    try {
      _lineups = await _databaseService.loadLineups();
    } catch (error, stackTrace) {
      _startupWarning ??=
          'Lineups could not load. Songs are still available in safe mode.';
      debugPrint('Lineup startup failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      _lineups = const [];
    }

    if (_songs.isEmpty && _startupWarning == null) {
      try {
        await _seedDemoSong();
        _songs = _sanitizeSongsForStartup(await _databaseService.loadSongs());
      } catch (error, stackTrace) {
        _startupWarning =
            'Demo song could not be created. You can still add songs manually.';
        debugPrint('Demo song startup failed: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
    }

    _ready = true;
    notifyListeners();
  }

  void markStartupFailed(Object error) {
    _startupWarning =
        'Startup safe mode is active. The app recovered from: $error';
    _ready = true;
    notifyListeners();
  }

  List<WorshipSong> _sanitizeSongsForStartup(List<WorshipSong> songs) {
    final safeSongs = <WorshipSong>[];
    for (final song in songs) {
      try {
        safeSongs.add(_sanitizeSongForStartup(song));
      } catch (error) {
        debugPrint('Skipped invalid song during startup: $error');
      }
    }
    safeSongs
        .sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return safeSongs;
  }

  WorshipSong _sanitizeSongForStartup(WorshipSong song) {
    final safeTitle = SongContentNormalizer.cleanTitle(song.title);
    final safeContent =
        SongContentNormalizer.normalizeUnsupportedEnharmonicChords(
      song.content,
    );
    final safeKey = _normalizeStartupKey(song.originalKey);
    final safeTags = song.tags
        .where((tag) => tag.trim().isNotEmpty)
        .map((tag) => tag.trim())
        .toSet()
        .toList();

    return song.copyWith(
      title: safeTitle,
      originalKey: safeKey,
      content: safeContent,
      tags: safeTags,
    );
  }

  String _normalizeStartupKey(String value) {
    final clean = value.trim();
    if (clean.isEmpty) return 'C';
    switch (clean.toUpperCase()) {
      case 'B#':
        return 'C';
      case 'E#':
        return 'F';
      case 'CB':
        return 'B';
      case 'FB':
        return 'E';
      default:
        return '${clean.substring(0, 1).toUpperCase()}${clean.length > 1 ? clean.substring(1) : ''}';
    }
  }

  Future<void> addCustomArtistMinistry(String name) async {
    final clean = _cleanArtistMinistryName(name);
    if (clean.isEmpty) {
      throw StateError('Enter an artist/ministry name.');
    }

    final cleanKey = WorshipSongQualityService.canonicalArtist(clean);
    final alreadyKnown = WorshipSongQualityService.artistSeeds.any(
      (seed) =>
          WorshipSongQualityService.canonicalArtist(seed.name) == cleanKey,
    );
    final alreadyCustom = _customArtistMinistries.any(
      (item) => WorshipSongQualityService.canonicalArtist(item) == cleanKey,
    );
    final alreadyFromSongs = _songs.any(
      (song) =>
          WorshipSongQualityService.canonicalArtist(song.artist) == cleanKey,
    );

    if (alreadyKnown || alreadyCustom || alreadyFromSongs) {
      throw StateError('$clean already exists in Artist / Ministry.');
    }

    _customArtistMinistries = [..._customArtistMinistries, clean]
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    await _saveCustomArtistMinistries();
    notifyListeners();
  }

  Future<void> removeCustomArtistMinistry(String name) async {
    final cleanKey = WorshipSongQualityService.canonicalArtist(name);
    final before = _customArtistMinistries.length;
    _customArtistMinistries = _customArtistMinistries
        .where(
          (item) => WorshipSongQualityService.canonicalArtist(item) != cleanKey,
        )
        .toList();
    if (_customArtistMinistries.length == before) return;
    await _saveCustomArtistMinistries();
    notifyListeners();
  }

  Future<void> _loadCustomArtistMinistries() async {
    final prefs = await SharedPreferences.getInstance();
    final names = prefs.getStringList(_customArtistMinistriesPrefsKey) ??
        const <String>[];
    final unique = <String, String>{};
    for (final name in names) {
      final clean = _cleanArtistMinistryName(name);
      if (clean.isEmpty) continue;
      unique[WorshipSongQualityService.canonicalArtist(clean)] = clean;
    }
    _customArtistMinistries = unique.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  Future<void> _saveCustomArtistMinistries() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _customArtistMinistriesPrefsKey,
      _customArtistMinistries,
    );
  }

  String _cleanArtistMinistryName(String value) {
    return value.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  WorshipSong? songByUid(String uid) {
    for (final song in _songs) {
      if (song.uid == uid) return song;
    }
    return null;
  }

  String newUid() => _uuid.v4();

  Future<void> saveSong(WorshipSong song) async {
    final cleanSong = WorshipSongQualityService.sanitizeUnverifiedTiming(
      _sanitizeSongForStartup(song),
    );
    final duplicate = _exactDuplicateOf(cleanSong, _songs);
    if (duplicate != null) {
      throw StateError(
        'Duplicate song blocked: ${cleanSong.title} already exists for ${cleanSong.artist.trim().isEmpty ? 'Unknown Ministry' : cleanSong.artist}.',
      );
    }

    final needsOwnerReview = _needsOwnerReview(cleanSong, _songs);
    final songToSave = needsOwnerReview
        ? cleanSong.copyWith(
            tags: {
              ...cleanSong.tags,
              'owner-review-arrangement',
            }.toList(),
          )
        : cleanSong;

    await _databaseService.upsertSong(songToSave);
    final index = _songs.indexWhere((item) => item.uid == songToSave.uid);
    if (index >= 0) {
      _songs[index] = songToSave;
    } else {
      _songs.add(songToSave);
    }
    _songs
        .sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    notifyListeners();
  }

  Future<void> deleteSong(WorshipSong song) async {
    await _databaseService.deleteSong(song.uid);
    _songs.removeWhere((item) => item.uid == song.uid);
    final changedLineups = <WorshipLineup>[];
    for (final lineup in _lineups) {
      final entries =
          lineup.entries.where((e) => e.songUid != song.uid).toList();
      if (entries.length != lineup.entries.length) {
        final updated = lineup.copyWith(entries: entries);
        changedLineups.add(updated);
        await _databaseService.upsertLineup(updated);
      }
    }
    for (final lineup in changedLineups) {
      final index = _lineups.indexWhere((item) => item.uid == lineup.uid);
      if (index >= 0) _lineups[index] = lineup;
    }
    notifyListeners();
  }

  Future<void> saveLineup(WorshipLineup lineup) async {
    await _databaseService.upsertLineup(lineup);
    final index = _lineups.indexWhere((item) => item.uid == lineup.uid);
    if (index >= 0) {
      _lineups[index] = lineup;
    } else {
      _lineups.add(lineup);
    }
    _lineups.sort((a, b) => b.serviceDate.compareTo(a.serviceDate));
    notifyListeners();
  }

  Future<void> deleteLineup(WorshipLineup lineup) async {
    await _databaseService.deleteLineup(lineup.uid);
    _lineups.removeWhere((item) => item.uid == lineup.uid);
    notifyListeners();
  }

  Future<void> addSongToExistingLineup({
    required WorshipLineup lineup,
    required WorshipSong song,
  }) async {
    final alreadyInLineup = lineup.entries.any(
      (entry) => entry.songUid == song.uid,
    );

    if (alreadyInLineup) {
      throw StateError(
        '${song.title} is already in ${lineup.name}.',
      );
    }

    final updated = lineup.copyWith(
      entries: [
        ...lineup.entries,
        LineupEntry(
          songUid: song.uid,
          leader: '',
          keyOverride: '',
        ),
      ],
    );

    await saveLineup(updated);
  }

  Future<SongImportQcReport> mergeImport({
    required List<WorshipSong> songs,
    required List<WorshipLineup> lineups,
  }) async {
    final accepted = <WorshipSong>[];
    final notes = <String>[];
    var skippedDuplicates = 0;
    var skippedNonWorship = 0;
    var incompleteLyrics = 0;
    var sanitizedTiming = 0;

    for (final incoming in songs) {
      final sanitized = WorshipSongQualityService.sanitizeUnverifiedTiming(
        _sanitizeSongForStartup(incoming),
      );
      if (sanitized.bpm != incoming.bpm ||
          sanitized.timeSignature.trim() != incoming.timeSignature.trim()) {
        sanitizedTiming++;
      }

      final comparisonSongs = [..._songs, ...accepted];
      if (_exactDuplicateOf(sanitized, comparisonSongs) != null) {
        skippedDuplicates++;
        notes.add(
            'Duplicate skipped: ${sanitized.title} — ${sanitized.artist.trim().isEmpty ? 'Unknown Ministry' : sanitized.artist}');
        continue;
      }

      final needsOwnerReview = _needsOwnerReview(sanitized, comparisonSongs);

      if (!WorshipSongQualityService.isLikelyPraiseWorship(sanitized)) {
        skippedNonWorship++;
        notes.add('Non-worship song skipped: ${sanitized.title}');
        continue;
      }

      final missing =
          WorshipSongQualityService.missingLyricsSections(sanitized);
      if (missing.isNotEmpty) incompleteLyrics++;

      accepted.add(
        sanitized.copyWith(
          tags: {
            ...sanitized.tags,
            'praise-worship',
            if (missing.isNotEmpty) 'needs-lyrics-section-review',
            if (needsOwnerReview) 'owner-review-arrangement',
          }.toList(),
        ),
      );
    }

    final validSongUids = <String>{
      ..._songs.map((song) => song.uid),
      ...accepted.map((song) => song.uid),
    };

    final filteredLineups = <WorshipLineup>[];
    for (final lineup in lineups) {
      final entries = lineup.entries
          .where((entry) => validSongUids.contains(entry.songUid))
          .toList();
      if (entries.isNotEmpty) {
        filteredLineups.add(lineup.copyWith(entries: entries));
      }
    }

    await _databaseService.mergeImport(
      songs: accepted,
      lineups: filteredLineups,
    );

    if (accepted.isNotEmpty) {
      final byUid = <String, WorshipSong>{
        for (final song in _songs) song.uid: song,
        for (final song in accepted) song.uid: song,
      };
      _songs = byUid.values.toList()
        ..sort(
            (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    }

    if (filteredLineups.isNotEmpty) {
      final byUid = <String, WorshipLineup>{
        for (final lineup in _lineups) lineup.uid: lineup,
        for (final lineup in filteredLineups) lineup.uid: lineup,
      };
      _lineups = byUid.values.toList()
        ..sort((a, b) => b.serviceDate.compareTo(a.serviceDate));
    }

    _lastImportReport = SongImportQcReport(
      totalSongs: songs.length,
      acceptedSongs: accepted.length,
      skippedDuplicates: skippedDuplicates,
      skippedNonWorship: skippedNonWorship,
      incompleteLyrics: incompleteLyrics,
      sanitizedTiming: sanitizedTiming,
      notes: notes.take(30).toList(),
    );

    notifyListeners();
    return _lastImportReport!;
  }

  WorshipSong? _exactDuplicateOf(
    WorshipSong song,
    List<WorshipSong> candidates,
  ) {
    final key = WorshipSongQualityService.duplicateKey(song);
    if (key.startsWith('::')) return null;

    for (final candidate in candidates) {
      if (candidate.uid == song.uid) continue;
      if (WorshipSongQualityService.hasSameTitleAndArtist(song, candidate) &&
          WorshipSongQualityService.isSameArrangement(song, candidate)) {
        return candidate;
      }
    }
    return null;
  }

  bool _needsOwnerReview(
    WorshipSong song,
    List<WorshipSong> candidates,
  ) {
    for (final candidate in candidates) {
      if (candidate.uid == song.uid) continue;
      if (WorshipSongQualityService.needsOwnerReviewAgainst(song, candidate)) {
        return true;
      }
    }
    return false;
  }

  Future<void> _seedDemoSong() async {
    final now = DateTime.now();
    await _databaseService.upsertSong(
      WorshipSong(
        uid: _uuid.v4(),
        title: 'Sample Worship Song',
        artist: 'Worship Team',
        originalKey: 'G',
        bpm: 0,
        timeSignature: '',
        content:
            '''[Intro]\n{G}  {D/F#}  {Em7}  {C}\n\n[Verse 1]\n{G}Write the lyric here and place {C}chords inside braces\n{Em7}The app will transpose every {D}recognized chord\n\n[Pre-Chorus]\n{Am7}Add any worship song section you {C}need\n\n[Chorus]\n{G}Sing the chorus with the {D}whole church\n{Em7}Lift up the name of {C}Jesus\n\n[Instrumental]\n{G}  {D/F#}  {Em7}  {C}\n\n[Bridge]\n{Am7}Repeat this section as {Em7}needed\n{C}Build dynamically into the {D}chorus\n\n[Outro]\n{G}  {D/F#}  {Em7}  {C}''',
        tags: const ['sample', 'worship'],
        audioPath: null,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }
}
