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

self.addEventListener('error', (event) => {
  self.postMessage({
    type: 'error',
    error: event?.message || String(event?.error || 'Unhandled worker error'),
  });
});
self.addEventListener('unhandledrejection', (event) => {
  self.postMessage({
    type: 'error',
    error: String(event?.reason || 'Unhandled worker promise rejection'),
  });
});

let loading;
function ensureKokoroLoaded() {
  return (loading ??= loadKokoro().catch((error) => {
    loading = null;
    ttsInstance = null;
    throw error;
  }));
}

function getWavStats(buf) {
  if (!(buf instanceof ArrayBuffer) || buf.byteLength < 44) {
    return { sampleRate: 0, samples: 0, durationMs: 0 };
  }
  const view = new DataView(buf);
  const sampleRate = view.getUint32(24, true);
  const dataBytes = view.getUint32(40, true);
  const samples = Math.floor(dataBytes / 2);
  const durationMs = sampleRate > 0 ? Math.round((samples / sampleRate) * 1000) : 0;
  return { sampleRate, samples, durationMs };
}

async function loadKokoro() {
  if (ttsInstance) return { tts: ttsInstance, backend: activeBackend };
  const { KokoroTTS, env } = await import('kokoro-js');
  let ortWasmEnv = null;
  try {
    const tf = await import('@huggingface/transformers');
    ortWasmEnv = tf?.env?.backends?.onnx?.wasm || null;
  } catch {
    ortWasmEnv = env?.backends?.onnx?.wasm || null;
  }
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
  // Prefer high-performance WebGPU, then multi-threaded WASM q8 (when isolated), then single-threaded WASM q8.
  if (preference !== 'wasm' && typeof navigator !== 'undefined' && navigator.gpu) {
    try {
      const adapter = await navigator.gpu.requestAdapter({
        powerPreference: 'high-performance',
      });
      if (adapter) {
        candidates.push({ device: 'webgpu', dtype: 'q8', threads: 1 });
        if (adapter.features.has('shader-f16')) {
          candidates.push({ device: 'webgpu', dtype: 'fp16', threads: 1 });
        }
      }
    } catch {}
  }
  const canMultiThread =
    typeof crossOriginIsolated !== 'undefined' && crossOriginIsolated === true;
  const hwThreads = Math.min(4, Math.max(2, (typeof navigator !== 'undefined' && navigator.hardwareConcurrency) || 2));
  if (canMultiThread) {
    candidates.push({ device: 'wasm', dtype: 'q8', threads: hwThreads });
  } else {
    console.warn(
      '[RR Audio] crossOriginIsolated is false — using single-threaded WASM (q8). Serve with COOP/COEP headers for multi-threaded WASM.',
    );
  }
  candidates.push({ device: 'wasm', dtype: 'q8', threads: 1 });

  ttsInstance = await validatedEngine(
    candidates,
    async ({ device, dtype, threads }) => {
      if (device === 'wasm' && ortWasmEnv) {
        ortWasmEnv.numThreads = threads || 1;
      } else if (device === 'wasm' && env?.backends?.onnx?.wasm) {
        env.backends.onnx.wasm.numThreads = threads || 1;
      }
      const modeTag =
        device === 'wasm'
          ? threads > 1
            ? `CPU/WASM-MT(${threads})`
            : 'CPU/WASM'
          : 'WebGPU';
      const label = `${modeTag} ${dtype}`;
      self.postMessage({ type: 'status', stage: 'Loading Kokoro ' + label });
      const engine = await KokoroTTS.from_pretrained(
        'onnx-community/Kokoro-82M-v1.0-ONNX',
        { device, dtype },
      );
      self.postMessage({ type: 'status', stage: 'Checking Kokoro ' + label });
      return engine;
    },
    ({ device, dtype, threads }, warmupMs) => {
      const modeTag =
        device === 'wasm'
          ? threads > 1
            ? `CPU/WASM-MT(${threads})`
            : 'CPU/WASM'
          : 'WebGPU';
      activeBackend = `${modeTag} ${dtype}`;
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
      msg.diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t2=synthStart req=${requestId} chars=${text.length} voice=${voice} backend=${activeBackend}`);
      const buf = await tts(text, { voice, speed });
      if (epoch < activeEpoch) {
        self.postMessage({ type: 'result', requestId, cancelled: true });
        return;
      }
      const stats = getWavStats(buf);
      const inferenceMs = performance.now() - start;
      msg.diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t3=pcmReturned req=${requestId} samples=${stats.samples} sampleRate=${stats.sampleRate} durationMs=${stats.durationMs} inferMs=${Math.round(inferenceMs)}`);

      self.postMessage(
        {
          type: 'result',
          requestId,
          ok: true,
          inferenceMs,
          sampleRate: stats.sampleRate,
          samples: stats.samples,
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
