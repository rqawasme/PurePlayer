import 'package:flutter/foundation.dart';

import 'track.dart';

/// One slot in the queue.
@immutable
class QueueEntry {
  const QueueEntry({
    required this.id,
    required this.index,
    required this.track,
  });

  /// Identifies this slot while the queue is edited. The track's id will not
  /// do, because the same track can be queued twice.
  final Object id;

  /// Position in the underlying queue, which shuffle does not change.
  final int index;
  final Track track;
}

/// The queue in the order it will actually play, shuffle included.
@immutable
class PlayQueue {
  const PlayQueue({this.entries = const [], this.position = -1});

  final List<QueueEntry> entries;

  /// Where in [entries] playback currently is, or -1 when nothing is loaded.
  final int position;

  QueueEntry? get current =>
      position >= 0 && position < entries.length ? entries[position] : null;

  List<QueueEntry> get upNext =>
      position < 0 ? const [] : entries.sublist(position + 1);
}

/// Works out how the queue should follow a drag in the playlist it came from.
///
/// [playlistIds] is the playlist's new order and [moved] the dragged track's
/// place in it. The queue may hold fewer tracks than the playlist (missing
/// files are never queued) or extra ones the user added, so positions do not
/// carry over: the track is placed relative to its nearest queued neighbour
/// instead. Returns null when the queue has nothing to move.
({int from, int to})? queueMoveFor({
  required List<int> queueIds,
  required List<int> playlistIds,
  required int moved,
}) {
  if (moved < 0 || moved >= playlistIds.length) return null;
  final from = queueIds.indexOf(playlistIds[moved]);
  if (from < 0) return null;

  // Indices below are into the queue without the moved track, which is what
  // "insert at" means once it has been lifted out.
  final rest = [...queueIds]..removeAt(from);
  int? to;
  for (var i = moved - 1; i >= 0 && to == null; i--) {
    final neighbour = rest.indexOf(playlistIds[i]);
    if (neighbour >= 0) to = neighbour + 1;
  }
  for (var i = moved + 1; i < playlistIds.length && to == null; i++) {
    final neighbour = rest.indexOf(playlistIds[i]);
    if (neighbour >= 0) to = neighbour;
  }
  return to == null || to == from ? null : (from: from, to: to);
}
