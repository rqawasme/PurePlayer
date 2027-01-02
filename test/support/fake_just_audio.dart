import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:pureplayer/models/track.dart';
import 'package:pureplayer/services/media_store_service.dart';

/// Stands in for the Android half of just_audio, so that tests run the real
/// `AudioPlayer` and only the decoder is fake.
///
/// As on Android, a play request completes when playback pauses or ends, not
/// when it starts, and an unreadable file drops the player to idle.
class FakeJustAudio extends JustAudioPlatform {
  /// Installs a fresh fake and stubs the audio-focus channel.
  static FakeJustAudio install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.ryanheise.audio_session'),
          (_) async => null,
        );
    final fake = FakeJustAudio();
    JustAudioPlatform.instance = fake;
    return fake;
  }

  /// Ids of tracks whose files cannot be read.
  final Set<String> unreadable = {};

  late FakePlayer player;

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async =>
      player = FakePlayer(request.id, unreadable)
        ..equalizerOn = request.androidAudioEffects.any(
          (effect) => effect.enabled,
        );

  @override
  Future<DisposePlayerResponse> disposePlayer(
    DisposePlayerRequest request,
  ) async {
    player.release();
    return DisposePlayerResponse();
  }
}

class FakePlayer extends AudioPlayerPlatform {
  FakePlayer(super.id, this._unreadable);

  static const trackLength = Duration(minutes: 3);

  final Set<String> _unreadable;
  final _events = StreamController<PlaybackEventMessage>.broadcast();
  final List<String> uris = [];
  List<int> shuffleOrder = [];
  bool shuffled = false;
  int index = 0;
  Duration position = Duration.zero;
  ProcessingStateMessage _state = ProcessingStateMessage.idle;
  Completer<PlayResponse>? _play;

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  void _emit({int? errorCode}) => _events.add(
    PlaybackEventMessage(
      processingState: _state,
      updateTime: DateTime.now(),
      updatePosition: position,
      bufferedPosition: position,
      duration: trackLength,
      icyMetadata: null,
      currentIndex: index,
      androidAudioSessionId: null,
      errorCode: errorCode,
      errorMessage: errorCode == null ? null : 'Source error',
    ),
  );

  void _endPlay() {
    _play?.complete(PlayResponse());
    _play = null;
  }

  void release() {
    _endPlay();
    _events.close();
  }

  bool _open(int next, Duration at) {
    index = next;
    position = at;
    if (_unreadable.any(uris[next].contains)) {
      _state = ProcessingStateMessage.idle;
      _emit(errorCode: 0);
      return false;
    }
    _state = ProcessingStateMessage.ready;
    _emit();
    return true;
  }

  /// Plays the current track to its end.
  void finishTrack() {
    position = trackLength;
    _emit();
    final order = shuffled
        ? shuffleOrder
        : [for (var i = 0; i < uris.length; i++) i];
    final next = order.indexOf(index) + 1;
    if (next < order.length) {
      _open(order[next], Duration.zero);
    } else {
      _state = ProcessingStateMessage.completed;
      _emit();
      _endPlay();
    }
  }

  static String _uri(AudioSourceMessage source) =>
      (source as UriAudioSourceMessage).uri;

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    final source =
        request.audioSourceMessage as ConcatenatingAudioSourceMessage;
    uris
      ..clear()
      ..addAll(source.children.map(_uri));
    shuffleOrder = source.shuffleOrder;
    _state = ProcessingStateMessage.loading;
    _emit();
    if (!_open(
      request.initialIndex ?? 0,
      request.initialPosition ?? Duration.zero,
    )) {
      throw PlatformException(code: '0', message: 'Source error');
    }
    return LoadResponse(duration: trackLength);
  }

  @override
  Future<PlayResponse> play(PlayRequest request) =>
      (_play ??= Completer()).future;

  @override
  Future<PauseResponse> pause(PauseRequest request) async {
    _endPlay();
    return PauseResponse();
  }

  @override
  Future<SeekResponse> seek(SeekRequest request) async {
    _open(request.index ?? index, request.position ?? Duration.zero);
    return SeekResponse();
  }

  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(
    ConcatenatingInsertAllRequest request,
  ) async {
    uris.insertAll(request.index, request.children.map(_uri));
    shuffleOrder = request.shuffleOrder;
    if (request.index <= index) index += request.children.length;
    _emit();
    return ConcatenatingInsertAllResponse();
  }

  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(
    ConcatenatingRemoveRangeRequest request,
  ) async {
    final (start, end) = (request.startIndex, request.endIndex);
    uris.removeRange(start, end);
    shuffleOrder = request.shuffleOrder;
    if (index >= end) {
      index -= end - start;
    } else if (index >= start) {
      index = uris.isEmpty ? 0 : start.clamp(0, uris.length - 1);
      position = Duration.zero;
    }
    _emit();
    return ConcatenatingRemoveRangeResponse();
  }

  @override
  Future<ConcatenatingMoveResponse> concatenatingMove(
    ConcatenatingMoveRequest request,
  ) async {
    final (from, to) = (request.currentIndex, request.newIndex);
    uris.insert(to, uris.removeAt(from));
    shuffleOrder = request.shuffleOrder;
    if (index == from) {
      index = to;
    } else if (from < index && to >= index) {
      index--;
    } else if (from > index && to <= index) {
      index++;
    }
    _emit();
    return ConcatenatingMoveResponse();
  }

  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(
    SetShuffleOrderRequest request,
  ) async {
    shuffleOrder =
        (request.audioSourceMessage as ConcatenatingAudioSourceMessage)
            .shuffleOrder;
    return SetShuffleOrderResponse();
  }

  @override
  Future<SetShuffleModeResponse> setShuffleMode(
    SetShuffleModeRequest request,
  ) async {
    shuffled = request.shuffleMode == ShuffleModeMessage.all;
    return SetShuffleModeResponse();
  }

  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async =>
      SetVolumeResponse();

  double speed = 1;
  bool skipSilence = false;
  bool equalizerOn = false;
  final List<double> bandGains = [0, 0, 0];

  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async {
    speed = request.speed;
    return SetSpeedResponse();
  }

  @override
  Future<AudioEffectSetEnabledResponse> audioEffectSetEnabled(
    AudioEffectSetEnabledRequest request,
  ) async {
    equalizerOn = request.enabled;
    return AudioEffectSetEnabledResponse();
  }

  @override
  Future<AndroidEqualizerGetParametersResponse> androidEqualizerGetParameters(
    AndroidEqualizerGetParametersRequest request,
  ) async => AndroidEqualizerGetParametersResponse(
    parameters: AndroidEqualizerParametersMessage(
      minDecibels: -5,
      maxDecibels: 5,
      bands: [
        for (final (index, hertz) in const [60.0, 910.0, 14000.0].indexed)
          AndroidEqualizerBandMessage(
            index: index,
            lowerFrequency: hertz / 2,
            upperFrequency: hertz * 2,
            centerFrequency: hertz,
            gain: 0,
          ),
      ],
    ),
  );

  @override
  Future<AndroidEqualizerBandSetGainResponse> androidEqualizerBandSetGain(
    AndroidEqualizerBandSetGainRequest request,
  ) async {
    bandGains[request.bandIndex] = request.gain;
    return AndroidEqualizerBandSetGainResponse();
  }

  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async =>
      SetPitchResponse();

  @override
  Future<SetSkipSilenceResponse> setSkipSilence(
    SetSkipSilenceRequest request,
  ) async {
    skipSilence = request.enabled;
    return SetSkipSilenceResponse();
  }

  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async =>
      SetLoopModeResponse();

  @override
  Future<SetAndroidAudioAttributesResponse> setAndroidAudioAttributes(
    SetAndroidAudioAttributesRequest request,
  ) async => SetAndroidAudioAttributesResponse();

  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async {
    release();
    return DisposeResponse();
  }
}

Track fakeTrack(
  int id, {
  String? title,
  String artist = 'Artist',
  String album = 'Album',
  int? albumId = 1,
  String? genre,
  String? albumArtist,
  int trackNumber = 0,
  String? path,
}) => Track(
  id: id,
  title: title ?? 'Track $id',
  artist: artist,
  album: album,
  albumId: albumId,
  duration: FakePlayer.trackLength,
  path: path ?? '/music/t$id.mp3',
  dateAdded: id,
  genre: genre,
  albumArtist: albumArtist,
  trackNumber: trackNumber,
);

/// Answers the app's own channels. Events sent to the returned sink reach the
/// app as "the music files changed".
StreamController<void> fakeMediaStore(
  Future<Object?>? Function(MethodCall call) answer,
) {
  final changes = StreamController<void>.broadcast();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
    ..setMockMethodCallHandler(
      const MethodChannel(MediaStoreService.channelName),
      answer,
    )
    ..setMockStreamHandler(
      const EventChannel(MediaStoreService.changesChannelName),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          changes.stream.listen((_) => sink.success(null));
        },
      ),
    );
  return changes;
}

/// [track] as `MediaStorePlugin.kt` reports it.
Map<String, Object?> trackRow(Track track) => {
  'id': track.id,
  'title': track.title,
  'artist': track.artist,
  'album': track.album,
  'albumId': track.albumId,
  'durationMs': track.duration.inMilliseconds,
  'path': track.path,
  'dateAdded': track.dateAdded,
  'size': 1000000,
  'trackNumber': track.trackNumber,
  'genre': track.genre,
  'albumArtist': track.albumArtist,
};

/// Lets streams and platform replies run their course.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));
