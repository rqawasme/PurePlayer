import 'dart:async';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/play_stats.dart';
import '../models/playlist.dart';
import '../models/track.dart';

/// All local persistence: custom playlists, their ordering, and the small
/// key/value blobs used to restore app state on relaunch.
///
/// No network, no analytics — this database is the app's only storage.
class AppDatabase {
  AppDatabase({this.factoryOverride, this.pathOverride});

  static const fileName = 'pureplayer.db';
  static const _schemaVersion = 3;

  /// Key under which the library sort choice is stored in `app_state`.
  static const sortStateKey = 'library_sort';

  /// Key under which the resume queue/position is stored in `app_state`.
  static const resumeStateKey = 'resume';

  /// Key under which the shuffle/repeat choice is stored in `app_state`.
  static const playbackModeStateKey = 'playback_mode';

  /// Key under which the light/dark theme choice is stored in `app_state`.
  static const themeModeStateKey = 'theme_mode';

  /// Key under which hidden folders and the minimum length are stored.
  static const filterStateKey = 'library_filter';

  /// Key under which the equalizer, speed and silence settings are stored.
  static const soundStateKey = 'sound';

  /// Injected by tests so the schema can be exercised against desktop SQLite.
  final DatabaseFactory? factoryOverride;
  final String? pathOverride;

  Database? _database;
  Completer<Database>? _opening;

  Future<Database> get database async {
    final existing = _database;
    if (existing != null) return existing;

    // Guard against two callers racing to open the database on first use.
    final inFlight = _opening;
    if (inFlight != null) return inFlight.future;

    final completer = Completer<Database>();
    _opening = completer;
    try {
      final database = await _open();
      _database = database;
      completer.complete(database);
      return database;
    } catch (error, stackTrace) {
      _opening = null;
      completer.completeError(error, stackTrace);
      rethrow;
    }
  }

  Future<Database> _open() async {
    final factory = factoryOverride ?? databaseFactory;
    final path =
        pathOverride ?? p.join(await factory.getDatabasesPath(), fileName);
    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: _schemaVersion,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, version) async {
          final batch = db.batch();
          batch.execute('''
            CREATE TABLE playlists (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              created_at INTEGER NOT NULL,
              updated_at INTEGER NOT NULL,
              kind TEXT
            )
          ''');
          batch.execute(_createKindIndex);
          batch.execute('''
            CREATE TABLE playlist_items (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              playlist_id INTEGER NOT NULL
                REFERENCES playlists (id) ON DELETE CASCADE,
              track_id INTEGER NOT NULL,
              path TEXT NOT NULL,
              title TEXT,
              artist TEXT,
              album TEXT,
              album_id INTEGER,
              duration_ms INTEGER,
              date_added INTEGER,
              position INTEGER NOT NULL
            )
          ''');
          // A track appears at most once per playlist...
          batch.execute(
            'CREATE UNIQUE INDEX idx_items_unique '
            'ON playlist_items (playlist_id, track_id)',
          );
          // ...and playlists are almost always read in position order.
          batch.execute(
            'CREATE INDEX idx_items_order '
            'ON playlist_items (playlist_id, position)',
          );
          batch.execute('''
            CREATE TABLE app_state (
              key TEXT PRIMARY KEY,
              value TEXT NOT NULL
            )
          ''');
          batch.execute(_createPlayStats);
          await batch.commit(noResult: true);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await db.execute('ALTER TABLE playlists ADD COLUMN kind TEXT');
            await db.execute(_createKindIndex);
          }
          if (oldVersion < 3) await db.execute(_createPlayStats);
        },
      ),
    );
  }

  /// At most one playlist of each built-in kind. User playlists have a null
  /// kind, and SQLite treats nulls as distinct.
  static const _createKindIndex =
      'CREATE UNIQUE INDEX idx_playlists_kind ON playlists (kind)';

  static const _createPlayStats = '''
    CREATE TABLE play_stats (
      track_id INTEGER PRIMARY KEY,
      play_count INTEGER NOT NULL,
      last_played INTEGER NOT NULL
    )
  ''';

  Future<void> close() async {
    await _database?.close();
    _database = null;
    _opening = null;
  }

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  // ---------------------------------------------------------------- playlists

  Future<List<Playlist>> playlists() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT p.id, p.name, p.created_at, p.updated_at, p.kind,
             COUNT(i.id) AS track_count,
             COALESCE(SUM(i.duration_ms), 0) AS total_duration_ms
      FROM playlists p
      LEFT JOIN playlist_items i ON i.playlist_id = p.id
      GROUP BY p.id
      ORDER BY p.kind IS NULL, p.updated_at DESC
    ''');
    return rows.map(Playlist.fromDbMap).toList();
  }

  Future<int> createPlaylist(String name) async {
    final db = await database;
    final now = _now();
    return db.insert('playlists', {
      'name': name.trim(),
      'created_at': now,
      'updated_at': now,
    });
  }

  Future<void> renamePlaylist(int playlistId, String name) async {
    final db = await database;
    await db.update(
      'playlists',
      {'name': name.trim(), 'updated_at': _now()},
      where: 'id = ?',
      whereArgs: [playlistId],
    );
  }

  /// Items go too, via `ON DELETE CASCADE` (see `PRAGMA foreign_keys` above).
  Future<void> deletePlaylist(int playlistId) async {
    final db = await database;
    await db.delete('playlists', where: 'id = ?', whereArgs: [playlistId]);
  }

  /// Adds [track] to Favourites, or removes it if it is already there.
  ///
  /// The playlist is created on first use. Returns its id and whether the
  /// track is now a favourite.
  Future<({int playlistId, bool isFavourite})> toggleFavourite(
    Track track,
  ) async {
    final db = await database;
    return db.transaction((txn) async {
      final playlistId = await _favouritesId(txn);
      final removed = await txn.delete(
        'playlist_items',
        where: 'playlist_id = ? AND track_id = ?',
        whereArgs: [playlistId, track.id],
      );
      if (removed > 0) {
        await _renumber(txn, playlistId);
      } else {
        await _append(txn, playlistId, [track]);
      }
      await _touch(txn, playlistId);
      return (playlistId: playlistId, isFavourite: removed == 0);
    });
  }

  /// The Favourites playlist's id, creating it if need be.
  Future<int> favouritesId() async =>
      (await database).transaction(_favouritesId);

  Future<int> _favouritesId(DatabaseExecutor db) async {
    final rows = await db.query(
      'playlists',
      columns: ['id'],
      where: 'kind = ?',
      whereArgs: [Playlist.favouritesKind],
    );
    if (rows.isNotEmpty) return (rows.first['id'] as num).toInt();
    final now = _now();
    return db.insert('playlists', {
      'name': 'Favourites',
      'created_at': now,
      'updated_at': now,
      'kind': Playlist.favouritesKind,
    });
  }

  Future<void> _touch(DatabaseExecutor db, int playlistId) => db.update(
    'playlists',
    {'updated_at': _now()},
    where: 'id = ?',
    whereArgs: [playlistId],
  );

  // ------------------------------------------------------------------- items

  Future<List<PlaylistEntry>> entries(int playlistId) async {
    final db = await database;
    final rows = await db.query(
      'playlist_items',
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
      orderBy: 'position ASC',
    );
    return rows.map(PlaylistEntry.fromDbMap).toList();
  }

  /// Appends [tracks], skipping any already present.
  ///
  /// Returns the number actually added, so the UI can say "3 added, 1 already
  /// in playlist" rather than silently dropping duplicates.
  Future<int> addTracks(int playlistId, List<Track> tracks) async {
    if (tracks.isEmpty) return 0;
    final db = await database;
    return db.transaction((txn) async {
      final added = await _append(txn, playlistId, tracks);
      await _touch(txn, playlistId);
      return added;
    });
  }

  Future<int> _append(
    DatabaseExecutor db,
    int playlistId,
    List<Track> tracks,
  ) async {
    final result = await db.rawQuery(
      'SELECT COALESCE(MAX(position), -1) AS max_position '
      'FROM playlist_items WHERE playlist_id = ?',
      [playlistId],
    );
    var position = ((result.first['max_position'] as num?)?.toInt() ?? -1) + 1;
    var added = 0;

    for (final track in tracks) {
      final rowId = await db.insert('playlist_items', {
        'playlist_id': playlistId,
        'position': position,
        ...track.toDbMap(),
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
      // insert() returns 0 when the unique index rejected a duplicate.
      if (rowId != 0) {
        position++;
        added++;
      }
    }
    return added;
  }

  Future<void> removeTrack(int playlistId, int trackId) =>
      removeTracks(playlistId, [trackId]);

  Future<void> removeTracks(int playlistId, List<int> trackIds) async {
    final db = await database;
    await db.transaction((txn) async {
      for (final trackId in trackIds) {
        await txn.delete(
          'playlist_items',
          where: 'playlist_id = ? AND track_id = ?',
          whereArgs: [playlistId, trackId],
        );
      }
      await _renumber(txn, playlistId);
      await _touch(txn, playlistId);
    });
  }

  /// Moves the item at [oldIndex] to [newIndex], both zero-based positions in
  /// the playlist's current order.
  Future<void> reorder(int playlistId, int oldIndex, int newIndex) async {
    final db = await database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'playlist_items',
        columns: ['id'],
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
        orderBy: 'position ASC',
      );
      final ids = rows.map((row) => (row['id'] as num).toInt()).toList();
      if (oldIndex < 0 || oldIndex >= ids.length) return;

      final target = newIndex.clamp(0, ids.length - 1);
      if (target == oldIndex) return;

      ids.insert(target, ids.removeAt(oldIndex));
      for (var index = 0; index < ids.length; index++) {
        await txn.update(
          'playlist_items',
          {'position': index},
          where: 'id = ?',
          whereArgs: [ids[index]],
        );
      }
      await _touch(txn, playlistId);
    });
  }

  /// Rewrites positions to a dense 0..n-1 range after a removal.
  Future<void> _renumber(DatabaseExecutor db, int playlistId) async {
    final rows = await db.query(
      'playlist_items',
      columns: ['id'],
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
      orderBy: 'position ASC',
    );
    for (var index = 0; index < rows.length; index++) {
      await db.update(
        'playlist_items',
        {'position': index},
        where: 'id = ?',
        whereArgs: [(rows[index]['id'] as num).toInt()],
      );
    }
  }

  // ------------------------------------------------------------ play history

  Future<Map<int, PlayStat>> playStats() async {
    final db = await database;
    return {
      for (final row in await db.query('play_stats'))
        (row['track_id'] as num).toInt(): PlayStat(
          count: (row['play_count'] as num).toInt(),
          lastPlayed: (row['last_played'] as num).toInt(),
        ),
    };
  }

  Future<void> recordPlay(int trackId) async {
    final db = await database;
    await db.transaction((txn) async {
      final updated = await txn.rawUpdate(
        'UPDATE play_stats SET play_count = play_count + 1, last_played = ? '
        'WHERE track_id = ?',
        [_now(), trackId],
      );
      if (updated == 0) {
        await txn.insert('play_stats', {
          'track_id': trackId,
          'play_count': 1,
          'last_played': _now(),
        });
      }
    });
  }

  /// Adds [stats] from a backup. Takes the larger of each figure rather than
  /// the sum, so restoring the same backup twice changes nothing.
  Future<void> mergePlayStats(Map<int, PlayStat> stats) async {
    final current = await playStats();
    final batch = (await database).batch();
    for (final MapEntry(key: id, value: stat) in stats.entries) {
      final old = current[id];
      batch.insert('play_stats', {
        'track_id': id,
        'play_count': max(stat.count, old?.count ?? 0),
        'last_played': max(stat.lastPlayed, old?.lastPlayed ?? 0),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await batch.commit(noResult: true);
  }

  // --------------------------------------------------------------- app state

  Future<Map<String, String>> readAllState() async {
    final db = await database;
    return {
      for (final row in await db.query('app_state'))
        row['key'] as String: row['value'] as String,
    };
  }

  Future<String?> readState(String key) async {
    final db = await database;
    final rows = await db.query(
      'app_state',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> writeState(String key, String value) async {
    final db = await database;
    await db.insert('app_state', {
      'key': key,
      'value': value,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
