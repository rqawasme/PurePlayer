import '../models/player_source.dart';

/// Ids for the entries of the car's browse tree. They have to survive a round
/// trip through Android as plain strings, sometimes across a restart.
sealed class CarMediaId {
  const CarMediaId();

  static CarMediaId? decode(String id) {
    final parts = id.split('/');
    // Not every id is one of ours: the resumption item's is a file path, which
    // need not be valid percent-encoding.
    PlaybackSource? source;
    if (const {'list', 'shuffle', 'track'}.contains(parts.first) &&
        parts.length > 1) {
      source = PlaybackSource.decode(Uri.decodeComponent(parts[1]));
    }
    return switch (parts) {
      [final section] => CarSection(section),
      ['list', _] when source != null => CarList(source),
      ['shuffle', _] when source != null => CarShuffle(source),
      ['track', _, final track] when source != null => switch (int.tryParse(
        track,
      )) {
        final id? => CarTrack(source, id),
        null => null,
      },
      _ => null,
    };
  }

  String encode();
}

/// A fixed menu, such as "albums".
class CarSection extends CarMediaId {
  const CarSection(this.name);
  final String name;

  @override
  String encode() => name;
}

/// Opens the tracks of [source].
class CarList extends CarMediaId {
  const CarList(this.source);
  final PlaybackSource source;

  @override
  String encode() => 'list/${Uri.encodeComponent(source.encode())}';
}

/// Plays [source] shuffled.
class CarShuffle extends CarMediaId {
  const CarShuffle(this.source);
  final PlaybackSource source;

  @override
  String encode() => 'shuffle/${Uri.encodeComponent(source.encode())}';
}

/// Plays [source] from one of its tracks.
class CarTrack extends CarMediaId {
  const CarTrack(this.source, this.trackId);
  final PlaybackSource source;
  final int trackId;

  @override
  String encode() => 'track/${Uri.encodeComponent(source.encode())}/$trackId';
}
