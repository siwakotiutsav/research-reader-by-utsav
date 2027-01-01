import { validatedEngine } from '../../web/src/pcm.js';

/**
 * Dedicated Web Worker running Kokoro-82M-v1.0-ONNX 100% locally inside the
 * Browser Side Panel Extension:
 * - WebGPU (`powerPreference: 'high-performance'`) first
 * - Multi-threaded WASM (`q8`) when cross-origin isolated
 * - Single-threaded WASM (`q8`) final fallback
 * - Silent 1-word kernel warmup at launch (never cold-starts on click)
 * - Serialized queue with epoch-based cancellation; no browser OS voice fallback
 */

let ttsInstance = null;
let activeBackend = 'loading';
let activeEpoch = 0;
let loading;

self.addEventListener('error', (event) => {
  self.postMessage({
    type: 'error',
    error: event?.message || String(event?.error || 'Unhandled extension worker error'),
  });
});
self.addEventListener('unhandledrejection', (event) => {
  self.postMessage({
    type: 'error',
    error: String(event?.reason || 'Unhandled extension worker rejection'),
  });
});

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
  let ortWasmEnv = null;
  try {
    const tf = await import('@huggingface/transformers');
    ortWasmEnv = tf?.env?.backends?.onnx?.wasm || null;
  } catch {
    ortWasmEnv = env?.backends?.onnx?.wasm || null;
  }
  // Override CDN wasmPaths with locally bundled ONNX binaries so MV3 CSP allows loading.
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
  if (typeof navigator !== 'undefined' && navigator.gpu) {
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
    } catch {
      // fall through to WASM candidates
    }
  }
  const canMultiThread =
    typeof crossOriginIsolated !== 'undefined' && crossOriginIsolated === true;
  const hwThreads = Math.min(
    4,
    Math.max(2, (typeof navigator !== 'undefined' && navigator.hardwareConcurrency) || 2),
  );
  if (canMultiThread) {
    candidates.push({ device: 'wasm', dtype: 'q8', threads: hwThreads });
  } else {
    console.warn(
      '[RR Audio] crossOriginIsolated is false — using single-threaded WASM (q8) in extension worker.',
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
      self.postMessage({
        type: 'status',
        stage: `Loading Kokoro-82M (${modeTag} ${dtype})...`,
        progress: 0.1,
      });
      const engine = await KokoroTTS.from_pretrained(
        'onnx-community/Kokoro-82M-v1.0-ONNX',
        { device, dtype },
      );
      self.postMessage({
        type: 'status',
        stage: `Warming Kokoro-82M (${modeTag} ${dtype})...`,
        progress: 0.85,
      });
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

let inference = Promise.resolve();
self.onmessage = (event) => {
  if (event.data?.type !== 'synthesize') return void handle(event);
  inference = inference.then(
    () => handle(event),
    () => handle(event),
  );
};
