import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../audio_player/narration_controller.dart';
import '../audio_player/widgets/mini_audio_player.dart';
import '../core/models/annotation_model.dart';
import '../core/models/app_settings.dart';
import '../core/models/paper.dart';
import '../core/models/parsed_document.dart';
import '../design_system/color_palettes.dart';
import '../design_system/responsive_breakpoints.dart';
import '../design_system/widgets/palette_switcher_button.dart';
import '../document_parser/layout_models.dart';
import '../document_parser/pdf_layout_extractor.dart';
import '../document_parser/scientific_document_parser.dart';
import '../library/library_controller.dart';
import '../documents/watch_folders.dart';
import '../reading_engine/narration_pipeline.dart';

enum ReaderViewMode { pdf, clean, split }

const paperInversion = ColorFilter.matrix(<double>[
  -.95,
  0,
  0,
  0,
  242.25,
  0,
  -.95,
  0,
  0,
  242.25,
  0,
  0,
  -.95,
  0,
  242.25,
  0,
  0,
  0,
  1,
  0,
]);

class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    required this.paper,
    this.embeddedInTab = false,
  });

  final Paper paper;
  final bool embeddedInTab;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> {
  final _pdfController = PdfViewerController();
  final _searchCtrl = TextEditingController();
  final _pipeline = const NarrationPipeline();
  final _blockKeys = <String, GlobalKey>{};
  final _uuid = const Uuid();

  PdfTextSearcher? _textSearcher;
  ReaderViewMode _viewMode = ReaderViewMode.pdf;
  bool _showSearchBar = false;
  bool _showSideTools = false;
  int _sideToolTab = 0; // 0 = Outline, 1 = Notes, 2 = Highlights, 3 = Bookmarks
  bool _isParsing = false;
  int _currentPage = 1;
  String? _lastAutoScrolledSegmentKey;
  int? _seenLocate;
  Offset? _lastDoubleTapLocalPosition;
  bool _followPausedByUser = false;
  final _interaction = Stopwatch();
  void _holdFollow() {
    _interaction
      ..reset()
      ..start();
    if (!_followPausedByUser && mounted) {
      setState(() => _followPausedByUser = true);
    }
  }

  ParsedDocument? _parsedDoc;
  List<ResearchNote> _notes = const [];
  List<PaperAnnotation> _annotations = const [];
  List<PaperBookmark> _bookmarks = const [];

  @override
  void initState() {
    super.initState();
    _loadDocumentAndMeta();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final layout = ResponsiveBreakpoints.of(context);
    if (layout != ScreenLayoutClass.desktop &&
        _viewMode == ReaderViewMode.split) {
      _viewMode = ReaderViewMode.pdf;
    }
  }

  @override
  void dispose() {
    _textSearcher?.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Uint8List? _treeBytes;
  String? _treeError;
  Future<void> _loadDocumentAndMeta() async {
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();

    if (widget.paper.filePath.startsWith('content://')) {
      try {
        final data = await watchChannel.invokeMethod<Uint8List>(
          'read',
          widget.paper.filePath,
        );
        if (!mounted) return;
        if (data == null) throw StateError('Missing file');
        setState(() => _treeBytes = data);
      } catch (_) {
        if (mounted) {
          setState(
            () => _treeError = 'PDF unavailable. Reconnect the folder or download it for offline use.',
          );
        }
        return;
      }
    }
    // If narration is already streaming Page 1 of this newly imported PDF,
    // bind immediately to its parsed document without interrupting audio!
    var parsed =
        (narration.activePaper?.id == widget.paper.id &&
            narration.activeDocument != null &&
            (widget.paper.pageCount <= 1 ||
                narration.activeDocument!.blocks.any((b) => b.pageNumber > 1)))
        ? narration.activeDocument
        : await library.loadParsedDocument(widget.paper.id);
    if (parsed != null &&
        (parsed.layoutSchemaVersion <
                ParsedDocument.currentLayoutSchemaVersion ||
            (widget.paper.pageCount > 1 &&
                !parsed.blocks.any((b) => b.pageNumber > 1))) &&
        (_treeBytes != null || File(widget.paper.filePath).existsSync())) {
      // Never reuse stale layout schema or get stuck on a Page-1-only preview doc!
      parsed = null;
    }
    if (parsed == null &&
        (_treeBytes != null || File(widget.paper.filePath).existsSync())) {
      setState(() => _isParsing = true);
      narration.setLoadingPdfState(true);
      try {
        const extractor = PdfLayoutExtractor();
        const parser = ScientificDocumentParser();
        var fullParseComplete = false;
        final layout = await extractor.extractFromFile(
          widget.paper.filePath,
          bytes: _treeBytes,
          passwordProvider: _promptPdfPassword,
          onPageOneReady: (pageOne, totalPages) {
            // Instant Page-1 parse if opening an unparsed PDF directly
            parser
                .parseInBackground(
                  paperId: widget.paper.id,
                  layout: ExtractedDocumentLayout(pages: [pageOne]),
                  fallbackTitle: widget.paper.title,
                )
                .then((quickDoc) {
                  if (mounted && !fullParseComplete && _parsedDoc == null) {
                    setState(() => _parsedDoc = quickDoc);
                  }
                })
                .catchError((_) {});
          },
        );
        parsed = await parser.parseInBackground(
          paperId: widget.paper.id,
          layout: layout,
          fallbackTitle: widget.paper.title,
        );
        fullParseComplete = true;
        await library.saveParsedDocumentEdits(parsed);
        if (narration.activePaper?.id == widget.paper.id) {
          narration.upgradeToFullDocumentSeamless(
            fullPaper: widget.paper,
            fullDocument: parsed,
          );
        }
      } catch (_) {}
      narration.setLoadingPdfState(false);
      if (mounted) setState(() => _isParsing = false);
    }

    final notes = await library.loadNotes(widget.paper.id);
    final annotations = await library.loadAnnotations(widget.paper.id);
    final bookmarks = await library.loadBookmarks(widget.paper.id);
    final progress = await library.repository.getReadingProgress(
      widget.paper.id,
    );

    if (!mounted) return;
    setState(() {
      _parsedDoc = parsed;
      _notes = notes;
      _annotations = annotations;
      _bookmarks = bookmarks;
      _currentPage = progress?.currentPage ?? 1;
    });

    if (parsed != null && narration.activePaper?.id != widget.paper.id) {
      await narration.loadPaper(
        paper: widget.paper,
        document: parsed,
        mode: ReadingMode.continueReading,
        autoPlay: false,
      );
    }
  }

  Future<String?> _promptPdfPassword() async {
    if (!mounted) return null;
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Password-Protected PDF'),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Enter PDF password'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Unlock'),
          ),
        ],
      ),
    );
  }

  void _syncScrollToActiveBlock(
    NarrationController narration,
    NarrationSegment? seg,
  ) {
    final locate =
        _seenLocate != null && _seenLocate != narration.locateRequest;
    _seenLocate = narration.locateRequest;
    if (seg == null ||
        (!locate && (!narration.followReading || !narration.isPlaying))) {
      return;
    }
    final key = '${seg.blockId}:${seg.sentenceIndexInBlock}:${seg.pageNumber}';
    if (!locate && key == _lastAutoScrolledSegmentKey) return;
    _lastAutoScrolledSegmentKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          narration.currentSegment != seg ||
          (!locate &&
              (!narration.followReading ||
                  !narration.isPlaying ||
                  (_interaction.isRunning &&
                      _interaction.elapsed.inSeconds < 4)))) {
        return;
      }
      _reveal(seg);
    });
  }

  void _reveal(NarrationSegment seg) {
    final controller = _pdfController;
    if (_viewMode != ReaderViewMode.clean &&
        controller.isReady &&
        seg.pageNumber > 0 &&
        seg.pageNumber <= controller.layout.pageLayouts.length) {
      final page = controller.layout.pageLayouts[seg.pageNumber - 1];
      final b = seg.bounds;
      final view = controller.visibleRect;
      final target = b == null
          ? page.topLeft & const Size(1, 1)
          : Rect.fromLTRB(
              page.left + b.left * page.width,
              page.top + b.top * page.height,
              page.left + b.right * page.width,
              page.top + b.bottom * page.height,
            );
      final dy = target.top < view.top || target.bottom > view.bottom;
      final dx =
          b != null && (target.right < view.left || target.left > view.right);
      if (dx || dy) {
        controller.goTo(
          controller.calcMatrixFor(
            Offset(
              dx ? target.center.dx : view.center.dx,
              dy ? target.top + view.height * .2 : view.center.dy,
            ),
            zoom: controller.currentZoom,
          ),
        );
      }
    }
    // Sync Clean Reading View scroll
    final key = _blockKeys[seg.blockId];
    if (key?.currentContext != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (key?.currentContext != null) {
          Scrollable.ensureVisible(
            key!.currentContext!,
            duration: const Duration(milliseconds: 280),
            alignment: 0.25,
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
  }

  Future<void> _toggleBookmarkForCurrentPage() async {
    final library = context.read<LibraryController>();
    final existing = _bookmarks
        .where((b) => b.pageNumber == _currentPage)
        .firstOrNull;
    if (existing != null) {
      await library.deleteBookmark(existing.id);
    } else {
      await library.saveBookmark(
        PaperBookmark(
          id: _uuid.v4(),
          paperId: widget.paper.id,
          pageNumber: _currentPage,
          label: 'Page $_currentPage',
          createdAt: DateTime.now(),
        ),
      );
    }
    final refreshed = await library.loadBookmarks(widget.paper.id);
    if (mounted) setState(() => _bookmarks = refreshed);
  }

  Future<void> _showSectionPickerForMode() async {
    final doc = _parsedDoc;
    if (doc == null || doc.sections.isEmpty) return;
    final selectedIds = <String>{
      for (final s in doc.sections)
        if (!s.isReferences) s.id,
    };
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Select Sections to Narrate'),
          content: SizedBox(
            width: 420,
            height: 360,
            child: ListView(
              children: doc.sections.map((sec) {
                return CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.only(left: (sec.level - 1) * 16.0),
                  title: Text(sec.title),
                  subtitle: Text('Page ${sec.pageNumber}'),
                  value: selectedIds.contains(sec.id),
                  onChanged: (v) => setState(() {
                    if (v == true) {
                      selectedIds.add(sec.id);
                    } else {
                      selectedIds.remove(sec.id);
                    }
                  }),
                );
              }).toList(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Read Selected'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && selectedIds.isNotEmpty && mounted) {
      await context.read<NarrationController>().loadPaper(
        paper: widget.paper,
        document: doc,
        mode: ReadingMode.selectedSections,
        selectedSectionIds: selectedIds,
        autoPlay: true,
      );
    }
  }

  bool _showOrder = false;

  Future<void> _paperOrder(ParsedDocument doc, {bool rebuild = false}) async {
    final library = context.read<LibraryController>();
    final player = context.read<NarrationController>();
    ParsedDocument updated;
    if (rebuild) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Reanalyze this paper?'),
          content: const Text(
            'Replace saved reading order and text corrections with a fresh local analysis. Your PDF stays unchanged.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Reanalyze'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
      setState(() => _isParsing = true);
      try {
        final layout = await const PdfLayoutExtractor().extractFromFile(
          widget.paper.filePath,
          bytes: _treeBytes,
          passwordProvider: _promptPdfPassword,
        );
        updated = await const ScientificDocumentParser().parseInBackground(
          paperId: widget.paper.id,
          layout: layout,
          fallbackTitle: widget.paper.title,
        );
        if (updated.blocks.isEmpty) throw StateError('No text');
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'No readable text found. Kept the previous analysis.',
              ),
            ),
          );
        }
        return;
      } finally {
        if (mounted) setState(() => _isParsing = false);
      }
    } else {
      final blocks = [...doc.blocks];
      final indices = [
        for (var i = 0; i < blocks.length; i++)
          if (blocks[i].pageNumber == _currentPage) i,
      ];
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, refresh) => AlertDialog(
            title: Text('Reading order · Page $_currentPage'),
            content: SizedBox(
              width: 550,
              height: 460,
              child: ListView.builder(
                itemCount: indices.length,
                itemBuilder: (context, n) {
                  final i = indices[n], b = blocks[i];
                  bool canMove(int j) =>
                      j >= 0 &&
                      j < blocks.length &&
                      !b.isHeading &&
                      !blocks[j].isHeading &&
                      b.sectionId == blocks[j].sectionId &&
                      b.pageNumber == blocks[j].pageNumber;
                  void move(int j) => refresh(() {
                    blocks[i] = blocks[j].copyWith(index: i);
                    blocks[j] = b.copyWith(index: j);
                  });
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text('#${i + 1}'),
                          Expanded(
                            child: Text(
                              ' · ${b.type.name}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Earlier',
                            icon: const Icon(Icons.arrow_upward),
                            onPressed: canMove(i - 1)
                                ? () => move(i - 1)
                                : null,
                          ),
                          IconButton(
                            tooltip: 'Later',
                            icon: const Icon(Icons.arrow_downward),
                            onPressed: canMove(i + 1)
                                ? () => move(i + 1)
                                : null,
                          ),
                          IconButton(
                            tooltip: b.muted ? 'Restore' : 'Exclude',
                            icon: Icon(
                              b.muted ? Icons.volume_off : Icons.volume_up,
                            ),
                            onPressed: () => refresh(
                              () => blocks[i] = b.copyWith(muted: !b.muted),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        b.effectiveText,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          decoration: b.muted
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      const Divider(),
                    ],
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Save order'),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;
      updated = doc.copyWith(blocks: blocks);
    }
    if (!mounted) return;
    await library.saveParsedDocumentEdits(updated);
    if (!mounted) return;
    setState(() => _parsedDoc = updated);
    await player.loadPaper(
      paper: widget.paper,
      document: updated,
      mode: ReadingMode.continueReading,
      autoPlay: false,
    );
  }

  Future<void> _editExtractedBlock(DocumentBlock block) async {
    final doc = _parsedDoc;
    if (doc == null) return;
    final ctrl = TextEditingController(text: block.effectiveText);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Correct Extracted Text'),
        content: SizedBox(
          width: 480,
          child: TextField(
            controller: ctrl,
            maxLines: 7,
            autofocus: true,
            decoration: const InputDecoration(
              helperText: 'Edits apply to Clean Reading View & narration only; the original PDF is never modified.',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save Correction'),
          ),
        ],
      ),
    );
    if (saved != null && mounted) {
      final updatedBlocks = doc.blocks
          .map((b) => b.id == block.id ? b.copyWith(userEditedText: saved) : b)
          .toList();
      final updatedDoc = doc.copyWith(blocks: updatedBlocks);
      await context.read<LibraryController>().saveParsedDocumentEdits(
        updatedDoc,
      );
      setState(() => _parsedDoc = updatedDoc);
      if (mounted) {
        await context.read<NarrationController>().loadPaper(
          paper: widget.paper,
          document: updatedDoc,
          mode: ReadingMode.continueReading,
          autoPlay: false,
        );
      }
    }
  }

  Future<void> _addBlockAnnotation(
    DocumentBlock block,
    AnnotationType type,
  ) async {
    final library = context.read<LibraryController>();
    final commentCtrl = TextEditingController();
    if (type == AnnotationType.comment) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Add Paragraph Note'),
          content: TextField(
            controller: commentCtrl,
            maxLines: 4,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Write your research comment for this paragraph...',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (ok != true || commentCtrl.text.trim().isEmpty) return;
      final now = DateTime.now();
      await library.saveNote(
        ResearchNote(
          id: _uuid.v4(),
          paperId: widget.paper.id,
          blockId: block.id,
          pageNumber: block.pageNumber,
          title: block.sectionTitle ?? 'Page ${block.pageNumber} Note',
          content: commentCtrl.text.trim(),
          createdAt: now,
          updatedAt: now,
        ),
      );
      final notes = await library.loadNotes(widget.paper.id);
      if (mounted) setState(() => _notes = notes);
      return;
    }

    await library.saveAnnotation(
      PaperAnnotation(
        id: _uuid.v4(),
        paperId: widget.paper.id,
        pageNumber: block.pageNumber,
        blockId: block.id,
        type: type,
        selectedText: block.effectiveText.length > 260
            ? '${block.effectiveText.substring(0, 260)}...'
            : block.effectiveText,
        colorHex: type == AnnotationType.highlight ? '#F59E0B' : '#2563EB',
        createdAt: DateTime.now(),
      ),
    );
    final anns = await library.loadAnnotations(widget.paper.id);
    if (mounted) {
      setState(() => _annotations = anns);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            type == AnnotationType.highlight
                ? 'Paragraph highlighted'
                : 'Paragraph underlined',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final layout = ResponsiveBreakpoints.of(context);
    final isBookmarked = _bookmarks.any((b) => b.pageNumber == _currentPage);

    return Consumer<NarrationController>(
      builder: (context, narration, _) {
        final activeSeg = narration.activePaper?.id == widget.paper.id
            ? narration.currentSegment
            : null;
        if (narration.activePaper?.id == widget.paper.id &&
            narration.activeDocument != null &&
            (_parsedDoc == null ||
                narration.activeDocument!.blocks.length >
                    _parsedDoc!.blocks.length)) {
          _parsedDoc = narration.activeDocument;
        }
        _syncScrollToActiveBlock(narration, activeSeg);

        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.equal, control: true): () {
              if (_pdfController.isReady) _pdfController.zoomUp();
            },
            const SingleActivator(LogicalKeyboardKey.minus, control: true): () {
              if (_pdfController.isReady) _pdfController.zoomDown();
            },
            const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
              setState(() => _showSearchBar = !_showSearchBar);
            },
          },
          child: Scaffold(
            appBar: AppBar(
              automaticallyImplyLeading: !widget.embeddedInTab,
              bottom: const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: PaletteAccentStripe(height: 3),
              ),
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.paper.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(fontSize: 14.5),
                  ),
                  Text(
                    [
                      'Page $_currentPage${widget.paper.pageCount > 0 ? ' of ${widget.paper.pageCount}' : ''}',
                      if (narration.activePaper?.id == widget.paper.id &&
                          narration.prebakeStatusLabel != null)
                        narration.prebakeStatusLabel!,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(fontSize: 11.5),
                  ),
                ],
              ),
              actions: [
                // View mode switcher: PDF / Split (desktop) / Clean Reading View
                SegmentedButton<ReaderViewMode>(
                  showSelectedIcon: false,
                  segments: [
                    const ButtonSegment(
                      value: ReaderViewMode.pdf,
                      label: Text('PDF', style: TextStyle(fontSize: 12)),
                    ),
                    if (layout == ScreenLayoutClass.desktop)
                      const ButtonSegment(
                        value: ReaderViewMode.split,
                        label: Text('Split', style: TextStyle(fontSize: 12)),
                      ),
                    const ButtonSegment(
                      value: ReaderViewMode.clean,
                      label: Text('Clean', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                  selected: {_viewMode},
                  onSelectionChanged: (s) =>
                      setState(() => _viewMode = s.first),
                ),
                const SizedBox(width: 8),
                if (layout != ScreenLayoutClass.phone) ...[
                  const PaletteSwitcherButton(compact: true),
                  const SizedBox(width: 4),
                ],
                IconButton(
                  tooltip: 'Search in PDF (Ctrl+F)',
                  icon: const Icon(Icons.search_rounded),
                  onPressed: () =>
                      setState(() => _showSearchBar = !_showSearchBar),
                ),
                IconButton(
                  tooltip: isBookmarked ? 'Remove bookmark' : 'Bookmark page',
                  icon: Icon(
                    isBookmarked
                        ? Icons.bookmark_rounded
                        : Icons.bookmark_border_rounded,
                    color: isBookmarked ? theme.colorScheme.secondary : null,
                  ),
                  onPressed: _toggleBookmarkForCurrentPage,
                ),
                PopupMenuButton<String>(
                  tooltip: 'Reading mode',
                  icon: const Icon(Icons.headphones_rounded),
                  onSelected: (value) async {
                    final doc = _parsedDoc;
                    if (doc == null) return;
                    if (value == 'preview') {
                      setState(() => _showOrder = !_showOrder);
                      return;
                    }
                    if (value == 'order' || value == 'rebuild') {
                      if (!_isParsing) {
                        await _paperOrder(doc, rebuild: value == 'rebuild');
                      }
                      return;
                    }
                    if (value == 'full') {
                      await narration.loadPaper(
                        paper: widget.paper,
                        document: doc,
                        mode: ReadingMode.fullPaper,
                        autoPlay: true,
                      );
                    } else if (value == 'abstract') {
                      await narration.loadPaper(
                        paper: widget.paper,
                        document: doc,
                        mode: ReadingMode.abstractOnly,
                        autoPlay: true,
                      );
                    } else if (value == 'sections') {
                      await _showSectionPickerForMode();
                    } else if (value == 'continue') {
                      await narration.loadPaper(
                        paper: widget.paper,
                        document: doc,
                        mode: ReadingMode.continueReading,
                        autoPlay: true,
                      );
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'preview',
                      child: Text('Show / hide PDF order numbers'),
                    ),
                    PopupMenuItem(
                      value: 'order',
                      child: Text('Edit page order & exclusions'),
                    ),
                    PopupMenuItem(
                      value: 'rebuild',
                      child: Text('Reanalyze paper offline'),
                    ),
                    PopupMenuItem(
                      value: 'continue',
                      child: Text('Continue Listening'),
                    ),
                    PopupMenuItem(
                      value: 'full',
                      child: Text('Read Full Paper (from Title)'),
                    ),
                    PopupMenuItem(
                      value: 'abstract',
                      child: Text('Read Abstract Only'),
                    ),
                    PopupMenuItem(
                      value: 'sections',
                      child: Text('Choose Sections to Read...'),
                    ),
                  ],
                ),
                IconButton(
                  tooltip: 'Outline, Notes & Annotations',
                  icon: Icon(
                    _showSideTools
                        ? Icons.menu_open_rounded
                        : Icons.toc_rounded,
                  ),
                  onPressed: () =>
                      setState(() => _showSideTools = !_showSideTools),
                ),
              ],
            ),
            body: Column(
              children: [
                if (_showSearchBar)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    color: theme.colorScheme.surface,
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _searchCtrl,
                            autofocus: true,
                            decoration: const InputDecoration(
                              hintText: 'Search text inside PDF...',
                              isDense: true,
                            ),
                            onSubmitted: (q) =>
                                _textSearcher?.startTextSearch(q),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Previous match',
                          icon: const Icon(Icons.keyboard_arrow_up_rounded),
                          onPressed: () => _textSearcher?.goToPrevMatch(),
                        ),
                        IconButton(
                          tooltip: 'Next match',
                          icon: const Icon(Icons.keyboard_arrow_down_rounded),
                          onPressed: () => _textSearcher?.goToNextMatch(),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () {
                            _textSearcher?.resetTextSearch();
                            setState(() => _showSearchBar = false);
                          },
                        ),
                      ],
                    ),
                  ),
                if (_isParsing) const LinearProgressIndicator(minHeight: 3),
                Expanded(
                  child: Row(
                    children: [
                      Expanded(
                        child: Stack(
                          children: [
                            Listener(
                              onPointerDown: (_) => _holdFollow(),
                              onPointerSignal: (_) => _holdFollow(),
                              onPointerMove: (_) => _holdFollow(),
                              child: _buildReaderContent(
                                context,
                                narration,
                                activeSeg,
                              ),
                            ),
                            if (_followPausedByUser &&
                                activeSeg != null &&
                                (narration.followReading ||
                                    narration.isPlaying))
                              Positioned(
                                bottom: 16,
                                left: 0,
                                right: 0,
                                child: Center(
                                  child: FilledButton.tonalIcon(
                                    onPressed: () {
                                      setState(
                                        () => _followPausedByUser = false,
                                      );
                                      narration.locateSentence();
                                    },
                                    icon: const Icon(
                                      Icons.my_location_rounded,
                                      size: 16,
                                    ),
                                    label: const Text('Return to Text'),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (_showSideTools) ...[
                        const VerticalDivider(width: 1),
                        SizedBox(
                          width: layout == ScreenLayoutClass.phone ? 280 : 320,
                          child: _buildSideToolsPanel(context, narration),
                        ),
                      ],
                    ],
                  ),
                ),
                if (!widget.embeddedInTab) const MiniAudioPlayer(),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildReaderContent(
    BuildContext context,
    NarrationController narration,
    NarrationSegment? activeSeg,
  ) {
    final pdfPane = _buildPdfView(context, activeSeg);
    final cleanPane = _buildCleanReadingView(context, narration, activeSeg);

    return switch (_viewMode) {
      ReaderViewMode.pdf => pdfPane,
      ReaderViewMode.clean => cleanPane,
      ReaderViewMode.split => Row(
        children: [
          Expanded(flex: 11, child: pdfPane),
          const VerticalDivider(width: 1),
          Expanded(flex: 9, child: cleanPane),
        ],
      ),
    };
  }

  Widget _buildPdfView(BuildContext context, NarrationSegment? activeSeg) {
    final file = File(widget.paper.filePath);
    if (_treeError != null) return Center(child: Text(_treeError!));
    if (_treeBytes == null && widget.paper.filePath.startsWith('content://')) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_treeBytes == null && !file.existsSync()) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'PDF file is missing at:\n${widget.paper.filePath}',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final invert = context.watch<LibraryController>().settings.invertPdf(
      Theme.of(context).brightness == Brightness.dark,
    );
    final params = PdfViewerParams(
      pageImageColorFilter: invert ? paperInversion : null,
      sizeDelegateProvider: const PdfViewerSizeDelegateProviderSmart(),
      onPageChanged: (pageNumber) {
        if (pageNumber != null && pageNumber != _currentPage) {
          setState(() => _currentPage = pageNumber);
        }
      },
      onViewerReady: (document, controller) {
        _textSearcher ??= PdfTextSearcher(controller);
      },
      pageOverlaysBuilder: (context, pageRect, page) {
        final overlays = <Widget>[
          if (_showOrder)
            for (final b in _parsedDoc?.blocks ?? const <DocumentBlock>[])
              if (b.pageNumber == page.pageNumber && b.bounds != null)
                Positioned(
                  left: b.bounds!.left * pageRect.width,
                  top: b.bounds!.top * pageRect.height,
                  child: IgnorePointer(
                    child: ColoredBox(
                      color: b.muted ? Colors.grey : Colors.indigo,
                      child: Text(
                        ' ${b.index + 1} ',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ),
          // Accurate column-aware double-tap-to-read hit layer over the PDF page
          // (single taps/clicks never interrupt playback or switch paragraphs)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onDoubleTapDown: (details) {
                _lastDoubleTapLocalPosition = details.localPosition;
              },
              onDoubleTap: () {
                final pos = _lastDoubleTapLocalPosition;
                if (pos == null ||
                    pageRect.width <= 0 ||
                    pageRect.height <= 0) {
                  return;
                }
                final nx = (pos.dx / pageRect.width).clamp(0.0, 1.0);
                final ny = (pos.dy / pageRect.height).clamp(0.0, 1.0);
                context.read<NarrationController>().playFromPdfTap(
                  pageNumber: page.pageNumber,
                  normalizedX: nx,
                  normalizedY: ny,
                );
              },
            ),
          ),
        ];
        if (activeSeg != null) {
          final paletteExt = Theme.of(context)
              .extension<SitePaletteThemeExtension>();
          final isFigOrTable = activeSeg.isFigureOrTableHighlight;
          final fillColor = isFigOrTable
              ? (paletteExt?.pdfFigureHighlightFill ??
                    const Color(0xFF1E8E3E).withValues(alpha: 0.22))
              : (paletteExt?.pdfSentenceHighlightFill ??
                    const Color(0xFF1A73E8).withValues(alpha: 0.22));
          final borderColor = isFigOrTable
              ? (paletteExt?.pdfFigureHighlightBorder ??
                    const Color(0xFF1E8E3E))
              : (paletteExt?.pdfSentenceHighlightBorder ??
                    const Color(0xFF1A73E8));

          final pageRects = activeSeg.effectiveHighlightRects
              .where((r) => r.pageNumber == page.pageNumber)
              .toList();

          for (var idx = 0; idx < pageRects.length; idx++) {
            final b = pageRects[idx].bounds;
            final leftPx = (b.left * pageRect.width - 2).clamp(
              0.0,
              pageRect.width,
            );
            final topPx = (b.top * pageRect.height - 1.5).clamp(
              0.0,
              pageRect.height,
            );
            final widthPx = ((b.right - b.left) * pageRect.width + 4).clamp(
              20.0,
              pageRect.width - leftPx,
            );
            final heightPx = ((b.bottom - b.top) * pageRect.height + 3).clamp(
              14.0,
              pageRect.height - topPx,
            );

            overlays.add(
              Positioned(
                left: leftPx,
                top: topPx,
                width: widthPx,
                height: heightPx,
                child: IgnorePointer(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    decoration: BoxDecoration(
                      color: fillColor,
                      border: Border.all(
                        color: borderColor,
                        width: isFigOrTable ? 2.2 : 1.4,
                      ),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: isFigOrTable && idx == 0
                        ? Align(
                            alignment: Alignment.topRight,
                            child: Container(
                              margin: const EdgeInsets.all(3),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: borderColor,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                activeSeg.isAiSummarized
                                    ? 'AI Summary'
                                    : 'Figure / Table',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          )
                        : null,
                  ),
                ),
              ),
            );
          }
        }
        return overlays;
      },
    );
    return Stack(
      children: [
        if (_treeBytes != null)
          PdfViewer.data(
            _treeBytes!,
            sourceName: widget.paper.filePath,
            controller: _pdfController,
            initialPageNumber: _currentPage,
            passwordProvider: _promptPdfPassword,
            params: params,
          )
        else
          PdfViewer.file(
            widget.paper.filePath,
            controller: _pdfController,
            initialPageNumber: _currentPage,
            passwordProvider: _promptPdfPassword,
            params: params,
          ),
        // Floating PDF zoom controls
        Positioned(
          right: 14,
          bottom: 14,
          child: Card(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Zoom out',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.zoom_out_rounded, size: 18),
                  onPressed: () {
                    if (_pdfController.isReady) _pdfController.zoomDown();
                  },
                ),
                IconButton(
                  tooltip: 'Zoom in',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.zoom_in_rounded, size: 18),
                  onPressed: () {
                    if (_pdfController.isReady) _pdfController.zoomUp();
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCleanReadingView(
    BuildContext context,
    NarrationController narration,
    NarrationSegment? activeSeg,
  ) {
    final theme = Theme.of(context);
    final doc = _parsedDoc;
    final library = context.watch<LibraryController>();
    final fontSize = library.settings.cleanViewFontSize;

    if (doc == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Parsing scientific document structure...'),
        ),
      );
    }

    if (doc.isScanned && doc.blocks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.document_scanner_outlined, size: 42),
              const SizedBox(height: 12),
              Text('Scanned PDF Detected', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(
                'This PDF contains page images without an embedded text layer. You can view it in PDF mode, or run local OCR (Tesseract) when installed on desktop.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }

    final displayBlocks = doc.blocks
        .where(
          (b) =>
              b.type != DocumentBlockType.runningHeader &&
              b.type != DocumentBlockType.runningFooter &&
              b.type != DocumentBlockType.pageNumber,
        )
        .toList();

    return Container(
      color: theme.scaffoldBackgroundColor,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740),
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 48),
            itemCount: displayBlocks.length,
            itemBuilder: (context, i) {
              final block = displayBlocks[i];
              final key = _blockKeys.putIfAbsent(block.id, GlobalKey.new);
              final isActive = activeSeg?.blockId == block.id;
              final isHighlighted = _annotations.any(
                (a) =>
                    a.blockId == block.id && a.type == AnnotationType.highlight,
              );
              final isUnderlined = _annotations.any(
                (a) =>
                    a.blockId == block.id && a.type == AnnotationType.underline,
              );

              final displayClean = _pipeline.prepareDisplayText(
                block.effectiveText,
                blockType: block.type,
                settings: library.settings.narration,
              );
              final textToShow = displayClean.isEmpty
                  ? block.effectiveText
                  : displayClean;

              final isMutedBlock =
                  block.type == DocumentBlockType.standaloneEquation ||
                  block.type == DocumentBlockType.figureCaption ||
                  block.type == DocumentBlockType.table ||
                  block.type == DocumentBlockType.referenceEntry ||
                  block.type == DocumentBlockType.authorsMetadata ||
                  block.type == DocumentBlockType.publisherNotice;

              TextStyle style;
              if (block.type == DocumentBlockType.title) {
                style = theme.textTheme.headlineMedium!.copyWith(
                  fontSize: fontSize + 7,
                );
              } else if (block.type == DocumentBlockType.sectionHeading ||
                  block.type == DocumentBlockType.abstractHeading ||
                  block.type == DocumentBlockType.referencesHeading) {
                style = theme.textTheme.titleLarge!.copyWith(
                  fontSize: fontSize + 3,
                );
              } else if (block.type == DocumentBlockType.subsectionHeading ||
                  block.type == DocumentBlockType.subsubsectionHeading) {
                style = theme.textTheme.titleMedium!.copyWith(
                  fontSize: fontSize + 1,
                );
              } else {
                style = theme.textTheme.bodyLarge!.copyWith(
                  fontSize: fontSize,
                  height: 1.65,
                  color: isMutedBlock
                      ? theme.colorScheme.onSurfaceVariant
                      : theme.colorScheme.onSurface,
                  fontStyle: block.type == DocumentBlockType.standaloneEquation
                      ? FontStyle.italic
                      : FontStyle.normal,
                  decoration: isUnderlined
                      ? TextDecoration.underline
                      : TextDecoration.none,
                );
              }

              return Container(
                key: key,
                margin: EdgeInsets.only(
                  top: block.isHeading ? 18 : 6,
                  bottom: 6,
                ),
                decoration: BoxDecoration(
                  color: isActive
                      ? theme.colorScheme.secondaryContainer.withValues(
                          alpha: 0.72,
                        )
                      : (isHighlighted
                            ? Colors.amber.withValues(alpha: 0.16)
                            : Colors.transparent),
                  borderRadius: BorderRadius.circular(10),
                  border: isActive
                      ? Border.all(
                          color: theme.colorScheme.secondary,
                          width: 1.4,
                        )
                      : null,
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onDoubleTap: () => narration.playFromBlockIndex(block.index),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (block.type == DocumentBlockType.standaloneEquation)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              'EQUATION (SKIPPED IN DEFAULT NARRATION)',
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontSize: 10,
                                color: theme.colorScheme.secondary,
                              ),
                            ),
                          ),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: Text(textToShow, style: style)),
                            PopupMenuButton<String>(
                              padding: EdgeInsets.zero,
                              iconSize: 17,
                              icon: Icon(
                                Icons.more_vert_rounded,
                                color: theme.colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.55),
                              ),
                              onSelected: (action) {
                                if (action == 'read') {
                                  narration.playFromBlockIndex(block.index);
                                } else if (action == 'highlight') {
                                  _addBlockAnnotation(
                                    block,
                                    AnnotationType.highlight,
                                  );
                                } else if (action == 'underline') {
                                  _addBlockAnnotation(
                                    block,
                                    AnnotationType.underline,
                                  );
                                } else if (action == 'note') {
                                  _addBlockAnnotation(
                                    block,
                                    AnnotationType.comment,
                                  );
                                } else if (action == 'edit') {
                                  _editExtractedBlock(block);
                                }
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'read',
                                  child: Text('Read from here'),
                                ),
                                PopupMenuItem(
                                  value: 'highlight',
                                  child: Text('Highlight paragraph'),
                                ),
                                PopupMenuItem(
                                  value: 'underline',
                                  child: Text('Underline paragraph'),
                                ),
                                PopupMenuItem(
                                  value: 'note',
                                  child: Text('Add paragraph note'),
                                ),
                                PopupMenuItem(
                                  value: 'edit',
                                  child: Text('Correct extracted text'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildSideToolsPanel(
    BuildContext context,
    NarrationController narration,
  ) {
    final theme = Theme.of(context);
    final doc = _parsedDoc;
    final library = context.read<LibraryController>();

    return Container(
      color: theme.colorScheme.surface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(8),
            child: SegmentedButton<int>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: 0,
                  label: Text('Outline', style: TextStyle(fontSize: 11)),
                ),
                ButtonSegment(
                  value: 1,
                  label: Text('Notes', style: TextStyle(fontSize: 11)),
                ),
                ButtonSegment(
                  value: 2,
                  label: Text('Marks', style: TextStyle(fontSize: 11)),
                ),
              ],
              selected: {_sideToolTab},
              onSelectionChanged: (s) => setState(() => _sideToolTab = s.first),
            ),
          ),
          const Divider(),
          Expanded(
            child: switch (_sideToolTab) {
              0 =>
                doc == null || doc.sections.isEmpty
                    ? const Center(child: Text('No sections detected'))
                    : ListView.builder(
                        itemCount: doc.sections.length,
                        itemBuilder: (_, i) {
                          final sec = doc.sections[i];
                          return ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.only(
                              left: 12.0 + (sec.level - 1) * 14.0,
                              right: 12,
                            ),
                            title: Text(
                              sec.title,
                              style: TextStyle(
                                fontWeight: sec.level == 1
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: sec.isReferences
                                    ? theme.colorScheme.onSurfaceVariant
                                    : null,
                              ),
                            ),
                            trailing: Text(
                              'p.${sec.pageNumber}',
                              style: theme.textTheme.bodySmall,
                            ),
                            onTap: () {
                              if (_pdfController.isReady) {
                                _pdfController.goToPage(
                                  pageNumber: sec.pageNumber,
                                );
                              }
                              narration.playFromBlockIndex(sec.startBlockIndex);
                            },
                          );
                        },
                      ),
              1 => ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (_notes.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'No notes yet. Tap the menu on any paragraph in Clean View to add a paragraph note.',
                      ),
                    ),
                  ..._notes.map(
                    (n) => Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        title: Text(n.title),
                        subtitle: Text(n.content),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18),
                          onPressed: () async {
                            await library.deleteNote(n.id, widget.paper.id);
                            final refreshed = await library.loadNotes(
                              widget.paper.id,
                            );
                            setState(() => _notes = refreshed);
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              _ => ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  Text('BOOKMARKS', style: theme.textTheme.labelMedium),
                  const SizedBox(height: 6),
                  if (_bookmarks.isEmpty)
                    Text('No bookmarks yet.', style: theme.textTheme.bodySmall),
                  ..._bookmarks.map(
                    (b) => ListTile(
                      dense: true,
                      leading: const Icon(Icons.bookmark_rounded, size: 18),
                      title: Text(b.label),
                      onTap: () {
                        if (_pdfController.isReady) {
                          _pdfController.goToPage(pageNumber: b.pageNumber);
                        }
                      },
                      trailing: IconButton(
                        icon: const Icon(Icons.close_rounded, size: 16),
                        onPressed: () async {
                          await library.deleteBookmark(b.id);
                          final refreshed = await library.loadBookmarks(
                            widget.paper.id,
                          );
                          setState(() => _bookmarks = refreshed);
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'HIGHLIGHTS & UNDERLINES',
                    style: theme.textTheme.labelMedium,
                  ),
                  const SizedBox(height: 6),
                  if (_annotations.isEmpty)
                    Text(
                      'No highlights yet.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ..._annotations.map(
                    (a) => Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: ListTile(
                        dense: true,
                        title: Text(
                          a.selectedText,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text('${a.type.name} · Page ${a.pageNumber}'),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, size: 16),
                          onPressed: () async {
                            await library.deleteAnnotation(a.id);
                            final refreshed = await library.loadAnnotations(
                              widget.paper.id,
                            );
                            setState(() => _annotations = refreshed);
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            },
          ),
        ],
      ),
    );
  }
}
