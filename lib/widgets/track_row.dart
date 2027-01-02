import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../providers/playback_providers.dart';
import 'track_actions_sheet.dart';
import 'track_card.dart';
import 'track_selection.dart';

/// A [TrackCard] with the behaviour every track list shares: tap to play, long
/// press to start selecting, ⋮ for the rest.
class TrackRow extends ConsumerWidget {
  const TrackRow({
    required this.track,
    required this.selection,
    required this.onPlay,
    this.leading,
    this.missing = false,
    this.onRemoveFromPlaylist,
    super.key,
  });

  final Track track;
  final TrackSelection selection;
  final VoidCallback onPlay;
  final Widget? leading;
  final bool missing;
  final VoidCallback? onRemoveFromPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isPlaying = ref.watch(
      currentTrackProvider.select((current) => current?.id == track.id),
    );

    return ListenableBuilder(
      listenable: selection,
      builder: (context, _) {
        final selecting = selection.active;
        void toggle() => selection.toggle(track);

        return TrackCard(
          track: track,
          missing: missing,
          isPlaying: isPlaying,
          selected: selection.contains(track),
          leading: selecting ? null : leading,
          onTap: selecting ? toggle : onPlay,
          onLongPress: toggle,
          trailing: selecting
              ? null
              : IconButton(
                  tooltip: 'More',
                  icon: const Icon(Icons.more_vert_rounded),
                  onPressed: () => TrackActionsSheet.show(
                    context,
                    track,
                    onRemoveFromPlaylist: onRemoveFromPlaylist,
                  ),
                ),
        );
      },
    );
  }
}
