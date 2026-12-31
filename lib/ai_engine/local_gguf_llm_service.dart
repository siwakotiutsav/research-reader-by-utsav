import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:llamadart/llamadart.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/utils/cancellation_token.dart';

class LocalGgufModelStatus {
  const LocalGgufModelStatus({
    required this.installed,
    this.initialized = false,
    this.modelPath = '',
    this.modelName = LocalGgufLlmService.defaultModelFileName,
    this.sizeBytes = 0,
    this.backend = 'llama.cpp CPU',
    this.error,
  });

  final bool installed;
  final bool initialized;
  final String modelPath;
  final String modelName;
  final int sizeBytes;
  final String backend;
  final String? error;

  bool get isReady => installed && error == null;
}

class LocalGgufDownloadProgress {
  const LocalGgufDownloadProgress({
    required this.fraction,
    required this.stage,
  });

  final double fraction;
  final String stage;
}

class LocalGgufTestResult {
  const LocalGgufTestResult({
    required this.ok,
    required this.output,
    required this.tokensPerSecond,
    required this.elapsedMs,
    this.modelName = '',
    this.error,
  });

  final bool ok;
  final String output;
  final double tokensPerSecond;
  final int elapsedMs;
  final String modelName;
  final String? error;
}

/// Abstract runner so tests can inject a lightweight fake without loading a
/// 920 MB GGUF model on CI.
abstract class LocalGgufInferenceRunner {
  bool get isLoaded;
  String? get loadedModelPath;

  Future<void> loadModel(String modelPath);

  Future<String?> generate({
    required String systemPrompt,
    required String userPrompt,
    int maxTokens = 220,
    double temperature = 0.0,
  });

  Future<void> dispose();
}

/// Production `llama.cpp` runner backed by `llamadart` running off the UI thread.
class LlamaDartInferenceRunner implements LocalGgufInferenceRunner {
  LlamaEngine? _engine;
  String? _loadedPath;
  Future<void>? _loadInFlight;

  @override
  bool get isLoaded => _engine != null;

  @override
  String? get loadedModelPath => _loadedPath;

  @override
  Future<void> loadModel(String modelPath) async {
    if (_engine != null && _loadedPath == modelPath) return;
    if (_loadInFlight != null) {
      await _loadInFlight;
      if (_engine != null && _loadedPath == modelPath) return;
    }
    final completer = Completer<void>();
    _loadInFlight = completer.future;
    try {
      await dispose();
      final engine = await LlamaEngine.load(
        LlamaModel(ModelSource.path(modelPath)),
      );
      _engine = engine;
      _loadedPath = modelPath;
      completer.complete();
    } catch (e, st) {
      completer.completeError(e, st);
      rethrow;
    } finally {
      _loadInFlight = null;
    }
  }

  @override
  Future<String?> generate({
    required String systemPrompt,
    required String userPrompt,
    int maxTokens = 220,
    double temperature = 0.0,
  }) async {
    final engine = _engine;
    if (engine == null) return null;
    final reply = await engine.create(
      [
        LlamaChatMessage.fromText(
          role: LlamaChatRole.system,
          text: systemPrompt,
        ),
        LlamaChatMessage.fromText(role: LlamaChatRole.user, text: userPrompt),
      ],
      params: GenerationParams(maxTokens: maxTokens, temp: temperature),
    ).text();
    final trimmed = reply.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  @override
  Future<void> dispose() async {
    final old = _engine;
    _engine = null;
    _loadedPath = null;
    if (old != null) {
      try {
        await old.dispose();
      } catch (_) {}
    }
  }
}

/// Ungated Apache-2.0 **Qwen2.5-1.5B-Instruct-GGUF** (`q4_k_m`, ~0.92 GB)
/// local narration AI powered by `llama.cpp` (`llamadart`).
///
/// - **Zero Hugging Face token needed** (direct Apache-2.0 Hugging Face download).
/// - Runs on dedicated background threads across Android (Pixel 10 Pro,
///   Samsung Galaxy Tab S10 FE, etc.) and Desktop (Windows, macOS, Linux).
class LocalGgufLlmService {
  LocalGgufLlmService({
    http.Client? httpClient,
    LocalGgufInferenceRunner? runner,
    this.customModelDir,
  }) : _injectedClient = httpClient,
       _runner = runner ?? LlamaDartInferenceRunner();

  static const String qwen25DownloadUrl =
      'https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf';
  static const String llama32DownloadUrl =
      'https://huggingface.co/bartowski/Llama-3.2-1B-Instruct-GGUF/resolve/main/Llama-3.2-1B-Instruct-Q4_K_M.gguf';
  static const String defaultModelFileName =
      'qwen2.5-1.5b-instruct-q4_k_m.gguf';
  static const String llama32ModelFileName =
      'Llama-3.2-1B-Instruct-Q4_K_M.gguf';
  static const double estimatedModelSizeGb = 0.92;
  static const double estimatedLlama32SizeGb = 0.77;
  static const int minValidFileSizeBytes =
      10 * 1024 * 1024; // 10 MB sanity floor

  final http.Client? _injectedClient;
  final LocalGgufInferenceRunner _runner;
  final String? customModelDir;

  String? _lastError;
  Future<void> _serialQueue = Future<void>.value();

  bool get isLoaded => _runner.isLoaded;
  String? get activeModelName => _runner.loadedModelPath != null
      ? p.basename(_runner.loadedModelPath!)
      : null;

  Future<LocalGgufModelStatus> loadModel(String modelPath) =>
      initialize(customPath: modelPath);

  /// Runs a quick grounded sanity prompt (`temperature: 0.0`) against the
  /// installed GGUF model, reporting exact load/inference error and `tok/s`.
  Future<LocalGgufTestResult> runSanityTest({
    int minBytes = minValidFileSizeBytes,
  }) async {
    final status = await initialize(minBytes: minBytes);
    if (!status.initialized) {
      return LocalGgufTestResult(
        ok: false,
        output: '',
        tokensPerSecond: 0,
        elapsedMs: 0,
        modelName: status.modelName,
        error: status.error ?? 'Model not loaded yet.',
      );
    }
    final sw = Stopwatch()..start();
    try {
      final reply = await _runner
          .generate(
            systemPrompt:
                'Reply in one short sentence using only facts in <source>.',
            userPrompt: '<source>Accuracy improved from 80% to 92%.</source>\nQuestion: What was the final accuracy?',
            maxTokens: 32,
            temperature: 0.0,
          )
          .timeout(const Duration(seconds: 30));
      sw.stop();
      final text = (reply ?? '').trim();
      final approxTokens = text.isEmpty
          ? 0
          : (text.split(RegExp(r'\s+')).length * 1.3).ceil();
      final secs = sw.elapsedMicroseconds / 1000000.0;
      final tps = secs > 0 ? approxTokens / secs : 0.0;
      return LocalGgufTestResult(
        ok: text.isNotEmpty,
        output: text,
        tokensPerSecond: tps,
        elapsedMs: sw.elapsedMilliseconds,
        modelName: status.modelName,
        error: text.isEmpty ? 'Model returned an empty reply.' : null,
      );
    } catch (e) {
      sw.stop();
      return LocalGgufTestResult(
        ok: false,
        output: '',
        tokensPerSecond: 0,
        elapsedMs: sw.elapsedMilliseconds,
        modelName: status.modelName,
        error: e.toString(),
      );
    }
  }

  Future<Directory> _modelsDir() async {
    final dirPath =
        customModelDir ??
        p.join((await getApplicationSupportDirectory()).path, 'gguf_models');
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File?> _findInstalledModelFile({
    int minBytes = minValidFileSizeBytes,
  }) async {
    final dir = await _modelsDir();
    final preferred = File(p.join(dir.path, defaultModelFileName));
    if (await preferred.exists() && await preferred.length() >= minBytes) {
      return preferred;
    }
    if (!await dir.exists()) return null;
    File? best;
    var bestLen = 0;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File && entity.path.toLowerCase().endsWith('.gguf')) {
        final len = await entity.length();
        if (len >= minBytes && len > bestLen) {
          best = entity;
          bestLen = len;
        }
      }
    }
    return best;
  }

  Future<LocalGgufModelStatus> getStatus({
    int minBytes = minValidFileSizeBytes,
  }) async {
    if (kIsWeb) {
      return const LocalGgufModelStatus(
        installed: false,
        error: 'Native llama.cpp GGUF is not used in the browser.',
      );
    }
    try {
      final file = await _findInstalledModelFile(minBytes: minBytes);
      final dir = await _modelsDir();
      final defaultPath = p.join(dir.path, defaultModelFileName);
      return LocalGgufModelStatus(
        installed: file != null,
        initialized: _runner.isLoaded && file != null,
        modelPath: file?.path ?? defaultPath,
        modelName: file != null ? p.basename(file.path) : defaultModelFileName,
        sizeBytes: file != null ? await file.length() : 0,
        backend: 'llama.cpp CPU',
        error: _lastError,
      );
    } catch (e) {
      return LocalGgufModelStatus(installed: false, error: e.toString());
    }
  }

  /// Downloads `qwen2.5-1.5b-instruct-q4_k_m.gguf` (~0.92 GB, ungated Apache-2.0,
  /// zero HF token required) directly into app internal storage.
  Future<LocalGgufModelStatus> downloadModel({
    String downloadUrl = qwen25DownloadUrl,
    String? targetFileName,
    void Function(LocalGgufDownloadProgress progress)? onProgress,
    CancellationToken? cancelToken,
    bool autoInitialize = false,
  }) async {
    final token = cancelToken ?? CancellationToken();
    final dir = await _modelsDir();
    final resolvedFileName = targetFileName ?? defaultModelFileName;
    final destFile = File(p.join(dir.path, resolvedFileName));
    final partFile = File('${destFile.path}.part');

    final client = _injectedClient ?? http.Client();
    token.addListener(() {
      if (_injectedClient == null) client.close();
    });

    try {
      _lastError = null;
      onProgress?.call(
        const LocalGgufDownloadProgress(
          fraction: 0.02,
          stage: 'Connecting to Qwen2.5-1.5B-Instruct (Apache-2.0, ungated)...',
        ),
      );
      final req = http.Request('GET', Uri.parse(downloadUrl));
      req.headers['User-Agent'] = 'ResearchReaderByUtsav/2.1';
      // Deliberately NO Authorization header — ungated public Apache-2.0 repo.
      final resp = await client.send(req);
      if (resp.statusCode != 200) {
        throw HttpException(
          'Qwen2.5-1.5B download failed with HTTP ${resp.statusCode}. Check your internet connection and retry.',
        );
      }

      final total = resp.contentLength ?? (986 * 1024 * 1024);
      var received = 0;
      final sink = partFile.openWrite();
      try {
        await for (final chunk in resp.stream) {
          if (token.isCancelled) throw const CancelledException();
          sink.add(chunk);
          received += chunk.length;
          final frac = total > 0
              ? (received / total * 0.96).clamp(0.02, 0.96)
              : 0.5;
          final mb = (received / (1024 * 1024)).toStringAsFixed(1);
          onProgress?.call(
            LocalGgufDownloadProgress(
              fraction: frac,
              stage: 'Downloading Qwen2.5-1.5B ($mb MB / ~940 MB)...',
            ),
          );
        }
      } finally {
        await sink.flush();
        await sink.close();
      }

      token.throwIfCancelled();
      if (await destFile.exists()) await destFile.delete();
      await partFile.rename(destFile.path);

      if (autoInitialize) {
        onProgress?.call(
          const LocalGgufDownloadProgress(
            fraction: 0.98,
            stage: 'Warming up llama.cpp engine...',
          ),
        );
        await initialize(customPath: destFile.path);
      }

      onProgress?.call(
        const LocalGgufDownloadProgress(
          fraction: 1.0,
          stage: 'Qwen2.5-1.5B-Instruct ready (llama.cpp)',
        ),
      );
      return LocalGgufModelStatus(
        installed: true,
        initialized: _runner.isLoaded,
        modelPath: destFile.path,
        modelName: p.basename(destFile.path),
        sizeBytes: await destFile.length(),
        backend: 'llama.cpp CPU',
      );
    } catch (e) {
      _lastError = e.toString();
      if (await partFile.exists()) {
        try {
          await partFile.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (_injectedClient == null) client.close();
    }
  }

  Future<LocalGgufModelStatus> initialize({
    String? customPath,
    int minBytes = minValidFileSizeBytes,
  }) async {
    try {
      final file = customPath != null
          ? File(customPath)
          : await _findInstalledModelFile(minBytes: minBytes);
      if (file == null || !await file.exists()) {
        _lastError = 'Qwen2.5-1.5B GGUF model not downloaded yet.';
        return LocalGgufModelStatus(installed: false, error: _lastError);
      }
      await _runner.loadModel(file.path);
      _lastError = null;
      return LocalGgufModelStatus(
        installed: true,
        initialized: true,
        modelPath: file.path,
        modelName: p.basename(file.path),
        sizeBytes: await file.length(),
        backend: 'llama.cpp CPU',
      );
    } catch (e) {
      _lastError = e.toString();
      return LocalGgufModelStatus(installed: true, error: _lastError);
    }
  }

  Future<void> deleteModel() async {
    await _runner.dispose();
    final dir = await _modelsDir();
    if (await dir.exists()) {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    }
    _lastError = null;
  }

  Future<String?> rewriteChunk(
    String sanitizedChunk, {
    CancellationToken? cancelToken,
    int minBytes = minValidFileSizeBytes,
  }) {
    return _enqueueGenerate(
      systemPrompt: 'You are an academic audiobook narration editor. Rewrite the input paragraph into natural spoken English while preserving ALL numbers, measurements, percentages, and scientific claims verbatim. Output ONLY the spoken prose with zero commentary.',
      userPrompt: sanitizedChunk,
      maxTokens: 260,
      cancelToken: cancelToken,
      minBytes: minBytes,
    );
  }

  Future<String?> summarizeFigureOrTable({
    required bool isTable,
    required String caption,
    required String surroundingContext,
    CancellationToken? cancelToken,
    int minBytes = minValidFileSizeBytes,
  }) {
    final kind = isTable ? 'table' : 'figure';
    final briefCtx = surroundingContext.length > 600
        ? surroundingContext.substring(0, 600)
        : surroundingContext;
    return _enqueueGenerate(
      systemPrompt:
          'Summarize this academic $kind in 1 to 2 clear, natural spoken sentences for an audiobook listener. Keep key findings and numbers accurate. Output ONLY spoken text.',
      userPrompt: 'Caption: $caption\nContext: $briefCtx',
      maxTokens: 140,
      cancelToken: cancelToken,
      minBytes: minBytes,
    );
  }

  Future<String?> generateGrounded({
    required String prompt,
    double temperature = 0.0,
    int maxTokens = 240,
    CancellationToken? cancelToken,
    int minBytes = minValidFileSizeBytes,
  }) {
    return _enqueueGenerate(
      systemPrompt: 'You are a strictly grounded academic research assistant. Follow all <source> rules and never invent or round numbers.',
      userPrompt: prompt,
      maxTokens: maxTokens,
      temperature: temperature,
      cancelToken: cancelToken,
      minBytes: minBytes,
    );
  }

  Future<String?> _enqueueGenerate({
    required String systemPrompt,
    required String userPrompt,
    required int maxTokens,
    double temperature = 0.0,
    CancellationToken? cancelToken,
    int minBytes = minValidFileSizeBytes,
  }) {
    if (userPrompt.trim().isEmpty || cancelToken?.isCancelled == true) {
      return Future.value(null);
    }
    final completer = Completer<String?>();
    _serialQueue = _serialQueue.then((_) async {
      if (cancelToken?.isCancelled == true) {
        completer.complete(null);
        return;
      }
      try {
        if (!_runner.isLoaded) {
          final status = await initialize(minBytes: minBytes);
          if (!status.initialized) {
            completer.complete(null);
            return;
          }
        }
        if (cancelToken?.isCancelled == true) {
          completer.complete(null);
          return;
        }
        final out = await _runner
            .generate(
              systemPrompt: systemPrompt,
              userPrompt: userPrompt.length > 2400
                  ? userPrompt.substring(0, 2400)
                  : userPrompt,
              maxTokens: maxTokens,
              temperature: temperature,
            )
            .timeout(const Duration(seconds: 35));
        completer.complete(cancelToken?.isCancelled == true ? null : out);
      } catch (e) {
        _lastError = e.toString();
        completer.complete(null);
      }
    });
    return completer.future;
  }

  Future<void> dispose() => _runner.dispose();
}
