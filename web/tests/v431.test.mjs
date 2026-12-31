import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readdirSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';

test('v4.3.1 web & extension audio pipelines log t0->t4 and surface real errors (never silent fail)', () => {
  const webMain = readFileSync(resolve('src/main.js'), 'utf8');
  const webWorker = readFileSync(resolve('src/tts-worker.js'), 'utf8');
  const extSide = readFileSync(resolve('../extension/src/sidepanel.js'), 'utf8');
  const extWorker = readFileSync(resolve('../extension/src/tts-worker.js'), 'utf8');

  // t0 -> t4 diagnostics present end-to-end
  assert.ok(webMain.includes('t0=playTrigger'));
  assert.ok(webMain.includes('t1=chunkQueued'));
  assert.ok(webWorker.includes('t2=synthStart'));
  assert.ok(webWorker.includes('t3=pcmReturned'));
  assert.ok(webMain.includes('t4=audioStarted'));

  assert.ok(extSide.includes('t0=extPlayTrigger'));
  assert.ok(extSide.includes('t1=extChunkQueued'));
  assert.ok(extWorker.includes('t2=synthStart'));
  assert.ok(extWorker.includes('t3=pcmReturned'));
  assert.ok(extSide.includes('t4=extAudioStarted'));

  // Never silently stop on audio.play() rejection or worker crash
  assert.ok(!webMain.includes('currentAudio.play().catch(stopPlayback)'));
  assert.ok(!webMain.includes('audio.play().catch(stopPlayback)'));
  assert.ok(webMain.includes('showKokoroError(`Audio playback could not start:'));
  assert.ok(webMain.includes('ttsWorker.onerror = (event) =>'));
  assert.ok(extSide.includes('worker.onerror = (event) =>'));
  assert.ok(extSide.includes('showError(`Browser blocked or failed audio playback:'));
  assert.ok(extSide.includes('AudioClock'));

  // Strictly no browser OS voice fallback anywhere
  for (const src of [webMain, webWorker, extSide, extWorker]) {
    assert.ok(!src.includes('speech' + 'Synthesis'));
  }

  // AudioContext resume() is awaited inside the user gesture flow
  assert.ok(webMain.includes('await unlockPromise;'));
  assert.ok(extSide.includes('await unlockPromise;'));
});

test('v4.3.1 single-click does NOT interrupt playback; double-click jumps to paragraph', () => {
  const webMain = readFileSync(resolve('src/main.js'), 'utf8');
  assert.ok(webMain.includes("wrapper.addEventListener('dblclick'"));
  assert.ok(!webMain.includes("wrapper.addEventListener('click'"));
  assert.ok(webMain.includes('p.ondblclick = () =>'));
  assert.ok(!webMain.includes('p.onclick = () => jumpAndPlay(idx)'));
});

test('v4.3.1 extension bundles local WASM paths, numThreads config, error banner, and MV3 wasm-unsafe-eval CSP', () => {
  const webWorker = readFileSync(resolve('src/tts-worker.js'), 'utf8');
  const extWorker = readFileSync(resolve('../extension/src/tts-worker.js'), 'utf8');
  const extHtml = readFileSync(resolve('../extension/sidepanel.html'), 'utf8');
  const chromeManifest = JSON.parse(readFileSync(resolve('../extension/manifest.json'), 'utf8'));
  const fxManifest = JSON.parse(readFileSync(resolve('../extension/manifest.firefox.json'), 'utf8'));

  for (const w of [webWorker, extWorker]) {
    assert.ok(w.includes('env.wasmPaths = {'));
    assert.ok(w.includes('ort-wasm-simd-threaded.jsep.mjs'));
    assert.ok(w.includes('ort-wasm-simd-threaded.jsep.wasm'));
    assert.ok(w.includes("import('@huggingface/transformers')"));
    assert.ok(w.includes("self.addEventListener('unhandledrejection'"));
    assert.ok(w.includes("self.addEventListener('error'"));
  }

  assert.ok(extHtml.includes('id="ext-error-banner"'));
  assert.ok(extHtml.includes('id="ext-retry-btn"'));
  assert.ok(chromeManifest.content_security_policy?.extension_pages?.includes("'wasm-unsafe-eval'"));
  assert.ok(fxManifest.content_security_policy?.extension_pages?.includes("'wasm-unsafe-eval'"));

  const webAssets = resolve('dist/assets');
  if (existsSync(webAssets)) {
    const files = readdirSync(webAssets);
    assert.ok(files.some((f) => f.startsWith('ort-wasm-simd-threaded.jsep') && f.endsWith('.mjs')));
    assert.ok(files.some((f) => f.startsWith('ort-wasm-simd-threaded.jsep') && f.endsWith('.wasm')));
  }
  const extAssets = resolve('../extension/dist/assets');
  if (existsSync(extAssets)) {
    const files = readdirSync(extAssets);
    assert.ok(files.some((f) => f.startsWith('ort-wasm-simd-threaded.jsep') && f.endsWith('.mjs')));
    assert.ok(files.some((f) => f.startsWith('ort-wasm-simd-threaded.jsep') && f.endsWith('.wasm')));
  }
});
