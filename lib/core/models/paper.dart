enum ReadingStatus { unread, reading, completed }

class Paper {
  const Paper({
    required this.id,
    required this.title,
    this.authors = const [],
    this.publicationYear,
    this.journal = '',
    this.doi = '',
    this.abstractText = '',
    this.keywords = const [],
    required this.fileName,
    required this.filePath,
    required this.fileHash,
    this.fileSizeBytes = 0,
    this.pageCount = 0,
    required this.importedAt,
    this.lastOpenedAt,
    this.readingStatus = ReadingStatus.unread,
    this.isFavorite = false,
    this.isTrashed = false,
    this.isParsed = false,
    this.isScanned = false,
    this.progressFraction = 0.0,
    this.collectionIds = const [],
    this.tagIds = const [],
  });

  final String id;
  final String title;
  final List<String> authors;
  final int? publicationYear;
  final String journal;
  final String doi;
  final String abstractText;
  final List<String> keywords;
  final String fileName;
  final String filePath;
  final String fileHash;
  final int fileSizeBytes;
  final int pageCount;
  final DateTime importedAt;
  final DateTime? lastOpenedAt;
  final ReadingStatus readingStatus;
  final bool isFavorite;
  final bool isTrashed;
  final bool isParsed;
  final bool isScanned;
  final double progressFraction;
  final List<String> collectionIds;
  final List<String> tagIds;

  String get authorsDisplay =>
      authors.isEmpty ? 'Unknown authors' : authors.join(', ');

  String get shortCitation {
    final firstAuthor = authors.isNotEmpty
        ? authors.first.split(' ').last
        : 'Unknown';
    final etAl = authors.length > 1 ? ' et al.' : '';
    final year = publicationYear != null ? ' ($publicationYear)' : '';
    return '$firstAuthor$etAl$year';
  }

  Paper copyWith({
    String? id,
    String? title,
    List<String>? authors,
    int? publicationYear,
    bool clearPublicationYear = false,
    String? journal,
    String? doi,
    String? abstractText,
    List<String>? keywords,
    String? fileName,
    String? filePath,
    String? fileHash,
    int? fileSizeBytes,
    int? pageCount,
    DateTime? importedAt,
    DateTime? lastOpenedAt,
    ReadingStatus? readingStatus,
    bool? isFavorite,
    bool? isTrashed,
    bool? isParsed,
    bool? isScanned,
    double? progressFraction,
    List<String>? collectionIds,
    List<String>? tagIds,
  }) {
    return Paper(
      id: id ?? this.id,
      title: title ?? this.title,
      authors: authors ?? this.authors,
      publicationYear: clearPublicationYear
          ? null
          : (publicationYear ?? this.publicationYear),
      journal: journal ?? this.journal,
      doi: doi ?? this.doi,
      abstractText: abstractText ?? this.abstractText,
      keywords: keywords ?? this.keywords,
      fileName: fileName ?? this.fileName,
      filePath: filePath ?? this.filePath,
      fileHash: fileHash ?? this.fileHash,
      fileSizeBytes: fileSizeBytes ?? this.fileSizeBytes,
      pageCount: pageCount ?? this.pageCount,
      importedAt: importedAt ?? this.importedAt,
      lastOpenedAt: lastOpenedAt ?? this.lastOpenedAt,
      readingStatus: readingStatus ?? this.readingStatus,
      isFavorite: isFavorite ?? this.isFavorite,
      isTrashed: isTrashed ?? this.isTrashed,
      isParsed: isParsed ?? this.isParsed,
      isScanned: isScanned ?? this.isScanned,
      progressFraction: progressFraction ?? this.progressFraction,
      collectionIds: collectionIds ?? this.collectionIds,
      tagIds: tagIds ?? this.tagIds,
    );
  }

  Map<String, dynamic> toDbMap() => {
    'id': id,
    'title': title,
    'authors_json': authors.join('||'),
    'publication_year': publicationYear,
    'journal': journal,
    'doi': doi,
    'abstract_text': abstractText,
    'keywords_json': keywords.join('||'),
    'file_name': fileName,
    'file_path': filePath,
    'file_hash': fileHash,
    'file_size_bytes': fileSizeBytes,
    'page_count': pageCount,
    'imported_at': importedAt.toIso8601String(),
    'last_opened_at': lastOpenedAt?.toIso8601String(),
    'reading_status': readingStatus.name,
    'is_favorite': isFavorite ? 1 : 0,
    'is_trashed': isTrashed ? 1 : 0,
    'is_parsed': isParsed ? 1 : 0,
    'is_scanned': isScanned ? 1 : 0,
    'progress_fraction': progressFraction,
  };

  factory Paper.fromDbMap(
    Map<String, dynamic> map, {
    List<String> collectionIds = const [],
    List<String> tagIds = const [],
  }) {
    final authorsRaw = (map['authors_json'] as String? ?? '').trim();
    final keywordsRaw = (map['keywords_json'] as String? ?? '').trim();
    return Paper(
      id: map['id'] as String,
      title: map['title'] as String? ?? 'Untitled Paper',
      authors: authorsRaw.isEmpty
          ? const []
          : authorsRaw.split('||').where((e) => e.trim().isNotEmpty).toList(),
      publicationYear: map['publication_year'] as int?,
      journal: map['journal'] as String? ?? '',
      doi: map['doi'] as String? ?? '',
      abstractText: map['abstract_text'] as String? ?? '',
      keywords: keywordsRaw.isEmpty
          ? const []
          : keywordsRaw.split('||').where((e) => e.trim().isNotEmpty).toList(),
      fileName: map['file_name'] as String? ?? '',
      filePath: map['file_path'] as String? ?? '',
      fileHash: map['file_hash'] as String? ?? '',
      fileSizeBytes: map['file_size_bytes'] as int? ?? 0,
      pageCount: map['page_count'] as int? ?? 0,
      importedAt:
          DateTime.tryParse(map['imported_at'] as String? ?? '') ??
          DateTime.now(),
      lastOpenedAt: map['last_opened_at'] != null
          ? DateTime.tryParse(map['last_opened_at'] as String)
          : null,
      readingStatus: ReadingStatus.values.firstWhere(
        (e) => e.name == (map['reading_status'] as String? ?? 'unread'),
        orElse: () => ReadingStatus.unread,
      ),
      isFavorite: (map['is_favorite'] as int? ?? 0) == 1,
      isTrashed: (map['is_trashed'] as int? ?? 0) == 1,
      isParsed: (map['is_parsed'] as int? ?? 0) == 1,
      isScanned: (map['is_scanned'] as int? ?? 0) == 1,
      progressFraction: (map['progress_fraction'] as num? ?? 0.0).toDouble(),
      collectionIds: collectionIds,
      tagIds: tagIds,
    );
  }
}
