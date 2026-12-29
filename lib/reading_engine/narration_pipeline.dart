import '../core/models/app_settings.dart';
import '../core/models/parsed_document.dart';
import 'citation_filter.dart';
import 'equation_detector.dart';
import 'pronunciation_dictionary.dart';
import 'scientific_number_normalizer.dart';

class NarrationSegment {
  const NarrationSegment({
    required this.segmentIndex,
    required this.blockId,
    required this.blockIndex,
    required this.blockType,
    required this.pageNumber,
    required this.displayText,
    required this.spokenText,
    required this.pauseAfterMs,
    this.sectionId,
    this.sectionTitle,
    this.bounds,
  });

  final int segmentIndex;
  final String blockId;
  final int blockIndex;
  final DocumentBlockType blockType;
  final int pageNumber;
  final String displayText;
  final String spokenText;
  final int pauseAfterMs;
  final String? sectionId;
  final String? sectionTitle;
  final NormalizedRect? bounds;
}

/// Transforms a [ParsedDocument] into an ordered list of natural, clean
/// [NarrationSegment]s respecting reading modes, citation filtering,
/// scientific number preservation, equation handling, and pronunciation rules.
///
/// Default Reading Order (Full Paper):
/// 1. Paper title (read once)
/// 2. Abstract
/// 3. Every meaningful section & subsection in document order (Introduction,
///    Background, Methods, Results, Discussion, Limitations, Future Work,
///    Conclusion, Appendices, etc. — never hardcoded, never skipping
///    Discussion/Conclusion/subsections)
/// 4. Stops before References / Bibliography by default
class NarrationPipeline {
  const NarrationPipeline({
    this.citationFilter = const CitationFilter(),
    this.numberNormalizer = const ScientificNumberNormalizer(),
    this.equationDetector = const EquationDetector(),
    this.pronunciationDictionary = const PronunciationDictionary(),
  });

  final CitationFilter citationFilter;
  final ScientificNumberNormalizer numberNormalizer;
  final EquationDetector equationDetector;
  final PronunciationDictionary pronunciationDictionary;

  List<NarrationSegment> buildQueue({
    required ParsedDocument document,
    required NarrationSettings settings,
    ReadingMode mode = ReadingMode.fullPaper,
    Set<String> selectedSectionIds = const {},
    int? startFromBlockIndex,
  }) {
    final segments = <NarrationSegment>[];
    var titleAlreadyAdded = false;
    var reachedReferences = false;

    for (final block in document.blocks) {
      // Track References boundary
      if (block.type == DocumentBlockType.referencesHeading ||
          block.type == DocumentBlockType.referenceEntry) {
        reachedReferences = true;
        if (settings.skipReferencesSection) {
          continue;
        }
      }

      if (reachedReferences && settings.skipReferencesSection) {
        continue;
      }

      // Reading mode filters
      if (mode == ReadingMode.abstractOnly) {
        final allowed =
            block.type == DocumentBlockType.title ||
            block.type == DocumentBlockType.abstractHeading ||
            block.type == DocumentBlockType.abstractBody;
        if (!allowed) continue;
      } else if (mode == ReadingMode.selectedSections &&
          selectedSectionIds.isNotEmpty) {
        if (block.type != DocumentBlockType.title &&
            (block.sectionId == null ||
                !selectedSectionIds.contains(block.sectionId))) {
          continue;
        }
      } else if (mode == ReadingMode.readFromHere &&
          startFromBlockIndex != null) {
        if (block.index < startFromBlockIndex) continue;
      }

      // Always skip non-narration structural noise
      if (block.type == DocumentBlockType.authorsMetadata ||
          block.type == DocumentBlockType.publisherNotice) {
        continue;
      }
      if (settings.skipHeadersFooters &&
          (block.type == DocumentBlockType.runningHeader ||
              block.type == DocumentBlockType.runningFooter ||
              block.type == DocumentBlockType.pageNumber)) {
        continue;
      }
      if (settings.skipFigureCaptions &&
          block.type == DocumentBlockType.figureCaption) {
        continue;
      }
      if (settings.skipTables && block.type == DocumentBlockType.table) {
        continue;
      }
      if (settings.skipFootnotes && block.type == DocumentBlockType.footnote) {
        continue;
      }

      // Read title only once
      if (block.type == DocumentBlockType.title) {
        if (titleAlreadyAdded) continue;
        titleAlreadyAdded = true;
      }

      String? candidateText;

      if (block.type == DocumentBlockType.standaloneEquation) {
        candidateText = equationDetector.processStandaloneEquation(
          block.effectiveText,
          settings.equationMode,
        );
        if (candidateText == null) continue;
      } else {
        candidateText = block.effectiveText;
      }

      final displayClean = prepareDisplayText(
        candidateText,
        blockType: block.type,
        settings: settings,
      );
      if (displayClean.isEmpty) continue;

      final spokenText = prepareSpokenText(
        displayClean,
        blockType: block.type,
        settings: settings,
      );
      if (spokenText.isEmpty) continue;

      final pauseMs = switch (block.type) {
        DocumentBlockType.title => settings.sectionPauseMs,
        DocumentBlockType.abstractHeading ||
        DocumentBlockType.sectionHeading ||
        DocumentBlockType.subsectionHeading ||
        DocumentBlockType.subsubsectionHeading => settings.sectionPauseMs,
        _ => settings.paragraphPauseMs,
      };

      segments.add(
        NarrationSegment(
          segmentIndex: segments.length,
          blockId: block.id,
          blockIndex: block.index,
          blockType: block.type,
          pageNumber: block.pageNumber,
          displayText: displayClean,
          spokenText: spokenText,
          pauseAfterMs: pauseMs,
          sectionId: block.sectionId,
          sectionTitle: block.sectionTitle,
          bounds: block.bounds,
        ),
      );
    }

    return segments;
  }

  /// Cleans display text for the Clean Reading View (citation removal + inline
  /// equation cleanup, preserving visual numbers like "94.5%").
  String prepareDisplayText(
    String raw, {
    required DocumentBlockType blockType,
    required NarrationSettings settings,
  }) {
    var text = raw.trim();
    if (text.isEmpty) return '';

    if (blockType != DocumentBlockType.standaloneEquation) {
      text = equationDetector.cleanInlineEquations(text, settings.equationMode);
      if (settings.skipCitations) {
        text = citationFilter.filter(text);
      }
    }
    return text.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  /// Converts cleaned text into speech-ready prose (scientific numbers +
  /// pronunciation dictionary + clean heading phrasing).
  String prepareSpokenText(
    String displayClean, {
    required DocumentBlockType blockType,
    required NarrationSettings settings,
  }) {
    var text = displayClean.trim();
    if (text.isEmpty) return '';

    // Clean leading numbering in headings for smoother audiobook feel while keeping structure
    if (blockType == DocumentBlockType.sectionHeading ||
        blockType == DocumentBlockType.subsectionHeading ||
        blockType == DocumentBlockType.subsubsectionHeading) {
      text = text.replaceFirst(
        RegExp(r'^(?:\d+(?:\.\d+)*|[IVXLCDM]+)\.\s+'),
        '',
      );
    }

    // Apply scientific pronunciation dictionary first so acronyms like "EEG" expand cleanly
    text = pronunciationDictionary.apply(
      text,
      customOverrides: settings.customPronunciations,
    );

    // Apply scientific number preservation & normalization
    text = numberNormalizer.normalizeForSpeech(text);

    return text.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }
}
