import 'package:flutter/material.dart';

/// The water/purity palette: aqua on near-white, or on deep teal-black.
abstract final class AppTheme {
  /// Seed for the Material 3 scheme — a clear water cyan.
  static const seed = Color(0xFF00B8D4);

  /// White with the faintest aqua cast, under pure white cards.
  static ThemeData light() => _build(
    background: const Color(0xFFF6FDFE),
    scheme: ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.light)
        .copyWith(
          surface: Colors.white,
          surfaceContainerLowest: Colors.white,
          surfaceContainerLow: const Color(0xFFF2FBFC),
          surfaceContainer: const Color(0xFFEDF9FB),
          surfaceContainerHigh: const Color(0xFFE6F6F9),
        ),
  );

  /// Near-black with the same aqua cast; cards are a step lighter.
  static ThemeData dark() => _build(
    background: const Color(0xFF0B1517),
    scheme: ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark)
        .copyWith(
          surface: const Color(0xFF132124),
          surfaceContainerLowest: const Color(0xFF0B1517),
          surfaceContainerLow: const Color(0xFF162629),
          surfaceContainer: const Color(0xFF1A2B2F),
          surfaceContainerHigh: const Color(0xFF203338),
        ),
  );

  static ThemeData _build({
    required Color background,
    required ColorScheme scheme,
  }) {
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: background,
      splashFactory: InkSparkle.splashFactory,
      appBarTheme: AppBarThemeData(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 22,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
      ),
      cardTheme: CardThemeData(
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: scheme.primary.withValues(alpha: 0.10)),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primaryContainer,
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
      listTileTheme: const ListTileThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(14)),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.primary.withValues(alpha: 0.18),
        thumbColor: scheme.primary,
        overlayColor: scheme.primary.withValues(alpha: 0.12),
        trackHeight: 4,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.primary.withValues(alpha: 0.10),
        space: 1,
        thickness: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary.withValues(alpha: 0.18)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: scheme.primary.withValues(alpha: 0.18)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}
