import 'package:material_ui/material_ui.dart';

/// Adaptive Material 3 light & dark themes driven by the OS color scheme and
/// system accent color (GNOME/KDE XDG portal on Linux, Material You on Android).
class LumisTheme {
  // Semantic status colors (readable on both light and dark surfaces)
  static const Color okGreen = Color(0xFF2EB872);
  static const Color lanBlue = Color(0xFF3E95F5);
  static const Color warnAmber = Color(0xFFE09F3E);
  static const Color errRed = Color(0xFFE05252);

  // Backwards-compatible neutral dark tokens (prefer Theme.of(context).colorScheme)
  static const Color bg = Color(0xFF0E1013);
  static const Color surface = Color(0xFF16191E);
  static const Color surfaceHigh = Color(0xFF1E2229);
  static const Color border = Color(0xFF282D36);
  static const Color textPrimary = Color(0xFFECEFF4);
  static const Color textMuted = Color(0xFF8C96A6);
  static const Color accent = Color(0xFF5FB4FF);

  static ThemeData light({Color seed = accent}) => _build(
        ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.light),
      );

  static ThemeData dark({Color seed = accent}) => _build(
        ColorScheme.fromSeed(seedColor: seed, brightness: Brightness.dark),
      );

  static ThemeData _build(ColorScheme scheme) {
    final isDark = scheme.brightness == Brightness.dark;
    return ThemeData(
      useMaterial3: true,
      brightness: scheme.brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      dividerColor: scheme.outlineVariant,
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      cardTheme: CardThemeData(
        color: isDark
            ? scheme.surfaceContainerLow
            : scheme.surfaceContainerLowest,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.surfaceContainerHighest,
        thumbColor: scheme.primary,
        overlayColor: scheme.primary.withValues(alpha: 0.14),
        trackHeight: 4,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
      ),
    );
  }
}
