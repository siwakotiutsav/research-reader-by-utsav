import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../ai_engine/android_litert_lm_service.dart';
import '../../ai_engine/android_mlkit_genai_service.dart';
import '../../ai_engine/ollama_service.dart';
import '../../audio_player/narration_controller.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/cancellation_token.dart';
import '../../library/library_controller.dart';
import '../model_download_manager.dart';
import '../voice_catalog.dart';

typedef FirstRunSetupWizardDialog = KokoroSetupDialog;

/// Platform-aware First-Run Setup Wizard:
/// 1. Voice Engine (ALL platforms): Kokoro-ONNX (`af_heart`) default voice
///    installer with live progress bar, retry on failure, and Skip option.
///    Android uses INT8 Kokoro + XNNPACK Execution Provider by default.
/// 2. Smart Narration AI (Platform-Aware):
///    - Desktop (Windows / macOS / Linux): Detects Ollama at `localhost:11434`
///      and checks `qwen3:8b` (~5.2 GB) / `qwen3:4b` (~2.5 GB), offering
///      one-click install guide or direct model pull with progress & Skip.
///    - Android (Pixel 10 Pro / Tensor G5 & supported devices): Uses Google
///      ML Kit GenAI (system AICore / Gemini Nano — zero LLM weights bundled
///      in APK), checks feature status, triggers adapter download only if
///      needed, and never prompts to install Ollama/Qwen locally.
class KokoroSetupDialog extends StatefulWidget {
  const KokoroSetupDialog({super.key, this.isAndroidOverride});

  final bool? isAndroidOverride;

  @override
  State<KokoroSetupDialog> createState() => _KokoroSetupDialogState();
}

class _KokoroSetupDialogState extends State<KokoroSetupDialog> {
  bool get _isAndroid =>
      widget.isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);

  // Voice Engine (Kokoro af_heart) state
  bool _checkingPreflight = true;
  bool _kokoroInstalled = false;
  bool _isInstallingKokoro = false;
  double _kokoroProgress = 0.0;
  String _kokoroStage = '';
  String? _kokoroError;
  CancellationToken? _kokoroCancelToken;

  // Desktop Ollama (Qwen3) state
  OllamaStatus? _ollamaStatus;
  String _selectedQwenModel = AppConstants.recommendedQwenModel;
  bool _isPullingQwen = false;
  double _qwenProgress = 0.0;
  String _qwenStage = '';
  String? _qwenError;
  CancellationToken? _qwenCancelToken;

  // Android ML Kit GenAI (AICore / Gemini Nano) & LiteRT-LM (Gemma 3 1B) state
  AiCoreStatusResult? _aiCoreStatus;
  LiteRtModelStatus? _liteRtStatus;
  bool _isDownloadingAiCore = false;
  bool _isDownloadingLiteRt = false;
  double _liteRtProgress = 0.0;
  String _liteRtStage = '';
  String? _aiCoreError;
  CancellationToken? _liteRtCancelToken;
  final _hfTokenCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _runPreflightChecks();
  }

  Future<void> _runPreflightChecks() async {
    VoiceModelManager? voiceManager;
    AndroidMlKitGenAiService? mlKit;
    AndroidLiteRtLmService? liteRt;
    OllamaAiService? ollama;
    var ollamaBaseUrl = AppConstants.defaultOllamaBaseUrl;
    try {
      voiceManager = context.read<VoiceModelManager>();
      mlKit = context.read<AndroidMlKitGenAiService>();
      liteRt = context.read<AndroidLiteRtLmService>();
      ollama = context.read<OllamaAiService>();
      ollamaBaseUrl = context
          .read<LibraryController>()
          .settings
          .narration
          .ollamaBaseUrl;
    } catch (_) {
      if (mounted) {
        setState(() => _checkingPreflight = false);
      }
      return;
    }

    setState(() => _checkingPreflight = true);
    try {
      final hasKokoro = await voiceManager.isDefaultKokoroInstalled();

      if (_isAndroid) {
        final aiStatus = await mlKit.checkStatus();
        final rtStatus = await liteRt.getStatus();
        if (aiStatus.isReady) {
          unawaited(mlKit.warmup());
        } else if (rtStatus.installed && !rtStatus.initialized) {
          unawaited(liteRt.initialize());
        }
        if (mounted) {
          setState(() {
            _kokoroInstalled = hasKokoro;
            _aiCoreStatus = aiStatus;
            _liteRtStatus = rtStatus;
            _checkingPreflight = false;
          });
        }
      } else {
        final ollamaStatus = await ollama.detectLocalOllama(
          baseUrl: ollamaBaseUrl,
        );
        if (mounted) {
          setState(() {
            _kokoroInstalled = hasKokoro;
            _ollamaStatus = ollamaStatus;
            if (ollamaStatus.hasRecommendedQwen3) {
              _selectedQwenModel =
                  ollamaStatus.recommendedInstalledModel ??
                  AppConstants.recommendedQwenModel;
            }
            _checkingPreflight = false;
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() => _checkingPreflight = false);
      }
    }
  }

  Future<void> _installKokoro() async {
    final voiceManager = context.read<VoiceModelManager>();
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();
    final profile = VoiceCatalog.defaultKokoroProfile;

    _kokoroCancelToken = CancellationToken();
    setState(() {
      _isInstallingKokoro = true;
      _kokoroProgress = 0.02;
      _kokoroStage = 'Preparing Kokoro-ONNX (af_heart) download...';
      _kokoroError = null;
    });
    narration.setDownloadingVoiceState(true);

    try {
      await voiceManager.downloadAndInstall(
        profile,
        cancelToken: _kokoroCancelToken,
        onProgress: (p) {
          if (mounted) {
            setState(() {
              _kokoroProgress = p.fraction;
              _kokoroStage = p.stage;
            });
          }
        },
      );

      final updatedSettings = library.settings.copyWith(
        kokoroSetupDismissed: true,
        narration: library.settings.narration.copyWith(
          selectedVoiceId: VoiceCatalog.defaultVoiceId,
        ),
      );
      await library.updateSettings(updatedSettings);
      narration.updateSettings(updatedSettings.narration);
      await narration.prewarmActiveVoice();
      narration.setDownloadingVoiceState(false);

      if (mounted) {
        setState(() {
          _isInstallingKokoro = false;
          _kokoroInstalled = true;
          _kokoroProgress = 1.0;
          _kokoroStage = 'Kokoro (af_heart) installed and warmed up.';
        });
      }
    } on CancelledException {
      narration.setDownloadingVoiceState(false);
      if (mounted) {
        setState(() {
          _isInstallingKokoro = false;
          _kokoroStage = '';
          _kokoroError = 'Download cancelled. You can retry now or install later in Settings.';
        });
      }
    } catch (e) {
      narration.setDownloadingVoiceState(false);
      if (mounted) {
        setState(() {
          _isInstallingKokoro = false;
          _kokoroError =
              'Could not download Kokoro voice engine ($e). Check your connection and retry, or skip to use the System Offline Voice for now.';
        });
      }
    }
  }

  Future<void> _pullSelectedQwenModel() async {
    final ollama = context.read<OllamaAiService>();
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();

    _qwenCancelToken = CancellationToken();
    setState(() {
      _isPullingQwen = true;
      _qwenProgress = 0.02;
      _qwenStage = 'Connecting to Ollama to pull $_selectedQwenModel...';
      _qwenError = null;
    });

    try {
      await ollama.pullModel(
        model: _selectedQwenModel,
        baseUrl: library.settings.narration.ollamaBaseUrl,
        cancelToken: _qwenCancelToken,
        onProgress: (p) {
          if (mounted) {
            setState(() {
              _qwenProgress = p.fraction;
              _qwenStage = p.status;
            });
          }
        },
      );

      final updatedNarration = library.settings.narration.copyWith(
        enableAiSmartReading: true,
        ollamaModel: _selectedQwenModel,
      );
      await library.updateSettings(
        library.settings.copyWith(narration: updatedNarration),
      );
      narration.updateSettings(updatedNarration);
      unawaited(narration.warmupPlatformAi());

      final refreshed = await ollama.detectLocalOllama(
        baseUrl: library.settings.narration.ollamaBaseUrl,
      );
      if (mounted) {
        setState(() {
          _isPullingQwen = false;
          _ollamaStatus = refreshed;
          _qwenProgress = 1.0;
          _qwenStage = '$_selectedQwenModel ready for Smart Narration.';
        });
      }
    } on CancelledException {
      if (mounted) {
        setState(() {
          _isPullingQwen = false;
          _qwenError = 'Model pull cancelled.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isPullingQwen = false;
          _qwenError =
              'Could not pull $_selectedQwenModel ($e). Verify Ollama is running and retry, or skip.';
        });
      }
    }
  }

  Future<void> _downloadAiCoreAdapter() async {
    final mlKit = context.read<AndroidMlKitGenAiService>();
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();

    setState(() {
      _isDownloadingAiCore = true;
      _aiCoreError = null;
    });

    try {
      final result = await mlKit.downloadFeature();
      if (result.isReady) {
        await mlKit.warmup();
        final updatedNarration = library.settings.narration.copyWith(
          enableAiSmartReading: true,
        );
        await library.updateSettings(
          library.settings.copyWith(narration: updatedNarration),
        );
        narration.updateSettings(updatedNarration);
        unawaited(narration.warmupPlatformAi());
      }
      if (mounted) {
        setState(() {
          _isDownloadingAiCore = false;
          _aiCoreStatus = result;
          if (!result.isReady && result.error != null) {
            _aiCoreError = result.error;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isDownloadingAiCore = false;
          _aiCoreError =
              'AICore adapter download failed ($e). Narration will use the deterministic sanitizer.';
        });
      }
    }
  }

  Future<void> _downloadGemma3LiteRt() async {
    final liteRt = context.read<AndroidLiteRtLmService>();
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();

    _liteRtCancelToken = CancellationToken();
    setState(() {
      _isDownloadingLiteRt = true;
      _liteRtProgress = 0.02;
      _liteRtStage = 'Starting Gemma 3 1B (LiteRT-LM) download...';
      _aiCoreError = null;
    });

    try {
      final status = await liteRt.downloadModel(
        huggingFaceToken: _hfTokenCtrl.text.trim(),
        cancelToken: _liteRtCancelToken,
        onProgress: (p) {
          if (mounted) {
            setState(() {
              _liteRtProgress = p.fraction;
              _liteRtStage = p.stage;
            });
          }
        },
      );
      final updatedNarration = library.settings.narration.copyWith(
        enableAiSmartReading: true,
      );
      await library.updateSettings(
        library.settings.copyWith(narration: updatedNarration),
      );
      narration.updateSettings(updatedNarration);
      unawaited(narration.warmupPlatformAi());
      if (mounted) {
        setState(() {
          _isDownloadingLiteRt = false;
          _liteRtStatus = status;
        });
      }
    } on CancelledException {
      if (mounted) {
        setState(() {
          _isDownloadingLiteRt = false;
          _aiCoreError = 'Gemma 3 1B download cancelled.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isDownloadingLiteRt = false;
          _aiCoreError = '$e';
        });
      }
    }
  }

  Future<void> _importLocalLiteRtModel() async {
    final liteRt = context.read<AndroidLiteRtLmService>();
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();
    final picked = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = picked?.files.single.path;
    if (path == null || path.isEmpty) return;

    setState(() {
      _isDownloadingLiteRt = true;
      _liteRtProgress = 0.6;
      _liteRtStage = 'Importing local .litertlm model...';
      _aiCoreError = null;
    });
    try {
      final status = await liteRt.importLocalModelFile(path);
      final updatedNarration = library.settings.narration.copyWith(
        enableAiSmartReading: true,
      );
      await library.updateSettings(
        library.settings.copyWith(narration: updatedNarration),
      );
      narration.updateSettings(updatedNarration);
      unawaited(narration.warmupPlatformAi());
      if (mounted) {
        setState(() {
          _isDownloadingLiteRt = false;
          _liteRtStatus = status;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isDownloadingLiteRt = false;
          _aiCoreError = 'Could not import model: $e';
        });
      }
    }
  }

  Future<void> _openOllamaInstallGuide() async {
    const url = 'https://ollama.com/download';
    await Clipboard.setData(const ClipboardData(text: url));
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Opened ollama.com/download (URL copied). After installing, run: ollama pull qwen3:8b',
          ),
        ),
      );
    }
  }

  Future<void> _finishAndDismiss({required bool skipped}) async {
    _kokoroCancelToken?.cancel();
    _qwenCancelToken?.cancel();
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();
    await library.updateSettings(
      library.settings.copyWith(kokoroSetupDismissed: true),
    );
    unawaited(narration.warmupPlatformAi());
    if (mounted) Navigator.of(context).pop(!skipped && _kokoroInstalled);
  }

  @override
  void dispose() {
    _kokoroCancelToken?.cancel();
    _qwenCancelToken?.cancel();
    _liteRtCancelToken?.cancel();
    _hfTokenCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy =
        _isInstallingKokoro ||
        _isPullingQwen ||
        _isDownloadingAiCore ||
        _isDownloadingLiteRt;

    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: theme.colorScheme.secondaryContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.auto_awesome_rounded,
                color: theme.colorScheme.secondary,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(child: Text('Welcome to Research Reader')),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Configure your offline voice narrator and platform-native Smart Narration AI. Everything runs locally on your device.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 16),
                if (_checkingPreflight)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Center(
                      child: Column(
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 10),
                          Text('Running platform preflight checks...'),
                        ],
                      ),
                    ),
                  )
                else ...[
                  _buildKokoroSection(theme),
                  const SizedBox(height: 14),
                  if (_isAndroid)
                    _buildAndroidAiCoreSection(theme)
                  else
                    _buildDesktopOllamaSection(theme),
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (busy)
            TextButton(
              onPressed: () {
                _kokoroCancelToken?.cancel();
                _qwenCancelToken?.cancel();
                _liteRtCancelToken?.cancel();
              },
              child: const Text('Cancel Active Download'),
            )
          else ...[
            TextButton(
              onPressed: () => _finishAndDismiss(skipped: true),
              child: const Text('Skip for now'),
            ),
            FilledButton(
              onPressed: () => _finishAndDismiss(skipped: false),
              child: Text(_kokoroInstalled ? 'Start Reading' : 'Continue'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildKokoroSection(ThemeData theme) {
    final profile = VoiceCatalog.defaultKokoroProfile;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.55,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _kokoroInstalled
              ? theme.colorScheme.primary.withValues(alpha: 0.5)
              : theme.colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _kokoroInstalled
                    ? Icons.check_circle_rounded
                    : Icons.record_voice_over_rounded,
                size: 20,
                color: _kokoroInstalled
                    ? theme.colorScheme.primary
                    : theme.colorScheme.secondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '1. Offline Voice Engine — Kokoro (af_heart)',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (_kokoroInstalled)
                Chip(
                  label: const Text('Installed'),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _isAndroid
                ? 'INT8-quantized Kokoro-ONNX (~${profile.downloadSizeMb.round()} MB · Apache 2.0) accelerated via XNNPACK Execution Provider on performance cores.'
                : 'Kokoro-ONNX v1.0 (~${profile.downloadSizeMb.round()} MB · Apache 2.0) with af_heart default voice and instant zero-reload voice switching.',
            style: theme.textTheme.bodySmall,
          ),
          if (_isInstallingKokoro) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _kokoroProgress),
            const SizedBox(height: 6),
            Text(
              '${(_kokoroProgress * 100).round()}% · $_kokoroStage',
              style: theme.textTheme.bodySmall,
            ),
          ] else if (!_kokoroInstalled) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _isPullingQwen ? null : _installKokoro,
              icon: Icon(
                _kokoroError != null
                    ? Icons.refresh_rounded
                    : Icons.download_rounded,
                size: 18,
              ),
              label: Text(
                _kokoroError != null
                    ? 'Retry Install Kokoro (af_heart)'
                    : 'Install Kokoro (af_heart)',
              ),
            ),
          ],
          if (_kokoroError != null) ...[
            const SizedBox(height: 10),
            Text(
              _kokoroError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDesktopOllamaSection(ThemeData theme) {
    final ollama = _ollamaStatus;
    final hasQwen = ollama?.hasRecommendedQwen3 == true;
    final isRunning = ollama?.isAvailable == true;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.55,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: hasQwen
              ? theme.colorScheme.primary.withValues(alpha: 0.5)
              : theme.colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                hasQwen
                    ? Icons.check_circle_rounded
                    : Icons.psychology_outlined,
                size: 20,
                color: hasQwen
                    ? theme.colorScheme.primary
                    : theme.colorScheme.secondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '2. Smart Narration AI (Desktop · Local Ollama)',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (hasQwen)
                Chip(
                  label: Text(
                    'AI Ready · ${ollama!.recommendedInstalledModel}',
                  ),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            hasQwen
                ? 'Ollama is running locally at ${AppConstants.defaultOllamaBaseUrl} with ${ollama!.recommendedInstalledModel} ready to summarize figures/tables and polish narration.'
                : isRunning
                ? 'Ollama detected at ${AppConstants.defaultOllamaBaseUrl}. Pull a free Qwen3 model below for AI figure/table summaries, or skip to use the offline deterministic sanitizer.'
                : 'Optional free local AI via Ollama (no paid APIs). Install Ollama and pull qwen3:8b (~5.2 GB) or qwen3:4b (~2.5 GB), or skip for zero-setup deterministic reading.',
            style: theme.textTheme.bodySmall,
          ),
          if (!hasQwen && isRunning) ...[
            const SizedBox(height: 12),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: AppConstants.recommendedQwenModel,
                  label: Text('qwen3:8b (~5.2 GB · Rec.)'),
                ),
                ButtonSegment(
                  value: AppConstants.lightweightQwenModel,
                  label: Text('qwen3:4b (~2.5 GB · Fast)'),
                ),
              ],
              selected: {_selectedQwenModel},
              onSelectionChanged: _isPullingQwen
                  ? null
                  : (s) => setState(() => _selectedQwenModel = s.first),
            ),
            const SizedBox(height: 10),
            if (_isPullingQwen) ...[
              LinearProgressIndicator(value: _qwenProgress),
              const SizedBox(height: 6),
              Text(
                '${(_qwenProgress * 100).round()}% · $_qwenStage',
                style: theme.textTheme.bodySmall,
              ),
            ] else
              FilledButton.tonalIcon(
                onPressed: _isInstallingKokoro ? null : _pullSelectedQwenModel,
                icon: const Icon(Icons.cloud_download_outlined, size: 18),
                label: Text('Pull $_selectedQwenModel via Ollama'),
              ),
          ] else if (!isRunning) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _openOllamaInstallGuide,
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('Install Ollama'),
                ),
                TextButton.icon(
                  onPressed: _runPreflightChecks,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Re-check Ollama'),
                ),
              ],
            ),
          ],
          if (_qwenError != null) ...[
            const SizedBox(height: 8),
            Text(
              _qwenError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAndroidAiCoreSection(ThemeData theme) {
    final status = _aiCoreStatus;
    final state = status?.status ?? AiCoreFeatureStatus.unavailable;
    final aiCoreReady = state == AiCoreFeatureStatus.available;
    final liteRtReady = _liteRtStatus?.installed == true;
    final anyReady = aiCoreReady || liteRtReady;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.55,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: anyReady
              ? theme.colorScheme.primary.withValues(alpha: 0.5)
              : theme.colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                anyReady ? Icons.check_circle_rounded : Icons.memory_rounded,
                size: 20,
                color: anyReady
                    ? theme.colorScheme.primary
                    : theme.colorScheme.secondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  aiCoreReady
                      ? '2. On-Device AI — Google ML Kit GenAI (AICore)'
                      : '2. On-Device AI — ML Kit GenAI (AICore) & LiteRT-LM',
                  style: theme.textTheme.titleSmall,
                ),
              ),
              if (anyReady)
                Chip(
                  label: Text(
                    aiCoreReady ? 'AICore Ready' : 'Gemma 3 1B Ready',
                  ),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            aiCoreReady
                ? 'System AICore (Gemini Nano) is ready on this device. Zero LLM weights are bundled in the app.'
                : liteRtReady
                ? 'Google AI Edge LiteRT-LM (Gemma 3 1B · ${_liteRtStatus!.backend}) is installed in app storage and ready for Smart Narration.'
                : switch (state) {
                    AiCoreFeatureStatus.downloadable => 'System AICore (Gemini Nano) is supported on this Android device. Tap below to request the lightweight on-device adapter.',
                    AiCoreFeatureStatus.downloading => 'Android AICore is currently downloading the Gemini Nano adapter in the background.',
                    _ => 'System AICore is not present on this device (e.g. Samsung Galaxy Tab S10 FE). Install Google AI Edge LiteRT-LM (Gemma 3 1B, ~555 MB) on-demand below, or skip to use the always-on Deterministic Sanitizer.',
                  },
            style: theme.textTheme.bodySmall,
          ),
          if (_isDownloadingAiCore ||
              state == AiCoreFeatureStatus.downloading) ...[
            const SizedBox(height: 10),
            const LinearProgressIndicator(),
            const SizedBox(height: 6),
            Text(
              'Downloading AICore / Gemini Nano adapter...',
              style: theme.textTheme.bodySmall,
            ),
          ] else if (state == AiCoreFeatureStatus.downloadable) ...[
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              onPressed: _isInstallingKokoro ? null : _downloadAiCoreAdapter,
              icon: const Icon(Icons.download_for_offline_outlined, size: 18),
              label: const Text('Enable On-Device AICore'),
            ),
          ] else if (!aiCoreReady && !liteRtReady) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _hfTokenCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Optional Hugging Face Token (for Gemma 3 license)',
                hintText: 'hf_...',
              ),
            ),
            const SizedBox(height: 8),
            if (_isDownloadingLiteRt) ...[
              LinearProgressIndicator(value: _liteRtProgress),
              const SizedBox(height: 6),
              Text(
                '${(_liteRtProgress * 100).round()}% · $_liteRtStage',
                style: theme.textTheme.bodySmall,
              ),
            ] else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _isInstallingKokoro
                        ? null
                        : _downloadGemma3LiteRt,
                    icon: const Icon(Icons.download_rounded, size: 17),
                    label: const Text('Download Gemma 3 1B (~555 MB)'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _isInstallingKokoro
                        ? null
                        : _importLocalLiteRtModel,
                    icon: const Icon(Icons.folder_open_rounded, size: 17),
                    label: const Text('Import .litertlm File'),
                  ),
                ],
              ),
          ],
          if (_aiCoreError != null) ...[
            const SizedBox(height: 8),
            Text(
              _aiCoreError!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
