import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pureplayer/models/backup.dart';
import 'package:pureplayer/models/library_filter.dart';
import 'package:pureplayer/models/m3u.dart';
import 'package:pureplayer/models/play_stats.dart';
import 'package:pureplayer/models/player_source.dart';
import 'package:pureplayer/models/sound_settings.dart';
import 'package:pureplayer/models/track_matcher.dart';
import 'package:pureplayer/services/car_media_id.dart';
import 'package:pureplayer/models/track_group.dart';

import 'support/fake_just_audio.dart';

void main() {
  group('library filter', () {
    test('hides a folder with everything below it, and nothing beside it', () {
      const filter = LibraryFilter(hiddenFolders: {'/s/Voice'});
      bool hides(String path) => filter.hides(fakeTrack(1, path: path));
      expect(hides('/s/Voice/a.mp3'), isTrue);
      expect(hides('/s/Voice/deep/a.mp3'), isTrue);
      expect(hides('/s/Voices/a.mp3'), isFalse);
    });

    test('hides short tracks, and survives being saved', () {
      const filter = LibraryFilter(minSeconds: 200, hiddenFolders: {'/a'});
      expect(filter.hides(fakeTrack(1)), isTrue); // Three minutes.
      final read = LibraryFilter.decode(filter.encode());
      expect(read.minSeconds, 200);
      expect(read.hiddenFolders, {'/a'});
      expect(LibraryFilter.decode('{nonsense').minSeconds, 0);
    });
  });

  group('M3U', () {
    test('reads back what it writes', () {
      final tracks = [
        fakeTrack(1, title: 'Café - Live', artist: 'Ana'),
        fakeTrack(2),
      ];
      final read = decodeM3u(utf8.encode(encodeM3u('Mine', tracks)));
      expect(read.name, 'Mine');
      expect(read.entries, [
        (path: '/music/t1.mp3', artist: 'Ana', title: 'Café - Live'),
        (path: '/music/t2.mp3', artist: 'Artist', title: 'Track 2'),
      ]);
    });

    test('copes with what other players write', () {
      final read = decodeM3u(
        latin1.encode(
          'C:\\Music\\Caf\u00e9.mp3\r\n'
          '#EXTINF:12,No dash\r\n'
          'http://radio.example/stream\r\n'
          'file:///sd/My%20Song.mp3\r\n',
        ),
      );
      expect(read.name, isNull);
      expect(
        [for (final entry in read.entries) entry.path],
        ['C:/Music/Café.mp3', '/sd/My Song.mp3'],
      );
      expect(decodeM3u(utf8.encode('\uFEFF#PLAYLIST:Bom\n/a.mp3')).name, 'Bom');
    });
  });

  group('track matcher', () {
    final matcher = TrackMatcher([
      fakeTrack(1, path: '/new/Tide/01.mp3', artist: 'Ana', title: 'Still'),
      fakeTrack(2, path: '/new/City/01.mp3', artist: 'Lamps', title: 'Bus'),
      fakeTrack(3, path: '/new/City/02.mp3', artist: 'Lamps', title: 'Rain'),
    ]);

    test('prefers the same path, then the most similar one', () {
      expect(matcher.find(path: '/new/City/01.mp3')!.id, 2);
      expect(matcher.find(path: 'D:/Old/city/01.mp3')!.id, 2);
      expect(matcher.find(path: '/gone/x.mp3'), isNull);
    });

    test('trusts tags over a common file name', () {
      expect(
        matcher.find(path: '/old/01.mp3', artist: 'ana ', title: 'still')!.id,
        1,
      );
      expect(
        matcher.find(path: '/old/z.flac', artist: 'Lamps', title: 'Rain')!.id,
        3,
      );
    });
  });

  group('backup', () {
    test('reads back what it writes', () {
      const track = (path: '/a.mp3', title: 'T', artist: 'A');
      final read = Backup.decode(
        const Backup(
          playlists: [
            (name: 'Mix', isFavourites: true, tracks: [track]),
          ],
          plays: [(track: track, count: 3, lastPlayed: 99)],
          settings: {'theme_mode': 'dark'},
        ).encode(),
      );
      expect(read.playlists.single.name, 'Mix');
      expect(read.playlists.single.isFavourites, isTrue);
      expect(read.playlists.single.tracks.single, track);
      expect(read.plays.single, (track: track, count: 3, lastPlayed: 99));
      expect(read.settings, {'theme_mode': 'dark'});
    });

    test('refuses anything else with a readable message', () {
      for (final bad in [
        'not json',
        '[]',
        '{}',
        '{"format":"pureplayer-backup","version":99}',
        '{"format":"pureplayer-backup","version":1,"playlists":5}',
      ]) {
        expect(
          () => Backup.decode(utf8.encode(bad)),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains('backup'),
            ),
          ),
          reason: bad,
        );
      }
      expect(() => Backup.decode([0xff, 0xfe]), throwsFormatException);
    });
  });

  group('play counter', () {
    const tick = Duration(seconds: 5);
    int ticksUntilCounted(Duration length) {
      final counter = PlayCounter();
      for (var i = 1; i < 100; i++) {
        if (counter.add(tick, trackLength: length)) return i;
      }
      return -1;
    }

    test('needs half a minute, or half of a short track', () {
      expect(ticksUntilCounted(const Duration(minutes: 4)), 6);
      expect(ticksUntilCounted(const Duration(seconds: 20)), 2);
      expect(ticksUntilCounted(Duration.zero), 6);
    });

    test('counts once until the track starts again', () {
      final counter = PlayCounter();
      int plays() => [
        for (var i = 0; i < 20; i++)
          if (counter.add(tick, trackLength: const Duration(minutes: 4))) i,
      ].length;
      expect(plays(), 1);
      expect(plays(), 0);
      counter.restart();
      expect(plays(), 1);
    });
  });

  test('smart lists pick and order tracks', () {
    final library = [for (var id = 1; id <= 4; id++) fakeTrack(id)];
    const stats = {
      1: PlayStat(count: 5, lastPlayed: 10),
      2: PlayStat(count: 1, lastPlayed: 30),
      3: PlayStat(count: 5, lastPlayed: 20),
      99: PlayStat(count: 9, lastPlayed: 99), // No longer on the phone.
    };
    List<int> ids(SmartList list) => [
      for (final track in list.build(library, stats)) track.id,
    ];
    expect(ids(SmartList.recentlyPlayed), [2, 3, 1]);
    expect(ids(SmartList.mostPlayed), [3, 1, 2]);
    expect(ids(SmartList.recentlyAdded), [4, 3, 2, 1]);
  });

  group('sound settings', () {
    test('survive being saved, and damage', () {
      const sound = SoundSettings(
        equalizerOn: true,
        gains: [1.5, -2],
        speed: 1.25,
        skipSilence: true,
      );
      final read = SoundSettings.decode(sound.encode());
      expect(read.equalizerOn, isTrue);
      expect(read.gains, [1.5, -2]);
      expect(read.speed, 1.25);
      expect(read.skipSilence, isTrue);
      expect(SoundSettings.decode('{"speed":40}').speed, 2);
      expect(SoundSettings.decode('oops').speed, 1);
    });

    test('presets interpolate between their points', () {
      const bass = EqualizerPreset.bass;
      expect(bass.gainAt(20), 6);
      expect(bass.gainAt(60), 6);
      expect(bass.gainAt(120), inExclusiveRange(4, 6));
      expect(bass.gainAt(20000), 0);
    });
  });

  test('car ids survive a round trip', () {
    final ids = [
      const CarSection('albums'),
      const CarList(GroupSource(GroupKind.folder, '/a b/c%/d')),
      const CarShuffle(SmartSource(SmartList.mostPlayed)),
      const CarTrack(PlaylistSource(5), 42),
    ];
    for (final id in ids) {
      final read = CarMediaId.decode(id.encode());
      expect(read.runtimeType, id.runtimeType);
      expect(read!.encode(), id.encode());
    }
    expect(CarMediaId.decode('/music/100%/a.mp3'), isNull);
    expect(CarMediaId.decode('track/library/x'), isNull);
  });
}
