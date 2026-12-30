import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../audio_player/narration_controller.dart';
import '../core/models/app_settings.dart';
import '../core/models/reading_rules.dart';
import '../library/library_controller.dart';

/// Granular **Reading Rules** settings screen letting users control exactly
/// what is read verbatim, summarized, or skipped, with quick presets
/// (`Full Paper`, `Quick Brief`, `Podcast`).
class ReadingRulesScreen extends StatelessWidget {
  const ReadingRulesScreen({super.key});

  void _applyRules(BuildContext context, ReadingRules next) {
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();
    final updatedNarration = library.settings.narration.copyWith(
      readingRules: next,
      skipFootnotes: !next.readFootnotes,
      skipCitations: !next.readInlineAndSuperscriptCitations,
      skipReferencesSection: next.ruleForKey('references') == SectionRule.skip,
      skipTrailingBoilerplateSections:
          next.ruleForKey('acknowledgments') == SectionRule.skip &&
          next.ruleForKey('appendix') == SectionRule.skip,
      skipFigureCaptions: next.figureRule == FigureRule.skip,
      skipTables: next.tableRule == TableRule.skip,
      equationMode: next.explainEquations
          ? EquationReadingMode.explain
          : EquationReadingMode.skip,
    );
    library.updateSettings(
      library.settings.copyWith(narration: updatedNarration),
    );
    narration.updateSettings(updatedNarration);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final library = context.watch<LibraryController>();
    final rules = library.settings.narration.readingRules;

    return Scaffold(
      appBar: AppBar(title: const Text('Reading Rules')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text('Quick Presets', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ActionChip(
                avatar: const Icon(Icons.menu_book_rounded, size: 18),
                label: const Text('Full Paper'),
                onPressed: () => _applyRules(context, ReadingRules.fullPaper()),
              ),
              ActionChip(
                avatar: const Icon(Icons.summarize_rounded, size: 18),
                label: const Text('Quick Brief'),
                onPressed: () =>
                    _applyRules(context, ReadingRules.quickBrief()),
              ),
              ActionChip(
                avatar: const Icon(Icons.podcasts_rounded, size: 18),
                label: const Text('Podcast'),
                onPressed: () => _applyRules(context, ReadingRules.podcast()),
              ),
            ],
          ),
          const SizedBox(height: 20),

          Text('Front Matter', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          SwitchListTile(
            title: const Text('Title'),
            value: rules.readTitle,
            onChanged: (v) =>
                _applyRules(context, rules.copyWith(readTitle: v)),
          ),
          SwitchListTile(
            title: const Text('First Author et al.'),
            value: rules.readFirstAuthorEtAl,
            onChanged: (v) =>
                _applyRules(context, rules.copyWith(readFirstAuthorEtAl: v)),
          ),
          SwitchListTile(
            title: const Text('Full Author List'),
            value: rules.readFullAuthorList,
            onChanged: (v) =>
                _applyRules(context, rules.copyWith(readFullAuthorList: v)),
          ),
          SwitchListTile(
            title: const Text('Affiliations / Emails / DOIs'),
            value: rules.readAffiliationsEmailsDois,
            onChanged: (v) => _applyRules(
              context,
              rules.copyWith(readAffiliationsEmailsDois: v),
            ),
          ),

          const Divider(height: 28),
          Text('Body Sections', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          for (final key in kReadingRuleSectionKeys)
            ListTile(
              title: Text(kReadingRuleSectionLabels[key] ?? key),
              trailing: DropdownButton<SectionRule>(
                value: rules.ruleForKey(key),
                underline: const SizedBox.shrink(),
                onChanged: (value) {
                  if (value != null) {
                    _applyRules(context, rules.withSectionRule(key, value));
                  }
                },
                items: SectionRule.values
                    .map(
                      (r) => DropdownMenuItem<SectionRule>(
                        value: r,
                        child: Text(r.label),
                      ),
                    )
                    .toList(),
              ),
            ),

          const Divider(height: 28),
          Text('Elements', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          ListTile(
            title: const Text('Figures'),
            trailing: DropdownButton<FigureRule>(
              value: rules.figureRule,
              underline: const SizedBox.shrink(),
              onChanged: (v) {
                if (v != null) {
                  _applyRules(context, rules.copyWith(figureRule: v));
                }
              },
              items: FigureRule.values
                  .map(
                    (r) => DropdownMenuItem<FigureRule>(
                      value: r,
                      child: Text(r.label),
                    ),
                  )
                  .toList(),
            ),
          ),
          ListTile(
            title: const Text('Tables'),
            trailing: DropdownButton<TableRule>(
              value: rules.tableRule,
              underline: const SizedBox.shrink(),
              onChanged: (v) {
                if (v != null) {
                  _applyRules(context, rules.copyWith(tableRule: v));
                }
              },
              items: TableRule.values
                  .map(
                    (r) => DropdownMenuItem<TableRule>(
                      value: r,
                      child: Text(r.label),
                    ),
                  )
                  .toList(),
            ),
          ),
          SwitchListTile(
            title: const Text('Equations (Spoken Rule)'),
            subtitle: const Text('Turn off to skip displayed equations'),
            value: rules.explainEquations,
            onChanged: (v) =>
                _applyRules(context, rules.copyWith(explainEquations: v)),
          ),
          SwitchListTile(
            title: const Text('Footnotes'),
            subtitle: const Text('OFF by default'),
            value: rules.readFootnotes,
            onChanged: (v) =>
                _applyRules(context, rules.copyWith(readFootnotes: v)),
          ),
          SwitchListTile(
            title: const Text('Inline & Superscript Citations'),
            subtitle: const Text('OFF by default'),
            value: rules.readInlineAndSuperscriptCitations,
            onChanged: (v) => _applyRules(
              context,
              rules.copyWith(readInlineAndSuperscriptCitations: v),
            ),
          ),

          const Divider(height: 28),
          Text('AI Safety & Podcast', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          SwitchListTile(
            title: const Text('Strict Fact-Check Numbers'),
            subtitle: const Text(
              'Reject or fall back whenever AI outputs a number missing from the source',
            ),
            value: rules.strictFactCheckNumbers,
            onChanged: (v) =>
                _applyRules(context, rules.copyWith(strictFactCheckNumbers: v)),
          ),
          ListTile(
            title: const Text('Podcast Host Mode'),
            trailing: DropdownButton<PodcastHostMode>(
              value: rules.podcastHostMode,
              underline: const SizedBox.shrink(),
              onChanged: (v) {
                if (v != null) {
                  _applyRules(context, rules.copyWith(podcastHostMode: v));
                }
              },
              items: PodcastHostMode.values
                  .map(
                    (m) => DropdownMenuItem<PodcastHostMode>(
                      value: m,
                      child: Text(m.label),
                    ),
                  )
                  .toList(),
            ),
          ),
          ListTile(
            title: const Text('Podcast Tone'),
            trailing: DropdownButton<PodcastTone>(
              value: rules.podcastTone,
              underline: const SizedBox.shrink(),
              onChanged: (v) {
                if (v != null) {
                  _applyRules(context, rules.copyWith(podcastTone: v));
                }
              },
              items: PodcastTone.values
                  .map(
                    (t) => DropdownMenuItem<PodcastTone>(
                      value: t,
                      child: Text(t.label),
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      ),
    );
  }
}
