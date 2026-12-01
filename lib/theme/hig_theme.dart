import 'package:flutter/cupertino.dart';

/// Apple Human Interface Guidelines (HIG) Theme Tokens & Helpers.
class HigTheme {
  HigTheme._();

  static const Color primaryBlue = CupertinoColors.systemBlue;
  static const Color activeGreen = CupertinoColors.systemGreen;
  static const Color destructiveRed = CupertinoColors.systemRed;
  static const Color warningOrange = CupertinoColors.systemOrange;

  static const List<String> avatarPaletteHex = [
    '#007AFF', // iOS Blue
    '#34C759', // iOS Green
    '#AF52DE', // iOS Purple
    '#FF9500', // iOS Orange
    '#FF2D55', // iOS Pink
    '#5856D6', // iOS Indigo
    '#00C7BE', // iOS Teal
    '#32ADE6', // iOS Cyan
  ];

  static Color parseHexColor(String hex, {Color fallback = primaryBlue}) {
    final cleaned = hex.replaceAll('#', '').trim();
    if (cleaned.length == 6) {
      final value = int.tryParse('FF$cleaned', radix: 16);
      if (value != null) return Color(value);
    } else if (cleaned.length == 8) {
      final value = int.tryParse(cleaned, radix: 16);
      if (value != null) return Color(value);
    }
    return fallback;
  }

  static CupertinoThemeData buildCupertinoTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    return CupertinoThemeData(
      brightness: brightness,
      primaryColor: CupertinoColors.systemBlue,
      primaryContrastingColor: CupertinoColors.white,
      scaffoldBackgroundColor: isDark
          ? CupertinoColors.black
          : CupertinoColors.systemGroupedBackground,
      barBackgroundColor: isDark
          ? const Color(0xCC1C1C1E)
          : const Color(0xCCF9F9F9),
      textTheme: CupertinoTextThemeData(
        primaryColor: CupertinoColors.systemBlue,
        navLargeTitleTextStyle: TextStyle(
          fontSize: 34,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.37,
          color: isDark ? CupertinoColors.white : CupertinoColors.black,
        ),
        navTitleTextStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.41,
          color: isDark ? CupertinoColors.white : CupertinoColors.black,
        ),
        textStyle: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w400,
          letterSpacing: -0.41,
          color: isDark ? CupertinoColors.white : CupertinoColors.black,
        ),
      ),
    );
  }

  static Color incomingBubbleColor(BuildContext context) {
    final isDark = CupertinoTheme.brightnessOf(context) == Brightness.dark;
    return isDark ? const Color(0xFF262629) : const Color(0xFFE9E9EB);
  }

  static Color outgoingBubbleColor(BuildContext context) {
    return CupertinoColors.systemBlue.resolveFrom(context);
  }

  static Color groupedCardColor(BuildContext context) {
    return CupertinoColors.secondarySystemGroupedBackground.resolveFrom(context);
  }

  static Color secondaryTextColor(BuildContext context) {
    return CupertinoColors.secondaryLabel.resolveFrom(context);
  }
}
