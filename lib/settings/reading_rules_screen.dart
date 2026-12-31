import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../audio_player/narration_controller.dart';
import '../core/models/app_settings.dart';
import '../core/models/reading_rules.dart';
import '../library/library_controller.dart';

/// Lean **Reading Rules** & **Vision Layout** settings screen for Full Reading.
class ReadingRulesScreen extends StatelessWidget {
  const ReadingRulesScreen({super.key});

  void _applyRules(BuildContext context, ReadingRules next) {
    final library = context.read<LibraryController>();
    final narration = context.read<NarrationController>();
    final updatedNarration = library.settings.narration.copyWith(
      readingRules: next,
      skipFootnotes: !next.readFootnotes,
      skipCitations: !next.readInlineAndSuperscriptCitations,
      skipReferencesSection: next.skipReferences,
      skipTrailingBoilerplateSections:
          next.skipAcknowledgments && next.skipAppendices,
      skipFigureCaptions: !next.readFigureCaptions,
      skipTables: !next.readTableCaptions,
      equationMode: next.replaceFormulasWithPointer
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
      appBar: AppBar(title: const Text('Reading Rules & Vision Layout')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text(
            'Vision Layout (DocLayout-YOLO)',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          SwitchListTile(
            title: const Text('Enable Visual Layout Detection'),
            subtitle: const Text(
              'Uses DocLayNet-class bounding boxes (capped at 2 CPU threads, Page 1 first, cached per PDF). Falls back to 2-Pass XY-Cut automatically.',
            ),
            value: rules.enableVisionLayout,
            onChanged: (v) =>
                _applyRules(context, rules.copyWith(enableVisionLayout: v)),
          ),

          const Divider(height: 28),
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
          Text('Document Elements', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          SwitchListTile(
            title: const Text('Figure Captions'),
            subtitle: const Text(
              'Skip image internals; read matching Caption only',
            ),
            value: rules.readFigureCaptions,
            onChanged: (v) =>
                _applyRules(context, rules.copyWith(readFigureCaptions: v)),
          ),
          SwitchListTile(
            title: const Text('Table Captions'),
            subtitle: const Text(
              'Skip raw table cell dumps; read Caption / range only',
            ),
            value: rules.readTableCaptions,
            onChanged: (v) =>
                _applyRules(context, rules.copyWith(readTableCaptions: v)),
          ),
          SwitchListTile(
            title: const Text('Replace Formulas with Pointer'),
            subtitle: const Text(
              'Discard raw math glyphs and speak "See equation N in the paper."',
            ),
            value: rules.replaceFormulasWithPointer,
            onChanged: (v) => _applyRules(
              context,
              rules.copyWith(replaceFormulasWithPointer: v),
            ),
          ),
          SwitchListTile(
            title: const Text('Read Footnotes'),
            subtitle: const Text('OFF by default'),
            value: rules.readFootnotes,
            onChanged: (v) =>
                _applyRules(context, rules.copyWith(readFootnotes: v)),
          ),
          SwitchListTile(
            title: const Text('Read Inline & Superscript Citations'),
            subtitle: const Text(
              'OFF by default (math exponents stay preserved)',
            ),
            value: rules.readInlineAndSuperscriptCitations,
            onChanged: (v) => _applyRules(
              context,
              rules.copyWith(readInlineAndSuperscriptCitations: v),
            ),
          ),

          const Divider(height: 28),
          Text('Trailing Sections', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          SwitchListTile(
            title: const Text('Skip References / Bibliography'),
            value: rules.skipReferences,
            onChanged: (v) =>
                _applyRules(context, rules.copyWith(skipReferences: v)),
          ),
          SwitchListTile(
            title: const Text('Skip Acknowledgments & Funding'),
            value: rules.skipAcknowledgments,
            onChanged: (v) =>
                _applyRules(context, rules.copyWith(skipAcknowledgments: v)),
          ),
          SwitchListTile(
            title: const Text('Skip Appendices'),
            value: rules.skipAppendices,
            onChanged: (v) =>
                _applyRules(context, rules.copyWith(skipAppendices: v)),
          ),
        ],
      ),
    );
  }
}
