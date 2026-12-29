import 'dart:math' as math;

import '../core/models/parsed_document.dart';
import '../reading_engine/equation_detector.dart';
import 'layout_models.dart';

class _TextLine {
  _TextLine({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    required this.fontSize,
    required this.pageNumber,
    required this.pageWidth,
    required this.pageHeight,
    this.columnIndex = 0,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final double fontSize;
  final int pageNumber;
  final double pageWidth;
  final double pageHeight;
  final int columnIndex;

  double get width => right - left;
  double get height => bottom - top;
  double get widthRatio => pageWidth > 0 ? width / pageWidth : 1.0;
  double get leftRatio => pageWidth > 0 ? left / pageWidth : 0.0;
  double get rightRatio => pageWidth > 0 ? right / pageWidth : 1.0;
  double get topRatio => pageHeight > 0 ? top / pageHeight : 0.0;
  double get bottomRatio => pageHeight > 0 ? bottom / pageHeight : 0.0;

  NormalizedRect toNormalizedRect() => NormalizedRect(
    left: (left / pageWidth).clamp(0.0, 1.0),
    top: (top / pageHeight).clamp(0.0, 1.0),
    right: (right / pageWidth).clamp(0.0, 1.0),
    bottom: (bottom / pageHeight).clamp(0.0, 1.0),
  );
}

/// Structured scientific PDF parser.
///
/// Transforms raw 2D page layouts into an accurate hierarchical academic paper:
/// - True single-column and two-column reading order (never mixes columns)
/// - Running header/footer and page number detection
/// - Title, authors, DOI, year, abstract, and keyword extraction
/// - Universal section, subsection, and nested subsubsection detection
/// - Discussion, Limitations, Future Work, Conclusion always preserved
/// - Standalone equation, table, figure caption, footnote, and reference tagging
class ScientificDocumentParser {
  const ScientificDocumentParser({
    this.equationDetector = const EquationDetector(),
  });

  final EquationDetector equationDetector;

  static final RegExp _doiRegex = RegExp(
    r'\b(10\.\d{4,9}/[-._;()/:A-Za-z0-9]+)\b',
  );
  static final RegExp _yearRegex = RegExp(r'\b(19[5-9]\d|20[0-3]\d)\b');
  static final RegExp _pageNumberOnlyRegex = RegExp(
    r'^(?:page\s*)?\d{1,4}(?:\s*(?:/|of)\s*\d{1,4})?$',
    caseSensitive: false,
  );
  static final RegExp _referencesHeadingRegex = RegExp(
    r'^(?:(?:\d+|[IVXLCDM]+)\.?\s+)?(?:references|bibliography|works\s+cited|literature\s+cited|selected\s+references)\s*$',
    caseSensitive: false,
  );
  static final RegExp _abstractHeadingRegex = RegExp(
    r'^(?:abstract|summary)\s*[:.\-—–]?\s*$',
    caseSensitive: false,
  );
  static final RegExp _inlineAbstractRegex = RegExp(
    r'^(?:abstract|summary)\s*[:.\-—–]+\s*(.+)$',
    caseSensitive: false,
  );
  static final RegExp _figureCaptionRegex = RegExp(
    r'^(?:fig(?:ure)?\.?\s*\d+[a-z]?|scheme\s*\d+|plate\s*\d+)\s*[:.\-—–]',
    caseSensitive: false,
  );
  static final RegExp _tableCaptionRegex = RegExp(
    r'^(?:table\s*\d+[a-z]?|tab\.?\s*\d+)\s*[:.\-—–]',
    caseSensitive: false,
  );
  static final RegExp _keywordsRegex = RegExp(
    r'^(?:keywords?|index\s+terms?)\s*[:.\-—–]\s*(.+)$',
    caseSensitive: false,
  );
  static final RegExp _copyrightPublisherRegex = RegExp(
    r'(?:©|\bcopyright\b|\ball\s+rights\s+reserved\b|\bpreprint\b|\barxiv:\d|\belsevier\b|\bspringer\b|\bieee\b.*\bpermission|\bcreative\s+commons\b|\bcc\s+by\b|\bpublished\s+by\b|\bdownloaded\s+from\b|\bdoi:\s*10\.)',
    caseSensitive: false,
  );
  static final RegExp _numberedHeadingRegex = RegExp(
    r'^(\d+(?:\.\d+)*|[IVXLCDM]+|[A-Z])\.?\s+([A-Za-z].+)$',
  );
  static final RegExp _knownSectionNameRegex = RegExp(
    r'^(?:introduction|background|related\s+work|literature\s+review|preliminaries|problem\s+(?:statement|formulation)|theory|theoretical\s+framework|mathematical\s+formulation|methods?|methodology|materials?\s+and\s+methods?|experimental\s+(?:setup|design|methods?|results?)|experiments?|data(?:\s+and\s+methods?)?|dataset|implementation|model|architecture|results?|results?\s+and\s+discussion|evaluation|analysis|discussion|limitations?|future\s+work|conclusions?|concluding\s+remarks|summary\s+and\s+conclusions?|acknowledg(?:e)?ments?|ethics\s+statement|broader\s+impact|appendix(?:\s+[A-Z0-9]+.*)?|appendices|supplementary\s+material)$',
    caseSensitive: false,
  );
  static final RegExp _affiliationHintRegex = RegExp(
    r'(?:@|university|institute|department\s+of|faculty\s+of|laboratory|school\s+of|hospital|medical\s+center|correspondence\s*:|orcid)',
    caseSensitive: false,
  );
  static final RegExp _referenceEntryStartRegex = RegExp(
    r'^(?:\[\d+\]|\d+\.\s+[A-Z][a-z]+,?\s+[A-Z]\.|[A-Z][a-z]+,\s+[A-Z]\.)',
  );

  ParsedDocument parse({
    required String paperId,
    required ExtractedDocumentLayout layout,
    String fallbackTitle = '',
  }) {
    final totalSpans = layout.pages.fold<int>(0, (s, p) => s + p.spans.length);
    if (totalSpans == 0) {
      return ParsedDocument(
        paperId: paperId,
        detectedTitle: fallbackTitle,
        detectedAuthors: const [],
        sections: const [],
        blocks: const [],
        isTwoColumn: false,
        isScanned: layout.pageCount > 0,
        pageCount: layout.pageCount,
        parsedAt: DateTime.now(),
      );
    }

    // 1. Reconstruct lines per page (grouping spans sharing same y baseline)
    final linesByPage = <int, List<_TextLine>>{};
    final allLines = <_TextLine>[];
    var twoColumnPages = 0;

    for (final page in layout.pages) {
      final rawLines = _buildLinesForPage(page);
      final isTwoCol = _detectTwoColumnPage(rawLines, page.pageWidth);
      if (isTwoCol) twoColumnPages++;
      final ordered = isTwoCol
          ? _orderTwoColumnLines(rawLines, page.pageWidth)
          : _orderSingleColumnLines(rawLines);
      linesByPage[page.pageNumber] = ordered;
      allLines.addAll(ordered);
    }

    final isDocumentTwoColumn =
        layout.pageCount > 0 && (twoColumnPages / layout.pageCount) >= 0.35;

    // 2. Estimate statistical body font size (weighted by character count)
    final bodyFontSize = _estimateBodyFontSize(allLines);

    // 3. Identify repeated running headers & footers across pages
    final repeatedHeaderTexts = _findRepeatedMarginLines(
      linesByPage,
      isTop: true,
    );
    final repeatedFooterTexts = _findRepeatedMarginLines(
      linesByPage,
      isTop: false,
    );

    // 4. Detect title and authors on Page 1
    final page1Lines = linesByPage[1] ?? const <_TextLine>[];
    final titleResult = _detectTitleOnPageOne(
      page1Lines,
      bodyFontSize: bodyFontSize,
      repeatedHeaders: repeatedHeaderTexts,
      fallbackTitle: layout.pdfMetadataTitle?.trim().isNotEmpty == true
          ? layout.pdfMetadataTitle!.trim()
          : fallbackTitle,
    );

    // 5. Extract DOI, year, journal, keywords from page 1 + raw text
    final firstPageFullText = page1Lines.map((l) => l.text).join('\n');
    final detectedDoi = _doiRegex.firstMatch(firstPageFullText)?.group(1) ?? '';
    final detectedYear = _extractPublicationYear(firstPageFullText);
    final detectedAuthors = _detectAuthorsOnPageOne(
      page1Lines,
      titleLineIndices: titleResult.lineIndices,
      bodyFontSize: bodyFontSize,
      fallbackAuthor: layout.pdfMetadataAuthor,
    );
    final detectedKeywords = _extractKeywords(firstPageFullText);

    // 6. Group ordered lines into semantic blocks while tracking sections
    final blocks = <DocumentBlock>[];
    final sections = <DocumentSection>[];
    var blockIndex = 0;
    var inReferences = false;
    var inAbstract = false;
    var titleEmitted = false;
    String? currentSectionId;
    String? currentSectionTitle;

    // Emit detected title block ONCE at index 0 if found
    if (titleResult.title.isNotEmpty) {
      blocks.add(
        DocumentBlock(
          id: 'blk_$blockIndex',
          index: blockIndex,
          type: DocumentBlockType.title,
          rawText: titleResult.title,
          cleanText: _normalizeWhitespace(titleResult.title),
          pageNumber: 1,
          bounds: titleResult.bounds,
          includeInDefaultNarration: true,
        ),
      );
      blockIndex++;
      titleEmitted = true;
    }

    // Track lines buffered into current paragraph
    final paragraphBuffer = <_TextLine>[];
    DocumentBlockType? bufferType;

    void flushParagraph() {
      if (paragraphBuffer.isEmpty) return;
      final joined = _joinParagraphLines(paragraphBuffer);
      final cleaned = _normalizeWhitespace(joined);
      final bounds = _mergeBounds(paragraphBuffer);
      final pageNum = paragraphBuffer.first.pageNumber;
      final colIdx = paragraphBuffer.first.columnIndex;
      final type =
          bufferType ??
          (inReferences
              ? DocumentBlockType.referenceEntry
              : (inAbstract
                    ? DocumentBlockType.abstractBody
                    : DocumentBlockType.bodyParagraph));

      if (cleaned.isNotEmpty) {
        final finalType =
            (type == DocumentBlockType.bodyParagraph &&
                equationDetector.isStandaloneEquation(cleaned))
            ? DocumentBlockType.standaloneEquation
            : type;

        final includeDefault = switch (finalType) {
          DocumentBlockType.title ||
          DocumentBlockType.abstractHeading ||
          DocumentBlockType.abstractBody ||
          DocumentBlockType.sectionHeading ||
          DocumentBlockType.subsectionHeading ||
          DocumentBlockType.subsubsectionHeading ||
          DocumentBlockType.bodyParagraph => !inReferences,
          _ => false,
        };

        blocks.add(
          DocumentBlock(
            id: 'blk_$blockIndex',
            index: blockIndex,
            type: finalType,
            rawText: joined,
            cleanText: cleaned,
            pageNumber: pageNum,
            sectionId: currentSectionId,
            sectionTitle: currentSectionTitle,
            columnIndex: colIdx,
            bounds: bounds,
            includeInDefaultNarration: includeDefault,
          ),
        );
        blockIndex++;
      }

      paragraphBuffer.clear();
      bufferType = null;
    }

    for (final page in layout.pages) {
      final lines = linesByPage[page.pageNumber] ?? const <_TextLine>[];
      for (var li = 0; li < lines.length; li++) {
        final line = lines[li];
        final trimmed = line.text.trim();
        if (trimmed.isEmpty) continue;

        // Skip lines already captured as Page 1 title
        if (page.pageNumber == 1 && titleResult.lineIndices.contains(li)) {
          continue;
        }

        // Running headers, footers, page numbers
        final normalizedLower = _normalizeForRepetition(trimmed);
        if (line.topRatio <= 0.08 &&
            (_pageNumberOnlyRegex.hasMatch(trimmed) ||
                repeatedHeaderTexts.contains(normalizedLower) ||
                (titleEmitted &&
                    normalizedLower.length > 10 &&
                    titleResult.title.toLowerCase().contains(
                      normalizedLower,
                    )))) {
          flushParagraph();
          blocks.add(
            DocumentBlock(
              id: 'blk_$blockIndex',
              index: blockIndex,
              type: _pageNumberOnlyRegex.hasMatch(trimmed)
                  ? DocumentBlockType.pageNumber
                  : DocumentBlockType.runningHeader,
              rawText: trimmed,
              cleanText: trimmed,
              pageNumber: page.pageNumber,
              columnIndex: line.columnIndex,
              bounds: line.toNormalizedRect(),
              includeInDefaultNarration: false,
            ),
          );
          blockIndex++;
          continue;
        }

        if (line.bottomRatio >= 0.92 &&
            (_pageNumberOnlyRegex.hasMatch(trimmed) ||
                repeatedFooterTexts.contains(normalizedLower))) {
          flushParagraph();
          blocks.add(
            DocumentBlock(
              id: 'blk_$blockIndex',
              index: blockIndex,
              type: _pageNumberOnlyRegex.hasMatch(trimmed)
                  ? DocumentBlockType.pageNumber
                  : DocumentBlockType.runningFooter,
              rawText: trimmed,
              cleanText: trimmed,
              pageNumber: page.pageNumber,
              columnIndex: line.columnIndex,
              bounds: line.toNormalizedRect(),
              includeInDefaultNarration: false,
            ),
          );
          blockIndex++;
          continue;
        }

        // Copyright / Publisher / DOI notices
        if (_copyrightPublisherRegex.hasMatch(trimmed) &&
            trimmed.length < 220 &&
            (page.pageNumber == 1 ||
                line.topRatio < 0.12 ||
                line.bottomRatio > 0.88)) {
          flushParagraph();
          blocks.add(
            DocumentBlock(
              id: 'blk_$blockIndex',
              index: blockIndex,
              type: DocumentBlockType.publisherNotice,
              rawText: trimmed,
              cleanText: trimmed,
              pageNumber: page.pageNumber,
              columnIndex: line.columnIndex,
              bounds: line.toNormalizedRect(),
              includeInDefaultNarration: false,
            ),
          );
          blockIndex++;
          continue;
        }

        // Author / affiliation metadata lines on Page 1 before Abstract/Section 1
        if (page.pageNumber == 1 &&
            !inAbstract &&
            currentSectionId == null &&
            (detectedAuthors.any((a) => trimmed.contains(a)) ||
                _affiliationHintRegex.hasMatch(trimmed)) &&
            !_abstractHeadingRegex.hasMatch(trimmed) &&
            !_inlineAbstractRegex.hasMatch(trimmed)) {
          flushParagraph();
          blocks.add(
            DocumentBlock(
              id: 'blk_$blockIndex',
              index: blockIndex,
              type: DocumentBlockType.authorsMetadata,
              rawText: trimmed,
              cleanText: trimmed,
              pageNumber: page.pageNumber,
              columnIndex: line.columnIndex,
              bounds: line.toNormalizedRect(),
              includeInDefaultNarration: false,
            ),
          );
          blockIndex++;
          continue;
        }

        // Keywords line (metadata, skip narration)
        if (_keywordsRegex.hasMatch(trimmed) && page.pageNumber <= 2) {
          flushParagraph();
          inAbstract = false;
          blocks.add(
            DocumentBlock(
              id: 'blk_$blockIndex',
              index: blockIndex,
              type: DocumentBlockType.authorsMetadata,
              rawText: trimmed,
              cleanText: trimmed,
              pageNumber: page.pageNumber,
              columnIndex: line.columnIndex,
              bounds: line.toNormalizedRect(),
              includeInDefaultNarration: false,
            ),
          );
          blockIndex++;
          continue;
        }

        // References / Bibliography heading
        if (_referencesHeadingRegex.hasMatch(trimmed)) {
          flushParagraph();
          inAbstract = false;
          inReferences = true;
          final secId = 'sec_${sections.length}';
          currentSectionId = secId;
          currentSectionTitle = trimmed;
          blocks.add(
            DocumentBlock(
              id: 'blk_$blockIndex',
              index: blockIndex,
              type: DocumentBlockType.referencesHeading,
              rawText: trimmed,
              cleanText: trimmed,
              pageNumber: page.pageNumber,
              sectionId: secId,
              sectionTitle: trimmed,
              headingLevel: 1,
              columnIndex: line.columnIndex,
              bounds: line.toNormalizedRect(),
              includeInDefaultNarration: false,
            ),
          );
          sections.add(
            DocumentSection(
              id: secId,
              title: trimmed,
              level: 1,
              startBlockIndex: blockIndex,
              endBlockIndex: blockIndex,
              pageNumber: page.pageNumber,
              isReferences: true,
            ),
          );
          blockIndex++;
          continue;
        }

        // Inside references section: split each reference entry
        if (inReferences) {
          if (paragraphBuffer.isNotEmpty &&
              (_referenceEntryStartRegex.hasMatch(trimmed) ||
                  _startsNewParagraph(
                    paragraphBuffer.last,
                    line,
                    bodyFontSize,
                  ))) {
            flushParagraph();
          }
          bufferType = DocumentBlockType.referenceEntry;
          paragraphBuffer.add(line);
          continue;
        }

        // Abstract heading (standalone)
        if (_abstractHeadingRegex.hasMatch(trimmed) && page.pageNumber <= 2) {
          flushParagraph();
          inAbstract = true;
          final secId = 'sec_${sections.length}';
          currentSectionId = secId;
          currentSectionTitle = 'Abstract';
          blocks.add(
            DocumentBlock(
              id: 'blk_$blockIndex',
              index: blockIndex,
              type: DocumentBlockType.abstractHeading,
              rawText: trimmed,
              cleanText: 'Abstract',
              pageNumber: page.pageNumber,
              sectionId: secId,
              sectionTitle: 'Abstract',
              headingLevel: 1,
              columnIndex: line.columnIndex,
              bounds: line.toNormalizedRect(),
              includeInDefaultNarration: true,
            ),
          );
          sections.add(
            DocumentSection(
              id: secId,
              title: 'Abstract',
              level: 1,
              startBlockIndex: blockIndex,
              endBlockIndex: blockIndex,
              pageNumber: page.pageNumber,
            ),
          );
          blockIndex++;
          continue;
        }

        // Inline Abstract ("Abstract—In this paper...")
        final inlineAbs = _inlineAbstractRegex.firstMatch(trimmed);
        if (inlineAbs != null && page.pageNumber <= 2 && !inAbstract) {
          flushParagraph();
          inAbstract = true;
          final secId = 'sec_${sections.length}';
          currentSectionId = secId;
          currentSectionTitle = 'Abstract';
          blocks.add(
            DocumentBlock(
              id: 'blk_$blockIndex',
              index: blockIndex,
              type: DocumentBlockType.abstractHeading,
              rawText: 'Abstract',
              cleanText: 'Abstract',
              pageNumber: page.pageNumber,
              sectionId: secId,
              sectionTitle: 'Abstract',
              headingLevel: 1,
              columnIndex: line.columnIndex,
              bounds: line.toNormalizedRect(),
              includeInDefaultNarration: true,
            ),
          );
          sections.add(
            DocumentSection(
              id: secId,
              title: 'Abstract',
              level: 1,
              startBlockIndex: blockIndex,
              endBlockIndex: blockIndex,
              pageNumber: page.pageNumber,
            ),
          );
          blockIndex++;
          final bodyText = inlineAbs.group(1)?.trim() ?? '';
          if (bodyText.isNotEmpty) {
            bufferType = DocumentBlockType.abstractBody;
            paragraphBuffer.add(
              _TextLine(
                text: bodyText,
                left: line.left,
                top: line.top,
                right: line.right,
                bottom: line.bottom,
                fontSize: line.fontSize,
                pageNumber: line.pageNumber,
                pageWidth: line.pageWidth,
                pageHeight: line.pageHeight,
                columnIndex: line.columnIndex,
              ),
            );
          }
          continue;
        }

        // Figure captions & Table captions
        if (_figureCaptionRegex.hasMatch(trimmed)) {
          flushParagraph();
          bufferType = DocumentBlockType.figureCaption;
          paragraphBuffer.add(line);
          continue;
        }
        if (_tableCaptionRegex.hasMatch(trimmed)) {
          flushParagraph();
          bufferType = DocumentBlockType.table;
          paragraphBuffer.add(line);
          continue;
        }

        // Section / Subsection / Subsubsection heading detection
        final headingLevel = _detectHeadingLevel(line, bodyFontSize);
        if (headingLevel > 0) {
          flushParagraph();
          inAbstract = false;
          final secId = 'sec_${sections.length}';
          currentSectionId = secId;
          currentSectionTitle = trimmed;
          final headingType = switch (headingLevel) {
            1 => DocumentBlockType.sectionHeading,
            2 => DocumentBlockType.subsectionHeading,
            _ => DocumentBlockType.subsubsectionHeading,
          };
          blocks.add(
            DocumentBlock(
              id: 'blk_$blockIndex',
              index: blockIndex,
              type: headingType,
              rawText: trimmed,
              cleanText: _normalizeWhitespace(trimmed),
              pageNumber: page.pageNumber,
              sectionId: secId,
              sectionTitle: trimmed,
              headingLevel: headingLevel,
              columnIndex: line.columnIndex,
              bounds: line.toNormalizedRect(),
              includeInDefaultNarration: true,
            ),
          );
          sections.add(
            DocumentSection(
              id: secId,
              title: _normalizeWhitespace(trimmed),
              level: headingLevel,
              startBlockIndex: blockIndex,
              endBlockIndex: blockIndex,
              pageNumber: page.pageNumber,
            ),
          );
          blockIndex++;
          continue;
        }

        // Standalone equation line
        if (equationDetector.isStandaloneEquation(trimmed)) {
          flushParagraph();
          blocks.add(
            DocumentBlock(
              id: 'blk_$blockIndex',
              index: blockIndex,
              type: DocumentBlockType.standaloneEquation,
              rawText: trimmed,
              cleanText: trimmed,
              pageNumber: page.pageNumber,
              sectionId: currentSectionId,
              sectionTitle: currentSectionTitle,
              columnIndex: line.columnIndex,
              bounds: line.toNormalizedRect(),
              includeInDefaultNarration: false,
            ),
          );
          blockIndex++;
          continue;
        }

        // Footnotes (small font near bottom of page)
        if (line.bottomRatio > 0.83 &&
            line.fontSize < bodyFontSize * 0.84 &&
            RegExp(r'^(?:\d+|[*†‡§])\s+').hasMatch(trimmed)) {
          flushParagraph();
          blocks.add(
            DocumentBlock(
              id: 'blk_$blockIndex',
              index: blockIndex,
              type: DocumentBlockType.footnote,
              rawText: trimmed,
              cleanText: trimmed,
              pageNumber: page.pageNumber,
              sectionId: currentSectionId,
              sectionTitle: currentSectionTitle,
              columnIndex: line.columnIndex,
              bounds: line.toNormalizedRect(),
              includeInDefaultNarration: false,
            ),
          );
          blockIndex++;
          continue;
        }

        // Regular prose or continuation of caption/abstract
        if (paragraphBuffer.isNotEmpty) {
          final prev = paragraphBuffer.last;
          final startsNew = _startsNewParagraph(prev, line, bodyFontSize);
          final captionEnded =
              (bufferType == DocumentBlockType.figureCaption ||
                  bufferType == DocumentBlockType.table) &&
              (startsNew || line.columnIndex != prev.columnIndex);
          if (startsNew || captionEnded) {
            flushParagraph();
          }
        }

        bufferType ??= inAbstract
            ? DocumentBlockType.abstractBody
            : DocumentBlockType.bodyParagraph;
        paragraphBuffer.add(line);
      }

      // Keep multi-page paragraph flow only if previous line didn't end a sentence
      if (paragraphBuffer.isNotEmpty) {
        final lastText = paragraphBuffer.last.text.trim();
        if (RegExp(r'[.!?:"”]$').hasMatch(lastText)) {
          flushParagraph();
        }
      }
    }
    flushParagraph();

    // Backfill section endBlockIndex
    final finalizedSections = <DocumentSection>[];
    for (var i = 0; i < sections.length; i++) {
      final sec = sections[i];
      final nextStart = (i + 1 < sections.length)
          ? sections[i + 1].startBlockIndex - 1
          : blocks.length - 1;
      finalizedSections.add(
        DocumentSection(
          id: sec.id,
          title: sec.title,
          level: sec.level,
          startBlockIndex: sec.startBlockIndex,
          endBlockIndex: math.max(sec.startBlockIndex, nextStart),
          pageNumber: sec.pageNumber,
          isReferences: sec.isReferences,
        ),
      );
    }

    // Aggregate detected abstract
    final detectedAbstract = blocks
        .where((b) => b.type == DocumentBlockType.abstractBody)
        .map((b) => b.cleanText)
        .join('\n\n')
        .trim();

    return ParsedDocument(
      paperId: paperId,
      detectedTitle: titleResult.title.isNotEmpty
          ? titleResult.title
          : fallbackTitle,
      detectedAuthors: detectedAuthors,
      detectedAbstract: detectedAbstract,
      detectedDoi: detectedDoi,
      detectedYear: detectedYear,
      detectedKeywords: detectedKeywords,
      sections: finalizedSections,
      blocks: blocks,
      isTwoColumn: isDocumentTwoColumn,
      isScanned: false,
      pageCount: layout.pageCount,
      parsedAt: DateTime.now(),
    );
  }

  // ---------------------------------------------------------------------------
  // GEOMETRIC LINE RECONSTRUCTION & TWO-COLUMN SEGMENTATION
  // ---------------------------------------------------------------------------

  List<_TextLine> _buildLinesForPage(ExtractedPageLayout page) {
    if (page.spans.isEmpty) return const [];

    // Sort spans roughly top-to-bottom, left-to-right
    final sorted = List<ExtractedTextSpan>.from(page.spans)
      ..sort((a, b) {
        final dy = a.centerY - b.centerY;
        if (dy.abs() > 3.5) return dy.compareTo(0);
        return a.left.compareTo(b.left);
      });

    // Cluster spans into horizontal lines, keeping left/right columns split
    // when there is a wide horizontal gap (> 4.5% of page width) between spans!
    final lines = <_TextLine>[];
    final groups = <List<ExtractedTextSpan>>[];

    for (final span in sorted) {
      var placed = false;
      for (
        var i = groups.length - 1;
        i >= math.max(0, groups.length - 12);
        i--
      ) {
        final g = groups[i];
        final ref = g.last;
        final verticalTol = math.max(ref.height, span.height) * 0.55;
        final sameBaseline =
            (span.centerY - ref.centerY).abs() <= math.max(3.0, verticalTol);
        if (!sameBaseline) continue;

        // Check horizontal gap so two columns on the same y line are NEVER merged!
        final gap = span.left - ref.right;
        final maxInlineGap = math.max(
          page.pageWidth * 0.045,
          ref.estimatedFontSize * 2.2,
        );
        if (gap >= -ref.estimatedFontSize * 0.8 && gap <= maxInlineGap) {
          g.add(span);
          placed = true;
          break;
        }
      }
      if (!placed) {
        groups.add([span]);
      }
    }

    for (final g in groups) {
      g.sort((a, b) => a.left.compareTo(b.left));
      final sb = StringBuffer();
      var left = g.first.left;
      var top = g.first.top;
      var right = g.first.right;
      var bottom = g.first.bottom;
      var weightedFontSum = 0.0;
      var charCount = 0;

      for (var i = 0; i < g.length; i++) {
        final s = g[i];
        if (i > 0) {
          final prev = g[i - 1];
          final gap = s.left - prev.right;
          final spaceThreshold = math.max(1.2, prev.estimatedFontSize * 0.16);
          if (gap > spaceThreshold &&
              !sb.toString().endsWith(' ') &&
              !s.text.startsWith(' ')) {
            sb.write(' ');
          }
        }
        sb.write(s.text);
        left = math.min(left, s.left);
        top = math.min(top, s.top);
        right = math.max(right, s.right);
        bottom = math.max(bottom, s.bottom);
        final len = s.text.trim().length;
        weightedFontSum += s.estimatedFontSize * len;
        charCount += len;
      }

      final text = sb.toString().trim();
      if (text.isEmpty) continue;
      lines.add(
        _TextLine(
          text: text,
          left: left,
          top: top,
          right: right,
          bottom: bottom,
          fontSize: charCount > 0 ? weightedFontSum / charCount : 10.0,
          pageNumber: page.pageNumber,
          pageWidth: page.pageWidth,
          pageHeight: page.pageHeight,
        ),
      );
    }

    return lines;
  }

  bool _detectTwoColumnPage(List<_TextLine> lines, double pageWidth) {
    if (lines.length < 6 || pageWidth <= 0) return false;
    final mid = pageWidth * 0.50;
    final margin = pageWidth * 0.03;
    var leftOnly = 0;
    var rightOnly = 0;
    var crossingMid = 0;

    for (final l in lines) {
      if (l.topRatio < 0.08 || l.bottomRatio > 0.92) continue;
      if (l.text.length < 10) continue;
      if (l.right <= mid + margin && l.widthRatio < 0.48) {
        leftOnly++;
      } else if (l.left >= mid - margin && l.widthRatio < 0.48) {
        rightOnly++;
      } else if (l.left < mid - margin && l.right > mid + margin) {
        crossingMid++;
      }
    }

    return leftOnly >= 3 &&
        rightOnly >= 3 &&
        (leftOnly + rightOnly) > crossingMid * 1.3;
  }

  List<_TextLine> _orderSingleColumnLines(List<_TextLine> lines) {
    final sorted = List<_TextLine>.from(lines)
      ..sort((a, b) {
        final dy = a.top - b.top;
        if (dy.abs() > 2.5) return dy.compareTo(0);
        return a.left.compareTo(b.left);
      });
    return sorted;
  }

  /// Segments a two-column page into alternating full-width bands (e.g. Title,
  /// Authors, full-width Abstract/Figure) and dual-column zones where the ENTIRE
  /// left column is read top-to-bottom before the right column!
  List<_TextLine> _orderTwoColumnLines(
    List<_TextLine> lines,
    double pageWidth,
  ) {
    final mid = pageWidth * 0.50;
    final gutterAllowance = pageWidth * 0.025;

    final byY = List<_TextLine>.from(lines)
      ..sort((a, b) => a.top.compareTo(b.top));

    bool isFullWidth(_TextLine l) {
      final spansCenter =
          l.left < mid - pageWidth * 0.06 && l.right > mid + pageWidth * 0.06;
      return spansCenter && l.widthRatio >= 0.48;
    }

    final result = <_TextLine>[];
    final zoneLeft = <_TextLine>[];
    final zoneRight = <_TextLine>[];

    void flushZone() {
      zoneLeft.sort((a, b) => a.top.compareTo(b.top));
      zoneRight.sort((a, b) => a.top.compareTo(b.top));
      result.addAll(
        zoneLeft.map(
          (l) => _TextLine(
            text: l.text,
            left: l.left,
            top: l.top,
            right: l.right,
            bottom: l.bottom,
            fontSize: l.fontSize,
            pageNumber: l.pageNumber,
            pageWidth: l.pageWidth,
            pageHeight: l.pageHeight,
            columnIndex: 1,
          ),
        ),
      );
      result.addAll(
        zoneRight.map(
          (l) => _TextLine(
            text: l.text,
            left: l.left,
            top: l.top,
            right: l.right,
            bottom: l.bottom,
            fontSize: l.fontSize,
            pageNumber: l.pageNumber,
            pageWidth: l.pageWidth,
            pageHeight: l.pageHeight,
            columnIndex: 2,
          ),
        ),
      );
      zoneLeft.clear();
      zoneRight.clear();
    }

    for (final line in byY) {
      if (isFullWidth(line)) {
        flushZone();
        result.add(line);
      } else if (line.right <= mid + gutterAllowance ||
          ((line.left + line.right) / 2.0) < mid) {
        zoneLeft.add(line);
      } else {
        zoneRight.add(line);
      }
    }
    flushZone();
    return result;
  }

  // ---------------------------------------------------------------------------
  // HEURISTICS: FONT SIZE, HEADERS, TITLE, HEADINGS, PARAGRAPH BOUNDARIES
  // ---------------------------------------------------------------------------

  double _estimateBodyFontSize(List<_TextLine> allLines) {
    final buckets = <int, int>{};
    for (final l in allLines) {
      if (l.text.length < 25) continue;
      final rounded = (l.fontSize * 2).round(); // 0.5pt precision
      buckets[rounded] = (buckets[rounded] ?? 0) + l.text.length;
    }
    if (buckets.isEmpty) {
      return allLines.isNotEmpty ? allLines.first.fontSize : 10.0;
    }
    var bestBucket = 20;
    var maxWeight = -1;
    buckets.forEach((bucket, weight) {
      if (weight > maxWeight) {
        maxWeight = weight;
        bestBucket = bucket;
      }
    });
    return bestBucket / 2.0;
  }

  Set<String> _findRepeatedMarginLines(
    Map<int, List<_TextLine>> linesByPage, {
    required bool isTop,
  }) {
    if (linesByPage.length < 2) return const {};
    final counts = <String, int>{};
    for (final lines in linesByPage.values) {
      final seenOnPage = <String>{};
      for (final l in lines) {
        final inBand = isTop ? l.topRatio <= 0.08 : l.bottomRatio >= 0.92;
        if (!inBand) continue;
        final key = _normalizeForRepetition(l.text);
        if (key.length < 3 || seenOnPage.contains(key)) continue;
        seenOnPage.add(key);
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
    return counts.entries.where((e) => e.value >= 2).map((e) => e.key).toSet();
  }

  String _normalizeForRepetition(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'\b\d+\b'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  ({String title, Set<int> lineIndices, NormalizedRect? bounds})
  _detectTitleOnPageOne(
    List<_TextLine> page1Lines, {
    required double bodyFontSize,
    required Set<String> repeatedHeaders,
    required String fallbackTitle,
  }) {
    if (page1Lines.isEmpty) {
      return (title: fallbackTitle, lineIndices: <int>{}, bounds: null);
    }

    // Look in top 45% of page 1 for largest font size cluster (ignoring tiny headers/copyright)
    double maxFont = 0;
    for (var i = 0; i < page1Lines.length; i++) {
      final l = page1Lines[i];
      if (l.topRatio > 0.45) continue;
      if (l.topRatio < 0.05 &&
          repeatedHeaders.contains(_normalizeForRepetition(l.text))) {
        continue;
      }
      if (_copyrightPublisherRegex.hasMatch(l.text)) continue;
      if (l.text.trim().length < 4) continue;
      if (l.fontSize > maxFont) {
        maxFont = l.fontSize;
      }
    }

    if (maxFont < bodyFontSize * 1.12) {
      // Fallback: pick first non-header substantive line near top
      for (var i = 0; i < math.min(6, page1Lines.length); i++) {
        final t = page1Lines[i].text.trim();
        if (t.length >= 12 &&
            !_copyrightPublisherRegex.hasMatch(t) &&
            !_abstractHeadingRegex.hasMatch(t)) {
          return (
            title: _normalizeWhitespace(t),
            lineIndices: {i},
            bounds: page1Lines[i].toNormalizedRect(),
          );
        }
      }
      return (title: fallbackTitle, lineIndices: <int>{}, bounds: null);
    }

    final titleLines = <_TextLine>[];
    final titleIndices = <int>{};
    for (var i = 0; i < page1Lines.length; i++) {
      final l = page1Lines[i];
      if (l.topRatio > 0.45) break;
      if (_abstractHeadingRegex.hasMatch(l.text.trim()) ||
          _inlineAbstractRegex.hasMatch(l.text.trim())) {
        break;
      }
      if (l.fontSize >= maxFont * 0.90 &&
          !_copyrightPublisherRegex.hasMatch(l.text)) {
        if (titleLines.isNotEmpty &&
            (l.top - titleLines.last.bottom) > maxFont * 1.8) {
          break;
        }
        titleLines.add(l);
        titleIndices.add(i);
      } else if (titleLines.isNotEmpty) {
        break;
      }
    }

    if (titleLines.isEmpty) {
      return (title: fallbackTitle, lineIndices: <int>{}, bounds: null);
    }

    final joined = _normalizeWhitespace(_joinParagraphLines(titleLines));
    return (
      title: joined,
      lineIndices: titleIndices,
      bounds: _mergeBounds(titleLines),
    );
  }

  List<String> _detectAuthorsOnPageOne(
    List<_TextLine> page1Lines, {
    required Set<int> titleLineIndices,
    required double bodyFontSize,
    String? fallbackAuthor,
  }) {
    if (page1Lines.isEmpty) {
      return fallbackAuthor != null && fallbackAuthor.trim().isNotEmpty
          ? [fallbackAuthor.trim()]
          : const [];
    }
    final afterTitleStart = titleLineIndices.isEmpty
        ? 0
        : titleLineIndices.reduce(math.max) + 1;

    final candidateLines = <String>[];
    for (
      var i = afterTitleStart;
      i < math.min(page1Lines.length, afterTitleStart + 6);
      i++
    ) {
      final t = page1Lines[i].text.trim();
      if (_abstractHeadingRegex.hasMatch(t) ||
          _inlineAbstractRegex.hasMatch(t) ||
          _numberedHeadingRegex.hasMatch(t) ||
          _knownSectionNameRegex.hasMatch(t)) {
        break;
      }
      if (_affiliationHintRegex.hasMatch(t) ||
          _copyrightPublisherRegex.hasMatch(t)) {
        continue;
      }
      if (t.length >= 4 && t.length <= 160 && !t.endsWith('.')) {
        candidateLines.add(t);
      }
    }

    final authors = <String>[];
    final namePattern = RegExp(
      r'^[A-Z][a-zA-Z\-]+(?:\s+[A-Z]\.?)?(?:\s+[A-Z][a-zA-Z\-]+)+$',
    );
    for (final line in candidateLines) {
      final cleaned = line
          .replaceAll(RegExp(r'[*†‡§\d]+'), '')
          .replaceAll(RegExp(r'\band\b', caseSensitive: false), ',');
      for (final part in cleaned.split(RegExp(r'[,;]'))) {
        final name = part.trim();
        if (namePattern.hasMatch(name) && name.length <= 50) {
          authors.add(name);
        }
      }
    }

    if (authors.isNotEmpty) return authors;
    if (fallbackAuthor != null && fallbackAuthor.trim().isNotEmpty) {
      return fallbackAuthor
          .split(RegExp(r'[;,]'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return const [];
  }

  int? _extractPublicationYear(String firstPageText) {
    final matches = _yearRegex.allMatches(firstPageText);
    int? latest;
    final currentYear = DateTime.now().year + 1;
    for (final m in matches) {
      final y = int.tryParse(m.group(1) ?? '');
      if (y != null && y >= 1950 && y <= currentYear) {
        if (latest == null || y > latest) latest = y;
      }
    }
    return latest;
  }

  List<String> _extractKeywords(String firstPageText) {
    for (final rawLine in firstPageText.split('\n')) {
      final match = _keywordsRegex.firstMatch(rawLine.trim());
      if (match != null) {
        final tail = match.group(1) ?? '';
        return tail
            .split(RegExp(r'[;,·•]'))
            .map((e) => e.trim())
            .where((e) => e.length >= 2 && e.length <= 50)
            .toList();
      }
    }
    return const [];
  }

  /// Returns 0 if not a heading, 1 for top-level section, 2 for subsection,
  /// 3 for subsubsection. Never relies on a closed list of section names.
  int _detectHeadingLevel(_TextLine line, double bodyFontSize) {
    final text = line.text.trim();
    if (text.length < 3 || text.length > 110) return 0;
    if (text.endsWith('.') && !RegExp(r'^[A-Z0-9.]+$').hasMatch(text)) {
      // Sentences ending with a period are rarely headings (unless numbered like "1.")
      if (!_knownSectionNameRegex.hasMatch(
        text.substring(0, text.length - 1),
      )) {
        return 0;
      }
    }
    if (equationDetector.isStandaloneEquation(text)) return 0;

    // 1. Explicit hierarchical numbering: "1. Introduction", "2.1 Methods", "2.1.3 Details", "IV. DISCUSSION", "A. Setup"
    final numbered = _numberedHeadingRegex.firstMatch(text);
    if (numbered != null) {
      final prefix = numbered.group(1)!;
      final rest = numbered.group(2)!.trim();
      final wordCount = rest.split(RegExp(r'\s+')).length;
      if (wordCount <= 12 && !rest.endsWith(',')) {
        if (prefix.contains('.')) {
          final depth = prefix.split('.').where((p) => p.isNotEmpty).length;
          return depth.clamp(2, 3);
        }
        // Single capital letter ("A. Dataset") -> subsection
        if (RegExp(r'^[A-Z]$').hasMatch(prefix) && prefix != 'I') {
          return 2;
        }
        // Arabic number or Roman numeral ("1 Introduction", "III. RESULTS") -> top section
        // Guard against sentence starting with a year ("2024 Results show...")
        if (RegExp(r'^\d+$').hasMatch(prefix)) {
          final numVal = int.tryParse(prefix) ?? 99;
          if (numVal > 30) return 0;
        }
        return 1;
      }
    }

    // 2. Known academic section names even without numbering (Introduction, Discussion, Conclusion, etc.)
    if (_knownSectionNameRegex.hasMatch(text)) {
      return 1;
    }

    // 3. Visual heading detection: larger font than body + short standalone line
    final isLargerFont = line.fontSize >= bodyFontSize * 1.12;
    final wordCount = text.split(RegExp(r'\s+')).length;
    if (isLargerFont && wordCount <= 10 && RegExp(r'^[A-Z]').hasMatch(text)) {
      return line.fontSize >= bodyFontSize * 1.24 ? 1 : 2;
    }

    // 4. All-caps short standalone heading (e.g., "EXPERIMENTAL SETUP", "LIMITATIONS")
    if (text.length >= 5 &&
        text.length <= 45 &&
        wordCount <= 6 &&
        text == text.toUpperCase() &&
        RegExp(r'[A-Z]{4,}').hasMatch(text) &&
        !RegExp(r'\d{3,}').hasMatch(text)) {
      return 1;
    }

    return 0;
  }

  bool _startsNewParagraph(
    _TextLine prev,
    _TextLine curr,
    double bodyFontSize,
  ) {
    if (curr.pageNumber != prev.pageNumber) {
      return RegExp(r'[.!?]$').hasMatch(prev.text.trim());
    }
    if (curr.columnIndex != prev.columnIndex) {
      return RegExp(r'[.!?]$').hasMatch(prev.text.trim());
    }
    final verticalGap = curr.top - prev.bottom;
    if (verticalGap > bodyFontSize * 0.95) {
      return true;
    }
    // First-line indentation check
    final indent = curr.left - prev.left;
    if (indent > bodyFontSize * 1.0 &&
        RegExp(r'[.!?:]$').hasMatch(prev.text.trim())) {
      return true;
    }
    // Short previous line ending a sentence
    if (prev.widthRatio < 0.34 &&
        RegExp(r'[.!?]$').hasMatch(prev.text.trim()) &&
        verticalGap > bodyFontSize * 0.25) {
      return true;
    }
    return false;
  }

  String _joinParagraphLines(List<_TextLine> lines) {
    final sb = StringBuffer();
    for (var i = 0; i < lines.length; i++) {
      final chunk = lines[i].text.trim();
      if (chunk.isEmpty) continue;
      if (sb.isEmpty) {
        sb.write(chunk);
        continue;
      }
      final current = sb.toString();
      // De-hyphenate wrapped words like "compu-\ntational" -> "computational"
      if (current.endsWith('-') &&
          !current.endsWith(' -') &&
          RegExp(r'[A-Za-z]-$').hasMatch(current) &&
          RegExp(r'^[a-z]').hasMatch(chunk)) {
        final trimmed = current.substring(0, current.length - 1);
        sb
          ..clear()
          ..write(trimmed)
          ..write(chunk);
      } else {
        sb
          ..write(' ')
          ..write(chunk);
      }
    }
    return sb.toString();
  }

  NormalizedRect _mergeBounds(List<_TextLine> lines) {
    var left = 1.0;
    var top = 1.0;
    var right = 0.0;
    var bottom = 0.0;
    final firstPage = lines.first.pageNumber;
    for (final l in lines) {
      if (l.pageNumber != firstPage) break;
      final r = l.toNormalizedRect();
      left = math.min(left, r.left);
      top = math.min(top, r.top);
      right = math.max(right, r.right);
      bottom = math.max(bottom, r.bottom);
    }
    return NormalizedRect(
      left: left.clamp(0.0, 1.0),
      top: top.clamp(0.0, 1.0),
      right: right.clamp(0.0, 1.0),
      bottom: bottom.clamp(0.0, 1.0),
    );
  }

  String _normalizeWhitespace(String input) {
    return input
        .replaceAll('\u00AD', '') // soft hyphen
        .replaceAll('\uFB01', 'fi')
        .replaceAll('\uFB02', 'fl')
        .replaceAll('\uFB00', 'ff')
        .replaceAll('\uFB03', 'ffi')
        .replaceAll('\uFB04', 'ffl')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
