import '../core/models/app_settings.dart';

/// Detects standalone and inline equations, strips raw LaTeX and equation
/// numbers, and adapts mathematical blocks to the selected [EquationReadingMode].
class EquationDetector {
  const EquationDetector();

  static final RegExp _equationNumberSuffix = RegExp(
    r'\s*\(\s*\d+(?:\.\d+)?[a-z]?\s*\)\s*$',
  );

  static final RegExp _latexCommandRegex = RegExp(
    r'\\(?:frac|sum|int|prod|sqrt|alpha|beta|gamma|delta|theta|lambda|sigma|omega|nabla|partial|infty|cdot|times|left|right|begin|end|mathcal|mathbb|mathbf|text)\b',
  );

  static final RegExp _mathSymbolsRegex = RegExp(
    r'[=+\-*/^∑∫∏√∞≈≠≤≥∈∉⊂⊃∪∩∇∂λσαβγδθμωπΔΣΩ×÷→←↔]',
  );

  static final RegExp _displayLatexRegex = RegExp(
    r'\$\$[\s\S]*?\$\$|\\\[[\s\S]*?\\\]',
  );

  static final RegExp _inlineLatexRegex = RegExp(r'\$[^$\n]{1,120}\$');

  static final RegExp _simpleAlgebraicRegex = RegExp(
    r'^\s*([A-Za-z])\s*=\s*([A-Za-z0-9\s+\-*/^().]{1,24})\s*$',
  );

  /// Returns true when a block/line represents a standalone display equation
  /// rather than ordinary scientific prose.
  bool isStandaloneEquation(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;

    // Explicit LaTeX display block
    if (_displayLatexRegex.hasMatch(trimmed)) return true;

    // Strip trailing equation number like "(1)" or "(2.3)"
    final hasEqNumber = _equationNumberSuffix.hasMatch(trimmed);
    final core = trimmed.replaceAll(_equationNumberSuffix, '').trim();
    if (core.isEmpty) return false;
    if (RegExp(
      r'^(?:p|n|r|CI)\s*[<>=≤≥]\s*[\d.]+[%.]?$',
      caseSensitive: false,
    ).hasMatch(core)) {
      return false;
    }
    if (RegExp(r'^[A-Za-zα-ω]\s*=\s*[\dA-Za-zα-ω²³^+*/.() -]+$')
            .hasMatch(core) &&
        !RegExp(r'[A-Za-z]{4}').hasMatch(core)) {
      return true;
    }

    // Heavy LaTeX commands in a relatively short line
    final latexMatches = _latexCommandRegex.allMatches(core).length;
    if (latexMatches >= 2 && core.length < 220) return true;

    // Short-to-medium formula containing '=' and math symbols with few regular English words
    final hasEquals =
        core.contains('=') ||
        core.contains('≈') ||
        core.contains('≤') ||
        core.contains('≥') ||
        core.contains('∝');
    if (RegExp(r'[∫∑∏]').hasMatch(core) &&
        !RegExp(r'\b[A-Za-z]{4,}\b').hasMatch(core)) {
      return true;
    }
    if (!hasEquals && latexMatches == 0) return false;

    final words = core
        .split(RegExp(r'\s+'))
        .where((w) => RegExp(r'^[a-zA-Z]{4,}$').hasMatch(w))
        .toList();
    final mathCount = _mathSymbolsRegex.allMatches(core).length;

    // Prose sentences usually have many >=4-letter words and end with a period
    if (words.length >= 6 && core.endsWith('.')) {
      return false;
    }

    if (hasEqNumber && (hasEquals || mathCount >= 2) && words.length <= 5) {
      return true;
    }

    if (core.length <= 140 && mathCount >= 2 && words.length <= 3) {
      return true;
    }

    if (_simpleAlgebraicRegex.hasMatch(core)) {
      return true;
    }

    return false;
  }

  /// Processes a standalone equation block according to the chosen mode.
  /// Returns `null` when the block should be skipped completely.
  String? processStandaloneEquation(String raw, EquationReadingMode mode) {
    final core = raw
        .replaceAll(_equationNumberSuffix, '')
        .replaceAll(r'$$', '')
        .replaceAll(r'\[', '')
        .replaceAll(r'\]', '')
        .trim();

    switch (mode) {
      case EquationReadingMode.skip:
        return null;
      case EquationReadingMode.announce:
        return 'An equation is presented here.';
      case EquationReadingMode.explain:
        final compact = core.replaceAll(RegExp(r'\s+'), '');
        if (compact == 'E=mc²' || compact == 'E=mc^2') {
          return 'Energy equals mass times the speed of light squared.';
        }
        if (compact == 'F=ma') return 'Force equals mass times acceleration.';
        final ratio = RegExp(r'^([a-zA-Z])=([a-zA-Z])/([a-zA-Z])$')
            .firstMatch(compact);
        if (ratio != null) {
          return '${ratio[1]} is the ratio of ${ratio[2]} to ${ratio[3]}.';
        }
        if (RegExp(r'^[A-Za-z]=[a-zA-Z0-9](?:[+*/×-][a-zA-Z0-9]|²|³|\^[23])?$')
            .hasMatch(compact)) {
          return _trySpeakSimpleEquation(compact);
        }
        final number = _equationNumberSuffix
            .firstMatch(raw)
            ?.group(0)
            ?.replaceAll(RegExp(r'[()\s]'), '');
        final label = number == null ? 'This equation' : 'Equation $number';
        if (RegExp(r'∑|\\sum\b').hasMatch(core)) {
          return '$label contains a sum.';
        }
        if (RegExp(r'∫|\\int\b').hasMatch(core)) {
          return '$label contains an integral.';
        }
        return number == null
            ? 'See the displayed equation in the paper.'
            : 'See equation $number in the paper.';
      case EquationReadingMode.readSimple:
        final simple = _trySpeakSimpleEquation(core);
        return simple ?? 'An equation is presented here.';
    }
  }

  /// Cleans inline raw LaTeX / heavy inline formulas inside prose paragraphs
  /// without mangling sentence meaning or inventing explanations.
  String cleanInlineEquations(String paragraph, EquationReadingMode mode) {
    var text = paragraph;

    // Remove embedded display LaTeX blocks
    text = text.replaceAllMapped(_displayLatexRegex, (m) {
      final spoken = processStandaloneEquation(m.group(0) ?? '', mode);
      return spoken != null ? ' $spoken ' : ' ';
    });

    // Handle inline $...$ LaTeX
    text = text.replaceAllMapped(_inlineLatexRegex, (m) {
      final inner = (m.group(0) ?? '').replaceAll(r'$', '').trim();
      if (inner.isEmpty) return '';
      // Preserve simple numbers/percentages inside $...$ like $94.5\%$
      final numCheck = inner.replaceAll(r'\%', '%');
      if (RegExp(r'^-?\d+(?:\.\d+)?%?$').hasMatch(numCheck)) {
        return numCheck;
      }
      if (RegExp(
        r'^(?:p|n|r|CI)\s*[<>=≤≥]\s*[\d.]+[%.]?$',
        caseSensitive: false,
      ).hasMatch(numCheck)) {
        return numCheck;
      }
      if (mode == EquationReadingMode.explain) {
        if (RegExp(r'^[A-Za-zα-ω]$').hasMatch(inner)) return inner;
        if (isStandaloneEquation(inner)) {
          return processStandaloneEquation(
            inner,
            mode,
          )!.replaceFirst(RegExp(r'\.$'), '');
        }
        return 'the expression';
      }
      if (mode == EquationReadingMode.readSimple) {
        final spoken = _trySpeakSimpleEquation(inner);
        if (spoken != null) return spoken;
      }
      if (mode == EquationReadingMode.announce) {
        return 'this expression';
      }
      // In skip mode, check if removing inline math would create a broken grammar gap
      final before = text.substring(0, m.start).trimRight();
      if (RegExp(
        r'\b(?:where|equals|is|given\s+by|as|for)\s*$',
        caseSensitive: false,
      ).hasMatch(before)) {
        return 'the expression';
      }
      return '';
    });

    // Strip any stray raw LaTeX commands left in plain extracted text
    if (_latexCommandRegex.hasMatch(text)) {
      text = text.replaceAll(_latexCommandRegex, ' ');
      text = text.replaceAll(RegExp(r'[{}]'), '');
    }

    return text
        .replaceAllMapped(RegExp(r'\s+([,.;:!?])'), (m) => m[1]!)
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
  }

  String? _trySpeakSimpleEquation(String expr) {
    if (_latexCommandRegex.hasMatch(expr)) return null;
    if (expr.length > 32) return null;
    if (!expr.contains('=')) return null;

    // Only attempt simple algebraic forms without nested brackets/matrices
    if (RegExp(r'[\[\]{}\\|∑∫∏]').hasMatch(expr)) return null;

    var spoken = expr
        .replaceAll('^2', ' squared')
        .replaceAll('²', ' squared')
        .replaceAll('^3', ' cubed')
        .replaceAll('³', ' cubed')
        .replaceAll('=', ' equals ')
        .replaceAll('+', ' plus ')
        .replaceAll('-', ' minus ')
        .replaceAll('*', ' times ')
        .replaceAll('×', ' times ')
        .replaceAll('/', ' divided by ');

    spoken = spoken.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    return spoken.isEmpty ? null : '$spoken.';
  }
}
