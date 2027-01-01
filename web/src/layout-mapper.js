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
export const DOCLAYOUT_INPUT_SIZE = 1024;
export const DOCLAYOUT_MIN_CONF = 0.25;
export const LAYOUT_CACHE_SCHEMA_VERSION = 'v45';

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
 * Returns true if a line's center falls inside `box` OR at least `minAreaFraction`
 * (default 0.30) of the line's area overlaps `box`.
 */
export function boxMasksRect(box, rect, minAreaFraction = 0.3) {
  const cx = (rect.left + rect.right) / 2;
  const cy = (rect.top + rect.bottom) / 2;
  if (cx >= box.left && cx <= box.right && cy >= box.top && cy <= box.bottom) {
    return true;
  }
  const rw = Math.max(0, rect.right - rect.left);
  const rh = Math.max(0, rect.bottom - rect.top);
  const area = rw * rh;
  if (area <= 0) return false;
  const ix0 = Math.max(box.left, rect.left);
  const iy0 = Math.max(box.top, rect.top);
  const ix1 = Math.min(box.right, rect.right);
  const iy1 = Math.min(box.bottom, rect.bottom);
  const inter = Math.max(0, ix1 - ix0) * Math.max(0, iy1 - iy0);
  return inter / area >= minAreaFraction;
}

/**
 * Sorts layout boxes into vertical bands split around spanning headers/figures,
 * ordering each multi-column band strictly Column 1 → Column 2 → Column 3.
 */
export function sortBoxesColumnFirst(boxes = []) {
  if (boxes.length <= 1) return [...boxes];
  const byTop = [...boxes].sort((a, b) => a.top - b.top);
  const colOf = (b) => b.col ?? b.columnIndex ?? 0;
  const isSpanning = (b) =>
    b.left < 0.45 && b.right > 0.55 && b.right - b.left > 0.52;

  const out = [];
  const band = [];
  const flushBand = () => {
    if (!band.length) return;
    band.sort((a, b) => {
      const colDiff = colOf(a) - colOf(b);
      if (colDiff !== 0) return colDiff;
      return a.top - b.top;
    });
    out.push(...band);
    band.length = 0;
  };
  for (const box of byTop) {
    if (isSpanning(box)) {
      flushBand();
      out.push(box);
    } else {
      band.push(box);
    }
  }
  flushBand();
  return out;
}

/**
 * Maps detected DocLayout-YOLO bounding boxes + normalized page lines strictly
 * into clean speech-ready segments, hard-masking every line inside Picture,
 * Table, or Formula boxes (captions preserved).
 */
export function mapLayoutBoxesToSpeech(lines = [], boxes = [], { skipFootnotes = true } = {}) {
  const exclusionBoxes = boxes.filter((b) => {
    const cls = String(b.layoutClass || '').toLowerCase();
    return cls === DOC_LAYOUT_CLASSES.PICTURE || cls === DOC_LAYOUT_CLASSES.TABLE;
  });
  const formulaBoxes = boxes.filter(
    (b) => String(b.layoutClass || '').toLowerCase() === DOC_LAYOUT_CLASSES.FORMULA,
  );
  const sorted = sortBoxesColumnFirst(boxes);

  const out = [];
  for (const box of sorted) {
    if (box.confidence != null && box.confidence > 0 && box.confidence < DOCLAYOUT_MIN_CONF) {
      continue;
    }
    const cls = String(box.layoutClass || '').toLowerCase();
    if (cls === DOC_LAYOUT_CLASSES.PAGE_HEADER || cls === DOC_LAYOUT_CLASSES.PAGE_FOOTER) continue;
    if (skipFootnotes && cls === DOC_LAYOUT_CLASSES.FOOTNOTE) continue;
    if (cls === DOC_LAYOUT_CLASSES.TABLE || cls === DOC_LAYOUT_CLASSES.PICTURE) continue;

    const inside = lines.filter((l) => {
      const cx = (l.left + l.right) / 2;
      const cy = (l.top + l.bottom) / 2;
      const inBox =
        cx >= box.left - 0.01 &&
        cx <= box.right + 0.01 &&
        cy >= box.top - 0.01 &&
        cy <= box.bottom + 0.01;
      if (!inBox) return false;
      if (cls !== DOC_LAYOUT_CLASSES.CAPTION && exclusionBoxes.some((ex) => boxMasksRect(ex, l))) {
        return false;
      }
      if (
        cls !== DOC_LAYOUT_CLASSES.FORMULA &&
        cls !== DOC_LAYOUT_CLASSES.CAPTION &&
        formulaBoxes.some((fb) => boxMasksRect(fb, l))
      ) {
        return false;
      }
      return true;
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
 * Per-PDF bounding-box cache versioned by `LAYOUT_CACHE_SCHEMA_VERSION`.
 */
export class LayoutBoxCache {
  constructor(schemaVersion = LAYOUT_CACHE_SCHEMA_VERSION) {
    this.schemaVersion = schemaVersion;
    this.pagesByHash = new Map();
  }

  _key(pdfHash) {
    return `${this.schemaVersion}:${pdfHash}`;
  }

  get(pdfHash, pageNumber) {
    return this.pagesByHash.get(this._key(pdfHash))?.get(pageNumber) || null;
  }

  set(pdfHash, pageNumber, boxes) {
    const key = this._key(pdfHash);
    if (!this.pagesByHash.has(key)) this.pagesByHash.set(key, new Map());
    this.pagesByHash.get(key).set(pageNumber, boxes);
    if (this.pagesByHash.size > 3) this.pagesByHash.delete(this.pagesByHash.keys().next().value);
  }

  invalidateOldSchemas(expectedSchema = LAYOUT_CACHE_SCHEMA_VERSION) {
    const prefix = `${expectedSchema}:`;
    for (const k of [...this.pagesByHash.keys()]) {
      if (!k.startsWith(prefix)) this.pagesByHash.delete(k);
    }
    this.schemaVersion = expectedSchema;
  }

  clear(pdfHash = null) {
    if (pdfHash) this.pagesByHash.delete(this._key(pdfHash));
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

// Mask only covered spans. Keep uncovered body text, even on partially detected pages.
export function maskPage(lines,boxes=[],{footnotes=false,skipHeadersFooters=true}={}){
  const visible=boxes.filter(b=>b.confidence==null||b.confidence>=DOCLAYOUT_MIN_CONF);
  const by=kind=>visible.filter(b=>b.layoutClass===kind);
  const captions=by('caption'), formulas=by('formula');
  const numbers=by('formula_number');
  const blocked=visible.filter(b=>['picture','table','formula_number'].includes(b.layoutClass) ||
    (!footnotes && b.layoutClass==='footnote') ||
    (skipHeadersFooters && (['page_header','page_footer'].includes(b.layoutClass) ||
      (b.layoutClass==='margin'&&(b.top<.08||b.bottom>.92)))));
  const groups=new Map();
  const kept=lines.filter(line=>{
    if(captions.some(b=>boxMasksRect(b,line)))return true;
    const formula=formulas.find(b=>boxMasksRect(b,line));
    if(formula){
      if(!groups.has(formula))groups.set(formula,[]);
      groups.get(formula).push(line);
      return false;
    }
    return !blocked.some(b=>boxMasksRect(b,line));
  });
  for(const formula of formulas){
    const nearest=numbers.find(n=>Math.abs(n.top+n.bottom-formula.top-formula.bottom)<.05 &&
      n.left>=formula.right-.03 && n.left-formula.right<.32);
    const spans=groups.get(formula)||[];
    if(nearest)spans.push(...lines.filter(l=>boxMasksRect(nearest,l)));
    const pointer=formatFormulaReplacement(spans.map(l=>l.text).join(' '));
    kept.push({...formula,text:pointer,formulaPointer:pointer,fontSize:10});
  }
  return kept;
}
