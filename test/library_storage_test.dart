import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/widgets.dart' as pw;
import 'package:research_reader/backup/backup_service.dart';
import 'package:research_reader/core/models/annotation_model.dart';
import 'package:research_reader/core/models/collection_model.dart';
import 'package:research_reader/core/models/paper.dart';
import 'package:research_reader/core/models/parsed_document.dart';
import 'package:research_reader/core/utils/hash_utils.dart';
import 'package:research_reader/documents/duplicate_detector.dart';
import 'package:research_reader/storage/database_helper.dart';
import 'package:research_reader/storage/repositories/research_repository.dart';

void main() {
  late DatabaseHelper dbHelper;
  late ResearchRepository repo;
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('rr_test_');
    dbHelper = DatabaseHelper(customPath: p.join(tempDir.path, 'test.db'));
    repo = ResearchRepository(dbHelper);
    await dbHelper.database;
  });

  tearDown(() async {
    await dbHelper.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('supports nested collections, multiple collection membership, tags, FTS5 search, notes, bookmarks, and duplicate merge', () async {
    // Generate a real valid PDF file using package:pdf
    final pdfDoc = pw.Document();
    pdfDoc.addPage(
      pw.Page(build: (_) => pw.Text('Quantum Sleep Dynamics in EEG Signals')),
    );
    final pdfFile = File(p.join(tempDir.path, 'quantum_sleep.pdf'));
    await pdfFile.writeAsBytes(await pdfDoc.save());
    final hash = await HashUtils.sha256File(pdfFile);

    // 1. Nested collections: Research -> Sleep Research -> EEG
    final cRoot = ResearchCollection(
      id: 'c_root',
      name: 'Research',
      isGroup: true,
      createdAt: DateTime.now(),
    );
    final cSleep = ResearchCollection(
      id: 'c_sleep',
      name: 'Sleep Research',
      parentId: 'c_root',
      createdAt: DateTime.now(),
    );
    final cEeg = ResearchCollection(
      id: 'c_eeg',
      name: 'EEG',
      parentId: 'c_sleep',
      createdAt: DateTime.now(),
    );
    final cAi = ResearchCollection(
      id: 'c_ai',
      name: 'Artificial Intelligence',
      parentId: 'c_root',
      createdAt: DateTime.now(),
    );
    await repo.upsertCollection(cRoot);
    await repo.upsertCollection(cSleep);
    await repo.upsertCollection(cEeg);
    await repo.upsertCollection(cAi);

    // 2. Tags
    final tThesis = ResearchTag(
      id: 't_thesis',
      name: 'Thesis',
      colorHex: '#7C3AED',
      createdAt: DateTime.now(),
    );
    await repo.upsertTag(tThesis);

    // 3. Paper belonging to MULTIPLE collections without duplicating PDF
    final paper1 = Paper(
      id: 'p_1',
      title: 'Sleep Foundation Models on Multi-Center EEG',
      authors: const ['Utsav Siwakoti', 'Alex Chen'],
      publicationYear: 2026,
      journal: 'Nature Biomedical Engineering',
      doi: '10.1038/s41551-026-0001',
      abstractText:
          'Transformer encoders improve sleep staging generalization.',
      keywords: const ['EEG', 'Sleep Staging', 'Foundation Models'],
      fileName: 'quantum_sleep.pdf',
      filePath: pdfFile.path,
      fileHash: hash,
      pageCount: 12,
      importedAt: DateTime.now(),
      collectionIds: const ['c_eeg', 'c_ai'],
      tagIds: const ['t_thesis'],
    );
    await repo.upsertPaper(paper1);

    final loaded = await repo.getPaperById('p_1');
    expect(loaded, isNotNull);
    expect(loaded!.collectionIds, containsAll(['c_eeg', 'c_ai']));
    expect(loaded.tagIds, contains('t_thesis'));

    // 4. Duplicate detection (hash, DOI, normalized title)
    const dupDetector = DuplicateDetector();
    final byHash = dupDetector.findDuplicate(
      existingPapers: [loaded],
      fileHash: hash,
    );
    expect(byHash?.reason, DuplicateMatchReason.fileHash);

    final byDoi = dupDetector.findDuplicate(
      existingPapers: [loaded],
      fileHash: 'different_hash',
      doi: '10.1038/S41551-026-0001',
    );
    expect(byDoi?.reason, DuplicateMatchReason.doi);

    // 5. Save parsed doc, note, bookmark, annotation & verify SQLite FTS5 search
    await repo.saveParsedDocument(
      ParsedDocument(
        paperId: 'p_1',
        detectedTitle: paper1.title,
        detectedAuthors: paper1.authors,
        sections: const [],
        blocks: const [
          DocumentBlock(
            id: 'b0',
            index: 0,
            type: DocumentBlockType.bodyParagraph,
            rawText: 'Polysomnography spindle density correlates with memory.',
            cleanText:
                'Polysomnography spindle density correlates with memory.',
            pageNumber: 1,
          ),
        ],
        pageCount: 12,
        parsedAt: DateTime.now(),
      ),
    );

    final now = DateTime.now();
    await repo.saveNote(
      ResearchNote(
        id: 'n_1',
        paperId: 'p_1',
        title: 'Key Idea',
        content: 'Compare spindle frequencies against baseline CNN.',
        createdAt: now,
        updatedAt: now,
      ),
    );
    await repo.saveBookmark(
      PaperBookmark(
        id: 'bm_1',
        paperId: 'p_1',
        pageNumber: 5,
        label: 'Results Table',
        createdAt: now,
      ),
    );
    await repo.saveAnnotation(
      PaperAnnotation(
        id: 'ann_1',
        paperId: 'p_1',
        pageNumber: 3,
        type: AnnotationType.highlight,
        selectedText:
            'Transformer encoders improve sleep staging generalization.',
        createdAt: now,
      ),
    );

    final ftsBodyHits = await repo.searchPaperIds('Polysomnography');
    expect(ftsBodyHits, contains('p_1'));

    final ftsNoteHits = await repo.searchPaperIds('spindle frequencies');
    expect(ftsNoteHits, contains('p_1'));

    // 6. Safe duplicate merge preserves notes & collections
    final dupPaper = paper1.copyWith(
      id: 'p_dup',
      fileHash: 'other_hash',
      collectionIds: const ['c_sleep'],
    );
    await repo.upsertPaper(dupPaper);
    await repo.saveNote(
      ResearchNote(
        id: 'n_dup',
        paperId: 'p_dup',
        title: 'Merged Note',
        content: 'Preserved during merge',
        createdAt: now,
        updatedAt: now,
      ),
    );
    await repo.mergeDuplicatePapers(
      primaryPaperId: 'p_1',
      duplicatePaperId: 'p_dup',
    );
    final mergedPaper = await repo.getPaperById('p_1');
    final mergedNotes = await repo.getNotes('p_1');
    expect(await repo.getPaperById('p_dup'), isNull);
    expect(mergedPaper!.collectionIds, contains('c_sleep'));
    expect(mergedNotes.length, 2);

    // 7. Full ZIP Backup & Restore round-trip into a brand-new database
    final backupPath = p.join(tempDir.path, 'library_backup.zip');
    final backupService = BackupService(
      repo,
      customPdfRestoreDir: p.join(tempDir.path, 'restored_pdfs'),
    );
    final exported = await backupService.exportBackup(
      destinationZipPath: backupPath,
      includePdfFiles: true,
    );
    expect(exported.papersCount, 1);
    expect(exported.notesCount, 2);
    expect(File(backupPath).existsSync(), isTrue);

    final db2 = DatabaseHelper(customPath: p.join(tempDir.path, 'restored.db'));
    final repo2 = ResearchRepository(db2);
    final restoreService = BackupService(
      repo2,
      customPdfRestoreDir: p.join(tempDir.path, 'restored_pdfs'),
    );
    final restored = await restoreService.restoreBackup(backupPath);
    expect(restored.papersCount, 1);
    expect(restored.collectionsCount, 4);
    expect(restored.notesCount, 2);
    expect(restored.bookmarksCount, 1);
    expect(restored.annotationsCount, 1);
    final restoredPaper = await repo2.getPaperById('p_1');
    expect(restoredPaper, isNotNull);
    expect(File(restoredPaper!.filePath).existsSync(), isTrue);
    await db2.close();
  });
}
