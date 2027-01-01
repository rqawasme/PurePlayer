import 'dart:math';

import 'package:flutter/foundation.dart';

import 'track.dart';

/// How often and how recently one track was played.
@immutable
class PlayStat {
  const PlayStat({required this.count, required this.lastPlayed});

  final int count;

  /// Milliseconds since the epoch.
  final int lastPlayed;
}

/// Lists the app keeps by itself.
enum SmartList {
  recentlyPlayed('Recently played'),
  mostPlayed('Most played'),
  recentlyAdded('Recently added');

  const SmartList(this.label);

  final String label;
  static const maxLength = 100;

  List<Track> build(List<Track> library, Map<int, PlayStat> stats) {
    final tracks = this == recentlyAdded
        ? [...library]
        : library.where((track) => stats.containsKey(track.id)).toList();
    int byLastPlayed(Track a, Track b) =>
        stats[b.id]!.lastPlayed.compareTo(stats[a.id]!.lastPlayed);

    tracks.sort(switch (this) {
      recentlyAdded => (a, b) => b.dateAdded.compareTo(a.dateAdded),
      recentlyPlayed => byLastPlayed,
      mostPlayed => (a, b) {
        final count = stats[b.id]!.count.compareTo(stats[a.id]!.count);
        return count != 0 ? count : byLastPlayed(a, b);
      },
    });
    return tracks.take(maxLength).toList();
  }
}

/// Decides when a track has been listened to enough to count as played: after
/// 30 seconds, or half of anything shorter than a minute.
class PlayCounter {
  static const _enough = Duration(seconds: 30);

  Duration _listened = Duration.zero;
  bool _counted = false;

  /// A track has started, possibly the same one again.
  void restart() {
    _listened = Duration.zero;
    _counted = false;
  }

  /// Adds listening time. Returns true the one time it becomes enough.
  bool add(Duration time, {required Duration trackLength}) {
    _listened += time;
    if (_counted) return false;
    final needed = trackLength > Duration.zero
        ? Duration(
            microseconds: min(
              _enough.inMicroseconds,
              trackLength.inMicroseconds ~/ 2,
            ),
          )
        : _enough;
    return _counted = _listened >= needed;
  }
}
