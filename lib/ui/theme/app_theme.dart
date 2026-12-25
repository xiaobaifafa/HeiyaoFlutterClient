import 'package:material_ui/material_ui.dart';

abstract final class HeiyaoColors {
  static const background = Color(0xFFF8FAFC);
  static const surface = Color(0xFFFFFFFF);
  static const border = Color(0xFFE5E7EB);
  static const text = Color(0xFF172033);
  static const muted = Color(0xFF7B8798);
  static const primary = Color(0xFF2563EB);
  static const primarySoft = Color(0xFFEFF5FF);
  static const success = Color(0xFF10B981);
  static const danger = Color(0xFFEF4444);
  static const warning = Color(0xFFF59E0B);
  static const mint = Color(0xFF16B981);
}

ThemeData buildHeiyaoTheme() {
  final scheme =
      ColorScheme.fromSeed(
        seedColor: HeiyaoColors.primary,
        brightness: Brightness.light,
      ).copyWith(
        primary: HeiyaoColors.primary,
        surface: HeiyaoColors.surface,
        error: HeiyaoColors.danger,
      );
  final controlOverlay = WidgetStateProperty.resolveWith<Color?>((states) {
    if (states.contains(WidgetState.pressed)) {
      return HeiyaoColors.primary.withValues(alpha: .13);
    }
    if (states.contains(WidgetState.hovered)) {
      return HeiyaoColors.primary.withValues(alpha: .07);
    }
    return null;
  });
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: HeiyaoColors.background,
    fontFamily: 'Microsoft YaHei UI',
    fontFamilyFallback: const ['PingFang SC', 'Microsoft YaHei'],
    textTheme: const TextTheme(
      headlineMedium: TextStyle(
        color: HeiyaoColors.text,
        fontSize: 24,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.5,
      ),
      titleLarge: TextStyle(
        color: HeiyaoColors.text,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
      titleMedium: TextStyle(
        color: HeiyaoColors.text,
        fontSize: 14,
        fontWeight: FontWeight.w700,
      ),
      bodyMedium: TextStyle(color: HeiyaoColors.text, fontSize: 13),
      bodySmall: TextStyle(color: HeiyaoColors.muted, fontSize: 11),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: HeiyaoColors.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
      hintStyle: const TextStyle(color: HeiyaoColors.muted, fontSize: 13),
      labelStyle: const TextStyle(color: HeiyaoColors.muted, fontSize: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: const BorderSide(color: HeiyaoColors.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: const BorderSide(color: HeiyaoColors.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: const BorderSide(color: HeiyaoColors.primary, width: 1.4),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(13),
        borderSide: const BorderSide(color: HeiyaoColors.danger),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: HeiyaoColors.border,
      thickness: 1,
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(overlayColor: controlOverlay),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(overlayColor: controlOverlay),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(overlayColor: controlOverlay),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(overlayColor: controlOverlay),
    ),
  );
}
