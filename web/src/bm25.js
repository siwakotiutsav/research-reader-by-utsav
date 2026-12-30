/**
 * Lightweight in-memory Okapi BM25 Retriever + Grounded Q&A orchestrator
 * shared between `/web` and `/extension`.
 */

import {
  buildGroundedQaPrompt,
  NOT_SPECIFIED_REPLY,
  verifyNumericGrounding,
} from './factcheck.js';
import { splitAcademicSentences } from './sanitizer.js';

const STOPWORDS = new Set([
  'the', 'a', 'an', 'and', 'or', 'but', 'in', 'on', 'at', 'to', 'for', 'of',
  'with', 'by', 'from', 'as', 'is', 'was', 'are', 'were', 'be', 'been', 'being',
  'have', 'has', 'had', 'do', 'does', 'did', 'that', 'this', 'these', 'those',
  'it', 'its', 'which', 'what', 'who', 'how', 'why', 'when', 'where', 'can',
  'could', 'would', 'should', 'will', 'may', 'might', 'we', 'our', 'they',
  'their', 'about', 'into', 'over', 'after', 'before', 'between', 'than', 'not',
]);

export function tokenizeForBm25(text) {
  return String(text || '')
    .toLowerCase()
    .replace(/[^a-z0-9%\-.]+/g, ' ')
    .split(/\s+/)
    .map((t) => t.replace(/^\.+|\.+$/g, ''))
    .filter((t) => t.length >= 2 && !STOPWORDS.has(t));
}

export class LocalBm25Index {
  constructor({ k1 = 1.5, b = 0.75 } = {}) {
    this.k1 = k1;
    this.b = b;
    this.chunks = [];
    this.termFreqs = [];
    this.docLengths = [];
    this.docFreq = new Map();
    this.avgDocLen = 0;
  }

  get chunkCount() {
    return this.chunks.length;
  }

  indexChunks(chunks = []) {
    this.chunks = [];
    this.termFreqs = [];
    this.docLengths = [];
    this.docFreq = new Map();
    let totalLen = 0;

    for (let i = 0; i < chunks.length; i++) {
      const c = chunks[i];
      const text = c.displayText || c.text || '';
      if (text.trim().length < 15) continue;
      const tokens = tokenizeForBm25(text);
      if (tokens.length === 0) continue;

      const tf = new Map();
      for (const t of tokens) tf.set(t, (tf.get(t) || 0) + 1);
      for (const t of tf.keys()) this.docFreq.set(t, (this.docFreq.get(t) || 0) + 1);

      this.chunks.push({
        chunkId: c.id ?? i,
        text,
        pageIndex: c.pageNumber ?? c.pageIndex ?? 1,
        sectionTitle: c.sectionTitle || '',
        rects: c.rects || [],
      });
      this.termFreqs.push(tf);
      this.docLengths.push(tokens.length);
      totalLen += tokens.length;
    }

    this.avgDocLen = this.chunks.length > 0 ? totalLen / this.chunks.length : 0;
  }

  search(query, topK = 4) {
    if (this.chunks.length === 0) return [];
    const qTokens = [...new Set(tokenizeForBm25(query))];
    if (qTokens.length === 0) return [];

    const n = this.chunks.length;
    const scored = [];
    for (let i = 0; i < n; i++) {
      const tf = this.termFreqs[i];
      const dl = this.docLengths[i];
      let score = 0;
      for (const term of qTokens) {
        const f = tf.get(term) || 0;
        if (f === 0) continue;
        const df = this.docFreq.get(term) || 0;
        const idf = Math.log((n - df + 0.5) / (df + 0.5) + 1.0);
        const denom = f + this.k1 * (1 - this.b + this.b * (dl / Math.max(1, this.avgDocLen)));
        score += idf * ((f * (this.k1 + 1)) / denom);
      }
      if (score > 0) scored.push({ chunk: this.chunks[i], score });
    }

    scored.sort((a, b) => b.score - a.score);
    return scored.slice(0, Math.min(5, Math.max(1, topK)));
  }
}

export async function askGroundedQuestion({
  question,
  index,
  generate = null,
  providerName = 'Local Extractive Retriever',
  strictFactCheck = true,
  topK = 4,
  onSentence = null,
}) {
  const cleanQ = String(question || '').trim();
  const hits = index.search(cleanQ, topK);
  if (!cleanQ || hits.length === 0) {
    if (onSentence) onSentence(NOT_SPECIFIED_REPLY);
    return {
      question: cleanQ,
      answer: NOT_SPECIFIED_REPLY,
      sentences: [NOT_SPECIFIED_REPLY],
      citations: [],
      isVerified: true,
      unverifiedNumbers: [],
      providerUsed: 'Deterministic Retriever',
      fellBackToSource: true,
    };
  }

  const sourceText = hits
    .map(
      (h) =>
        `[Page ${h.chunk.pageIndex}${h.chunk.sectionTitle ? ` · ${h.chunk.sectionTitle}` : ''}] ${h.chunk.text}`
    )
    .join('\n\n');

  const citations = hits.map((h) => ({
    chunkId: h.chunk.chunkId,
    pageIndex: h.chunk.pageIndex,
    sectionTitle: h.chunk.sectionTitle,
    rects: h.chunk.rects,
    label: h.chunk.sectionTitle
      ? `Page ${h.chunk.pageIndex} · ${h.chunk.sectionTitle}`
      : `Page ${h.chunk.pageIndex}`,
  }));

  // Extractive fallback picks top 2 overlapping sentences directly from <source>
  const qTerms = new Set(tokenizeForBm25(cleanQ));
  const candSents = [];
  for (const h of hits) {
    for (const s of splitAcademicSentences(h.chunk.text)) {
      const overlap = tokenizeForBm25(s).filter((t) => qTerms.has(t)).length;
      candSents.push({ text: s, score: overlap + h.score * 0.1 });
    }
  }
  candSents.sort((a, b) => b.score - a.score);
  const extractiveFallback =
    candSents.slice(0, 2).map((x) => x.text).join(' ') || NOT_SPECIFIED_REPLY;

  let candidate = '';
  let usedProvider = 'Deterministic Retriever';
  if (generate) {
    try {
      const prompt = buildGroundedQaPrompt(cleanQ, sourceText);
      const raw = await generate({ prompt, temperature: 0.0 });
      if (raw && String(raw).trim()) {
        candidate = String(raw).trim();
        usedProvider = providerName;
      }
    } catch {
      // fall through cleanly to extractive fallback
    }
  }

  const checked = candidate
    ? verifyNumericGrounding({
        candidate,
        source: sourceText,
        fallbackText: extractiveFallback,
        strict: strictFactCheck,
      })
    : {
        isValid: true,
        verifiedText: extractiveFallback,
        unverifiedNumbers: [],
        fellBackToSource: true,
      };

  const sentences = splitAcademicSentences(checked.verifiedText);
  if (onSentence) {
    for (const s of sentences) onSentence(s);
  }

  return {
    question: cleanQ,
    answer: checked.verifiedText,
    sentences,
    citations,
    isVerified: checked.isValid,
    unverifiedNumbers: checked.unverifiedNumbers,
    providerUsed: usedProvider,
    fellBackToSource: checked.fellBackToSource,
  };
}
