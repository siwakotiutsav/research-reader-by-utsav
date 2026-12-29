import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../core/models/collection_model.dart';
import '../core/models/paper.dart';
import '../design_system/app_colors.dart';

Future<({String name, String? parentId, bool isGroup, String colorHex})?>
showCreateCollectionDialog(
  BuildContext context, {
  required List<ResearchCollection> existing,
  String? initialParentId,
  bool defaultIsGroup = false,
}) async {
  final nameCtrl = TextEditingController();
  String? parentId = initialParentId;
  var isGroup = defaultIsGroup;
  var colorHex = AppColors.tagPalette.first;

  return showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(
          initialParentId != null
              ? 'New Subcollection'
              : (isGroup ? 'New Research Group' : 'New Collection'),
        ),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Name',
                  hintText: 'e.g., Sleep Research, Medical Physics, Foundation Models',
                ),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<String?>(
                initialValue: parentId,
                decoration: const InputDecoration(
                  labelText: 'Parent Collection',
                ),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Top-level (My Library)'),
                  ),
                  ...existing.map(
                    (c) => DropdownMenuItem<String?>(
                      value: c.id,
                      child: Text(c.name),
                    ),
                  ),
                ],
                onChanged: (v) => setState(() => parentId = v),
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Organizational Group'),
                subtitle: const Text(
                  'Local category container for research areas',
                ),
                value: isGroup,
                onChanged: (v) => setState(() => isGroup = v),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: AppColors.tagPalette.map((hex) {
                  final selected = colorHex == hex;
                  return InkWell(
                    onTap: () => setState(() => colorHex = hex),
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: AppColors.fromHex(hex),
                        shape: BoxShape.circle,
                        border: selected
                            ? Border.all(
                                color: Theme.of(ctx).colorScheme.onSurface,
                                width: 2.5,
                              )
                            : null,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (nameCtrl.text.trim().isEmpty) return;
              Navigator.pop(ctx, (
                name: nameCtrl.text.trim(),
                parentId: parentId,
                isGroup: isGroup,
                colorHex: colorHex,
              ));
            },
            child: const Text('Create'),
          ),
        ],
      ),
    ),
  );
}

Future<SmartCollection?> showCreateSmartCollectionDialog(
  BuildContext context,
) async {
  final nameCtrl = TextEditingController();
  final valCtrl = TextEditingController();
  var field = 'keyword';
  var op = 'contains';

  return showDialog<SmartCollection>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('New Smart Collection'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Smart Collection Name',
                  hintText: 'e.g., Recent EEG Papers (2024+)',
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: field,
                      decoration: const InputDecoration(labelText: 'Field'),
                      items: const [
                        DropdownMenuItem(
                          value: 'keyword',
                          child: Text('Keyword / Abstract'),
                        ),
                        DropdownMenuItem(value: 'title', child: Text('Title')),
                        DropdownMenuItem(
                          value: 'author',
                          child: Text('Author'),
                        ),
                        DropdownMenuItem(
                          value: 'journal',
                          child: Text('Journal'),
                        ),
                        DropdownMenuItem(value: 'tag', child: Text('Tag')),
                        DropdownMenuItem(value: 'year', child: Text('Year')),
                        DropdownMenuItem(
                          value: 'status',
                          child: Text('Status'),
                        ),
                      ],
                      onChanged: (v) => setState(() => field = v ?? 'keyword'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: op,
                      decoration: const InputDecoration(labelText: 'Condition'),
                      items: const [
                        DropdownMenuItem(
                          value: 'contains',
                          child: Text('Contains'),
                        ),
                        DropdownMenuItem(
                          value: 'equals',
                          child: Text('Equals'),
                        ),
                        DropdownMenuItem(
                          value: 'gte',
                          child: Text('>= (Year)'),
                        ),
                        DropdownMenuItem(
                          value: 'lte',
                          child: Text('<= (Year)'),
                        ),
                      ],
                      onChanged: (v) => setState(() => op = v ?? 'contains'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: valCtrl,
                decoration: const InputDecoration(
                  labelText: 'Value',
                  hintText: 'e.g., transformer, sleep, 2024, reading',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (nameCtrl.text.trim().isEmpty || valCtrl.text.trim().isEmpty) {
                return;
              }
              Navigator.pop(
                ctx,
                SmartCollection(
                  id: const Uuid().v4(),
                  name: nameCtrl.text.trim(),
                  rules: [
                    SmartCollectionRule(
                      field: field,
                      operatorName: op,
                      value: valCtrl.text.trim(),
                    ),
                  ],
                  createdAt: DateTime.now(),
                ),
              );
            },
            child: const Text('Save Rule'),
          ),
        ],
      ),
    ),
  );
}

Future<Paper?> showMetadataEditorDialog(
  BuildContext context,
  Paper paper,
) async {
  final titleCtrl = TextEditingController(text: paper.title);
  final authorsCtrl = TextEditingController(text: paper.authors.join(', '));
  final yearCtrl = TextEditingController(
    text: paper.publicationYear?.toString() ?? '',
  );
  final journalCtrl = TextEditingController(text: paper.journal);
  final doiCtrl = TextEditingController(text: paper.doi);
  final keywordsCtrl = TextEditingController(text: paper.keywords.join(', '));
  final abstractCtrl = TextEditingController(text: paper.abstractText);

  return showDialog<Paper>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Edit Paper Metadata'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: titleCtrl,
                decoration: const InputDecoration(labelText: 'Title'),
                maxLines: 2,
              ),
              const SizedBox(height: 10),
              TextField(
                controller: authorsCtrl,
                decoration: const InputDecoration(
                  labelText: 'Authors (comma-separated)',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: yearCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Publication Year',
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: doiCtrl,
                      decoration: const InputDecoration(labelText: 'DOI'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: journalCtrl,
                decoration: const InputDecoration(labelText: 'Journal / Venue'),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: keywordsCtrl,
                decoration: const InputDecoration(
                  labelText: 'Keywords (comma-separated)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: abstractCtrl,
                maxLines: 5,
                decoration: const InputDecoration(labelText: 'Abstract'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            final parsedYear = int.tryParse(yearCtrl.text.trim());
            Navigator.pop(
              ctx,
              paper.copyWith(
                title: titleCtrl.text.trim().isEmpty
                    ? paper.title
                    : titleCtrl.text.trim(),
                authors: authorsCtrl.text
                    .split(',')
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .toList(),
                publicationYear: parsedYear,
                clearPublicationYear: parsedYear == null,
                journal: journalCtrl.text.trim(),
                doi: doiCtrl.text.trim(),
                keywords: keywordsCtrl.text
                    .split(',')
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .toList(),
                abstractText: abstractCtrl.text.trim(),
              ),
            );
          },
          child: const Text('Save Changes'),
        ),
      ],
    ),
  );
}
