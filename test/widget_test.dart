import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:research_reader/app.dart';
import 'package:research_reader/design_system/responsive_breakpoints.dart';
import 'package:research_reader/speech_engine/widgets/kokoro_setup_dialog.dart';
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
      late Directory tempDir;
      late DatabaseHelper db;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('rr_ui_desktop_');
        db = DatabaseHelper(customPath: p.join(tempDir.path, 'ui.db'));
        await db.database;
      });

      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(() async {
          await db.close();
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
      });

      await tester.pumpWidget(
        ResearchReaderApp(
          databaseHelper: db,
          enablePlatformAudio: false,
          enableStartupChecks: false,
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 400)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('My Library'), findsOneWidget);
      expect(find.text('COLLECTIONS'), findsOneWidget);
      expect(find.text('TAGS'), findsOneWidget);
      expect(find.text('Import PDF'), findsOneWidget);
      // Prism is loaded by default and displayed in the top-bar palette switcher
      expect(find.text('Prism'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets('renders tablet 2-panel adaptive layout', (tester) async {
    late Directory tempDir;
    late DatabaseHelper db;
    await tester.runAsync(() async {
      tempDir = await Directory.systemTemp.createTemp('rr_ui_tablet_');
      db = DatabaseHelper(customPath: p.join(tempDir.path, 'ui_tablet.db'));
      await db.database;
    });

    tester.view.physicalSize = const Size(900, 1024);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.runAsync(() async {
        await db.close();
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
    });

    await tester.pumpWidget(
      ResearchReaderApp(
        databaseHelper: db,
        enablePlatformAudio: false,
        enableStartupChecks: false,
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('My Library'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets(
    'renders phone single-panel layout with 4-tab bottom navigation and Settings',
    (tester) async {
      late Directory tempDir;
      late DatabaseHelper db;
      await tester.runAsync(() async {
        tempDir = await Directory.systemTemp.createTemp('rr_ui_phone_');
        db = DatabaseHelper(customPath: p.join(tempDir.path, 'ui_phone.db'));
        await db.database;
      });

      tester.view.physicalSize = const Size(400, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() async {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        await tester.runAsync(() async {
          await db.close();
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
      });

      await tester.pumpWidget(
        ResearchReaderApp(
          databaseHelper: db,
          enablePlatformAudio: false,
          enableStartupChecks: false,
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 400)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('Library'), findsOneWidget);
      expect(find.text('Collections'), findsOneWidget);
      expect(find.text('Reader'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);

      await tester.tap(find.text('Settings'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Appearance & Accessibility'), findsOneWidget);
      expect(find.text('Theme Mode'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );

  testWidgets(
    'renders platform-aware first-run setup wizard cleanly for Desktop and Android',
    (tester) async {
      // Desktop mode: Kokoro (af_heart) + Local Ollama (qwen3:8b / qwen3:4b)
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FirstRunSetupWizardDialog(isAndroidOverride: false),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Welcome to Research Reader'), findsOneWidget);
      expect(find.text('Install Kokoro (af_heart)'), findsOneWidget);
      expect(find.text('Skip for now'), findsOneWidget);
      expect(find.textContaining('Ollama'), findsWidgets);

      // Android mode: INT8 Kokoro + XNNPACK + Google ML Kit GenAI (AICore),
      // NEVER prompting to install Ollama/Qwen locally
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FirstRunSetupWizardDialog(isAndroidOverride: true),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Welcome to Research Reader'), findsOneWidget);
      expect(find.text('Install Kokoro (af_heart)'), findsOneWidget);
      expect(find.textContaining('XNNPACK'), findsOneWidget);
      expect(find.textContaining('ML Kit GenAI (AICore)'), findsOneWidget);
      expect(find.text('Install Ollama'), findsNothing);
    },
  );
}
