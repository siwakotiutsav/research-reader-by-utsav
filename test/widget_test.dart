import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:research_reader/app.dart';
import 'package:research_reader/design_system/responsive_breakpoints.dart';
import 'package:research_reader/storage/database_helper.dart';

void main() {
  test(
    'responsive breakpoints classify phone, tablet, and desktop accurately',
    () {
      expect(ResponsiveBreakpoints.fromWidth(390), ScreenLayoutClass.phone);
      expect(ResponsiveBreakpoints.fromWidth(820), ScreenLayoutClass.tablet);
      expect(ResponsiveBreakpoints.fromWidth(1440), ScreenLayoutClass.desktop);
    },
  );

  testWidgets(
    'renders desktop 3-panel layout with branding and Zotero navigation',
    (tester) async {
      final tempDir = await Directory.systemTemp.createTemp('rr_ui_desktop_');
      final db = DatabaseHelper(customPath: p.join(tempDir.path, 'ui.db'));

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      await tester.pumpWidget(
        ResearchReaderApp(databaseHelper: db, enablePlatformAudio: false),
      );
      await tester.pumpAndSettle(const Duration(seconds: 2));

      expect(find.text('Research Reader'), findsWidgets);
      expect(find.text('My Library'), findsOneWidget);
      expect(find.text('COLLECTIONS'), findsOneWidget);
      expect(find.text('TAGS'), findsOneWidget);
      expect(find.text('Import PDF'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets('renders phone single-panel layout with 4-tab bottom navigation', (
    tester,
  ) async {
    final tempDir = await Directory.systemTemp.createTemp('rr_ui_phone_');
    final db = DatabaseHelper(customPath: p.join(tempDir.path, 'ui.db'));

    tester.view.physicalSize = const Size(400, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    await tester.pumpWidget(
      ResearchReaderApp(databaseHelper: db, enablePlatformAudio: false),
    );
    await tester.pumpAndSettle(const Duration(seconds: 2));

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Library'), findsOneWidget);
    expect(find.text('Collections'), findsOneWidget);
    expect(find.text('Reader'), findsOneWidget);
    expect(find.text('Settings'), findsOneWidget);

    // Navigate to Settings tab and verify theme & offline voice options render
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Appearance & Accessibility'), findsOneWidget);
    expect(find.text('Scientific Narration & Filtering'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
