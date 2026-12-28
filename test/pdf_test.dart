import 'package:research_reader/services/science.dart';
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
      final document = await PdfDocument.openFile("test/fixtures/study.pdf");
      final info = await ScientificParser().parse(document, "fallback");
      await document.dispose();
      expect(info["title"], "Signals in Quiet Rooms");
      expect(info["abstract"], contains("128"));
      final rows = info["blocks"] as List;
      expect(rows.first["boxes"], isNotEmpty);
      if (Platform.environment["TEST_OCR"] == "1") {
        final scan = await PdfDocument.openFile("test/fixtures/scan.pdf");
        final data = await ScientificParser().parse(scan, "fallback");
        await scan.dispose();
        expect(data["ocr"], [1]);
        expect(data["title"], "Quiet Signals");
        expect(data["abstract"], contains("brain activity"));
      }
      expect(
        rows.map((b) => b["text"]),
        containsAllInOrder([
          "1 Methods",
          "1.1 Sensors",
          "We calibrated each sensor.",
          "2 Discussion",
          "x = 2",
          "Noise remained low.",
        ]),
      );
      expect(rows.last["text"], "Noise remained low.");
      expect(rows.where((b) => b["kind"] == "math"), hasLength(1));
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
