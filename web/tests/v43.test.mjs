import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import {
  boxMasksRect,
  DOCLAYOUT_INPUT_SIZE,
  DOCLAYOUT_MIN_CONF,
  LAYOUT_CACHE_SCHEMA_VERSION,
  LayoutBoxCache,
  mapLayoutBoxesToSpeech,
} from '../src/layout-mapper.js';
import { cleanRaisedSpans, explainEquation, regions } from '../src/paper.js';
import { dockProgress, watermarks } from '../src/reserve.js';
import { buildSanitizedChunksFromPages, prepareSpokenText } from '../src/sanitizer.js';
import { PriorityQueue } from '../src/session.js';

test('v4.3.0 two-column page with centered spanning title/figure reads Column 1 -> Column 2 strictly', () => {
  const rows = [
    { text: 'Quantum Sleep Decoding', left: 0.22, top: 0.06, right: 0.78, bottom: 0.10, fontSize: 18 },
    { text: 'Left col line 1 prose.', left: 0.08, top: 0.18, right: 0.46, bottom: 0.20, fontSize: 10 },
    { text: 'Right col line 1 prose.', left: 0.54, top: 0.18, right: 0.92, bottom: 0.20, fontSize: 10 },
    { text: 'Left col line 2 prose.', left: 0.08, top: 0.22, right: 0.46, bottom: 0.24, fontSize: 10 },
    { text: 'Right col line 2 prose.', left: 0.54, top: 0.22, right: 0.92, bottom: 0.24, fontSize: 10 },
    { text: 'Left col line 3 prose.', left: 0.08, top: 0.26, right: 0.46, bottom: 0.28, fontSize: 10 },
    { text: 'Right col line 3 prose.', left: 0.54, top: 0.26, right: 0.92, bottom: 0.28, fontSize: 10 },
    { text: 'Left col line 4 prose.', left: 0.08, top: 0.30, right: 0.46, bottom: 0.32, fontSize: 10 },
    { text: 'Right col line 4 prose.', left: 0.54, top: 0.30, right: 0.92, bottom: 0.32, fontSize: 10 },
  ];
  const ordered = regions(rows);
  assert.ok(ordered, 'Expected multi-column split below centered spanning title');
  const texts = ordered.map((r) => r.text);
  assert.equal(texts[0], 'Quantum Sleep Decoding');
  assert.ok(texts.indexOf('Left col line 4 prose.') < texts.indexOf('Right col line 1 prose.'));
});

test('v4.3.0 hard-masks Picture/Table spans (>=30% area or center) while preserving captions and Formula replacements', () => {
  assert.equal(DOCLAYOUT_INPUT_SIZE, 1024);
  assert.equal(DOCLAYOUT_MIN_CONF, 0.25);
  assert.equal(boxMasksRect({ left: 0.1, top: 0.2, right: 0.5, bottom: 0.4 }, { left: 0.42, top: 0.25, right: 0.62, bottom: 0.30 }), true);

  const lines = [
    { text: 'Intro paragraph.', left: 0.06, top: 0.10, right: 0.45, bottom: 0.14 },
    { text: '0 20 40 Axis Tick', left: 0.08, top: 0.20, right: 0.40, bottom: 0.24 },
    { text: 'Figure 1: Loss curve.', left: 0.06, top: 0.32, right: 0.45, bottom: 0.36 },
    { text: 'Cell 91.2 94.8', left: 0.08, top: 0.42, right: 0.40, bottom: 0.46 },
    { text: 'a + b = c (4)', left: 0.06, top: 0.54, right: 0.45, bottom: 0.58 },
    { text: 'x + y', left: 0.06, top: 0.64, right: 0.45, bottom: 0.68 },
    { text: 'Column two text.', left: 0.55, top: 0.12, right: 0.94, bottom: 0.16 },
  ];
  const boxes = [
    { layoutClass: 'text', left: 0.05, top: 0.08, right: 0.46, bottom: 0.28, columnIndex: 0 },
    { layoutClass: 'picture', left: 0.06, top: 0.18, right: 0.45, bottom: 0.29, columnIndex: 0 },
    { layoutClass: 'caption', left: 0.05, top: 0.30, right: 0.46, bottom: 0.38, columnIndex: 0 },
    { layoutClass: 'text', left: 0.05, top: 0.40, right: 0.46, bottom: 0.49, columnIndex: 0 },
    { layoutClass: 'table', left: 0.06, top: 0.40, right: 0.45, bottom: 0.48, columnIndex: 0 },
    { layoutClass: 'formula', left: 0.05, top: 0.52, right: 0.46, bottom: 0.60, columnIndex: 0 },
    { layoutClass: 'formula', left: 0.05, top: 0.62, right: 0.46, bottom: 0.70, columnIndex: 0 },
    { layoutClass: 'text', left: 0.54, top: 0.10, right: 0.95, bottom: 0.20, columnIndex: 1 },
  ];

  const mapped = mapLayoutBoxesToSpeech(lines, boxes, { skipFootnotes: true });
  assert.deepEqual(
    mapped.map((m) => m.text),
    [
      'Intro paragraph.',
      'Figure 1: Loss curve.',
      'See equation 4 in the paper.',
      'See the equation in the paper.',
      'Column two text.',
    ],
  );
  assert.equal(explainEquation('\\alpha + \\beta'), null);
  assert.equal(explainEquation('a + b = c'), 'See the equation in the paper.');
});

test('v4.3.0 LayoutBoxCache invalidates older schema versions and main.js uses v43 cache keys', () => {
  assert.equal(LAYOUT_CACHE_SCHEMA_VERSION, 'v43');
  const cache = new LayoutBoxCache('v42');
  cache.set('abc', 1, [{ layoutClass: 'text', left: 0, top: 0, right: 1, bottom: 1 }]);
  assert.ok(cache.get('abc', 1));
  cache.invalidateOldSchemas('v43');
  assert.equal(cache.get('abc', 1), null);

  const mainJs = readFileSync(resolve('src/main.js'), 'utf8');
  assert.ok(mainJs.includes("'geometry/v43/'"));
  assert.ok(mainJs.includes("'plan/v43/'"));
  assert.ok(!mainJs.includes("'geometry/v42/'"));
  assert.ok(!mainJs.includes("'plan/v42/'"));
  assert.ok(mainJs.includes('let lookaheadTargetSeconds = 60;'));
});

test('v4.3.0 normalizes ranges before punctuation stripping, strips superscript citations, keeps math exponents', () => {
  assert.equal(prepareSpokenText('7–10%'), '7 to 10 percent');
  assert.equal(prepareSpokenText('2020–2024'), '2020 to 2024');
  const cleaned = cleanRaisedSpans([
    { text: 'accuracy', left: 0.1, top: 0.2, right: 0.2, bottom: 0.22, fontSize: 12 },
    { text: '1,2', left: 0.201, top: 0.194, right: 0.22, bottom: 0.208, fontSize: 8 },
    { text: 'cm', left: 0.3, top: 0.2, right: 0.33, bottom: 0.22, fontSize: 12 },
    { text: '⁻³', left: 0.331, top: 0.194, right: 0.35, bottom: 0.208, fontSize: 8 },
    { text: '10', left: 0.4, top: 0.2, right: 0.42, bottom: 0.22, fontSize: 12 },
    { text: '5', left: 0.421, top: 0.194, right: 0.43, bottom: 0.208, fontSize: 8 },
  ]).map((x) => x.text).join(' ');
  assert.ok(!cleaned.includes('1,2'));
  assert.ok(cleaned.includes('cm^-3'));
  assert.ok(cleaned.includes('10^5'));
});

test('v4.3.0 workers prioritize WebGPU high-performance -> MT-WASM -> ST-WASM and log XY-Cut fallback', () => {
  const webTts = readFileSync(resolve('src/tts-worker.js'), 'utf8');
  const extTts = readFileSync(resolve('../extension/src/tts-worker.js'), 'utf8');
  const layoutW = readFileSync(resolve('src/layout.worker.js'), 'utf8');
  const extSide = readFileSync(resolve('../extension/src/sidepanel.js'), 'utf8');

  for (const src of [webTts, extTts]) {
    assert.ok(src.includes("powerPreference: 'high-performance'"));
    assert.ok(src.includes('crossOriginIsolated'));
    assert.ok(src.includes('numThreads'));
    assert.ok(!src.includes('speech' + 'Synthesis'));
  }
  assert.ok(layoutW.includes("type: 'diagnostic'"));
  assert.ok(layoutW.includes("fallback: 'xy-cut'"));
  assert.ok(extSide.includes('TARGET_BUFFER_MS = 60000'));
  assert.ok(extSide.includes('startBackgroundProducer'));
  assert.ok(extSide.includes('ensureWorker();'));
});

test('v4.3.0 Priority 0 queue jump, 60s reserve watermarks, and multi-page 1->2->3 progression', async () => {
  const q = new PriorityQueue();
  const order = [];
  let release;
  const active = q.run('p2', 2, () => new Promise((r) => (release = r)));
  const stale = q.run('p3', 2, () => order.push('stale'));
  q.dropPending();
  assert.equal(await stale, null);
  const urgent = q.run('jump', 0, () => order.push('jump'));
  release('done');
  await Promise.all([active, urgent]);
  assert.deepEqual(order, ['jump']);

  const wm = watermarks(60, 0.5, false, 8);
  assert.equal(wm.high, 60000);
  const dock = dockProgress(0, 4, 0.5, true, new Map(), false, 1500, 1);
  assert.equal(dock.label, '1s ready');

  const pages = [1, 2, 3].map((p) => ({
    pageNumber: p,
    lines:
      p === 1
        ? [
            { text: 'Multi Page Test', left: 0.1, top: 0.06, right: 0.9, bottom: 0.1, fontSize: 18 },
            { text: 'Abstract', left: 0.1, top: 0.2, right: 0.4, bottom: 0.22, fontSize: 12 },
            { text: 'Page one sentence.', left: 0.1, top: 0.24, right: 0.9, bottom: 0.26, fontSize: 10 },
          ]
        : [{ text: `Page ${p} sentence.`, left: 0.1, top: 0.2, right: 0.9, bottom: 0.22, fontSize: 10 }],
  }));
  const parsed = buildSanitizedChunksFromPages(pages);
  assert.deepEqual([...new Set(parsed.chunks.map((c) => c.pageNumber))], [1, 2, 3]);
});
