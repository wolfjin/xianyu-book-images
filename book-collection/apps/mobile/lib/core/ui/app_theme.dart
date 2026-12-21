import 'package:flutter/material.dart';

class AppColors {
  static const blue = Color(0xFF007AFF);
  static const green = Color(0xFF34C759);
  static const orange = Color(0xFFFF9500);
  static const red = Color(0xFFFF3B30);
  static const purple = Color(0xFFAF52DE);
  static const indigo = Color(0xFF5856D6);

  static const heroGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF1C2148), Color(0xFF2B3A8E), Color(0xFF3F66DE)],
  );

  static const coverGradients = <LinearGradient>[
    LinearGradient(colors: [Color(0xFF8CBCFF), Color(0xFF3E6FD8)], begin: Alignment.topLeft, end: Alignment.bottomRight),
    LinearGradient(colors: [Color(0xFFB9AAFF), Color(0xFF6555C7)], begin: Alignment.topLeft, end: Alignment.bottomRight),
    LinearGradient(colors: [Color(0xFFFF9DB4), Color(0xFFB84263)], begin: Alignment.topLeft, end: Alignment.bottomRight),
    LinearGradient(colors: [Color(0xFF5CE08E), Color(0xFF2E7C4D)], begin: Alignment.topLeft, end: Alignment.bottomRight),
    LinearGradient(colors: [Color(0xFF7BB9F2), Color(0xFF2D5F94)], begin: Alignment.topLeft, end: Alignment.bottomRight),
  ];

  static bool isDark(BuildContext c) => Theme.of(c).brightness == Brightness.dark;

  static Color bg(BuildContext c) => isDark(c) ? const Color(0xFF000000) : const Color(0xFFF2F2F7);
  static Color card(BuildContext c) => isDark(c) ? const Color(0xFF1C1C1E) : Colors.white;
  static Color cardBorder(BuildContext c) =>
      isDark(c) ? const Color(0x14FFFFFF) : const Color(0x99FFFFFF);
  static Color text(BuildContext c) => isDark(c) ? const Color(0xFFF2F2F7) : const Color(0xFF1C1C1E);
  static Color secondary(BuildContext c) => isDark(c) ? const Color(0xFFA1A1A6) : const Color(0xFF6C6C70);
  static Color tertiary(BuildContext c) => isDark(c) ? const Color(0xFF8E8E93) : const Color(0xFF8E8E93);
  static Color separator(BuildContext c) =>
      isDark(c) ? const Color(0x8C545458) : const Color(0x1F3C3C43);
  static Color fill(BuildContext c) =>
      isDark(c) ? const Color(0x3D787880) : const Color(0x1F787880);
  static Color fillSoft(BuildContext c) =>
      isDark(c) ? const Color(0x24787880) : const Color(0x12787880);
  static Color bar(BuildContext c) =>
      isDark(c) ? const Color(0xDB161618) : const Color(0xDBF9F9FB);
  static Color get cardShadow => const Color(0x24101828);

  static LinearGradient pageGradient(BuildContext c) => isDark(c)
      ? const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF111218), Color(0xFF000000)],
          stops: [0, 0.42],
        )
      : const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFF6F7FB), Color(0xFFF2F2F7)],
          stops: [0, 0.42],
        );

  static LinearGradient coverGradientFor(String key) {
    final hash = key.codeUnits.fold<int>(0, (a, b) => a + b);
    return coverGradients[hash % coverGradients.length];
  }
}

class AppTheme {
  static ThemeData light() => _base(Brightness.light);
  static ThemeData dark() => _base(Brightness.dark);

  static ThemeData _base(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: AppColors.blue,
      brightness: brightness,
    ).copyWith(
      primary: AppColors.blue,
      surface: isDark ? const Color(0xFF1C1C1E) : Colors.white,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: isDark ? Colors.black : const Color(0xFFF2F2F7),
      fontFamilyFallback: const ['PingFang SC', 'Noto Sans SC', 'Microsoft YaHei'],
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      dividerColor: isDark ? const Color(0x8C545458) : const Color(0x1F3C3C43),
    );
  }
}

TextStyle appText(BuildContext c, {double size = 15, FontWeight weight = FontWeight.w400, Color? color, double? height}) {
  return TextStyle(
    fontSize: size,
    fontWeight: weight,
    color: color ?? AppColors.text(c),
    height: height ?? 1.35,
    letterSpacing: size >= 30 ? -0.7 : (size >= 20 ? -0.3 : 0),
  );
}
