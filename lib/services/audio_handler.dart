import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart';

import '../models/play_queue.dart';
import '../models/playback_mode.dart';
import '../models/player_source.dart';
import '../models/sound_settings.dart';
import '../models/track.dart';
import 'media_browser.dart';
import 'media_store_service.dart';
import 'queue_shuffle_order.dart';

/// Owns the single [AudioPlayer] and bridges it to the platform's media
/// session, which is what gives PurePlayer notification and lock-screen
/// controls and keeps playback alive in the background.
class PurePlayerAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  PurePlayerAudioHandler(this._mediaStore);

  final MediaStoreService _mediaStore;

  /// Skips past unreadable files by itself, but pauses after several in a row
  /// so that a whole missing folder does not race through the queue.
  late final AudioPlayer _player = AudioPlayer(
    maxSkipsOnError: 5,
    audioPipeline: AudioPipeline(androidAudioEffects: [equalizer]),
  );

  final AndroidEqualizer equalizer = AndroidEqualizer();

  /// The latest settings, for when the equalizer's bands become known.
  SoundSettings _sound = const SoundSettings();

  /// Set once the providers exist. Android Auto can ask for the library before
  /// that, so requests wait for it.
  final Completer<MediaBrowser> _browser = Completer();

  Set<int> _favouriteIds = const {};

  final StreamController<Track> _failedTracks = StreamController.broadcast();
  final StreamController<bool> _trackEnded = StreamController.broadcast();

  QueueShuffleOrder _shuffleOrder = QueueShuffleOrder();

  /// The last queue edit, which the next one waits for; see [_edit].
  Future<void> _lastEdit = Future.value();

  /// Counts [loadQueue] calls, so an overtaken one can tell.
  int _loadCount = 0;
  bool _loading = false;

  /// The queue as [Track]s, kept parallel to [queue] so the UI does not have to
  /// round-trip through [MediaItem] to get at the original metadata.
  List<Track> _tracks = const [];

  PlaybackSource? _source;

  AudioPlayer get player => _player;

  List<Track> get tracks => _tracks;

  /// Where the current queue came from, or `null` if nothing is loaded.
  PlaybackSource? get source => _source;

  void attachBrowser(MediaBrowser browser) => _browser.complete(browser);

  /// Keeps the heart in the notification and the car up to date.
  set favouriteIds(Set<int> ids) {
    _favouriteIds = ids;
    playbackState.add(_toPlaybackState());
  }

  /// Shows [message] in the car. The next playback event clears it.
  void reportProblem(String message) =>
      playbackState.add(_toPlaybackState().copyWith(errorMessage: message));

  Future<void> applySound(SoundSettings settings) async {
    _sound = settings;
    await _player.setSpeed(settings.speed);
    await _player.setSkipSilenceEnabled(settings.skipSilence);
    await equalizer.setEnabled(settings.equalizerOn);
    // Only completes once something has been loaded.
    unawaited(equalizer.parameters.then(_applyGains));
  }

  Future<void> _applyGains(AndroidEqualizerParameters parameters) async {
    for (final band in parameters.bands) {
      final gain = _sound
          .gainOf(band.index)
          .clamp(parameters.minDecibels, parameters.maxDecibels);
      if (band.gain != gain) await band.setGain(gain);
    }
  }

  /// True while a new queue is being loaded, when the player's index and
  /// position may still describe the old one.
  bool get isLoading => _loading;

  /// Tracks that could not be played and were skipped.
  Stream<Track> get failedTracks => _failedTracks.stream;

  /// Fires when a track plays to its end: true if playback moved on (or looped)
  /// to another, false if that was the end of the queue.
  Stream<bool> get trackEnded => _trackEnded.stream;

  /// The queue in play order, updated on every edit, skip and shuffle.
  Stream<PlayQueue> get playQueue => _player.sequenceStateStream.map((state) {
    final sequence = state.sequence;
    final order = state.shuffleModeEnabled
        ? state.shuffleIndices
        : [for (var i = 0; i < sequence.length; i++) i];
    return PlayQueue(
      entries: [
        for (final index in order)
          QueueEntry(
            id: sequence[index],
            index: index,
            track: sequence[index].tag as Track,
          ),
      ],
      position: order.indexOf(state.currentIndex ?? -1),
    );
  });

  /// Shuffle and repeat as the player currently has them. The player is the
  /// single source of truth for both, so a change made from the notification
  /// or the lock screen reads back the same as one made in the app.
  PlaybackMode get mode => PlaybackMode(
    shuffle: _player.shuffleModeEnabled,
    repeat: switch (_player.loopMode) {
      LoopMode.off => RepeatSetting.off,
      LoopMode.all => RepeatSetting.all,
      LoopMode.one => RepeatSetting.one,
    },
  );

  Track? get currentTrack {
    final index = _player.currentIndex;
    if (index == null || index < 0 || index >= _tracks.length) return null;
    return _tracks[index];
  }

  Future<void> init() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());

    _player.playbackEventStream
        .map((_) => _toPlaybackState())
        .listen(playbackState.add, onError: (Object _) {});

    // The player does the skipping (see [_player]); this only reports it.
    _player.errorStream.listen((error) {
      final index = error.index ?? _player.currentIndex;
      if (index != null && index >= 0 && index < _tracks.length) {
        _failedTracks.add(_tracks[index]);
      }
    });

    _player.positionDiscontinuityStream.listen((change) {
      // Editing the queue around the current track can look like an advance
      // too, but only a real one lands at the start of a track.
      if (change.reason == PositionDiscontinuityReason.autoAdvance &&
          _player.position < const Duration(seconds: 2)) {
        _trackEnded.add(true);
      }
    });

    // just_audio stays "playing" at the end of the queue, with nothing left to
    // play. Rewind and pause instead, so the play button works again.
    _player.processingStateStream
        .where((state) => state == ProcessingState.completed)
        .listen((_) => unawaited(_rewindQueue()));

    _player.currentIndexStream.listen((index) {
      final items = queue.value;
      if (index != null && index >= 0 && index < items.length) {
        mediaItem.add(items[index]);
        unawaited(_attachArtwork(index));
        // The heart depends on the track as well.
        playbackState.add(_toPlaybackState());
      }
    });

    // MediaStore's duration can be missing or wrong; once the decoder reports
    // the real one, correct the item the notification is showing.
    _player.durationStream.listen((duration) {
      final current = mediaItem.value;
      if (duration != null && current != null && current.duration != duration) {
        mediaItem.add(current.copyWith(duration: duration));
      }
    });
  }

  Future<void> _rewindQueue() async {
    _trackEnded.add(false);
    await _player.pause();
    await _player.seek(
      Duration.zero,
      index: _player.effectiveIndices.firstOrNull,
    );
  }

  /// Starts playback without waiting for it to finish.
  ///
  /// [AudioPlayer.play] only completes once playback pauses or ends, so
  /// awaiting it would hold up whatever comes next for the length of a song.
  /// Failures arrive through [failedTracks].
  void _startPlaying() => unawaited(_player.play().catchError((Object _) {}));

  /// Runs queue edits one at a time. Each works from indices that the one
  /// before it may change.
  Future<void> _edit(Future<void> Function() action) {
    final result = _lastEdit.then((_) => action());
    _lastEdit = result.catchError((Object _) {});
    return result;
  }

  AudioSource _toSource(Track track) =>
      AudioSource.file(track.path, tag: track);

  /// Replaces the queue with [tracks] and cues [initialIndex].
  ///
  /// Pass `autoPlay: false` when restoring saved state on launch, so the app
  /// comes back ready to resume rather than playing on its own.
  Future<void> loadQueue(
    List<Track> tracks, {
    required PlaybackSource source,
    int initialIndex = 0,
    Duration initialPosition = Duration.zero,
    bool autoPlay = true,
  }) async {
    if (tracks.isEmpty) {
      await clearQueue();
      return;
    }

    _tracks = List.unmodifiable(tracks);
    _source = source;

    // Built without artwork: resolving art for every entry up front would fire
    // one platform call per track before playback could even start. The
    // notification only ever shows the current item, so art is fetched for that
    // one alone, as the index changes.
    final items = [for (final track in tracks) _toMediaItem(track)];
    queue.add(items);

    final index = initialIndex.clamp(0, tracks.length - 1);
    mediaItem.add(items[index]);
    unawaited(_attachArtwork(index));

    final load = ++_loadCount;
    _loading = true;
    try {
      // Loading rolls the new shuffle order, with the cued track first.
      await _player.setAudioSources(
        [for (final track in tracks) _toSource(track)],
        initialIndex: index,
        initialPosition: initialPosition,
        shuffleOrder: _shuffleOrder = QueueShuffleOrder(),
      );
    } on PlayerInterruptedException {
      // The user already picked something else, which is now loading.
      return;
    } on PlayerException {
      // The first file is unreadable. Carry on: the player skips to the next.
    } finally {
      if (load == _loadCount) _loading = false;
    }

    if (autoPlay && load == _loadCount) _startPlaying();
  }

  /// Queues [tracks] right after the current one, or plays them if nothing is
  /// queued.
  Future<void> playNext(List<Track> tracks) => _insert(tracks, next: true);

  /// Queues [tracks] after everything else, or plays them if nothing is queued.
  Future<void> addToQueue(List<Track> tracks) => _insert(tracks, next: false);

  Future<void> _insert(List<Track> tracks, {required bool next}) =>
      _edit(() async {
        if (tracks.isEmpty) return;
        final current = _player.currentIndex;
        if (_tracks.isEmpty || current == null) {
          return loadQueue(tracks, source: const LibrarySource());
        }

        final index = next ? current + 1 : _tracks.length;
        _tracks = List.unmodifiable([..._tracks]..insertAll(index, tracks));
        queue.add([...queue.value]..insertAll(index, tracks.map(_toMediaItem)));

        if (next) {
          _shuffleOrder.insertPosition =
              _shuffleOrder.indices.indexOf(current) + 1;
        }
        await _player.insertAudioSources(index, [
          for (final track in tracks) _toSource(track),
        ]);
      });

  Future<void> clearQueue() async {
    _tracks = const [];
    _source = null;
    queue.add(const []);
    mediaItem.add(null);
    await _player.stop();
    await _player.clearAudioSources();
  }

  /// Moves a queue entry, mirroring a drag-and-drop reorder in a playlist.
  Future<void> moveTrack(int oldIndex, int newIndex) => _edit(() async {
    if (oldIndex < 0 || oldIndex >= _tracks.length) return;
    final target = newIndex.clamp(0, _tracks.length - 1);
    if (target == oldIndex) return;

    final tracks = [..._tracks];
    tracks.insert(target, tracks.removeAt(oldIndex));
    _tracks = List.unmodifiable(tracks);

    final items = [...queue.value];
    items.insert(target, items.removeAt(oldIndex));
    queue.add(items);

    // A shuffled queue plays in its own order, which this should not disturb.
    _shuffleOrder.insertPosition = _shuffleOrder.indices.indexOf(oldIndex);
    await _player.moveAudioSource(oldIndex, target);
  });

  /// Moves an entry within the play order: with shuffle off that is the queue
  /// itself, with shuffle on only the shuffled order changes.
  Future<void> moveInPlayOrder(int from, int to) {
    if (!_player.shuffleModeEnabled) return moveTrack(from, to);
    return _edit(() async {
      final order = [..._shuffleOrder.indices];
      if (from < 0 || from >= order.length || from == to) return;
      order.insert(to.clamp(0, order.length - 1), order.removeAt(from));
      _shuffleOrder.arrange(order);
      await _player.shuffle();
    });
  }

  /// Drops everything except the current track.
  Future<void> clearAllButCurrent() => _edit(() async {
    final index = _player.currentIndex;
    if (index == null || index >= _tracks.length) return;

    final end = _tracks.length;
    _tracks = List.unmodifiable([_tracks[index]]);
    queue.add([queue.value[index]]);
    if (index + 1 < end) await _player.removeAudioSourceRange(index + 1, end);
    if (index > 0) await _player.removeAudioSourceRange(0, index);
  });

  /// Removes the entry at [index].
  Future<void> removeTrackAt(int index) => _edit(() async {
    if (index < 0 || index >= _tracks.length) return;
    final wasCurrent = index == _player.currentIndex;

    final tracks = [..._tracks]..removeAt(index);
    _tracks = List.unmodifiable(tracks);

    final items = [...queue.value]..removeAt(index);
    queue.add(items);

    await _player.removeAudioSourceAt(index);
    if (tracks.isEmpty) {
      _source = null;
      mediaItem.add(null);
      await _player.stop();
    } else if (wasCurrent) {
      // The next track slides into the same index, so the index stream stays
      // silent and the notification would keep showing the removed one.
      final current = _player.currentIndex ?? 0;
      if (current < items.length) {
        mediaItem.add(items[current]);
        unawaited(_attachArtwork(current));
      }
    }
  });

  /// Turns shuffle on or off for the current queue.
  ///
  /// Switching it on re-rolls the order rather than reusing the last one, so
  /// two shuffles of the same playlist do not play the same sequence.
  Future<void> setShuffleEnabled(bool enabled) async {
    if (enabled && !_player.shuffleModeEnabled && _tracks.isNotEmpty) {
      _shuffleOrder.reroll();
      await _player.shuffle();
    }
    await _player.setShuffleModeEnabled(enabled);
    playbackState.add(_toPlaybackState());
  }

  Future<void> setRepeat(RepeatSetting repeat) async {
    await _player.setLoopMode(switch (repeat) {
      RepeatSetting.off => LoopMode.off,
      RepeatSetting.all => LoopMode.all,
      RepeatSetting.one => LoopMode.one,
    });
    playbackState.add(_toPlaybackState());
  }

  Future<void> setPlaybackMode(PlaybackMode mode) async {
    await setRepeat(mode.repeat);
    await setShuffleEnabled(mode.shuffle);
  }

  /// Runs a skip that would otherwise be swallowed by [LoopMode.one].
  ///
  /// just_audio treats the current item as its own next and previous while
  /// repeating one track, which is right when a track ends on its own but
  /// wrong for a deliberate tap on next or previous. Borrowing [LoopMode.all]
  /// for the jump moves off the track and still wraps at the ends.
  Future<void> _skipPastRepeatOne(Future<void> Function() skip) async {
    final loopMode = _player.loopMode;
    if (loopMode != LoopMode.one) return skip();

    await _player.setLoopMode(LoopMode.all);
    try {
      await skip();
    } finally {
      await _player.setLoopMode(loopMode);
    }
  }

  MediaItem _toMediaItem(Track track) => MediaItem(
    id: track.path,
    title: track.title,
    artist: track.artist,
    album: track.album,
    duration: track.duration,
    extras: {'trackId': track.id},
  );

  /// Fills in the artwork URI for the queue entry at [index] and re-emits it.
  ///
  /// audio_service addresses notification artwork by URI, so the thumbnail has
  /// to be spilled to a cache file first. Silently does nothing when the track
  /// has no art, or when the user has already moved on to another one.
  Future<void> _attachArtwork(int index) async {
    if (index < 0 || index >= _tracks.length) return;
    final track = _tracks[index];

    final artUri = await _mediaStore.artworkUri(track);
    if (artUri == null) return;

    final items = queue.value;
    if (index >= items.length || items[index].id != track.path) return;

    final updated = items[index].copyWith(artUri: artUri);
    queue.add([...items]..[index] = updated);

    // Only refresh what the notification is showing if it is still this track.
    if (_player.currentIndex == index) mediaItem.add(updated);
  }

  static const _favouriteAction = 'favourite';
  static const _shuffleAction = 'shuffle';

  static final _addFavouriteControl = MediaControl.custom(
    androidIcon: 'drawable/ic_car_favourite_off',
    label: 'Add to favourites',
    name: _favouriteAction,
  );
  static final _removeFavouriteControl = MediaControl.custom(
    androidIcon: 'drawable/ic_car_favourite_on',
    label: 'Remove from favourites',
    name: _favouriteAction,
  );
  static final _shuffleOnControl = MediaControl.custom(
    androidIcon: 'drawable/ic_car_shuffle_off',
    label: 'Turn shuffle on',
    name: _shuffleAction,
  );
  static final _shuffleOffControl = MediaControl.custom(
    androidIcon: 'drawable/ic_car_shuffle_on',
    label: 'Turn shuffle off',
    name: _shuffleAction,
  );

  PlaybackState _toPlaybackState() => PlaybackState(
    controls: [
      MediaControl.skipToPrevious,
      if (_player.playing) MediaControl.pause else MediaControl.play,
      MediaControl.skipToNext,
      _favouriteIds.contains(currentTrack?.id)
          ? _removeFavouriteControl
          : _addFavouriteControl,
      _player.shuffleModeEnabled ? _shuffleOffControl : _shuffleOnControl,
    ],
    systemActions: const {
      MediaAction.seek,
      MediaAction.seekForward,
      MediaAction.seekBackward,
      MediaAction.setShuffleMode,
      MediaAction.setRepeatMode,
      MediaAction.skipToQueueItem,
      MediaAction.playFromMediaId,
      MediaAction.playFromSearch,
    },
    androidCompactActionIndices: const [0, 1, 2],
    processingState: switch (_player.processingState) {
      ProcessingState.idle => AudioProcessingState.idle,
      ProcessingState.loading => AudioProcessingState.loading,
      ProcessingState.buffering => AudioProcessingState.buffering,
      ProcessingState.ready => AudioProcessingState.ready,
      ProcessingState.completed => AudioProcessingState.completed,
    },
    playing: _player.playing,
    updatePosition: _player.position,
    bufferedPosition: _player.bufferedPosition,
    speed: _player.speed,
    queueIndex: _player.currentIndex,
    repeatMode: switch (_player.loopMode) {
      LoopMode.off => AudioServiceRepeatMode.none,
      LoopMode.all => AudioServiceRepeatMode.all,
      LoopMode.one => AudioServiceRepeatMode.one,
    },
    shuffleMode: _player.shuffleModeEnabled
        ? AudioServiceShuffleMode.all
        : AudioServiceShuffleMode.none,
  );

  // ------------------------------------------------- audio_service overrides

  /// A play button on a headset or in the car may be pressed before anything
  /// has been loaded, in which case the last session is picked up again.
  @override
  Future<void> play() async {
    if (_tracks.isEmpty) return (await _browser.future).resume();
    _startPlaying();
  }

  @override
  Future<List<MediaItem>> getChildren(
    String parentMediaId, [
    Map<String, dynamic>? options,
  ]) async => (await _browser.future).children(parentMediaId);

  /// audio_service calls this once per list and tells the car on every event.
  @override
  ValueStream<Map<String, dynamic>> subscribeToChildren(String parentMediaId) =>
      BehaviorSubject()..addStream(
        Stream.fromFuture(_browser.future)
            .asyncExpand((browser) => browser.changesTo(parentMediaId))
            .debounceTime(const Duration(seconds: 1))
            .map((_) => const {}),
      );

  @override
  Future<List<MediaItem>> search(
    String query, [
    Map<String, dynamic>? extras,
  ]) async => (await _browser.future).search(query);

  @override
  Future<void> playFromMediaId(
    String mediaId, [
    Map<String, dynamic>? extras,
  ]) async => (await _browser.future).playItem(mediaId);

  @override
  Future<void> playFromSearch(
    String query, [
    Map<String, dynamic>? extras,
  ]) async => (await _browser.future).playSearch(query, extras);

  @override
  Future<dynamic> customAction(
    String name, [
    Map<String, dynamic>? extras,
  ]) async {
    final browser = await _browser.future;
    switch (name) {
      case _favouriteAction:
        final track = currentTrack;
        if (track != null) await browser.toggleFavourite(track);
      case _shuffleAction:
        await browser.toggleShuffle();
    }
  }

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> skipToNext() => _skipPastRepeatOne(_player.seekToNext);

  @override
  Future<void> skipToPrevious() => _skipPastRepeatOne(_player.seekToPrevious);

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) =>
      setRepeat(switch (repeatMode) {
        AudioServiceRepeatMode.none => RepeatSetting.off,
        AudioServiceRepeatMode.one => RepeatSetting.one,
        AudioServiceRepeatMode.all ||
        AudioServiceRepeatMode.group => RepeatSetting.all,
      });

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) =>
      setShuffleEnabled(shuffleMode != AudioServiceShuffleMode.none);

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _tracks.length) return;
    await _player.seek(Duration.zero, index: index);
    _startPlaying();
  }

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }

  Future<void> dispose() async {
    await _player.dispose();
    await _failedTracks.close();
    await _trackEnded.close();
  }
}
