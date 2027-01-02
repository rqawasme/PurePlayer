import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/backup.dart';
import '../models/m3u.dart';
import '../models/play_stats.dart';
import '../models/track.dart';
import '../models/track_matcher.dart';
import '../services/database.dart';
import 'history_providers.dart';
import 'library_providers.dart';
import 'playlist_providers.dart';
import 'saved_state_provider.dart';

/// How many tracks an import found, and how many are not on this phone.
typedef ImportResult = ({String name, int added, int missing});

final transferProvider = Provider<TransferController>(TransferController.new);

/// Moves playlists and backups in and out through files the user picks.
///
/// Every method returns null (or false) when the user backs out of the picker,
/// and throws with a readable message when the file is no good.
class TransferController {
  TransferController(this._ref);

  final Ref _ref;

  /// Settings worth carrying to another phone. The queue is not: it is a list
  /// of ids that only mean something here.
  static const _settingKeys = [
    AppDatabase.sortStateKey,
    AppDatabase.themeModeStateKey,
    AppDatabase.filterStateKey,
    AppDatabase.soundStateKey,
  ];

  AppDatabase get _db => _ref.read(databaseProvider);

  /// Matches against everything scanned, hidden folders included.
  Future<TrackMatcher> _matcher() async =>
      TrackMatcher(await _ref.read(scannedLibraryProvider.future));

  Future<bool> exportPlaylist(int playlistId, String name) async {
    final entries = await _db.entries(playlistId);
    return _ref
        .read(mediaStoreProvider)
        .saveDocument(
          name: '${name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')}.m3u8',
          // Android would "correct" the extension for a more specific type.
          mimeType: 'application/octet-stream',
          bytes: utf8.encode(
            encodeM3u(name, [for (final entry in entries) entry.track]),
          ),
        );
  }

  Future<ImportResult?> importPlaylist() async {
    final file = await _ref.read(mediaStoreProvider).openDocument();
    if (file == null) return null;

    final playlist = decodeM3u(file.bytes);
    final matcher = await _matcher();
    final found = <Track>[];
    for (final entry in playlist.entries) {
      final track = matcher.find(
        path: entry.path,
        artist: entry.artist,
        title: entry.title,
      );
      if (track != null) found.add(track);
    }
    if (found.isEmpty) {
      throw const FormatException(
        'None of the songs in this file are on your phone.',
      );
    }

    final name = playlist.name ?? _withoutExtension(file.name);
    final controller = _ref.read(playlistControllerProvider);
    final id = await controller.create(name);
    final added = await controller.addTracks(id, found);
    return (
      name: name,
      added: added,
      missing: playlist.entries.length - found.length,
    );
  }

  static String _withoutExtension(String? name) {
    if (name == null || name.isEmpty) return 'Imported playlist';
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  Future<bool> exportBackup() async {
    SavedTrack save(Track track) =>
        (path: track.path, title: track.title, artist: track.artist);

    final library = {
      for (final track in await _ref.read(scannedLibraryProvider.future))
        track.id: track,
    };
    final stats = await _db.playStats();
    final saved = _ref.read(savedStateProvider);
    final backup = Backup(
      playlists: [
        for (final playlist in await _db.playlists())
          (
            name: playlist.name,
            isFavourites: playlist.isFavourites,
            tracks: [
              for (final entry in await _db.entries(playlist.id))
                save(entry.track),
            ],
          ),
      ],
      plays: [
        for (final MapEntry(:key, :value) in stats.entries)
          if (library[key] case final track?)
            (
              track: save(track),
              count: value.count,
              lastPlayed: value.lastPlayed,
            ),
      ],
      settings: {for (final key in _settingKeys) key: ?saved[key]},
    );

    final today = DateTime.now().toIso8601String().substring(0, 10);
    return _ref
        .read(mediaStoreProvider)
        .saveDocument(
          name: 'PurePlayer backup $today.json',
          mimeType: 'application/json',
          bytes: backup.encode(),
        );
  }

  /// Adds a backup to what is already here. Nothing is removed: playlists with
  /// the same name are merged, and the higher play count wins.
  Future<ImportResult?> importBackup() async {
    final file = await _ref.read(mediaStoreProvider).openDocument();
    if (file == null) return null;

    final backup = Backup.decode(file.bytes);
    final matcher = await _matcher();
    Track? find(SavedTrack track) => matcher.find(
      path: track.path,
      artist: track.artist,
      title: track.title,
    );

    final existing = {
      for (final playlist in await _db.playlists())
        (playlist.isFavourites, playlist.isFavourites ? '' : playlist.name):
            playlist.id,
    };
    var added = 0;
    var missing = 0;
    for (final playlist in backup.playlists) {
      final tracks = playlist.tracks.map(find).nonNulls.toList();
      missing += playlist.tracks.length - tracks.length;
      final key = (
        playlist.isFavourites,
        playlist.isFavourites ? '' : playlist.name,
      );
      final id = existing[key] ??= playlist.isFavourites
          ? await _db.favouritesId()
          : await _db.createPlaylist(playlist.name);
      added += await _db.addTracks(id, tracks);
      _ref.invalidate(playlistEntriesProvider(id));
    }
    _ref.invalidate(playlistsProvider);

    await _db.mergePlayStats({
      for (final play in backup.plays)
        if (find(play.track) case final track?)
          track.id: PlayStat(count: play.count, lastPlayed: play.lastPlayed),
    });
    _ref.invalidate(playStatsProvider);

    final settings = _ref.read(savedStateProvider.notifier);
    for (final key in _settingKeys) {
      if (backup.settings[key] case final value?) settings.put(key, value);
    }
    return (name: 'Backup', added: added, missing: missing);
  }
}
