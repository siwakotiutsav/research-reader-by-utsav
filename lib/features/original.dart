import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

class Original extends StatelessWidget {
  const Original(
    this.path,
    this.controller,
    this.page,
    this.changed,
    this.password,
    this.finder,
    this.ready, {
    super.key,
  });
  final String path;
  final PdfViewerController controller;
  final int page;
  final ValueChanged<int?> changed;
  final PdfPasswordProvider password;
  final PdfTextSearcher? finder;
  final PdfViewerReadyCallback ready;
  @override
  Widget build(BuildContext context) => PdfViewer.file(
    path,
    controller: controller,
    initialPageNumber: page,
    passwordProvider: password,
    params: PdfViewerParams(
      onPageChanged: changed,
      onViewerReady: ready,
      textSelectionParams: const PdfTextSelectionParams(),
      pagePaintCallbacks: [
        if (finder != null) finder!.pageTextMatchPaintCallback,
      ],
    ),
  );
}
