import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/player_source.dart';
import '../models/track_group.dart';
import '../providers/library_providers.dart';
import '../widgets/message_view.dart';
import '../widgets/track_list_view.dart';

/// The tracks of one album, artist, genre or folder.
///
/// Looks its group up by key rather than being handed the tracks, so a rescan
/// while it is open shows up here too.
class GroupDetailScreen extends ConsumerWidget {
  const GroupDetailScreen({
    required this.kind,
    required this.groupKey,
    super.key,
  });

  final GroupKind kind;
  final String groupKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final group = ref
        .watch(trackGroupsProvider(kind))
        .where((group) => group.key == groupKey)
        .firstOrNull;

    if (group == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const MessageView(
          icon: Icons.search_off_rounded,
          title: 'Nothing here any more',
          detail: 'These tracks are no longer in your library.',
        ),
      );
    }
    return TrackListView(
      title: group.title,
      subtitle: group.subtitle,
      tracks: group.tracks,
      source: GroupSource(kind, groupKey),
      showArtwork: kind == GroupKind.album,
    );
  }
}
