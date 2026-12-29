import '../core/models/annotation_model.dart';
import '../core/models/paper.dart';

class MarkdownNotesExporter {
  const MarkdownNotesExporter();

  String exportPaperNotes({
    required Paper paper,
    required List<ResearchNote> notes,
    required List<PaperAnnotation> annotations,
    required List<PaperBookmark> bookmarks,
  }) {
    final sb = StringBuffer();
    sb.writeln('# ${paper.title}');
    sb.writeln();
    if (paper.authors.isNotEmpty) {
      sb.writeln('- **Authors:** ${paper.authors.join(', ')}');
    }
    if (paper.publicationYear != null) {
      sb.writeln('- **Year:** ${paper.publicationYear}');
    }
    if (paper.journal.isNotEmpty) {
      sb.writeln('- **Journal:** ${paper.journal}');
    }
    if (paper.doi.isNotEmpty) {
      sb.writeln('- **DOI:** ${paper.doi}');
    }
    sb.writeln('- **Exported from:** Research Reader by Utsav');
    sb.writeln();

    if (paper.abstractText.isNotEmpty) {
      sb.writeln('## Abstract');
      sb.writeln();
      sb.writeln(paper.abstractText);
      sb.writeln();
    }

    if (notes.isNotEmpty) {
      sb.writeln('## Research Notes');
      sb.writeln();
      for (final n in notes) {
        final pageBadge = n.pageNumber != null ? ' *(p. ${n.pageNumber})*' : '';
        sb.writeln('### ${n.title}$pageBadge');
        sb.writeln();
        sb.writeln(n.content);
        sb.writeln();
      }
    }

    if (annotations.isNotEmpty) {
      sb.writeln('## Highlights & Annotations');
      sb.writeln();
      for (final a in annotations) {
        sb.writeln(
          '- **[${a.type.name.toUpperCase()} · p. ${a.pageNumber}]** > "${a.selectedText}"',
        );
        if (a.comment.isNotEmpty) {
          sb.writeln('  - Note: ${a.comment}');
        }
      }
      sb.writeln();
    }

    if (bookmarks.isNotEmpty) {
      sb.writeln('## Bookmarks');
      sb.writeln();
      for (final b in bookmarks) {
        sb.writeln('- Page ${b.pageNumber}: ${b.label}');
      }
      sb.writeln();
    }

    return sb.toString().trimRight();
  }
}
