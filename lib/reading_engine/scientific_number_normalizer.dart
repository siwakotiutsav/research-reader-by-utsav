/// Speech-friendly scientific number, unit, and math notation normalizer.
///
/// Strictly preserves EVERY meaningful scientific number (percentages,
/// decimals, sample sizes, statistical values, experimental quantities,
/// scientific notation, ranges, Greek letters, and units) while converting
/// them into natural spoken English for offline neural TTS engines.
/// Never alters the original PDF text.
class ScientificNumberNormalizer {
  const ScientificNumberNormalizer();

  static const List<String> _ones = [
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

  static const List<String> _tens = [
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
  ];

  static final RegExp _sciNotationRegex = RegExp(
    r'(\d+(?:\.\d+)?)\s*(?:×|x|\*)\s*10\^?\{?([+-−–]?\d+)\}?|\b(\d+(?:\.\d+)?)[eE]([+-]?\d+)\b',
  );

  static final RegExp _percentRegex = RegExp(
    r'(-?\d{1,3}(?:,\d{3})*(?:\.\d+)?)\s*%',
  );

  static final RegExp _commaNumberRegex = RegExp(
    r'\b(\d{1,3}(?:,\d{3})+)(?:\.(\d+))?\b',
  );

  static final RegExp _decimalNumberRegex = RegExp(r'\b(\d+)\.(\d+)\b');

  static final RegExp _integerRegex = RegExp(r'\b(\d{1,6})\b');

  static const Map<String, String> _greekAndMathSymbols = {
    'α': ' alpha ',
    'β': ' beta ',
    'γ': ' gamma ',
    'δ': ' delta ',
    'ε': ' epsilon ',
    'θ': ' theta ',
    'λ': ' lambda ',
    'σ': ' sigma ',
    'τ': ' tau ',
    'ω': ' omega ',
    'π': ' pi ',
    'Δ': ' delta ',
    'Σ': ' sigma ',
    'Ω': ' omega ',
    '∞': ' infinity ',
    '→': ' to ',
    '↔': ' corresponds to ',
  };

  static final Map<RegExp, String> _unitExpansions = {
    RegExp(r'\b(\d+(?:\.\d+)?)\s*ms\b'): r'$1 milliseconds',
    RegExp(r'\b(\d+(?:\.\d+)?)\s*kHz\b'): r'$1 kilohertz',
    RegExp(r'\b(\d+(?:\.\d+)?)\s*MHz\b'): r'$1 megahertz',
    RegExp(r'\b(\d+(?:\.\d+)?)\s*GHz\b'): r'$1 gigahertz',
    RegExp(r'\b(\d+(?:\.\d+)?)\s*Hz\b'): r'$1 hertz',
    RegExp(r'\b(\d+(?:\.\d+)?)\s*mm\b'): r'$1 millimeters',
    RegExp(r'\b(\d+(?:\.\d+)?)\s*cm\b'): r'$1 centimeters',
    RegExp(r'\b(\d+(?:\.\d+)?)\s*km\b'): r'$1 kilometers',
    RegExp(r'\b(\d+(?:\.\d+)?)\s*mL\b'): r'$1 milliliters',
    RegExp(r'\b(\d+(?:\.\d+)?)\s*mg\b'): r'$1 milligrams',
    RegExp(r'\b(\d+(?:\.\d+)?)\s*kg\b'): r'$1 kilograms',
    RegExp(r'\b(\d+(?:\.\d+)?)\s*°C\b'): r'$1 degrees Celsius',
    RegExp(r'\b(\d+(?:\.\d+)?)\s*°F\b'): r'$1 degrees Fahrenheit',
  };

  /// Converts numeric values, scientific units, and math notation into natural
  /// spoken prose.
  String normalizeForSpeech(String input) {
    if (input.trim().isEmpty) return input;
    // Keep range endpoints intact before any punctuation or number rewrites.
    final ranges = RegExp(
      r'(?<![\w^])(\d+(?:\.\d+)?)\s*[-–—−]\s*(\d+(?:\.\d+)?)(\s*%)?',
    );
    return input
        .splitMapJoin(
          ranges,
          onMatch: (m) => '${m[1]} to ${m[2]}${m[3] == null ? '' : ' percent'}',
          onNonMatch: _normalizePart,
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  String _normalizePart(String input) {
    if (input.isEmpty) return '';
    var text = input;

    text = text
        .replaceAllMapped(RegExp(r'(\d)\s*(m|cm|mm|mg|Gy)/(s|kg|mL|cm|m)\b'), (
          m,
        ) {
          const units = {
            'm': 'meter',
            'cm': 'centimeter',
            'mm': 'millimeter',
            'mg': 'milligram',
            'Gy': 'gray',
            's': 'second',
            'kg': 'kilogram',
            'mL': 'milliliter',
          };
          return '${m[1]} ${units[m[2]]}${m[2] == 'Gy' ? '' : 's'} per ${units[m[3]]}';
        })
        .replaceAllMapped(
          RegExp(r'([₀-₉]+)'),
          (m) => ' subscript ${m[0]!.codeUnits.map((c) => c - 8320).join()} ',
        )
        .replaceAllMapped(RegExp(r'(\d):(?=\d)'), (m) => '${m[1]} to ')
        .replaceAllMapped(RegExp(r'(\d)/(?=\d)'), (m) => '${m[1]} over ');
    text = text
        .replaceAllMapped(
          RegExp(r'([⁰¹²³⁴⁵⁶⁷⁸⁹]+)(?=(?:C|H|F|I|O|N|U|Co|Cs|Tc)\b)'),
          (m) {
            final mass = m[0]!
                .split('')
                .map((c) => '⁰¹²³⁴⁵⁶⁷⁸⁹'.indexOf(c))
                .join();
            return '$mass ';
          },
        )
        .replaceAll('per second²', 'per second squared')
        .replaceAll('per meter²', 'per meter squared');
    // 1. Expand units containing micro symbol BEFORE Greek μ replacement
    text = text.replaceAllMapped(
      RegExp(r'\b(\d+(?:\.\d+)?)\s*(?:μV|µV|uV)\b'),
      (m) => '${m.group(1)} microvolts',
    );
    text = text.replaceAllMapped(
      RegExp(r'\b(\d+(?:\.\d+)?)\s*(?:μm|µm|um)\b'),
      (m) => '${m.group(1)} micrometers',
    );
    text = text.replaceAllMapped(
      RegExp(r'\b(\d+(?:\.\d+)?)\s*(?:μs|µs|us)\b'),
      (m) => '${m.group(1)} microseconds',
    );

    // 2. Expand comparison, uncertainty & Greek/math symbols cleanly
    text = text
        .replaceAll('±', ' plus or minus ')
        .replaceAll('≤', ' less than or equal to ')
        .replaceAll('≥', ' greater than or equal to ')
        .replaceAll('≠', ' not equal to ')
        .replaceAll('≈', ' approximately ')
        .replaceAll(RegExp(r'\bp\s*<\s*'), 'p less than ')
        .replaceAll(RegExp(r'\bp\s*>\s*'), 'p greater than ')
        .replaceAll(RegExp(r'\bp\s*=\s*'), 'p equals ')
        .replaceAll(RegExp(r'\bn\s*=\s*'), 'n equals ');

    _greekAndMathSymbols.forEach((sym, spoken) {
      if (text.contains(sym)) {
        text = text.replaceAll(sym, spoken);
      }
    });
    text = text.replaceAll('μ', ' mu ').replaceAll('µ', ' mu ');

    // 3. Scientific notation: "1.5 × 10^-3" or "2.4e-5"
    text = text.replaceAllMapped(_sciNotationRegex, (m) {
      final coeff = m.group(1) ?? m.group(3) ?? '';
      final expRaw = (m.group(2) ?? m.group(4) ?? '')
          .replaceAll('−', '-')
          .replaceAll('–', '-');
      final spokenCoeff = _speakNumberString(coeff);
      final isNeg = expRaw.startsWith('-');
      final absExp = expRaw.replaceAll(RegExp(r'^[+-]'), '');
      final expInt = int.tryParse(absExp);
      final spokenExp = expInt != null ? integerToWords(expInt) : absExp;
      return '$spokenCoeff times ten to the ${isNeg ? 'minus ' : ''}$spokenExp';
    });

    text = text.replaceAllMapped(
      RegExp(r'(\b[A-Za-z]{1,3}|\d+)(?:\^([−+-]?\d+)|([⁻⁺]?[⁰¹²³⁴⁵⁶⁷⁸⁹]+))'),
      (m) {
        final exponent = (m[2] ?? m[3]!)
            .replaceAllMapped(
              RegExp('[⁰¹²³⁴⁵⁶⁷⁸⁹]'),
              (d) => '⁰¹²³⁴⁵⁶⁷⁸⁹'.indexOf(d[0]!).toString(),
            )
            .replaceAll(RegExp('[⁻−-]'), 'minus ')
            .replaceAll('⁺', 'plus ');
        final power = exponent == '2'
            ? 'squared'
            : exponent == '3'
            ? 'cubed'
            : 'to the power of $exponent';
        return '${m[1]} $power';
      },
    );
    // 4. Units attached to numbers
    _unitExpansions.forEach((regex, replacement) {
      text = text.replaceAllMapped(regex, (m) {
        final numPart = m.group(1) ?? '';
        return replacement.replaceFirst(r'$1', numPart);
      });
    });

    text = text.replaceAllMapped(
      RegExp(r'(\d)\s*(nm|m|s|eV|keV|MeV|GeV|Gy|mGy|Sv|mSv|T|mT)\b'),
      (m) {
        const units = {
          'nm': 'nanometers',
          'm': 'meters',
          's': 'seconds',
          'eV': 'electron volts',
          'keV': 'kilo electron volts',
          'MeV': 'mega electron volts',
          'GeV': 'giga electron volts',
          'Gy': 'gray',
          'mGy': 'milligray',
          'Sv': 'sieverts',
          'mSv': 'millisieverts',
          'T': 'tesla',
          'mT': 'millitesla',
        };
        return '${m[1]} ${units[m[2]]}';
      },
    );
    // 5. Percentages: "94.5%" -> "ninety-four point five percent"
    text = text.replaceAllMapped(_percentRegex, (m) {
      final raw = m.group(1) ?? '';
      return '${_speakNumberString(raw)} percent';
    });

    // 6. Comma-formatted numbers: "5,000" -> "five thousand"
    text = text.replaceAllMapped(_commaNumberRegex, (m) {
      final intPart = (m.group(1) ?? '').replaceAll(',', '');
      final decPart = m.group(2);
      final combined = decPart != null ? '$intPart.$decPart' : intPart;
      return _speakNumberString(combined);
    });

    // 7. Decimals: "0.001" -> "zero point zero zero one"
    text = text.replaceAllMapped(_decimalNumberRegex, (m) {
      final intPart = m.group(1) ?? '0';
      final decPart = m.group(2) ?? '0';
      return _speakNumberString('$intPart.$decPart');
    });

    // 8. Standalone integers up to 6 digits (keep 4-digit years spoken naturally)
    text = text.replaceAllMapped(_integerRegex, (m) {
      final raw = m.group(1) ?? '';
      final value = int.tryParse(raw);
      if (value == null) return raw;
      if (value >= 1900 && value <= 2099) {
        return _yearToWords(value);
      }
      return integerToWords(value);
    });

    return text;
  }

  String _speakNumberString(String raw) {
    var cleaned = raw.replaceAll(',', '').trim();
    final isNeg = cleaned.startsWith('-');
    if (isNeg) cleaned = cleaned.substring(1);

    if (cleaned.contains('.')) {
      final parts = cleaned.split('.');
      final intVal = int.tryParse(parts[0]) ?? 0;
      final intWords = integerToWords(intVal);
      final fracDigits = parts[1]
          .split('')
          .map((d) {
            final digit = int.tryParse(d);
            return digit != null ? _ones[digit] : d;
          })
          .join(' ');
      return '${isNeg ? 'minus ' : ''}$intWords point $fracDigits';
    }

    final val = int.tryParse(cleaned);
    if (val == null) return raw;
    return '${isNeg ? 'minus ' : ''}${integerToWords(val)}';
  }

  String _yearToWords(int year) {
    if (year >= 2000 && year <= 2009) {
      return integerToWords(year);
    }
    final firstTwo = year ~/ 100;
    final lastTwo = year % 100;
    if (lastTwo == 0) {
      return '${integerToWords(firstTwo)} hundred';
    }
    if (lastTwo < 10) {
      return '${integerToWords(firstTwo)} oh ${integerToWords(lastTwo)}';
    }
    return '${integerToWords(firstTwo)} ${integerToWords(lastTwo)}';
  }

  static String integerToWords(int n) {
    if (n == 0) return 'zero';
    if (n < 0) return 'minus ${integerToWords(-n)}';
    if (n < 20) return _ones[n];
    if (n < 100) {
      final t = n ~/ 10;
      final r = n % 10;
      return r == 0 ? _tens[t] : '${_tens[t]}-${_ones[r]}';
    }
    if (n < 1000) {
      final h = n ~/ 100;
      final r = n % 100;
      return r == 0
          ? '${_ones[h]} hundred'
          : '${_ones[h]} hundred ${integerToWords(r)}';
    }
    if (n < 1000000) {
      final th = n ~/ 1000;
      final r = n % 1000;
      return r == 0
          ? '${integerToWords(th)} thousand'
          : '${integerToWords(th)} thousand ${integerToWords(r)}';
    }
    if (n < 1000000000) {
      final mil = n ~/ 1000000;
      final r = n % 1000000;
      return r == 0
          ? '${integerToWords(mil)} million'
          : '${integerToWords(mil)} million ${integerToWords(r)}';
    }
    return n.toString();
  }
}
