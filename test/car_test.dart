import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pureplayer/main.dart';
import 'package:pureplayer/models/play_stats.dart';
import 'package:pureplayer/models/player_source.dart';
import 'package:pureplayer/models/track.dart';
import 'package:pureplayer/providers/history_providers.dart';
import 'package:pureplayer/providers/library_providers.dart';
import 'package:pureplayer/providers/playback_providers.dart';
import 'package:pureplayer/providers/playlist_providers.dart';
import 'package:pureplayer/providers/saved_state_provider.dart';
import 'package:pureplayer/providers/sound_provider.dart';
import 'package:pureplayer/providers/transfer_providers.dart';
import 'package:pureplayer/services/audio_handler.dart';
import 'package:pureplayer/services/database.dart';
import 'package:pureplayer/services/media_store_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_just_audio.dart';

/// Runs the app as the car does: everything `main()` sets up, but no widgets.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late FakeJustAudio native;
  late PurePlayerAudioHandler handler;
  late AppDatabase db;
  late ProviderContainer container;
  late StreamController<void> musicChanged;
  late Directory music;
  late List<Track> onPhone;
  late String permission;
  late int scans;
  Map<Object?, Object?>? saved;
  Object? picked;

  ProviderContainer start({Map<String, String> state = const {}}) {
    final container = ProviderContainer(
      overrides: [
        audioHandlerProvider.overrideWithValue(handler),
        databaseProvider.overrideWithValue(db),
        initialStateProvider.overrideWithValue(state),
      ],
    );
    startPlayer(container);
    return container;
  }

  setUp(() async {
    music = Directory.systemTemp.createTempSync('pureplayer');
    Track song(
      int id,
      String title,
      String artist,
      String album,
      String genre,
    ) {
      final file = File('${music.path}/$album/$id.mp3')
        ..createSync(recursive: true);
      return fakeTrack(
        id,
        title: title,
        artist: artist,
        album: album,
        albumId: album.hashCode,
        genre: genre,
        path: file.path,
      );
    }

    onPhone = [
      song(1, 'Still Water', 'Ana Reef', 'Tide', 'Ambient'),
      song(2, 'Undertow', 'Ana Reef', 'Tide', 'Ambient'),
      song(3, "Don't Wait", 'The Lamps', 'City', 'Indie'),
      song(4, 'City', 'Kilo', 'Miles', 'Rock'),
    ];
    permission = 'granted';
    scans = 0;
    saved = null;
    picked = null;
    native = FakeJustAudio.install();
    musicChanged = fakeMediaStore(
      (call) async => switch (call.method) {
        'permissionStatus' => permission,
        'queryTracks' => [
          if (++scans > 0)
            for (final track in onPhone) trackRow(track),
        ],
        'saveDocument' => () {
          saved = call.arguments as Map;
          return true;
        }(),
        'openDocument' => picked,
        _ => null,
      },
    );
    db = AppDatabase(
      factoryOverride: databaseFactoryFfi,
      pathOverride: inMemoryDatabasePath,
    );
    handler = PurePlayerAudioHandler(MediaStoreService());
    await handler.init();
    container = start();
  });

  tearDown(() async {
    await settle();
    container.dispose();
    await handler.dispose();
    await db.close();
    music.deleteSync(recursive: true);
  });

  Future<MediaItem> open(String parent, String title) async =>
      (await handler.getChildren(parent))
          .firstWhere((item) => item.title == title);

  List<String> titles(List<MediaItem> items) => [
    for (final item in items) item.title,
  ];

  group('browsing', () {
    test('starts with four tabs', () async {
      final tabs = await handler.getChildren(AudioService.browsableRootId);
      expect(titles(tabs), ['Home', 'Playlists', 'Albums', 'Artists']);
      expect(tabs.every((tab) => tab.playable == false), isTrue);
      expect(tabs.first.artUri.toString(), endsWith('drawable/ic_car_home'));
    });

    test('opens an album and plays it from the chosen song', () async {
      final album = await open('albums', 'Tide');
      expect(album.artUri!.scheme, 'content');
      final songs = await handler.getChildren(album.id);
      expect(titles(songs), ['Shuffle', 'Still Water', 'Undertow']);

      await handler.playFromMediaId(songs.last.id);
      await settle();
      expect(handler.currentTrack!.title, 'Undertow');
      expect(handler.tracks, hasLength(2));
      expect(handler.playbackState.value.playing, isTrue);
    });

    test('every list on every menu can be opened', () async {
      await container
          .read(playlistControllerProvider)
          .toggleFavourite(onPhone.first);
      Future<void> visit(String id) async {
        for (final item in await handler.getChildren(id)) {
          expect(item.title, isNotEmpty);
          if (item.playable == false) await visit(item.id);
        }
      }

      await visit(AudioService.browsableRootId);
      final favourites = await open('playlists', 'Favourites');
      expect(titles(await handler.getChildren(favourites.id)), ['Still Water']);
    });

    test('shuffle all plays the whole library', () async {
      await handler.playFromMediaId((await open('home', 'Shuffle all')).id);
      await settle();
      expect(handler.tracks, hasLength(4));
      expect(native.player.shuffled, isTrue);
    });

    test('search finds albums, artists and songs', () async {
      final found = await handler.search('city');
      expect(titles(found), containsAll(['City', "Don't Wait"]));
    });
  });

  group('without permission', () {
    test('says so, without the car asking over and over', () async {
      permission = 'denied';
      await container.read(permissionProvider.notifier).recheck();
      await settle();
      var reports = 0;
      final subscription = handler
          .subscribeToChildren(AudioService.browsableRootId)
          .listen((_) async {
            reports++;
            await handler.getChildren(AudioService.browsableRootId);
          });
      final root = await handler.getChildren(AudioService.browsableRootId);
      expect(root.single.artist, contains('on your phone'));
      expect(root.single.playable, isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 3500));
      expect(reports, lessThan(2));

      // Granted later, on the phone.
      permission = 'granted';
      final tabs = await handler.getChildren(AudioService.browsableRootId);
      expect(tabs, hasLength(4));
      await subscription.cancel();
    });
  });

  group('play with nothing loaded', () {
    test('shuffles everything the first time', () async {
      await handler.play();
      await settle();
      expect(handler.tracks, hasLength(4));
      expect(handler.playbackState.value.playing, isTrue);
    });

    test('carries on with the last session and its modes', () async {
      await container
          .read(playbackControllerProvider)
          .playAll(onPhone, source: const LibrarySource(), index: 2);
      await settle();
      await handler.setRepeat(RepeatSetting.all);
      await container.read(playbackControllerProvider).saveResumeState();
      await settle();
      container.dispose();
      await handler.dispose();

      handler = PurePlayerAudioHandler(MediaStoreService());
      await handler.init();
      container = start();
      final recent = await handler.getChildren(AudioService.recentRootId);
      expect(titles(recent), ["Don't Wait"]);
      expect(handler.playbackState.value.playing, isFalse);

      await handler.play();
      await settle();
      expect(handler.currentTrack!.id, 3);
      expect(handler.playbackState.value.playing, isTrue);
    });
  });

  group('voice', () {
    Future<String?> say(String query, [Map<String, dynamic>? extras]) async {
      await handler.playFromSearch(query, extras);
      await settle();
      return handler.currentTrack?.title;
    }

    test('finds songs, artists, albums and playlists', () async {
      expect(await say('undertow'), 'Undertow');
      expect(await say('dont wait'), "Don't Wait");
      expect(await say('still water by ana reef'), 'Still Water');

      await say('the lamps');
      expect(handler.source, isA<GroupSource>());
      expect(handler.tracks.single.artist, 'The Lamps');

      final controller = container.read(playlistControllerProvider);
      final id = await controller.create('Road trip');
      await controller.addTracks(id, [onPhone[3]]);
      await say('road trip');
      expect(handler.source, PlaylistSource(id));
    });

    test('goes by what the assistant recognised', () async {
      // "City" is both a song and an album.
      await say('city', {'android.intent.extra.title': 'City'});
      expect(handler.currentTrack!.artist, 'Kilo');
      await say('city', {'android.intent.extra.album': 'City'});
      expect(handler.currentTrack!.artist, 'The Lamps');
    });

    test('plays something when asked for nothing in particular', () async {
      expect(await say(''), isNotNull);
    });

    test('says when nothing matches, and leaves the music alone', () async {
      await say('undertow');
      expect(await say('zzz'), 'Undertow');
      expect(handler.playbackState.value.errorMessage, contains('zzz'));
    });
  });

  group('controls', () {
    List<String?> labels() => [
      for (final control in handler.playbackState.value.controls) control.label,
    ];

    test('offers previous, pause, next, favourite and shuffle', () async {
      await handler.playFromSearch('undertow');
      await settle();
      expect(labels().skip(3), ['Add to favourites', 'Turn shuffle on']);
      final actions = [
        for (final control in handler.playbackState.value.controls)
          control.action,
      ];
      expect(actions.take(3), [
        MediaAction.skipToPrevious,
        MediaAction.pause,
        MediaAction.skipToNext,
      ]);

      await handler.customAction('favourite');
      await handler.customAction('shuffle');
      await settle();
      expect(labels().skip(3), ['Remove from favourites', 'Turn shuffle off']);

      await handler.skipToNext();
      await settle();
      expect(handler.currentTrack!.title, isNot('Undertow'));
      expect(labels()[3], 'Add to favourites');
    });
  });

  group('library changes', () {
    test('rescan once after a burst, and reach the car', () async {
      await container.read(scannedLibraryProvider.future);
      await settle();
      var reports = 0;
      final subscription = handler
          .subscribeToChildren('albums')
          .listen((_) => reports++);
      await settle();
      expect(scans, 1);

      onPhone = onPhone.sublist(1);
      for (var i = 0; i < 5; i++) {
        musicChanged.add(null);
      }
      await Future<void>.delayed(const Duration(milliseconds: 3500));
      expect(scans, 2);
      expect(container.read(libraryProvider).value, hasLength(3));
      expect(reports, 1);
      await subscription.cancel();
    });
  });

  group('sound', () {
    test('settings reach the player, now and after a restart', () async {
      container
          .read(soundProvider.notifier)
          .update(
            container
                .read(soundProvider)
                .copyWith(equalizerOn: true, gains: [3, 0, -9], speed: 1.5),
          );
      await handler.play();
      await settle();
      expect(native.player.speed, 1.5);
      expect(native.player.equalizerOn, isTrue);
      expect(native.player.bandGains, [3, 0, -5]);

      final state = await db.readAllState();
      container.dispose();
      await handler.dispose();
      handler = PurePlayerAudioHandler(MediaStoreService());
      await handler.init();
      container = start(state: state);
      await handler.play();
      await settle();
      expect(native.player.speed, 1.5);
      expect(native.player.bandGains, [3, 0, -5]);
    });
  });

  group('files', () {
    Map<String, Object?> file(Map<Object?, Object?> saved) => {
      'name': saved['name'],
      'bytes': saved['bytes'],
    };

    test('a playlist goes out and comes back in', () async {
      final playlists = container.read(playlistControllerProvider);
      final transfer = container.read(transferProvider);
      final id = await playlists.create('Road: trip');
      await playlists.addTracks(id, [onPhone[2], onPhone[0]]);
      expect(await transfer.exportPlaylist(id, 'Road: trip'), isTrue);
      expect(saved!['name'], 'Road_ trip.m3u8');

      onPhone = onPhone.sublist(1);
      container.invalidate(scannedLibraryProvider);
      picked = file(saved!);
      final result = await transfer.importPlaylist();
      expect(result, (name: 'Road: trip', added: 1, missing: 1));
    });

    test('importing nothing usable creates no playlist', () async {
      final transfer = container.read(transferProvider);
      expect(await transfer.importPlaylist(), isNull);
      picked = {
        'name': 'x.m3u',
        'bytes': Uint8List.fromList(utf8.encode('/q')),
      };
      await expectLater(transfer.importPlaylist(), throwsFormatException);
      expect(await db.playlists(), isEmpty);
    });

    test('a backup restores onto a fresh install, twice over', () async {
      final playlists = container.read(playlistControllerProvider);
      await playlists.toggleFavourite(onPhone[1]);
      final id = await playlists.create('Mix');
      await playlists.addTracks(id, onPhone);
      await db.recordPlay(3);
      container
          .read(savedStateProvider.notifier)
          .put(AppDatabase.themeModeStateKey, 'dark');
      expect(await container.read(transferProvider).exportBackup(), isTrue);

      // Another phone: same music, but new ids.
      container.dispose();
      await db.close();
      onPhone = [
        for (final track in onPhone)
          fakeTrack(
            track.id + 100,
            title: track.title,
            artist: track.artist,
            path: track.path,
          ),
      ];
      picked = file(saved!);
      await handler.dispose();
      handler = PurePlayerAudioHandler(MediaStoreService());
      await handler.init();
      container = start();

      for (final added in [5, 0]) {
        final result = await container.read(transferProvider).importBackup();
        expect(result!.added, added);
        expect(result.missing, 0);
        final restored = await db.playlists();
        expect([for (final p in restored) p.trackCount], [1, 4]);
        expect(restored.first.isFavourites, isTrue);
      }
      await container.read(playStatsProvider.future);
      expect(
        container.read(smartListProvider(SmartList.mostPlayed)).single.id,
        103,
      );
      expect(
        container.read(savedStateProvider)[AppDatabase.themeModeStateKey],
        'dark',
      );
    });
  });
}
