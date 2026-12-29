import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/core/models/app_settings.dart';
import 'package:research_reader/core/models/parsed_document.dart';
import 'package:research_reader/reading_engine/citation_filter.dart';
import 'package:research_reader/reading_engine/equation_detector.dart';
import 'package:research_reader/reading_engine/narration_pipeline.dart';
import 'package:research_reader/reading_engine/pronunciation_dictionary.dart';
import 'package:research_reader/reading_engine/scientific_number_normalizer.dart';

void main() {
  const citationFilter = CitationFilter();
  const numberNormalizer = ScientificNumberNormalizer();
  const equationDetector = EquationDetector();
  const pronunciation = PronunciationDictionary();
  const pipeline = NarrationPipeline();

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
      'preserves and normalizes percentages, decimals, sample sizes, and units',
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
            'Significance reached p < 0.001.',
          ),
          'Significance reached p less than zero point zero zero one.',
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

  group('NarrationPipeline', () {
    final sampleDoc = ParsedDocument(
      paperId: 'doc1',
      detectedTitle: 'Foundation Models for Sleep EEG',
      detectedAuthors: const ['Utsav Siwakoti'],
      detectedAbstract:
          'We evaluated 128 participants and achieved 94.5% accuracy [12].',
      sections: const [
        DocumentSection(
          id: 's_abs',
          title: 'Abstract',
          level: 1,
          startBlockIndex: 1,
          endBlockIndex: 2,
          pageNumber: 1,
        ),
        DocumentSection(
          id: 's_intro',
          title: '1. Introduction',
          level: 1,
          startBlockIndex: 3,
          endBlockIndex: 4,
          pageNumber: 1,
        ),
        DocumentSection(
          id: 's_sub',
          title: '1.1 Motivation',
          level: 2,
          startBlockIndex: 5,
          endBlockIndex: 6,
          pageNumber: 1,
        ),
        DocumentSection(
          id: 's_disc',
          title: '4. Discussion',
          level: 1,
          startBlockIndex: 8,
          endBlockIndex: 9,
          pageNumber: 2,
        ),
        DocumentSection(
          id: 's_conc',
          title: '5. Conclusion',
          level: 1,
          startBlockIndex: 10,
          endBlockIndex: 11,
          pageNumber: 2,
        ),
        DocumentSection(
          id: 's_ref',
          title: 'References',
          level: 1,
          startBlockIndex: 12,
          endBlockIndex: 13,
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
          id: 'b1',
          index: 1,
          type: DocumentBlockType.abstractHeading,
          rawText: 'Abstract',
          cleanText: 'Abstract',
          pageNumber: 1,
          sectionId: 's_abs',
          sectionTitle: 'Abstract',
        ),
        DocumentBlock(
          id: 'b2',
          index: 2,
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
          id: 'b3',
          index: 3,
          type: DocumentBlockType.sectionHeading,
          rawText: '1. Introduction',
          cleanText: '1. Introduction',
          pageNumber: 1,
          sectionId: 's_intro',
          sectionTitle: '1. Introduction',
        ),
        DocumentBlock(
          id: 'b4',
          index: 4,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Previous research [12, 15, 18] supports self-supervised learning.',
          cleanText: 'Previous research [12, 15, 18] supports self-supervised learning.',
          pageNumber: 1,
          sectionId: 's_intro',
          sectionTitle: '1. Introduction',
        ),
        DocumentBlock(
          id: 'b5',
          index: 5,
          type: DocumentBlockType.subsectionHeading,
          rawText: '1.1 Motivation',
          cleanText: '1.1 Motivation',
          pageNumber: 1,
          sectionId: 's_sub',
          sectionTitle: '1.1 Motivation',
        ),
        DocumentBlock(
          id: 'b6',
          index: 6,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Subsections carry critical scientific context.',
          cleanText: 'Subsections carry critical scientific context.',
          pageNumber: 1,
          sectionId: 's_sub',
          sectionTitle: '1.1 Motivation',
        ),
        DocumentBlock(
          id: 'b7',
          index: 7,
          type: DocumentBlockType.standaloneEquation,
          rawText: r'L = \sum x_i^2 (1)',
          cleanText: r'L = \sum x_i^2 (1)',
          pageNumber: 1,
          sectionId: 's_sub',
          sectionTitle: '1.1 Motivation',
        ),
        DocumentBlock(
          id: 'b8',
          index: 8,
          type: DocumentBlockType.sectionHeading,
          rawText: '4. Discussion',
          cleanText: '4. Discussion',
          pageNumber: 2,
          sectionId: 's_disc',
          sectionTitle: '4. Discussion',
        ),
        DocumentBlock(
          id: 'b9',
          index: 9,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Discussion interprets the significance of p < 0.001.',
          cleanText: 'Discussion interprets the significance of p < 0.001.',
          pageNumber: 2,
          sectionId: 's_disc',
          sectionTitle: '4. Discussion',
        ),
        DocumentBlock(
          id: 'b10',
          index: 10,
          type: DocumentBlockType.sectionHeading,
          rawText: '5. Conclusion',
          cleanText: '5. Conclusion',
          pageNumber: 2,
          sectionId: 's_conc',
          sectionTitle: '5. Conclusion',
        ),
        DocumentBlock(
          id: 'b11',
          index: 11,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Conclusion summarizes the impact across 5,000 samples.',
          cleanText: 'Conclusion summarizes the impact across 5,000 samples.',
          pageNumber: 2,
          sectionId: 's_conc',
          sectionTitle: '5. Conclusion',
        ),
        DocumentBlock(
          id: 'b12',
          index: 12,
          type: DocumentBlockType.referencesHeading,
          rawText: 'References',
          cleanText: 'References',
          pageNumber: 3,
          sectionId: 's_ref',
          sectionTitle: 'References',
        ),
        DocumentBlock(
          id: 'b13',
          index: 13,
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

    test('includes Title, Abstract, Subsections, Discussion, Conclusion; skips equations and References', () {
      final segments = pipeline.buildQueue(
        document: sampleDoc,
        settings: const NarrationSettings(),
      );
      final spokenAll = segments.map((s) => s.spokenText).join('\n');

      expect(
        segments.first.spokenText,
        contains('Foundation Models for Sleep E E G'),
      );
      expect(spokenAll, contains('ninety-four point five percent accuracy'));
      expect(spokenAll, isNot(contains('[12]')));
      expect(
        spokenAll,
        contains('Subsections carry critical scientific context.'),
      );
      expect(spokenAll, contains('Discussion interprets the significance'));
      expect(
        spokenAll,
        contains(
          'Conclusion summarizes the impact across five thousand samples.',
        ),
      );
      // Standalone equation skipped by default
      expect(segments.any((s) => s.blockId == 'b7'), isFalse);
      // References stopped before
      expect(spokenAll, isNot(contains('Doe et al., Sleep Journal')));
    });

    test('supports Abstract Only and Selected Sections modes', () {
      final absOnly = pipeline.buildQueue(
        document: sampleDoc,
        settings: const NarrationSettings(),
        mode: ReadingMode.abstractOnly,
      );
      expect(absOnly.length, 3); // title + abstract heading + abstract body

      final selectedOnly = pipeline.buildQueue(
        document: sampleDoc,
        settings: const NarrationSettings(),
        mode: ReadingMode.selectedSections,
        selectedSectionIds: {'s_disc', 's_conc'},
      );
      final joined = selectedOnly.map((s) => s.spokenText).join(' ');
      expect(joined, contains('Discussion'));
      expect(joined, contains('Conclusion'));
      expect(joined, isNot(contains('Previous research')));
    });
  });
}
