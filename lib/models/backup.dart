import 'dart:convert';

/// A track as written to a backup. Enough to find it again on another phone,
/// where its id, and probably its folder, will be different.
typedef SavedTrack = ({String path, String title, String artist});

typedef SavedPlaylist = ({
  String name,
  bool isFavourites,
  List<SavedTrack> tracks,
});

typedef SavedPlay = ({SavedTrack track, int count, int lastPlayed});

/// The contents of a backup file.
class Backup {
  const Backup({
    required this.playlists,
    required this.plays,
    required this.settings,
  });

  static const _format = 'pureplayer-backup';
  static const _version = 1;

  final List<SavedPlaylist> playlists;
  final List<SavedPlay> plays;

  /// Raw `app_state` values by key.
  final Map<String, String> settings;

  List<int> encode() {
    Map<String, Object?> track(SavedTrack track) => {
      'path': track.path,
      'title': track.title,
      'artist': track.artist,
    };
    return utf8.encode(
      const JsonEncoder.withIndent(' ').convert({
        'format': _format,
        'version': _version,
        'playlists': [
          for (final playlist in playlists)
            {
              'name': playlist.name,
              'favourites': playlist.isFavourites,
              'tracks': playlist.tracks.map(track).toList(),
            },
        ],
        'plays': [
          for (final play in plays)
            {
              ...track(play.track),
              'count': play.count,
              'lastPlayed': play.lastPlayed,
            },
        ],
        'settings': settings,
      }),
    );
  }

  /// Throws a [FormatException], with a message fit to show, for anything that
  /// is not a backup this version can read.
  factory Backup.decode(List<int> bytes) {
    try {
      final json = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
      if (json['format'] != _format) {
        throw const FormatException('This is not a PurePlayer backup.');
      }
      if ((json['version'] as num) > _version) {
        throw const FormatException(
          'This backup was made by a newer version of PurePlayer.',
        );
      }
      SavedTrack track(Map<String, Object?> json) => (
        path: json['path'] as String,
        title: json['title'] as String,
        artist: json['artist'] as String,
      );
      List<Map<String, Object?>> list(Object? value) =>
          (value as List).cast<Map<String, Object?>>();

      return Backup(
        playlists: [
          for (final playlist in list(json['playlists']))
            (
              name: playlist['name'] as String,
              isFavourites: playlist['favourites'] == true,
              tracks: list(playlist['tracks']).map(track).toList(),
            ),
        ],
        plays: [
          for (final play in list(json['plays']))
            (
              track: track(play),
              count: (play['count'] as num).toInt(),
              lastPlayed: (play['lastPlayed'] as num).toInt(),
            ),
        ],
        settings: (json['settings'] as Map).cast<String, String>().map(
          MapEntry.new,
        ),
      );
    } on FormatException catch (error) {
      if (error.source == null) rethrow;
      throw const FormatException('This is not a PurePlayer backup.');
    } on TypeError {
      throw const FormatException('This backup file is damaged.');
    }
  }
}
