import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:research_reader/ai_engine/android_litert_lm_service.dart';
import 'package:research_reader/ai_engine/android_mlkit_genai_service.dart';
import 'package:research_reader/ai_engine/local_gguf_llm_service.dart';
import 'package:research_reader/ai_engine/ollama_service.dart';
import 'package:research_reader/ai_engine/secure_token_storage.dart';
import 'package:research_reader/ai_engine/smart_narration_provider.dart';
import 'package:research_reader/core/models/app_settings.dart';

class _FakeGgufRunner implements LocalGgufInferenceRunner {
  bool _loaded = false;
  String? _path;

  @override
  bool get isLoaded => _loaded;

  @override
  String? get loadedModelPath => _path;

  @override
  Future<void> loadModel(String modelPath) async {
    _loaded = true;
    _path = modelPath;
  }

  @override
  Future<String?> generate({
    required String systemPrompt,
    required String userPrompt,
    int maxTokens = 220,
    double temperature = 0.0,
  }) async {
    if (systemPrompt.contains('figure') || systemPrompt.contains('table')) {
      return 'Figure 1 shows ninety-four point five percent accuracy across cohorts.';
    }
    return 'Fluently phrased prose preserving ninety-four point five percent accuracy.';
  }

  @override
  Future<void> dispose() async {
    _loaded = false;
    _path = null;
  }
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('rr_ai_token_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('SecureTokenStorage stores, reads, masks, and deletes local HF token privately', () async {
    final storage = SecureTokenStorage(
      customStorageDir: p.join(tempDir.path, 'secrets'),
    );
    expect(await storage.readHuggingFaceToken(), isNull);
    expect(await storage.hasHuggingFaceToken(), isFalse);

    await storage.saveHuggingFaceToken('hf_test_local_secret_9876');
    expect(await storage.hasHuggingFaceToken(), isTrue);
    expect(await storage.readHuggingFaceToken(), 'hf_test_local_secret_9876');
    expect(
      SecureTokenStorage.maskToken('hf_test_local_secret_9876'),
      'hf_t••••••9876',
    );

    await storage.deleteHuggingFaceToken();
    expect(await storage.readHuggingFaceToken(), isNull);
  });

  test('Gemma 3 1B (LiteRT-LM) download authenticates with local HF token and reports 401/403 guidance clearly', () async {
    final tokenStorage = SecureTokenStorage(
      customStorageDir: p.join(tempDir.path, 'secrets_gemma'),
    );
    await tokenStorage.saveHuggingFaceToken('hf_unit_test_bearer_token');

    String? capturedAuthHeader;
    final mockClient = MockClient.streaming((request, bodyStream) async {
      capturedAuthHeader = request.headers['Authorization'];
      if (capturedAuthHeader != 'Bearer hf_unit_test_bearer_token') {
        return http.StreamedResponse(const Stream.empty(), 401);
      }
      final payload = List<int>.filled(4096, 42);
      return http.StreamedResponse(
        Stream.value(payload),
        200,
        contentLength: payload.length,
      );
    });

    final service = AndroidLiteRtLmService(
      httpClient: mockClient,
      tokenStorage: tokenStorage,
    );

    final progressEvents = <double>[];
    final targetDir = p.join(tempDir.path, 'litert_models');
    final status = await service.downloadModel(
      customTargetDir: targetDir,
      onProgress: (p) => progressEvents.add(p.fraction),
    );

    expect(capturedAuthHeader, 'Bearer hf_unit_test_bearer_token');
    expect(status.installed, isTrue);
    expect(File(status.modelPath).existsSync(), isTrue);
    expect(progressEvents, isNotEmpty);

    // Without token -> 401 message links HF tokens + Gemma 3 repo + Qwen fallback
    await tokenStorage.deleteHuggingFaceToken();
    await expectLater(
      service.downloadModel(customTargetDir: targetDir),
      throwsA(
        isA<HttpException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('huggingface.co/litert-community/Gemma3-1B-IT'),
            contains('huggingface.co/settings/tokens'),
            contains('Qwen2.5-1.5B'),
          ),
        ),
      ),
    );
  });

  test('Ungated Qwen2.5-1.5B-Instruct-GGUF downloads with ZERO Authorization header and runs via llama.cpp runner', () async {
    String? capturedAuthHeader;
    Uri? capturedUri;
    final mockClient = MockClient.streaming((request, bodyStream) async {
      capturedAuthHeader = request.headers['Authorization'];
      capturedUri = request.url;
      final payload = List<int>.filled(8192, 7);
      return http.StreamedResponse(
        Stream.value(payload),
        200,
        contentLength: payload.length,
      );
    });

    final fakeRunner = _FakeGgufRunner();
    final ggufService = LocalGgufLlmService(
      httpClient: mockClient,
      runner: fakeRunner,
      customModelDir: p.join(tempDir.path, 'gguf_models'),
    );

    final progressFractions = <double>[];
    final dlStatus = await ggufService.downloadModel(
      onProgress: (p) => progressFractions.add(p.fraction),
    );

    expect(capturedUri.toString(), LocalGgufLlmService.qwen25DownloadUrl);
    // Ungated Apache-2.0: NEVER requires or sends any HF Authorization token!
    expect(capturedAuthHeader, isNull);
    expect(dlStatus.installed, isTrue);
    expect(dlStatus.sizeBytes, 8192);
    expect(progressFractions, isNotEmpty);

    // Verify inference via llama.cpp runner
    final rewritten = await ggufService.rewriteChunk(
      'Model achieves 94.5% accuracy.',
      minBytes: 100,
    );
    expect(rewritten, contains('ninety-four point five percent'));

    final figSummary = await ggufService.summarizeFigureOrTable(
      isTable: false,
      caption: 'Figure 1: Accuracy across cohorts.',
      surroundingContext: 'The model reached 94.5%.',
      minBytes: 100,
    );
    expect(figSummary, contains('Figure 1'));

    // Verify LocalGgufSmartNarrationProvider & CascadingSmartNarrationProvider diagnostics
    final cascade = CascadingSmartNarrationProvider.forPlatform(
      settings: const NarrationSettings(enableAiSmartReading: true),
      ollamaService: OllamaAiService(
        httpClient: MockClient((_) async => http.Response('offline', 503)),
      ),
      mlKitService: AndroidMlKitGenAiService(),
      ggufService: ggufService,
      isAndroidOverride: false,
    );
    expect(cascade.providerName, contains('Qwen2.5-1.5B GGUF (llama.cpp)'));

    await ggufService.deleteModel();
    expect((await ggufService.getStatus(minBytes: 100)).installed, isFalse);
  });
}
