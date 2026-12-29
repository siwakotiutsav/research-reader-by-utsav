import '../ai_engine/smart_narration_provider.dart';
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
    if (authors.length > 1) {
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
        .split(RegExp(r',|;|\band\b|\b&\b', caseSensitive: false))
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

    for (var i = 0; i < document.blocks.length; i++) {
      final block = document.blocks[i];

      // References / Bibliography boundary
      if (block.type == DocumentBlockType.referencesHeading ||
          block.type == DocumentBlockType.referenceEntry) {
        reachedReferences = true;
        if (settings.skipReferencesSection) continue;
      }
      if (reachedReferences && settings.skipReferencesSection) {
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

        if (isFigure && settings.skipFigureCaptions) continue;
        if (!isFigure && settings.skipTables) continue;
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
          final chunk0Display = settings.researchPaperMode
              ? formatTitleAndAuthorChunk(
                  title: titleDisplay,
                  authors: document.detectedAuthors,
                )
              : titleDisplay;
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

  /// Processes ONE logical segment through the platform-aware
  /// [SmartNarrationProvider] (Desktop Ollama Qwen3 / Android AICore Gemini Nano
  /// / LAN Ollama -> Deterministic Sanitizer fallback).
  Future<NarrationSegment> enrichSegmentWithProvider({
    required NarrationSegment segment,
    required NarrationSettings settings,
    required SmartNarrationProvider provider,
    CancellationToken? cancelToken,
  }) async {
    if (!settings.enableAiSmartReading || cancelToken?.isCancelled == true) {
      return segment;
    }
    if (segment.isAiSummarized) return segment;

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
        final spoken = prepareSpokenText(
          out.text,
          blockType: DocumentBlockType.bodyParagraph,
          settings: settings,
        );
        return segment.copyWith(
          displayText: out.text,
          spokenText: spoken,
          isAiSummarized: true,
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
        final spoken = prepareSpokenText(
          out.text,
          blockType: DocumentBlockType.bodyParagraph,
          settings: settings,
        );
        return segment.copyWith(
          displayText: out.text,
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
