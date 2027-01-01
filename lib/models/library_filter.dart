import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'track.dart';

/// What to leave out of the library: voice notes, ringtones and the like.
@immutable
class LibraryFilter {
  const LibraryFilter({this.minSeconds = 0, this.hiddenFolders = const {}});

  final int minSeconds;

  /// Full paths. Hiding a folder hides everything below it too.
  final Set<String> hiddenFolders;

  LibraryFilter copyWith({int? minSeconds, Set<String>? hiddenFolders}) =>
      LibraryFilter(
        minSeconds: minSeconds ?? this.minSeconds,
        hiddenFolders: hiddenFolders ?? this.hiddenFolders,
      );

  bool hides(Track track) {
    // A zero length means MediaStore does not know it, not that it is short.
    final seconds = track.duration.inSeconds;
    if (track.duration > Duration.zero && seconds < minSeconds) return true;
    return hiddenFolders.any((folder) => track.path.startsWith('$folder/'));
  }

  List<Track> apply(List<Track> tracks) =>
      minSeconds == 0 && hiddenFolders.isEmpty
      ? tracks
      : [
          for (final track in tracks)
            if (!hides(track)) track,
        ];

  String encode() => jsonEncode({
    'minSeconds': minSeconds,
    'hiddenFolders': hiddenFolders.toList(),
  });

  factory LibraryFilter.decode(String? raw) {
    if (raw == null) return const LibraryFilter();
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      return LibraryFilter(
        minSeconds: (json['minSeconds'] as num?)?.toInt() ?? 0,
        hiddenFolders: {
          ...?(json['hiddenFolders'] as List?)?.whereType<String>(),
        },
      );
    } on Object {
      return const LibraryFilter();
    }
  }
}
