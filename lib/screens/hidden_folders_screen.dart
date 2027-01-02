import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../models/track_group.dart';
import '../providers/library_providers.dart';
import '../widgets/message_view.dart';

/// Every folder with music in it, and whether it is in the library.
class HiddenFoldersScreen extends ConsumerWidget {
  const HiddenFoldersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final filter = ref.watch(libraryFilterProvider);
    final groups = {
      for (final group in groupTracks(
        ref.watch(scannedLibraryProvider).value ?? const [],
        GroupKind.folder,
      ))
        group.key: group,
    };
    // A hidden folder that has since been emptied stays listed, so that it can
    // still be shown again.
    final folders = {...groups.keys, ...filter.hiddenFolders}.toList()..sort();

    return Scaffold(
      appBar: AppBar(title: const Text('Folders to show')),
      body: folders.isEmpty
          ? const MessageView(
              icon: Icons.folder_off_outlined,
              title: 'No folders',
              detail: 'Folders appear here once music has been found in them.',
            )
          : ListView.builder(
              itemCount: folders.length,
              itemBuilder: (context, index) {
                final folder = folders[index];
                final viaParent = filter.hiddenFolders.any(
                  (other) => folder.startsWith('$other/'),
                );
                return SwitchListTile(
                  title: Text(folder.split('/').last),
                  subtitle: Text(
                    viaParent
                        ? '$folder\nHidden with the folder it is in'
                        : '$folder\n'
                              '${trackCountLabel(groups[folder]?.tracks.length ?? 0)}',
                  ),
                  isThreeLine: true,
                  value: !viaParent && !filter.hiddenFolders.contains(folder),
                  onChanged: viaParent
                      ? null
                      : (show) => ref
                            .read(libraryFilterProvider.notifier)
                            .update(
                              filter.copyWith(
                                hiddenFolders: show
                                    ? ({...filter.hiddenFolders}
                                        ..remove(folder))
                                    : {...filter.hiddenFolders, folder},
                              ),
                            ),
                );
              },
            ),
    );
  }
}
