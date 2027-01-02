import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pureplayer/models/play_queue.dart';
import 'package:pureplayer/models/player_source.dart';
import 'package:pureplayer/models/track.dart';
import 'package:pureplayer/providers/library_providers.dart';
import 'package:pureplayer/providers/playback_providers.dart';
import 'package:pureplayer/providers/playlist_providers.dart';
import 'package:pureplayer/providers/sleep_timer_provider.dart';
import 'package:pureplayer/services/audio_handler.dart';
import 'package:pureplayer/services/database.dart';
import 'package:pureplayer/services/media_store_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_just_audio.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late FakeJustAudio native;
  late PurePlayerAudioHandler handler;
  late AppDatabase db;
  late ProviderContainer container;
  late PlaybackController controller;
  late PlayQueue queue;

  const source = LibrarySource();
  final five = [for (var id = 1; id <= 5; id++) fakeTrack(id)];

  setUp(() async {
    native = FakeJustAudio.install();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel(MediaStoreService.channelName),
          (_) async => null,
        );
    db = AppDatabase(
      factoryOverride: databaseFactoryFfi,
      pathOverride: inMemoryDatabasePath,
    );
    handler = PurePlayerAudioHandler(MediaStoreService());
    await handler.init();
    handler.playQueue.listen((value) => queue = value);
    container = ProviderContainer(
      overrides: [
        audioHandlerProvider.overrideWithValue(handler),
        databaseProvider.overrideWithValue(db),
      ],
    );
    controller = container.read(playbackControllerProvider);
  });

  tearDown(() async {
    await settle();
    container.dispose();
    await handler.dispose();
    await db.close();
  });

  List<int> order() => [for (final entry in queue.entries) entry.track.id];
  List<int> upNext() => [for (final entry in queue.upNext) entry.track.id];

  /// What the fake decoder would play, which must agree with the UI's view.
  List<String> nativeOrder() {
    final player = native.player;
    return [
      for (final index
          in player.shuffled
              ? player.shuffleOrder
              : [for (var i = 0; i < player.uris.length; i++) i])
        player.uris[index],
    ];
  }

  void expectInStep() {
    expect(nativeOrder(), [for (final id in order()) endsWith('/t$id.mp3')]);
    expect(
      [for (final item in handler.queue.value) item.extras!['trackId']],
      [for (final track in handler.tracks) track.id],
    );
  }

  Future<Map<String, Object?>?> saved() async {
    final raw = await db.readState(AppDatabase.resumeStateKey);
    return raw == null ? null : jsonDecode(raw) as Map<String, Object?>;
  }

  group('resume snapshot', () {
    test('playAll returns while the track is still playing', () async {
      await controller
          .playAll(five, source: source)
          .timeout(const Duration(seconds: 2));
      expect(handler.player.playing, isTrue);
    });

    test('is rewritten during playback, without a pause', () async {
      await controller.playAll(five, source: source, index: 1);
      await settle();
      native.player.finishTrack();

      // The save interval is five seconds.
      await Future<void>.delayed(const Duration(milliseconds: 5300));
      expect(handler.player.playing, isTrue);
      expect((await saved())!['index'], 2);
      expect((await saved())!['positionMs'], greaterThan(0));
    });

    test('is written when something other than the app pauses', () async {
      await controller.playAll(five, source: source);
      await settle();
      await handler.skipToNext();
      await handler.pause();
      await settle();
      expect((await saved())!['index'], 1);
    });
  });

  group('unreadable files', () {
    test('are skipped and reported, and playback carries on', () async {
      native.unreadable.add('/t2.mp3');
      final failed = <Track>[];
      handler.failedTracks.listen(failed.add);

      await controller.playAll(five, source: source);
      await settle();
      native.player.finishTrack();
      await settle();

      expect(failed.map((track) => track.id), [2]);
      expect(handler.currentTrack!.id, 3);
      expect(handler.player.playing, isTrue);
    });

    test('are skipped even as the track that was tapped', () async {
      native.unreadable.add('/t1.mp3');
      await controller.playAll(five, source: source);
      await settle();
      expect(handler.currentTrack!.id, 2);
      expect(handler.player.playing, isTrue);
    });

    test('pause playback rather than loop when nothing is readable', () async {
      native.unreadable.add('/t');
      await controller.playAll(five.sublist(0, 2), source: source);
      await settle();
      expect(handler.player.playing, isFalse);
    });

    test('do not reshuffle what was still to come', () async {
      await controller.shufflePlay(five, source: source);
      await settle();
      final before = order();
      native.unreadable.add('/t${before[1]}.mp3');
      native.player.finishTrack();
      await settle();
      expect(order(), before);
      expect(handler.currentTrack!.id, before[2]);
    });
  });

  test('reaching the end rewinds to the start, paused', () async {
    await controller.playAll(five, source: source, index: 4);
    await settle();
    native.player.finishTrack();
    await settle();
    expect(handler.player.playing, isFalse);
    expect(handler.currentTrack!.id, 1);
  });

  group('queue edits', () {
    test('play next and add to queue', () async {
      await controller.playAll(five, source: source, index: 1);
      await controller.playNext([fakeTrack(8)]);
      await controller.addToQueue([fakeTrack(9)]);
      await settle();
      expect(order(), [1, 2, 8, 3, 4, 5, 9]);
      expect(handler.currentTrack!.id, 2);
      expectInStep();
    });

    test('start playback when nothing is queued', () async {
      await controller.playNext([fakeTrack(8)]);
      await settle();
      expect(handler.currentTrack!.id, 8);
      expect(handler.player.playing, isTrue);
    });

    test('play next is really next while shuffling', () async {
      await controller.shufflePlay(five, source: source);
      await settle();
      native.player.finishTrack();
      await settle();
      final before = order();

      await controller.playNext([fakeTrack(8)]);
      await controller.addToQueue([fakeTrack(9)]);
      await settle();
      expect(
        order(),
        [...before]
          ..insert(2, 8)
          ..add(9),
      );
      expectInStep();

      native.player.finishTrack();
      await settle();
      expect(handler.currentTrack!.id, 8);
    });

    test('reorders the shuffled order, leaving the queue itself', () async {
      await controller.shufflePlay(five, source: source);
      await settle();
      final before = order();
      await controller.moveInQueue(4, 1);
      await settle();
      expect(
        order(),
        [...before]
          ..insert(1, [...before].removeLast())
          ..removeLast(),
      );
      expect([for (final track in handler.tracks) track.id], [1, 2, 3, 4, 5]);
      expectInStep();
    });

    test('reorders with shuffle off', () async {
      await controller.playAll(five, source: source);
      await controller.moveInQueue(4, 1);
      await settle();
      expect(order(), [1, 5, 2, 3, 4]);
      expectInStep();
    });

    test('the same track can be queued twice and removed once', () async {
      await controller.playAll(five.sublist(0, 2), source: source);
      await controller.addToQueue([five[0], five[1]]);
      await settle();
      expect({for (final entry in queue.entries) entry.id}, hasLength(4));
      await controller.removeFromQueue(queue.upNext.last.index);
      await settle();
      expect(order(), [1, 2, 1]);
      expectInStep();
    });

    test('removing the current track updates the notification', () async {
      await controller.playAll(five, source: source, index: 1);
      await settle();
      await controller.removeFromQueue(1);
      await settle();
      expect(handler.currentTrack!.id, 3);
      expect(handler.mediaItem.value!.extras!['trackId'], 3);
    });

    test('clear keeps only the current track', () async {
      for (final shuffle in [false, true]) {
        await controller.playAll(five, source: source, index: 2);
        if (shuffle) await controller.toggleShuffle();
        await controller.clearQueue();
        await settle();
        expect(order(), [3]);
        expect(handler.currentTrack!.id, 3);
        expect(upNext(), isEmpty);
        expectInStep();
      }
    });

    test('changing repeat does not reshuffle', () async {
      await controller.shufflePlay(five, source: source);
      await settle();
      final before = order();
      await controller.cycleRepeat();
      await controller.cycleRepeat();
      await settle();
      expect(order(), before);
    });
  });

  group('playlist reorder', () {
    test('moves the right track when a file is missing', () async {
      final playlists = container.read(playlistControllerProvider);
      final id = await playlists.create('Mix');
      await playlists.addTracks(id, five);

      // Track 1's file is gone, so the queue starts at track 2.
      await controller.playAll(five.sublist(1), source: PlaylistSource(id));
      await settle();
      await playlists.reorder(id, 4, 2); // 1 2 5 3 4
      await settle();
      expect(order(), [2, 5, 3, 4]);
      expect(handler.currentTrack!.id, 2);
      expectInStep();
    });
  });

  group('sleep timer', () {
    test('pauses when the time is up', () async {
      await controller.playAll(five, source: source);
      final notifier = container.read(sleepTimerProvider.notifier);
      notifier.startFor(const Duration(milliseconds: 50));
      expect(container.read(sleepTimerProvider), isA<SleepAt>());
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(handler.player.playing, isFalse);
      expect(container.read(sleepTimerProvider), isNull);
    });

    test('cancelling leaves playback alone', () async {
      await controller.playAll(five, source: source);
      final notifier = container.read(sleepTimerProvider.notifier)
        ..startFor(const Duration(milliseconds: 50));
      notifier.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(handler.player.playing, isTrue);
    });

    test('at the end of a track, stops with the next one cued', () async {
      await controller.playAll(five, source: source);
      await settle();
      container.read(sleepTimerProvider.notifier).stopAfterTrack();

      // A manual skip is not the end of a track.
      await handler.skipToNext();
      await settle();
      expect(handler.player.playing, isTrue);

      native.player.finishTrack();
      await settle();
      expect(handler.player.playing, isFalse);
      expect(handler.currentTrack!.id, 3);
      expect(handler.player.position, Duration.zero);
      expect(container.read(sleepTimerProvider), isNull);
    });
  });
}
