// Kokoro PCM WAV duration. Walks RIFF chunks and computes samples / sampleRate.
export const TARGET_BUFFER_MS = 35000;
export const MIN_READY_CHUNKS = 4;

export function durationMs(wav) {
  if (!(wav instanceof ArrayBuffer) || wav.byteLength < 44) return 0;
  const view = new DataView(wav);
  if (view.getUint32(0) !== 0x52494646 || view.getUint32(8) !== 0x57415645) return 0;
  let byteRate = 0;
  for (let i = 12; i + 8 <= wav.byteLength;) {
    const length = view.getUint32(i + 4, true);
    if (i + 8 + length > wav.byteLength) return 0;
    const name = view.getUint32(i);
    if (name === 0x666d7420 && length >= 16) {
      const channels = view.getUint16(i + 10, true);
      const sampleRate = view.getUint32(i + 12, true);
      const declaredByteRate = view.getUint32(i + 16, true);
      const bitsPerSample = view.getUint16(i + 22, true);
      const computed = sampleRate * channels * (bitsPerSample / 8);
      byteRate = computed > 0 ? computed : declaredByteRate;
    }
    if (name === 0x64617461 && byteRate > 0) {
      return Math.round((1000 * length) / byteRate);
    }
    i += 8 + length + (length % 2);
  }
  return 0;
}

export function readyCount(buffer, first, limit = 32) {
  let n = 0;
  for (let i = first; i < first + limit && buffer.has(i); i++) {
    if (durationMs(buffer.get(i)) <= 0) break;
    n++;
  }
  return n;
}

export function readyMs(buffer, first, activeRemainingMs = 0) {
  let ms = activeRemainingMs > 0 ? activeRemainingMs : 0;
  for (let i = first; i < first + 32 && buffer.has(i); i++) {
    ms += durationMs(buffer.get(i));
  }
  return ms;
}

export function targetMs(ratio, missed) {
  if (missed || ratio >= 0.85) return 60000;
  return ratio >= 0.45 ? 45000 : TARGET_BUFFER_MS;
}

export function needsMoreBuffer(buffer, first, totalCount, ratio, missed, activeRemainingMs = 0) {
  const count = readyCount(buffer, first);
  if (first + count >= totalCount || count >= 32) return false;
  const ms = readyMs(buffer, first, activeRemainingMs);
  return count < MIN_READY_CHUNKS || ms < targetMs(ratio ?? 0.5, missed);
}

export function dockProgress(index, count, fraction, started, buffer, offline, activeRemainingMs = 0) {
  const first = index + Number(started);
  let end = first;
  let ms = activeRemainingMs > 0 ? activeRemainingMs : 0;
  while (end < count && buffer.has(end)) {
    const duration = durationMs(buffer.get(end));
    if (!duration) break;
    ms += duration;
    end++;
  }
  const played = count ? Math.min(1, (index + fraction) / count) : 0;
  return {
    played,
    ready: offline ? 1 : end > first ? end / count : played,
    label: offline ? 'Offline Ready' : Math.floor(ms / 1000) + 's ready',
    low: !offline && ms < 10000,
    secondsAhead: Math.floor(ms / 1000),
    readyChunks: end - first,
  };
}

/**
 * Keeps Chunk 0 strictly `<Title>. By <First Author> et al.` and caps the
 * first 3 body chunks at ~120–160 chars for instant first audio before ramping
 * back up to normal chunk sizes once the lookahead reserve fills.
 */
export function applyMicroChunkStart(chunks = [], { maxChars = 155, microCount = 3 } = {}) {
  const out = [];
  let bodySeen = 0;
  for (const c of chunks) {
    if (c.kind === 'title' || c.kind === 'heading' || bodySeen >= microCount) {
      out.push({ ...c, id: out.length });
      continue;
    }
    const text = String(c.displayText || '').trim();
    if (text.length <= maxChars) {
      out.push({ ...c, id: out.length });
      bodySeen++;
      continue;
    }
    // Split on clause boundary (comma/semicolon/word) near maxChars
    let remaining = text;
    while (remaining.length > maxChars && bodySeen < microCount) {
      let cut = remaining.lastIndexOf('; ', maxChars);
      if (cut < 60) cut = remaining.lastIndexOf(', ', maxChars);
      if (cut < 60) cut = remaining.lastIndexOf(' ', maxChars);
      if (cut < 40) cut = maxChars;
      const piece = remaining.slice(0, cut).trim();
      remaining = remaining.slice(cut).replace(/^[,;\s]+/, '').trim();
      if (piece) {
        out.push({
          ...c,
          id: out.length,
          displayText: piece,
          spokenText: piece,
        });
        bodySeen++;
      }
    }
    if (remaining) {
      out.push({
        ...c,
        id: out.length,
        displayText: remaining,
        spokenText: remaining,
      });
      bodySeen++;
    }
  }
  return out;
}
