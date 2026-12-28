import 'package:flutter/material.dart';
import '../data/library.dart';
import '../domain/paper.dart';

const filters = {
  'All papers': Icons.library_books_outlined,
  'Favorites': Icons.star_outline,
  'Recent': Icons.history,
  'New imports': Icons.new_releases_outlined,
  'Reading': Icons.headphones_outlined,
  'Unread': Icons.mark_email_unread_outlined,
  'Completed': Icons.task_alt,
  'Trash': Icons.delete_outline,
};
const palette = [0xff148470, 0xffc66936, 0xff846bbd, 0xff3374b6, 0xffba4770];

extension Catalog on Library {
  List<String> descendants(String? parent, [Set<String>? seen]) {
    seen ??= {};
    return [
      for (final e in groups.entries)
        if (e.value['parent'] == parent && seen.add(e.key)) ...[
          e.key,
          ...descendants(e.key, seen),
        ],
    ];
  }

  void assign(Paper p, String key, bool enabled) {
    p.labels.remove(key);
    if (enabled) p.labels.add(key);
    save(p);
  }

  List<Paper> list(String filter, String query, String sort) {
    final group = groups[filter];
    final result = find([query, group?['query'] ?? ''].join(' ')).where((p) {
      final d = p.data;
      if ((d['trash'] == true) != (filter == 'Trash')) return false;
      return switch (filter) {
        'Favorites' => d['star'] == true,
        'Recent' => d['opened'] != null,
        'New imports' =>
          DateTime.tryParse(
                d['imported'] ?? '',
              )?.isAfter(DateTime.now().subtract(const Duration(days: 7))) ??
              false,
        'Reading' => d['opened'] != null && d['done'] != true,
        'Unread' => d['opened'] == null,
        'Completed' => d['done'] == true,
        _ =>
          group == null ||
              group['query'] != null ||
              p.labels.contains(filter) ||
              descendants(filter).any(p.labels.contains),
      };
    }).toList();
    final key = filter == 'Recent' ? 'opened' : sort;
    result.sort(
      (a, b) =>
          (key == 'title' ? 1 : -1) *
          (a.data[key] ?? '').toString().toLowerCase().compareTo(
            (b.data[key] ?? '').toString().toLowerCase(),
          ),
    );
    return result;
  }
}

Future<Json?> editFields(
  BuildContext context,
  String title,
  Json values, {
  bool secret = false,
}) async {
  final result = Json.from(values);
  return showDialog<Json>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final entry in values.entries)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: TextFormField(
                  initialValue: entry.value ?? '',
                  autofocus: values.length == 1,
                  obscureText: secret,
                  minLines:
                      [
                        'notes',
                        'abstract',
                        'note',
                        'speech',
                      ].contains(entry.key)
                      ? 4
                      : 1,
                  maxLines: secret ? 1 : 8,
                  decoration: InputDecoration(labelText: entry.key),
                  onChanged: (s) => result[entry.key] = secret ? s : s.trim(),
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
          onPressed: () => Navigator.pop(ctx, result),
          child: Text(secret ? 'Unlock' : 'Save'),
        ),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String text) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    ) ??
    false;
