import 'package:flutter/material.dart';

/// Paleta inspirada no tema escuro do Lichess.
class AppColors {
  static const background = Color(0xFF161512);
  static const surface = Color(0xFF262421);
  static const surface2 = Color(0xFF302E2C);
  static const strip = Color(0xFF1D1C1A);
  static const border = Color(0xFF3A3835);
  static const divider = Color(0xFF2A2826);
  static const text = Color(0xFFBABABA);
  static const textStrong = Color(0xFFE8E6E3);
  static const textMuted = Color(0xFF999999);
  static const textFaint = Color(0xFF777777);
  static const accent = Color(0xFF3692E7);
  static const good = Color(0xFF629924);
  static const analysis = Color(0xFFD59120);
  static const analysisLight = Color(0xFFF0C069);
  static const analysisBg = Color(0xFF3A2C12);
  static const analysisBorder = Color(0xFF5C451A);
  static const loss = Color(0xFFE0605A);
  static const comment = Color(0xFF7FB35A);

  static const folderColors = <Color>[
    Color(0xFF3692E7),
    Color(0xFF629924),
    Color(0xFFD59120),
    Color(0xFFB072D4),
    Color(0xFF999999),
    Color(0xFFE0605A),
  ];
}

ThemeData buildTheme() {
  const scheme = ColorScheme.dark(
    primary: AppColors.accent,
    onPrimary: Colors.white,
    secondary: AppColors.good,
    surface: AppColors.surface,
    onSurface: AppColors.textStrong,
    error: AppColors.loss,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: Brightness.dark);
  return base.copyWith(
    scaffoldBackgroundColor: AppColors.background,
    appBarTheme: const AppBarTheme(
      backgroundColor: AppColors.surface,
      foregroundColor: AppColors.textStrong,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.textStrong),
    ),
    dividerColor: AppColors.divider,
    textTheme: base.textTheme.apply(bodyColor: AppColors.text, displayColor: AppColors.textStrong),
    inputDecorationTheme: const InputDecorationTheme(
      filled: true,
      fillColor: AppColors.background,
      isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      border: OutlineInputBorder(borderSide: BorderSide(color: AppColors.border)),
      enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: AppColors.border)),
      focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: AppColors.accent)),
      labelStyle: TextStyle(color: AppColors.textMuted),
      hintStyle: TextStyle(color: AppColors.textFaint),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: AppColors.accent,
      foregroundColor: Colors.white,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: AppColors.surface,
      indicatorColor: AppColors.accent.withValues(alpha: 0.18),
      labelTextStyle: WidgetStateProperty.all(const TextStyle(fontSize: 12)),
    ),
    snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    dialogTheme: const DialogThemeData(backgroundColor: AppColors.surface),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: AppColors.surface),
    popupMenuTheme: const PopupMenuThemeData(color: AppColors.surface2),
  );
}

const sectionLabelStyle = TextStyle(
  fontSize: 12,
  fontWeight: FontWeight.w600,
  letterSpacing: 0.8,
  color: AppColors.textMuted,
);
