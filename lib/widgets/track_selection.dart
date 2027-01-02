import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../providers/playback_providers.dart';
import 'add_to_playlist_sheet.dart';

/// Which tracks are ticked in a list. Selecting is on while any are.
class TrackSelection extends ChangeNotifier {
  final Set<int> _ids = {};

  bool get active => _ids.isNotEmpty;

  bool contains(Track track) => _ids.contains(track.id);

  void toggle(Track track) {
    if (!_ids.remove(track.id)) _ids.add(track.id);
    notifyListeners();
  }

  void selectAll(List<Track> tracks) {
    _ids.addAll(tracks.map((track) => track.id));
    notifyListeners();
  }

  void clear() {
    if (_ids.isEmpty) return;
    _ids.clear();
    notifyListeners();
  }

  /// The ticked ones among [tracks], in their order there.
  List<Track> of(List<Track> tracks) => tracks.where(contains).toList();
}

/// A screen with a selectable list: swaps its app bar for the selection's while
/// tracks are ticked, and has Back leave selecting before it leaves the screen.
class SelectionScaffold extends StatelessWidget {
  const SelectionScaffold({
    required this.selection,
    required this.tracks,
    required this.appBar,
    required this.body,
    this.onRemove,
    super.key,
  });

  final TrackSelection selection;

  /// What the list shows, for "select all" and to keep actions in list order.
  final List<Track> tracks;
  final PreferredSizeWidget appBar;
  final Widget body;

  /// Adds a remove button when set.
  final void Function(List<Track> tracks)? onRemove;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: selection,
    builder: (context, body) => PopScope(
      canPop: !selection.active,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) selection.clear();
      },
      child: Scaffold(
        appBar: selection.active
            ? _SelectionBar(
                selection: selection,
                tracks: tracks,
                onRemove: onRemove,
              )
            : appBar,
        body: body,
      ),
    ),
    child: body,
  );
}

class _SelectionBar extends ConsumerWidget implements PreferredSizeWidget {
  const _SelectionBar({
    required this.selection,
    required this.tracks,
    required this.onRemove,
  });

  final TrackSelection selection;
  final List<Track> tracks;
  final void Function(List<Track> tracks)? onRemove;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chosen = selection.of(tracks);
    final controller = ref.read(playbackControllerProvider);

    void queue(Future<void> Function(List<Track>) action, String message) {
      action(chosen);
      selection.clear();
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('$message: ${trackCountLabel(chosen.length)}'),
          ),
        );
    }

    return AppBar(
      backgroundColor: Theme.of(context).colorScheme.primaryContainer,
      leading: IconButton(
        tooltip: 'Stop selecting',
        icon: const Icon(Icons.close_rounded),
        onPressed: selection.clear,
      ),
      title: Text('${chosen.length}'),
      actions: [
        IconButton(
          tooltip: 'Add to playlist',
          icon: const Icon(Icons.playlist_add_rounded),
          onPressed: chosen.isEmpty
              ? null
              : () async {
                  await AddToPlaylistSheet.show(context, chosen);
                  selection.clear();
                },
        ),
        if (onRemove case final onRemove?)
          IconButton(
            tooltip: 'Remove from playlist',
            icon: const Icon(Icons.playlist_remove_rounded),
            onPressed: () {
              onRemove(chosen);
              selection.clear();
            },
          ),
        PopupMenuButton<VoidCallback>(
          onSelected: (action) => action(),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: () => selection.selectAll(tracks),
              child: const Text('Select all'),
            ),
            PopupMenuItem(
              value: () => queue(controller.playNext, 'Playing next'),
              child: const Text('Play next'),
            ),
            PopupMenuItem(
              value: () => queue(controller.addToQueue, 'Added to queue'),
              child: const Text('Add to queue'),
            ),
          ],
        ),
      ],
    );
  }
}
