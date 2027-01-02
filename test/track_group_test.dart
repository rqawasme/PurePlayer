import 'package:flutter_test/flutter_test.dart';
import 'package:pureplayer/models/play_queue.dart';
import 'package:pureplayer/models/player_source.dart';
import 'package:pureplayer/models/track_group.dart';

import 'support/fake_just_audio.dart';

void main() {
  List<int> ids(TrackGroup group) => [for (final t in group.tracks) t.id];

  test('albums sort by disc and track, untagged last', () {
    final album = groupTracks([
      fakeTrack(1, trackNumber: 2001),
      fakeTrack(2),
      fakeTrack(3, trackNumber: 1002),
      fakeTrack(4, trackNumber: 1001),
    ], GroupKind.album).single;
    expect(ids(album), [4, 3, 1, 2]);
  });

  test('same-named albums with different ids stay apart', () {
    final albums = groupTracks([
      fakeTrack(1, album: 'Greatest Hits', albumId: 1, artist: 'B'),
      fakeTrack(2, album: 'Greatest Hits', albumId: 2, artist: 'A'),
    ], GroupKind.album);
    expect(albums.map((album) => album.subtitle), ['A', 'B']);
  });

  test('album subtitle prefers the album artist', () {
    String subtitle(String? albumArtist) => groupTracks([
      fakeTrack(1, artist: 'A', albumArtist: albumArtist),
      fakeTrack(2, artist: 'B'),
    ], GroupKind.album).single.subtitle;
    expect(subtitle('DJ'), 'DJ');
    expect(subtitle(null), 'Various artists');
  });

  test('artists merge across case, with unknown last', () {
    final artists = groupTracks([
      fakeTrack(1, artist: 'Unknown artist'),
      fakeTrack(2, artist: 'Zed'),
      fakeTrack(3, artist: 'ABBA'),
      fakeTrack(4, artist: 'Abba'),
    ], GroupKind.artist);
    expect(artists.map((artist) => artist.title), [
      'ABBA',
      'Zed',
      'Unknown artist',
    ]);
    expect(artists.first.tracks, hasLength(2));
  });

  test('untagged genres form one group', () {
    final genres = groupTracks([
      fakeTrack(1),
      fakeTrack(2, genre: 'Jazz'),
    ], GroupKind.genre);
    expect(genres.map((genre) => genre.title), ['Jazz', 'Unknown genre']);
  });

  test('folders are named by their last segment', () {
    final folder = groupTracks([
      fakeTrack(1, path: '/storage/Music/Live/a.flac'),
    ], GroupKind.folder).single;
    expect((folder.title, folder.subtitle), ('Live', '/storage/Music/Live'));
    expect(searchGroups([folder], 'live'), hasLength(1));
    expect(searchGroups([folder], 'nope'), isEmpty);
  });

  test('group sources survive an encode/decode round trip', () {
    for (final source in const [
      GroupSource(GroupKind.folder, '/music/a:b'),
      GroupSource(GroupKind.genre, ''),
    ]) {
      expect(PlaybackSource.decode(source.encode()), source);
    }
    expect(PlaybackSource.decode('group:nope:1'), isNull);
    expect(PlaybackSource.decode('group:album'), isNull);
  });

  group('queueMoveFor', () {
    test('matches the playlist when both hold the same tracks', () {
      expect(
        queueMoveFor(queueIds: [1, 2, 3], playlistIds: [3, 1, 2], moved: 0),
        (from: 2, to: 0),
      );
      expect(
        queueMoveFor(queueIds: [1, 2, 3], playlistIds: [2, 3, 1], moved: 2),
        (from: 0, to: 2),
      );
    });

    test('works around tracks only one side has', () {
      // 1 is missing from the queue; 9 was queued by hand.
      expect(
        queueMoveFor(
          queueIds: [2, 9, 3, 4],
          playlistIds: [1, 4, 2, 3],
          moved: 1,
        ),
        (from: 3, to: 0),
      );
    });

    test('is null when the track is not queued or need not move', () {
      expect(
        queueMoveFor(queueIds: [2, 3], playlistIds: [2, 1, 3], moved: 1),
        isNull,
      );
      expect(
        queueMoveFor(queueIds: [2, 3], playlistIds: [2, 1, 3], moved: 2),
        isNull,
      );
    });
  });
}
