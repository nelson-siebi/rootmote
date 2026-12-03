import 'dart:ui';
import 'package:flutter/material.dart';

/// RootMote Design Tokens — Tactile Hardware-Inspired Dark Operate Surface
class RootMoteTokens {
  // Surfaces (matte anodized obsidian hierarchy)
  static const Color bg = Color(0xFF0C0E12);
  static const Color surface = Color(0xFF141820);
  static const Color surfaceRaised = Color(0xFF1C222D);
  static const Color border = Color(0xFF283142);

  // Foreground (WCAG AA >= 4.5:1 on surface & bg)
  static const Color textPrimary = Color(0xFFF2F5FA);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color textMuted = Color(0xFF7B8AA0);

  // Semantic Signals
  static const Color signal = Color(0xFF00E599); // Active / Connected
  static const Color signalDim = Color(0xFF0D3327);
  static const Color amber = Color(0xFFF59E0B); // Gyro / Armed
  static const Color danger = Color(0xFFEF4444); // Error / Disconnect
  static const Color dangerDim = Color(0xFF3A161A);

  // Radii (12-16px surfaces, pills only for small controls)
  static const double radiusSurface = 14;
  static const double radiusControl = 12;

  static const TextStyle tabular = TextStyle(
    fontFeatures: [FontFeature.tabularFigures()],
  );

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
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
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
}
