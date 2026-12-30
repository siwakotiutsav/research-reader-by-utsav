import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_constants.dart';
import '../../core/models/app_settings.dart';
import '../../core/models/reading_rules.dart';
import '../../speech_engine/voice_catalog.dart';
import '../narration_controller.dart';
import 'qa_panel_sheet.dart';

class FullAudioPlayerSheet extends StatelessWidget {
  const FullAudioPlayerSheet({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<NarrationController>(
      builder: (context, narration, _) {
        final theme = Theme.of(context);
        final paper = narration.activePaper;
        final seg = narration.currentSegment;
        if (paper == null) {
          return const SizedBox(
            height: 220,
            child: Center(child: Text('No active narration session.')),
          );
        }

        final voice = VoiceCatalog.findById(narration.settings.selectedVoiceId);
        final remainingSleep = narration.remainingSleepTime;

        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.78,
          minChildSize: 0.5,
          maxChildSize: 0.94,
          builder: (context, scrollController) {
            return ListView(
              controller: scrollController,
              padding: const EdgeInsets.fromLTRB(24, 14, 24, 28),
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.outlineVariant,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'NOW NARRATING',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.secondary,
                              letterSpacing: 1.1,
                              fontSize: 11,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(paper.title, style: theme.textTheme.titleLarge),
                          const SizedBox(height: 4),
                          Text(
                            paper.authorsDisplay,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Stop playback',
                      icon: const Icon(Icons.stop_circle_outlined),
                      onPressed: () {
                        narration.stop();
                        Navigator.of(context).pop();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Listening Mode selector (Full | Summary | Podcast) + Q&A tab
                Row(
                  children: [
                    Expanded(
                      child: SegmentedButton<ListeningMode>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(
                            value: ListeningMode.full,
                            label: Text('Full'),
                          ),
                          ButtonSegment(
                            value: ListeningMode.summary,
                            label: Text('Summary'),
                          ),
                          ButtonSegment(
                            value: ListeningMode.podcast,
                            label: Text('Podcast'),
                          ),
                        ],
                        selected: {narration.listeningMode},
                        onSelectionChanged: (sel) =>
                            narration.setListeningMode(sel.first),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      onPressed: () => showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        useSafeArea: true,
                        builder: (_) => const QaPanelSheet(),
                      ),
                      icon: const Icon(
                        Icons.question_answer_outlined,
                        size: 18,
                      ),
                      label: const Text('Q&A'),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Current spoken paragraph card
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withValues(
                      alpha: 0.6,
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.bookmark_outline_rounded,
                            size: 16,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              seg?.sectionTitle ?? 'Paper Body',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ),
                          if (seg != null)
                            Text(
                              'Page ${seg.pageNumber}',
                              style: theme.textTheme.bodySmall,
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        seg?.displayText ?? '',

                        style: theme.textTheme.bodyLarge?.copyWith(
                          height: 1.55,
                        ),
                      ),
                    ],
                  ),
                ),

                if (narration.prebakeStatusLabel != null)
                  Text(narration.prebakeStatusLabel!),
                if (narration.waitingForReserve)
                  TextButton(
                    onPressed: narration.playNow,
                    child: const Text('Play now'),
                  ),
                if (narration.synthesisRatio != null)
                  Text(
                    'Synthesis ${narration.synthesisRatio!.toStringAsFixed(2)}× real time (lower is faster) · ${narration.bufferMisses} buffer misses',
                  ),
                if (narration.statusMessage != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    narration.statusMessage!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                ],

                const SizedBox(height: 18),
                // Progress slider across paragraphs
                Slider(
                  value: narration.queue.isEmpty
                      ? 0
                      : narration.currentIndex.toDouble().clamp(
                          0,
                          (narration.queue.length - 1).toDouble(),
                        ),
                  min: 0,
                  max: narration.queue.length > 1
                      ? (narration.queue.length - 1).toDouble()
                      : 1,
                  onChanged: (v) => narration.playFromSegmentIndex(v.round()),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Paragraph ${narration.currentIndex + 1} of ${narration.queue.length}',
                        style: theme.textTheme.bodySmall,
                      ),
                      Text(
                        '${(narration.overallProgress * 100).round()}% complete',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),
                // Main transport controls
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: 'Previous section',
                      icon: const Icon(Icons.fast_rewind_rounded),
                      iconSize: 28,
                      onPressed: narration.previousSection,
                    ),
                    IconButton(
                      tooltip: 'Back 15 seconds / previous paragraph',
                      icon: const Icon(Icons.replay_10_rounded),
                      iconSize: 28,
                      onPressed: () =>
                          narration.seekRelative(const Duration(seconds: -15)),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: narration.togglePlayPause,
                      style: FilledButton.styleFrom(
                        shape: const CircleBorder(),
                        padding: const EdgeInsets.all(18),
                      ),
                      child: narration.isSynthesizing
                          ? const SizedBox(
                              width: 28,
                              height: 28,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              narration.isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              size: 32,
                            ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      tooltip: 'Forward 15 seconds / next paragraph',
                      icon: const Icon(Icons.forward_10_rounded),
                      iconSize: 28,
                      onPressed: () =>
                          narration.seekRelative(const Duration(seconds: 15)),
                    ),
                    IconButton(
                      tooltip: 'Next section',
                      icon: const Icon(Icons.fast_forward_rounded),
                      iconSize: 28,
                      onPressed: narration.nextSection,
                    ),
                  ],
                ),

                const SizedBox(height: 22),
                // Speed presets
                Text('Playback Speed', style: theme.textTheme.labelMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: AppConstants.speedPresets.map((s) {
                    final selected =
                        (narration.settings.playbackSpeed - s).abs() < 0.01;
                    return ChoiceChip(
                      label: Text('${s}x'),
                      selected: selected,
                      onSelected: (_) => narration.setSpeed(s),
                    );
                  }).toList(),
                ),

                const SizedBox(height: 18),
                // Volume
                Row(
                  children: [
                    const Icon(Icons.volume_down_rounded, size: 20),
                    Expanded(
                      child: Slider(
                        value: narration.settings.volume,
                        onChanged: narration.setVolume,
                      ),
                    ),
                    const Icon(Icons.volume_up_rounded, size: 20),
                  ],
                ),

                const SizedBox(height: 12),
                // Voice & Sleep timer row
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    PopupMenuButton<String>(
                      onSelected: narration.setVoice,
                      itemBuilder: (_) => VoiceCatalog.profiles
                          .map(
                            (v) => PopupMenuItem<String>(
                              value: v.id,
                              child: Text(v.displayName),
                            ),
                          )
                          .toList(),
                      child: OutlinedButton.icon(
                        onPressed: null,
                        icon: const Icon(
                          Icons.record_voice_over_outlined,
                          size: 18,
                        ),
                        label: Text(voice.displayName),
                      ),
                    ),
                    PopupMenuButton<int?>(
                      onSelected: (mins) {
                        narration.setSleepTimer(
                          mins == null ? null : Duration(minutes: mins),
                        );
                      },
                      itemBuilder: (_) => [
                        const PopupMenuItem<int?>(
                          value: null,
                          child: Text('Turn off sleep timer'),
                        ),
                        ...AppConstants.sleepTimerMinutes.map(
                          (m) => PopupMenuItem<int?>(
                            value: m,
                            child: Text('$m minutes'),
                          ),
                        ),
                      ],
                      child: OutlinedButton.icon(
                        onPressed: null,
                        icon: const Icon(Icons.bedtime_outlined, size: 18),
                        label: Text(
                          remainingSleep == null
                              ? 'Sleep Timer'
                              : 'Sleep: ${remainingSleep.inMinutes + 1}m',
                        ),
                      ),
                    ),
                    PopupMenuButton<ReadingMode>(
                      onSelected: (mode) {
                        if (narration.activeDocument != null) {
                          narration.loadPaper(
                            paper: paper,
                            document: narration.activeDocument!,
                            mode: mode,
                            autoPlay: true,
                          );
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: ReadingMode.fullPaper,
                          child: Text('Full Paper'),
                        ),
                        PopupMenuItem(
                          value: ReadingMode.abstractOnly,
                          child: Text('Abstract Only'),
                        ),
                        PopupMenuItem(
                          value: ReadingMode.continueReading,
                          child: Text('Continue Reading'),
                        ),
                      ],
                      child: OutlinedButton.icon(
                        onPressed: null,
                        icon: const Icon(Icons.menu_book_outlined, size: 18),
                        label: Text('Mode: ${narration.readingMode.name}'),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }
}
