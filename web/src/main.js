import {legacySpeech,isWav} from './pcm.js';
import {AudioClock,PriorityQueue,identity} from './session.js';
import {dictionary} from './science.js';
import {cleanRaisedSpans} from "./paper.js";
import {
  applyMicroChunkStart,
  dockProgress,
  durationMs,
  readyMs,
  watermarks,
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
  DEFAULT_READING_RULES,
  rulesToParserOptions,
} from './reading-rules.js';
import { buildChunksFromPlainText } from './text-importer.js';
import { LayoutBoxCache } from './layout-mapper.js';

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

let ratio = null;
const visionLayoutCheckbox = document.getElementById('vision-layout-checkbox');
const layoutBadge = document.getElementById('layout-badge');
const textReaderEl = document.getElementById('text-reader');
const layoutBoxCache = new LayoutBoxCache();
let layoutWorker = null;
let layoutReqId = 1;
let activeBackendLabel = 'Kokoro: Initializing...';
let visionLayoutMode = 'auto';
const backendSelect=document.querySelector('#audio-backend');
backendSelect.value=localStorage.getItem('rr-backend')||'auto';
let lookaheadTargetSeconds = 60;
let skipHeadersFootersSetting = true;
let captionsOnlySetting = true;
let equationModeSetting = 'explain';
try {
  visionLayoutMode = localStorage.getItem('rr-vision-mode') || 'auto';
  lookaheadTargetSeconds = Number(localStorage.getItem('rr-buffer-target') || '60') || 60;
  skipHeadersFootersSetting = localStorage.getItem('rr-skip-headers') !== 'false';
  captionsOnlySetting = localStorage.getItem('rr-captions-only') !== 'false';
  equationModeSetting = localStorage.getItem('rr-equation-mode') || 'explain';
} catch {}

const pendingVision=new Map();
async function classifyDocument(doc,pages,id,hash){
  for(const pg of pages){
    if(id!==documentId || visionLayoutMode!=='on'||!visionLayoutCheckbox.checked)return;
    const key='doclayout/v45/'+hash+'/'+pg.pageNumber;
    try{
      let boxes=await cache.get(key);
      if(!Array.isArray(boxes)){
        const pdf=await doc.getPage(pg.pageNumber);
        const size=pdf.getViewport({scale:1});
        const viewport=pdf.getViewport({scale:1024/Math.max(size.width,size.height)});
        const canvas=document.createElement('canvas');
        canvas.width=Math.round(viewport.width);canvas.height=Math.round(viewport.height);
        await pdf.render({canvasContext:canvas.getContext('2d'),viewport}).promise;
        if(id!==documentId)return;
        const bitmap=await createImageBitmap(canvas);
        const requestId=layoutReqId++;
        const worker=ensureLayoutWorker();
        boxes=await new Promise((resolve,reject)=>{
          const timer=setTimeout(()=>reject(Error('Layout timeout')),90000);
          pendingVision.set(requestId,msg=>{
            clearTimeout(timer);
            if(msg.error)reject(Error(msg.error));else resolve(msg.boxes);
          });
          worker.postMessage({type:'vision',requestId,bitmap},[bitmap]);
        }).finally(()=>pendingVision.delete(requestId));
        if(id!==documentId)return;
        if(!cache.ephemeralMode)void cache.commit(key,boxes,key);
      }
      if(id!==documentId||visionLayoutMode!=='on'||!visionLayoutCheckbox.checked)return;
      layoutBoxCache.set(hash,pg.pageNumber,boxes);
      pg.boxes=boxes;
      layoutBadge.classList.remove('hidden');
      layoutBadge.textContent='DocLayout · p'+pg.pageNumber;
      if(region.onclick!==restorePaper && !extracting && (pg.pageNumber<=3 || pg.pageNumber%5===0 || pg===pages.at(-1))){
        installQueue(parsePages(pages).chunks,true);
        renderActiveHighlight();
      }
    }catch(error){
      if(id!==documentId)return;
      layoutBadge.classList.remove('hidden');
      layoutBadge.textContent='XY-Cut · p'+pg.pageNumber;
      console.warn('DocLayout failed, using XY-Cut on page',pg.pageNumber,error);
      if(!String(error).includes('No confident')) {
        for(const rest of pages)if(rest.pageNumber>pg.pageNumber)console.warn('XY-Cut fallback on page',rest.pageNumber);
        return;
      }
    }
  }
}
function ensureLayoutWorker() {
  if (layoutWorker) return layoutWorker;
  layoutWorker = new Worker(new URL('./layout.worker.js', import.meta.url), { type: 'module' });
  layoutWorker.onmessage = (ev) => {
    const msg = ev.data || {};
    if(msg.type==='vision'){pendingVision.get(msg.requestId)?.(msg);return;}
    if (msg.type === 'diagnostic') {
      console.info('[Research Reader Layout]', msg.message);
    } else if (msg.type === 'result' && msg.documentId===documentId && currentPdfHash && Array.isArray(msg.boxes)) {
      layoutBoxCache.set(currentPdfHash, msg.pageNumber, msg.boxes);
      if (layoutBadge) {
        layoutBadge.classList.remove('hidden');
        layoutBadge.textContent = `${msg.fallback === 'xy-cut' ? 'XY-Cut' : 'DocLayout'} · p${msg.pageNumber}`;
      }
    }
  };
  layoutWorker.onerror=()=>{
    for(const finish of pendingVision.values())finish({error:'Layout worker unavailable'});
    layoutWorker?.terminate();layoutWorker=null;
  };
  layoutWorker.postMessage({ type: 'init' });
  return layoutWorker;
}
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
let activeReadingRules = DEFAULT_READING_RULES;
try {
  const savedRules = localStorage.getItem('rr-reading-rules-v40');
  if (savedRules) activeReadingRules = { ...DEFAULT_READING_RULES, ...JSON.parse(savedRules) };
} catch {}
const filters = document.querySelector('.filters');
// Persist only source positions and exclusions. Never store PDF text in localStorage.
let order = {};
const orderKey=()=> 'rr-order-v3-'+currentPdfHash;
const editor=document.querySelector('#order-editor');
const review=document.querySelector('#review-order');
function clearOrders(){
  for(const key of Object.keys(localStorage))if(key.startsWith('rr-order-v3-')||key.startsWith('rr-position-'))localStorage.removeItem(key);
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
  const inputs=pages.map(pg=>({
    ...pg, boxes: visionLayoutMode==='on' && visionLayoutCheckbox.checked?pg.boxes:undefined
  }));
  const parsed=buildSanitizedChunksFromPages(inputs, {
    fallbackTitle,
    ...options,
    readTitle:activeReadingRules.readTitle,
    readAuthor:activeReadingRules.readFirstAuthorEtAl,
    readAllAuthors:activeReadingRules.readFullAuthorList,
    citations:activeReadingRules.readInlineAndSuperscriptCitations,
    figures: (options.figures && ruleOpts.figures),
    tables: (options.tables && ruleOpts.tables),
    equations: equationModeSetting !== 'skip' && options.equations && ruleOpts.equations,
    tableSummaries: !captionsOnlySetting && activeReadingRules.tableRule==='rangeSummary',
    equationMode: equationModeSetting,
    skipHeadersFooters: skipHeadersFootersSetting,
    footnotes: !skipNotes.checked || ruleOpts.footnotes,
    skipReferences: !options.references && ruleOpts.skipReferences,
    appendices: options.appendices || ruleOpts.appendices,
  });
  const ordered = raw ? parsed : applyOrder(parsed);
  if (raw) return ordered;
  return { ...ordered, chunks: applyMicroChunkStart(ordered.chunks, { maxChars: 100, microCount: 3 }) };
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
  manual=false; prepareAhead();
};
const follow = document.querySelector('#follow');
const position = document.querySelector('#position');
const expand = document.querySelector('#expand');
const viewportElement = document.querySelector('.workspace');
const returnToTextBtn = document.querySelector('#return-to-text-btn');
let manualUntil = 0;
function syncReturnToTextPill() {
  if (!returnToTextBtn) return;
  const activeEl =
    pdfPagesEl.querySelector('.highlight-box') ||
    textReaderEl?.querySelector('.text-chunk.active');
  if (!activeEl || !currentChunks.length || performance.now() >= manualUntil) {
    returnToTextBtn.classList.add('hidden');
    return;
  }
  const box = activeEl.getBoundingClientRect();
  const view = viewportElement.getBoundingClientRect();
  const outOfView = box.bottom < view.top || box.top > view.bottom;
  returnToTextBtn.classList.toggle('hidden', !outOfView);
}
try { follow.checked = localStorage.getItem('rr-follow') === 'true'; } catch {}
follow.onchange = () => {
  try { localStorage.setItem('rr-follow', String(follow.checked)); } catch {}
  if (follow.checked) {
    manualUntil = 0;
    returnToTextBtn?.classList.add('hidden');
    renderActiveHighlight(true);
  }
};
for (const type of ['wheel','pointerdown','touchmove','keydown']) {
  viewportElement.addEventListener(type, () => {
    manualUntil = performance.now() + 8000;
    requestAnimationFrame(syncReturnToTextPill);
  }, { passive: true });
}
viewportElement.addEventListener('scroll', () => {
  if (performance.now() < manualUntil) syncReturnToTextPill();
}, { passive: true });
returnToTextBtn?.addEventListener('click', () => {
  manualUntil = 0;
  returnToTextBtn.classList.add('hidden');
  renderActiveHighlight(true);
});
document.querySelector('#locate').onclick = () => {
  manualUntil = 0;
  returnToTextBtn?.classList.add('hidden');
  renderActiveHighlight(true);
};
position.onchange = () => jumpAndPlay(Number(position.value));
document.querySelector('#section-nav').onchange=event=>{
  if(event.target.value!=='')jumpAndPlay(Number(event.target.value));
  event.target.value='';
};
expand.onclick = () => {
  const nav=document.querySelector('#section-nav');
  nav.replaceChildren(new Option('Go to section',''));
  currentChunks.forEach((c,i)=>{if(c.kind==='heading'||c.kind==='title')nav.add(new Option(c.displayText,i));});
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
  activeReadingRules.readFootnotes=!skipNotes.checked;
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
  if(!total)document.querySelector('#slow-tip').hidden=true;
  const fraction=currentAudio?.duration?currentAudio.currentTime/currentAudio.duration:0;
  const offline=!extracting&&total>0&&prebakedIndices.size===total&&!cache.ephemeralMode;
  const stats=dockProgress(currentIndex,total,fraction,!!currentAudio,lookaheadBuffer,offline,getActiveRemainingMs(),rate());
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
  cache.memory.clear();
  cache.ephemeralMode = ephemeralCheckbox.checked;
  if(cache.ephemeralMode){layoutBoxCache.pagesByHash.clear();clearOrders();prebakedIndices.clear();offlineBakeCheckbox.checked=false;offlineBakeCancelled=true;}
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
  layoutBoxCache.pagesByHash.clear();
  ttsWorker?.terminate();
  ttsWorker=null;
  setEnginePill(false,'Voice cache cleared');
  layoutWorker?.terminate();layoutWorker=null;
  for(const finish of pendingVision.values())finish({error:'Cache cleared'});
  await window.caches?.delete('rr-layout-v45');
  await cache.clearAllLocalCaches();
  updatePrebakeBadge();
  engineBadge.textContent = 'Local cache & Kokoro model cache cleared';
});

if (offlineBakeCheckbox) {
  offlineBakeCheckbox.checked = false;
  offlineBakeCheckbox.addEventListener('change', () => {
    if(offlineBakeCheckbox.checked && cache.ephemeralMode){
      offlineBakeCheckbox.checked=false;
      engineBadge.textContent='Disable clear-on-close to save full offline audio';
      return;
    }
    if (offlineBakeCheckbox.checked && currentChunks.length > 0 && !extracting) {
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
    topEnginePill.textContent = ready ? 'Voice ready' : 'Warming Engine...';
    topEnginePill.dataset.ready = ready ? 'true' : 'false';
  }
  if (detailText) {
    engineBadge.textContent = detailText;
  }
}

let lastPlaybackError = false;
function showKokoroError(message, { playback = false } = {}) {
  lastPlaybackError = playback;
  const banner = document.getElementById('kokoro-error-banner');
  const txt = document.getElementById('kokoro-error-text');
  if (txt) txt.textContent = message;
  banner?.classList.remove('hidden');
  console.error('[RR Audio] ERROR:', message);
}
function hideKokoroError() {
  lastPlaybackError = false;
  document.getElementById('kokoro-error-banner')?.classList.add('hidden');
}
let gpuFailed=false;
function selectedBackend(){
  return gpuFailed?'wasm':backendSelect.value;
}

document.getElementById('kokoro-retry-btn')?.addEventListener('click', () => {
  const shouldReplay = lastPlaybackError && currentChunks.length > 0;
  hideKokoroError();
  gpuFailed=false;
  cancelWorkerQueue();
  ttsWorker?.terminate();
  ttsWorker = null;
  ensureWorker().postMessage({ type: 'init', preference:selectedBackend(), voice: voiceSelect.value });
  if (shouldReplay) {
    void playCurrentChunk();
  }
});

backendSelect.onchange=()=>{
  gpuFailed=false;
  localStorage.setItem('rr-backend',backendSelect.value);
  ttsWorker?.terminate();
  ttsWorker=null;
  activeBackendLabel='Checking backend…';
  document.querySelector('#settings-backend-badge').textContent=activeBackendLabel;
  voiceSelect.dispatchEvent(new Event('change'));
  ensureWorker().postMessage({type:'init',preference:selectedBackend()});
};
function ensureWorker() {
  if (ttsWorker) return ttsWorker;
  ttsWorker = new Worker(new URL('./tts-worker.js', import.meta.url), { type: 'module' });
  const owner=ttsWorker;
  ttsWorker.onerror = (event) => {
    if(owner!==ttsWorker)return;
    const reason = event?.message || event?.error?.message || 'Worker script failed to load or crashed';
    console.error('[RR Audio] tts-worker error:', reason, event);
    ttsWorker?.terminate();
    ttsWorker = null;
    const fallback=selectedBackend()==='webgpu';
    if(fallback)gpuFailed=true;
    for (const resolve of pendingWorkerReqs.values()) resolve({failedWorker:true, error: reason});
    pendingWorkerReqs.clear();
    if(fallback){
      ensureWorker().postMessage({type:'init',preference:'wasm'});
      return;
    }
    engineBadge.textContent = 'Kokoro unavailable';
    showKokoroError(`Kokoro-82M voice worker failed: ${reason}. Click Retry Kokoro or install the Native App.`, { playback: currentChunks.length > 0 });
  };
  ttsWorker.onmessage = (event) => {
    if(owner!==ttsWorker)return;
    const msg = event.data || {};
    if (msg.type === 'diagnostic') {
      console.info('[Research Reader Kokoro]', msg.message);
    } else if (msg.type === 'status') {
      setEnginePill(false, msg.stage);
    } else if (msg.type === 'ready') {
      if (!lastPlaybackError) hideKokoroError();
      if(msg.loadMs!=null){record('modelLoadMs',msg.loadMs);record('warmupMs',msg.warmupMs);}
      const b = String(msg.backend || 'WASM');
      if(backendSelect.value==='webgpu'&&b.includes('WASM'))gpuFailed=true;
      activeBackendLabel = 'Kokoro: '+b;
      const backendBadge = document.getElementById('settings-backend-badge');
      if (backendBadge) backendBadge.textContent = activeBackendLabel;
      const cacheStatus = document.getElementById('settings-cache-status');
      if (cacheStatus) cacheStatus.textContent = `Kokoro ready (${activeBackendLabel}) · ${layoutBoxCache.pagesByHash?.size || 0} PDF(s) cached`;
      record('engineReadyFromNavigationMs', performance.now());
      setEnginePill(true, `${activeBackendLabel} · af_heart ready`);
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
  if(navigator.onLine && localStorage.getItem('rr-prep')!=='battery')ensureWorker().postMessage({ type: 'init', preference:selectedBackend(), voice: voiceSelect.value });
})();

function cancelWorkerQueue() {
  retryAfter=0; filling=true; workerEpoch++; queue.cancel(); offlineRunId++; lookaheadRunId++; isDownloadingOffline=false;
  ttsWorker?.postMessage({ type: 'cancel',epoch:workerEpoch });
  for (const [, resolve] of pendingWorkerReqs) {
    resolve({ cancelled: true });
  }
  pendingWorkerReqs.clear();
}

const queue = new PriorityQueue();
const prep=document.querySelector('#preparation');
const lex=document.querySelector('#lexicon');
lex.value=localStorage.getItem('rr-lex')||'';
prep.value=localStorage.getItem('rr-prep')||'smart';
let rewrite=dictionary(lex.value);
lex.oninput=()=>{
  const sample=lex.value.split('\n').at(-1).split('=')[0].trim();
  document.querySelector('#lex-preview').textContent=dictionary(lex.value)(sample);
};
lex.onchange=()=>{
  localStorage.setItem('rr-lex',lex.value);
  rewrite=dictionary(lex.value);
  if(extracted.length)filters.onchange();
  else if(currentChunks.length)voiceSelect.dispatchEvent(new Event('change'));
};
prep.onchange=()=>{
  localStorage.setItem('rr-prep',prep.value);
  lookaheadRunId++;
  filling=true;
  prepareAhead();
};
const rate=()=>Number(speedSelect.value)||1;
let extracting=false, waiting=false, resumeSource='', manual=false;
let firstReady=0;
const saving=new Map();
// A hung GPU call cannot be recovered by sending another message to its worker.
// Terminate it and replay the same request once on a fresh CPU worker.
async function requestSpeech(index,epoch,text,voice){
  for(let attempt=0;attempt<2;attempt++){
    if(epoch!==workerEpoch)return null;
    const worker=ensureWorker(), requestId=nextReqId++;
    const preference=selectedBackend();
    const result=await new Promise(resolve=>{
      activeJob=index+1;
      const timer=setTimeout(()=>{
        worker.terminate();
        if(ttsWorker===worker)ttsWorker=null;
        finish({failedWorker:true,error:'Kokoro timed out'});
      },preference==='webgpu'?90000:180000);
      function finish(reply){
        pendingWorkerReqs.delete(requestId);
        clearTimeout(timer);
        activeJob=null;
        resolve(reply);
      }
      pendingWorkerReqs.set(requestId,finish);
      try{
        diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t1=chunkQueued idx=${index} req=${requestId} chars=${text.length} voice=${voice} pref=${preference}`);
        worker.postMessage({type:'synthesize',diagnostics,preference,requestId,epoch,text,voice,speed:1});
      }
      catch(error){finish({failedWorker:true,error:String(error)});}
    });
    if(!result?.failedWorker || preference==='wasm' || epoch!==workerEpoch)return result;
    gpuFailed=true;
    if(ttsWorker===worker){worker.terminate();ttsWorker=null;}
    setEnginePill(false,'Retrying with CPU/WASM');
  }
}
function synthesizeChunkCached(index,priority=0){
  const chunk=currentChunks[index];
  if(!chunk)return Promise.resolve(null);
  const epoch=workerEpoch, voice=chunk.voiceIdOverride||voiceSelect.value;
  const text=rewrite(chunk.spokenText);
  const requested=performance.now();
  const paper=currentPdfHash, generation=cache.generation;
  const valid=()=>epoch===workerEpoch && generation===cache.generation &&
    paper===currentPdfHash && currentChunks[index]?.spokenText===chunk.spokenText;
  return (async()=>{
    const base=await identity(text,voice);
    const key=base+(backendSelect.value==='wasm'?'/cpu45':backendSelect.value==='webgpu'?'/gpu2':'/auto45');
    if(!valid())return null;
    let wav=await cache.get(key);
    if(!isWav(wav)&&backendSelect.value==='auto')wav=await cache.get(base+'/cpu45');
    const persisted=isWav(wav)&&!cache.ephemeralMode&&!saving.has(key);
    if(!isWav(wav) && !cache.ephemeralMode && !navigator.onLine){
      wav=legacySpeech(await cache.get(base+'/cpu2')) || legacySpeech(await cache.get(base));
    }
    if(!isWav(wav) && !cache.ephemeralMode && !navigator.onLine){
      const legacy=await cache.getManifest(paper.slice(0,16),voice,1);
      if(legacy?.chunks?.[index]?.phrased_text===text)wav=legacySpeech(await cache.get(cache.makeKey(paper.slice(0,16),voice,1,index)));
    }
    if(!valid())return null;
    reads++; if(isWav(wav))hits++;
    record('cacheHit',Number(isWav(wav)));
    if(!isWav(wav)){
      wav=await queue.run(key,priority,async()=>{
        if(epoch!==workerEpoch)return null;
        const hit=cache.memory.get(key);
        if(isWav(hit))return hit;
        const start=performance.now();
        record('queueWaitMs',start-requested);
        const res=await requestSpeech(index,epoch,text,voice);
        if(!res?.ok||epoch!==workerEpoch||!isWav(res.wavBuffer)){
          if(epoch===workerEpoch && !res?.cancelled){
            const reason = res?.error || (res?.ok ? 'Invalid or silent PCM output' : 'Worker returned empty audio');
            showKokoroError(`Kokoro could not synthesize this chunk: ${reason}`, { playback: true });
          }
          return null;
        }
        const elapsed=res.inferenceMs??(performance.now()-start);
        const duration=durationMs(res.wavBuffer);
        if(duration<1)return null;
        ratio=ratio===null?elapsed/duration:.75*ratio+.25*elapsed/duration;
        record('synthesisRatio',elapsed/duration);
        record('synthesisMs',elapsed);
        record('generatedMs',duration);
        return res.wavBuffer;
      });
    } else {
      diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t3=cacheHit idx=${index} bytes=${wav.byteLength} durationMs=${durationMs(wav)}`);
    }
    if(!valid()||!isWav(wav))return null;
    if(!firstReady){firstReady=performance.now();record('firstPreparedMs',firstReady-openedAt);}
    cache.remember(key,wav);
    if(!cache.ephemeralMode){
      const source=JSON.stringify(['map3',paper,voice,chunk.sourceId||chunk.anchor||index]);
      if(persisted)prebakedIndices.add(index);
      else {
        const write=saving.get(key)??cache.commit(key,wav,source,generation);
        saving.set(key,write);
        write.then(ok=>{
          if(saving.get(key)===write)saving.delete(key);
          if(!ok)cache.memory.delete(key);
          if(!valid())return;
          if(ok)prebakedIndices.add(index);
          else engineBadge.textContent='Storage unavailable · playing from memory';
          updatePrebakeBadge();
        });
        if(priority===3)await write;
      }
    }
    return wav;
  })();
}
let openedAt=0;
function prepareAhead(){
  if(isPlaying){void fillLookaheadBuffer();return;}
  if(prep.value!=='battery'&&!manual&&!resumeSource)void fillLookaheadBuffer();
}
function updatePrebakeBadge() {
  updateDock();
  if (currentChunks.length === 0) {
    prebakeBadge.classList.add('hidden');
    return;
  }
  if(isPlaying&&!currentAudio){
    prebakeBadge.classList.remove('hidden');
    prebakeBadge.textContent=waiting?'Preparing page…':endedAt?'Buffering…':'Preparing speech…';
    return;
  }
  if (isPlaying || (!isDownloadingOffline && lookaheadBuffer.size > 0 && (extracting||prebakedIndices.size!==currentChunks.length))) {
    const seconds = Math.floor(readyMs(lookaheadBuffer, currentIndex + (currentAudio ? 1 : 0), getActiveRemainingMs()) / rate() / 1000);
    prebakeBadge.classList.remove('hidden');
    prebakeBadge.textContent = `${seconds} s ${currentAudio ? 'ready ahead' : 'ready'}`;
    return;
  }
  const done = prebakedIndices.size;
  const total = currentChunks.length;
  if (!extracting && !cache.ephemeralMode && done >= total) {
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
  if (done > 0) {
    prebakeBadge.classList.remove('hidden');
    prebakeBadge.textContent = `${done}/${total} chunks cached`;
  } else {
    prebakeBadge.classList.add('hidden');
  }
}

let lookaheadRunId = 0;
let offlineRunId = 0;

let producer=null;
let filling=true, retryAfter=0, underruns=0, hits=0, reads=0, activeJob=null;
function reserveState(){
  const first=currentIndex+Number(!!currentAudio);
  const limits=watermarks(lookaheadTargetSeconds,(ratio||0)*rate(),prep.value==='battery',navigator.deviceMemory);
  const ahead=readyMs(lookaheadBuffer,first,getActiveRemainingMs())/rate();
  let next=first;
  while(lookaheadBuffer.has(next)&&durationMs(lookaheadBuffer.get(next)))next++;
  return {first,next,ahead,...limits};
}
function fillLookaheadBuffer(){
  lookaheadCancelled=false;
  if(producer?.run===lookaheadRunId)return producer.done;
  if(performance.now()<retryAfter)return;
  const state=producer={run:lookaheadRunId};
  state.done=replenish(state).catch(error=>{
    console.warn('Audio preparation',error);
    retryAfter=performance.now()+3000;
  }).finally(()=>{if(producer===state)producer=null;});
  return state.done;
}

async function replenish(state){
  // Re-read the live consumer position after every await. No fixed end index
  // or captured PDF length survives a seek, page append or playback transition.
  while(!lookaheadCancelled && state.run===lookaheadRunId){
    if(isPlaying&&!currentAudio)return; // P0 owns the requested segment.
    const {first,next,ahead,high,low,critical,clips,bytes}=reserveState();
    for(const k of lookaheadBuffer.keys())
      if(k<first||k>=first+clips)lookaheadBuffer.delete(k);
    if(ahead<=low || next===first)filling=true;
    if(ahead>=high && next>first)filling=false;
    if(!filling||next>=currentChunks.length||next-first>=clips)return;
    const used=[...lookaheadBuffer.values()].reduce((n,w)=>n+w.byteLength,0);
    if(used>=bytes)return;
    const wav=await synthesizeChunkCached(next,ahead<=critical?1:2);
    if(state.run!==lookaheadRunId||lookaheadCancelled)return;
    if(!wav){retryAfter=performance.now()+10000;return;}
    if(next>first && used+wav.byteLength>bytes){filling=false;return;}
    if(next>=currentIndex+Number(!!currentAudio))lookaheadBuffer.set(next,wav);
    updatePrebakeBadge();
    void scheduleMore();
  }
}

// Independent of ended/timeupdate, including during long clips and parsing.
setInterval(()=>{
  if(!currentChunks.length)return;
  const {ahead,next,low}=reserveState();
  if(!manual && !resumeSource && next<currentChunks.length &&
     (filling || ahead<=low) && (isPlaying || prep.value!=='battery') && !producer)prepareAhead();
  const slow=ratio*rate()>=1 && next<currentChunks.length;
  const stats={ahead:ahead/1000,rtf:ratio,active:activeJob,underruns,
    next:next<currentChunks.length?next+1:null,hitRate:reads?hits/reads:null,
    backend:activeBackendLabel,index:currentIndex};
  if(diagnostics)window.readerMetrics.audio=stats;
  document.querySelector('#audio-stats').textContent=[
    ratio==null?'RTF pending':'RTF '+ratio.toFixed(2),
    Math.floor(stats.ahead)+'s ahead',activeJob?'Synthesizing '+activeJob:'Idle',
    'Next '+(stats.next??'—'),underruns+' underruns',
    reads?Math.round(100*stats.hitRate)+'% cache hits':'Cache pending'
  ].join(' · ');
  const tip=document.querySelector('#slow-tip');
  tip.hidden=!(slow && ahead<low && !isDownloadingOffline && !manual);
  const hint=document.querySelector('#ready-pill');
  if(slow && ahead<low && !isDownloadingOffline)
    hint.title='Speech generation is slower than playback. Pause to build a reserve or download full audio offline.';
  else hint.title='';
  if(slow && ahead<low && !isDownloadingOffline && !currentAudio && isPlaying)
    prebakeBadge.textContent='Slow synthesis · prepare full audio offline';
},500);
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
      await synthesizeChunkCached(idx,3);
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
    .join('');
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

  const wrapper = pdfPagesEl.children[pageNumber-1];

  const canvas = document.createElement('canvas');
  wrapper.style.aspectRatio = viewport.width + ' / ' + viewport.height;
  const ctx = canvas.getContext('2d');

  const highlightLayer = document.createElement('div');
  highlightLayer.className = 'highlight-layer';

  wrapper.appendChild(canvas);
  wrapper.appendChild(highlightLayer);
  wireRegion(wrapper,pageNumber);

  wrapper.title = 'Double-click any paragraph to read from here';
  wrapper.addEventListener('dblclick', (e) => {
    const rect = wrapper.getBoundingClientRect();
    const nx = (e.clientX - rect.left) / rect.width;
    const ny = (e.clientY - rect.top) / rect.height;
    diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t0=pdfDoubleClick page=${pageNumber} nx=${nx.toFixed(3)} ny=${ny.toFixed(3)}`);
    handlePdfTap(pageNumber, nx, ny);
  });

  let task;
  const requestedAt=openedAt;
  const paint = async () => {
    canvas.width = Math.floor(viewport.width);
    canvas.height = Math.floor(viewport.height);
    task = pdfPage.render({ canvasContext: ctx, viewport });
    try { await task.promise; if(pageNumber===1&&wrapper.isConnected)record('firstCanvasMs', performance.now()-requestedAt); }
    catch (error) { if (error.name !== 'RenderingCancelledException') throw error; }
  };
  if (pageNumber === 1) void paint().catch(()=>{if(wrapper.isConnected)engineBadge.textContent='Page rendering failed';});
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
const region=document.querySelector('#read-region');
region.onclick=()=>{
  const enabled=pdfPagesEl.classList.toggle('select-region');
  region.setAttribute('aria-pressed',String(enabled));
  region.textContent=enabled?'Cancel selection':'Read region';
};
function wireRegion(wrapper,pageNumber){
  let start,box;
  function point(e){
    const rect=wrapper.getBoundingClientRect();
    return [Math.max(0,Math.min(1,(e.clientX-rect.left)/rect.width)),Math.max(0,Math.min(1,(e.clientY-rect.top)/rect.height))];
  }
  wrapper.onpointerdown=e=>{
    if(!pdfPagesEl.classList.contains('select-region')||!e.isPrimary)return;
    wrapper.setPointerCapture(e.pointerId);
    start=point(e);
    box=document.createElement('div');box.className='read-selection';wrapper.append(box);
  };
  wrapper.onpointermove=e=>{
    if(!start)return;
    const [x,y]=point(e);
    Object.assign(box.style,{left:100*Math.min(x,start[0])+'%',top:100*Math.min(y,start[1])+'%',width:100*Math.abs(x-start[0])+'%',height:100*Math.abs(y-start[1])+'%'});
  };
  wrapper.onpointercancel=()=>{box?.remove();start=null;};
  wrapper.onpointerup=e=>{
    if(!start)return;
    const [x,y]=point(e),[a,b]=start;start=null;box.remove();
    const lines=extracted.find(p=>p.pageNumber===pageNumber)?.lines.filter(l=>
      l.right>Math.min(x,a)&&l.left<Math.max(x,a)&&l.bottom>Math.min(y,b)&&l.top<Math.max(y,b))||[];
    if(!lines.length){engineBadge.textContent='Draw over selectable text';return;}
    region.click();
    const list=buildChunksFromPlainText(lines.map(l=>l.text).join(' '),{title:''}).chunks.filter(c=>c.kind!=='title');
    if(!list.length)return;
    const unlockPromise=unlock();
    stopPlayback();cancelWorkerQueue();lookaheadBuffer.clear();prebakedIndices.clear();
    currentChunks=applyMicroChunkStart(list.map((c,i)=>({...c,rects:lines,pageNumber,sourceId:'region/'+pageNumber+'/'+i})));
    currentIndex=0;region.textContent='Restore paper';
    region.onclick=restorePaper;
    void playCurrentChunk(unlockPromise);
  };
}
const startRegion=region.onclick;
function restorePaper(){
  region.onclick=startRegion;region.textContent='Read region';
  if(extracted.length)filters.onchange();
}
function renderActiveHighlight(force = false) {
  updateDock();
  if (textReaderEl && !textReaderEl.classList.contains('hidden')) {
    textReaderEl.querySelectorAll('.text-chunk').forEach((el, idx) => {
      el.classList.toggle('active', idx === currentIndex);
    });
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
    returnToTextBtn?.classList.add('hidden');
  } else {
    syncReturnToTextPill();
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

async function openPlainTextDocument(rawText, { title = 'Document', isMarkdown = false } = {}) {
  underruns=hits=reads=0;ratio=null;
  const id=++documentId; extracting=false; openedAt=performance.now(); firstReady=0;
  observers.splice(0).forEach((o) => o.disconnect());
  stopPlayback();
  cancelWorkerQueue();
  lookaheadBuffer.clear();
  prebakedIndices.clear();
  extracted = [];
  currentPdfDoc?.destroy();
  currentPdfDoc = null;
  region.onclick=startRegion;region.textContent='Read region';region.disabled=true;
  pdfPagesEl.classList.remove('select-region');
  const digest=await sha256Hex(new TextEncoder().encode(rawText).buffer);
  if(id!==documentId)return;
  currentPdfHash=digest;
  const parsed = buildChunksFromPlainText(rawText, { title, isMarkdown });
  currentChunks = applyMicroChunkStart(parsed.chunks, { maxChars: 100, microCount: 3 });
  currentIndex=cache.ephemeralMode?0:Math.min(Math.max(0,currentChunks.length-1),Number(localStorage.getItem('rr-position-'+digest))||0);
  resumeSource='';manual=false;
  prepareAhead();
  emptyState.classList.add('hidden');
  pdfPagesEl.classList.add('hidden');
  textReaderEl?.classList.remove('hidden');
  playerBar.classList.remove('hidden');
  if (textReaderEl) {
    textReaderEl.replaceChildren();
    currentChunks.forEach((c, idx) => {
      const p = document.createElement('p');
      p.className = `text-chunk${idx === 0 ? ' active' : ''}`;
      p.textContent = c.displayText;
      p.title = 'Double-click to read from here';
      p.ondblclick = () => {
        diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t0=textDoubleClick idx=${idx}`);
        jumpAndPlay(idx);
      };
      textReaderEl.appendChild(p);
    });
  }
  nowTitleEl.textContent = parsed.title;
  nowSubEl.textContent = currentChunks[currentIndex]?.displayText || 'Ready to listen';
  engineBadge.textContent = `${isMarkdown ? 'Markdown' : 'Text'} · ${currentChunks.length} chunks`;
  updatePrebakeBadge();
}

async function handlePdfFile(file) {
  const lower = (file.name || '').toLowerCase();
  if (lower.endsWith('.txt') || lower.endsWith('.md') || lower.endsWith('.markdown')) {
    const load=++documentId;
    const text = await file.text();
    if(load!==documentId)return;
    await openPlainTextDocument(text, {
      title: file.name.replace(/\.(txt|md|markdown)$/i, ''),
      isMarkdown: lower.endsWith('.md') || lower.endsWith('.markdown'),
    });
    return;
  }
  textReaderEl?.classList.add('hidden');
  const id = ++documentId;
  try {
    await openPdf(file, id);
  } catch {
    if (id === documentId) engineBadge.textContent = 'PDF could not be fully processed';
  }
}

async function openPdf(file, id) {
  underruns=hits=reads=0;
  region.onclick=startRegion;region.textContent='Read region';region.disabled=true;pdfPagesEl.classList.remove('select-region');
  const start = openedAt = performance.now(); firstReady=0; extracting=true; resumeSource="";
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
  const shells=document.createDocumentFragment();
  for(let n=1;n<=doc.numPages;n++){
    const shell=document.createElement('div');
    shell.className='pdf-page-wrapper';shell.dataset.page=String(n);
    shell.style.aspectRatio='0.707';
    shells.appendChild(shell);
  }
  pdfPagesEl.appendChild(shells);
  playerBar.classList.remove('hidden');

  // 1. Immediately render & extract Page 1 text + bounding boxes (ZERO upfront TTS batch!)
  const page1 = await currentPdfDoc.getPage(1);
  if (id !== documentId) return;
  await renderVisualPdfPage(page1, 1);
  if (id !== documentId) return;

  const extractionStart = performance.now();
  const digest=await hash;
  const geometryKey='geometry/v45/'+digest;
  const saved=cache.ephemeralMode?null:await cache.get(geometryKey);
  const geometry=Array.isArray(saved)&&saved.length===doc.numPages&&saved.every((p,i)=>p.pageNumber===i+1&&Array.isArray(p.lines))?saved:null;
  const page1Extracted=geometry?.[0]??await extractPageLines(page1,1);
  if (id !== documentId) return;
  currentPdfHash = digest;
  order={};
  if(!cache.ephemeralMode){
    try{order=JSON.parse(localStorage.getItem(orderKey())||localStorage.getItem('rr-order-v3-'+digest.slice(0,16)))||{};}catch{}
  }
  record('importToFirstTextMs', performance.now() - start);
  fallbackTitle = file.name.replace(/\.pdf$/i, '').replace(/[_-]+/g, ' ');

  engineBadge.textContent = doc.numPages + (doc.numPages === 1 ? " page" : " pages");
  const signature=()=>JSON.stringify([order,activeReadingRules,captionsOnlySetting,equationModeSetting,
    skipHeadersFootersSetting,skipNotes.checked,fallbackTitle,[...filters.querySelectorAll('input')].map(el=>el.checked)]);
  const planKey='plan/v45/'+digest;
  const cachedPlan=geometry?await cache.get(planKey):null;
  if(id!==documentId)return;
  const validPlan=()=>cachedPlan?.signature===signature()&&Array.isArray(cachedPlan?.plan?.chunks)&&
    cachedPlan.plan.chunks.every(c=>typeof c.spokenText==='string'&&Array.isArray(c.rects));
  const quickParsed = validPlan()?cachedPlan.plan:parsePages([page1Extracted]);
  manual=false;
  if(!cache.ephemeralMode)resumeSource=localStorage.getItem('rr-position-'+digest)||'';
  currentIndex=0;
  const partial=chunks=>chunks.at(-1)?.kind==='sentence'&&!/[.!?]$/.test(chunks.at(-1).displayText)?chunks.slice(0,-1):chunks;
  installQueue(doc.numPages>1?partial(quickParsed.chunks):quickParsed.chunks);
  if(geometry&&!validPlan())installQueue(parsePages(geometry).chunks);
  nowTitleEl.textContent = quickParsed.title;
  nowSubEl.textContent = currentChunks[currentIndex]?.displayText || 'Ready to listen';
  renderActiveHighlight();
  manual=false; prepareAhead();
  updatePrebakeBadge();

  // 2. Dispatch lazy Page-1 layout classification in dedicated worker (2 CPU threads max)
  if (visionLayoutMode === 'auto' && visionLayoutCheckbox?.checked) {
    ensureLayoutWorker().postMessage({
      type: 'detect',documentId:id,
      requestId: layoutReqId++,
      pageNumber: 1,
      lines: page1Extracted.lines,
    });
  }

  // Extract ALL remaining pages (2..N) continuously in background with per-page error isolation
  // and progressive queue updates so playback NEVER gets stuck on Page 1!
  const allPages = extracted = [page1Extracted];
  ratio = null;
  for (let p = 2; p <= currentPdfDoc.numPages; p++) {
    try {
      const pg = await currentPdfDoc.getPage(p);
      if (id !== documentId) return;
      await renderVisualPdfPage(pg, p);
      if(id!==documentId)return;
      const pgExtracted = geometry?.[p-1]??await extractPageLines(pg, p);
      if (id !== documentId) return;
      allPages.push(pgExtracted);
      if (visionLayoutMode === 'auto' && visionLayoutCheckbox?.checked) {
        ensureLayoutWorker().postMessage({
          type: 'detect',documentId:id,
          requestId: layoutReqId++,
          pageNumber: p,
          lines: pgExtracted.lines,
        });
      }
      // Coalesce long documents and always reconcile the complete final queue.
      if(p<doc.numPages && (p<5 || p%12===0) && !geometry){
        installQueue(partial(parsePages(allPages).chunks));
        engineBadge.textContent=p+'/'+doc.numPages+' pages';
        renderActiveHighlight();
      }
    } catch (pageErr) {
      console.warn(`[Research Reader] Skipping unreadable page ${p}:`, pageErr);
    }
  }

  if(id!==documentId)return;
  const fullParsed = validPlan()?cachedPlan.plan:parsePages(allPages);
  if(!validPlan()&&!cache.ephemeralMode&&allPages.length===doc.numPages)
    void cache.commit(planKey,{signature:signature(),plan:fullParsed},'narration/'+digest);
  record('extractionMs', performance.now() - extractionStart);
  if(id!==documentId)return;
  if(!geometry&&!cache.ephemeralMode&&allPages.length===doc.numPages)
    void cache.commit(geometryKey,allPages,'parsed/'+digest);
  installQueue(fullParsed.chunks,true);
  if(visionLayoutMode==='on'&&visionLayoutCheckbox.checked)
    void classifyDocument(doc,allPages,id,digest);
  review.disabled=false;region.disabled=false;
  renderActiveHighlight();
  nowTitleEl.textContent = fullParsed.title;
  nowSubEl.textContent = currentChunks[currentIndex]?.displayText || 'No selectable text found';
  prepareAhead();
  updatePrebakeBadge();

  // A short first page may have ended before the rest was extracted.
  if (isPlaying)prepareAhead();
  if (offlineBakeCheckbox?.checked && !isDownloadingOffline) {
    startOptInOfflineDownload(currentIndex);
  }
}

// ---------------------------------------------------------------------------
// 5. Playback Transport & Instant Cancellation
// ---------------------------------------------------------------------------
let context,clock,decoding;
function unlock(){
  if(rate()!==1||!window.AudioContext)return Promise.resolve(false);
  try{
    context??=new AudioContext();
    if(context.state==='suspended'){
      return context.resume().then(
        ()=>{
          diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} AudioContext resumed state=${context.state}`);
          return context.state==='running';
        },
        (err)=>{
          console.warn('[RR Audio] AudioContext resume rejected:', err);
          return false;
        }
      );
    }
    return Promise.resolve(context.state==='running');
  }catch(err){
    console.warn('[RR Audio] AudioContext init error:', err);
    return Promise.resolve(false);
  }
}
async function scheduleMore(){
  const player=clock;
  if(!player||!isPlaying||decoding===player)return;
  decoding=player;
  try{
    while(clock===player && player.nodes.length && player.nodes.length<3){
      const next=player.nodes.at(-1).index+1;
      const bytes=lookaheadBuffer.get(next);
      if(!bytes)return;
      const buffer=await context.decodeAudioData(bytes.slice(0));
      if(clock!==player||lookaheadBuffer.get(next)!==bytes||!player.nodes.length)return;
      player.append(buffer,next);
    }
  }catch{record('decodeFailure');}
  finally{if(decoding===player)decoding=null;}
}
function rememberPosition(){
  const c=currentChunks[currentIndex];
  if(c&&!cache.ephemeralMode&&!c.sourceId?.startsWith('region/')){
    try{localStorage.setItem('rr-position-'+currentPdfHash,c.sourceId||c.anchor||String(currentIndex));}catch{}
  }
}
function advance(next){
  if(!isPlaying)return;
  if(next!=null){
    currentIndex=next;
    rememberPosition();
    clock.bytes=lookaheadBuffer.get(next);
    lookaheadBuffer.delete(next);
    nowSubEl.textContent=currentChunks[next].displayText;
    renderActiveHighlight();
    record('transitionMs',Math.max(0,clock.currentTime*1000));
    updatePrebakeBadge();
    void scheduleMore();
    prepareAhead();
  }else if(currentIndex+1<currentChunks.length){
    endedAt=performance.now();
    currentIndex++;
    void playCurrentChunk();
  }else if(extracting){
    waiting=true;
    stopAudioElement();
    nowSubEl.textContent='Preparing next page…';
  }else stopPlayback();
}
setInterval(()=>{if(isPlaying&&clock)updateDock();},200);

function installQueue(chunks,done=false){
  const active=currentChunks[currentIndex];
  const anchor=resumeSource||active?.sourceId||active?.anchor;
  const found=anchor?chunks.findIndex(c=>(c.sourceId||c.anchor)===anchor):-1;
  const revised=currentChunks.some((c,i)=>chunks[i]?.spokenText!==c.spokenText);
  if(revised){
    lookaheadRunId++;
    queue.dropPending();
    offlineRunId++;
    isDownloadingOffline=false;
    lookaheadBuffer.clear();
    prebakedIndices.clear();
    if(clock)for(const n of clock.nodes.splice(1)){n.onended=null;n.stop();n.disconnect();}
  }
  currentChunks=chunks;
  currentIndex=found>=0?found:Math.max(0,Math.min(currentIndex,chunks.length-1));
  if(found>=0||done)resumeSource='';
  if(done)extracting=false;
  if(waiting&&(done||currentIndex+1<chunks.length)){
    waiting=false;advance();
  }else if(revised&&isPlaying&&!currentAudio)void playCurrentChunk();
  else if(!manual&&(done||revised||found>=0))prepareAhead();
}

function stopAudioElement() {
  if(clock){clock.stop();clock=null;currentAudio=null;}
  if (currentAudio) {
    currentAudio.pause();
    currentAudio.onended = null; currentAudio.onplaying=null;
    currentAudio = null;
  }
  if (currentAudioUrl) {
    URL.revokeObjectURL(currentAudioUrl);
    currentAudioUrl = null;
  }
}

async function playCurrentChunk(unlockPromise = unlock()) {
  if (currentChunks.length === 0) return;
  waiting=false; manual=false; resumeSource='';
  rememberPosition();
  const ticket = ++playId;
  const requested=performance.now();
  diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t0=playTrigger idx=${currentIndex} rate=${rate()} chunks=${currentChunks.length}`);
  stopAudioElement();
  isPlaying = true;
  playBtn.textContent = 'Pause';

  const chunk = currentChunks[currentIndex];
  nowSubEl.textContent = chunk.displayText;
  renderActiveHighlight();
  updatePrebakeBadge();

  // Priority 0 FIRST: never queue N+1 ahead of N in the single-threaded Kokoro worker!
  let wavBuf = lookaheadBuffer.get(currentIndex) || null;
  if (wavBuf) {
    lookaheadBuffer.delete(currentIndex);
    diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t3=lookaheadHit idx=${currentIndex} bytes=${wavBuf.byteLength} durationMs=${durationMs(wavBuf)}`);
  } else {
    if (endedAt) { underruns++; record('bufferMiss'); }
    // The producer owns cache lookup and inference. Resume only this ticket.
    const index=currentIndex;
    void synthesizeChunkCached(index).then(wav=>{
      if(ticket===playId && isPlaying && index===currentIndex)return consume(wav);
    }).catch(error=>{
      if(ticket===playId){showKokoroError(String(error),{playback:true});stopPlayback();}
    });
    return;
  }
  return consume(wavBuf);
  async function consume(wavBuf){

  if (!isPlaying || ticket !== playId) return;

  if (!wavBuf) {
    // Strict Kokoro-only quality policy: never fall back to robotic browser OS voices
    if (!lastPlaybackError) {
      showKokoroError('Kokoro-82M audio synthesis failed for this chunk. Click Retry Kokoro or download the Native App.', { playback: true });
    }
    stopPlayback();
    return;
  }

  await unlockPromise;
  if (!isPlaying || ticket !== playId) return;

  function started(mode){
    diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t4=audioStarted mode=${mode} idx=${currentIndex} ctxState=${context?.state || 'none'} elapsedMs=${Math.round(performance.now()-(endedAt||requested))}`);
    if (!lastPlaybackError) hideKokoroError();
    record(endedAt?'transitionMs':'playToPlayingMs',performance.now()-(endedAt||requested));
    endedAt=0;
    void fillLookaheadBuffer();
    if(offlineBakeCheckbox.checked&&!extracting&&!isDownloadingOffline&&prebakedIndices.size<currentChunks.length)
      void startOptInOfflineDownload(currentIndex+1);
  }
  if(context?.state==='running'&&rate()===1){
    try{
      const decoded=await context.decodeAudioData(wavBuf.slice(0));
      if(ticket!==playId||!isPlaying)return;
      if(rate()===1){
        currentAudio=clock=new AudioClock(context,advance);
        clock.bytes=wavBuf;
        clock.append(decoded,currentIndex);
        started('AudioClock');
        void scheduleMore();
        return;
      }
    }catch(err){
      if(ticket!==playId)return;
      console.warn('[RR Audio] decodeAudioData failed, falling back to HTMLAudio:', err);
      record('decodeFailure');
    }
  }
  const blob = new Blob([wavBuf], { type: 'audio/wav' });
  currentAudioUrl = URL.createObjectURL(blob);
  currentAudio = audio;
  audio.ontimeupdate = updateDock;
  updateDock();
  audio.src = currentAudioUrl;
  audio.preservesPitch=true;
  audio.playbackRate=rate();
  audio.onplaying=()=>{audio.onplaying=null;if(ticket===playId)started('HTMLAudio');};
  audio.onended=()=>{if(ticket===playId)advance();};
  try { await currentAudio.play(); }
  catch (err) {
    if (ticket === playId) {
      showKokoroError(`Audio playback could not start: ${err?.message || err}. Click Listen or Retry Kokoro.`, { playback: true });
      stopPlayback();
    }
    return;
  }
  if (ticket !== playId || !isPlaying) return;

}

}
function jumpAndPlay(targetIndex) {
  const clamped = Math.max(0, Math.min(currentChunks.length - 1, targetIndex));
  const unlockPromise = unlock();
  lookaheadCancelled = true;
  lookaheadRunId++;
  // Drop pending speculative jobs but preserve the in-flight, shared kernel.
  if(activeJob!==clamped+1)cancelWorkerQueue();
  else queue.dropPending();
  for (const k of Array.from(lookaheadBuffer.keys())) {
    if (k < clamped || k > clamped + 256) {
      lookaheadBuffer.delete(k);
    }
  }
  endedAt = 0;
  retryAfter=0; filling=true;
  currentIndex = clamped;
  const selected=currentChunks[clamped];
  if(selected && !lookaheadBuffer.has(clamped) && !extracting && currentPdfDoc && !prebakedIndices.has(clamped)){
    const split=applyMicroChunkStart([selected],{microCount:1});
    if(split.length>1){
      cancelWorkerQueue();
      for(const i of lookaheadBuffer.keys())if(i>=clamped)lookaheadBuffer.delete(i);
      for(const i of prebakedIndices)if(i>=clamped)prebakedIndices.delete(i);
      split[0].sourceId=selected.sourceId;
      currentChunks.splice(clamped,1,...split);
      currentChunks.forEach((c,i)=>c.id=i);
    }
  }
  void playCurrentChunk(unlockPromise);
}

function stopPlayback() {
  manual=true;waiting=false; lookaheadRunId++;
  playId++;
  endedAt = 0;
  isPlaying = false;
  lookaheadCancelled = true;
  stopAudioElement();
  playBtn.textContent = 'Listen';
  updatePrebakeBadge();
}

playBtn.addEventListener('click', () => {
  if (isPlaying) {
    if (currentAudio && !currentAudio.ended) {
      isPlaying = false;
      lookaheadCancelled = true;
      manual=false;lookaheadRunId++;currentAudio.pause();prepareAhead();
      playBtn.textContent = 'Resume';
    } else stopPlayback();
  } else if (currentAudio && !currentAudio.ended && playBtn.textContent === 'Resume') {
    isPlaying = true;
    playBtn.textContent = 'Pause';
    manual=false;
    Promise.resolve(currentAudio.play()).then(
      () => diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t4=audioResumed idx=${currentIndex}`),
      (err) => {
        showKokoroError(`Audio resume failed: ${err?.message || err}. Click Retry Kokoro.`, { playback: true });
        stopPlayback();
      },
    );
    fillLookaheadBuffer();
  } else {
    const unlockPromise = unlock();
    void playCurrentChunk(unlockPromise);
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
  ratio = null;
  stopPlayback();
  lookaheadCancelled = true;
  offlineBakeCancelled = true;
  isDownloadingOffline = false;
  cancelWorkerQueue();
  prebakedIndices.clear();
  lookaheadBuffer.clear();
  updatePrebakeBadge();
  if (wasPlaying) void playCurrentChunk(unlock());
  else if(!offlineBakeCheckbox.checked){manual=false;prepareAhead();}
  else if (offlineBakeCheckbox?.checked && currentChunks.length > 0) {
    startOptInOfflineDownload(currentIndex);
  }
});

speedSelect.addEventListener('change',()=>{
  if(clock && rate()!==1){
    // HTMLMediaElement supplies pitch correction. Hand off at the same offset.
    const offset=clock.currentTime;
    const resume=isPlaying;
    const wav=clock.bytes;
    if(wav){
      stopAudioElement();
      const ticket=++playId;
      currentAudio=audio;
      currentAudioUrl=URL.createObjectURL(new Blob([wav],{type:'audio/wav'}));
      audio.src=currentAudioUrl;
      audio.preservesPitch=true;
      audio.playbackRate=rate();
      audio.currentTime=offset;
      audio.onended=()=>{if(ticket===playId)advance();};
      if(resume)audio.play().catch((err)=>{
        showKokoroError(`Audio playback failed after speed change: ${err?.message || err}.`, { playback: true });
        stopPlayback();
      });
    }
  }
  if(currentAudio===audio)audio.playbackRate=rate();
  filling=true;prepareAhead();
  updatePrebakeBadge();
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
  if (file && /\.(pdf|txt|md|markdown)$/i.test(file.name || '')) {
    handlePdfFile(file);
  }
});

const pasteDialog = document.getElementById('paste-dialog');
const openPaste = () => pasteDialog?.showModal();
document.getElementById('paste-text-btn')?.addEventListener('click', openPaste);
document.getElementById('empty-paste-btn')?.addEventListener('click', openPaste);
document.getElementById('paste-load-btn')?.addEventListener('click', () => {
  const txt = document.getElementById('paste-text-area')?.value?.trim() || '';
  const title = document.getElementById('paste-title-input')?.value?.trim() || 'Pasted Text';
  if (!txt) return;
  pasteDialog?.close();
  void openPlainTextDocument(txt, { title, isMarkdown: /^#+\s/m.test(txt) });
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
// 7. Full Reading WAV Export & Clean Reading Rules Dialog (v4.0.0)
// ---------------------------------------------------------------------------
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
    const total = currentChunks.length;
    const items = [];
    for (let i = 0; i < total; i++) {
      if (exportCancelled) break;
      const wav = lookaheadBuffer.get(i) || (await synthesizeChunkCached(i,3));
      if (wav) {
        items.push({
          wavBuffer: wav,
          isSectionBoundary: currentChunks[i].kind === 'heading',
        });
      }
      const pct = Math.round(((i + 1) / total) * 100);
      if (exportProgressBar) exportProgressBar.value = pct;
      if (exportProgressLabel) exportProgressLabel.textContent = `Generating Full WAV: ${i + 1}/${total} (${pct}%)`;
    }
    if (!exportCancelled && items.length > 0) {
      const merged = stitchWavBuffers(items);
      const fileName = buildExportFileName(nowTitleEl.textContent, 'full');
      triggerWavDownload(merged, fileName);
      if (exportProgressLabel) exportProgressLabel.textContent = `Saved ${fileName}`;
    }
  } finally {
    exportWavBtn.disabled = false;
    exportCancelBtn?.classList.add('hidden');
    setTimeout(() => exportProgressWrap?.classList.add('hidden'), 1800);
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
  makeCheck('Background page geometry', visionLayoutCheckbox?.checked !== false, (v) => {
    if (visionLayoutCheckbox) visionLayoutCheckbox.checked = v;
  });
  makeCheck('Front Matter: Title', activeReadingRules.readTitle, (v) => { activeReadingRules.readTitle = v; });
  makeCheck('Front Matter: First Author et al.', activeReadingRules.readFirstAuthorEtAl, (v) => { activeReadingRules.readFirstAuthorEtAl = v; });
  makeCheck('Front Matter: Full Author List', activeReadingRules.readFullAuthorList, (v) => { activeReadingRules.readFullAuthorList = v; });
  makeSelect('Figures', activeReadingRules.figureRule, [['captionOnly', 'Caption Only'], ['skip', 'Skip']], (v) => { activeReadingRules.figureRule = v; });
  makeSelect('Tables', activeReadingRules.tableRule, [['rangeSummary', 'Range Summary'], ['captionOnly', 'Caption Only'], ['skip', 'Skip']], (v) => { activeReadingRules.tableRule = v; captionsOnlySetting=v!=='rangeSummary'; localStorage.setItem('rr-captions-only',String(captionsOnlySetting)); });
  makeCheck('Formula Guidance ("See equation N in the paper.")', activeReadingRules.explainEquations, (v) => { activeReadingRules.explainEquations = v; });
  makeCheck('Read Footnotes (OFF by default)', activeReadingRules.readFootnotes, (v) => {
    activeReadingRules.readFootnotes = v;
    skipNotes.checked = !v;
  });
  makeCheck('Inline & Superscript Citations', activeReadingRules.readInlineAndSuperscriptCitations, (v) => { activeReadingRules.readInlineAndSuperscriptCitations = v; });
}

document.getElementById('open-rules-btn')?.addEventListener('click', () => {
  renderRulesDialog();
  rulesDialog?.showModal();
});
document.getElementById('rules-save-btn')?.addEventListener('click', () => {
  try { localStorage.setItem('rr-reading-rules-v40', JSON.stringify(activeReadingRules)); } catch {}
  rulesDialog?.close();
  if (extracted.length) filters.onchange();
});

// ---------------------------------------------------------------------------
// 8. Dedicated Settings Tab / Panel (v4.1.0 — persisted in localStorage)
// ---------------------------------------------------------------------------
(function initSettingsTab() {
  const settingsDialog = document.getElementById('settings-dialog');
  const openBtn = document.getElementById('open-settings-btn');
  const themeSel = document.getElementById('settings-theme-select');
  const paletteSel = document.getElementById('settings-palette-select');
  const skipFnBox = document.getElementById('settings-skip-footnotes');
  const skipRefBox = document.getElementById('settings-skip-references');
  const skipHdrBox = document.getElementById('settings-skip-headers');
  const capOnlyBox = document.getElementById('settings-captions-only');
  const eqModeSel = document.getElementById('settings-equation-mode');
  const voiceSel = document.getElementById('settings-voice-select');
  const speedSlider = document.getElementById('settings-speed-slider');
  const speedVal = document.getElementById('settings-speed-val');
  const bufSlider = document.getElementById('settings-buffer-slider');
  const bufVal = document.getElementById('settings-buffer-val');
  const visionSel = document.getElementById('settings-vision-mode');
  const backendBadge = document.getElementById('settings-backend-badge');
  const cacheStatus = document.getElementById('settings-cache-status');
  const clearBtn = document.getElementById('settings-clear-cache-btn');
  if (!settingsDialog || !openBtn) return;

  if (paletteSel) {
    paletteSel.replaceChildren();
    for (const p of SITE_PALETTES) {
      const o = document.createElement('option');
      o.value = p.id;
      o.textContent = p.id === DEFAULT_PALETTE_ID ? `${p.label} (Default)` : p.label;
      paletteSel.appendChild(o);
    }
  }

  const syncUi = () => {
    if (themeSel) themeSel.value = activeThemeMode;
    if (paletteSel) paletteSel.value = getPaletteById(activePaletteId).id;
    if (skipFnBox) skipFnBox.checked = skipNotes.checked;
    const refInput = filters.querySelector('input[name="references"]');
    if (skipRefBox && refInput) skipRefBox.checked = !refInput.checked;
    if (skipHdrBox) skipHdrBox.checked = skipHeadersFootersSetting;
    if (capOnlyBox) capOnlyBox.checked = captionsOnlySetting;
    if (eqModeSel) eqModeSel.value = equationModeSetting;
    if (voiceSel) voiceSel.value = voiceSelect.value;
    if (speedSlider) speedSlider.value = speedSelect.value;
    if (speedVal) speedVal.textContent = `${parseFloat(speedSelect.value).toFixed(2).replace(/\.00$/, '.0')}x`;
    if (bufSlider) bufSlider.value = String(lookaheadTargetSeconds);
    if (bufVal) bufVal.textContent = `${lookaheadTargetSeconds}s`;
    if (visionSel) visionSel.value = visionLayoutMode;
    if (backendBadge) backendBadge.textContent = activeBackendLabel;
    if (cacheStatus) cacheStatus.textContent = `${ratio?('RTF '+ratio.toFixed(2)+(ratio*rate()>1?' · Prepare offline for smoother playback':'')+' · '):''}${prebakedIndices.size} chunk(s) cached · ${layoutBoxCache.pagesByHash?.size || 0} PDF layout(s)`;
    applyInversion();
  };

  openBtn.addEventListener('click', () => {
    syncUi();
    settingsDialog.showModal();
  });

  themeSel?.addEventListener('change', () => {
    activeThemeMode = themeSel.value;
    localStorage.setItem('rr-theme-mode', activeThemeMode);
    renderPaletteChrome();
  });
  paletteSel?.addEventListener('change', () => {
    activePaletteId = paletteSel.value;
    paletteSelect.value = activePaletteId;
    localStorage.setItem('rr-palette', activePaletteId);
    renderPaletteChrome();
  });
  skipFnBox?.addEventListener('change', () => {
    skipNotes.checked = skipFnBox.checked;
    localStorage.setItem('rr-filter-footnotes', String(!skipFnBox.checked));
    filters.onchange();
  });
  skipRefBox?.addEventListener('change', () => {
    const refInput = filters.querySelector('input[name="references"]');
    if (refInput) {
      refInput.checked = !skipRefBox.checked;
      localStorage.setItem('rr-filter-references', String(refInput.checked));
    }
    filters.onchange();
  });
  skipHdrBox?.addEventListener('change', () => {
    skipHeadersFootersSetting = skipHdrBox.checked;
    localStorage.setItem('rr-skip-headers', String(skipHeadersFootersSetting));
    filters.onchange();
  });
  capOnlyBox?.addEventListener('change', () => {
    captionsOnlySetting = capOnlyBox.checked;
    localStorage.setItem('rr-captions-only', String(captionsOnlySetting));
    filters.onchange();
  });
  eqModeSel?.addEventListener('change', () => {
    equationModeSetting = eqModeSel.value;
    localStorage.setItem('rr-equation-mode', equationModeSetting);
    filters.onchange();
  });
  voiceSel?.addEventListener('change', () => {
    voiceSelect.value = voiceSel.value;
    voiceSelect.dispatchEvent(new Event('change'));
  });
  speedSlider?.addEventListener('input', () => {
    const v = String(parseFloat(speedSlider.value));
    if (speedVal) speedVal.textContent = `${parseFloat(v).toFixed(2).replace(/\.00$/, '.0')}x`;
    if ([...speedSelect.options].some((o) => o.value === v)) {
      speedSelect.value = v;
    } else {
      const opt = document.createElement('option');
      opt.value = v;
      opt.textContent = `${v}x`;
      speedSelect.appendChild(opt);
      speedSelect.value = v;
    }
    speedSelect.dispatchEvent(new Event('change'));
  });
  bufSlider?.addEventListener('input', () => {
    lookaheadTargetSeconds = Number(bufSlider.value) || 90;
    if (bufVal) bufVal.textContent = `${lookaheadTargetSeconds}s`;
    localStorage.setItem('rr-buffer-target', String(lookaheadTargetSeconds));
    filling=true;prepareAhead();
  });
  visionSel?.addEventListener('change', () => {
    visionLayoutMode = visionSel.value;
    localStorage.setItem('rr-vision-mode', visionLayoutMode);
    if (visionLayoutCheckbox) visionLayoutCheckbox.checked = visionLayoutMode !== 'off';
    if(currentPdfDoc && extracted.length && !extracting){
      if(visionLayoutMode==='on')void classifyDocument(currentPdfDoc,extracted,documentId,currentPdfHash);
      else installQueue(parsePages(extracted).chunks,true);
    }
  });
  clearBtn?.addEventListener('click', () => {
    clearCacheBtn.click();
    layoutBoxCache.clear();
    syncUi();
  });
})();
