import '../core/models/app_settings.dart';
import '../core/models/parsed_document.dart';
import '../core/models/reading_rules.dart';
import 'narration_pipeline.dart';
import 'sentence_splitter.dart';

/// Builds the 5-part **Summary Mode** spoken briefing:
/// 1. Title + First Author *et al.* (immediate)
/// 2. Abstract (immediate)
/// 3. Introduction summary (2–3 sentences: problem & goal)
/// 4. Results summary (3–4 sentences: key findings + exact numbers)
/// 5. Discussion / Conclusion summary (2–3 sentences: main takeaway + limitations)
///
/// Parts 1 & 2 start speaking immediately via Kokoro while parts 3, 4, and 5
/// are summarized asynchronously ahead in the playback queue using local AI +
/// deterministic numeric fact-checking (zero upfront lag!).
class SummaryModeBuilder {
  const SummaryModeBuilder({
    this.pipeline = const NarrationPipeline(),
    this.splitter = const SentenceSplitter(),
  });

  final NarrationPipeline pipeline;
  final SentenceSplitter splitter;

  List<NarrationSegment> build({
    required ParsedDocument document,
    required NarrationSettings settings,
  }) {
    final segments = <NarrationSegment>[];

    // Part 1: Title + First Author et al.
    final titleBlock = document.blocks
        .where((b) => b.type == DocumentBlockType.title)
        .firstOrNull;
    final titleText = titleBlock != null
        ? pipeline.prepareDisplayText(
            titleBlock.effectiveText,
            blockType: DocumentBlockType.title,
            settings: settings,
          )
        : document.detectedTitle;
    final chunk0 = NarrationPipeline.formatTitleAndAuthorChunk(
      title: titleText,
      authors: document.detectedAuthors,
    );
    if (chunk0.isNotEmpty) {
      segments.add(
        NarrationSegment(
          segmentIndex: segments.length,
          blockId: titleBlock?.id ?? 'summary-title',
          blockIndex: titleBlock?.index ?? 0,
          blockType: DocumentBlockType.title,
          pageNumber: titleBlock?.pageNumber ?? 1,
          displayText: chunk0,
          spokenText: pipeline.prepareSpokenText(
            chunk0,
            blockType: DocumentBlockType.title,
            settings: settings,
          ),
          pauseAfterMs: settings.sectionPauseMs,
          sectionTitle: 'Title',
          bounds: titleBlock?.bounds,
          modeRole: 'summary_title',
        ),
      );
    }

    // Group body blocks by canonical section key
    final buckets = <String, List<DocumentBlock>>{
      'abstract': [],
      'introduction': [],
      'results': [],
      'discussion': [],
      'conclusion': [],
    };
    String? currentKey;
    for (final block in document.blocks) {
      if (block.muted) continue;
      if (block.type == DocumentBlockType.abstractHeading ||
          block.type == DocumentBlockType.abstractBody) {
        currentKey = 'abstract';
        if (block.type == DocumentBlockType.abstractBody) {
          buckets['abstract']!.add(block);
        }
        continue;
      }
      if (block.type == DocumentBlockType.referencesHeading ||
          block.type == DocumentBlockType.referenceEntry) {
        break;
      }
      if (block.isHeading) {
        final key = ReadingRules.classifySectionKey(block.effectiveText);
        if (key != null) {
          currentKey = key;
        }
        continue;
      }
      if (block.type == DocumentBlockType.bodyParagraph &&
          currentKey != null &&
          buckets.containsKey(currentKey)) {
        buckets[currentKey]!.add(block);
      }
    }

    // Part 2: Abstract (spoken immediately without waiting on LLM)
    final absBlocks = buckets['abstract']!;
    if (absBlocks.isNotEmpty) {
      final absText = absBlocks
          .map(
            (b) => pipeline.prepareDisplayText(
              b.effectiveText,
              blockType: DocumentBlockType.abstractBody,
              settings: settings,
            ),
          )
          .where((s) => s.isNotEmpty)
          .join(' ');
      if (absText.isNotEmpty) {
        segments.add(
          _makeSummaryHeading(
            segments.length,
            'Abstract',
            absBlocks.first,
            settings,
          ),
        );
        for (final sent in splitter.split(absText)) {
          segments.add(
            NarrationSegment(
              segmentIndex: segments.length,
              blockId: absBlocks.first.id,
              blockIndex: absBlocks.first.index,
              blockType: DocumentBlockType.abstractBody,
              pageNumber: absBlocks.first.pageNumber,
              displayText: sent,
              spokenText: pipeline.prepareSpokenText(
                sent,
                blockType: DocumentBlockType.abstractBody,
                settings: settings,
              ),
              pauseAfterMs: settings.sentencePauseMs,
              sectionTitle: 'Abstract',
              bounds: absBlocks.first.bounds,
              modeRole: 'summary_abstract',
            ),
          );
        }
      }
    }

    // Parts 3, 4, 5: Introduction, Results, Discussion / Conclusion
    final specs =
        <
          ({
            String role,
            String heading,
            List<DocumentBlock> blocks,
            int maxSentences,
            String budget,
            String focus,
          })
        >[
          (
            role: 'summary_intro',
            heading: 'Introduction Summary',
            blocks: buckets['introduction']!,
            maxSentences: 3,
            budget: '2-3',
            focus: 'problem and goal',
          ),
          (
            role: 'summary_results',
            heading: 'Results Summary',
            blocks: buckets['results']!,
            maxSentences: 4,
            budget: '3-4',
            focus: 'key findings and exact numbers',
          ),
          (
            role: 'summary_discussion',
            heading: 'Discussion and Conclusion Summary',
            blocks: [...buckets['discussion']!, ...buckets['conclusion']!],
            maxSentences: 3,
            budget: '2-3',
            focus: 'main takeaway and limitations',
          ),
        ];

    for (final spec in specs) {
      if (spec.blocks.isEmpty) continue;
      final sourceText = spec.blocks
          .map(
            (b) => pipeline.prepareDisplayText(
              b.effectiveText,
              blockType: DocumentBlockType.bodyParagraph,
              settings: settings,
            ),
          )
          .where((s) => s.isNotEmpty)
          .join(' ');
      if (sourceText.isEmpty) continue;

      final deterministicLead = _pickKeySentences(
        sourceText,
        maxCount: spec.maxSentences,
        preferNumbers: spec.role == 'summary_results',
      );
      if (deterministicLead.isEmpty) continue;

      final firstBlock = spec.blocks.first;
      segments.add(
        _makeSummaryHeading(
          segments.length,
          spec.heading,
          firstBlock,
          settings,
        ),
      );
      segments.add(
        NarrationSegment(
          segmentIndex: segments.length,
          blockId: firstBlock.id,
          blockIndex: firstBlock.index,
          blockType: DocumentBlockType.bodyParagraph,
          pageNumber: firstBlock.pageNumber,
          displayText: deterministicLead,
          spokenText: pipeline.prepareSpokenText(
            deterministicLead,
            blockType: DocumentBlockType.bodyParagraph,
            settings: settings,
          ),
          pauseAfterMs: settings.sectionPauseMs,
          sectionTitle: spec.heading,
          bounds: firstBlock.bounds,
          modeRole: spec.role,
          sourceTextForFactCheck: sourceText.length > 2600
              ? sourceText.substring(0, 2600)
              : sourceText,
          summaryBudgetHint: '${spec.budget}|${spec.focus}',
        ),
      );
    }

    return segments;
  }

  NarrationSegment _makeSummaryHeading(
    int index,
    String title,
    DocumentBlock anchor,
    NarrationSettings settings,
  ) {
    return NarrationSegment(
      segmentIndex: index,
      blockId: '${anchor.id}-hdr',
      blockIndex: anchor.index,
      blockType: DocumentBlockType.sectionHeading,
      pageNumber: anchor.pageNumber,
      displayText: title,
      spokenText: pipeline.prepareSpokenText(
        title,
        blockType: DocumentBlockType.sectionHeading,
        settings: settings,
      ),
      pauseAfterMs: settings.paragraphPauseMs,
      sectionTitle: title,
      bounds: anchor.bounds,
      modeRole: 'summary_heading',
    );
  }

  String _pickKeySentences(
    String text, {
    required int maxCount,
    bool preferNumbers = false,
  }) {
    final sents = splitter.split(text);
    if (sents.length <= maxCount) return sents.join(' ');
    if (!preferNumbers) {
      return [...sents.take(maxCount - 1), sents.last].join(' ');
    }
    final scored = <(int idx, String text, int score)>[];
    for (var i = 0; i < sents.length; i++) {
      final numHits = RegExp(r'\d+(?:\.\d+)?%?').allMatches(sents[i]).length;
      final keywordBonus =
          RegExp(
            r'\b(?:significant|outperform|improv|achiev|result|found|increas|decreas|reduc)\w*\b',
            caseSensitive: false,
          ).hasMatch(sents[i])
          ? 2
          : 0;
      scored.add((i, sents[i], numHits * 2 + keywordBonus));
    }
    scored.sort((a, b) => b.$3.compareTo(a.$3));
    final chosen = scored.take(maxCount).toList()
      ..sort((a, b) => a.$1.compareTo(b.$1));
    return chosen.map((e) => e.$2).join(' ');
  }
}

/// Builds **Podcast Mode** paragraph-by-paragraph streaming queue:
/// - Processes one logical section/paragraph at a time (never waits for the whole paper).
/// - Supports Single Host (`af_heart`, default) and Two-Host (`af_heart` + `am_michael`).
/// - Preserves `sourcePage`, `bounds`, and `sourceTextForFactCheck` on every item.
class PodcastModeBuilder {
  const PodcastModeBuilder({this.pipeline = const NarrationPipeline()});

  final NarrationPipeline pipeline;

  static const String hostAVoiceId = 'kokoro-af-heart';
  static const String hostBVoiceId = 'kokoro-am-michael';

  List<NarrationSegment> build({
    required ParsedDocument document,
    required NarrationSettings settings,
  }) {
    final rules = settings.readingRules;
    final segments = <NarrationSegment>[];
    var hostTurn = 0;

    // Opening intro segment
    final titleBlock = document.blocks
        .where((b) => b.type == DocumentBlockType.title)
        .firstOrNull;
    final chunk0 = NarrationPipeline.formatTitleAndAuthorChunk(
      title: titleBlock?.effectiveText ?? document.detectedTitle,
      authors: document.detectedAuthors,
    );
    if (chunk0.isNotEmpty) {
      final intro =
          'Welcome to your research podcast. Today we explore $chunk0';
      segments.add(
        NarrationSegment(
          segmentIndex: segments.length,
          blockId: titleBlock?.id ?? 'podcast-intro',
          blockIndex: titleBlock?.index ?? 0,
          blockType: DocumentBlockType.title,
          pageNumber: titleBlock?.pageNumber ?? 1,
          displayText: intro,
          spokenText: pipeline.prepareSpokenText(
            intro,
            blockType: DocumentBlockType.bodyParagraph,
            settings: settings,
          ),
          pauseAfterMs: settings.sectionPauseMs,
          sectionTitle: 'Podcast Intro',
          bounds: titleBlock?.bounds,
          modeRole: 'podcast_intro',
          voiceIdOverride: hostAVoiceId,
        ),
      );
      hostTurn = 1;
    }

    String? activeSectionKey;
    var reachedRefs = false;

    for (final block in document.blocks) {
      if (block.muted) continue;
      if (block.type == DocumentBlockType.referencesHeading ||
          block.type == DocumentBlockType.referenceEntry) {
        reachedRefs = true;
        if (rules.ruleForKey('references') == SectionRule.skip) continue;
      }
      if (reachedRefs && rules.ruleForKey('references') == SectionRule.skip) {
        continue;
      }
      if (block.type == DocumentBlockType.authorsMetadata ||
          block.type == DocumentBlockType.publisherNotice ||
          block.type == DocumentBlockType.runningHeader ||
          block.type == DocumentBlockType.runningFooter ||
          block.type == DocumentBlockType.pageNumber) {
        continue;
      }
      if (block.type == DocumentBlockType.footnote && !rules.readFootnotes) {
        continue;
      }

      if (block.isHeading) {
        activeSectionKey = ReadingRules.classifySectionKey(block.effectiveText);
        if (activeSectionKey != null &&
            rules.ruleForKey(activeSectionKey) == SectionRule.skip) {
          continue;
        }
        final headingClean = pipeline.prepareDisplayText(
          block.effectiveText,
          blockType: block.type,
          settings: settings,
        );
        if (headingClean.isEmpty) continue;
        final spokenHeading = headingClean.replaceFirst(
          RegExp(r'^(?:\d+(?:\.\d+)*|[IVXLCDM]+)\.?\s+'),
          '',
        );
        final lead = rules.podcastHostMode == PodcastHostMode.twoHost
            ? 'Next up, $spokenHeading.'
            : 'Let us look at $spokenHeading.';
        segments.add(
          NarrationSegment(
            segmentIndex: segments.length,
            blockId: block.id,
            blockIndex: block.index,
            blockType: block.type,
            pageNumber: block.pageNumber,
            displayText: spokenHeading,
            spokenText: pipeline.prepareSpokenText(
              lead,
              blockType: DocumentBlockType.bodyParagraph,
              settings: settings,
            ),
            pauseAfterMs: settings.paragraphPauseMs,
            sectionTitle: block.sectionTitle ?? spokenHeading,
            bounds: block.bounds,
            modeRole: 'podcast_heading',
            voiceIdOverride: rules.podcastHostMode == PodcastHostMode.twoHost
                ? (hostTurn.isEven ? hostAVoiceId : hostBVoiceId)
                : hostAVoiceId,
          ),
        );
        hostTurn++;
        continue;
      }

      if (activeSectionKey != null &&
          rules.ruleForKey(activeSectionKey) == SectionRule.skip) {
        continue;
      }

      if (block.type != DocumentBlockType.bodyParagraph &&
          block.type != DocumentBlockType.abstractBody) {
        continue;
      }

      final clean = pipeline.prepareDisplayText(
        block.effectiveText,
        blockType: block.type,
        settings: settings,
      );
      if (clean.length < 25) continue;

      final voiceId = rules.podcastHostMode == PodcastHostMode.twoHost
          ? (hostTurn.isEven ? hostAVoiceId : hostBVoiceId)
          : hostAVoiceId;
      hostTurn++;

      segments.add(
        NarrationSegment(
          segmentIndex: segments.length,
          blockId: block.id,
          blockIndex: block.index,
          blockType: block.type,
          pageNumber: block.pageNumber,
          displayText: clean,
          spokenText: pipeline.prepareSpokenText(
            clean,
            blockType: DocumentBlockType.bodyParagraph,
            settings: settings,
          ),
          pauseAfterMs: settings.paragraphPauseMs,
          sectionId: block.sectionId,
          sectionTitle: block.sectionTitle,
          bounds: block.bounds,
          highlightRects: block.lineRects
              .map(
                (lr) => PageHighlightRect(
                  pageNumber: lr.pageNumber,
                  bounds: lr.bounds,
                ),
              )
              .toList(),
          modeRole: 'podcast_paragraph',
          sourceTextForFactCheck: clean,
          voiceIdOverride: voiceId,
        ),
      );
    }

    return segments;
  }
}
