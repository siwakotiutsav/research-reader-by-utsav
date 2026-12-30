import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/utils/cancellation_token.dart';
import 'secure_token_storage.dart';

class LiteRtModelStatus {
  const LiteRtModelStatus({
    required this.installed,
    this.initialized = false,
    this.modelPath = '',
    this.modelName = 'gemma3-1b-it-int4.litertlm',
    this.sizeBytes = 0,
    this.backend = 'uninitialized',
    this.error,
  });

  final bool installed;
  final bool initialized;
  final String modelPath;
  final String modelName;
  final int sizeBytes;
  final String backend;
  final String? error;

  bool get isReady => installed && (initialized || error == null);
}

class LiteRtDownloadProgress {
  const LiteRtDownloadProgress({required this.fraction, required this.stage});

  final double fraction;
  final String stage;
}

/// Dart client for Android **Google AI Edge LiteRT-LM** (`Gemma3-1B-IT`
/// quantized `.litertlm`, ~529–626 MB) running on-demand in `context.filesDir`
/// for non-AICore Android devices such as Samsung Galaxy Tab S10 FE.
class AndroidLiteRtLmService {
  AndroidLiteRtLmService({
    MethodChannel? channel,
    http.Client? httpClient,
    SecureTokenStorage? tokenStorage,
  }) : _channel =
           channel ??
           const MethodChannel('com.utsav.research_reader/litert_lm'),
       _injectedClient = httpClient,
       _tokenStorage = tokenStorage ?? SecureTokenStorage();

  static const String gemma3DownloadUrl =
      'https://huggingface.co/litert-community/Gemma3-1B-IT/resolve/main/gemma3-1b-it-int4.litertlm';
  static const String defaultModelFileName = 'gemma3-1b-it-int4.litertlm';
  static const double estimatedModelSizeMb = 555.0;

  final MethodChannel _channel;
  final http.Client? _injectedClient;
  final SecureTokenStorage _tokenStorage;

  bool get isSupportedPlatform => !kIsWeb && Platform.isAndroid;

  Future<LiteRtModelStatus> getStatus() async {
    if (!isSupportedPlatform) {
      return const LiteRtModelStatus(
        installed: false,
        error: 'LiteRT-LM is only used on Android.',
      );
    }
    try {
      final resp = await _channel.invokeMapMethod<String, dynamic>('getStatus');
      if (resp == null) {
        return const LiteRtModelStatus(
          installed: false,
          error: 'LiteRT-LM bridge returned null.',
        );
      }
      return LiteRtModelStatus(
        installed: resp['installed'] == true,
        initialized: resp['initialized'] == true,
        modelPath: resp['modelPath'] as String? ?? '',
        modelName: resp['modelName'] as String? ?? defaultModelFileName,
        sizeBytes: (resp['sizeBytes'] as num? ?? 0).toInt(),
        backend: resp['backend'] as String? ?? 'uninitialized',
        error: resp['error'] as String?,
      );
    } catch (e) {
      return LiteRtModelStatus(installed: false, error: e.toString());
    }
  }

  Future<LiteRtModelStatus> initialize({String? customModelPath}) async {
    if (!isSupportedPlatform) {
      return const LiteRtModelStatus(installed: false);
    }
    try {
      final resp = await _channel.invokeMapMethod<String, dynamic>(
        'initialize',
        {'modelPath': customModelPath},
      );
      if (resp == null) {
        return const LiteRtModelStatus(
          installed: false,
          error: 'LiteRT-LM initialization returned null.',
        );
      }
      return LiteRtModelStatus(
        installed: resp['installed'] == true,
        initialized: resp['ok'] == true,
        modelPath: resp['modelPath'] as String? ?? '',
        backend: resp['backend'] as String? ?? 'error',
        error: resp['error'] as String?,
      );
    } catch (e) {
      return LiteRtModelStatus(installed: false, error: e.toString());
    }
  }

  /// Downloads `gemma3-1b-it-int4.litertlm` on-demand into Android internal
  /// storage (`context.filesDir/litert_models/`). Supports an optional Hugging
  /// Face access token (since `litert-community/Gemma3-1B-IT` requires license
  /// acknowledgement) or a custom mirror URL.
  Future<LiteRtModelStatus> downloadModel({
    String downloadUrl = gemma3DownloadUrl,
    String? huggingFaceToken,
    void Function(LiteRtDownloadProgress progress)? onProgress,
    CancellationToken? cancelToken,
    String? customTargetDir,
  }) async {
    final token = cancelToken ?? CancellationToken();
    final targetDirPath =
        customTargetDir ??
        (isSupportedPlatform
            ? (await _channel.invokeMethod<String>('getModelDir') ?? '')
            : '');
    if (targetDirPath.isEmpty) {
      throw StateError('Could not resolve Android internal storage directory.');
    }

    final dir = Directory(targetDirPath);
    if (!await dir.exists()) await dir.create(recursive: true);
    final destFile = File(p.join(dir.path, defaultModelFileName));
    final partFile = File('${destFile.path}.part');

    final client = _injectedClient ?? http.Client();
    token.addListener(() {
      if (_injectedClient == null) client.close();
    });

    try {
      onProgress?.call(
        const LiteRtDownloadProgress(
          fraction: 0.02,
          stage: 'Connecting to Gemma 3 1B (LiteRT-LM) download...',
        ),
      );
      final resolvedToken =
          (huggingFaceToken != null && huggingFaceToken.trim().isNotEmpty)
          ? huggingFaceToken.trim()
          : (await _tokenStorage.readHuggingFaceToken())?.trim();

      final req = http.Request('GET', Uri.parse(downloadUrl));
      req.headers['User-Agent'] = 'ResearchReaderByUtsav/2.1';
      if (resolvedToken != null && resolvedToken.isNotEmpty) {
        req.headers['Authorization'] = 'Bearer $resolvedToken';
      }
      final resp = await client.send(req);
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        throw HttpException(
          'Gemma 3 1B requires accepting the license at ${SecureTokenStorage.gemma3RepoUrl} and entering a free local Hugging Face token from ${SecureTokenStorage.hfTokensHelpUrl} (HTTP ${resp.statusCode}). Or download ungated Qwen2.5-1.5B with zero token.',
        );
      }
      if (resp.statusCode != 200) {
        throw HttpException(
          'Download failed with HTTP ${resp.statusCode}. Check your connection or import a local .litertlm file.',
        );
      }

      final total = resp.contentLength ?? (555 * 1024 * 1024);
      var received = 0;
      final sink = partFile.openWrite();
      try {
        await for (final chunk in resp.stream) {
          if (token.isCancelled) throw const CancelledException();
          sink.add(chunk);
          received += chunk.length;
          final frac = total > 0
              ? (received / total * 0.94).clamp(0.02, 0.94)
              : 0.5;
          final mb = (received / (1024 * 1024)).toStringAsFixed(1);
          onProgress?.call(
            LiteRtDownloadProgress(
              fraction: frac,
              stage: 'Downloading Gemma 3 1B ($mb MB)...',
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

      onProgress?.call(
        const LiteRtDownloadProgress(
          fraction: 0.97,
          stage: 'Initializing LiteRT-LM engine (GPU / XNNPACK)...',
        ),
      );

      if (isSupportedPlatform) {
        final initStatus = await initialize(customModelPath: destFile.path);
        onProgress?.call(
          LiteRtDownloadProgress(
            fraction: 1.0,
            stage: initStatus.initialized
                ? 'Gemma 3 1B ready (${initStatus.backend})'
                : (initStatus.error ?? 'Downloaded Gemma 3 1B'),
          ),
        );
        return initStatus;
      }
      return LiteRtModelStatus(
        installed: true,
        initialized: true,
        modelPath: destFile.path,
        sizeBytes: await destFile.length(),
        backend: 'XNNPACK CPU',
      );
    } catch (_) {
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

  /// Copies a user-selected local `.litertlm` / `.tflite` file into Android
  /// internal storage and initializes LiteRT-LM immediately.
  Future<LiteRtModelStatus> importLocalModelFile(String sourcePath) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Model file not found', sourcePath);
    }
    final targetDirPath = isSupportedPlatform
        ? (await _channel.invokeMethod<String>('getModelDir') ?? '')
        : '';
    if (targetDirPath.isEmpty) {
      throw StateError('Android internal model directory unavailable.');
    }
    final dir = Directory(targetDirPath);
    if (!await dir.exists()) await dir.create(recursive: true);
    final dest = File(p.join(dir.path, p.basename(sourcePath)));
    await source.copy(dest.path);
    return initialize(customModelPath: dest.path);
  }

  Future<void> deleteModel() async {
    if (!isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<void>('deleteModel');
    } catch (_) {}
  }

  Future<String?> summarizeChunk(
    String input, {
    CancellationToken? cancelToken,
  }) async {
    if (!isSupportedPlatform ||
        input.trim().isEmpty ||
        cancelToken?.isCancelled == true) {
      return null;
    }
    final prompt =
        'Summarize this academic figure or table in 1-2 natural spoken English sentences for an audiobook. Keep key findings and numbers accurate. Output only spoken text:\n\n$input';
    return _generate(prompt, cancelToken: cancelToken);
  }

  Future<String?> rewriteChunk(
    String sanitizedChunk, {
    CancellationToken? cancelToken,
  }) async {
    if (!isSupportedPlatform ||
        sanitizedChunk.trim().isEmpty ||
        cancelToken?.isCancelled == true) {
      return null;
    }
    final prompt =
        'Rewrite this scientific paragraph into smooth spoken English for narration without dropping key numbers or claims. Output only spoken text:\n\n$sanitizedChunk';
    return _generate(prompt, cancelToken: cancelToken);
  }

  Future<String?> _generate(
    String prompt, {
    CancellationToken? cancelToken,
  }) async {
    try {
      final resp = await _channel
          .invokeMapMethod<String, dynamic>('generate', {'prompt': prompt})
          .timeout(const Duration(seconds: 25));
      if (cancelToken?.isCancelled == true || resp == null) return null;
      if (resp['ok'] == true) {
        final txt = (resp['text'] as String? ?? '').trim();
        return txt.isEmpty ? null : txt;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
