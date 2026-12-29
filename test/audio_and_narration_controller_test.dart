import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:research_reader/audio_player/audio_cache_manager.dart';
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
  int cancelCalls = 0;
  final List<int> synthesizedSpeakerIds = [];
  Completer<void>? synthesisGate;

  @override
  bool get isNativeSupported => true;

  @override
  String? get loadedModelKey => _loadedKey;

  @override
  int get modelLoadCount => _loadCount;

  @override
  Future<bool> prewarmModel({
    required VoiceProfile profile,
    required String modelDir,
  }) async {
    final key = '${profile.engineType.name}:$modelDir';
    if (_loadedKey != key) {
      _loadedKey = key;
      _loadCount++;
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
    CancellationToken? cancelToken,
  }) async {
    await prewarmModel(profile: profile, modelDir: modelDir);
    if (synthesisGate != null) {
      await synthesisGate!.future;
    }
    if (cancelToken?.isCancelled == true) return null;
    synthesizedSpeakerIds.add(profile.speakerId);
    final samples = Float32List.fromList([0.0, 0.25, -0.25, 0.0]);
    return SynthesizedAudioResult(
      wavBytes: WavEncoder.encodePcm16(samples: samples, sampleRate: 24000),
      sampleRate: 24000,
      durationMs: 400,
    );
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
    await dbHelper.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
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

  test('non-blocking voice switching cancels in-flight queue, reuses singleton Kokoro model without reload, and resumes current sentence', () async {
    final paper = Paper(
      id: 'p_switch',
      title: 'Astrophysics Survey',
      fileName: 'astro.pdf',
      filePath: '/tmp/astro.pdf',
      fileHash: 'hash_switch',
      importedAt: DateTime.now(),
    );
    await repo.upsertPaper(paper);

    final doc = ParsedDocument(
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
        DocumentBlock(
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
        DocumentBlock(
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

    // Status transitions check
    controller.setLoadingPdfState(true);
    expect(controller.status, PlaybackStatus.loadingPdf);
    expect(controller.statusLabel, 'Loading PDF');
    controller.setLoadingPdfState(false);
    expect(controller.status, PlaybackStatus.idle);

    await controller.loadPaper(paper: paper, document: doc, autoPlay: true);
    expect(controller.isPlaying, isTrue);
    expect(fakeBackend.synthesizedSpeakerIds, contains(3)); // af_heart

    // Advance to body sentence
    await controller.nextParagraph();
    await controller.nextParagraph();
    final sentenceIdxBeforeSwitch = controller.currentIndex;

    // Switch voice to Kokoro am_michael (sid = 16) while playing
    final cancelsBefore = fakeBackend.cancelCalls;
    await controller.setVoice('kokoro-am-michael');

    // 1. Cancelled active work immediately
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
      document: doc,
      mode: ReadingMode.continueReading,
    );
    expect(restoredController.currentSegment?.sectionId, 's2');
    expect(restoredController.settings.playbackSpeed, 1.25);
    expect(restoredController.settings.selectedVoiceId, 'kokoro-am-michael');
    restoredController.dispose();
  });
}
