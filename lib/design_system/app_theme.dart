import 'package:material_ui/material_ui.dart';

import 'app_colors.dart';

class AppTheme {
  AppTheme._();

  static ThemeData light({bool highContrast = false}) {
    final border = highContrast
        ? const Color(0xFF1E293B)
        : AppColors.lightBorder;
    final primary = highContrast
        ? const Color(0xFF0F2540)
        : AppColors.lightPrimary;
    final secondaryText = highContrast
        ? const Color(0xFF1E293B)
        : AppColors.lightTextSecondary;

    final scheme = ColorScheme.light(
      primary: primary,
      onPrimary: Colors.white,
      primaryContainer: AppColors.lightPrimaryContainer,
      onPrimaryContainer: primary,
      secondary: AppColors.lightAccent,
      onSecondary: Colors.white,
      secondaryContainer: AppColors.lightAccentSoft,
      onSecondaryContainer: const Color(0xFF78350F),
      surface: AppColors.lightSurface,
      onSurface: AppColors.lightTextPrimary,
      surfaceContainerHighest: AppColors.lightSurfaceAlt,
      onSurfaceVariant: secondaryText,
      outline: border,
      outlineVariant: border,
      error: AppColors.error,
    );

    return _buildTheme(
      scheme: scheme,
      scaffoldBg: AppColors.lightBackground,
      cardColor: AppColors.lightSurface,
      borderColor: border,
      textPrimary: AppColors.lightTextPrimary,
      textSecondary: secondaryText,
    );
  }

  static ThemeData dark({bool highContrast = false}) {
    final border = highContrast
        ? const Color(0xFF94A3B8)
        : AppColors.darkBorder;
    final primary = highContrast
        ? const Color(0xFF93C5FD)
        : AppColors.darkPrimary;
    final secondaryText = highContrast
        ? const Color(0xFFE2E8F0)
        : AppColors.darkTextSecondary;

    final scheme = ColorScheme.dark(
      primary: primary,
      onPrimary: const Color(0xFF0A192F),
      primaryContainer: AppColors.darkPrimaryContainer,
      onPrimaryContainer: const Color(0xFFDBEAFE),
      secondary: AppColors.darkAccent,
      onSecondary: const Color(0xFF1F1300),
      secondaryContainer: AppColors.darkAccentSoft,
      onSecondaryContainer: const Color(0xFFFDE68A),
      surface: AppColors.darkSurface,
      onSurface: AppColors.darkTextPrimary,
      surfaceContainerHighest: AppColors.darkSurfaceAlt,
      onSurfaceVariant: secondaryText,
      outline: border,
      outlineVariant: border,
      error: const Color(0xFFF87171),
    );

    return _buildTheme(
      scheme: scheme,
      scaffoldBg: AppColors.darkBackground,
      cardColor: AppColors.darkSurface,
      borderColor: border,
      textPrimary: AppColors.darkTextPrimary,
      textSecondary: secondaryText,
    );
  }

  static ThemeData _buildTheme({
    required ColorScheme scheme,
    required Color scaffoldBg,
    required Color cardColor,
    required Color borderColor,
    required Color textPrimary,
    required Color textSecondary,
  }) {
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      dividerColor: borderColor,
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
