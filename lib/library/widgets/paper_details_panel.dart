import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../collections/collection_dialogs.dart';
import '../../core/models/annotation_model.dart';
import '../../core/models/paper.dart';
import '../../design_system/app_colors.dart';
import '../../notes/markdown_exporter.dart';
import '../library_controller.dart';

class PaperDetailsPanel extends StatefulWidget {
  const PaperDetailsPanel({
    super.key,
    required this.onOpenPaper,
    required this.onListenPaper,
  });

  final ValueChanged<Paper> onOpenPaper;
  final ValueChanged<Paper> onListenPaper;

  @override
  State<PaperDetailsPanel> createState() => _PaperDetailsPanelState();
}

class _PaperDetailsPanelState extends State<PaperDetailsPanel> {
  final _markdownExporter = const MarkdownNotesExporter();
  String? _loadedPaperId;
  List<ResearchNote> _notes = const [];
  List<PaperBookmark> _bookmarks = const [];

  Future<void> _loadPaperExtras(LibraryController lib, String paperId) async {
    _loadedPaperId = paperId;
    final notes = await lib.loadNotes(paperId);
    final bms = await lib.loadBookmarks(paperId);
    if (mounted && _loadedPaperId == paperId) {
      setState(() {
        _notes = notes;
        _bookmarks = bms;
      });
    }
  }

  Future<void> _addQuickNote(LibraryController lib, Paper paper) async {
    final titleCtrl = TextEditingController(text: 'Research Note');
    final bodyCtrl = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add Research Note'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: 'Note Title'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: bodyCtrl,
                maxLines: 5,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Content',
                  hintText:
                      'Key takeaway, methodology critique, or question...',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save Note'),
          ),
        ],
      ),
    );
    if (saved == true && bodyCtrl.text.trim().isNotEmpty) {
      final now = DateTime.now();
      await lib.saveNote(
        ResearchNote(
          id: const Uuid().v4(),
          paperId: paper.id,
          title: titleCtrl.text.trim().isEmpty
              ? 'Research Note'
              : titleCtrl.text.trim(),
          content: bodyCtrl.text.trim(),
          createdAt: now,
          updatedAt: now,
        ),
      );
      await _loadPaperExtras(lib, paper.id);
    }
  }

  Future<void> _exportMarkdown(LibraryController lib, Paper paper) async {
    final notes = await lib.loadNotes(paper.id);
    final annotations = await lib.loadAnnotations(paper.id);
    final bookmarks = await lib.loadBookmarks(paper.id);
    final md = _markdownExporter.exportPaperNotes(
      paper: paper,
      notes: notes,
      annotations: annotations,
      bookmarks: bookmarks,
    );
    final savePath = await FilePicker.platform.saveFile(
      dialogTitle: 'Export Research Notes (Markdown)',
      fileName: '${paper.title.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}.md',
    );
    if (savePath != null && savePath.isNotEmpty) {
      await File(savePath).writeAsString(md);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Exported Markdown notes to $savePath')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Consumer<LibraryController>(
      builder: (context, library, _) {
        final paper = library.selectedPaper;
        if (paper == null) {
          return Container(
            color: theme.colorScheme.surface,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.article_outlined,
                      size: 36,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Select a paper to inspect metadata, abstract, tags, and notes.',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        if (_loadedPaperId != paper.id) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _loadPaperExtras(library, paper.id);
          });
        }

        return Container(
          color: theme.colorScheme.surface,
          child: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      paper.title,
                      style: theme.textTheme.titleMedium?.copyWith(height: 1.3),
                    ),
                  ),
                  PopupMenuButton<String>(
                    onSelected: (action) async {
                      if (action == 'edit') {
                        final updated = await showMetadataEditorDialog(
                          context,
                          paper,
                        );
                        if (updated != null) {
                          await library.updatePaper(updated);
                        }
                      } else if (action == 'export_md') {
                        await _exportMarkdown(library, paper);
                      } else if (action == 'trash') {
                        await library.movePaperToTrash(
                          paper,
                          restore: paper.isTrashed,
                        );
                      } else if (action == 'delete') {
                        await library.deletePaperPermanently(paper);
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'edit',
                        child: Text('Edit Metadata'),
                      ),
                      const PopupMenuItem(
                        value: 'export_md',
                        child: Text('Export Notes (Markdown)'),
                      ),
                      PopupMenuItem(
                        value: 'trash',
                        child: Text(
                          paper.isTrashed
                              ? 'Restore from Trash'
                              : 'Move to Trash',
                        ),
                      ),
                      if (paper.isTrashed)
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('Delete Permanently'),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(paper.authorsDisplay, style: theme.textTheme.bodySmall),
              const SizedBox(height: 14),

              // Primary Reader & Narration CTA buttons
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => widget.onListenPaper(paper),
                      icon: const Icon(Icons.play_arrow_rounded, size: 19),
                      label: Text(
                        paper.progressFraction > 0.02 ? 'Continue' : 'Listen',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => widget.onOpenPaper(paper),
                      icon: const Icon(Icons.menu_book_outlined, size: 18),
                      label: const Text('Read PDF'),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 16),
              // Progress & Status
              Row(
                children: [
                  Text('Reading Progress', style: theme.textTheme.labelMedium),
                  const Spacer(),
                  Text(
                    '${(paper.progressFraction * 100).round()}%',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: paper.progressFraction,
                  minHeight: 6,
                ),
              ),
              const SizedBox(height: 10),
              SegmentedButton<ReadingStatus>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: ReadingStatus.unread,
                    label: Text('Unread', style: TextStyle(fontSize: 12)),
                  ),
                  ButtonSegment(
                    value: ReadingStatus.reading,
                    label: Text('Reading', style: TextStyle(fontSize: 12)),
                  ),
                  ButtonSegment(
                    value: ReadingStatus.completed,
                    label: Text('Done', style: TextStyle(fontSize: 12)),
                  ),
                ],
                selected: {paper.readingStatus},
                onSelectionChanged: (sel) =>
                    library.setReadingStatus(paper, sel.first),
              ),

              const SizedBox(height: 18),
              const Divider(),
              const SizedBox(height: 12),

              // Metadata fields
              Text(
                'METADATA',
                style: theme.textTheme.labelMedium?.copyWith(fontSize: 11),
              ),
              const SizedBox(height: 8),
              _MetaRow('Year', paper.publicationYear?.toString() ?? '—'),
              _MetaRow('Journal', paper.journal.isEmpty ? '—' : paper.journal),
              _MetaRow('DOI', paper.doi.isEmpty ? '—' : paper.doi),
              _MetaRow(
                'Pages',
                paper.pageCount > 0 ? '${paper.pageCount}' : '—',
              ),
              _MetaRow('File', paper.fileName),

              if (paper.abstractText.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  'ABSTRACT',
                  style: theme.textTheme.labelMedium?.copyWith(fontSize: 11),
                ),
                const SizedBox(height: 6),
                Text(
                  paper.abstractText,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13.5,
                    height: 1.5,
                  ),
                ),
              ],

              const SizedBox(height: 16),
              // Collections membership
              Row(
                children: [
                  Text(
                    'COLLECTIONS',
                    style: theme.textTheme.labelMedium?.copyWith(fontSize: 11),
                  ),
                  const Spacer(),
                  if (library.collections.isNotEmpty)
                    PopupMenuButton<String>(
                      tooltip: 'Add to collection',
                      onSelected: (cid) =>
                          library.assignPaperToCollection(paper.id, cid),
                      itemBuilder: (_) => library.collections
                          .map(
                            (c) =>
                                PopupMenuItem(value: c.id, child: Text(c.name)),
                          )
                          .toList(),
                      child: const Icon(Icons.add_rounded, size: 18),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: library.collections
                    .where((c) => paper.collectionIds.contains(c.id))
                    .map(
                      (c) => InputChip(
                        label: Text(
                          c.name,
                          style: const TextStyle(fontSize: 12),
                        ),
                        onDeleted: () =>
                            library.removePaperFromCollection(paper.id, c.id),
                      ),
                    )
                    .toList(),
              ),

              const SizedBox(height: 16),
              // Tags toggle
              Text(
                'TAGS',
                style: theme.textTheme.labelMedium?.copyWith(fontSize: 11),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: library.tags.map((tag) {
                  final has = paper.tagIds.contains(tag.id);
                  final color = AppColors.fromHex(tag.colorHex);
                  return FilterChip(
                    selected: has,
                    visualDensity: VisualDensity.compact,
                    avatar: CircleAvatar(radius: 4, backgroundColor: color),
                    label: Text(
                      tag.name,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    onSelected: (_) =>
                        library.togglePaperTag(paper.id, tag.id, has),
                  );
                }).toList(),
              ),

              const SizedBox(height: 18),
              const Divider(),
              const SizedBox(height: 12),

              // Notes & Bookmarks preview
              Row(
                children: [
                  Text(
                    'NOTES (${_notes.length})',
                    style: theme.textTheme.labelMedium?.copyWith(fontSize: 11),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () => _addQuickNote(library, paper),
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('Add Note'),
                  ),
                ],
              ),
              if (_notes.isEmpty)
                Text(
                  'No notes yet. Add notes here or directly inside the Reader.',
                  style: theme.textTheme.bodySmall,
                )
              else
                ..._notes.map(
                  (n) => Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  n.title,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 16,
                                ),
                                onPressed: () async {
                                  await library.deleteNote(n.id, paper.id);
                                  await _loadPaperExtras(library, paper.id);
                                },
                              ),
                            ],
                          ),
                          Text(
                            n.content,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

              if (_bookmarks.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'BOOKMARKS (${_bookmarks.length})',
                  style: theme.textTheme.labelMedium?.copyWith(fontSize: 11),
                ),
                const SizedBox(height: 6),
                ..._bookmarks.map(
                  (b) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.bookmark_rounded, size: 18),
                    title: Text(b.label, style: const TextStyle(fontSize: 13)),
                    subtitle: Text('Page ${b.pageNumber}'),
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 70,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
