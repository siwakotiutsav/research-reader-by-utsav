import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/utils/cancellation_token.dart';

enum AiCoreFeatureStatus { available, downloadable, downloading, unavailable }

class AiCoreStatusResult {
  const AiCoreStatusResult({required this.status, this.error});

  final AiCoreFeatureStatus status;
  final String? error;

  bool get isReady => status == AiCoreFeatureStatus.available;
}

/// Dart interface to Android Google ML Kit GenAI (Summarization & Rewriting)
/// backed by system AICore / Gemini Nano. Returns `unavailable` cleanly on
/// non-Android platforms or unsupported Android hardware.
class AndroidMlKitGenAiService {
  AndroidMlKitGenAiService({MethodChannel? channel})
    : _channel =
          channel ??
          const MethodChannel('com.utsav.research_reader/mlkit_genai');

  static const int maxPromptChars = 2200; // Strictly well under 1,024 tokens
  final MethodChannel _channel;

  bool get isAndroidPlatform => !kIsWeb && Platform.isAndroid;

  Future<AiCoreStatusResult> checkStatus() async {
    if (!isAndroidPlatform) {
      return const AiCoreStatusResult(status: AiCoreFeatureStatus.unavailable);
    }
    try {
      final resp = await _channel.invokeMapMethod<String, dynamic>(
        'checkStatus',
      );
      return AiCoreStatusResult(
        status: _parseStatus(resp?['status'] as String?),
        error: resp?['error'] as String?,
      );
    } catch (e) {
      return AiCoreStatusResult(
        status: AiCoreFeatureStatus.unavailable,
        error: e.toString(),
      );
    }
  }

  Future<AiCoreStatusResult> warmup() async {
    if (!isAndroidPlatform) {
      return const AiCoreStatusResult(status: AiCoreFeatureStatus.unavailable);
    }
    try {
      final resp = await _channel.invokeMapMethod<String, dynamic>('warmup');
      return AiCoreStatusResult(
        status: _parseStatus(resp?['status'] as String?),
      );
    } catch (e) {
      return AiCoreStatusResult(
        status: AiCoreFeatureStatus.unavailable,
        error: e.toString(),
      );
    }
  }

  Future<AiCoreStatusResult> downloadFeature() async {
    if (!isAndroidPlatform) {
      return const AiCoreStatusResult(status: AiCoreFeatureStatus.unavailable);
    }
    try {
      final resp = await _channel.invokeMapMethod<String, dynamic>(
        'downloadFeature',
      );
      return AiCoreStatusResult(
        status: _parseStatus(resp?['status'] as String?),
        error: resp?['error'] as String?,
      );
    } catch (e) {
      return AiCoreStatusResult(
        status: AiCoreFeatureStatus.unavailable,
        error: e.toString(),
      );
    }
  }

  /// Summarizes a short chunk (figure/table caption + brief context) via AICore.
  /// Returns `null` cleanly on BUSY, quota, unavailable, or cancelled calls.
  Future<String?> summarizeChunk(
    String input, {
    CancellationToken? cancelToken,
  }) async {
    if (!isAndroidPlatform || cancelToken?.isCancelled == true) return null;
    final trimmed = _truncateForTokenLimit(input);
    if (trimmed.isEmpty) return null;
    try {
      final resp = await _channel
          .invokeMapMethod<String, dynamic>('summarize', {'text': trimmed})
          .timeout(const Duration(seconds: 12));
      if (cancelToken?.isCancelled == true) return null;
      if (resp?['ok'] == true) {
        final text = (resp?['text'] as String? ?? '').trim();
        return text.isEmpty ? null : text;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Rewrites a single short sanitized paragraph for fluent speech via AICore.
  /// Returns `null` cleanly on BUSY, quota, unavailable, or cancelled calls.
  Future<String?> rewriteChunk(
    String input, {
    CancellationToken? cancelToken,
  }) async {
    if (!isAndroidPlatform || cancelToken?.isCancelled == true) return null;
    final trimmed = _truncateForTokenLimit(input, limit: 1800);
    if (trimmed.isEmpty) return null;
    try {
      final resp = await _channel
          .invokeMapMethod<String, dynamic>('rewrite', {'text': trimmed})
          .timeout(const Duration(seconds: 12));
      if (cancelToken?.isCancelled == true) return null;
      if (resp?['ok'] == true) {
        final text = (resp?['text'] as String? ?? '').trim();
        return text.isEmpty ? null : text;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static String _truncateForTokenLimit(
    String input, {
    int limit = maxPromptChars,
  }) {
    final cleaned = input.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.length <= limit) return cleaned;
    return cleaned.substring(0, limit).trim();
  }

  AiCoreFeatureStatus _parseStatus(String? raw) => switch (raw) {
    'available' => AiCoreFeatureStatus.available,
    'downloadable' => AiCoreFeatureStatus.downloadable,
    'downloading' => AiCoreFeatureStatus.downloading,
    _ => AiCoreFeatureStatus.unavailable,
  };
}
