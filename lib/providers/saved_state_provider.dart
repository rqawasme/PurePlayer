import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'library_providers.dart';

/// Overridden in `main()` with everything in `app_state`, read before the first
/// frame, so that settings never flash their defaults.
final initialStateProvider = Provider<Map<String, String>>((ref) => const {});

/// The saved settings, by `app_state` key.
final savedStateProvider =
    NotifierProvider<SavedStateNotifier, Map<String, String>>(
      SavedStateNotifier.new,
    );

class SavedStateNotifier extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => ref.watch(initialStateProvider);

  void put(String key, String value) {
    state = {...state, key: value};
    unawaited(ref.read(databaseProvider).writeState(key, value));
  }
}

/// One setting, stored as a string under [key].
abstract class SettingNotifier<T> extends Notifier<T> {
  String get key;

  /// Must cope with null (never saved) and with anything unreadable.
  T decode(String? raw);

  String encode(T value);

  @override
  T build() =>
      decode(ref.watch(savedStateProvider.select((saved) => saved[key])));

  void update(T value) =>
      ref.read(savedStateProvider.notifier).put(key, encode(value));
}
