import 'dart:io';
import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

import 'layout_models.dart';

/// Extracts exact 2D text fragments and bounding boxes from real PDF files
/// using PDFium via [pdfrx].
class PdfLayoutExtractor {
  const PdfLayoutExtractor();

  /// Fast Page-1 extraction for instant first-audio streaming on import:
  /// extracts ONLY Page 1 so Chunk 0 (`Title. By First Author et al.`) and
  /// Chunk 1 (Abstract / Introduction) can start synthesizing immediately while
  /// remaining pages parse in the background.
  Future<({ExtractedDocumentLayout layout, int totalPages})>
  extractPageOneQuick(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
  }) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw FileSystemException('PDF file not found', filePath);
    }

    PdfDocument? document;
    try {
      document = await PdfDocument.openFile(
        filePath,
        passwordProvider: passwordProvider,
      );
      final totalPages = document.pages.length;
      if (totalPages == 0) {
        return (
          layout: ExtractedDocumentLayout(
            pages: const [],
            isEncrypted: document.isEncrypted,
          ),
          totalPages: 0,
        );
      }
      final firstPage = await _extractSinglePage(document.pages.first);
      return (
        layout: ExtractedDocumentLayout(
          pages: [firstPage],
          isEncrypted: document.isEncrypted,
        ),
        totalPages: totalPages,
      );
    } finally {
      await document?.dispose();
    }
  }

  Future<ExtractedDocumentLayout> extractFromFile(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
    Uint8List? bytes,
    void Function(int currentPage, int totalPages)? onProgress,
    void Function(ExtractedPageLayout pageOne, int totalPages)? onPageOneReady,
    bool Function()? isCancelled,
  }) async {
    final file = File(filePath);
    if (bytes == null && !await file.exists()) {
      throw FileSystemException('PDF file not found', filePath);
    }
    PdfDocument? document;
    try {
      document = bytes != null
          ? await PdfDocument.openData(
              bytes,
              allowDataOwnershipTransfer: false,
              sourceName: filePath,
              passwordProvider: passwordProvider,
            )
          : await PdfDocument.openFile(
              filePath,
              passwordProvider: passwordProvider,
            );

      final pages = <ExtractedPageLayout>[];
      final totalPages = document.pages.length;

      for (var i = 0; i < totalPages; i++) {
        if (isCancelled?.call() == true) {
          throw StateError('PDF extraction cancelled');
        }
        onProgress?.call(i + 1, totalPages);

        final extractedPage = await _extractSinglePage(document.pages[i]);
        pages.add(extractedPage);
        if (i == 0 && onPageOneReady != null) {
          onPageOneReady(extractedPage, totalPages);
        }
      }

      return ExtractedDocumentLayout(
        pages: pages,
        isEncrypted: document.isEncrypted,
      );
    } finally {
      await document?.dispose();
    }
  }

  Future<ExtractedPageLayout> _extractSinglePage(PdfPage page) async {
    final pageText = await page.loadStructuredText(ensureLoaded: true);
    final pageWidth = page.width > 0 ? page.width : 612.0;
    final pageHeight = page.height > 0 ? page.height : 792.0;

    final spans = <ExtractedTextSpan>[];
    for (final fragment in pageText.fragments) {
      final text = fragment.text;
      if (text.trim().isEmpty) continue;
      final rect = fragment.bounds;

      // PDF coordinates have bottom-left origin (rect.top > rect.bottom).
      // Convert to top-left origin where y grows downward for intuitive sorting.
      final topY = (pageHeight - rect.top).clamp(0.0, pageHeight);
      final bottomY = (pageHeight - rect.bottom).clamp(0.0, pageHeight);
      final actualTop = topY < bottomY ? topY : bottomY;
      final actualBottom = topY < bottomY ? bottomY : topY;
      final fontHeight = (actualBottom - actualTop).abs();

      spans.add(
        ExtractedTextSpan(
          text: text,
          left: rect.left.clamp(0.0, pageWidth),
          top: actualTop,
          right: rect.right.clamp(0.0, pageWidth),
          bottom: actualBottom,
          fontSize: fontHeight > 1.0 ? fontHeight : 10.0,
        ),
      );
    }

    return ExtractedPageLayout(
      pageNumber: page.pageNumber,
      pageWidth: pageWidth,
      pageHeight: pageHeight,
      spans: spans,
    );
  }
}
