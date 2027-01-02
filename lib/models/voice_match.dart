import 'player_source.dart';
import 'playlist.dart';
import 'track.dart';
import 'track_group.dart';

/// What a spoken request refers to: a whole list, or one track in the library.
typedef VoiceMatch = ({PlaybackSource source, Track? track});

/// Finds what to play for "play [query]".
///
/// [extras] is what the assistant made of the request. When it is sure it was,
/// say, an album, it names the album there, and albums are tried first.
VoiceMatch? matchVoiceRequest({
  required String query,
  required Map<String, dynamic>? extras,
  required List<Track> library,
  required List<Playlist> playlists,
  required List<TrackGroup> Function(GroupKind) groups,
}) {
  String extra(String name) =>
      _normalise('${extras?['android.intent.extra.$name'] ?? ''}');

  PlaybackSource? playlist(String name, bool Function(String, String) same) {
    for (final playlist in playlists) {
      if (same(_normalise(playlist.name), name)) {
        return PlaylistSource(playlist.id);
      }
    }
    return null;
  }

  PlaybackSource? group(
    GroupKind kind,
    String name,
    bool Function(String, String) same,
  ) {
    for (final group in groups(kind)) {
      if (same(_normalise(group.title), name)) {
        return GroupSource(kind, group.key);
      }
    }
    return null;
  }

  VoiceMatch? list(PlaybackSource? source) =>
      source == null ? null : (source: source, track: null);

  VoiceMatch? song(String title, {String artist = ''}) {
    for (final same in [_equal, _contains]) {
      for (final track in library) {
        if (same(_normalise(track.title), title) &&
            _normalise(track.artist).contains(artist)) {
          return (source: const LibrarySource(), track: track);
        }
      }
    }
    return null;
  }

  // First what the assistant recognised, most specific first.
  final (title, album, artist, genre, list_) = (
    extra('title'),
    extra('album'),
    extra('artist'),
    extra('genre'),
    extra('playlist'),
  );
  final recognised =
      (title.isEmpty ? null : song(title, artist: artist)) ??
      (list_.isEmpty ? null : list(playlist(list_, _contains))) ??
      (album.isEmpty ? null : list(group(GroupKind.album, album, _contains))) ??
      (artist.isEmpty
          ? null
          : list(group(GroupKind.artist, artist, _contains))) ??
      (genre.isEmpty ? null : list(group(GroupKind.genre, genre, _contains)));
  if (recognised != null) return recognised;

  // Then the words themselves: exact names before partial ones.
  final words = _normalise(query);
  if (words.isEmpty) return null;
  for (final same in [_equal, _contains]) {
    final match =
        playlist(words, same) ??
        group(GroupKind.artist, words, same) ??
        group(GroupKind.album, words, same);
    if (match != null) return list(match);
    for (final track in library) {
      if (same(_normalise(track.title), words)) {
        return (source: const LibrarySource(), track: track);
      }
    }
    final genre = group(GroupKind.genre, words, same);
    if (genre != null) return list(genre);
  }

  // Finally "title by artist" and the like: every word somewhere in the tags.
  final needed = words.split(' ').where((word) => !_filler.contains(word));
  if (needed.isEmpty) return null;
  for (final track in library) {
    final tags = _normalise('${track.title} ${track.artist} ${track.album}')
        .split(' ')
        .toSet();
    if (needed.every(tags.contains)) {
      return (source: const LibrarySource(), track: track);
    }
  }
  return null;
}

const _filler = {'by', 'from', 'the', 'play', 'song', 'album', 'on'};

bool _equal(String name, String query) => name == query;

bool _contains(String name, String query) => name.contains(query);

/// Lower case, with punctuation as spaces: speech has no apostrophes.
String _normalise(String text) => text
    .toLowerCase()
    .replaceAll(RegExp("['\u2019]"), '')
    .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true), ' ')
    .trim();
