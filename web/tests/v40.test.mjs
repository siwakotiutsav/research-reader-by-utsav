import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import {
  formatFormulaReplacement,
  LAYOUT_CPU_THREAD_CAP,
  LayoutBoxCache,
  mapLayoutBoxesToSpeech,
  processLayoutLazy,
} from '../src/layout-mapper.js';
import { buildChunksFromPlainText } from '../src/text-importer.js';

test('v4.0.0 DocLayout-YOLO mapper caps CPU threads at 2 and maps Formula/Footnote/Table/Picture strictly', () => {
  assert.equal(LAYOUT_CPU_THREAD_CAP, 2);
  assert.equal(formatFormulaReplacement('E = mc^2 (1)'), 'See equation 1 in the paper.');
  assert.equal(formatFormulaReplacement('\\sum x_i = \\mu (4.2)'), 'See equation 4.2 in the paper.');
  assert.equal(formatFormulaReplacement('\\int f(x) dx'), 'See the equation in the paper.');

  const lines = [
    { text: 'Running Header Journal', left: 0.1, top: 0.01, right: 0.9, bottom: 0.03 },
    { text: 'Sleep Decoding Title', left: 0.1, top: 0.08, right: 0.9, bottom: 0.12 },
    { text: 'Body sentence one.', left: 0.08, top: 0.2, right: 0.46, bottom: 0.23 },
    { text: '91.2 94.8 0.89 0.93', left: 0.08, top: 0.36, right: 0.46, bottom: 0.42 },
    { text: 'Table 1: Benchmark scores.', left: 0.08, top: 0.48, right: 0.46, bottom: 0.51 },
    { text: 'x^2 + y^2 = z^2 (2)', left: 0.08, top: 0.60, right: 0.46, bottom: 0.64 },
    { text: 'Footnote grant notice.', left: 0.08, top: 0.87, right: 0.46, bottom: 0.90 },
    { text: 'Page 1', left: 0.4, top: 0.95, right: 0.6, bottom: 0.98 },
  ];
  const boxes = [
    { layoutClass: 'page_header', left: 0, top: 0, right: 1, bottom: 0.05, columnIndex: 0 },
    { layoutClass: 'title', left: 0.05, top: 0.06, right: 0.95, bottom: 0.14, columnIndex: 0 },
    { layoutClass: 'text', left: 0.05, top: 0.16, right: 0.5, bottom: 0.3, columnIndex: 0 },
    { layoutClass: 'table', left: 0.05, top: 0.32, right: 0.5, bottom: 0.45, columnIndex: 0 },
    { layoutClass: 'caption', left: 0.05, top: 0.46, right: 0.5, bottom: 0.54, columnIndex: 0 },
    { layoutClass: 'formula', left: 0.05, top: 0.56, right: 0.5, bottom: 0.68, columnIndex: 0 },
    { layoutClass: 'footnote', left: 0.05, top: 0.84, right: 0.5, bottom: 0.92, columnIndex: 0 },
    { layoutClass: 'page_footer', left: 0, top: 0.93, right: 1, bottom: 1, columnIndex: 0 },
  ];

  const mapped = mapLayoutBoxesToSpeech(lines, boxes, { skipFootnotes: true });
  assert.deepEqual(
    mapped.map((m) => m.text),
    [
      'Sleep Decoding Title',
      'Body sentence one.',
      'Table 1: Benchmark scores.',
      'See equation 2 in the paper.',
    ]
  );

  const withFootnotes = mapLayoutBoxesToSpeech(lines, boxes, { skipFootnotes: false });
  assert.ok(withFootnotes.some((m) => m.text.includes('Footnote grant notice')));
});

test('v4.0.0 lazy layout processes Page 1 first, Pages 2+ behind, and caches per PDF hash', async () => {
  const cache = new LayoutBoxCache();
  const order = [];
  const events = [];
  await processLayoutLazy({
    pdfHash: 'hash40',
    pageNumbers: [1, 2, 3],
    cache,
    detectPage: async (p) => {
      order.push(p);
      return [{ layoutClass: 'text', left: 0.1, top: 0.1, right: 0.9, bottom: 0.2, columnIndex: 0 }];
    },
    onPageReady: (p, _boxes, cached) => events.push(`${p}:${cached}`),
  });
  assert.deepEqual(order, [1, 2, 3]);
  assert.deepEqual(events, ['1:false', '2:false', '3:false']);

  const secondOrder = [];
  const secondEvents = [];
  await processLayoutLazy({
    pdfHash: 'hash40',
    pageNumbers: [1, 2, 3],
    cache,
    detectPage: async (p) => {
      secondOrder.push(p);
      return [];
    },
    onPageReady: (p, _boxes, cached) => secondEvents.push(`${p}:${cached}`),
  });
  assert.deepEqual(secondOrder, []);
  assert.deepEqual(secondEvents, ['1:true', '2:true', '3:true']);
});

test('v4.0.0 multi-format plain text & Markdown importer handles headings, ranges, and citations', () => {
  const md = '# Sleep Study\n\nAccuracy rose by 7–10% across cohorts [12].\n\n## Methods\n\nWe evaluated 128 participants.';
  const parsed = buildChunksFromPlainText(md, { title: 'Sleep Study', isMarkdown: true });
  assert.equal(parsed.title, 'Sleep Study');
  assert.ok(parsed.chunks.some((c) => c.kind === 'heading' && c.displayText === 'Methods'));
  assert.ok(parsed.chunks.some((c) => c.spokenText.includes('7 to 10 percent')));
  assert.ok(parsed.chunks.every((c) => !c.displayText.includes('[12]')));
});

test('v4.0.0 keeps Kokoro-only worker isolation, zero speechSynthesis, and zero AI/Podcast/Summary bloat', () => {
  const mainJs = readFileSync(resolve('src/main.js'), 'utf8');
  const html = readFileSync(resolve('index.html'), 'utf8');
  const pkg = JSON.parse(readFileSync(resolve('package.json'), 'utf8'));
  const extSide = readFileSync(resolve('../extension/src/sidepanel.js'), 'utf8');
  const extHtml = readFileSync(resolve('../extension/sidepanel.html'), 'utf8');

  assert.equal(pkg.version, '4.0.0');
  assert.ok(mainJs.includes('./tts-worker.js'));
  assert.ok(mainJs.includes('./layout.worker.js'));
  assert.ok(!mainJs.includes('bm25.js'));
  assert.ok(!mainJs.includes('modes.js'));
  assert.ok(!mainJs.includes('local-ai.js'));
  assert.ok(!mainJs.includes('prepareOpening()'));
  assert.ok(!mainJs.includes('speech' + 'Synthesis'));
  assert.ok(!mainJs.includes('SpeechSynthesis' + 'Utterance'));
  assert.ok(!extSide.includes('speech' + 'Synthesis'));
  assert.ok(!extSide.includes('modes.js'));
  assert.ok(!extSide.includes('bm25.js'));
  assert.ok(!extHtml.includes('Ollama'));
  assert.ok(!html.includes('data-mode="podcast"'));
  assert.ok(!html.includes('data-mode="summary"'));
});
