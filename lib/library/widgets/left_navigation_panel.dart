import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../collections/collection_dialogs.dart';
import '../../core/models/collection_model.dart';
import '../../core/models/paper.dart';
import '../../design_system/app_colors.dart';
import '../../design_system/widgets/brand_logo.dart';
import '../../tags/tag_manager_dialog.dart';
import '../library_controller.dart';

class LeftNavigationPanel extends StatefulWidget {
  const LeftNavigationPanel({
    super.key,
    this.onOpenSettings,
    this.onNavItemSelected,
  });

  final VoidCallback? onOpenSettings;
  final VoidCallback? onNavItemSelected;

  @override
  State<LeftNavigationPanel> createState() => _LeftNavigationPanelState();
}

class _LeftNavigationPanelState extends State<LeftNavigationPanel> {
  final Set<String> _expandedIds = {};

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Consumer<LibraryController>(
      builder: (context, library, _) {
        final activePapers = library.allPapers
            .where((p) => !p.isTrashed)
            .toList();
        final trashedCount = library.allPapers.where((p) => p.isTrashed).length;
        final readingCount = activePapers
            .where((p) => p.readingStatus == ReadingStatus.reading)
            .length;
        final completedCount = activePapers
            .where((p) => p.readingStatus == ReadingStatus.completed)
            .length;
        final favCount = activePapers.where((p) => p.isFavorite).length;

        final rootCollections = library.collections
            .where((c) => c.parentId == null)
            .toList();

        return Container(
          color: theme.colorScheme.surface,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
                child: Row(
                  children: [
                    const Expanded(child: BrandLogo(iconSize: 32)),
                    if (widget.onOpenSettings != null)
                      IconButton(
                        tooltip: 'Settings & Voices',
                        icon: const Icon(Icons.tune_rounded, size: 20),
                        onPressed: widget.onOpenSettings,
                      ),
                  ],
                ),
              ),
              const Divider(),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 10,
                  ),
                  children: [
                    _NavItem(
                      icon: Icons.library_books_outlined,
                      label: 'My Library',
                      count: activePapers.length,
                      selected:
                          library.filterType == LibraryFilterType.allLibrary,
                      onTap: () {
                        library.setFilter(LibraryFilterType.allLibrary);
                        widget.onNavItemSelected?.call();
                      },
                    ),
                    _NavItem(
                      icon: Icons.schedule_rounded,
                      label: 'Recently Added',
                      selected:
                          library.filterType == LibraryFilterType.recentlyAdded,
                      onTap: () {
                        library.setFilter(LibraryFilterType.recentlyAdded);
                        widget.onNavItemSelected?.call();
                      },
                    ),
                    _NavItem(
                      icon: Icons.auto_stories_outlined,
                      label: 'Currently Reading',
                      count: readingCount,
                      selected:
                          library.filterType ==
                          LibraryFilterType.currentlyReading,
                      onTap: () {
                        library.setFilter(LibraryFilterType.currentlyReading);
                        widget.onNavItemSelected?.call();
                      },
                    ),
                    _NavItem(
                      icon: Icons.check_circle_outline_rounded,
                      label: 'Completed',
                      count: completedCount,
                      selected:
                          library.filterType == LibraryFilterType.completed,
                      onTap: () {
                        library.setFilter(LibraryFilterType.completed);
                        widget.onNavItemSelected?.call();
                      },
                    ),
                    _NavItem(
                      icon: Icons.star_outline_rounded,
                      label: 'Favorites',
                      count: favCount,
                      selected:
                          library.filterType == LibraryFilterType.favorites,
                      onTap: () {
                        library.setFilter(LibraryFilterType.favorites);
                        widget.onNavItemSelected?.call();
                      },
                    ),
                    _NavItem(
                      icon: Icons.mark_as_unread_outlined,
                      label: 'Unread',
                      selected: library.filterType == LibraryFilterType.unread,
                      onTap: () {
                        library.setFilter(LibraryFilterType.unread);
                        widget.onNavItemSelected?.call();
                      },
                    ),

                    const SizedBox(height: 14),
                    _SectionHeading(
                      title: 'COLLECTIONS',
                      onAdd: () async {
                        final res = await showCreateCollectionDialog(
                          context,
                          existing: library.collections,
                        );
                        if (res != null) {
                          await library.createCollection(
                            name: res.name,
                            parentId: res.parentId,
                            isGroup: res.isGroup,
                            colorHex: res.colorHex,
                          );
                        }
                      },
                    ),
                    if (rootCollections.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        child: Text(
                          'Create collections & nested folders to organize your research.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 12,
                          ),
                        ),
                      )
                    else
                      ...rootCollections.map(
                        (c) => _buildCollectionTree(context, library, c, 0),
                      ),

                    const SizedBox(height: 14),
                    _SectionHeading(
                      title: 'SMART COLLECTIONS',
                      onAdd: () async {
                        final smart = await showCreateSmartCollectionDialog(
                          context,
                        );
                        if (smart != null) {
                          await library.createSmartCollection(smart);
                        }
                      },
                    ),
                    ...library.smartCollections.map(
                      (s) => _NavItem(
                        icon: Icons.auto_awesome_outlined,
                        label: s.name,
                        selected:
                            library.filterType ==
                                LibraryFilterType.smartCollection &&
                            library.activeSmartCollectionId == s.id,
                        onTap: () {
                          library.setFilter(
                            LibraryFilterType.smartCollection,
                            smartCollectionId: s.id,
                          );
                          widget.onNavItemSelected?.call();
                        },
                        trailing: IconButton(
                          tooltip: 'Delete smart collection',
                          icon: const Icon(Icons.close_rounded, size: 15),
                          onPressed: () => library.deleteSmartCollection(s.id),
                        ),
                      ),
                    ),

                    const SizedBox(height: 14),
                    _SectionHeading(
                      title: 'TAGS',
                      onAdd: () => showTagManagerDialog(context),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: library.tags.map((tag) {
                          final selected =
                              library.filterType == LibraryFilterType.tag &&
                              library.activeTagId == tag.id;
                          final count = library.countPapersWithTag(tag.id);
                          final color = AppColors.fromHex(tag.colorHex);
                          return FilterChip(
                            selected: selected,
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                            avatar: CircleAvatar(
                              radius: 4.5,
                              backgroundColor: color,
                            ),
                            label: Text(
                              count > 0 ? '${tag.name} ($count)' : tag.name,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            onSelected: (_) {
                              if (selected) {
                                library.setFilter(LibraryFilterType.allLibrary);
                              } else {
                                library.setFilter(
                                  LibraryFilterType.tag,
                                  tagId: tag.id,
                                );
                              }
                              widget.onNavItemSelected?.call();
                            },
                          );
                        }).toList(),
                      ),
                    ),

                    const SizedBox(height: 14),
                    const Divider(),
                    const SizedBox(height: 6),
                    _NavItem(
                      icon: Icons.delete_outline_rounded,
                      label: 'Trash',
                      count: trashedCount > 0 ? trashedCount : null,
                      selected: library.filterType == LibraryFilterType.trash,
                      onTap: () {
                        library.setFilter(LibraryFilterType.trash);
                        widget.onNavItemSelected?.call();
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCollectionTree(
    BuildContext context,
    LibraryController library,
    ResearchCollection col,
    int depth,
  ) {
    final children = library.collections
        .where((c) => c.parentId == col.id)
        .toList();
    final expanded = _expandedIds.contains(col.id);
    final selected =
        library.filterType == LibraryFilterType.collection &&
        library.activeCollectionId == col.id;
    final count = library.countPapersInCollection(col.id);
    final colColor = AppColors.fromHex(col.colorHex);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DragTarget<Paper>(
          onAcceptWithDetails: (details) {
            library.assignPaperToCollection(details.data.id, col.id);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Added "${details.data.title}" to ${col.name}'),
              ),
            );
          },
          builder: (context, candidateData, _) {
            final isDropHover = candidateData.isNotEmpty;
            return Container(
              margin: EdgeInsets.only(left: depth * 14.0, bottom: 2),
              decoration: BoxDecoration(
                color: isDropHover
                    ? Theme.of(context).colorScheme.secondaryContainer
                          .withValues(alpha: 0.7)
                    : (selected
                          ? Theme.of(context).colorScheme.primaryContainer
                                .withValues(alpha: 0.7)
                          : Colors.transparent),
                borderRadius: BorderRadius.circular(9),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(9),
                onTap: () {
                  library.setFilter(
                    LibraryFilterType.collection,
                    collectionId: col.id,
                  );
                  widget.onNavItemSelected?.call();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      if (children.isNotEmpty)
                        InkWell(
                          onTap: () => setState(() {
                            if (expanded) {
                              _expandedIds.remove(col.id);
                            } else {
                              _expandedIds.add(col.id);
                            }
                          }),
                          child: Icon(
                            expanded
                                ? Icons.keyboard_arrow_down_rounded
                                : Icons.keyboard_arrow_right_rounded,
                            size: 16,
                          ),
                        )
                      else
                        const SizedBox(width: 16),
                      Icon(
                        col.isGroup
                            ? Icons.workspaces_outline
                            : Icons.folder_outlined,
                        size: 17,
                        color: colColor,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          col.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                fontSize: 13.5,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                        ),
                      ),
                      if (count > 0)
                        Text(
                          '$count',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      PopupMenuButton<String>(
                        padding: EdgeInsets.zero,
                        iconSize: 16,
                        icon: const Icon(Icons.more_horiz_rounded),
                        onSelected: (action) async {
                          if (action == 'sub') {
                            final res = await showCreateCollectionDialog(
                              context,
                              existing: library.collections,
                              initialParentId: col.id,
                            );
                            if (res != null) {
                              await library.createCollection(
                                name: res.name,
                                parentId: res.parentId ?? col.id,
                                isGroup: res.isGroup,
                                colorHex: res.colorHex,
                              );
                              setState(() => _expandedIds.add(col.id));
                            }
                          } else if (action == 'delete') {
                            await library.deleteCollection(col.id);
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'sub',
                            child: Text('Add subcollection'),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text('Delete collection'),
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
        if (expanded)
          ...children.map(
            (child) => _buildCollectionTree(context, library, child, depth + 1),
          ),
      ],
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, required this.onAdd});

  final String title;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 2, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(fontSize: 11, letterSpacing: 0.9),
            ),
          ),
          IconButton(
            tooltip: 'Add $title',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.add_rounded, size: 17),
            onPressed: onAdd,
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
    this.trailing,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      decoration: BoxDecoration(
        color: selected
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.72)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: selected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurface,
                  ),
                ),
              ),
              if (count != null)
                Text(
                  '$count',
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 12),
                ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}
