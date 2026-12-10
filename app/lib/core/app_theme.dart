import 'package:material_ui/material_ui.dart';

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
}
