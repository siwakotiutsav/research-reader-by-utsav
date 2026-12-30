import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/core/models/app_settings.dart';
import 'package:research_reader/core/models/collection_model.dart';
import 'package:research_reader/core/models/parsed_document.dart';
import 'package:research_reader/reading_engine/scientific_number_normalizer.dart';
import 'package:research_reader/reading_engine/narration_pipeline.dart';
import 'package:research_reader/document_parser/layout_models.dart';
import 'package:research_reader/document_parser/scientific_document_parser.dart';
import 'package:research_reader/documents/watch_folders.dart';
import 'package:research_reader/storage/database_helper.dart';
import 'package:research_reader/storage/repositories/research_repository.dart';
import 'package:research_reader/pdf_viewer/reader_screen.dart';

void main() {
  test('Ranges are preserved through speech normalization', () {
    const n = ScientificNumberNormalizer();
    for (final dash in ['-', '–', '—', '−']) {
      expect(n.normalizeForSpeech('7${dash}10%'), '7 to 10 percent');
      expect(n.normalizeForSpeech('2020${dash}2024'), '2020 to 2024');
      expect(n.normalizeForSpeech('3.5${dash}4.2'), '3.5 to 4.2');
    }
    expect(n.normalizeForSpeech('m² cm⁻³ x^2'), contains('squared'));
    expect(n.normalizeForSpeech('10^5'), contains('power'));
  });
  test('Raised numeric markers are removed only above the baseline', () {
    ExtractedTextSpan span(String text, double left, double y, double size) =>
        ExtractedTextSpan(
          text: text,
          left: left,
          right: left + 40,
          top: y - size,
          bottom: y,
          fontSize: size,
        );
    for (final marker in ['1', '2,3', '4–7']) {
      final result = cleanRaisedSpans([
        span('Studies', 0, 30, 12),
        span(marker, 41, 25, 7),
        span('10', 100, 30, 12),
        span('5', 141, 25, 7),
        span('3', 200, 30, 7),
      ]);
      expect(result.map((e) => e.text), ['Studies', '10^5', '3']);
    }
  });
  test('Strict opening and bottom footnote toggle', () {
    ExtractedTextSpan line(String text, double top, double size) =>
        ExtractedTextSpan(
          text: text,
          left: 55,
          right: 540,
          top: top,
          bottom: top + size,
          fontSize: size,
        );
    final layout = ExtractedDocumentLayout(
      pages: [
        ExtractedPageLayout(
          pageNumber: 1,
          pageWidth: 600,
          pageHeight: 800,
          spans: [
            line('Testing New Treatments', 55, 24),
            line('Alice Smith¹ & Bob Green²', 100, 13),
            line('Department of Biology', 126, 10),
            line('Received 12 March 2024', 145, 10),
            line('Abstract', 175, 14),
            line('We found a change of 7–10% across study groups.', 200, 11),
            line('1. Introduction', 260, 16),
            line('The sample was collected in early spring.', 280, 11),
            line('Extra bottom note with additional background.', 700, 7),
          ],
        ),
      ],
    );
    final doc = const ScientificDocumentParser().parse(
      paperId: 'p',
      layout: layout,
      fallbackTitle: 'Untitled',
    );
    expect(doc.blocks.any((b) => b.type == DocumentBlockType.footnote), isTrue);
    List<String> read(bool skip) => const NarrationPipeline()
        .buildQueue(
          document: doc,
          settings: NarrationSettings(skipFootnotes: skip),
        )
        .map((s) => s.displayText)
        .toList();
    final q = read(true);
    expect(q.take(2), [
      'Testing New Treatments. By Alice Smith et al.',
      'Abstract',
    ]);
    expect(q.join(' '), isNot(matches('Bob|Department|Received|bottom note')));
    expect(read(false).join(' '), contains('bottom note'));
  });
  test('PDF inversion defaults follow theme and persist independently', () {
    const defaults = AppSettings();
    expect(defaults.invertPdf(true), isTrue);
    expect(defaults.invertPdf(false), isFalse);
    final changed = AppSettings.fromJson(
      defaults.withInversion(true, false).withInversion(false, true).toJson(),
    );
    expect(changed.invertPdf(true), isFalse);
    expect(changed.invertPdf(false), isTrue);
    expect(paperInversion.toString(), contains('matrix'));
  });
  test('File-only scan stores identity, tags and statuses without duplicating PDFs', () async {
    final root = await Directory.systemTemp.createTemp('watch31');
    final helper = DatabaseHelper(customPath: '${root.path}/watch.db');
    addTearDown(() async {
      await helper.close();
      await root.delete(recursive: true);
    });
    final repo = ResearchRepository(helper);
    final watch = WatchFolders(repo);
    final nested = await Directory('${root.path}/storage/ABCD')
        .create(recursive: true);
    final pdf = await File('${nested.path}/test.PDF')
        .writeAsString('%PDF-sample');
    await File('${nested.path}/zotero.sqlite').writeAsString('untouched');
    await watch.link(nested.parent.path);
    expect((await watch.scan()).changed, 1);
    final paper = (await repo.getAllPapers()).single;
    expect(paper.filePath, pdf.path);
    expect(paper.fileHash.length, 64);
    expect((await watch.labels())[paper.id], 'Inbox');
    for (final name in statuses) {
      await watch.setStatus(paper.id, name);
      expect((await watch.labels())[paper.id], name);
    }
    for (final name in ['Methods', 'Review']) {
      await repo.upsertTag(
        ResearchTag(
          id: name,
          name: name,
          colorHex: '#123456',
          createdAt: DateTime.now(),
        ),
      );
      await repo.assignTagToPaper(paper.id, name);
    }
    await helper.close();
    expect((await watch.scan()).changed, 0);
    await pdf.writeAsString('%PDF-edited-source');
    expect((await watch.scan()).changed, 1);
    final changed = (await repo.getAllPapers()).single;
    expect(changed.id, paper.id);
    expect(changed.fileHash, isNot(paper.fileHash));
    expect(changed.tagIds, containsAll(['Methods', 'Review']));
    expect((await watch.labels())[paper.id], 'Finished');
    expect(
      root
          .listSync(recursive: true)
          .where((f) => f.path.toLowerCase().endsWith('.pdf')),
      hasLength(1),
    );
  });
}
