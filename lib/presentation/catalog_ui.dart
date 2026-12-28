part of 'workspace.dart';

extension _CatalogUI on _Desk {
  void choose(String key) {
    filter = key;
    query = '';
    search.clear();
    selected.clear();
    focus = db.list(filter, '', sort).firstOrNull;
    show('Library');
  }

  Future<void> group(String type, {String? old, String? parent}) async {
    final value = db.groups[old];
    final r = await editFields(context, type, {
      'Name': old ?? '',
      if (type == 'Smart collection') 'Search': value?['query'] ?? query,
    });
    if (r == null) return;
    final String name = r['Name'];
    if (name.isEmpty ||
        filters.containsKey(name) ||
        (old != name && db.groups.containsKey(name)) ||
        r['Search'] == '') {
      notice('Use a unique name and fill all fields.');
      return;
    }
    if (old != null && old != name) {
      db.rename(old, name);
    }
    db.groups[name] = {
      'type': type,
      'parent': parent ?? value?['parent'],
      'color': value?['color'] ?? palette[db.groups.length % palette.length],
      if (r.containsKey('Search')) 'query': r['Search'],
    };
    db.config();
    if (filter == old) {
      filter = name;
    }
    refresh();
  }

  Future<void> manage(String k, String action) async {
    final g = db.groups[k];
    switch (action) {
      case 'Rename / edit':
        await group(g['type'], old: k);
      case 'Add child':
        await group('Collection', parent: k);
      case 'Change color':
        g['color'] =
            palette[(palette.indexOf(g['color']) + 1) % palette.length];
      case 'Move up':
        final keys = db.groups.keys.toList();
        final i = keys.indexOf(k);
        final before = keys
            .take(i)
            .where(
              (s) =>
                  db.groups[s]['parent'] == g['parent'] &&
                  db.groups[s]['type'] == g['type'],
            )
            .lastOrNull;
        if (before != null) {
          keys.remove(k);
          keys.insert(keys.indexOf(before), k);
          db.groups = {for (final key in keys) key: db.groups[key]};
        }
      case 'Move to':
        final destination = await showDialog<String>(
          context: context,
          builder: (ctx) => SimpleDialog(
            title: const Text('Move to'),
            children: [
              for (final key in [
                '',
                ...db.groups.keys.where(
                  (s) =>
                      s != k &&
                      db.groups[s]['type'] == 'Collection' &&
                      !db.descendants(k).contains(s),
                ),
              ])
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, key),
                  child: Text(key.isEmpty ? 'Top level' : key),
                ),
            ],
          ),
        );
        if (destination != null) {
          g['parent'] = destination.isEmpty ? null : destination;
        }
      case 'Delete':
        if (await confirm(
          context,
          'Remove "$k" from the library? Papers will be kept.',
        )) {
          db.rename(k, null);
          if (filter == k) filter = 'All papers';
        }
    }
    db.config();
    refresh();
  }

  Widget navRow(String k, IconData iconData, [int depth = 0]) {
    final value = db.groups[k];
    final folder = value?['type'] == 'Collection';
    return DragTarget<Paper>(
      onWillAcceptWithDetails: (_) => value != null && value['query'] == null,
      onAcceptWithDetails: (d) {
        db.assign(d.data, k, true);
        refresh();
      },
      builder: (_, items, ignored) => Padding(
        padding: EdgeInsets.only(left: (depth * 12.0).clamp(0, 40)),
        child: ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          selected: filter == k || items.isNotEmpty,
          selectedTileColor: colors.secondaryContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          leading: Icon(
            iconData,
            size: 19,
            color: value == null ? null : Color(value['color']),
          ),
          title: Text(k, overflow: TextOverflow.ellipsis, maxLines: 1),
          onTap: () => choose(k),
          trailing: value == null
              ? null
              : menu('Manage $k', [
                  'Rename / edit',
                  'Change color',
                  'Move up',
                  if (folder) ...['Add child', 'Move to'],
                  'Delete',
                ], (s) => manage(k, s)),
        ),
      ),
    );
  }

  int depth(String k) {
    var n = 0;
    while (db.groups[k]?['parent'] != null && n < db.groups.length) {
      k = db.groups[k]['parent'];
      n++;
    }
    return n;
  }

  Widget navigation() => Material(
    color: colors.surfaceContainerLow,
    child: ListView(
      padding: const EdgeInsets.all(12),
      children: [
        for (final e in filters.entries) navRow(e.key, e.value),
        if (db.groups.isNotEmpty)
          TextFormField(
            initialValue: labelsQuery,
            decoration: const InputDecoration(
              hintText: 'Find labels',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (s) => refresh(() => labelsQuery = s),
          ),
        for (final type in [
          'Collection',
          'Group',
          'Tag',
          'Smart collection',
        ]) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${type.toUpperCase()}S',
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 11,
                    letterSpacing: 1.3,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              icon('New $type', Icons.add, () => group(type)),
            ],
          ),
          for (final k
              in db
                  .descendants(null)
                  .where(
                    (k) =>
                        db.groups[k]['type'] == type &&
                        k.toLowerCase().contains(labelsQuery.toLowerCase()),
                  ))
            navRow(
              k,
              type == 'Group'
                  ? Icons.workspaces_outline
                  : type == 'Tag'
                  ? Icons.sell_outlined
                  : type == 'Collection'
                  ? Icons.folder_outlined
                  : Icons.auto_awesome_outlined,
              depth(k),
            ),
        ],
      ],
    ),
  );
  Widget empty() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset('assets/icon.png', width: 78),
          const SizedBox(height: 24),
          Text(
            db.papers.isEmpty ? 'Read research. Naturally.' : 'No papers here',
            textAlign: TextAlign.center,
            style: const TextStyle(fontFamily: 'serif', fontSize: 29),
          ),
          const SizedBox(height: 12),
          Text(
            db.papers.isEmpty
                ? 'Import a PDF to start your private library.'
                : screen == 'Reader'
                ? 'Choose a paper in your library.'
                : 'Try a different search or collection.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: () => screen == 'Reader' && db.papers.isNotEmpty
                ? choose('All papers')
                : pick(),
            icon: const Icon(Icons.add),
            label: Text(
              screen == 'Reader' && db.papers.isNotEmpty
                  ? 'Library'
                  : 'Import PDF',
            ),
          ),
        ],
      ),
    ),
  );
  Widget catalog() {
    final list = db.list(filter, query, sort);
    return DropTarget(
      onDragEntered: (_) => refresh(() => drag = true),
      onDragExited: (_) => refresh(() => drag = false),
      onDragDone: (d) {
        refresh(() => drag = false);
        importFiles(d.files.map((f) => f.path).toList());
      },
      child: ColoredBox(
        color: drag ? colors.primaryContainer : colors.surface,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(phone ? 14 : 24, 20, 14, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      filter,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontFamily: 'serif', fontSize: 28),
                    ),
                  ),
                  Text('${list.length}'),
                  menu(
                    'Sort by',
                    ['imported', 'title', 'year', 'opened'],
                    (s) => refresh(() => sort = s),
                    symbol: Icons.sort,
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: phone ? 12 : 22),
              child: TextField(
                controller: search,
                onChanged: (s) => refresh(() => query = s),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Search papers, tags and notes',
                  suffixIcon: query.isEmpty
                      ? null
                      : icon('Clear search', Icons.close, () {
                          search.clear();
                          refresh(() => query = '');
                        }),
                ),
              ),
            ),
            if (selected.isNotEmpty)
              Row(
                children: [
                  icon(
                    'Clear selection',
                    Icons.close,
                    () => refresh(selected.clear),
                  ),
                  Text('${selected.length} selected'),
                  if (selected.length == 2 && filter != 'Trash')
                    icon(
                      'Merge into first selection',
                      Icons.merge,
                      () => safe(() async {
                        final keep = selected.first, other = selected.last;
                        if (!await confirm(
                          context,
                          'Keep “${keep.title}” and move “${other.title}” to Trash? Matching marks transfer. Unmatched marks become paper notes. The original record remains recoverable.',
                        )) {
                          return;
                        }
                        await player.pause();
                        db.merge(keep, other);
                        if (current == other) current = keep;
                        player.current = null;
                        focus = keep;
                        selected.clear();
                        refresh();
                      }),
                    ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => assign(selected.toList()),
                    child: const Text('Organize'),
                  ),
                ],
              ),
            const SizedBox(height: 10),
            Expanded(
              child: list.isEmpty
                  ? empty()
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: list.length,
                      itemBuilder: (ctx, i) {
                        final p = list[i];
                        final d = p.data;
                        final tile = Material(
                          color: p == focus
                              ? colors.secondaryContainer.withValues(alpha: .56)
                              : colors.surface,
                          borderRadius: BorderRadius.circular(14),
                          child: ListTile(
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 10,
                              horizontal: 12,
                            ),
                            leading: Checkbox(
                              value: selected.contains(p),
                              onChanged: (v) => refresh(() {
                                if (v!) {
                                  selected.add(p);
                                } else {
                                  selected.remove(p);
                                }
                              }),
                            ),
                            title: Text(
                              p.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const SizedBox(height: 6),
                                Text(
                                  [
                                        d['authors'],
                                        d['year'],
                                        '${d['pages']} pp.',
                                        if (d['done'] == true) 'Completed',
                                      ]
                                      .where((s) => s != null && s != '')
                                      .join('  ·  '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (p.labels.isNotEmpty)
                                  Wrap(
                                    spacing: 10,
                                    children: [
                                      for (final k in p.labels)
                                        Text(
                                          '● $k',
                                          style: TextStyle(
                                            fontSize: 12,
                                            color: Color(db.groups[k]['color']),
                                          ),
                                        ),
                                    ],
                                  ),
                                if (d['opened'] != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: LinearProgressIndicator(
                                      value: d['done'] == true
                                          ? 1
                                          : p.index / p.blocks.length,
                                      minHeight: 3,
                                    ),
                                  ),
                              ],
                            ),
                            trailing: icon(
                              'Read paper',
                              Icons.arrow_forward,
                              () => open(p),
                            ),
                            onTap: () {
                              focus = p;
                              if (!wide || !details) {
                                show('Details');
                              } else {
                                refresh();
                              }
                            },
                          ),
                        );
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: phone
                              ? tile
                              : Draggable<Paper>(
                                  data: p,
                                  feedback: Material(
                                    child: Padding(
                                      padding: const EdgeInsets.all(12),
                                      child: Text(p.title),
                                    ),
                                  ),
                                  child: tile,
                                ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> assign(List<Paper> papers) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('Organize'),
          content: SizedBox(
            width: 340,
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final k
                    in db
                        .descendants(null)
                        .where((k) => db.groups[k]['query'] == null))
                  CheckboxListTile(
                    value: papers.every((p) => p.labels.contains(k)),
                    title: Text(k),
                    onChanged: (v) {
                      for (final p in papers) {
                        db.assign(p, k, v!);
                      }
                      refresh();
                      update(() {});
                    },
                  ),
                for (final type in ['Collection', 'Tag'])
                  TextButton(
                    onPressed: () async {
                      await group(type);
                      if (ctx.mounted) update(() {});
                    },
                    child: Text('+ New $type'),
                  ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Done'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> metadata(Paper p) async {
    final values = await editFields(context, 'Paper details', {
      for (final k in [
        'title',
        'authors',
        'year',
        'journal',
        'doi',
        'keywords',
        'abstract',
        'notes',
      ])
        k: p.data[k] ?? '',
    });
    if (values == null || values['title'] == '') return;
    p.data.addAll(values);
    p.blocks.first['text'] = p.title;
    persist(p);
  }

  Widget inspector(Paper p) {
    final d = p.data;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'PAPER DETAILS',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.5,
                  color: colors.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            icon(
              'Favorite',
              d['star'] == true ? Icons.star : Icons.star_outline,
              () {
                d['star'] = d['star'] != true;
                persist(p);
              },
            ),
            icon(
              'Edit details and notes',
              Icons.edit_outlined,
              () => metadata(p),
            ),
          ],
        ),
        Text(
          p.title,
          style: const TextStyle(
            fontFamily: 'serif',
            fontSize: 25,
            height: 1.22,
          ),
        ),
        const SizedBox(height: 12),
        for (final k in [
          'authors',
          'year',
          'journal',
          'doi',
          'keywords',
          'imported',
          'opened',
        ])
          if ((d[k] ?? '') != '')
            SelectableText(
              '$k · ${['opened', 'imported'].contains(k) ? d[k].split('T').first : d[k]}',
            ),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: () => open(p),
          icon: const Icon(Icons.menu_book_outlined),
          label: Text(d['opened'] == null ? 'Open paper' : 'Continue reading'),
        ),
        if (d['opened'] != null)
          Center(child: Text('Paragraph ${p.index + 1} of ${p.blocks.length}')),
        OutlinedButton(
          onPressed: () => assign([p]),
          child: const Text('Collections & tags'),
        ),
        Text(p.labels.join('   ·   ')),
        for (final k in ['abstract', 'notes']) ...[
          const SizedBox(height: 18),
          Text(
            k.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              letterSpacing: 1.2,
              color: colors.primary,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          SelectableText(
            (d[k] ?? '') == '' ? 'None added' : d[k],
            style: const TextStyle(height: 1.55),
          ),
        ],
        TextButton(
          onPressed: () => safe(() async {
            final bytes = Uint8List.fromList(utf8.encode(p.markdown()));
            final out = await FilePicker.platform.saveFile(
              fileName: 'research-notes.md',
              bytes: bytes,
            );
            if (out != null && !Platform.isAndroid) {
              await File(out).writeAsBytes(bytes);
            }
          }),
          child: const Text('Export Markdown'),
        ),
        TextButton(
          onPressed: () {
            d['trash'] = d['trash'] != true;
            persist(p);
            choose(filter);
          },
          child: Text(d['trash'] == true ? 'Restore paper' : 'Move to trash'),
        ),
      ],
    );
  }
}
