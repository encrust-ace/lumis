import 'package:material_ui/material_ui.dart';

/// Minimalist dark/neutral theme tuned for low-glare lighting control.
class LumisTheme {
  static const Color bg = Color(0xFF0E1013);
  static const Color surface = Color(0xFF16191E);
  static const Color surfaceHigh = Color(0xFF1E2229);
  static const Color border = Color(0xFF282D36);
  static const Color textPrimary = Color(0xFFECEFF4);
  static const Color textMuted = Color(0xFF8C96A6);
  static const Color accent = Color(0xFF5FB4FF);

  static const Color okGreen = Color(0xFF4CD48B);
  static const Color lanBlue = Color(0xFF5FB4FF);
  static const Color warnAmber = Color(0xFFF5B65B);
  static const Color errRed = Color(0xFFEF6B6B);

  static ThemeData dark() {
    const scheme = ColorScheme.dark(
      primary: accent,
      onPrimary: Color(0xFF09131C),
      surface: surface,
      onSurface: textPrimary,
      surfaceContainerHighest: surfaceHigh,
      outlineVariant: border,
      error: errRed,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      dividerColor: border,
      appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        foregroundColor: textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: border),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: accent,
        inactiveTrackColor: surfaceHigh,
        thumbColor: textPrimary,
        overlayColor: accent.withValues(alpha: 0.16),
        trackHeight: 4,
      ),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: Color(0xFF232B36),
        height: 64,
      ),
    );
  }
}
