import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ThemeController extends ChangeNotifier {
  static const _kTheme = 'rootmote_theme_mode';
  ThemeMode _mode = ThemeMode.system;

  ThemeMode get mode => _mode;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kTheme) ?? 'system';
    _mode = _fromStr(raw);
    notifyListeners();
  }

  Future<void> setMode(ThemeMode m) async {
    _mode = m;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kTheme, m.name);
  }

  static ThemeMode _fromStr(String s) {
    switch (s) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }
}

/// RootMote Design Tokens — Tactile Hardware-Inspired Operate Surface
class RootMoteTokens {
  // Dark Surfaces (matte anodized obsidian hierarchy)
  static const Color bg = Color(0xFF0C0E12);
  static const Color surface = Color(0xFF141820);
  static const Color surfaceRaised = Color(0xFF1C222D);
  static const Color border = Color(0xFF283142);

  // Light Surfaces
  static const Color lightBg = Color(0xFFF6F8FB);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightRaised = Color(0xFFEEF2F7);
  static const Color lightBorder = Color(0xFFDBE2EC);

  // Foreground
  static const Color textPrimary = Color(0xFFF2F5FA);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color textMuted = Color(0xFF7B8AA0);

  // Semantic Signals
  static const Color signal = Color(0xFF00E599); // Active / Connected
  static const Color signalLight = Color(0xFF059669);
  static const Color signalDim = Color(0xFF0D3327);
  static const Color amber = Color(0xFFF59E0B); // Gyro / Armed
  static const Color danger = Color(0xFFEF4444); // Error / Disconnect
  static const Color dangerDim = Color(0xFF3A161A);

  static const double radiusSurface = 14;
  static const double radiusControl = 12;

  static const TextStyle tabular = TextStyle(
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color bgOf(BuildContext context) => isDark(context) ? bg : lightBg;
  static Color surfaceOf(BuildContext context) =>
      isDark(context) ? surface : lightSurface;
  static Color raisedOf(BuildContext context) =>
      isDark(context) ? surfaceRaised : lightRaised;
  static Color surfaceRaisedOf(BuildContext context) => raisedOf(context);
  static Color borderOf(BuildContext context) =>
      isDark(context) ? border : lightBorder;
  static Color signalOf(BuildContext context) =>
      isDark(context) ? signal : signalLight;
  static Color signalDimOf(BuildContext context) =>
      isDark(context) ? signalDim : const Color(0xFFD1FAE5);
  static Color textPrimaryOf(BuildContext context) =>
      isDark(context) ? textPrimary : const Color(0xFF0F172A);
  static Color textSecondaryOf(BuildContext context) =>
      isDark(context) ? textSecondary : const Color(0xFF475569);
  static Color textMutedOf(BuildContext context) =>
      isDark(context) ? textMuted : const Color(0xFF64748B);

  static ThemeData buildTheme() {
    const cs = ColorScheme.dark(
      surface: surface,
      primary: signal,
      onPrimary: Color(0xFF061B14),
      primaryContainer: signalDim,
      onPrimaryContainer: signal,
      secondary: amber,
      onSecondary: Color(0xFF1F1400),
      error: danger,
      onError: Colors.white,
      errorContainer: dangerDim,
      onErrorContainer: Color(0xFFFCA5A5),
      outlineVariant: border,
      surfaceContainerHigh: surface,
      surfaceContainerHighest: surfaceRaised,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: cs,
      scaffoldBackgroundColor: bg,
      appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 16,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: signalDim,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final active = states.contains(WidgetState.selected);
          return IconThemeData(
            color: active ? signal : textSecondary,
            size: 22,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final active = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            color: active ? textPrimary : textSecondary,
          );
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bg,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusControl),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusControl),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusControl),
          borderSide: const BorderSide(color: signal, width: 1.5),
        ),
        labelStyle: const TextStyle(color: textSecondary, fontSize: 13),
        hintStyle: const TextStyle(color: textMuted, fontSize: 13),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusControl),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      dividerColor: border,
    );
  }

  static ThemeData buildLightTheme() {
    const cs = ColorScheme.light(
      surface: lightSurface,
      primary: signalLight,
      onPrimary: Colors.white,
      primaryContainer: Color(0xFFD1FAE5),
      onPrimaryContainer: Color(0xFF065F46),
      secondary: amber,
      onSecondary: Colors.white,
      error: danger,
      onError: Colors.white,
      outlineVariant: lightBorder,
      surfaceContainerHigh: lightSurface,
      surfaceContainerHighest: lightRaised,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: cs,
      scaffoldBackgroundColor: lightBg,
      appBarTheme: const AppBarTheme(
        backgroundColor: lightBg,
        foregroundColor: Color(0xFF0F172A),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 16,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: lightSurface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: const Color(0xFFD1FAE5),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final active = states.contains(WidgetState.selected);
          return IconThemeData(
            color: active ? signalLight : const Color(0xFF64748B),
            size: 22,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final active = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
            color: active ? const Color(0xFF0F172A) : const Color(0xFF64748B),
          );
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: lightSurface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusControl),
          borderSide: const BorderSide(color: lightBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusControl),
          borderSide: const BorderSide(color: lightBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusControl),
          borderSide: const BorderSide(color: signalLight, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 46),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusControl),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      dividerColor: lightBorder,
    );
  }
}
