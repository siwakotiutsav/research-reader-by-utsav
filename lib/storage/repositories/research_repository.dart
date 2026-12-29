import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../core/models/annotation_model.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/collection_model.dart';
import '../../core/models/paper.dart';
import '../../core/models/parsed_document.dart';
import '../database_helper.dart';

class ResearchRepository {
  ResearchRepository(this.dbHelper);

  final DatabaseHelper dbHelper;

  Future<Database> get _db => dbHelper.database;

  // ---------------------------------------------------------------------------
  // PAPERS
  // ---------------------------------------------------------------------------

  Future<List<Paper>> getAllPapers({bool includeTrashed = true}) async {
    final db = await _db;
    final rows = await db.query(
      'papers',
      where: includeTrashed ? null : 'is_trashed = 0',
      orderBy: 'imported_at DESC',
    );
    final colLinks = await db.query('paper_collections');
    final tagLinks = await db.query('paper_tags');

    final colsByPaper = <String, List<String>>{};
    for (final row in colLinks) {
      final pid = row['paper_id'] as String;
      final cid = row['collection_id'] as String;
      colsByPaper.putIfAbsent(pid, () => []).add(cid);
    }

    final tagsByPaper = <String, List<String>>{};
    for (final row in tagLinks) {
      final pid = row['paper_id'] as String;
      final tid = row['tag_id'] as String;
      tagsByPaper.putIfAbsent(pid, () => []).add(tid);
    }

    return rows
        .map(
          (r) => Paper.fromDbMap(
            r,
            collectionIds: colsByPaper[r['id'] as String] ?? const [],
            tagIds: tagsByPaper[r['id'] as String] ?? const [],
          ),
        )
        .toList();
  }

  Future<Paper?> getPaperById(String paperId) async {
    final db = await _db;
    final rows = await db.query(
      'papers',
      where: 'id = ?',
      whereArgs: [paperId],
    );
    if (rows.isEmpty) return null;
    final colRows = await db.query(
      'paper_collections',
      where: 'paper_id = ?',
      whereArgs: [paperId],
    );
    final tagRows = await db.query(
      'paper_tags',
      where: 'paper_id = ?',
      whereArgs: [paperId],
    );
    return Paper.fromDbMap(
      rows.first,
      collectionIds: colRows.map((r) => r['collection_id'] as String).toList(),
      tagIds: tagRows.map((r) => r['tag_id'] as String).toList(),
    );
  }

  Future<void> upsertPaper(Paper paper) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.insert(
        'papers',
        paper.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      if (paper.collectionIds.isNotEmpty) {
        final now = DateTime.now().toIso8601String();
        for (final cid in paper.collectionIds) {
          await txn.insert('paper_collections', {
            'paper_id': paper.id,
            'collection_id': cid,
            'added_at': now,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
      if (paper.tagIds.isNotEmpty) {
        for (final tid in paper.tagIds) {
          await txn.insert('paper_tags', {
            'paper_id': paper.id,
            'tag_id': tid,
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
      }
    });
    await reindexPaperSearch(paper.id);
  }

  Future<void> updatePaperMetadata(Paper paper) async {
    final db = await _db;
    await db.update(
      'papers',
      paper.toDbMap(),
      where: 'id = ?',
      whereArgs: [paper.id],
    );
    await reindexPaperSearch(paper.id);
  }

  Future<void> deletePaperPermanently(String paperId) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.delete('papers', where: 'id = ?', whereArgs: [paperId]);
      if (dbHelper.fts5Available) {
        await txn.delete(
          'papers_fts',
          where: 'paper_id = ?',
          whereArgs: [paperId],
        );
      }
    });
  }

  /// Safely merges [duplicatePaperId] into [primaryPaperId], preserving all
  /// collections, tags, notes, annotations, bookmarks, and reading progress.
  Future<void> mergeDuplicatePapers({
    required String primaryPaperId,
    required String duplicatePaperId,
  }) async {
    if (primaryPaperId == duplicatePaperId) return;
    final db = await _db;
    await db.transaction((txn) async {
      final dupCols = await txn.query(
        'paper_collections',
        where: 'paper_id = ?',
        whereArgs: [duplicatePaperId],
      );
      for (final row in dupCols) {
        await txn.insert('paper_collections', {
          'paper_id': primaryPaperId,
          'collection_id': row['collection_id'],
          'added_at': row['added_at'],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }

      final dupTags = await txn.query(
        'paper_tags',
        where: 'paper_id = ?',
        whereArgs: [duplicatePaperId],
      );
      for (final row in dupTags) {
        await txn.insert('paper_tags', {
          'paper_id': primaryPaperId,
          'tag_id': row['tag_id'],
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }

      await txn.update(
        'notes',
        {'paper_id': primaryPaperId},
        where: 'paper_id = ?',
        whereArgs: [duplicatePaperId],
      );
      await txn.update(
        'annotations',
        {'paper_id': primaryPaperId},
        where: 'paper_id = ?',
        whereArgs: [duplicatePaperId],
      );
      await txn.update(
        'bookmarks',
        {'paper_id': primaryPaperId},
        where: 'paper_id = ?',
        whereArgs: [duplicatePaperId],
      );

      // Keep whichever progress is further along
      final primProg = await txn.query(
        'reading_progress',
        where: 'paper_id = ?',
        whereArgs: [primaryPaperId],
      );
      final dupProg = await txn.query(
        'reading_progress',
        where: 'paper_id = ?',
        whereArgs: [duplicatePaperId],
      );
      if (dupProg.isNotEmpty) {
        final dupFrac = (dupProg.first['progress_fraction'] as num? ?? 0)
            .toDouble();
        final primFrac = primProg.isEmpty
            ? -1.0
            : (primProg.first['progress_fraction'] as num? ?? 0).toDouble();
        if (dupFrac > primFrac) {
          final merged = Map<String, dynamic>.from(dupProg.first);
          merged['paper_id'] = primaryPaperId;
          await txn.insert(
            'reading_progress',
            merged,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          await txn.update(
            'papers',
            {'progress_fraction': dupFrac},
            where: 'id = ?',
            whereArgs: [primaryPaperId],
          );
        }
      }

      await txn.delete(
        'papers',
        where: 'id = ?',
        whereArgs: [duplicatePaperId],
      );
      if (dbHelper.fts5Available) {
        await txn.delete(
          'papers_fts',
          where: 'paper_id = ?',
          whereArgs: [duplicatePaperId],
        );
      }
    });
    await reindexPaperSearch(primaryPaperId);
  }

  // ---------------------------------------------------------------------------
  // COLLECTIONS & NESTED SUBCOLLECTIONS
  // ---------------------------------------------------------------------------

  Future<List<ResearchCollection>> getAllCollections() async {
    final db = await _db;
    final rows = await db.query(
      'collections',
      orderBy: 'sort_order ASC, name ASC',
    );
    return rows.map(ResearchCollection.fromDbMap).toList();
  }

  Future<void> upsertCollection(ResearchCollection collection) async {
    final db = await _db;
    await db.insert(
      'collections',
      collection.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteCollection(String collectionId) async {
    final db = await _db;
    await db.delete('collections', where: 'id = ?', whereArgs: [collectionId]);
  }

  Future<void> addPaperToCollection(String paperId, String collectionId) async {
    final db = await _db;
    await db.insert('paper_collections', {
      'paper_id': paperId,
      'collection_id': collectionId,
      'added_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> removePaperFromCollection(
    String paperId,
    String collectionId,
  ) async {
    final db = await _db;
    await db.delete(
      'paper_collections',
      where: 'paper_id = ? AND collection_id = ?',
      whereArgs: [paperId, collectionId],
    );
  }

  // ---------------------------------------------------------------------------
  // TAGS
  // ---------------------------------------------------------------------------

  Future<List<ResearchTag>> getAllTags() async {
    final db = await _db;
    final rows = await db.query('tags', orderBy: 'name ASC');
    return rows.map(ResearchTag.fromDbMap).toList();
  }

  Future<void> upsertTag(ResearchTag tag) async {
    final db = await _db;
    await db.insert(
      'tags',
      tag.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteTag(String tagId) async {
    final db = await _db;
    await db.delete('tags', where: 'id = ?', whereArgs: [tagId]);
  }

  Future<void> assignTagToPaper(String paperId, String tagId) async {
    final db = await _db;
    await db.insert('paper_tags', {
      'paper_id': paperId,
      'tag_id': tagId,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<void> removeTagFromPaper(String paperId, String tagId) async {
    final db = await _db;
    await db.delete(
      'paper_tags',
      where: 'paper_id = ? AND tag_id = ?',
      whereArgs: [paperId, tagId],
    );
  }

  Future<void> bulkAssignTag(List<String> paperIds, String tagId) async {
    final db = await _db;
    await db.transaction((txn) async {
      for (final pid in paperIds) {
        await txn.insert('paper_tags', {
          'paper_id': pid,
          'tag_id': tagId,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
  }

  // ---------------------------------------------------------------------------
  // SMART COLLECTIONS
  // ---------------------------------------------------------------------------

  Future<List<SmartCollection>> getSmartCollections() async {
    final db = await _db;
    final rows = await db.query('smart_collections', orderBy: 'name ASC');
    return rows.map((r) {
      final decoded = jsonDecode(r['rules_json'] as String) as List<dynamic>;
      return SmartCollection(
        id: r['id'] as String,
        name: r['name'] as String,
        rules: decoded
            .map((e) => SmartCollectionRule.fromJson(e as Map<String, dynamic>))
            .toList(),
        matchAll: (r['match_all'] as int? ?? 1) == 1,
        createdAt:
            DateTime.tryParse(r['created_at'] as String? ?? '') ??
            DateTime.now(),
      );
    }).toList();
  }

  Future<void> saveSmartCollection(SmartCollection smart) async {
    final db = await _db;
    await db.insert('smart_collections', {
      'id': smart.id,
      'name': smart.name,
      'rules_json': jsonEncode(smart.rules.map((r) => r.toJson()).toList()),
      'match_all': smart.matchAll ? 1 : 0,
      'created_at': smart.createdAt.toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> deleteSmartCollection(String id) async {
    final db = await _db;
    await db.delete('smart_collections', where: 'id = ?', whereArgs: [id]);
  }

  // ---------------------------------------------------------------------------
  // PARSED DOCUMENTS
  // ---------------------------------------------------------------------------

  Future<void> saveParsedDocument(ParsedDocument doc) async {
    final db = await _db;
    final fullText = doc.extractedFullText;
    await db.insert('parsed_documents', {
      'paper_id': doc.paperId,
      'structure_json': doc.toJsonString(),
      'full_text': fullText,
      'parsed_at': doc.parsedAt.toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await db.update(
      'papers',
      {
        'is_parsed': 1,
        'is_scanned': doc.isScanned ? 1 : 0,
        'page_count': doc.pageCount,
      },
      where: 'id = ?',
      whereArgs: [doc.paperId],
    );
    await reindexPaperSearch(doc.paperId);
  }

  Future<ParsedDocument?> getParsedDocument(String paperId) async {
    final db = await _db;
    final rows = await db.query(
      'parsed_documents',
      where: 'paper_id = ?',
      whereArgs: [paperId],
    );
    if (rows.isEmpty) return null;
    return ParsedDocument.fromJsonString(
      rows.first['structure_json'] as String,
    );
  }

  // ---------------------------------------------------------------------------
  // ANNOTATIONS, NOTES, BOOKMARKS, PROGRESS
  // ---------------------------------------------------------------------------

  Future<List<PaperAnnotation>> getAnnotations(String paperId) async {
    final db = await _db;
    final rows = await db.query(
      'annotations',
      where: 'paper_id = ?',
      whereArgs: [paperId],
      orderBy: 'page_number ASC, created_at ASC',
    );
    return rows.map(PaperAnnotation.fromDbMap).toList();
  }

  Future<void> saveAnnotation(PaperAnnotation annotation) async {
    final db = await _db;
    await db.insert(
      'annotations',
      annotation.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteAnnotation(String annotationId) async {
    final db = await _db;
    await db.delete('annotations', where: 'id = ?', whereArgs: [annotationId]);
  }

  Future<List<ResearchNote>> getNotes(String paperId) async {
    final db = await _db;
    final rows = await db.query(
      'notes',
      where: 'paper_id = ?',
      whereArgs: [paperId],
      orderBy: 'updated_at DESC',
    );
    return rows.map(ResearchNote.fromDbMap).toList();
  }

  Future<void> saveNote(ResearchNote note) async {
    final db = await _db;
    await db.insert(
      'notes',
      note.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await reindexPaperSearch(note.paperId);
  }

  Future<void> deleteNote(String noteId, String paperId) async {
    final db = await _db;
    await db.delete('notes', where: 'id = ?', whereArgs: [noteId]);
    await reindexPaperSearch(paperId);
  }

  Future<List<PaperBookmark>> getBookmarks(String paperId) async {
    final db = await _db;
    final rows = await db.query(
      'bookmarks',
      where: 'paper_id = ?',
      whereArgs: [paperId],
      orderBy: 'page_number ASC, created_at ASC',
    );
    return rows.map(PaperBookmark.fromDbMap).toList();
  }

  Future<void> saveBookmark(PaperBookmark bookmark) async {
    final db = await _db;
    await db.insert(
      'bookmarks',
      bookmark.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteBookmark(String bookmarkId) async {
    final db = await _db;
    await db.delete('bookmarks', where: 'id = ?', whereArgs: [bookmarkId]);
  }

  Future<ReadingProgress?> getReadingProgress(String paperId) async {
    final db = await _db;
    final rows = await db.query(
      'reading_progress',
      where: 'paper_id = ?',
      whereArgs: [paperId],
    );
    if (rows.isEmpty) return null;
    return ReadingProgress.fromDbMap(rows.first);
  }

  Future<void> saveReadingProgress(ReadingProgress progress) async {
    final db = await _db;
    await db.transaction((txn) async {
      await txn.insert(
        'reading_progress',
        progress.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final status = progress.progressFraction >= 0.96
          ? ReadingStatus.completed
          : (progress.progressFraction > 0.01
                ? ReadingStatus.reading
                : ReadingStatus.unread);
      await txn.update(
        'papers',
        {
          'progress_fraction': progress.progressFraction,
          'reading_status': status.name,
          'last_opened_at': progress.updatedAt.toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [progress.paperId],
      );
    });
  }

  // ---------------------------------------------------------------------------
  // AUDIO CACHE INDEX
  // ---------------------------------------------------------------------------

  Future<String?> getCachedAudioPath(String cacheKey) async {
    final db = await _db;
    final rows = await db.query(
      'audio_cache',
      columns: ['file_path'],
      where: 'cache_key = ?',
      whereArgs: [cacheKey],
    );
    if (rows.isEmpty) return null;
    return rows.first['file_path'] as String?;
  }

  Future<void> saveCachedAudioEntry({
    required String cacheKey,
    required String paperId,
    required String blockId,
    required String voiceId,
    required double speed,
    required String filePath,
    int durationMs = 0,
  }) async {
    final db = await _db;
    await db.insert('audio_cache', {
      'cache_key': cacheKey,
      'paper_id': paperId,
      'block_id': blockId,
      'voice_id': voiceId,
      'speed': speed,
      'file_path': filePath,
      'duration_ms': durationMs,
      'created_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> clearAudioCacheEntries() async {
    final db = await _db;
    await db.delete('audio_cache');
  }

  // ---------------------------------------------------------------------------
  // FULL-TEXT SEARCH (SQLite FTS5)
  // ---------------------------------------------------------------------------

  Future<void> reindexPaperSearch(String paperId) async {
    final db = await _db;
    final paperRows = await db.query(
      'papers',
      where: 'id = ?',
      whereArgs: [paperId],
    );
    if (paperRows.isEmpty) return;
    final p = paperRows.first;
    final parsedRows = await db.query(
      'parsed_documents',
      columns: ['full_text'],
      where: 'paper_id = ?',
      whereArgs: [paperId],
    );
    final noteRows = await db.query(
      'notes',
      columns: ['title', 'content'],
      where: 'paper_id = ?',
      whereArgs: [paperId],
    );
    final fullText = parsedRows.isNotEmpty
        ? (parsedRows.first['full_text'] as String? ?? '')
        : '';
    final notesText = noteRows
        .map((n) => '${n['title'] ?? ''} ${n['content'] ?? ''}')
        .join(' ');

    if (dbHelper.fts5Available) {
      await db.transaction((txn) async {
        await txn.delete(
          'papers_fts',
          where: 'paper_id = ?',
          whereArgs: [paperId],
        );
        await txn.insert('papers_fts', {
          'paper_id': paperId,
          'title': p['title'] ?? '',
          'authors': (p['authors_json'] as String? ?? '').replaceAll('||', ' '),
          'abstract_text': p['abstract_text'] ?? '',
          'keywords': (p['keywords_json'] as String? ?? '').replaceAll(
            '||',
            ' ',
          ),
          'notes_text': notesText,
          'full_text': fullText,
        });
      });
    } else {
      final combined = [
        p['title'],
        p['authors_json'],
        p['abstract_text'],
        p['keywords_json'],
        notesText,
        fullText,
      ].join(' ').toLowerCase();
      await db.insert('papers_search_index', {
        'paper_id': paperId,
        'searchable_text': combined,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<Set<String>> searchPaperIds(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return {};
    final db = await _db;

    if (dbHelper.fts5Available) {
      // Sanitize query into safe FTS5 prefix tokens
      final tokens = trimmed
          .replaceAll(RegExp(r'["\*\(\)\:\^\-]'), ' ')
          .split(RegExp(r'\s+'))
          .where((t) => t.isNotEmpty)
          .map((t) => '"$t"*')
          .toList();
      if (tokens.isEmpty) return {};
      final matchExpr = tokens.join(' AND ');
      try {
        final rows = await db.rawQuery(
          'SELECT paper_id FROM papers_fts WHERE papers_fts MATCH ? ORDER BY bm25(papers_fts) LIMIT 200',
          [matchExpr],
        );
        return rows.map((r) => r['paper_id'] as String).toSet();
      } catch (_) {
        // Fall through to LIKE fallback
      }
    }

    final like = '%${trimmed.toLowerCase()}%';
    final rows = await db.rawQuery(
      '''
      SELECT DISTINCT p.id FROM papers p
      LEFT JOIN parsed_documents d ON d.paper_id = p.id
      LEFT JOIN notes n ON n.paper_id = p.id
      WHERE LOWER(p.title) LIKE ?
         OR LOWER(p.authors_json) LIKE ?
         OR LOWER(p.abstract_text) LIKE ?
         OR LOWER(p.keywords_json) LIKE ?
         OR LOWER(p.journal) LIKE ?
         OR LOWER(COALESCE(d.full_text, '')) LIKE ?
         OR LOWER(COALESCE(n.content, '')) LIKE ?
      ''',
      [like, like, like, like, like, like, like],
    );
    return rows.map((r) => r['id'] as String).toSet();
  }

  // ---------------------------------------------------------------------------
  // APP SETTINGS
  // ---------------------------------------------------------------------------

  Future<AppSettings> loadSettings() async {
    final db = await _db;
    final rows = await db.query(
      'app_settings',
      where: 'key = ?',
      whereArgs: ['app_settings_v1'],
    );
    if (rows.isEmpty) return const AppSettings();
    try {
      final decoded =
          jsonDecode(rows.first['value'] as String) as Map<String, dynamic>;
      return AppSettings.fromJson(decoded);
    } catch (_) {
      return const AppSettings();
    }
  }

  Future<void> saveSettings(AppSettings settings) async {
    final db = await _db;
    await db.insert('app_settings', {
      'key': 'app_settings_v1',
      'value': jsonEncode(settings.toJson()),
      'updated_at': DateTime.now().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}
