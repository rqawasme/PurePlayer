import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/play_queue.dart';
import '../providers/playback_providers.dart';
import '../widgets/message_view.dart';
import '../widgets/track_card.dart';

/// What is playing and what comes after it, in real play order.
///
/// With shuffle on this is the shuffled order, and dragging rearranges that
/// without touching the playlist or album it came from.
class QueueScreen extends ConsumerWidget {
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final queue = ref.watch(playQueueProvider).value ?? const PlayQueue();
    final controller = ref.read(playbackControllerProvider);
    final current = queue.current;
    final upNext = queue.upNext;

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Queue'),
        actions: [
          if (queue.entries.length > 1)
            TextButton(
              onPressed: controller.clearQueue,
              child: const Text('Clear'),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: current == null
          ? const MessageView(
              icon: Icons.queue_music_outlined,
              title: 'The queue is empty',
              detail: 'Play something, or add tracks from their ⋮ menu.',
            )
          : ReorderableListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              buildDefaultDragHandles: false,
              header: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  heading('Now playing'),
                  TrackCard(track: current.track, isPlaying: true),
                  const SizedBox(height: 8),
                  heading(upNext.isEmpty ? 'Nothing up next' : 'Up next'),
                ],
              ),
              itemCount: upNext.length,
              // Rows are numbered from the track after the current one.
              onReorderItem: (from, to) => controller.moveInQueue(
                queue.position + 1 + from,
                queue.position + 1 + to,
              ),
              proxyDecorator: (child, _, _) => Material(
                color: Colors.transparent,
                elevation: 6,
                borderRadius: BorderRadius.circular(16),
                child: child,
              ),
              itemBuilder: (context, index) {
                final entry = upNext[index];
                return Padding(
                  key: ObjectKey(entry.id),
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TrackCard(
                    track: entry.track,
                    onTap: () => controller.skipToIndex(entry.index),
                    leading: ReorderableDragStartListener(
                      index: index,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Icon(
                          Icons.drag_handle_rounded,
                          color: theme.colorScheme.outline,
                        ),
                      ),
                    ),
                    trailing: IconButton(
                      tooltip: 'Remove from queue',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => controller.removeFromQueue(entry.index),
                    ),
                  ),
                );
              },
            ),
    );
  }
}
