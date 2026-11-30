import 'package:flutter/material.dart';

/// AfuDesk renkleri: siyah zemin, sarı vurgu, cam (yarı saydam) yüzeyler.
class Renk {
  static const zemin = Color(0xFF0A0A0A);
  static const yuzey = Color(0x1FFFFFFF); // cam: %12 beyaz
  static const yuzey2 = Color(0x29FFFFFF); // cam: %16 beyaz
  static const cubuk = Color(0xE6161616); // ekran üstü çubuk: neredeyse opak cam
  static const cizgi = Color(0x33FFD60A); // ince sarı cam kenarı
  static const vurgu = Color(0xFFFFD60A);
  static const vurguUstu = Color(0xFF0A0A0A); // sarı üstündeki yazı
  static const basari = Color(0xFF46C98B);
  static const tehlike = Color(0xFFFF6B6B);
  static const soluk = Color(0xFFB8B2A0);
}

ThemeData afuTema() {
  final sema = ColorScheme.fromSeed(
    seedColor: Renk.vurgu,
    brightness: Brightness.dark,
    surface: const Color(0xFF141414),
  ).copyWith(
    primary: Renk.vurgu,
    onPrimary: Renk.vurguUstu,
    secondary: Renk.vurgu,
    onSecondary: Renk.vurguUstu,
    error: Renk.tehlike,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: sema,
    scaffoldBackgroundColor: Renk.zemin,
    appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent, elevation: 0, scrolledUnderElevation: 0, centerTitle: false),
    cardTheme: CardThemeData(
      color: Renk.yuzey,
      elevation: 0,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18), side: const BorderSide(color: Renk.cizgi)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: const Color(0xF2161616),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20), side: const BorderSide(color: Renk.cizgi)),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Color(0xF2161616),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: Color(0xF2202020),
      contentTextStyle: TextStyle(color: Colors.white),
      actionTextColor: Renk.vurgu,
      behavior: SnackBarBehavior.floating,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Renk.yuzey2,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Renk.vurgu)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Renk.vurgu,
        foregroundColor: Renk.vurguUstu,
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Renk.vurgu,
        side: const BorderSide(color: Renk.cizgi),
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: Renk.vurgu, minimumSize: const Size(0, 48)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Renk.vurgu),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Renk.vurguUstu : null),
      trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Renk.vurgu : null),
    ),
  );
}
