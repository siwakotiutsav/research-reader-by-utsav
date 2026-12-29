import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/constants/app_constants.dart';
import '../core/models/annotation_model.dart';
import '../core/models/app_settings.dart';
import '../core/models/collection_model.dart';
import '../core/models/paper.dart';
import '../core/models/parsed_document.dart';
import '../storage/repositories/research_repository.dart';

class BackupSummary {
  const BackupSummary({
    required this.papersCount,
    required this.collectionsCount,
    required this.tagsCount,
    required this.notesCount,
    required this.annotationsCount,
    required this.bookmarksCount,
    required this.filePath,
  });

  final int papersCount;
  final int collectionsCount;
  final int tagsCount;
  final int notesCount;
  final int annotationsCount;
  final int bookmarksCount;
  final String filePath;
}

/// Local-first backup and restore service exporting the complete research
/// library (SQLite records, notes, highlights, bookmarks, progress, settings,
/// and optionally original PDFs) to a portable ZIP archive.
class BackupService {
  const BackupService(this.repository, {this.customPdfRestoreDir});

  final ResearchRepository repository;
  final String? customPdfRestoreDir;

  Future<BackupSummary> exportBackup({
    required String destinationZipPath,
    bool includePdfFiles = true,
  }) async {
    final papers = await repository.getAllPapers(includeTrashed: true);
    final collections = await repository.getAllCollections();
    final tags = await repository.getAllTags();
    final smartCollections = await repository.getSmartCollections();
    final settings = await repository.loadSettings();

    final notes = <Map<String, dynamic>>[];
    final annotations = <Map<String, dynamic>>[];
    final bookmarks = <Map<String, dynamic>>[];
    final progresses = <Map<String, dynamic>>[];
    final parsedDocs = <Map<String, dynamic>>[];

    final archive = Archive();

    for (final paper in papers) {
      final pNotes = await repository.getNotes(paper.id);
      notes.addAll(pNotes.map((e) => e.toDbMap()));

      final pAnn = await repository.getAnnotations(paper.id);
      annotations.addAll(pAnn.map((e) => e.toDbMap()));

      final pBm = await repository.getBookmarks(paper.id);
      bookmarks.addAll(pBm.map((e) => e.toDbMap()));

      final pProg = await repository.getReadingProgress(paper.id);
      if (pProg != null) progresses.add(pProg.toDbMap());

      final parsed = await repository.getParsedDocument(paper.id);
      if (parsed != null) {
        parsedDocs.add({
          'paper_id': paper.id,
          'structure_json': parsed.toJsonString(),
        });
      }

      if (includePdfFiles && paper.filePath.isNotEmpty) {
        final f = File(paper.filePath);
        if (await f.exists()) {
          final bytes = await f.readAsBytes();
          archive.addFile(
            ArchiveFile(
              'pdfs/${paper.id}_${paper.fileName}',
              bytes.length,
              bytes,
            ),
          );
        }
      }
    }

    final payload = {
      'schema_version': 1,
      'app': AppConstants.appName,
      'app_version': AppConstants.version,
      'exported_at': DateTime.now().toIso8601String(),
      'settings': settings.toJson(),
      'collections': collections.map((c) => c.toDbMap()).toList(),
      'tags': tags.map((t) => t.toDbMap()).toList(),
      'smart_collections': smartCollections
          .map(
            (s) => {
              'id': s.id,
              'name': s.name,
              'match_all': s.matchAll,
              'created_at': s.createdAt.toIso8601String(),
              'rules': s.rules.map((r) => r.toJson()).toList(),
            },
          )
          .toList(),
      'papers': papers
          .map(
            (pItem) => {
              ...pItem.toDbMap(),
              'collection_ids': pItem.collectionIds,
              'tag_ids': pItem.tagIds,
            },
          )
          .toList(),
      'notes': notes,
      'annotations': annotations,
      'bookmarks': bookmarks,
      'reading_progress': progresses,
      'parsed_documents': parsedDocs,
    };

    final jsonBytes = utf8.encode(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
    archive.addFile(
      ArchiveFile('library_backup.json', jsonBytes.length, jsonBytes),
    );

    final zipBytes = ZipEncoder().encode(archive);
    final outFile = File(destinationZipPath);
    await outFile.parent.create(recursive: true);
    await outFile.writeAsBytes(zipBytes, flush: true);

    return BackupSummary(
      papersCount: papers.length,
      collectionsCount: collections.length,
      tagsCount: tags.length,
      notesCount: notes.length,
      annotationsCount: annotations.length,
      bookmarksCount: bookmarks.length,
      filePath: destinationZipPath,
    );
  }

  Future<BackupSummary> restoreBackup(String zipPath) async {
    final zipFile = File(zipPath);
    if (!await zipFile.exists()) {
      throw FileSystemException('Backup archive not found', zipPath);
    }
    final bytes = await zipFile.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    final jsonEntry = archive.files.firstWhere(
      (f) => f.name == 'library_backup.json',
      orElse: () => throw const FormatException('Missing library_backup.json'),
    );
    final data = jsonDecode(
      utf8.decode(jsonEntry.content as List<int>),
    ) as Map<String, dynamic>;

    // Restore embedded PDFs
    final restoredPdfPaths = <String, String>{};
    final pdfTargetDir = Directory(
      customPdfRestoreDir ??
          p.join((await getApplicationSupportDirectory()).path, 'library_pdfs'),
    );
    if (!await pdfTargetDir.exists()) {
      await pdfTargetDir.create(recursive: true);
    }

    for (final entry in archive.files) {
      if (entry.isFile && entry.name.startsWith('pdfs/')) {
        final baseName = p.basename(entry.name);
        final outFile = File(p.join(pdfTargetDir.path, baseName));
        await outFile.writeAsBytes(entry.content as List<int>, flush: true);
        final underscore = baseName.indexOf('_');
        if (underscore > 0) {
          final paperId = baseName.substring(0, underscore);
          restoredPdfPaths[paperId] = outFile.path;
        }
      }
    }

    // 1. Collections (topological order: ancestors strictly before descendants)
    final colList = (data['collections'] as List<dynamic>? ?? const [])
        .map((e) => ResearchCollection.fromDbMap(e as Map<String, dynamic>))
        .toList();
    final insertedColIds = <String>{};
    final remainingCols = List<ResearchCollection>.from(colList);
    while (remainingCols.isNotEmpty) {
      var progressed = false;
      for (var i = 0; i < remainingCols.length;) {
        final c = remainingCols[i];
        if (c.parentId == null || insertedColIds.contains(c.parentId)) {
          await repository.upsertCollection(c);
          insertedColIds.add(c.id);
          remainingCols.removeAt(i);
          progressed = true;
        } else {
          i++;
        }
      }
      if (!progressed) {
        for (final c in remainingCols) {
          await repository.upsertCollection(c.copyWith(clearParent: true));
        }
        break;
      }
    }

    // 2. Tags
    final tagList = (data['tags'] as List<dynamic>? ?? const [])
        .map((e) => ResearchTag.fromDbMap(e as Map<String, dynamic>))
        .toList();
    for (final t in tagList) {
      await repository.upsertTag(t);
    }

    // 3. Smart collections
    for (final raw
        in (data['smart_collections'] as List<dynamic>? ?? const [])) {
      final m = raw as Map<String, dynamic>;
      await repository.saveSmartCollection(
        SmartCollection(
          id: m['id'] as String,
          name: m['name'] as String,
          matchAll: m['match_all'] as bool? ?? true,
          rules: (m['rules'] as List<dynamic>? ?? const [])
              .map(
                (r) => SmartCollectionRule.fromJson(r as Map<String, dynamic>),
              )
              .toList(),
          createdAt:
              DateTime.tryParse(m['created_at'] as String? ?? '') ??
              DateTime.now(),
        ),
      );
    }

    // 4. Papers
    final paperList = (data['papers'] as List<dynamic>? ?? const []);
    for (final raw in paperList) {
      final m = raw as Map<String, dynamic>;
      final pid = m['id'] as String;
      final restoredPath = restoredPdfPaths[pid];
      final paper = Paper.fromDbMap(
        {...m, 'file_path': ?restoredPath},
        collectionIds: (m['collection_ids'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        tagIds: (m['tag_ids'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );
      await repository.upsertPaper(paper);
    }

    // 5. Parsed docs
    for (final raw
        in (data['parsed_documents'] as List<dynamic>? ?? const [])) {
      final m = raw as Map<String, dynamic>;
      final doc = ParsedDocument.fromJsonString(m['structure_json'] as String);
      await repository.saveParsedDocument(doc);
    }

    // 6. Notes, Annotations, Bookmarks, Progress
    final notesList = (data['notes'] as List<dynamic>? ?? const []);
    for (final raw in notesList) {
      await repository.saveNote(
        ResearchNote.fromDbMap(raw as Map<String, dynamic>),
      );
    }
    final annList = (data['annotations'] as List<dynamic>? ?? const []);
    for (final raw in annList) {
      await repository.saveAnnotation(
        PaperAnnotation.fromDbMap(raw as Map<String, dynamic>),
      );
    }
    final bmList = (data['bookmarks'] as List<dynamic>? ?? const []);
    for (final raw in bmList) {
      await repository.saveBookmark(
        PaperBookmark.fromDbMap(raw as Map<String, dynamic>),
      );
    }
    for (final raw
        in (data['reading_progress'] as List<dynamic>? ?? const [])) {
      await repository.saveReadingProgress(
        ReadingProgress.fromDbMap(raw as Map<String, dynamic>),
      );
    }

    // 7. Settings
    if (data['settings'] is Map<String, dynamic>) {
      await repository.saveSettings(
        AppSettings.fromJson(data['settings'] as Map<String, dynamic>),
      );
    }

    return BackupSummary(
      papersCount: paperList.length,
      collectionsCount: colList.length,
      tagsCount: tagList.length,
      notesCount: notesList.length,
      annotationsCount: annList.length,
      bookmarksCount: bmList.length,
      filePath: zipPath,
    );
  }
}
