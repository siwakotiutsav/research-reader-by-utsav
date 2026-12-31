import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { applyMicroChunkStart } from '../src/reserve.js';
import { prepareSpokenText } from '../src/sanitizer.js';

test('v4.4.0 splits opening body sentences at clause boundaries (~50-100 chars) for instant TTFB, then keeps full sentences', () => {
  const s1 =
    'Across four independent clinical cohorts evaluated in this study, our streaming acoustic model cut latency in half while preserving natural cadence.';
  const s2 =
    'Later paragraphs should remain complete natural sentences without unnecessary breaks, even when they include commas or semicolons throughout the prose.';
  const chunks = applyMicroChunkStart([
    {
      kind: 'title',
      sourceId: 't0',
      displayText: 'Fast Paper. By Utsav et al.',
      spokenText: 'Fast Paper. By Utsav et al.',
    },
    {
      kind: 'sentence',
      sourceId: 's1',
      displayText: s1,
      spokenText: prepareSpokenText(s1),
    },
    {
      kind: 'sentence',
      sourceId: 's2',
      displayText: s2,
      spokenText: prepareSpokenText(s2),
    },
    {
      kind: 'sentence',
      sourceId: 's3',
      displayText: s2,
      spokenText: prepareSpokenText(s2),
    },
    {
      kind: 'sentence',
      sourceId: 's4',
      displayText: s2,
      spokenText: prepareSpokenText(s2),
    },
  ]);

  assert.equal(chunks[0].kind, 'title');
  assert.ok(chunks[1].displayText.length <= 105, `Expected short opening clause, got ${chunks[1].displayText.length}`);
  assert.ok(chunks[1].displayText.endsWith(','));
  assert.equal(chunks.at(-1).displayText, s2, 'Expected later sentences to remain full natural sentences');
});

test('v4.4.0 workers warn when crossOriginIsolated is false and keep Return to Text + Settings persistence wired', () => {
  const webWorker = readFileSync(resolve('src/tts-worker.js'), 'utf8');
  const extWorker = readFileSync(resolve('../extension/src/tts-worker.js'), 'utf8');
  const webHtml = readFileSync(resolve('index.html'), 'utf8');
  const webMain = readFileSync(resolve('src/main.js'), 'utf8');

  for (const w of [webWorker, extWorker]) {
    assert.ok(w.includes('crossOriginIsolated is false'));
    assert.ok(!w.includes('speech' + 'Synthesis'));
  }

  assert.ok(webHtml.includes('id="return-to-text-btn"'));
  assert.ok(webHtml.includes('Return to Text'));
  assert.ok(webMain.includes('syncReturnToTextPill'));
  assert.ok(webMain.includes("localStorage.setItem('rr-buffer-target'"));
  assert.ok(webMain.includes("localStorage.setItem('rr-palette'"));
  assert.ok(webMain.includes("localStorage.setItem('rr-theme-mode'"));
  assert.ok(webMain.includes('settings-backend-badge'));
  assert.ok(!webMain.includes('speech' + 'Synthesis'));
});
