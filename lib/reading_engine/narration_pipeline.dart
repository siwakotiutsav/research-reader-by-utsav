import 'table_summary.dart';

import 'dart:math' as math;

import '../ai_engine/numeric_verifier.dart';
import '../ai_engine/smart_narration_provider.dart';
import '../core/models/app_settings.dart';
import '../core/models/parsed_document.dart';
import '../core/models/reading_rules.dart';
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
    this.highlightRects = const [],
    this.isFigureOrTableHighlight = false,
    this.isAiSummarized = false,
    this.rawCaptionForAi,
    this.surroundingContextForAi,
    this.modeRole,
    this.voiceIdOverride,
    this.sourceTextForFactCheck,
    this.summaryBudgetHint,
    this.isFactCheckVerified = true,
    this.factCheckNote,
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

  /// Exact per-line / per-sentence (or full figure/table) highlight bounding
  /// boxes mapped back to original PDF page coordinates.
  final List<PageHighlightRect> highlightRects;

  /// True when this segment represents a detected Figure or Table whose PDF
  /// bounding box should be visually highlighted while speaking its summary.
  final bool isFigureOrTableHighlight;
  final bool isAiSummarized;
  final String? rawCaptionForAi;
  final String? surroundingContextForAi;
  final String? modeRole;
  final String? voiceIdOverride;
  final String? sourceTextForFactCheck;
  final String? summaryBudgetHint;
  final bool isFactCheckVerified;
  final String? factCheckNote;

  /// Convenience getter returning [highlightRects] or falling back to [bounds].
  List<PageHighlightRect> get effectiveHighlightRects {
    if (highlightRects.isNotEmpty) return highlightRects;
    if (bounds != null) {
      return [PageHighlightRect(pageNumber: pageNumber, bounds: bounds!)];
    }
    return const [];
  }

  NarrationSegment copyWith({
    String? displayText,
    String? spokenText,
    bool? isAiSummarized,
    bool? isFactCheckVerified,
    String? factCheckNote,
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
      highlightRects: highlightRects,
      isFigureOrTableHighlight: isFigureOrTableHighlight,
      isAiSummarized: isAiSummarized ?? this.isAiSummarized,
      rawCaptionForAi: rawCaptionForAi,
      surroundingContextForAi: surroundingContextForAi,
      modeRole: modeRole,
      voiceIdOverride: voiceIdOverride,
      sourceTextForFactCheck: sourceTextForFactCheck,
      summaryBudgetHint: summaryBudgetHint,
      isFactCheckVerified: isFactCheckVerified ?? this.isFactCheckVerified,
      factCheckNote: factCheckNote ?? this.factCheckNote,
    );
  }
}

/// Always-on deterministic academic sanitizer + unified per-chunk Smart
/// Narration pipeline.
///
/// MANDATORY RULES enforced BEFORE any text reaches Kokoro TTS:
/// 1. Chunk 0 is strictly:
///    - Multiple authors: "`<Title>`. By `<First Author>` et al."
///    - Single author:    "`<Title>`. By `<First Author>`."
///    - No author:        "`<Title>`."
///    HARD DROPS everything between the author block and Abstract / Introduction
///    (other authors, affiliations, universities, emails, ORCIDs, DOIs, dates,
///    arXiv stamps, copyrights, keywords).
/// 2. Strips bracketed numeric citations, superscript citations, author-year
///    citations, running headers/footers, page numbers, watermarks, raw table
///    cells, References/Bibliography, and (by default, toggleable)
///    Acknowledgments, Funding, Conflict of Interest, and Appendix sections.
/// 3. Rejoins hyphenated words, strips stray LaTeX/OCR artifacts, expands
///    abbreviations (`Fig.` -> `Figure`, `Eq.` -> `Equation`), splits sentences
///    without breaking on abbreviations, and highlights Figure/Table bounding boxes.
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
  static final RegExp _trailingBoilerplateHeadingRegex = RegExp(
    r'^(?:(?:\d+|[IVXLCDM]+|[A-Z])\.?\s+)?(?:acknowledg(?:e)?ments?|funding(?:\s+statement|\s+information)?|financial\s+support|conflict(?:s)?\s+of\s+interest|competing\s+interests?|declarations?|disclosure(?:s)?|appendix(?:\s+[A-Z0-9]+.*)?|appendices|supplementary\s+(?:material|information))\s*$',
    caseSensitive: false,
  );

  /// Formats mandatory Chunk 0 strictly as:
  /// - Multiple authors: "`<Title>`. By `<First Author>` et al."
  /// - Single author:    "`<Title>`. By `<First Author>`."
  /// - Unknown author:   "`<Title>`."
  static String formatTitleAndAuthorChunk({
    required String title,
    required List<String> authors,
  }) {
    final cleanTitle = title.trim().replaceAll(RegExp(r'[.]+$'), '');
    if (cleanTitle.isEmpty) return '';

    final cleanFirst = extractCleanFirstAuthor(authors);
    if (cleanFirst.isEmpty) {
      return '$cleanTitle.';
    }
    if (authors.length > 1 ||
        RegExp(
          r'[,;&]|\band\b|\bet al\b',
          caseSensitive: false,
        ).hasMatch(authors.first)) {
      return '$cleanTitle. By $cleanFirst et al.';
    }
    return '$cleanTitle. By $cleanFirst.';
  }

  /// Extracts ONLY the first author's clean name (before any comma, "and",
  /// superscript, email, or affiliation marker).
  static String extractCleanFirstAuthor(List<String> authors) {
    if (authors.isEmpty) return '';
    var first = authors.first.trim();
    if (first.isEmpty) return '';
    first = first
        .split(RegExp(r'[,;&]|\band\b|\bet al\b', caseSensitive: false))
        .first
        .replaceAll(RegExp(r'\b\S+@\S+\b'), '')
        .replaceAll(RegExp(r'[*†‡§∗\d¹²³⁴⁵⁶⁷⁸⁹⁰]+'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return first;
  }

  static bool isTrailingBoilerplateHeading(String heading) {
    return _trailingBoilerplateHeadingRegex.hasMatch(heading.trim());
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
    var reachedReferences = false;
    var inSkippedBoilerplateSection = false;

    final firstBodyStartIndex = _findResearchBodyStartIndex(document);
    final rules = settings.readingRules;
    String? activeSectionKey;

    for (var i = 0; i < document.blocks.length; i++) {
      final block = document.blocks[i];

      if (block.isHeading) {
        activeSectionKey = ReadingRules.classifySectionKey(block.effectiveText);
      }

      if (firstBodyStartIndex != null &&
          block.index < firstBodyStartIndex &&
          block.type != DocumentBlockType.title &&
          mode != ReadingMode.readFromHere) {
        continue;
      }
      // References / Bibliography boundary
      if (block.type == DocumentBlockType.referencesHeading ||
          block.type == DocumentBlockType.referenceEntry) {
        reachedReferences = true;
        if (settings.skipReferencesSection) continue;
      }
      if (reachedReferences && settings.skipReferencesSection) {
        continue;
      }

      // Per-section Skip rule from ReadingRules (takes effect when explicitly set)
      if (activeSectionKey != null &&
          mode != ReadingMode.readFromHere &&
          block.type != DocumentBlockType.title &&
          rules.ruleForKey(activeSectionKey) == SectionRule.skip &&
          activeSectionKey != 'references' &&
          activeSectionKey != 'appendix' &&
          activeSectionKey != 'acknowledgments') {
        continue;
      }

      // Trailing boilerplate sections (Acknowledgments, Funding, Conflict of Interest, Appendix)
      if (block.isHeading && block.type != DocumentBlockType.abstractHeading) {
        if (settings.skipTrailingBoilerplateSections &&
            isTrailingBoilerplateHeading(block.effectiveText)) {
          inSkippedBoilerplateSection = true;
          continue;
        } else if (block.type == DocumentBlockType.sectionHeading) {
          inSkippedBoilerplateSection = false;
        }
      }
      if (inSkippedBoilerplateSection &&
          settings.skipTrailingBoilerplateSections) {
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

      if (block.muted) continue;
      // Always drop metadata / affiliations / emails / ORCIDs / copyrights / watermarks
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

      // HARD DROP everything between author block and Abstract / first body section
      if (settings.researchPaperMode &&
          mode != ReadingMode.readFromHere &&
          firstBodyStartIndex != null &&
          block.type != DocumentBlockType.title &&
          block.index < firstBodyStartIndex) {
        continue;
      }

      // Figures & Tables: NEVER read raw table cells; highlight & summarize figures/tables
      if (block.type == DocumentBlockType.figureCaption ||
          block.type == DocumentBlockType.table) {
        final isFigure = block.type == DocumentBlockType.figureCaption;
        final isTableCaption =
            block.type == DocumentBlockType.table &&
            _tableCaptionPrefix.hasMatch(block.effectiveText.trim());

        if (block.type == DocumentBlockType.table && !isTableCaption) {
          continue;
        }

        if (isFigure ? settings.skipFigureCaptions : settings.skipTables) {
          continue;
        }
        if (settings.summarizeFiguresAndTables &&
            (isFigure || isTableCaption)) {
          final captionClean = prepareDisplayText(
            block.effectiveText,
            blockType: block.type,
            settings: settings,
          );
          if (captionClean.isEmpty) continue;
          final rows = <String>[];
          for (var j = i + 1; !isFigure && j < document.blocks.length; j++) {
            final row = document.blocks[j];
            if (row.muted ||
                row.pageNumber != block.pageNumber ||
                row.type != DocumentBlockType.table ||
                _tableCaptionPrefix.hasMatch(row.effectiveText)) {
              break;
            }
            rows.add(row.effectiveText);
          }
          final fallbackAnnouncement =
              _buildStageAFigureTableAnnouncement(
                captionClean,
                isTable: !isFigure,
              ) +
              tableRange(rows);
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
      }

      // Mandatory Chunk 0: "<Title>. By <First Author> et al." (or "<Title>. By <First Author>.")
      if (block.type == DocumentBlockType.title) {
        if (titleAlreadyAdded) continue;
        titleAlreadyAdded = true;
        final titleDisplay = prepareDisplayText(
          block.effectiveText,
          blockType: block.type,
          settings: settings,
        );
        if (titleDisplay.isNotEmpty) {
          final chunk0Display = formatTitleAndAuthorChunk(
            title: titleDisplay,
            authors: document.detectedAuthors,
          );
          segments.add(
            NarrationSegment(
              segmentIndex: segments.length,
              blockId: block.id,
              blockIndex: block.index,
              blockType: block.type,
              pageNumber: block.pageNumber,
              displayText: chunk0Display,
              spokenText: prepareSpokenText(
                chunk0Display,
                blockType: block.type,
                settings: settings,
              ),
              pauseAfterMs: settings.sectionPauseMs,
              sectionId: block.sectionId,
              sectionTitle: 'Title',
              bounds: block.bounds,
            ),
          );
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
        var cleanCursor = 0;
        for (var si = 0; si < sentences.length; si++) {
          final sentence = sentences[si];
          final spoken = prepareSpokenText(
            sentence,
            blockType: block.type,
            settings: settings,
          );
          if (spoken.isEmpty) continue;
          final isLastInParagraph = si == sentences.length - 1;
          final sentStart = displayClean.indexOf(sentence, cleanCursor);
          final resolvedStart = sentStart >= 0 ? sentStart : cleanCursor;
          final resolvedEnd = resolvedStart + sentence.length;
          cleanCursor = resolvedEnd;

          final mapped = _mapSentenceToHighlightRects(
            block: block,
            sentence: sentence,
            cleanFullText: displayClean,
            cleanStart: resolvedStart,
            cleanEnd: resolvedEnd,
          );

          segments.add(
            NarrationSegment(
              segmentIndex: segments.length,
              blockId: block.id,
              blockIndex: block.index,
              blockType: block.type,
              pageNumber: mapped.pageNumber,
              displayText: sentence,
              spokenText: spoken,
              pauseAfterMs: isLastInParagraph
                  ? settings.paragraphPauseMs
                  : settings.sentencePauseMs,
              sentenceIndexInBlock: si,
              sectionId: block.sectionId,
              sectionTitle: block.sectionTitle,
              bounds: mapped.bounds,
              highlightRects: mapped.rects,
            ),
          );
        }
      }
    }

    return segments;
  }

  /// Processes ONE logical segment through the platform-aware
  /// [SmartNarrationProvider] with deterministic [NumericVerifier] guardrails
  /// across Summary, Podcast, Figure/Table, and Prose enhancement.
  Future<NarrationSegment> enrichSegmentWithProvider({
    required NarrationSegment segment,
    required NarrationSettings settings,
    required SmartNarrationProvider provider,
    CancellationToken? cancelToken,
  }) async {
    final isModeTask =
        segment.modeRole == 'summary_intro' ||
        segment.modeRole == 'summary_results' ||
        segment.modeRole == 'summary_discussion' ||
        segment.modeRole == 'podcast_paragraph';
    if ((!settings.enableAiSmartReading && !isModeTask) ||
        cancelToken?.isCancelled == true) {
      return segment;
    }
    if (segment.isAiSummarized ||
        segment.blockType == DocumentBlockType.table) {
      return segment;
    }

    const verifier = NumericVerifier();
    final strict = settings.readingRules.strictFactCheckNumbers;

    if (segment.modeRole == 'summary_intro' ||
        segment.modeRole == 'summary_results' ||
        segment.modeRole == 'summary_discussion') {
      final source = segment.sourceTextForFactCheck ?? segment.displayText;
      final hintParts = (segment.summaryBudgetHint ?? '2-3|key points').split(
        '|',
      );
      final prompt = NumericVerifier.buildSectionSummaryPrompt(
        sectionName: segment.sectionTitle ?? 'section',
        source: source,
        sentenceBudget: hintParts.first,
        focusHint: hintParts.length > 1 ? hintParts[1] : 'key points',
      );
      final raw = await provider.generateGrounded(
        prompt: prompt,
        temperature: 0.0,
        cancelToken: cancelToken,
      );
      if (raw != null &&
          raw.trim().isNotEmpty &&
          cancelToken?.isCancelled != true) {
        final checked = verifier.verify(
          candidate: raw,
          source: source,
          fallbackText: segment.displayText,
          strict: strict,
        );
        return segment.copyWith(
          displayText: checked.verifiedText,
          spokenText: prepareSpokenText(
            checked.verifiedText,
            blockType: DocumentBlockType.bodyParagraph,
            settings: settings,
          ),
          isAiSummarized: true,
          isFactCheckVerified: checked.isValid,
          factCheckNote: checked.unverifiedNumbers.isNotEmpty
              ? 'Unverified numbers stripped: ${checked.unverifiedNumbers.join(', ')}'
              : null,
        );
      }
      return segment;
    }

    if (segment.modeRole == 'podcast_paragraph') {
      final source = segment.sourceTextForFactCheck ?? segment.displayText;
      final prompt = NumericVerifier.buildPodcastParagraphPrompt(
        source: source,
        hostMode: settings.readingRules.podcastHostMode,
        tone: settings.readingRules.podcastTone,
      );
      final raw = await provider.generateGrounded(
        prompt: prompt,
        temperature: 0.1,
        cancelToken: cancelToken,
      );
      if (raw != null &&
          raw.trim().isNotEmpty &&
          cancelToken?.isCancelled != true) {
        final checked = verifier.verify(
          candidate: raw,
          source: source,
          fallbackText: segment.displayText,
          strict: strict,
        );
        return segment.copyWith(
          displayText: checked.verifiedText,
          spokenText: prepareSpokenText(
            checked.verifiedText,
            blockType: DocumentBlockType.bodyParagraph,
            settings: settings,
          ),
          isAiSummarized: true,
          isFactCheckVerified: checked.isValid,
          factCheckNote: checked.unverifiedNumbers.isNotEmpty
              ? 'Unverified numbers stripped: ${checked.unverifiedNumbers.join(', ')}'
              : null,
        );
      }
      return segment;
    }

    if (segment.isFigureOrTableHighlight && segment.rawCaptionForAi != null) {
      final out = await provider.summarizeFigureOrTable(
        isTable: segment.blockType == DocumentBlockType.table,
        sanitizedCaption: segment.rawCaptionForAi!,
        surroundingContext: segment.surroundingContextForAi ?? '',
        cancelToken: cancelToken,
      );
      if (out.wasAiEnhanced &&
          out.text.isNotEmpty &&
          cancelToken?.isCancelled != true) {
        final src =
            '${segment.rawCaptionForAi!} ${segment.surroundingContextForAi ?? ''}';
        final checked = verifier.verify(
          candidate: out.text,
          source: src,
          fallbackText: segment.displayText,
          strict: strict,
        );
        final spoken = prepareSpokenText(
          checked.verifiedText,
          blockType: DocumentBlockType.bodyParagraph,
          settings: settings,
        );
        return segment.copyWith(
          displayText: checked.verifiedText,
          spokenText: spoken,
          isAiSummarized: true,
          isFactCheckVerified: checked.isValid,
          factCheckNote: checked.unverifiedNumbers.isNotEmpty
              ? 'Unverified numbers stripped: ${checked.unverifiedNumbers.join(', ')}'
              : null,
        );
      }
    } else if (segment.blockType == DocumentBlockType.bodyParagraph &&
        segment.displayText.length >= 120) {
      final out = await provider.narrateProseChunk(
        sanitizedChunk: segment.displayText,
        cancelToken: cancelToken,
      );
      if (out.wasAiEnhanced &&
          out.text.isNotEmpty &&
          cancelToken?.isCancelled != true) {
        final checked = verifier.verify(
          candidate: out.text,
          source: segment.displayText,
          fallbackText: segment.displayText,
          strict: strict,
        );
        final spoken = prepareSpokenText(
          checked.verifiedText,
          blockType: DocumentBlockType.bodyParagraph,
          settings: settings,
        );
        return segment.copyWith(
          displayText: checked.verifiedText,
          spokenText: spoken,
          isAiSummarized: true,
          isFactCheckVerified: checked.isValid,
          factCheckNote: checked.unverifiedNumbers.isNotEmpty
              ? 'Unverified numbers stripped: ${checked.unverifiedNumbers.join(', ')}'
              : null,
        );
      }
    }
    return segment;
  }

  /// Maps a cleaned sentence back to its original PDF line bounding box(es)
  /// stored in [block.lineRects], so live highlighting stays aligned even after
  /// citation stripping, hyphen rejoining, and cross-page paragraph wraps.
  ({int pageNumber, NormalizedRect? bounds, List<PageHighlightRect> rects})
  _mapSentenceToHighlightRects({
    required DocumentBlock block,
    required String sentence,
    required String cleanFullText,
    required int cleanStart,
    required int cleanEnd,
  }) {
    if (block.lineRects.isEmpty) {
      return (
        pageNumber: block.pageNumber,
        bounds: block.bounds,
        rects: block.bounds != null
            ? [
                PageHighlightRect(
                  pageNumber: block.pageNumber,
                  bounds: block.bounds!,
                ),
              ]
            : const [],
      );
    }

    final rawLen = block.cleanText.isNotEmpty
        ? block.cleanText.length
        : block.lineRects.last.endOffset;
    final cleanLen = math.max(1, cleanFullText.length);

    // 1. Try direct word-anchor matching in block.cleanText for exact alignment
    //    (strip leading/trailing punctuation so stripped citations like "staging [12]." still match "staging")
    int mappedStart = ((cleanStart / cleanLen) * rawLen).floor();
    int mappedEnd = ((cleanEnd / cleanLen) * rawLen).ceil();

    final words = sentence
        .split(RegExp(r'\s+'))
        .map((w) => w.replaceAll(RegExp(r'^[^A-Za-z0-9]+|[^A-Za-z0-9]+$'), ''))
        .where((w) => w.length >= 2)
        .toList();
    if (words.isNotEmpty && block.cleanText.isNotEmpty) {
      final anchorStart = words.take(3).join(' ');
      final searchFrom = math.max(0, mappedStart - 60);
      final hitStart = block.cleanText.indexOf(anchorStart, searchFrom);
      if (hitStart >= 0) {
        mappedStart = hitStart;
      }
      final anchorEnd = words.length >= 3
          ? words.sublist(words.length - 3).join(' ')
          : words.last;
      final hitEnd = block.cleanText.indexOf(anchorEnd, mappedStart);
      if (hitEnd >= 0) {
        mappedEnd = hitEnd + anchorEnd.length;
      }
    }

    if (mappedEnd <= mappedStart) {
      mappedEnd = math.min(rawLen, mappedStart + math.max(1, sentence.length));
    }

    final matched = <PageHighlightRect>[];
    for (final lr in block.lineRects) {
      final overlaps = lr.endOffset > mappedStart && lr.startOffset < mappedEnd;
      if (overlaps) {
        matched.add(
          PageHighlightRect(pageNumber: lr.pageNumber, bounds: lr.bounds),
        );
      }
    }

    if (matched.isEmpty) {
      // Fallback to nearest line rect by offset
      TextLineRect best = block.lineRects.first;
      var bestDist = (best.startOffset - mappedStart).abs();
      for (final lr in block.lineRects) {
        final d = (lr.startOffset - mappedStart).abs();
        if (d < bestDist) {
          best = lr;
          bestDist = d;
        }
      }
      matched.add(
        PageHighlightRect(pageNumber: best.pageNumber, bounds: best.bounds),
      );
    }

    final primaryPage = matched.first.pageNumber;
    final primaryPageRects = matched.where((r) => r.pageNumber == primaryPage);
    var left = 1.0;
    var top = 1.0;
    var right = 0.0;
    var bottom = 0.0;
    for (final r in primaryPageRects) {
      left = math.min(left, r.bounds.left);
      top = math.min(top, r.bounds.top);
      right = math.max(right, r.bounds.right);
      bottom = math.max(bottom, r.bounds.bottom);
    }
    final union = NormalizedRect(
      left: left.clamp(0.0, 1.0),
      top: top.clamp(0.0, 1.0),
      right: right.clamp(0.0, 1.0),
      bottom: bottom.clamp(0.0, 1.0),
    );
    return (pageNumber: primaryPage, bounds: union, rects: matched);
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
