import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/ai_engine/local_gguf_llm_service.dart';

class _TestGgufRunner implements LocalGgufInferenceRunner {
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
    expect(temperature, 0.0);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    return 'The final accuracy was 92%.';
  }

  @override
  Future<void> dispose() async {
    _loaded = false;
    _path = null;
  }
}

void main() {
  test('LocalGgufLlmService auto-loads model, reports activeModelName, and runs sanity test with tok/s', () async {
    final dir = await Directory.systemTemp.createTemp('rr_v34_gguf_');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final modelFile = File(
      '${dir.path}/${LocalGgufLlmService.defaultModelFileName}',
    );
    await modelFile.writeAsBytes(List<int>.filled(64, 1));

    final svc = LocalGgufLlmService(
      runner: _TestGgufRunner(),
      customModelDir: dir.path,
    );
    expect(svc.isLoaded, isFalse);

    final res = await svc.runSanityTest(minBytes: 16);
    expect(res.ok, isTrue);
    expect(res.output, contains('92%'));
    expect(res.tokensPerSecond, greaterThan(0));
    expect(svc.isLoaded, isTrue);
    expect(svc.activeModelName, LocalGgufLlmService.defaultModelFileName);
  });

  test('LocalGgufLlmService sanity test surfaces clear error when no model installed', () async {
    final dir = await Directory.systemTemp.createTemp('rr_v34_empty_');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final svc = LocalGgufLlmService(
      runner: _TestGgufRunner(),
      customModelDir: dir.path,
    );
    final res = await svc.runSanityTest(minBytes: 16);
    expect(res.ok, isFalse);
    expect(res.error, isNotNull);
  });
}
