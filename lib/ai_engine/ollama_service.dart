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
    this.error,
  });

  final bool isAvailable;
  final List<String> installedModels;
  final String? recommendedInstalledModel;
  final String? error;
}

/// Optional Stage B Free Local AI engine backed by local Ollama
/// (`http://127.0.0.1:11434`). Uses zero paid APIs, never sends data off-device,
/// supports cooperative cancellation tokens, and always degrades cleanly to
/// Stage A deterministic reading when Ollama is unavailable.
class OllamaAiService {
  OllamaAiService({http.Client? httpClient}) : _injectedClient = httpClient;

  final http.Client? _injectedClient;

  /// Probes local Ollama and returns available local models.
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

      String? best;
      for (final rec in AppConstants.recommendedOllamaModels) {
        final prefix = rec.split(':').first;
        final match = models.where((m) => m == rec || m.startsWith('$prefix:'));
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
      );
    } catch (e) {
      return OllamaStatus(
        isAvailable: false,
        error: 'Local Ollama not detected at $baseUrl',
      );
    } finally {
      if (_injectedClient == null) client.close();
    }
  }

  /// Generates a concise spoken summary (1–2 sentences) of a detected figure or
  /// table from its caption and surrounding body context. Returns `null` on
  /// failure or cancellation so the caller seamlessly falls back to Stage A.
  Future<String?> summarizeFigureOrTable({
    required bool isTable,
    required String caption,
    required String surroundingContext,
    required String model,
    String baseUrl = AppConstants.defaultOllamaBaseUrl,
    CancellationToken? cancelToken,
  }) async {
    if (caption.trim().isEmpty) return null;
    if (cancelToken?.isCancelled == true) return null;

    final kind = isTable ? 'table' : 'figure';
    final prompt =
        '''
You are a scientific audiobook narrator. Summarize this research paper $kind for spoken audio in 1 to 2 clear, natural sentences.
Rules:
- Never read raw table cells, column headers, or LaTeX symbols.
- Preserve key numerical findings and percentages faithfully.
- Never invent data not present in the caption or context.
- Output ONLY the spoken summary sentence(s), with no markdown or preamble.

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

  /// Trims boilerplate/OCR noise from a prose paragraph without dropping key
  /// findings or scientific numbers. Returns `null` on failure/cancellation.
  Future<String?> refineProseForSpeech({
    required String rawProse,
    required String model,
    String baseUrl = AppConstants.defaultOllamaBaseUrl,
    CancellationToken? cancelToken,
  }) async {
    if (rawProse.trim().length < 80) return null;
    if (cancelToken?.isCancelled == true) return null;

    final prompt =
        '''
Clean the following scientific paragraph for natural audiobook narration.
Rules:
- Keep ALL scientific findings, claims, and exact numbers intact.
- Remove only boilerplate, broken OCR artifacts, stray LaTeX fragments, and awkward formatting.
- Do NOT summarize or omit meaningful scientific content.
- Output ONLY the cleaned paragraph text with no markdown or commentary.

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

  Future<String?> _generate({
    required String baseUrl,
    required String model,
    required String prompt,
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
              'options': {'temperature': 0.15, 'num_predict': 180},
            }),
          )
          .timeout(const Duration(seconds: 25));

      if (cancelToken?.isCancelled == true) return null;
      if (response.statusCode != 200) return null;

      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final text = (body['response'] as String? ?? '').trim();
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
