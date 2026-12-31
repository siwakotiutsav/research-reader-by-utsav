/**
 * Multi-format plain text (`.txt`), Markdown (`.md`), and pasted text importer
 * shared by `/web` and `/extension`. Instant split & Kokoro playback!
 */

import { cleanAcademicText, prepareSpokenText, splitAcademicSentences } from './sanitizer.js';

export function buildChunksFromPlainText(rawText, { title = 'Document', isMarkdown = false } = {}) {
  const source = String(rawText || '').replace(/\r\n/g, '\n').trim();
  if (!source) return { title, chunks: [] };

  const chunks = [
    {
      id: 0,
      kind: 'title',
      pageNumber: 1,
      displayText: `${title}.`,
      spokenText: prepareSpokenText(`${title}.`),
      rects: [],
      isFigureOrTable: false,
    },
  ];

  const blocks = source.split(/\n{2,}/);
  for (const rawBlock of blocks) {
    let block = rawBlock.trim();
    if (!block) continue;

    if (isMarkdown) {
      // Skip fenced code blocks cleanly
      if (/^```/.test(block)) continue;
      // Convert headings
      const heading = block.match(/^#{1,6}\s+(.+)$/);
      if (heading) {
        const cleanH = heading[1].replace(/[*_`~]/g, '').trim();
        chunks.push({
          id: chunks.length,
          kind: 'heading',
          pageNumber: 1,
          displayText: cleanH,
          spokenText: prepareSpokenText(cleanH),
          rects: [],
          isFigureOrTable: false,
        });
        continue;
      }
      // Strip inline markdown links/formatting
      block = block
        .replace(/\[([^\]]+)\]\([^)]+\)/g, '$1')
        .replace(/[*_`~]+/g, '')
        .replace(/^>\s*/gm, '');
    }

    const cleaned = cleanAcademicText(block);
    if (!cleaned) continue;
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

  return { title, chunks };
}
