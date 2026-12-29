import 'dart:io';

import 'package:pdfrx/pdfrx.dart';

import 'layout_models.dart';

/// Extracts exact 2D text fragments and bounding boxes from real PDF files
/// using PDFium via [pdfrx].
class PdfLayoutExtractor {
  const PdfLayoutExtractor();

  Future<ExtractedDocumentLayout> extractFromFile(
    String filePath, {
    PdfPasswordProvider? passwordProvider,
    void Function(int currentPage, int totalPages)? onProgress,
    bool Function()? isCancelled,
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

      final pages = <ExtractedPageLayout>[];
      final totalPages = document.pages.length;

      for (var i = 0; i < totalPages; i++) {
        if (isCancelled?.call() == true) {
          throw StateError('PDF extraction cancelled');
        }
        onProgress?.call(i + 1, totalPages);

        final page = document.pages[i];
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

        pages.add(
          ExtractedPageLayout(
            pageNumber: page.pageNumber,
            pageWidth: pageWidth,
            pageHeight: pageHeight,
            spans: spans,
          ),
        );
      }

      return ExtractedDocumentLayout(
        pages: pages,
        isEncrypted: document.isEncrypted,
      );
    } finally {
      await document?.dispose();
    }
  }
}
