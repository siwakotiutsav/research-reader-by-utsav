import '../core/models/parsed_document.dart';
import 'narration_pipeline.dart';

/// Deterministically splits a sanitized academic paper into structured
/// sections BEFORE any AI call (Summary Mode or Podcast Mode).
class PaperSections {
  const PaperSections({
    required this.title,
    required this.firstAuthor,
    required this.hasMultipleAuthors,
    required this.abstractText,
    required this.introductionText,
    required this.methodsText,
    required this.resultsText,
    required this.discussionText,
    this.titleBlock,
    this.abstractBlock,
    this.introductionBlock,
    this.methodsBlock,
    this.resultsBlock,
    this.discussionBlock,
  });

  final String title;
  final String firstAuthor;
  final bool hasMultipleAuthors;
  final String abstractText;
  final String introductionText;
  final String methodsText;
  final String resultsText;
  final String discussionText;

  final DocumentBlock? titleBlock;
  final DocumentBlock? abstractBlock;
  final DocumentBlock? introductionBlock;
  final DocumentBlock? methodsBlock;
  final DocumentBlock? resultsBlock;
  final DocumentBlock? discussionBlock;

  String get headerText => NarrationPipeline.formatTitleAndAuthorChunk(
    title: title,
    authors: firstAuthor.isEmpty
        ? const []
        : hasMultipleAuthors
        ? [firstAuthor, 'et al.']
        : [firstAuthor],
  );
}

class DeterministicSectionSplitter {
  const DeterministicSectionSplitter();

  static String? classifyHeading(String raw) {
    final clean = raw.trim().toLowerCase().replaceFirst(
      RegExp(r'^(?:\d+(?:\.\d+)*|[ivxlcdm]+|[a-z])\.?\s+'),
      '',
    );
    if (RegExp(
      r'^(?:references|bibliography|works\s+cited|literature\s+cited)\b',
    ).hasMatch(clean)) {
      return 'references';
    }
    if (RegExp(
      r'^(?:acknowledg(?:e)?ments?|funding|financial\s+support|conflict(?:s)?\s+of\s+interest|competing\s+interests?|appendix|appendices|supplementary)\b',
    ).hasMatch(clean)) {
      return 'skip';
    }
    if (RegExp(r'^(?:abstract)\b').hasMatch(clean)) return 'abstract';
    if (RegExp(
      r'^(?:introduction|background|motivation|overview|related\s+work)\b',
    ).hasMatch(clean)) {
      return 'introduction';
    }
    if (RegExp(
      r'^(?:methods?|methodology|data|observations?|materials?|approach|experimental|study\s+design|dataset)\b',
    ).hasMatch(clean)) {
      return 'methods';
    }
    if (RegExp(
      r'^(?:results?|findings?|analysis|experiments?|evaluation|outcomes?)\b',
    ).hasMatch(clean)) {
      return 'results';
    }
    if (RegExp(
      r'^(?:discussion|implications?|limitations?|conclusion(?:s)?|summary|concluding\s+remarks|future\s+work)\b',
    ).hasMatch(clean)) {
      return 'discussion';
    }
    return null;
  }

  /// Strips leftover citations, URLs, figure tags, table pipes, raw stat
  /// clusters, and equation noise before text reaches Podcast/Summary speech.
  static String scrubPodcastJunk(String raw) {
    var s = raw
        // Remove URLs and DOIs
        .replaceAll(
          RegExp(r'https?://\S+|doi:\s*\S+', caseSensitive: false),
          '',
        )
        // Remove bracketed citations [1], [2–5]
        .replaceAll(RegExp(r'\s*\[\s*\d{1,4}(?:\s*[-–—,]\s*\d{1,4})*\s*\]'), '')
        // Remove parenthetical author-year citations or pure stat parens
        .replaceAll(RegExp(r'\s*\([^)]*(?:19|20)\d{2}[a-z]?[^)]*\)'), '')
        .replaceAll(
          RegExp(
            r'\s*\([^)]*(?:p\s*[<>=≤≥]|n\s*=|CI|r\s*=|±)[^)]*\)',
            caseSensitive: false,
          ),
          '',
        )
        // Remove Figure / Table references
        .replaceAll(
          RegExp(
            r'\b(?:Fig(?:ure)?|Tab(?:le)?)\.?\s*\d+[a-z]?\b',
            caseSensitive: false,
          ),
          '',
        )
        // Remove table pipes and math symbols
        .replaceAll(RegExp(r'[|∑∫≈≤≥±×÷→←∀∃√∞^]'), ' ')
        // Remove stray empty parentheses/brackets and collapse spaces
        .replaceAll(RegExp(r'\(\s*\)'), '')
        .replaceAll(RegExp(r'\[\s*\]'), '')
        .replaceAll(RegExp(r'\s+([,.;:!?])'), r'$1')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
    // Normalize percentage ranges cleanly
    s = s.replaceAllMapped(
      RegExp(r'(\d+(?:\.\d+)?)\s*[-–—−]\s*(\d+(?:\.\d+)?)\s*%'),
      (m) => '${m.group(1)} to ${m.group(2)} percent',
    );
    return s;
  }

  PaperSections split(ParsedDocument document) {
    DocumentBlock? titleBlock;
    final buckets = <String, List<DocumentBlock>>{
      'abstract': [],
      'introduction': [],
      'methods': [],
      'results': [],
      'discussion': [],
    };
    final unlabelledBody = <DocumentBlock>[];
    String? activeKey;

    for (final block in document.blocks) {
      if (block.muted) continue;
      if (block.type == DocumentBlockType.authorsMetadata ||
          block.type == DocumentBlockType.publisherNotice ||
          block.type == DocumentBlockType.runningHeader ||
          block.type == DocumentBlockType.runningFooter ||
          block.type == DocumentBlockType.pageNumber ||
          block.type == DocumentBlockType.footnote ||
          block.type == DocumentBlockType.table ||
          block.type == DocumentBlockType.standaloneEquation) {
        continue;
      }
      if (block.type == DocumentBlockType.referencesHeading ||
          block.type == DocumentBlockType.referenceEntry) {
        break;
      }
      if (block.type == DocumentBlockType.title) {
        titleBlock ??= block;
        continue;
      }
      if (block.type == DocumentBlockType.abstractHeading) {
        activeKey = 'abstract';
        continue;
      }
      if (block.type == DocumentBlockType.abstractBody) {
        activeKey = 'abstract';
        buckets['abstract']!.add(block);
        continue;
      }
      if (block.isHeading) {
        final key = classifyHeading(block.effectiveText);
        if (key == 'references') break;
        if (key != null) {
          activeKey = key == 'skip' ? null : key;
        }
        continue;
      }
      if (block.type == DocumentBlockType.bodyParagraph) {
        final txt = scrubPodcastJunk(block.effectiveText);
        if (txt.length < 15) continue;
        if (activeKey != null && buckets.containsKey(activeKey)) {
          buckets[activeKey]!.add(block);
        } else {
          unlabelledBody.add(block);
        }
      }
    }

    // Fallback: if Abstract heading was omitted, treat the first paragraph(s)
    // right after Title/Author as Abstract so Summary Mode NEVER stops at Title!
    if (buckets['abstract']!.isEmpty && unlabelledBody.isNotEmpty) {
      buckets['abstract']!.add(unlabelledBody.first);
    }
    if (buckets['introduction']!.isEmpty && unlabelledBody.length > 1) {
      buckets['introduction']!.add(unlabelledBody[1]);
    }
    // Distribute remaining unlabelled prose gracefully if headings are absent
    if (buckets['results']!.isEmpty && unlabelledBody.length > 2) {
      buckets['results']!.addAll(unlabelledBody.skip(2));
    }

    String joinClean(List<DocumentBlock> list) => list
        .map((b) => scrubPodcastJunk(b.effectiveText))
        .where((s) => s.isNotEmpty)
        .join(' ');

    final title = (titleBlock?.effectiveText ?? document.detectedTitle).trim();
    final firstAuthor = NarrationPipeline.extractCleanFirstAuthor(
      document.detectedAuthors,
    );
    final hasMulti =
        document.detectedAuthors.length > 1 ||
        (document.detectedAuthors.isNotEmpty &&
            RegExp(
              r'[,;&]|\band\b|\bet al\b',
              caseSensitive: false,
            ).hasMatch(document.detectedAuthors.first));

    return PaperSections(
      title: title,
      firstAuthor: firstAuthor,
      hasMultipleAuthors: hasMulti,
      abstractText: joinClean(buckets['abstract']!),
      introductionText: joinClean(buckets['introduction']!),
      methodsText: joinClean(buckets['methods']!),
      resultsText: joinClean(buckets['results']!),
      discussionText: joinClean(buckets['discussion']!),
      titleBlock: titleBlock,
      abstractBlock: buckets['abstract']!.firstOrNull,
      introductionBlock: buckets['introduction']!.firstOrNull,
      methodsBlock: buckets['methods']!.firstOrNull,
      resultsBlock: buckets['results']!.firstOrNull,
      discussionBlock: buckets['discussion']!.firstOrNull,
    );
  }
}
