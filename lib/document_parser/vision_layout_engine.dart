import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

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

  double get width => (right - left).clamp(0.0, 1.0);
  double get height => (bottom - top).clamp(0.0, 1.0);

  bool containsCenter(double x, double y) =>
      x >= left - 0.01 &&
      x <= right + 0.01 &&
      y >= top - 0.01 &&
      y <= bottom + 0.01;

  /// Returns true if the normalized rect's center falls inside this box OR at
  /// least [minAreaFraction] (default `0.30`) of the rect's area overlaps it.
  bool masksNormalizedRect(
    double rLeft,
    double rTop,
    double rRight,
    double rBottom, {
    double minAreaFraction = 0.30,
  }) {
    final cx = (rLeft + rRight) / 2.0;
    final cy = (rTop + rBottom) / 2.0;
    if (cx >= left && cx <= right && cy >= top && cy <= bottom) {
      return true;
    }
    final rw = math.max(0.0, rRight - rLeft);
    final rh = math.max(0.0, rBottom - rTop);
    final spanArea = rw * rh;
    if (spanArea <= 0) return false;
    final ix0 = math.max(left, rLeft);
    final iy0 = math.max(top, rTop);
    final ix1 = math.min(right, rRight);
    final iy1 = math.min(bottom, rBottom);
    final interW = math.max(0.0, ix1 - ix0);
    final interH = math.max(0.0, iy1 - iy0);
    return (interW * interH) / spanArea >= minAreaFraction;
  }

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
/// - Caches detected bounding boxes per PDF SHA-256 hash (~0 ms reopen) with
///   explicit [layoutCacheSchemaVersion] invalidation.
/// - Strict class-to-speech mapping:
///   - `Formula` -> discards ALL raw math glyphs, outputs `"See equation N in the paper."`
///     (or `"See the equation in the paper."` if unnumbered).
///   - `Footnote`, `Page-header`, `Page-footer` -> skipped automatically.
///   - `Table`, `Picture` -> hard-masks every overlapping span (center inside OR
///     >= 30% area) so axis labels, legends, ticks, and cell dumps never leak;
///     reads only matching `Caption`.
class VisionLayoutEngine {
  VisionLayoutEngine();

  static const int cpuThreadCap = 2;
  static const int docLayoutInputSize = 1024;
  static const double docLayoutMinConf = 0.25;
  static const int layoutCacheSchemaVersion = 2;
  static const String defaultModelName = 'doclayout-yolo-docstructbench-onnx';

  /// Aspect-ratio preserving letterbox parameters for DocLayout-YOLO ONNX.
  static ({double scale, double padX, double padY, int targetSize})
  computeLetterbox(
    double pageWidth,
    double pageHeight, {
    int targetSize = docLayoutInputSize,
  }) {
    final safeW = pageWidth > 0 ? pageWidth : 612.0;
    final safeH = pageHeight > 0 ? pageHeight : 792.0;
    final scale = math.min(targetSize / safeW, targetSize / safeH);
    final padX = (targetSize - safeW * scale) / 2.0;
    final padY = (targetSize - safeH * scale) / 2.0;
    return (scale: scale, padX: padX, padY: padY, targetSize: targetSize);
  }

  /// Emits a clear debug diagnostic whenever a page falls back from
  /// DocLayout-YOLO ONNX to 2-Pass XY-Cut so silent fallbacks are never hidden.
  static void logFallbackDiagnostic(int pageNumber, String reason) {
    debugPrint(
      '[VisionLayoutEngine] Page $pageNumber fell back from DocLayout-YOLO to 2-Pass XY-Cut: $reason',
    );
  }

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
      'schemaVersion': layoutCacheSchemaVersion,
      'pages': {
        for (final e in pages.entries)
          '${e.key}': e.value.map((b) => b.toJson()).toList(),
      },
    });
  }

  /// Hydrates cached layout boxes for [pdfSha256]. Returns `false` and clears
  /// stale data if the cached JSON lacks or mismatches [layoutCacheSchemaVersion].
  bool hydratePaperCache(String pdfSha256, String jsonString) {
    final decoded = jsonDecode(jsonString);
    if (decoded is! Map<String, dynamic>) return false;
    final schema = (decoded['schemaVersion'] as num?)?.toInt() ?? 0;
    if (schema != layoutCacheSchemaVersion) {
      debugPrint(
        '[VisionLayoutEngine] Invalidating stale layout cache schema v$schema (expected v$layoutCacheSchemaVersion) for $pdfSha256',
      );
      _memoryCache.remove(pdfSha256);
      return false;
    }
    final pagesRaw = decoded['pages'];
    if (pagesRaw is! Map<String, dynamic>) return false;
    final out = <int, List<LayoutBox>>{};
    pagesRaw.forEach((k, v) {
      final page = int.tryParse(k);
      if (page != null && v is List) {
        out[page] = v
            .whereType<Map<String, dynamic>>()
            .map(LayoutBox.fromJson)
            .toList();
      }
    });
    _memoryCache[pdfSha256] = out;
    return true;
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

  /// Sorts detected layout boxes into vertical bands broken by spanning elements
  /// (titles/figures/tables wider than a single column across the page center),
  /// ordering each multi-column band strictly Column 1 → Column 2 → Column 3.
  static List<LayoutBox> sortBoxesColumnFirst(List<LayoutBox> boxes) {
    if (boxes.length <= 1) return List<LayoutBox>.from(boxes);
    final byTop = List<LayoutBox>.from(boxes)
      ..sort((a, b) => a.top.compareTo(b.top));
    bool isSpanning(LayoutBox b) =>
        b.left < 0.45 && b.right > 0.55 && b.width > 0.52;

    final out = <LayoutBox>[];
    final band = <LayoutBox>[];
    void flushBand() {
      if (band.isEmpty) return;
      band.sort((a, b) {
        final colCmp = a.columnIndex.compareTo(b.columnIndex);
        if (colCmp != 0) return colCmp;
        return a.top.compareTo(b.top);
      });
      out.addAll(band);
      band.clear();
    }

    for (final box in byTop) {
      if (isSpanning(box)) {
        flushBand();
        out.add(box);
      } else {
        band.add(box);
      }
    }
    flushBand();
    return out;
  }

  /// Maps detected visual [boxes] and page [spans] strictly according to
  /// DocLayout-YOLO class-to-speech rules, hard-masking every span whose center
  /// or `>= 30%` area lies inside a `Picture`, `Table`, or `Formula` box.
  List<MappedLayoutSegment> mapPageToSpeechSegments({
    required ExtractedPageLayout page,
    required List<LayoutBox> boxes,
    bool skipFootnotes = true,
  }) {
    final exclusionBoxes = boxes
        .where(
          (b) =>
              b.layoutClass == DocLayoutClass.picture ||
              b.layoutClass == DocLayoutClass.table,
        )
        .toList();
    final formulaBoxes = boxes
        .where((b) => b.layoutClass == DocLayoutClass.formula)
        .toList();

    final sorted = sortBoxesColumnFirst(boxes);

    final out = <MappedLayoutSegment>[];
    for (final box in sorted) {
      if (box.confidence < docLayoutMinConf && box.confidence > 0) {
        continue;
      }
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
        final sLeft = s.left / page.pageWidth;
        final sTop = s.top / page.pageHeight;
        final sRight = s.right / page.pageWidth;
        final sBottom = s.bottom / page.pageHeight;
        final cx = (sLeft + sRight) / 2.0;
        final cy = (sTop + sBottom) / 2.0;
        if (!box.containsCenter(cx, cy)) return false;

        // Hard-mask every span inside Picture or Table interiors (captions stay intact)
        if (box.layoutClass != DocLayoutClass.caption &&
            exclusionBoxes.any(
              (ex) => ex.masksNormalizedRect(sLeft, sTop, sRight, sBottom),
            )) {
          return false;
        }
        // Prevent raw math glyphs inside Formula boxes from leaking into text boxes
        if (box.layoutClass != DocLayoutClass.formula &&
            box.layoutClass != DocLayoutClass.caption &&
            formulaBoxes.any(
              (fb) => fb.masksNormalizedRect(sLeft, sTop, sRight, sBottom),
            )) {
          return false;
        }
        return true;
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
      if (detected.isEmpty) {
        logFallbackDiagnostic(firstPage, 'no layout boxes returned by model');
      }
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
        if (detected.isEmpty) {
          logFallbackDiagnostic(p, 'no layout boxes returned by model');
        }
        cachePageBoxes(pdfSha256, p, detected);
        onPageReady(p, detected, false);
      }
    }
  }
}
