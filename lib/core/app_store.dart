import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../models/lineup.dart';
import '../models/song.dart';
import 'database_service.dart';

class AppStore extends ChangeNotifier {
  AppStore(this._databaseService);

  final DatabaseService _databaseService;
  final Uuid _uuid = const Uuid();

  bool _ready = false;
  List<WorshipSong> _songs = const [];
  List<WorshipLineup> _lineups = const [];

  bool get ready => _ready;
  List<WorshipSong> get songs => List.unmodifiable(_songs);
  List<WorshipLineup> get lineups => List.unmodifiable(_lineups);

  Future<void> initialize() async {
    _songs = await _databaseService.loadSongs();
    _lineups = await _databaseService.loadLineups();
    if (_songs.isEmpty) {
      await _seedDemoSong();
      _songs = await _databaseService.loadSongs();
    }
    _ready = true;
    notifyListeners();
  }

  WorshipSong? songByUid(String uid) {
    for (final song in _songs) {
      if (song.uid == uid) return song;
    }
    return null;
  }

  String newUid() => _uuid.v4();

  Future<void> saveSong(WorshipSong song) async {
    await _databaseService.upsertSong(song);
    final index = _songs.indexWhere((item) => item.uid == song.uid);
    if (index >= 0) {
      _songs[index] = song;
    } else {
      _songs.add(song);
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

  Future<void> mergeImport({
    required List<WorshipSong> songs,
    required List<WorshipLineup> lineups,
  }) async {
    await _databaseService.mergeImport(songs: songs, lineups: lineups);
    _songs = await _databaseService.loadSongs();
    _lineups = await _databaseService.loadLineups();
    notifyListeners();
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
