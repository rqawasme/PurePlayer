import 'dart:collection';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/library_permission.dart';
import '../models/track.dart';

/// Dart side of the app's own `MediaStore` platform channel.
///
/// See `MediaStorePlugin.kt` in `packages/pureplayer_media` for the
/// implementation.
class MediaStoreService {
  MediaStoreService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(channelName);

  static const changesChannelName = 'com.pureplayer.app/media_changes';

  static const channelName = 'com.pureplayer.app/media_store';
  static const artworkSize = 256;

  /// Number of decoded thumbnails held in memory. Bounded so that scrolling a
  /// large library cannot grow the heap without limit.
  static const _artCacheLimit = 150;

  final MethodChannel _channel;

  /// Insertion-ordered, so the first key is always the least recently used.
  final LinkedHashMap<int, Uint8List?> _artCache = LinkedHashMap();
  Directory? _artDirectory;

  /// The device's API level. Informational only — which permission to ask for
  /// is decided on the Android side.
  Future<int> sdkInt() async => await _channel.invokeMethod<int>('sdkInt') ?? 0;

  /// Current audio-permission state, without prompting.
  Future<LibraryPermission> permissionStatus() async =>
      LibraryPermission.fromPlatform(
        await _channel.invokeMethod<String>('permissionStatus'),
      );

  /// Shows the system permission dialog and resolves once it is answered.
  Future<LibraryPermission> requestPermission() async =>
      LibraryPermission.fromPlatform(
        await _channel.invokeMethod<String>('requestPermission'),
      );

  /// Opens this app's page in system settings, for a permanently denied grant.
  Future<void> openAppSettings() =>
      _channel.invokeMethod<bool>('openAppSettings');

  Future<List<Track>> queryTracks() async {
    final rows =
        await _channel.invokeListMethod<Map<Object?, Object?>>('queryTracks') ??
        const [];
    return rows.map(Track.fromPlatform).toList();
  }

  /// Fires when music is added, removed or retagged, often many times over for
  /// one copied album.
  late final Stream<void> changes = const EventChannel(changesChannelName)
      .receiveBroadcastStream();

  /// Lets the user save [bytes] as a file. False if they back out.
  Future<bool> saveDocument({
    required String name,
    required String mimeType,
    required List<int> bytes,
  }) async =>
      await _channel.invokeMethod<bool>('saveDocument', {
        'name': name,
        'mimeType': mimeType,
        'bytes': Uint8List.fromList(bytes),
      }) ??
      false;

  /// Lets the user pick a file, and reads it. Null if they back out.
  Future<({String? name, Uint8List bytes})?> openDocument() async {
    final file = await _channel.invokeMapMethod<String, Object?>(
      'openDocument',
    );
    if (file == null) return null;
    return (name: file['name'] as String?, bytes: file['bytes'] as Uint8List);
  }

  /// Opens the system share sheet for [track]. False when it cannot be shared,
  /// e.g. because the file is gone.
  Future<bool> shareTrack(Track track) async {
    try {
      return await _channel.invokeMethod<bool>('shareTrack', {
            'songId': track.id,
            'title': track.title,
          }) ??
          false;
    } on PlatformException {
      return false;
    }
  }

  /// Album art for [track], or `null` when it has none.
  ///
  /// Results are memoised — including the `null` misses, which are otherwise
  /// the most expensive case, since a track without art would be re-queried on
  /// every rebuild.
  Future<Uint8List?> artwork(Track track) async {
    if (_artCache.containsKey(track.id)) {
      // Re-insert to mark this entry as most recently used.
      final cached = _artCache.remove(track.id);
      _artCache[track.id] = cached;
      return cached;
    }

    Uint8List? bytes;
    try {
      bytes = await _channel.invokeMethod<Uint8List>('queryArtwork', {
        'songId': track.id,
        'albumId': track.albumId,
        'size': artworkSize,
      });
    } on PlatformException {
      // Treat an unreadable thumbnail as "no artwork" — the UI shows its
      // placeholder either way, and this must not break the list.
      bytes = null;
    }

    _artCache[track.id] = bytes;
    if (_artCache.length > _artCacheLimit) {
      _artCache.remove(_artCache.keys.first);
    }
    return bytes;
  }

  /// Writes [track]'s artwork to the cache directory and returns a `file://`
  /// URI for it.
  ///
  /// audio_service addresses notification artwork by URI rather than by bytes,
  /// so the thumbnail has to exist as a file on disk.
  Future<Uri?> artworkUri(Track track) async {
    final bytes = await artwork(track);
    if (bytes == null || bytes.isEmpty) return null;

    final directory = _artDirectory ??= await _createArtDirectory();
    final file = File(p.join(directory.path, '${track.id}.jpg'));
    try {
      if (!file.existsSync() || await file.length() != bytes.length) {
        await file.writeAsBytes(bytes, flush: true);
      }
      return file.uri;
    } on FileSystemException {
      return null;
    }
  }

  Future<Directory> _createArtDirectory() async {
    final cache = await getTemporaryDirectory();
    final directory = Directory(p.join(cache.path, 'artwork'));
    if (!directory.existsSync()) {
      await directory.create(recursive: true);
    }
    return directory;
  }

  /// Forgets loaded artwork, which may have changed along with the files.
  void clearCache() => _artCache.clear();
}
