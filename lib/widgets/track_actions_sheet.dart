import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../models/track_group.dart';
import '../providers/favourites_providers.dart';
import '../providers/library_providers.dart';
import '../providers/playback_providers.dart';
import '../providers/playlist_providers.dart';
import '../screens/group_detail_screen.dart';
import 'add_to_playlist_sheet.dart';
import 'album_art.dart';

/// Everything that can be done with one track: the ⋮ menu.
class TrackActionsSheet extends ConsumerWidget {
  const TrackActionsSheet({
    required this.track,
    required this.hostContext,
    this.onRemoveFromPlaylist,
    super.key,
  });

  final Track track;

  /// The screen underneath, which outlives this sheet and so hosts whatever
  /// the chosen action opens next.
  final BuildContext hostContext;

  /// Adds a "Remove from playlist" row when set.
  final VoidCallback? onRemoveFromPlaylist;

  static Future<void> show(
    BuildContext context,
    Track track, {
    VoidCallback? onRemoveFromPlaylist,
  }) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => TrackActionsSheet(
      track: track,
      hostContext: context,
      onRemoveFromPlaylist: onRemoveFromPlaylist,
    ),
  );

  void _toast(String message) {
    if (!hostContext.mounted) return;
    ScaffoldMessenger.of(hostContext)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _openGroup(GroupKind kind, Track track) {
    Navigator.of(hostContext).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            GroupDetailScreen(kind: kind, groupKey: groupKeyOf(kind, track)),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final favourite = ref.watch(favouriteIdsProvider).contains(track.id);

    // Playlist rows carry only part of the metadata, so prefer the scanned
    // copy. Null when the file is no longer in the library.
    final scanned = ref
        .watch(scannedLibraryProvider)
        .value
        ?.where((candidate) => candidate.id == track.id)
        .firstOrNull;

    // Read now: this widget's ref is gone once the sheet has closed.
    final playback = ref.read(playbackControllerProvider);
    final playlists = ref.read(playlistControllerProvider);
    final mediaStore = ref.read(mediaStoreProvider);

    Widget action(IconData icon, String label, VoidCallback onTap) => ListTile(
      leading: Icon(icon),
      title: Text(label),
      onTap: () {
        Navigator.of(context).pop();
        if (hostContext.mounted) onTap();
      },
    );

    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: AlbumArt(track: track, size: 44, radius: 10),
              title: Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
              subtitle: Text(
                track.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Divider(),
            if (scanned != null) ...[
              action(Icons.playlist_play_rounded, 'Play next', () {
                playback.playNext([scanned]);
                _toast('Playing next: ${track.title}');
              }),
              action(Icons.add_to_queue_rounded, 'Add to queue', () {
                playback.addToQueue([scanned]);
                _toast('Added to queue: ${track.title}');
              }),
            ],
            action(
              favourite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              favourite ? 'Remove from favourites' : 'Add to favourites',
              () => playlists.toggleFavourite(scanned ?? track),
            ),
            action(
              Icons.playlist_add_rounded,
              'Add to playlist',
              () => AddToPlaylistSheet.show(hostContext, [scanned ?? track]),
            ),
            if (onRemoveFromPlaylist case final remove?)
              action(
                Icons.playlist_remove_rounded,
                'Remove from playlist',
                remove,
              ),
            if (scanned != null) ...[
              action(
                Icons.album_outlined,
                'Go to album',
                () => _openGroup(GroupKind.album, scanned),
              ),
              action(
                Icons.person_outline_rounded,
                'Go to artist',
                () => _openGroup(GroupKind.artist, scanned),
              ),
              action(Icons.share_outlined, 'Share', () async {
                if (!await mediaStore.shareTrack(scanned)) {
                  _toast('Could not share this track');
                }
              }),
            ],
            action(
              Icons.info_outline_rounded,
              'Details',
              () => showDialog<void>(
                context: hostContext,
                builder: (_) => TrackDetailsDialog(track: scanned ?? track),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// Tags and file facts for one track. Unknown values are left out.
class TrackDetailsDialog extends StatelessWidget {
  const TrackDetailsDialog({required this.track, super.key});

  final Track track;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final seconds = track.duration.inSeconds;
    final disc = track.trackNumber ~/ 1000;
    final number = track.trackNumber % 1000;

    final rows = <(String, String)>[
      ('Title', track.title),
      ('Artist', track.artist),
      ('Album', track.album),
      if (track.albumArtist case final artist?) ('Album artist', artist),
      if (number > 0) ('Track', disc > 0 ? '$number (disc $disc)' : '$number'),
      if (track.genre case final genre?) ('Genre', genre),
      ('Duration', formatDuration(track.duration)),
      if (track.format.isNotEmpty) ('Format', track.format),
      if (track.size > 0) ('Size', formatFileSize(track.size)),
      if (track.size > 0 && seconds > 0)
        // Averaged over the file, embedded artwork included.
        ('Bitrate', 'about ${(track.size * 8 / seconds / 1000).round()} kbps'),
      if (track.dateAdded > 0)
        (
          'Added',
          MaterialLocalizations.of(context)
              .formatMediumDate(track.dateAddedTime),
        ),
      ('File', track.path),
    ];

    return AlertDialog(
      title: const Text('Details'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (label, value) in rows) ...[
              Text(
                label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              SelectableText(value, style: theme.textTheme.bodyMedium),
              const SizedBox(height: 10),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
