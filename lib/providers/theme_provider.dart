import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/database.dart';
import 'saved_state_provider.dart';

/// Light, dark or follow the system.
final themeModeProvider = NotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);

class ThemeModeNotifier extends SettingNotifier<ThemeMode> {
  @override
  String get key => AppDatabase.themeModeStateKey;

  @override
  ThemeMode decode(String? raw) =>
      ThemeMode.values.asNameMap()[raw] ?? ThemeMode.system;

  @override
  String encode(ThemeMode value) => value.name;
}
