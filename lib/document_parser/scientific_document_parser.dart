import 'dart:isolate';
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

/// Layout-aware scientific PDF parser with dynamic X-gutter column clustering.
///
/// Features:
/// - Runs off the main UI thread via [parseInBackground]
/// - Dynamic X-projection gutter detection for symmetric & asymmetric
///   two-column papers (never mixes columns)
/// - Seamless paragraph continuity across column 1 -> column 2 AND across
///   page N column 2 -> page N+1 column 1 when a sentence wraps across breaks
/// - Strips running headers, footers, page numbers, watermarks, footnotes,
///   ORCIDs, emails, and raw numeric table cell grids
/// - Accurate Title, First Author, Abstract, universal sections/subsections,
///   Figures, Tables, Equations, Discussion, Conclusion, and References boundary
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
    r'^(?:page\s*)?[-–—]?\s*\d{1,4}\s*[-–—]?(?:\s*(?:/|of)\s*\d{1,4})?$',
    caseSensitive: false,
  );
  static final RegExp _watermarkRegex = RegExp(
    r'^(?:draft|confidential|preprint|under\s+review|accepted\s+manuscript|author\s+manuscript|uncorrected\s+proof|do\s+not\s+distribute|submitted\s+to\s+.+|arxiv:\d{4}\.\d{4,5}(?:v\d+)?.*)$',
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
    r'(?:©|\bcopyright\b|\ball\s+rights\s+reserved\b|\bpreprint\b|\barxiv:\d|\belsevier\b|\bspringer\b|\bieee\b.*\bpermission|\bcreative\s+commons\b|\bcc\s+by\b|\bpublished\s+by\b|\bdownloaded\s+from\b|\bdoi:\s*10\.|\borcid\b|\b0000-\d{4}-\d{4}-\d{3}[\dX]\b|\bmanuscript\s+received\b|\baccepted\s+\d)',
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
    r'(?:@|university|institute|department\s+of|faculty\s+of|laboratory|school\s+of|hospital|medical\s+center|correspondence\s*:|orcid|equal\s+contribution|corresponding\s+author)',
    caseSensitive: false,
  );
  static final RegExp _referenceEntryStartRegex = RegExp(
    r'^(?:\[\d+\]|\d+\.\s+[A-Z][a-z]+,?\s+[A-Z]\.|[A-Z][a-z]+,\s+[A-Z]\.)',
  );

  /// Offloads full geometric parsing to a background isolate so the Flutter UI
  /// thread remains completely responsive during PDF import/opening.
  Future<ParsedDocument> parseInBackground({
    required String paperId,
    required ExtractedDocumentLayout layout,
    String fallbackTitle = '',
  }) {
    return Isolate.run(
      () => const ScientificDocumentParser().parse(
        paperId: paperId,
        layout: layout,
        fallbackTitle: fallbackTitle,
      ),
    );
  }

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

    // 1. Reconstruct lines per page with dynamic X-gutter multi-column clustering
    final linesByPage = <int, List<_TextLine>>{};
    final allLines = <_TextLine>[];
    var twoColumnPages = 0;

    for (final page in layout.pages) {
      final rawLines = _buildLinesForPage(page);
      final gutterX = _detectColumnGutterX(rawLines, page.pageWidth);
      if (gutterX != null) {
        twoColumnPages++;
        final ordered = _orderTwoColumnLines(
          rawLines,
          page.pageWidth,
          gutterX: gutterX,
        );
        linesByPage[page.pageNumber] = ordered;
        allLines.addAll(ordered);
      } else {
        final ordered = _orderSingleColumnLines(rawLines);
        linesByPage[page.pageNumber] = ordered;
        allLines.addAll(ordered);
      }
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

    // 5. Extract DOI, year, authors, keywords from Page 1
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

    final paragraphBuffer = <_TextLine>[];
    DocumentBlockType? bufferType;

    void flushParagraph() {
      if (paragraphBuffer.isEmpty) return;
      final joinedResult = _joinParagraphLinesWithRects(paragraphBuffer);
      final joined = joinedResult.text;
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
        var finalType = type;
        if (type == DocumentBlockType.bodyParagraph) {
          if (equationDetector.isStandaloneEquation(cleaned)) {
            finalType = DocumentBlockType.standaloneEquation;
          } else if (_looksLikeRawTableCells(cleaned)) {
            finalType = DocumentBlockType.table;
          }
        }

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
            lineRects: joinedResult.lineRects,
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

        if (page.pageNumber == 1 && titleResult.lineIndices.contains(li)) {
          continue;
        }

        // Watermarks (DRAFT, CONFIDENTIAL, arXiv stamp, etc.)
        if (_watermarkRegex.hasMatch(trimmed)) {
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
          // Do NOT break an active paragraph wrapping across pages!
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

        // Copyright / Publisher / DOI / ORCID notices
        if (_copyrightPublisherRegex.hasMatch(trimmed) &&
            trimmed.length < 240 &&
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

        // Keywords line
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

        // Raw numeric table cell line (skip reading raw cells)
        if (_looksLikeRawTableCells(trimmed)) {
          flushParagraph();
          blocks.add(
            DocumentBlock(
              id: 'blk_$blockIndex',
              index: blockIndex,
              type: DocumentBlockType.table,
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
        if (line.bottomRatio > 0.82 &&
            line.fontSize < bodyFontSize * 0.85 &&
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

      // Cross-page continuity: keep paragraph open across page N col 2 -> page N+1 col 1
      // if the last line ended mid-sentence (does not end with sentence punctuation)
      if (paragraphBuffer.isNotEmpty) {
        final lastText = paragraphBuffer.last.text.trim();
        if (RegExp(r'[.!?:"”]$').hasMatch(lastText)) {
          flushParagraph();
        }
      }
    }
    flushParagraph();

    // Expand Table caption bounding boxes to include immediately adjacent raw
    // table cell rows on the same page so the full table highlights cleanly.
    for (var i = 0; i < blocks.length; i++) {
      final blk = blocks[i];
      if (blk.type != DocumentBlockType.table ||
          blk.bounds == null ||
          !_tableCaptionRegex.hasMatch(blk.cleanText.trim())) {
        continue;
      }
      var union = blk.bounds!;
      var j = i + 1;
      while (j < blocks.length &&
          blocks[j].pageNumber == blk.pageNumber &&
          blocks[j].type == DocumentBlockType.table &&
          blocks[j].bounds != null &&
          !_tableCaptionRegex.hasMatch(blocks[j].cleanText.trim())) {
        final b = blocks[j].bounds!;
        union = NormalizedRect(
          left: math.min(union.left, b.left),
          top: math.min(union.top, b.top),
          right: math.max(union.right, b.right),
          bottom: math.max(union.bottom, b.bottom),
        );
        j++;
      }
      if (j > i + 1) {
        blocks[i] = blk.copyWith(bounds: union);
      }
    }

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
  // GEOMETRIC LINE RECONSTRUCTION & DYNAMIC X-GUTTER MULTI-COLUMN CLUSTERING
  // ---------------------------------------------------------------------------

  List<_TextLine> _buildLinesForPage(ExtractedPageLayout page) {
    if (page.spans.isEmpty) return const [];

    final sorted = List<ExtractedTextSpan>.from(page.spans)
      ..sort((a, b) {
        final dy = a.centerY - b.centerY;
        if (dy.abs() > 3.5) return dy.compareTo(0);
        return a.left.compareTo(b.left);
      });

    final lines = <_TextLine>[];
    final groups = <List<ExtractedTextSpan>>[];

    for (final span in sorted) {
      var placed = false;
      for (
        var i = groups.length - 1;
        i >= math.max(0, groups.length - 14);
        i--
      ) {
        final g = groups[i];
        final ref = g.last;
        final verticalTol = math.max(ref.height, span.height) * 0.55;
        final sameBaseline =
            (span.centerY - ref.centerY).abs() <= math.max(3.0, verticalTol);
        if (!sameBaseline) continue;

        // Wide horizontal gap (> 4.2% of page width) splits column spans cleanly
        final gap = span.left - ref.right;
        final maxInlineGap = math.max(
          page.pageWidth * 0.042,
          ref.estimatedFontSize * 2.1,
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

  /// Dynamically detects the vertical column gutter X position via 1D X-projection
  /// across the middle [35%..65%] band of the page. Returns `null` if single-column.
  double? _detectColumnGutterX(List<_TextLine> lines, double pageWidth) {
    if (lines.length < 6 || pageWidth <= 0) return null;

    final bodyLines = lines
        .where(
          (l) =>
              l.topRatio >= 0.08 &&
              l.bottomRatio <= 0.92 &&
              l.text.length >= 8 &&
              l.widthRatio < 0.56,
        )
        .toList();
    if (bodyLines.length < 6) return null;

    // 100-bin X-occupancy histogram
    const bins = 100;
    final occupancy = List<int>.filled(bins, 0);
    for (final l in bodyLines) {
      final b0 = ((l.left / pageWidth) * bins).floor().clamp(0, bins - 1);
      final b1 = ((l.right / pageWidth) * bins).ceil().clamp(0, bins - 1);
      for (var b = b0; b <= b1; b++) {
        occupancy[b]++;
      }
    }

    // Find lowest-occupancy contiguous valley inside [35..65]
    var bestGutterBin = 50;
    var minOcc = 1 << 30;
    for (var b = 36; b <= 64; b++) {
      if (occupancy[b] < minOcc) {
        minOcc = occupancy[b];
        bestGutterBin = b;
      }
    }

    // Center the gutter across consecutive bins sharing minOcc
    var leftBin = bestGutterBin;
    var rightBin = bestGutterBin;
    while (leftBin > 35 && occupancy[leftBin - 1] <= minOcc) {
      leftBin--;
    }
    while (rightBin < 65 && occupancy[rightBin + 1] <= minOcc) {
      rightBin++;
    }
    final gutterX = (((leftBin + rightBin) / 2.0) / bins) * pageWidth;
    final tol = pageWidth * 0.025;

    var leftOnly = 0;
    var rightOnly = 0;
    var crossing = 0;
    for (final l in lines) {
      if (l.topRatio < 0.08 || l.bottomRatio > 0.92 || l.text.length < 8) {
        continue;
      }
      if (l.right <= gutterX + tol && l.widthRatio < 0.54) {
        leftOnly++;
      } else if (l.left >= gutterX - tol && l.widthRatio < 0.54) {
        rightOnly++;
      } else if (l.left < gutterX - tol && l.right > gutterX + tol) {
        crossing++;
      }
    }

    if (leftOnly >= 3 &&
        rightOnly >= 3 &&
        (leftOnly + rightOnly) > crossing * 1.25) {
      return gutterX;
    }
    return null;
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

  List<_TextLine> _orderTwoColumnLines(
    List<_TextLine> lines,
    double pageWidth, {
    required double gutterX,
  }) {
    final gutterAllowance = pageWidth * 0.025;

    final byY = List<_TextLine>.from(lines)
      ..sort((a, b) => a.top.compareTo(b.top));

    bool isFullWidth(_TextLine l) {
      final spansGutter =
          l.left < gutterX - pageWidth * 0.05 &&
          l.right > gutterX + pageWidth * 0.05;
      return spansGutter && l.widthRatio >= 0.48;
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
      } else if (line.right <= gutterX + gutterAllowance ||
          ((line.left + line.right) / 2.0) < gutterX) {
        zoneLeft.add(line);
      } else {
        zoneRight.add(line);
      }
    }
    flushZone();
    return result;
  }

  // ---------------------------------------------------------------------------
  // HEURISTICS: TABLE CELLS, FONT SIZE, HEADERS, TITLE, AUTHORS, HEADINGS
  // ---------------------------------------------------------------------------

  bool _looksLikeRawTableCells(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    if (_tableCaptionRegex.hasMatch(trimmed) ||
        _figureCaptionRegex.hasMatch(trimmed)) {
      return false;
    }
    // High density of pipe/tab separators or 4+ space-separated numeric cells
    if (trimmed.contains('|') && '|'.allMatches(trimmed).length >= 2) {
      return true;
    }
    final tokens = trimmed.split(RegExp(r'\s+'));
    if (tokens.length >= 4 && tokens.length <= 18) {
      final numericTokens = tokens
          .where((t) => RegExp(r'^[+-±]?\d+(?:\.\d+)?%?$').hasMatch(t))
          .length;
      final wordTokens = tokens
          .where((t) => RegExp(r'^[A-Za-z]{4,}$').hasMatch(t))
          .length;
      if (numericTokens >= 3 &&
          numericTokens >= tokens.length * 0.55 &&
          !trimmed.endsWith('.')) {
        return true;
      }
      if (numericTokens >= 4 && wordTokens <= 2 && !trimmed.endsWith('.')) {
        return true;
      }
    }
    return false;
  }

  double _estimateBodyFontSize(List<_TextLine> allLines) {
    final buckets = <int, int>{};
    for (final l in allLines) {
      if (l.text.length < 25) continue;
      final rounded = (l.fontSize * 2).round();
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

    double maxFont = 0;
    for (var i = 0; i < page1Lines.length; i++) {
      final l = page1Lines[i];
      if (l.topRatio > 0.45) continue;
      if (l.topRatio < 0.05 &&
          repeatedHeaders.contains(_normalizeForRepetition(l.text))) {
        continue;
      }
      if (_copyrightPublisherRegex.hasMatch(l.text) ||
          _watermarkRegex.hasMatch(l.text.trim())) {
        continue;
      }
      if (l.text.trim().length < 4) continue;
      if (l.fontSize > maxFont) {
        maxFont = l.fontSize;
      }
    }

    if (maxFont < bodyFontSize * 1.12) {
      for (var i = 0; i < math.min(6, page1Lines.length); i++) {
        final t = page1Lines[i].text.trim();
        if (t.length >= 12 &&
            !_copyrightPublisherRegex.hasMatch(t) &&
            !_watermarkRegex.hasMatch(t) &&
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
          !_copyrightPublisherRegex.hasMatch(l.text) &&
          !_watermarkRegex.hasMatch(l.text.trim())) {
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
          _copyrightPublisherRegex.hasMatch(t) ||
          _watermarkRegex.hasMatch(t)) {
        continue;
      }
      if (t.length >= 4 && t.length <= 180 && !t.endsWith('.')) {
        candidateLines.add(t);
      }
    }

    final authors = <String>[];
    final namePattern = RegExp(
      r'^[A-Z][a-zA-Z\-]+(?:\s+[A-Z]\.?)?(?:\s+[A-Z][a-zA-Z\-]+)+$',
    );
    for (final line in candidateLines) {
      final cleaned = line
          .replaceAll(RegExp(r'\b\S+@\S+\b'), '')
          .replaceAll(RegExp(r'[*†‡§∗\d¹²³⁴⁵⁶⁷⁸⁹⁰]+'), '')
          .replaceAll(RegExp(r'\band\b', caseSensitive: false), ',');
      for (final part in cleaned.split(RegExp(r'[,;]'))) {
        final name = part.replaceAll(RegExp(r'\s+'), ' ').trim();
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

  int _detectHeadingLevel(_TextLine line, double bodyFontSize) {
    final text = line.text.trim();
    if (text.length < 3 || text.length > 110) return 0;
    if (text.endsWith('.') && !RegExp(r'^[A-Z0-9.]+$').hasMatch(text)) {
      if (!_knownSectionNameRegex.hasMatch(
        text.substring(0, text.length - 1),
      )) {
        return 0;
      }
    }
    if (equationDetector.isStandaloneEquation(text)) return 0;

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
        if (RegExp(r'^[A-Z]$').hasMatch(prefix) && prefix != 'I') {
          return 2;
        }
        if (RegExp(r'^\d+$').hasMatch(prefix)) {
          final numVal = int.tryParse(prefix) ?? 99;
          if (numVal > 30) return 0;
        }
        return 1;
      }
    }

    if (_knownSectionNameRegex.hasMatch(text)) {
      return 1;
    }

    final isLargerFont = line.fontSize >= bodyFontSize * 1.12;
    final wordCount = text.split(RegExp(r'\s+')).length;
    if (isLargerFont && wordCount <= 10 && RegExp(r'^[A-Z]').hasMatch(text)) {
      return line.fontSize >= bodyFontSize * 1.24 ? 1 : 2;
    }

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
    final indent = curr.left - prev.left;
    if (indent > bodyFontSize * 1.0 &&
        RegExp(r'[.!?:]$').hasMatch(prev.text.trim())) {
      return true;
    }
    if (prev.widthRatio < 0.34 &&
        RegExp(r'[.!?]$').hasMatch(prev.text.trim()) &&
        verticalGap > bodyFontSize * 0.25) {
      return true;
    }
    return false;
  }

  ({String text, List<TextLineRect> lineRects}) _joinParagraphLinesWithRects(
    List<_TextLine> lines,
  ) {
    final sb = StringBuffer();
    final lineRects = <TextLineRect>[];
    for (var i = 0; i < lines.length; i++) {
      final rawChunk = _normalizeWhitespace(lines[i].text);
      if (rawChunk.isEmpty) continue;
      if (sb.isEmpty) {
        sb.write(rawChunk);
        lineRects.add(
          TextLineRect(
            pageNumber: lines[i].pageNumber,
            bounds: lines[i].toNormalizedRect(),
            startOffset: 0,
            endOffset: rawChunk.length,
            text: rawChunk,
          ),
        );
        continue;
      }
      final current = sb.toString();
      if (current.endsWith('-') &&
          !current.endsWith(' -') &&
          RegExp(r'[A-Za-z]-$').hasMatch(current) &&
          RegExp(r'^[a-z]').hasMatch(rawChunk)) {
        final trimmed = current.substring(0, current.length - 1);
        final startOffset = trimmed.length;
        sb
          ..clear()
          ..write(trimmed)
          ..write(rawChunk);
        if (lineRects.isNotEmpty) {
          final prev = lineRects.removeLast();
          lineRects.add(
            TextLineRect(
              pageNumber: prev.pageNumber,
              bounds: prev.bounds,
              startOffset: prev.startOffset,
              endOffset: math.max(prev.startOffset, prev.endOffset - 1),
              text: prev.text.endsWith('-')
                  ? prev.text.substring(0, prev.text.length - 1)
                  : prev.text,
            ),
          );
        }
        lineRects.add(
          TextLineRect(
            pageNumber: lines[i].pageNumber,
            bounds: lines[i].toNormalizedRect(),
            startOffset: startOffset,
            endOffset: startOffset + rawChunk.length,
            text: rawChunk,
          ),
        );
      } else {
        final startOffset = current.length + 1;
        sb
          ..write(' ')
          ..write(rawChunk);
        lineRects.add(
          TextLineRect(
            pageNumber: lines[i].pageNumber,
            bounds: lines[i].toNormalizedRect(),
            startOffset: startOffset,
            endOffset: startOffset + rawChunk.length,
            text: rawChunk,
          ),
        );
      }
    }
    return (text: sb.toString(), lineRects: lineRects);
  }

  String _joinParagraphLines(List<_TextLine> lines) {
    return _joinParagraphLinesWithRects(lines).text;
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
        .replaceAll('\u00AD', '')
        .replaceAll('\uFB01', 'fi')
        .replaceAll('\uFB02', 'fl')
        .replaceAll('\uFB00', 'ff')
        .replaceAll('\uFB03', 'ffi')
        .replaceAll('\uFB04', 'ffl')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
