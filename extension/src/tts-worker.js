/**
 * Dedicated Web Worker running Kokoro-82M-v1.0-ONNX 100% locally inside the
 * Browser Side Panel Extension (WebGPU with automatic WASM fallback).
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
  const { KokoroTTS } = await import('kokoro-js');

  let chosenDevice = 'wasm';
  if (typeof navigator !== 'undefined' && 'gpu' in navigator) {
    try {
      const adapter = await navigator.gpu.requestAdapter({ powerPreference: 'high-performance' });
      if (adapter) chosenDevice = 'webgpu';
    } catch {
      chosenDevice = 'wasm';
    }
  }

  self.postMessage({
    type: 'status',
    stage: `Loading Kokoro-82M (${chosenDevice.toUpperCase()})...`,
    progress: 0.1,
  });

  try {
    ttsInstance = await KokoroTTS.from_pretrained('onnx-community/Kokoro-82M-v1.0-ONNX', {
      dtype: chosenDevice === 'webgpu' ? 'fp16' : 'q8',
      device: chosenDevice,
    });
    activeBackend = chosenDevice.toUpperCase();
  } catch {
    ttsInstance = await KokoroTTS.from_pretrained('onnx-community/Kokoro-82M-v1.0-ONNX', {
      dtype: 'q8',
      device: 'wasm',
    });
    activeBackend = 'WASM';
  }

  self.postMessage({ type: 'ready', backend: activeBackend });
  return { tts: ttsInstance, backend: activeBackend };
}

self.onmessage = async (event) => {
  const msg = event.data || {};
  if (msg.type === 'cancel') {
    activeEpoch++;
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
      const audio = await tts.generate(text, { voice, speed });
      const buf = await audio.toBlob().arrayBuffer();
      self.postMessage({ type: 'result', requestId, ok: true, wavBuffer: buf }, [buf]);
    } catch (err) {
      self.postMessage({ type: 'result', requestId, ok: false, error: String(err) });
    }
  }
};
