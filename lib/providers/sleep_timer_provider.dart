import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'playback_providers.dart';

/// When playback will stop by itself.
@immutable
sealed class SleepTimer {
  const SleepTimer();
}

class SleepAt extends SleepTimer {
  const SleepAt(this.time);

  final DateTime time;
}

class SleepAfterTrack extends SleepTimer {
  const SleepAfterTrack();
}

/// The running sleep timer, or null when none is set.
///
/// Not persisted: a timer from last night should not stop this morning's music.
final sleepTimerProvider = NotifierProvider<SleepTimerNotifier, SleepTimer?>(
  SleepTimerNotifier.new,
);

class SleepTimerNotifier extends Notifier<SleepTimer?> {
  Timer? _timer;

  @override
  SleepTimer? build() {
    final subscription = ref
        .watch(audioHandlerProvider)
        .trackEnded
        .listen(_onTrackEnded);
    ref.onDispose(() {
      _timer?.cancel();
      subscription.cancel();
    });
    return null;
  }

  void startFor(Duration duration) {
    _timer?.cancel();
    _timer = Timer(duration, () {
      state = null;
      unawaited(ref.read(audioHandlerProvider).pause());
    });
    state = SleepAt(DateTime.now().add(duration));
  }

  void stopAfterTrack() {
    _timer?.cancel();
    state = const SleepAfterTrack();
  }

  void cancel() {
    _timer?.cancel();
    state = null;
  }

  Future<void> _onTrackEnded(bool movedOn) async {
    if (state is! SleepAfterTrack) return;
    state = null;
    if (!movedOn) return;
    // The player has already rolled into the next track; leave it cued from
    // the start for when the user comes back.
    final handler = ref.read(audioHandlerProvider);
    await handler.pause();
    await handler.seek(Duration.zero);
  }
}
