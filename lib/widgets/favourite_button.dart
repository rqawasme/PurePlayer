import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../providers/favourites_providers.dart';
import '../providers/playlist_providers.dart';

/// Heart that adds a track to Favourites or removes it.
class FavouriteButton extends ConsumerWidget {
  const FavouriteButton({required this.track, super.key});

  final Track track;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final favourite = ref.watch(favouriteIdsProvider).contains(track.id);

    return IconButton(
      tooltip: favourite ? 'Remove from favourites' : 'Add to favourites',
      isSelected: favourite,
      color: favourite ? scheme.primary : scheme.onSurfaceVariant,
      icon: Icon(
        favourite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
      ),
      onPressed: () =>
          ref.read(playlistControllerProvider).toggleFavourite(track),
    );
  }
}
