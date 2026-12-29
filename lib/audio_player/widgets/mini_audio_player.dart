import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_constants.dart';
import '../narration_controller.dart';
import 'full_audio_player_sheet.dart';

class MiniAudioPlayer extends StatelessWidget {
  const MiniAudioPlayer({super.key});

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

        return Semantics(
          label:
              'Audio narration player for ${paper?.title ?? 'Research Reader'}',
          child: Material(
            color: theme.colorScheme.surface,
            elevation: 0,
            child: InkWell(
              onTap: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                useSafeArea: true,
                builder: (_) => const FullAudioPlayerSheet(),
              ),
              child: Container(
                decoration: BoxDecoration(
                  border: Border(
                    top: BorderSide(color: theme.colorScheme.outlineVariant),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LinearProgressIndicator(
                      value:
                          (narration.isSynthesizing ||
                              narration.status == PlaybackStatus.loadingPdf ||
                              narration.status ==
                                  PlaybackStatus.downloadingVoice)
                          ? null
                          : narration.overallProgress,
                      minHeight: 2.5,
                      backgroundColor:
                          theme.colorScheme.surfaceContainerHighest,
                      valueColor: AlwaysStoppedAnimation(
                        theme.colorScheme.secondary,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 38,
                            height: 38,
                            decoration: BoxDecoration(
                              color: theme.colorScheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              narration.isPlaying
                                  ? Icons.graphic_eq_rounded
                                  : Icons.headphones_rounded,
                              color: theme.colorScheme.secondary,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        paper?.title ?? narration.statusLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(fontSize: 13.5),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    if (narration.prebakeStatusLabel != null &&
                                        !narration.isPlaying) ...[
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: theme
                                              .colorScheme
                                              .secondaryContainer
                                              .withValues(alpha: 0.8),
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                        ),
                                        child: Text(
                                          narration.prebakeStatusLabel!,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w600,
                                                color:
                                                    theme.colorScheme.secondary,
                                              ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                    ] else if (narration.isAiReady) ...[
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: theme
                                              .colorScheme
                                              .secondaryContainer
                                              .withValues(alpha: 0.75),
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                        ),
                                        child: Text(
                                          'AI Ready',
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w600,
                                                color:
                                                    theme.colorScheme.secondary,
                                              ),
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                    ],
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: theme
                                            .colorScheme
                                            .primaryContainer
                                            .withValues(alpha: 0.7),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Text(
                                        seg?.isFigureOrTableHighlight == true
                                            ? (seg!.isAiSummarized
                                                  ? 'AI Summary'
                                                  : 'Figure/Table')
                                            : narration.statusLabel,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                              color: theme.colorScheme.primary,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  narration.statusMessage ??
                                      (narration.isSynthesizing
                                          ? 'Synthesizing offline audio in background...'
                                          : (seg?.sectionTitle ??
                                                'Sentence ${narration.currentIndex + 1} of ${narration.queue.length}')),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          _SpeedChip(
                            speed: narration.settings.playbackSpeed,
                            onSelected: narration.setSpeed,
                          ),
                          IconButton(
                            tooltip: 'Previous paragraph',
                            icon: const Icon(Icons.skip_previous_rounded),
                            onPressed: narration.previousParagraph,
                          ),
                          FilledButton(
                            onPressed: narration.togglePlayPause,
                            style: FilledButton.styleFrom(
                              shape: const CircleBorder(),
                              padding: const EdgeInsets.all(10),
                              minimumSize: const Size(42, 42),
                            ),
                            child: Icon(
                              narration.isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 22,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Next paragraph',
                            icon: const Icon(Icons.skip_next_rounded),
                            onPressed: narration.nextParagraph,
                          ),
                          IconButton(
                            tooltip: 'Expand player',
                            icon: const Icon(Icons.expand_less_rounded),
                            onPressed: () => showModalBottomSheet<void>(
                              context: context,
                              isScrollControlled: true,
                              useSafeArea: true,
                              builder: (_) => const FullAudioPlayerSheet(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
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
