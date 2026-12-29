import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:research_reader/ai_engine/ollama_service.dart';
import 'package:research_reader/core/models/app_settings.dart';
import 'package:research_reader/core/models/parsed_document.dart';
import 'package:research_reader/reading_engine/citation_filter.dart';
import 'package:research_reader/reading_engine/equation_detector.dart';
import 'package:research_reader/reading_engine/narration_pipeline.dart';
import 'package:research_reader/reading_engine/pronunciation_dictionary.dart';
import 'package:research_reader/reading_engine/scientific_number_normalizer.dart';
import 'package:research_reader/reading_engine/sentence_splitter.dart';

void main() {
  const citationFilter = CitationFilter();
  const numberNormalizer = ScientificNumberNormalizer();
  const equationDetector = EquationDetector();
  const pronunciation = PronunciationDictionary();
  const sentenceSplitter = SentenceSplitter();
  const pipeline = NarrationPipeline();

  group('SentenceSplitter', () {
    test('splits sentences cleanly without breaking on Fig., Eq., et al., vs., e.g., i.e., or decimals', () {
      const paragraph =
          'As shown in Fig. 2 and Eq. 4, Vaswani et al. achieved 94.5% accuracy vs. baseline (e.g. CNN models, i.e. ResNet-50). Next, we evaluated p < 0.001 across 128 cohorts! Finally, does it generalize?';
      final sentences = sentenceSplitter.split(paragraph);
      expect(sentences.length, 3);
      expect(sentences[0], contains('Fig. 2'));
      expect(sentences[0], contains('Eq. 4'));
      expect(sentences[0], contains('Vaswani et al.'));
      expect(sentences[0], contains('94.5%'));
      expect(sentences[1], startsWith('Next, we evaluated'));
      expect(sentences[2], 'Finally, does it generalize?');
    });
  });

  group('CitationFilter', () {
    test('removes single and grouped numeric bracket citations cleanly', () {
      expect(
        citationFilter.filter('The model achieved 94.5% accuracy [12].'),
        'The model achieved 94.5% accuracy.',
      );
      expect(
        citationFilter.filter('Previous research [12, 15, 18] supports this.'),
        'Previous research supports this.',
      );
      expect(
        citationFilter.filter('Multiple studies [1-4, 9] confirm the trend.'),
        'Multiple studies confirm the trend.',
      );
    });

    test('handles author-year citations while preserving meaningful inline author names', () {
      expect(
        citationFilter.filter(
          'Transformers excel at sequence modeling (Vaswani et al., 2017; Brown et al., 2020).',
        ),
        'Transformers excel at sequence modeling.',
      );
      expect(
        citationFilter.filter(
          'Vaswani et al. (2017) introduced scaled dot-product attention.',
        ),
        'Vaswani et al. introduced scaled dot-product attention.',
      );
    });

    test('preserves scientific intervals, units, and statistical parentheses', () {
      const sample =
          'Values were normalized in the interval [0, 1] with statistical significance (p < 0.001, n = 128).';
      final filtered = citationFilter.filter(sample);
      expect(filtered, contains('[0, 1]'));
      expect(filtered, contains('(p < 0.001, n = 128)'));
    });
  });

  group('ScientificNumberNormalizer', () {
    test(
      'preserves percentages, decimals, sample sizes, Greek symbols, and units',
      () {
        expect(
          numberNormalizer.normalizeForSpeech(
            'The model achieved 94.5% accuracy.',
          ),
          'The model achieved ninety-four point five percent accuracy.',
        );
        expect(
          numberNormalizer.normalizeForSpeech('We enrolled 128 participants.'),
          'We enrolled one hundred twenty-eight participants.',
        );
        expect(
          numberNormalizer.normalizeForSpeech(
            'Significance reached p < 0.001 with α = 0.05.',
          ),
          contains('alpha'),
        );
        expect(
          numberNormalizer.normalizeForSpeech(
            'Dataset contains 5,000 samples at 250 Hz.',
          ),
          'Dataset contains five thousand samples at two hundred fifty hertz.',
        );
      },
    );
  });

  group('EquationDetector', () {
    test('supports skip, announce, and simple reading modes', () {
      expect(equationDetector.isStandaloneEquation(r'E = mc^2 (1)'), isTrue);
      expect(
        equationDetector.isStandaloneEquation(
          'This normal paragraph explains experimental observations clearly.',
        ),
        isFalse,
      );
      expect(
        equationDetector.processStandaloneEquation(
          r'E = mc^2 (1)',
          EquationReadingMode.skip,
        ),
        isNull,
      );
      expect(
        equationDetector.processStandaloneEquation(
          r'E = mc^2 (1)',
          EquationReadingMode.announce,
        ),
        'An equation is presented here.',
      );
      expect(
        equationDetector.processStandaloneEquation(
          r'E = mc^2 (1)',
          EquationReadingMode.readSimple,
        ),
        'E equals mc squared.',
      );
    });
  });

  group('PronunciationDictionary', () {
    test('expands scientific acronyms and respects custom overrides', () {
      final spoken = pronunciation.apply(
        'EEG and MRI data were analyzed with a CNN on a GPU.',
      );
      expect(spoken, contains('E E G'));
      expect(spoken, contains('M R I'));
      expect(spoken, contains('C N N'));
      expect(spoken, contains('G P U'));

      final custom = pronunciation.apply(
        'We trained LoRA adapters for EEG.',
        customOverrides: {'LoRA': 'low rah'},
      );
      expect(custom, contains('low rah'));
      expect(custom, contains('E E G'));
    });
  });

  group('NarrationPipeline (Research Paper Mode + Figure/Table Stage A/B)', () {
    final sampleDoc = ParsedDocument(
      paperId: 'doc1',
      detectedTitle: 'Foundation Models for Sleep EEG',
      detectedAuthors: const ['Utsav Siwakoti', 'Jane Doe', 'Alex Chen'],
      detectedAbstract:
          'We evaluated 128 participants and achieved 94.5% accuracy [12].',
      sections: const [
        DocumentSection(
          id: 's_abs',
          title: 'Abstract',
          level: 1,
          startBlockIndex: 2,
          endBlockIndex: 3,
          pageNumber: 1,
        ),
        DocumentSection(
          id: 's_intro',
          title: '1. Introduction',
          level: 1,
          startBlockIndex: 4,
          endBlockIndex: 6,
          pageNumber: 1,
        ),
        DocumentSection(
          id: 's_disc',
          title: '4. Discussion',
          level: 1,
          startBlockIndex: 9,
          endBlockIndex: 10,
          pageNumber: 2,
        ),
        DocumentSection(
          id: 's_conc',
          title: '5. Conclusion',
          level: 1,
          startBlockIndex: 11,
          endBlockIndex: 12,
          pageNumber: 2,
        ),
        DocumentSection(
          id: 's_ref',
          title: 'References',
          level: 1,
          startBlockIndex: 13,
          endBlockIndex: 14,
          pageNumber: 3,
          isReferences: true,
        ),
      ],
      blocks: const [
        DocumentBlock(
          id: 'b0',
          index: 0,
          type: DocumentBlockType.title,
          rawText: 'Foundation Models for Sleep EEG',
          cleanText: 'Foundation Models for Sleep EEG',
          pageNumber: 1,
        ),
        DocumentBlock(
          id: 'b1_affil',
          index: 1,
          type: DocumentBlockType.authorsMetadata,
          rawText: 'Utsav Siwakoti, Jane Doe, Alex Chen · Department of Neuroscience · utsav@example.edu · ORCID 0000-0001-2345-6789',
          cleanText: 'Utsav Siwakoti, Jane Doe, Alex Chen · Department of Neuroscience · utsav@example.edu',
          pageNumber: 1,
        ),
        DocumentBlock(
          id: 'b2',
          index: 2,
          type: DocumentBlockType.abstractHeading,
          rawText: 'Abstract',
          cleanText: 'Abstract',
          pageNumber: 1,
          sectionId: 's_abs',
          sectionTitle: 'Abstract',
        ),
        DocumentBlock(
          id: 'b3',
          index: 3,
          type: DocumentBlockType.abstractBody,
          rawText:
              'We evaluated 128 participants and achieved 94.5% accuracy [12].',
          cleanText:
              'We evaluated 128 participants and achieved 94.5% accuracy [12].',
          pageNumber: 1,
          sectionId: 's_abs',
          sectionTitle: 'Abstract',
        ),
        DocumentBlock(
          id: 'b4',
          index: 4,
          type: DocumentBlockType.sectionHeading,
          rawText: '1. Introduction',
          cleanText: '1. Introduction',
          pageNumber: 1,
          sectionId: 's_intro',
          sectionTitle: '1. Introduction',
        ),
        DocumentBlock(
          id: 'b5',
          index: 5,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Previous research [12, 15, 18] supports self-supervised learning. Results in Fig. 1 confirm stability.',
          cleanText: 'Previous research [12, 15, 18] supports self-supervised learning. Results in Fig. 1 confirm stability.',
          pageNumber: 1,
          sectionId: 's_intro',
          sectionTitle: '1. Introduction',
        ),
        DocumentBlock(
          id: 'b6_fig',
          index: 6,
          type: DocumentBlockType.figureCaption,
          rawText: 'Fig. 1: Macro-F1 sleep staging accuracy across 5 clinical cohorts.',
          cleanText: 'Fig. 1: Macro-F1 sleep staging accuracy across 5 clinical cohorts.',
          pageNumber: 1,
          sectionId: 's_intro',
          sectionTitle: '1. Introduction',
          bounds: NormalizedRect(left: 0.1, top: 0.4, right: 0.9, bottom: 0.65),
        ),
        DocumentBlock(
          id: 'b7_tbl_cap',
          index: 7,
          type: DocumentBlockType.table,
          rawText: 'Table 1: Benchmark F1 scores across sleep datasets.',
          cleanText: 'Table 1: Benchmark F1 scores across sleep datasets.',
          pageNumber: 2,
          sectionId: 's_intro',
          sectionTitle: '1. Introduction',
          bounds: NormalizedRect(left: 0.1, top: 0.1, right: 0.9, bottom: 0.25),
        ),
        DocumentBlock(
          id: 'b8_tbl_cells',
          index: 8,
          type: DocumentBlockType.table,
          rawText: '92.4 94.1 95.8 0.91 0.89',
          cleanText: '92.4 94.1 95.8 0.91 0.89',
          pageNumber: 2,
          sectionId: 's_intro',
          sectionTitle: '1. Introduction',
        ),
        DocumentBlock(
          id: 'b9',
          index: 9,
          type: DocumentBlockType.sectionHeading,
          rawText: '4. Discussion',
          cleanText: '4. Discussion',
          pageNumber: 2,
          sectionId: 's_disc',
          sectionTitle: '4. Discussion',
        ),
        DocumentBlock(
          id: 'b10',
          index: 10,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Discussion interprets the significance of p < 0.001.',
          cleanText: 'Discussion interprets the significance of p < 0.001.',
          pageNumber: 2,
          sectionId: 's_disc',
          sectionTitle: '4. Discussion',
        ),
        DocumentBlock(
          id: 'b11',
          index: 11,
          type: DocumentBlockType.sectionHeading,
          rawText: '5. Conclusion',
          cleanText: '5. Conclusion',
          pageNumber: 2,
          sectionId: 's_conc',
          sectionTitle: '5. Conclusion',
        ),
        DocumentBlock(
          id: 'b12',
          index: 12,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Conclusion summarizes the impact across 5,000 samples.',
          cleanText: 'Conclusion summarizes the impact across 5,000 samples.',
          pageNumber: 2,
          sectionId: 's_conc',
          sectionTitle: '5. Conclusion',
        ),
        DocumentBlock(
          id: 'b13',
          index: 13,
          type: DocumentBlockType.referencesHeading,
          rawText: 'References',
          cleanText: 'References',
          pageNumber: 3,
          sectionId: 's_ref',
          sectionTitle: 'References',
        ),
        DocumentBlock(
          id: 'b14',
          index: 14,
          type: DocumentBlockType.referenceEntry,
          rawText: '[12] Doe et al., Sleep Journal, 2022.',
          cleanText: '[12] Doe et al., Sleep Journal, 2022.',
          pageNumber: 3,
          sectionId: 's_ref',
          sectionTitle: 'References',
        ),
      ],
      parsedAt: DateTime(2026),
    );

    test('Research Paper Mode reads Title -> "<First Author> et al." -> Abstract -> Body -> Discussion -> Conclusion, skips raw table cells and affiliations', () {
      final segments = pipeline.buildQueue(
        document: sampleDoc,
        settings: const NarrationSettings(researchPaperMode: true),
      );
      expect(
        segments[0].spokenText,
        contains('Foundation Models for Sleep E E G'),
      );
      // Second segment is strictly "<First Author> et al." without full roster/affiliations
      expect(segments[1].displayText, 'Utsav Siwakoti et al.');
      expect(segments[2].displayText, 'Abstract');

      final spokenAll = segments.map((s) => s.spokenText).join('\n');
      expect(spokenAll, isNot(contains('Jane Doe')));
      expect(spokenAll, isNot(contains('utsav@example.edu')));
      expect(spokenAll, isNot(contains('92.4 94.1')));
      expect(spokenAll, contains('ninety-four point five percent accuracy'));
      expect(spokenAll, contains('Discussion interprets'));
      expect(spokenAll, contains('Conclusion summarizes'));
      expect(spokenAll, isNot(contains('Sleep Journal')));

      // Figure & Table summaries carry bounding boxes and highlight flag
      final figSeg = segments.firstWhere((s) => s.blockId == 'b6_fig');
      expect(figSeg.isFigureOrTableHighlight, isTrue);
      expect(figSeg.bounds, isNotNull);
      expect(figSeg.displayText, contains('Figure 1 illustrates'));

      final tblSeg = segments.firstWhere((s) => s.blockId == 'b7_tbl_cap');
      expect(tblSeg.isFigureOrTableHighlight, isTrue);
      expect(tblSeg.bounds, isNotNull);
      expect(tblSeg.displayText, contains('Table 1 summarizes'));
    });

    test(
      'falls back directly to first body section when no Abstract is present',
      () {
        final noAbstractDoc = ParsedDocument(
          paperId: 'no_abs',
          detectedTitle: 'Short Technical Note',
          detectedAuthors: const ['Ada Lovelace', 'Charles Babbage'],
          sections: const [],
          blocks: const [
            DocumentBlock(
              id: 't0',
              index: 0,
              type: DocumentBlockType.title,
              rawText: 'Short Technical Note',
              cleanText: 'Short Technical Note',
              pageNumber: 1,
            ),
            DocumentBlock(
              id: 'm1',
              index: 1,
              type: DocumentBlockType.authorsMetadata,
              rawText: 'Ada Lovelace, Charles Babbage',
              cleanText: 'Ada Lovelace, Charles Babbage',
              pageNumber: 1,
            ),
            DocumentBlock(
              id: 's1',
              index: 2,
              type: DocumentBlockType.sectionHeading,
              rawText: '1. Introduction',
              cleanText: '1. Introduction',
              pageNumber: 1,
            ),
            DocumentBlock(
              id: 'p1',
              index: 3,
              type: DocumentBlockType.bodyParagraph,
              rawText: 'Analytical engines execute symbolic operations.',
              cleanText: 'Analytical engines execute symbolic operations.',
              pageNumber: 1,
            ),
          ],
          parsedAt: DateTime(2026),
        );

        final segs = pipeline.buildQueue(
          document: noAbstractDoc,
          settings: const NarrationSettings(researchPaperMode: true),
        );
        expect(segs[0].displayText, 'Short Technical Note');
        expect(segs[1].displayText, 'Ada Lovelace et al.');
        expect(segs[2].displayText, '1. Introduction');
      },
    );

    test('Stage B Ollama AI summarizes figure/table and gracefully falls back to Stage A when offline', () async {
      final segments = pipeline.buildQueue(
        document: sampleDoc,
        settings: const NarrationSettings(enableAiSmartReading: true),
      );
      final figSeg = segments.firstWhere((s) => s.blockId == 'b6_fig');

      // 1. Mock running local Ollama returning concise summary
      final okClient = MockClient((req) async {
        if (req.url.path == '/api/generate') {
          return http.Response(
            jsonEncode({
              'response': 'Figure 1 shows consistent sleep staging accuracy across five clinical cohorts.',
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });
      final ollamaOnline = OllamaAiService(httpClient: okClient);
      final enriched = await pipeline.enrichSegmentWithLocalAi(
        segment: figSeg,
        settings: const NarrationSettings(enableAiSmartReading: true),
        ollamaService: ollamaOnline,
      );
      expect(enriched.isAiSummarized, isTrue);
      expect(enriched.displayText, contains('consistent sleep staging'));

      // 2. Mock offline Ollama -> seamless Stage A fallback
      final offlineClient = MockClient(
        (_) async => http.Response('error', 503),
      );
      final ollamaOffline = OllamaAiService(httpClient: offlineClient);
      final fallback = await pipeline.enrichSegmentWithLocalAi(
        segment: figSeg,
        settings: const NarrationSettings(enableAiSmartReading: true),
        ollamaService: ollamaOffline,
      );
      expect(fallback.isAiSummarized, isFalse);
      expect(fallback.displayText, figSeg.displayText);
    });
  });
}
