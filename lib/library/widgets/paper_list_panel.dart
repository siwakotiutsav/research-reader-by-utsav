import 'dart:io';

import '../../documents/watch_folders.dart';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../audio_player/narration_controller.dart';
import '../../core/models/collection_model.dart';
import '../../core/models/paper.dart';
import '../../core/models/parsed_document.dart';
import '../../design_system/app_colors.dart';
import '../../design_system/widgets/brand_logo.dart';
import '../library_controller.dart';

class PaperListPanel extends StatefulWidget {
  const PaperListPanel({
    super.key,
    required this.onOpenPaper,
    required this.onListenPaper,
    required this.onSelectPaper,
    this.onStreamOpenImportedPaper,
    this.isCompact = false,
  });

  final ValueChanged<Paper> onOpenPaper;
  final ValueChanged<Paper> onListenPaper;
  final ValueChanged<Paper> onSelectPaper;
  final ValueChanged<Paper>? onStreamOpenImportedPaper;
  final bool isCompact;

  @override
  State<PaperListPanel> createState() => _PaperListPanelState();
}

class _PaperListPanelState extends State<PaperListPanel> {
  final _searchCtrl = TextEditingController();
  bool _isDraggingFiles = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _tags(LibraryController library, Paper paper) async {
    final entry = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => Consumer<LibraryController>(
        builder: (ctx, model, _) {
          final current = model.allPapers.firstWhere(
            (p) => p.id == paper.id,
            orElse: () => paper,
          );
          return AlertDialog(
            title: const Text('Status & categories'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final name in statuses)
                        ChoiceChip(
                          label: Text(name),
                          selected: model.statusOf(current) == name,
                          onSelected: (_) =>
                              model.setWorkflow(current.id, name),
                        ),
                    ],
                  ),
                  const Divider(),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final tag in model.tags)
                        FilterChip(
                          label: Text(tag.name),
                          selected: current.tagIds.contains(tag.id),
                          onSelected: (yes) =>
                              model.togglePaperTag(current.id, tag.id, !yes),
                        ),
                    ],
                  ),
                  TextField(
                    controller: entry,
                    decoration: InputDecoration(
                      labelText: 'New category',
                      suffixIcon: IconButton(
                        icon: const Icon(Icons.add),
                        onPressed: () async {
                          final name = entry.text.trim();
                          if (name.isEmpty) return;
                          entry.clear();
                          final matches = model.tags.where(
                            (t) => t.name.toLowerCase() == name.toLowerCase(),
                          );
                          final tag = matches.isEmpty
                              ? await model.createTag(name, '#2563EB')
                              : matches.first;
                          if (!current.tagIds.contains(tag.id)) {
                            await model.togglePaperTag(
                              current.id,
                              tag.id,
                              false,
                            );
                          }
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Done'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _watchBar(LibraryController model) => SizedBox(
    height: 48,
    child: ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      children: [
        TextButton.icon(
          icon: const Icon(Icons.folder_open),
          label: const Text('Link Watch Folder'),
          onPressed: model.scanning
              ? null
              : () async {
                  try {
                    final path = Platform.isAndroid
                        ? await watchChannel.invokeMethod<String>('pick')
                        : await FilePicker.platform.getDirectoryPath();
                    if (path != null) {
                      await model.watches.link(path);
                      await model.scanFolders();
                    }
                  } catch (_) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Could not link folder. Check folder permissions.',
                          ),
                        ),
                      );
                    }
                  }
                },
        ),
        IconButton(
          tooltip: model.scanMessage,
          icon: Icon(model.scanning ? Icons.hourglass_empty : Icons.refresh),
          onPressed: model.scanning ? null : () => model.scanFolders(),
        ),
        if (model.scanMessage.contains('unavailable'))
          Center(child: Text(model.scanMessage)),
        if (model.roots.isNotEmpty)
          PopupMenuButton<String>(
            tooltip: 'Stop watching a folder',
            icon: const Icon(Icons.folder_off_outlined),
            onSelected: (root) async {
              await model.watches.unlink(root);
              await model.scanFolders();
            },
            itemBuilder: (_) => [
              for (final root in model.roots)
                PopupMenuItem(value: root, child: Text('Stop watching $root')),
            ],
          ),
        for (final name in statuses)
          Padding(
            padding: const EdgeInsets.only(right: 5),
            child: FilterChip(
              label: Text(name),
              selected: model.workflowFilter == name,
              onSelected: (v) => model.filterWorkflow(v ? name : null),
            ),
          ),
        for (final tag in model.tags)
          Padding(
            padding: const EdgeInsets.only(right: 5),
            child: FilterChip(
              label: Text(tag.name),
              selected: model.categoryFilters.contains(tag.id),
              onSelected: (_) => model.filterCategory(tag.id),
            ),
          ),
      ],
    ),
  );

  Future<void> _pickAndImportPdfs(LibraryController library) async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      allowMultiple: true,
    );
    if (res == null || res.files.isEmpty) return;
    final paths = res.files
        .map((f) => f.path)
        .whereType<String>()
        .where((p) => p.isNotEmpty)
        .toList();
    if (paths.isEmpty) return;
    await _runImport(library, paths);
  }

  Future<void> _pickAndImportFolder(LibraryController library) async {
    final folder = await FilePicker.platform.getDirectoryPath();
    if (folder == null || folder.isEmpty) return;
    final paths = await library.importService.collectPdfsFromFolder(folder);
    if (paths.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No PDF files found in that folder.')),
        );
      }
      return;
    }
    await _runImport(library, paths);
  }

  Future<void> _runImport(LibraryController library, List<String> paths) async {
    final narration = context.read<NarrationController>();
    var readerAutoOpened = false;
    Paper? streamedPaper;

    final outcomes = await library.importPdfPaths(
      paths,
      onPageOneReady: (Paper quickPaper, ParsedDocument pageOneDoc) {
        if (!mounted || readerAutoOpened) return;
        readerAutoOpened = true;
        streamedPaper = quickPaper;
        // 1. Immediately launch background pre-baking (Chunk 0 + Chunk 1 +
        //    subsequent chunks into local Kokoro cache) even before Listen is tapped!
        narration.startStreamingFromPageOne(
          quickPaper: quickPaper,
          pageOneDocument: pageOneDoc,
          autoPlay: false,
        );
        // 2. Immediately open the visual PDF viewer (never dump into plain text)
        (widget.onStreamOpenImportedPaper ?? widget.onOpenPaper)(quickPaper);
      },
    );
    if (!mounted) return;

    // Seamlessly upgrade streaming queue with full multi-page parsed document
    final firstImported = outcomes
        .where((o) => o.importedPaper != null)
        .map((o) => o.importedPaper!)
        .firstOrNull;
    if (firstImported != null) {
      final fullDoc = await library.loadParsedDocument(firstImported.id);
      if (fullDoc != null &&
          (streamedPaper?.id == firstImported.id ||
              narration.activePaper?.id == firstImported.id)) {
        narration.upgradeToFullDocumentSeamless(
          fullPaper: firstImported,
          fullDocument: fullDoc,
        );
      } else if (!readerAutoOpened && mounted) {
        // Single-page or already-cached fallback: open visual PDF & pre-bake audio
        if (fullDoc != null) {
          await narration.loadPaper(
            paper: firstImported,
            document: fullDoc,
            autoPlay: false,
          );
        }
        if (mounted) {
          (widget.onStreamOpenImportedPaper ?? widget.onOpenPaper)(
            firstImported,
          );
        }
      }
    }

    if (!mounted) return;
    final imported = outcomes.where((o) => o.isSuccess).length;
    final dups = outcomes.where((o) => o.duplicate != null).toList();
    final errors = outcomes.where((o) => o.error != null).toList();

    final summaryParts = <String>[
      if (imported > 0) 'Imported $imported paper${imported == 1 ? '' : 's'}',
      if (dups.isNotEmpty)
        '${dups.length} duplicate${dups.length == 1 ? '' : 's'} detected',
      if (errors.isNotEmpty) '${errors.length} failed',
    ];
    if (summaryParts.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(summaryParts.join(' · ')),
          action: dups.isNotEmpty
              ? SnackBarAction(
                  label: 'Import Anyway',
                  onPressed: () {
                    library.importPdfPaths(
                      dups.map((d) => d.sourcePath).toList(),
                      allowDuplicates: true,
                    );
                  },
                )
              : null,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDesktopPlatform =
        !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

    return Consumer<LibraryController>(
      builder: (context, library, _) {
        final papers = library.visiblePapers;
        final importProg = library.activeImportProgress;
        final hasBulk = library.bulkSelectedIds.isNotEmpty;

        Widget content = Column(
          children: [
            _watchBar(library),
            // Search & toolbar header
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                border: Border(
                  bottom: BorderSide(color: theme.colorScheme.outlineVariant),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          onChanged: library.setSearchQuery,
                          decoration: InputDecoration(
                            hintText: 'Search papers, authors, abstracts, notes, full text...',
                            prefixIcon: const Icon(
                              Icons.search_rounded,
                              size: 20,
                            ),
                            suffixIcon: library.searchQuery.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 18,
                                    ),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      library.setSearchQuery('');
                                    },
                                  )
                                : null,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.icon(
                        onPressed: () => _pickAndImportPdfs(library),
                        icon: const Icon(Icons.upload_file_rounded, size: 18),
                        label: Text(widget.isCompact ? 'Import' : 'Import PDF'),
                      ),
                      if (isDesktopPlatform && !widget.isCompact) ...[
                        const SizedBox(width: 6),
                        OutlinedButton.icon(
                          onPressed: () => _pickAndImportFolder(library),
                          icon: const Icon(
                            Icons.drive_folder_upload_outlined,
                            size: 18,
                          ),
                          label: const Text('Folder'),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text(
                        '${papers.length} ${papers.length == 1 ? 'paper' : 'papers'}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      PopupMenuButton<PaperSortField>(
                        tooltip: 'Sort papers',
                        initialValue: library.sortField,
                        onSelected: library.setSortField,
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: PaperSortField.importedAtDesc,
                            child: Text('Recently Added'),
                          ),
                          PopupMenuItem(
                            value: PaperSortField.lastOpenedDesc,
                            child: Text('Recently Opened'),
                          ),
                          PopupMenuItem(
                            value: PaperSortField.titleAsc,
                            child: Text('Title (A–Z)'),
                          ),
                          PopupMenuItem(
                            value: PaperSortField.yearDesc,
                            child: Text('Publication Year'),
                          ),
                          PopupMenuItem(
                            value: PaperSortField.progressDesc,
                            child: Text('Reading Progress'),
                          ),
                        ],
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.sort_rounded, size: 17),
                            const SizedBox(width: 4),
                            Text('Sort', style: theme.textTheme.bodySmall),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      IconButton(
                        tooltip: library.isGridView ? 'List view' : 'Grid view',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          library.isGridView
                              ? Icons.view_list_rounded
                              : Icons.grid_view_rounded,
                          size: 19,
                        ),
                        onPressed: library.toggleViewMode,
                      ),
                    ],
                  ),
                  if (hasBulk) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          Text(
                            '${library.bulkSelectedIds.length} selected',
                            style: theme.textTheme.labelMedium,
                          ),
                          const Spacer(),
                          PopupMenuButton<String>(
                            onSelected: library.bulkAssignTagToSelected,
                            itemBuilder: (_) => library.tags
                                .map(
                                  (t) => PopupMenuItem(
                                    value: t.id,
                                    child: Text('Tag: ${t.name}'),
                                  ),
                                )
                                .toList(),
                            child: const Chip(
                              avatar: Icon(Icons.label_outline, size: 15),
                              label: Text('Bulk Tag'),
                            ),
                          ),
                          const SizedBox(width: 6),
                          TextButton(
                            onPressed: library.clearBulkSelection,
                            child: const Text('Clear'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // Live import progress banner
            if (importProg != null)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                color: theme.colorScheme.secondaryContainer.withValues(
                  alpha: 0.6,
                ),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Importing ${importProg.currentFileName} (${importProg.currentIndex + 1}/${importProg.totalCount})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontSize: 13,
                            ),
                          ),
                          Text(
                            importProg.stage,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: library.cancelImport,
                      child: const Text('Cancel'),
                    ),
                  ],
                ),
              ),

            // Main library list / grid / empty state
            Expanded(
              child: library.isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : papers.isEmpty
                  ? EmptyStateView(
                      icon: Icons.menu_book_rounded,
                      title: library.searchQuery.isNotEmpty
                          ? 'No matching papers found'
                          : 'Your research library is ready',
                      subtitle: library.searchQuery.isNotEmpty
                          ? 'Try adjusting your search query or clearing active filters.'
                          : 'Import academic PDFs (single files, multiple PDFs, or an entire folder) — or drag and drop PDFs right here.',
                      primaryActionLabel: 'Import PDF Papers',
                      onPrimaryAction: () => _pickAndImportPdfs(library),
                      secondaryActionLabel: isDesktopPlatform
                          ? 'Import Folder'
                          : null,
                      onSecondaryAction: isDesktopPlatform
                          ? () => _pickAndImportFolder(library)
                          : null,
                    )
                  : library.isGridView
                  ? GridView.builder(
                      padding: const EdgeInsets.all(14),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 340,
                            mainAxisExtent: 236,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                          ),
                      itemCount: papers.length,
                      itemBuilder: (_, i) =>
                          _buildPaperCard(context, library, papers[i]),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: papers.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (_, i) =>
                          _buildPaperCard(context, library, papers[i]),
                    ),
            ),
          ],
        );

        if (isDesktopPlatform) {
          content = DropTarget(
            onDragEntered: (_) => setState(() => _isDraggingFiles = true),
            onDragExited: (_) => setState(() => _isDraggingFiles = false),
            onDragDone: (details) async {
              setState(() => _isDraggingFiles = false);
              final pdfPaths = details.files
                  .map((f) => f.path)
                  .where((path) => path.toLowerCase().endsWith('.pdf'))
                  .toList();
              if (pdfPaths.isNotEmpty) {
                await _runImport(library, pdfPaths);
              }
            },
            child: Stack(
              children: [
                content,
                if (_isDraggingFiles)
                  Positioned.fill(
                    child: Container(
                      color: theme.colorScheme.primary.withValues(alpha: 0.14),
                      child: Center(
                        child: Card(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 28,
                              vertical: 20,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.file_download_outlined,
                                  size: 40,
                                  color: theme.colorScheme.primary,
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  'Drop PDFs to import into Research Reader',
                                  style: theme.textTheme.titleMedium,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        }

        return content;
      },
    );
  }

  Widget _buildPaperCard(
    BuildContext context,
    LibraryController library,
    Paper paper,
  ) {
    final theme = Theme.of(context);
    final selected = library.selectedPaperId == paper.id;
    final bulkChecked = library.bulkSelectedIds.contains(paper.id);
    final paperTags = [
      ResearchTag(
        id: 'workflow',
        name: library.statusOf(paper),
        createdAt: paper.importedAt,
        colorHex: '#2563EB',
      ),
      ...library.tags.where((t) => paper.tagIds.contains(t.id)).take(2),
    ];

    final card = Card(
      color: selected
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.35)
          : theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(13),
        side: BorderSide(
          color: selected
              ? theme.colorScheme.primary
              : theme.colorScheme.outlineVariant,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(13),
        onTap: () => widget.onSelectPaper(paper),
        onDoubleTap: () => widget.onOpenPaper(paper),
        onLongPress: () => library.toggleBulkSelection(paper.id),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconButton(
                    tooltip:
                        '${library.statusOf(paper)} · Edit status & categories',
                    onPressed: () => _tags(library, paper),
                    icon: const Icon(Icons.label_outline),
                  ),
                  if (library.bulkSelectedIds.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Checkbox(
                        value: bulkChecked,
                        onChanged: (_) => library.toggleBulkSelection(paper.id),
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          paper.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontSize: 14.5,
                            height: 1.3,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            paper.authorsDisplay,
                            if (paper.publicationYear != null)
                              '${paper.publicationYear}',
                            if (paper.journal.isNotEmpty) paper.journal,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: paper.isFavorite
                        ? 'Remove favorite'
                        : 'Mark favorite',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      paper.isFavorite
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      size: 20,
                      color: paper.isFavorite
                          ? theme.colorScheme.secondary
                          : theme.colorScheme.onSurfaceVariant,
                    ),
                    onPressed: () => library.toggleFavorite(paper),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (paperTags.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      spacing: 6,
                      children: paperTags.map((ResearchTag t) {
                        final c = AppColors.fromHex(t.colorHex);
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: c.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            t.name,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: c,
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: paper.progressFraction,
                            minHeight: 4,
                            backgroundColor:
                                theme.colorScheme.surfaceContainerHighest,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          paper.pageCount > 0
                              ? '${paper.pageCount} pages · ${(paper.progressFraction * 100).round()}% read'
                              : '${(paper.progressFraction * 100).round()}% read',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  IconButton.filledTonal(
                    tooltip: 'Listen to paper',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.headphones_rounded, size: 18),
                    onPressed: () => widget.onListenPaper(paper),
                  ),
                  const SizedBox(width: 4),
                  IconButton.outlined(
                    tooltip: 'Open reader',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(
                      Icons.chrome_reader_mode_outlined,
                      size: 18,
                    ),
                    onPressed: () => widget.onOpenPaper(paper),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    return LongPressDraggable<Paper>(
      data: paper,
      feedback: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 260,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: theme.colorScheme.primary),
          ),
          child: Text(
            paper.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall,
          ),
        ),
      ),
      child: card,
    );
  }
}
