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
  test('ambiguous scientific statements', () {
    expect(clean('n = 128'), 'n = one hundred twenty-eight');
    expect(
      clean('Accuracy = 94.5%'),
      'Accuracy = ninety-four point five percent',
    );
    expect(clean('Recorded (June 2022).'), 'Recorded (June 2022).');
    expect(clean('This [3] works.'), 'This works.');
    expect(clean('Use vector [3, 4].'), 'Use vector [three, four].');
  });
  test('quantities', () {
    expect(
      clean('94.5% of 128 participants'),
      'ninety-four point five percent of one hundred twenty-eight participants',
    );
    expect(clean(r'Sample $n = 128$.'), 'Sample n = one hundred twenty-eight.');
    expect(clean(r'Yield $94.5\%$.'), 'Yield ninety-four point five percent.');
    expect(clean('1.2 × 10^-5'), clean('1.2e-5'));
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
