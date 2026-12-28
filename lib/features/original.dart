import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import '../domain/paper.dart';

Iterable<Rect> areas(Json block, Rect page) sync* {
  for (final b in block['boxes'] ?? []) {
    yield Rect.fromLTRB(
      page.left + page.width * b[0],
      page.top + page.height * b[1],
      page.left + page.width * b[2],
      page.top + page.height * b[3],
    );
  }
}

void follow(PdfViewerController pdf, Json block, bool instant) {
  if (!pdf.isReady) return;
  final int number = block['page'];
  final rect = areas(block, pdf.layout.pageLayouts[number - 1]).firstOrNull;
  final duration = instant ? Duration.zero : const Duration(milliseconds: 180);
  pdf.invalidate();
  if (rect == null) {
    pdf.goToPage(pageNumber: number, duration: duration);
  } else {
    pdf.ensureVisible(rect, margin: 25, duration: duration);
  }
}

class Original extends StatelessWidget {
  const Original(
    this.path,
    this.controller,
    this.page,
    this.changed,
    this.password,
    this.finder,
    this.ready, {
    required this.paper,
    required this.read,
    required this.active,
    super.key,
  });
  final String path;
  final PdfViewerController controller;
  final int page;
  final ValueChanged<int?> changed;
  final PdfPasswordProvider password;
  final PdfTextSearcher? finder;
  final PdfViewerReadyCallback ready;
  final Paper paper;
  final ValueChanged<int>? read;
  final bool active;

  void paint(Canvas canvas, Rect bounds, PdfPage page) {
    for (final (i, b) in paper.blocks.indexed) {
      if (b['page'] != page.pageNumber) continue;
      final mark = paper.marks['$i'];
      final speaking = active && paper.index == i;
      if (!speaking && mark == null) continue;
      for (final rect in areas(b, bounds)) {
        if (speaking || mark?['Highlight'] == true) {
          canvas.drawRect(
            rect.inflate(1),
            Paint()..color = Color(speaking ? 0x5510bd9c : 0x66ffcb31),
          );
        }
        if (mark?['Underline'] == true) {
          canvas.drawLine(
            rect.bottomLeft,
            rect.bottomRight,
            Paint()
              ..color = const Color(0xff006c5f)
              ..strokeWidth = 1.6,
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => PdfViewer.file(
    path,
    controller: controller,
    initialPageNumber: page,
    passwordProvider: password,
    params: PdfViewerParams(
      onPageChanged: changed,
      onViewerReady: ready,
      onGeneralTap: (_, pdf, event) {
        if (read == null ||
            event.type != PdfViewerGeneralTapType.tap ||
            event.tapOn == PdfViewerPart.selectedText) {
          return false;
        }
        final position = event.documentPosition;
        final pages = pdf.layout.pageLayouts;
        final index = pages.indexWhere((r) => r.contains(position));
        if (index < 0) return false;
        for (final (i, b) in paper.blocks.indexed) {
          if (b['page'] == index + 1 &&
              areas(
                b,
                pages[index],
              ).any((r) => r.inflate(2).contains(position))) {
            read!(i);
            return true;
          }
        }
        return false;
      },
      textSelectionParams: const PdfTextSelectionParams(),
      pagePaintCallbacks: [
        paint,
        if (finder != null) finder!.pageTextMatchPaintCallback,
      ],
    ),
  );
}
