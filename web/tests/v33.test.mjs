import test from 'node:test';
import assert from 'node:assert/strict';

import {
  dockProgress,
  durationMs,
  MIN_READY_CHUNKS,
  needsMoreBuffer,
  TARGET_BUFFER_MS,
} from '../src/reserve.js';
import {
  buildExportFileName,
  parseWavBuffer,
  stitchWavBuffers,
} from '../src/wav-export.js';
import { detectBrowserExtensionInfo } from '../src/downloads.js';

function makePcmWav(sampleRate = 24000, ms = 2000) {
  const samples = Math.floor((sampleRate * ms) / 1000);
  const dataBytes = samples * 2;
  const buf = new ArrayBuffer(44 + dataBytes);
  const view = new DataView(buf);
  view.setUint32(0, 0x52494646, false);
  view.setUint32(4, 36 + dataBytes, true);
  view.setUint32(8, 0x57415645, false);
  view.setUint32(12, 0x666d7420, false);
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true);
  view.setUint16(22, 1, true);
  view.setUint32(24, sampleRate, true);
  view.setUint32(28, sampleRate * 2, true);
  view.setUint16(32, 2, true);
  view.setUint16(34, 16, true);
  view.setUint32(36, 0x64617461, false);
  view.setUint32(40, dataBytes, true);
  return buf;
}

test('Buffer calculation includes active remaining ms and targets >= 4 chunks / 35s', () => {
  assert.ok(TARGET_BUFFER_MS >= 35000);
  assert.ok(MIN_READY_CHUNKS >= 4);
  const wav5s = makePcmWav(24000, 5000);
  assert.equal(durationMs(wav5s), 5000);

  const q = new Map([[1, wav5s], [2, wav5s]]);
  const dock = dockProgress(0, 8, 0.5, true, q, false, 3000);
  assert.equal(dock.secondsAhead, 13);
  assert.equal(dock.label, '13s ready');
  assert.equal(dock.low, false);
  assert.equal(needsMoreBuffer(q, 1, 8, 0.5, false, 3000), true);
});

test('Client-side Export WAV stitches 16-bit mono PCM buffers with section silence gaps', () => {
  const a = makePcmWav(24000, 1000);
  const b = makePcmWav(24000, 1000);
  const merged = stitchWavBuffers([
    { wavBuffer: a },
    { wavBuffer: b, isSectionBoundary: true },
  ]);
  const parsed = parseWavBuffer(merged);
  assert.ok(parsed);
  assert.equal(parsed.channels, 1);
  assert.equal(parsed.bitsPerSample, 16);
  assert.equal(durationMs(merged), 2600);
  assert.equal(buildExportFileName('Sleep Paper v2!', 'podcast'), 'sleep-paper-v2-podcast.wav');
});

test('Extension browser detection provides correct copy URL for Chrome, Edge, Brave, and Firefox', () => {
  assert.equal(detectBrowserExtensionInfo({ userAgent: 'Chrome/132.0' }).extensionsUrl, 'chrome://extensions');
  assert.equal(detectBrowserExtensionInfo({ userAgent: 'Edg/132.0' }).extensionsUrl, 'edge://extensions');
  assert.equal(detectBrowserExtensionInfo({ userAgent: 'Brave/132.0' }).extensionsUrl, 'brave://extensions');
  assert.equal(
    detectBrowserExtensionInfo({ userAgent: 'Firefox/134.0' }).extensionsUrl,
    'about:debugging#/runtime/this-firefox'
  );
});
