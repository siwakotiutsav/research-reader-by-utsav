import 'package:material_ui/material_ui.dart';

class AppColors {
  AppColors._();

  // Light Mode — Warm Scholarly Ivory & Deep Slate-Indigo
  static const Color lightBackground = Color(0xFFF7F6F2);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceAlt = Color(0xFFF0EEE8);
  static const Color lightBorder = Color(0xFFE3DFD6);
  static const Color lightTextPrimary = Color(0xFF141B2D);
  static const Color lightTextSecondary = Color(0xFF525D73);
  static const Color lightTextMuted = Color(0xFF7D879C);
  static const Color lightPrimary = Color(0xFF1E3A5F);
  static const Color lightPrimaryContainer = Color(0xFFE4ECF7);
  static const Color lightAccent = Color(0xFFD97706);
  static const Color lightAccentSoft = Color(0xFFFEF3C7);

  // Dark Mode — Deep Ink Slate & Warm Paper Highlights
  static const Color darkBackground = Color(0xFF0D131F);
  static const Color darkSurface = Color(0xFF141C2B);
  static const Color darkSurfaceAlt = Color(0xFF1B2538);
  static const Color darkBorder = Color(0xFF28354D);
  static const Color darkTextPrimary = Color(0xFFF1F5F9);
  static const Color darkTextSecondary = Color(0xFFA7B5CC);
  static const Color darkTextMuted = Color(0xFF6F809B);
  static const Color darkPrimary = Color(0xFF7FB3F5);
  static const Color darkPrimaryContainer = Color(0xFF1E314D);
  static const Color darkAccent = Color(0xFFF59E0B);
  static const Color darkAccentSoft = Color(0xFF3A2B11);

  // Semantic colors
  static const Color success = Color(0xFF15803D);
  static const Color warning = Color(0xFFB45309);
  static const Color error = Color(0xFFDC2626);
  static const Color info = Color(0xFF0284C7);

  static const List<String> tagPalette = [
    '#2563EB',
    '#0F766E',
    '#D97706',
    '#7C3AED',
    '#DC2626',
    '#059669',
    '#DB2777',
    '#475569',
  ];

  static Color fromHex(String hex, {Color fallback = lightPrimary}) {
    final cleaned = hex.replaceAll('#', '').trim();
    if (cleaned.length == 6) {
      final val = int.tryParse('FF$cleaned', radix: 16);
      if (val != null) return Color(val);
    } else if (cleaned.length == 8) {
      final val = int.tryParse(cleaned, radix: 16);
      if (val != null) return Color(val);
    }
    return fallback;
  }
}
