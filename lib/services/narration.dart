import '../domain/paper.dart';
import 'science.dart';

const digits = [
  'zero',
  'one',
  'two',
  'three',
  'four',
  'five',
  'six',
  'seven',
  'eight',
  'nine',
  'ten',
  'eleven',
  'twelve',
  'thirteen',
  'fourteen',
  'fifteen',
  'sixteen',
  'seventeen',
  'eighteen',
  'nineteen',
];
String cardinal(int n) {
  if (n < 20) return digits[n];
  if (n < 100) {
    return [
          '',
          '',
          'twenty',
          'thirty',
          'forty',
          'fifty',
          'sixty',
          'seventy',
          'eighty',
          'ninety',
        ][n ~/ 10] +
        (n % 10 == 0 ? '' : '-${digits[n % 10]}');
  }
  if (n >= 1000000) return '$n';
  final scale = n >= 1000 ? 1000 : 100;
  return cardinal(n ~/ scale) +
      (scale == 1000 ? ' thousand' : ' hundred') +
      (n % scale == 0 ? '' : ' ${cardinal(n % scale)}');
}

String normalize(String text) => text.replaceAllMapped(
  RegExp(r'\b(\d{1,6})(?:\.(\d+))?(?:[eE]([+-]?\d+))?(?!\w)(%)?'),
  (m) {
    final n = m[1]!;
    if (n.length == 4 && m[2] == null && m[3] == null && m[4] == null) return n;
    return (n.startsWith('0') && n.length > 1 ? n : cardinal(int.parse(n))) +
        (m[2] == null
            ? ''
            : ' point ${m[2]!.split('').map((d) => digits[int.parse(d)]).join(' ')}') +
        (m[3] == null
            ? ''
            : ' times ten to the power ${m[3]!.replaceFirst('-', 'minus ')}') +
        (m[4] == null ? '' : ' percent');
  },
);
String clean(
  String input, {
  String math = 'Skip',
  Json terms = const {},
  bool formula = false,
}) {
  var s = input.trim();
  s = s.replaceAllMapped(
    RegExp(
      r'\$((?:[npNP]\s*[=<>≤≥]\s*)?[+-]?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\\?%?)\$',
    ),
    (m) => m[1]!.replaceAll(r'\%', '%'),
  );
  s = s.replaceAllMapped(
    RegExp(r'(\d+(?:\.\d+)?)\s*[×x]\s*10\^\{?([+-]?\d+)\}?'),
    (m) => '${m[1]}e${m[2]}',
  );
  if (formula || equation.hasMatch(s)) {
    if (math == 'Simple' &&
        RegExp(r'^[a-zA-Z]\s*=\s*-?\d+(\.\d+)?$').hasMatch(s)) {
      return normalize(
        s.replaceAll('=', ' equals ').replaceAll(RegExp(r'\s+'), ' '),
      );
    }
    return math == 'Skip' ? '' : 'Equation.';
  }
  s = s.replaceAllMapped(
    RegExp(r'\s+\[\d{1,3}(?:\s*[–,;-]\s*\d{1,3})*\](?=[.,;:\s]|$)'),
    (m) {
      final before = s.substring(0, m.start);
      final after = s.substring(m.end);
      return RegExp(
                r'\b(?:range|interval|CI|vector|matrix|array|sample|group|index|dimension|shape|values?|sizes?|count|length|was|is|of|in)$|[=:]$',
                caseSensitive: false,
              ).hasMatch(before) ||
              RegExp(
                r'^\s*(?:Hz|kg|mm|ms|participants|patients|%)\b',
              ).hasMatch(after)
          ? m[0]!
          : '';
    },
  );
  s = s
      .replaceAll(
        RegExp(r'\s*\([A-Z][\w-]+(?: et al\.,?|,) (?:19|20)\d\d[a-z]?\)'),
        '',
      )
      .replaceAll(RegExp(r'(?<=et al\.) \((?:19|20)\d\d\)'), '');
  s = s.replaceAll(
    RegExp(r'\$[^$]+\$|\\\(.+?\\\)|\\frac\{[^}]*\}\{[^}]*\}'),
    math == 'Skip' ? '' : ' equation ',
  );
  for (final e in {
    for (final k in 'EEG ECG MRI FFT GPU CPU CNN RNN DNA AI'.split(' '))
      k: k.split('').join(' '),
    ...terms,
  }.entries) {
    s = s.replaceAll(RegExp(r'\b' + RegExp.escape(e.key) + r'\b'), e.value);
  }
  return normalize(
    s
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAllMapped(RegExp(r' ([.,;:])'), (m) => m[1]!)
        .trim(),
  );
}

String spoken(Json b, Json settings) =>
    b['override'] ??
    (b['kind'] == 'table' || b['kind'] == 'footnote'
        ? ''
        : clean(
            b['text'],
            math: settings['math'] ?? 'Skip',
            terms: settings['terms'] ?? {},
            formula: b['kind'] == 'math',
          ));
