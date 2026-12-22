import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Monochrome minimal design tokens: blacks, whites, and neutral greys.
/// Surface hierarchy relies on tonal contrast rather than border lines.
class PaperoColors {
  final bool isDark;
  final Color bg;
  final Color surface;
  final Color surfaceSubtle;
  final Color surfaceHigh;
  final Color ink;
  final Color inkSecondary;
  final Color inkMuted;
  final Color hairline;
  final Color buttonBg;
  final Color buttonFg;

  const PaperoColors._({
    required this.isDark,
    required this.bg,
    required this.surface,
    required this.surfaceSubtle,
    required this.surfaceHigh,
    required this.ink,
    required this.inkSecondary,
    required this.inkMuted,
    required this.hairline,
    required this.buttonBg,
    required this.buttonFg,
  });

  static const light = PaperoColors._(
    isDark: false,
    bg: Color(0xFFFFFFFF),
    surface: Color(0xFFF5F5F5),
    surfaceSubtle: Color(0xFFFAFAFA),
    surfaceHigh: Color(0xFFEBEBEB),
    ink: Color(0xFF0A0A0A),
    inkSecondary: Color(0xFF525252),
    inkMuted: Color(0xFF8A8A8A),
    hairline: Color(0x14000000),
    buttonBg: Color(0xFF0A0A0A),
    buttonFg: Color(0xFFFFFFFF),
  );

  static const dark = PaperoColors._(
    isDark: true,
    bg: Color(0xFF0A0A0A),
    surface: Color(0xFF151515),
    surfaceSubtle: Color(0xFF111111),
    surfaceHigh: Color(0xFF222222),
    ink: Color(0xFFFAFAFA),
    inkSecondary: Color(0xFFA3A3A3),
    inkMuted: Color(0xFF737373),
    hairline: Color(0x1FFFFFFF),
    buttonBg: Color(0xFFFAFAFA),
    buttonFg: Color(0xFF0A0A0A),
  );

  static PaperoColors of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }
}

ThemeData buildPaperoTheme(Brightness brightness) {
  final c = brightness == Brightness.dark ? PaperoColors.dark : PaperoColors.light;
  final overlay = brightness == Brightness.dark
      ? SystemUiOverlayStyle.light
      : SystemUiOverlayStyle.dark;

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: 'GoogleSans',
    scaffoldBackgroundColor: c.bg,
    colorScheme: ColorScheme(
      brightness: brightness,
      primary: c.ink,
      onPrimary: c.bg,
      secondary: c.inkSecondary,
      onSecondary: c.bg,
      error: c.ink,
      onError: c.bg,
      surface: c.surface,
      onSurface: c.ink,
    ),
    splashFactory: InkSparkle.splashFactory,
    appBarTheme: AppBarTheme(
      backgroundColor: c.bg,
      foregroundColor: c.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      systemOverlayStyle: overlay.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: c.bg,
      ),
      titleTextStyle: TextStyle(
        color: c.ink,
        fontSize: 18,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.4,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: c.hairline,
      thickness: 0.5,
      space: 0.5,
    ),
    textTheme: TextTheme(
      displaySmall: TextStyle(
        color: c.ink,
        fontSize: 30,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.9,
        height: 1.12,
      ),
      headlineSmall: TextStyle(
        color: c.ink,
        fontSize: 22,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.5,
        height: 1.2,
      ),
      titleMedium: TextStyle(
        color: c.ink,
        fontSize: 15,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
      ),
      bodyMedium: TextStyle(
        color: c.ink,
        fontSize: 14,
        height: 1.45,
      ),
      bodySmall: TextStyle(
        color: c.inkSecondary,
        fontSize: 12.5,
        height: 1.4,
      ),
      labelMedium: TextStyle(
        color: c.inkSecondary,
        fontSize: 11.5,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.2,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.ink,
      contentTextStyle: TextStyle(color: c.bg, fontSize: 13.5),
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: c.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(999),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(999),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(999),
        borderSide: BorderSide.none,
      ),
      hintStyle: TextStyle(color: c.inkMuted, fontSize: 14),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
    ),
  );
}
