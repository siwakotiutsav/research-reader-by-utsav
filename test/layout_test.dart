import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/presentation/workspace.dart';
import 'package:research_reader/data/library.dart';
import 'package:research_reader/domain/paper.dart';
import 'package:research_reader/platform/speech.dart';

void main() {
  for (final w in [360, 820, 1280]) {
    testWidgets('library and reader at $w', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(w.toDouble(), 800);
      addTearDown(t.view.resetPhysicalSize);
      final dir = Directory.systemTemp.createTempSync();
      final db = Library(dir);
      addTearDown(() {
        db.db.dispose();
        dir.deleteSync(recursive: true);
      });
      db.save(
        Paper({
          'id': 'a',
          'title': 'Signal study',
          'labels': [],
          'pages': 1,
          'blocks': [
            {'text': 'Signal study', 'kind': 'title', 'page': 1, 'section': 0},
            {'text': 'Discussion', 'kind': 'heading', 'page': 1, 'section': 1},
            {
              'text': 'We found 94.5% [3].',
              'kind': 'body',
              'page': 1,
              'section': 1,
            },
          ],
        }),
      );
      await t.pumpWidget(Research(db, LinuxSpeech(Synthesis(dir))));
      await t.pumpAndSettle();
      expect(
        find.byType(NavigationBar),
        w == 360 ? findsOneWidget : findsNothing,
      );
      await t.tap(find.byTooltip('Read paper'));
      await t.pumpAndSettle();
      expect(find.text('Discussion'), findsOneWidget);
      expect(find.textContaining('percent'), findsOneWidget);
      await t.tap(find.byTooltip('Paragraph actions').last);
      await t.pumpAndSettle();
      await t.tap(find.text('Bookmark'));
      await t.pumpAndSettle();
      expect(db.papers['a']!.mark(2)['Bookmark'], true);
      await t.tap(find.byTooltip('Library').first);
      await t.pumpAndSettle();
      expect(find.byTooltip('Read paper'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });
  }
}
