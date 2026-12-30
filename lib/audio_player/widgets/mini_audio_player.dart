import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/models/reading_rules.dart';
import '../../library/library_controller.dart';
import '../../core/constants/app_constants.dart';
import '../../speech_engine/voice_catalog.dart';
import '../narration_controller.dart';
import 'full_audio_player_sheet.dart';
import 'qa_panel_sheet.dart';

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
        final library = context.watch<LibraryController?>();
        final dark = theme.brightness == Brightness.dark;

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
                    PaperProgress(
                      played: narration.playedFraction,
                      ready: narration.readyFraction,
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
                                  ? () => narration.playFromSegmentIndex(
                                      narration.currentIndex + 1,
                                    )
                                  : null,
                            ),
                            _SpeedChip(
                              speed: narration.settings.playbackSpeed,
                              onSelected: narration.setSpeed,
                            ),
                            PopupMenuButton<ListeningMode>(
                              tooltip:
                                  'Listening mode (Full, Summary, Podcast)',
                              onSelected: narration.setListeningMode,
                              initialValue: narration.listeningMode,
                              itemBuilder: (_) => ListeningMode.values
                                  .map(
                                    (m) => PopupMenuItem(
                                      value: m,
                                      child: Text(m.label),
                                    ),
                                  )
                                  .toList(),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 6,
                                ),
                                child: Text(
                                  'Mode · ${narration.listeningMode.label}',
                                  style: theme.textTheme.labelMedium,
                                ),
                              ),
                            ),
                            ActionChip(
                              avatar: const Icon(
                                Icons.question_answer_outlined,
                                size: 16,
                              ),
                              label: const Text('Q&A'),
                              visualDensity: VisualDensity.compact,
                              onPressed: () => showModalBottomSheet<void>(
                                context: context,
                                isScrollControlled: true,
                                useSafeArea: true,
                                builder: (_) => const QaPanelSheet(),
                              ),
                            ),
                            PopupMenuButton<String>(
                              tooltip: 'Select voice',
                              onSelected: narration.setVoice,
                              initialValue: narration.settings.selectedVoiceId,
                              itemBuilder: (_) => [
                                for (final voice in VoiceCatalog.profiles)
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
                              selected: narration.settings.skipFootnotes,
                              onSelected: (v) {
                                final next = narration.settings.copyWith(
                                  skipFootnotes: v,
                                );
                                narration.updateSettings(next);
                                if (library != null) {
                                  library.updateSettings(
                                    library.settings.copyWith(narration: next),
                                  );
                                }
                              },
                            ),
                            if (library != null)
                              FilterChip(
                                label: const Text('Invert PDF'),
                                selected: library.settings.invertPdf(dark),
                                onSelected: (v) => library.updateSettings(
                                  library.settings.withInversion(dark, v),
                                ),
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
                          crossAxisAlignment: CrossAxisAlignment.stretch,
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
  final double played;
  final double ready;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Stack(
      children: [
        LinearProgressIndicator(
          key: const ValueKey('ready-track'),
          value: ready,
          minHeight: 5,
          backgroundColor: colors.surfaceContainerHighest,
          color: colors.primary.withValues(alpha: .3),
        ),
        LinearProgressIndicator(
          key: const ValueKey('play-track'),
          value: played,
          minHeight: 5,
          backgroundColor: Colors.transparent,
          color: colors.primary,
        ),
      ],
    );
  }
}

class LiveSentence extends StatelessWidget {
  const LiveSentence({required this.text, super.key});
  final String text;
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 140),
    child: Text(
      text,
      key: ValueKey(text),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.bodyLarge,
    ),
  );
}
