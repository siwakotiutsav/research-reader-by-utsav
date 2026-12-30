import 'dart:async';

import '../documents/watch_folders.dart';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../core/models/annotation_model.dart';
import '../core/models/app_settings.dart';
import '../core/models/collection_model.dart';
import '../core/models/paper.dart';
import '../core/models/parsed_document.dart';
import '../documents/import_service.dart';
import '../storage/repositories/research_repository.dart';

enum LibraryFilterType {
  allLibrary,
  recentlyAdded,
  recentlyOpened,
  currentlyReading,
  completed,
  unread,
  favorites,
  trash,
  collection,
  tag,
  smartCollection,
}

enum PaperSortField {
  importedAtDesc,
  titleAsc,
  yearDesc,
  progressDesc,
  lastOpenedDesc,
}

class LibraryController extends ChangeNotifier {
  LibraryController({required this.repository, required this.importService});

  final ResearchRepository repository;
  final DocumentImportService importService;
  final _uuid = const Uuid();

  late final watches = WatchFolders(repository);
  Map<String, String> workflow = {};
  String? workflowFilter;
  final categoryFilters = <String>{};
  bool scanning = false;
  String scanMessage = 'Rescan watch folders';
  List<String> roots = [];
  Timer? _timer;
  bool _closed = false;
  @override
  void dispose() {
    _closed = true;
    _timer?.cancel();
    super.dispose();
  }

  String statusOf(Paper paper) => workflow[paper.id] ?? 'Inbox';
  void filterWorkflow(String? name) {
    workflowFilter = name;
    notifyListeners();
  }

  void filterCategory(String id) {
    if (!categoryFilters.remove(id)) {
      categoryFilters.add(id);
    }
    notifyListeners();
  }

  Future<void> setWorkflow(String id, String label) async {
    await watches.setStatus(id, label);
    workflow[id] = label;
    notifyListeners();
  }

  Future<void> scanFolders() async {
    if (scanning || _closed) return;
    scanning = true;
    notifyListeners();
    try {
      roots = await watches.roots();
      final report = await watches.scan();
      scanMessage = report.errors > 0
          ? '${report.errors} unavailable'
          : 'Rescan · ${report.changed} updated';
      if (report.changed > 0 && !_closed) {
        await reloadAll();
        if (_closed) return;
      }
    } catch (_) {
      scanMessage = 'Folder unavailable';
    } finally {
      scanning = false;
      if (!_closed) {
        notifyListeners();
      }
    }
  }

  List<Paper> _papers = [];
  List<ResearchCollection> _collections = [];
  List<ResearchTag> _tags = [];
  List<SmartCollection> _smartCollections = [];
  AppSettings _settings = const AppSettings();

  LibraryFilterType _filterType = LibraryFilterType.allLibrary;
  String? _activeCollectionId;
  String? _activeTagId;
  String? _activeSmartCollectionId;
  String _searchQuery = '';
  Set<String>? _ftsMatchedIds;
  PaperSortField _sortField = PaperSortField.importedAtDesc;
  bool _isGridView = false;
  String? _selectedPaperId;
  final Set<String> _bulkSelectedIds = {};
  bool _isLoading = true;
  ImportProgress? _activeImportProgress;

  List<Paper> get allPapers => _papers;
  List<ResearchCollection> get collections => _collections;
  List<ResearchTag> get tags => _tags;
  List<SmartCollection> get smartCollections => _smartCollections;
  AppSettings get settings => _settings;
  LibraryFilterType get filterType => _filterType;
  String? get activeCollectionId => _activeCollectionId;
  String? get activeTagId => _activeTagId;
  String? get activeSmartCollectionId => _activeSmartCollectionId;
  String get searchQuery => _searchQuery;
  PaperSortField get sortField => _sortField;
  bool get isGridView => _isGridView;
  String? get selectedPaperId => _selectedPaperId;
  Set<String> get bulkSelectedIds => Set.unmodifiable(_bulkSelectedIds);
  bool get isLoading => _isLoading;
  ImportProgress? get activeImportProgress => _activeImportProgress;

  Paper? get selectedPaper {
    if (_selectedPaperId == null) return null;
    for (final p in _papers) {
      if (p.id == _selectedPaperId) return p;
    }
    return null;
  }

  Future<void> initialize({bool startWatching = true}) async {
    _isLoading = true;
    notifyListeners();

    await reloadAll();

    // Seed useful default tags on brand-new database (never creates fake papers!)
    if (_tags.isEmpty) {
      const defaults = [
        ('Important', '#DC2626'),
        ('To Read', '#2563EB'),
        ('Currently Reading', '#D97706'),
        ('Completed', '#059669'),
        ('Thesis', '#7C3AED'),
        ('Research Idea', '#0F766E'),
        ('Review', '#DB2777'),
        ('Reference', '#475569'),
      ];
      for (final (name, color) in defaults) {
        if (_closed) return;
        await repository.upsertTag(
          ResearchTag(
            id: _uuid.v4(),
            name: name,
            colorHex: color,
            createdAt: DateTime.now(),
          ),
        );
      }
      _tags = await repository.getAllTags();
    }

    if (_selectedPaperId == null && _papers.isNotEmpty) {
      final active = _papers.where((p) => !p.isTrashed).toList();
      if (active.isNotEmpty) {
        _selectedPaperId = _settings.lastOpenedPaperId ?? active.first.id;
      }
    }

    if (_closed) return;
    if (startWatching) {
      await watches.detect();
      if (_closed) return;
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(minutes: 5), (_) => scanFolders());
      unawaited(scanFolders());
    }
    _isLoading = false;
    notifyListeners();
  }

  Future<void> reloadAll() async {
    workflow = await watches.labels();
    if (_closed) return;
    _papers = await repository.getAllPapers(includeTrashed: true);
    _collections = await repository.getAllCollections();
    _tags = await repository.getAllTags();
    _smartCollections = await repository.getSmartCollections();
    _settings = await repository.loadSettings();
    categoryFilters.removeWhere((id) => !_tags.any((t) => t.id == id));
    if (!_closed) {
      notifyListeners();
    }
  }

  /// Returns filtered and sorted papers for the active navigation panel selection.
  List<Paper> get visiblePapers {
    Iterable<Paper> list = _papers;

    if (_filterType == LibraryFilterType.trash) {
      list = list.where((p) => p.isTrashed);
    } else {
      list = list.where((p) => !p.isTrashed);
    }

    switch (_filterType) {
      case LibraryFilterType.allLibrary:
        break;
      case LibraryFilterType.recentlyAdded:
        final cutoff = DateTime.now().subtract(const Duration(days: 14));
        list = list.where((p) => p.importedAt.isAfter(cutoff));
      case LibraryFilterType.recentlyOpened:
        list = list.where((p) => p.lastOpenedAt != null);
      case LibraryFilterType.currentlyReading:
        list = list.where((p) => p.readingStatus == ReadingStatus.reading);
      case LibraryFilterType.completed:
        list = list.where((p) => p.readingStatus == ReadingStatus.completed);
      case LibraryFilterType.unread:
        list = list.where((p) => p.readingStatus == ReadingStatus.unread);
      case LibraryFilterType.favorites:
        list = list.where((p) => p.isFavorite);
      case LibraryFilterType.trash:
        break;
      case LibraryFilterType.collection:
        if (_activeCollectionId != null) {
          final subtreeIds = _collectDescendantCollectionIds(
            _activeCollectionId!,
          );
          list = list.where(
            (p) => p.collectionIds.any((cid) => subtreeIds.contains(cid)),
          );
        }
      case LibraryFilterType.tag:
        if (_activeTagId != null) {
          list = list.where((p) => p.tagIds.contains(_activeTagId));
        }
      case LibraryFilterType.smartCollection:
        final smart = _smartCollections
            .where((s) => s.id == _activeSmartCollectionId)
            .firstOrNull;
        if (smart != null) {
          list = list.where((p) => _matchesSmartCollection(p, smart));
        }
    }

    list = list.where(
      (p) =>
          (workflowFilter == null || statusOf(p) == workflowFilter) &&
          categoryFilters.every(p.tagIds.contains),
    );
    // Apply search query (SQLite FTS5 + metadata/tag matching)
    if (_searchQuery.trim().isNotEmpty) {
      final q = _searchQuery.trim().toLowerCase();
      final matchingTagIds = _tags
          .where((t) => t.name.toLowerCase().contains(q))
          .map((t) => t.id)
          .toSet();
      list = list.where((p) {
        if (_ftsMatchedIds != null && _ftsMatchedIds!.contains(p.id)) {
          return true;
        }
        return p.title.toLowerCase().contains(q) ||
            p.authorsDisplay.toLowerCase().contains(q) ||
            p.abstractText.toLowerCase().contains(q) ||
            p.journal.toLowerCase().contains(q) ||
            p.doi.toLowerCase().contains(q) ||
            (p.publicationYear?.toString().contains(q) ?? false) ||
            p.keywords.any((k) => k.toLowerCase().contains(q)) ||
            p.tagIds.any(matchingTagIds.contains);
      });
    }

    final sorted = list.toList();
    sorted.sort((a, b) {
      switch (_sortField) {
        case PaperSortField.importedAtDesc:
          return b.importedAt.compareTo(a.importedAt);
        case PaperSortField.titleAsc:
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case PaperSortField.yearDesc:
          return (b.publicationYear ?? 0).compareTo(a.publicationYear ?? 0);
        case PaperSortField.progressDesc:
          return b.progressFraction.compareTo(a.progressFraction);
        case PaperSortField.lastOpenedDesc:
          final aTime =
              a.lastOpenedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final bTime =
              b.lastOpenedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          return bTime.compareTo(aTime);
      }
    });
    return sorted;
  }

  Set<String> _collectDescendantCollectionIds(String rootId) {
    final result = <String>{rootId};
    var added = true;
    while (added) {
      added = false;
      for (final c in _collections) {
        if (c.parentId != null &&
            result.contains(c.parentId) &&
            !result.contains(c.id)) {
          result.add(c.id);
          added = true;
        }
      }
    }
    return result;
  }

  bool _matchesSmartCollection(Paper paper, SmartCollection smart) {
    if (smart.rules.isEmpty) return true;
    bool evalRule(SmartCollectionRule r) {
      final v = r.value.trim().toLowerCase();
      switch (r.field) {
        case 'title':
          return paper.title.toLowerCase().contains(v);
        case 'author':
          return paper.authorsDisplay.toLowerCase().contains(v);
        case 'journal':
          return paper.journal.toLowerCase().contains(v);
        case 'keyword':
          return paper.keywords.any((k) => k.toLowerCase().contains(v)) ||
              paper.abstractText.toLowerCase().contains(v);
        case 'status':
          return paper.readingStatus.name.toLowerCase() == v;
        case 'year':
          final target = int.tryParse(v);
          if (target == null || paper.publicationYear == null) return false;
          if (r.operatorName == 'gte') return paper.publicationYear! >= target;
          if (r.operatorName == 'lte') return paper.publicationYear! <= target;
          return paper.publicationYear == target;
        case 'tag':
          final matchedTagIds = _tags
              .where((t) => t.name.toLowerCase().contains(v))
              .map((t) => t.id)
              .toSet();
          return paper.tagIds.any(matchedTagIds.contains);
        default:
          return true;
      }
    }

    return smart.matchAll
        ? smart.rules.every(evalRule)
        : smart.rules.any(evalRule);
  }

  // Navigation & Filtering
  void setFilter(
    LibraryFilterType type, {
    String? collectionId,
    String? tagId,
    String? smartCollectionId,
  }) {
    _filterType = type;
    _activeCollectionId = collectionId;
    _activeTagId = tagId;
    _activeSmartCollectionId = smartCollectionId;
    notifyListeners();
  }

  Future<void> setSearchQuery(String query) async {
    _searchQuery = query;
    if (query.trim().isEmpty) {
      _ftsMatchedIds = null;
    } else {
      _ftsMatchedIds = await repository.searchPaperIds(query);
    }
    notifyListeners();
  }

  void setSortField(PaperSortField field) {
    _sortField = field;
    notifyListeners();
  }

  void toggleViewMode() {
    _isGridView = !_isGridView;
    notifyListeners();
  }

  void selectPaper(String? paperId) {
    _selectedPaperId = paperId;
    notifyListeners();
  }

  void toggleBulkSelection(String paperId) {
    if (_bulkSelectedIds.contains(paperId)) {
      _bulkSelectedIds.remove(paperId);
    } else {
      _bulkSelectedIds.add(paperId);
    }
    notifyListeners();
  }

  void clearBulkSelection() {
    _bulkSelectedIds.clear();
    notifyListeners();
  }

  // Paper actions
  Future<List<ImportFileOutcome>> importPdfPaths(
    List<String> paths, {
    bool allowDuplicates = false,
    void Function(Paper quickPaper, ParsedDocument pageOneDoc)? onPageOneReady,
  }) async {
    final targetCol = _filterType == LibraryFilterType.collection
        ? _activeCollectionId
        : null;
    final outcomes = await importService.importFiles(
      paths,
      targetCollectionId: targetCol,
      allowDuplicates: allowDuplicates,
      onPageOneReady: onPageOneReady,
      onProgress: (p) {
        _activeImportProgress = p;
        notifyListeners();
      },
    );
    _activeImportProgress = null;
    await reloadAll();
    final firstSuccess = outcomes
        .where((o) => o.importedPaper != null)
        .firstOrNull;
    if (firstSuccess != null) {
      _selectedPaperId = firstSuccess.importedPaper!.id;
    }
    notifyListeners();
    return outcomes;
  }

  void cancelImport() {
    importService.cancelOngoingImport();
  }

  Future<void> toggleFavorite(Paper paper) async {
    await repository.updatePaperMetadata(
      paper.copyWith(isFavorite: !paper.isFavorite),
    );
    await reloadAll();
  }

  Future<void> setReadingStatus(Paper paper, ReadingStatus status) async {
    final frac = status == ReadingStatus.completed
        ? 1.0
        : (status == ReadingStatus.unread ? 0.0 : paper.progressFraction);
    await repository.updatePaperMetadata(
      paper.copyWith(readingStatus: status, progressFraction: frac),
    );
    await reloadAll();
  }

  Future<void> movePaperToTrash(Paper paper, {bool restore = false}) async {
    await repository.updatePaperMetadata(paper.copyWith(isTrashed: !restore));
    await reloadAll();
  }

  Future<void> deletePaperPermanently(Paper paper) async {
    await repository.deletePaperPermanently(paper.id);
    if (_selectedPaperId == paper.id) _selectedPaperId = null;
    await reloadAll();
  }

  Future<void> updatePaper(Paper updated) async {
    await repository.updatePaperMetadata(updated);
    await reloadAll();
  }

  Future<void> mergeDuplicates(String primaryId, String duplicateId) async {
    await repository.mergeDuplicatePapers(
      primaryPaperId: primaryId,
      duplicatePaperId: duplicateId,
    );
    await reloadAll();
  }

  // Collections
  Future<ResearchCollection> createCollection({
    required String name,
    String? parentId,
    bool isGroup = false,
    String colorHex = '#475569',
  }) async {
    final col = ResearchCollection(
      id: _uuid.v4(),
      name: name.trim(),
      parentId: parentId,
      isGroup: isGroup,
      colorHex: colorHex,
      createdAt: DateTime.now(),
    );
    await repository.upsertCollection(col);
    await reloadAll();
    return col;
  }

  Future<void> renameCollection(ResearchCollection col, String newName) async {
    await repository.upsertCollection(col.copyWith(name: newName.trim()));
    await reloadAll();
  }

  Future<void> deleteCollection(String collectionId) async {
    await repository.deleteCollection(collectionId);
    if (_activeCollectionId == collectionId) {
      _filterType = LibraryFilterType.allLibrary;
      _activeCollectionId = null;
    }
    await reloadAll();
  }

  Future<void> assignPaperToCollection(
    String paperId,
    String collectionId,
  ) async {
    await repository.addPaperToCollection(paperId, collectionId);
    await reloadAll();
  }

  Future<void> removePaperFromCollection(
    String paperId,
    String collectionId,
  ) async {
    await repository.removePaperFromCollection(paperId, collectionId);
    await reloadAll();
  }

  // Tags
  Future<ResearchTag> createTag(String name, String colorHex) async {
    final tag = ResearchTag(
      id: _uuid.v4(),
      name: name.trim(),
      colorHex: colorHex,
      createdAt: DateTime.now(),
    );
    await repository.upsertTag(tag);
    await reloadAll();
    return tag;
  }

  Future<void> updateTag(ResearchTag tag) async {
    await repository.upsertTag(tag);
    await reloadAll();
  }

  Future<void> deleteTag(String tagId) async {
    await repository.deleteTag(tagId);
    if (_activeTagId == tagId) {
      _filterType = LibraryFilterType.allLibrary;
      _activeTagId = null;
    }
    await reloadAll();
  }

  Future<void> togglePaperTag(
    String paperId,
    String tagId,
    bool currentlyHas,
  ) async {
    if (currentlyHas) {
      await repository.removeTagFromPaper(paperId, tagId);
    } else {
      await repository.assignTagToPaper(paperId, tagId);
    }
    await reloadAll();
  }

  Future<void> bulkAssignTagToSelected(String tagId) async {
    if (_bulkSelectedIds.isEmpty) return;
    await repository.bulkAssignTag(_bulkSelectedIds.toList(), tagId);
    _bulkSelectedIds.clear();
    await reloadAll();
  }

  // Smart collections
  Future<void> createSmartCollection(SmartCollection smart) async {
    await repository.saveSmartCollection(smart);
    await reloadAll();
  }

  Future<void> deleteSmartCollection(String id) async {
    await repository.deleteSmartCollection(id);
    if (_activeSmartCollectionId == id) {
      _filterType = LibraryFilterType.allLibrary;
      _activeSmartCollectionId = null;
    }
    await reloadAll();
  }

  // Settings
  Future<void> updateSettings(AppSettings newSettings) async {
    _settings = newSettings;
    await repository.saveSettings(newSettings);
    notifyListeners();
  }

  // Parsed document cache & notes/bookmarks helpers
  Future<ParsedDocument?> loadParsedDocument(String paperId) =>
      repository.getParsedDocument(paperId);

  Future<void> saveParsedDocumentEdits(ParsedDocument doc) async {
    final paper = await repository.getPaperById(doc.paperId);
    if (paper != null && !paper.isParsed && paper.pageCount == 0) {
      await repository.updatePaperMetadata(
        paper.copyWith(
          title: doc.detectedTitle.isEmpty ? paper.title : doc.detectedTitle,
          authors: doc.detectedAuthors,
          publicationYear: doc.detectedYear,
          doi: doc.detectedDoi,
          abstractText: doc.detectedAbstract,
          keywords: doc.detectedKeywords,
        ),
      );
    }
    await repository.saveParsedDocument(doc);
    await reloadAll();
  }

  Future<List<ResearchNote>> loadNotes(String paperId) =>
      repository.getNotes(paperId);

  Future<void> saveNote(ResearchNote note) async {
    await repository.saveNote(note);
    notifyListeners();
  }

  Future<void> deleteNote(String noteId, String paperId) async {
    await repository.deleteNote(noteId, paperId);
    notifyListeners();
  }

  Future<List<PaperAnnotation>> loadAnnotations(String paperId) =>
      repository.getAnnotations(paperId);

  Future<void> saveAnnotation(PaperAnnotation annotation) async {
    await repository.saveAnnotation(annotation);
    notifyListeners();
  }

  Future<void> deleteAnnotation(String annotationId) async {
    await repository.deleteAnnotation(annotationId);
    notifyListeners();
  }

  Future<List<PaperBookmark>> loadBookmarks(String paperId) =>
      repository.getBookmarks(paperId);

  Future<void> saveBookmark(PaperBookmark bookmark) async {
    await repository.saveBookmark(bookmark);
    notifyListeners();
  }

  Future<void> deleteBookmark(String bookmarkId) async {
    await repository.deleteBookmark(bookmarkId);
    notifyListeners();
  }

  int countPapersInCollection(String collectionId) {
    final ids = _collectDescendantCollectionIds(collectionId);
    return _papers
        .where((p) => !p.isTrashed && p.collectionIds.any(ids.contains))
        .length;
  }

  int countPapersWithTag(String tagId) {
    return _papers
        .where((p) => !p.isTrashed && p.tagIds.contains(tagId))
        .length;
  }
}
