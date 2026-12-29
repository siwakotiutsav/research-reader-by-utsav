import 'package:material_ui/material_ui.dart';

/// Complete set of 10 curated color palettes extracted directly from
/// `https://siwakotiutsav.com.np` (`assets/css/ku-theme-v27.css`),
/// with **Prism** configured as the default theme across Research Reader.
class PaletteModeTokens {
  const PaletteModeTokens({
    required this.background,
    required this.surface,
    required this.surfaceAlt,
    required this.primary,
    required this.primaryHover,
    required this.primaryActive,
    required this.onPrimary,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.secondary,
    required this.onSecondary,
    required this.secondaryContainer,
    required this.onSecondaryContainer,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.border,
    required this.error,
  });

  final Color background;
  final Color surface;
  final Color surfaceAlt;
  final Color primary;
  final Color primaryHover;
  final Color primaryActive;
  final Color onPrimary;
  final Color primaryContainer;
  final Color onPrimaryContainer;
  final Color secondary;
  final Color onSecondary;
  final Color secondaryContainer;
  final Color onSecondaryContainer;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color border;
  final Color error;
}

class SiteColorPalette {
  const SiteColorPalette({
    required this.id,
    required this.label,
    required this.subtitle,
    required this.swatch1,
    required this.swatch2,
    this.extraSwatches = const [],
    required this.light,
    required this.dark,
  });

  final String id;
  final String label;
  final String subtitle;
  final Color swatch1;
  final Color swatch2;
  final List<Color> extraSwatches;
  final PaletteModeTokens light;
  final PaletteModeTokens dark;

  bool get isPrism => id == SiteColorPalettes.defaultPaletteId;

  List<Color> get accentStripeColors => isPrism
      ? const [
          Color(0xFF1A73E8),
          Color(0xFF1E8E3E),
          Color(0xFFF9AB00),
          Color(0xFFD93025),
        ]
      : [swatch1, swatch2];
}

/// ThemeExtension exposing palette-specific tokens (PDF translucent highlight
/// tint, figure/table highlight tint, swatches, and header accent stripe) to
/// every screen including the PDF viewer, shell toolbar, setup wizard, and settings.
class SitePaletteThemeExtension
    extends ThemeExtension<SitePaletteThemeExtension> {
  const SitePaletteThemeExtension({
    required this.palette,
    required this.pdfSentenceHighlightFill,
    required this.pdfSentenceHighlightBorder,
    required this.pdfFigureHighlightFill,
    required this.pdfFigureHighlightBorder,
    required this.accentStripeColors,
  });

  final SiteColorPalette palette;
  final Color pdfSentenceHighlightFill;
  final Color pdfSentenceHighlightBorder;
  final Color pdfFigureHighlightFill;
  final Color pdfFigureHighlightBorder;
  final List<Color> accentStripeColors;

  factory SitePaletteThemeExtension.fromPalette(
    SiteColorPalette palette, {
    required Brightness brightness,
  }) {
    final tokens = brightness == Brightness.dark ? palette.dark : palette.light;
    // Translucent reading highlight derived directly from the active palette's
    // primary/secondary accents so dark text on white PDF pages stays crisp.
    final sentenceAccent = brightness == Brightness.dark
        ? palette.light.primary
        : tokens.primary;
    final figureAccent = brightness == Brightness.dark
        ? palette.light.secondary
        : tokens.secondary;

    return SitePaletteThemeExtension(
      palette: palette,
      pdfSentenceHighlightFill: sentenceAccent.withValues(alpha: 0.22),
      pdfSentenceHighlightBorder: sentenceAccent.withValues(alpha: 0.85),
      pdfFigureHighlightFill: figureAccent.withValues(alpha: 0.20),
      pdfFigureHighlightBorder: figureAccent.withValues(alpha: 0.88),
      accentStripeColors: palette.accentStripeColors,
    );
  }

  @override
  SitePaletteThemeExtension copyWith({
    SiteColorPalette? palette,
    Color? pdfSentenceHighlightFill,
    Color? pdfSentenceHighlightBorder,
    Color? pdfFigureHighlightFill,
    Color? pdfFigureHighlightBorder,
    List<Color>? accentStripeColors,
  }) {
    return SitePaletteThemeExtension(
      palette: palette ?? this.palette,
      pdfSentenceHighlightFill:
          pdfSentenceHighlightFill ?? this.pdfSentenceHighlightFill,
      pdfSentenceHighlightBorder:
          pdfSentenceHighlightBorder ?? this.pdfSentenceHighlightBorder,
      pdfFigureHighlightFill:
          pdfFigureHighlightFill ?? this.pdfFigureHighlightFill,
      pdfFigureHighlightBorder:
          pdfFigureHighlightBorder ?? this.pdfFigureHighlightBorder,
      accentStripeColors: accentStripeColors ?? this.accentStripeColors,
    );
  }

  @override
  SitePaletteThemeExtension lerp(
    ThemeExtension<SitePaletteThemeExtension>? other,
    double t,
  ) {
    if (other is! SitePaletteThemeExtension) return this;
    return SitePaletteThemeExtension(
      palette: t < 0.5 ? palette : other.palette,
      pdfSentenceHighlightFill:
          Color.lerp(
            pdfSentenceHighlightFill,
            other.pdfSentenceHighlightFill,
            t,
          ) ??
          pdfSentenceHighlightFill,
      pdfSentenceHighlightBorder:
          Color.lerp(
            pdfSentenceHighlightBorder,
            other.pdfSentenceHighlightBorder,
            t,
          ) ??
          pdfSentenceHighlightBorder,
      pdfFigureHighlightFill:
          Color.lerp(pdfFigureHighlightFill, other.pdfFigureHighlightFill, t) ??
          pdfFigureHighlightFill,
      pdfFigureHighlightBorder:
          Color.lerp(
            pdfFigureHighlightBorder,
            other.pdfFigureHighlightBorder,
            t,
          ) ??
          pdfFigureHighlightBorder,
      accentStripeColors: t < 0.5
          ? accentStripeColors
          : other.accentStripeColors,
    );
  }
}

class SiteColorPalettes {
  SiteColorPalettes._();

  /// Prism is the default theme across Research Reader by Utsav.
  static const String defaultPaletteId = 'prism';

  /// Pure White (#FFFFFF) default light canvas for maximum academic reading clarity,
  /// and True Black AMOLED (#000000) dark canvas so OLED pixels turn completely off.
  static const Color pureWhiteBackground = Color(0xFFFFFFFF);
  static const Color amoledBlackBackground = Color(0xFF000000);

  static const Color _lightTextStrong = Color(0xFF1F2933);
  static const Color _lightText = Color(0xFF4A5562);
  static const Color _lightTextMuted = Color(0xFF6C7A89);

  static const Color _darkTextStrong = Color(0xFFF2F5F9);
  static const Color _darkText = Color(0xFFCBD4DF);
  static const Color _darkTextMuted = Color(0xFF95A3B4);

  /// All 10 palettes extracted verbatim from `https://siwakotiutsav.com.np`.
  /// Prism is placed first as the default theme, followed by the remaining 9.
  static const List<SiteColorPalette> all = [
    // 1. Prism (DEFAULT) — Clean Multi-Tone (Blue, Emerald, Amber, Coral)
    SiteColorPalette(
      id: 'prism',
      label: 'Prism',
      subtitle: 'Multi-Tone · Blue, Emerald, Amber & Coral (Default)',
      swatch1: Color(0xFF1A73E8),
      swatch2: Color(0xFF1E8E3E),
      extraSwatches: [Color(0xFFF9AB00), Color(0xFFD93025)],
      light: PaletteModeTokens(
        background: pureWhiteBackground,
        surface: Color(0xFFFFFFFF),
        surfaceAlt: Color(0xFFF3F6FB),
        primary: Color(0xFF1A73E8),
        primaryHover: Color(0xFF1558B0),
        primaryActive: Color(0xFF174EA6),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFE1EDFD),
        onPrimaryContainer: Color(0xFF12468F),
        secondary: Color(0xFF1E8E3E),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFE1F5E7),
        onSecondaryContainer: Color(0xFF135E29),
        textPrimary: _lightTextStrong,
        textSecondary: _lightText,
        textMuted: _lightTextMuted,
        border: Color(0x291A73E8),
        error: Color(0xFFD93025),
      ),
      dark: PaletteModeTokens(
        background: amoledBlackBackground,
        surface: Color(0xFF0B0D11),
        surfaceAlt: Color(0xFF151922),
        primary: Color(0xFF669DF6),
        primaryHover: Color(0xFF8AB4F8),
        primaryActive: Color(0xFF4285F4),
        onPrimary: Color(0xFF0E141B),
        primaryContainer: Color(0xFF1C2D47),
        onPrimaryContainer: Color(0xFFD7E6FE),
        secondary: Color(0xFF5BB974),
        onSecondary: Color(0xFF0B1F11),
        secondaryContainer: Color(0xFF1B3324),
        onSecondaryContainer: Color(0xFFC8EED2),
        textPrimary: _darkTextStrong,
        textSecondary: _darkText,
        textMuted: _darkTextMuted,
        border: Color(0x21FFFFFF),
        error: Color(0xFFF28B82),
      ),
    ),

    // 2. Classic (site id: default) — KU Blue & Crimson
    SiteColorPalette(
      id: 'default',
      label: 'Classic',
      subtitle: 'KU Blue & Crimson',
      swatch1: Color(0xFF0051BA),
      swatch2: Color(0xFFE8000D),
      light: PaletteModeTokens(
        background: Color(0xFFFFFFFF),
        surface: Color(0xFFF8F9FA),
        surfaceAlt: Color(0xFFF0F2F5),
        primary: Color(0xFF0051BA),
        primaryHover: Color(0xFF1466D1),
        primaryActive: Color(0xFF003D8F),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFE0ECFB),
        onPrimaryContainer: Color(0xFF003780),
        secondary: Color(0xFFE8000D),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFFFF0F0),
        onSecondaryContainer: Color(0xFF9E0009),
        textPrimary: _lightTextStrong,
        textSecondary: _lightText,
        textMuted: _lightTextMuted,
        border: Color(0xD9D2D7D9),
        error: Color(0xFFE8000D),
      ),
      dark: PaletteModeTokens(
        background: amoledBlackBackground,
        surface: Color(0xFF0B0C0F),
        surfaceAlt: Color(0xFF161920),
        primary: Color(0xFF4D9BFF),
        primaryHover: Color(0xFF79B4FF),
        primaryActive: Color(0xFF2F81F7),
        onPrimary: Color(0xFF0E141B),
        primaryContainer: Color(0xFF192B44),
        onPrimaryContainer: Color(0xFFD5E6FF),
        secondary: Color(0xFFFF6B73),
        onSecondary: Color(0xFF2B070A),
        secondaryContainer: Color(0xFF3A1A1E),
        onSecondaryContainer: Color(0xFFFFD6D9),
        textPrimary: _darkTextStrong,
        textSecondary: _darkText,
        textMuted: _darkTextMuted,
        border: Color(0x21FFFFFF),
        error: Color(0xFFFF6B73),
      ),
    ),

    // 3. Imperial — Royal Purple & Metallic Gold
    SiteColorPalette(
      id: 'imperial',
      label: 'Imperial',
      subtitle: 'Royal Purple & Metallic Gold',
      swatch1: Color(0xFF6C3483),
      swatch2: Color(0xFFD4AF37),
      light: PaletteModeTokens(
        background: pureWhiteBackground,
        surface: Color(0xFFFFFFFF),
        surfaceAlt: Color(0xFFF7F4FA),
        primary: Color(0xFF6C3483),
        primaryHover: Color(0xFF7D3C98),
        primaryActive: Color(0xFF512566),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFEEE3F5),
        onPrimaryContainer: Color(0xFF4B215C),
        secondary: Color(0xFFB8911C),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFFDF8E6),
        onSecondaryContainer: Color(0xFF6E5409),
        textPrimary: _lightTextStrong,
        textSecondary: _lightText,
        textMuted: _lightTextMuted,
        border: Color(0x2E6C3483),
        error: Color(0xFFC53030),
      ),
      dark: PaletteModeTokens(
        background: amoledBlackBackground,
        surface: Color(0xFF0D0A12),
        surfaceAlt: Color(0xFF181222),
        primary: Color(0xFFC39BD3),
        primaryHover: Color(0xFFD7BDE2),
        primaryActive: Color(0xFFAF7AC5),
        onPrimary: Color(0xFF14101A),
        primaryContainer: Color(0xFF2E1E3E),
        onPrimaryContainer: Color(0xFFF0E4F6),
        secondary: Color(0xFFE5C158),
        onSecondary: Color(0xFF1E1705),
        secondaryContainer: Color(0xFF332B14),
        onSecondaryContainer: Color(0xFFF8EBC2),
        textPrimary: _darkTextStrong,
        textSecondary: _darkText,
        textMuted: _darkTextMuted,
        border: Color(0x2EC39BD3),
        error: Color(0xFFF28B82),
      ),
    ),

    // 4. Nebula — Deep Cyan & Magenta-Rose
    SiteColorPalette(
      id: 'nebula',
      label: 'Nebula',
      subtitle: 'Deep Cyan & Magenta-Rose',
      swatch1: Color(0xFF00B4D8),
      swatch2: Color(0xFFE040FB),
      light: PaletteModeTokens(
        background: pureWhiteBackground,
        surface: Color(0xFFFFFFFF),
        surfaceAlt: Color(0xFFF3F9FB),
        primary: Color(0xFF007A99),
        primaryHover: Color(0xFF0096B8),
        primaryActive: Color(0xFF005F78),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFDDF3F9),
        onPrimaryContainer: Color(0xFF004F64),
        secondary: Color(0xFFB81AD6),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFFDF0FF),
        onSecondaryContainer: Color(0xFF7B0E90),
        textPrimary: _lightTextStrong,
        textSecondary: _lightText,
        textMuted: _lightTextMuted,
        border: Color(0x2E007A99),
        error: Color(0xFFD93025),
      ),
      dark: PaletteModeTokens(
        background: amoledBlackBackground,
        surface: Color(0xFF070E14),
        surfaceAlt: Color(0xFF111D28),
        primary: Color(0xFF26C6E8),
        primaryHover: Color(0xFF62DCFA),
        primaryActive: Color(0xFF00A5C8),
        onPrimary: Color(0xFF08131A),
        primaryContainer: Color(0xFF103344),
        onPrimaryContainer: Color(0xFFCFF4FC),
        secondary: Color(0xFFE879F9),
        onSecondary: Color(0xFF240829),
        secondaryContainer: Color(0xFF351A3E),
        onSecondaryContainer: Color(0xFFF9DDFE),
        textPrimary: _darkTextStrong,
        textSecondary: _darkText,
        textMuted: _darkTextMuted,
        border: Color(0x2E26C6E8),
        error: Color(0xFFF28B82),
      ),
    ),

    // 5. Forest (site id: emerald) — Deep Emerald & Warm Copper
    SiteColorPalette(
      id: 'emerald',
      label: 'Forest',
      subtitle: 'Deep Emerald & Warm Copper',
      swatch1: Color(0xFF0D6E52),
      swatch2: Color(0xFFC87D4B),
      light: PaletteModeTokens(
        background: pureWhiteBackground,
        surface: Color(0xFFFFFFFF),
        surfaceAlt: Color(0xFFF4F8F6),
        primary: Color(0xFF0D6E52),
        primaryHover: Color(0xFF128564),
        primaryActive: Color(0xFF09523D),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFDCF2EB),
        onPrimaryContainer: Color(0xFF074734),
        secondary: Color(0xFFA66033),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFFBF1EA),
        onSecondaryContainer: Color(0xFF6B3A1B),
        textPrimary: _lightTextStrong,
        textSecondary: _lightText,
        textMuted: _lightTextMuted,
        border: Color(0x2E0D6E52),
        error: Color(0xFFC53030),
      ),
      dark: PaletteModeTokens(
        background: amoledBlackBackground,
        surface: Color(0xFF09110D),
        surfaceAlt: Color(0xFF12201A),
        primary: Color(0xFF34D399),
        primaryHover: Color(0xFF6EE7B7),
        primaryActive: Color(0xFF10B981),
        onPrimary: Color(0xFF081A14),
        primaryContainer: Color(0xFF133629),
        onPrimaryContainer: Color(0xFFCFF8E8),
        secondary: Color(0xFFDFA074),
        onSecondary: Color(0xFF221308),
        secondaryContainer: Color(0xFF362419),
        onSecondaryContainer: Color(0xFFF6E2D3),
        textPrimary: _darkTextStrong,
        textSecondary: _darkText,
        textMuted: _darkTextMuted,
        border: Color(0x2B34D399),
        error: Color(0xFFF28B82),
      ),
    ),

    // 6. Ember (site id: crimson-gold) — Deep Crimson & Burnished Gold
    SiteColorPalette(
      id: 'crimson-gold',
      label: 'Ember',
      subtitle: 'Deep Crimson & Burnished Gold',
      swatch1: Color(0xFFA61C3C),
      swatch2: Color(0xFFD4A017),
      light: PaletteModeTokens(
        background: pureWhiteBackground,
        surface: Color(0xFFFFFFFF),
        surfaceAlt: Color(0xFFFAF5F4),
        primary: Color(0xFFA61C3C),
        primaryHover: Color(0xFFC22348),
        primaryActive: Color(0xFF82152E),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFF9E0E6),
        onPrimaryContainer: Color(0xFF701027),
        secondary: Color(0xFFA67B0E),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFFDF6E1),
        onSecondaryContainer: Color(0xFF694D06),
        textPrimary: _lightTextStrong,
        textSecondary: _lightText,
        textMuted: _lightTextMuted,
        border: Color(0x2BA61C3C),
        error: Color(0xFFA61C3C),
      ),
      dark: PaletteModeTokens(
        background: amoledBlackBackground,
        surface: Color(0xFF110A0C),
        surfaceAlt: Color(0xFF221417),
        primary: Color(0xFFF06A86),
        primaryHover: Color(0xFFF794A9),
        primaryActive: Color(0xFFD94E6B),
        onPrimary: Color(0xFF1A0C10),
        primaryContainer: Color(0xFF421C25),
        onPrimaryContainer: Color(0xFFFCD9E0),
        secondary: Color(0xFFECC04C),
        onSecondary: Color(0xFF1E1704),
        secondaryContainer: Color(0xFF382C11),
        onSecondaryContainer: Color(0xFFFBEEC5),
        textPrimary: _darkTextStrong,
        textSecondary: _darkText,
        textMuted: _darkTextMuted,
        border: Color(0x2EF06A86),
        error: Color(0xFFF794A9),
      ),
    ),

    // 7. Arctic (site id: nordic) — Steel Blue & Ice Teal
    SiteColorPalette(
      id: 'nordic',
      label: 'Arctic',
      subtitle: 'Steel Blue & Ice Teal',
      swatch1: Color(0xFF3B6E8C),
      swatch2: Color(0xFF5FA8D3),
      light: PaletteModeTokens(
        background: pureWhiteBackground,
        surface: Color(0xFFFFFFFF),
        surfaceAlt: Color(0xFFF4F7FA),
        primary: Color(0xFF3B6E8C),
        primaryHover: Color(0xFF2E5A74),
        primaryActive: Color(0xFF24475C),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFE1EEF5),
        onPrimaryContainer: Color(0xFF204154),
        secondary: Color(0xFF2D6E94),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFE8F4FA),
        onSecondaryContainer: Color(0xFF1B4964),
        textPrimary: _lightTextStrong,
        textSecondary: _lightText,
        textMuted: _lightTextMuted,
        border: Color(0x2E3B6E8C),
        error: Color(0xFFC53030),
      ),
      dark: PaletteModeTokens(
        background: amoledBlackBackground,
        surface: Color(0xFF0A0F14),
        surfaceAlt: Color(0xFF151F28),
        primary: Color(0xFF7CC2E8),
        primaryHover: Color(0xFFA3D6F2),
        primaryActive: Color(0xFF5FA8D3),
        onPrimary: Color(0xFF0A141C),
        primaryContainer: Color(0xFF1B3447),
        onPrimaryContainer: Color(0xFFD9EEF9),
        secondary: Color(0xFF9BD1F0),
        onSecondary: Color(0xFF091722),
        secondaryContainer: Color(0xFF1E3749),
        onSecondaryContainer: Color(0xFFE1F3FC),
        textPrimary: _darkTextStrong,
        textSecondary: _darkText,
        textMuted: _darkTextMuted,
        border: Color(0x2E7CC2E8),
        error: Color(0xFFF28B82),
      ),
    ),

    // 8. Amber (site id: solar) — Burnt Amber & Terracotta
    SiteColorPalette(
      id: 'solar',
      label: 'Amber',
      subtitle: 'Burnt Amber & Terracotta',
      swatch1: Color(0xFFD97706),
      swatch2: Color(0xFFB45309),
      light: PaletteModeTokens(
        background: pureWhiteBackground,
        surface: Color(0xFFFFFFFF),
        surfaceAlt: Color(0xFFFBF7F2),
        primary: Color(0xFFB45309),
        primaryHover: Color(0xFF92400E),
        primaryActive: Color(0xFF78350F),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFFBECD8),
        onPrimaryContainer: Color(0xFF723205),
        secondary: Color(0xFF9A3412),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFFEF0E5),
        onSecondaryContainer: Color(0xFF6B2108),
        textPrimary: _lightTextStrong,
        textSecondary: _lightText,
        textMuted: _lightTextMuted,
        border: Color(0x2EB45309),
        error: Color(0xFFC53030),
      ),
      dark: PaletteModeTokens(
        background: amoledBlackBackground,
        surface: Color(0xFF100C08),
        surfaceAlt: Color(0xFF201A12),
        primary: Color(0xFFF59E0B),
        primaryHover: Color(0xFFFBBF24),
        primaryActive: Color(0xFFD97706),
        onPrimary: Color(0xFF1A1207),
        primaryContainer: Color(0xFF3E2B0D),
        onPrimaryContainer: Color(0xFFFDE8BE),
        secondary: Color(0xFFFBBF24),
        onSecondary: Color(0xFF1C1404),
        secondaryContainer: Color(0xFF3B2E11),
        onSecondaryContainer: Color(0xFFFEF0C7),
        textPrimary: _darkTextStrong,
        textSecondary: _darkText,
        textMuted: _darkTextMuted,
        border: Color(0x2EF59E0B),
        error: Color(0xFFFB923C),
      ),
    ),

    // 9. Aurora — Borealis Teal & Soft Violet
    SiteColorPalette(
      id: 'aurora',
      label: 'Aurora',
      subtitle: 'Borealis Teal & Soft Violet',
      swatch1: Color(0xFF00A896),
      swatch2: Color(0xFF7B61FF),
      light: PaletteModeTokens(
        background: pureWhiteBackground,
        surface: Color(0xFFFFFFFF),
        surfaceAlt: Color(0xFFF2F9F8),
        primary: Color(0xFF007F72),
        primaryHover: Color(0xFF00665B),
        primaryActive: Color(0xFF005249),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFD9F3F0),
        onPrimaryContainer: Color(0xFF004F47),
        secondary: Color(0xFF5E43E8),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFF0ECFF),
        onSecondaryContainer: Color(0xFF3A24A8),
        textPrimary: _lightTextStrong,
        textSecondary: _lightText,
        textMuted: _lightTextMuted,
        border: Color(0x2E007F72),
        error: Color(0xFFD93025),
      ),
      dark: PaletteModeTokens(
        background: amoledBlackBackground,
        surface: Color(0xFF081011),
        surfaceAlt: Color(0xFF122022),
        primary: Color(0xFF2DD4BF),
        primaryHover: Color(0xFF5EEAD4),
        primaryActive: Color(0xFF14B8A6),
        onPrimary: Color(0xFF061817),
        primaryContainer: Color(0xFF103734),
        onPrimaryContainer: Color(0xFFCCF7F1),
        secondary: Color(0xFFA78BFA),
        onSecondary: Color(0xFF160E2B),
        secondaryContainer: Color(0xFF2A2145),
        onSecondaryContainer: Color(0xFFE9E2FE),
        textPrimary: _darkTextStrong,
        textSecondary: _darkText,
        textMuted: _darkTextMuted,
        border: Color(0x2E2DD4BF),
        error: Color(0xFFF28B82),
      ),
    ),

    // 10. Sakura (site id: rosewood) — Dusty Rose & Deep Plum
    SiteColorPalette(
      id: 'rosewood',
      label: 'Sakura',
      subtitle: 'Dusty Rose & Deep Plum',
      swatch1: Color(0xFFC04A6E),
      swatch2: Color(0xFF5E3552),
      light: PaletteModeTokens(
        background: pureWhiteBackground,
        surface: Color(0xFFFFFFFF),
        surfaceAlt: Color(0xFFFAF4F6),
        primary: Color(0xFFA6385B),
        primaryHover: Color(0xFFC04A6E),
        primaryActive: Color(0xFF842B48),
        onPrimary: Color(0xFFFFFFFF),
        primaryContainer: Color(0xFFF8E1E9),
        onPrimaryContainer: Color(0xFF6B1E37),
        secondary: Color(0xFF5E3552),
        onSecondary: Color(0xFFFFFFFF),
        secondaryContainer: Color(0xFFF5EAF2),
        onSecondaryContainer: Color(0xFF3E2036),
        textPrimary: _lightTextStrong,
        textSecondary: _lightText,
        textMuted: _lightTextMuted,
        border: Color(0x2BA6385B),
        error: Color(0xFFC53030),
      ),
      dark: PaletteModeTokens(
        background: amoledBlackBackground,
        surface: Color(0xFF100A0E),
        surfaceAlt: Color(0xFF21161C),
        primary: Color(0xFFEB82A2),
        primaryHover: Color(0xFFF4A5BE),
        primaryActive: Color(0xFFD66186),
        onPrimary: Color(0xFF1A0D13),
        primaryContainer: Color(0xFF42212E),
        onPrimaryContainer: Color(0xFFFCDCE7),
        secondary: Color(0xFFC990BA),
        onSecondary: Color(0xFF1C0E18),
        secondaryContainer: Color(0xFF372233),
        onSecondaryContainer: Color(0xFFF3E0EE),
        textPrimary: _darkTextStrong,
        textSecondary: _darkText,
        textMuted: _darkTextMuted,
        border: Color(0x2EEB82A2),
        error: Color(0xFFF4A5BE),
      ),
    ),
  ];

  static SiteColorPalette byId(String? id) {
    final normalized = (id == null || id.isEmpty) ? defaultPaletteId : id;
    for (final p in all) {
      if (p.id == normalized) return p;
    }
    return all.first; // Prism
  }
}
