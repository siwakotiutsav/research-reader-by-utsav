import 'dart:math' as math;

import '../core/models/parsed_document.dart';
import '../core/utils/cancellation_token.dart';
import '../reading_engine/sentence_splitter.dart';
import 'numeric_verifier.dart';

class RagChunk {
  const RagChunk({
    required this.chunkId,
    required this.text,
    required this.pageIndex,
    required this.sectionTitle,
    this.rects = const [],
  });

  final int chunkId;
  final String text;
  final int pageIndex;
  final String sectionTitle;
  final List<PageHighlightRect> rects;
}

class RagScoredChunk {
  const RagScoredChunk({required this.chunk, required this.score});

  final RagChunk chunk;
  final double score;
}

class CitationRef {
  const CitationRef({
    required this.chunkId,
    required this.pageIndex,
    required this.sectionTitle,
    required this.rects,
    required this.snippet,
  });

  final int chunkId;
  final int pageIndex;
  final String sectionTitle;
  final List<PageHighlightRect> rects;
  final String snippet;

  String get chipLabel => sectionTitle.trim().isNotEmpty
      ? 'Page $pageIndex · $sectionTitle'
      : 'Page $pageIndex';
}

class QaAnswer {
  const QaAnswer({
    required this.question,
    required this.answer,
    required this.sentences,
    required this.citations,
    required this.isVerified,
    required this.unverifiedNumbers,
    required this.providerUsed,
    this.fellBackToSource = false,
  });

  final String question;
  final String answer;
  final List<String> sentences;
  final List<CitationRef> citations;
  final bool isVerified;
  final List<String> unverifiedNumbers;
  final String providerUsed;
  final bool fellBackToSource;
}

/// Lightweight in-memory Okapi BM25 retriever (zero server, zero vector DB).
/// Indexes document chunks with `(chunkId, text, pageIndex, bboxes)` on import.
class LocalBm25Index {
  LocalBm25Index({this.k1 = 1.5, this.b = 0.75});

  final double k1;
  final double b;

  final List<RagChunk> _chunks = [];
  final List<Map<String, int>> _termFreqs = [];
  final List<int> _docLengths = [];
  final Map<String, int> _docFreq = {};
  double _avgDocLen = 0;

  static const Set<String> _stopwords = {
    'the',
    'a',
    'an',
    'and',
    'or',
    'but',
    'in',
    'on',
    'at',
    'to',
    'for',
    'of',
    'with',
    'by',
    'from',
    'as',
    'is',
    'was',
    'are',
    'were',
    'be',
    'been',
    'being',
    'have',
    'has',
    'had',
    'do',
    'does',
    'did',
    'that',
    'this',
    'these',
    'those',
    'it',
    'its',
    'which',
    'what',
    'who',
    'whom',
    'how',
    'why',
    'when',
    'where',
    'can',
    'could',
    'would',
    'should',
    'will',
    'shall',
    'may',
    'might',
    'we',
    'our',
    'they',
    'their',
    'about',
    'into',
    'over',
    'after',
    'before',
    'between',
    'than',
    'then',
    'so',
    'not',
    'no',
  };

  int get chunkCount => _chunks.length;
  List<RagChunk> get chunks => List.unmodifiable(_chunks);

  void clear() {
    _chunks.clear();
    _termFreqs.clear();
    _docLengths.clear();
    _docFreq.clear();
    _avgDocLen = 0;
  }

  void indexDocument(ParsedDocument document) {
    final chunks = <RagChunk>[];
    var id = 0;
    for (final block in document.blocks) {
      if (block.muted) continue;
      if (block.type == DocumentBlockType.runningHeader ||
          block.type == DocumentBlockType.runningFooter ||
          block.type == DocumentBlockType.pageNumber ||
          block.type == DocumentBlockType.authorsMetadata ||
          block.type == DocumentBlockType.publisherNotice ||
          block.type == DocumentBlockType.referenceEntry ||
          block.type == DocumentBlockType.referencesHeading) {
        continue;
      }
      final txt = block.effectiveText.trim();
      if (txt.length < 15) continue;
      final rects = block.lineRects.isNotEmpty
          ? block.lineRects
                .map(
                  (lr) => PageHighlightRect(
                    pageNumber: lr.pageNumber,
                    bounds: lr.bounds,
                  ),
                )
                .toList()
          : (block.bounds != null
                ? [
                    PageHighlightRect(
                      pageNumber: block.pageNumber,
                      bounds: block.bounds!,
                    ),
                  ]
                : const <PageHighlightRect>[]);
      chunks.add(
        RagChunk(
          chunkId: id++,
          text: txt,
          pageIndex: block.pageNumber,
          sectionTitle: block.sectionTitle ?? '',
          rects: rects,
        ),
      );
    }
    indexChunks(chunks);
  }

  void indexChunks(List<RagChunk> items) {
    clear();
    var totalLen = 0;
    for (final chunk in items) {
      final tokens = tokenize(chunk.text);
      if (tokens.isEmpty) continue;
      _chunks.add(chunk);
      final tf = <String, int>{};
      for (final tok in tokens) {
        tf[tok] = (tf[tok] ?? 0) + 1;
      }
      _termFreqs.add(tf);
      _docLengths.add(tokens.length);
      totalLen += tokens.length;
      for (final term in tf.keys) {
        _docFreq[term] = (_docFreq[term] ?? 0) + 1;
      }
    }
    _avgDocLen = _chunks.isEmpty ? 0 : totalLen / _chunks.length;
  }

  static List<String> tokenize(String text) {
    return text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9%\-.]+'), ' ')
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll(RegExp(r'^\.+|\.+$'), ''))
        .where((t) => t.length >= 2 && !_stopwords.contains(t))
        .toList();
  }

  List<RagScoredChunk> search(String query, {int topK = 4}) {
    if (_chunks.isEmpty || query.trim().isEmpty) return const [];
    final qTokens = tokenize(query);
    if (qTokens.isEmpty) return const [];
    final n = _chunks.length;
    final scored = <RagScoredChunk>[];

    for (var i = 0; i < n; i++) {
      final tf = _termFreqs[i];
      final dl = _docLengths[i];
      var score = 0.0;
      for (final term in qTokens.toSet()) {
        final f = tf[term] ?? 0;
        if (f == 0) continue;
        final df = _docFreq[term] ?? 0;
        final idf = math.log(((n - df + 0.5) / (df + 0.5)) + 1.0);
        final denom = f + k1 * (1.0 - b + b * (dl / math.max(1.0, _avgDocLen)));
        score += idf * ((f * (k1 + 1.0)) / denom);
      }
      if (score > 0) {
        scored.add(RagScoredChunk(chunk: _chunks[i], score: score));
      }
    }

    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(topK.clamp(1, 5)).toList();
  }
}

typedef GroundedGenerateFn = Future<String?> Function({
  required String prompt,
  required double temperature,
  CancellationToken? cancelToken,
});

/// Grounded Q&A orchestrator:
/// Ask -> BM25 Retrieve (top 3–5 chunks) -> Strict `<source>` Prompt (`temp 0.0`)
/// -> Deterministic Numeric Verifier -> Stream finished sentences to Kokoro!
class GroundedQaService {
  GroundedQaService({
    this.verifier = const NumericVerifier(),
    this.splitter = const SentenceSplitter(),
  });

  final NumericVerifier verifier;
  final SentenceSplitter splitter;

  Future<QaAnswer> ask({
    required String question,
    required LocalBm25Index index,
    GroundedGenerateFn? generate,
    String providerName = 'Local Extractive Retriever',
    bool strictFactCheck = true,
    int topK = 4,
    CancellationToken? cancelToken,
    void Function(String sentence)? onSentence,
  }) async {
    final cleanQ = question.trim();
    if (cleanQ.isEmpty) {
      return const QaAnswer(
        question: '',
        answer: NumericVerifier.notSpecifiedReply,
        sentences: [NumericVerifier.notSpecifiedReply],
        citations: [],
        isVerified: true,
        unverifiedNumbers: [],
        providerUsed: 'Deterministic Retriever',
      );
    }

    final hits = index.search(cleanQ, topK: topK);
    if (hits.isEmpty) {
      onSentence?.call(NumericVerifier.notSpecifiedReply);
      return QaAnswer(
        question: cleanQ,
        answer: NumericVerifier.notSpecifiedReply,
        sentences: const [NumericVerifier.notSpecifiedReply],
        citations: const [],
        isVerified: true,
        unverifiedNumbers: const [],
        providerUsed: 'Deterministic Retriever',
      );
    }

    final sourceText = hits
        .map(
          (h) =>
              '[Page ${h.chunk.pageIndex}${h.chunk.sectionTitle.isNotEmpty ? ' · ${h.chunk.sectionTitle}' : ''}] ${h.chunk.text}',
        )
        .join('\n\n');

    final citations = hits
        .map(
          (h) => CitationRef(
            chunkId: h.chunk.chunkId,
            pageIndex: h.chunk.pageIndex,
            sectionTitle: h.chunk.sectionTitle,
            rects: h.chunk.rects,
            snippet: h.chunk.text.length > 160
                ? '${h.chunk.text.substring(0, 157)}...'
                : h.chunk.text,
          ),
        )
        .toList();

    final extractiveFallback = _buildExtractiveFallback(cleanQ, hits);
    String candidate = '';
    String usedProvider = 'Deterministic Retriever';

    if (generate != null && cancelToken?.isCancelled != true) {
      final prompt = NumericVerifier.buildGroundedQaPrompt(
        question: cleanQ,
        source: sourceText,
      );
      try {
        final raw = await generate(
          prompt: prompt,
          temperature: 0.0,
          cancelToken: cancelToken,
        );
        if (raw != null && raw.trim().isNotEmpty) {
          candidate = raw.trim();
          usedProvider = providerName;
        }
      } catch (_) {}
    }

    final NumericVerificationResult checked;
    if (candidate.isEmpty) {
      checked = NumericVerificationResult(
        isValid: true,
        verifiedText: extractiveFallback,
        unverifiedNumbers: const [],
        fellBackToSource: true,
      );
    } else {
      checked = verifier.verify(
        candidate: candidate,
        source: sourceText,
        fallbackText: extractiveFallback,
        strict: strictFactCheck,
      );
    }

    final sentences = splitter.split(checked.verifiedText);
    for (final s in sentences) {
      if (cancelToken?.isCancelled == true) break;
      onSentence?.call(s);
    }

    return QaAnswer(
      question: cleanQ,
      answer: checked.verifiedText,
      sentences: sentences,
      citations: citations,
      isVerified: checked.isValid,
      unverifiedNumbers: checked.unverifiedNumbers,
      providerUsed: usedProvider,
      fellBackToSource: checked.fellBackToSource,
    );
  }

  String _buildExtractiveFallback(String question, List<RagScoredChunk> hits) {
    final qTerms = LocalBm25Index.tokenize(question).toSet();
    final ranked = <({String text, double score})>[];
    for (final hit in hits) {
      for (final sent in splitter.split(hit.chunk.text)) {
        final sTerms = LocalBm25Index.tokenize(sent).toSet();
        final overlap = qTerms.intersection(sTerms).length;
        ranked.add((text: sent, score: overlap + hit.score * 0.1));
      }
    }
    ranked.sort((a, b) => b.score.compareTo(a.score));
    final best = ranked.take(2).map((e) => e.text).toList();
    if (best.isEmpty) return NumericVerifier.notSpecifiedReply;
    return best.join(' ');
  }
}
