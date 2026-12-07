import 'package:material_ui/material_ui.dart';

abstract final class AppColors {
  static const background = Color(0xFF0B0E14);
  static const surface = Color(0xFF161B26);
  static const accent = Color(0xFF3D7BFF); // Israeli-flag blue, brightened
  static const focus = Color(0xFFFFFFFF);
  static const live = Color(0xFFE53935);
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.accent,
    brightness: Brightness.dark,
    surface: AppColors.surface,
  );
  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: AppColors.background,
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    focusColor: Colors.white24,
  );
}
