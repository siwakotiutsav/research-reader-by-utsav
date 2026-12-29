/// Conservative, grammar-preserving bibliographic citation filter.
///
/// Removes numeric citation markers (`[12]`, `[12, 15, 18]`, `[1-4]`, `[3–7, 9]`)
/// and parenthetical author-year citations (`(Smith et al., 2021)`,
/// `(Vaswani et al., 2017; Brown et al., 2020)`) while carefully preserving:
/// - Scientific notation, intervals (`[0, 1]`), chemical formulas (`[Na+]`),
///   units (`[m/s]`, `(Hz)`), statistical values (`(p < 0.001)`, `(n = 128)`).
/// - Meaningful in-sentence author names (`Vaswani et al. demonstrated...`).
class CitationFilter {
  const CitationFilter();

  // Numeric bracket citations: [12], [1, 2, 5], [1-4], [1–4, 7-9], [Ref. 3]
  // Note: deliberately avoids decimals like [0.5, 1.0] or unit brackets like [m/s].
  static final RegExp _numericBracketCitation = RegExp(
    r'\s*\[\s*(?:(?:ref\.?|refs\.?|see\s+)?\d{1,4}(?:\s*[-–—]\s*\d{1,4})?(?:\s*,\s*\d{1,4}(?:\s*[-–—]\s*\d{1,4})?)*)\s*\]',
    caseSensitive: false,
  );

  // Guard against mathematical intervals like [0, 1] or [0, 100] when preceded by
  // interval-related words ("in", "range", "interval", "between", "from", "∈").
  static final RegExp _intervalContextBefore = RegExp(
    r'(?:in|range|interval|between|from|∈|within|domain)\s*$',
    caseSensitive: false,
  );

  // Parenthetical author-year citations:
  // (Smith, 2020), (Smith et al., 2021), (Smith & Jones, 2019; Lee et al., 2022),
  // (e.g., Doe et al., 2020a, 2020b)
  static final RegExp _authorYearParenCitation = RegExp(
    r'\s*\(\s*(?:(?:see|cf\.|e\.g\.,?|i\.e\.,?|adapted\s+from)\s+)?[A-Z][A-Za-z\-\x27]+(?:\s+(?:et\s+al\.?|(?:&|and)\s+[A-Z][A-Za-z\-\x27]+))?,?\s*(?:19|20)\d{2}[a-z]?(?:\s*,\s*(?:19|20)\d{2}[a-z]?)*(?:\s*;\s*[A-Z][A-Za-z\-\x27]+(?:\s+(?:et\s+al\.?|(?:&|and)\s+[A-Z][A-Za-z\-\x27]+))?,?\s*(?:19|20)\d{2}[a-z]?)*\s*\)',
  );

  // Year-only parenthetical directly after a capitalized author reference:
  // "Vaswani et al. (2017) proposed" -> "Vaswani et al. proposed"
  static final RegExp _yearAfterAuthorRegex = RegExp(
    r'(\b[A-Z][A-Za-z\-]+(?:\s+(?:et\s+al\.?|(?:&|and)\s+[A-Z][A-Za-z\-]+)))\s*\(\s*(?:19|20)\d{2}[a-z]?\s*\)',
  );

  // Parenthetical figure/table cross-reference interruptions like (see Fig. 2) or (Table 1)
  static final RegExp _inlineCrossRefParen = RegExp(
    r'\s*\(\s*(?:see\s+)?(?:Fig(?:ure)?\.?|Table|Tab\.?|Eq(?:uation)?\.?)\s*\d+[A-Za-z]?(?:\s*[-–,]\s*\d+[A-Za-z]?)*\s*\)',
    caseSensitive: false,
  );

  String filter(String input) {
    if (input.trim().isEmpty) return input;
    var text = input;

    // 1. Remove numeric bracket citations unless preceded by math interval context
    text = text.replaceAllMapped(_numericBracketCitation, (match) {
      final before = text.substring(0, match.start);
      final raw = match.group(0) ?? '';
      // If it looks like a 2-element interval [0, 1] after "in"/"range"/"interval", preserve it
      if (RegExp(r'\[\s*0\s*,\s*1\s*\]').hasMatch(raw) &&
          _intervalContextBefore.hasMatch(before)) {
        return raw;
      }
      if (_intervalContextBefore.hasMatch(before) && raw.contains(',')) {
        return raw;
      }
      return '';
    });

    // 2. Remove trailing year-only citation after inline author name while keeping author name
    text = text.replaceAllMapped(
      _yearAfterAuthorRegex,
      (m) => m.group(1) ?? '',
    );

    // 3. Remove full parenthetical author-year citations
    text = text.replaceAll(_authorYearParenCitation, '');

    // 4. Remove parenthetical figure/table pointers like "(Fig. 3)" that break spoken flow
    text = text.replaceAll(_inlineCrossRefParen, '');

    // 5. Repair spacing and punctuation cleanly
    text = text
        .replaceAll(RegExp(r'\s+([,.;:!?])'), r'$1')
        .replaceAll(RegExp(r'([(\[])\s+'), r'$1')
        .replaceAll(RegExp(r'\s+([)\]])'), r'$1')
        .replaceAll(RegExp(r',\s*,'), ',')
        .replaceAll(RegExp(r'\(\s*\)'), '')
        .replaceAll(RegExp(r'\[\s*\]'), '')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();

    return text;
  }
}
