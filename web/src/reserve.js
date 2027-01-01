// Kokoro PCM WAV duration. Walks RIFF chunks and computes samples / sampleRate.
export const TARGET_BUFFER_MS = 90000;
export const MIN_READY_CHUNKS = 4;

export function durationMs(wav) {
  if (!(wav instanceof ArrayBuffer) || wav.byteLength < 44) return 0;
  const view = new DataView(wav);
  if (view.getUint32(0) !== 0x52494646 || view.getUint32(8) !== 0x57415645)
    return 0;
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

export function readyCount(buffer, first, limit = 256) {
  let n = 0;
  for (let i = first; i < first + limit && buffer.has(i); i++) {
    if (durationMs(buffer.get(i)) <= 0) break;
    n++;
  }
  return n;
}

export function readyMs(buffer, first, activeRemainingMs = 0) {
  let ms = activeRemainingMs > 0 ? activeRemainingMs : 0;
  for (let i = first; i < first + 256 && buffer.has(i); i++) {
    const duration = durationMs(buffer.get(i));
    if (!duration) break;
    ms += duration;
  }
  return ms;
}

export function needsMoreBuffer(
  buffer,
  first,
  totalCount,
  ratio,
  missed,
  activeRemainingMs = 0,
) {
  const count = readyCount(buffer, first);
  if (first + count >= totalCount || count >= 256) return false;
  const ms = readyMs(buffer, first, activeRemainingMs);
  return (
    count < MIN_READY_CHUNKS ||
    ms <= watermarks(90, missed ? 1 : ratio, false).low
  );
}

export function dockProgress(
  index,
  count,
  fraction,
  started,
  buffer,
  offline,
  activeRemainingMs = 0,
  rate = 1,
) {
  const first = index + Number(started);
  let end = first;
  let ms = activeRemainingMs > 0 ? activeRemainingMs : 0;
  while (end < count && buffer.has(end)) {
    const duration = durationMs(buffer.get(end));
    if (!duration) break;
    ms += duration;
    end++;
  }
  ms /= rate;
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
 * Keeps Chunk 0 strictly `<Title>. By <First Author> et al.` and splits the
 * first 3 body sentences at natural clause boundaries (commas, semicolons,
 * em-dashes, ~60-100 chars / ~10-20 words) for instant first audio before
 * ramping smoothly to full-sentence chunks once the reserve fills.
 */
export function applyMicroChunkStart(
  chunks = [],
  { maxChars = 100, minClauseChars = 50, microCount = 3 } = {},
) {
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
    // Only split when both representations agree on a clause boundary.
    const split = (s) => s.split(/(?<=[;,—])\s+(?=[A-Za-z])/);
    const clauses = split(text),
      spoken = split(c.spokenText || text);
    if (clauses.length !== spoken.length || clauses.length === 1) {
      out.push({ ...c, id: out.length });
      bodySeen++;
      continue;
    }
    let start = 0;
    for (let i = 0; i < clauses.length; i++) {
      const displayText = clauses.slice(start, i + 1).join(' ');
      if (
        i + 1 < clauses.length &&
        (bodySeen >= microCount ||
          displayText.length < minClauseChars ||
          displayText.length + clauses[i + 1].length < maxChars)
      )
        continue;
      out.push({
        ...c,
        id: out.length,
        sourceId: c.sourceId + '/' + start,
        displayText,
        spokenText: spoken.slice(start, i + 1).join(' '),
      });
      start = i + 1;
      bodySeen++;
    }
  }
  return out;
}

// All thresholds are wall-clock milliseconds at the selected playback rate.
export function watermarks(seconds, effectiveRatio, battery, memory) {
  const constrained = memory > 0 && memory <= 2;
  const high = battery
    ? 6000
    : Math.min(
        constrained ? 60000 : TARGET_BUFFER_MS,
        Math.max(15000, seconds * 1000),
      );
  return {
    high,
    low: !battery && high<=60000 ? high-1 : Math.round(high * (effectiveRatio >= 0.85 ? 0.85 : 2 / 3)),
    critical: Math.min(15000, high / 2),
    clips: battery ? 3 : constrained ? 128 : 256,
    bytes: (constrained ? 12 : 24) * 1024 * 1024,
  };
}
