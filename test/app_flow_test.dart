import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pureplayer/main.dart';
import 'package:pureplayer/providers/library_providers.dart';
import 'package:pureplayer/providers/playback_providers.dart';
import 'package:pureplayer/services/audio_handler.dart';
import 'package:pureplayer/services/database.dart';
import 'package:pureplayer/services/media_store_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fake_just_audio.dart';

/// Set to a directory to save a picture of each screen there.
final _shots = Platform.environment['SCREENSHOT_DIR'];

Map<String, Object?> _row(
  int id,
  String title,
  String artist,
  String album,
  int albumId,
  String genre,
  String path,
) => {
  'id': id,
  'title': title,
  'artist': artist,
  'album': album,
  'albumId': albumId,
  'durationMs': 180000 + id * 7000,
  'path': path,
  'dateAdded': 1700000000 + id,
  'size': 9000000 + id * 100000,
  'trackNumber': id,
  'genre': genre,
  'albumArtist': null,
};

final _rows = [
  _row(1, 'Still Water', 'Ana Reef', 'Tide', 1, 'Ambient', '/m/Tide/1.flac'),
  _row(2, 'Undertow', 'Ana Reef', 'Tide', 1, 'Ambient', '/m/Tide/2.flac'),
  _row(3, 'Night Bus', 'The Lamps', 'City', 2, 'Indie', '/m/City/3.mp3'),
  _row(4, 'Neon Rain', 'The Lamps', 'City', 2, 'Indie', '/m/City/4.mp3'),
  _row(5, 'Open Road', 'Kilo', 'Miles', 3, 'Rock', '/m/Miles/5.m4a'),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  setUpAll(() async {
    if (_shots == null) return;
    // Tests otherwise draw every glyph as a box.
    final fonts =
        '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/'
        'material_fonts';
    for (final (family, file) in [
      ('Roboto', 'Roboto-Regular.ttf'),
      ('MaterialIcons', 'MaterialIcons-Regular.otf'),
    ]) {
      final bytes = File('$fonts/$file').readAsBytesSync();
      await (FontLoader(
        family,
      )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    }
  });

  testWidgets('browse, queue, favourite and theme', (tester) async {
    tester.view
      ..physicalSize = const Size(1080, 2280)
      ..devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    final shared = <Object?>[];
    final native = FakeJustAudio.install();
    fakeMediaStore(
      (call) async => switch (call.method) {
        'permissionStatus' => 'granted',
        'queryTracks' => _rows,
        'shareTrack' => (shared..add(call.arguments)).isNotEmpty,
        _ => null,
      },
    );

    final mediaStore = MediaStoreService();
    final db = AppDatabase(
      factoryOverride: databaseFactoryFfiNoIsolate,
      pathOverride: inMemoryDatabasePath,
    );
    final handler = PurePlayerAudioHandler(mediaStore);

    // Lets platform replies and SQLite finish, which fake time alone cannot.
    Future<void> settle() async {
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await settle();
    }

    Future<void> shot(String name) async {
      if (_shots == null) return;
      await expectLater(
        find.byType(PurePlayerApp),
        matchesGoldenFile('$_shots/$name.png'),
      );
    }

    await tester.runAsync(handler.init);
    final container = ProviderContainer(
      overrides: [
        mediaStoreProvider.overrideWithValue(mediaStore),
        databaseProvider.overrideWithValue(db),
        audioHandlerProvider.overrideWithValue(handler),
      ],
    );
    startPlayer(container);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PurePlayerApp(),
      ),
    );
    await settle();
    expect(find.text('5 of 5 tracks'), findsOneWidget);

    // Browse to an album and play it.
    await tap(find.text('Albums'));
    await shot('1-albums');
    await tap(find.text('Tide'));
    await tap(find.text('Play'));
    expect(handler.currentTrack!.title, 'Still Water');
    await shot('2-album');
    await tap(find.byType(BackButton));

    // Queue a song from elsewhere, and make it a favourite.
    await tap(find.text('Songs'));
    await tap(find.byTooltip('More').first); // Neon Rain sorts first
    await shot('3-actions');
    await tap(find.text('Play next'));
    await tap(find.byTooltip('More').first);
    await tap(find.text('Add to favourites'));
    await tap(find.byTooltip('More').first);
    expect(find.text('Remove from favourites'), findsOneWidget);
    await tap(find.text('Share'));
    expect(shared.single, {'songId': 4, 'title': 'Neon Rain'});

    await tap(find.text('Playlists'));
    expect(find.text('Favourites'), findsOneWidget);
    expect(find.text('Recently added'), findsOneWidget);
    await shot('3b-playlists');
    await tap(find.text('Recently added'));
    await tap(find.byType(BackButton));
    await tap(find.text('Library'));

    // Long press, tick two more, and put all three in a new playlist.
    await tester.longPress(find.text('Undertow'));
    await settle();
    await tap(find.text('Open Road'));
    await tap(find.text('Neon Rain'));
    await shot('3c-selecting');
    expect(find.text('3'), findsOneWidget);
    await tap(find.byTooltip('Add to playlist'));
    await tap(find.text('New playlist'));
    await tester.enterText(find.byType(TextField).last, 'Mix');
    await tap(find.text('Save'));
    expect(find.byTooltip('Stop selecting'), findsNothing);
    await tap(find.text('Playlists'));
    expect(find.textContaining('3 tracks'), findsOneWidget);
    await tap(find.text('Mix'));
    await shot('3d-playlist');

    // Take two out again, then leave selecting with Back.
    await tester.longPress(find.text('Undertow'));
    await settle();
    await tap(find.text('Open Road'));
    await tap(find.byTooltip('Remove from playlist'));
    expect(find.text('Undertow'), findsNothing);
    await tester.longPress(find.text('Neon Rain').first);
    await settle();
    await tester.binding.handlePopRoute();
    await settle();
    expect(find.byTooltip('Stop selecting'), findsNothing);
    expect(find.text('Neon Rain'), findsWidgets);
    await tap(find.byType(BackButton));
    await tap(find.text('Library'));

    // Hide a folder, and switch to dark.
    await tap(find.byType(PopupMenuButton<VoidCallback>));
    await tap(find.text('Settings'));
    await tap(find.text('Folders'));
    await shot('3e-folders');
    await tap(find.text('Miles'));
    await tap(find.byType(BackButton));
    expect(find.text('1 hidden'), findsOneWidget);
    await shot('3f-settings');
    await tap(find.text('Theme'));
    await tap(find.text('Dark'));
    await tap(find.byType(BackButton));
    expect(find.text('4 of 4 tracks'), findsOneWidget);
    await shot('4-songs-dark');
    expect(
      Theme.of(tester.element(find.text('Library').first)).brightness,
      Brightness.dark,
    );

    // The player, its sleep timer and the queue.
    await tap(find.text('Still Water').last);
    await shot('5-player-dark');
    await tap(find.byTooltip('Sound'));
    await tap(find.text('Bass boost'));
    await shot('5b-sound-dark');
    expect(native.player.equalizerOn, isTrue);
    expect(native.player.bandGains.first, 5, reason: 'limited by the phone');
    await tap(find.byType(BackButton));
    await tap(find.byTooltip('Sleep timer'));
    await tap(find.text('End of this track'));
    expect(find.byTooltip('Sleep timer (on)'), findsOneWidget);

    await tap(find.byTooltip('Queue'));
    await shot('6-queue-dark');
    expect(find.text('Up next'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Neon Rain')).dy,
      lessThan(tester.getTopLeft(find.text('Undertow')).dy),
    );
    await tap(find.byTooltip('Remove from queue').first);
    expect(find.text('Neon Rain'), findsNothing);
    await tap(find.text('Clear'));
    expect(find.text('Nothing up next'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    container.dispose();
    // Not awaited: these finish on futures that only fake time moves along.
    unawaited(handler.dispose());
    unawaited(db.close());
    await settle();
  });
}
