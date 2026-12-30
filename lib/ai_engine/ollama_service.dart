import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/constants/app_constants.dart';
import '../core/utils/cancellation_token.dart';

class OllamaStatus {
  const OllamaStatus({
    required this.isAvailable,
    this.installedModels = const [],
    this.recommendedInstalledModel,
    this.hasRecommendedQwen3 = false,
    this.error,
  });

  final bool isAvailable;
  final List<String> installedModels;
  final String? recommendedInstalledModel;
  final bool hasRecommendedQwen3;
  final String? error;
}

class OllamaPullProgress {
  const OllamaPullProgress({required this.fraction, required this.status});

  final double fraction;
  final String status;
}

/// Local / LAN Ollama Smart Narration client (zero paid APIs).
/// Prioritizes `qwen3:8b` (~5.2 GB) and `qwen3:4b` (~2.5 GB), supports
/// streaming model pulls (`POST /api/pull`), per-chunk narration rewriting,
/// figure/table summarization, and cooperative cancellation.
class OllamaAiService {
  OllamaAiService({http.Client? httpClient}) : _injectedClient = httpClient;

  final http.Client? _injectedClient;

  Future<OllamaStatus> detectLocalOllama({
    String baseUrl = AppConstants.defaultOllamaBaseUrl,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final client = _injectedClient ?? http.Client();
    try {
      final uri = Uri.parse('${_normalizeBase(baseUrl)}/api/tags');
      final response = await client.get(uri).timeout(timeout);
      if (response.statusCode != 200) {
        return OllamaStatus(
          isAvailable: false,
          error: 'Ollama responded with HTTP ${response.statusCode}',
        );
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final rawModels = body['models'] as List<dynamic>? ?? const [];
      final models = rawModels
          .map((m) => (m as Map<String, dynamic>)['name']?.toString() ?? '')
          .where((n) => n.isNotEmpty)
          .toList();

      final hasQwen3 = models.any(
        (m) => m.startsWith('qwen3:8b') || m.startsWith('qwen3:4b'),
      );

      String? best;
      for (final rec in AppConstants.recommendedOllamaModels) {
        final match = models.where((m) => m == rec || m.startsWith(rec));
        if (match.isNotEmpty) {
          best = match.first;
          break;
        }
      }
      best ??= models.isNotEmpty ? models.first : null;

      return OllamaStatus(
        isAvailable: true,
        installedModels: models,
        recommendedInstalledModel: best,
        hasRecommendedQwen3: hasQwen3,
      );
    } catch (_) {
      return OllamaStatus(
        isAvailable: false,
        error: 'Ollama not running at $baseUrl',
      );
    } finally {
      if (_injectedClient == null) client.close();
    }
  }

  /// Pulls a model (e.g. `qwen3:8b` or `qwen3:4b`) via Ollama's streaming
  /// `/api/pull` endpoint with real-time progress and cancellation support.
  Future<bool> pullModel({
    required String model,
    String baseUrl = AppConstants.defaultOllamaBaseUrl,
    void Function(OllamaPullProgress progress)? onProgress,
    CancellationToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) return false;
    final client = _injectedClient ?? http.Client();
    cancelToken?.addListener(() {
      if (_injectedClient == null) client.close();
    });

    try {
      onProgress?.call(
        OllamaPullProgress(
          fraction: 0.02,
          status: 'Starting pull for $model...',
        ),
      );
      final req = http.Request(
        'POST',
        Uri.parse('${_normalizeBase(baseUrl)}/api/pull'),
      );
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode({'name': model, 'stream': true});

      final resp = await client.send(req);
      if (resp.statusCode != 200) return false;

      var buffer = '';
      await for (final chunk in resp.stream.transform(utf8.decoder)) {
        if (cancelToken?.isCancelled == true) return false;
        buffer += chunk;
        final lines = buffer.split('\n');
        buffer = lines.removeLast();
        for (final line in lines) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) continue;
          try {
            final obj = jsonDecode(trimmed) as Map<String, dynamic>;
            final status = obj['status'] as String? ?? 'Pulling $model...';
            final completed = (obj['completed'] as num?)?.toDouble() ?? 0;
            final total = (obj['total'] as num?)?.toDouble() ?? 0;
            final frac = total > 0
                ? (completed / total).clamp(0.02, 0.99)
                : (status == 'success' ? 1.0 : 0.15);
            onProgress?.call(
              OllamaPullProgress(fraction: frac, status: status),
            );
          } catch (_) {}
        }
      }
      onProgress?.call(
        OllamaPullProgress(fraction: 1.0, status: '$model ready'),
      );
      return true;
    } catch (_) {
      return false;
    } finally {
      if (_injectedClient == null) client.close();
    }
  }

  /// Summarizes a figure or table in 1–2 spoken sentences using caption + context.
  Future<String?> summarizeFigureOrTable({
    required bool isTable,
    required String caption,
    required String surroundingContext,
    required String model,
    String baseUrl = AppConstants.defaultOllamaBaseUrl,
    CancellationToken? cancelToken,
  }) async {
    if (caption.trim().isEmpty || cancelToken?.isCancelled == true) return null;

    final kind = isTable ? 'table' : 'figure';
    final prompt =
        '''
You are a scientific audiobook narrator. Summarize this research paper $kind for spoken audio in 1 to 2 concise, fluent sentences.
Rules:
- Never read raw table cells, column headers, citations, or LaTeX symbols.
- Preserve key numerical findings and percentages faithfully.
- Output ONLY the spoken sentence(s), with no markdown, thinking tags, or preamble.

Caption:
$caption

Surrounding context:
$surroundingContext
''';

    return _generate(
      baseUrl: baseUrl,
      model: model,
      prompt: prompt,
      cancelToken: cancelToken,
    );
  }

  /// Rewrites a single logical paragraph into natural spoken English for TTS
  /// while preserving all key findings, claims, and exact numbers.
  Future<String?> refineProseForSpeech({
    required String rawProse,
    required String model,
    String baseUrl = AppConstants.defaultOllamaBaseUrl,
    CancellationToken? cancelToken,
  }) async {
    if (rawProse.trim().length < 60 || cancelToken?.isCancelled == true) {
      return null;
    }

    final prompt =
        '''
Rewrite this single academic paragraph into fluent, natural spoken English for an audiobook narrator.
Rules:
- Keep ALL key scientific findings, claims, and exact numbers intact.
- Remove any remaining citations, boilerplate, or noisy symbols.
- Output ONLY the spoken prose, with no markdown, thinking tags, or commentary.

Paragraph:
$rawProse
''';

    return _generate(
      baseUrl: baseUrl,
      model: model,
      prompt: prompt,
      cancelToken: cancelToken,
    );
  }

  Future<String?> generateGrounded({
    required String prompt,
    required String model,
    String baseUrl = AppConstants.defaultOllamaBaseUrl,
    double temperature = 0.0,
    int maxTokens = 260,
    CancellationToken? cancelToken,
  }) => _generate(
    baseUrl: baseUrl,
    model: model,
    prompt: prompt,
    temperature: temperature,
    maxTokens: maxTokens,
    cancelToken: cancelToken,
  );

  Future<String?> _generate({
    required String baseUrl,
    required String model,
    required String prompt,
    double temperature = 0.0,
    int maxTokens = 200,
    CancellationToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) return null;
    final client = _injectedClient ?? http.Client();
    cancelToken?.addListener(() {
      if (_injectedClient == null) client.close();
    });

    try {
      final uri = Uri.parse('${_normalizeBase(baseUrl)}/api/generate');
      final response = await client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'model': model,
              'prompt': prompt,
              'stream': false,
              'think': false, // Keep Qwen3 fast & non-verbose for real-time TTS
              'options': {'temperature': temperature, 'num_predict': maxTokens},
            }),
          )
          .timeout(const Duration(seconds: 25));

      if (cancelToken?.isCancelled == true || response.statusCode != 200) {
        return null;
      }
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      var text = (body['response'] as String? ?? '').trim();
      // Strip any <think>...</think> blocks if a reasoning model emits them
      text = text.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '').trim();
      if (text.isEmpty) return null;
      return text.replaceAll(RegExp(r'\s+'), ' ').trim();
    } catch (_) {
      return null;
    } finally {
      if (_injectedClient == null) client.close();
    }
  }

  String _normalizeBase(String url) {
    final trimmed = url.trim();
    if (trimmed.endsWith('/')) {
      return trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed.isEmpty ? AppConstants.defaultOllamaBaseUrl : trimmed;
  }
}
