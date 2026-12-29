import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:research_reader/audio_player/audio_cache_manager.dart';
import 'package:research_reader/audio_player/narration_controller.dart';
import 'package:research_reader/core/models/app_settings.dart';
import 'package:research_reader/core/models/paper.dart';
import 'package:research_reader/core/models/parsed_document.dart';
import 'package:research_reader/core/utils/hash_utils.dart';
import 'package:research_reader/speech_engine/model_download_manager.dart';
import 'package:research_reader/storage/database_helper.dart';
import 'package:research_reader/storage/repositories/research_repository.dart';

void main() {
  late Directory tempDir;
  late DatabaseHelper dbHelper;
  late ResearchRepository repo;
  late AudioCacheManager cacheManager;
  late VoiceModelManager voiceManager;
  late NarrationController controller;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('rr_audio_test_');
    dbHelper = DatabaseHelper(customPath: p.join(tempDir.path, 'audio.db'));
    repo = ResearchRepository(dbHelper);
    cacheManager = AudioCacheManager(
      repo,
      customCacheDir: p.join(tempDir.path, 'cache'),
    );
    voiceManager = VoiceModelManager(
      customRootDir: p.join(tempDir.path, 'models'),
    );
    controller = NarrationController(
      repository: repo,
      audioCache: cacheManager,
      voiceModelManager: voiceManager,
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
        sampleRate: 22050,
        trailingSilenceMs: 100,
      );
      // Verify standard RIFF/WAVE header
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
        voiceId: 'piper-en-us-lessac-medium',
        speed: 1.0,
        pauseAfterMs: 500,
      );
      await cacheManager.putCachedWav(
        cacheKey: key,
        paperId: paper.id,
        blockId: 'b0',
        voiceId: 'piper-en-us-lessac-medium',
        speed: 1.0,
        wavBytes: wav,
        durationMs: 1200,
      );

      final hit = await cacheManager.getCachedWav(key);
      expect(hit, isNotNull);
      expect(await hit!.length(), wav.length);
    },
  );

  test('supports playback navigation, speed/voice changes, and persists/restores reading progress', () async {
    final paper = Paper(
      id: 'p_nav',
      title: 'Astrophysics Survey',
      fileName: 'astro.pdf',
      filePath: '/tmp/astro.pdf',
      fileHash: 'hash_astro',
      importedAt: DateTime.now(),
    );
    await repo.upsertPaper(paper);

    final doc = ParsedDocument(
      paperId: paper.id,
      detectedTitle: paper.title,
      detectedAuthors: const ['Utsav Siwakoti'],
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
          pageNumber: 2,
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
        ),
        DocumentBlock(
          id: 'b3',
          index: 3,
          type: DocumentBlockType.sectionHeading,
          rawText: '2. Discussion',
          cleanText: '2. Discussion',
          pageNumber: 2,
          sectionId: 's2',
          sectionTitle: '2. Discussion',
        ),
        DocumentBlock(
          id: 'b4',
          index: 4,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'These observations constrain cosmological parameters.',
          cleanText: 'These observations constrain cosmological parameters.',
          pageNumber: 2,
          sectionId: 's2',
          sectionTitle: '2. Discussion',
        ),
      ],
      parsedAt: DateTime.now(),
    );

    await controller.loadPaper(paper: paper, document: doc, autoPlay: true);
    expect(controller.isPlaying, isTrue);
    expect(controller.currentIndex, 0);

    await controller.nextParagraph();
    expect(controller.currentIndex, 1);

    await controller.nextSection();
    expect(controller.currentSegment?.sectionId, 's2');

    await controller.setSpeed(1.25);
    await controller.setVoice('piper-en-us-lessac-medium');
    await controller.pause();
    expect(controller.isPaused, isTrue);

    // Simulate app restart with a fresh controller and verify exact position restoration
    final restoredController = NarrationController(
      repository: repo,
      audioCache: cacheManager,
      voiceModelManager: voiceManager,
      enablePlatformAudio: false,
    );
    await restoredController.loadPaper(
      paper: paper,
      document: doc,
      mode: ReadingMode.continueReading,
    );
    expect(restoredController.currentSegment?.sectionId, 's2');
    expect(restoredController.settings.playbackSpeed, 1.25);
    expect(
      restoredController.settings.selectedVoiceId,
      'piper-en-us-lessac-medium',
    );
    restoredController.dispose();
  });
}
