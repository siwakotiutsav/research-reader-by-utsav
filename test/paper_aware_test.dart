import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/reading_engine/table_summary.dart';
import 'package:research_reader/reading_engine/equation_detector.dart';
import 'package:research_reader/core/models/app_settings.dart';

void main() {
  test('Only read a consistent labelled range', () {
    expect(
      tableRange(['Model|Accuracy', 'A|82%', 'B|79%']),
      contains('79% to 82%'),
    );
    expect(tableRange(['Model|Accuracy', 'A|82%', 'B|79']), isEmpty);
    expect(tableRange(['Model|Accuracy', 'A|82%', 'B']), isEmpty);
  });
  test('Brief math explanations preserve statistics', () {
    const d = EquationDetector();
    expect(
      d.processStandaloneEquation('E = mc²', EquationReadingMode.explain),
      contains('speed of light'),
    );
    expect(
      d.processStandaloneEquation('x = ∑ a (3)', EquationReadingMode.explain),
      contains('sum'),
    );
    expect(d.isStandaloneEquation('p = 0.005'), isFalse);
    expect(
      d.processStandaloneEquation('x = ∑ a (3)', EquationReadingMode.skip),
      isNull,
    );
  });
  test('Legacy summaries remain audible and individual choices persist', () {
    final old = NarrationSettings.fromJson({
      'skipFigureCaptions': true,
      'summarizeFiguresAndTables': true,
    });
    expect(old.skipFigureCaptions, isFalse);
    expect(
      NarrationSettings.fromJson(
        old.copyWith(skipFigureCaptions: true).toJson(),
      ).skipFigureCaptions,
      isTrue,
    );
  });
}
