import '../core/models/app_settings.dart';
import '../core/models/parsed_document.dart';
import '../core/models/reading_rules.dart';
import 'narration_pipeline.dart';
import 'section_splitter.dart';
import 'sentence_splitter.dart';

/// Builds the strict **4-part Summary Mode** spoken briefing:
/// 1. Header (verbatim, instant): `<Title>. By <First Author> et al.`
/// 2. Abstract (cleaned, instant): Complete cleaned Abstract via Kokoro.
/// 3. Results Summary (AI / extractive fallback): 3–4 plain-English sentences.
/// 4. Discussion & Conclusion Summary (AI / extractive fallback): 2–3 sentences.
///
/// Uses [DeterministicSectionSplitter] FIRST so Summary Mode NEVER stops after
/// reading just the title—even when a paper omits an explicit Abstract heading.
class SummaryModeBuilder {
  const SummaryModeBuilder({
    this.pipeline = const NarrationPipeline(),
    this.splitter = const SentenceSplitter(),
    this.sectionSplitter = const DeterministicSectionSplitter(),
  });

  final NarrationPipeline pipeline;
  final SentenceSplitter splitter;
  final DeterministicSectionSplitter sectionSplitter;

  List<NarrationSegment> build({
    required ParsedDocument document,
    required NarrationSettings settings,
  }) {
    final sections = sectionSplitter.split(document);
    final segments = <NarrationSegment>[];

    // Part 1: Header (Title + First Author et al., verbatim, instant)
    final header = sections.headerText;
    if (header.isNotEmpty) {
      segments.add(
        NarrationSegment(
          segmentIndex: segments.length,
          blockId: sections.titleBlock?.id ?? 'summary-title',
          blockIndex: sections.titleBlock?.index ?? 0,
          blockType: DocumentBlockType.title,
          pageNumber: sections.titleBlock?.pageNumber ?? 1,
          displayText: header,
          spokenText: pipeline.prepareSpokenText(
            header,
            blockType: DocumentBlockType.title,
            settings: settings,
          ),
          pauseAfterMs: settings.sectionPauseMs,
          sectionTitle: 'Title',
          bounds: sections.titleBlock?.bounds,
          modeRole: 'summary_title',
        ),
      );
    }

    // Part 2: Complete Cleaned Abstract (verbatim, instant)
    if (sections.abstractText.isNotEmpty) {
      final anchor = sections.abstractBlock ?? sections.titleBlock;
      segments.add(
        _makeHeading(
          segments.length,
          'Abstract',
          anchor?.pageNumber ?? 1,
          anchor?.index ?? 1,
          settings,
          'summary_heading',
        ),
      );
      for (final sent in splitter.split(sections.abstractText)) {
        final cleaned = DeterministicSectionSplitter.scrubPodcastJunk(sent);
        if (cleaned.isEmpty) continue;
        segments.add(
          NarrationSegment(
            segmentIndex: segments.length,
            blockId: anchor?.id ?? 'summary-abstract',
            blockIndex: anchor?.index ?? 1,
            blockType: DocumentBlockType.abstractBody,
            pageNumber: anchor?.pageNumber ?? 1,
            displayText: cleaned,
            spokenText: pipeline.prepareSpokenText(
              cleaned,
              blockType: DocumentBlockType.abstractBody,
              settings: settings,
            ),
            pauseAfterMs: settings.sentencePauseMs,
            sectionTitle: 'Abstract',
            bounds: anchor?.bounds,
            modeRole: 'summary_abstract',
          ),
        );
      }
    }

    // Part 3: Results Summary (3–4 plain-English sentences, max 1–2 headline numbers)
    final resultsSource = sections.resultsText.isNotEmpty
        ? sections.resultsText
        : sections.abstractText;
    if (resultsSource.isNotEmpty) {
      final anchor = sections.resultsBlock ?? sections.abstractBlock;
      final fallback = _pickKeySentences(
        resultsSource,
        maxCount: 4,
        preferNumbers: true,
      );
      segments.add(
        _makeHeading(
          segments.length,
          'Results Summary',
          anchor?.pageNumber ?? 1,
          anchor?.index ?? 2,
          settings,
          'summary_heading',
        ),
      );
      segments.add(
        NarrationSegment(
          segmentIndex: segments.length,
          blockId: anchor?.id ?? 'summary-results',
          blockIndex: anchor?.index ?? 2,
          blockType: DocumentBlockType.bodyParagraph,
          pageNumber: anchor?.pageNumber ?? 1,
          displayText: fallback,
          spokenText: pipeline.prepareSpokenText(
            fallback,
            blockType: DocumentBlockType.bodyParagraph,
            settings: settings,
          ),
          pauseAfterMs: settings.sectionPauseMs,
          sectionTitle: 'Results Summary',
          bounds: anchor?.bounds,
          modeRole: 'summary_results',
          sourceTextForFactCheck: resultsSource.length > 2600
              ? resultsSource.substring(0, 2600)
              : resultsSource,
          summaryBudgetHint: '3-4|key results in plain English, at most 1-2 headline numbers spoken naturally (e.g., 7 to 10 percent), no citations, table cells, or raw symbols',
        ),
      );
    }

    // Part 4: Discussion & Conclusion Summary (2–3 natural spoken sentences)
    final discussionSource = sections.discussionText.isNotEmpty
        ? sections.discussionText
        : (sections.introductionText.isNotEmpty
              ? sections.introductionText
              : sections.abstractText);
    if (discussionSource.isNotEmpty) {
      final anchor =
          sections.discussionBlock ??
          sections.introductionBlock ??
          sections.abstractBlock;
      final fallback = _pickKeySentences(discussionSource, maxCount: 3);
      segments.add(
        _makeHeading(
          segments.length,
          'Discussion & Conclusion',
          anchor?.pageNumber ?? 1,
          anchor?.index ?? 3,
          settings,
          'summary_heading',
        ),
      );
      segments.add(
        NarrationSegment(
          segmentIndex: segments.length,
          blockId: anchor?.id ?? 'summary-discussion',
          blockIndex: anchor?.index ?? 3,
          blockType: DocumentBlockType.bodyParagraph,
          pageNumber: anchor?.pageNumber ?? 1,
          displayText: fallback,
          spokenText: pipeline.prepareSpokenText(
            fallback,
            blockType: DocumentBlockType.bodyParagraph,
            settings: settings,
          ),
          pauseAfterMs: settings.sectionPauseMs,
          sectionTitle: 'Discussion & Conclusion',
          bounds: anchor?.bounds,
          modeRole: 'summary_discussion',
          sourceTextForFactCheck: discussionSource.length > 2600
              ? discussionSource.substring(0, 2600)
              : discussionSource,
          summaryBudgetHint:
              '2-3|what the findings mean and any stated limitations',
        ),
      );
    }

    return segments;
  }

  NarrationSegment _makeHeading(
    int index,
    String title,
    int pageNumber,
    int blockIndex,
    NarrationSettings settings,
    String role,
  ) {
    return NarrationSegment(
      segmentIndex: index,
      blockId: '$role-$index',
      blockIndex: blockIndex,
      blockType: DocumentBlockType.sectionHeading,
      pageNumber: pageNumber,
      displayText: title,
      spokenText: pipeline.prepareSpokenText(
        title,
        blockType: DocumentBlockType.sectionHeading,
        settings: settings,
      ),
      pauseAfterMs: settings.paragraphPauseMs,
      sectionTitle: title,
      modeRole: role,
    );
  }

  String _pickKeySentences(
    String text, {
    required int maxCount,
    bool preferNumbers = false,
  }) {
    final sents = splitter
        .split(text)
        .map(DeterministicSectionSplitter.scrubPodcastJunk)
        .where((s) => s.length >= 15)
        .toList();
    if (sents.isEmpty) {
      return DeterministicSectionSplitter.scrubPodcastJunk(text);
    }
    if (sents.length <= maxCount) return sents.join(' ');
    if (!preferNumbers) {
      return [...sents.take(maxCount - 1), sents.last].join(' ');
    }
    final scored = <(int idx, String text, int score)>[];
    for (var i = 0; i < sents.length; i++) {
      final numHits = RegExp(r'\d+(?:\.\d+)?%?').allMatches(sents[i]).length;
      final kw = RegExp(
        r'\b(?:significant|outperform|improv|achiev|result|found|increas|decreas|reduc)\w*\b',
        caseSensitive: false,
      ).hasMatch(sents[i]);
      scored.add((i, sents[i], (numHits > 0 ? 2 : 0) + (kw ? 2 : 0)));
    }
    scored.sort((a, b) => b.$3.compareTo(a.$3));
    final chosen = scored.take(maxCount).toList()
      ..sort((a, b) => a.$1.compareTo(b.$1));
    return chosen.map((e) => e.$2).join(' ');
  }
}

/// Builds a concise, paper-aware **6-Segment Summarized Podcast Episode**
/// (NEVER dumps raw full-paper pages, tables, equations, or citations):
/// 1. Opening Hook (2–3 sentences)
/// 2. The Context (from `introduction`, 2–3 sentences)
/// 3. The Approach (from `methods`, 2–3 sentences)
/// 4. Key Findings (from `results`, 3–4 sentences, max 1–2 headline numbers)
/// 5. Big Picture & Caveats (from `discussion`, 2–3 sentences)
/// 6. Quick Wrap-Up (1–2 sentences)
class PodcastModeBuilder {
  const PodcastModeBuilder({
    this.pipeline = const NarrationPipeline(),
    this.splitter = const SentenceSplitter(),
    this.sectionSplitter = const DeterministicSectionSplitter(),
  });

  final NarrationPipeline pipeline;
  final SentenceSplitter splitter;
  final DeterministicSectionSplitter sectionSplitter;

  static const String hostAVoiceId = 'kokoro-af-heart';
  static const String hostBVoiceId = 'kokoro-am-michael';

  List<NarrationSegment> build({
    required ParsedDocument document,
    required NarrationSettings settings,
  }) {
    final s = sectionSplitter.split(document);
    final twoHost =
        settings.readingRules.podcastHostMode == PodcastHostMode.twoHost;
    String voiceFor(int idx) =>
        twoHost ? (idx.isEven ? hostAVoiceId : hostBVoiceId) : hostAVoiceId;

    String distill(String src, int maxSents, String fallback) {
      final clean = DeterministicSectionSplitter.scrubPodcastJunk(src);
      if (clean.isEmpty) return fallback;
      final list = splitter
          .split(clean)
          .where((x) => x.length >= 18)
          .take(maxSents)
          .toList();
      return list.isEmpty ? fallback : list.join(' ');
    }

    final header = s.headerText.isEmpty ? 'this research paper.' : s.headerText;
    final coreQ = distill(
      s.abstractText,
      1,
      'This study explores an important open question in the field.',
    );

    final episodeSpecs =
        <(String role, String title, String fallback, String src, int page)>[
          (
            'podcast_hook',
            '1. Opening Hook',
            'Welcome to your research podcast. Today we are looking at $header $coreQ',
            s.abstractText,
            s.titleBlock?.pageNumber ?? 1,
          ),
          (
            'podcast_context',
            '2. The Context',
            distill(
              s.introductionText.isNotEmpty
                  ? s.introductionText
                  : s.abstractText,
              2,
              'Let us start with why this question matters for researchers and practitioners.',
            ),
            s.introductionText.isNotEmpty ? s.introductionText : s.abstractText,
            s.introductionBlock?.pageNumber ?? 1,
          ),
          (
            'podcast_approach',
            '3. The Approach',
            distill(
              s.methodsText.isNotEmpty ? s.methodsText : s.abstractText,
              2,
              'The authors designed a focused evaluation to test their approach cleanly.',
            ),
            s.methodsText.isNotEmpty ? s.methodsText : s.abstractText,
            s.methodsBlock?.pageNumber ?? 2,
          ),
          (
            'podcast_findings',
            '4. Key Findings',
            distill(
              s.resultsText.isNotEmpty ? s.resultsText : s.abstractText,
              3,
              'Here is what the study discovered when comparing against baseline methods.',
            ),
            s.resultsText.isNotEmpty ? s.resultsText : s.abstractText,
            s.resultsBlock?.pageNumber ?? 2,
          ),
          (
            'podcast_takeaways',
            '5. Big Picture & Caveats',
            distill(
              s.discussionText.isNotEmpty ? s.discussionText : s.abstractText,
              2,
              'These findings highlight promising directions while noting practical limitations.',
            ),
            s.discussionText.isNotEmpty ? s.discussionText : s.abstractText,
            s.discussionBlock?.pageNumber ?? 3,
          ),
          (
            'podcast_wrap',
            '6. Quick Wrap-Up',
            'To wrap up $header ${distill(s.discussionText.isNotEmpty ? s.discussionText : s.abstractText, 1, 'Thanks for listening.')}',
            s.discussionText.isNotEmpty ? s.discussionText : s.abstractText,
            s.discussionBlock?.pageNumber ?? 1,
          ),
        ];

    final segments = <NarrationSegment>[];
    for (var i = 0; i < episodeSpecs.length; i++) {
      final (role, title, fallback, src, page) = episodeSpecs[i];
      final cleanText = DeterministicSectionSplitter.scrubPodcastJunk(fallback);
      segments.add(
        NarrationSegment(
          segmentIndex: segments.length,
          blockId: role,
          blockIndex: i,
          blockType: DocumentBlockType.bodyParagraph,
          pageNumber: page,
          displayText: '$title — $cleanText',
          spokenText: pipeline.prepareSpokenText(
            cleanText,
            blockType: DocumentBlockType.bodyParagraph,
            settings: settings,
          ),
          pauseAfterMs: settings.sectionPauseMs,
          sectionTitle: title,
          modeRole: 'podcast_paragraph',
          sourceTextForFactCheck: DeterministicSectionSplitter.scrubPodcastJunk(
            src,
          ),
          voiceIdOverride: voiceFor(i),
        ),
      );
    }

    return segments;
  }
}
