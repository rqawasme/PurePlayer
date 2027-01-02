import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../models/sound_settings.dart';
import '../services/database.dart';
import 'playback_providers.dart';
import 'saved_state_provider.dart';

/// The sound settings. Reading it once, as `main()` does, is enough to have the
/// player follow them from then on.
final soundProvider = NotifierProvider<SoundNotifier, SoundSettings>(
  SoundNotifier.new,
);

class SoundNotifier extends SettingNotifier<SoundSettings> {
  @override
  String get key => AppDatabase.soundStateKey;

  @override
  SoundSettings decode(String? raw) => SoundSettings.decode(raw);

  @override
  String encode(SoundSettings value) => value.encode();

  @override
  SoundSettings build() {
    final settings = super.build();
    unawaited(ref.read(audioHandlerProvider).applySound(settings));
    return settings;
  }
}

/// The phone's equalizer bands. Android only reveals them once something has
/// been loaded into the player.
final equalizerProvider = FutureProvider<AndroidEqualizerParameters>(
  (ref) => ref.watch(audioHandlerProvider).equalizer.parameters,
);
