import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/sleep_timer_provider.dart';

/// Moon icon that opens the sleep timer, lit while one is running.
class SleepTimerButton extends ConsumerWidget {
  const SleepTimerButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(sleepTimerProvider) != null;
    return IconButton(
      tooltip: active ? 'Sleep timer (on)' : 'Sleep timer',
      isSelected: active,
      color: active ? Theme.of(context).colorScheme.primary : null,
      icon: Icon(active ? Icons.bedtime_rounded : Icons.bedtime_outlined),
      onPressed: () => SleepTimerSheet.show(context),
    );
  }
}

class SleepTimerSheet extends ConsumerWidget {
  const SleepTimerSheet({super.key});

  static const _minutes = [5, 15, 30, 45, 60, 90];

  static Future<void> show(BuildContext context) => showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const SleepTimerSheet(),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final timer = ref.watch(sleepTimerProvider);
    final notifier = ref.read(sleepTimerProvider.notifier);

    void choose(VoidCallback action) {
      action();
      Navigator.of(context).pop();
    }

    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(switch (timer) {
                null => 'Stop playing after',
                SleepAfterTrack() => 'Stopping after this track',
                SleepAt(:final time) =>
                  'Stopping at ${TimeOfDay.fromDateTime(time).format(context)}',
              }, style: theme.textTheme.titleMedium),
            ),
            if (timer != null)
              ListTile(
                leading: const Icon(Icons.timer_off_outlined),
                title: const Text('Turn off timer'),
                onTap: () => choose(notifier.cancel),
              ),
            ListTile(
              leading: const Icon(Icons.music_note_rounded),
              title: const Text('End of this track'),
              onTap: () => choose(notifier.stopAfterTrack),
            ),
            for (final minutes in _minutes)
              ListTile(
                leading: const Icon(Icons.timer_outlined),
                title: Text('$minutes minutes'),
                onTap: () =>
                    choose(() => notifier.startFor(Duration(minutes: minutes))),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
