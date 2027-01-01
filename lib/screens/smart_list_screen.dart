import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/play_stats.dart';
import '../models/player_source.dart';
import '../providers/history_providers.dart';
import '../widgets/message_view.dart';
import '../widgets/track_list_view.dart';

/// Recently played, most played or recently added.
class SmartListScreen extends ConsumerWidget {
  const SmartListScreen({required this.list, super.key});

  final SmartList list;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(smartListProvider(list));
    if (tracks.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(list.label)),
        body: MessageView(
          icon: Icons.history_rounded,
          title: 'Nothing here yet',
          detail: list == SmartList.recentlyAdded
              ? 'Songs show up once there is music on your device.'
              : 'Songs show up once you have listened for half a minute.',
        ),
      );
    }
    return TrackListView(
      title: list.label,
      tracks: tracks,
      source: SmartSource(list),
    );
  }
}
