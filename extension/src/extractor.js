/**
 * Content Extractor for Research Reader Browser Side Panel Extension:
 * - Webpages (HTML articles, arXiv abstracts, journal sites, docs, blogs):
 *   Uses @mozilla/readability (stripping navbars, ads, sidebars, cookie banners, footers).
 * - PDFs (online `.pdf` URLs or local PDFs dropped into the sidebar):
 *   Routes through PDF.js + shared 2-Pass XY-Cut + Page-1 Tall-Box Gate parser.
 * - Selected text / links: Instant sanitized sentence chunks.
 */

import {
  cleanAcademicText,
  prepareSpokenText,
  splitAcademicSentences,
} from '../../web/src/sanitizer.js';

export function isPdfUrl(url) {
  const s = String(url || '').trim().toLowerCase();
  if (!s) return false;
  try {
    const parsed = new URL(s);
    if (/\.pdf$/i.test(parsed.pathname)) return true;
    if (parsed.hostname.includes('arxiv.org') && /^\/pdf\//i.test(parsed.pathname)) return true;
    return false;
  } catch {
    return /\.pdf(?:[?#]|$)/i.test(s);
  }
}

const NOISE_SELECTOR =
  'nav, aside, footer, script, style, noscript, iframe, form, [role="navigation"], [role="banner"], [role="complementary"], .cookie-banner, .cookie-consent, .ad, .ads, .advertisement, .sidebar, #cookie-banner';

/**
 * Extracts clean main-article content using `@mozilla/readability` when
 * provided, falling back to deterministic DOM article extraction.
 */
export function extractArticleFromDocument(doc, { ReadabilityClass = null, fallbackTitle = 'Web Article' } = {}) {
  if (!doc) return { title: fallbackTitle, byline: '', chunks: [] };

  let title = '';
  let byline = '';
  let bodyBlocks = [];

  // Prefer @mozilla/readability when available on a real/cloned Document
  if (ReadabilityClass && typeof doc.cloneNode === 'function') {
    try {
      const cloned = doc.cloneNode(true);
      const parsed = new ReadabilityClass(cloned).parse();
      if (parsed && parsed.textContent && parsed.textContent.trim().length > 40) {
        title = String(parsed.title || '').trim();
        byline = String(parsed.byline || '').trim();
        const rawParas = String(parsed.textContent)
          .split(/\n{2,}|\r\n\r\n/)
          .map((p) => p.replace(/\s+/g, ' ').trim())
          .filter((p) => p.length > 20);
        bodyBlocks = rawParas;
      }
    } catch {
      // fall through to deterministic extractor
    }
  }

  // Deterministic fallback (strips navbars, ads, sidebars, cookie banners, footers)
  if (bodyBlocks.length === 0) {
    title =
      String(doc.querySelector?.('h1')?.textContent || doc.title || fallbackTitle).trim();
    const root = doc.querySelector?.('article, main, [role="main"], .abstract, body') || doc.body || doc;
    if (root && typeof root.querySelectorAll === 'function') {
      const clone = typeof root.cloneNode === 'function' ? root.cloneNode(true) : root;
      if (typeof clone.querySelectorAll === 'function') {
        for (const el of clone.querySelectorAll(NOISE_SELECTOR)) {
          el.remove?.();
        }
        const nodes = clone.querySelectorAll('h1, h2, h3, p, blockquote, li');
        for (const n of nodes) {
          const t = String(n.textContent || '').replace(/\s+/g, ' ').trim();
          if (t.length >= 15) bodyBlocks.push({ tag: (n.tagName || 'P').toLowerCase(), text: t });
        }
      }
    }
  }

  return buildChunksFromBlocks(title || fallbackTitle, byline, bodyBlocks);
}

export function buildChunksFromBlocks(title, byline = '', blocks = []) {
  const chunks = [];
  const cleanTitle = String(title || 'Web Article').trim().replace(/\.+$/, '');
  const opening = byline
    ? `${cleanTitle}. By ${String(byline).replace(/\s+/g, ' ').trim()}.`
    : `${cleanTitle}.`;

  chunks.push({
    id: 0,
    kind: 'title',
    pageNumber: 1,
    displayText: opening,
    spokenText: prepareSpokenText(opening),
    rects: [],
    isFigureOrTable: false,
  });

  for (const item of blocks) {
    const isHeading = typeof item === 'object' && /^h[1-3]$/.test(item.tag || '');
    const rawText = typeof item === 'string' ? item : item.text;
    const cleaned = cleanAcademicText(rawText);
    if (!cleaned) continue;

    if (isHeading) {
      chunks.push({
        id: chunks.length,
        kind: 'heading',
        pageNumber: 1,
        displayText: cleaned,
        spokenText: prepareSpokenText(cleaned),
        rects: [],
        isFigureOrTable: false,
      });
      continue;
    }

    for (const sentence of splitAcademicSentences(cleaned)) {
      chunks.push({
        id: chunks.length,
        kind: 'sentence',
        pageNumber: 1,
        displayText: sentence,
        spokenText: prepareSpokenText(sentence),
        rects: [],
        isFigureOrTable: false,
      });
    }
  }

  return { title: cleanTitle, authors: byline ? [byline] : [], chunks };
}

export function buildChunksFromTextSelection(text, sourceTitle = 'Selected Passage') {
  const paras = String(text || '')
    .split(/\n{2,}|\r\n\r\n/)
    .map((p) => p.replace(/\s+/g, ' ').trim())
    .filter(Boolean);
  return buildChunksFromBlocks(sourceTitle, '', paras);
}
