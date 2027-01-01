import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/play_stats.dart';
import '../models/track.dart';
import 'library_providers.dart';

/// Play counts by track id. Kept on the device like everything else.
final playStatsProvider = FutureProvider<Map<int, PlayStat>>(
  (ref) => ref.watch(databaseProvider).playStats(),
);

final smartListProvider = Provider.family<List<Track>, SmartList>(
  (ref, list) => list.build(
    ref.watch(libraryProvider).value ?? const [],
    ref.watch(playStatsProvider).value ?? const {},
  ),
);
