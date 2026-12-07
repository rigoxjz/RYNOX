import 'package:flutter/cupertino.dart';

/// Apple Music visual design tokens & dynamic Light/Dark CupertinoThemeData.
class AppleMusicTheme {
  /// Signature Apple Music pink-red accent (#FA243C).
  static const Color accent = Color(0xFFFA243C);
  static const Color accentSoft = Color(0x33FA243C);

  /// Editorial serif for display titles (Noto Serif on Android, Georgia on
  /// Windows). Used sparingly: big headings and lyric cards only.
  static const String serifFamily = 'serif';
  static const List<String> serifFallback = [
    'Noto Serif',
    'Georgia',
    'Times New Roman',
  ];

  /// Warm gold used as a second accent in editorial pieces (Apolo = the sun).
  static const Color gold = Color(0xFFE9C46A);

  // Dark palette constants (kept for backward compatibility & dark backdrops)
  static const Color backgroundDark = Color(0xFF000000);
  static const Color surfaceDark = Color(0xFF1C1C1E);
  static const Color surfaceElevatedDark = Color(0xFF2C2C2E);
  static const Color separatorDark = Color(0x33FFFFFF);
  static const Color labelPrimaryDark = Color(0xFFFFFFFF);
  static const Color labelSecondaryDark = Color(0x99EBEBF5);
  static const Color labelTertiaryDark = Color(0x4DEBEBF5);

  // Light palette constants (Apple Music iOS Light Mode)
  static const Color backgroundLight = Color(0xFFFFFFFF);
  static const Color surfaceLight = Color(0xFFF2F2F7);
  static const Color surfaceElevatedLight = Color(0xFFE5E5EA);
  static const Color separatorLight = Color(0x26000000);
  static const Color labelPrimaryLight = Color(0xFF000000);
  static const Color labelSecondaryLight = Color(0x993C3C43);
  static const Color labelTertiaryLight = Color(0x4D3C3C43);

  static bool isDark(BuildContext context) =>
      CupertinoTheme.brightnessOf(context) == Brightness.dark;

  static Color bg(BuildContext context) =>
      isDark(context) ? backgroundDark : backgroundLight;

  static Color surface(BuildContext context) =>
      isDark(context) ? surfaceDark : surfaceLight;

  static Color surfaceElevated(BuildContext context) =>
      isDark(context) ? surfaceElevatedDark : surfaceElevatedLight;

  static Color separator(BuildContext context) =>
      isDark(context) ? separatorDark : separatorLight;

  static Color labelPrimary(BuildContext context) =>
      isDark(context) ? labelPrimaryDark : labelPrimaryLight;

  static Color labelSecondary(BuildContext context) =>
      isDark(context) ? labelSecondaryDark : labelSecondaryLight;

  static Color labelTertiary(BuildContext context) =>
      isDark(context) ? labelTertiaryDark : labelTertiaryLight;

  static Color tabBarBg(BuildContext context) =>
      isDark(context) ? const Color(0xE0141416) : const Color(0xE8F9F9FB);

  static Color miniPlayerBg(BuildContext context) =>
      isDark(context) ? const Color(0xCC242428) : const Color(0xE6F2F2F7);

  static const CupertinoThemeData darkTheme = CupertinoThemeData(
    brightness: Brightness.dark,
    primaryColor: accent,
    primaryContrastingColor: CupertinoColors.white,
    scaffoldBackgroundColor: backgroundDark,
    barBackgroundColor: Color(0xD9161618),
    textTheme: CupertinoTextThemeData(
      primaryColor: accent,
      textStyle: TextStyle(
        inherit: false,
        color: labelPrimaryDark,
        fontSize: 16,
        letterSpacing: -0.2,
      ),
      actionTextStyle: TextStyle(
        inherit: false,
        color: accent,
        fontSize: 17,
        letterSpacing: -0.41,
      ),
      navActionTextStyle: TextStyle(
        inherit: false,
        color: accent,
        fontSize: 17,
        letterSpacing: -0.41,
      ),
      navLargeTitleTextStyle: TextStyle(
        inherit: false,
        color: labelPrimaryDark,
        fontSize: 34,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      navTitleTextStyle: TextStyle(
        inherit: false,
        color: labelPrimaryDark,
        fontSize: 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
      ),
      tabLabelTextStyle: TextStyle(
        inherit: false,
        fontSize: 10,
        fontWeight: FontWeight.w500,
      ),
    ),
  );

  static const CupertinoThemeData lightTheme = CupertinoThemeData(
    brightness: Brightness.light,
    primaryColor: accent,
    primaryContrastingColor: CupertinoColors.white,
    scaffoldBackgroundColor: backgroundLight,
    barBackgroundColor: Color(0xE6F9F9FB),
    textTheme: CupertinoTextThemeData(
      primaryColor: accent,
      textStyle: TextStyle(
        inherit: false,
        color: labelPrimaryLight,
        fontSize: 16,
        letterSpacing: -0.2,
      ),
      actionTextStyle: TextStyle(
        inherit: false,
        color: accent,
        fontSize: 17,
        letterSpacing: -0.41,
      ),
      navActionTextStyle: TextStyle(
        inherit: false,
        color: accent,
        fontSize: 17,
        letterSpacing: -0.41,
      ),
      navLargeTitleTextStyle: TextStyle(
        inherit: false,
        color: labelPrimaryLight,
        fontSize: 34,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      navTitleTextStyle: TextStyle(
        inherit: false,
        color: labelPrimaryLight,
        fontSize: 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
      ),
      tabLabelTextStyle: TextStyle(
        inherit: false,
        fontSize: 10,
        fontWeight: FontWeight.w500,
      ),
    ),
  );
}
