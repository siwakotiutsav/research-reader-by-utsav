import '../ai_engine/ollama_service.dart';
import '../core/models/app_settings.dart';
import '../core/models/parsed_document.dart';
import '../core/utils/cancellation_token.dart';
import 'citation_filter.dart';
import 'equation_detector.dart';
import 'pronunciation_dictionary.dart';
import 'scientific_number_normalizer.dart';
import 'sentence_splitter.dart';

class NarrationSegment {
  const NarrationSegment({
    required this.segmentIndex,
    required this.blockId,
    required this.blockIndex,
    required this.blockType,
    required this.pageNumber,
    required this.displayText,
    required this.spokenText,
    required this.pauseAfterMs,
    this.sentenceIndexInBlock = 0,
    this.sectionId,
    this.sectionTitle,
    this.bounds,
    this.isFigureOrTableHighlight = false,
    this.isAiSummarized = false,
    this.rawCaptionForAi,
    this.surroundingContextForAi,
  });

  final int segmentIndex;
  final String blockId;
  final int blockIndex;
  final DocumentBlockType blockType;
  final int pageNumber;
  final String displayText;
  final String spokenText;
  final int pauseAfterMs;
  final int sentenceIndexInBlock;
  final String? sectionId;
  final String? sectionTitle;
  final NormalizedRect? bounds;

  /// True when this segment represents a detected Figure or Table whose PDF
  /// bounding box should be visually highlighted while speaking its summary.
  final bool isFigureOrTableHighlight;
  final bool isAiSummarized;
  final String? rawCaptionForAi;
  final String? surroundingContextForAi;

  NarrationSegment copyWith({
    String? displayText,
    String? spokenText,
    bool? isAiSummarized,
  }) {
    return NarrationSegment(
      segmentIndex: segmentIndex,
      blockId: blockId,
      blockIndex: blockIndex,
      blockType: blockType,
      pageNumber: pageNumber,
      displayText: displayText ?? this.displayText,
      spokenText: spokenText ?? this.spokenText,
      pauseAfterMs: pauseAfterMs,
      sentenceIndexInBlock: sentenceIndexInBlock,
      sectionId: sectionId,
      sectionTitle: sectionTitle,
      bounds: bounds,
      isFigureOrTableHighlight: isFigureOrTableHighlight,
      isAiSummarized: isAiSummarized ?? this.isAiSummarized,
      rawCaptionForAi: rawCaptionForAi,
      surroundingContextForAi: surroundingContextForAi,
    );
  }
}

/// Two-stage academic narration pipeline:
/// - **Stage A (Always-on deterministic filter):**
///   - Research Paper Mode: Title -> "`<First Author>` et al." -> Abstract (or
///     first body section), skipping affiliations, emails, ORCIDs, submission
///     metadata, headers, footers, page numbers, watermarks, raw table cells,
///     and References (toggleable).
///   - Abbreviation-aware sentence splitting (`Fig.`, `Eq.`, `et al.`, `vs.`,
///     `e.g.`, `i.e.`) for fluent sentence-by-sentence playback and accurate
///     sentence-level voice switching / jumping.
///   - Detects Figures & Tables, skips raw table cells, and emits highlightable
///     spoken announcements (caption-based fallback in Stage A).
/// - **Stage B (Optional Free Local AI via Ollama):**
///   - Asynchronously upgrades figure/table captions (and optionally noisy
///     paragraphs) into crisp spoken summaries using local Ollama with
///     cancellation support and seamless Stage A fallback.
class NarrationPipeline {
  const NarrationPipeline({
    this.citationFilter = const CitationFilter(),
    this.numberNormalizer = const ScientificNumberNormalizer(),
    this.equationDetector = const EquationDetector(),
    this.pronunciationDictionary = const PronunciationDictionary(),
    this.sentenceSplitter = const SentenceSplitter(),
  });

  final CitationFilter citationFilter;
  final ScientificNumberNormalizer numberNormalizer;
  final EquationDetector equationDetector;
  final PronunciationDictionary pronunciationDictionary;
  final SentenceSplitter sentenceSplitter;

  static final RegExp _figureCaptionPrefix = RegExp(
    r'^(?:fig(?:ure)?\.?\s*\d+[a-z]?|scheme\s*\d+|plate\s*\d+)\s*[:.\-—–]\s*',
    caseSensitive: false,
  );
  static final RegExp _tableCaptionPrefix = RegExp(
    r'^(?:table\s*\d+[a-z]?|tab\.?\s*\d+)\s*[:.\-—–]\s*',
    caseSensitive: false,
  );

  /// Formats the front-matter author credit in Research Paper Mode:
  /// - Multiple authors -> "`<First Author>` et al."
  /// - Single author -> "By `<First Author>`."
  static String formatFirstAuthorCredit(List<String> authors) {
    if (authors.isEmpty) return '';
    final first = authors.first.trim();
    if (first.isEmpty) return '';
    if (authors.length > 1) {
      return '$first et al.';
    }
    return 'By $first.';
  }

  List<NarrationSegment> buildQueue({
    required ParsedDocument document,
    required NarrationSettings settings,
    ReadingMode mode = ReadingMode.fullPaper,
    Set<String> selectedSectionIds = const {},
    int? startFromBlockIndex,
  }) {
    final segments = <NarrationSegment>[];
    var titleAlreadyAdded = false;
    var authorCreditAdded = false;
    var reachedReferences = false;

    // Determine where the primary body begins in Research Paper Mode:
    // Abstract if present, otherwise the first section heading / body paragraph.
    final firstBodyStartIndex = _findResearchBodyStartIndex(document);

    for (var i = 0; i < document.blocks.length; i++) {
      final block = document.blocks[i];

      if (block.type == DocumentBlockType.referencesHeading ||
          block.type == DocumentBlockType.referenceEntry) {
        reachedReferences = true;
        if (settings.skipReferencesSection) continue;
      }
      if (reachedReferences && settings.skipReferencesSection) {
        continue;
      }

      // Reading mode filters
      if (mode == ReadingMode.abstractOnly) {
        final allowed =
            block.type == DocumentBlockType.title ||
            block.type == DocumentBlockType.abstractHeading ||
            block.type == DocumentBlockType.abstractBody;
        if (!allowed) continue;
      } else if (mode == ReadingMode.selectedSections &&
          selectedSectionIds.isNotEmpty) {
        if (block.type != DocumentBlockType.title &&
            (block.sectionId == null ||
                !selectedSectionIds.contains(block.sectionId))) {
          continue;
        }
      } else if (mode == ReadingMode.readFromHere &&
          startFromBlockIndex != null) {
        if (block.index < startFromBlockIndex) continue;
      }

      // Always skip front-matter metadata & publisher/watermark notices
      if (block.type == DocumentBlockType.authorsMetadata ||
          block.type == DocumentBlockType.publisherNotice) {
        continue;
      }
      if (settings.skipHeadersFooters &&
          (block.type == DocumentBlockType.runningHeader ||
              block.type == DocumentBlockType.runningFooter ||
              block.type == DocumentBlockType.pageNumber)) {
        continue;
      }
      if (settings.skipFootnotes && block.type == DocumentBlockType.footnote) {
        continue;
      }

      // Research Paper Mode front-matter skip: after Title + "<First Author> et al.",
      // jump straight to Abstract (or first section if no Abstract exists)
      if (settings.researchPaperMode &&
          mode != ReadingMode.readFromHere &&
          firstBodyStartIndex != null &&
          block.type != DocumentBlockType.title &&
          block.index < firstBodyStartIndex) {
        continue;
      }

      // Handle Figures & Tables (skip raw table cells; optionally speak highlightable summary)
      if (block.type == DocumentBlockType.figureCaption ||
          block.type == DocumentBlockType.table) {
        final isFigure = block.type == DocumentBlockType.figureCaption;
        final isTableCaption =
            block.type == DocumentBlockType.table &&
            _tableCaptionPrefix.hasMatch(block.effectiveText.trim());

        // Raw table cells (non-caption table rows) are ALWAYS skipped from speech
        if (block.type == DocumentBlockType.table && !isTableCaption) {
          continue;
        }

        // If Figure/Table summarization is enabled, emit a highlightable summary segment
        if (settings.summarizeFiguresAndTables &&
            (isFigure || isTableCaption)) {
          final captionClean = prepareDisplayText(
            block.effectiveText,
            blockType: block.type,
            settings: settings,
          );
          if (captionClean.isEmpty) continue;
          final fallbackAnnouncement = _buildStageAFigureTableAnnouncement(
            captionClean,
            isTable: !isFigure,
          );
          final spoken = prepareSpokenText(
            fallbackAnnouncement,
            blockType: DocumentBlockType.bodyParagraph,
            settings: settings,
          );
          final contextText = _collectSurroundingContext(document.blocks, i);
          segments.add(
            NarrationSegment(
              segmentIndex: segments.length,
              blockId: block.id,
              blockIndex: block.index,
              blockType: block.type,
              pageNumber: block.pageNumber,
              displayText: fallbackAnnouncement,
              spokenText: spoken,
              pauseAfterMs: settings.paragraphPauseMs,
              sectionId: block.sectionId,
              sectionTitle: block.sectionTitle,
              bounds: block.bounds,
              isFigureOrTableHighlight: true,
              rawCaptionForAi: captionClean,
              surroundingContextForAi: contextText,
            ),
          );
          continue;
        }

        // Otherwise respect skipFigureCaptions / skipTables toggles
        if (isFigure && settings.skipFigureCaptions) continue;
        if (!isFigure && settings.skipTables) continue;
      }

      // Title block (read once) + immediate "<First Author> et al." credit in Research Paper Mode
      if (block.type == DocumentBlockType.title) {
        if (titleAlreadyAdded) continue;
        titleAlreadyAdded = true;
        final titleDisplay = prepareDisplayText(
          block.effectiveText,
          blockType: block.type,
          settings: settings,
        );
        if (titleDisplay.isNotEmpty) {
          segments.add(
            NarrationSegment(
              segmentIndex: segments.length,
              blockId: block.id,
              blockIndex: block.index,
              blockType: block.type,
              pageNumber: block.pageNumber,
              displayText: titleDisplay,
              spokenText: prepareSpokenText(
                titleDisplay,
                blockType: block.type,
                settings: settings,
              ),
              pauseAfterMs: settings.paragraphPauseMs,
              sectionId: block.sectionId,
              sectionTitle: 'Title',
              bounds: block.bounds,
            ),
          );
        }

        if (settings.researchPaperMode &&
            !authorCreditAdded &&
            document.detectedAuthors.isNotEmpty) {
          authorCreditAdded = true;
          final credit = formatFirstAuthorCredit(document.detectedAuthors);
          if (credit.isNotEmpty) {
            segments.add(
              NarrationSegment(
                segmentIndex: segments.length,
                blockId: '${block.id}_author',
                blockIndex: block.index,
                blockType: DocumentBlockType.authorsMetadata,
                pageNumber: block.pageNumber,
                displayText: credit,
                spokenText: prepareSpokenText(
                  credit,
                  blockType: DocumentBlockType.authorsMetadata,
                  settings: settings,
                ),
                pauseAfterMs: settings.sectionPauseMs,
                sectionId: block.sectionId,
                sectionTitle: 'Authors',
                bounds: block.bounds,
              ),
            );
          }
        }
        continue;
      }

      // Standalone equation handling
      String? candidateText;
      if (block.type == DocumentBlockType.standaloneEquation) {
        candidateText = equationDetector.processStandaloneEquation(
          block.effectiveText,
          settings.equationMode,
        );
        if (candidateText == null) continue;
      } else {
        candidateText = block.effectiveText;
      }

      final displayClean = prepareDisplayText(
        candidateText,
        blockType: block.type,
        settings: settings,
      );
      if (displayClean.isEmpty) continue;

      // Headings emit as single crisp segment; body & abstract paragraphs split
      // into abbreviation-safe sentences for fluent sentence-by-sentence playback
      final isProse =
          block.type == DocumentBlockType.bodyParagraph ||
          block.type == DocumentBlockType.abstractBody;

      if (!isProse) {
        final spoken = prepareSpokenText(
          displayClean,
          blockType: block.type,
          settings: settings,
        );
        if (spoken.isEmpty) continue;
        segments.add(
          NarrationSegment(
            segmentIndex: segments.length,
            blockId: block.id,
            blockIndex: block.index,
            blockType: block.type,
            pageNumber: block.pageNumber,
            displayText: displayClean,
            spokenText: spoken,
            pauseAfterMs: settings.sectionPauseMs,
            sectionId: block.sectionId,
            sectionTitle: block.sectionTitle,
            bounds: block.bounds,
          ),
        );
      } else {
        final sentences = sentenceSplitter.split(displayClean);
        for (var si = 0; si < sentences.length; si++) {
          final sentence = sentences[si];
          final spoken = prepareSpokenText(
            sentence,
            blockType: block.type,
            settings: settings,
          );
          if (spoken.isEmpty) continue;
          final isLastInParagraph = si == sentences.length - 1;
          segments.add(
            NarrationSegment(
              segmentIndex: segments.length,
              blockId: block.id,
              blockIndex: block.index,
              blockType: block.type,
              pageNumber: block.pageNumber,
              displayText: sentence,
              spokenText: spoken,
              pauseAfterMs: isLastInParagraph
                  ? settings.paragraphPauseMs
                  : settings.sentencePauseMs,
              sentenceIndexInBlock: si,
              sectionId: block.sectionId,
              sectionTitle: block.sectionTitle,
              bounds: block.bounds,
            ),
          );
        }
      }
    }

    return segments;
  }

  /// Stage B optional enrichment: uses local Ollama to summarize a figure/table
  /// segment from its caption and surrounding context, gracefully returning the
  /// Stage A segment unchanged if Ollama is unavailable or cancelled.
  Future<NarrationSegment> enrichSegmentWithLocalAi({
    required NarrationSegment segment,
    required NarrationSettings settings,
    required OllamaAiService ollamaService,
    CancellationToken? cancelToken,
  }) async {
    if (!settings.enableAiSmartReading || cancelToken?.isCancelled == true) {
      return segment;
    }
    if (segment.isAiSummarized) return segment;

    if (segment.isFigureOrTableHighlight && segment.rawCaptionForAi != null) {
      final aiSummary = await ollamaService.summarizeFigureOrTable(
        isTable: segment.blockType == DocumentBlockType.table,
        caption: segment.rawCaptionForAi!,
        surroundingContext: segment.surroundingContextForAi ?? '',
        model: settings.ollamaModel,
        baseUrl: settings.ollamaBaseUrl,
        cancelToken: cancelToken,
      );
      if (aiSummary != null &&
          aiSummary.isNotEmpty &&
          cancelToken?.isCancelled != true) {
        final spoken = prepareSpokenText(
          aiSummary,
          blockType: DocumentBlockType.bodyParagraph,
          settings: settings,
        );
        return segment.copyWith(
          displayText: aiSummary,
          spokenText: spoken,
          isAiSummarized: true,
        );
      }
    }
    return segment;
  }

  int? _findResearchBodyStartIndex(ParsedDocument document) {
    for (final b in document.blocks) {
      if (b.type == DocumentBlockType.abstractHeading ||
          b.type == DocumentBlockType.abstractBody) {
        return b.index;
      }
    }
    for (final b in document.blocks) {
      if (b.type == DocumentBlockType.sectionHeading ||
          b.type == DocumentBlockType.bodyParagraph) {
        return b.index;
      }
    }
    return null;
  }

  String _buildStageAFigureTableAnnouncement(
    String caption, {
    required bool isTable,
  }) {
    final prefixRegex = isTable ? _tableCaptionPrefix : _figureCaptionPrefix;
    final match = prefixRegex.firstMatch(caption);
    if (match != null) {
      final label = match
          .group(0)!
          .replaceAll(RegExp(r'[:.\-—–\s]+$'), '')
          .replaceFirst(
            RegExp(r'^Fig\.?(?=\s)', caseSensitive: false),
            'Figure',
          )
          .replaceFirst(
            RegExp(r'^Tab\.?(?=\s)', caseSensitive: false),
            'Table',
          );
      final body = caption.substring(match.end).trim();
      final verb = isTable ? 'summarizes' : 'illustrates';
      return body.isEmpty ? '$label is shown here.' : '$label $verb: $body';
    }
    return isTable ? 'Table summary: $caption' : 'Figure summary: $caption';
  }

  String _collectSurroundingContext(List<DocumentBlock> blocks, int index) {
    final parts = <String>[];
    for (var j = index - 1; j >= 0 && parts.isEmpty; j--) {
      if (blocks[j].type == DocumentBlockType.bodyParagraph) {
        parts.add(blocks[j].effectiveText);
      }
    }
    for (var j = index + 1; j < blocks.length && parts.length < 2; j++) {
      if (blocks[j].type == DocumentBlockType.bodyParagraph) {
        parts.add(blocks[j].effectiveText);
      }
    }
    return parts.join(' ');
  }

  String prepareDisplayText(
    String raw, {
    required DocumentBlockType blockType,
    required NarrationSettings settings,
  }) {
    var text = raw.trim();
    if (text.isEmpty) return '';

    if (blockType != DocumentBlockType.standaloneEquation) {
      text = equationDetector.cleanInlineEquations(text, settings.equationMode);
      if (settings.skipCitations) {
        text = citationFilter.filter(text);
      }
    }
    return text.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  String prepareSpokenText(
    String displayClean, {
    required DocumentBlockType blockType,
    required NarrationSettings settings,
  }) {
    var text = displayClean.trim();
    if (text.isEmpty) return '';

    if (blockType == DocumentBlockType.sectionHeading ||
        blockType == DocumentBlockType.subsectionHeading ||
        blockType == DocumentBlockType.subsubsectionHeading) {
      text = text.replaceFirst(
        RegExp(r'^(?:\d+(?:\.\d+)*|[IVXLCDM]+)\.\s+'),
        '',
      );
    }

    text = pronunciationDictionary.apply(
      text,
      customOverrides: settings.customPronunciations,
    );
    text = numberNormalizer.normalizeForSpeech(text);

    return text.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }
}
