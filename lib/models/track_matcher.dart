import 'track.dart';

/// Finds library tracks for entries written by another player or phone, where
/// the folders rarely match exactly.
class TrackMatcher {
  TrackMatcher(List<Track> library) {
    for (final track in library) {
      _byPath[track.path] = track;
      (_byFileName[_fileName(track.path)] ??= []).add(track);
      (_byTags[_tagKey(track.artist, track.title)] ??= []).add(track);
    }
  }

  final Map<String, Track> _byPath = {};
  final Map<String, List<Track>> _byFileName = {};
  final Map<String, List<Track>> _byTags = {};

  static String _fileName(String path) => path.split('/').last.toLowerCase();

  static String _tagKey(String artist, String title) =>
      '${artist.trim().toLowerCase()}\n${title.trim().toLowerCase()}';

  /// The same file, else the file whose path ends most alike, else the same
  /// artist and title.
  Track? find({required String path, String? artist, String? title}) {
    final exact = _byPath[path];
    if (exact != null) return exact;

    final named = _byFileName[_fileName(path)] ?? const [];
    final tagged = artist == null || title == null
        ? const <Track>[]
        : _byTags[_tagKey(artist, title)] ?? const [];

    // Names like "01.mp3" are everywhere, so agreeing tags beat the name.
    final both = named.where(tagged.contains).toList();
    final candidates = both.isNotEmpty
        ? both
        : tagged.isNotEmpty
        ? tagged
        : named;
    if (candidates.isEmpty) return null;
    return candidates.reduce(
      (best, next) =>
          _sharedTail(next.path, path) > _sharedTail(best.path, path)
          ? next
          : best,
    );
  }

  /// How many trailing path segments two paths have in common.
  static int _sharedTail(String a, String b) {
    final left = a.toLowerCase().split('/').reversed.toList();
    final right = b.toLowerCase().split('/').reversed.toList();
    var count = 0;
    while (count < left.length &&
        count < right.length &&
        left[count] == right[count]) {
      count++;
    }
    return count;
  }
}
