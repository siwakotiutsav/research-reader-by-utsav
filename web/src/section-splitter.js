/**
 * Deterministic Academic Section Splitter & Anti-Junk Podcast Scrubber
 * shared between `/web` and `/extension` (runs BEFORE any AI call).
 */

export function classifySectionHeading(raw) {
  if (!raw) return null;
  const clean = String(raw)
    .trim()
    .toLowerCase()
    .replace(/^(?:\d+(?:\.\d+)*|[ivxlcdm]+|[a-z])\.?\s+/, '');
  if (/^(?:references|bibliography|works\s+cited|literature\s+cited)\b/.test(clean)) return 'references';
  if (/^(?:acknowledg(?:e)?ments?|funding|financial\s+support|conflict(?:s)?\s+of\s+interest|competing\s+interests?|appendix|appendices|supplementary)\b/.test(clean)) return 'skip';
  if (/^(?:abstract)\b/.test(clean)) return 'abstract';
  if (/^(?:introduction|background|motivation|overview|related\s+work)\b/.test(clean)) return 'introduction';
  if (/^(?:methods?|methodology|data|observations?|materials?|approach|experimental|study\s+design|dataset)\b/.test(clean)) return 'methods';
  if (/^(?:results?|findings?|analysis|experiments?|evaluation|outcomes?)\b/.test(clean)) return 'results';
  if (/^(?:discussion|implications?|limitations?|conclusion(?:s)?|summary|concluding\s+remarks|future\s+work)\b/.test(clean)) return 'discussion';
  return null;
}

/**
 * Deterministic post-filter before Podcast / Summary speech:
 * strips `[1]`, `(Smith, 2020)`, `Fig.`, URLs, table pipes, raw stat parens,
 * and math symbols, and normalizes percentage ranges (`7–10%` -> `7 to 10 percent`).
 */
export function scrubPodcastJunk(raw) {
  let s = String(raw || '')
    .replace(/https?:\/\/\S+|doi:\s*\S+/gi, '')
    .replace(/\s*\[\s*\d{1,4}(?:\s*[-–—,]\s*\d{1,4})*\s*\]/g, '')
    .replace(/\s*\([^)]*(?:19|20)\d{2}[a-z]?[^)]*\)/g, '')
    .replace(/\s*\([^)]*(?:p\s*[<>=≤≥]|n\s*=|CI|r\s*=|±)[^)]*\)/gi, '')
    .replace(/\b(?:Fig(?:ure)?|Tab(?:le)?)\.?\s*\d+[a-z]?\b/gi, '')
    .replace(/[|∑∫≈≤≥±×÷→←∀∃√∞^]/g, ' ')
    .replace(/\(\s*\)/g, '')
    .replace(/\[\s*\]/g, '')
    .replace(/\s+([,.;:!?])/g, '$1')
    .replace(/(\d+(?:\.\d+)?)\s*[-–—−]\s*(\d+(?:\.\d+)?)\s*%/g, '$1 to $2 percent')
    .replace(/\s{2,}/g, ' ')
    .trim();
  return s;
}

/**
 * Splits sanitized PDF/webpage chunks into structured sections FIRST (before any AI call).
 * Guarantees fallback Abstract detection when an explicit "Abstract" heading is omitted!
 */
export function splitSanitizedSections(chunks = []) {
  const titleChunk = chunks.find((c) => c.kind === 'title') || null;
  const buckets = {
    abstract: [],
    introduction: [],
    methods: [],
    results: [],
    discussion: [],
  };
  const unlabelled = [];
  let activeKey = null;

  for (const c of chunks) {
    if (c.kind === 'title' || c.kind === 'table' || c.kind === 'figure' || c.kind === 'equation') {
      continue;
    }
    if (c.kind === 'heading') {
      const k = classifySectionHeading(c.displayText);
      if (k === 'references') break;
      if (k) activeKey = k === 'skip' ? null : k;
      continue;
    }
    if (c.kind === 'sentence') {
      const cleaned = scrubPodcastJunk(c.displayText);
      if (!cleaned) continue;
      if (activeKey && buckets[activeKey]) {
        buckets[activeKey].push({ ...c, displayText: cleaned });
      } else {
        unlabelled.push({ ...c, displayText: cleaned });
      }
    }
  }

  // Fallback: never leave Abstract empty when a heading is omitted
  if (buckets.abstract.length === 0 && unlabelled.length > 0) {
    buckets.abstract.push(...unlabelled.slice(0, 3));
  }
  if (buckets.introduction.length === 0 && unlabelled.length > 3) {
    buckets.introduction.push(...unlabelled.slice(3, 6));
  }
  if (buckets.results.length === 0 && unlabelled.length > 6) {
    buckets.results.push(...unlabelled.slice(6));
  }

  return {
    titleChunk,
    title: titleChunk?.displayText || 'Research Paper.',
    buckets,
    abstractText: buckets.abstract.map((c) => c.displayText).join(' '),
    introductionText: buckets.introduction.map((c) => c.displayText).join(' '),
    methodsText: buckets.methods.map((c) => c.displayText).join(' '),
    resultsText: buckets.results.map((c) => c.displayText).join(' '),
    discussionText: buckets.discussion.map((c) => c.displayText).join(' '),
  };
}
