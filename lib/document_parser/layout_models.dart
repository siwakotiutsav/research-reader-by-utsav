/// Geometric text span extracted from a PDF page in top-left normalized
/// or point coordinates (y increases downward from top of page).
class ExtractedTextSpan {
  const ExtractedTextSpan({
    required this.text,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    this.fontSize,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final double? fontSize;

  double get width => (right - left).clamp(0.0, double.infinity);
  double get height => (bottom - top).clamp(0.0, double.infinity);
  double get centerX => (left + right) / 2.0;
  double get centerY => (top + bottom) / 2.0;
  double get estimatedFontSize => fontSize ?? height;
}

class ExtractedPageLayout {
  const ExtractedPageLayout({
    required this.pageNumber,
    required this.pageWidth,
    required this.pageHeight,
    required this.spans,
  });

  final int pageNumber;
  final double pageWidth;
  final double pageHeight;
  final List<ExtractedTextSpan> spans;
}

class ExtractedDocumentLayout {
  const ExtractedDocumentLayout({
    required this.pages,
    this.pdfMetadataTitle,
    this.pdfMetadataAuthor,
    this.isEncrypted = false,
  });

  final List<ExtractedPageLayout> pages;
  final String? pdfMetadataTitle;
  final String? pdfMetadataAuthor;
  final bool isEncrypted;

  int get pageCount => pages.length;
}
