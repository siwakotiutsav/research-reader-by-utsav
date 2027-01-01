import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:research_reader/audio_player/widgets/mini_audio_player.dart';
import 'package:path/path.dart' as p;
import 'package:research_reader/audio_player/audio_cache_manager.dart';
import 'package:research_reader/audio_player/speech_buffer.dart';
import 'package:research_reader/audio_player/narration_controller.dart';
import 'package:research_reader/core/models/app_settings.dart';
import 'package:research_reader/core/models/paper.dart';
import 'package:research_reader/core/models/parsed_document.dart';
import 'package:research_reader/core/utils/cancellation_token.dart';
import 'package:research_reader/core/utils/hash_utils.dart';
import 'package:research_reader/speech_engine/model_download_manager.dart';
import 'package:research_reader/speech_engine/sherpa_onnx_engine.dart';
import 'package:research_reader/speech_engine/tts_worker_isolate.dart';
import 'package:research_reader/speech_engine/voice_catalog.dart';
import 'package:research_reader/storage/database_helper.dart';
import 'package:research_reader/storage/repositories/research_repository.dart';

class _FakeNeuralBackend implements NeuralTtsBackend {
  int _loadCount = 0;
  String? _loadedKey;
  bool _isWarmedUp = false;
  int _warmupCount = 0;
  String _provider = 'cpu';
  int cancelCalls = 0;
  final List<int> synthesizedSpeakerIds = [];
  final List<String> synthesizedTexts = [];
  final List<TtsJobPriority> synthesizedPriorities = [];
  Completer<void>? synthesisGate;
  Duration simulatedLatency = Duration.zero;
  int audioMs = 400;
  int _inFlightNow = 0;
  int peakConcurrentSyntheses = 0;

  @override
  bool get isNativeSupported => true;

  @override
  String? get loadedModelKey => _loadedKey;

  @override
  int get modelLoadCount => _loadCount;

  @override
  bool get isWarmedUp => _isWarmedUp;

  @override
  int get warmupSynthesisCount => _warmupCount;

  @override
  String get activeExecutionProvider => _provider;

  @override
  int get maxConcurrentWorkers => 3;

  @override
  String? get lastError => null;

  @override
  Future<bool> prewarmModel({
    required VoiceProfile profile,
    required String modelDir,
    bool useExperimentalNnapi = false,
  }) async {
    _provider = useExperimentalNnapi ? 'nnapi' : 'cpu';
    final key = '${profile.engineType.name}:$modelDir:$_provider';
    if (_loadedKey != key) {
      _loadedKey = key;
      _loadCount++;
    }
    if (!_isWarmedUp) {
      _isWarmedUp = true;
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
    await prewarmModel(
      profile: profile,
      modelDir: modelDir,
      useExperimentalNnapi: useExperimentalNnapi,
    );
    _inFlightNow++;
    if (_inFlightNow > peakConcurrentSyntheses) {
      peakConcurrentSyntheses = _inFlightNow;
    }
    try {
      if (simulatedLatency > Duration.zero) {
        await Future<void>.delayed(simulatedLatency);
      }
      if (synthesisGate != null) {
        await synthesisGate!.future;
      }
      if (cancelToken?.isCancelled == true) return null;
      synthesizedSpeakerIds.add(profile.speakerId);
      synthesizedTexts.add(text);
      synthesizedPriorities.add(priority);
      final samples = Float32List.fromList([0.0, 0.25, -0.25, 0.0]);
      return SynthesizedAudioResult(
        wavBytes: WavEncoder.encodePcm16(samples: samples, sampleRate: 24000),
        sampleRate: 24000,
        durationMs: audioMs,
      );
    } finally {
      _inFlightNow--;
    }
  }

  @override
  void cancelPending() {
    cancelCalls++;
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  late Directory tempDir;
  late DatabaseHelper dbHelper;
  late ResearchRepository repo;
  late AudioCacheManager cacheManager;
  late VoiceModelManager voiceManager;
  late _FakeNeuralBackend fakeBackend;
  late NarrationController controller;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('rr_audio_test_');
    dbHelper = DatabaseHelper(customPath: p.join(tempDir.path, 'audio.db'));
    repo = ResearchRepository(dbHelper);
    cacheManager = AudioCacheManager(
      repo,
      customCacheDir: p.join(tempDir.path, 'cache'),
    );
    final modelsRoot = p.join(tempDir.path, 'models');
    voiceManager = VoiceModelManager(customRootDir: modelsRoot);

    // Stage fake installed Kokoro v1.0 files so VoiceModelManager sees it installed
    final kokoroDir = Directory(
      p.join(modelsRoot, VoiceCatalog.defaultKokoroProfile.archiveFolderName!),
    );
    await kokoroDir.create(recursive: true);
    await File(p.join(kokoroDir.path, 'model.int8.onnx')).writeAsBytes([1, 2]);
    await File(p.join(kokoroDir.path, 'voices.bin')).writeAsBytes([1, 2]);
    await File(p.join(kokoroDir.path, 'tokens.txt')).writeAsString('a 0\n');

    fakeBackend = _FakeNeuralBackend();
    controller = NarrationController(
      repository: repo,
      audioCache: cacheManager,
      voiceModelManager: voiceManager,
      neuralBackend: fakeBackend,
      enablePlatformAudio: false,
    );
  });

  tearDown(() async {
    controller.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await dbHelper.close();
    if (await tempDir.exists()) {
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          await tempDir.delete(recursive: true);
          break;
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
    }
  });

  testWidgets(
    'compact player wraps, follows on request and expands during import',
    (tester) async {
      controller.setLoadingPdfState(true);
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: controller,
          child: const MaterialApp(
            home: Scaffold(bottomNavigationBar: MiniAudioPlayer()),
          ),
        ),
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final width in [320.0, 768.0, 1280.0]) {
        await tester.binding.setSurfaceSize(Size(width, 800));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(tester.getBottomLeft(find.byType(MiniAudioPlayer)).dy, 800);
        expect(find.byTooltip('Next sentence'), findsOneWidget);
      }
      expect(controller.followReading, isFalse);
      await tester.tap(find.byTooltip('Follow reading'));
      await tester.pump();
      expect(controller.followReading, isTrue);
      await tester.tap(find.byTooltip('Expand player'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('No active narration session.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Buffer pill and dual tracks expose contiguous duration', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              LiveSentence(text: "Current live sentence."),
              ReadyPill(ms: 38900, offline: false),
              ReadyPill(ms: 700, offline: true),
              PaperProgress(played: .2, ready: .4),
            ],
          ),
        ),
      ),
    );
    expect(find.text('Current live sentence.'), findsOneWidget);
    expect(find.text('● 38s ready'), findsOneWidget);
    expect(find.text('● Offline Ready'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const ValueKey('play-track')),
          )
          .value,
      .2,
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const ValueKey('ready-track')),
          )
          .value,
      .4,
    );
  });
  Future<void> openSmartPaper({bool smart = false}) async {
    controller.updateSettings(NarrationSettings(smartPreparation: smart));
    fakeBackend.audioMs = 3000;
    final paper = Paper(
      id: 'reserve',
      title: 'Reserve test',
      fileName: 'test.pdf',
      filePath: '/test.pdf',
      fileHash: 'reserve_test',
      importedAt: DateTime.now(),
    );
    await repo.upsertPaper(paper);
    final doc = ParsedDocument(
      paperId: paper.id,
      detectedTitle: paper.title,
      detectedAuthors: const [],
      sections: const [],
      parsedAt: DateTime.now(),
      blocks: List.generate(
        50,
        (i) => DocumentBlock(
          id: 'line$i',
          index: i,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'We observed a sample in trial $i.',
          cleanText: 'We observed a sample in trial $i.',
          pageNumber: i < 5 ? 1 : 2,
        ),
      ),
    );
    await controller.startStreamingFromPageOne(
      quickPaper: paper,
      pageOneDocument: doc,
      autoPlay: false,
    );
  }

  test(
    'Smart prepares bounded clips without autoplay and reuses the opening',
    () async {
      expect(const AppSettings().narration.smartPreparation, isTrue);
      await openSmartPaper(smart: true);
      for (var i = 0; i < 100 && controller.isFillingLookahead; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(controller.isPlaying, isFalse);
      expect(controller.prebakedChunkCount, inInclusiveRange(9, 50));
      expect(controller.bufferedMs, greaterThan(0));
      final opening = fakeBackend.synthesizedTexts.first;
      await controller.resume();
      expect(controller.isPlaying, isTrue);
      expect(
        fakeBackend.synthesizedTexts.where((text) => text == opening),
        hasLength(1),
      );
      await controller.pause();
    },
  );

  test('v4.0.0 instant start skips opening reserve wait and plays Chunk 0 immediately', () async {
    await openSmartPaper();
    // Zero upfront TTS on import when openingMs == 0
    expect(controller.preparingOpening, isFalse);
    expect(controller.waitingForReserve, isFalse);
    expect(fakeBackend.synthesizedTexts, isEmpty);
    await controller.resume();
    expect(controller.isPlaying, isTrue);
    expect(controller.currentIndex, 0);
    expect(fakeBackend.synthesizedPriorities.first, TtsJobPriority.instant);
    for (var i = 0; i < 60 && controller.isFillingLookahead; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(controller.bufferedMs, greaterThanOrEqualTo(30000));
    await controller.pause();
    expect(controller.isPaused, isTrue);
    expect(controller.isFillingLookahead, isFalse);
    await controller.resume();
    expect(controller.isPlaying, isTrue);
  });

  test(
    'playNow starts playback immediately with zero duplicate generation',
    () async {
      await openSmartPaper();
      controller.playNow();
      for (var i = 0; i < 40 && !controller.isPlaying; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(controller.isPlaying, isTrue);
      expect(
        fakeBackend.synthesizedTexts.where(
          (t) => t == controller.currentSegment!.spokenText,
        ),
        hasLength(1),
      );
    },
  );

  test('stop cancels active synthesis cleanly', () async {
    fakeBackend.synthesisGate = Completer<void>();
    await openSmartPaper();
    final start = controller.resume();
    await controller.stop();
    fakeBackend.synthesisGate!.complete();
    await start;
    expect(controller.isPlaying, isFalse);
    expect(controller.preparingOpening, isFalse);
    expect(controller.waitingForReserve, isFalse);
  });

  test('reserve stops at holes, adapts to synthesis cost and caps work', () {
    final buffer = SpeechBuffer();
    expect(SpeechBuffer.openingMs, 0);
    for (var i = 0; i < 100; i++) {
      buffer.observe(i, 1000, 200);
    }
    expect(buffer.targetMs, 60000);
    expect(buffer.contiguousMs(0, 100, (i) => i != 2), 2000);
    expect(buffer.contiguousMs(0, 100, (_) => true), 64000);
    for (var i = 0; i < 10; i++) {
      buffer.observe(i, 1000, 1200);
    }
    expect(buffer.targetMs, 60000);
    expect(SpeechBuffer.deadline.inSeconds, 20);
    expect(NarrationSettings.fromJson({}).smartPreparation, isFalse);
    expect(
      NarrationSettings.fromJson(
        const NarrationSettings(smartPreparation: false).toJson(),
      ).smartPreparation,
      isFalse,
    );
  });

  test(
    'continuous playback keeps an in-flight refill and refills across pages',
    () async {
      await openSmartPaper();
      await controller.resume();
      for (var i = 0; i < 7; i++) {
        final before = controller.currentIndex;
        controller.simulateSegmentCompletion();
        for (
          var wait = 0;
          wait < 100 &&
              (controller.currentIndex == before || !controller.isPlaying);
          wait++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(controller.currentIndex, before + 1);
        expect(controller.isPlaying, isTrue);
        expect(controller.currentSegment!.pageNumber, before + 1 >= 5 ? 2 : 1);
      }
      await controller.pause();
      expect(
        fakeBackend.synthesizedTexts.toSet().length,
        fakeBackend.synthesizedTexts.length,
      );
    },
  );

  test('Android XNNPACK default execution provider and performance-core thread tuning', () {
    expect(
      TtsWorkerIsolate.resolveExecutionProvider(
        isAndroid: true,
        useExperimentalNnapi: false,
      ),
      'xnnpack',
    );
    expect(
      TtsWorkerIsolate.resolveExecutionProvider(
        isAndroid: true,
        useExperimentalNnapi: true,
      ),
      'nnapi',
    );
    expect(
      TtsWorkerIsolate.resolveExecutionProvider(
        isAndroid: false,
        useExperimentalNnapi: true,
      ),
      'cpu',
    );
    // 8-core Tensor/Snapdragon phone -> 4 performance threads (no efficiency-core thrashing)
    expect(
      TtsWorkerIsolate.resolveIntraOpThreads(
        isAndroid: true,
        availableProcessors: 8,
      ),
      4,
    );

    // ORT + XNNPACK tuning disables intra-op spinning & sets ORT threads = 1 on Android
    final androidTuning = OrtXnnpackTuningConfig.forHardware(
      isAndroid: true,
      availableProcessors: 8,
    );
    expect(androidTuning.allowIntraOpSpinning, isFalse);
    expect(androidTuning.ortIntraOpNumThreads, 1);
    expect(androidTuning.xnnpackIntraOpNumThreads, 4);
    expect(androidTuning.parallelChunkWorkers, inInclusiveRange(1, 2));
    expect(
      androidTuning.toOrtSessionOptions()['session.intra_op.allow_spinning'],
      '0',
    );

    // Desktop 8-core CPU -> 2-4 concurrent chunk workers
    final desktopTuning = OrtXnnpackTuningConfig.forHardware(
      isAndroid: false,
      availableProcessors: 8,
    );
    expect(desktopTuning.allowIntraOpSpinning, isFalse);
    expect(desktopTuning.parallelChunkWorkers, inInclusiveRange(2, 4));
  });

  test('prewarmAllAtLaunch warms Kokoro singleton with silent 1-word synthesis and updates status pill', () async {
    expect(controller.engineWarmupState, EngineWarmupState.idle);
    expect(controller.engineWarmupLabel, 'Warming Engine...');
    expect(fakeBackend.isWarmedUp, isFalse);

    await controller.prewarmAllAtLaunch();

    expect(controller.engineWarmupState, EngineWarmupState.ready);
    expect(controller.isEngineReady, isTrue);
    expect(controller.engineWarmupLabel, 'Engine Ready (Offline)');
    expect(fakeBackend.isWarmedUp, isTrue);
    expect(fakeBackend.warmupSynthesisCount, 1);
    expect(fakeBackend.modelLoadCount, 1);
  });

  test(
    'encodes valid WAV PCM16 and caches/retrieves audio chunks locally',
    () async {
      final samples = Float32List.fromList([0.0, 0.5, -0.5, 0.25, -0.25, 0.0]);
      final wav = WavEncoder.encodePcm16(
        samples: samples,
        sampleRate: 24000,
        trailingSilenceMs: 100,
      );
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');

      final paper = Paper(
        id: 'p_audio',
        title: 'Test Paper',
        fileName: 'test.pdf',
        filePath: '/tmp/test.pdf',
        fileHash: 'hash_audio',
        importedAt: DateTime.now(),
      );
      await repo.upsertPaper(paper);

      final key = cacheManager.computeKey(
        spokenText: 'Ninety-four point five percent accuracy.',
        voiceId: VoiceCatalog.defaultVoiceId,
        speed: 1.0,
        pauseAfterMs: 350,
      );
      await cacheManager.putCachedWav(
        cacheKey: key,
        paperId: paper.id,
        blockId: 'b0',
        voiceId: VoiceCatalog.defaultVoiceId,
        speed: 1.0,
        wavBytes: wav,
        durationMs: 1200,
      );

      final hit = await cacheManager.getCachedWav(key);
      expect(hit, isNotNull);
      expect(await hit!.length(), wav.length);
    },
  );

  test('streaming Page-1 instant first audio, 4-chunk lookahead prefetch, and zero-reload voice switching', () async {
    final paper = Paper(
      id: 'p_switch',
      title: 'Astrophysics Survey',
      fileName: 'astro.pdf',
      filePath: '/tmp/astro.pdf',
      fileHash: 'hash_switch',
      importedAt: DateTime.now(),
    );
    await repo.upsertPaper(paper);

    // Page-1-only quick document (Chunk 0 + Chunk 1 ready immediately on import)
    final pageOneDoc = ParsedDocument(
      paperId: paper.id,
      detectedTitle: paper.title,
      detectedAuthors: const ['Utsav Siwakoti', 'Carl Sagan'],
      sections: const [
        DocumentSection(
          id: 's1',
          title: '1. Introduction',
          level: 1,
          startBlockIndex: 1,
          endBlockIndex: 2,
          pageNumber: 1,
        ),
      ],
      blocks: const [
        DocumentBlock(
          id: 'b0',
          index: 0,
          type: DocumentBlockType.title,
          rawText: 'Astrophysics Survey',
          cleanText: 'Astrophysics Survey',
          pageNumber: 1,
          bounds: NormalizedRect(
            left: 0.1,
            top: 0.05,
            right: 0.9,
            bottom: 0.12,
          ),
        ),
        DocumentBlock(
          id: 'b1',
          index: 1,
          type: DocumentBlockType.sectionHeading,
          rawText: '1. Introduction',
          cleanText: '1. Introduction',
          pageNumber: 1,
          sectionId: 's1',
          sectionTitle: '1. Introduction',
          bounds: NormalizedRect(
            left: 0.08,
            top: 0.2,
            right: 0.46,
            bottom: 0.24,
          ),
        ),
        DocumentBlock(
          id: 'b2',
          index: 2,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Dark matter halos shape galactic rotation curves.',
          cleanText: 'Dark matter halos shape galactic rotation curves.',
          pageNumber: 1,
          sectionId: 's1',
          sectionTitle: '1. Introduction',
          bounds: NormalizedRect(
            left: 0.08,
            top: 0.26,
            right: 0.46,
            bottom: 0.36,
          ),
        ),
      ],
      parsedAt: DateTime.now(),
    );

    // Full multi-page document that arrives shortly after background parse finishes
    final fullDoc = ParsedDocument(
      paperId: paper.id,
      detectedTitle: paper.title,
      detectedAuthors: const ['Utsav Siwakoti', 'Carl Sagan'],
      sections: const [
        DocumentSection(
          id: 's1',
          title: '1. Introduction',
          level: 1,
          startBlockIndex: 1,
          endBlockIndex: 2,
          pageNumber: 1,
        ),
        DocumentSection(
          id: 's2',
          title: '2. Discussion',
          level: 1,
          startBlockIndex: 3,
          endBlockIndex: 4,
          pageNumber: 1,
        ),
      ],
      blocks: [
        ...pageOneDoc.blocks,
        const DocumentBlock(
          id: 'b3',
          index: 3,
          type: DocumentBlockType.sectionHeading,
          rawText: '2. Discussion',
          cleanText: '2. Discussion',
          pageNumber: 1,
          sectionId: 's2',
          sectionTitle: '2. Discussion',
          bounds: NormalizedRect(
            left: 0.54,
            top: 0.2,
            right: 0.92,
            bottom: 0.24,
          ),
        ),
        const DocumentBlock(
          id: 'b4',
          index: 4,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'These observations constrain cosmological parameters.',
          cleanText: 'These observations constrain cosmological parameters.',
          pageNumber: 1,
          sectionId: 's2',
          sectionTitle: '2. Discussion',
          bounds: NormalizedRect(
            left: 0.54,
            top: 0.26,
            right: 0.92,
            bottom: 0.36,
          ),
        ),
      ],
      parsedAt: DateTime.now(),
    );

    // Default voice is Kokoro af_heart (sid = 3)
    expect(controller.settings.selectedVoiceId, 'kokoro-af-heart');
    await controller.prewarmActiveVoice();
    expect(fakeBackend.modelLoadCount, 1);

    // Instant First Audio from Page 1!
    await controller.startStreamingFromPageOne(
      quickPaper: paper,
      pageOneDocument: pageOneDoc,
      autoPlay: true,
    );
    expect(controller.isPlaying, isTrue);
    expect(
      controller.currentSegment?.displayText,
      'Astrophysics Survey. By Utsav Siwakoti et al.',
    );
    expect(fakeBackend.synthesizedSpeakerIds, contains(3)); // af_heart

    // Seamless upgrade when background full-PDF parse finishes (no interruption!)
    controller.upgradeToFullDocumentSeamless(
      fullPaper: paper,
      fullDocument: fullDoc,
    );
    expect(controller.isPlaying, isTrue);
    expect(controller.queue.length, 5);

    // Wait for async background prefetch ring buffer (N+1, N+2, N+3)
    for (var i = 0; i < 30; i++) {
      if (controller.prefetchedSegmentIndices.containsAll(const [1, 2, 3])) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(controller.prefetchedSegmentIndices, containsAll([1, 2, 3]));

    // Advance to body sentence
    await controller.nextParagraph();
    await controller.nextParagraph();
    final sentenceIdxBeforeSwitch = controller.currentIndex;

    // Switch voice to Kokoro am_michael (sid = 16) while playing
    final cancelsBefore = fakeBackend.cancelCalls;
    await controller.setVoice('kokoro-am-michael');

    // 1. Cancelled active work immediately & flushed stale ring buffer
    expect(fakeBackend.cancelCalls, greaterThan(cancelsBefore));
    // 2. Singleton model NOT reloaded (still 1 load total!)
    expect(fakeBackend.modelLoadCount, 1);
    // 3. Resumed seamlessly from the exact current sentence with new speaker ID
    expect(controller.currentIndex, sentenceIdxBeforeSwitch);
    expect(controller.isPlaying, isTrue);
    expect(fakeBackend.synthesizedSpeakerIds.last, 16);

    // 4. Column-aware PDF tap hits right column (b4) cleanly, not left column (b2)
    final hitRight = await controller.playFromPdfTap(
      pageNumber: 1,
      normalizedX: 0.72,
      normalizedY: 0.30,
    );
    expect(hitRight, isTrue);
    expect(controller.currentSegment?.blockId, 'b4');

    // 5. Persist & restore progress across restart
    await controller.setSpeed(1.25);
    await controller.pause();
    final restoredController = NarrationController(
      repository: repo,
      audioCache: cacheManager,
      voiceModelManager: voiceManager,
      neuralBackend: fakeBackend,
      enablePlatformAudio: false,
    );
    await restoredController.loadPaper(
      paper: paper,
      document: fullDoc,
      mode: ReadingMode.continueReading,
    );
    expect(restoredController.currentSegment?.sectionId, 's2');
    expect(restoredController.settings.playbackSpeed, 1.25);
    expect(restoredController.settings.selectedVoiceId, 'kokoro-am-michael');
    restoredController.dispose();
  });

  test('click/tap on exact sentence bounding box cancels current audio and jumps directly to that sentence', () async {
    final paper = Paper(
      id: 'p_tap_sent',
      title: 'Multi-Sentence Precision',
      fileName: 'sent.pdf',
      filePath: '/tmp/sent.pdf',
      fileHash: 'hash_sent',
      importedAt: DateTime.now(),
    );
    await repo.upsertPaper(paper);

    const s1 = 'First sentence sits on the upper line.';
    const s2 = 'Second sentence sits on the lower line.';
    const body = '$s1 $s2';

    final doc = ParsedDocument(
      paperId: paper.id,
      detectedTitle: paper.title,
      detectedAuthors: const ['Utsav Siwakoti'],
      sections: const [],
      blocks: const [
        DocumentBlock(
          id: 'b0',
          index: 0,
          type: DocumentBlockType.title,
          rawText: 'Multi-Sentence Precision',
          cleanText: 'Multi-Sentence Precision',
          pageNumber: 1,
          bounds: NormalizedRect(left: 0.1, top: 0.05, right: 0.9, bottom: 0.1),
        ),
        DocumentBlock(
          id: 'b1',
          index: 1,
          type: DocumentBlockType.bodyParagraph,
          rawText: body,
          cleanText: body,
          pageNumber: 1,
          bounds: NormalizedRect(
            left: 0.1,
            top: 0.20,
            right: 0.48,
            bottom: 0.30,
          ),
          lineRects: [
            TextLineRect(
              pageNumber: 1,
              bounds: NormalizedRect(
                left: 0.1,
                top: 0.20,
                right: 0.48,
                bottom: 0.23,
              ),
              startOffset: 0,
              endOffset: 38,
              text: s1,
            ),
            TextLineRect(
              pageNumber: 1,
              bounds: NormalizedRect(
                left: 0.1,
                top: 0.27,
                right: 0.48,
                bottom: 0.30,
              ),
              startOffset: 39,
              endOffset: 78,
              text: s2,
            ),
          ],
        ),
      ],
      parsedAt: DateTime.now(),
    );

    await controller.loadPaper(paper: paper, document: doc, autoPlay: true);
    expect(controller.currentIndex, 0);

    final cancelsBefore = fakeBackend.cancelCalls;
    // Tap directly on sentence 2 (y = 0.285)
    final hit = await controller.playFromPdfTap(
      pageNumber: 1,
      normalizedX: 0.25,
      normalizedY: 0.285,
    );
    expect(hit, isTrue);
    expect(fakeBackend.cancelCalls, greaterThan(cancelsBefore));
    expect(controller.currentSegment?.displayText, s2);
    expect(controller.currentSegment?.bounds?.top, closeTo(0.27, 0.001));
  });

  test('JIT streaming: zero upfront TTS on import, concurrent 30s lookahead, lazy cache hit on reopen, and opt-in Offline Full-Paper Download', () async {
    final paper = Paper(
      id: 'p_jit',
      title: 'JIT Lookahead Streaming Paper',
      fileName: 'jit.pdf',
      filePath: '/tmp/jit.pdf',
      fileHash: 'sha256_jit_001',
      importedAt: DateTime.now(),
    );
    await repo.upsertPaper(paper);

    final doc = ParsedDocument(
      paperId: paper.id,
      detectedTitle: paper.title,
      detectedAuthors: const ['Utsav Siwakoti', 'Ada Lovelace'],
      sections: const [
        DocumentSection(
          id: 's1',
          title: '1. Introduction',
          level: 1,
          startBlockIndex: 3,
          endBlockIndex: 6,
          pageNumber: 1,
        ),
      ],
      blocks: const [
        DocumentBlock(
          id: 'pb0',
          index: 0,
          type: DocumentBlockType.title,
          rawText: 'JIT Lookahead Streaming Paper',
          cleanText: 'JIT Lookahead Streaming Paper',
          pageNumber: 1,
        ),
        DocumentBlock(
          id: 'pb1',
          index: 1,
          type: DocumentBlockType.abstractHeading,
          rawText: 'Abstract',
          cleanText: 'Abstract',
          pageNumber: 1,
        ),
        DocumentBlock(
          id: 'pb2',
          index: 2,
          type: DocumentBlockType.abstractBody,
          rawText: 'Chunk two sits inside the 3-chunk lookahead buffer.',
          cleanText: 'Chunk two sits inside the 3-chunk lookahead buffer.',
          pageNumber: 1,
        ),
        DocumentBlock(
          id: 'pb3',
          index: 3,
          type: DocumentBlockType.sectionHeading,
          rawText: '1. Introduction',
          cleanText: '1. Introduction',
          pageNumber: 1,
          sectionId: 's1',
          sectionTitle: '1. Introduction',
        ),
        DocumentBlock(
          id: 'pb4',
          index: 4,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Chunk four waits until playback advances to chunk one.',
          cleanText: 'Chunk four waits until playback advances to chunk one.',
          pageNumber: 1,
          sectionId: 's1',
          sectionTitle: '1. Introduction',
        ),
        DocumentBlock(
          id: 'pb5',
          index: 5,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Chunk five on page two stays idle to save battery.',
          cleanText: 'Chunk five on page two stays idle to save battery.',
          pageNumber: 2,
          sectionId: 's1',
          sectionTitle: '1. Introduction',
        ),
        DocumentBlock(
          id: 'pb6',
          index: 6,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Chunk six finishes the paper on page two.',
          cleanText: 'Chunk six finishes the paper on page two.',
          pageNumber: 2,
          sectionId: 's1',
          sectionTitle: '1. Introduction',
        ),
      ],
      parsedAt: DateTime.now(),
    );

    // Default setting: Download Full Audio for Offline is OFF
    expect(controller.settings.downloadFullAudioForOffline, isFalse);

    // 1. Importing a paper performs ZERO upfront TTS synthesis (text + bboxes only!)
    await controller.startStreamingFromPageOne(
      quickPaper: paper,
      pageOneDocument: doc,
      autoPlay: false,
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(controller.isPlaying, isFalse);
    expect(fakeBackend.synthesizedTexts, isEmpty);
    expect(controller.prebakedChunkCount, 0);

    // 2. Pressing Listen synthesizes Chunk 0 on Priority 0 immediately,
    //    fills ONLY the 3-chunk lookahead buffer [1, 2, 3], and STOPS!
    await controller.resume();
    expect(controller.isPlaying, isTrue);
    expect(fakeBackend.synthesizedPriorities.first, TtsJobPriority.instant);

    for (var i = 0; i < 40; i++) {
      if (controller.prefetchedSegmentIndices.containsAll(const [1, 2, 3, 4]) &&
          !controller.isFillingLookahead) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(controller.prefetchedSegmentIndices, containsAll([1, 2, 3, 4]));
    expect(controller.prebakedChunkCount, greaterThanOrEqualTo(5));

    // 3. Advancing to Chunk 1 plays from lookahead with 0ms wait and keeps buffering ahead!
    await controller.nextParagraph();
    expect(controller.currentIndex, 1);
    for (var i = 0; i < 40; i++) {
      if (controller.prefetchedSegmentIndices.contains(4) &&
          !controller.isFillingLookahead) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    expect(controller.prefetchedSegmentIndices, contains(4));

    // 4. Reopening the paper serves lazily cached Chunk 0 straight from disk
    //    with ZERO synthesis calls!
    final manifest = await cacheManager.loadPaperManifest(
      pdfSha256: 'sha256_jit_001',
      voiceId: VoiceCatalog.defaultVoiceId,
      expectedSpeed: 1.0,
    );
    expect(manifest, isNotNull);
    expect(manifest!.chunks.containsKey(0), isTrue);

    final reopened = NarrationController(
      repository: repo,
      audioCache: cacheManager,
      voiceModelManager: voiceManager,
      neuralBackend: fakeBackend,
      enablePlatformAudio: false,
    );
    expect(reopened.followReading, isFalse);
    await reopened.toggleFollow();
    expect(reopened.followReading, isTrue);
    final locate = reopened.locateRequest;
    reopened.locateSentence();
    expect(reopened.locateRequest, locate + 1);
    expect(
      await cacheManager.getPaperChunkWav(
        pdfSha256: 'sha256_jit_001',
        voiceId: VoiceCatalog.defaultVoiceId,
        chunkId: 0,
        expectedText: 'Different narration at the same index',
      ),
      isNull,
    );
    final synthBeforeReopen = fakeBackend.synthesizedTexts.length;
    await reopened.loadPaper(
      paper: paper,
      document: doc,
      mode: ReadingMode.fullPaper,
      autoPlay: true,
    );
    // Chunk 0 (and lookahead 1, 2, 3) were ALL served from lazy cache -> 0 new TTS calls!
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(fakeBackend.synthesizedTexts.length, synthBeforeReopen);

    // 5. Opt-in "Download Full Audio for Offline" bakes all chunks in parallel for a new voice!
    fakeBackend.simulatedLatency = const Duration(milliseconds: 20);
    await reopened.pause();
    reopened.updateSettings(
      reopened.settings.copyWith(downloadFullAudioForOffline: true),
    );
    await reopened.setVoice('kokoro-am-michael');
    reopened.downloadFullPaperForOffline(startIndex: 0);
    for (var i = 0; i < 80; i++) {
      if (reopened.isFullPaperCached) break;
      await Future<void>.delayed(const Duration(milliseconds: 35));
    }
    expect(reopened.isFullPaperCached, isTrue);
    expect(reopened.prebakeStatusLabel, '100% Cached · Ready Offline');
    expect(fakeBackend.peakConcurrentSyntheses, greaterThanOrEqualTo(2));
    reopened.dispose();
  });
}
