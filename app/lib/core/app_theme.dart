import 'package:material_ui/material_ui.dart';

enum AppThemeStyle { dark, light, sunlight }

class AppTheme {
  static const Color _leicaRed = Color(0xFFD32F2F);
  static const Color _fieldAmber = Color(0xFFFFB300);
  static const Color _surveyBlue = Color(0xFF1E88E5);

  static ThemeData dark() {
    const surface = Color(0xFF14181F);
    const panel = Color(0xFF1D232D);
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: ColorScheme.dark(
        primary: _surveyBlue,
        secondary: _fieldAmber,
        error: _leicaRed,
        surface: surface,
        surfaceContainerHighest: panel,
      ),
      scaffoldBackgroundColor: surface,
      cardTheme: CardThemeData(
        color: panel,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: const Color(0xFF10141A),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      ),
    );
  }

  static ThemeData light() {
    const surface = Color(0xFFF3F5F8);
    const panel = Colors.white;
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: ColorScheme.light(
        primary: const Color(0xFF1565C0),
        secondary: const Color(0xFFEF6C00),
        error: _leicaRed,
        surface: surface,
        surfaceContainerHighest: panel,
      ),
      scaffoldBackgroundColor: surface,
      cardTheme: CardThemeData(
        color: panel,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: Colors.black.withValues(alpha: 0.1)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: const Color(0xFFF8FAFC),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      ),
    );
  }

  /// High-contrast outdoor "Plein Soleil" theme: pure white background, black borders & text.
  static ThemeData sunlight() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: const ColorScheme.light(
        primary: Colors.black,
        onPrimary: Colors.white,
        secondary: Color(0xFFD50000),
        error: Color(0xFFB71C1C),
        surface: Colors.white,
        onSurface: Colors.black,
        surfaceContainerHighest: Colors.white,
      ),
      scaffoldBackgroundColor: Colors.white,
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: Colors.black, width: 2.0),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: Colors.black, width: 1.8),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: Colors.black, width: 2.0),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      ),
    );
  }
}
