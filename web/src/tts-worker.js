import { validatedEngine } from './pcm.js';
let preference = 'auto';
/**
 * Dedicated Web Worker running Kokoro-82M-v1.0-ONNX 100% locally in-browser
 * via kokoro-js / @huggingface/transformers on WebGPU with automatic WASM
 * fallback. Model weights are cached locally in the browser Cache API so
 * returning users never re-download them.
 */

let ttsInstance = null;
let activeBackend = 'loading';
let activeEpoch = 0;

let loading;
function ensureKokoroLoaded() {
  return (loading ??= loadKokoro().catch((error) => {
    loading = null;
    ttsInstance = null;
    throw error;
  }));
}

async function loadKokoro() {
  if (ttsInstance) return { tts: ttsInstance, backend: activeBackend };
  const { KokoroTTS, env } = await import('kokoro-js');
  // Resolve matching ONNX binaries from the precached production bundle.
  env.wasmPaths = {
    mjs: new URL(
      '../node_modules/onnxruntime-web/dist/ort-wasm-simd-threaded.jsep.mjs',
      import.meta.url,
    ).href,
    wasm: new URL(
      '../node_modules/onnxruntime-web/dist/ort-wasm-simd-threaded.jsep.wasm',
      import.meta.url,
    ).href,
  };
  const loadingStarted = performance.now();

  const candidates = [];
  // Conservative Auto on unverified adapters. WebGPU must be explicitly selected.
  if (preference === 'webgpu' && navigator.gpu) {
    try {
      const adapter = await navigator.gpu.requestAdapter({
        powerPreference: 'high-performance',
      });
      if (adapter) {
        candidates.push({ device: 'webgpu', dtype: 'q8' });
        if (adapter.features.has('shader-f16'))
          candidates.push({ device: 'webgpu', dtype: 'fp16' });
      }
    } catch {}
  }
  candidates.push({ device: 'wasm', dtype: 'q8' });
  ttsInstance = await validatedEngine(
    candidates,
    async ({ device, dtype }) => {
      const label = (device === 'wasm' ? 'CPU/WASM' : 'WebGPU') + ' ' + dtype;
      self.postMessage({ type: 'status', stage: 'Loading Kokoro ' + label });
      const engine = await KokoroTTS.from_pretrained(
        'onnx-community/Kokoro-82M-v1.0-ONNX',
        { device, dtype },
      );
      self.postMessage({ type: 'status', stage: 'Checking Kokoro ' + label });
      return engine;
    },
    ({ device, dtype }, warmupMs) => {
      activeBackend = (device === 'wasm' ? 'CPU/WASM' : 'WebGPU') + ' ' + dtype;
      self.postMessage({
        type: 'ready',
        backend: activeBackend,
        warmedUp: true,
        loadMs: performance.now() - loadingStarted - warmupMs,
        warmupMs,
      });
    },
  );
  return { tts: ttsInstance, backend: activeBackend };
}

async function handle(event) {
  const msg = event.data || {};
  if (msg.preference) preference = msg.preference;
  if (msg.type === 'cancel') {
    activeEpoch = msg.epoch ?? activeEpoch + 1;
    return;
  }

  if (msg.type === 'init') {
    try {
      await ensureKokoroLoaded();
    } catch (err) {
      self.postMessage({ type: 'error', error: String(err) });
    }
    return;
  }

  if (msg.type === 'synthesize') {
    const { requestId, epoch, text, voice = 'af_heart', speed = 1.0 } = msg;
    if (epoch < activeEpoch) {
      self.postMessage({ type: 'result', requestId, cancelled: true });
      return;
    }
    try {
      const { tts } = await ensureKokoroLoaded();
      if (epoch < activeEpoch) {
        self.postMessage({ type: 'result', requestId, cancelled: true });
        return;
      }
      const start = performance.now();
      const buf = await tts(text, { voice, speed });
      if (epoch < activeEpoch) {
        self.postMessage({ type: 'result', requestId, cancelled: true });
        return;
      }

      self.postMessage(
        {
          type: 'result',
          requestId,
          ok: true,
          inferenceMs: performance.now() - start,
          wavBuffer: buf,
        },
        [buf],
      );
    } catch (err) {
      self.postMessage({
        type: 'result',
        requestId,
        ok: false,
        error: String(err),
      });
    }
  }
}

// Cancellation drops queued work. A running ONNX call must settle first.
let inference = Promise.resolve();
self.onmessage = (event) => {
  if (event.data?.type !== 'synthesize') return void handle(event);
  inference = inference.then(
    () => handle(event),
    () => handle(event),
  );
};
