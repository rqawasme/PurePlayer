import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/player_source.dart';
import '../models/track.dart';
import '../models/track_group.dart';
import '../providers/library_providers.dart';
import '../providers/playback_providers.dart';
import '../widgets/album_art.dart';
import '../widgets/message_view.dart';
import '../widgets/play_shuffle_bar.dart';
import '../widgets/track_actions_sheet.dart';
import '../widgets/track_card.dart';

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
    final theme = Theme.of(context);
    final currentTrack = ref.watch(currentTrackProvider);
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
          detail: 'These tracks are no longer on your device.',
        ),
      );
    }

    final tracks = group.tracks;
    final source = GroupSource(kind, groupKey);

    return Scaffold(
      appBar: AppBar(
        title: Text(group.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: ListView.builder(
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: tracks.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              children: [
                if (kind == GroupKind.album) ...[
                  const SizedBox(height: 8),
                  AlbumArt(track: tracks.first, size: 180, radius: 20),
                  const SizedBox(height: 12),
                ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    [
                      if (group.subtitle.isNotEmpty) group.subtitle,
                      trackCountLabel(tracks.length),
                    ].join(' · '),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                PlayShuffleBar(tracks: tracks, source: source),
              ],
            );
          }

          final track = tracks[index - 1];
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: TrackCard(
              track: track,
              isPlaying: currentTrack?.id == track.id,
              onTap: () => ref
                  .read(playbackControllerProvider)
                  .playAll(tracks, source: source, index: index - 1),
              trailing: IconButton(
                tooltip: 'More',
                icon: const Icon(Icons.more_vert_rounded),
                onPressed: () => TrackActionsSheet.show(context, track),
              ),
            ),
          );
        },
      ),
    );
  }
}
