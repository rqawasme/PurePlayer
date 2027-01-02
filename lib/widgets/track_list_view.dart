import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/player_source.dart';
import '../models/track.dart';
import '../providers/playback_providers.dart';
import 'album_art.dart';
import 'play_shuffle_bar.dart';
import 'track_row.dart';
import 'track_selection.dart';

/// A whole screen for one fixed list of tracks: an album, an artist, the most
/// played…
class TrackListView extends ConsumerStatefulWidget {
  const TrackListView({
    required this.title,
    required this.tracks,
    required this.source,
    this.subtitle = '',
    this.showArtwork = false,
    super.key,
  });

  final String title;
  final String subtitle;
  final List<Track> tracks;
  final PlaybackSource source;

  /// Shows the first track's cover on top.
  final bool showArtwork;

  @override
  ConsumerState<TrackListView> createState() => _TrackListViewState();
}

class _TrackListViewState extends ConsumerState<TrackListView> {
  final TrackSelection _selection = TrackSelection();

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tracks = widget.tracks;

    return SelectionScaffold(
      selection: _selection,
      tracks: tracks,
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: ListView.builder(
        padding: const EdgeInsets.only(bottom: 16),
        itemCount: tracks.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Column(
              children: [
                if (widget.showArtwork) ...[
                  const SizedBox(height: 8),
                  AlbumArt(track: tracks.first, size: 180, radius: 20),
                  const SizedBox(height: 12),
                ],
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Text(
                    [
                      if (widget.subtitle.isNotEmpty) widget.subtitle,
                      trackCountLabel(tracks.length),
                    ].join(' · '),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                PlayShuffleBar(tracks: tracks, source: widget.source),
              ],
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: TrackRow(
              track: tracks[index - 1],
              selection: _selection,
              onPlay: () => ref
                  .read(playbackControllerProvider)
                  .playAll(tracks, source: widget.source, index: index - 1),
            ),
          );
        },
      ),
    );
  }
}
