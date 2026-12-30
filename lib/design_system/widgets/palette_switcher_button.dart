import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../library/library_controller.dart';
import '../color_palettes.dart';

/// Compact color-palette swatch dot matching `siwakotiutsav.com.np`'s
/// `.palette-swatch` (4-quadrant wheel for Prism; split dual-tone for others).
class PaletteSwatchDot extends StatelessWidget {
  const PaletteSwatchDot({super.key, required this.palette, this.size = 14});

  final SiteColorPalette palette;
  final double size;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.35)
        : Colors.black.withValues(alpha: 0.2);

    if (palette.isPrism) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: borderColor, width: 1),
          gradient: const SweepGradient(
            colors: [
              Color(0xFF1A73E8),
              Color(0xFF1A73E8),
              Color(0xFF1E8E3E),
              Color(0xFF1E8E3E),
              Color(0xFFF9AB00),
              Color(0xFFF9AB00),
              Color(0xFFD93025),
              Color(0xFFD93025),
            ],
            stops: [0.0, 0.25, 0.25, 0.50, 0.50, 0.75, 0.75, 1.0],
          ),
        ),
      );
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: borderColor, width: 1),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            palette.swatch1,
            palette.swatch1,
            palette.swatch2,
            palette.swatch2,
          ],
          stops: const [0.0, 0.5, 0.5, 1.0],
        ),
      ),
    );
  }
}

/// Top-bar quick Color Palette & Pure White (#FFFFFF) / AMOLED Black (#000000) Switcher.
class PaletteSwitcherButton extends StatelessWidget {
  const PaletteSwitcherButton({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final library = context.watch<LibraryController>();
    final settings = library.settings;
    final active = SiteColorPalettes.byId(settings.colorPaletteId);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupMenuButton<String>(
          tooltip: 'Color Palette: ${active.label} (from siwakotiutsav.com.np)',
          onSelected: (paletteId) {
            if (paletteId == 'invert') {
              library.updateSettings(
                settings.withInversion(isDark, !settings.invertPdf(isDark)),
              );
              return;
            }
            library.updateSettings(
              settings.copyWith(colorPaletteId: paletteId),
            );
          },
          itemBuilder: (_) => [
            CheckedPopupMenuItem<String>(
              value: "invert",
              checked: settings.invertPdf(isDark),
              child: const Text("Invert PDF Page"),
            ),
            ...SiteColorPalettes.all.map((palette) {
              final selected = palette.id == active.id;
              return PopupMenuItem<String>(
                value: palette.id,
                child: Row(
                  children: [
                    PaletteSwatchDot(palette: palette, size: 16),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            palette.label,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          Text(
                            palette.subtitle,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (selected)
                      Icon(
                        Icons.check_rounded,
                        size: 16,
                        color: theme.colorScheme.primary,
                      ),
                  ],
                ),
              );
            }),
          ],
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 8 : 10,
              vertical: 5,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: theme.colorScheme.primary.withValues(alpha: 0.45),
              ),
              color: theme.colorScheme.primaryContainer.withValues(alpha: 0.35),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                PaletteSwatchDot(palette: active, size: 13),
                if (!compact) ...[
                  const SizedBox(width: 7),
                  Text(
                    active.label,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: isDark
              ? 'Switch to Pure White (#FFFFFF)'
              : 'Switch to True Black AMOLED (#000000)',
          visualDensity: VisualDensity.compact,
          icon: Icon(
            isDark ? Icons.light_mode_rounded : Icons.dark_mode_rounded,
            size: 18,
            color: theme.colorScheme.primary,
          ),
          onPressed: () {
            library.updateSettings(
              settings.copyWith(
                themeMode: isDark ? ThemeMode.light : ThemeMode.dark,
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Subtle 3px multi-tone accent bar mirroring `siwakotiutsav.com.np`'s Prism
/// header stripe (4-tone for Prism; 2-tone gradient for the other 9 palettes).
class PaletteAccentStripe extends StatelessWidget {
  const PaletteAccentStripe({super.key, this.height = 3});

  final double height;

  @override
  Widget build(BuildContext context) {
    final ext = Theme.of(context).extension<SitePaletteThemeExtension>();
    final colors =
        ext?.accentStripeColors ??
        const [
          Color(0xFF1A73E8),
          Color(0xFF1E8E3E),
          Color(0xFFF9AB00),
          Color(0xFFD93025),
        ];

    if (colors.length == 4) {
      return SizedBox(
        height: height,
        child: Row(
          children: colors
              .map((c) => Expanded(child: ColoredBox(color: c)))
              .toList(),
        ),
      );
    }

    return Container(
      height: height,
      decoration: BoxDecoration(gradient: LinearGradient(colors: colors)),
    );
  }
}
