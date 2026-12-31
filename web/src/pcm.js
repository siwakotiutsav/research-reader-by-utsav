// Kokoro v1.0 produces mono Float32 at 24 kHz. Reject suspect inference
// before encoding or caching. No filtering, resampling or automatic gain.
export function encodeSpeech({ audio, sampling_rate: hz }) {
  if (
    hz !== 24000 ||
    !(audio instanceof Float32Array) ||
    audio.length < hz / 20 ||
    audio.length > hz * 300
  )
    throw Error('Invalid Kokoro sample rate or length');
  validateSamples(audio, 1);
  const wav = new ArrayBuffer(44 + audio.length * 2),
    v = new DataView(wav);
  for (const [i, n] of [
    [0, 0x52494646],
    [8, 0x57415645],
    [12, 0x666d7420],
    [36, 0x64617461],
  ])
    v.setUint32(i, n);
  for (const [i, n] of [
    [4, wav.byteLength - 8],
    [16, 16],
    [24, hz],
    [28, hz * 2],
    [40, audio.length * 2],
  ])
    v.setUint32(i, n, true);
  for (const [i, n] of [
    [20, 1],
    [22, 1],
    [32, 2],
    [34, 16],
  ])
    v.setUint16(i, n, true);
  for (let i = 0; i < audio.length; i++)
    v.setInt16(
      44 + 2 * i,
      Math.max(-32768, Math.min(32767, Math.round(audio[i] * 32768))),
      true,
    );
  return wav;
}

// 4.2.0 stored RawAudio.toBlob() as IEEE float. Validate before offline reuse.
export function legacySpeech(wav) {
  if (!(wav instanceof ArrayBuffer) || wav.byteLength < 48) return null;
  const v = new DataView(wav);
  if (
    v.getUint32(0) !== 0x52494646 ||
    v.getUint32(8) !== 0x57415645 ||
    v.getUint32(12) !== 0x666d7420 ||
    v.getUint32(36) !== 0x64617461 ||
    v.getUint16(20, true) !== 3 ||
    v.getUint16(22, true) !== 1 ||
    v.getUint16(34, true) !== 32 ||
    v.getUint32(40, true) !== wav.byteLength - 44
  )
    return null;
  try {
    return encodeSpeech({
      audio: new Float32Array(wav, 44),
      sampling_rate: v.getUint32(24, true),
    });
  } catch {
    return null;
  }
}

export async function validatedEngine(candidates, load, report) {
  let engine, selected;
  async function open() {
    while (candidates.length) {
      selected = candidates.shift();
      try {
        engine = await load(selected);
        const started = performance.now();
        encodeSpeech(
          await engine.generate('Ready.', { voice: 'af_heart', speed: 1 }),
        );
        report(selected, performance.now() - started);
        return;
      } catch (error) {
        await discard(error);
        if (!candidates.length) throw error;
      }
    }
  }
  async function discard(error) {
    console.warn('Kokoro rejected', selected, error);
    try {
      await engine?.model?.dispose?.();
    } catch {}
    engine = null;
  }
  await open();
  return async (text, options) => {
    if (!engine) throw Error('Retry Kokoro');
    try {
      return encodeSpeech(await engine.generate(text, options));
    } catch (error) {
      if (!candidates.length) throw error;
      const wasGpu = selected.device === 'webgpu';
      await discard(error);
      // A kernel can succeed at warm-up and fail for another input shape.
      if (wasGpu) {
        candidates = candidates.filter((c) => c.device === 'wasm');
      }
      if (!candidates.length) throw error;
      await open();
      return encodeSpeech(await engine.generate(text, options));
    }
  };
}

function validateSamples(audio, scale) {
  let power = 0,
    delta = 0,
    sum = 0,
    clipped = 0,
    previous = 0,
    peak = 0;
  for (let i = 0; i < audio.length; i++) {
    const x = audio[i] / scale;
    if (!Number.isFinite(x)) throw Error('Non-finite Kokoro output');
    peak = Math.max(peak, Math.abs(x));
    if (Math.abs(x) >= 1) clipped++;
    power += x * x;
    sum += x;
    delta += (x - previous) ** 2;
    previous = x;
  }
  const rms = Math.sqrt(power / audio.length);
  // Broadband noise has first-difference energy near twice signal energy.
  // These are gross corruption checks, not a measure of intelligibility.
  if (
    rms < 0.0001 ||
    rms > 0.5 ||
    peak > 1.5 ||
    clipped > audio.length * 0.005 ||
    Math.abs(sum / audio.length) > rms * 0.45 ||
    delta / power > 1.55
  )
    throw Error('Suspect Kokoro output (silence, clipping, DC or noise)');
}

// The cache stores immutable canonical WAVs. Scan each buffer only once.
const verified = new WeakSet();
export function isWav(buffer) {
  if (verified.has(buffer)) return true;
  if (!(buffer instanceof ArrayBuffer) || buffer.byteLength < 44) return false;
  const v = new DataView(buffer),
    hz = v.getUint32(24, true);
  if (
    v.getUint32(0) !== 0x52494646 ||
    v.getUint32(8) !== 0x57415645 ||
    v.getUint32(12) !== 0x666d7420 ||
    v.getUint32(36) !== 0x64617461 ||
    v.getUint32(16, true) !== 16 ||
    v.getUint32(4, true) + 8 !== buffer.byteLength ||
    v.getUint16(20, true) !== 1 ||
    v.getUint16(22, true) !== 1 ||
    hz < 8000 ||
    hz > 48000 ||
    v.getUint32(28, true) !== hz * 2 ||
    v.getUint16(32, true) !== 2 ||
    v.getUint16(34, true) !== 16 ||
    v.getUint32(40, true) !== buffer.byteLength - 44 ||
    buffer.byteLength % 2 ||
    buffer.byteLength < 44 + hz / 10 ||
    buffer.byteLength > 44 + hz * 600
  )
    return false;
  try {
    validateSamples(new Int16Array(buffer, 44), 32768);
    verified.add(buffer);
    return true;
  } catch {
    return false;
  }
}
