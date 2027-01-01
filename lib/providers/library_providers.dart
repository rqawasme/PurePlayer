import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/library_filter.dart';
import '../models/library_permission.dart';
import '../models/sort_option.dart';
import '../models/track.dart';
import '../models/track_group.dart';
import '../services/database.dart';
import '../services/media_store_service.dart';
import 'saved_state_provider.dart';

// Re-exported so screens can switch on the permission state without reaching
// past the providers into models/.
export '../models/library_permission.dart';

/// Overridden in `main()` so the app and the audio handler share one instance.
final mediaStoreProvider = Provider<MediaStoreService>(
  (ref) => MediaStoreService(),
);

/// Overridden in `main()` for the same reason.
final databaseProvider = Provider<AppDatabase>((ref) => AppDatabase());

final permissionProvider =
    AsyncNotifierProvider<PermissionNotifier, LibraryPermission>(
      PermissionNotifier.new,
    );

class PermissionNotifier extends AsyncNotifier<LibraryPermission> {
  @override
  Future<LibraryPermission> build() =>
      ref.read(mediaStoreProvider).permissionStatus();

  /// Shows the system dialog. No-op if access has already been granted.
  Future<void> request() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(
      () => ref.read(mediaStoreProvider).requestPermission(),
    );
  }

  /// Re-reads the status, for when the user returns from app settings.
  Future<void> recheck() async {
    state = await AsyncValue.guard(
      () => ref.read(mediaStoreProvider).permissionStatus(),
    );
  }

  Future<void> openSettings() => ref.read(mediaStoreProvider).openAppSettings();
}

/// Every playable track the device has indexed, before [libraryFilterProvider].
///
/// Scans again by itself when music is added or removed.
///
/// Resolves to an empty list rather than an error when permission is missing —
/// the launch screen already surfaces that case, and an error here would only
/// duplicate it.
final scannedLibraryProvider =
    AsyncNotifierProvider<LibraryNotifier, List<Track>>(LibraryNotifier.new);

class LibraryNotifier extends AsyncNotifier<List<Track>> {
  /// Copying an album reports a change per file, so wait for it to settle.
  static const _settleTime = Duration(seconds: 2);

  Timer? _rescan;

  @override
  Future<List<Track>> build() async {
    final permission = await ref.watch(permissionProvider.future);
    if (permission != LibraryPermission.granted) return const [];

    final subscription = ref.read(mediaStoreProvider).changes.listen((_) {
      _rescan?.cancel();
      _rescan = Timer(_settleTime, _rescanQuietly);
    });
    ref.onDispose(() {
      _rescan?.cancel();
      subscription.cancel();
    });
    return ref.read(mediaStoreProvider).queryTracks();
  }

  /// Unlike [refresh] this shows no progress, since nobody asked for it, and
  /// keeps the current list if it fails.
  Future<void> _rescanQuietly() async {
    try {
      final mediaStore = ref.read(mediaStoreProvider)..clearCache();
      final tracks = await mediaStore.queryTracks();
      if (ref.mounted) state = AsyncValue.data(tracks);
    } on Exception {
      // The next change, or a manual rescan, will try again.
    }
  }

  /// Re-scans MediaStore, e.g. after pull-to-refresh.
  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(
      () => ref.read(mediaStoreProvider).queryTracks(),
    );
  }
}

final searchQueryProvider = NotifierProvider<SearchQueryNotifier, String>(
  SearchQueryNotifier.new,
);

class SearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void update(String query) => state = query;

  void clear() => state = '';
}

/// The library sort choice.
final sortOptionProvider = NotifierProvider<SortOptionNotifier, SortOption>(
  SortOptionNotifier.new,
);

class SortOptionNotifier extends SettingNotifier<SortOption> {
  @override
  String get key => AppDatabase.sortStateKey;

  @override
  SortOption decode(String? raw) {
    if (raw == null) return const SortOption();
    try {
      return SortOption.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } on Object {
      // A corrupt value just means the default sticks.
      return const SortOption();
    }
  }

  @override
  String encode(SortOption value) => jsonEncode(value.toJson());
}

/// Hidden folders and the minimum track length.
final libraryFilterProvider =
    NotifierProvider<LibraryFilterNotifier, LibraryFilter>(
      LibraryFilterNotifier.new,
    );

class LibraryFilterNotifier extends SettingNotifier<LibraryFilter> {
  @override
  String get key => AppDatabase.filterStateKey;

  @override
  LibraryFilter decode(String? raw) => LibraryFilter.decode(raw);

  @override
  String encode(LibraryFilter value) => value.encode();
}

/// The library as the user wants to see it: scanned, then filtered.
final libraryProvider = Provider<AsyncValue<List<Track>>>((ref) {
  final filter = ref.watch(libraryFilterProvider);
  return ref.watch(scannedLibraryProvider).whenData(filter.apply);
});

/// The whole library split into albums, artists, genres or folders.
final trackGroupsProvider = Provider.family<List<TrackGroup>, GroupKind>(
  (ref, kind) =>
      groupTracks(ref.watch(libraryProvider).value ?? const <Track>[], kind),
);

/// The library as the list actually renders it: searched, then sorted.
final visibleTracksProvider = Provider<List<Track>>((ref) {
  final tracks = ref.watch(libraryProvider).value ?? const <Track>[];
  return queryTracks(
    tracks,
    ref.watch(searchQueryProvider),
    ref.watch(sortOptionProvider),
  );
});
