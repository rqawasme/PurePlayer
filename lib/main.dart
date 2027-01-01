import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers/car_browser.dart';
import 'providers/favourites_providers.dart';
import 'providers/library_providers.dart';
import 'providers/playback_providers.dart';
import 'providers/saved_state_provider.dart';
import 'providers/sound_provider.dart';
import 'providers/theme_provider.dart';
import 'screens/launch_screen.dart';
import 'services/audio_handler.dart';
import 'services/database.dart';
import 'services/media_store_service.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Both are shared with the audio handler, which is built before the widget
  // tree exists — hence the provider overrides below rather than plain
  // provider defaults.
  final mediaStore = MediaStoreService();
  final database = AppDatabase();

  // Binds the handler to the platform media session, which is what keeps
  // playback running in the background and puts controls on the lock screen.
  final handler = await AudioService.init(
    builder: () => PurePlayerAudioHandler(mediaStore),
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.pureplayer.app.channel.audio',
      androidNotificationChannelName: 'PurePlayer playback',
      androidNotificationChannelDescription: 'Controls for the current track',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
      androidBrowsableRootExtras: {
        'android.media.browse.SEARCH_SUPPORTED': true,
        AndroidContentStyle.supportedKey: true,
        AndroidContentStyle.browsableHintKey:
            AndroidContentStyle.listItemHintValue,
        AndroidContentStyle.playableHintKey:
            AndroidContentStyle.listItemHintValue,
      },
    ),
  );
  await handler.init();

  final container = ProviderContainer(
    overrides: [
      mediaStoreProvider.overrideWithValue(mediaStore),
      databaseProvider.overrideWithValue(database),
      audioHandlerProvider.overrideWithValue(handler),
      initialStateProvider.overrideWithValue(await _readState(database)),
    ],
  );
  startPlayer(container);

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const PurePlayerApp(),
    ),
  );
}

/// Settings are a nicety: if they cannot be read, start with the defaults.
Future<Map<String, String>> _readState(AppDatabase database) async {
  try {
    return await database.readAllState();
  } on Exception {
    return const {};
  }
}

/// Connects the player to the library, favourites and sound settings.
///
/// Kept apart from the widgets because Android Auto and headset buttons can
/// start the app without ever showing it.
void startPlayer(ProviderContainer container) {
  final handler = container.read(audioHandlerProvider);
  container
    ..listen(
      favouriteIdsProvider,
      (_, ids) => handler.favouriteIds = ids,
      fireImmediately: true,
    )
    ..listen(soundProvider, (_, _) {});
  handler.attachBrowser(CarBrowser(container));
}

class PurePlayerApp extends ConsumerWidget {
  const PurePlayerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      title: 'PurePlayer',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ref.watch(themeModeProvider),
      home: const LaunchScreen(),
    );
  }
}
