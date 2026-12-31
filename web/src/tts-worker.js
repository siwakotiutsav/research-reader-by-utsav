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
  return loading ??= loadKokoro().catch(error => {
    loading = null;
    ttsInstance = null;
    throw error;
  });
}

async function loadKokoro() {
  if (ttsInstance) return { tts: ttsInstance, backend: activeBackend };
  const { KokoroTTS,env } = await import('kokoro-js');
  // Resolve matching ONNX binaries from the precached production bundle.
  env.wasmPaths={
    mjs:new URL('../node_modules/onnxruntime-web/dist/ort-wasm-simd-threaded.jsep.mjs',import.meta.url).href,
    wasm:new URL('../node_modules/onnxruntime-web/dist/ort-wasm-simd-threaded.jsep.wasm',import.meta.url).href,
  };
  const loadingStarted=performance.now();

  const hasWebGpu = typeof navigator !== 'undefined' && 'gpu' in navigator;
  const isolated = typeof self !== 'undefined' && self.crossOriginIsolated === true;
  if (!isolated) {
    self.postMessage({
      type: 'diagnostic',
      level: 'info',
      message: 'crossOriginIsolated is false — WASM will run single-threaded (add COOP/COEP headers to enable multi-threaded WASM).',
    });
  }
  let chosenDevice = 'wasm';
  if (hasWebGpu) {
    try {
      const adapter = await navigator.gpu.requestAdapter({ powerPreference: 'high-performance' });
      if (adapter) chosenDevice = 'webgpu';
    } catch {
      chosenDevice = 'wasm';
    }
  }
  const tierLabel =
    chosenDevice === 'webgpu'
      ? 'WebGPU'
      : isolated
        ? 'WASM (Multi-Threaded)'
        : 'WASM (Single-Threaded)';

  self.postMessage({
    type: 'status',
    stage: `Loading Kokoro-82M-v1.0-ONNX (${tierLabel})...`,
    progress: 0.08,
  });

  try {
    ttsInstance = await KokoroTTS.from_pretrained('onnx-community/Kokoro-82M-v1.0-ONNX', {
      dtype: chosenDevice === 'webgpu' ? 'fp16' : 'q8',
      device: chosenDevice,
      progress_callback: (info) => {
        if (info && typeof info.progress === 'number') {
          self.postMessage({
            type: 'status',
            stage: `Caching Kokoro model (${Math.round(info.progress)}%)...`,
            progress: Math.min(0.98, Math.max(0.05, info.progress / 100)),
          });
        }
      },
    });
    activeBackend = tierLabel;
  } catch {
    // Fallback if fp16/WebGPU shader compile fails (still Kokoro af_heart!)
    try {
      if (chosenDevice === 'webgpu') {
        ttsInstance = await KokoroTTS.from_pretrained('onnx-community/Kokoro-82M-v1.0-ONNX', {
          dtype: 'q8',
          device: 'webgpu',
        });
        activeBackend = 'WebGPU';
      } else {
        throw new Error('use-wasm');
      }
    } catch {
      ttsInstance = await KokoroTTS.from_pretrained('onnx-community/Kokoro-82M-v1.0-ONNX', {
        dtype: 'q8',
        device: 'wasm',
      });
      activeBackend = isolated ? 'WASM (Multi-Threaded)' : 'WASM (Single-Threaded)';
    }
  }

  const warmupStarted=performance.now();
  let warmedUp=false;
  // Run a tiny silent 1-word warmup synthesis right after load so WebGPU / WASM
  // kernels and shaders are compiled & allocated BEFORE the user imports any PDF!
  try {
    self.postMessage({
      type: 'status',
      stage: `Warming Engine (${activeBackend} shaders)...`,
      progress: 0.99,
    });
    await ttsInstance.generate('Ready.', { voice: 'af_heart', speed: 1.0 });
    warmedUp=true;
  } catch {
    // Non-fatal warmup fallback
  }

  self.postMessage({
    type: 'ready',
    backend: activeBackend,
    warmedUp,loadMs:warmupStarted-loadingStarted,warmupMs:performance.now()-warmupStarted,
  });
  return { tts: ttsInstance, backend: activeBackend };
}

async function handle(event){
  const msg = event.data || {};
  if (msg.type === 'cancel') {
    activeEpoch=msg.epoch??activeEpoch+1;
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
      const start=performance.now(); const audio = await tts.generate(text, { voice, speed });
      if (epoch < activeEpoch) {
        self.postMessage({ type: 'result', requestId, cancelled: true });
        return;
      }
      const blob = audio.toBlob();
      const buf = await blob.arrayBuffer();
      self.postMessage(
        { type: 'result', requestId, ok: true, inferenceMs:performance.now()-start, wavBuffer: buf },
        [buf]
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
};

// Cancellation drops queued work. A running ONNX call must settle first.
let inference=Promise.resolve();
self.onmessage=event=>{
  if(event.data?.type!=='synthesize')return void handle(event);
  inference=inference.then(()=>handle(event),()=>handle(event));
};
