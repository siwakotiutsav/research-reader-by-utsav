import 'package:material_ui/material_ui.dart';

import '../core/utils/cancellation_token.dart';
import 'github_updater.dart';

class UpdateAvailableDialog extends StatefulWidget {
  const UpdateAvailableDialog({
    super.key,
    required this.result,
    required this.updater,
  });

  final UpdateCheckResult result;
  final GitHubUpdater updater;

  @override
  State<UpdateAvailableDialog> createState() => _UpdateAvailableDialogState();
}

class _UpdateAvailableDialogState extends State<UpdateAvailableDialog> {
  bool _isDownloading = false;
  double _progress = 0.0;
  String _stage = '';
  String? _error;
  bool _launched = false;
  CancellationToken? _cancelToken;

  Future<void> _downloadAndInstall() async {
    final asset = widget.result.matchingAsset;
    if (asset == null) {
      setState(() {
        _error =
            'No matching automatic installer found for your platform (${widget.result.totalAssetsFound} release assets checked). Download directly from: ${widget.result.htmlUrl}';
      });
      return;
    }

    _cancelToken = CancellationToken();
    setState(() {
      _isDownloading = true;
      _progress = 0.02;
      _stage = 'Downloading ${asset.name}...';
      _error = null;
    });

    try {
      final downloaded = await widget.updater.downloadAndVerifyInstaller(
        asset: asset,
        checksumAsset: widget.result.checksumAsset,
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

      final launchRes = await widget.updater.launchInstallerDetailed(
        downloaded.file,
      );
      if (mounted) {
        setState(() {
          _isDownloading = false;
          _launched = launchRes.launched;
          _stage = launchRes.message;
          if (!launchRes.launched && !launchRes.needsPermission) {
            _error = launchRes.message;
          }
        });
      }
    } on CancelledException {
      if (mounted) {
        setState(() {
          _isDownloading = false;
          _stage = 'Download cancelled.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isDownloading = false;
          _error = 'Update failed: $e';
        });
      }
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final res = widget.result;

    return AlertDialog(
      title: Row(
        children: [
          Icon(
            Icons.system_update_alt_rounded,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Update Available (${res.tagName ?? res.latestVersion})',
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Current: v${res.currentVersion}  →  Latest: v${res.latestVersion}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.secondary,
                ),
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.45,
                  ),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: theme.colorScheme.outlineVariant),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      res.diagnosticSummary,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                        fontSize: 11.5,
                      ),
                    ),
                    if (res.matchingAsset != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Size: ${(res.matchingAsset!.sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB · ${res.matchingAsset!.downloadUrl}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 10.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if ((res.releaseNotes ?? '').isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('Release Notes', style: theme.textTheme.titleSmall),
                const SizedBox(height: 6),
                Container(
                  constraints: const BoxConstraints(maxHeight: 200),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.5,
                    ),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: SingleChildScrollView(
                    child: Text(
                      res.releaseNotes!,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ),
              ],
              if (_isDownloading || _stage.isNotEmpty) ...[
                const SizedBox(height: 14),
                if (_isDownloading) LinearProgressIndicator(value: _progress),
                const SizedBox(height: 6),
                Text(_stage, style: theme.textTheme.bodySmall),
              ],
              if (_launched) ...[
                const SizedBox(height: 10),
                Text(
                  'Installer launched! Follow the system prompt to complete the update.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (_isDownloading)
          TextButton(
            onPressed: () => _cancelToken?.cancel(),
            child: const Text('Cancel'),
          )
        else ...[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Later'),
          ),
          if (res.matchingAsset != null)
            FilledButton.icon(
              onPressed: _downloadAndInstall,
              icon: const Icon(Icons.download_rounded, size: 18),
              label: const Text('Download & Install'),
            ),
        ],
      ],
    );
  }
}
