import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/lineup.dart';
import '../models/song.dart';

class DatabaseService {
  static const _databaseName = 'worship_team_chords.db';
  static const _databaseVersion = 1;

  Database? _database;

  Future<Database> get database async {
    if (_database != null) return _database!;
    final path = p.join(await getDatabasesPath(), _databaseName);
    _database = await openDatabase(
      path,
      version: _databaseVersion,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE songs(
            uid TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            artist TEXT NOT NULL,
            original_key TEXT NOT NULL,
            bpm INTEGER NOT NULL,
            time_signature TEXT NOT NULL,
            content TEXT NOT NULL,
            tags_json TEXT NOT NULL,
            audio_path TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE lineups(
            uid TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            service_date TEXT NOT NULL,
            notes TEXT NOT NULL,
            entries_json TEXT NOT NULL
          )
        ''');
      },
    );
    return _database!;
  }

  Future<List<WorshipSong>> loadSongs() async {
    final db = await database;
    final rows = await db.query('songs', orderBy: 'title COLLATE NOCASE ASC');
    return rows.map(WorshipSong.fromDbMap).toList();
  }

  Future<void> upsertSong(WorshipSong song) async {
    final db = await database;
    await db.insert(
      'songs',
      song.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteSong(String uid) async {
    final db = await database;
    await db.delete('songs', where: 'uid = ?', whereArgs: [uid]);
  }

  Future<List<WorshipLineup>> loadLineups() async {
    final db = await database;
    final rows = await db.query('lineups', orderBy: 'service_date DESC');
    return rows.map(WorshipLineup.fromDbMap).toList();
  }

  Future<void> upsertLineup(WorshipLineup lineup) async {
    final db = await database;
    await db.insert(
      'lineups',
      lineup.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteLineup(String uid) async {
    final db = await database;
    await db.delete('lineups', where: 'uid = ?', whereArgs: [uid]);
  }

  Future<void> mergeImport({
    required List<WorshipSong> songs,
    required List<WorshipLineup> lineups,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      for (final song in songs) {
        await txn.insert(
          'songs',
          song.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final lineup in lineups) {
        await txn.insert(
          'lineups',
          lineup.toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }
}
