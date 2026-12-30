/**
 * Always-on deterministic Academic Paper Sanitizer & Column-Aware Extractor
 * for `/web` companion app — mirroring the exact native Dart rules:
 * - Mandatory Chunk 0: "<Title>. By <First Author> et al." (omits "et al." if single author)
 * - Hard drops co-authors, affiliations, emails, ORCIDs, DOIs, arXiv stamps, dates, keywords
 * - Geometry-aware 1D X-gutter column clustering across pages
 * - Rejoins hyphenated line breaks (`trans-\nformer` -> `transformer`) & soft line wraps
 * - Strips bracketed citations, superscript citations, author-year citations, headers/footers,
 *   page numbers, raw table cells, and References/Acknowledgments/Funding/Appendix by default
 * - Expands Fig. -> Figure, Eq. -> Equation, Sec. -> Section, vs. -> versus
 * - Preserves exact per-sentence normalized PDF bounding boxes for live highlighting & tap-to-read
 */

const NUMERIC_CITATION_RE =
  /\s*\[\s*(?:(?:ref\.?|refs\.?|see\s+)?\d{1,4}(?:\s*[-–—]\s*\d{1,4})?(?:\s*,\s*\d{1,4}(?:\s*[-–—]\s*\d{1,4})?)*)\s*\]/gi;
const SUPERSCRIPT_CITATION_RE =
  /(?<=[A-Za-z.,;:!?])(?:[¹²³⁴⁵⁶⁷⁸⁹⁰]+(?:[,–—\-⁻][¹²³⁴⁵⁶⁷⁸⁹⁰]+)*)/g;
const AUTHOR_YEAR_PAREN_RE =
  /\s*\(\s*(?:(?:see|cf\.|e\.g\.,?|i\.e\.,?)\s+)?[A-Z][A-Za-z\-']+(?:\s+(?:et\s+al\.?|(?:&|and)\s+[A-Z][A-Za-z\-']+))?,?\s*(?:19|20)\d{2}[a-z]?(?:\s*,\s*(?:19|20)\d{2}[a-z]?)*(?:\s*;\s*[A-Z][A-Za-z\-']+(?:\s+(?:et\s+al\.?|(?:&|and)\s+[A-Z][A-Za-z\-']+))?,?\s*(?:19|20)\d{2}[a-z]?)*\s*\)/g;
const YEAR_AFTER_AUTHOR_RE =
  /(\b[A-Z][A-Za-z\-]+(?:\s+(?:et\s+al\.?|(?:&|and)\s+[A-Z][A-Za-z\-]+)))\s*\(\s*(?:19|20)\d{2}[a-z]?\s*\)/g;
const REFERENCES_HEADING_RE =
  /^(?:(?:\d+|[IVXLCDM]+)\.?\s+)?(?:references|bibliography|works\s+cited|literature\s+cited)\s*$/i;
const TRAILING_BOILERPLATE_RE =
  /^(?:(?:\d+|[IVXLCDM]+|[A-Z])\.?\s+)?(?:acknowledg(?:e)?ments?|funding(?:\s+statement|\s+information)?|financial\s+support|conflict(?:s)?\s+of\s+interest|competing\s+interests?|declarations?|appendix(?:\s+[A-Z0-9]+.*)?|appendices)\s*$/i;
const ABSTRACT_HEADING_RE = /^(?:abstract|summary)\s*[:.\-—–]?\s*$/i;
const INLINE_ABSTRACT_RE = /^(?:abstract|summary)\s*[:.\-—–]+\s*(.+)$/i;
const SECTION_HEADING_RE =
  /^(?:(?:\d+(?:\.\d+)*|[IVXLCDM]+)\.?\s+[A-Za-z].{1,80}|introduction|background|related\s+work|methods?|methodology|results?|discussion|limitations?|conclusion(?:s)?)$/i;
const FIGURE_CAPTION_RE = /^(?:fig(?:ure)?\.?\s*\d+[a-z]?)\s*[:.\-—–]/i;
const TABLE_CAPTION_RE = /^(?:table\s*\d+[a-z]?|tab\.?\s*\d+)\s*[:.\-—–]/i;
const PAGE_NUM_ONLY_RE = /^(?:page\s*)?[-–—]?\s*\d{1,4}\s*[-–—]?$/i;
const AFFILIATION_OR_NOISE_RE =
  /(?:@|university|institute|department\s+of|faculty\s+of|laboratory|orcid|0000-\d{4}|doi:\s*10\.|arxiv:\d|©|copyright|keywords?\s*:|received\s+\d|accepted\s+\d)/i;

const ABBR_EXPANSIONS = [
  [/\bFig\./gi, 'Figure'],
  [/\bFigs\./gi, 'Figures'],
  [/\bEq\./gi, 'Equation'],
  [/\bEqs\./gi, 'Equations'],
  [/\bSec\./gi, 'Section'],
  [/\bvs\./gi, 'versus'],
  [/\be\.g\./gi, 'for example'],
  [/\bi\.e\./gi, 'that is'],
];

export function cleanAcademicText(raw) {
  if (!raw || !raw.trim()) return '';
  let text = raw
    .replace(/([A-Za-z]{2,})-\s*\r?\n\s*([a-z]{2,})/g, '$1$2')
    .replace(/\s*\r?\n\s*/g, ' ');

  text = text.replace(NUMERIC_CITATION_RE, (match, offset, full) => {
    const before = full.slice(Math.max(0, offset - 20), offset);
    if (/(?:interval|range|between|in)\s*$/i.test(before) && match.includes(',')) {
      return match;
    }
    return '';
  });

  text = text.replace(SUPERSCRIPT_CITATION_RE, (match, offset, full) => {
    if ((match === '²' || match === '³') && offset > 0) {
      const prev = full.slice(Math.max(0, offset - 3), offset);
      if (/\b[A-Za-z]{1,2}$/.test(prev)) return match;
    }
    return '';
  });

  text = text.replace(YEAR_AFTER_AUTHOR_RE, '$1');
  text = text.replace(AUTHOR_YEAR_PAREN_RE, '');

  text = text
    .replace(/\s+([,.;:!?])/g, '$1')
    .replace(/\(\s*\)/g, '')
    .replace(/\[\s*\]/g, '')
    .replace(/\s{2,}/g, ' ')
    .trim();

  return text;
}

export function prepareSpokenText(displayText) {
  let spoken = displayText;
  for (const [re, rep] of ABBR_EXPANSIONS) {
    spoken = spoken.replace(re, rep);
  }
  return spoken.replace(/\s{2,}/g, ' ').trim();
}

export function splitAcademicSentences(text) {
  if (!text || !text.trim()) return [];
  const protectedText = text
    .replace(/\b(Fig|Figs|Eq|Eqs|Sec|vs|et\s+al|e\.g|i\.e|Dr|Prof|No|Vol)\./gi, '$1<DOT>')
    .replace(/(\d)\.(\d)/g, '$1<DOT>$2');

  const rawSentences = protectedText
    .split(/(?<=[.!?])\s+(?=[A-Z0-9"“(])/)
    .map((s) => s.replace(/<DOT>/g, '.').trim())
    .filter(Boolean);

  return rawSentences.length > 0 ? rawSentences : [text.trim()];
}

export function extractFirstAuthorClean(authors) {
  if (!authors || authors.length === 0) return '';
  let first = String(authors[0] || '').trim();
  first = first
    .split(/,|;|\band\b|&/i)[0]
    .replace(/\S+@\S+/g, '')
    .replace(/[*†‡§∗\d¹²³⁴⁵⁶⁷⁸⁹⁰]+/g, '')
    .replace(/\s+/g, ' ')
    .trim();
  return first;
}

export function formatMandatoryChunkZero(title, authors = []) {
  const cleanTitle = String(title || '').trim().replace(/\.+$/, '');
  if (!cleanTitle) return '';
  const firstAuthor = extractFirstAuthorClean(authors);
  if (!firstAuthor) return `${cleanTitle}.`;
  return authors.length > 1
    ? `${cleanTitle}. By ${firstAuthor} et al.`
    : `${cleanTitle}. By ${firstAuthor}.`;
}

export function looksLikeRawTableCells(text) {
  const tokens = text.trim().split(/\s+/);
  if (tokens.length < 4) return false;
  const numeric = tokens.filter((t) => /^[+-]?\d+(?:\.\d+)?%?$/.test(t)).length;
  return numeric / tokens.length >= 0.6;
}

/**
 * Row-major sorting grouping same-row boxes within vertical tolerance, then
 * sorting each visual row strictly left-to-right. Keeps Page 1 multi-column
 * author/affiliation grids strictly row-major so the First Author is never scrambled.
 */
export function sortLinesRowMajor(lines) {
  if (!lines || lines.length <= 1) return [...(lines || [])];
  const byTop = [...lines].sort((a, b) => a.top - b.top);
  const rows = [];
  for (const l of byTop) {
    if (rows.length === 0) {
      rows.push([l]);
      continue;
    }
    const ref = rows[rows.length - 1][0];
    const refCy = (ref.top + ref.bottom) / 2;
    const lCy = (l.top + l.bottom) / 2;
    const rowTol = Math.max(Math.min(ref.bottom - ref.top, l.bottom - l.top) * 0.65, 0.01);
    if (Math.abs(lCy - refCy) <= rowTol) {
      rows[rows.length - 1].push(l);
    } else {
      rows.push([l]);
    }
  }
  const out = [];
  for (const r of rows) {
    r.sort((a, b) => a.left - b.left);
    out.push(...r);
  }
  return out;
}

function detectPageOneFrontMatterCutoff(lines) {
  const ordered = sortLinesRowMajor(lines);
  if (ordered.length === 0) return 0;
  const maxFont = Math.max(
    ...ordered.filter((l) => l.top < 0.45).map((l) => l.fontSize || 10),
    10
  );
  let titleBottom = 0;
  for (const l of ordered) {
    if (l.top < 0.42 && (l.fontSize || 10) >= maxFont * 0.85 && !AFFILIATION_OR_NOISE_RE.test(l.text)) {
      titleBottom = Math.max(titleBottom, l.bottom);
    } else if (titleBottom > 0 && l.top > titleBottom + 0.015) {
      break;
    }
  }
  for (const l of ordered) {
    if (l.top < titleBottom - 0.005) continue;
    const t = l.text.trim();
    if (ABSTRACT_HEADING_RE.test(t) || INLINE_ABSTRACT_RE.test(t) || SECTION_HEADING_RE.test(t)) {
      return Math.max(0, l.top - 0.004);
    }
  }
  return titleBottom;
}

/**
 * 2-Pass XY-Cut + Tall-Box Gate geometric column detector for PDF.js normalized lines:
 * - Page 1 Tall-Box Gate: keeps Title + author/affiliation grids strictly row-major.
 * - Pass 1 (Tall-Box Vertical Gutter): finds true vertical whitespace gutter in
 *   [36%..64%] AND verifies both columns span substantial overlapping vertical height
 *   (ignoring short title-page grids and figure captions).
 * - Pass 2 (Horizontal XY-Cut + Footnote Isolation): splits around full-width
 *   spanning elements (Title, spanning Abstract, spanning Figures/Tables) and reads
 *   each true column completely top-to-bottom before advancing.
 */
export function sortLinesColumnAware(lines, { pageNumber = 2 } = {}) {
  if (!lines || lines.length === 0) return [];

  const isPageOne = pageNumber === 1 || lines[0]?.pageNumber === 1;
  const cutoffY = isPageOne ? detectPageOneFrontMatterCutoff(lines) : 0;

  const frontLines = [];
  const bodyLines = [];
  for (const l of lines) {
    if (cutoffY > 0 && l.bottom <= cutoffY + 0.004) {
      frontLines.push(l);
    } else {
      bodyLines.push(l);
    }
  }

  const orderedFront = sortLinesRowMajor(frontLines);

  // Pass 1: 100-bin X-occupancy histogram + Tall-Box Gate
  const narrow = bodyLines.filter(
    (l) => l.right - l.left < 0.54 && l.top >= 0.07 && l.bottom <= 0.92 && l.text.trim().length >= 5
  );
  if (narrow.length < 6) {
    return [...orderedFront, ...sortLinesRowMajor(bodyLines)];
  }

  const bins = 100;
  const occ = new Array(bins).fill(0);
  for (const l of narrow) {
    const b0 = Math.max(0, Math.min(bins - 1, Math.floor(l.left * bins)));
    const b1 = Math.max(0, Math.min(bins - 1, Math.ceil(l.right * bins)));
    for (let b = b0; b <= b1; b++) occ[b]++;
  }

  let bestBin = 50;
  let minOcc = Infinity;
  for (let b = 36; b <= 64; b++) {
    if (occ[b] < minOcc) {
      minOcc = occ[b];
      bestBin = b;
    }
  }
  let lBin = bestBin;
  let rBin = bestBin;
  while (lBin > 35 && occ[lBin - 1] <= minOcc) lBin--;
  while (rBin < 65 && occ[rBin + 1] <= minOcc) rBin++;
  const gutterX = ((lBin + rBin) / 2) / bins;
  const tol = 0.022;

  let leftCount = 0;
  let rightCount = 0;
  let crossing = 0;
  let leftMinY = 1;
  let leftMaxY = 0;
  let rightMinY = 1;
  let rightMaxY = 0;

  for (const l of bodyLines) {
    if (l.top < 0.07 || l.bottom > 0.92 || l.text.trim().length < 5) continue;
    const width = l.right - l.left;
    if (l.right <= gutterX + tol && width < 0.54) {
      leftCount++;
      leftMinY = Math.min(leftMinY, l.top);
      leftMaxY = Math.max(leftMaxY, l.bottom);
    } else if (l.left >= gutterX - tol && width < 0.54) {
      rightCount++;
      rightMinY = Math.min(rightMinY, l.top);
      rightMaxY = Math.max(rightMaxY, l.bottom);
    } else if (l.left < gutterX - tol && l.right > gutterX + tol) {
      crossing++;
    }
  }

  const leftSpan = Math.max(0, leftMaxY - leftMinY);
  const rightSpan = Math.max(0, rightMaxY - rightMinY);
  const overlapY = Math.max(0, Math.min(leftMaxY, rightMaxY) - Math.max(leftMinY, rightMinY));
  const minSpanReq = isPageOne ? 0.085 : 0.10;

  const passesTallBoxGate =
    leftCount >= 3 &&
    rightCount >= 3 &&
    leftCount + rightCount > crossing * 1.2 &&
    Math.max(leftSpan, rightSpan) >= minSpanReq &&
    (overlapY >= 0.04 || Math.min(leftCount, rightCount) >= 4);

  if (!passesTallBoxGate) {
    return [...orderedFront, ...sortLinesRowMajor(bodyLines)];
  }

  // Pass 2: Horizontal XY-Cut around spanning elements + bottom footnote isolation
  const sortedBody = sortLinesRowMajor(bodyLines);
  const fontSizes = bodyLines.map((l) => l.fontSize || 10).sort((a, b) => a - b);
  const medianFont = fontSizes[Math.floor(fontSizes.length / 2)] || 10;

  const isBottomFootnote = (l) =>
    l.top >= 0.86 &&
    l.bottom <= 0.965 &&
    (l.fontSize || 10) <= medianFont * 0.88 &&
    /^(?:\d{1,2}\s+[A-Z]|[*†‡§]\s*[A-Za-z])/.test(l.text.trim());

  const isSpanning = (l) =>
    l.left < gutterX - 0.04 && l.right > gutterX + 0.04 && l.right - l.left >= 0.48;

  const result = [...orderedFront];
  const footnotes = [];
  let zoneLeft = [];
  let zoneRight = [];

  const flushZone = () => {
    if (zoneLeft.length === 0 && zoneRight.length === 0) return;
    zoneLeft.sort((a, b) => a.top - b.top || a.left - b.left);
    zoneRight.sort((a, b) => a.top - b.top || a.left - b.left);
    for (const l of zoneLeft) result.push({ ...l, col: 0 });
    for (const l of zoneRight) result.push({ ...l, col: 1 });
    zoneLeft = [];
    zoneRight = [];
  };

  for (const l of sortedBody) {
    if (isBottomFootnote(l)) {
      footnotes.push(l);
      continue;
    }
    if (isSpanning(l)) {
      flushZone();
      result.push(l);
    } else if (l.right <= gutterX + 0.025 || (l.left + l.right) / 2 < gutterX) {
      zoneLeft.push(l);
    } else {
      zoneRight.push(l);
    }
  }
  flushZone();
  if (footnotes.length > 0) {
    result.push(...sortLinesRowMajor(footnotes));
  }
  return result;
}

/**
 * Builds structured narration chunks with exact per-sentence PDF bounding boxes
 * from normalized page lines (`pages: Array<{ pageNumber, lines: Array<...> }>`).
 */
export function buildSanitizedChunksFromPages(
  pages,
  { fallbackTitle = 'Research Paper', skipReferences = true, skipTrailing = true } = {}
) {
  const orderedLines = [];
  for (const pg of pages) {
    const sorted = sortLinesColumnAware(pg.lines, { pageNumber: pg.pageNumber });
    for (const line of sorted) {
      orderedLines.push({ ...line, pageNumber: pg.pageNumber });
    }
  }
  if (orderedLines.length === 0) return { title: fallbackTitle, authors: [], chunks: [] };

  // Detect title & authors on Page 1
  const page1 = orderedLines.filter((l) => l.pageNumber === 1 && l.top < 0.5);
  const maxFont = Math.max(...page1.map((l) => l.fontSize || 10), 10);
  const titleLines = [];
  for (const l of page1) {
    if (ABSTRACT_HEADING_RE.test(l.text) || INLINE_ABSTRACT_RE.test(l.text)) break;
    if ((l.fontSize || 10) >= maxFont * 0.88 && !AFFILIATION_OR_NOISE_RE.test(l.text)) {
      titleLines.push(l);
    } else if (titleLines.length > 0) {
      break;
    }
  }
  const titleSet = new Set(titleLines);
  const detectedTitle =
    titleLines.map((l) => l.text).join(' ').replace(/\s+/g, ' ').trim() || fallbackTitle;

  const detectedAuthors = [];
  const lastTitleIdx = titleLines.length > 0 ? page1.indexOf(titleLines[titleLines.length - 1]) : -1;
  for (let i = lastTitleIdx + 1; i < Math.min(page1.length, lastTitleIdx + 6); i++) {
    const t = page1[i].text.trim();
    if (ABSTRACT_HEADING_RE.test(t) || INLINE_ABSTRACT_RE.test(t) || SECTION_HEADING_RE.test(t)) {
      break;
    }
    if (AFFILIATION_OR_NOISE_RE.test(t)) continue;
    const parts = t
      .replace(/\S+@\S+/g, '')
      .replace(/[*†‡§∗\d¹²³⁴⁵⁶⁷⁸⁹⁰]+/g, '')
      .replace(/\band\b/gi, ',')
      .split(/[,;]/);
    for (const part of parts) {
      const name = part.replace(/\s+/g, ' ').trim();
      if (/^[A-Z][a-zA-Z\-]+(?:\s+[A-Z]\.?)?(?:\s+[A-Z][a-zA-Z\-]+)+$/.test(name)) {
        detectedAuthors.push(name);
      }
    }
  }

  const chunks = [];
  const titleBounds =
    titleLines.length > 0
      ? [
          {
            pageNumber: 1,
            left: Math.min(...titleLines.map((l) => l.left)),
            top: Math.min(...titleLines.map((l) => l.top)),
            right: Math.max(...titleLines.map((l) => l.right)),
            bottom: Math.max(...titleLines.map((l) => l.bottom)),
          },
        ]
      : [];

  const chunk0Text = formatMandatoryChunkZero(detectedTitle, detectedAuthors);
  if (chunk0Text) {
    chunks.push({
      id: 0,
      kind: 'title',
      pageNumber: 1,
      displayText: chunk0Text,
      spokenText: prepareSpokenText(chunk0Text),
      rects: titleBounds,
      isFigureOrTable: false,
    });
  }

  // Locate start of Abstract or first body section (hard-drop front matter!)
  let bodyStartIdx = orderedLines.findIndex(
    (l) =>
      !titleSet.has(l) &&
      (ABSTRACT_HEADING_RE.test(l.text) ||
        INLINE_ABSTRACT_RE.test(l.text) ||
        SECTION_HEADING_RE.test(l.text))
  );
  if (bodyStartIdx < 0) {
    bodyStartIdx = orderedLines.findIndex(
      (l) => !titleSet.has(l) && !AFFILIATION_OR_NOISE_RE.test(l.text) && l.text.length > 30
    );
  }
  if (bodyStartIdx < 0) {
    return { title: detectedTitle, authors: detectedAuthors, chunks };
  }

  let reachedReferences = false;
  let inSkippedTrailing = false;
  let paraLines = [];

  const flushParagraph = () => {
    if (paraLines.length === 0) return;
    // Join lines preserving line offset ranges for exact sentence -> line rect mapping
    let joined = '';
    const lineMeta = [];
    for (const l of paraLines) {
      const piece = l.text.trim();
      if (!piece) continue;
      if (!joined) {
        lineMeta.push({ line: l, start: 0, end: piece.length });
        joined = piece;
      } else if (/[A-Za-z]-$/.test(joined) && /^[a-z]/.test(piece)) {
        joined = joined.slice(0, -1);
        const start = joined.length;
        joined += piece;
        lineMeta.push({ line: l, start, end: joined.length });
      } else {
        const start = joined.length + 1;
        joined += ` ${piece}`;
        lineMeta.push({ line: l, start, end: joined.length });
      }
    }

    const cleaned = cleanAcademicText(joined);
    if (cleaned && !looksLikeRawTableCells(cleaned)) {
      const sentences = splitAcademicSentences(cleaned);
      let cursor = 0;
      for (const sentence of sentences) {
        const pos = cleaned.indexOf(sentence, cursor);
        const sStart = pos >= 0 ? pos : cursor;
        const sEnd = sStart + sentence.length;
        cursor = sEnd;

        // Map sentence back to original line bounding boxes via anchor words
        const words = sentence
          .split(/\s+/)
          .map((w) => w.replace(/^[^A-Za-z0-9]+|[^A-Za-z0-9]+$/g, ''))
          .filter((w) => w.length >= 2);
        let mappedStart = Math.floor((sStart / Math.max(1, cleaned.length)) * joined.length);
        let mappedEnd = Math.ceil((sEnd / Math.max(1, cleaned.length)) * joined.length);
        if (words.length > 0) {
          const aStart = words.slice(0, 3).join(' ');
          const hitS = joined.indexOf(aStart, Math.max(0, mappedStart - 60));
          if (hitS >= 0) mappedStart = hitS;
          const aEnd = words.slice(-3).join(' ');
          const hitE = joined.indexOf(aEnd, mappedStart);
          if (hitE >= 0) mappedEnd = hitE + aEnd.length;
        }
        const matchedRects = lineMeta
          .filter((m) => m.end > mappedStart && m.start < mappedEnd)
          .map((m) => ({
            pageNumber: m.line.pageNumber,
            left: m.line.left,
            top: m.line.top,
            right: m.line.right,
            bottom: m.line.bottom,
          }));
        const rects =
          matchedRects.length > 0
            ? matchedRects
            : [
                {
                  pageNumber: paraLines[0].pageNumber,
                  left: paraLines[0].left,
                  top: paraLines[0].top,
                  right: paraLines[0].right,
                  bottom: paraLines[0].bottom,
                },
              ];

        chunks.push({
          id: chunks.length,
          kind: 'sentence',
          pageNumber: rects[0].pageNumber,
          displayText: sentence,
          spokenText: prepareSpokenText(sentence),
          rects,
          isFigureOrTable: false,
        });
      }
    }
    paraLines = [];
  };

  for (let i = bodyStartIdx; i < orderedLines.length; i++) {
    const l = orderedLines[i];
    const t = l.text.trim();
    if (!t) continue;
    if ((l.top < 0.07 || l.bottom > 0.93) && PAGE_NUM_ONLY_RE.test(t)) continue;

    if (REFERENCES_HEADING_RE.test(t)) {
      flushParagraph();
      reachedReferences = true;
      if (skipReferences) break;
    }
    if (reachedReferences && skipReferences) break;

    if (TRAILING_BOILERPLATE_RE.test(t)) {
      flushParagraph();
      inSkippedTrailing = skipTrailing;
      if (inSkippedTrailing) continue;
    } else if (SECTION_HEADING_RE.test(t)) {
      inSkippedTrailing = false;
    }
    if (inSkippedTrailing) continue;

    if (ABSTRACT_HEADING_RE.test(t)) {
      flushParagraph();
      chunks.push({
        id: chunks.length,
        kind: 'heading',
        pageNumber: l.pageNumber,
        displayText: 'Abstract',
        spokenText: 'Abstract',
        rects: [{ pageNumber: l.pageNumber, left: l.left, top: l.top, right: l.right, bottom: l.bottom }],
        isFigureOrTable: false,
      });
      continue;
    }

    const inlineAbs = t.match(INLINE_ABSTRACT_RE);
    if (inlineAbs) {
      flushParagraph();
      chunks.push({
        id: chunks.length,
        kind: 'heading',
        pageNumber: l.pageNumber,
        displayText: 'Abstract',
        spokenText: 'Abstract',
        rects: [{ pageNumber: l.pageNumber, left: l.left, top: l.top, right: l.right, bottom: l.bottom }],
        isFigureOrTable: false,
      });
      paraLines.push({ ...l, text: inlineAbs[1].trim() });
      continue;
    }

    if (FIGURE_CAPTION_RE.test(t) || TABLE_CAPTION_RE.test(t)) {
      flushParagraph();
      const isTable = TABLE_CAPTION_RE.test(t);
      const captionRects = [
        { pageNumber: l.pageNumber, left: l.left, top: l.top, right: l.right, bottom: l.bottom },
      ];
      // Absorb immediately adjacent raw table rows into the Table bounding box without speaking them
      if (isTable) {
        while (
          i + 1 < orderedLines.length &&
          orderedLines[i + 1].pageNumber === l.pageNumber &&
          looksLikeRawTableCells(orderedLines[i + 1].text)
        ) {
          i++;
          const row = orderedLines[i];
          captionRects[0].left = Math.min(captionRects[0].left, row.left);
          captionRects[0].top = Math.min(captionRects[0].top, row.top);
          captionRects[0].right = Math.max(captionRects[0].right, row.right);
          captionRects[0].bottom = Math.max(captionRects[0].bottom, row.bottom);
        }
      }
      const cleanCap = cleanAcademicText(t);
      const summaryText = isTable
        ? `Table summary: ${cleanCap}`
        : `Figure summary: ${cleanCap}`;
      chunks.push({
        id: chunks.length,
        kind: isTable ? 'table' : 'figure',
        pageNumber: l.pageNumber,
        displayText: summaryText,
        spokenText: prepareSpokenText(summaryText),
        rects: captionRects,
        isFigureOrTable: true,
      });
      continue;
    }

    if (looksLikeRawTableCells(t)) {
      flushParagraph();
      continue;
    }

    if (SECTION_HEADING_RE.test(t) && t.length < 95) {
      flushParagraph();
      const spokenHeading = t.replace(/^(?:\d+(?:\.\d+)*|[IVXLCDM]+)\.?\s+/, '');
      chunks.push({
        id: chunks.length,
        kind: 'heading',
        pageNumber: l.pageNumber,
        displayText: t,
        spokenText: prepareSpokenText(spokenHeading),
        rects: [{ pageNumber: l.pageNumber, left: l.left, top: l.top, right: l.right, bottom: l.bottom }],
        isFigureOrTable: false,
      });
      continue;
    }

    if (paraLines.length > 0) {
      const prev = paraLines[paraLines.length - 1];
      const gap = l.top - prev.bottom;
      const newPageOrCol = l.pageNumber !== prev.pageNumber || l.col !== prev.col;
      if ((newPageOrCol && /[.!?]$/.test(prev.text.trim())) || gap > 0.028) {
        flushParagraph();
      }
    }
    paraLines.push(l);
  }
  flushParagraph();

  return { title: detectedTitle, authors: detectedAuthors, chunks };
}
