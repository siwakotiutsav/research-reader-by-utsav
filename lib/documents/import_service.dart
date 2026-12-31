import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:uuid/uuid.dart';

import '../core/models/paper.dart';
import '../core/models/parsed_document.dart';
import '../core/utils/hash_utils.dart';
import '../document_parser/layout_models.dart';
import '../document_parser/pdf_layout_extractor.dart';
import '../document_parser/scientific_document_parser.dart';
import '../storage/repositories/research_repository.dart';
import 'duplicate_detector.dart';

class ImportProgress {
  const ImportProgress({
    required this.currentIndex,
    required this.totalCount,
    required this.currentFileName,
    required this.stage,
  });

  final int currentIndex;
  final int totalCount;
  final String currentFileName;
  final String stage;

  double get fraction =>
      totalCount == 0 ? 0.0 : (currentIndex / totalCount).clamp(0.0, 1.0);
}

class ImportFileOutcome {
  const ImportFileOutcome({
    required this.sourcePath,
    this.importedPaper,
    this.duplicate,
    this.error,
    this.wasCancelled = false,
  });

  final String sourcePath;
  final Paper? importedPaper;
  final DuplicateCandidate? duplicate;
  final String? error;
  final bool wasCancelled;

  bool get isSuccess => importedPaper != null && error == null;
}

/// Handles real PDF file validation, deduplicated local library storage,
/// structured scientific parsing, metadata extraction, and cancellation.
class DocumentImportService {
  DocumentImportService({
    required this.repository,
    this.layoutExtractor = const PdfLayoutExtractor(),
    this.parser = const ScientificDocumentParser(),
    this.duplicateDetector = const DuplicateDetector(),
    this.customLibraryDir,
  });

  final ResearchRepository repository;
  final PdfLayoutExtractor layoutExtractor;
  final ScientificDocumentParser parser;
  final DuplicateDetector duplicateDetector;
  final String? customLibraryDir;

  final _uuid = const Uuid();
  bool _cancelRequested = false;

  void cancelOngoingImport() {
    _cancelRequested = true;
  }

  Future<Directory> _getLibraryPdfDir() async {
    final base =
        customLibraryDir ??
        p.join((await getApplicationSupportDirectory()).path, 'library_pdfs');
    final dir = Directory(base);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Validates that [file] is non-empty and begins with a valid `%PDF-` header.
  Future<bool> isValidPdfFile(File file) async {
    if (!await file.exists()) return false;
    final len = await file.length();
    if (len < 16) return false;
    final raf = await file.open();
    try {
      final header = await raf.read(1024);
      final headerStr = String.fromCharCodes(header);
      return headerStr.contains('%PDF-');
    } finally {
      await raf.close();
    }
  }

  Future<List<ImportFileOutcome>> importFiles(
    List<String> filePaths, {
    String? targetCollectionId,
    bool allowDuplicates = false,
    PdfPasswordProvider? passwordProvider,
    void Function(ImportProgress progress)? onProgress,
    void Function(Paper quickPaper, ParsedDocument pageOneDoc)? onPageOneReady,
  }) async {
    _cancelRequested = false;
    final outcomes = <ImportFileOutcome>[];
    final existingPapers = await repository.getAllPapers(includeTrashed: false);

    for (var i = 0; i < filePaths.length; i++) {
      if (_cancelRequested) {
        outcomes.add(
          ImportFileOutcome(sourcePath: filePaths[i], wasCancelled: true),
        );
        continue;
      }

      final path = filePaths[i];
      final fileName = p.basename(path);
      onProgress?.call(
        ImportProgress(
          currentIndex: i,
          totalCount: filePaths.length,
          currentFileName: fileName,
          stage: 'Validating PDF...',
        ),
      );

      final outcome = await _importSingleFile(
        sourcePath: path,
        existingPapers: existingPapers,
        targetCollectionId: targetCollectionId,
        allowDuplicates: allowDuplicates,
        passwordProvider: passwordProvider,
        onPageOneReady: onPageOneReady,
        onStage: (stage) => onProgress?.call(
          ImportProgress(
            currentIndex: i,
            totalCount: filePaths.length,
            currentFileName: fileName,
            stage: stage,
          ),
        ),
      );

      outcomes.add(outcome);
      if (outcome.importedPaper != null) {
        existingPapers.add(outcome.importedPaper!);
      }
    }

    onProgress?.call(
      ImportProgress(
        currentIndex: filePaths.length,
        totalCount: filePaths.length,
        currentFileName: '',
        stage: 'Complete',
      ),
    );
    return outcomes;
  }

  Future<List<String>> collectPdfsFromFolder(String folderPath) async {
    final dir = Directory(folderPath);
    if (!await dir.exists()) return const [];
    final paths = <String>[];
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File && p.extension(entity.path).toLowerCase() == '.pdf') {
        paths.add(entity.path);
      }
    }
    paths.sort();
    return paths;
  }

  Future<ImportFileOutcome> _importSingleFile({
    required String sourcePath,
    required List<Paper> existingPapers,
    String? targetCollectionId,
    required bool allowDuplicates,
    PdfPasswordProvider? passwordProvider,
    void Function(Paper quickPaper, ParsedDocument pageOneDoc)? onPageOneReady,
    required void Function(String stage) onStage,
  }) async {
    try {
      final sourceFile = File(sourcePath);
      if (!await sourceFile.exists()) {
        return ImportFileOutcome(
          sourcePath: sourcePath,
          error: 'File does not exist.',
        );
      }
      if (!await isValidPdfFile(sourceFile)) {
        return ImportFileOutcome(
          sourcePath: sourcePath,
          error: 'Not a valid or readable PDF file (missing %PDF header).',
        );
      }

      final fileHash = await HashUtils.sha256File(sourceFile);
      final fileSize = await sourceFile.length();
      final originalName = p.basename(sourcePath);

      if (!allowDuplicates) {
        final hashDup = duplicateDetector.findDuplicate(
          existingPapers: existingPapers,
          fileHash: fileHash,
        );
        if (hashDup != null) {
          // If importing into a specific collection, just link the existing paper
          // without duplicating the PDF on disk!
          if (targetCollectionId != null) {
            await repository.addPaperToCollection(
              hashDup.existingPaper.id,
              targetCollectionId,
            );
          }
          return ImportFileOutcome(sourcePath: sourcePath, duplicate: hashDup);
        }
      }

      // Preserve original PDF cleanly inside library directory without duplicates
      final libDir = await _getLibraryPdfDir();
      final sanitized = originalName.replaceAll(
        RegExp(r'[^A-Za-z0-9._\- ]'),
        '_',
      );
      final destFile = File(
        p.join(libDir.path, '${fileHash.substring(0, 12)}_$sanitized'),
      );
      if (!await destFile.exists()) {
        await sourceFile.copy(destFile.path);
      }

      final paperId = _uuid.v4();
      final fallbackTitle = p
          .basenameWithoutExtension(originalName)
          .replaceAll(RegExp(r'[_\-]+'), ' ')
          .trim();

      onStage('Extracting scientific layout & sections...');
      ParsedDocument? parsed;
      String? parseWarning;
      var fullParseComplete = false;
      try {
        final layout = await layoutExtractor.extractFromFile(
          destFile.path,
          passwordProvider: passwordProvider,
          isCancelled: () => _cancelRequested,
          onPageOneReady: onPageOneReady != null
              ? (pageOne, totalPages) {
                  // Fire-and-forget Page-1 parse so Chunk 0 & Chunk 1 start
                  // synthesizing immediately while pages 2..N finish parsing.
                  unawaited(() async {
                    try {
                      final quickDoc = await parser.parseInBackground(
                        paperId: paperId,
                        layout: ExtractedDocumentLayout(pages: [pageOne]),
                        fallbackTitle: fallbackTitle,
                      );
                      if (fullParseComplete || _cancelRequested) return;
                      final quickPaper = Paper(
                        id: paperId,
                        title: quickDoc.detectedTitle.isNotEmpty
                            ? quickDoc.detectedTitle
                            : fallbackTitle,
                        authors: quickDoc.detectedAuthors,
                        publicationYear: quickDoc.detectedYear,
                        journal: quickDoc.detectedJournal,
                        doi: quickDoc.detectedDoi,
                        abstractText: quickDoc.detectedAbstract,
                        keywords: quickDoc.detectedKeywords,
                        fileName: originalName,
                        filePath: destFile.path,
                        fileHash: fileHash,
                        fileSizeBytes: fileSize,
                        pageCount: totalPages,
                        importedAt: DateTime.now(),
                        isParsed: true,
                        isScanned: quickDoc.isScanned,
                        collectionIds: targetCollectionId != null
                            ? [targetCollectionId]
                            : const [],
                      );
                      onPageOneReady(quickPaper, quickDoc);
                    } catch (_) {}
                  }());
                }
              : null,
        );
        parsed = await parser.parseInBackground(
          paperId: paperId,
          layout: layout,
          fallbackTitle: fallbackTitle,
        );
        fullParseComplete = true;
      } catch (e) {
        if (_cancelRequested) {
          return ImportFileOutcome(sourcePath: sourcePath, wasCancelled: true);
        }
        parseWarning = e.toString();
      }

      if (!allowDuplicates && parsed != null) {
        final metaDup = duplicateDetector.findDuplicate(
          existingPapers: existingPapers,
          fileHash: '',
          doi: parsed.detectedDoi,
          title: parsed.detectedTitle,
          authors: parsed.detectedAuthors,
          publicationYear: parsed.detectedYear,
        );
        if (metaDup != null) {
          return ImportFileOutcome(sourcePath: sourcePath, duplicate: metaDup);
        }
      }

      final paper = Paper(
        id: paperId,
        title: (parsed != null && parsed.detectedTitle.isNotEmpty)
            ? parsed.detectedTitle
            : fallbackTitle,
        authors: parsed?.detectedAuthors ?? const [],
        publicationYear: parsed?.detectedYear,
        journal: parsed?.detectedJournal ?? '',
        doi: parsed?.detectedDoi ?? '',
        abstractText: parsed?.detectedAbstract ?? '',
        keywords: parsed?.detectedKeywords ?? const [],
        fileName: originalName,
        filePath: destFile.path,
        fileHash: fileHash,
        fileSizeBytes: fileSize,
        pageCount: parsed?.pageCount ?? 0,
        importedAt: DateTime.now(),
        isParsed: parsed != null,
        isScanned: parsed?.isScanned ?? false,
        collectionIds: targetCollectionId != null
            ? [targetCollectionId]
            : const [],
      );

      onStage('Saving to research library...');
      await repository.upsertPaper(paper);
      if (parsed != null) {
        await repository.saveParsedDocument(parsed);
      }

      return ImportFileOutcome(
        sourcePath: sourcePath,
        importedPaper: paper,
        error: parseWarning != null && parsed == null
            ? 'Imported PDF, but text extraction failed: $parseWarning'
            : null,
      );
    } catch (e) {
      return ImportFileOutcome(
        sourcePath: sourcePath,
        error: 'Failed to import PDF: $e',
      );
    }
  }
}
