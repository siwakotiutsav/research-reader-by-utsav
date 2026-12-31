import 'dart:convert';

enum DocumentBlockType {
  title,
  authorsMetadata,
  abstractHeading,
  abstractBody,
  sectionHeading,
  subsectionHeading,
  subsubsectionHeading,
  bodyParagraph,
  standaloneEquation,
  table,
  figureCaption,
  footnote,
  runningHeader,
  runningFooter,
  pageNumber,
  referencesHeading,
  referenceEntry,
  publisherNotice,
}

class NormalizedRect {
  const NormalizedRect({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  /// Coordinates in normalized [0..1] page space (top-left origin) for UI mapping.
  final double left;
  final double top;
  final double right;
  final double bottom;

  Map<String, dynamic> toJson() => {
    'l': left,
    't': top,
    'r': right,
    'b': bottom,
  };

  factory NormalizedRect.fromJson(Map<String, dynamic> json) {
    return NormalizedRect(
      left: (json['l'] as num? ?? 0).toDouble(),
      top: (json['t'] as num? ?? 0).toDouble(),
      right: (json['r'] as num? ?? 1).toDouble(),
      bottom: (json['b'] as num? ?? 0).toDouble(),
    );
  }
}

/// Exact PDF line bounding box preserved during cleaning & chunking so every
/// spoken sentence maps back to its original `(pageNumber, x0, y0, x1, y1)`.
class TextLineRect {
  const TextLineRect({
    required this.pageNumber,
    required this.bounds,
    required this.startOffset,
    required this.endOffset,
    this.text = '',
  });

  final int pageNumber;
  final NormalizedRect bounds;
  final int startOffset;
  final int endOffset;
  final String text;

  Map<String, dynamic> toJson() => {
    'p': pageNumber,
    'b': bounds.toJson(),
    's': startOffset,
    'e': endOffset,
    if (text.isNotEmpty) 't': text,
  };

  factory TextLineRect.fromJson(Map<String, dynamic> json) {
    return TextLineRect(
      pageNumber: json['p'] as int? ?? 1,
      bounds: NormalizedRect.fromJson(
        (json['b'] as Map<String, dynamic>?) ?? const {},
      ),
      startOffset: json['s'] as int? ?? 0,
      endOffset: json['e'] as int? ?? 0,
      text: json['t'] as String? ?? '',
    );
  }
}

/// A single highlight rectangle bound to a specific PDF page.
class PageHighlightRect {
  const PageHighlightRect({required this.pageNumber, required this.bounds});

  final int pageNumber;
  final NormalizedRect bounds;
}

class DocumentBlock {
  const DocumentBlock({
    required this.id,
    required this.index,
    required this.type,
    required this.rawText,
    required this.cleanText,
    required this.pageNumber,
    this.sectionId,
    this.sectionTitle,
    this.headingLevel = 0,
    this.columnIndex = 0,
    this.bounds,
    this.lineRects = const [],
    this.includeInDefaultNarration = true,
    this.muted = false,
    this.userEditedText,
  });

  final String id;
  final int index;
  final DocumentBlockType type;
  final String rawText;
  final String cleanText;
  final int pageNumber;
  final String? sectionId;
  final String? sectionTitle;
  final int headingLevel;
  final int columnIndex;
  final NormalizedRect? bounds;
  final List<TextLineRect> lineRects;
  final bool includeInDefaultNarration;
  final bool muted;
  final String? userEditedText;

  String get effectiveText =>
      (userEditedText != null && userEditedText!.trim().isNotEmpty)
      ? userEditedText!
      : cleanText;

  bool get isHeading =>
      type == DocumentBlockType.sectionHeading ||
      type == DocumentBlockType.subsectionHeading ||
      type == DocumentBlockType.subsubsectionHeading ||
      type == DocumentBlockType.abstractHeading ||
      type == DocumentBlockType.referencesHeading;

  DocumentBlock copyWith({
    String? id,
    int? index,
    DocumentBlockType? type,
    String? rawText,
    String? cleanText,
    int? pageNumber,
    String? sectionId,
    String? sectionTitle,
    int? headingLevel,
    int? columnIndex,
    NormalizedRect? bounds,
    List<TextLineRect>? lineRects,
    bool? includeInDefaultNarration,
    bool? muted,
    String? userEditedText,
  }) {
    return DocumentBlock(
      id: id ?? this.id,
      index: index ?? this.index,
      type: type ?? this.type,
      rawText: rawText ?? this.rawText,
      cleanText: cleanText ?? this.cleanText,
      pageNumber: pageNumber ?? this.pageNumber,
      sectionId: sectionId ?? this.sectionId,
      sectionTitle: sectionTitle ?? this.sectionTitle,
      headingLevel: headingLevel ?? this.headingLevel,
      columnIndex: columnIndex ?? this.columnIndex,
      bounds: bounds ?? this.bounds,
      lineRects: lineRects ?? this.lineRects,
      includeInDefaultNarration:
          includeInDefaultNarration ?? this.includeInDefaultNarration,
      muted: muted ?? this.muted,
      userEditedText: userEditedText ?? this.userEditedText,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'index': index,
    'type': type.name,
    'rawText': rawText,
    'cleanText': cleanText,
    'pageNumber': pageNumber,
    'sectionId': sectionId,
    'sectionTitle': sectionTitle,
    'headingLevel': headingLevel,
    'columnIndex': columnIndex,
    'bounds': bounds?.toJson(),
    if (lineRects.isNotEmpty)
      'lineRects': lineRects.map((r) => r.toJson()).toList(),
    'includeInDefaultNarration': includeInDefaultNarration,
    'muted': muted,
    'userEditedText': userEditedText,
  };

  factory DocumentBlock.fromJson(Map<String, dynamic> json) {
    return DocumentBlock(
      id: json['id'] as String,
      index: json['index'] as int? ?? 0,
      type: DocumentBlockType.values.firstWhere(
        (t) => t.name == json['type'],
        orElse: () => DocumentBlockType.bodyParagraph,
      ),
      rawText: json['rawText'] as String? ?? '',
      cleanText: json['cleanText'] as String? ?? '',
      pageNumber: json['pageNumber'] as int? ?? 1,
      sectionId: json['sectionId'] as String?,
      sectionTitle: json['sectionTitle'] as String?,
      headingLevel: json['headingLevel'] as int? ?? 0,
      columnIndex: json['columnIndex'] as int? ?? 0,
      bounds: json['bounds'] != null
          ? NormalizedRect.fromJson(json['bounds'] as Map<String, dynamic>)
          : null,
      lineRects: (json['lineRects'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(TextLineRect.fromJson)
          .toList(),
      includeInDefaultNarration:
          json['includeInDefaultNarration'] as bool? ?? true,
      muted: json['muted'] == true,
      userEditedText: json['userEditedText'] as String?,
    );
  }
}

class DocumentSection {
  const DocumentSection({
    required this.id,
    required this.title,
    required this.level,
    required this.startBlockIndex,
    required this.endBlockIndex,
    required this.pageNumber,
    this.isReferences = false,
  });

  final String id;
  final String title;
  final int level; // 1 = top section, 2 = subsection, 3 = subsubsection
  final int startBlockIndex;
  final int endBlockIndex;
  final int pageNumber;
  final bool isReferences;

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'level': level,
    'startBlockIndex': startBlockIndex,
    'endBlockIndex': endBlockIndex,
    'pageNumber': pageNumber,
    'isReferences': isReferences,
  };

  factory DocumentSection.fromJson(Map<String, dynamic> json) {
    return DocumentSection(
      id: json['id'] as String,
      title: json['title'] as String,
      level: json['level'] as int? ?? 1,
      startBlockIndex: json['startBlockIndex'] as int? ?? 0,
      endBlockIndex: json['endBlockIndex'] as int? ?? 0,
      pageNumber: json['pageNumber'] as int? ?? 1,
      isReferences: json['isReferences'] as bool? ?? false,
    );
  }
}

class ParsedDocument {
  const ParsedDocument({
    required this.paperId,
    required this.detectedTitle,
    required this.detectedAuthors,
    this.detectedAbstract = '',
    this.detectedDoi = '',
    this.detectedYear,
    this.detectedJournal = '',
    this.detectedKeywords = const [],
    required this.sections,
    required this.blocks,
    this.isTwoColumn = false,
    this.isScanned = false,
    this.pageCount = 0,
    this.layoutSchemaVersion = currentLayoutSchemaVersion,
    required this.parsedAt,
  });

  /// Bumped whenever layout detection, column splitting, or garbage filtering
  /// changes so older cached `parsed_documents` rows re-parse automatically.
  static const int currentLayoutSchemaVersion = 2;

  final String paperId;
  final String detectedTitle;
  final List<String> detectedAuthors;
  final String detectedAbstract;
  final String detectedDoi;
  final int? detectedYear;
  final String detectedJournal;
  final List<String> detectedKeywords;
  final List<DocumentSection> sections;
  final List<DocumentBlock> blocks;
  final bool isTwoColumn;
  final bool isScanned;
  final int pageCount;
  final int layoutSchemaVersion;
  final DateTime parsedAt;

  String get extractedFullText => blocks
      .where(
        (b) =>
            b.type != DocumentBlockType.runningHeader &&
            b.type != DocumentBlockType.runningFooter &&
            b.type != DocumentBlockType.pageNumber,
      )
      .map((b) => b.effectiveText)
      .join('\n\n');

  ParsedDocument copyWith({
    List<DocumentBlock>? blocks,
    String? detectedTitle,
    String? detectedAbstract,
    int? layoutSchemaVersion,
  }) {
    return ParsedDocument(
      paperId: paperId,
      detectedTitle: detectedTitle ?? this.detectedTitle,
      detectedAuthors: detectedAuthors,
      detectedAbstract: detectedAbstract ?? this.detectedAbstract,
      detectedDoi: detectedDoi,
      detectedYear: detectedYear,
      detectedJournal: detectedJournal,
      detectedKeywords: detectedKeywords,
      sections: sections,
      blocks: blocks ?? this.blocks,
      isTwoColumn: isTwoColumn,
      isScanned: isScanned,
      pageCount: pageCount,
      layoutSchemaVersion: layoutSchemaVersion ?? this.layoutSchemaVersion,
      parsedAt: parsedAt,
    );
  }

  String toJsonString() => jsonEncode({
    'paperId': paperId,
    'detectedTitle': detectedTitle,
    'detectedAuthors': detectedAuthors,
    'detectedAbstract': detectedAbstract,
    'detectedDoi': detectedDoi,
    'detectedYear': detectedYear,
    'detectedJournal': detectedJournal,
    'detectedKeywords': detectedKeywords,
    'sections': sections.map((s) => s.toJson()).toList(),
    'blocks': blocks.map((b) => b.toJson()).toList(),
    'isTwoColumn': isTwoColumn,
    'isScanned': isScanned,
    'pageCount': pageCount,
    'layoutSchemaVersion': layoutSchemaVersion,
    'parsedAt': parsedAt.toIso8601String(),
  });

  factory ParsedDocument.fromJsonString(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return ParsedDocument(
      paperId: json['paperId'] as String,
      detectedTitle: json['detectedTitle'] as String? ?? '',
      detectedAuthors: (json['detectedAuthors'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      detectedAbstract: json['detectedAbstract'] as String? ?? '',
      detectedDoi: json['detectedDoi'] as String? ?? '',
      detectedYear: json['detectedYear'] as int?,
      detectedJournal: json['detectedJournal'] as String? ?? '',
      detectedKeywords: (json['detectedKeywords'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      sections: (json['sections'] as List<dynamic>? ?? const [])
          .map((e) => DocumentSection.fromJson(e as Map<String, dynamic>))
          .toList(),
      blocks: (json['blocks'] as List<dynamic>? ?? const [])
          .map((e) => DocumentBlock.fromJson(e as Map<String, dynamic>))
          .toList(),
      isTwoColumn: json['isTwoColumn'] as bool? ?? false,
      isScanned: json['isScanned'] as bool? ?? false,
      pageCount: json['pageCount'] as int? ?? 0,
      layoutSchemaVersion: (json['layoutSchemaVersion'] as num?)?.toInt() ?? 0,
      parsedAt:
          DateTime.tryParse(json['parsedAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}
