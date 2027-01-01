import 'dart:math';

import 'package:just_audio/just_audio.dart';

/// A shuffle order the queue can be edited against.
///
/// just_audio's default drops inserted tracks at random positions, and
/// re-shuffles whenever the platform player is re-created (after a stop, or
/// after an unreadable file). Either would break "play next" and any order the
/// user arranged by hand, so here:
///
/// - inserted tracks go to [insertPosition], or to the end;
/// - [shuffle] only randomises a queue that has just been loaded, or after
///   [reroll]; otherwise it keeps the order, or applies [arrange]'s.
class QueueShuffleOrder extends ShuffleOrder {
  QueueShuffleOrder({Random? random}) : _random = random ?? Random();

  final Random _random;

  @override
  final List<int> indices = [];

  bool _needsShuffle = true;
  List<int>? _arranged;

  /// Where in the play order the next [insert] goes. Used once.
  int? insertPosition;

  /// Makes the next [shuffle] produce a new random order.
  void reroll() => _needsShuffle = true;

  /// Makes the next [shuffle] apply exactly [order].
  void arrange(List<int> order) => _arranged = order;

  @override
  void shuffle({int? initialIndex}) {
    final arranged = _arranged;
    _arranged = null;
    if (arranged != null && arranged.length == indices.length) {
      indices.setAll(0, arranged);
      _needsShuffle = false;
      return;
    }
    if (!_needsShuffle) return;
    _needsShuffle = false;

    indices.shuffle(_random);
    // The current track leads, so that everything else is still to come.
    if (initialIndex != null && indices.remove(initialIndex)) {
      indices.insert(0, initialIndex);
    }
  }

  @override
  void insert(int index, int count) {
    for (var i = 0; i < indices.length; i++) {
      if (indices[i] >= index) indices[i] += count;
    }
    final position = (insertPosition ?? indices.length).clamp(
      0,
      indices.length,
    );
    insertPosition = null;
    indices.insertAll(position, [for (var i = 0; i < count; i++) index + i]);
  }

  @override
  void removeRange(int start, int end) {
    indices.removeWhere((index) => index >= start && index < end);
    for (var i = 0; i < indices.length; i++) {
      if (indices[i] >= end) indices[i] -= end - start;
    }
  }

  @override
  void clear() {
    indices.clear();
    _arranged = null;
    insertPosition = null;
    _needsShuffle = true;
  }
}
