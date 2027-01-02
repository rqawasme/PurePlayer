import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/play_stats.dart';
import '../models/track.dart';
import '../providers/history_providers.dart';
import '../providers/playlist_providers.dart';
import '../providers/transfer_providers.dart';
import '../widgets/add_to_playlist_sheet.dart';
import '../widgets/message_view.dart';
import '../widgets/run_transfer.dart';
import 'playlist_detail_screen.dart';
import 'smart_list_screen.dart';

/// The automatic lists, then every playlist: Favourites first, the rest by
/// newest activity.
class PlaylistListScreen extends ConsumerWidget {
  const PlaylistListScreen({super.key});

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final name = await promptForPlaylistName(context, title: 'New playlist');
    if (name == null) return;
    await ref.read(playlistControllerProvider).create(name);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Playlists'),
        actions: [
          IconButton(
            tooltip: 'Import playlist',
            icon: const Icon(Icons.file_open_outlined),
            onPressed: () => runTransfer(context, () async {
              final result = await ref.read(transferProvider).importPlaylist();
              return result == null ? null : describeImport(result);
            }),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _create(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: const Text('New'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 96),
        children: [
          for (final list in SmartList.values)
            _ListCard(
              icon: switch (list) {
                SmartList.recentlyPlayed => Icons.history_rounded,
                SmartList.mostPlayed => Icons.trending_up_rounded,
                SmartList.recentlyAdded => Icons.new_releases_outlined,
              },
              title: list.label,
              subtitle: trackCountLabel(
                ref.watch(smartListProvider(list)).length,
              ),
              screen: SmartListScreen(list: list),
            ),
          const SizedBox(height: 12),
          ...switch (playlists) {
            AsyncValue(:final value?) when value.isEmpty => const [
              MessageView(
                icon: Icons.queue_music_outlined,
                title: 'No playlists yet',
                detail:
                    'Tap New to make one, then add tracks from your library.',
              ),
            ],
            AsyncValue(:final value?) => [
              for (final playlist in value)
                _ListCard(
                  icon: playlist.isFavourites
                      ? Icons.favorite_rounded
                      : Icons.queue_music_rounded,
                  title: playlist.name,
                  subtitle: playlist.trackCount == 0
                      ? 'Empty'
                      : '${trackCountLabel(playlist.trackCount)} · '
                            '${formatDuration(playlist.totalDuration)}',
                  screen: PlaylistDetailScreen(playlistId: playlist.id),
                ),
            ],
            AsyncValue(:final error?) => [
              Padding(
                padding: const EdgeInsets.all(32),
                child: Text('Could not load playlists: $error'),
              ),
            ],
            _ => const [Center(child: CircularProgressIndicator())],
          },
        ],
      ),
    );
  }
}

/// One playlist or automatic list.
class _ListCard extends StatelessWidget {
  const _ListCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.screen,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget screen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        leading: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: scheme.primaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: scheme.onPrimaryContainer),
        ),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () =>
            Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => screen)),
      ),
    );
  }
}
