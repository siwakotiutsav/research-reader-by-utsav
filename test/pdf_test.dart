import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:research_reader/data/library.dart';
import 'package:research_reader/domain/paper.dart';
import 'package:research_reader/services/importer.dart';

class Plain implements Parser {
  @override
  Future<Json> parse(PdfDocument doc, String fallback) async {
    final page = doc.pages.first;
    final img = await page.render();
    expect(img!.pixels.toSet().length, greaterThan(2));
    img.dispose();
    return {
      'title': fallback,
      'blocks': [
        {'text': (await page.loadText())!.fullText},
      ],
    };
  }
}

void main() {
  test(
    'native PDFium render, validate, deduplicate and copy',
    () async {
      await pdfrxInitialize();
      final dir = Directory.systemTemp.createTempSync();
      final db = Library(dir);
      addTearDown(() {
        db.db.dispose();
        dir.deleteSync(recursive: true);
      });
      final service = Importer(db, Plain());
      final src = File('test/fixtures/study.pdf');
      final p = await service.add(src);
      expect(await service.add(src), same(p));
      expect(await db.file(p).readAsBytes(), await src.readAsBytes());
      expect(db.find('sensors'), hasLength(1));
      await expectLater(
        service.add(File('pubspec.yaml')),
        throwsFormatException,
      );
    },
    skip: Platform.environment['PDFIUM_PATH'] == null,
  );
}
