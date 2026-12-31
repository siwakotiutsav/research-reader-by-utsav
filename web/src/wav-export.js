/**
 * Client-side 16-bit mono PCM WAV Stitcher & Exporter for `/web` (and `/extension`).
 * Zero server uploads — stitches synthesized Kokoro PCM WAV buffers with clean
 * sentence (~280 ms) and section (~600 ms) silence gaps into one downloadable .wav file.
 */

export const DEFAULT_SENTENCE_GAP_MS = 280;
export const DEFAULT_SECTION_GAP_MS = 600;
export const DEFAULT_SAMPLE_RATE = 24000;

export function parseWavBuffer(buffer) {
  if (!(buffer instanceof ArrayBuffer) || buffer.byteLength < 44) return null;
  const view = new DataView(buffer);
  if (view.getUint32(0) !== 0x52494646 || view.getUint32(8) !== 0x57415645) return null;

  let sampleRate = DEFAULT_SAMPLE_RATE;
  let channels = 1;
  let bitsPerSample = 16;
  let pcm = null;

  for (let offset = 12; offset + 8 <= buffer.byteLength;) {
    const id = view.getUint32(offset);
    const size = view.getUint32(offset + 4, true);
    if (offset + 8 + size > buffer.byteLength) break;
    if (id === 0x666d7420 && size >= 16) {
      channels = view.getUint16(offset + 10, true);
      sampleRate = view.getUint32(offset + 12, true);
      bitsPerSample = view.getUint16(offset + 22, true);
    } else if (id === 0x64617461) {
      pcm = new Uint8Array(buffer, offset + 8, size);
      break;
    }
    offset += 8 + size + (size % 2);
  }
  if (!pcm || pcm.byteLength === 0) return null;
  return { sampleRate, channels, bitsPerSample, pcm };
}

function toMono16Bit(parsed) {
  if (parsed.channels === 1 && parsed.bitsPerSample === 16) return parsed.pcm;
  const src = new DataView(parsed.pcm.buffer, parsed.pcm.byteOffset, parsed.pcm.byteLength);
  const bytesPerSample = parsed.bitsPerSample / 8;
  const frameBytes = parsed.channels * bytesPerSample;
  if (frameBytes <= 0) return new Uint8Array(0);
  const frames = Math.floor(parsed.pcm.byteLength / frameBytes);
  const out = new Uint8Array(frames * 2);
  const dst = new DataView(out.buffer);
  for (let f = 0; f < frames; f++) {
    let sum = 0;
    for (let c = 0; c < parsed.channels; c++) {
      const pos = f * frameBytes + c * bytesPerSample;
      if (parsed.bitsPerSample === 16) sum += src.getInt16(pos, true) / 32768;
      else if (parsed.bitsPerSample === 32) sum += src.getFloat32(pos, true);
    }
    const clamped = Math.max(-1, Math.min(1, sum / parsed.channels));
    dst.setInt16(f * 2, Math.round(clamped * 32767), true);
  }
  return out;
}

/**
 * Stitches an array of `{ wavBuffer, isSectionBoundary }` into a single valid
 * 16-bit mono PCM `.wav` ArrayBuffer.
 */
export function stitchWavBuffers(
  items = [],
  { sentenceGapMs = DEFAULT_SENTENCE_GAP_MS, sectionGapMs = DEFAULT_SECTION_GAP_MS } = {}
) {
  const parts = [];
  let sampleRate = DEFAULT_SAMPLE_RATE;
  let totalDataBytes = 0;

  for (const item of items) {
    const buf = item?.wavBuffer || item;
    const parsed = parseWavBuffer(buf);
    if (!parsed) continue;
    if (parts.length === 0) sampleRate = parsed.sampleRate;
    const mono = toMono16Bit(parsed);
    if (mono.byteLength === 0) continue;

    if (parts.length > 0) {
      const gapMs = item?.isSectionBoundary ? sectionGapMs : sentenceGapMs;
      const silenceBytes = Math.floor((sampleRate * gapMs) / 1000) * 2;
      if (silenceBytes > 0) {
        parts.push(new Uint8Array(silenceBytes));
        totalDataBytes += silenceBytes;
      }
    }
    parts.push(mono);
    totalDataBytes += mono.byteLength;
  }

  const out = new Uint8Array(44 + totalDataBytes);
  const header = new DataView(out.buffer);
  header.setUint32(0, 0x52494646, false); // "RIFF"
  header.setUint32(4, 36 + totalDataBytes, true);
  header.setUint32(8, 0x57415645, false); // "WAVE"
  header.setUint32(12, 0x666d7420, false); // "fmt "
  header.setUint32(16, 16, true);
  header.setUint16(20, 1, true); // PCM
  header.setUint16(22, 1, true); // mono
  header.setUint32(24, sampleRate, true);
  header.setUint32(28, sampleRate * 2, true); // byteRate
  header.setUint16(32, 2, true); // blockAlign
  header.setUint16(34, 16, true); // bitsPerSample
  header.setUint32(36, 0x64617461, false); // "data"
  header.setUint32(40, totalDataBytes, true);

  let offset = 44;
  for (const part of parts) {
    out.set(part, offset);
    offset += part.byteLength;
  }
  return out.buffer;
}

export function buildExportFileName(title, mode = 'full') {
  const safe = String(title || 'research-paper')
    .trim()
    .replace(/[^A-Za-z0-9\-_ ]+/g, '')
    .replace(/\s+/g, '-')
    .toLowerCase()
    .slice(0, 48);
  return `${safe || 'research-paper'}-${String(mode).toLowerCase()}.wav`;
}

export function triggerWavDownload(wavArrayBuffer, fileName) {
  const blob = new Blob([wavArrayBuffer], { type: 'audio/wav' });
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = fileName;
  document.body.appendChild(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
  return blob;
}
