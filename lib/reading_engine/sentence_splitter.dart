/// Academic abbreviation-aware sentence splitter for fluent, continuous
/// sentence-by-sentence TTS playback.
///
/// Prevents false sentence breaks on abbreviations such as `Fig.`, `Figs.`,
/// `Eq.`, `Eqs.`, `et al.`, `vs.`, `e.g.`, `i.e.`, `Dr.`, `Prof.`, `Sec.`,
/// `Tab.`, `Ref.`, `Vol.`, `No.`, `approx.`, `etc.`, `cf.`, single-letter
/// author initials (`J. Smith`), and decimal numbers (`94.5%`, `0.001`).
class SentenceSplitter {
  const SentenceSplitter();

  static const Set<String> _protectedAbbreviations = {
    'fig',
    'figs',
    'eq',
    'eqs',
    'al',
    'vs',
    'e.g',
    'i.e',
    'dr',
    'prof',
    'mr',
    'mrs',
    'ms',
    'no',
    'vol',
    'sec',
    'secs',
    'tab',
    'tabs',
    'ref',
    'refs',
    'approx',
    'etc',
    'cf',
    'p',
    'pp',
    'ch',
    'st',
    'inc',
    'ltd',
    'dept',
    'univ',
    'jan',
    'feb',
    'mar',
    'apr',
    'aug',
    'sep',
    'sept',
    'oct',
    'nov',
    'dec',
  };

  List<String> split(String text) {
    final normalized = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) return const [];

    final sentences = <String>[];
    var start = 0;

    for (var i = 0; i < normalized.length; i++) {
      final ch = normalized[i];
      if (ch != '.' && ch != '!' && ch != '?') continue;

      // Consume consecutive terminal punctuation or closing quotes/brackets
      var end = i;
      while (end + 1 < normalized.length &&
          (normalized[end + 1] == '.' ||
              normalized[end + 1] == '!' ||
              normalized[end + 1] == '?' ||
              normalized[end + 1] == '"' ||
              normalized[end + 1] == '”' ||
              normalized[end + 1] == '\'' ||
              normalized[end + 1] == ')')) {
        end++;
      }

      // Must be end-of-string or followed by whitespace
      final atEnd = end + 1 >= normalized.length;
      if (!atEnd && normalized[end + 1] != ' ') {
        continue;
      }

      if (ch == '.' && !atEnd) {
        // Guard 1: Decimal number (e.g., 94.5 or 0.001)
        if (i > 0 &&
            _isDigit(normalized[i - 1]) &&
            i + 1 < normalized.length &&
            _isDigit(normalized[i + 1])) {
          continue;
        }

        // Guard 2: Multi-dot abbreviations like e.g. or i.e.
        final prefixSlice = normalized.substring(start, i);
        final lastTokenMatch = RegExp(r'([A-Za-z]+(?:\.[A-Za-z]+)*)$')
            .firstMatch(prefixSlice);
        if (lastTokenMatch != null) {
          final token = lastTokenMatch.group(1)!.toLowerCase();
          if (_protectedAbbreviations.contains(token)) {
            continue;
          }
          // Guard 3: Single uppercase initial (e.g., "J. Smith" or "A. B. Chen")
          if (token.length == 1 &&
              RegExp(r'^[A-Z]$').hasMatch(lastTokenMatch.group(1)!)) {
            // Check if next non-space word starts with uppercase (surname/initial)
            final afterSpace = normalized.substring(end + 1).trimLeft();
            if (afterSpace.isNotEmpty &&
                RegExp(r'^[A-Z]').hasMatch(afterSpace)) {
              continue;
            }
          }
        }

        // Guard 4: Look ahead — if next non-space character is lowercase (and not quote),
        // it is likely an abbreviation continuation (e.g., "et al. proposed")
        final rest = normalized.substring(end + 1).trimLeft();
        if (rest.isNotEmpty && RegExp(r'^[a-z]').hasMatch(rest)) {
          continue;
        }
      }

      final candidate = normalized.substring(start, end + 1).trim();
      if (candidate.isNotEmpty) {
        sentences.add(candidate);
      }
      start = end + 1;
      while (start < normalized.length && normalized[start] == ' ') {
        start++;
      }
      i = end;
    }

    if (start < normalized.length) {
      final tail = normalized.substring(start).trim();
      if (tail.isNotEmpty) {
        sentences.add(tail);
      }
    }

    return sentences.isEmpty ? [normalized] : sentences;
  }

  bool _isDigit(String c) {
    final code = c.codeUnitAt(0);
    return code >= 48 && code <= 57;
  }
}
