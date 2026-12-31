import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:research_reader/audio_player/audio_cache_manager.dart';
import 'package:research_reader/audio_player/narration_controller.dart';
import 'package:research_reader/audio_player/speech_buffer.dart';
import 'package:research_reader/core/models/app_settings.dart';
import 'package:research_reader/core/models/paper.dart';
import 'package:research_reader/core/models/parsed_document.dart';
import 'package:research_reader/core/utils/cancellation_token.dart';
import 'package:research_reader/core/utils/hash_utils.dart';
import 'package:research_reader/document_parser/layout_models.dart';
import 'package:research_reader/document_parser/scientific_document_parser.dart';
import 'package:research_reader/document_parser/vision_layout_engine.dart';
import 'package:research_reader/reading_engine/equation_detector.dart';
import 'package:research_reader/reading_engine/narration_pipeline.dart';
import 'package:research_reader/reading_engine/scientific_number_normalizer.dart';
import 'package:research_reader/speech_engine/model_download_manager.dart';
import 'package:research_reader/speech_engine/sherpa_onnx_engine.dart';
import 'package:research_reader/speech_engine/tts_worker_isolate.dart';
import 'package:research_reader/storage/database_helper.dart';
import 'package:research_reader/storage/repositories/research_repository.dart';

class _TestVoiceManager extends VoiceModelManager {
  _TestVoiceManager(this.dirPath);
  final String dirPath;

  @override
  Future<String?> getInstalledModelDirectory(VoiceProfile profile) async =>
      profile.engineType == VoiceEngineType.systemNative ? null : dirPath;
}

class _PriorityFakeBackend implements NeuralTtsBackend {
  int _loadCount = 0;
  String? _loadedKey;
  bool _warm = false;
  int _warmupCount = 0;
  int cancelCalls = 0;
  final List<(String text, TtsJobPriority priority)> calls = [];
  Completer<void>? backgroundGate;
  int clipDurationMs = 5000;

  @override
  bool get isNativeSupported => true;
  @override
  String? get loadedModelKey => _loadedKey;
  @override
  int get modelLoadCount => _loadCount;
  @override
  bool get isWarmedUp => _warm;
  @override
  int get warmupSynthesisCount => _warmupCount;
  @override
  String get activeExecutionProvider => 'cpu';
  @override
  int get maxConcurrentWorkers => 2;
  @override
  String? get lastError => null;

  @override
  Future<bool> prewarmModel({
    required VoiceProfile profile,
    required String modelDir,
    bool useExperimentalNnapi = false,
  }) async {
    final key = '${profile.engineType.name}:$modelDir';
    if (_loadedKey != key) {
      _loadedKey = key;
      _loadCount++;
    }
    if (!_warm) {
      _warm = true;
      _warmupCount++;
    }
    return true;
  }

  @override
  Future<SynthesizedAudioResult?> synthesize({
    required VoiceProfile profile,
    required String modelDir,
    required String text,
    required double speed,
    int trailingSilenceMs = 350,
    bool useExperimentalNnapi = false,
    TtsJobPriority priority = TtsJobPriority.instant,
    CancellationToken? cancelToken,
  }) async {
    await prewarmModel(profile: profile, modelDir: modelDir);
    calls.add((text, priority));
    if (priority == TtsJobPriority.backgroundBake && backgroundGate != null) {
      await backgroundGate!.future;
    }
    if (cancelToken?.isCancelled == true) return null;
    // Generate valid non-silent PCM16 WAV of length matching clipDurationMs
    final sampleCount = (24000 * 0.25).round();
    final samples = Float32List.fromList(
      List<double>.generate(sampleCount, (i) => i % 40 < 20 ? 0.2 : -0.2),
    );
    return SynthesizedAudioResult(
      wavBytes: WavEncoder.encodePcm16(
        samples: samples,
        sampleRate: 24000,
        trailingSilenceMs: 0,
      ),
      sampleRate: 24000,
      durationMs: clipDurationMs,
    );
  }

  @override
  void cancelPending() => cancelCalls++;

  @override
  Future<void> dispose() async {}
}

void main() {
  group('v4.3.0 Instant Priority-0, 60s Prefetch & Multi-Page Guard', () {
    late Directory tempDir;
    late DatabaseHelper dbHelper;
    late ResearchRepository repo;
    late AudioCacheManager cache;
    late _PriorityFakeBackend backend;
    late NarrationController controller;

    setUp(() async {
      DatabaseHelper.ensureFfiInitialized();
      tempDir = await Directory.systemTemp.createTemp('rr_v43_test_');
      dbHelper = DatabaseHelper(
        customPath: p.join(tempDir.path, 'test_v43.db'),
      );
      repo = ResearchRepository(dbHelper);
      cache = AudioCacheManager(repo, customCacheDir: tempDir.path);
      backend = _PriorityFakeBackend();
      controller = NarrationController(
        repository: repo,
        audioCache: cache,
        voiceModelManager: _TestVoiceManager(tempDir.path),
        neuralBackend: backend,
        enablePlatformAudio: false,
      );
      controller.updateSettings(
        const NarrationSettings(smartPreparation: false),
      );
    });

    tearDown(() async {
      controller.dispose();
      await dbHelper.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('Priority 0 click cancels stale lookahead and builds up to 60s ready ahead', () async {
      expect(SpeechBuffer.openingMs, 0);
      expect(SpeechBuffer.minTargetMs, 60000);
      expect(SpeechBuffer.maxSegments, greaterThanOrEqualTo(64));

      final paper = Paper(
        id: 'p_v43',
        title: 'Concurrent Prefetch Paper',
        fileName: 'prefetch.pdf',
        filePath: p.join(tempDir.path, 'prefetch.pdf'),
        fileHash: 'hash_v43_prefetch',
        pageCount: 3,
        importedAt: DateTime.now(),
      );
      await repo.upsertPaper(paper);

      final blocks = [
        for (var i = 0; i < 16; i++)
          DocumentBlock(
            id: 'b_$i',
            index: i,
            type: DocumentBlockType.bodyParagraph,
            rawText: 'Sentence number $i describes measured findings.',
            cleanText: 'Sentence number $i describes measured findings.',
            pageNumber: (i ~/ 6) + 1,
          ),
      ];
      final doc = ParsedDocument(
        paperId: paper.id,
        detectedTitle: paper.title,
        detectedAuthors: const ['Utsav Siwakoti'],
        sections: const [],
        blocks: blocks,
        pageCount: 3,
        parsedAt: DateTime.now(),
      );

      await controller.loadPaper(paper: paper, document: doc, autoPlay: false);

      // Gate background lookahead to verify Priority-0 click cancels it immediately
      backend.backgroundGate = Completer<void>();
      await controller.playFromSegmentIndex(0);
      expect(controller.isPlaying, isTrue);
      expect(controller.currentIndex, 0);

      final cancelsBeforeJump = backend.cancelCalls;
      await controller.playFromSegmentIndex(5);
      expect(backend.cancelCalls, greaterThan(cancelsBeforeJump));
      expect(controller.currentIndex, 5);
      expect(controller.isPlaying, isTrue);

      // Release background lookahead and verify it fills to >= 50s ready ahead
      final gate = backend.backgroundGate!;
      backend.backgroundGate = null;
      gate.complete();
      for (var i = 0; i < 40; i++) {
        if (controller.bufferSecondsAhead >= 50.0) break;
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }

      expect(controller.bufferSecondsAhead, greaterThanOrEqualTo(50.0));
      expect(controller.neuralModelLoadCount, 1);

      // Verify delayed Page-1 streaming callback cannot downgrade full multi-page doc
      final pageOneOnly = ParsedDocument(
        paperId: paper.id,
        detectedTitle: paper.title,
        detectedAuthors: const ['Utsav Siwakoti'],
        sections: const [],
        blocks: blocks.where((b) => b.pageNumber == 1).toList(),
        pageCount: 3,
        parsedAt: DateTime.now(),
      );
      await controller.startStreamingFromPageOne(
        quickPaper: paper,
        pageOneDocument: pageOneOnly,
      );
      expect(
        controller.activeDocument!.blocks.any((b) => b.pageNumber > 1),
        isTrue,
      );
    });
  });

  group('v4.3.0 Scientific Layout, Masking, Filtering & Schema Cache', () {
    test('two-column PDF with centered spanning title reads Column 1 -> Column 2 strictly', () {
      final spans = <ExtractedTextSpan>[
        // Centered spanning title (width 0.56, left 0.22, right 0.78)
        const ExtractedTextSpan(
          text: 'Quantum Sleep Decoding',
          left: 135,
          top: 40,
          right: 477,
          bottom: 66,
          fontSize: 20,
        ),
        // Author metadata + affiliation + email + DOI + arXiv
        const ExtractedTextSpan(
          text: 'Alice Smith, Bob Jones',
          left: 160,
          top: 76,
          right: 450,
          bottom: 92,
          fontSize: 11,
        ),
        const ExtractedTextSpan(
          text: 'Department of Engineering, MIT, alice@mit.edu, ORCID 0000-0001-2345-6789',
          left: 90,
          top: 98,
          right: 520,
          bottom: 110,
          fontSize: 9,
        ),
        const ExtractedTextSpan(
          text: 'arXiv:2612.01234v1 · DOI: 10.1000/xyz · Received 12 May 2026',
          left: 90,
          top: 114,
          right: 520,
          bottom: 126,
          fontSize: 8,
        ),
        const ExtractedTextSpan(
          text: 'Abstract',
          left: 50,
          top: 150,
          right: 120,
          bottom: 164,
          fontSize: 12,
        ),
        // Column 1 lines
        for (var i = 0; i < 4; i++)
          ExtractedTextSpan(
            text: 'Left col line ${i + 1} has clear clinical meaning.',
            left: 50,
            top: 180.0 + i * 24.0,
            right: 280,
            bottom: 194.0 + i * 24.0,
            fontSize: 10,
          ),
        // Column 2 lines
        for (var i = 0; i < 4; i++)
          ExtractedTextSpan(
            text: 'Right col line ${i + 1} continues the argument.',
            left: 330,
            top: 180.0 + i * 24.0,
            right: 560,
            bottom: 194.0 + i * 24.0,
            fontSize: 10,
          ),
      ];

      final doc = const ScientificDocumentParser().parse(
        paperId: 'two_col_v43',
        layout: ExtractedDocumentLayout(
          pages: [
            ExtractedPageLayout(
              pageNumber: 1,
              pageWidth: 612,
              pageHeight: 792,
              spans: spans,
            ),
          ],
        ),
      );

      final queue = const NarrationPipeline().buildQueue(
        document: doc,
        settings: const NarrationSettings(),
      );
      expect(
        queue.first.displayText,
        'Quantum Sleep Decoding. By Alice Smith et al.',
      );
      final joined = queue.map((s) => s.displayText).join(' ');
      expect(joined, isNot(contains('Bob Jones')));
      expect(joined, isNot(contains('alice@mit.edu')));
      expect(joined, isNot(contains('ORCID')));
      expect(joined, isNot(contains('arXiv:')));
      expect(joined, isNot(contains('Received 12 May')));
      expect(
        joined.indexOf('Left col line 4'),
        lessThan(joined.indexOf('Right col line 1')),
      );
    });

    test('masks Picture/Table interior spans (>=30% area or center) while preserving captions and Formula replacements', () {
      final engine = VisionLayoutEngine();
      const page = ExtractedPageLayout(
        pageNumber: 1,
        pageWidth: 600,
        pageHeight: 800,
        spans: [
          ExtractedTextSpan(
            text: 'Body text before figure.',
            left: 40,
            top: 80,
            right: 260,
            bottom: 104,
            fontSize: 10,
          ),
          // Axis label sitting inside Picture box
          ExtractedTextSpan(
            text: '0 20 40 60 Epoch Axis',
            left: 60,
            top: 150,
            right: 220,
            bottom: 170,
            fontSize: 8,
          ),
          // Legend span >= 30% overlapping Table box
          ExtractedTextSpan(
            text: 'Model A 91.2 94.8',
            left: 200,
            top: 320,
            right: 360,
            bottom: 340,
            fontSize: 9,
          ),
          ExtractedTextSpan(
            text: 'Figure 1: Training loss curve.',
            left: 40,
            top: 260,
            right: 260,
            bottom: 280,
            fontSize: 9,
          ),
          ExtractedTextSpan(
            text: 'a + b = c (7)',
            left: 40,
            top: 420,
            right: 260,
            bottom: 450,
            fontSize: 11,
          ),
          ExtractedTextSpan(
            text: 'x + y',
            left: 40,
            top: 500,
            right: 260,
            bottom: 530,
            fontSize: 11,
          ),
          // Column 2 text
          ExtractedTextSpan(
            text: 'Second column conclusion.',
            left: 340,
            top: 120,
            right: 560,
            bottom: 144,
            fontSize: 10,
          ),
        ],
      );

      const boxes = [
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.text,
          left: 0.05,
          top: 0.08,
          right: 0.46,
          bottom: 0.25,
          columnIndex: 0,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.picture,
          left: 0.06,
          top: 0.16,
          right: 0.45,
          bottom: 0.30,
          columnIndex: 0,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.caption,
          left: 0.05,
          top: 0.31,
          right: 0.46,
          bottom: 0.37,
          columnIndex: 0,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.text,
          left: 0.05,
          top: 0.38,
          right: 0.46,
          bottom: 0.46,
          columnIndex: 0,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.table,
          left: 0.06,
          top: 0.39,
          right: 0.46,
          bottom: 0.45,
          columnIndex: 0,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.formula,
          left: 0.05,
          top: 0.50,
          right: 0.46,
          bottom: 0.58,
          columnIndex: 0,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.formula,
          left: 0.05,
          top: 0.60,
          right: 0.46,
          bottom: 0.68,
          columnIndex: 0,
        ),
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.text,
          left: 0.54,
          top: 0.12,
          right: 0.95,
          bottom: 0.22,
          columnIndex: 1,
        ),
      ];

      final mapped = engine.mapPageToSpeechSegments(page: page, boxes: boxes);
      final texts = mapped.map((m) => m.text).toList();
      expect(texts, [
        'Body text before figure.',
        'Figure 1: Training loss curve.',
        'See equation 7 in the paper.',
        'See the equation in the paper.',
        'Second column conclusion.',
      ]);
      expect(texts.join(' '), isNot(contains('Epoch Axis')));
      expect(texts.join(' '), isNot(contains('91.2')));
    });

    test('invalidates stale layout cache schema versions cleanly', () {
      final engine = VisionLayoutEngine();
      // Legacy JSON without schemaVersion must be rejected & cleared
      expect(engine.hydratePaperCache('old_hash', '{"1":[]}'), isFalse);
      expect(engine.getCachedPageBoxes('old_hash', 1), isNull);

      // Mismatched schema version must be rejected
      expect(
        engine.hydratePaperCache(
          'old_hash',
          '{"schemaVersion":1,"pages":{"1":[]}}',
        ),
        isFalse,
      );

      // Current schema version hydrates cleanly
      engine.cachePageBoxes('new_hash', 1, const [
        LayoutBox(
          pageNumber: 1,
          layoutClass: DocLayoutClass.title,
          left: 0.1,
          top: 0.05,
          right: 0.9,
          bottom: 0.12,
        ),
      ]);
      final serialized = engine.serializePaperCache('new_hash');
      final fresh = VisionLayoutEngine();
      expect(fresh.hydratePaperCache('new_hash', serialized), isTrue);
      expect(fresh.getCachedPageBoxes('new_hash', 1), isNotEmpty);

      // ParsedDocument legacy JSON defaults layoutSchemaVersion to 0
      final legacyDoc = ParsedDocument.fromJsonString(
        '{"paperId":"p1","detectedTitle":"Old","detectedAuthors":[],"sections":[],"blocks":[],"parsedAt":"2026-01-01T00:00:00Z"}',
      );
      expect(legacyDoc.layoutSchemaVersion, 0);
      expect(
        legacyDoc.layoutSchemaVersion <
            ParsedDocument.currentLayoutSchemaVersion,
        isTrue,
      );
    });

    test('preserves math exponents, normalizes ranges before punctuation, and matches formula text', () {
      const normalizer = ScientificNumberNormalizer();
      expect(normalizer.normalizeForSpeech('7–10%'), '7 to 10 percent');
      expect(normalizer.normalizeForSpeech('2020–2024'), '2020 to 2024');
      expect(
        const EquationDetector().processStandaloneEquation(
          r'x^2 + y^2 = z^2',
          EquationReadingMode.explain,
        ),
        'See the equation in the paper.',
      );

      // Geometry-based superscript citation stripped while Unicode exponent cm⁻³ kept
      final spans = cleanRaisedSpans(const [
        ExtractedTextSpan(
          text: 'accuracy',
          left: 10,
          top: 100,
          right: 60,
          bottom: 112,
          fontSize: 12,
        ),
        ExtractedTextSpan(
          text: '1,2',
          left: 61,
          top: 96,
          right: 72,
          bottom: 104,
          fontSize: 8,
        ),
        ExtractedTextSpan(
          text: 'cm',
          left: 100,
          top: 100,
          right: 118,
          bottom: 112,
          fontSize: 12,
        ),
        ExtractedTextSpan(
          text: '⁻³',
          left: 119,
          top: 96,
          right: 129,
          bottom: 104,
          fontSize: 8,
        ),
        ExtractedTextSpan(
          text: '10',
          left: 150,
          top: 100,
          right: 164,
          bottom: 112,
          fontSize: 12,
        ),
        ExtractedTextSpan(
          text: '5',
          left: 165,
          top: 96,
          right: 170,
          bottom: 104,
          fontSize: 8,
        ),
      ]);
      final combined = spans.map((s) => s.text).join(' ');
      expect(combined, isNot(contains('1,2')));
      expect(combined, contains('cm^-3'));
      expect(combined, contains('10^5'));
    });

    test('computes DocLayout-YOLO 1024 letterbox parameters accurately', () {
      final lb = VisionLayoutEngine.computeLetterbox(612, 792);
      expect(lb.targetSize, 1024);
      expect(lb.scale, closeTo(1024 / 792, 1e-6));
      expect(lb.padY, closeTo(0, 1e-6));
      expect(lb.padX, greaterThan(0));
    });
  });
}
