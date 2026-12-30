import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../ai_engine/widgets/narration_ai_download_card.dart';
import '../../audio_player/narration_controller.dart';
import '../../core/utils/cancellation_token.dart';
import '../../library/library_controller.dart';
import '../model_download_manager.dart';
import '../voice_catalog.dart';

typedef FirstRunSetupWizardDialog = KokoroSetupDialog;

/// Platform-aware First-Run Setup Wizard:
/// 1. Voice Engine (ALL platforms): Kokoro-ONNX (`af_heart`) default voice
///    installer with live progress bar, retry on failure, and Skip option.
///    Android uses INT8 Kokoro + XNNPACK Execution Provider by default.
/// 2. On-Device Narration AI Download Card right beside Kokoro setup:
///    - Local-only Hugging Face Token (`hf_...`) input (stored securely on-device)
///    - Gemma 3 1B IT (LiteRT-LM, gated — uses local HF token)
///    - Qwen2.5-1.5B-Instruct-GGUF (Apache-2.0, ungated — zero token needed, llama.cpp)
///    - Plus optional Android AICore / Desktop Ollama upgrades.
class KokoroSetupDialog extends StatefulWidget {
  const KokoroSetupDialog({super.key, this.isAndroidOverride});

  final bool? isAndroidOverride;

  @override
  State<KokoroSetupDialog> createState() => _KokoroSetupDialogState();
}

class _KokoroSetupDialogState extends State<KokoroSetupDialog> {
  bool get _isAndroid =>
      widget.isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);

  bool _checkingPreflight = true;
  bool _kokoroInstalled = false;
  bool _isInstallingKokoro = false;
  bool _aiCardBusy = false;
  double _kokoroProgress = 0.0;
  String _kokoroStage = '';
  String? _kokoroError;
  CancellationToken? _kokoroCancelToken;

  @override
  void initState() {
    super.initState();
    _runPreflightChecks();
  }

  Future<void> _runPreflightChecks() async {
    try {
      final voiceManager = context.read<VoiceModelManager>();
      final hasKokoro = await voiceManager.isDefaultKokoroInstalled();
      if (mounted) {
        setState(() {
          _kokoroInstalled = hasKokoro;
          _checkingPreflight = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _checkingPreflight = false);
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

  Future<void> _finishAndDismiss({required bool skipped}) async {
    _kokoroCancelToken?.cancel();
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy = _isInstallingKokoro || _aiCardBusy;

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
          width: 600,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Configure your offline Kokoro narrator and downloadable on-device Narration AI. Everything runs privately on your device.',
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
                  NarrationAiDownloadCard(
                    isAndroidOverride: widget.isAndroidOverride,
                    compact: true,
                    onBusyChanged: (b) {
                      if (mounted) setState(() => _aiCardBusy = b);
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          if (_isInstallingKokoro)
            TextButton(
              onPressed: () => _kokoroCancelToken?.cancel(),
              child: const Text('Cancel Voice Download'),
            )
          else if (!busy) ...[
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
          alpha: 0.45,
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
                const Chip(
                  label: Text('Installed'),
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
              onPressed: _aiCardBusy ? null : _installKokoro,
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
}
