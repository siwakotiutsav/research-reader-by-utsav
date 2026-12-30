import * as pdfjsLib from 'pdfjs-dist';
import pdfWorkerUrl from 'pdfjs-dist/build/pdf.worker.min.mjs?url';

import { WebAudioCache } from './cache.js';
import {
  applyThemeToDocument,
  DEFAULT_PALETTE_ID,
  DEFAULT_THEME_MODE,
  getPaletteById,
  SITE_PALETTES,
} from './palettes.js';
import { buildSanitizedChunksFromPages } from './sanitizer.js';

pdfjsLib.GlobalWorkerOptions.workerSrc = pdfWorkerUrl;

const cache = new WebAudioCache();
let ttsWorker = null;
let workerEpoch = 0;
let nextReqId = 1;
const pendingWorkerReqs = new Map();

let currentPdfDoc = null;
let currentPdfHash = '';
let currentChunks = [];
let currentIndex = 0;
let isPlaying = false;
let currentAudio = null;
let currentAudioUrl = null;
let prebakeCancelled = false;
const prebakedIndices = new Set();

const paletteSelect = document.getElementById('palette-select');
const paletteDot = document.getElementById('palette-dot');
const paletteStripe = document.getElementById('palette-stripe');
const themeToggle = document.getElementById('theme-toggle');
const pdfInput = document.getElementById('pdf-input');
const emptyUploadBtn = document.getElementById('empty-upload-btn');
const dropZone = document.getElementById('drop-zone');
const emptyState = document.getElementById('empty-state');
const pdfPagesEl = document.getElementById('pdf-pages');
const playerBar = document.getElementById('player-bar');
const engineBadge = document.getElementById('engine-badge');
const topEnginePill = document.getElementById('top-engine-pill');
const prebakeBadge = document.getElementById('prebake-badge');
const ephemeralCheckbox = document.getElementById('ephemeral-checkbox');
const clearCacheBtn = document.getElementById('clear-cache-btn');
const nowTitleEl = document.getElementById('now-reading-title');
const nowSubEl = document.getElementById('now-reading-sub');
const playBtn = document.getElementById('play-btn');
const prevBtn = document.getElementById('prev-btn');
const nextBtn = document.getElementById('next-btn');
const stopBtn = document.getElementById('stop-btn');
const voiceSelect = document.getElementById('voice-select');
const speedSelect = document.getElementById('speed-select');

// ---------------------------------------------------------------------------
// 1. Theme & 10-Palette Initialization (Pure White #FFFFFF default + AMOLED #000000)
// ---------------------------------------------------------------------------
let activePaletteId = localStorage.getItem('rr-palette') || DEFAULT_PALETTE_ID;
let activeThemeMode = localStorage.getItem('rr-theme-mode') || DEFAULT_THEME_MODE;

function renderPaletteChrome() {
  const { palette } = applyThemeToDocument(activePaletteId, activeThemeMode);
  if (palette.stripe.length === 4) {
    paletteStripe.style.background = `linear-gradient(90deg, ${palette.stripe[0]} 0% 25%, ${palette.stripe[1]} 25% 50%, ${palette.stripe[2]} 50% 75%, ${palette.stripe[3]} 75% 100%)`;
    paletteDot.style.background = `conic-gradient(${palette.stripe[0]} 0 90deg, ${palette.stripe[1]} 90deg 180deg, ${palette.stripe[2]} 180deg 270deg, ${palette.stripe[3]} 270deg 360deg)`;
  } else {
    paletteStripe.style.background = `linear-gradient(90deg, ${palette.swatch1}, ${palette.swatch2})`;
    paletteDot.style.background = `linear-gradient(135deg, ${palette.swatch1} 50%, ${palette.swatch2} 50%)`;
  }
  themeToggle.textContent = activeThemeMode === 'dark' ? 'Pure White' : 'AMOLED Black';
}

for (const p of SITE_PALETTES) {
  const opt = document.createElement('option');
  opt.value = p.id;
  opt.textContent = p.id === DEFAULT_PALETTE_ID ? `${p.label} (Default)` : p.label;
  paletteSelect.appendChild(opt);
}
paletteSelect.value = getPaletteById(activePaletteId).id;
renderPaletteChrome();

paletteSelect.addEventListener('change', () => {
  activePaletteId = paletteSelect.value;
  localStorage.setItem('rr-palette', activePaletteId);
  renderPaletteChrome();
});

themeToggle.addEventListener('click', () => {
  activeThemeMode = activeThemeMode === 'dark' ? 'light' : 'dark';
  localStorage.setItem('rr-theme-mode', activeThemeMode);
  renderPaletteChrome();
});

// ---------------------------------------------------------------------------
// 2. Ephemeral Privacy Mode & Cache Control
// ---------------------------------------------------------------------------
ephemeralCheckbox.checked = cache.ephemeralMode;
if (cache.ephemeralMode) {
  cache.clearPdfAndAudioOnly();
}
ephemeralCheckbox.addEventListener('change', () => {
  cache.ephemeralMode = ephemeralCheckbox.checked;
  if (cache.ephemeralMode) {
    cache.clearPdfAndAudioOnly();
  }
});

window.addEventListener('pagehide', () => {
  if (cache.ephemeralMode) {
    cache.clearPdfAndAudioOnly();
  }
});

clearCacheBtn.addEventListener('click', async () => {
  stopPlayback();
  prebakeCancelled = true;
  prebakedIndices.clear();
  await cache.clearAllLocalCaches();
  updatePrebakeBadge();
  engineBadge.textContent = 'Local cache & Kokoro model cache cleared';
});

// Register PWA service worker
if ('serviceWorker' in navigator) {
  navigator.serviceWorker.register('./sw.js').catch(() => {});
}

// ---------------------------------------------------------------------------
// 3. Dedicated Kokoro-82M WebGPU/WASM Worker + Launch Pre-Warm (Zero Import Lag)
// ---------------------------------------------------------------------------
function setEnginePill(ready, detailText) {
  if (topEnginePill) {
    topEnginePill.textContent = ready ? 'Engine Ready (Offline)' : 'Warming Engine...';
    topEnginePill.dataset.ready = ready ? 'true' : 'false';
  }
  if (detailText) {
    engineBadge.textContent = detailText;
  }
}

function ensureWorker() {
  if (ttsWorker) return ttsWorker;
  ttsWorker = new Worker(new URL('./tts-worker.js', import.meta.url), { type: 'module' });
  ttsWorker.onmessage = (event) => {
    const msg = event.data || {};
    if (msg.type === 'status') {
      setEnginePill(false, msg.stage);
    } else if (msg.type === 'ready') {
      setEnginePill(true, `Engine Ready (Offline) · Kokoro (${voiceSelect.value}) ${msg.backend}`);
    } else if (msg.type === 'error') {
      setEnginePill(true, `Engine Ready (Fallback): ${msg.error}`);
    } else if (msg.type === 'result') {
      const resolver = pendingWorkerReqs.get(msg.requestId);
      if (resolver) {
        pendingWorkerReqs.delete(msg.requestId);
        resolver(msg);
      }
    }
  };
  return ttsWorker;
}

// Immediately pre-warm Kokoro-82M + silent 1-word kernel warmup + sanitizer at app launch!
(function prewarmOnLaunch() {
  setEnginePill(false, 'Warming Engine (Kokoro af_heart + PDF Sanitizer)...');
  try {
    buildSanitizedChunksFromPages([
      {
        pageNumber: 1,
        lines: [
          { text: 'Warmup Paper', left: 0.1, top: 0.06, right: 0.9, bottom: 0.1, fontSize: 18 },
          { text: 'Abstract: Warming sanitizer [1].', left: 0.1, top: 0.18, right: 0.9, bottom: 0.2, fontSize: 10 },
        ],
      },
    ]);
  } catch {
    // ignore
  }
  ensureWorker().postMessage({ type: 'init', voice: voiceSelect.value });
})();

function cancelWorkerQueue() {
  workerEpoch++;
  ttsWorker?.postMessage({ type: 'cancel' });
  for (const [, resolve] of pendingWorkerReqs) {
    resolve({ cancelled: true });
  }
  pendingWorkerReqs.clear();
}

async function synthesizeChunkCached(chunkIndex) {
  if (chunkIndex < 0 || chunkIndex >= currentChunks.length) return null;
  const chunk = currentChunks[chunkIndex];
  const voice = voiceSelect.value;
  const speed = parseFloat(speedSelect.value) || 1.0;
  const key = cache.makeKey(currentPdfHash, voice, speed, chunkIndex);

  const cached = await cache.get(key);
  if (cached) {
    prebakedIndices.add(chunkIndex);
    updatePrebakeBadge();
    return cached;
  }

  const worker = ensureWorker();
  const reqId = nextReqId++;
  const epoch = workerEpoch;
  const res = await new Promise((resolve) => {
    pendingWorkerReqs.set(reqId, resolve);
    worker.postMessage({
      type: 'synthesize',
      requestId: reqId,
      epoch,
      text: chunk.spokenText,
      voice,
      speed,
    });
  });

  if (!res || res.cancelled || !res.ok || !res.wavBuffer) return null;
  await cache.saveBakedChunk({
    pdfSha256: currentPdfHash,
    voiceId: voice,
    speed,
    totalChunks: currentChunks.length,
    chunkId: chunkIndex,
    chunk,
    wavBuffer: res.wavBuffer,
  });
  prebakedIndices.add(chunkIndex);
  updatePrebakeBadge();
  return res.wavBuffer;
}

async function hydrateCachedPaperFromManifest() {
  if (!currentPdfHash || currentChunks.length === 0) return;
  const voice = voiceSelect.value;
  const speed = parseFloat(speedSelect.value) || 1.0;
  const manifest = await cache.getManifest(currentPdfHash, voice, speed);
  if (!manifest || !manifest.chunks) return;
  for (const keyStr of Object.keys(manifest.chunks)) {
    const idx = Number(keyStr);
    if (!Number.isNaN(idx) && idx >= 0 && idx < currentChunks.length) {
      const audioKey = cache.makeKey(currentPdfHash, voice, speed, idx);
      const buf = await cache.get(audioKey);
      if (buf) prebakedIndices.add(idx);
    }
  }
  updatePrebakeBadge();
}

function updatePrebakeBadge() {
  if (currentChunks.length === 0) {
    prebakeBadge.classList.add('hidden');
    return;
  }
  prebakeBadge.classList.remove('hidden');
  const done = prebakedIndices.size;
  const total = currentChunks.length;
  if (done >= total) {
    prebakeBadge.textContent = '100% Cached · Ready Offline';
  } else {
    const pct = Math.min(99, Math.max(0, Math.round((done / total) * 100)));
    prebakeBadge.textContent = `Caching full paper: ${done}/${total} chunks (${pct}%)`;
  }
}

let prebakeRunId = 0;

async function startBackgroundPrebake(startFrom = 0) {
  prebakeCancelled = false;
  const myRunId = ++prebakeRunId;
  updatePrebakeBadge();

  // Loop until 100% of currentChunks are baked into IndexedDB — never stop early!
  while (!prebakeCancelled && myRunId === prebakeRunId) {
    const total = currentChunks.length;
    if (total === 0 || prebakedIndices.size >= total) break;
    const clampedStart = Math.max(0, Math.min(total - 1, startFrom));
    const order = [];
    for (let i = clampedStart; i < total; i++) order.push(i);
    for (let i = 0; i < clampedStart; i++) order.push(i);

    let bakedAny = false;
    for (const idx of order) {
      if (prebakeCancelled || myRunId !== prebakeRunId || idx >= currentChunks.length) break;
      if (prebakedIndices.has(idx)) continue;
      const wav = await synthesizeChunkCached(idx);
      if (wav) bakedAny = true;
    }
    if (!bakedAny || prebakedIndices.size >= currentChunks.length) break;
  }
  updatePrebakeBadge();
}

// ---------------------------------------------------------------------------
// 4. Visual PDF Import, Page-1 Fast Extract & Synchronized Highlighting
// ---------------------------------------------------------------------------
async function sha256Hex(buffer) {
  const hashBuf = await crypto.subtle.digest('SHA-256', buffer);
  return Array.from(new Uint8Array(hashBuf))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('')
    .slice(0, 16);
}

async function extractPageLines(pdfPage, pageNumber) {
  const viewport = pdfPage.getViewport({ scale: 1.0 });
  const content = await pdfPage.getTextContent();
  const rawItems = content.items
    .filter((it) => it.str && it.str.trim())
    .map((it) => {
      const tx = pdfjsLib.Util.transform(viewport.transform, it.transform);
      const fontSize = Math.hypot(tx[2], tx[3]) || 10;
      const left = Math.max(0, Math.min(1, tx[4] / viewport.width));
      const top = Math.max(0, Math.min(1, (tx[5] - fontSize) / viewport.height));
      const width = Math.max(0.01, (it.width || fontSize * it.str.length * 0.5) / viewport.width);
      const right = Math.min(1, left + width);
      const bottom = Math.min(1, top + fontSize / viewport.height);
      return { text: it.str, left, top, right, bottom, fontSize, pageNumber };
    });

  // Group horizontally aligned items into lines
  rawItems.sort((a, b) => a.top - b.top || a.left - b.left);
  const lines = [];
  for (const item of rawItems) {
    const last = lines[lines.length - 1];
    if (last && Math.abs(last.top - item.top) < 0.009 && item.left - last.right < 0.06) {
      const needsSpace = item.left - last.right > 0.004;
      last.text += (needsSpace ? ' ' : '') + item.text;
      last.right = Math.max(last.right, item.right);
      last.bottom = Math.max(last.bottom, item.bottom);
      last.fontSize = Math.max(last.fontSize, item.fontSize);
    } else {
      lines.push({ ...item });
    }
  }
  return { pageNumber, lines };
}

async function renderVisualPdfPage(pdfPage, pageNumber) {
  const scale = Math.min(1.8, (window.devicePixelRatio || 1) * 1.25);
  const viewport = pdfPage.getViewport({ scale });

  const wrapper = document.createElement('div');
  wrapper.className = 'pdf-page-wrapper';
  wrapper.dataset.page = String(pageNumber);

  const canvas = document.createElement('canvas');
  canvas.width = Math.floor(viewport.width);
  canvas.height = Math.floor(viewport.height);
  const ctx = canvas.getContext('2d');

  const highlightLayer = document.createElement('div');
  highlightLayer.className = 'highlight-layer';

  wrapper.appendChild(canvas);
  wrapper.appendChild(highlightLayer);
  pdfPagesEl.appendChild(wrapper);

  wrapper.addEventListener('click', (e) => {
    const rect = wrapper.getBoundingClientRect();
    const nx = (e.clientX - rect.left) / rect.width;
    const ny = (e.clientY - rect.top) / rect.height;
    handlePdfTap(pageNumber, nx, ny);
  });

  await pdfPage.render({ canvasContext: ctx, viewport }).promise;
}

function renderActiveHighlight() {
  document.querySelectorAll('.highlight-layer').forEach((layer) => {
    layer.innerHTML = '';
  });
  const chunk = currentChunks[currentIndex];
  if (!chunk || !chunk.rects || chunk.rects.length === 0) return;

  let firstHighlightEl = null;
  for (const r of chunk.rects) {
    const pageEl = pdfPagesEl.querySelector(`.pdf-page-wrapper[data-page="${r.pageNumber}"]`);
    if (!pageEl) continue;
    const layer = pageEl.querySelector('.highlight-layer');
    const box = document.createElement('div');
    box.className = `highlight-box${chunk.isFigureOrTable ? ' is-figure' : ''}`;
    box.style.left = `${r.left * 100}%`;
    box.style.top = `${r.top * 100}%`;
    box.style.width = `${Math.max(2, (r.right - r.left) * 100)}%`;
    box.style.height = `${Math.max(1.4, (r.bottom - r.top) * 100)}%`;
    layer.appendChild(box);
    if (!firstHighlightEl) firstHighlightEl = box;
  }

  if (firstHighlightEl) {
    firstHighlightEl.scrollIntoView({ behavior: 'smooth', block: 'center' });
  }
}

function handlePdfTap(pageNumber, nx, ny) {
  if (currentChunks.length === 0) return;
  for (let i = 0; i < currentChunks.length; i++) {
    for (const r of currentChunks[i].rects) {
      if (
        r.pageNumber === pageNumber &&
        nx >= r.left - 0.02 &&
        nx <= r.right + 0.02 &&
        ny >= r.top - 0.015 &&
        ny <= r.bottom + 0.015
      ) {
        jumpAndPlay(i);
        return;
      }
    }
  }
  // Same-column nearest sentence fallback
  let bestIdx = -1;
  let bestDist = Infinity;
  const leftHalf = nx < 0.5;
  for (let i = 0; i < currentChunks.length; i++) {
    for (const r of currentChunks[i].rects) {
      if (r.pageNumber !== pageNumber) continue;
      const cx = (r.left + r.right) / 2;
      if (r.right - r.left < 0.52 && (cx < 0.5) !== leftHalf) continue;
      const dist = Math.abs((r.top + r.bottom) / 2 - ny) + Math.abs(cx - nx) * 0.25;
      if (dist < bestDist) {
        bestDist = dist;
        bestIdx = i;
      }
    }
  }
  if (bestIdx >= 0) jumpAndPlay(bestIdx);
}

async function handlePdfFile(file) {
  stopPlayback();
  prebakeCancelled = true;
  cancelWorkerQueue();
  prebakedIndices.clear();

  engineBadge.textContent = `Loading ${file.name}...`;
  const rawBuffer = await file.arrayBuffer();
  currentPdfHash = await sha256Hex(rawBuffer);

  const loadingTask = pdfjsLib.getDocument({ data: rawBuffer.slice(0) });
  currentPdfDoc = await loadingTask.promise;

  emptyState.classList.add('hidden');
  pdfPagesEl.classList.remove('hidden');
  pdfPagesEl.innerHTML = '';
  playerBar.classList.remove('hidden');

  // 1. Immediately render & extract Page 1 so Chunk 0 & Chunk 1 pre-bake within ~1s
  const page1 = await currentPdfDoc.getPage(1);
  await renderVisualPdfPage(page1, 1);
  const page1Extracted = await extractPageLines(page1, 1);
  const fallbackTitle = file.name.replace(/\.pdf$/i, '').replace(/[_-]+/g, ' ');

  const quickParsed = buildSanitizedChunksFromPages([page1Extracted], { fallbackTitle });
  currentChunks = quickParsed.chunks;
  currentIndex = 0;
  nowTitleEl.textContent = quickParsed.title;
  nowSubEl.textContent = currentChunks[0]?.displayText || 'Ready to listen';
  renderActiveHighlight();
  await hydrateCachedPaperFromManifest();
  startBackgroundPrebake(0);

  // 2. Render & extract remaining pages 2..N in background without blocking UI
  const allPages = [page1Extracted];
  for (let p = 2; p <= currentPdfDoc.numPages; p++) {
    const pg = await currentPdfDoc.getPage(p);
    await renderVisualPdfPage(pg, p);
    allPages.push(await extractPageLines(pg, p));
  }

  const fullParsed = buildSanitizedChunksFromPages(allPages, { fallbackTitle });
  currentChunks = fullParsed.chunks;
  nowTitleEl.textContent = fullParsed.title;
  await hydrateCachedPaperFromManifest();
  updatePrebakeBadge();
  startBackgroundPrebake(currentIndex);
}

// ---------------------------------------------------------------------------
// 5. Playback Transport & Instant Cancellation
// ---------------------------------------------------------------------------
function stopAudioElement() {
  if (currentAudio) {
    currentAudio.pause();
    currentAudio.onended = null;
    currentAudio = null;
  }
  if (currentAudioUrl) {
    URL.revokeObjectURL(currentAudioUrl);
    currentAudioUrl = null;
  }
}

async function playCurrentChunk() {
  if (currentChunks.length === 0) return;
  stopAudioElement();
  isPlaying = true;
  playBtn.textContent = 'Pause';

  const chunk = currentChunks[currentIndex];
  nowSubEl.textContent = chunk.displayText;
  renderActiveHighlight();

  const wavBuf = await synthesizeChunkCached(currentIndex);
  if (!isPlaying) return;

  if (!wavBuf) {
    // Graceful browser SpeechSynthesis fallback if Kokoro WASM fails in restricted env
    if ('speechSynthesis' in window) {
      window.speechSynthesis.cancel();
      const utter = new SpeechSynthesisUtterance(chunk.spokenText);
      utter.rate = parseFloat(speedSelect.value) || 1.0;
      utter.onend = () => {
        if (isPlaying && currentIndex < currentChunks.length - 1) {
          currentIndex++;
          playCurrentChunk();
        } else {
          stopPlayback();
        }
      };
      window.speechSynthesis.speak(utter);
    }
    return;
  }

  const blob = new Blob([wavBuf], { type: 'audio/wav' });
  currentAudioUrl = URL.createObjectURL(blob);
  currentAudio = new Audio(currentAudioUrl);
  currentAudio.onended = () => {
    if (isPlaying && currentIndex < currentChunks.length - 1) {
      currentIndex++;
      playCurrentChunk();
    } else {
      isPlaying = false;
      playBtn.textContent = 'Listen';
    }
  };
  await currentAudio.play();

  // Resume full-paper background baking from next sentence if not yet 100% cached
  if (prebakedIndices.size < currentChunks.length) {
    startBackgroundPrebake(currentIndex + 1);
  }
}

function jumpAndPlay(targetIndex) {
  const clamped = Math.max(0, Math.min(currentChunks.length - 1, targetIndex));
  if (!prebakedIndices.has(clamped)) {
    prebakeCancelled = true;
    cancelWorkerQueue();
  }
  currentIndex = clamped;
  playCurrentChunk();
}

function stopPlayback() {
  isPlaying = false;
  stopAudioElement();
  if ('speechSynthesis' in window) window.speechSynthesis.cancel();
  playBtn.textContent = 'Listen';
}

playBtn.addEventListener('click', () => {
  if (isPlaying) {
    stopPlayback();
  } else {
    playCurrentChunk();
  }
});

prevBtn.addEventListener('click', () => {
  if (currentIndex > 0) jumpAndPlay(currentIndex - 1);
});

nextBtn.addEventListener('click', () => {
  if (currentIndex < currentChunks.length - 1) jumpAndPlay(currentIndex + 1);
});

stopBtn.addEventListener('click', stopPlayback);

voiceSelect.addEventListener('change', () => {
  const wasPlaying = isPlaying;
  prebakeCancelled = true;
  cancelWorkerQueue();
  prebakedIndices.clear();
  updatePrebakeBadge();
  if (wasPlaying) playCurrentChunk();
  else if (currentChunks.length > 0) startBackgroundPrebake(currentIndex);
});

speedSelect.addEventListener('change', () => {
  const wasPlaying = isPlaying;
  prebakeCancelled = true;
  cancelWorkerQueue();
  prebakedIndices.clear();
  updatePrebakeBadge();
  if (wasPlaying) playCurrentChunk();
  else if (currentChunks.length > 0) startBackgroundPrebake(currentIndex);
});

pdfInput.addEventListener('change', (e) => {
  const file = e.target.files?.[0];
  if (file) handlePdfFile(file);
});
emptyUploadBtn.addEventListener('click', () => pdfInput.click());

dropZone.addEventListener('dragover', (e) => {
  e.preventDefault();
  dropZone.classList.add('drag-over');
});
dropZone.addEventListener('dragleave', () => dropZone.classList.remove('drag-over'));
dropZone.addEventListener('drop', (e) => {
  e.preventDefault();
  dropZone.classList.remove('drag-over');
  const file = e.dataTransfer?.files?.[0];
  if (file && file.name.toLowerCase().endsWith('.pdf')) {
    handlePdfFile(file);
  }
});
