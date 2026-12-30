import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart' show ConflictAlgorithm;
import 'package:uuid/uuid.dart';

import '../core/models/paper.dart';
import '../core/utils/hash_utils.dart';
import '../storage/repositories/research_repository.dart';

const statuses = ['Inbox', 'Up Next', 'Reading', 'Finished'];
const watchChannel = MethodChannel('com.utsav.research_reader/watch');

class WatchFolders {
  WatchFolders(this.repo);
  final ResearchRepository repo;
  Future<void> link(String root, {bool automatic = false}) async {
    final db = await repo.dbHelper.database;
    await db.insert(
      'watch_roots',
      {'root': root},
      conflictAlgorithm: automatic
          ? ConflictAlgorithm.ignore
          : ConflictAlgorithm.replace,
    );
  }

  Future<void> unlink(String root) async {
    final db = await repo.dbHelper.database;
    await db.update(
      'watch_roots',
      {'enabled': 0},
      where: 'root=?',
      whereArgs: [root],
    );
  }

  Future<List<String>> roots() async {
    final db = await repo.dbHelper.database;
    return (await db.query(
      'watch_roots',
      where: 'enabled=1',
    )).map((r) => r['root'] as String).toList();
  }

  Future<void> detect() async {
    if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
    final home =
        Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
    if (home == null) return;
    final dir = Directory(p.join(home, 'Zotero', 'storage'));
    if (await dir.exists()) await link(dir.path, automatic: true);
  }

  Future<Map<String, String>> labels() async {
    final db = await repo.dbHelper.database;
    return {
      for (final row in await db.query('workflow'))
        row['paper_id'] as String: row['status'] as String,
    };
  }

  Future<void> setStatus(String id, String status) async {
    if (!statuses.contains(status)) throw ArgumentError.value(status);
    final db = await repo.dbHelper.database;
    await db.insert('workflow', {
      'paper_id': id,
      'status': status,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Stream<Map> entries(String root) async* {
    if (root.startsWith('content://')) {
      final entries = await watchChannel.invokeListMethod<Map>('list', root);
      yield* Stream.fromIterable(entries ?? const <Map>[]);
      return;
    }
    await for (final entity in Directory(
      root,
    ).list(recursive: true, followLinks: false)) {
      if (entity is! File || !entity.path.toLowerCase().endsWith('.pdf')) {
        continue;
      }
      final stat = await entity.stat();
      if (stat.type != FileSystemEntityType.file) continue;
      yield {
        'path': entity.absolute.path,
        'name': p.basename(entity.path),
        'size': stat.size,
        'modified': stat.modified.microsecondsSinceEpoch,
      };
    }
  }

  // Fingerprint changed sources only. Text extraction is deferred until opening
  // a paper, so a large library doesn't monopolize the device on startup.
  Future<({int changed, int errors})> scan() async {
    final db = await repo.dbHelper.database;
    var changed = 0, errors = 0;
    for (final root in await roots()) {
      try {
        final previous = {
          for (final r in await db.query(
            'watch_files',
            where: 'root=?',
            whereArgs: [root],
          ))
            r['source']: r,
        };
        await for (final item in entries(root)) {
          try {
            final path = item['path'] as String, name = item['name'] as String;
            if (!name.toLowerCase().endsWith('.pdf')) continue;
            final old = previous[path];
            if (old != null &&
                item['size'] != null &&
                (item['modified'] as int? ?? 0) > 0 &&
                old['size'] == item['size'] &&
                old['modified'] == item['modified']) {
              continue;
            }
            final hash = path.startsWith('content://')
                ? (await watchChannel.invokeMethod<String>('hash', path))!
                : await HashUtils.sha256File(File(path));
            final existing = await db.query(
              'papers',
              where: 'file_path=? OR file_hash=?',
              whereArgs: [path, hash, path],
              orderBy: 'CASE WHEN file_path = ? THEN 0 ELSE 1 END',
              limit: 1,
            );
            final id = existing.isEmpty
                ? const Uuid().v4()
                : existing.first['id'] as String;
            await db.transaction((tx) async {
              if (existing.isEmpty) {
                await tx.insert(
                  'papers',
                  Paper(
                    id: id,
                    title: p.basenameWithoutExtension(name),
                    fileName: name,
                    filePath: path,
                    fileHash: hash,
                    fileSizeBytes: item['size'] as int? ?? 0,
                    importedAt: DateTime.now(),
                  ).toDbMap(),
                );
                await tx.insert('workflow', {
                  'paper_id': id,
                  'status': 'Inbox',
                });
              } else if (existing.first['file_hash'] != hash) {
                await tx.update(
                  'papers',
                  {
                    'file_hash': hash,
                    'file_size_bytes': item['size'] ?? 0,
                    'is_parsed': 0,
                    'page_count': 0,
                  },
                  where: 'id=?',
                  whereArgs: [id],
                );
                await tx.delete(
                  'parsed_documents',
                  where: 'paper_id=?',
                  whereArgs: [id],
                );
              }
              await tx.insert('watch_files', {
                'source': path,
                'root': root,
                'size': item['size'],
                'modified': item['modified'],
                'sha256': hash,
                'paper_id': id,
              }, conflictAlgorithm: ConflictAlgorithm.replace);
            });
            await repo.reindexPaperSearch(id);
            changed++;
          } catch (_) {
            errors++;
          }
        }
      } catch (_) {
        errors++;
      }
    }
    return (changed: changed, errors: errors);
  }
}
