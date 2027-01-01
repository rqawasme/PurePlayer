import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'playlist_providers.dart';

/// Ids of every favourite track.
///
/// Derived from the Favourites playlist, so removing a track there and tapping
/// the heart elsewhere can never disagree.
final favouriteIdsProvider = Provider<Set<int>>((ref) {
  final playlist = ref
      .watch(playlistsProvider)
      .value
      ?.where((playlist) => playlist.isFavourites)
      .firstOrNull;
  if (playlist == null) return const {};
  final entries = ref.watch(playlistEntriesProvider(playlist.id)).value;
  return {for (final entry in entries ?? const []) entry.track.id};
});
