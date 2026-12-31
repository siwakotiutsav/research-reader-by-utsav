import 'dart:convert';

import '../core/models/parsed_document.dart';
import 'layout_models.dart';

/// DocLayNet / DocLayout-YOLO visual layout classes used to parse complex
/// multi-column academic PDFs by what they look like, not fragile regex.
enum DocLayoutClass {
  title,
  sectionHeader,
  text,
  listItem,
  formula,
  footnote,
  pageHeader,
  pageFooter,
  table,
  picture,
  caption,
}

class LayoutBox {
  const LayoutBox({
    required this.pageNumber,
    required this.layoutClass,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    this.confidence = 1.0,
    this.columnIndex = 0,
  });

  final int pageNumber;
  final DocLayoutClass layoutClass;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final double confidence;
  final int columnIndex;

  bool containsCenter(double x, double y) =>
      x >= left - 0.01 &&
      x <= right + 0.01 &&
      y >= top - 0.01 &&
      y <= bottom + 0.01;

  NormalizedRect toNormalizedRect() => NormalizedRect(
    left: left.clamp(0.0, 1.0),
    top: top.clamp(0.0, 1.0),
    right: right.clamp(0.0, 1.0),
    bottom: bottom.clamp(0.0, 1.0),
  );

  Map<String, dynamic> toJson() => {
    'p': pageNumber,
    'c': layoutClass.name,
    'l': left,
    't': top,
    'r': right,
    'b': bottom,
    'conf': confidence,
    'col': columnIndex,
  };

  factory LayoutBox.fromJson(Map<String, dynamic> json) => LayoutBox(
    pageNumber: (json['p'] as num? ?? 1).toInt(),
    layoutClass: DocLayoutClass.values.firstWhere(
      (c) => c.name == json['c'],
      orElse: () => DocLayoutClass.text,
    ),
    left: (json['l'] as num? ?? 0).toDouble(),
    top: (json['t'] as num? ?? 0).toDouble(),
    right: (json['r'] as num? ?? 1).toDouble(),
    bottom: (json['b'] as num? ?? 0).toDouble(),
    confidence: (json['conf'] as num? ?? 1).toDouble(),
    columnIndex: (json['col'] as num? ?? 0).toInt(),
  );
}

class MappedLayoutSegment {
  const MappedLayoutSegment({
    required this.pageNumber,
    required this.layoutClass,
    required this.text,
    required this.bounds,
    this.isCaption = false,
    this.isFormulaReplacement = false,
  });

  final int pageNumber;
  final DocLayoutClass layoutClass;
  final String text;
  final NormalizedRect bounds;
  final bool isCaption;
  final bool isFormulaReplacement;
}

/// Visual page-by-page DocLayout-YOLO ONNX layout pipeline:
/// - Caps ONNX CPU threads at [cpuThreadCap] (`2`) so Kokoro never stalls.
/// - Processes **Page 1 immediately**, Pages 2+ lazily ahead in background.
/// - Caches detected bounding boxes per PDF SHA-256 hash (~0 ms reopen).
/// - Strict class-to-speech mapping:
///   - `Formula` -> discards ALL raw math glyphs, outputs `"See equation N in the paper."`
///     (or `"See the equation in the paper."` if unnumbered).
///   - `Footnote`, `Page-header`, `Page-footer` -> skipped automatically.
///   - `Table`, `Picture` -> skips raw cell dumps, reads only matching `Caption`.
class VisionLayoutEngine {
  VisionLayoutEngine();

  static const int cpuThreadCap = 2;
  static const String defaultModelName = 'doclayout-yolo-docstructbench-onnx';

  final Map<String, Map<int, List<LayoutBox>>> _memoryCache = {};

  /// Caches layout boxes for a given `(pdfSha256, pageNumber)` pair.
  void cachePageBoxes(String pdfSha256, int pageNumber, List<LayoutBox> boxes) {
    final map = _memoryCache.putIfAbsent(pdfSha256, () => {});
    map[pageNumber] = List<LayoutBox>.unmodifiable(boxes);
  }

  List<LayoutBox>? getCachedPageBoxes(String pdfSha256, int pageNumber) =>
      _memoryCache[pdfSha256]?[pageNumber];

  String serializePaperCache(String pdfSha256) {
    final pages = _memoryCache[pdfSha256] ?? const {};
    return jsonEncode({
      for (final e in pages.entries)
        '${e.key}': e.value.map((b) => b.toJson()).toList(),
    });
  }

  void hydratePaperCache(String pdfSha256, String jsonString) {
    final decoded = jsonDecode(jsonString) as Map<String, dynamic>;
    final out = <int, List<LayoutBox>>{};
    decoded.forEach((k, v) {
      final page = int.tryParse(k);
      if (page != null && v is List) {
        out[page] = v
            .whereType<Map<String, dynamic>>()
            .map(LayoutBox.fromJson)
            .toList();
      }
    });
    _memoryCache[pdfSha256] = out;
  }

  void clearCache([String? pdfSha256]) {
    if (pdfSha256 == null) {
      _memoryCache.clear();
    } else {
      _memoryCache.remove(pdfSha256);
    }
  }

  /// Replaces a `Formula` box's entire raw content with clean spoken guidance.
  static String formatFormulaReplacement(String rawBoxText) {
    final match = RegExp(r'\(\s*(\d+(?:\.\d+)?[a-z]?)\s*\)\s*$')
        .firstMatch(rawBoxText.trim());
    if (match != null) {
      return 'See equation ${match.group(1)} in the paper.';
    }
    return 'See the equation in the paper.';
  }

  /// Maps detected visual [boxes] and page [spans] strictly according to
  /// DocLayout-YOLO class-to-speech rules.
  List<MappedLayoutSegment> mapPageToSpeechSegments({
    required ExtractedPageLayout page,
    required List<LayoutBox> boxes,
    bool skipFootnotes = true,
  }) {
    final sorted = List<LayoutBox>.from(boxes)
      ..sort((a, b) {
        final colCmp = a.columnIndex.compareTo(b.columnIndex);
        if (colCmp != 0) return colCmp;
        return a.top.compareTo(b.top);
      });

    final out = <MappedLayoutSegment>[];
    for (final box in sorted) {
      // Skip headers, footers, and (by default) footnotes
      if (box.layoutClass == DocLayoutClass.pageHeader ||
          box.layoutClass == DocLayoutClass.pageFooter) {
        continue;
      }
      if (skipFootnotes && box.layoutClass == DocLayoutClass.footnote) {
        continue;
      }
      // Hard-skip raw Table cell dumps and Picture internals (Caption box is read!)
      if (box.layoutClass == DocLayoutClass.table ||
          box.layoutClass == DocLayoutClass.picture) {
        continue;
      }

      final insideSpans = page.spans.where((s) {
        final cx = ((s.left + s.right) / 2) / page.pageWidth;
        final cy = ((s.top + s.bottom) / 2) / page.pageHeight;
        return box.containsCenter(cx, cy);
      }).toList();
      final text = insideSpans
          .map((s) => s.text.trim())
          .where((t) => t.isNotEmpty)
          .join(' ')
          .trim();

      if (box.layoutClass == DocLayoutClass.formula) {
        out.add(
          MappedLayoutSegment(
            pageNumber: page.pageNumber,
            layoutClass: DocLayoutClass.formula,
            text: formatFormulaReplacement(text),
            bounds: box.toNormalizedRect(),
            isFormulaReplacement: true,
          ),
        );
        continue;
      }

      if (text.isEmpty) continue;
      out.add(
        MappedLayoutSegment(
          pageNumber: page.pageNumber,
          layoutClass: box.layoutClass,
          text: text,
          bounds: box.toNormalizedRect(),
          isCaption: box.layoutClass == DocLayoutClass.caption,
        ),
      );
    }
    return out;
  }

  /// Lazily runs [detector] on Page 1 immediately (calling [onPageReady]), then
  /// processes remaining pages one at a time in the background with caching.
  Future<void> processDocumentLazy({
    required String pdfSha256,
    required List<int> pageNumbers,
    required Future<List<LayoutBox>> Function(int pageNumber) detector,
    required void Function(int pageNumber, List<LayoutBox> boxes, bool cached)
    onPageReady,
  }) async {
    if (pageNumbers.isEmpty) return;

    // 1. Page 1 first (instant start)
    final firstPage = pageNumbers.first;
    final cachedFirst = getCachedPageBoxes(pdfSha256, firstPage);
    if (cachedFirst != null) {
      onPageReady(firstPage, cachedFirst, true);
    } else {
      final detected = await detector(firstPage);
      cachePageBoxes(pdfSha256, firstPage, detected);
      onPageReady(firstPage, detected, false);
    }

    // 2. Pages 2, 3, ... lazily in background
    for (var i = 1; i < pageNumbers.length; i++) {
      final p = pageNumbers[i];
      final cached = getCachedPageBoxes(pdfSha256, p);
      if (cached != null) {
        onPageReady(p, cached, true);
      } else {
        final detected = await detector(p);
        cachePageBoxes(pdfSha256, p, detected);
        onPageReady(p, detected, false);
      }
    }
  }
}
