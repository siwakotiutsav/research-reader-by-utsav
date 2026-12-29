import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/core/models/parsed_document.dart';
import 'package:research_reader/document_parser/layout_models.dart';
import 'package:research_reader/document_parser/scientific_document_parser.dart';

void main() {
  const parser = ScientificDocumentParser();

  group('ScientificDocumentParser', () {
    test('extracts title, first author, abstract, nested sections, discussion, conclusion, and stops at references', () {
      final page1 = ExtractedPageLayout(
        pageNumber: 1,
        pageWidth: 612,
        pageHeight: 792,
        spans: const [
          ExtractedTextSpan(
            text: 'Journal of Computational Neuroscience · Vol. 18',
            left: 72,
            top: 24,
            right: 450,
            bottom: 34,
            fontSize: 8.5,
          ),
          ExtractedTextSpan(
            text: 'Self-Supervised Sleep Staging Using Multi-Channel EEG',
            left: 72,
            top: 72,
            right: 540,
            bottom: 92,
            fontSize: 18,
          ),
          ExtractedTextSpan(
            text: 'Utsav Siwakoti1*, Jane Doe2, Alex Chen2',
            left: 72,
            top: 106,
            right: 390,
            bottom: 118,
            fontSize: 11,
          ),
          ExtractedTextSpan(
            text: 'Department of Biomedical Engineering, Example University · DOI: 10.1234/sleep.2025.001',
            left: 72,
            top: 122,
            right: 520,
            bottom: 132,
            fontSize: 9.5,
          ),
          ExtractedTextSpan(
            text: 'Abstract',
            left: 72,
            top: 152,
            right: 140,
            bottom: 166,
            fontSize: 12.5,
          ),
          ExtractedTextSpan(
            text: 'Automated sleep staging across 128 participants achieved 94.5% accuracy [12].',
            left: 72,
            top: 172,
            right: 540,
            bottom: 184,
            fontSize: 10.5,
          ),
          ExtractedTextSpan(
            text: '1. Introduction',
            left: 72,
            top: 210,
            right: 220,
            bottom: 224,
            fontSize: 13,
          ),
          ExtractedTextSpan(
            text: 'Previous research [12, 15, 18] supports deep neural representations for EEG.',
            left: 72,
            top: 232,
            right: 540,
            bottom: 244,
            fontSize: 10.5,
          ),
          ExtractedTextSpan(
            text: '2. Methods',
            left: 72,
            top: 270,
            right: 190,
            bottom: 284,
            fontSize: 13,
          ),
          ExtractedTextSpan(
            text: '2.1 Signal Preprocessing',
            left: 72,
            top: 294,
            right: 260,
            bottom: 306,
            fontSize: 11.5,
          ),
          ExtractedTextSpan(
            text: 'Signals were sampled at 250 Hz and bandpass filtered across 5,000 samples.',
            left: 72,
            top: 314,
            right: 540,
            bottom: 326,
            fontSize: 10.5,
          ),
          ExtractedTextSpan(
            text: r'L(\theta) = \sum_{i=1}^{N} y_i \log \hat{y}_i (1)',
            left: 160,
            top: 344,
            right: 450,
            bottom: 358,
            fontSize: 10.5,
          ),
          ExtractedTextSpan(
            text: '1',
            left: 300,
            top: 760,
            right: 312,
            bottom: 772,
            fontSize: 9,
          ),
        ],
      );

      final page2 = ExtractedPageLayout(
        pageNumber: 2,
        pageWidth: 612,
        pageHeight: 792,
        spans: const [
          ExtractedTextSpan(
            text: 'Journal of Computational Neuroscience · Vol. 18',
            left: 72,
            top: 24,
            right: 450,
            bottom: 34,
            fontSize: 8.5,
          ),
          ExtractedTextSpan(
            text: '3. Discussion',
            left: 72,
            top: 72,
            right: 200,
            bottom: 86,
            fontSize: 13,
          ),
          ExtractedTextSpan(
            text: 'Our findings confirm robust cross-cohort generalization with p < 0.001.',
            left: 72,
            top: 96,
            right: 540,
            bottom: 108,
            fontSize: 10.5,
          ),
          ExtractedTextSpan(
            text: '4. Conclusion',
            left: 72,
            top: 132,
            right: 200,
            bottom: 146,
            fontSize: 13,
          ),
          ExtractedTextSpan(
            text: 'Self-supervised EEG models reduce manual scoring burden substantially.',
            left: 72,
            top: 156,
            right: 540,
            bottom: 168,
            fontSize: 10.5,
          ),
          ExtractedTextSpan(
            text: 'References',
            left: 72,
            top: 196,
            right: 180,
            bottom: 210,
            fontSize: 13,
          ),
          ExtractedTextSpan(
            text: '[12] Smith, A. et al. Deep Sleep Networks. Nature Medicine, 2023.',
            left: 72,
            top: 218,
            right: 520,
            bottom: 230,
            fontSize: 9.5,
          ),
          ExtractedTextSpan(
            text: '2',
            left: 300,
            top: 760,
            right: 312,
            bottom: 772,
            fontSize: 9,
          ),
        ],
      );

      final doc = parser.parse(
        paperId: 'p1',
        layout: ExtractedDocumentLayout(pages: [page1, page2]),
      );

      expect(
        doc.detectedTitle,
        'Self-Supervised Sleep Staging Using Multi-Channel EEG',
      );
      expect(doc.detectedAuthors, ['Utsav Siwakoti', 'Jane Doe', 'Alex Chen']);
      expect(doc.detectedDoi, '10.1234/sleep.2025.001');
      expect(doc.detectedAbstract, contains('94.5% accuracy'));
      expect(
        doc.sections.map((s) => s.title).toList(),
        containsAll([
          'Abstract',
          '1. Introduction',
          '2. Methods',
          '2.1 Signal Preprocessing',
          '3. Discussion',
          '4. Conclusion',
          'References',
        ]),
      );
      expect(
        doc.blocks.any((b) => b.type == DocumentBlockType.standaloneEquation),
        isTrue,
      );
      expect(
        doc.blocks.any((b) => b.type == DocumentBlockType.referencesHeading),
        isTrue,
      );
      expect(
        doc.blocks.any((b) => b.type == DocumentBlockType.referenceEntry),
        isTrue,
      );
    });

    test('preserves true two-column reading order across pages and strips watermarks/headers/raw table cells', () {
      final page1 = ExtractedPageLayout(
        pageNumber: 1,
        pageWidth: 612,
        pageHeight: 792,
        spans: const [
          ExtractedTextSpan(
            text: 'PREPRINT',
            left: 260,
            top: 18,
            right: 340,
            bottom: 28,
            fontSize: 9,
          ),
          ExtractedTextSpan(
            text: 'Quantum Error Correction in Superconducting Qubits',
            left: 60,
            top: 56,
            right: 552,
            bottom: 76,
            fontSize: 17,
          ),
          ExtractedTextSpan(
            text: '1. Introduction',
            left: 54,
            top: 120,
            right: 220,
            bottom: 133,
            fontSize: 12,
          ),
          ExtractedTextSpan(
            text: '2. Experimental Setup',
            left: 320,
            top: 120,
            right: 540,
            bottom: 133,
            fontSize: 12,
          ),
          ExtractedTextSpan(
            text: 'Left column sentence one discusses qubit coherence.',
            left: 54,
            top: 145,
            right: 290,
            bottom: 156,
            fontSize: 10,
          ),
          ExtractedTextSpan(
            text: 'Right column sentence one details cryogenic dilution.',
            left: 320,
            top: 145,
            right: 556,
            bottom: 156,
            fontSize: 10,
          ),
          ExtractedTextSpan(
            text: 'Left column sentence two finishes the introduction.',
            left: 54,
            top: 162,
            right: 290,
            bottom: 173,
            fontSize: 10,
          ),
          ExtractedTextSpan(
            text: 'Right column continues smoothly across the page',
            left: 320,
            top: 162,
            right: 556,
            bottom: 173,
            fontSize: 10,
          ),
          ExtractedTextSpan(
            text: 'Left column sentence three continues below cleanly.',
            left: 54,
            top: 180,
            right: 290,
            bottom: 191,
            fontSize: 10,
          ),
          // Raw table numeric row inside column 2
          ExtractedTextSpan(
            text: '92.4 94.1 95.8 0.91 0.89',
            left: 320,
            top: 210,
            right: 540,
            bottom: 221,
            fontSize: 9.5,
          ),
          ExtractedTextSpan(
            text: '1',
            left: 300,
            top: 760,
            right: 312,
            bottom: 772,
            fontSize: 9,
          ),
        ],
      );

      final page2 = ExtractedPageLayout(
        pageNumber: 2,
        pageWidth: 612,
        pageHeight: 792,
        spans: const [
          ExtractedTextSpan(
            text: 'boundary onto page two column one without interruption.',
            left: 54,
            top: 90,
            right: 290,
            bottom: 101,
            fontSize: 10,
          ),
          ExtractedTextSpan(
            text: '2',
            left: 300,
            top: 760,
            right: 312,
            bottom: 772,
            fontSize: 9,
          ),
        ],
      );

      final doc = parser.parse(
        paperId: 'p2col',
        layout: ExtractedDocumentLayout(pages: [page1, page2]),
      );

      expect(doc.isTwoColumn, isTrue);
      final texts = doc.blocks.map((b) => b.cleanText).toList();
      final leftIdx = texts.indexWhere(
        (t) => t.contains('Left column sentence one'),
      );
      final rightIdx = texts.indexWhere(
        (t) => t.contains('Right column sentence one'),
      );
      final page2Idx = texts.indexWhere(
        (t) => t.contains('page two column one'),
      );
      expect(leftIdx, greaterThan(-1));
      expect(rightIdx, greaterThan(leftIdx));
      expect(page2Idx, greaterThan(rightIdx));
      expect(texts[leftIdx], isNot(contains('Right column')));
      expect(texts[rightIdx], isNot(contains('Left column')));

      // Raw numeric table cells classified as table (not spoken prose)
      final rawTable = doc.blocks.where((b) => b.rawText.contains('92.4 94.1'));
      expect(rawTable.isNotEmpty, isTrue);
      expect(rawTable.first.type, DocumentBlockType.table);
      expect(rawTable.first.includeInDefaultNarration, isFalse);

      // Watermark excluded from narration
      final watermark = doc.blocks.where((b) => b.rawText == 'PREPRINT');
      expect(watermark.isNotEmpty, isTrue);
      expect(watermark.first.includeInDefaultNarration, isFalse);
    });
  });
}
