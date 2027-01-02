import 'package:flutter/foundation.dart';

import 'play_stats.dart';
import 'track_group.dart';

/// Where the current queue came from.
///
/// Persisted with the resume state, and used to decide whether reordering a
/// playlist should also reorder the live playback queue.
@immutable
sealed class PlaybackSource {
  const PlaybackSource();

  String encode();

  static PlaybackSource? decode(String? value) {
    if (value == null || value.isEmpty) return null;
    if (value == 'library') return const LibrarySource();
    if (value.startsWith('playlist:')) {
      final id = int.tryParse(value.substring('playlist:'.length));
      return id == null ? null : PlaylistSource(id);
    }
    if (value.startsWith('smart:')) {
      final list = SmartList.values.asNameMap()[value.substring(6)];
      return list == null ? null : SmartSource(list);
    }
    if (value.startsWith('group:')) {
      // Keys may contain colons themselves (folder paths), so split only once.
      final rest = value.substring('group:'.length);
      final colon = rest.indexOf(':');
      if (colon < 0) return null;
      final kind = GroupKind.values.asNameMap()[rest.substring(0, colon)];
      return kind == null ? null : GroupSource(kind, rest.substring(colon + 1));
    }
    return null;
  }
}

class LibrarySource extends PlaybackSource {
  const LibrarySource();

  @override
  String encode() => 'library';

  @override
  bool operator ==(Object other) => other is LibrarySource;

  @override
  int get hashCode => 'library'.hashCode;
}

class PlaylistSource extends PlaybackSource {
  const PlaylistSource(this.playlistId);

  final int playlistId;

  @override
  String encode() => 'playlist:$playlistId';

  @override
  bool operator ==(Object other) =>
      other is PlaylistSource && other.playlistId == playlistId;

  @override
  int get hashCode => Object.hash('playlist', playlistId);
}

/// An album, artist, genre or folder.
class GroupSource extends PlaybackSource {
  const GroupSource(this.kind, this.key);

  final GroupKind kind;
  final String key;

  @override
  String encode() => 'group:${kind.name}:$key';

  @override
  bool operator ==(Object other) =>
      other is GroupSource && other.kind == kind && other.key == key;

  @override
  int get hashCode => Object.hash(kind, key);
}

/// Recently played and its siblings.
class SmartSource extends PlaybackSource {
  const SmartSource(this.list);

  final SmartList list;

  @override
  String encode() => 'smart:${list.name}';

  @override
  bool operator ==(Object other) => other is SmartSource && other.list == list;

  @override
  int get hashCode => list.hashCode;
}
