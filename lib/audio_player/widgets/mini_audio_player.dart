import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_constants.dart';
import '../../library/library_controller.dart';
import '../../speech_engine/voice_catalog.dart';
import '../narration_controller.dart';
import '../wav_exporter.dart';
import 'full_audio_player_sheet.dart';

/// Lean, distraction-free NaturalReader-style frosted-glass bottom player dock:
/// live 1–2 line spoken sentence, `● XXs ready` pill, slim dual-track progress
/// bar (`play-track` + `ready-track`), Play/Pause/Skip, Voice, Speed,
/// `Skip Footnotes`, `Invert PDF`, and one-click `Export WAV`.
class MiniAudioPlayer extends StatelessWidget {
  const MiniAudioPlayer({super.key});

  Future<void> _exportWav(
    BuildContext context,
    NarrationController narration,
  ) async {
    final wavBytes = await narration.exportActiveModeWav();
    if (wavBytes == null || !context.mounted) return;
    final fileName = WavExporter.buildFileName(
      narration.activePaper?.title ?? 'research-paper',
      'full',
    );
    final savePath = await FilePicker.platform.saveFile(
      dialogTitle: 'Save Full Reading Audio (.wav)',
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: const ['wav'],
      bytes: wavBytes,
    );
    if (savePath != null && !Platform.isAndroid && !Platform.isIOS) {
      await File(savePath).writeAsBytes(wavBytes, flush: true);
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            savePath != null
                ? 'Saved WAV audio: $fileName'
                : 'WAV export cancelled.',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<NarrationController>(
      builder: (context, narration, _) {
        if (!narration.hasActivePaper &&
            narration.status != PlaybackStatus.loadingPdf &&
            narration.status != PlaybackStatus.downloadingVoice) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context);
        final paper = narration.activePaper;
        final seg = narration.currentSegment;
        final library = context.watch<LibraryController?>();
        final dark = theme.brightness == Brightness.dark;

        return Semantics(
          label:
              'Audio narration player for ${paper?.title ?? 'Research Reader'}',
          child: ClipRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface.withValues(
                    alpha: dark ? 0.84 : 0.88,
                  ),
                  border: Border(
                    top: BorderSide(
                      color: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.7,
                      ),
                    ),
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: Center(
                    heightFactor: 1.0,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1080),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PaperProgress(
                            played: narration.playedFraction,
                            ready: narration.readyFraction,
                          ),
                          if (narration.status == PlaybackStatus.error &&
                              narration.statusMessage != null)
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              color: theme.colorScheme.errorContainer,
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.error_outline_rounded,
                                    size: 18,
                                    color: theme.colorScheme.onErrorContainer,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      narration.statusMessage!,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onErrorContainer,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  FilledButton.tonal(
                                    onPressed: () =>
                                        narration.playCurrentSegment(),
                                    child: const Text('Retry'),
                                  ),
                                ],
                              ),
                            ),
                          if (narration.isExportingWav)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 6, 14, 2),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: LinearProgressIndicator(
                                      value: narration.exportProgress,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    narration.exportStatus,
                                    style: theme.textTheme.labelSmall,
                                  ),
                                  IconButton(
                                    tooltip: 'Cancel WAV export',
                                    icon: const Icon(
                                      Icons.close_rounded,
                                      size: 16,
                                    ),
                                    onPressed: narration.cancelWavExport,
                                  ),
                                ],
                              ),
                            ),
                          InkWell(
                            onTap: () => showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              useSafeArea: true,
                              builder: (_) => const FullAudioPlayerSheet(),
                            ),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final controls = Wrap(
                                  alignment: WrapAlignment.center,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    IconButton(
                                      tooltip: 'Previous sentence',
                                      icon: const Icon(
                                        Icons.skip_previous_rounded,
                                      ),
                                      onPressed: narration.currentIndex > 0
                                          ? () =>
                                                narration.playFromSegmentIndex(
                                                  narration.currentIndex - 1,
                                                )
                                          : null,
                                    ),
                                    IconButton.filled(
                                      tooltip:
                                          narration.isPlaying ||
                                              narration.isSynthesizing
                                          ? 'Pause'
                                          : 'Play',
                                      onPressed: narration.togglePlayPause,
                                      icon: Icon(
                                        narration.isPlaying ||
                                                narration.isSynthesizing
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                      ),
                                    ),
                                    ReadyPill(
                                      ms: narration.readyAheadMs,
                                      offline: narration.isFullPaperCached,
                                    ),
                                    IconButton(
                                      tooltip: 'Next sentence',
                                      icon: const Icon(Icons.skip_next_rounded),
                                      onPressed:
                                          narration.currentIndex + 1 <
                                              narration.queue.length
                                          ? () =>
                                                narration.playFromSegmentIndex(
                                                  narration.currentIndex + 1,
                                                )
                                          : null,
                                    ),
                                    _SpeedChip(
                                      speed: narration.settings.playbackSpeed,
                                      onSelected: narration.setSpeed,
                                    ),
                                    PopupMenuButton<String>(
                                      tooltip: 'Select voice',
                                      onSelected: narration.setVoice,
                                      initialValue:
                                          narration.settings.selectedVoiceId,
                                      itemBuilder: (_) => [
                                        for (final voice
                                            in VoiceCatalog.profiles)
                                          PopupMenuItem(
                                            value: voice.id,
                                            child: Text(voice.displayName),
                                          ),
                                      ],
                                      child: Padding(
                                        padding: const EdgeInsets.all(8),
                                        child: Text(
                                          'Voice · ${narration.settings.selectedVoiceId.replaceFirst("kokoro-", "").replaceAll("-", "_")}',
                                        ),
                                      ),
                                    ),
                                    FilterChip(
                                      label: const Text('Skip Footnotes'),
                                      selected:
                                          narration.settings.skipFootnotes,
                                      onSelected: (v) {
                                        final next = narration.settings
                                            .copyWith(skipFootnotes: v);
                                        narration.updateSettings(next);
                                        if (library != null) {
                                          library.updateSettings(
                                            library.settings.copyWith(
                                              narration: next,
                                            ),
                                          );
                                        }
                                      },
                                    ),
                                    if (library != null)
                                      FilterChip(
                                        label: const Text('Invert PDF'),
                                        selected: library.settings.invertPdf(
                                          dark,
                                        ),
                                        onSelected: (v) =>
                                            library.updateSettings(
                                              library.settings.withInversion(
                                                dark,
                                                v,
                                              ),
                                            ),
                                      ),
                                    IconButton(
                                      tooltip: 'Export Full WAV',
                                      icon: const Icon(Icons.download_rounded),
                                      onPressed:
                                          narration.isExportingWav ||
                                              narration.queue.isEmpty
                                          ? null
                                          : () =>
                                                _exportWav(context, narration),
                                    ),
                                    IconButton(
                                      tooltip: 'Follow reading',
                                      isSelected: narration.followReading,
                                      onPressed: narration.toggleFollow,
                                      selectedIcon: const Icon(Icons.sync),
                                      icon: const Icon(Icons.sync_disabled),
                                    ),
                                    IconButton(
                                      tooltip: 'Locate sentence',
                                      onPressed: narration.locateSentence,
                                      icon: const Icon(Icons.my_location),
                                    ),
                                    IconButton(
                                      tooltip: 'Expand player',
                                      icon: const Icon(
                                        Icons.expand_less_rounded,
                                      ),
                                      onPressed: () =>
                                          showModalBottomSheet<void>(
                                            context: context,
                                            isScrollControlled: true,
                                            useSafeArea: true,
                                            builder: (_) =>
                                                const FullAudioPlayerSheet(),
                                          ),
                                    ),
                                  ],
                                );
                                final preview = Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 6,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        [
                                          narration.prebakeStatusLabel,
                                          narration.statusLabel,
                                          paper?.title,
                                        ].whereType<String>().join(' · '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelSmall,
                                      ),
                                      LiveSentence(
                                        text:
                                            seg?.displayText ??
                                            narration.statusMessage ??
                                            '',
                                      ),
                                    ],
                                  ),
                                );
                                return Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    preview,
                                    if (constraints.maxWidth >= 640)
                                      controls
                                    else
                                      Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Wrap(
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            alignment: WrapAlignment.center,
                                            children: controls.children
                                                .take(4)
                                                .toList(),
                                          ),
                                          SingleChildScrollView(
                                            scrollDirection: Axis.horizontal,
                                            child: Row(
                                              children: controls.children
                                                  .skip(4)
                                                  .toList(),
                                            ),
                                          ),
                                        ],
                                      ),
                                  ],
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SpeedChip extends StatelessWidget {
  const _SpeedChip({required this.speed, required this.onSelected});

  final double speed;
  final ValueChanged<double> onSelected;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<double>(
      tooltip: 'Playback speed',
      onSelected: onSelected,
      itemBuilder: (_) => AppConstants.speedPresets
          .map((s) => PopupMenuItem<double>(value: s, child: Text('${s}x')))
          .toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(6),
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
        ),
        child: Text(
          '${speed.toStringAsFixed(speed == speed.roundToDouble() ? 1 : 2)}x',
          style: Theme.of(context).textTheme.labelMedium
              ?.copyWith(fontSize: 12),
        ),
      ),
    );
  }
}

class ReadyPill extends StatelessWidget {
  const ReadyPill({required this.ms, required this.offline, super.key});
  final int ms;
  final bool offline;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = offline || ms >= 10000
        ? theme.colorScheme.primary
        : theme.brightness == Brightness.dark
        ? Colors.amber
        : Colors.amber.shade900;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: color.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Text(
          offline ? '● Offline Ready' : '● ${ms ~/ 1000}s ready',
          style: theme.textTheme.labelMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

class PaperProgress extends StatelessWidget {
  const PaperProgress({required this.played, required this.ready, super.key});
  final double played, ready;
  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    return SizedBox(
      height: 4,
      child: Stack(
        fit: StackFit.expand,
        children: [
          LinearProgressIndicator(
            key: const ValueKey('ready-track'),
            value: ready.clamp(0.0, 1.0),
            backgroundColor: primary.withValues(alpha: 0.12),
            valueColor: AlwaysStoppedAnimation<Color>(
              primary.withValues(alpha: 0.35),
            ),
          ),
          LinearProgressIndicator(
            key: const ValueKey('play-track'),
            value: played.clamp(0.0, 1.0),
            backgroundColor: Colors.transparent,
            valueColor: AlwaysStoppedAnimation<Color>(primary),
          ),
        ],
      ),
    );
  }
}

class LiveSentence extends StatelessWidget {
  const LiveSentence({required this.text, super.key});
  final String text;
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context).width < 640 ? 14.0 : 16.0;
    return SizedBox(
      height: size * 2.8,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodyMedium
              ?.copyWith(fontSize: size, height: 1.35),
        ),
      ),
    );
  }
}
