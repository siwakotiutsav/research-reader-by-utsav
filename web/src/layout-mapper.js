/**
 * DocLayout-YOLO ONNX Strict Class-to-Speech Mapper & Per-PDF Box Cache
 * shared by `/web` and `/extension`.
 *
 * - Caps layout ONNX CPU threads at `2` so Kokoro always has CPU headroom.
 * - Page 1 detected immediately; Pages 2+ processed lazily in the background.
 * - Strict mapping:
 *   - `Formula` -> hard-discards raw math glyphs, speaks `"See equation N in the paper."`
 *     (or `"See the equation in the paper."` if unnumbered).
 *   - `Footnote`, `Page-header`, `Page-footer` -> skipped automatically.
 *   - `Table`, `Picture` -> skips raw dumps, reads only matching `Caption`.
 */

export const LAYOUT_CPU_THREAD_CAP = 2;

export const DOC_LAYOUT_CLASSES = Object.freeze({
  TITLE: 'title',
  SECTION_HEADER: 'section_header',
  TEXT: 'text',
  LIST_ITEM: 'list_item',
  FORMULA: 'formula',
  FOOTNOTE: 'footnote',
  PAGE_HEADER: 'page_header',
  PAGE_FOOTER: 'page_footer',
  TABLE: 'table',
  PICTURE: 'picture',
  CAPTION: 'caption',
});

export function formatFormulaReplacement(rawBoxText = '') {
  const match = String(rawBoxText || '').trim().match(/\(\s*(\d+(?:\.\d+)?[a-z]?)\s*\)\s*$/);
  if (match) return `See equation ${match[1]} in the paper.`;
  return 'See the equation in the paper.';
}

/**
 * Maps detected DocLayout-YOLO bounding boxes + normalized page lines strictly
 * into clean speech-ready segments.
 */
export function mapLayoutBoxesToSpeech(lines = [], boxes = [], { skipFootnotes = true } = {}) {
  const sorted = [...boxes].sort((a, b) => {
    const colDiff = (a.col || 0) - (b.col || 0);
    if (colDiff !== 0) return colDiff;
    return a.top - b.top;
  });

  const out = [];
  for (const box of sorted) {
    const cls = String(box.layoutClass || '').toLowerCase();
    if (cls === DOC_LAYOUT_CLASSES.PAGE_HEADER || cls === DOC_LAYOUT_CLASSES.PAGE_FOOTER) continue;
    if (skipFootnotes && cls === DOC_LAYOUT_CLASSES.FOOTNOTE) continue;
    if (cls === DOC_LAYOUT_CLASSES.TABLE || cls === DOC_LAYOUT_CLASSES.PICTURE) continue;

    const inside = lines.filter((l) => {
      const cx = (l.left + l.right) / 2;
      const cy = (l.top + l.bottom) / 2;
      return (
        cx >= box.left - 0.01 &&
        cx <= box.right + 0.01 &&
        cy >= box.top - 0.01 &&
        cy <= box.bottom + 0.01
      );
    });
    const text = inside.map((l) => String(l.text || '').trim()).filter(Boolean).join(' ').trim();

    if (cls === DOC_LAYOUT_CLASSES.FORMULA) {
      out.push({
        layoutClass: cls,
        text: formatFormulaReplacement(text),
        box,
        isFormulaReplacement: true,
        isCaption: false,
      });
      continue;
    }

    if (!text) continue;
    out.push({
      layoutClass: cls,
      text,
      box,
      isFormulaReplacement: false,
      isCaption: cls === DOC_LAYOUT_CLASSES.CAPTION,
    });
  }
  return out;
}

/**
 * Per-PDF bounding-box cache (memory + optional IndexedDB/localStorage-safe map).
 */
export class LayoutBoxCache {
  constructor() {
    this.pagesByHash = new Map();
  }

  get(pdfHash, pageNumber) {
    return this.pagesByHash.get(pdfHash)?.get(pageNumber) || null;
  }

  set(pdfHash, pageNumber, boxes) {
    if (!this.pagesByHash.has(pdfHash)) this.pagesByHash.set(pdfHash, new Map());
    this.pagesByHash.get(pdfHash).set(pageNumber, boxes);
    if(this.pagesByHash.size>3)this.pagesByHash.delete(this.pagesByHash.keys().next().value);
  }

  clear(pdfHash = null) {
    if (pdfHash) this.pagesByHash.delete(pdfHash);
    else this.pagesByHash.clear();
  }
}

/**
 * Lazy Page-1-first background scheduler.
 */
export async function processLayoutLazy({
  pdfHash,
  pageNumbers = [],
  cache,
  detectPage,
  onPageReady,
}) {
  if (!pageNumbers.length) return;
  for (const pageNumber of pageNumbers) {
    const hit = cache?.get(pdfHash, pageNumber);
    if (hit) {
      onPageReady?.(pageNumber, hit, true);
      continue;
    }
    const boxes = await detectPage(pageNumber);
    cache?.set(pdfHash, pageNumber, boxes);
    onPageReady?.(pageNumber, boxes, false);
  }
}
