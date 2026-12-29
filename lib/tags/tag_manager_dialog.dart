import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../core/models/collection_model.dart';
import '../design_system/app_colors.dart';
import '../library/library_controller.dart';

Future<void> showTagManagerDialog(BuildContext context) async {
  final newTagCtrl = TextEditingController();
  var selectedColor = AppColors.tagPalette.first;

  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final library = ctx.watch<LibraryController>();
        return AlertDialog(
          title: const Text('Manage Research Tags'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: newTagCtrl,
                        decoration: const InputDecoration(
                          hintText: 'New tag name...',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: () async {
                        if (newTagCtrl.text.trim().isEmpty) return;
                        await library.createTag(
                          newTagCtrl.text.trim(),
                          selectedColor,
                        );
                        newTagCtrl.clear();
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: AppColors.tagPalette.map((hex) {
                    return InkWell(
                      onTap: () => setState(() => selectedColor = hex),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: AppColors.fromHex(hex),
                          shape: BoxShape.circle,
                          border: selectedColor == hex
                              ? Border.all(
                                  color: Theme.of(ctx).colorScheme.onSurface,
                                  width: 2,
                                )
                              : null,
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                const Divider(),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: library.tags.length,
                    itemBuilder: (_, i) {
                      final tag = library.tags[i];
                      return ListTile(
                        dense: true,
                        leading: CircleAvatar(
                          radius: 8,
                          backgroundColor: AppColors.fromHex(tag.colorHex),
                        ),
                        title: Text(tag.name),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: 'Rename tag',
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              onPressed: () async {
                                final renamed = await _promptRename(ctx, tag);
                                if (renamed != null) {
                                  await library.updateTag(renamed);
                                }
                              },
                            ),
                            IconButton(
                              tooltip: 'Delete tag',
                              icon: const Icon(Icons.delete_outline, size: 18),
                              onPressed: () => library.deleteTag(tag.id),
                            ),
                          ],
                        ),
                      );
                    },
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

Future<ResearchTag?> _promptRename(
  BuildContext context,
  ResearchTag tag,
) async {
  final ctrl = TextEditingController(text: tag.name);
  return showDialog<ResearchTag>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Rename Tag'),
      content: TextField(controller: ctrl, autofocus: true),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (ctrl.text.trim().isEmpty) return;
            Navigator.pop(ctx, tag.copyWith(name: ctrl.text.trim()));
          },
          child: const Text('Save'),
        ),
      ],
    ),
  );
}
