import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pureplayer/models/play_stats.dart';
import 'package:pureplayer/models/track.dart';
import 'package:pureplayer/services/database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Track track(int id, {String title = 'Track', int seconds = 60}) => Track(
  id: id,
  title: '$title $id',
  artist: 'Artist $id',
  album: 'Album',
  albumId: id,
  duration: Duration(seconds: seconds),
  path: '/music/$id.mp3',
  dateAdded: id,
);

void main() {
  sqfliteFfiInit();

  late AppDatabase db;

  setUp(() {
    db = AppDatabase(
      factoryOverride: databaseFactoryFfi,
      pathOverride: inMemoryDatabasePath,
    );
  });

  tearDown(() => db.close());

  Future<List<int>> trackIds(int playlistId) async =>
      (await db.entries(playlistId)).map((entry) => entry.track.id).toList();

  group('playlists', () {
    test('create, rename and delete', () async {
      final id = await db.createPlaylist('  Morning  ');
      expect((await db.playlists()).single.name, 'Morning');

      await db.renamePlaylist(id, 'Evening');
      expect((await db.playlists()).single.name, 'Evening');

      await db.deletePlaylist(id);
      expect(await db.playlists(), isEmpty);
    });

    test('reports track count and total duration', () async {
      final id = await db.createPlaylist('Mix');
      await db.addTracks(id, [track(1, seconds: 60), track(2, seconds: 90)]);

      final playlist = (await db.playlists()).single;
      expect(playlist.trackCount, 2);
      expect(playlist.totalDuration, const Duration(seconds: 150));
    });

    test('deleting a playlist cascades to its items', () async {
      final id = await db.createPlaylist('Mix');
      await db.addTracks(id, [track(1)]);
      await db.deletePlaylist(id);
      expect(await db.entries(id), isEmpty);
    });
  });

  group('items', () {
    test('appends in order and reports how many were added', () async {
      final id = await db.createPlaylist('Mix');
      expect(await db.addTracks(id, [track(1), track(2)]), 2);
      expect(await trackIds(id), [1, 2]);
    });

    test('ignores duplicates without disturbing the order', () async {
      final id = await db.createPlaylist('Mix');
      await db.addTracks(id, [track(1), track(2)]);

      expect(await db.addTracks(id, [track(2), track(3)]), 1);
      expect(await trackIds(id), [1, 2, 3]);
    });

    test('removing an item renumbers the rest densely', () async {
      final id = await db.createPlaylist('Mix');
      await db.addTracks(id, [track(1), track(2), track(3)]);

      await db.removeTrack(id, 2);

      final entries = await db.entries(id);
      expect(entries.map((entry) => entry.track.id), [1, 3]);
      expect(entries.map((entry) => entry.position), [0, 1]);
    });

    test(
      'keeps denormalised metadata so playlists render without a scan',
      () async {
        final id = await db.createPlaylist('Mix');
        await db.addTracks(id, [track(7, title: 'Ripple', seconds: 123)]);

        final entry = (await db.entries(id)).single;
        expect(entry.track.title, 'Ripple 7');
        expect(entry.track.duration, const Duration(seconds: 123));
        expect(entry.track.path, '/music/7.mp3');
      },
    );
  });

  group('reorder', () {
    late int id;

    setUp(() async {
      id = await db.createPlaylist('Mix');
      await db.addTracks(id, [track(1), track(2), track(3), track(4)]);
    });

    test('moves an item downwards', () async {
      await db.reorder(id, 0, 2);
      expect(await trackIds(id), [2, 3, 1, 4]);
    });

    test('moves an item upwards', () async {
      await db.reorder(id, 3, 0);
      expect(await trackIds(id), [4, 1, 2, 3]);
    });

    test('leaves positions dense after a move', () async {
      await db.reorder(id, 1, 3);
      final entries = await db.entries(id);
      expect(entries.map((entry) => entry.position), [0, 1, 2, 3]);
    });

    test('is a no-op for the same index or an out-of-range one', () async {
      await db.reorder(id, 1, 1);
      expect(await trackIds(id), [1, 2, 3, 4]);

      await db.reorder(id, 9, 0);
      expect(await trackIds(id), [1, 2, 3, 4]);
    });

    test('clamps a target index past the end', () async {
      await db.reorder(id, 0, 99);
      expect(await trackIds(id), [2, 3, 4, 1]);
    });
  });

  group('app_state', () {
    test('returns null for a key that was never written', () async {
      expect(await db.readState('missing'), isNull);
    });

    test('writes and overwrites a value', () async {
      await db.writeState(AppDatabase.resumeStateKey, '{"index":1}');
      expect(await db.readState(AppDatabase.resumeStateKey), '{"index":1}');

      await db.writeState(AppDatabase.resumeStateKey, '{"index":2}');
      expect(await db.readState(AppDatabase.resumeStateKey), '{"index":2}');
    });
  });

  group('play history', () {
    test('counts plays and remembers the last', () async {
      await db.recordPlay(1);
      await db.recordPlay(1);
      await db.recordPlay(2);
      final stats = await db.playStats();
      expect(stats[1]!.count, 2);
      expect(stats[2]!.count, 1);
      expect(stats[1]!.lastPlayed, greaterThan(0));
    });

    test('merging twice changes nothing the second time', () async {
      await db.recordPlay(1);
      const backup = {
        1: PlayStat(count: 7, lastPlayed: 5),
        2: PlayStat(count: 1, lastPlayed: 9),
      };
      for (var i = 0; i < 2; i++) {
        await db.mergePlayStats(backup);
        final stats = await db.playStats();
        expect(stats[1]!.count, 7);
        expect(stats[1]!.lastPlayed, greaterThan(5));
        expect(stats[2]!.lastPlayed, 9);
      }
    });
  });

  test('removing several items renumbers the rest', () async {
    final id = await db.createPlaylist('Mix');
    await db.addTracks(id, [for (var i = 1; i <= 5; i++) track(i)]);
    await db.removeTracks(id, [2, 4]);
    expect(await trackIds(id), [1, 3, 5]);
  });

  group('favourites', () {
    test('toggle on and off, creating the playlist once', () async {
      final mix = await db.createPlaylist('Mix');
      final first = await db.toggleFavourite(track(1));
      final second = await db.toggleFavourite(track(2));
      expect(first.isFavourite, isTrue);
      expect(second.playlistId, first.playlistId);
      expect(await trackIds(first.playlistId), [1, 2]);

      await db.renamePlaylist(mix, 'Newer'); // touched last, still second
      final playlists = await db.playlists();
      expect(playlists.map((p) => p.isFavourites), [true, false]);

      expect((await db.toggleFavourite(track(1))).isFavourite, isFalse);
      expect(await trackIds(first.playlistId), [2]);
    });
  });

  test('upgrading from version 1 keeps playlists', () async {
    final directory = await Directory.systemTemp.createTemp('pureplayer');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/v1.db';

    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE playlists (id INTEGER PRIMARY KEY AUTOINCREMENT, '
            'name TEXT NOT NULL, created_at INTEGER NOT NULL, '
            'updated_at INTEGER NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE playlist_items (id INTEGER PRIMARY KEY '
            'AUTOINCREMENT, playlist_id INTEGER NOT NULL REFERENCES playlists '
            '(id) ON DELETE CASCADE, track_id INTEGER NOT NULL, '
            'path TEXT NOT NULL, title TEXT, artist TEXT, album TEXT, '
            'album_id INTEGER, duration_ms INTEGER, date_added INTEGER, '
            'position INTEGER NOT NULL)',
          );
          await db.insert('playlists', {
            'name': 'Old mix',
            'created_at': 1,
            'updated_at': 1,
          });
        },
      ),
    );
    await old.close();

    final upgraded = AppDatabase(
      factoryOverride: databaseFactoryFfi,
      pathOverride: path,
    );
    expect((await upgraded.playlists()).single.name, 'Old mix');
    await upgraded.toggleFavourite(track(1));
    expect(await upgraded.playlists(), hasLength(2));
    await upgraded.close();
    await upgraded.recordPlay(1);
    expect((await upgraded.playStats())[1]!.count, 1);
  });
}
