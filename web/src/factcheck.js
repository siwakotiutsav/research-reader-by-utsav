/**
 * Deterministic Anti-Hallucination Numeric & Unit Verifier shared across
 * `/web` and `/extension` (Summary Mode, Podcast Mode, and Grounded Q&A Mode).
 */

import { splitAcademicSentences } from './sanitizer.js';

export const NOT_SPECIFIED_REPLY = 'The source does not specify that.';

export function wrapSource(source) {
  return `<source>\n${String(source || '').trim()}\n</source>`;
}

export function buildGroundedQaPrompt(question, source) {
  return [
    "Answer in 2-4 concise spoken sentences using ONLY facts and numbers explicitly present in <source>. Do not add outside knowledge, do not invent or round numbers. If the source does not answer the question, say: 'The source does not specify that.'",
    '',
    wrapSource(source),
    '',
    `Question: ${String(question || '').trim()}`,
    'Answer:',
  ].join('\n');
}

export function buildSectionSummaryPrompt(sectionName, source, sentenceBudget = '2-3', focusHint = 'key points') {
  return [
    `Summarize the ${sectionName} section in ${sentenceBudget} concise spoken sentences (${focusHint}) using ONLY facts and numbers explicitly present in <source>. Do not add outside knowledge, do not invent or round numbers. Output ONLY spoken prose with no markdown or preamble.`,
    '',
    wrapSource(source),
    '',
    'Summary:',
  ].join('\n');
}

export function buildPodcastParagraphPrompt(source, { hostMode = 'singleHost', tone = 'conversational' } = {}) {
  const toneDesc =
    tone === 'concise'
      ? 'crisp, tight, and direct'
      : tone === 'deepDive'
        ? 'thoughtful, explanatory, and analytical'
        : 'warm, clear, and conversational';
  const hostDesc =
    hostMode === 'twoHost'
      ? 'Write as a short dialogue between "Alex:" and "Sam:" alternating turns.'
      : 'Write as a single warm host with no speaker labels.';
  return [
    `You are a warm, clear science podcast host explaining this paper to a smart listener (${toneDesc}). ${hostDesc}`,
    'Rewrite the <source> section into engaging, conversational spoken prose in your own words. NEVER copy raw numbers, table data, citations, figure tags, parentheses, URLs, or mathematical symbols. Do NOT read the text verbatim—summarize the ideas clearly and accurately using ONLY facts present in <source>.',
    '',
    wrapSource(source),
    '',
    'Script:',
  ].join('\n');
}

const NUMBER_RE =
  /(?<![A-Za-z_])([+-]?\d{1,3}(?:,\d{3})*(?:\.\d+)?|[+-]?\d+(?:\.\d+)?)(\s*%|(?:\s*percent))?(?![A-Za-z_])/gi;

function normalizeNumeric(raw) {
  const stripped = String(raw || '').replace(/,/g, '').replace(/^\+/, '').trim();
  if (!stripped) return '';
  if (stripped.includes('.')) {
    return stripped.replace(/0+$/, '').replace(/\.$/, '');
  }
  return stripped;
}

export function extractNumbers(text) {
  const out = new Set();
  if (!text) return out;
  const s = String(text);
  for (const match of s.matchAll(NUMBER_RE)) {
    const n = normalizeNumeric(match[1]);
    if (!n) continue;
    out.add(n);
    if (match[2] && match[2].trim()) out.add(`${n}%`);
  }
  for (const r of s.matchAll(/(\d+(?:\.\d+)?)\s*(?:[-–—−]|to)\s*(\d+(?:\.\d+)?)\s*(?:%|percent)/gi)) {
    out.add(`${normalizeNumeric(r[1])}%`);
    out.add(`${normalizeNumeric(r[2])}%`);
  }
  return out;
}

export function verifyNumericGrounding({ candidate, source, fallbackText, strict = true }) {
  const trimmed = String(candidate || '').trim();
  if (!trimmed) {
    return {
      isValid: false,
      verifiedText: fallbackText || '',
      unverifiedNumbers: [],
      fellBackToSource: true,
    };
  }
  if (!strict) {
    return {
      isValid: true,
      verifiedText: trimmed,
      unverifiedNumbers: [],
      fellBackToSource: false,
    };
  }

  const sourceNums = extractNumbers(source);
  const sentences = splitAcademicSentences(trimmed);
  const keep = [];
  const badSet = new Set();

  for (const sent of sentences) {
    const nums = extractNumbers(sent);
    let ok = true;
    for (const n of nums) {
      if (!sourceNums.has(n)) {
        ok = false;
        badSet.add(n);
      }
    }
    if (ok) keep.push(sent);
  }

  if (badSet.size === 0) {
    return {
      isValid: true,
      verifiedText: trimmed,
      unverifiedNumbers: [],
      fellBackToSource: false,
    };
  }

  if (keep.length > 0) {
    return {
      isValid: false,
      verifiedText: keep.join(' '),
      unverifiedNumbers: Array.from(badSet),
      fellBackToSource: false,
    };
  }

  return {
    isValid: false,
    verifiedText: fallbackText || NOT_SPECIFIED_REPLY,
    unverifiedNumbers: Array.from(badSet),
    fellBackToSource: true,
  };
}
