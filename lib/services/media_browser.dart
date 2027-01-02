import 'package:audio_service/audio_service.dart';

import '../models/track.dart';

/// What the audio handler needs from the rest of the app to serve clients that
/// have no screen: Android Auto, voice assistants and headset buttons.
abstract interface class MediaBrowser {
  Future<List<MediaItem>> children(String parentId);

  Future<List<MediaItem>> search(String query);

  Future<void> playItem(String mediaId);

  /// Plays the best match, or whatever makes sense for an empty [query].
  Future<void> playSearch(String query, Map<String, dynamic>? extras);

  /// Carries on with the last session, or failing that shuffles everything.
  Future<void> resume();

  Future<void> toggleFavourite(Track track);

  Future<void> toggleShuffle();

  /// Fires when the children of [parentId] may have changed.
  Stream<void> changesTo(String parentId);
}
