import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/core/models/app_settings.dart';
import 'package:research_reader/core/models/parsed_document.dart';
import 'package:research_reader/reading_engine/narration_pipeline.dart';

void main() {
  test('NarrationPipeline splits opening sentences at clause boundaries for instant TTFB', () {
    const opening =
        'Across four independent clinical cohorts evaluated in this study, our streaming acoustic model cut latency in half while preserving natural cadence.';
    final clauses = NarrationPipeline.splitOpeningClauses(opening, opening);
    expect(clauses.length, greaterThanOrEqualTo(2));
    expect(clauses.first.display.length, lessThanOrEqualTo(100));
    expect(clauses.first.display.endsWith(','), isTrue);
    expect(clauses.map((c) => c.display).join(' '), opening);

    // Mismatched clause counts safely return the original sentence intact
    final safe = NarrationPipeline.splitOpeningClauses(
      opening,
      'Short spoken.',
    );
    expect(safe.length, 1);
    expect(safe.first.spoken, 'Short spoken.');
  });

  test('buildQueue uses clause-level start on opening body text and full sentences afterward', () {
    const pipeline = NarrationPipeline();
    const s1 =
        'Across four independent clinical cohorts evaluated in this study, our streaming acoustic model cut latency in half while preserving natural cadence.';
    const s2 =
        'Later sections remain natural full sentences, preserving smooth academic prosody across every paragraph.';
    final doc = ParsedDocument(
      paperId: 'p44',
      detectedTitle: 'Instant Audio Paper',
      detectedAuthors: const ['Utsav Siwakoti', 'Jane Doe'],
      blocks: const [
        DocumentBlock(
          id: 't',
          index: 0,
          pageNumber: 1,
          type: DocumentBlockType.title,
          rawText: 'Instant Audio Paper',
          cleanText: 'Instant Audio Paper',
        ),
        DocumentBlock(
          id: 'b1',
          index: 1,
          pageNumber: 1,
          type: DocumentBlockType.bodyParagraph,
          rawText: '$s1 $s2 $s2 $s2',
          cleanText: '$s1 $s2 $s2 $s2',
        ),
      ],
      sections: const [],
      pageCount: 1,
      parsedAt: DateTime(2026),
    );
    final queue = pipeline.buildQueue(
      document: doc,
      settings: const NarrationSettings(),
    );
    expect(
      queue.first.displayText,
      'Instant Audio Paper. By Utsav Siwakoti et al.',
    );
    expect(queue[1].displayText.length, lessThanOrEqualTo(100));
    expect(queue.last.displayText, s2);
  });

  test('ReaderScreen includes Return to Text pill wired to locateSentence', () {
    final src = File('lib/pdf_viewer/reader_screen.dart').readAsStringSync();
    expect(src, contains("label: const Text('Return to Text')"));
    expect(src, contains('_followPausedByUser'));
    expect(src, contains('narration.locateSentence();'));
  });
}
