import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../audio_player/narration_controller.dart';
import '../../design_system/widgets/brand_logo.dart';
import '../../library/library_controller.dart';
import '../model_download_manager.dart';
import '../voice_catalog.dart';

/// Lean First-Run Setup Wizard focused strictly on **Kokoro-ONNX (`af_heart`)**.
/// Zero LLM / Hugging Face token prompts!
class FirstRunSetupWizardDialog extends StatefulWidget {
  const FirstRunSetupWizardDialog({super.key, this.isAndroidOverride});

  final bool? isAndroidOverride;

  @override
  State<FirstRunSetupWizardDialog> createState() =>
      _FirstRunSetupWizardDialogState();
}

class KokoroSetupDialog extends FirstRunSetupWizardDialog {
  const KokoroSetupDialog({super.key});
}

class _FirstRunSetupWizardDialogState extends State<FirstRunSetupWizardDialog> {
  bool _isInstallingKokoro = false;
  bool _kokoroInstalled = false;
  double _kokoroProgress = 0.0;
  String _kokoroStage = '';
  String? _kokoroError;

  @override
  void initState() {
    super.initState();
    _checkKokoro();
  }

  Future<void> _checkKokoro() async {
    try {
      final hasKokoro = await context
          .read<VoiceModelManager>()
          .isDefaultKokoroInstalled();
      if (mounted) setState(() => _kokoroInstalled = hasKokoro);
    } catch (_) {}
  }

  Future<void> _installKokoro() async {
    final voiceManager = context.read<VoiceModelManager>();
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();
    final defaultVoice = VoiceCatalog.defaultKokoroProfile;

    setState(() {
      _isInstallingKokoro = true;
      _kokoroProgress = 0.02;
      _kokoroStage = 'Preparing Kokoro (af_heart)...';
      _kokoroError = null;
    });

    try {
      await voiceManager.downloadAndInstall(
        defaultVoice,
        onProgress: (p) {
          if (!mounted) return;
          setState(() {
            _kokoroProgress = p.fraction;
            _kokoroStage = p.stage;
          });
        },
      );
      final updatedNarration = library.settings.narration.copyWith(
        selectedVoiceId: defaultVoice.id,
      );
      await library.updateSettings(
        library.settings.copyWith(
          kokoroSetupDismissed: true,
          narration: updatedNarration,
        ),
      );
      narration.updateSettings(updatedNarration);
      unawaited(narration.prewarmActiveVoice());
      if (mounted) {
        setState(() {
          _isInstallingKokoro = false;
          _kokoroInstalled = true;
          _kokoroProgress = 1.0;
          _kokoroStage = 'Kokoro (af_heart) ready!';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isInstallingKokoro = false;
          _kokoroError = 'Download failed: $e';
        });
      }
    }
  }

  Future<void> _dismiss() async {
    final library = context.read<LibraryController>();
    await library.updateSettings(
      library.settings.copyWith(kokoroSetupDismissed: true),
    );
    if (mounted) Navigator.of(context).pop(_kokoroInstalled);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: !_isInstallingKokoro,
      child: AlertDialog(
        title: const Row(
          children: [
            BrandLogo(iconSize: 28),
            SizedBox(width: 10),
            Expanded(child: Text('Install Offline Voice')),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Download Kokoro-ONNX (af_heart, ~114 MB, Apache 2.0) once for fast, natural offline narration. No AI models, accounts, or cloud tokens required.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              if (_isInstallingKokoro) ...[
                LinearProgressIndicator(value: _kokoroProgress),
                const SizedBox(height: 6),
                Text(
                  '${(_kokoroProgress * 100).round()}% · $_kokoroStage',
                  style: theme.textTheme.bodySmall,
                ),
              ] else if (_kokoroInstalled)
                Row(
                  children: [
                    Icon(
                      Icons.check_circle_rounded,
                      color: theme.colorScheme.secondary,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('Kokoro (af_heart) is installed and ready.'),
                    ),
                  ],
                ),
              if (_kokoroError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _kokoroError!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (!_isInstallingKokoro)
            TextButton(
              onPressed: _dismiss,
              child: Text(_kokoroInstalled ? 'Done' : 'Skip for now'),
            ),
          if (!_kokoroInstalled && !_isInstallingKokoro)
            FilledButton.icon(
              onPressed: _installKokoro,
              icon: Icon(
                _kokoroError != null
                    ? Icons.refresh_rounded
                    : Icons.download_rounded,
              ),
              label: Text(
                _kokoroError != null ? 'Retry' : 'Install Kokoro (af_heart)',
              ),
            ),
        ],
      ),
    );
  }
}
