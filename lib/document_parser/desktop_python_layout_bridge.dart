import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'layout_models.dart';

class DesktopLayoutCapabilities {
  const DesktopLayoutCapabilities({
    required this.hasPyMuPdf2,
    required this.hasMarker,
    required this.hasMinerU,
    this.pythonExecutable = 'python3',
  });

  final bool hasPyMuPdf2;
  final bool hasMarker;
  final bool hasMinerU;
  final String pythonExecutable;

  bool get hasAnyAdvancedEngine => hasPyMuPdf2 || hasMarker || hasMinerU;

  String get summaryLabel {
    final parts = <String>[];
    if (hasPyMuPdf2) parts.add('PyMuPDF 2.0 GNN');
    if (hasMarker) parts.add('Marker');
    if (hasMinerU) parts.add('MinerU');
    if (parts.isEmpty) {
      return 'Built-in PDFium + 2-Pass XY-Cut Tall-Box Engine';
    }
    return 'Detected: ${parts.join(' · ')}';
  }
}

/// Optional Desktop-only bridge for **PyMuPDF 2.0** (GNN-based layout analysis
/// + `pymupdf4llm` compatibility + Page-1 Tall-Box Gate) and optional **Marker**
/// / **MinerU** CLI tools for heavy scanned PDFs and complex tables.
///
/// Android and Web never require Python and always use the built-in 2-Pass
/// XY-Cut + Tall-Box Gate engine. Desktop also falls back cleanly to PDFium +
/// 2-Pass XY-Cut whenever Python / PyMuPDF is not installed.
class DesktopPythonLayoutBridge {
  const DesktopPythonLayoutBridge();

  bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  Future<DesktopLayoutCapabilities> probeCapabilities() async {
    if (!isDesktop) {
      return const DesktopLayoutCapabilities(
        hasPyMuPdf2: false,
        hasMarker: false,
        hasMinerU: false,
      );
    }

    String pyExe = Platform.isWindows ? 'python' : 'python3';
    var hasPyMuPdf = false;
    for (final candidate
        in Platform.isWindows
            ? const ['python', 'py', 'python3']
            : const ['python3', 'python']) {
      try {
        final res = await Process.run(candidate, [
          '-c',
          'import fitz; print(getattr(fitz, "__doc__", "ok"))',
        ]).timeout(const Duration(seconds: 4));
        if (res.exitCode == 0) {
          pyExe = candidate;
          hasPyMuPdf = true;
          break;
        }
      } catch (_) {}
    }

    final hasMarker = await _commandExists('marker_single');
    final hasMinerU =
        await _commandExists('mineru') || await _commandExists('magic-pdf');

    return DesktopLayoutCapabilities(
      hasPyMuPdf2: hasPyMuPdf,
      hasMarker: hasMarker,
      hasMinerU: hasMinerU,
      pythonExecutable: pyExe,
    );
  }

  Future<bool> _commandExists(String cmd) async {
    try {
      final res = await Process.run(Platform.isWindows ? 'where' : 'which', [
        cmd,
      ]).timeout(const Duration(seconds: 3));
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// Attempts Desktop PyMuPDF 2.0 GNN layout extraction with Page-1 Tall-Box Gate.
  /// Returns `null` cleanly if PyMuPDF is unavailable so the caller seamlessly
  /// falls back to the built-in PDFium + 2-Pass XY-Cut engine.
  Future<ExtractedDocumentLayout?> tryExtractWithPyMuPdf2(
    String pdfPath, {
    String? scriptPathOverride,
  }) async {
    if (!isDesktop) return null;
    final caps = await probeCapabilities();
    if (!caps.hasPyMuPdf2) return null;

    final scriptPath =
        scriptPathOverride ??
        p.join(
          Directory.current.path,
          'scripts',
          'pymupdf_layout_extractor.py',
        );
    if (!await File(scriptPath).exists()) return null;

    try {
      final res = await Process.run(caps.pythonExecutable, [
        scriptPath,
        pdfPath,
      ]).timeout(const Duration(seconds: 35));
      if (res.exitCode != 0) return null;
      final decoded = jsonDecode(res.stdout as String);
      if (decoded is! Map<String, dynamic>) return null;
      final rawPages = decoded['pages'] as List<dynamic>? ?? const [];
      final pages = <ExtractedPageLayout>[];
      for (final rawPage in rawPages) {
        if (rawPage is! Map<String, dynamic>) continue;
        final spans = <ExtractedTextSpan>[];
        for (final s in (rawPage['spans'] as List<dynamic>? ?? const [])) {
          if (s is! Map<String, dynamic>) continue;
          spans.add(
            ExtractedTextSpan(
              text: s['text'] as String? ?? '',
              left: (s['left'] as num? ?? 0).toDouble(),
              top: (s['top'] as num? ?? 0).toDouble(),
              right: (s['right'] as num? ?? 0).toDouble(),
              bottom: (s['bottom'] as num? ?? 0).toDouble(),
              fontSize: (s['fontSize'] as num? ?? 10).toDouble(),
            ),
          );
        }
        pages.add(
          ExtractedPageLayout(
            pageNumber: (rawPage['pageNumber'] as num? ?? pages.length + 1)
                .toInt(),
            pageWidth: (rawPage['pageWidth'] as num? ?? 612).toDouble(),
            pageHeight: (rawPage['pageHeight'] as num? ?? 792).toDouble(),
            spans: spans,
          ),
        );
      }
      if (pages.isEmpty) return null;
      return ExtractedDocumentLayout(
        pages: pages,
        pdfMetadataTitle: decoded['title'] as String?,
        pdfMetadataAuthor: decoded['author'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}
