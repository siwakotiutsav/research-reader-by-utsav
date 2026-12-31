import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_constants.dart';
import '../../core/models/reading_rules.dart';
import '../../library/library_controller.dart';
import '../../speech_engine/voice_catalog.dart';
import '../narration_controller.dart';
import '../wav_exporter.dart';
import 'full_audio_player_sheet.dart';

/// Morphing docked bottom reading panel:
/// - **Full Mode:** Compact NaturalReader-style bar with live active sentence,
///   `● XXs ready` buffer pill, dual-track progress bar, Play/Pause/Skip, Export WAV.
/// - **Summary Mode:** Scrollable 5-part **Summary Notes** synced with Kokoro.
/// - **Podcast Mode:** Scrollable **Podcast Script Notes** synced with Kokoro.
/// - **Q&A Mode:** Sleek **Ask & Answer** card with BM25 citation chips and
///   automatic spoken Kokoro (`af_heart`) playback.
class MiniAudioPlayer extends StatefulWidget {
  const MiniAudioPlayer({super.key});

  @override
  State<MiniAudioPlayer> createState() => _MiniAudioPlayerState();
}

class _MiniAudioPlayerState extends State<MiniAudioPlayer> {
  final _qaCtrl = TextEditingController();

  @override
  void dispose() {
    _qaCtrl.dispose();
    super.dispose();
  }

  Future<void> _submitQa(NarrationController narration) async {
    final q = _qaCtrl.text.trim();
    if (q.isEmpty) return;
    _qaCtrl.clear();
    await narration.askQuestion(q, speakReply: true);
  }

  Future<void> _exportWav(
    BuildContext context,
    NarrationController narration,
  ) async {
    final wavBytes = await narration.exportActiveModeWav();
    if (wavBytes == null || !context.mounted) return;
    final fileName = WavExporter.buildFileName(
      narration.activePaper?.title ?? 'research-paper',
      narration.listeningMode.label,
    );
    final savePath = await FilePicker.platform.saveFile(
      dialogTitle: 'Save ${narration.listeningMode.label} Audio (.wav)',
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
        final showQa = narration.panelQaMode;
        final activeTab = showQa
            ? 'qa'
            : narration.listeningMode.name; // full | summary | podcast | qa

        return Semantics(
          label:
              'Audio narration player for ${paper?.title ?? 'Research Reader'}',
          child: Material(
            color: theme.colorScheme.surface,
            elevation: 0,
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
                  // Compact mode morph selector bar
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final (id, label, icon) in [
                            ('full', 'Full', Icons.menu_book_rounded),
                            ('summary', 'Summary', Icons.summarize_rounded),
                            ('podcast', 'Podcast', Icons.podcasts_rounded),
                            ('qa', 'Q&A', Icons.question_answer_outlined),
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                visualDensity: VisualDensity.compact,
                                avatar: Icon(icon, size: 15),
                                label: Text(label),
                                selected: activeTab == id,
                                onSelected: (_) {
                                  if (id == 'qa') {
                                    narration.setPanelQaMode(true);
                                  } else {
                                    narration.setPanelQaMode(false);
                                    narration.setListeningMode(
                                      ListeningMode.values.firstWhere(
                                        (m) => m.name == id,
                                      ),
                                    );
                                  }
                                },
                              ),
                            ),
                          const SizedBox(width: 6),
                          if (narration.isExportingWav)
                            TextButton.icon(
                              onPressed: narration.cancelWavExport,
                              icon: const Icon(Icons.close_rounded, size: 15),
                              label: Text(
                                '${(narration.exportProgress * 100).round()}% Cancel',
                              ),
                            )
                          else
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                              ),
                              onPressed: narration.queue.isEmpty
                                  ? null
                                  : () => _exportWav(context, narration),
                              icon: const Icon(
                                Icons.download_rounded,
                                size: 15,
                              ),
                              label: const Text('Export WAV'),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (narration.isExportingWav)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LinearProgressIndicator(
                            value: narration.exportProgress,
                          ),
                          Text(
                            narration.exportStatus,
                            style: theme.textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  // Morphed body section (Summary Notes / Podcast Script / Q&A)
                  AnimatedSize(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    child: switch (activeTab) {
                      'qa' => _buildQaPanel(theme, narration),
                      'summary' => _buildNotesPanel(
                        theme,
                        narration,
                        heading: 'Summary Notes (5-Part Briefing)',
                      ),
                      'podcast' => _buildNotesPanel(
                        theme,
                        narration,
                        heading: 'Podcast Script Notes',
                      ),
                      _ => const SizedBox.shrink(),
                    },
                  ),
                  // Persistent transport & live sentence caption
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
                            vertical: 4,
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
                            if (activeTab == 'full') preview,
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
        );
      },
    );
  }

  Widget _buildNotesPanel(
    ThemeData theme,
    NarrationController narration, {
    required String heading,
  }) {
    final queue = narration.queue;
    return Container(
      constraints: const BoxConstraints(maxHeight: 190),
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.45,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$heading · ${queue.length} items',
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ListView.builder(
              itemCount: queue.length,
              itemBuilder: (context, i) {
                final item = queue[i];
                final active = i == narration.currentIndex;
                return InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => narration.playFromSegmentIndex(i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: active
                          ? theme.colorScheme.primary.withValues(alpha: 0.14)
                          : null,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      item.displayText,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                        color: active
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQaPanel(ThemeData theme, NarrationController narration) {
    final latest = narration.qaHistory.firstOrNull;
    return Container(
      constraints: const BoxConstraints(maxHeight: 205),
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.45,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: theme.colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _qaCtrl,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _submitQa(narration),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText:
                        'Ask & auto-speak answer (${narration.indexedRagChunkCount} chunks indexed)...',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              FilledButton(
                onPressed: narration.qaBusy ? null : () => _submitQa(narration),
                child: const Text('Ask'),
              ),
            ],
          ),
          if (narration.qaBusy) const LinearProgressIndicator(),
          if (latest != null) ...[
            const SizedBox(height: 6),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(latest.answer, style: theme.textTheme.bodySmall),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final cit in latest.citations)
                          ActionChip(
                            visualDensity: VisualDensity.compact,
                            label: Text(cit.chipLabel),
                            onPressed: () => narration.jumpToCitation(cit),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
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
      child: LayoutBuilder(
        builder: (_, box) => Stack(
          children: [
            ColoredBox(
              color: primary.withValues(alpha: .10),
              child: const SizedBox.expand(),
            ),
            FractionallySizedBox(
              widthFactor: ready.clamp(0, 1),
              child: ColoredBox(
                color: primary.withValues(alpha: .35),
                child: const SizedBox.expand(),
              ),
            ),
            FractionallySizedBox(
              widthFactor: played.clamp(0, 1),
              child: ColoredBox(color: primary, child: const SizedBox.expand()),
            ),
          ],
        ),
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
