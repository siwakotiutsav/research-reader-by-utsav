/// Always-on deterministic bibliographic citation & noise stripper.
///
/// Strips:
/// - Bracketed numeric citations (`[1]`, `[2, 4]`, `[3–7]`, `[1-4, 9]`)
/// - Unicode superscript citation markers (`accuracy¹²`, `studies¹,²`, `model³⁻⁵`)
/// - Parenthetical author-year citations (`(Smith et al., 2020)`,
///   `(Jones & Lee, 2019; Patel, 2021)`)
/// - Inline year-only citations after author names (`Vaswani et al. (2017)`)
/// - Parenthetical figure/table pointers (`(see Fig. 2)`)
///
/// Preserves:
/// - Scientific notation, intervals (`[0, 1]`), chemical formulas (`[Na+]`),
///   units (`[m/s]`, `(Hz)`), statistical expressions (`(p < 0.001, n = 128)`),
///   and meaningful inline author names.
class CitationFilter {
  const CitationFilter();

  static final RegExp _numericBracketCitation = RegExp(
    r'\s*\[\s*(?:(?:ref\.?|refs\.?|see\s+)?\d{1,4}(?:\s*[-–—]\s*\d{1,4})?(?:\s*,\s*\d{1,4}(?:\s*[-–—]\s*\d{1,4})?)*)\s*\]',
    caseSensitive: false,
  );

  // Unicode superscript citations directly following a word or punctuation:
  // e.g. "accuracy¹²." or "studies¹,²⁻⁴"
  static final RegExp _unicodeSuperscriptCitation = RegExp(
    r'(?<=[A-Za-z.,;:!?])(?:[¹²³⁴⁵⁶⁷⁸⁹⁰]+(?:[,–—\-⁻][¹²³⁴⁵⁶⁷⁸⁹⁰]+)*)',
  );

  static final RegExp _intervalContextBefore = RegExp(
    r'(?:in|range|interval|between|from|∈|within|domain|bounds?|CI|index|indices|matrix|limits?)\s*$',
    caseSensitive: false,
  );

  static final RegExp _authorYearParenCitation = RegExp(
    r'\s*\(\s*(?:(?:see|cf\.|e\.g\.,?|i\.e\.,?|adapted\s+from)\s+)?[A-Z][A-Za-z\-\x27]+(?:\s+(?:et\s+al\.?|(?:&|and)\s+[A-Z][A-Za-z\-\x27]+))?,?\s*(?:19|20)\d{2}[a-z]?(?:\s*,\s*(?:19|20)\d{2}[a-z]?)*(?:\s*;\s*[A-Z][A-Za-z\-\x27]+(?:\s+(?:et\s+al\.?|(?:&|and)\s+[A-Z][A-Za-z\-\x27]+))?,?\s*(?:19|20)\d{2}[a-z]?)*\s*\)',
  );

  static final RegExp _yearAfterAuthorRegex = RegExp(
    r'(\b[A-Z][A-Za-z\-]+(?:\s+(?:et\s+al\.?|(?:&|and)\s+[A-Z][A-Za-z\-]+)))\s*\(\s*(?:19|20)\d{2}[a-z]?\s*\)',
  );

  static final RegExp _inlineCrossRefParen = RegExp(
    r'\s*\(\s*(?:see\s+)?(?:Fig(?:ure)?\.?|Table|Tab\.?|Eq(?:uation)?\.?)\s*\d+[A-Za-z]?(?:\s*[-–,]\s*\d+[A-Za-z]?)*\s*\)',
    caseSensitive: false,
  );

  String filter(String input) {
    if (input.trim().isEmpty) return input;
    var text = input;

    // 1. Rejoin hyphenated line breaks (`trans-\nformer` -> `transformer`) and
    //    flatten soft PDF line wraps so speech flows naturally without pauses.
    text = text.replaceAllMapped(
      RegExp(r'([A-Za-z]{2,})-\s*\r?\n\s*([a-z]{2,})'),
      (m) => '${m.group(1)}${m.group(2)}',
    );
    text = text.replaceAll(RegExp(r'\s*\r?\n\s*'), ' ');

    // 2. Remove numeric bracket citations unless preceded by math interval context
    text = text.replaceAllMapped(_numericBracketCitation, (match) {
      final before = text.substring(0, match.start);
      final raw = match.group(0) ?? '';
      if (RegExp(r'\[\s*0\s*,\s*1\s*\]').hasMatch(raw) &&
          _intervalContextBefore.hasMatch(before)) {
        return raw;
      }
      if (_intervalContextBefore.hasMatch(before) &&
              (raw.contains(',') || raw.contains('–')) ||
          (raw.startsWith('[') && RegExp(r'\b[a-zA-Z]$').hasMatch(before))) {
        return raw;
      }
      return '';
    });

    // 3. Strip Unicode superscript citation markers (preserving squared/cubed on variables like m²/cm³)
    text = text.replaceAllMapped(_unicodeSuperscriptCitation, (match) {
      final raw = match.group(0) ?? '';
      final beforeChar = match.start > 0 ? text[match.start - 1] : '';
      // Keep simple squared/cubed units like "m²", "cm³", "x²"
      if ((raw == '²' || raw == '³') &&
          RegExp(r'[A-Za-z]').hasMatch(beforeChar)) {
        final precedingWord = RegExp(r'([A-Za-z]+)$')
            .firstMatch(text.substring(0, match.start))
            ?.group(1);
        if (precedingWord != null && precedingWord.length <= 2) {
          return raw;
        }
      }
      return '';
    });

    // 4. Remove trailing year-only citation after inline author name
    text = text.replaceAllMapped(
      _yearAfterAuthorRegex,
      (m) => m.group(1) ?? '',
    );

    // 5. Remove full parenthetical author-year citations
    text = text.replaceAll(_authorYearParenCitation, '');

    // 6. Remove parenthetical figure/table pointers like "(see Fig. 3)"
    text = text.replaceAll(_inlineCrossRefParen, '');

    // 7. Repair spacing and punctuation cleanly
    text = text
        .replaceAllMapped(RegExp(r'\s+([,.;:!?])'), (m) => m[1]!)
        .replaceAllMapped(RegExp(r'([(\[])\s+'), (m) => m[1]!)
        .replaceAllMapped(RegExp(r'\s+([)\]])'), (m) => m[1]!)
        .replaceAll(RegExp(r',\s*,'), ',')
        .replaceAll(RegExp(r'\(\s*\)'), '')
        .replaceAll(RegExp(r'\[\s*\]'), '')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();

    return text;
  }
}
