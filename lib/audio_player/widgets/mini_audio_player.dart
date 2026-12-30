import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_constants.dart';
import '../../speech_engine/voice_catalog.dart';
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
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final controls = Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            IconButton(
                              tooltip: 'Previous sentence',
                              icon: const Icon(Icons.skip_previous_rounded),
                              onPressed: narration.currentIndex > 0
                                  ? () => narration.playFromSegmentIndex(
                                      narration.currentIndex - 1,
                                    )
                                  : null,
                            ),
                            IconButton.filled(
                              tooltip: narration.waitingForReserve
                                  ? 'Play now'
                                  : narration.isPlaying ||
                                        narration.isSynthesizing
                                  ? 'Pause'
                                  : 'Play',
                              onPressed: narration.togglePlayPause,
                              icon: Icon(
                                narration.waitingForReserve
                                    ? Icons.fast_forward_rounded
                                    : narration.isPlaying ||
                                          narration.isSynthesizing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Next sentence',
                              icon: const Icon(Icons.skip_next_rounded),
                              onPressed:
                                  narration.currentIndex + 1 <
                                      narration.queue.length
                                  ? () => narration.playFromSegmentIndex(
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
                              icon: const Icon(
                                Icons.record_voice_over_outlined,
                              ),
                              onSelected: narration.setVoice,
                              initialValue: narration.settings.selectedVoiceId,
                              itemBuilder: (_) => [
                                for (final voice in VoiceCatalog.profiles)
                                  PopupMenuItem(
                                    value: voice.id,
                                    child: Text(voice.displayName),
                                  ),
                              ],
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
                              icon: const Icon(Icons.expand_less_rounded),
                              onPressed: () => showModalBottomSheet<void>(
                                context: context,
                                isScrollControlled: true,
                                useSafeArea: true,
                                builder: (_) => const FullAudioPlayerSheet(),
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
                            crossAxisAlignment: CrossAxisAlignment.start,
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
                              Text(
                                narration.statusMessage ??
                                    seg?.displayText ??
                                    '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        );
                        return constraints.maxWidth >= 700 &&
                                MediaQuery.textScalerOf(context).scale(12) < 20
                            ? Row(
                                children: [
                                  Expanded(child: preview),
                                  controls,
                                ],
                              )
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [preview, controls],
                              );
                      },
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
