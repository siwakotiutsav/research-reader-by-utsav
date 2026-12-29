enum AnnotationType { highlight, underline, comment }

class PaperAnnotation {
  const PaperAnnotation({
    required this.id,
    required this.paperId,
    required this.pageNumber,
    this.blockId,
    required this.type,
    required this.selectedText,
    this.comment = '',
    this.colorHex = '#F59E0B',
    required this.createdAt,
  });

  final String id;
  final String paperId;
  final int pageNumber;
  final String? blockId;
  final AnnotationType type;
  final String selectedText;
  final String comment;
  final String colorHex;
  final DateTime createdAt;

  Map<String, dynamic> toDbMap() => {
    'id': id,
    'paper_id': paperId,
    'page_number': pageNumber,
    'block_id': blockId,
    'type': type.name,
    'selected_text': selectedText,
    'comment': comment,
    'color_hex': colorHex,
    'created_at': createdAt.toIso8601String(),
  };

  factory PaperAnnotation.fromDbMap(Map<String, dynamic> map) {
    return PaperAnnotation(
      id: map['id'] as String,
      paperId: map['paper_id'] as String,
      pageNumber: map['page_number'] as int? ?? 1,
      blockId: map['block_id'] as String?,
      type: AnnotationType.values.firstWhere(
        (t) => t.name == (map['type'] as String? ?? 'highlight'),
        orElse: () => AnnotationType.highlight,
      ),
      selectedText: map['selected_text'] as String? ?? '',
      comment: map['comment'] as String? ?? '',
      colorHex: map['color_hex'] as String? ?? '#F59E0B',
      createdAt:
          DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

class ResearchNote {
  const ResearchNote({
    required this.id,
    required this.paperId,
    this.blockId,
    this.pageNumber,
    required this.title,
    required this.content,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String paperId;
  final String? blockId;
  final int? pageNumber;
  final String title;
  final String content;
  final DateTime createdAt;
  final DateTime updatedAt;

  ResearchNote copyWith({String? title, String? content, DateTime? updatedAt}) {
    return ResearchNote(
      id: id,
      paperId: paperId,
      blockId: blockId,
      pageNumber: pageNumber,
      title: title ?? this.title,
      content: content ?? this.content,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toDbMap() => {
    'id': id,
    'paper_id': paperId,
    'block_id': blockId,
    'page_number': pageNumber,
    'title': title,
    'content': content,
    'created_at': createdAt.toIso8601String(),
    'updated_at': updatedAt.toIso8601String(),
  };

  factory ResearchNote.fromDbMap(Map<String, dynamic> map) {
    return ResearchNote(
      id: map['id'] as String,
      paperId: map['paper_id'] as String,
      blockId: map['block_id'] as String?,
      pageNumber: map['page_number'] as int?,
      title: map['title'] as String? ?? 'Note',
      content: map['content'] as String? ?? '',
      createdAt:
          DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
      updatedAt:
          DateTime.tryParse(map['updated_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

class PaperBookmark {
  const PaperBookmark({
    required this.id,
    required this.paperId,
    required this.pageNumber,
    this.blockId,
    required this.label,
    required this.createdAt,
  });

  final String id;
  final String paperId;
  final int pageNumber;
  final String? blockId;
  final String label;
  final DateTime createdAt;

  Map<String, dynamic> toDbMap() => {
    'id': id,
    'paper_id': paperId,
    'page_number': pageNumber,
    'block_id': blockId,
    'label': label,
    'created_at': createdAt.toIso8601String(),
  };

  factory PaperBookmark.fromDbMap(Map<String, dynamic> map) {
    return PaperBookmark(
      id: map['id'] as String,
      paperId: map['paper_id'] as String,
      pageNumber: map['page_number'] as int? ?? 1,
      blockId: map['block_id'] as String?,
      label: map['label'] as String? ?? 'Bookmark',
      createdAt:
          DateTime.tryParse(map['created_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

class ReadingProgress {
  const ReadingProgress({
    required this.paperId,
    this.currentPage = 1,
    this.currentSectionId,
    this.currentBlockIndex = 0,
    this.playbackOffsetMs = 0,
    this.scrollOffset = 0.0,
    this.voiceId = 'system-default',
    this.playbackSpeed = 1.0,
    this.progressFraction = 0.0,
    required this.updatedAt,
  });

  final String paperId;
  final int currentPage;
  final String? currentSectionId;
  final int currentBlockIndex;
  final int playbackOffsetMs;
  final double scrollOffset;
  final String voiceId;
  final double playbackSpeed;
  final double progressFraction;
  final DateTime updatedAt;

  ReadingProgress copyWith({
    int? currentPage,
    String? currentSectionId,
    int? currentBlockIndex,
    int? playbackOffsetMs,
    double? scrollOffset,
    String? voiceId,
    double? playbackSpeed,
    double? progressFraction,
    DateTime? updatedAt,
  }) {
    return ReadingProgress(
      paperId: paperId,
      currentPage: currentPage ?? this.currentPage,
      currentSectionId: currentSectionId ?? this.currentSectionId,
      currentBlockIndex: currentBlockIndex ?? this.currentBlockIndex,
      playbackOffsetMs: playbackOffsetMs ?? this.playbackOffsetMs,
      scrollOffset: scrollOffset ?? this.scrollOffset,
      voiceId: voiceId ?? this.voiceId,
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      progressFraction: progressFraction ?? this.progressFraction,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toDbMap() => {
    'paper_id': paperId,
    'current_page': currentPage,
    'current_section_id': currentSectionId,
    'current_block_index': currentBlockIndex,
    'playback_offset_ms': playbackOffsetMs,
    'scroll_offset': scrollOffset,
    'voice_id': voiceId,
    'playback_speed': playbackSpeed,
    'progress_fraction': progressFraction,
    'updated_at': updatedAt.toIso8601String(),
  };

  factory ReadingProgress.fromDbMap(Map<String, dynamic> map) {
    return ReadingProgress(
      paperId: map['paper_id'] as String,
      currentPage: map['current_page'] as int? ?? 1,
      currentSectionId: map['current_section_id'] as String?,
      currentBlockIndex: map['current_block_index'] as int? ?? 0,
      playbackOffsetMs: map['playback_offset_ms'] as int? ?? 0,
      scrollOffset: (map['scroll_offset'] as num? ?? 0.0).toDouble(),
      voiceId: map['voice_id'] as String? ?? 'system-default',
      playbackSpeed: (map['playback_speed'] as num? ?? 1.0).toDouble(),
      progressFraction: (map['progress_fraction'] as num? ?? 0.0).toDouble(),
      updatedAt:
          DateTime.tryParse(map['updated_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}
