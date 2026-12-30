import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/ai_engine/local_gguf_llm_service.dart';
import 'package:research_reader/ai_engine/local_rag_qa.dart';
import 'package:research_reader/ai_engine/numeric_verifier.dart';
import 'package:research_reader/core/models/app_settings.dart';
import 'package:research_reader/core/models/parsed_document.dart';
import 'package:research_reader/core/models/reading_rules.dart';
import 'package:research_reader/reading_engine/listening_modes.dart';
import 'package:research_reader/reading_engine/narration_pipeline.dart';

ParsedDocument _samplePaper() {
  DocumentBlock block(
    int i,
    DocumentBlockType t,
    String text, {
    int page = 1,
    String? sectionTitle,
  }) => DocumentBlock(
    id: 'b$i',
    index: i,
    type: t,
    rawText: text,
    cleanText: text,
    pageNumber: page,
    sectionTitle: sectionTitle,
    bounds: const NormalizedRect(left: 0.1, top: 0.1, right: 0.9, bottom: 0.2),
  );

  return ParsedDocument(
    paperId: 'p32',
    detectedTitle: 'Adaptive Sleep Foundation Models',
    detectedAuthors: const ['Utsav Siwakoti', 'Jane Doe'],
    sections: const [],
    blocks: [
      block(0, DocumentBlockType.title, 'Adaptive Sleep Foundation Models'),
      block(1, DocumentBlockType.abstractHeading, 'Abstract'),
      block(
        2,
        DocumentBlockType.abstractBody,
        'We trained a sleep model that improved F1 accuracy by 7–10% across 1,250 patients.',
        sectionTitle: 'Abstract',
      ),
      block(3, DocumentBlockType.sectionHeading, '1. Introduction'),
      block(
        4,
        DocumentBlockType.bodyParagraph,
        'Sleep staging remains labor intensive in clinical labs. Our goal is to automate staging reliably.',
        sectionTitle: 'Introduction',
      ),
      block(5, DocumentBlockType.sectionHeading, '2. Methods'),
      block(
        6,
        DocumentBlockType.bodyParagraph,
        'We used five-fold cross validation with 30 second epochs.',
        page: 2,
        sectionTitle: 'Methods',
      ),
      block(7, DocumentBlockType.sectionHeading, '3. Results'),
      block(
        8,
        DocumentBlockType.bodyParagraph,
        'Our model achieved 94.2% sensitivity and reduced error rate by 12.5% compared to baseline.',
        page: 3,
        sectionTitle: 'Results',
      ),
      block(9, DocumentBlockType.sectionHeading, '4. Discussion'),
      block(
        10,
        DocumentBlockType.bodyParagraph,
        'The approach generalizes across hospitals. A limitation is fewer pediatric recordings.',
        page: 4,
        sectionTitle: 'Discussion',
      ),
      block(11, DocumentBlockType.referencesHeading, 'References'),
      block(12, DocumentBlockType.referenceEntry, '[1] Doe et al., 2023.'),
    ],
    parsedAt: DateTime(2026, 12, 30),
  );
}

void main() {
  test(
    'Summary Mode builds 5-part briefing starting with Title and Abstract',
    () {
      final doc = _samplePaper();
      final segments = const SummaryModeBuilder().build(
        document: doc,
        settings: const NarrationSettings(listeningMode: ListeningMode.summary),
      );
      final roles = segments.map((s) => s.modeRole).toList();
      expect(roles, contains('summary_title'));
      expect(roles, contains('summary_abstract'));
      expect(roles, contains('summary_intro'));
      expect(roles, contains('summary_results'));
      expect(roles, contains('summary_discussion'));

      expect(
        segments.first.displayText,
        'Adaptive Sleep Foundation Models. By Utsav Siwakoti et al.',
      );
      final resultsSeg = segments.firstWhere(
        (s) => s.modeRole == 'summary_results',
      );
      expect(resultsSeg.displayText, contains('94.2%'));
      expect(resultsSeg.pageNumber, 3);
      expect(resultsSeg.sourceTextForFactCheck, isNotNull);
    },
  );

  test(
    'Podcast Mode streams paragraph-by-paragraph with Single & Two-Host voices',
    () {
      final doc = _samplePaper();
      final single = const PodcastModeBuilder().build(
        document: doc,
        settings: NarrationSettings(
          listeningMode: ListeningMode.podcast,
          readingRules: ReadingRules.podcast(),
        ),
      );
      expect(
        single.every((s) => s.voiceIdOverride == 'kokoro-af-heart'),
        isTrue,
      );

      final twoHost = const PodcastModeBuilder().build(
        document: doc,
        settings: NarrationSettings(
          listeningMode: ListeningMode.podcast,
          readingRules: ReadingRules.podcast().copyWith(
            podcastHostMode: PodcastHostMode.twoHost,
          ),
        ),
      );
      final voices = twoHost.map((s) => s.voiceIdOverride).toSet();
      expect(voices, containsAll(['kokoro-af-heart', 'kokoro-am-michael']));
    },
  );

  test('Grounded Q&A BM25 retrieves relevant chunks, uses temp 0.0 + <source>, and rejects hallucinated numbers', () async {
    final index = LocalBm25Index()..indexDocument(_samplePaper());
    final qa = GroundedQaService();
    double? seenTemp;
    String? seenPrompt;
    final streamed = <String>[];

    final answer = await qa.ask(
      question: 'What sensitivity did the model achieve?',
      index: index,
      providerName: 'Test LLM',
      generate: ({required prompt, required temperature, cancelToken}) async {
        seenPrompt = prompt;
        seenTemp = temperature;
        // Fabricates 99.9% which is NOT in <source>
        return 'The model achieved 99.9% sensitivity across cohorts.';
      },
      onSentence: streamed.add,
    );

    expect(seenTemp, 0.0);
    expect(seenPrompt, contains('<source>'));
    expect(seenPrompt, contains('The source does not specify that.'));
    expect(answer.isVerified, isFalse);
    expect(answer.unverifiedNumbers, contains('99.9%'));
    expect(answer.answer, isNot(contains('99.9%')));
    expect(answer.answer, contains('94.2%'));
    expect(answer.citations, isNotEmpty);
    expect(answer.citations.first.pageIndex, 3);
    expect(streamed, isNotEmpty);
  });

  test('NumericVerifier allows range percentages and strips only unverified sentences', () {
    const verifier = NumericVerifier();
    final res = verifier.verify(
      candidate: 'The model improved accuracy by 7 to 10 percent. It also saved 88 hours.',
      source: 'Improved accuracy by 7–10% across 1,250 patients.',
      fallbackText: 'Fallback.',
    );
    expect(res.isValid, isFalse);
    expect(res.unverifiedNumbers, contains('88'));
    expect(res.verifiedText, contains('7 to 10 percent'));
    expect(res.verifiedText, isNot(contains('88')));
  });

  test(
    'Reading Rules presets and per-section Skip behavior round-trip JSON',
    () {
      final full = ReadingRules.fullPaper();
      expect(full.readTitle, isTrue);
      expect(full.readFirstAuthorEtAl, isTrue);
      expect(full.readFullAuthorList, isFalse);
      expect(full.readAffiliationsEmailsDois, isFalse);
      expect(full.readFootnotes, isFalse);
      expect(full.readInlineAndSuperscriptCitations, isFalse);
      expect(full.strictFactCheckNumbers, isTrue);

      final brief = ReadingRules.quickBrief();
      expect(brief.ruleForKey('methods'), SectionRule.skip);
      expect(brief.ruleForKey('results'), SectionRule.summarize);

      final decoded = ReadingRules.fromJson(brief.toJson());
      expect(decoded.ruleForKey('methods'), SectionRule.skip);
      expect(decoded.figureRule, FigureRule.aiSummary);

      final queue = const NarrationPipeline().buildQueue(
        document: _samplePaper(),
        settings: NarrationSettings(readingRules: brief),
      );
      expect(
        queue.map((s) => s.displayText).join(' '),
        isNot(contains('five-fold cross validation')),
      );
      expect(
        queue.map((s) => s.displayText).join(' '),
        contains('94.2% sensitivity'),
      );
    },
  );

  test('Dual GGUF metadata includes Qwen2.5-1.5B and tiny Llama-3.2-1B', () {
    expect(LocalGgufLlmService.defaultModelFileName, contains('qwen2.5-1.5b'));
    expect(LocalGgufLlmService.llama32ModelFileName, contains('Llama-3.2-1B'));
    expect(LocalGgufLlmService.estimatedLlama32SizeGb, lessThan(0.9));
  });
}
