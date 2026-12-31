import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:research_reader/audio_player/audio_cache_manager.dart';
import 'package:research_reader/audio_player/narration_controller.dart';
import 'package:research_reader/audio_player/widgets/mini_audio_player.dart';
import 'package:research_reader/core/models/app_settings.dart';
import 'package:research_reader/core/models/paper.dart';
import 'package:research_reader/core/models/parsed_document.dart';
import 'package:research_reader/core/utils/cancellation_token.dart';
import 'package:research_reader/core/utils/hash_utils.dart';
import 'package:research_reader/speech_engine/model_download_manager.dart';
import 'package:research_reader/speech_engine/sherpa_onnx_engine.dart';
import 'package:research_reader/speech_engine/tts_worker_isolate.dart';
import 'package:research_reader/storage/database_helper.dart';
import 'package:research_reader/storage/repositories/research_repository.dart';

class _FakeModelManager extends VoiceModelManager {
  _FakeModelManager(this.dirPath);
  final String dirPath;

  @override
  Future<String?> getInstalledModelDirectory(VoiceProfile profile) async =>
      profile.engineType == VoiceEngineType.systemNative ? null : dirPath;
}

class _FlakyBackend implements NeuralTtsBackend {
  bool shouldFail = true;
  String? errorReason = 'ONNX Runtime failed to open model.int8.onnx';
  int synthCalls = 0;

  @override
  bool get isNativeSupported => true;
  @override
  String? get loadedModelKey => 'kokoro';
  @override
  int get modelLoadCount => 1;
  @override
  bool get isWarmedUp => true;
  @override
  int get warmupSynthesisCount => 1;
  @override
  String get activeExecutionProvider => 'cpu';
  @override
  int get maxConcurrentWorkers => 2;
  @override
  String? get lastError => shouldFail ? errorReason : null;

  @override
  Future<bool> prewarmModel({
    required VoiceProfile profile,
    required String modelDir,
    bool useExperimentalNnapi = false,
  }) async => true;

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
    synthCalls++;
    if (shouldFail) return null;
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
      durationMs: 2000,
    );
  }

  @override
  void cancelPending() {}

  @override
  Future<void> dispose() async {}
}

void main() {
  test('surfaces real Kokoro error instead of silently falling back and recovers on retry', () async {
    final temp = await Directory.systemTemp.createTemp('rr_v431_');
    DatabaseHelper.ensureFfiInitialized();
    final db = DatabaseHelper(customPath: p.join(temp.path, 'test.db'));
    final repo = ResearchRepository(db);
    final cache = AudioCacheManager(
      repo,
      customCacheDir: p.join(temp.path, 'cache'),
    );
    final backend = _FlakyBackend();
    final controller = NarrationController(
      repository: repo,
      audioCache: cache,
      voiceModelManager: _FakeModelManager(temp.path),
      neuralBackend: backend,
      enablePlatformAudio: false,
    );
    addTearDown(() async {
      controller.dispose();
      await db.close();
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    final paper = Paper(
      id: 'p-err',
      title: 'Error Surfacing Test',
      fileName: 'paper.pdf',
      authors: const ['Utsav Siwakoti'],
      filePath: p.join(temp.path, 'paper.pdf'),
      fileHash: 'hash-err',
      pageCount: 1,
      importedAt: DateTime(2026),
    );
    await repo.upsertPaper(paper);
    final doc = ParsedDocument(
      paperId: paper.id,
      detectedTitle: paper.title,
      detectedAuthors: paper.authors,
      blocks: const [
        DocumentBlock(
          id: 'b0',
          index: 0,
          pageNumber: 1,
          type: DocumentBlockType.bodyParagraph,
          rawText: 'Testing visible error banner and retry recovery.',
          cleanText: 'Testing visible error banner and retry recovery.',
        ),
      ],
      sections: const [],
      pageCount: 1,
      parsedAt: DateTime(2026),
    );

    await controller.loadPaper(paper: paper, document: doc);
    await controller.playCurrentSegment();

    expect(controller.status, PlaybackStatus.error);
    expect(
      controller.statusMessage,
      contains('ONNX Runtime failed to open model.int8.onnx'),
    );

    // Recover on retry
    backend.shouldFail = false;
    await controller.playCurrentSegment();
    expect(controller.status, PlaybackStatus.playing);
    expect(controller.statusMessage, isNull);
    expect(controller.readyAheadMs, greaterThanOrEqualTo(0));
  });

  testWidgets(
    'MiniAudioPlayer shows inline error banner with Retry button and recovers',
    (tester) async {
      late Directory temp;
      late DatabaseHelper db;
      late NarrationController controller;
      late _FlakyBackend backend;

      await tester.runAsync(() async {
        temp = await Directory.systemTemp.createTemp('rr_v431_ui_');
        DatabaseHelper.ensureFfiInitialized();
        db = DatabaseHelper(customPath: p.join(temp.path, 'test.db'));
        final repo = ResearchRepository(db);
        final cache = AudioCacheManager(
          repo,
          customCacheDir: p.join(temp.path, 'cache'),
        );
        backend = _FlakyBackend();
        controller = NarrationController(
          repository: repo,
          audioCache: cache,
          voiceModelManager: _FakeModelManager(temp.path),
          neuralBackend: backend,
          enablePlatformAudio: false,
        );

        final paper = Paper(
          id: 'p-ui',
          title: 'UI Banner Test',
          fileName: 'paper.pdf',
          authors: const ['Utsav'],
          filePath: p.join(temp.path, 'paper.pdf'),
          fileHash: 'hash-ui',
          pageCount: 1,
          importedAt: DateTime(2026),
        );
        await repo.upsertPaper(paper);
        final doc = ParsedDocument(
          paperId: paper.id,
          detectedTitle: paper.title,
          detectedAuthors: paper.authors,
          blocks: const [
            DocumentBlock(
              id: 'b0',
              index: 0,
              pageNumber: 1,
              type: DocumentBlockType.bodyParagraph,
              rawText: 'Paragraph one for retry test.',
              cleanText: 'Paragraph one for retry test.',
            ),
          ],
          sections: const [],
          pageCount: 1,
          parsedAt: DateTime(2026),
        );

        await controller.loadPaper(paper: paper, document: doc);
        await controller.playCurrentSegment();
      });

      await tester.pumpWidget(
        ChangeNotifierProvider<NarrationController>.value(
          value: controller,
          child: const MaterialApp(home: Scaffold(body: MiniAudioPlayer())),
        ),
      );
      await tester.pump();

      expect(
        find.textContaining('ONNX Runtime failed to open model.int8.onnx'),
        findsOneWidget,
      );
      expect(find.text('Retry'), findsOneWidget);

      backend.shouldFail = false;
      final retryButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Retry'),
      );
      expect(retryButton.onPressed, isNotNull);
      await tester.runAsync(() async {
        retryButton.onPressed!();
        for (var i = 0; i < 40; i++) {
          if (controller.status == PlaybackStatus.playing) break;
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      });
      await tester.pump();

      expect(controller.status, PlaybackStatus.playing);
      expect(find.text('Retry'), findsNothing);

      await tester.runAsync(() async {
        controller.dispose();
        await db.close();
        if (await temp.exists()) await temp.delete(recursive: true);
      });
    },
  );

  test('ReaderScreen uses double-tap (not single tap) for paragraph jump', () {
    final readerSrc = File('lib/pdf_viewer/reader_screen.dart')
        .readAsStringSync();
    expect(readerSrc, contains('onDoubleTapDown:'));
    expect(readerSrc, contains('onDoubleTap: () {'));
    expect(
      readerSrc,
      contains('onDoubleTap: () => narration.playFromBlockIndex(block.index)'),
    );
    expect(
      readerSrc,
      isNot(contains('onTap: () => narration.playFromBlockIndex(block.index)')),
    );
    expect(readerSrc, isNot(contains('onTapUp: (details) {')));
  });
}
