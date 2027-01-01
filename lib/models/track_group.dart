import 'package:flutter/foundation.dart';

import 'track.dart';

/// The ways the library can be browsed besides the flat song list.
enum GroupKind {
  album('Albums', 'albums'),
  artist('Artists', 'artists'),
  genre('Genres', 'genres'),
  folder('Folders', 'folders');

  const GroupKind(this.label, this.noun);

  final String label;

  /// Lower-case plural, for messages such as "No albums found".
  final String noun;
}

/// One album, artist, genre or folder and the tracks in it.
@immutable
class TrackGroup {
  const TrackGroup({
    required this.kind,
    required this.key,
    required this.title,
    required this.subtitle,
    required this.tracks,
  });

  final GroupKind kind;

  /// Identifies the group across rescans; see [groupKeyOf].
  final String key;
  final String title;

  /// The album's artist or the folder's path. Empty for artists and genres.
  final String subtitle;

  /// In album order for albums, by album for artists, otherwise by title.
  final List<Track> tracks;
}

/// The key of the [kind] group that [track] belongs to.
///
/// Albums use MediaStore's album id, so two albums both called "Greatest Hits"
/// stay apart. Names are compared without case, so "ABBA" and "Abba" merge.
/// An empty key is the "unknown" group.
String groupKeyOf(GroupKind kind, Track track) => switch (kind) {
  GroupKind.album =>
    track.albumId != null ? '${track.albumId}' : track.album.toLowerCase(),
  GroupKind.artist => track.artist.toLowerCase(),
  GroupKind.genre => (track.genre ?? '').toLowerCase(),
  GroupKind.folder => track.folder,
};

/// Splits [tracks] into [kind] groups, sorted by title with "unknown" last.
List<TrackGroup> groupTracks(List<Track> tracks, GroupKind kind) {
  final buckets = <String, List<Track>>{};
  for (final track in tracks) {
    (buckets[groupKeyOf(kind, track)] ??= []).add(track);
  }

  final groups = [
    for (final MapEntry(:key, :value) in buckets.entries)
      _build(kind, key, value),
  ];
  return groups..sort((a, b) {
    final unknown = (_isUnknown(a) ? 1 : 0) - (_isUnknown(b) ? 1 : 0);
    if (unknown != 0) return unknown;
    final title = _compareText(a.title, b.title);
    return title != 0 ? title : _compareText(a.subtitle, b.subtitle);
  });
}

/// Groups whose title or subtitle contains [query], ignoring case.
List<TrackGroup> searchGroups(List<TrackGroup> groups, String query) {
  final needle = query.trim().toLowerCase();
  if (needle.isEmpty) return groups;
  return [
    for (final group in groups)
      if (group.title.toLowerCase().contains(needle) ||
          group.subtitle.toLowerCase().contains(needle))
        group,
  ];
}

TrackGroup _build(GroupKind kind, String key, List<Track> tracks) {
  final first = tracks.first;
  return TrackGroup(
    kind: kind,
    key: key,
    title: switch (kind) {
      GroupKind.album => first.album,
      GroupKind.artist => first.artist,
      GroupKind.genre => first.genre ?? 'Unknown genre',
      GroupKind.folder => key == '/' ? '/' : key.split('/').last,
    },
    subtitle: switch (kind) {
      GroupKind.album => _albumArtist(tracks),
      GroupKind.folder => key,
      GroupKind.artist || GroupKind.genre => '',
    },
    tracks: List.unmodifiable(
      tracks..sort(switch (kind) {
        GroupKind.album => _byTrackNumber,
        GroupKind.artist => (a, b) {
          final album = _compareText(a.album, b.album);
          return album != 0 ? album : _byTrackNumber(a, b);
        },
        GroupKind.genre ||
        GroupKind.folder => (a, b) => _compareText(a.title, b.title),
      }),
    ),
  );
}

String _albumArtist(List<Track> tracks) {
  for (final track in tracks) {
    final artist = track.albumArtist;
    if (artist != null) return artist;
  }
  final artists = {for (final track in tracks) track.artist.toLowerCase()};
  return artists.length == 1 ? tracks.first.artist : 'Various artists';
}

bool _isUnknown(TrackGroup group) => switch (group.kind) {
  GroupKind.album => group.title == 'Unknown album',
  GroupKind.artist => group.title == 'Unknown artist',
  GroupKind.genre => group.key.isEmpty,
  GroupKind.folder => false,
};

int _compareText(String a, String b) =>
    a.toLowerCase().compareTo(b.toLowerCase());

/// Disc then track number, with untagged tracks last, by title.
int _byTrackNumber(Track a, Track b) {
  if (a.trackNumber != b.trackNumber) {
    if (a.trackNumber == 0) return 1;
    if (b.trackNumber == 0) return -1;
    return a.trackNumber.compareTo(b.trackNumber);
  }
  return _compareText(a.title, b.title);
}
