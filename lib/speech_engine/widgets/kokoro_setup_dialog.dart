import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../audio_player/narration_controller.dart';
import '../../core/utils/cancellation_token.dart';
import '../../library/library_controller.dart';
import '../model_download_manager.dart';
import '../voice_catalog.dart';

/// First-run setup dialog that prompts the user to install the preferred
/// Kokoro-ONNX (`af_heart`) offline voice engine (~114 MB, Apache 2.0), with
/// live download/extraction progress, error/retry handling, and skip option.
class KokoroSetupDialog extends StatefulWidget {
  const KokoroSetupDialog({super.key});

  @override
  State<KokoroSetupDialog> createState() => _KokoroSetupDialogState();
}

class _KokoroSetupDialogState extends State<KokoroSetupDialog> {
  bool _isInstalling = false;
  double _progress = 0.0;
  String _stage = '';
  String? _error;
  CancellationToken? _cancelToken;

  Future<void> _installKokoro() async {
    final voiceManager = context.read<VoiceModelManager>();
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();
    final profile = VoiceCatalog.defaultKokoroProfile;

    _cancelToken = CancellationToken();
    setState(() {
      _isInstalling = true;
      _progress = 0.02;
      _stage = 'Preparing Kokoro v1.0 (af_heart) download...';
      _error = null;
    });
    narration.setDownloadingVoiceState(true);

    try {
      await voiceManager.downloadAndInstall(
        profile,
        cancelToken: _cancelToken,
        onProgress: (p) {
          if (mounted) {
            setState(() {
              _progress = p.fraction;
              _stage = p.stage;
            });
          }
        },
      );

      // Set Kokoro af_heart as active voice and prewarm singleton worker
      final updatedSettings = library.settings.copyWith(
        kokoroSetupDismissed: true,
        narration: library.settings.narration.copyWith(
          selectedVoiceId: VoiceCatalog.defaultVoiceId,
        ),
      );
      await library.updateSettings(updatedSettings);
      narration.updateSettings(updatedSettings.narration);
      await narration.prewarmActiveVoice();

      if (mounted) {
        narration.setDownloadingVoiceState(false);
        Navigator.of(context).pop(true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Kokoro v1.0 (af_heart) installed and ready for offline narration.',
            ),
          ),
        );
      }
    } on CancelledException {
      narration.setDownloadingVoiceState(false);
      if (mounted) {
        setState(() {
          _isInstalling = false;
          _stage = '';
          _error = 'Download cancelled. You can retry now or install later in Settings.';
        });
      }
    } catch (e) {
      narration.setDownloadingVoiceState(false);
      if (mounted) {
        setState(() {
          _isInstalling = false;
          _error =
              'Could not download Kokoro voice engine ($e). Check your connection and retry, or skip to use the System Offline Voice for now.';
        });
      }
    }
  }

  Future<void> _skipForNow() async {
    _cancelToken?.cancel();
    final library = context.read<LibraryController>();
    await library.updateSettings(
      library.settings.copyWith(kokoroSetupDismissed: true),
    );
    if (mounted) Navigator.of(context).pop(false);
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final profile = VoiceCatalog.defaultKokoroProfile;

    return PopScope(
      canPop: !_isInstalling,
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
                Icons.record_voice_over_rounded,
                color: theme.colorScheme.secondary,
              ),
            ),
            const SizedBox(width: 12),
            const Expanded(child: Text('Install Kokoro Voice Engine')),
          ],
        ),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Research Reader by Utsav uses Kokoro-ONNX (af_heart) as its default studio-quality offline narrator. Once installed, narration runs 100% locally with zero internet required.',
                style: theme.textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.6,
                  ),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      profile.displayName,
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Bundle: kokoro-int8-multi-lang-v1_0 (~${profile.downloadSizeMb.round()} MB) · ${profile.license}',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Includes af_heart, af_bella, am_michael, bf_emma, and bm_george with instant zero-reload voice switching.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (_isInstalling) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(value: _progress),
                const SizedBox(height: 8),
                Text(
                  '${(_progress * 100).round()}% · $_stage',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.error.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: theme.colorScheme.error.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    _error!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (_isInstalling)
            TextButton(
              onPressed: () => _cancelToken?.cancel(),
              child: const Text('Cancel'),
            )
          else ...[
            TextButton(
              onPressed: _skipForNow,
              child: const Text('Skip for now'),
            ),
            FilledButton.icon(
              onPressed: _installKokoro,
              icon: Icon(
                _error != null ? Icons.refresh_rounded : Icons.download_rounded,
                size: 18,
              ),
              label: Text(
                _error != null ? 'Retry Install' : 'Install Voice Engine',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
