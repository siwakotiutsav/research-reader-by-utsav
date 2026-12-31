import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../audio_player/narration_controller.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/cancellation_token.dart';
import '../../library/library_controller.dart';
import '../android_litert_lm_service.dart';
import '../android_mlkit_genai_service.dart';
import '../local_gguf_llm_service.dart';
import '../ollama_service.dart';
import '../secure_token_storage.dart';

/// Shared Narration AI Download Card shown right beside Kokoro (`af_heart`)
/// Voice Setup in both the First-Run Setup Wizard and Settings → Narration AI.
///
/// Offers:
/// 1. Local-only Hugging Face Token (`hf_...`) input stored privately via
///    [SecureTokenStorage] (Android KeyStore AES-256-GCM / OS private storage),
///    never committed to git or source code.
/// 2. **Gemma 3 1B IT (LiteRT-LM, ~555 MB, gated — uses local HF Token)**
///    with progress bar, retry, local `.litertlm` import, and delete.
/// 3. **Qwen2.5-1.5B-Instruct-GGUF (Apache-2.0, ~0.92 GB, ungated — zero token)**
///    running locally via `llama.cpp` (`llamadart`) on background threads across
///    Android (Pixel 10 Pro, Samsung Galaxy Tab S10 FE, etc.) and Desktop.
/// 4. Optional platform-native upgrades: Android AICore / Gemini Nano (when
///    supported) and Desktop Ollama (`qwen3:8b` / `qwen3:4b`).
class NarrationAiDownloadCard extends StatefulWidget {
  const NarrationAiDownloadCard({
    super.key,
    this.isAndroidOverride,
    this.compact = false,
    this.onBusyChanged,
  });

  final bool? isAndroidOverride;
  final bool compact;
  final ValueChanged<bool>? onBusyChanged;

  @override
  State<NarrationAiDownloadCard> createState() =>
      _NarrationAiDownloadCardState();
}

class _NarrationAiDownloadCardState extends State<NarrationAiDownloadCard> {
  bool get _isAndroid =>
      widget.isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);

  final _hfTokenCtrl = TextEditingController();
  bool _loading = true;
  bool _obscureToken = true;
  String? _savedTokenMasked;

  // Gemma 3 1B (LiteRT-LM)
  LiteRtModelStatus? _gemmaStatus;
  bool _downloadingGemma = false;
  double _gemmaProgress = 0.0;
  String _gemmaStage = '';
  String? _gemmaError;
  CancellationToken? _gemmaCancelToken;

  // Qwen2.5-1.5B-Instruct-GGUF (llama.cpp, Apache-2.0, ungated)
  LocalGgufModelStatus? _qwenGgufStatus;
  bool _downloadingQwenGguf = false;
  double _qwenGgufProgress = 0.0;
  String _qwenGgufStage = '';
  String? _qwenGgufError;
  CancellationToken? _qwenGgufCancelToken;
  bool _testingGguf = false;
  LocalGgufTestResult? _ggufTestResult;

  // Optional Android AICore / Desktop Ollama
  AiCoreStatusResult? _aiCoreStatus;
  bool _downloadingAiCore = false;
  OllamaStatus? _ollamaStatus;
  String _selectedOllamaModel = AppConstants.recommendedQwenModel;
  bool _pullingOllama = false;
  double _ollamaProgress = 0.0;
  String _ollamaStage = '';
  String? _ollamaError;

  bool get _isBusy =>
      _downloadingGemma ||
      _downloadingQwenGguf ||
      _downloadingAiCore ||
      _pullingOllama;

  void _notifyBusy() => widget.onBusyChanged?.call(_isBusy);

  @override
  void initState() {
    super.initState();
    _refreshAll();
  }

  @override
  void dispose() {
    _gemmaCancelToken?.cancel();
    _qwenGgufCancelToken?.cancel();
    _hfTokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshAll() async {
    try {
      final tokenStorage = context.read<SecureTokenStorage>();
      final liteRt = context.read<AndroidLiteRtLmService>();
      final gguf = context.read<LocalGgufLlmService>();
      final mlKit = context.read<AndroidMlKitGenAiService>();
      final ollama = context.read<OllamaAiService>();
      final library = context.read<LibraryController>();

      final savedToken = await tokenStorage.readHuggingFaceToken();
      final qwenStatus = await gguf.getStatus();
      LiteRtModelStatus? gemmaStatus;
      AiCoreStatusResult? aiCoreStatus;
      OllamaStatus? ollamaStatus;

      if (_isAndroid) {
        gemmaStatus = await liteRt.getStatus();
        aiCoreStatus = await mlKit.checkStatus();
      } else {
        ollamaStatus = await ollama.detectLocalOllama(
          baseUrl: library.settings.narration.ollamaBaseUrl,
        );
      }

      if (!mounted) return;
      setState(() {
        _savedTokenMasked = savedToken != null
            ? SecureTokenStorage.maskToken(savedToken)
            : null;
        _gemmaStatus = gemmaStatus;
        _qwenGgufStatus = qwenStatus;
        _aiCoreStatus = aiCoreStatus;
        _ollamaStatus = ollamaStatus;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openExternalUrl(String url, String label) async {
    await Clipboard.setData(ClipboardData(text: url));
    try {
      if (Platform.isWindows) {
        await Process.start('cmd', ['/c', 'start', '', url], runInShell: true);
      } else if (Platform.isMacOS) {
        await Process.start('open', [url]);
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [url]);
      }
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$label link copied: $url')));
    }
  }

  Future<void> _saveHfToken() async {
    final token = _hfTokenCtrl.text.trim();
    if (token.isEmpty) return;
    final storage = context.read<SecureTokenStorage>();
    await storage.saveHuggingFaceToken(token);
    _hfTokenCtrl.clear();
    if (mounted) {
      setState(() {
        _savedTokenMasked = SecureTokenStorage.maskToken(token);
        _gemmaError = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Hugging Face token saved privately on-device (never uploaded).',
          ),
        ),
      );
    }
  }

  Future<void> _clearHfToken() async {
    final storage = context.read<SecureTokenStorage>();
    await storage.deleteHuggingFaceToken();
    _hfTokenCtrl.clear();
    if (mounted) {
      setState(() => _savedTokenMasked = null);
    }
  }

  Future<void> _enableSmartNarrationInSettings() async {
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();
    final updated = library.settings.narration.copyWith(
      enableAiSmartReading: true,
    );
    await library.updateSettings(library.settings.copyWith(narration: updated));
    narration.updateSettings(updated);
    unawaited(narration.warmupPlatformAi());
  }

  Future<void> _downloadGemma3() async {
    final liteRt = context.read<AndroidLiteRtLmService>();
    final storage = context.read<SecureTokenStorage>();

    // Save typed token privately first if user didn't click Save explicitly
    final typed = _hfTokenCtrl.text.trim();
    if (typed.isNotEmpty) {
      await storage.saveHuggingFaceToken(typed);
      _savedTokenMasked = SecureTokenStorage.maskToken(typed);
      _hfTokenCtrl.clear();
    }

    _gemmaCancelToken = CancellationToken();
    setState(() {
      _downloadingGemma = true;
      _gemmaProgress = 0.02;
      _gemmaStage = 'Authenticating with local HF token...';
      _gemmaError = null;
    });
    _notifyBusy();

    try {
      final status = await liteRt.downloadModel(
        huggingFaceToken: typed.isNotEmpty ? typed : null,
        cancelToken: _gemmaCancelToken,
        onProgress: (p) {
          if (mounted) {
            setState(() {
              _gemmaProgress = p.fraction;
              _gemmaStage = p.stage;
            });
          }
        },
      );
      await _enableSmartNarrationInSettings();
      if (mounted) {
        setState(() {
          _downloadingGemma = false;
          _gemmaStatus = status;
          _gemmaProgress = 1.0;
        });
      }
    } on CancelledException {
      if (mounted) {
        setState(() {
          _downloadingGemma = false;
          _gemmaError = 'Gemma 3 1B download cancelled.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _downloadingGemma = false;
          _gemmaError = '$e';
        });
      }
    } finally {
      _notifyBusy();
    }
  }

  Future<void> _importLocalGemmaFile() async {
    final liteRt = context.read<AndroidLiteRtLmService>();
    final picked = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = picked?.files.single.path;
    if (path == null || path.isEmpty) return;

    setState(() {
      _downloadingGemma = true;
      _gemmaProgress = 0.55;
      _gemmaStage = 'Importing local .litertlm model...';
      _gemmaError = null;
    });
    _notifyBusy();
    try {
      final st = await liteRt.importLocalModelFile(path);
      await _enableSmartNarrationInSettings();
      if (mounted) {
        setState(() {
          _downloadingGemma = false;
          _gemmaStatus = st;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _downloadingGemma = false;
          _gemmaError = 'Import failed: $e';
        });
      }
    } finally {
      _notifyBusy();
    }
  }

  Future<void> _deleteGemma3() async {
    final liteRt = context.read<AndroidLiteRtLmService>();
    final narration = context.read<NarrationController>();
    await liteRt.deleteModel();
    await narration.warmupPlatformAi();
    await _refreshAll();
  }

  Future<void> _downloadQwenGguf({bool useTinyLlama = false}) async {
    final gguf = context.read<LocalGgufLlmService>();
    _qwenGgufCancelToken = CancellationToken();
    final label = useTinyLlama
        ? 'Llama-3.2-1B (~0.77 GB)'
        : 'Qwen2.5-1.5B (~0.92 GB)';
    setState(() {
      _downloadingQwenGguf = true;
      _qwenGgufProgress = 0.02;
      _qwenGgufStage = 'Starting ungated $label download (no token needed)...';
      _qwenGgufError = null;
    });
    _notifyBusy();

    try {
      final status = await gguf.downloadModel(
        downloadUrl: useTinyLlama
            ? LocalGgufLlmService.llama32DownloadUrl
            : LocalGgufLlmService.qwen25DownloadUrl,
        targetFileName: useTinyLlama
            ? LocalGgufLlmService.llama32ModelFileName
            : LocalGgufLlmService.defaultModelFileName,
        cancelToken: _qwenGgufCancelToken,
        onProgress: (p) {
          if (mounted) {
            setState(() {
              _qwenGgufProgress = p.fraction;
              _qwenGgufStage = p.stage;
            });
          }
        },
      );
      await _enableSmartNarrationInSettings();
      if (mounted) {
        setState(() {
          _downloadingQwenGguf = false;
          _qwenGgufStatus = status;
          _qwenGgufProgress = 1.0;
        });
      }
    } on CancelledException {
      if (mounted) {
        setState(() {
          _downloadingQwenGguf = false;
          _qwenGgufError = 'Qwen2.5-1.5B download cancelled.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _downloadingQwenGguf = false;
          _qwenGgufError = '$e';
        });
      }
    } finally {
      _notifyBusy();
    }
  }

  Future<void> _deleteQwenGguf() async {
    final gguf = context.read<LocalGgufLlmService>();
    final narration = context.read<NarrationController>();
    await gguf.deleteModel();
    _ggufTestResult = null;
    await narration.warmupPlatformAi();
    await _refreshAll();
  }

  Future<void> _runGgufSanityTest() async {
    final gguf = context.read<LocalGgufLlmService>();
    final narration = context.read<NarrationController>();
    setState(() {
      _testingGguf = true;
      _ggufTestResult = null;
      _qwenGgufError = null;
    });
    final result = await gguf.runSanityTest();
    if (result.ok) {
      await _enableSmartNarrationInSettings();
      await narration.warmupPlatformAi();
    }
    if (mounted) {
      setState(() {
        _testingGguf = false;
        _ggufTestResult = result;
        if (!result.ok && result.error != null) {
          _qwenGgufError = result.error;
        }
      });
    }
  }

  Future<void> _downloadAiCoreAdapter() async {
    final mlKit = context.read<AndroidMlKitGenAiService>();
    setState(() => _downloadingAiCore = true);
    _notifyBusy();
    try {
      final st = await mlKit.downloadFeature();
      if (st.isReady) {
        await mlKit.warmup();
        await _enableSmartNarrationInSettings();
      }
      if (mounted) {
        setState(() {
          _downloadingAiCore = false;
          _aiCoreStatus = st;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _downloadingAiCore = false);
    } finally {
      _notifyBusy();
    }
  }

  Future<void> _pullOllamaModel() async {
    final ollama = context.read<OllamaAiService>();
    final library = context.read<LibraryController>();
    setState(() {
      _pullingOllama = true;
      _ollamaProgress = 0.02;
      _ollamaStage = 'Pulling $_selectedOllamaModel via Ollama...';
      _ollamaError = null;
    });
    _notifyBusy();
    try {
      await ollama.pullModel(
        model: _selectedOllamaModel,
        baseUrl: library.settings.narration.ollamaBaseUrl,
        onProgress: (p) {
          if (mounted) {
            setState(() {
              _ollamaProgress = p.fraction;
              _ollamaStage = p.status;
            });
          }
        },
      );
      final updatedNarration = library.settings.narration.copyWith(
        enableAiSmartReading: true,
        ollamaModel: _selectedOllamaModel,
      );
      await library.updateSettings(
        library.settings.copyWith(narration: updatedNarration),
      );
      if (mounted) {
        context.read<NarrationController>().updateSettings(updatedNarration);
        unawaited(context.read<NarrationController>().warmupPlatformAi());
      }
      await _refreshAll();
    } catch (e) {
      if (mounted) setState(() => _ollamaError = '$e');
    } finally {
      if (mounted) setState(() => _pullingOllama = false);
      _notifyBusy();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    NarrationController? narration;
    try {
      narration = context.watch<NarrationController>();
    } catch (_) {
      narration = null;
    }
    final diag = narration?.aiDiagnostic;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 14),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    final gemmaInstalled = _gemmaStatus?.installed == true;
    final qwenGgufInstalled = _qwenGgufStatus?.installed == true;
    final aiCoreReady = _aiCoreStatus?.isReady == true;
    final ollamaReady = _ollamaStatus?.hasRecommendedQwen3 == true;
    final anyAiReady =
        gemmaInstalled || qwenGgufInstalled || aiCoreReady || ollamaReady;
    final statusBadgeLabel =
        diag?.statusLabel ??
        (anyAiReady ? 'AI Ready' : 'Deterministic Sanitizer');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.45,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: anyAiReady
              ? theme.colorScheme.primary.withValues(alpha: 0.5)
              : theme.colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header + live AI Status Badge
          Row(
            children: [
              Icon(
                anyAiReady
                    ? Icons.check_circle_rounded
                    : Icons.psychology_outlined,
                size: 20,
                color: anyAiReady
                    ? theme.colorScheme.primary
                    : theme.colorScheme.secondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _isAndroid
                      ? '2. On-Device Narration AI (LiteRT-LM, GGUF & ML Kit GenAI (AICore))'
                      : '2. On-Device Narration AI (GGUF, LiteRT-LM & Local Ollama)',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              Chip(
                label: Text(statusBadgeLabel),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Runs asynchronously ahead of Kokoro inside the full-paper bake queue so Chunk 0 plays instantly. If no model is installed, the built-in Deterministic Sanitizer always works offline.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),

          // Option A: Gemma 3 1B IT (LiteRT-LM, gated — uses user's local HF token)
          _buildOptionBox(
            theme: theme,
            installed: gemmaInstalled,
            title: 'Option 1: Gemma 3 1B IT (LiteRT-LM · ~555 MB)',
            subtitle: _isAndroid
                ? 'Fast on-device LiteRT-LM model (works on Pixel 10 Pro, Samsung Galaxy Tab S10 FE & all Android devices without AICore). Gated — requires your free local Hugging Face token.'
                : 'Android LiteRT-LM model (gated on Hugging Face; uses your local HF token stored privately on-device).',
            trailingBadge: gemmaInstalled
                ? 'Installed (${_gemmaStatus!.backend})'
                : 'Gated · Local HF Token',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Local-Only HF Token Field
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _hfTokenCtrl,
                        obscureText: _obscureToken,
                        decoration: InputDecoration(
                          isDense: true,
                          labelText: _savedTokenMasked != null
                              ? 'Local HF Token Saved ($_savedTokenMasked)'
                              : 'Local Hugging Face Token (hf_...)',
                          hintText: 'hf_...',
                          helperText: 'Stored privately on this device only — never uploaded or committed',
                          suffixIcon: IconButton(
                            tooltip: _obscureToken ? 'Show' : 'Hide',
                            icon: Icon(
                              _obscureToken
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                              size: 18,
                            ),
                            onPressed: () =>
                                setState(() => _obscureToken = !_obscureToken),
                          ),
                        ),
                        onSubmitted: (_) => _saveHfToken(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      onPressed: _saveHfToken,
                      child: const Text('Save'),
                    ),
                    if (_savedTokenMasked != null) ...[
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'Clear saved local HF token',
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                        ),
                        onPressed: _clearHfToken,
                      ),
                    ],
                  ],
                ),
                if (_savedTokenMasked == null) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => _openExternalUrl(
                          SecureTokenStorage.hfTokensHelpUrl,
                          'Hugging Face Tokens',
                        ),
                        icon: const Icon(Icons.open_in_new_rounded, size: 14),
                        label: const Text('Get free HF Token'),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          visualDensity: VisualDensity.compact,
                        ),
                        onPressed: () => _openExternalUrl(
                          SecureTokenStorage.gemma3RepoUrl,
                          'Gemma 3 1B License',
                        ),
                        icon: const Icon(Icons.open_in_new_rounded, size: 14),
                        label: const Text('Accept Gemma 3 1B License'),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                if (_downloadingGemma) ...[
                  LinearProgressIndicator(value: _gemmaProgress),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${(_gemmaProgress * 100).round()}% · $_gemmaStage',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      TextButton(
                        onPressed: () => _gemmaCancelToken?.cancel(),
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                ] else if (gemmaInstalled)
                  OutlinedButton.icon(
                    onPressed: _deleteGemma3,
                    icon: const Icon(Icons.delete_outline_rounded, size: 16),
                    label: const Text('Delete Gemma 3 1B'),
                  )
                else if (_isAndroid)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _isBusy ? null : _downloadGemma3,
                        icon: Icon(
                          _gemmaError != null
                              ? Icons.refresh_rounded
                              : Icons.download_rounded,
                          size: 16,
                        ),
                        label: Text(
                          _gemmaError != null
                              ? 'Retry Gemma 3 1B (~555 MB)'
                              : 'Download Gemma 3 1B (~555 MB)',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _isBusy ? null : _importLocalGemmaFile,
                        icon: const Icon(Icons.folder_open_rounded, size: 16),
                        label: const Text('Import .litertlm'),
                      ),
                    ],
                  ),
                if (_gemmaError != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _gemmaError!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Option B: Qwen2.5-1.5B-Instruct-GGUF (Apache-2.0, ungated — ZERO token needed)
          _buildOptionBox(
            theme: theme,
            installed: qwenGgufInstalled,
            title:
                'Option 2: Qwen2.5-1.5B-Instruct GGUF (llama.cpp · ~0.92 GB)',
            subtitle: 'Apache-2.0 open model — ZERO Hugging Face token required. Downloads directly and runs offline via llama.cpp on background threads (Android + Desktop).',
            trailingBadge: qwenGgufInstalled
                ? 'Installed (llama.cpp)'
                : 'Ungated · Zero Token',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_downloadingQwenGguf) ...[
                  LinearProgressIndicator(value: _qwenGgufProgress),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${(_qwenGgufProgress * 100).round()}% · $_qwenGgufStage',
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                      TextButton(
                        onPressed: () => _qwenGgufCancelToken?.cancel(),
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                ] else if (qwenGgufInstalled)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _testingGguf ? null : _runGgufSanityTest,
                            icon: _testingGguf
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(
                                    Icons.play_arrow_rounded,
                                    size: 16,
                                  ),
                            label: Text(
                              _testingGguf ? 'Testing AI...' : 'Test AI',
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: _deleteQwenGguf,
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 16,
                            ),
                            label: const Text('Delete Qwen2.5-1.5B (~0.92 GB)'),
                          ),
                        ],
                      ),
                      if (_ggufTestResult != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          _ggufTestResult!.ok
                              ? 'OK (${_ggufTestResult!.tokensPerSecond.toStringAsFixed(1)} tok/s · ${_ggufTestResult!.elapsedMs} ms): ${_ggufTestResult!.output}'
                              : 'Test failed: ${_ggufTestResult!.error}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: _ggufTestResult!.ok
                                ? theme.colorScheme.secondary
                                : theme.colorScheme.error,
                          ),
                        ),
                      ],
                    ],
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _isBusy ? null : () => _downloadQwenGguf(),
                        icon: Icon(
                          _qwenGgufError != null
                              ? Icons.refresh_rounded
                              : Icons.download_rounded,
                          size: 16,
                        ),
                        label: Text(
                          _qwenGgufError != null
                              ? 'Retry Qwen2.5-1.5B (~0.92 GB)'
                              : 'Download Qwen2.5-1.5B (~0.92 GB · Recommended)',
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: _isBusy
                            ? null
                            : () => _downloadQwenGguf(useTinyLlama: true),
                        icon: const Icon(Icons.bolt_rounded, size: 16),
                        label: const Text('Tiny: Llama-3.2-1B (~0.77 GB)'),
                      ),
                    ],
                  ),
                if (_qwenGgufError != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    _qwenGgufError!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Optional Platform-Specific Extras (Android AICore / Desktop Ollama)
          if (_isAndroid &&
              (_aiCoreStatus?.status == AiCoreFeatureStatus.available ||
                  _aiCoreStatus?.status ==
                      AiCoreFeatureStatus.downloadable)) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(
                  Icons.auto_awesome_rounded,
                  size: 16,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    aiCoreReady
                        ? 'Bonus: System Android AICore (Gemini Nano) is also active on this device.'
                        : 'Bonus: System Android AICore (Gemini Nano) is available for download.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                if (_aiCoreStatus?.status == AiCoreFeatureStatus.downloadable)
                  TextButton(
                    onPressed: _isBusy ? null : _downloadAiCoreAdapter,
                    child: const Text('Enable AICore'),
                  ),
              ],
            ),
          ],

          if (!_isAndroid && _ollamaStatus != null) ...[
            const SizedBox(height: 10),
            _buildDesktopOllamaUpgradeRow(theme),
          ],
        ],
      ),
    );
  }

  Widget _buildOptionBox({
    required ThemeData theme,
    required bool installed,
    required String title,
    required String subtitle,
    required String trailingBadge,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: installed
              ? theme.colorScheme.primary.withValues(alpha: 0.6)
              : theme.colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: installed
                      ? theme.colorScheme.primaryContainer
                      : theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  trailingBadge,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(subtitle, style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }

  Widget _buildDesktopOllamaUpgradeRow(ThemeData theme) {
    final ollama = _ollamaStatus!;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            ollama.hasRecommendedQwen3
                ? 'Desktop Upgrade Active: Ollama (${ollama.recommendedInstalledModel}) detected at ${AppConstants.defaultOllamaBaseUrl}'
                : ollama.isAvailable
                ? 'Desktop Upgrade: Ollama detected locally — optionally pull qwen3:8b or qwen3:4b'
                : 'Optional Desktop Upgrade: Install Ollama (${AppConstants.recommendedQwenModel} / ${AppConstants.lightweightQwenModel}) for larger local models',
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          if (ollama.isAvailable && !ollama.hasRecommendedQwen3) ...[
            const SizedBox(height: 8),
            if (_pullingOllama) ...[
              LinearProgressIndicator(value: _ollamaProgress),
              const SizedBox(height: 4),
              Text(
                '${(_ollamaProgress * 100).round()}% · $_ollamaStage',
                style: theme.textTheme.bodySmall,
              ),
            ] else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(
                        value: AppConstants.recommendedQwenModel,
                        label: Text('qwen3:8b'),
                      ),
                      ButtonSegment(
                        value: AppConstants.lightweightQwenModel,
                        label: Text('qwen3:4b'),
                      ),
                    ],
                    selected: {_selectedOllamaModel},
                    onSelectionChanged: (s) =>
                        setState(() => _selectedOllamaModel = s.first),
                  ),
                  FilledButton.tonal(
                    onPressed: _isBusy ? null : _pullOllamaModel,
                    child: Text('Pull $_selectedOllamaModel'),
                  ),
                ],
              ),
          ] else if (!ollama.isAvailable) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () => _openExternalUrl(
                    'https://ollama.com/download',
                    'Ollama Download',
                  ),
                  icon: const Icon(Icons.open_in_new_rounded, size: 15),
                  label: const Text('Install Ollama'),
                ),
                TextButton.icon(
                  onPressed: _refreshAll,
                  icon: const Icon(Icons.refresh_rounded, size: 15),
                  label: const Text('Re-check'),
                ),
              ],
            ),
          ],
          if (_ollamaError != null)
            Text(
              _ollamaError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
        ],
      ),
    );
  }
}
