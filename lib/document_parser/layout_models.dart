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

/// Remove raised references before baseline grouping. Attach true powers to
/// their base, preserving the original PDF box for the base word.
List<ExtractedTextSpan> cleanRaisedSpans(List<ExtractedTextSpan> source) {
  final items = [...source]..sort((a, b) => a.left.compareTo(b.left));
  final powers = <ExtractedTextSpan, String>{};
  final removed = <ExtractedTextSpan>{};
  String normalizeSup(String raw) {
    const map = {
      '⁰': '0',
      '¹': '1',
      '²': '2',
      '³': '3',
      '⁴': '4',
      '⁵': '5',
      '⁶': '6',
      '⁷': '7',
      '⁸': '8',
      '⁹': '9',
      '⁻': '-',
      '⁺': '+',
    };
    final buf = StringBuffer();
    for (final ch in raw.split('')) {
      buf.write(map[ch] ?? ch);
    }
    return buf.toString();
  }

  for (var i = 0; i < items.length; i++) {
    final mark = items[i];
    final token = normalizeSup(mark.text.trim());
    if (!RegExp(r'^[+−-]?\d+(?:\s*[,–—−-]\s*\d+)*$').hasMatch(token)) continue;
    ExtractedTextSpan? base;
    for (var j = i - 1; j >= 0; j--) {
      final candidate = items[j];
      final size = candidate.estimatedFontSize;
      final gap = mark.left - candidate.right;
      final rise = candidate.bottom - mark.bottom;
      if (gap < -size * .15 ||
          gap > size * .6 ||
          rise < size * .15 ||
          rise > size * .85 ||
          mark.estimatedFontSize >= size * .78) {
        continue;
      }
      if (base == null || candidate.right > base.right) {
        base = candidate;
      }
    }
    if (base == null) continue;
    final prev = base.text.trimRight();
    final power =
        RegExp(r'(?:\b(?:[a-zA-Z]|cm|mm|km|nm|µm|μm|kg|mol)|\d|\))$')
            .hasMatch(prev) &&
        RegExp(r'^[+−-]?\d+$').hasMatch(token);
    if (power) {
      powers[base] = '^$token';
    }
    removed.add(mark);
  }
  return [
    for (final s in source)
      if (!removed.contains(s))
        if (powers.containsKey(s))
          ExtractedTextSpan(
            text: s.text.trimRight() + powers[s]!,
            left: s.left,
            right: s.right,
            top: s.top,
            bottom: s.bottom,
            fontSize: s.fontSize,
          )
        else
          s,
  ];
}
