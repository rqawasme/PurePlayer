import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/play_stats.dart';
import '../models/player_source.dart';
import '../models/sort_option.dart';
import '../models/track.dart';
import '../models/track_group.dart';
import '../models/voice_match.dart';
import '../services/car_media_id.dart';
import '../services/media_browser.dart';
import 'history_providers.dart';
import 'library_providers.dart';
import 'playback_providers.dart';
import 'playlist_providers.dart';

enum _Change { library, playlists, plays }

/// The library as Android Auto sees it, and everything else the player can be
/// asked for without a screen.
///
/// Works straight off the app's provider container, because there may be no
/// widgets: the car can start the app while the phone stays locked.
class CarBrowser implements MediaBrowser {
  CarBrowser(this._container) {
    void report(_Change change) => _changes.add(change);
    _container
      ..listen(
        libraryProvider.select((library) => library.value),
        (_, _) => report(_Change.library),
      )
      ..listen(
        playlistsProvider.select((playlists) => playlists.value),
        (_, _) => report(_Change.playlists),
      )
      ..listen(
        playStatsProvider.select((stats) => stats.value),
        (_, _) => report(_Change.plays),
      );
  }

  static const _package = 'com.pureplayer.app';
  static const _gridChildren = {
    AndroidContentStyle.browsableHintKey: AndroidContentStyle.gridItemHintValue,
  };
  static const _maxSearchResults = 50;

  /// Android limits how much can be sent to the car in one go, about a
  /// megabyte. Shuffling or playing a longer list still covers all of it.
  static const _maxListed = 500;

  final ProviderContainer _container;
  final StreamController<_Change> _changes = StreamController.broadcast();

  /// Only what really affects the list: every report makes the car load it
  /// again, and may scroll it back to the top.
  @override
  Stream<void> changesTo(String parentId) {
    final id = CarMediaId.decode(parentId);
    return _changes.stream.where(
      (change) => switch (change) {
        _Change.library => true,
        _Change.playlists =>
          id is CarSection && id.name == 'playlists' ||
              id is CarList && id.source is PlaylistSource,
        _Change.plays => id is CarList && id.source is SmartSource,
      },
    );
  }

  PlaybackController get _controller =>
      _container.read(playbackControllerProvider);

  /// The filtered library, once scanned. Empty without permission.
  Future<List<Track>> _library() async {
    if (_container.read(permissionProvider).value !=
        LibraryPermission.granted) {
      // It may have been granted since the app was started in the background.
      await _container.read(permissionProvider.future);
      await _container.read(permissionProvider.notifier).recheck();
    }
    try {
      await _container.read(scannedLibraryProvider.future);
    } on Exception {
      return const [];
    }
    return _container.read(libraryProvider).value ?? const [];
  }

  Future<List<Track>> _tracksOf(PlaybackSource source) async {
    final library = await _library();
    switch (source) {
      case LibrarySource():
        return sortTracks(library, _container.read(sortOptionProvider));
      case PlaylistSource(:final playlistId):
        final entries = await _container.read(
          playlistEntriesProvider(playlistId).future,
        );
        return [
          for (final entry in entries)
            if (File(entry.track.path).existsSync()) entry.track,
        ];
      case GroupSource(:final kind, :final key):
        return _container
                .read(trackGroupsProvider(kind))
                .where((group) => group.key == key)
                .firstOrNull
                ?.tracks ??
            const [];
      case SmartSource(:final list):
        await _container.read(playStatsProvider.future);
        return _container.read(smartListProvider(list));
    }
  }

  // --------------------------------------------------------------- browsing

  @override
  Future<List<MediaItem>> children(String parentId) async {
    final library = await _library();
    if (library.isEmpty) {
      if (parentId == AudioService.recentRootId) return const [];
      return [
        MediaItem(
          id: 'empty',
          title: 'No music found',
          artist:
              _container.read(permissionProvider).value ==
                  LibraryPermission.granted
              ? 'Add some music to your phone'
              : 'Open PurePlayer on your phone to allow access',
          playable: false,
        ),
      ];
    }

    return switch (CarMediaId.decode(parentId)) {
      // At most four, which is all Android Auto has room for.
      CarSection(name: AudioService.browsableRootId) => [
        _section('home', 'Home', icon: 'home'),
        _section('playlists', 'Playlists', icon: 'playlists'),
        _section('albums', 'Albums', icon: 'albums', extras: _gridChildren),
        _section('artists', 'Artists', icon: 'artists'),
      ],
      // What the system offers to resume after a reboot.
      CarSection(name: AudioService.recentRootId) => [?await _lastPlayed()],
      CarSection(name: 'home') => [
        _shuffle(const LibrarySource(), 'Shuffle all'),
        for (final list in SmartList.values)
          _list(SmartSource(list), list.label),
        _list(const LibrarySource(), 'All songs'),
        _section('genres', 'Genres'),
        _section('folders', 'Folders'),
      ],
      CarSection(name: 'playlists') => [
        for (final playlist in await _container.read(playlistsProvider.future))
          _list(
            PlaylistSource(playlist.id),
            playlist.name,
            subtitle: trackCountLabel(playlist.trackCount),
          ),
      ],
      CarSection(name: 'albums') => _groups(GroupKind.album),
      CarSection(name: 'artists') => _groups(GroupKind.artist),
      CarSection(name: 'genres') => _groups(GroupKind.genre),
      CarSection(name: 'folders') => _groups(GroupKind.folder),
      CarList(:final source) => await _listTracks(source),
      _ => const [],
    };
  }

  Future<List<MediaItem>> _listTracks(PlaybackSource source) async {
    final tracks = await _tracksOf(source);
    return [
      if (tracks.length > 1) _shuffle(source, 'Shuffle'),
      for (final track in tracks.take(_maxListed)) _track(source, track),
    ];
  }

  List<MediaItem> _groups(GroupKind kind) => [
    for (final group
        in _container.read(trackGroupsProvider(kind)).take(_maxListed))
      _list(
        GroupSource(kind, group.key),
        group.title,
        subtitle: group.subtitle.isEmpty
            ? trackCountLabel(group.tracks.length)
            : group.subtitle,
        art: kind == GroupKind.album ? _artwork(group.tracks.first) : null,
      ),
  ];

  Future<MediaItem?> _lastPlayed() async {
    await _controller.restoreSession();
    return _container.read(audioHandlerProvider).mediaItem.value;
  }

  @override
  Future<List<MediaItem>> search(String query) async {
    final library = await _library();
    return [
      for (final kind in [GroupKind.artist, GroupKind.album])
        for (final group in searchGroups(
          _container.read(trackGroupsProvider(kind)),
          query,
        ).take(5))
          _list(
            GroupSource(kind, group.key),
            group.title,
            subtitle: kind == GroupKind.album ? group.subtitle : 'Artist',
            art: kind == GroupKind.album ? _artwork(group.tracks.first) : null,
          ),
      for (final track in searchTracks(library, query).take(_maxSearchResults))
        _track(const LibrarySource(), track),
    ];
  }

  MediaItem _section(
    String id,
    String title, {
    String? icon,
    Map<String, dynamic>? extras,
  }) => MediaItem(
    id: id,
    title: title,
    playable: false,
    artUri: icon == null
        ? null
        : Uri.parse('android.resource://$_package/drawable/ic_car_$icon'),
    extras: extras,
  );

  MediaItem _list(
    PlaybackSource source,
    String title, {
    String? subtitle,
    Uri? art,
  }) => MediaItem(
    id: CarList(source).encode(),
    title: title,
    artist: subtitle,
    artUri: art,
    playable: false,
  );

  MediaItem _shuffle(PlaybackSource source, String title) => MediaItem(
    id: CarShuffle(source).encode(),
    title: title,
    artUri: Uri.parse(
      'android.resource://$_package/drawable/ic_car_shuffle_off',
    ),
  );

  MediaItem _track(PlaybackSource source, Track track) => MediaItem(
    id: CarTrack(source, track.id).encode(),
    title: track.title,
    artist: track.artist,
    album: track.album,
    duration: track.duration,
    artUri: _artwork(track),
  );

  /// Served by `ArtworkProvider.kt`.
  Uri _artwork(Track track) => Uri.parse(
    'content://$_package.artwork/${track.id}/${track.albumId ?? ''}',
  );

  // ---------------------------------------------------------------- playing

  @override
  Future<void> playItem(String mediaId) async {
    // Brings back the shuffle and repeat settings if the car got here first.
    await _library();
    await _controller.restoreSession();
    switch (CarMediaId.decode(mediaId)) {
      case CarTrack(:final source, :final trackId):
        final tracks = await _tracksOf(source);
        final index = tracks.indexWhere((track) => track.id == trackId);
        if (index >= 0) {
          await _controller.playAll(tracks, source: source, index: index);
        }
      case CarShuffle(:final source):
        await _controller.shufflePlay(await _tracksOf(source), source: source);
      case CarList(:final source):
        await _controller.playInOrder(await _tracksOf(source), source: source);
      case CarSection() || null:
        // Includes the resumption item, whose id is the file's path.
        await resume();
    }
  }

  @override
  Future<void> playSearch(String query, Map<String, dynamic>? extras) async {
    final library = await _library();
    if (query.trim().isEmpty) return resume();
    await _controller.restoreSession();

    final match = matchVoiceRequest(
      query: query,
      extras: extras,
      library: library,
      playlists: await _container.read(playlistsProvider.future),
      groups: (kind) => _container.read(trackGroupsProvider(kind)),
    );
    if (match == null) {
      _container
          .read(audioHandlerProvider)
          .reportProblem('Nothing found for "$query"');
      return;
    }

    final tracks = await _tracksOf(match.source);
    final track = match.track;
    await _controller.playAll(
      tracks,
      source: match.source,
      index: track == null ? 0 : tracks.indexOf(track).clamp(0, tracks.length),
    );
  }

  @override
  Future<void> resume() async {
    final library = await _library();
    await _controller.restoreSession();
    final handler = _container.read(audioHandlerProvider);
    if (handler.tracks.isNotEmpty) return handler.play();
    if (library.isEmpty) {
      handler.reportProblem('No music found');
      return;
    }
    await _controller.shufflePlay(library, source: const LibrarySource());
  }

  @override
  Future<void> toggleFavourite(Track track) =>
      _container.read(playlistControllerProvider).toggleFavourite(track);

  @override
  Future<void> toggleShuffle() => _controller.toggleShuffle();
}
