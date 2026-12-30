import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/models/app_settings.dart';
import '../core/utils/cancellation_token.dart';
import 'android_litert_lm_service.dart';
import 'android_mlkit_genai_service.dart';
import 'local_gguf_llm_service.dart';
import 'ollama_service.dart';

class AiEngineDiagnostic {
  const AiEngineDiagnostic({
    required this.activeEngineName,
    required this.isAiActive,
    required this.statusLabel,
    required this.details,
  });

  final String activeEngineName;
  final bool isAiActive;
  final String statusLabel;
  final String details;
}

class SmartNarrationOutput {
  const SmartNarrationOutput({
    required this.text,
    required this.providerUsed,
    required this.wasAiEnhanced,
  });

  final String text;
  final String providerUsed;
  final bool wasAiEnhanced;
}

/// Unified per-chunk Smart Narration provider interface.
/// Processes ONE logical paragraph or figure/table caption at a time (never the
/// entire PDF), preserving numbers and claims while guaranteeing instant fallback
/// to the always-on deterministic sanitizer if any AI provider is unavailable/busy.
abstract class SmartNarrationProvider {
  String get providerName;

  Future<bool> isReady();

  Future<SmartNarrationOutput> narrateProseChunk({
    required String sanitizedChunk,
    CancellationToken? cancelToken,
  });

  Future<SmartNarrationOutput> summarizeFigureOrTable({
    required bool isTable,
    required String sanitizedCaption,
    required String surroundingContext,
    CancellationToken? cancelToken,
  });

  /// Runs a strictly grounded prompt at [temperature] (`0.0` for Summary/Q&A,
  /// `0.1` for Podcast) against `<source>...</source>` delimiters.
  Future<String?> generateGrounded({
    required String prompt,
    double temperature = 0.0,
    CancellationToken? cancelToken,
  }) async => null;
}

/// Always-on, zero-cost deterministic fallback provider.
class DeterministicSanitizerProvider implements SmartNarrationProvider {
  const DeterministicSanitizerProvider();

  @override
  String get providerName => 'Deterministic Sanitizer';

  @override
  Future<bool> isReady() async => true;

  @override
  Future<SmartNarrationOutput> narrateProseChunk({
    required String sanitizedChunk,
    CancellationToken? cancelToken,
  }) async {
    return SmartNarrationOutput(
      text: sanitizedChunk,
      providerUsed: providerName,
      wasAiEnhanced: false,
    );
  }

  @override
  Future<SmartNarrationOutput> summarizeFigureOrTable({
    required bool isTable,
    required String sanitizedCaption,
    required String surroundingContext,
    CancellationToken? cancelToken,
  }) async {
    return SmartNarrationOutput(
      text: sanitizedCaption,
      providerUsed: providerName,
      wasAiEnhanced: false,
    );
  }

  @override
  Future<String?> generateGrounded({
    required String prompt,
    double temperature = 0.0,
    CancellationToken? cancelToken,
  }) async => null;
}

/// Local or LAN Ollama Smart Narration provider (qwen3:8b / qwen3:4b).
class OllamaSmartNarrationProvider implements SmartNarrationProvider {
  OllamaSmartNarrationProvider({
    required this.ollamaService,
    required this.baseUrl,
    required this.model,
  });

  final OllamaAiService ollamaService;
  final String baseUrl;
  final String model;

  @override
  String get providerName => 'Ollama ($model)';

  @override
  Future<bool> isReady() async {
    final status = await ollamaService.detectLocalOllama(baseUrl: baseUrl);
    return status.isAvailable && status.installedModels.isNotEmpty;
  }

  @override
  Future<SmartNarrationOutput> narrateProseChunk({
    required String sanitizedChunk,
    CancellationToken? cancelToken,
  }) async {
    final refined = await ollamaService.refineProseForSpeech(
      rawProse: sanitizedChunk,
      model: model,
      baseUrl: baseUrl,
      cancelToken: cancelToken,
    );
    if (refined != null && refined.isNotEmpty) {
      return SmartNarrationOutput(
        text: refined,
        providerUsed: providerName,
        wasAiEnhanced: true,
      );
    }
    return SmartNarrationOutput(
      text: sanitizedChunk,
      providerUsed: 'Deterministic Sanitizer',
      wasAiEnhanced: false,
    );
  }

  @override
  Future<SmartNarrationOutput> summarizeFigureOrTable({
    required bool isTable,
    required String sanitizedCaption,
    required String surroundingContext,
    CancellationToken? cancelToken,
  }) async {
    final summary = await ollamaService.summarizeFigureOrTable(
      isTable: isTable,
      caption: sanitizedCaption,
      surroundingContext: surroundingContext,
      model: model,
      baseUrl: baseUrl,
      cancelToken: cancelToken,
    );
    if (summary != null && summary.isNotEmpty) {
      return SmartNarrationOutput(
        text: summary,
        providerUsed: providerName,
        wasAiEnhanced: true,
      );
    }
    return SmartNarrationOutput(
      text: sanitizedCaption,
      providerUsed: 'Deterministic Sanitizer',
      wasAiEnhanced: false,
    );
  }

  @override
  Future<String?> generateGrounded({
    required String prompt,
    double temperature = 0.0,
    CancellationToken? cancelToken,
  }) => ollamaService.generateGrounded(
    prompt: prompt,
    model: model,
    baseUrl: baseUrl,
    temperature: temperature,
    cancelToken: cancelToken,
  );
}

/// Android on-device Google ML Kit GenAI provider (AICore / Gemini Nano).
/// Keeps every prompt short (well under 1,024 tokens) and never blocks on
/// BUSY or UNAVAILABLE errors.
class AndroidMlKitSmartNarrationProvider implements SmartNarrationProvider {
  AndroidMlKitSmartNarrationProvider(this.mlKitService);

  final AndroidMlKitGenAiService mlKitService;

  @override
  String get providerName => 'Android AICore (Gemini Nano)';

  @override
  Future<bool> isReady() async {
    final status = await mlKitService.checkStatus();
    return status.isReady;
  }

  @override
  Future<SmartNarrationOutput> narrateProseChunk({
    required String sanitizedChunk,
    CancellationToken? cancelToken,
  }) async {
    final rewritten = await mlKitService.rewriteChunk(
      sanitizedChunk,
      cancelToken: cancelToken,
    );
    if (rewritten != null && rewritten.isNotEmpty) {
      return SmartNarrationOutput(
        text: rewritten,
        providerUsed: providerName,
        wasAiEnhanced: true,
      );
    }
    return SmartNarrationOutput(
      text: sanitizedChunk,
      providerUsed: 'Deterministic Sanitizer',
      wasAiEnhanced: false,
    );
  }

  @override
  Future<SmartNarrationOutput> summarizeFigureOrTable({
    required bool isTable,
    required String sanitizedCaption,
    required String surroundingContext,
    CancellationToken? cancelToken,
  }) async {
    final kind = isTable ? 'Table' : 'Figure';
    final briefContext = surroundingContext.length > 600
        ? surroundingContext.substring(0, 600)
        : surroundingContext;
    final input = '$kind caption: $sanitizedCaption. Context: $briefContext';
    final summary = await mlKitService.summarizeChunk(
      input,
      cancelToken: cancelToken,
    );
    if (summary != null && summary.isNotEmpty) {
      return SmartNarrationOutput(
        text: summary,
        providerUsed: providerName,
        wasAiEnhanced: true,
      );
    }
    return SmartNarrationOutput(
      text: sanitizedCaption,
      providerUsed: 'Deterministic Sanitizer',
      wasAiEnhanced: false,
    );
  }

  @override
  Future<String?> generateGrounded({
    required String prompt,
    double temperature = 0.0,
    CancellationToken? cancelToken,
  }) => mlKitService.summarizeChunk(prompt, cancelToken: cancelToken);
}

/// Android on-device Google AI Edge LiteRT-LM provider (`Gemma3-1B-IT`
/// quantized `.litertlm`) for non-AICore Android devices (e.g. Samsung Galaxy
/// Tab S10 FE). Runs off the main UI thread with GPU / XNNPACK auto-detection.
class AndroidLiteRtLmSmartNarrationProvider implements SmartNarrationProvider {
  AndroidLiteRtLmSmartNarrationProvider(this.liteRtService);

  final AndroidLiteRtLmService liteRtService;
  String _lastBackend = 'XNNPACK CPU';

  @override
  String get providerName => 'LiteRT-LM Gemma 3 1B ($_lastBackend)';

  @override
  Future<bool> isReady() async {
    final status = await liteRtService.getStatus();
    if (status.backend != 'uninitialized') {
      _lastBackend = status.backend;
    }
    return status.installed;
  }

  @override
  Future<SmartNarrationOutput> narrateProseChunk({
    required String sanitizedChunk,
    CancellationToken? cancelToken,
  }) async {
    final rewritten = await liteRtService.rewriteChunk(
      sanitizedChunk,
      cancelToken: cancelToken,
    );
    if (rewritten != null && rewritten.isNotEmpty) {
      return SmartNarrationOutput(
        text: rewritten,
        providerUsed: providerName,
        wasAiEnhanced: true,
      );
    }
    return SmartNarrationOutput(
      text: sanitizedChunk,
      providerUsed: 'Deterministic Sanitizer',
      wasAiEnhanced: false,
    );
  }

  @override
  Future<SmartNarrationOutput> summarizeFigureOrTable({
    required bool isTable,
    required String sanitizedCaption,
    required String surroundingContext,
    CancellationToken? cancelToken,
  }) async {
    final kind = isTable ? 'Table' : 'Figure';
    final briefContext = surroundingContext.length > 600
        ? surroundingContext.substring(0, 600)
        : surroundingContext;
    final input = '$kind caption: $sanitizedCaption. Context: $briefContext';
    final summary = await liteRtService.summarizeChunk(
      input,
      cancelToken: cancelToken,
    );
    if (summary != null && summary.isNotEmpty) {
      return SmartNarrationOutput(
        text: summary,
        providerUsed: providerName,
        wasAiEnhanced: true,
      );
    }
    return SmartNarrationOutput(
      text: sanitizedCaption,
      providerUsed: 'Deterministic Sanitizer',
      wasAiEnhanced: false,
    );
  }

  @override
  Future<String?> generateGrounded({
    required String prompt,
    double temperature = 0.0,
    CancellationToken? cancelToken,
  }) => liteRtService.rewriteChunk(prompt, cancelToken: cancelToken);
}

/// Cross-platform on-device `llama.cpp` GGUF provider
/// (`Qwen2.5-1.5B-Instruct-GGUF`, Apache-2.0, ungated — zero HF token required).
class LocalGgufSmartNarrationProvider implements SmartNarrationProvider {
  LocalGgufSmartNarrationProvider(this.ggufService);

  final LocalGgufLlmService ggufService;

  @override
  String get providerName => 'Qwen2.5-1.5B GGUF (llama.cpp)';

  @override
  Future<bool> isReady() async {
    final status = await ggufService.getStatus();
    return status.installed;
  }

  @override
  Future<SmartNarrationOutput> narrateProseChunk({
    required String sanitizedChunk,
    CancellationToken? cancelToken,
  }) async {
    final rewritten = await ggufService.rewriteChunk(
      sanitizedChunk,
      cancelToken: cancelToken,
    );
    if (rewritten != null && rewritten.isNotEmpty) {
      return SmartNarrationOutput(
        text: rewritten,
        providerUsed: providerName,
        wasAiEnhanced: true,
      );
    }
    return SmartNarrationOutput(
      text: sanitizedChunk,
      providerUsed: 'Deterministic Sanitizer',
      wasAiEnhanced: false,
    );
  }

  @override
  Future<SmartNarrationOutput> summarizeFigureOrTable({
    required bool isTable,
    required String sanitizedCaption,
    required String surroundingContext,
    CancellationToken? cancelToken,
  }) async {
    final summary = await ggufService.summarizeFigureOrTable(
      isTable: isTable,
      caption: sanitizedCaption,
      surroundingContext: surroundingContext,
      cancelToken: cancelToken,
    );
    if (summary != null && summary.isNotEmpty) {
      return SmartNarrationOutput(
        text: summary,
        providerUsed: providerName,
        wasAiEnhanced: true,
      );
    }
    return SmartNarrationOutput(
      text: sanitizedCaption,
      providerUsed: 'Deterministic Sanitizer',
      wasAiEnhanced: false,
    );
  }

  @override
  Future<String?> generateGrounded({
    required String prompt,
    double temperature = 0.0,
    CancellationToken? cancelToken,
  }) => ggufService.generateGrounded(
    prompt: prompt,
    temperature: temperature,
    cancelToken: cancelToken,
  );
}

/// Platform-aware cascading SmartNarrationProvider enforcing exact priority:
/// - Desktop: Ollama (`qwen3:8b` / `qwen3:4b`) -> Local GGUF (`Qwen2.5-1.5B`)
///            -> Deterministic Sanitizer
/// - Android: ML Kit GenAI (AICore / Gemini Nano) -> LiteRT-LM (`Gemma 3 1B`)
///            -> Local GGUF (`Qwen2.5-1.5B`, ungated) -> Optional LAN Ollama
///            -> Deterministic Sanitizer
class CascadingSmartNarrationProvider implements SmartNarrationProvider {
  CascadingSmartNarrationProvider({
    required this.providers,
    this.fallback = const DeterministicSanitizerProvider(),
  });

  final List<SmartNarrationProvider> providers;
  final DeterministicSanitizerProvider fallback;

  factory CascadingSmartNarrationProvider.forPlatform({
    required NarrationSettings settings,
    required OllamaAiService ollamaService,
    required AndroidMlKitGenAiService mlKitService,
    AndroidLiteRtLmService? liteRtService,
    LocalGgufLlmService? ggufService,
    bool? isAndroidOverride,
  }) {
    if (!settings.enableAiSmartReading) {
      return CascadingSmartNarrationProvider(providers: const []);
    }

    final isAndroid = isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
    final chain = <SmartNarrationProvider>[];

    if (isAndroid) {
      chain.add(AndroidMlKitSmartNarrationProvider(mlKitService));
      chain.add(
        AndroidLiteRtLmSmartNarrationProvider(
          liteRtService ?? AndroidLiteRtLmService(),
        ),
      );
      if (ggufService != null) {
        chain.add(LocalGgufSmartNarrationProvider(ggufService));
      }
      if (settings.androidLanOllamaUrl.trim().isNotEmpty) {
        chain.add(
          OllamaSmartNarrationProvider(
            ollamaService: ollamaService,
            baseUrl: settings.androidLanOllamaUrl.trim(),
            model: settings.ollamaModel,
          ),
        );
      }
    } else {
      chain.add(
        OllamaSmartNarrationProvider(
          ollamaService: ollamaService,
          baseUrl: settings.ollamaBaseUrl,
          model: settings.ollamaModel,
        ),
      );
      if (ggufService != null) {
        chain.add(LocalGgufSmartNarrationProvider(ggufService));
      }
    }

    return CascadingSmartNarrationProvider(providers: chain);
  }

  /// Returns an explicit diagnostic describing which engine is active (never
  /// fails silently) so Settings can show a crisp AI Status badge.
  Future<AiEngineDiagnostic> diagnose() async {
    if (providers.isEmpty) {
      return const AiEngineDiagnostic(
        activeEngineName: 'Deterministic Sanitizer',
        isAiActive: false,
        statusLabel: 'Deterministic Sanitizer (AI Off)',
        details: 'Always-on academic sanitizer is active. Enable Smart Narration AI in Settings for local LLM summaries.',
      );
    }
    final checkedNotes = <String>[];
    for (final provider in providers) {
      try {
        if (await provider.isReady()) {
          return AiEngineDiagnostic(
            activeEngineName: provider.providerName,
            isAiActive: true,
            statusLabel: 'AI Ready · ${provider.providerName}',
            details:
                'Active Smart Narration backend: ${provider.providerName}. Falls back automatically to Deterministic Sanitizer if busy.',
          );
        }
        checkedNotes.add('${provider.providerName}: unavailable');
      } catch (e) {
        checkedNotes.add('${provider.providerName}: error ($e)');
      }
    }
    return AiEngineDiagnostic(
      activeEngineName: fallback.providerName,
      isAiActive: false,
      statusLabel: 'Fallback · Deterministic Sanitizer',
      details: checkedNotes.isEmpty
          ? 'No local AI backend detected; using Deterministic Sanitizer.'
          : '${checkedNotes.join(' · ')}. Using Deterministic Sanitizer.',
    );
  }

  @override
  String get providerName => providers.isEmpty
      ? fallback.providerName
      : providers.map((p) => p.providerName).join(' -> ');

  @override
  Future<bool> isReady() async {
    for (final provider in providers) {
      try {
        if (await provider.isReady()) return true;
      } catch (_) {}
    }
    return false;
  }

  @override
  Future<SmartNarrationOutput> narrateProseChunk({
    required String sanitizedChunk,
    CancellationToken? cancelToken,
  }) async {
    for (final provider in providers) {
      if (cancelToken?.isCancelled == true) break;
      try {
        final out = await provider.narrateProseChunk(
          sanitizedChunk: sanitizedChunk,
          cancelToken: cancelToken,
        );
        if (out.wasAiEnhanced) return out;
      } catch (_) {}
    }
    return fallback.narrateProseChunk(
      sanitizedChunk: sanitizedChunk,
      cancelToken: cancelToken,
    );
  }

  @override
  Future<SmartNarrationOutput> summarizeFigureOrTable({
    required bool isTable,
    required String sanitizedCaption,
    required String surroundingContext,
    CancellationToken? cancelToken,
  }) async {
    for (final provider in providers) {
      if (cancelToken?.isCancelled == true) break;
      try {
        final out = await provider.summarizeFigureOrTable(
          isTable: isTable,
          sanitizedCaption: sanitizedCaption,
          surroundingContext: surroundingContext,
          cancelToken: cancelToken,
        );
        if (out.wasAiEnhanced) return out;
      } catch (_) {}
    }
    return fallback.summarizeFigureOrTable(
      isTable: isTable,
      sanitizedCaption: sanitizedCaption,
      surroundingContext: surroundingContext,
      cancelToken: cancelToken,
    );
  }

  @override
  Future<String?> generateGrounded({
    required String prompt,
    double temperature = 0.0,
    CancellationToken? cancelToken,
  }) async {
    for (final provider in providers) {
      if (cancelToken?.isCancelled == true) break;
      try {
        final out = await provider.generateGrounded(
          prompt: prompt,
          temperature: temperature,
          cancelToken: cancelToken,
        );
        if (out != null && out.trim().isNotEmpty) return out.trim();
      } catch (_) {}
    }
    return null;
  }
}
