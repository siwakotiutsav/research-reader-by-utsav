import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';
import '../domain/paper.dart';

Future<String> digest(File f) async =>
    (await sha256.bind(f.openRead()).first).toString();

class Library {
  final Directory root;
  late final Database db;
  final papers = <String, Paper>{};
  Json settings = {}, groups = {};
  Library(this.root) {
    root.createSync(recursive: true);
    db = sqlite3.open('${root.path}/library.db');
    db.execute('PRAGMA journal_mode=WAL');
    if (db.userVersion > 3) {
      throw StateError('Newer library version');
    }
    if (db.userVersion == 0) {
      db.execute('''BEGIN;
CREATE TABLE records(id TEXT PRIMARY KEY, body TEXT NOT NULL);
CREATE VIRTUAL TABLE search USING fts5(id UNINDEXED, body);
CREATE TABLE config(name TEXT PRIMARY KEY, body TEXT NOT NULL);
PRAGMA user_version=1; COMMIT;''');
    }
    if (db.userVersion == 1) {
      db.execute(
        "BEGIN; CREATE TABLE positions(id TEXT PRIMARY KEY, body TEXT NOT NULL); PRAGMA user_version=2; COMMIT;",
      );
    }
    if (db.userVersion == 2) {
      db.execute(
        'BEGIN; CREATE TABLE audio(name TEXT PRIMARY KEY, bytes INTEGER, used INTEGER); PRAGMA user_version=3; COMMIT;',
      );
    }
    reload();
  }
  void touchAudio(File f, {int budget = 256 * 1024 * 1024}) {
    final name = f.uri.pathSegments.last;
    if (!RegExp(r'^[0-9a-f]{64}\.wav$').hasMatch(name)) return;
    db.execute('INSERT OR REPLACE INTO audio VALUES(?,?,?)', [
      name,
      f.lengthSync(),
      DateTime.now().microsecondsSinceEpoch,
    ]);
    var size =
        db.select('SELECT SUM(bytes) AS total FROM audio').single['total']
            as int;
    if (size <= budget) return;
    for (final row in db.select(
      'SELECT name,bytes FROM audio WHERE name<>? ORDER BY used',
      [name],
    )) {
      final old = File('${f.parent.path}/${row['name']}');
      try {
        if (old.existsSync()) old.deleteSync();
      } on FileSystemException {
        continue;
      }
      db.execute('DELETE FROM audio WHERE name=?', [row['name']]);
      size -= row['bytes'] as int;
      if (size <= budget) break;
    }
  }

  void clearAudioIndex() => db.execute('DELETE FROM audio');
  void reload() {
    papers.clear();
    for (final row in db.select('SELECT body FROM records')) {
      final p = Paper(jsonDecode(row['body']));
      papers[p.id] = p;
    }
    for (final row in db.select('SELECT id,body FROM positions')) {
      papers[row['id']]?.data.addAll(jsonDecode(row['body']));
    }
    Json read(String k) => jsonDecode(
      db.select('select body from config where name=?', [
            k,
          ]).firstOrNull?['body'] ??
          '{}',
    );
    settings = read('settings');
    groups = read('groups');
  }

  void config() {
    for (final e in {'settings': settings, 'groups': groups}.entries) {
      db.execute('INSERT OR REPLACE INTO config VALUES(?,?)', [
        e.key,
        jsonEncode(e.value),
      ]);
    }
  }

  void transaction(void Function() f) {
    db.execute('BEGIN IMMEDIATE');
    try {
      f();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      reload();
      rethrow;
    }
  }

  void save(Paper p, {bool index = true}) {
    if (!index && papers.containsKey(p.id)) {
      final position = {
        for (final k in [
          'index',
          'chunk',
          'visual',
          'offset',
          'clip',
          'page',
          'opened',
          'selected',
          'done',
        ])
          if (p.data.containsKey(k)) k: p.data[k],
      };
      position['selected'] = p.data['selected'];
      db.execute('INSERT OR REPLACE INTO positions VALUES(?,?)', [
        p.id,
        jsonEncode(position),
      ]);
      return;
    }
    transaction(() => _write(p));
    papers[p.id] = p;
  }

  void _write(Paper p) {
    db.execute('DELETE FROM positions WHERE id=?', [p.id]);
    db.execute('INSERT OR REPLACE INTO records VALUES(?,?)', [
      p.id,
      jsonEncode(p.data),
    ]);
    {
      db.execute('DELETE FROM search WHERE id=?', [p.id]);
      db.execute('INSERT INTO search VALUES(?,?)', [
        p.id,
        [
          ...p.data.entries
              .where((e) => !['blocks', 'path', 'id'].contains(e.key))
              .map((e) => e.value),
          ...p.blocks.map((b) => b['text']),
        ].join(' '),
      ]);
    }
  }

  // Keep the source recoverable. Only transfer marks onto identical paragraphs.
  void merge(Paper target, Paper source) {
    if (target.id == source.id) {
      throw ArgumentError('Select two different records');
    }
    final a = target.data, b = source.data;
    final notes = <String>{
      for (final item in [a['notes'], b['notes']])
        if (item is String && item.isNotEmpty) item,
    };
    final lookup = <String, List<int>>{};
    for (final (i, block) in target.blocks.indexed) {
      (lookup[block['text']] ??= []).add(i);
    }
    int? match(int i) {
      final text = source.blocks[i]['text'];
      if (i < target.blocks.length && target.blocks[i]['text'] == text) {
        return i;
      }
      final hits = lookup[text];
      return hits?.length == 1 ? hits!.first : null;
    }

    for (final e in source.marks.entries) {
      if ((e.value as Map).isEmpty) continue;
      final i = int.parse(e.key), j = match(i);
      if (j == null) {
        notes.add(
          'From ${source.title}, page ${source.blocks[i]['page']} (${e.value.keys.join(', ')})\n${source.blocks[i]['text']}\n${e.value['note'] ?? ''}',
        );
        continue;
      }
      final mark = target.mark(j);
      final comments = {
        for (final v in [mark['note'], e.value['note']])
          if (v != null) v,
      };
      mark.addAll(e.value);
      if (comments.isNotEmpty) mark['note'] = comments.join('\n\n');
    }
    a['notes'] = notes.join('\n\n');
    a['labels'] = {...target.labels, ...source.labels}.toList();
    for (final k in [
      'authors',
      'journal',
      'year',
      'doi',
      'abstract',
      'keywords',
    ]) {
      if ((a[k] ?? '') == '') a[k] = b[k] ?? '';
    }
    for (final k in ['done', 'star']) {
      if (b[k] == true) a[k] = true;
    }
    final position = match(source.index);
    if (position != null &&
        (position > target.index ||
            (position == target.index &&
                (b['chunk'] ?? 0) > (a['chunk'] ?? 0)))) {
      a['index'] = position;
      a['chunk'] = b['chunk'] ?? 0;
      a['page'] = target.blocks[position]['page'];
      a['selected'] = null;
    }
    if ((b['opened'] ?? '').toString().compareTo(a['opened'] ?? '') > 0) {
      a['opened'] = b['opened'];
    }
    b['trash'] = true;
    if (settings['current'] == source.id) settings['current'] = target.id;
    transaction(() {
      _write(target);
      _write(source);
      config();
    });
  }

  List<Paper> find(String query) {
    final words = RegExp(
      r'[\p{L}\p{N}]+',
      unicode: true,
    ).allMatches(query).map((m) => '"${m[0]}"*').join(' ');
    return words.isEmpty
        ? papers.values.toList()
        : db
              .select('select id from search where search match ?', [words])
              .map((r) => papers[r['id']]!)
              .toList();
  }

  File file(Paper p) => File(p.data['path'] ?? '${root.path}/${p.id}.pdf');
  void rename(String key, String? to) {
    if (to != null && (groups.containsKey(to) || to.trim().isEmpty)) {
      throw ArgumentError('Duplicate or empty label');
    }
    final value = groups.remove(key);
    if (to != null) {
      groups[to] = value;
    }
    for (final g in groups.values) {
      if (g['parent'] == key) {
        g['parent'] = to;
      }
    }
    for (final p in papers.values.toList()) {
      if (p.labels.remove(key)) {
        if (to != null) {
          p.labels.add(to);
        }
        save(p);
      }
    }
    config();
  }

  Future<Directory> backup(Directory base) async {
    final dir = await Directory(
      '${base.path}/Reader-${DateTime.now().microsecondsSinceEpoch}',
    ).create();
    final records = papers.values
        .map((p) => {...p.data}..remove('path'))
        .toList();
    final manifest = jsonEncode({
      'version': 1,
      'groups': groups,
      'papers': records,
      'settings': settings,
    });
    for (final record in records) {
      final f = await file(
        papers[record['id']]!,
      ).copy('${dir.path}/${record['id']}.pdf');
      if (await digest(f) != record['id']) {
        throw FormatException('File changed');
      }
    }
    await File('${dir.path}/library.json').writeAsString(manifest, flush: true);
    return dir;
  }

  Future<void> restore(Directory dir) async {
    final m = jsonDecode(await File('${dir.path}/library.json').readAsString());
    if (m['version'] != 1) {
      throw FormatException('Unknown backup');
    }
    final Json groupsMap = m['groups'], settingsMap = m['settings'];
    if (![0, 1, 2].contains(settingsMap['theme'] ?? 0)) {
      throw const FormatException('Invalid theme');
    }
    for (final k in groupsMap.keys) {
      String? cursor = k;
      final path = <String>{};
      while (cursor != null) {
        if (!path.add(cursor) || !groupsMap.containsKey(cursor)) {
          throw const FormatException('Invalid collection hierarchy');
        }
        cursor = groupsMap[cursor]['parent'];
      }
    }
    final docs = <Paper>[];
    for (final Json record in m['papers']) {
      final p = Paper(record..remove('path'));
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(p.id) ||
          p.blocks.isEmpty ||
          p.title.isEmpty ||
          record['labels'] is! List) {
        throw FormatException('Invalid record');
      }
      if (p.index < 0 ||
          p.index >= p.blocks.length ||
          p.labels.any((key) => !groupsMap.containsKey(key)) ||
          p.blocks.any(
            (b) => b['text'] is! String || b['page'] is! int || b['page'] < 1,
          ) ||
          p.marks.keys.any(
            (key) => int.parse(key) < 0 || int.parse(key) >= p.blocks.length,
          )) {
        throw const FormatException('Invalid paper data');
      }
      final f = File('${dir.path}/${p.id}.pdf');
      if (await digest(f) != p.id) {
        throw FormatException('Damaged backup');
      }
      if (!await file(p).exists()) {
        await f.copy(file(p).path);
      }
      if (await digest(file(p)) != p.id) {
        throw FormatException('Damaged local copy');
      }
      docs.add(p);
    }
    transaction(() {
      db.execute(
        'delete from records; delete from search; delete from positions;',
      );
      groups = m['groups'];
      settings = m['settings'];
      config();
      for (final p in docs) {
        _write(p);
      }
    });
    reload();
  }
}
