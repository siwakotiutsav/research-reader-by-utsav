import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:research_reader/core/models/app_settings.dart';
import 'package:research_reader/design_system/app_theme.dart';
import 'package:research_reader/design_system/color_palettes.dart';
import 'package:research_reader/storage/database_helper.dart';
import 'package:research_reader/storage/repositories/research_repository.dart';

void main() {
  group('Theme & 10-Palette System (siwakotiutsav.com.np)', () {
    test('loads Pure White default + Prism palette + AMOLED #000000 dark mode across all 10 site palettes', () {
      const defaults = AppSettings();
      expect(defaults.themeMode, ThemeMode.light);
      expect(defaults.colorPaletteId, 'prism');
      expect(SiteColorPalettes.defaultPaletteId, 'prism');

      final ids = SiteColorPalettes.all.map((p) => p.id).toList();
      expect(ids.length, 10);
      expect(
        ids,
        containsAll([
          'prism',
          'default', // Classic
          'imperial',
          'nebula',
          'emerald', // Forest
          'crimson-gold', // Ember
          'nordic', // Arctic
          'solar', // Amber
          'aurora',
          'rosewood', // Sakura
        ]),
      );

      final prism = SiteColorPalettes.byId('prism');
      expect(prism.label, 'Prism');
      expect(prism.light.primary, const Color(0xFF1A73E8));
      expect(prism.light.secondary, const Color(0xFF1E8E3E));
      expect(prism.light.background, const Color(0xFFFFFFFF));
      expect(prism.dark.background, const Color(0xFF000000));
      expect(prism.accentStripeColors.length, 4);

      for (final palette in SiteColorPalettes.all) {
        expect(palette.light.background, const Color(0xFFFFFFFF));
        expect(palette.dark.background, const Color(0xFF000000));
      }
    });

    test('every palette builds valid Light and Dark themes with translucent PDF highlight extension', () {
      for (final palette in SiteColorPalettes.all) {
        final lightTheme = AppTheme.light(paletteId: palette.id);
        final darkTheme = AppTheme.dark(paletteId: palette.id);

        final lightExt = lightTheme.extension<SitePaletteThemeExtension>();
        final darkExt = darkTheme.extension<SitePaletteThemeExtension>();

        expect(lightExt, isNotNull);
        expect(darkExt, isNotNull);
        expect(lightExt!.palette.id, palette.id);
        expect(darkExt!.palette.id, palette.id);

        // Translucent PDF highlight tint (0 < alpha < 0.5) so text stays crisp
        expect(lightExt.pdfSentenceHighlightFill.a, greaterThan(0.1));
        expect(lightExt.pdfSentenceHighlightFill.a, lessThan(0.45));
        expect(darkExt.pdfSentenceHighlightFill.a, greaterThan(0.1));
        expect(darkExt.pdfSentenceHighlightFill.a, lessThan(0.45));
      }
    });

    test('persists selected color palette across SQLite restarts', () async {
      final tempDir = await Directory.systemTemp.createTemp('rr_palette_db_');
      final dbPath = p.join(tempDir.path, 'palette.db');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final db1 = DatabaseHelper(customPath: dbPath);
      final repo1 = ResearchRepository(db1);
      final initial = await repo1.loadSettings();
      expect(initial.colorPaletteId, 'prism');

      await repo1.saveSettings(
        initial.copyWith(colorPaletteId: 'aurora', themeMode: ThemeMode.dark),
      );
      await db1.close();

      // Reopen fresh DB instance to simulate app restart
      final db2 = DatabaseHelper(customPath: dbPath);
      final repo2 = ResearchRepository(db2);
      final restored = await repo2.loadSettings();
      expect(restored.colorPaletteId, 'aurora');
      expect(restored.themeMode, ThemeMode.dark);
      await db2.close();
    });
  });
}
