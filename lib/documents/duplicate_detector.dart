import '../core/models/paper.dart';
import '../core/utils/hash_utils.dart';

enum DuplicateMatchReason { fileHash, doi, normalizedTitle, authorAndYear }

class DuplicateCandidate {
  const DuplicateCandidate({required this.existingPaper, required this.reason});

  final Paper existingPaper;
  final DuplicateMatchReason reason;

  String get reasonLabel => switch (reason) {
    DuplicateMatchReason.fileHash => 'Identical PDF file (SHA-256 hash)',
    DuplicateMatchReason.doi => 'Matching DOI',
    DuplicateMatchReason.normalizedTitle => 'Matching normalized paper title',
    DuplicateMatchReason.authorAndYear =>
      'Matching first author, year, and topic',
  };
}

class DuplicateDetector {
  const DuplicateDetector();

  DuplicateCandidate? findDuplicate({
    required List<Paper> existingPapers,
    required String fileHash,
    String doi = '',
    String title = '',
    List<String> authors = const [],
    int? publicationYear,
  }) {
    final normDoi = doi.trim().toLowerCase();
    final normTitle = HashUtils.normalizeTitleForComparison(title);
    final firstAuthorLast = authors.isNotEmpty
        ? authors.first.trim().toLowerCase().split(RegExp(r'\s+')).last
        : '';

    for (final paper in existingPapers) {
      if (paper.isTrashed) continue;

      if (fileHash.isNotEmpty && paper.fileHash == fileHash) {
        return DuplicateCandidate(
          existingPaper: paper,
          reason: DuplicateMatchReason.fileHash,
        );
      }
      if (normDoi.isNotEmpty && paper.doi.trim().toLowerCase() == normDoi) {
        return DuplicateCandidate(
          existingPaper: paper,
          reason: DuplicateMatchReason.doi,
        );
      }
      if (normTitle.length >= 12 &&
          HashUtils.normalizeTitleForComparison(paper.title) == normTitle) {
        return DuplicateCandidate(
          existingPaper: paper,
          reason: DuplicateMatchReason.normalizedTitle,
        );
      }
      if (publicationYear != null &&
          paper.publicationYear == publicationYear &&
          firstAuthorLast.length >= 3 &&
          paper.authors.isNotEmpty) {
        final existingLast = paper.authors.first
            .trim()
            .toLowerCase()
            .split(RegExp(r'\s+'))
            .last;
        if (existingLast == firstAuthorLast &&
            _tokenOverlap(
                  normTitle,
                  HashUtils.normalizeTitleForComparison(paper.title),
                ) >=
                0.65) {
          return DuplicateCandidate(
            existingPaper: paper,
            reason: DuplicateMatchReason.authorAndYear,
          );
        }
      }
    }
    return null;
  }

  double _tokenOverlap(String a, String b) {
    final setA = a.split(' ').where((w) => w.length > 2).toSet();
    final setB = b.split(' ').where((w) => w.length > 2).toSet();
    if (setA.isEmpty || setB.isEmpty) return 0.0;
    final intersection = setA.intersection(setB).length;
    final union = setA.union(setB).length;
    return union == 0 ? 0.0 : intersection / union;
  }
}
