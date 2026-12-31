import '../core/models/reading_rules.dart';
import '../reading_engine/sentence_splitter.dart';

class NumericVerificationResult {
  const NumericVerificationResult({
    required this.isValid,
    required this.verifiedText,
    required this.unverifiedNumbers,
    required this.fellBackToSource,
    this.flaggedSentences = const [],
  });

  final bool isValid;
  final String verifiedText;
  final List<String> unverifiedNumbers;
  final bool fellBackToSource;
  final List<String> flaggedSentences;
}

/// Deterministic Anti-Hallucination Guardrail shared across Summary, Podcast,
/// and Grounded Q&A modes.
///
/// Wraps retrieved/section text in `<source>...</source>` delimiters, builds
/// strict low-temperature prompts (`0.0` for Summary & Q&A, `0.1` for Podcast),
/// and verifies every number, percentage, and key numeric value in the AI's
/// output against `<source>`. Any unverified number is rejected so nothing
/// fabricated is ever spoken aloud.
class NumericVerifier {
  const NumericVerifier();

  static const String notSpecifiedReply = 'The source does not specify that.';

  static String wrapSource(String source) =>
      '<source>\n${source.trim()}\n</source>';

  static String buildGroundedQaPrompt({
    required String question,
    required String source,
  }) {
    return '''
Answer in 2-4 concise spoken sentences using ONLY facts and numbers explicitly present in <source>. Do not add outside knowledge, do not invent or round numbers. If the source does not answer the question, say: 'The source does not specify that.'

${wrapSource(source)}

Question: ${question.trim()}
Answer:''';
  }

  static String buildSectionSummaryPrompt({
    required String sectionName,
    required String source,
    required String sentenceBudget,
    required String focusHint,
  }) {
    return '''
Summarize the $sectionName section in $sentenceBudget concise spoken sentences ($focusHint) using ONLY facts and numbers explicitly present in <source>. Do not add outside knowledge, do not invent or round numbers. Output ONLY spoken prose with no markdown or preamble.

${wrapSource(source)}

Summary:''';
  }

  static String buildPodcastParagraphPrompt({
    required String source,
    required PodcastHostMode hostMode,
    required PodcastTone tone,
  }) {
    final toneDesc = switch (tone) {
      PodcastTone.concise => 'crisp, tight, and direct',
      PodcastTone.conversational => 'warm, clear, and conversational',
      PodcastTone.deepDive => 'thoughtful, explanatory, and analytical',
    };
    final hostDesc = hostMode == PodcastHostMode.twoHost
        ? 'Write as a short dialogue between "Alex:" and "Sam:" alternating turns.'
        : 'Write as a single warm host with no speaker labels.';
    return '''
You are a warm, clear science podcast host explaining this paper to a smart listener ($toneDesc). $hostDesc
Rewrite the <source> section into engaging, conversational spoken prose in your own words. NEVER copy raw numbers, table data, citations, figure tags, parentheses, URLs, or mathematical symbols. Do NOT read the text verbatim—summarize the ideas clearly and accurately using ONLY facts present in <source>.

${wrapSource(source)}

Script:''';
  }

  static final RegExp _numberRe = RegExp(
    r'(?<![A-Za-z_])([+-]?\d{1,3}(?:,\d{3})*(?:\.\d+)?|[+-]?\d+(?:\.\d+)?)(\s*%|(?:\s*percent))?(?![A-Za-z_])',
    caseSensitive: false,
  );

  /// Extracts normalized numeric tokens from text (`7–10%` -> `{'7', '10', '10%'}`,
  /// `1,250` -> `{'1250'}`, `94.5 percent` -> `{'94.5%'}`).
  Set<String> extractNumbers(String text) {
    final out = <String>{};
    if (text.isEmpty) return out;
    // Normalize spoken "X to Y percent" so source "7–10%" matches spoken "7 to 10 percent"
    for (final m in _numberRe.allMatches(text)) {
      final rawNum = (m.group(1) ?? '').replaceAll(',', '').trim();
      if (rawNum.isEmpty) continue;
      final normalized = _normalizeNumericString(rawNum);
      final pctRaw = m.group(2);
      if (pctRaw != null && pctRaw.trim().isNotEmpty) {
        out.add('$normalized%');
      }
      out.add(normalized);
    }
    return out;
  }

  String _normalizeNumericString(String raw) {
    final strippedPlus = raw.startsWith('+') ? raw.substring(1) : raw;
    if (strippedPlus.contains('.')) {
      final val = double.tryParse(strippedPlus);
      if (val != null) {
        var s = strippedPlus.replaceFirst(RegExp(r'0+$'), '');
        if (s.endsWith('.')) s = s.substring(0, s.length - 1);
        return s;
      }
    }
    return strippedPlus;
  }

  /// Checks whether every numeric token in [candidate] is grounded in [source].
  ///
  /// When unverified numbers are detected:
  /// - Any sentence containing a fabricated number is stripped.
  /// - If no verified sentences remain, falls back cleanly to [fallbackText]
  ///   (e.g., original cleaned source sentence or `The source does not specify that.`).
  NumericVerificationResult verify({
    required String candidate,
    required String source,
    required String fallbackText,
    bool strict = true,
  }) {
    final trimmed = candidate.trim();
    if (trimmed.isEmpty) {
      return NumericVerificationResult(
        isValid: false,
        verifiedText: fallbackText,
        unverifiedNumbers: const [],
        fellBackToSource: true,
      );
    }
    if (!strict) {
      return NumericVerificationResult(
        isValid: true,
        verifiedText: trimmed,
        unverifiedNumbers: const [],
        fellBackToSource: false,
      );
    }

    final sourceNums = extractNumbers(source);
    // Also tolerate range-percentage equivalence: "7–10%" grants both "7%" and "10%"
    for (final m in RegExp(
      r'(\d+(?:\.\d+)?)\s*(?:[-–—−]|to)\s*(\d+(?:\.\d+)?)\s*(?:%|percent)',
      caseSensitive: false,
    ).allMatches(source)) {
      sourceNums.add('${_normalizeNumericString(m.group(1)!)}%');
      sourceNums.add('${_normalizeNumericString(m.group(2)!)}%');
    }

    final splitter = const SentenceSplitter();
    final sentences = splitter.split(trimmed);
    final goodSentences = <String>[];
    final flagged = <String>[];
    final allBadNumbers = <String>{};

    for (final sent in sentences) {
      final sentNums = extractNumbers(sent);
      final bad = <String>[];
      for (final n in sentNums) {
        if (!sourceNums.contains(n)) {
          // If candidate emitted "10%" and source had bare "10" right before "%", already in sourceNums.
          // If candidate emitted bare "10" and source had "10%", "10" is also in sourceNums.
          bad.add(n);
        }
      }
      if (bad.isEmpty) {
        goodSentences.add(sent);
      } else {
        flagged.add(sent);
        allBadNumbers.addAll(bad);
      }
    }

    if (allBadNumbers.isEmpty) {
      return NumericVerificationResult(
        isValid: true,
        verifiedText: trimmed,
        unverifiedNumbers: const [],
        fellBackToSource: false,
      );
    }

    if (goodSentences.isNotEmpty) {
      return NumericVerificationResult(
        isValid: false,
        verifiedText: goodSentences.join(' '),
        unverifiedNumbers: allBadNumbers.toList(),
        fellBackToSource: false,
        flaggedSentences: flagged,
      );
    }

    return NumericVerificationResult(
      isValid: false,
      verifiedText: fallbackText,
      unverifiedNumbers: allBadNumbers.toList(),
      fellBackToSource: true,
      flaggedSentences: flagged,
    );
  }
}
