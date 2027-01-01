import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/player_source.dart';
import '../models/track.dart';
import '../providers/playback_providers.dart';

/// "Play in order" and "Shuffle" for a whole playlist, album, artist…
///
/// Both start from scratch: Play keeps the listed order and turns shuffle off,
/// Shuffle turns it on and re-rolls the order.
class PlayShuffleBar extends ConsumerWidget {
  const PlayShuffleBar({required this.tracks, required this.source, super.key});

  final List<Track> tracks;
  final PlaybackSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = tracks.isNotEmpty;
    final controller = ref.read(playbackControllerProvider);

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: enabled
                  ? () => controller.playInOrder(tracks, source: source)
                  : null,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Play'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: enabled
                  ? () => controller.shufflePlay(tracks, source: source)
                  : null,
              icon: const Icon(Icons.shuffle_rounded),
              label: const Text('Shuffle'),
            ),
          ),
        ],
      ),
    );
  }
}
