import 'package:material_ui/material_ui.dart';

import 'color_palettes.dart';

class AppTheme {
  AppTheme._();

  static ThemeData light({
    String paletteId = SiteColorPalettes.defaultPaletteId,
    bool highContrast = false,
  }) {
    final palette = SiteColorPalettes.byId(paletteId);
    final tokens = palette.light;
    final border = highContrast ? const Color(0xFF1E293B) : tokens.border;
    final primary = highContrast ? tokens.primaryActive : tokens.primary;
    final secondaryText = highContrast
        ? const Color(0xFF1E293B)
        : tokens.textSecondary;

    final scheme = ColorScheme.light(
      primary: primary,
      onPrimary: tokens.onPrimary,
      primaryContainer: tokens.primaryContainer,
      onPrimaryContainer: tokens.onPrimaryContainer,
      secondary: tokens.secondary,
      onSecondary: tokens.onSecondary,
      secondaryContainer: tokens.secondaryContainer,
      onSecondaryContainer: tokens.onSecondaryContainer,
      surface: tokens.surface,
      onSurface: tokens.textPrimary,
      surfaceContainerHighest: tokens.surfaceAlt,
      onSurfaceVariant: secondaryText,
      outline: border,
      outlineVariant: border,
      error: tokens.error,
    );

    return _buildTheme(
      palette: palette,
      brightness: Brightness.light,
      scheme: scheme,
      scaffoldBg: tokens.background,
      cardColor: tokens.surface,
      borderColor: border,
      textPrimary: tokens.textPrimary,
      textSecondary: secondaryText,
    );
  }

  static ThemeData dark({
    String paletteId = SiteColorPalettes.defaultPaletteId,
    bool highContrast = false,
  }) {
    final palette = SiteColorPalettes.byId(paletteId);
    final tokens = palette.dark;
    final border = highContrast ? const Color(0xFF94A3B8) : tokens.border;
    final primary = highContrast ? tokens.primaryHover : tokens.primary;
    final secondaryText = highContrast
        ? const Color(0xFFE2E8F0)
        : tokens.textSecondary;

    final scheme = ColorScheme.dark(
      primary: primary,
      onPrimary: tokens.onPrimary,
      primaryContainer: tokens.primaryContainer,
      onPrimaryContainer: tokens.onPrimaryContainer,
      secondary: tokens.secondary,
      onSecondary: tokens.onSecondary,
      secondaryContainer: tokens.secondaryContainer,
      onSecondaryContainer: tokens.onSecondaryContainer,
      surface: tokens.surface,
      onSurface: tokens.textPrimary,
      surfaceContainerHighest: tokens.surfaceAlt,
      onSurfaceVariant: secondaryText,
      outline: border,
      outlineVariant: border,
      error: tokens.error,
    );

    return _buildTheme(
      palette: palette,
      brightness: Brightness.dark,
      scheme: scheme,
      scaffoldBg: tokens.background,
      cardColor: tokens.surface,
      borderColor: border,
      textPrimary: tokens.textPrimary,
      textSecondary: secondaryText,
    );
  }

  static ThemeData _buildTheme({
    required SiteColorPalette palette,
    required Brightness brightness,
    required ColorScheme scheme,
    required Color scaffoldBg,
    required Color cardColor,
    required Color borderColor,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    final paletteExt = SitePaletteThemeExtension.fromPalette(
      palette,
      brightness: brightness,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      dividerColor: borderColor,
      extensions: [paletteExt],
      dividerTheme: DividerThemeData(
        color: borderColor,
        thickness: 1,
        space: 1,
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: borderColor),
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: cardColor,
        foregroundColor: textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: textPrimary,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.2,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 11,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: borderColor),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        hintStyle: TextStyle(color: textSecondary, fontSize: 14),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        side: BorderSide(color: borderColor),
        labelStyle: TextStyle(fontSize: 12, color: textPrimary),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          side: BorderSide(color: borderColor),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: borderColor),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      textTheme: TextTheme(
        headlineMedium: TextStyle(
          color: textPrimary,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
          height: 1.2,
        ),
        titleLarge: TextStyle(
          color: textPrimary,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        titleMedium: TextStyle(
          color: textPrimary,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.15,
        ),
        titleSmall: TextStyle(color: textPrimary, fontWeight: FontWeight.w600),
        bodyLarge: TextStyle(color: textPrimary, height: 1.55, fontSize: 15.5),
        bodyMedium: TextStyle(color: textPrimary, height: 1.48, fontSize: 14),
        bodySmall: TextStyle(color: textSecondary, height: 1.4, fontSize: 12.5),
        labelMedium: TextStyle(
          color: textSecondary,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}
