import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../ai_engine/local_rag_qa.dart';
import '../narration_controller.dart';

/// Interactive Grounded **Ask / Q&A** bottom sheet:
/// Ask -> Local BM25 Retrieve (top 3–5 chunks) -> Strict `<source>` prompt
/// (`temperature: 0.0`) -> Numeric fact-check -> Stream to Kokoro + clickable
/// citation chips that auto-scroll & highlight the exact PDF bounding box.
class QaPanelSheet extends StatefulWidget {
  const QaPanelSheet({super.key});

  @override
  State<QaPanelSheet> createState() => _QaPanelSheetState();
}

class _QaPanelSheetState extends State<QaPanelSheet> {
  final _ctrl = TextEditingController();
  bool _speakReply = true;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final q = _ctrl.text.trim();
    if (q.isEmpty) return;
    _ctrl.clear();
    await context.read<NarrationController>().askQuestion(
      q,
      speakReply: _speakReply,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Consumer<NarrationController>(
      builder: (context, narration, _) {
        final history = narration.qaHistory;
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.72,
          minChildSize: 0.45,
          maxChildSize: 0.94,
          builder: (context, scrollController) {
            return Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(context).viewInsets.bottom,
              ),
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.outlineVariant,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.question_answer_outlined,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Ask This Paper (Grounded Q&A)',
                                style: theme.textTheme.titleMedium,
                              ),
                              Text(
                                '${narration.indexedRagChunkCount} chunks indexed locally · temp 0.0 · strict number check',
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        if (history.isNotEmpty)
                          IconButton(
                            tooltip: 'Clear Q&A history',
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: narration.clearQaHistory,
                          ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: history.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                'Ask any question about the open paper. Answers use only passages retrieved from <source> and cite clickable pages so you can verify every claim.',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          )
                        : ListView.separated(
                            controller: scrollController,
                            padding: const EdgeInsets.all(16),
                            itemCount: history.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 12),
                            itemBuilder: (context, index) => _QaCard(
                              answer: history[index],
                              onTapCitation: (c) {
                                narration.jumpToCitation(c);
                                Navigator.of(context).pop();
                              },
                            ),
                          ),
                  ),
                  if (narration.qaBusy) const LinearProgressIndicator(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _ctrl,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _submit(),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText:
                                  'Ask about methods, results, or numbers...',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        IconButton(
                          tooltip: _speakReply
                              ? 'Speak reply with Kokoro (ON)'
                              : 'Speak reply with Kokoro (OFF)',
                          icon: Icon(
                            _speakReply
                                ? Icons.volume_up_rounded
                                : Icons.volume_off_rounded,
                          ),
                          onPressed: () =>
                              setState(() => _speakReply = !_speakReply),
                        ),
                        FilledButton(
                          onPressed: narration.qaBusy ? null : _submit,
                          child: const Text('Ask'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _QaCard extends StatelessWidget {
  const _QaCard({required this.answer, required this.onTapCitation});

  final QaAnswer answer;
  final ValueChanged<CitationRef> onTapCitation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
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
            answer.question,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 6),
          Text(answer.answer, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Chip(
                visualDensity: VisualDensity.compact,
                avatar: Icon(
                  answer.isVerified
                      ? Icons.verified_outlined
                      : Icons.warning_amber_rounded,
                  size: 16,
                ),
                label: Text(
                  answer.isVerified
                      ? (answer.fellBackToSource
                            ? 'Source Extract · ${answer.providerUsed}'
                            : 'Verified · ${answer.providerUsed}')
                      : 'Flagged numbers stripped',
                  style: theme.textTheme.labelSmall,
                ),
              ),
              for (final cit in answer.citations)
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.picture_as_pdf_outlined, size: 15),
                  label: Text(cit.chipLabel),
                  onPressed: () => onTapCitation(cit),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
