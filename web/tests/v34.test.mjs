import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { applyMicroChunkStart } from '../src/reserve.js';

test('Micro-chunk start keeps Chunk 0 intact and caps first 3 body chunks at <= 155 chars', () => {
  const longSentence =
    'This study investigates automated multi-modal sleep stage classification across five independent hospital cohorts, evaluating transformer architectures with cross-attention mechanisms and demonstrating substantial accuracy improvements over conventional baselines.';
  const chunks = [
    { id: 0, kind: 'title', displayText: 'Adaptive Sleep Models. By Utsav Siwakoti et al.', spokenText: 'Adaptive Sleep Models. By Utsav Siwakoti et al.' },
    { id: 1, kind: 'sentence', displayText: longSentence, spokenText: longSentence },
    { id: 2, kind: 'sentence', displayText: longSentence, spokenText: longSentence },
  ];
  const out = applyMicroChunkStart(chunks, { maxChars: 155, microCount: 3 });
  assert.equal(out[0].kind, 'title');
  assert.equal(out[0].displayText, chunks[0].displayText);
  assert.ok(out[1].displayText.length <= 155);
  assert.ok(out[2].displayText.length <= 155);
  assert.ok(out.length > chunks.length);
});

test('Strict Kokoro-only policy: zero window.speechSynthesis fallback in web/src and extension/src', () => {
  const webMain = readFileSync(resolve('src/main.js'), 'utf8');
  const extPanel = readFileSync(resolve('../extension/src/sidepanel.js'), 'utf8');
  assert.ok(!webMain.includes('window.speechSynthesis'));
  assert.ok(!webMain.includes('SpeechSynthesisUtterance'));
  assert.ok(!extPanel.includes('window.speechSynthesis'));
  assert.ok(!extPanel.includes('SpeechSynthesisUtterance'));
});

test('Dedicated Kokoro worker logs crossOriginIsolated diagnostic and never imports PDF.js', () => {
  const workerSrc = readFileSync(resolve('src/tts-worker.js'), 'utf8');
  assert.ok(workerSrc.includes('crossOriginIsolated'));
  assert.ok(!workerSrc.includes('pdfjs-dist'));
});
