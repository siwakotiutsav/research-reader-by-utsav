import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/services/narration.dart';

void main() {
  test('citations and meaningful dates', () {
    expect(
      clean('Results [12, 15, 18] support this finding [12].'),
      'Results support this finding.',
    );
    expect(
      clean('Smith et al. (2022) proposed it in 2020.'),
      'Smith et al. proposed it in 2020.',
    );
    expect(clean('CI [12, 18] and array [2]'), contains('[twelve, eighteen]'));
  });
  test('quantities', () {
    expect(
      clean('94.5% of 128 participants'),
      'ninety-four point five percent of one hundred twenty-eight participants',
    );
    expect(clean('0.001'), 'zero point zero zero one');
    expect(clean('1.2e-5'), 'one point two times ten to the power minus 5');
  });
  test('equations and terminology', () {
    expect(clean('x = 2'), '');
    expect(clean('x = 2', math: 'Simple'), 'x equals two');
    expect(clean('x = 2', math: 'Announce'), 'Equation.');
    expect(clean('EEG and MRI', terms: {'MRI': 'scan'}), 'E E G and scan');
  });
}
