import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/player_source.dart';
import '../models/track.dart';
import '../models/track_group.dart';
import '../providers/library_providers.dart';
import '../providers/playback_providers.dart';
import '../providers/theme_provider.dart';
import '../widgets/album_art.dart';
import '../widgets/message_view.dart';
import '../widgets/sort_sheet.dart';
import '../widgets/track_actions_sheet.dart';
import '../widgets/track_card.dart';
import 'group_detail_screen.dart';

/// The device's music: every song, or by album, artist, genre and folder.
///
/// The search box filters whichever tab is showing.
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with SingleTickerProviderStateMixin {
  late final TextEditingController _searchController;
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: ref.read(searchQueryProvider),
    );
    _tabs = TabController(length: GroupKind.values.length + 1, vsync: this)
      // Shuffle and sort only apply to the song list.
      ..addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabs.dispose();
    _searchController.dispose();
    super.dispose();
  }

  /// Plays everything currently listed in a fresh random order.
  Future<void> _shuffleAll(List<Track> tracks) => ref
      .read(playbackControllerProvider)
      .shufflePlay(tracks, source: const LibrarySource());

  Future<void> _chooseTheme() =>
      showDialog<void>(context: context, builder: (_) => const _ThemeDialog());

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(libraryProvider);
    final visible = ref.watch(visibleTracksProvider);
    final sort = ref.watch(sortOptionProvider);
    final query = ref.watch(searchQueryProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Library'),
        actions: [
          if (_tabs.index == 0) ...[
            IconButton(
              tooltip: 'Shuffle all',
              icon: const Icon(Icons.shuffle_rounded),
              onPressed: visible.isEmpty ? null : () => _shuffleAll(visible),
            ),
            IconButton(
              tooltip: 'Sort (${sort.field.label})',
              icon: const Icon(Icons.sort_rounded),
              onPressed: () => SortSheet.show(
                context,
                current: sort,
                onChanged: ref.read(sortOptionProvider.notifier).update,
              ),
            ),
          ],
          PopupMenuButton<VoidCallback>(
            onSelected: (action) => action(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: ref.read(libraryProvider.notifier).refresh,
                child: const Text('Rescan'),
              ),
              PopupMenuItem(value: _chooseTheme, child: const Text('Theme')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: TextField(
              controller: _searchController,
              onChanged: ref.read(searchQueryProvider.notifier).update,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: _tabs.index == 0
                    ? 'Search title, artist or album'
                    : 'Search ${GroupKind.values[_tabs.index - 1].noun}',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded),
                        tooltip: 'Clear search',
                        onPressed: () {
                          _searchController.clear();
                          ref.read(searchQueryProvider.notifier).clear();
                        },
                      ),
              ),
            ),
          ),
          TabBar(
            controller: _tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              const Tab(text: 'Songs'),
              for (final kind in GroupKind.values) Tab(text: kind.label),
            ],
          ),
          Expanded(
            child: switch (library) {
              AsyncLoading() => const Center(
                child: CircularProgressIndicator(),
              ),
              AsyncError(:final error) => MessageView(
                icon: Icons.error_outline_rounded,
                title: 'Could not read your music',
                detail: '$error',
              ),
              AsyncData(:final value) when value.isEmpty => const MessageView(
                icon: Icons.library_music_outlined,
                title: 'No music found',
                detail:
                    'Add some music to your device, then choose Rescan from '
                    'the menu.',
              ),
              AsyncData() => TabBarView(
                controller: _tabs,
                children: [
                  const _SongsTab(),
                  for (final kind in GroupKind.values) _GroupsTab(kind: kind),
                ],
              ),
            },
          ),
        ],
      ),
    );
  }
}

/// Pull-to-refresh around one tab's list, or its "no matches" message.
class _TabList extends ConsumerStatefulWidget {
  const _TabList({required this.itemCount, required this.itemBuilder});

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  ConsumerState<_TabList> createState() => _TabListState();
}

class _TabListState extends ConsumerState<_TabList>
    with AutomaticKeepAliveClientMixin {
  /// Keeps each tab's scroll position while another one is showing.
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.itemCount == 0) {
      return MessageView(
        icon: Icons.search_off_rounded,
        title: 'No matches for "${ref.watch(searchQueryProvider)}"',
        detail: 'Try a different search.',
      );
    }
    return RefreshIndicator(
      onRefresh: () => ref.read(libraryProvider.notifier).refresh(),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
        itemCount: widget.itemCount,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: widget.itemBuilder,
      ),
    );
  }
}

class _SongsTab extends ConsumerWidget {
  const _SongsTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final visible = ref.watch(visibleTracksProvider);
    final total = ref.watch(libraryProvider).value?.length ?? 0;
    final currentTrack = ref.watch(currentTrackProvider);

    return Column(
      children: [
        Expanded(
          child: _TabList(
            itemCount: visible.length,
            itemBuilder: (context, index) {
              final track = visible[index];
              return TrackCard(
                track: track,
                isPlaying: currentTrack?.id == track.id,
                // Tapping a row keeps whatever shuffle/repeat setting is in
                // force — the user picked a starting track, not an order.
                onTap: () => ref
                    .read(playbackControllerProvider)
                    .playAll(
                      visible,
                      source: const LibrarySource(),
                      index: index,
                    ),
                trailing: IconButton(
                  tooltip: 'More',
                  icon: const Icon(Icons.more_vert_rounded),
                  onPressed: () => TrackActionsSheet.show(context, track),
                ),
              );
            },
          ),
        ),
        if (visible.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              '${visible.length} of $total tracks',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

class _GroupsTab extends ConsumerWidget {
  const _GroupsTab({required this.kind});

  final GroupKind kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = searchGroups(
      ref.watch(trackGroupsProvider(kind)),
      ref.watch(searchQueryProvider),
    );

    return _TabList(
      itemCount: groups.length,
      itemBuilder: (context, index) => _GroupCard(group: groups[index]),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.group});

  final TrackGroup group;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Card(
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        leading: group.kind == GroupKind.album
            ? AlbumArt(track: group.tracks.first, size: 48)
            : Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(switch (group.kind) {
                  GroupKind.album => Icons.album_rounded,
                  GroupKind.artist => Icons.person_rounded,
                  GroupKind.genre => Icons.sell_rounded,
                  GroupKind.folder => Icons.folder_rounded,
                }, color: scheme.onPrimaryContainer),
              ),
        title: Text(
          group.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          [
            trackCountLabel(group.tracks.length),
            if (group.subtitle.isNotEmpty) group.subtitle,
          ].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                GroupDetailScreen(kind: group.kind, groupKey: group.key),
          ),
        ),
      ),
    );
  }
}

class _ThemeDialog extends ConsumerWidget {
  const _ThemeDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(themeModeProvider);
    return SimpleDialog(
      title: const Text('Theme'),
      children: [
        for (final (mode, label) in const [
          (ThemeMode.system, 'Same as device'),
          (ThemeMode.light, 'Light'),
          (ThemeMode.dark, 'Dark'),
        ])
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            selected: mode == current,
            leading: Icon(
              mode == current
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
            ),
            title: Text(label),
            onTap: () {
              ref.read(themeModeProvider.notifier).update(mode);
              Navigator.of(context).pop();
            },
          ),
      ],
    );
  }
}
