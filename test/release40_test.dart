import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/audio_player/speech_buffer.dart';
import 'package:research_reader/core/models/reading_rules.dart';
import 'package:research_reader/document_parser/layout_models.dart';
import 'package:research_reader/document_parser/vision_layout_engine.dart';

void main() {
  group('v4.0.0 VisionLayoutEngine (DocLayout-YOLO ONNX pipeline)', () {
    test('caps ONNX CPU threads at 2 so Kokoro never stalls', () {
      expect(VisionLayoutEngine.cpuThreadCap, 2);
    });

    test('maps Formula strictly to "See equation N in the paper." and unnumbered fallback', () {
      expect(
        VisionLayoutEngine.formatFormulaReplacement(r'E = mc^2 (1)'),
        'See equation 1 in the paper.',
      );
      expect(
        VisionLayoutEngine.formatFormulaReplacement(
          r'\sum_{i=1}^n x_i = \mu (4.2)',
        ),
        'See equation 4.2 in the paper.',
      );
      expect(
        VisionLayoutEngine.formatFormulaReplacement(r'\int_0^\infty f(x) dx'),
        'See the equation in the paper.',
      );
    });

    test('skips Footnote/Page-header/Page-footer/Table/Picture and reads Caption + Title + Text', () {
      final engine = VisionLayoutEngine();
      const page = ExtractedPageLayout(
        pageNumber: 1,
        pageWidth: 600,
        pageHeight: 800,
        spans: [
          ExtractedTextSpan(
            text: 'Running Header Journal 2026',
            left: 50,
            top: 10,
            right: 500,
            bottom: 25,
            fontSize: 9,
          ),
          ExtractedTextSpan(
            text: 'Sleep EEG Survey',
            left: 100,
            top: 60,
            right: 500,
            bottom: 90,
            fontSize: 18,
          ),
          ExtractedTextSpan(
            text: 'Raw body paragraph text.',
            left: 60,
            top: 150,
            right: 280,
            bottom: 220,
            fontSize: 11,
          ),
          ExtractedTextSpan(
            text: '92.4 95.1 0.88 0.91',
            left: 60,
            top: 300,
            right: 280,
            bottom: 380,
            fontSize: 9,
          ),
          ExtractedTextSpan(
            text: 'Table 1: Benchmark scores.',
            left: 60,
            top: 390,
            right: 280,
            bottom: 420,
            fontSize: 10,
          ),
          ExtractedTextSpan(
            text: 'x^2 + y^2 = z^2 (3)',
            left: 60,
            top: 480,
            right: 280,
            bottom: 520,
            fontSize: 11,
          ),
          ExtractedTextSpan(
            text: 'Footnote funding notice.',
            left: 60,
            top: 710,
            right: 280,
            bottom: 735,
            fontSize: 8,
          ),
          ExtractedTextSpan(
            text: 'Page 1 of 10',
            left: 250,
            top: 760,
            right: 350,
            bottom: 780,
            fontSize: 8,
          ),
        ],
      );

      const boxes = [
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.pageHeader,
          left: 0,
          top: 0,
          right: 1,
          bottom: 0.05,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.title,
          left: 0.1,
          top: 0.06,
          right: 0.9,
          bottom: 0.14,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.text,
          left: 0.05,
          top: 0.16,
          right: 0.5,
          bottom: 0.30,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.table,
          left: 0.05,
          top: 0.34,
          right: 0.5,
          bottom: 0.48,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.caption,
          left: 0.05,
          top: 0.48,
          right: 0.5,
          bottom: 0.55,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.formula,
          left: 0.05,
          top: 0.58,
          right: 0.5,
          bottom: 0.67,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.footnote,
          left: 0.05,
          top: 0.86,
          right: 0.5,
          bottom: 0.93,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.pageFooter,
          left: 0,
          top: 0.94,
          right: 1,
          bottom: 1.0,
        ),
      ];

      final mapped = engine.mapPageToSpeechSegments(page: page, boxes: boxes);
      final texts = mapped.map((m) => m.text).toList();
      expect(texts, [
        'Sleep EEG Survey',
        'Raw body paragraph text.',
        'Table 1: Benchmark scores.',
        'See equation 3 in the paper.',
      ]);
      expect(texts.join(' '), isNot(contains('92.4')));
      expect(texts.join(' '), isNot(contains('Footnote')));
      expect(texts.join(' '), isNot(contains('Running Header')));
      expect(texts.join(' '), isNot(contains('Page 1')));
      expect(texts.join(' '), isNot(contains('x^2')));

      final withFootnotes = engine.mapPageToSpeechSegments(
        page: page,
        boxes: boxes,
        skipFootnotes: false,
      );
      expect(
        withFootnotes.map((m) => m.text),
        contains('Footnote funding notice.'),
      );
    });

    test('runs Page 1 immediately, Pages 2+ lazily, and serves cached boxes instantly', () async {
      final engine = VisionLayoutEngine();
      final order = <int>[];
      final ready = <String>[];

      await engine.processDocumentLazy(
        pdfSha256: 'sha_demo_40',
        pageNumbers: const [1, 2, 3],
        detector: (p) async {
          order.add(p);
          return [
            LayoutBox(
              pageNumber: p,
              layoutClass: p == 1 ? DocLayoutClass.title : DocLayoutClass.text,
              left: 0.1,
              top: 0.1,
              right: 0.9,
              bottom: 0.2,
            ),
          ];
        },
        onPageReady: (p, boxes, cached) => ready.add('$p:$cached'),
      );

      expect(order, [1, 2, 3]);
      expect(ready, ['1:false', '2:false', '3:false']);

      // Reopen using JSON serialization/hydration cache -> 0 detector calls!
      final json = engine.serializePaperCache('sha_demo_40');
      final fresh = VisionLayoutEngine()
        ..hydratePaperCache('sha_demo_40', json);
      final secondOrder = <int>[];
      final secondReady = <String>[];
      await fresh.processDocumentLazy(
        pdfSha256: 'sha_demo_40',
        pageNumbers: const [1, 2, 3],
        detector: (p) async {
          secondOrder.add(p);
          return const [];
        },
        onPageReady: (p, boxes, cached) => secondReady.add('$p:$cached'),
      );
      expect(secondOrder, isEmpty);
      expect(secondReady, ['1:true', '2:true', '3:true']);
    });
  });

  group('v4.0.0 Instant Priority 0 & Lean ReadingRules', () {
    test(
      'SpeechBuffer has zero upfront buffer gate and 30s / 4-chunk lookahead',
      () {
        expect(SpeechBuffer.openingMs, 0);
        expect(SpeechBuffer.minTargetMs, 30000);
        expect(SpeechBuffer.minChunksAhead, 4);
      },
    );

    test('ReadingRules serializes cleanly with enableVisionLayout and zero LLM fields', () {
      const rules = ReadingRules(
        enableVisionLayout: true,
        readFootnotes: false,
      );
      final json = rules.toJson();
      final roundTrip = ReadingRules.fromJson(json);
      expect(roundTrip.enableVisionLayout, isTrue);
      expect(roundTrip.readFootnotes, isFalse);
      expect(json.containsKey('podcastHost'), isFalse);
      expect(json.containsKey('strictFactCheckNumbers'), isFalse);
    });
  });
}
