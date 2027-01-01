import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/database.dart';
import 'library_providers.dart';

/// Light, dark or follow the system, restored from `app_state`.
final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

class ThemeModeNotifier extends Notifier<ThemeMode> {
  @override
  ThemeMode build() {
    unawaited(_restore());
    return ThemeMode.system;
  }

  Future<void> _restore() async {
    final name = await ref
        .read(databaseProvider)
        .readState(AppDatabase.themeModeStateKey);
    if (!ref.mounted) return;
    state = ThemeMode.values.asNameMap()[name] ?? state;
  }

  void update(ThemeMode mode) {
    state = mode;
    unawaited(
      ref
          .read(databaseProvider)
          .writeState(AppDatabase.themeModeStateKey, mode.name),
    );
  }
}
