import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/library_providers.dart';
import '../providers/theme_provider.dart';
import '../providers/transfer_providers.dart';
import '../widgets/run_transfer.dart';
import 'hidden_folders_screen.dart';
import 'sound_screen.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  static const _themes = {
    ThemeMode.system: 'Same as device',
    ThemeMode.light: 'Light',
    ThemeMode.dark: 'Dark',
  };

  static const _lengths = {
    0: 'Show everything',
    15: 'Shorter than 15 seconds',
    30: 'Shorter than 30 seconds',
    60: 'Shorter than 1 minute',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final mode = ref.watch(themeModeProvider);
    final filter = ref.watch(libraryFilterProvider);
    final hidden = filter.hiddenFolders.length;

    void open(Widget screen) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => screen));

    Future<void> choose<T>(
      String title,
      Map<T, String> options,
      T current,
      ValueChanged<T> onChosen,
    ) async {
      final chosen = await showDialog<T>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text(title),
          children: [
            for (final MapEntry(:key, :value) in options.entries)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                selected: key == current,
                leading: Icon(
                  key == current
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                ),
                title: Text(value),
                onTap: () => Navigator.of(context).pop(key),
              ),
          ],
        ),
      );
      if (chosen != null) onChosen(chosen);
    }

    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          ListTile(
            leading: const Icon(Icons.dark_mode_outlined),
            title: const Text('Theme'),
            subtitle: Text(_themes[mode]!),
            onTap: () => choose(
              'Theme',
              _themes,
              mode,
              ref.read(themeModeProvider.notifier).update,
            ),
          ),
          ListTile(
            leading: const Icon(Icons.tune_rounded),
            title: const Text('Sound'),
            subtitle: const Text('Equalizer, speed, skip silence'),
            onTap: () => open(const SoundScreen()),
          ),
          heading('Library'),
          ListTile(
            leading: const Icon(Icons.timer_outlined),
            title: const Text('Hide short tracks'),
            subtitle: Text(
              _lengths[filter.minSeconds] ??
                  'Shorter than ${filter.minSeconds} seconds',
            ),
            onTap: () => choose(
              'Hide short tracks',
              _lengths,
              filter.minSeconds,
              (seconds) => ref
                  .read(libraryFilterProvider.notifier)
                  .update(filter.copyWith(minSeconds: seconds)),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.folder_off_outlined),
            title: const Text('Folders'),
            subtitle: Text(hidden == 0 ? 'All shown' : '$hidden hidden'),
            onTap: () => open(const HiddenFoldersScreen()),
          ),
          heading('Backup'),
          ListTile(
            leading: const Icon(Icons.upload_file_outlined),
            title: const Text('Save a backup'),
            subtitle: const Text(
              'Playlists, favourites, play counts and settings. Not the music.',
            ),
            onTap: () => runTransfer(
              context,
              () async => await ref.read(transferProvider).exportBackup()
                  ? 'Backup saved'
                  : null,
            ),
          ),
          ListTile(
            leading: const Icon(Icons.restore_page_outlined),
            title: const Text('Restore a backup'),
            subtitle: const Text('Adds to what is here; nothing is removed'),
            onTap: () => runTransfer(context, () async {
              final result = await ref.read(transferProvider).importBackup();
              return result == null ? null : describeImport(result);
            }),
          ),
        ],
      ),
    );
  }
}
