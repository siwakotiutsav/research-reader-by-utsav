import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/core/models/app_settings.dart';
import 'package:research_reader/core/models/parsed_document.dart';
import 'package:research_reader/core/models/reading_rules.dart';
import 'package:research_reader/reading_engine/listening_modes.dart';
import 'package:research_reader/reading_engine/section_splitter.dart';

ParsedDocument _paperWithoutAbstractHeading() {
  DocumentBlock b(int i, DocumentBlockType t, String text, {int page = 1}) =>
      DocumentBlock(
        id: 'b$i',
        index: i,
        type: t,
        rawText: text,
        cleanText: text,
        pageNumber: page,
      );

  return ParsedDocument(
    paperId: 'p35',
    detectedTitle: 'Solar Microgrid Forecasting',
    detectedAuthors: const ['Utsav Siwakoti', 'Alex Chen'],
    sections: const [],
    blocks: [
      b(0, DocumentBlockType.title, 'Solar Microgrid Forecasting'),
      b(
        1,
        DocumentBlockType.bodyParagraph,
        'We forecast solar output across rural microgrids and reduce error by 7–10% [12] (Smith, 2020) https://example.com Fig. 2.',
      ),
      b(2, DocumentBlockType.sectionHeading, '1. Background'),
      b(
        3,
        DocumentBlockType.bodyParagraph,
        'Intermittent generation makes rural power planning challenging for communities.',
      ),
      b(4, DocumentBlockType.sectionHeading, '2. Data and Observations'),
      b(
        5,
        DocumentBlockType.bodyParagraph,
        'We gathered hourly irradiance measurements from twelve regional weather stations.',
        page: 2,
      ),
      b(6, DocumentBlockType.sectionHeading, '3. Findings'),
      b(
        7,
        DocumentBlockType.bodyParagraph,
        'Our forecasting model lowered daily balancing error consistently (p < 0.01) across all four seasons.',
        page: 3,
      ),
      b(8, DocumentBlockType.sectionHeading, '4. Implications'),
      b(
        9,
        DocumentBlockType.bodyParagraph,
        'Simpler sensors can still support reliable planning, though extreme storms remain a limitation.',
        page: 4,
      ),
    ],
    parsedAt: DateTime(2026, 12, 30),
  );
}

void main() {
  test(
    'DeterministicSectionSplitter recovers Abstract fallback and scrubs junk',
    () {
      final sections = const DeterministicSectionSplitter().split(
        _paperWithoutAbstractHeading(),
      );
      expect(sections.abstractText, isNotEmpty);
      expect(sections.abstractText, contains('7 to 10 percent'));
      expect(sections.abstractText, isNot(contains('[12]')));
      expect(sections.abstractText, isNot(contains('Smith')));
      expect(sections.abstractText, isNot(contains('https://')));
      expect(sections.abstractText, isNot(contains('Fig.')));
      expect(sections.introductionText, contains('Intermittent'));
      expect(sections.methodsText, contains('weather stations'));
      expect(sections.resultsText, contains('balancing error'));
      expect(sections.discussionText, contains('limitation'));
    },
  );

  test(
    'Summary Mode never stops at Title even without an Abstract heading',
    () {
      final segs = const SummaryModeBuilder().build(
        document: _paperWithoutAbstractHeading(),
        settings: const NarrationSettings(listeningMode: ListeningMode.summary),
      );
      final roles = segs.map((s) => s.modeRole).toSet();
      expect(
        roles,
        containsAll([
          'summary_title',
          'summary_abstract',
          'summary_results',
          'summary_discussion',
        ]),
      );
    },
  );

  test(
    'Podcast Mode builds concise 6-segment summarized episode free of junk',
    () {
      final segs = const PodcastModeBuilder().build(
        document: _paperWithoutAbstractHeading(),
        settings: const NarrationSettings(listeningMode: ListeningMode.podcast),
      );
      expect(segs.length, 6);
      final joined = segs.map((s) => s.spokenText).join(' ');
      expect(joined, isNot(contains('[12]')));
      expect(joined, isNot(contains('https://')));
      expect(joined, isNot(contains('p < 0.01')));
      expect(joined, isNot(contains('Fig.')));
    },
  );
}
