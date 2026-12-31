import {cleanRaisedSpans} from "./paper.js";
import {
  applyMicroChunkStart,
  dockProgress,
  durationMs,
  needsMoreBuffer,
  readyMs,
  targetMs,
} from './reserve.js';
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
import {
  detectBrowserExtensionInfo,
  detectVisitorPlatform,
  fetchLatestReleaseAssets,
  PLATFORM_SPECS,
  RELEASES_PAGE_URL,
} from './downloads.js';
import {
  buildExportFileName,
  stitchWavBuffers,
  triggerWavDownload,
} from './wav-export.js';
import {
  createReadingRulesPreset,
  DEFAULT_READING_RULES,
  rulesToParserOptions,
  SECTION_KEYS,
  SECTION_LABELS,
} from './reading-rules.js';
import { askGroundedQuestion, LocalBm25Index } from './bm25.js';
import { buildPodcastModeChunks, buildSummaryModeChunks } from './modes.js';
import { detectBrowserLocalAi, runBrowserLocalAiPrompt } from './local-ai.js';

pdfjsLib.GlobalWorkerOptions.workerSrc = pdfWorkerUrl;

const diagnostics = new URLSearchParams(location.search).has('readerMetrics');
const metrics = {};
function record(name, value = 1) {
  if (!diagnostics) return;
  const sample = metrics[name] ??= { count: 0, total: 0 };
  sample.count++;
  sample.total += value;
  sample.mean = sample.total / sample.count;
}
if (diagnostics) {
  window.readerMetrics = metrics;
  let last;
  requestAnimationFrame(function frame(now) {
    if (last && !document.hidden) record('frameIntervalMs', now - last);
    if (performance.memory && (!last || Math.floor(now/1000) !== Math.floor(last/1000))) {
      record('jsHeapBytes', performance.memory.usedJSHeapSize);
    }
    last = now;
    requestAnimationFrame(frame);
  });
}
let documentId = 0, playId = 0, endedAt = 0;
const audio = new Audio();
const cache = new WebAudioCache();
let ttsWorker = null;
let workerEpoch = 0;
let nextReqId = 1;
const pendingWorkerReqs = new Map();

const LOOKAHEAD_WINDOW = 3;
let ratio = null, missed = false, opening = null, requestedPlay = false, openingDeadline = 0;
const smart = document.querySelector('#smart-buffer');
try { smart.checked = localStorage.getItem('rr-smart-buffer') !== 'off'; } catch {}
function smartEnabled() { return smart.checked && !offlineBakeCheckbox.checked; }
smart.onchange = () => {
  try { localStorage.setItem('rr-smart-buffer', smart.checked ? 'on' : 'off'); } catch {}
  finishOpening();
  if (isPlaying) fillLookaheadBuffer(currentIndex);
  else if (!currentAudio && smartEnabled()) prepareOpening();
};
let currentPdfDoc = null;
let currentPdfHash = '';
let currentChunks = [];
let currentIndex = 0;
let isPlaying = false;
let currentAudio = null;
let currentAudioUrl = null;
let lookaheadCancelled = false;
let offlineBakeCancelled = false;
let isDownloadingOffline = false;
const prebakedIndices = new Set();
const lookaheadBuffer = new Map(); // chunk index to WAV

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
const offlineBakeCheckbox = document.getElementById('offline-bake-checkbox');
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

let extracted = [], fallbackTitle = '';
let activeListeningMode = 'full'; // full | summary | podcast
let activeReadingRules = DEFAULT_READING_RULES;
try {
  const savedRules = localStorage.getItem('rr-reading-rules-v32');
  if (savedRules) activeReadingRules = { ...DEFAULT_READING_RULES, ...JSON.parse(savedRules) };
} catch {}
const bm25Index = new LocalBm25Index();
let browserAiProvider = { kind: 'deterministic', label: 'Deterministic Sanitizer', available: false };
void detectBrowserLocalAi().then((p) => { browserAiProvider = p; });
const filters = document.querySelector('.filters');
// Persist only source positions and exclusions. Never store PDF text in localStorage.
let order = {};
const orderKey=()=> 'rr-order-v3-'+currentPdfHash;
const editor=document.querySelector('#order-editor');
const review=document.querySelector('#review-order');
function clearOrders(){
  for(const key of Object.keys(localStorage))if(key.startsWith('rr-order-v3-'))localStorage.removeItem(key);
  order={};
}
function applyOrder(parsed){
  const pages=new Map(), seen=new Map();
  for(const chunk of parsed.chunks){
    const r=chunk.rects?.[0];
    const anchor=[chunk.kind,r?.left,r?.top,chunk.pageNumber].join('/');
    const serial=seen.get(anchor)||0;
    seen.set(anchor,serial+1);
    chunk.anchor=anchor+'/'+serial;
    if(!pages.has(chunk.pageNumber))pages.set(chunk.pageNumber,[]);
    pages.get(chunk.pageNumber).push(chunk);
  }
  const chunks=[];
  for(const [page,list] of pages){
    const edits=order[page];
    if(!edits){chunks.push(...list);continue;}
    const byKey=new Map(list.map(c=>[c.anchor,c]));
    const ordered=edits.filter(e=>byKey.has(e.anchor));
    const controlled=new Set(ordered.map(e=>e.anchor));
    let n=0;
    for(const c of list){
      if(!controlled.has(c.anchor)){chunks.push(c);continue;}
      const e=ordered[n++];
      if(!e.muted)chunks.push(byKey.get(e.anchor));
    }
  }
  return {...parsed,chunks:chunks.map((c,id)=>({...c,id}))};
}
review.onclick=()=>{
  const page=currentChunks[currentIndex]?.pageNumber||1;
  const original=parsePages(extracted,true).chunks;
  const list=applyOrder({chunks:original}).chunks.filter(c=>c.pageNumber===page);
  const items=list.map(c=>({...c,muted:false}));
  for(const c of original.filter(c=>c.pageNumber===page)){
    if(!items.some(i=>i.anchor===c.anchor))items.push({...c,muted:true});
  }
  const target=editor.querySelector('section');
  editor.querySelector('h2').textContent='Reading order · Page '+page;
  function draw(){
    target.replaceChildren();
    items.forEach((item,i)=>{
      const row=document.createElement('div');
      const text=document.createElement('span');
      text.textContent=(i+1)+'. '+item.displayText;
      if(item.muted)text.style.textDecoration='line-through';
      row.append(text);
      for(const [label,step] of [['↑',-1],['↓',1],[item.muted?'Restore':'Skip',0]]){
        const button=document.createElement('button');
        button.className='btn-outline';
        button.textContent=label;
        button.disabled=!items[i+step];
        button.onclick=()=>{
          if(step) [items[i],items[i+step]]=[items[i+step],items[i]];
          else item.muted=!item.muted;
          draw();
        };
        row.append(button);
      }
      target.append(row);
    });
  }
  draw();
  editor.showModal();
  editor.querySelector('#save-order').onclick=()=>{
    order[page]=items.map(({anchor,muted})=>({anchor,muted}));
    save();
  };
  editor.querySelector('#reset-order').onclick=()=>{order={};save();};
  function save(){
    if(!cache.ephemeralMode){
      try{localStorage.setItem(orderKey(),JSON.stringify(order));}catch{engineBadge.textContent='Storage full. Order saved for this session only.';}
    }
    editor.close();
    filters.onchange();
  }
};

function parsePages(pages,raw=false) {
  const options = Object.fromEntries([...filters.querySelectorAll('input')].map(el => [el.name, el.checked]));
  const ruleOpts = rulesToParserOptions(activeReadingRules);
  const parsed=buildSanitizedChunksFromPages(pages, {
    fallbackTitle,
    ...options,
    figures: options.figures && ruleOpts.figures,
    tables: options.tables && ruleOpts.tables,
    equations: options.equations && ruleOpts.equations,
    footnotes: !skipNotes.checked || ruleOpts.footnotes,
    skipReferences: !options.references && ruleOpts.skipReferences,
    appendices: options.appendices || ruleOpts.appendices,
  });
  const ordered = raw ? parsed : applyOrder(parsed);
  if (raw) return ordered;
  bm25Index.indexChunks(ordered.chunks);
  const qaMeta = document.getElementById('qa-meta');
  if (qaMeta) qaMeta.textContent = `${bm25Index.chunkCount} chunks indexed locally · ${browserAiProvider.available ? `AI: ${browserAiProvider.label}` : 'Mode: Extractive'} · temp 0.0`;
  if (activeListeningMode === 'summary') {
    return { ...ordered, chunks: buildSummaryModeChunks(ordered.chunks) };
  }
  if (activeListeningMode === 'podcast') {
    return { ...ordered, chunks: buildPodcastModeChunks(ordered.chunks, activeReadingRules) };
  }
  return { ...ordered, chunks: applyMicroChunkStart(ordered.chunks) };
}
for(const el of filters.querySelectorAll('input')){
  const saved=localStorage.getItem('rr-filter-'+el.name);
  if(saved!==null)el.checked=saved==='true';
}
filters.onchange = (event) => {
  if(event?.target?.name)localStorage.setItem('rr-filter-'+event.target.name,String(event.target.checked));
  if (!extracted.length) return;
  stopPlayback();
  cancelWorkerQueue();
  offlineBakeCancelled = true;
  lookaheadBuffer.clear();
  prebakedIndices.clear();
  const old = currentChunks[currentIndex];
  currentChunks = parsePages(extracted).chunks;
  currentIndex = Math.max(0, currentChunks.findIndex(c => c.displayText === old?.displayText && c.pageNumber === old?.pageNumber));
  nowSubEl.textContent = currentChunks[currentIndex]?.displayText || 'No readable text';
  renderActiveHighlight();
  void hydrateCachedPaperFromManifest();
};
const follow = document.querySelector('#follow');
const position = document.querySelector('#position');
const expand = document.querySelector('#expand');
const viewportElement = document.querySelector('.workspace');
let manualUntil = 0;
try { follow.checked = localStorage.getItem('rr-follow') === 'true'; } catch {}
follow.onchange = () => {
  try { localStorage.setItem('rr-follow', String(follow.checked)); } catch {}
  if (follow.checked) renderActiveHighlight(true);
};
for (const type of ['wheel','pointerdown','touchmove','keydown']) {
  viewportElement.addEventListener(type, () => { manualUntil = performance.now() + 4000; }, { passive: true });
}
document.querySelector('#locate').onclick = () => renderActiveHighlight(true);
position.onchange = () => jumpAndPlay(Number(position.value));
expand.onclick = () => {
  const open = playerBar.classList.toggle('expanded');
  filters.hidden = !open;
  expand.setAttribute('aria-expanded', String(open));
  expand.textContent = open ? 'Collapse' : 'Expand';
};
document.addEventListener('keydown', event => {
  if (event.target !== document.body || event.ctrlKey || event.altKey || event.metaKey) return;
  const button = {Space: playBtn, ArrowLeft: prevBtn, ArrowRight: nextBtn}[event.code];
  if (button && currentChunks.length) { event.preventDefault(); button.click(); }
});

const skipNotes=document.querySelector('#skip-notes');
skipNotes.checked=localStorage.getItem('rr-filter-footnotes')!=='true';
skipNotes.onchange=()=>{
  localStorage.setItem('rr-filter-footnotes',String(!skipNotes.checked));
  filters.onchange();
};
const inversion=document.querySelectorAll('.invert-page');
function applyInversion(){
  const value=localStorage.getItem('rr-invert-'+activeThemeMode);
  const enabled=value===null?activeThemeMode==='dark':value==='true';
  document.body.classList.toggle('invert-pdf',enabled);
  for(const box of inversion)box.checked=enabled;
}
for(const box of inversion)box.onchange=()=>{
  localStorage.setItem('rr-invert-'+activeThemeMode,String(box.checked));
  applyInversion();
};
function getActiveRemainingMs() {
  if (!currentAudio || !Number.isFinite(currentAudio.duration)) return 0;
  return Math.max(0, Math.round((currentAudio.duration - currentAudio.currentTime) * 1000));
}

function updateDock(){
  const total=currentChunks.length;
  const fraction=currentAudio?.duration?currentAudio.currentTime/currentAudio.duration:0;
  const offline=total>0&&prebakedIndices.size===total&&!cache.ephemeralMode;
  const stats=dockProgress(currentIndex,total,fraction,!!currentAudio,lookaheadBuffer,offline,getActiveRemainingMs());
  const pill=document.querySelector('#ready-pill');
  if (pill) {
    pill.textContent='● '+stats.label;
    pill.classList.toggle('low',stats.low);
  }
  const track=document.querySelector('#position');
  if (track) {
    track.style.setProperty('--played',stats.played*100+'%');
    track.style.setProperty('--ready',stats.ready*100+'%');
  }
}

function renderPaletteChrome() {
  applyInversion();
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
  if(cache.ephemeralMode)clearOrders();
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
  lookaheadCancelled = true;
  offlineBakeCancelled = true;
  isDownloadingOffline = false;
  prebakedIndices.clear();
  lookaheadBuffer.clear();
  cancelWorkerQueue();
  clearOrders();
  await cache.clearAllLocalCaches();
  updatePrebakeBadge();
  engineBadge.textContent = 'Local cache & Kokoro model cache cleared';
});

if (offlineBakeCheckbox) {
  offlineBakeCheckbox.checked = false;
  offlineBakeCheckbox.addEventListener('change', () => {
    smart.disabled = offlineBakeCheckbox.checked;
    finishOpening();
    if (offlineBakeCheckbox.checked && currentChunks.length > 0) {
      startOptInOfflineDownload(currentIndex);
    } else {
      offlineBakeCancelled = true;
      isDownloadingOffline = false;
      updatePrebakeBadge();
    }
  });
}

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

function showKokoroError(message) {
  const banner = document.getElementById('kokoro-error-banner');
  const txt = document.getElementById('kokoro-error-text');
  if (txt) txt.textContent = message;
  banner?.classList.remove('hidden');
}
function hideKokoroError() {
  document.getElementById('kokoro-error-banner')?.classList.add('hidden');
}
document.getElementById('kokoro-retry-btn')?.addEventListener('click', () => {
  hideKokoroError();
  ttsWorker?.terminate();
  ttsWorker = null;
  ensureWorker().postMessage({ type: 'init', voice: voiceSelect.value });
});

function ensureWorker() {
  if (ttsWorker) return ttsWorker;
  ttsWorker = new Worker(new URL('./tts-worker.js', import.meta.url), { type: 'module' });
  ttsWorker.onerror = () => {
    ttsWorker?.terminate();
    ttsWorker = null;
    for (const resolve of pendingWorkerReqs.values()) resolve({ok:false});
    pendingWorkerReqs.clear();
    engineBadge.textContent = 'Kokoro unavailable';
    showKokoroError('Kokoro-82M voice worker failed to start. Click Retry or install the Native App for offline Sherpa-ONNX Kokoro.');
  };
  ttsWorker.onmessage = (event) => {
    const msg = event.data || {};
    if (msg.type === 'diagnostic') {
      console.info('[Research Reader Kokoro]', msg.message);
    } else if (msg.type === 'status') {
      setEnginePill(false, msg.stage);
    } else if (msg.type === 'ready') {
      hideKokoroError();
      record('engineReadyFromNavigationMs', performance.now());
      setEnginePill(true, `Engine Ready (Offline) · Kokoro (${voiceSelect.value}) ${msg.backend}`);
    } else if (msg.type === 'error') {
      setEnginePill(false, `Kokoro Error: ${msg.error}`);
      showKokoroError(`Kokoro-82M failed to initialize: ${msg.error}.`);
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

// A request promoted from lookahead must share any synthesis already in flight.
const pendingAudio = new Map();
function synthesizeChunkCached(index) {
  const chunk = currentChunks[index];
  if (!chunk) return Promise.resolve(null);
  const key = [workerEpoch, index, chunk.spokenText].join(':');
  if (!pendingAudio.has(key)) {
    pendingAudio.set(key, prepareChunk(index).finally(() => pendingAudio.delete(key)));
  }
  return pendingAudio.get(key);
}

async function prepareChunk(chunkIndex) {
  if (chunkIndex < 0 || chunkIndex >= currentChunks.length) return null;
  const chunk = currentChunks[chunkIndex];
  const voice = chunk.voiceIdOverride || voiceSelect.value;
  const speed = parseFloat(speedSelect.value) || 1.0;
  const key = cache.makeKey(currentPdfHash, voice, speed, chunkIndex);

  const epoch = workerEpoch;
  const manifest = await cache.getManifest(currentPdfHash, voice, speed);
  const cached = manifest?.chunks?.[chunkIndex]?.phrased_text === chunk.spokenText
    ? await cache.get(key) : null;
  if (epoch !== workerEpoch) return null;
  record('cacheHit', Number(isWav(cached)));
  if (isWav(cached)) {
    prebakedIndices.add(chunkIndex);
    updatePrebakeBadge();
    return cached;
  }

  const worker = ensureWorker();
  const reqId = nextReqId++;
  const started = performance.now();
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

  if (!res || res.cancelled || !res.ok || !res.wavBuffer || currentChunks[chunkIndex]?.spokenText !== chunk.spokenText) return null;
  if (epoch !== workerEpoch) return null;
  const elapsed = performance.now() - started;
  const duration = durationMs(res.wavBuffer);
  if (duration > 0) {
    ratio = ratio === null ? elapsed/duration : .75*ratio + .25*elapsed/duration;
    record('synthesisRatio', elapsed/duration);
  }
  record('synthesisMs', elapsed);
  await cache.saveBakedChunk({
    pdfSha256: currentPdfHash,
    voiceId: voice,
    speed,
    totalChunks: currentChunks.length,
    chunkId: chunkIndex,
    chunk,
    wavBuffer: res.wavBuffer,
  });
  if (epoch !== workerEpoch) return null;
  prebakedIndices.add(chunkIndex);
  updatePrebakeBadge();
  return res.wavBuffer;
}

function isWav(buffer) {
  if (!(buffer instanceof ArrayBuffer) || buffer.byteLength <= 44) return false;
  const view = new DataView(buffer);
  return view.getUint32(0) === 0x52494646 && view.getUint32(8) === 0x57415645 &&
    view.getUint32(4, true) + 8 <= buffer.byteLength;
}

async function hydrateCachedPaperFromManifest() {
  const epoch = workerEpoch;
  if (!currentPdfHash || currentChunks.length === 0) return;
  const voice = voiceSelect.value;
  const speed = parseFloat(speedSelect.value) || 1.0;
  const manifest = await cache.getManifest(currentPdfHash, voice, speed);
  if (epoch !== workerEpoch || !manifest || !manifest.chunks) return;
  for (const keyStr of Object.keys(manifest.chunks)) {
    const idx = Number(keyStr);
    if (!Number.isNaN(idx) && idx >= 0 && idx < currentChunks.length) {
      if (manifest.chunks[keyStr].phrased_text === currentChunks[idx].spokenText) {
        prebakedIndices.add(idx);
      }
    }
  }
  updatePrebakeBadge();
}

function updatePrebakeBadge() {
  updateDock();
  if (currentChunks.length === 0) {
    prebakeBadge.classList.add('hidden');
    return;
  }
  if (smartEnabled() && (opening || isPlaying || lookaheadBuffer.size)) {
    const seconds = Math.floor(readyMs(lookaheadBuffer, currentIndex + (currentAudio ? 1 : 0))/1000);
    prebakeBadge.classList.remove('hidden');
    prebakeBadge.textContent = (opening ? 'Preparing · ' : '') + seconds + (currentAudio ? ' s ahead' : ' s ready');
    return;
  }
  const done = prebakedIndices.size;
  const total = currentChunks.length;
  if (done >= total) {
    prebakeBadge.classList.remove('hidden');
    prebakeBadge.textContent = '100% Cached · Ready Offline';
    return;
  }
  if (isDownloadingOffline) {
    prebakeBadge.classList.remove('hidden');
    const pct = Math.min(99, Math.max(0, Math.round((done / total) * 100)));
    prebakeBadge.textContent = `Downloading offline audio: ${done}/${total} chunks (${pct}%)`;
    return;
  }
  if (isPlaying) {
    let buffered = 0;
    const maxEnd = Math.min(total - 1, currentIndex + LOOKAHEAD_WINDOW);
    const maxAhead = Math.max(0, maxEnd - currentIndex);
    for (let i = currentIndex + 1; i <= maxEnd; i++) {
      if (lookaheadBuffer.has(i) || prebakedIndices.has(i)) buffered++;
    }
    if (maxAhead > 0) {
      prebakeBadge.classList.remove('hidden');
      prebakeBadge.textContent = `JIT Buffer · ${buffered}/${maxAhead} ahead`;
      return;
    }
  }
  if (done > 0) {
    prebakeBadge.classList.remove('hidden');
    prebakeBadge.textContent = `${done}/${total} chunks cached`;
  } else {
    prebakeBadge.classList.add('hidden');
  }
}

let lookaheadRunId = 0;
let offlineRunId = 0;

function finishOpening(cancel = false) {
  if (!opening) return;
  clearTimeout(opening.timer);
  opening = null;
  const start = requestedPlay && !cancel;
  requestedPlay = false;
  updatePrebakeBadge();
  if (start) void playCurrentChunk();
}

async function prepareOpening() {
  if (!smartEnabled() || isPlaying || opening || !currentChunks.length || currentAudio) return;
  if (!openingDeadline) openingDeadline = performance.now() + 20000;
  const remaining = openingDeadline - performance.now();
  if (remaining <= 0 || readyMs(lookaheadBuffer,currentIndex) >= 15000) return;
  const run = {timer: setTimeout(() => finishOpening(), remaining)};
  opening = run;
  updatePrebakeBadge();
  try {
    for (let i=currentIndex; i<currentChunks.length && i<currentIndex+32; i++) {
      if (run !== opening || readyMs(lookaheadBuffer,currentIndex) >= 15000) break;
      if (lookaheadBuffer.has(i)) continue;
      const text = currentChunks[i].spokenText;
      const wav = await synthesizeChunkCached(i);
      if (!wav || run !== opening) break;
      if (text !== currentChunks[i]?.spokenText) break;
      lookaheadBuffer.set(i,wav);
      updatePrebakeBadge();
    }
  } catch {
    record('preparationFailure');
  } finally {
    if (run === opening) finishOpening();
  }
}

async function fillLookaheadBuffer(fromIndex) {
  lookaheadCancelled = false;
  const myRunId = ++lookaheadRunId;

  // Bound memory even for unusually short sentences.
  const minKeep = fromIndex + 1;
  const maxKeep = Math.min(currentChunks.length - 1, fromIndex + (smartEnabled() ? 32 : LOOKAHEAD_WINDOW));
  for (const k of Array.from(lookaheadBuffer.keys())) {
    if (k < minKeep || k > maxKeep) lookaheadBuffer.delete(k);
  }
  updatePrebakeBadge();

  for (let i = minKeep; i <= maxKeep; i++) {
    if (lookaheadCancelled || myRunId !== lookaheadRunId || !isPlaying) break;
    if (!needsMoreBuffer(lookaheadBuffer, minKeep, currentChunks.length, ratio ?? 0.5, missed, getActiveRemainingMs())) break;
    if (lookaheadBuffer.has(i)) continue;
    const wav = await synthesizeChunkCached(i);
    if (wav && !lookaheadCancelled && myRunId === lookaheadRunId) {
      lookaheadBuffer.set(i, wav);
      updatePrebakeBadge();
    }
  }
}

/**
 * Opt-in "Download Full Audio for Offline" (OFF by default).
 */
async function startOptInOfflineDownload(startFrom = 0) {
  offlineBakeCancelled = false;
  isDownloadingOffline = true;
  const myRunId = ++offlineRunId;
  updatePrebakeBadge();
  try {
    const total = currentChunks.length;
    const clampedStart = Math.max(0, Math.min(total - 1, startFrom));
    const order = [];
    for (let i = clampedStart; i < total; i++) order.push(i);
    for (let i = 0; i < clampedStart; i++) order.push(i);

    for (const idx of order) {
      if (offlineBakeCancelled || myRunId !== offlineRunId || idx >= currentChunks.length) break;
      // Explicit downloads verify each WAV, even if its manifest entry exists.
      await synthesizeChunkCached(idx);
    }
  } finally {
    if (myRunId === offlineRunId) {
      isDownloadingOffline = false;
      updatePrebakeBadge();
    }
  }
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
  for (const item of cleanRaisedSpans(rawItems)) {
    const last = lines[lines.length - 1];
    if (last && Math.abs(last.top - item.top) < 0.009 && item.left >= last.left && item.left - last.right < 0.016) {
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
  wrapper.style.aspectRatio = viewport.width + ' / ' + viewport.height;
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

  let task;
  const paint = async () => {
    canvas.width = Math.floor(viewport.width);
    canvas.height = Math.floor(viewport.height);
    task = pdfPage.render({ canvasContext: ctx, viewport });
    try { await task.promise; }
    catch (error) { if (error.name !== 'RenderingCancelledException') throw error; }
  };
  if (pageNumber === 1) await paint();
  else {
    const observer = new IntersectionObserver(([entry]) => {
      if (entry.isIntersecting) {
        if (!canvas.width || !task) paint().catch(() => { engineBadge.textContent = 'Page rendering failed'; });
      } else if (task) {
        task.cancel();
        task = null;
        canvas.width = canvas.height = 0;
      }
    }, { root: viewportElement, rootMargin: '100% 0px' });
    observer.observe(wrapper);
    observers.push(observer);
  }
}

const observers = [];
function renderActiveHighlight(force = false) {
  updateDock();
  if (typeof renderMorphPanel === 'function' && (activeListeningMode === 'summary' || activeListeningMode === 'podcast')) {
    renderMorphPanel();
  }
  position.max = Math.max(0, currentChunks.length - 1);
  position.value = currentIndex;
  pdfPagesEl.querySelectorAll('.highlight-box').forEach((box) => {
    box.remove();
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

  if (firstHighlightEl && (force || (follow.checked && performance.now() >= manualUntil))) {
    const box = firstHighlightEl.getBoundingClientRect();
    const view = viewportElement.getBoundingClientRect();
    if (box.top < view.top || box.bottom > view.bottom) {
      viewportElement.scrollBy({ top: box.top - view.top - view.height * .3, behavior: 'smooth' });
    }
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
  const id = ++documentId;
  try {
    await openPdf(file, id);
  } catch {
    if (id === documentId) engineBadge.textContent = 'PDF could not be fully processed';
  }
}

async function openPdf(file, id) {
  const start = performance.now();
  observers.splice(0).forEach(o => o.disconnect());
  review.disabled=true;
  currentChunks = [];
  extracted = [];
  playerBar.classList.add('hidden');
  stopPlayback();
  lookaheadCancelled = true;
  offlineBakeCancelled = true;
  isDownloadingOffline = false;
  cancelWorkerQueue();
  prebakedIndices.clear();
  lookaheadBuffer.clear();

  engineBadge.textContent = `Loading ${file.name}...`;
  const rawBuffer = await file.arrayBuffer();
  const hash = sha256Hex(rawBuffer);
  if (id !== documentId) return;

  const loadingTask = pdfjsLib.getDocument({ data: rawBuffer.slice(0) });
  const doc = await loadingTask.promise;
  if (id !== documentId) return doc.destroy();
  currentPdfDoc?.destroy();
  currentPdfDoc = doc;
  viewportElement.scrollTop = 0;

  emptyState.classList.add('hidden');
  pdfPagesEl.classList.remove('hidden');
  pdfPagesEl.innerHTML = '';
  playerBar.classList.remove('hidden');

  // 1. Immediately render & extract Page 1 text + bounding boxes (ZERO upfront TTS batch!)
  const page1 = await currentPdfDoc.getPage(1);
  if (id !== documentId) return;
  await renderVisualPdfPage(page1, 1);
  if (id !== documentId) return;
  record('firstCanvasMs', performance.now() - start);
  const extractionStart = performance.now();
  const page1Extracted = await extractPageLines(page1, 1);
  const digest = await hash;
  if (id !== documentId) return;
  currentPdfHash = digest;
  order={};
  if(!cache.ephemeralMode){
    try{order=JSON.parse(localStorage.getItem(orderKey()))||{};}catch{}
  }
  record('importToFirstTextMs', performance.now() - start);
  fallbackTitle = file.name.replace(/\.pdf$/i, '').replace(/[_-]+/g, ' ');

  engineBadge.textContent = doc.numPages + (doc.numPages === 1 ? " page" : " pages");
  const quickParsed = parsePages([page1Extracted]);
  currentChunks = quickParsed.chunks;
  currentIndex = 0;
  nowTitleEl.textContent = quickParsed.title;
  nowSubEl.textContent = currentChunks[0]?.displayText || 'Ready to listen';
  renderActiveHighlight();
  void hydrateCachedPaperFromManifest();
  updatePrebakeBadge();

  // 2. Extract remaining pages' text + bounding boxes in background (text only — NO upfront TTS!)
  const allPages = extracted = [page1Extracted];
  ratio = null;
  missed = false;
  openingDeadline = 0;
  const initialPlayId = playId;
  void prepareOpening();
  for (let p = 2; p <= currentPdfDoc.numPages; p++) {
    const pg = await currentPdfDoc.getPage(p);
    if (id !== documentId) return;
    await renderVisualPdfPage(pg, p);
    allPages.push(await extractPageLines(pg, p));
    if (id !== documentId) return;
  }

  const fullParsed = parsePages(allPages);
  record('extractionMs', performance.now() - extractionStart);
  for (const index of lookaheadBuffer.keys()) {
    if (currentChunks[index]?.spokenText !== fullParsed.chunks[index]?.spokenText) lookaheadBuffer.delete(index);
  }
  if (currentChunks.some((c,i) => c.spokenText !== fullParsed.chunks[i]?.spokenText)) {
    lookaheadRunId++;
    prebakedIndices.clear();
  }
  currentChunks = fullParsed.chunks;
  review.disabled=false;
  currentIndex = Math.min(currentIndex, Math.max(0, currentChunks.length - 1));
  renderActiveHighlight();
  nowTitleEl.textContent = fullParsed.title;
  nowSubEl.textContent = currentChunks[currentIndex]?.displayText || 'No selectable text found';
  void hydrateCachedPaperFromManifest();
  updatePrebakeBadge();

  // A short first page may have ended before the rest was extracted.
  if (isPlaying) {
    fillLookaheadBuffer(currentIndex);
  } else if (offlineBakeCheckbox?.checked) {
    startOptInOfflineDownload(currentIndex);
  } else if (playId === initialPlayId) {
    void prepareOpening();
  }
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
  const ticket = ++playId;
  const t0 = performance.now();
  const requested = t0;
  stopAudioElement();
  isPlaying = true;
  playBtn.textContent = 'Pause';

  const chunk = currentChunks[currentIndex];
  nowSubEl.textContent = chunk.displayText;
  renderActiveHighlight();
  const t1 = performance.now();

  // Priority 0 FIRST: never queue N+1 ahead of N in the single-threaded Kokoro worker!
  let wavBuf = lookaheadBuffer.get(currentIndex) || null;
  if (wavBuf) {
    lookaheadBuffer.delete(currentIndex);
  } else {
    if (endedAt) { missed = true; record('bufferMiss'); }
    wavBuf = await synthesizeChunkCached(currentIndex);
  }
  const t2 = performance.now();
  if (!isPlaying || ticket !== playId) return;

  if (!wavBuf) {
    // Strict Kokoro-only quality policy: never fall back to robotic browser OS voices
    showKokoroError('Kokoro-82M audio synthesis failed for this chunk. Click Retry Kokoro or download the Native App.');
    stopPlayback();
    return;
  }

  const blob = new Blob([wavBuf], { type: 'audio/wav' });
  currentAudioUrl = URL.createObjectURL(blob);
  currentAudio = audio;
  audio.ontimeupdate = updateDock;
  updateDock();
  audio.src = currentAudioUrl;
  audio.onplaying = () => {
    const t3 = performance.now();
    console.info(
      `[RR Timing] chunk=${currentIndex} text=${(t1 - t0).toFixed(1)}ms synth=${(t2 - t1).toFixed(1)}ms play=${(t3 - t0).toFixed(1)}ms`
    );
    record(endedAt ? 'transitionMs' : 'playToPlayingMs', t3 - (endedAt || requested));
    endedAt = 0;
    audio.onplaying = null;
  };
  currentAudio.onended = () => {
    if (ticket !== playId) return;
    if (isPlaying && currentIndex < currentChunks.length - 1) {
      endedAt = performance.now();
      currentIndex++;
      playCurrentChunk();
    } else {
      isPlaying = false;
      playBtn.textContent = 'Listen';
      updatePrebakeBadge();
    }
  };
  try { await currentAudio.play(); }
  catch {
    if (ticket === playId) stopPlayback();
    return;
  }
  if (ticket !== playId || !isPlaying) return;

  // NOW run the background Kokoro producer loop concurrently while chunk N plays!
  if (offlineBakeCheckbox?.checked && !isDownloadingOffline) {
    startOptInOfflineDownload(currentIndex + 1);
  } else {
    void fillLookaheadBuffer(currentIndex);
  }
}

function jumpAndPlay(targetIndex) {
  finishOpening(true);
  const clamped = Math.max(0, Math.min(currentChunks.length - 1, targetIndex));
  lookaheadCancelled = true;
  if (!lookaheadBuffer.has(clamped) && !prebakedIndices.has(clamped)) {
    cancelWorkerQueue();
  }
  // Flush stale lookahead entries outside the new target window
  for (const k of Array.from(lookaheadBuffer.keys())) {
    if (k < clamped || k > clamped + (smartEnabled() ? 32 : LOOKAHEAD_WINDOW)) {
      lookaheadBuffer.delete(k);
    }
  }
  endedAt = 0;
  currentIndex = clamped;
  playCurrentChunk();
}

function stopPlayback() {
  finishOpening(true);
  playId++;
  endedAt = 0;
  isPlaying = false;
  lookaheadCancelled = true;
  stopAudioElement();
  playBtn.textContent = 'Listen';
  updatePrebakeBadge();
}

playBtn.addEventListener('click', () => {
  if (opening) {
    if (requestedPlay) finishOpening();
    else { requestedPlay = true; playBtn.textContent = 'Play now'; }
    return;
  }
  if (isPlaying) {
    if (currentAudio && !audio.ended) {
      isPlaying = false;
      lookaheadCancelled = true;
      audio.pause();
      playBtn.textContent = 'Resume';
    } else stopPlayback();
  } else if (currentAudio && !audio.ended && playBtn.textContent === 'Resume') {
    isPlaying = true;
    playBtn.textContent = 'Pause';
    audio.play().catch(stopPlayback);
    fillLookaheadBuffer(currentIndex);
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
  const wasPlaying = isPlaying || requestedPlay;
  ratio = null; missed = false; openingDeadline = 0;
  stopPlayback();
  lookaheadCancelled = true;
  offlineBakeCancelled = true;
  isDownloadingOffline = false;
  cancelWorkerQueue();
  prebakedIndices.clear();
  lookaheadBuffer.clear();
  updatePrebakeBadge();
  if (wasPlaying) playCurrentChunk();
  else if (smartEnabled()) void prepareOpening();
  else if (offlineBakeCheckbox?.checked && currentChunks.length > 0) {
    startOptInOfflineDownload(currentIndex);
  }
});

speedSelect.addEventListener('change', () => {
  const wasPlaying = isPlaying || requestedPlay;
  ratio = null; missed = false; openingDeadline = 0;
  stopPlayback();
  lookaheadCancelled = true;
  offlineBakeCancelled = true;
  isDownloadingOffline = false;
  cancelWorkerQueue();
  prebakedIndices.clear();
  lookaheadBuffer.clear();
  updatePrebakeBadge();
  if (wasPlaying) playCurrentChunk();
  else if (smartEnabled()) void prepareOpening();
  else if (offlineBakeCheckbox?.checked && currentChunks.length > 0) {
    startOptInOfflineDownload(currentIndex);
  }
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

// ---------------------------------------------------------------------------
// 6. Hardware-Aware Download Banner + Extension Link (v3.2.0)
// ---------------------------------------------------------------------------
(async function initDownloadBanner() {
  const primaryBtn = document.getElementById('primary-download-btn');
  const listEl = document.getElementById('other-platforms-list');
  const extBtn = document.getElementById('extension-download-btn');
  const extDialog = document.getElementById('extension-dialog');
  const extZipLink = document.getElementById('ext-zip-download-link');
  const extBrowserUrlEl = document.getElementById('ext-browser-url');
  const copyExtUrlBtn = document.getElementById('copy-ext-url-btn');
  const noteEl = document.getElementById('release-status-note');
  if (!primaryBtn || !listEl) return;

  const browserInfo = detectBrowserExtensionInfo();
  if (extBrowserUrlEl) extBrowserUrlEl.textContent = browserInfo.extensionsUrl;
  if (copyExtUrlBtn) {
    copyExtUrlBtn.textContent = `Copy ${browserInfo.extensionsUrl}`;
    copyExtUrlBtn.onclick = async () => {
      try {
        await navigator.clipboard.writeText(browserInfo.extensionsUrl);
        copyExtUrlBtn.textContent = 'Copied!';
      } catch {
        copyExtUrlBtn.textContent = browserInfo.extensionsUrl;
      }
      setTimeout(() => { copyExtUrlBtn.textContent = `Copy ${browserInfo.extensionsUrl}`; }, 1800);
    };
  }

  extBtn?.addEventListener('click', () => {
    if (browserInfo.storeUrl) {
      window.open(browserInfo.storeUrl, '_blank', 'noopener,noreferrer');
    } else {
      extDialog?.showModal();
    }
  });

  const platform = detectVisitorPlatform();
  primaryBtn.textContent = PLATFORM_SPECS[platform]?.label || 'Download App';

  const result = await fetchLatestReleaseAssets({ platform });
  const { matched, fallbackUrl, tagName, ok } = result;
  primaryBtn.href = matched.primaryAsset?.browser_download_url || fallbackUrl || RELEASES_PAGE_URL;
  if (extZipLink) {
    extZipLink.href = matched.extensionAsset?.browser_download_url || fallbackUrl || RELEASES_PAGE_URL;
  }

  listEl.replaceChildren();
  for (const [key, spec] of Object.entries(PLATFORM_SPECS)) {
    const asset = matched.byPlatform[key];
    const a = document.createElement('a');
    a.href = asset?.browser_download_url || fallbackUrl || RELEASES_PAGE_URL;
    a.target = '_blank';
    a.rel = 'noopener noreferrer';
    a.textContent = asset ? `${spec.shortLabel} — ${asset.name}` : `${spec.shortLabel} (Releases)`;
    listEl.appendChild(a);
  }
  const allLink = document.createElement('a');
  allLink.href = fallbackUrl || RELEASES_PAGE_URL;
  allLink.target = '_blank';
  allLink.rel = 'noopener noreferrer';
  allLink.textContent = 'View all GitHub Releases →';
  listEl.appendChild(allLink);

  if (noteEl) {
    noteEl.textContent = ok && tagName
      ? `Latest release: ${tagName}`
      : 'Release API unavailable — links open GitHub Releases';
  }
})();

// ---------------------------------------------------------------------------
// 7. Morphing Bottom Panel (Full | Summary | Podcast | Q&A) & WAV Export
// ---------------------------------------------------------------------------
const morphNotesPanel = document.getElementById('morph-notes-panel');
const morphNotesTitle = document.getElementById('morph-notes-title');
const morphNotesList = document.getElementById('morph-notes-list');
const morphQaPanel = document.getElementById('morph-qa-panel');

function renderMorphPanel() {
  if (!morphNotesPanel || !morphQaPanel) return;
  if (activeListeningMode === 'qa') {
    morphNotesPanel.classList.add('hidden');
    morphQaPanel.classList.remove('hidden');
    return;
  }
  morphQaPanel.classList.add('hidden');
  if (activeListeningMode === 'summary' || activeListeningMode === 'podcast') {
    morphNotesPanel.classList.remove('hidden');
    morphNotesTitle.textContent =
      activeListeningMode === 'summary'
        ? `Summary Notes (4-Part Briefing) · ${currentChunks.length} items`
        : `Podcast Episode (6 Segments) · ${currentChunks.length} segments`;
    morphNotesList.replaceChildren();
    currentChunks.forEach((c, idx) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = `morph-note-item${idx === currentIndex ? ' active' : ''}`;
      btn.textContent = c.displayText;
      btn.onclick = () => jumpAndPlay(idx);
      morphNotesList.appendChild(btn);
    });
  } else {
    morphNotesPanel.classList.add('hidden');
  }
}

document.querySelectorAll('.mode-tab[data-mode]').forEach((btn) => {
  btn.addEventListener('click', () => {
    const mode = btn.dataset.mode;
    if (!mode) return;
    activeListeningMode = mode;
    document.querySelectorAll('.mode-tab[data-mode]').forEach((b) => {
      const active = b.dataset.mode === mode;
      b.classList.toggle('active', active);
      b.setAttribute('aria-selected', String(active));
    });
    if (mode !== 'qa' && extracted.length) {
      stopPlayback();
      cancelWorkerQueue();
      lookaheadBuffer.clear();
      prebakedIndices.clear();
      currentChunks = parsePages(extracted).chunks;
      currentIndex = 0;
      nowSubEl.textContent = currentChunks[0]?.displayText || 'Ready to listen';
      renderActiveHighlight(true);
    }
    renderMorphPanel();
    if (mode === 'qa') qaInput?.focus();
  });
});

// One-click full mode WAV export (16-bit mono PCM, client-side Blob download)
const exportWavBtn = document.getElementById('export-wav-btn');
const exportCancelBtn = document.getElementById('export-cancel-btn');
const exportProgressWrap = document.getElementById('export-progress-wrap');
const exportProgressBar = document.getElementById('export-progress-bar');
const exportProgressLabel = document.getElementById('export-progress-label');
let exportCancelled = false;

exportCancelBtn?.addEventListener('click', () => { exportCancelled = true; });
exportWavBtn?.addEventListener('click', async () => {
  if (!currentChunks.length) return;
  exportCancelled = false;
  exportWavBtn.disabled = true;
  exportCancelBtn?.classList.remove('hidden');
  exportProgressWrap?.classList.remove('hidden');
  try {
    const modeName = activeListeningMode === 'qa' ? 'full' : activeListeningMode;
    const total = currentChunks.length;
    const items = [];
    for (let i = 0; i < total; i++) {
      if (exportCancelled) break;
      const wav = lookaheadBuffer.get(i) || (await synthesizeChunkCached(i));
      if (wav) {
        items.push({
          wavBuffer: wav,
          isSectionBoundary: currentChunks[i].kind === 'heading',
        });
      }
      const pct = Math.round(((i + 1) / total) * 100);
      if (exportProgressBar) exportProgressBar.value = pct;
      if (exportProgressLabel) exportProgressLabel.textContent = `Generating ${modeName} WAV: ${i + 1}/${total} (${pct}%)`;
    }
    if (!exportCancelled && items.length > 0) {
      const merged = stitchWavBuffers(items);
      const fileName = buildExportFileName(nowTitleEl.textContent, modeName);
      triggerWavDownload(merged, fileName);
      if (exportProgressLabel) exportProgressLabel.textContent = `Saved ${fileName}`;
    }
  } finally {
    exportWavBtn.disabled = false;
    exportCancelBtn?.classList.add('hidden');
    setTimeout(() => exportProgressWrap?.classList.add('hidden'), 1800);
  }
});

const qaHistoryEl = document.getElementById('qa-history');
const qaForm = document.getElementById('qa-form');
const qaInput = document.getElementById('qa-input');
const qaMicBtn = document.getElementById('qa-mic-btn');

qaMicBtn?.addEventListener('click', () => {
  const SR = window.SpeechRecognition || window.webkitSpeechRecognition;
  if (!SR) {
    qaInput.placeholder = 'Voice input unavailable in this browser';
    return;
  }
  const rec = new SR();
  rec.lang = 'en-US';
  rec.onresult = (ev) => {
    const transcript = ev.results?.[0]?.[0]?.transcript || '';
    if (transcript) qaInput.value = transcript;
  };
  rec.start();
});

qaForm?.addEventListener('submit', async (ev) => {
  ev.preventDefault();
  const q = qaInput.value.trim();
  if (!q) return;
  qaInput.value = '';
  const askBtn = document.getElementById('qa-ask-btn');
  if (askBtn) askBtn.disabled = true;
  try {
    const ans = await askGroundedQuestion({
      question: q,
      index: bm25Index,
      strictFactCheck: activeReadingRules.strictFactCheckNumbers !== false,
      providerName: browserAiProvider.label,
      generate: browserAiProvider.available
        ? ({ prompt, temperature }) => runBrowserLocalAiPrompt({ provider: browserAiProvider, prompt, temperature })
        : null,
      onSentence: async (sent) => {
        // Strict Kokoro-only policy: auto-speak grounded Q&A sentence through dedicated Kokoro worker
        try {
          const worker = ensureWorker();
          const reqId = nextReqId++;
          const res = await new Promise((resolve) => {
            pendingWorkerReqs.set(reqId, resolve);
            worker.postMessage({
              type: 'synthesize',
              requestId: reqId,
              epoch: workerEpoch,
              text: sent,
              voice: 'af_heart',
              speed: parseFloat(speedSelect.value) || 1.0,
            });
          });
          if (res?.ok && res.wavBuffer) {
            const url = URL.createObjectURL(new Blob([res.wavBuffer], { type: 'audio/wav' }));
            const qaAudio = new Audio(url);
            qaAudio.onended = () => URL.revokeObjectURL(url);
            await qaAudio.play().catch(() => {});
          } else {
            showKokoroError('Kokoro-82M could not synthesize the Q&A reply. Click Retry Kokoro to reinitialize.');
          }
        } catch {
          showKokoroError('Kokoro-82M voice worker unavailable.');
        }
      },
    });
    if (qaHistoryEl.querySelector('.qa-empty')) qaHistoryEl.replaceChildren();
    const card = document.createElement('div');
    card.className = 'qa-card';
    const h = document.createElement('h4');
    h.textContent = ans.question;
    const p = document.createElement('p');
    p.textContent = ans.answer;
    const chips = document.createElement('div');
    chips.className = 'qa-chips';
    const badge = document.createElement('span');
    badge.className = `qa-badge${ans.isVerified ? '' : ' warn'}`;
    badge.textContent = ans.isVerified ? `Verified · ${ans.providerUsed}` : 'Unverified numbers stripped';
    chips.appendChild(badge);
    for (const cit of ans.citations) {
      const chip = document.createElement('button');
      chip.type = 'button';
      chip.className = 'qa-chip';
      chip.textContent = cit.label;
      chip.onclick = () => {
        const hitIdx = currentChunks.findIndex((c) => c.pageNumber === cit.pageIndex);
        if (hitIdx >= 0) {
          currentIndex = hitIdx;
          renderActiveHighlight(true);
        }
      };
      chips.appendChild(chip);
    }
    card.append(h, p, chips);
    qaHistoryEl.prepend(card);
  } finally {
    if (askBtn) askBtn.disabled = false;
  }
});

const rulesDialog = document.getElementById('rules-dialog');
const rulesBody = document.getElementById('rules-body');
function renderRulesDialog() {
  if (!rulesBody) return;
  rulesBody.replaceChildren();
  const makeCheck = (label, checked, onChange) => {
    const row = document.createElement('label');
    row.className = 'rule-row';
    const span = document.createElement('span');
    span.textContent = label;
    const box = document.createElement('input');
    box.type = 'checkbox';
    box.checked = !!checked;
    box.onchange = () => onChange(box.checked);
    row.append(span, box);
    rulesBody.appendChild(row);
  };
  const makeSelect = (label, value, options, onChange) => {
    const row = document.createElement('label');
    row.className = 'rule-row';
    const span = document.createElement('span');
    span.textContent = label;
    const sel = document.createElement('select');
    for (const [val, txt] of options) {
      const o = document.createElement('option');
      o.value = val;
      o.textContent = txt;
      sel.appendChild(o);
    }
    sel.value = value;
    sel.onchange = () => onChange(sel.value);
    row.append(span, sel);
    rulesBody.appendChild(row);
  };
  makeCheck('Front Matter: Title', activeReadingRules.readTitle, (v) => { activeReadingRules.readTitle = v; });
  makeCheck('Front Matter: First Author et al.', activeReadingRules.readFirstAuthorEtAl, (v) => { activeReadingRules.readFirstAuthorEtAl = v; });
  makeCheck('Front Matter: Full Author List', activeReadingRules.readFullAuthorList, (v) => { activeReadingRules.readFullAuthorList = v; });
  makeCheck('Front Matter: Affiliations / Emails / DOIs', activeReadingRules.readAffiliationsEmailsDois, (v) => { activeReadingRules.readAffiliationsEmailsDois = v; });
  for (const key of SECTION_KEYS) {
    makeSelect(
      `Section: ${SECTION_LABELS[key]}`,
      activeReadingRules.sectionRules[key] || 'readVerbatim',
      [['readVerbatim', 'Read Verbatim'], ['summarize', 'Summarize'], ['skip', 'Skip']],
      (v) => { activeReadingRules.sectionRules[key] = v; }
    );
  }
  makeSelect('Figures', activeReadingRules.figureRule, [['captionOnly', 'Caption Only'], ['aiSummary', 'AI Summary'], ['skip', 'Skip']], (v) => { activeReadingRules.figureRule = v; });
  makeSelect('Tables', activeReadingRules.tableRule, [['rangeSummary', 'Range Summary'], ['captionOnly', 'Caption Only'], ['skip', 'Skip']], (v) => { activeReadingRules.tableRule = v; });
  makeCheck('Equations (Spoken Rule)', activeReadingRules.explainEquations, (v) => { activeReadingRules.explainEquations = v; });
  makeCheck('Footnotes', activeReadingRules.readFootnotes, (v) => { activeReadingRules.readFootnotes = v; });
  makeCheck('Inline & Superscript Citations', activeReadingRules.readInlineAndSuperscriptCitations, (v) => { activeReadingRules.readInlineAndSuperscriptCitations = v; });
  makeCheck('Strict Fact-Check Numbers', activeReadingRules.strictFactCheckNumbers, (v) => { activeReadingRules.strictFactCheckNumbers = v; });
  makeSelect('Podcast Host Mode', activeReadingRules.podcastHostMode, [['singleHost', 'Single Host'], ['twoHost', 'Two-Host']], (v) => { activeReadingRules.podcastHostMode = v; });
  makeSelect('Podcast Tone', activeReadingRules.podcastTone, [['concise', 'Concise'], ['conversational', 'Conversational'], ['deepDive', 'Deep Dive']], (v) => { activeReadingRules.podcastTone = v; });
}

document.getElementById('open-rules-btn')?.addEventListener('click', () => {
  renderRulesDialog();
  rulesDialog?.showModal();
});
document.querySelectorAll('[data-preset]').forEach((btn) => {
  btn.addEventListener('click', () => {
    activeReadingRules = createReadingRulesPreset(btn.dataset.preset);
    renderRulesDialog();
  });
});
document.getElementById('rules-save-btn')?.addEventListener('click', () => {
  try { localStorage.setItem('rr-reading-rules-v32', JSON.stringify(activeReadingRules)); } catch {}
  rulesDialog?.close();
  if (extracted.length) filters.onchange();
});
