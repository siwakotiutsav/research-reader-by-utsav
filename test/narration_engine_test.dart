import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:research_reader/ai_engine/android_mlkit_genai_service.dart';
import 'package:research_reader/ai_engine/ollama_service.dart';
import 'package:research_reader/ai_engine/smart_narration_provider.dart';
import 'package:research_reader/core/models/app_settings.dart';
import 'package:research_reader/core/models/parsed_document.dart';
import 'package:research_reader/core/utils/cancellation_token.dart';
import 'package:research_reader/reading_engine/citation_filter.dart';
import 'package:research_reader/reading_engine/equation_detector.dart';
import 'package:research_reader/reading_engine/narration_pipeline.dart';
import 'package:research_reader/reading_engine/pronunciation_dictionary.dart';
import 'package:research_reader/reading_engine/scientific_number_normalizer.dart';
import 'package:research_reader/reading_engine/sentence_splitter.dart';

class _StubSmartProvider implements SmartNarrationProvider {
  _StubSmartProvider({
    required this.providerName,
    this.summaryResult,
    this.throwBusy = false,
  });

  @override
  final String providerName;
  final String? summaryResult;
  final bool throwBusy;

  @override
  Future<bool> isReady() async => !throwBusy;

  @override
  Future<String?> generateGrounded({
    required String prompt,
    double temperature = 0.0,
    CancellationToken? cancelToken,
  }) async => null;

  @override
  Future<SmartNarrationOutput> narrateProseChunk({
    required String sanitizedChunk,
    CancellationToken? cancelToken,
  }) async {
    if (throwBusy) throw StateError('BUSY');
    return SmartNarrationOutput(
      text: sanitizedChunk,
      providerUsed: 'Deterministic Sanitizer',
      wasAiEnhanced: false,
    );
  }

  @override
  Future<SmartNarrationOutput> summarizeFigureOrTable({
    required bool isTable,
    required String sanitizedCaption,
    required String surroundingContext,
    CancellationToken? cancelToken,
  }) async {
    if (throwBusy) throw StateError('BUSY');
    if (summaryResult != null) {
      return SmartNarrationOutput(
        text: summaryResult!,
        providerUsed: providerName,
        wasAiEnhanced: true,
      );
    }
    return SmartNarrationOutput(
      text: sanitizedCaption,
      providerUsed: 'Deterministic Sanitizer',
      wasAiEnhanced: false,
    );
  }
}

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

  group('CitationFilter & Always-On Sanitizer', () {
    test('removes bracketed numeric, range, and Unicode superscript citations cleanly', () {
      expect(
        citationFilter.filter('The model achieved 94.5% accuracy [12].'),
        'The model achieved 94.5% accuracy.',
      );
      expect(
        citationFilter.filter('Previous research [12, 15, 18] supports this.'),
        'Previous research supports this.',
      );
      expect(
        citationFilter.filter('Multiple studies [3–7] confirm the trend.'),
        'Multiple studies confirm the trend.',
      );
      expect(
        citationFilter.filter(
          'Recent clinical trials¹² and meta-analyses¹,²⁻⁴ report gains.',
        ),
        'Recent clinical trials and meta-analyses report gains.',
      );
      // Preserve scientific units with superscript exponents
      expect(
        citationFilter.filter('Flux density reached 10 m² per cm³.'),
        contains('m²'),
      );
    });

    test(
      'rejoins hyphenated line breaks and flattens soft line wraps cleanly',
      () {
        expect(
          citationFilter.filter('The trans-\nformer model\nconverges rapidly.'),
          'The transformer model converges rapidly.',
        );
      },
    );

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
    test('expands scientific acronyms, Fig./Eq./Sec./vs., and respects custom overrides', () {
      final spoken = pronunciation.apply(
        'EEG and MRI data in Fig. 2, Eq. 3, and Sec. 4 vs. baseline used a CNN on a GPU.',
      );
      expect(spoken, contains('E E G'));
      expect(spoken, contains('M R I'));
      expect(spoken, contains('Figure 2'));
      expect(spoken, contains('Equation 3'));
      expect(spoken, contains('Section 4'));
      expect(spoken, contains('versus baseline'));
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

  group('NarrationPipeline (Mandatory Chunk 0, Sanitizer, & Trailing Sections)', () {
    final sampleDoc = ParsedDocument(
      paperId: 'doc1',
      detectedTitle: 'Foundation Models for Sleep EEG',
      detectedAuthors: const ['Utsav Siwakoti¹*', 'Jane Doe²', 'Alex Chen³'],
      detectedAbstract:
          'We evaluated 128 participants and achieved 94.5% accuracy [12].',
      sections: const [
        DocumentSection(
          id: 's_abs',
          title: 'Abstract',
          level: 1,
          startBlockIndex: 3,
          endBlockIndex: 4,
          pageNumber: 1,
        ),
        DocumentSection(
          id: 's_intro',
          title: '1. Introduction',
          level: 1,
          startBlockIndex: 5,
          endBlockIndex: 9,
          pageNumber: 1,
        ),
        DocumentSection(
          id: 's_disc',
          title: '4. Discussion',
          level: 1,
          startBlockIndex: 10,
          endBlockIndex: 11,
          pageNumber: 2,
        ),
        DocumentSection(
          id: 's_conc',
          title: '5. Conclusion',
          level: 1,
          startBlockIndex: 12,
          endBlockIndex: 13,
          pageNumber: 2,
        ),
        DocumentSection(
          id: 's_ack',
          title: 'Acknowledgments',
          level: 1,
          startBlockIndex: 14,
          endBlockIndex: 15,
          pageNumber: 2,
        ),
        DocumentSection(
          id: 's_ref',
          title: 'References',
          level: 1,
          startBlockIndex: 16,
          endBlockIndex: 17,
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
          rawText: 'Utsav Siwakoti¹*, Jane Doe², Alex Chen³ · Department of Neuroscience · utsav@example.edu · ORCID 0000-0001-2345-6789',
          cleanText: 'Utsav Siwakoti, Jane Doe, Alex Chen · Department of Neuroscience · utsav@example.edu',
          pageNumber: 1,
        ),
        DocumentBlock(
          id: 'b2_stamp',
          index: 2,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'arXiv:2601.12345v1 · Received 12 Jan 2026 · DOI: 10.1000/xyz · Keywords: EEG, Sleep',
          cleanText: 'arXiv:2601.12345v1 · Received 12 Jan 2026 · DOI: 10.1000/xyz · Keywords: EEG, Sleep',
          pageNumber: 1,
        ),
        DocumentBlock(
          id: 'b3',
          index: 3,
          type: DocumentBlockType.abstractHeading,
          rawText: 'Abstract',
          cleanText: 'Abstract',
          pageNumber: 1,
          sectionId: 's_abs',
          sectionTitle: 'Abstract',
        ),
        DocumentBlock(
          id: 'b4',
          index: 4,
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
          id: 'b5',
          index: 5,
          type: DocumentBlockType.sectionHeading,
          rawText: '1. Introduction',
          cleanText: '1. Introduction',
          pageNumber: 1,
          sectionId: 's_intro',
          sectionTitle: '1. Introduction',
        ),
        DocumentBlock(
          id: 'b6',
          index: 6,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Previous research [12, 15, 18] supports self-supervised learning. Results in Fig. 1 confirm stability.',
          cleanText: 'Previous research [12, 15, 18] supports self-supervised learning. Results in Fig. 1 confirm stability.',
          pageNumber: 1,
          sectionId: 's_intro',
          sectionTitle: '1. Introduction',
        ),
        DocumentBlock(
          id: 'b7_fig',
          index: 7,
          type: DocumentBlockType.figureCaption,
          rawText: 'Fig. 1: Macro-F1 sleep staging accuracy across 5 clinical cohorts.',
          cleanText: 'Fig. 1: Macro-F1 sleep staging accuracy across 5 clinical cohorts.',
          pageNumber: 1,
          sectionId: 's_intro',
          sectionTitle: '1. Introduction',
          bounds: NormalizedRect(left: 0.1, top: 0.4, right: 0.9, bottom: 0.65),
        ),
        DocumentBlock(
          id: 'b8_tbl_cap',
          index: 8,
          type: DocumentBlockType.table,
          rawText: 'Table 1: Benchmark F1 scores across sleep datasets.',
          cleanText: 'Table 1: Benchmark F1 scores across sleep datasets.',
          pageNumber: 2,
          sectionId: 's_intro',
          sectionTitle: '1. Introduction',
          bounds: NormalizedRect(left: 0.1, top: 0.1, right: 0.9, bottom: 0.25),
        ),
        DocumentBlock(
          id: 'b9_tbl_cells',
          index: 9,
          type: DocumentBlockType.table,
          rawText: '92.4 94.1 95.8 0.91 0.89',
          cleanText: '92.4 94.1 95.8 0.91 0.89',
          pageNumber: 2,
          sectionId: 's_intro',
          sectionTitle: '1. Introduction',
        ),
        DocumentBlock(
          id: 'b10',
          index: 10,
          type: DocumentBlockType.sectionHeading,
          rawText: '4. Discussion',
          cleanText: '4. Discussion',
          pageNumber: 2,
          sectionId: 's_disc',
          sectionTitle: '4. Discussion',
        ),
        DocumentBlock(
          id: 'b11',
          index: 11,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Discussion interprets the significance of p < 0.001.',
          cleanText: 'Discussion interprets the significance of p < 0.001.',
          pageNumber: 2,
          sectionId: 's_disc',
          sectionTitle: '4. Discussion',
        ),
        DocumentBlock(
          id: 'b12',
          index: 12,
          type: DocumentBlockType.sectionHeading,
          rawText: '5. Conclusion',
          cleanText: '5. Conclusion',
          pageNumber: 2,
          sectionId: 's_conc',
          sectionTitle: '5. Conclusion',
        ),
        DocumentBlock(
          id: 'b13',
          index: 13,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Conclusion summarizes the impact across 5,000 samples.',
          cleanText: 'Conclusion summarizes the impact across 5,000 samples.',
          pageNumber: 2,
          sectionId: 's_conc',
          sectionTitle: '5. Conclusion',
        ),
        DocumentBlock(
          id: 'b14_ack_h',
          index: 14,
          type: DocumentBlockType.sectionHeading,
          rawText: 'Acknowledgments',
          cleanText: 'Acknowledgments',
          pageNumber: 2,
          sectionId: 's_ack',
          sectionTitle: 'Acknowledgments',
        ),
        DocumentBlock(
          id: 'b15_ack_b',
          index: 15,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'This grant was funded by NIH award R01-12345.',
          cleanText: 'This grant was funded by NIH award R01-12345.',
          pageNumber: 2,
          sectionId: 's_ack',
          sectionTitle: 'Acknowledgments',
        ),
        DocumentBlock(
          id: 'b16',
          index: 16,
          type: DocumentBlockType.referencesHeading,
          rawText: 'References',
          cleanText: 'References',
          pageNumber: 3,
          sectionId: 's_ref',
          sectionTitle: 'References',
        ),
        DocumentBlock(
          id: 'b17',
          index: 17,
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

    test('Page 1 Chunk 0 is strictly "<Title>. By <First Author> et al." with zero extra authors, emails, ORCIDs, arXiv stamps, raw table cells, or Acknowledgments/References', () {
      final segments = pipeline.buildQueue(
        document: sampleDoc,
        settings: const NarrationSettings(researchPaperMode: true),
      );

      // Mandatory Chunk 0 format
      expect(
        segments[0].displayText,
        'Foundation Models for Sleep EEG. By Utsav Siwakoti et al.',
      );
      expect(
        segments[0].spokenText,
        'Foundation Models for Sleep E E G. By Utsav Siwakoti et al',
      );
      // Chunk 1 jumps straight to Abstract — zero front matter leaked!
      expect(segments[1].displayText, 'Abstract');

      final allDisplay = segments.map((s) => s.displayText).join('\n');
      final allSpoken = segments.map((s) => s.spokenText).join('\n');

      // Zero front-matter clutter
      expect(allDisplay, isNot(contains('Jane Doe')));
      expect(allDisplay, isNot(contains('Alex Chen')));
      expect(allDisplay, isNot(contains('utsav@example.edu')));
      expect(allDisplay, isNot(contains('ORCID')));
      expect(allDisplay, isNot(contains('arXiv:2601')));
      expect(allDisplay, isNot(contains('DOI:')));
      expect(allDisplay, isNot(contains('Keywords:')));
      // Zero raw table cells
      expect(allSpoken, isNot(contains('92.4 94.1')));
      // Zero Acknowledgments or References by default
      expect(allDisplay, isNot(contains('NIH award')));
      expect(allDisplay, isNot(contains('Sleep Journal')));
      // Scientific prose, Discussion, and Conclusion preserved
      expect(allSpoken, contains('ninety-four point five percent accuracy'));
      expect(allSpoken, contains('Discussion interprets'));
      expect(allSpoken, contains('Conclusion summarizes'));

      // Figure & Table summaries carry bounding boxes and highlight flag
      final figSeg = segments.firstWhere((s) => s.blockId == 'b7_fig');
      expect(figSeg.isFigureOrTableHighlight, isTrue);
      expect(figSeg.bounds, isNotNull);
      expect(figSeg.displayText, contains('Figure 1 illustrates'));

      final tblSeg = segments.firstWhere((s) => s.blockId == 'b8_tbl_cap');
      expect(tblSeg.isFigureOrTableHighlight, isTrue);
      expect(tblSeg.bounds, isNotNull);
      expect(tblSeg.displayText, contains('Table 1 summarizes'));

      // Toggleable trailing boilerplate sections
      final withAck = pipeline.buildQueue(
        document: sampleDoc,
        settings: const NarrationSettings(
          researchPaperMode: true,
          skipTrailingBoilerplateSections: false,
        ),
      );
      expect(
        withAck.map((s) => s.displayText).join('\n'),
        contains('NIH award'),
      );
    });

    test('omits "et al." for single-author paper and jumps to first section when Abstract is absent', () {
      final singleAuthorDoc = ParsedDocument(
        paperId: 'single_auth',
        detectedTitle: 'On Polonium and Radium',
        detectedAuthors: const ['Marie Curie¹'],
        sections: const [],
        blocks: const [
          DocumentBlock(
            id: 't0',
            index: 0,
            type: DocumentBlockType.title,
            rawText: 'On Polonium and Radium',
            cleanText: 'On Polonium and Radium',
            pageNumber: 1,
          ),
          DocumentBlock(
            id: 'm1',
            index: 1,
            type: DocumentBlockType.authorsMetadata,
            rawText: 'Marie Curie · Sorbonne University · curie@example.edu',
            cleanText: 'Marie Curie · Sorbonne University · curie@example.edu',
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
            rawText:
                'Pitchblende exhibits stronger radioactivity than uranium.',
            cleanText:
                'Pitchblende exhibits stronger radioactivity than uranium.',
            pageNumber: 1,
          ),
        ],
        parsedAt: DateTime(2026),
      );

      final segs = pipeline.buildQueue(
        document: singleAuthorDoc,
        settings: const NarrationSettings(researchPaperMode: true),
      );
      expect(segs[0].displayText, 'On Polonium and Radium. By Marie Curie.');
      expect(segs[0].displayText, isNot(contains('et al.')));
      expect(segs[1].displayText, '1. Introduction');
    });

    test('Platform-aware SmartNarrationProvider (Desktop Ollama Qwen3 & Android AICore -> LAN Ollama -> Deterministic fallback)', () async {
      final segments = pipeline.buildQueue(
        document: sampleDoc,
        settings: const NarrationSettings(enableAiSmartReading: true),
      );
      final figSeg = segments.firstWhere((s) => s.blockId == 'b7_fig');

      // 1. Desktop Ollama (qwen3:8b) strips <think> blocks and summarizes figure
      final okOllamaClient = MockClient((req) async {
        if (req.url.path == '/api/generate') {
          return http.Response(
            jsonEncode({
              'response': '<think>internal reasoning</think>Figure 1 shows consistent sleep staging accuracy across five clinical cohorts.',
            }),
            200,
          );
        }
        if (req.url.path == '/api/tags') {
          return http.Response(
            jsonEncode({
              'models': [
                {'name': 'qwen3:8b'},
              ],
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });
      final desktopProvider = CascadingSmartNarrationProvider.forPlatform(
        settings: const NarrationSettings(
          enableAiSmartReading: true,
          ollamaModel: 'qwen3:8b',
        ),
        ollamaService: OllamaAiService(httpClient: okOllamaClient),
        mlKitService: AndroidMlKitGenAiService(),
        isAndroidOverride: false,
      );
      expect(await desktopProvider.isReady(), isTrue);
      final enriched = await pipeline.enrichSegmentWithProvider(
        segment: figSeg,
        settings: const NarrationSettings(enableAiSmartReading: true),
        provider: desktopProvider,
      );
      expect(enriched.isAiSummarized, isTrue);
      expect(enriched.displayText, isNot(contains('<think>')));
      expect(enriched.displayText, contains('consistent sleep staging'));

      // 2. Desktop offline Ollama -> falls back cleanly to Deterministic Sanitizer
      final offlineClient = MockClient(
        (_) async => http.Response('error', 503),
      );
      final offlineDesktop = CascadingSmartNarrationProvider.forPlatform(
        settings: const NarrationSettings(enableAiSmartReading: true),
        ollamaService: OllamaAiService(httpClient: offlineClient),
        mlKitService: AndroidMlKitGenAiService(),
        isAndroidOverride: false,
      );
      final fallback = await pipeline.enrichSegmentWithProvider(
        segment: figSeg,
        settings: const NarrationSettings(enableAiSmartReading: true),
        provider: offlineDesktop,
      );
      expect(fallback.isAiSummarized, isFalse);
      expect(fallback.displayText, figSeg.displayText);

      // 3. Android cascade: AICore throws BUSY -> LiteRT-LM (Gemma 3 1B) succeeds;
      //    if LiteRT-LM also unavailable -> LAN Ollama -> Deterministic Sanitizer,
      //    plus explicit AI diagnostic status reporting!
      final busyAiCore = _StubSmartProvider(
        providerName: 'Android AICore (Gemini Nano)',
        throwBusy: true,
      );
      final liteRtGemma3 = _StubSmartProvider(
        providerName: 'LiteRT-LM Gemma 3 1B (XNNPACK CPU)',
        summaryResult:
            'Figure 1 shows Gemma 3 LiteRT-LM summary for Tab S10 FE.',
      );
      final androidCascadeWithLiteRt = CascadingSmartNarrationProvider(
        providers: [busyAiCore, liteRtGemma3],
      );
      final diagReady = await androidCascadeWithLiteRt.diagnose();
      expect(diagReady.isAiActive, isTrue);
      expect(diagReady.statusLabel, contains('LiteRT-LM Gemma 3 1B'));

      final liteRtResult = await androidCascadeWithLiteRt
          .summarizeFigureOrTable(
            isTable: false,
            sanitizedCaption: figSeg.rawCaptionForAi!,
            surroundingContext: '',
          );
      expect(liteRtResult.wasAiEnhanced, isTrue);
      expect(liteRtResult.providerUsed, contains('LiteRT-LM Gemma 3 1B'));

      // Both AICore and LiteRT-LM unavailable -> deterministic sanitizer never blocks & diagnostic is explicit
      final androidDeterministicFallback = CascadingSmartNarrationProvider(
        providers: [busyAiCore],
      );
      final diagFallback = await androidDeterministicFallback.diagnose();
      expect(diagFallback.isAiActive, isFalse);
      expect(diagFallback.statusLabel, contains('Deterministic Sanitizer'));
      expect(diagFallback.details, contains('Android AICore'));

      final detResult = await androidDeterministicFallback
          .summarizeFigureOrTable(
            isTable: false,
            sanitizedCaption: figSeg.rawCaptionForAi!,
            surroundingContext: '',
          );
      expect(detResult.wasAiEnhanced, isFalse);
      expect(detResult.providerUsed, 'Deterministic Sanitizer');
      expect(detResult.text, figSeg.rawCaptionForAi);
    });

    test('preserves exact per-sentence PDF line bounding boxes after hyphen rejoining and citation stripping', () {
      const line1Text = 'Transformer models excel at sleep staging [12].';
      const line2Text = 'Second sentence spans lower coordinates [14, 15].';
      const fullParagraph = '$line1Text $line2Text';

      final docWithLines = ParsedDocument(
        paperId: 'bbox_doc',
        detectedTitle: 'Bounding Box Alignment Study',
        detectedAuthors: const ['Utsav Siwakoti'],
        sections: const [],
        blocks: const [
          DocumentBlock(
            id: 'b0',
            index: 0,
            type: DocumentBlockType.title,
            rawText: 'Bounding Box Alignment Study',
            cleanText: 'Bounding Box Alignment Study',
            pageNumber: 1,
            bounds: NormalizedRect(
              left: 0.1,
              top: 0.05,
              right: 0.9,
              bottom: 0.1,
            ),
          ),
          DocumentBlock(
            id: 'b1',
            index: 1,
            type: DocumentBlockType.bodyParagraph,
            rawText: fullParagraph,
            cleanText: fullParagraph,
            pageNumber: 1,
            bounds: NormalizedRect(
              left: 0.08,
              top: 0.20,
              right: 0.48,
              bottom: 0.30,
            ),
            lineRects: [
              TextLineRect(
                pageNumber: 1,
                bounds: NormalizedRect(
                  left: 0.08,
                  top: 0.20,
                  right: 0.48,
                  bottom: 0.23,
                ),
                startOffset: 0,
                endOffset: 47,
                text: line1Text,
              ),
              TextLineRect(
                pageNumber: 1,
                bounds: NormalizedRect(
                  left: 0.08,
                  top: 0.26,
                  right: 0.48,
                  bottom: 0.29,
                ),
                startOffset: 48,
                endOffset: 97,
                text: line2Text,
              ),
            ],
          ),
        ],
        parsedAt: DateTime(2026),
      );

      final segs = pipeline.buildQueue(
        document: docWithLines,
        settings: const NarrationSettings(researchPaperMode: true),
      );
      // Chunk 0 (Title. By Utsav Siwakoti.) + Sentence 1 + Sentence 2
      expect(segs.length, 3);
      expect(segs[1].displayText, 'Transformer models excel at sleep staging.');
      expect(segs[1].bounds!.top, closeTo(0.20, 0.001));
      expect(segs[1].bounds!.bottom, closeTo(0.23, 0.001));

      expect(segs[2].displayText, 'Second sentence spans lower coordinates.');
      expect(segs[2].bounds!.top, closeTo(0.26, 0.001));
      expect(segs[2].bounds!.bottom, closeTo(0.29, 0.001));
    });
  });
}
