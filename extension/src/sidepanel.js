const diagnostics = new URLSearchParams(location.search).has('readerMetrics');
import { Readability } from '@mozilla/readability';
import * as pdfjsLib from 'pdfjs-dist';
import pdfWorkerUrl from 'pdfjs-dist/build/pdf.worker.min.mjs?url';

import {
  applyThemeToDocument,
  DEFAULT_PALETTE_ID,
  DEFAULT_THEME_MODE,
  SITE_PALETTES,
} from '../../web/src/palettes.js';
import { buildSanitizedChunksFromPages } from '../../web/src/sanitizer.js';
import { cleanRaisedSpans } from '../../web/src/paper.js';
import { buildChunksFromPlainText } from '../../web/src/text-importer.js';
import {
  buildChunksFromBlocks,
  buildChunksFromTextSelection,
  extractArticleFromDocument,
  isPdfUrl,
} from './extractor.js';
import { applyMicroChunkStart, durationMs } from '../../web/src/reserve.js';
import { isWav } from '../../web/src/pcm.js';
import { WebAudioCache } from "../../web/src/cache.js";
import { AudioClock, identity } from '../../web/src/session.js';

pdfjsLib.GlobalWorkerOptions.workerSrc = pdfWorkerUrl;

const TARGET_BUFFER_MS = 60000;
const MAX_CACHED_CLIPS = 128;
const disk = new WebAudioCache();
const retain = document.querySelector('#ext-retain');
retain.checked = !disk.ephemeralMode;
retain.onchange = () => {
  disk.ephemeralMode = !retain.checked;
  if (!retain.checked) void disk.clearPdfAndAudioOnly();
};
const jobs = new Map();
let extracting = false, waiting = false, preparing = false, decoding;
let retryAfter=0;


let currentChunks = [];
let currentIndex = 0;
let activeTheme = DEFAULT_THEME_MODE;
let activePalette = DEFAULT_PALETTE_ID;
let isPlaying = false;
let audioCtx = null;
let clock = null;
const mediaAudio = new Audio();
let currentAudio = null;
let currentAudioUrl = null;
let worker = null;
let workerEpoch = 1;
let nextReqId = 1;
let producerRunId = 0;
let isProducing = false;
let playTicket = 0;
let docLoadId = 0;
let lastPlaybackError = false;
const pendingReqs = new Map();
const lookahead = new Map();
const chunkCache = new Map(); // voice::spokenText -> WAV ArrayBuffer

const statusEl = document.getElementById('ext-status');
const errorBannerEl = document.getElementById('ext-error-banner');
const errorTextEl = document.getElementById('ext-error-text');
const retryBtn = document.getElementById('ext-retry-btn');
const titleEl = document.getElementById('ext-title');
const captionEl = document.getElementById('ext-caption');
const readyPillEl = document.getElementById('ext-ready-pill');
const playBtn = document.getElementById('ext-play-btn');
const paletteSel = document.getElementById('ext-palette');
const themeBtn = document.getElementById('ext-theme-btn');
const skipFootnotesEl = document.getElementById('ext-skip-footnotes');

function showError(message, { playback = false } = {}) {
  lastPlaybackError = playback;
  statusEl.textContent = `Error: ${message}`;
  if (errorTextEl) errorTextEl.textContent = message;
  errorBannerEl?.classList.remove('hidden');
  console.error('[RR Audio] Extension ERROR:', message);
}

function hideError() {
  lastPlaybackError = false;
  errorBannerEl?.classList.add('hidden');
}

function unlockAudioContext() {
  if (!window.AudioContext) return Promise.resolve(false);
  try {
    audioCtx ??= new AudioContext();
    if (audioCtx.state === 'suspended') {
      return audioCtx.resume().then(
        () => audioCtx.state === 'running',
        (err) => {
          console.warn('[RR Audio] AudioContext resume failed:', err);
          return false;
        },
      );
    }
    return Promise.resolve(audioCtx.state === 'running');
  } catch (err) {
    console.warn('[RR Audio] AudioContext unavailable:', err);
    return Promise.resolve(false);
  }
}

for (const p of SITE_PALETTES) {
  const o = document.createElement('option');
  o.value = p.id;
  o.textContent = p.label;
  paletteSel.appendChild(o);
}
function applyTheme() {
  applyThemeToDocument(activePalette, activeTheme);
  themeBtn.textContent = activeTheme === 'dark' ? 'White' : 'AMOLED';
}
applyTheme();
paletteSel.onchange = () => { activePalette = paletteSel.value; applyTheme(); };
themeBtn.onclick = () => { activeTheme = activeTheme === 'dark' ? 'light' : 'dark'; applyTheme(); };

function cacheKeyFor(chunk) {
  return `${chunk.voiceIdOverride || 'af_heart'}::${chunk.spokenText}`;
}

function rememberCached(key, wav) {
  chunkCache.delete(key);
  chunkCache.set(key, wav);
  while (chunkCache.size > MAX_CACHED_CLIPS) {
    chunkCache.delete(chunkCache.keys().next().value);
  }
}

function ensureWorker() {
  if (worker) return worker;
  worker = new Worker(new URL('./tts-worker.js', import.meta.url), { type: 'module' });
  const owner = worker;
  worker.onerror = (event) => {
    if (owner !== worker) return;
    const reason = event?.message || event?.error?.message || 'TTS worker failed to load';
    worker?.terminate();
    worker = null;
    for (const r of pendingReqs.values()) r({ ok: false, error: reason });
    pendingReqs.clear();
    showError(`Kokoro worker failed: ${reason}`, { playback: currentChunks.length > 0 });
  };
  worker.onmessage = (ev) => {
    if (owner !== worker) return;
    const msg = ev.data || {};
    if (msg.type === 'status') statusEl.textContent = msg.stage;
    else if (msg.type === 'ready') {
      if (!lastPlaybackError) hideError();
      statusEl.textContent = `Kokoro Ready (${msg.backend})`;
    } else if (msg.type === 'error') {
      showError(`Kokoro failed to initialize: ${msg.error}`, { playback: currentChunks.length > 0 });
    } else if (msg.type === 'result') {
      const r = pendingReqs.get(msg.requestId);
      if (r) { pendingReqs.delete(msg.requestId); r(msg); }
    }
  };
  worker.postMessage({ type: 'init', voice: 'af_heart' });
  return worker;
}

retryBtn?.addEventListener('click', () => {
  const shouldReplay = lastPlaybackError && currentChunks.length > 0;
  hideError();
  cancelWorkerQueue();
  worker?.terminate();
  worker = null;
  ensureWorker();
  if (shouldReplay) {
    const unlockPromise = unlockAudioContext();
    void playCurrent(unlockPromise);
  }
});

// Pre-warm singleton Kokoro engine + silent 1-word kernel compile on launch!
ensureWorker();

function cancelWorkerQueue() {
  jobs.clear();
  workerEpoch++;
  producerRunId++;
  isProducing = false;
  worker?.postMessage({ type: 'cancel', epoch: workerEpoch });
  for (const r of pendingReqs.values()) r({ cancelled: true });
  pendingReqs.clear();
}

function synthChunk(idx, expectedEpoch = workerEpoch) {
  const chunk=currentChunks[idx];
  if(!chunk)return Promise.resolve({cancelled:true});
  const key=cacheKeyFor(chunk);
  if(jobs.has(key))return jobs.get(key);
  const job=produce(idx,expectedEpoch).catch(error=>({error:String(error)})).finally(()=>{
    if(jobs.get(key)===job)jobs.delete(key);
  });
  jobs.set(key,job);
  return job;
}

async function produce(idx, expectedEpoch) {
  const chunk = currentChunks[idx];
  if (!chunk) return { wav: null, error: 'Missing chunk' };
  const key = cacheKeyFor(chunk);
  const hit = chunkCache.get(key);
  if (isWav(hit)) {
    diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t3=extCacheHit idx=${idx} durationMs=${durationMs(hit)}`);
    return { wav: hit, error: null };
  }

  const hash=await identity(chunk.spokenText,chunk.voiceIdOverride||'af_heart');
  const saved=await disk.get(hash);
  if(expectedEpoch!==workerEpoch)return {cancelled:true};
  if(isWav(saved)){
    rememberCached(key,saved);
    return {wav:saved};
  }
  const w = ensureWorker();
  const reqId = nextReqId++;
  const epoch = expectedEpoch;
  diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t1=extChunkQueued idx=${idx} req=${reqId} chars=${chunk.spokenText.length}`);
  const res = await new Promise((resolve) => {
    const timer=setTimeout(()=>{
      pendingReqs.delete(reqId);
      if(worker===w){w.terminate();worker=null;}
      for(const finish of pendingReqs.values())finish({error:'Worker timeout'});
      pendingReqs.clear();
      resolve({error:'Kokoro timed out. Retry the voice.'});
    },120000);
    pendingReqs.set(reqId, result=>{clearTimeout(timer);resolve(result);});
    w.postMessage({
      type: 'synthesize', diagnostics,
      requestId: reqId,
      epoch,
      text: chunk.spokenText,
      voice: chunk.voiceIdOverride || 'af_heart',
      speed: 1.0,
    });
  });
  if (epoch !== workerEpoch || res?.cancelled) return { wav: null, cancelled: true, error: null };
  if (res?.ok && isWav(res.wavBuffer)) {
    rememberCached(key, res.wavBuffer);
    if(!disk.ephemeralMode)void disk.commit(hash,res.wavBuffer,hash);
    return { wav: res.wavBuffer, error: null };
  }
  return { wav: null, error: res?.error || 'Invalid or empty PCM output from Kokoro' };
}

function getActiveRemainingMs() {
  const src = clock || currentAudio;
  if (!src || !Number.isFinite(src.duration)) return 0;
  return Math.max(0, Math.round((src.duration - src.currentTime) * 1000));
}

function getBufferAheadMs() {
  let ms = getActiveRemainingMs();
  for (let i = currentIndex + Number(!!(clock||currentAudio)); i < currentChunks.length; i++) {
    const wav = lookahead.get(i);
    if (!wav) break;
    const d = durationMs(wav);
    if (d <= 0) break;
    ms += d;
  }
  return ms;
}

function updateReadyPill() {
  const secs = Math.floor(getBufferAheadMs() / 1000);
  readyPillEl.textContent = `● ${secs}s ready`;
  readyPillEl.classList.toggle('low', secs < 10);
}

// Tick pill continuously during playback
setInterval(() => {
  if (isPlaying) updateReadyPill();
  if(preparing && !isProducing && performance.now()>=retryAfter && getBufferAheadMs()<TARGET_BUFFER_MS)void startBackgroundProducer();
}, 250);

// Separate concurrent background producer targeting 60s ahead.
async function startBackgroundProducer() {
  if (isProducing || !preparing || waiting || (isPlaying&&!currentAudio&&!clock)) return;
  const runId = producerRunId;
  const epoch = workerEpoch;
  isProducing = true;
  try {
    while (preparing && runId === producerRunId && epoch === workerEpoch) {
      if (getBufferAheadMs() >= TARGET_BUFFER_MS) break;
      let nextIdx = currentIndex + Number(!!(clock||currentAudio));
      while (nextIdx < currentChunks.length && lookahead.has(nextIdx)) {
        nextIdx++;
      }
      if (nextIdx >= currentChunks.length || nextIdx-currentIndex>=128) break;
      const { wav, cancelled } = await synthChunk(nextIdx, epoch);
      if (cancelled || !preparing || runId !== producerRunId || epoch !== workerEpoch) break;
      if (!wav) { retryAfter=performance.now()+5000; break; }
      if (nextIdx >= currentIndex + Number(!!(clock||currentAudio))) {
        lookahead.set(nextIdx, wav);
        updateReadyPill();
        void scheduleClockMore();
      }
    }
  } finally {
    if (runId === producerRunId) isProducing = false;
  }
}

async function scheduleClockMore() {
  const player = clock;
  if (!player || decoding===player || !isPlaying || !audioCtx || audioCtx.state !== 'running') return;
  try {
    decoding=player;
    while (clock === player && player.nodes.length && player.nodes.length < 3) {
      const next = player.nodes.at(-1).index + 1;
      const bytes = lookahead.get(next);
      if (!bytes) return;
      const buffer = await audioCtx.decodeAudioData(bytes.slice(0));
      if (clock !== player || !player.nodes.length || lookahead.get(next)!==bytes) return;
      player.append(buffer, next);
    }
  } catch (err) {
    console.warn('[RR Audio] Extension decodeAudioData schedule error:', err);
  } finally {if(decoding===player)decoding=null;}
}

function stopAudioSources() {
  if (clock) {
    clock.stop();
    clock = null;
  }
  if (currentAudio === mediaAudio) {
    mediaAudio.pause();
    mediaAudio.onended = null;
    mediaAudio.onplaying = null;
  }
  currentAudio = null;
  if (currentAudioUrl) {
    URL.revokeObjectURL(currentAudioUrl);
    currentAudioUrl = null;
  }
}

function setLoaded(result, pdf=false) {
  if(!pdf)docLoadId++;
  extracting=pdf;
  stop();
  cancelWorkerQueue();
  lookahead.clear();
  currentChunks = applyMicroChunkStart(result.chunks || [], { maxChars: 100, microCount: 3 });
  currentIndex = 0;
  titleEl.textContent = result.title || 'Loaded Source';
  captionEl.textContent = currentChunks[0]?.displayText || 'Ready to listen';
  updateReadyPill();
  preparing=true;retryAfter=0;
  void startBackgroundProducer();
}

async function playCurrent(unlockPromise = unlockAudioContext()) {
  if (!currentChunks.length) return;
  const myTicket = ++playTicket;
  diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t0=extPlayTrigger idx=${currentIndex}`);
  stopAudioSources();
  preparing=true; waiting=false;
  isPlaying = true;
  playBtn.textContent = 'Pause';
  const chunk = currentChunks[currentIndex];
  captionEl.textContent = chunk.displayText;

  // Priority 0 instant start (zero upfront multi-chunk buffer gate)
  let wav = lookahead.get(currentIndex) || chunkCache.get(cacheKeyFor(chunk)) || null;
  lookahead.delete(currentIndex);
  updateReadyPill();

  if (wav) return consume({wav},myTicket,unlockPromise);
  // A cache miss belongs to the producer. Discard results after a seek.
  void synthChunk(currentIndex,workerEpoch).then(result=>{
    if (!result.cancelled) return consume(result,myTicket,unlockPromise);
  }).catch(error=>{
    if(myTicket!==playTicket)return;
    showError(String(error),{playback:true});
    stop();
  });
}

async function consume({wav,error:synthError},myTicket,unlockPromise) {
  if (!isPlaying || myTicket !== playTicket) return;

  if (!wav) {
    showError(synthError || 'Kokoro synthesis returned no audio.', { playback: true });
    stop();
    return;
  }

  await unlockPromise;
  if (!isPlaying || myTicket !== playTicket) return;

  const advance = (next) => {
    if (!isPlaying || myTicket !== playTicket) return;
    if (next != null && next < currentChunks.length) {
      currentIndex = next;
      lookahead.delete(next);
      captionEl.textContent = currentChunks[next].displayText;
      updateReadyPill();
      void scheduleClockMore();
      void startBackgroundProducer();
    } else if (currentIndex < currentChunks.length - 1) {
      currentIndex++;
      void playCurrent(unlockAudioContext());
    } else if(extracting) {
      waiting=true;
      stopAudioSources();
      captionEl.textContent='Preparing next page…';
    } else {
      stop();
    }
  };

  if (audioCtx && audioCtx.state === 'running') {
    try {
      const decoded = await audioCtx.decodeAudioData(wav.slice(0));
      if (!isPlaying || myTicket !== playTicket) return;
      clock = new AudioClock(audioCtx, advance);
      currentAudio = clock;
      clock.append(decoded, currentIndex);
      diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t4=extAudioStarted mode=AudioClock idx=${currentIndex} ctxState=${audioCtx.state}`);
      if (!lastPlaybackError) hideError();
      updateReadyPill();
      void scheduleClockMore();
      void startBackgroundProducer();
      return;
    } catch (err) {
      console.warn('[RR Audio] Extension AudioClock fallback to Audio element:', err);
    }
  }

  currentAudioUrl = URL.createObjectURL(new Blob([wav], { type: 'audio/wav' }));
  currentAudio = mediaAudio;
  mediaAudio.src = currentAudioUrl;
  mediaAudio.ontimeupdate = updateReadyPill;
  mediaAudio.onended = () => advance();
  try {
    await mediaAudio.play();
    diagnostics && console.info(`[RR Audio] at=${Math.round(performance.timeOrigin+performance.now())} t4=extAudioStarted mode=HTMLAudio idx=${currentIndex}`);
    if (!lastPlaybackError) hideError();
  } catch (err) {
    if (myTicket === playTicket) {
      showError(`Browser blocked or failed audio playback: ${err?.message || err}`, { playback: true });
      stop();
    }
    return;
  }
  if (!isPlaying || myTicket !== playTicket) return;
  updateReadyPill();

  // Start concurrent 60s background producer right after active chunk starts!
  void startBackgroundProducer();
}

function stop() {
  preparing=false;waiting=false;
  playTicket++;
  isPlaying = false;
  producerRunId++;
  isProducing = false;
  stopAudioSources();
  playBtn.textContent = 'Listen';
  updateReadyPill();
}

function jumpAndPlay(idx) {
  const clamped = Math.max(0, Math.min(currentChunks.length - 1, idx));
  const unlockPromise = unlockAudioContext();
  // Priority 0 instant interrupt: cancel stale lookahead, flush future queue, keep model & chunkCache warm
  cancelWorkerQueue();
  lookahead.clear();
  currentIndex = clamped;
  void playCurrent(unlockPromise);
}

playBtn.onclick = () => {
  if (isPlaying) stop();
  else {
    const unlockPromise = unlockAudioContext();
    void playCurrent(unlockPromise);
  }
};
document.getElementById('ext-prev-btn').onclick = () => { if (currentIndex > 0) jumpAndPlay(currentIndex - 1); };
document.getElementById('ext-next-btn').onclick = () => { if (currentIndex < currentChunks.length - 1) jumpAndPlay(currentIndex + 1); };

async function extractPdfPageLines(doc, pageNumber) {
  const pg = await doc.getPage(pageNumber);
  const vp = pg.getViewport({ scale: 1.0 });
  const content = await pg.getTextContent();
  const rawItems = content.items
    .filter((it) => it.str && it.str.trim())
    .map((it) => {
      const tx = pdfjsLib.Util.transform(vp.transform, it.transform);
      const fontSize = Math.hypot(tx[2], tx[3]) || 10;
      const left = Math.max(0, Math.min(1, tx[4] / vp.width));
      const top = Math.max(0, Math.min(1, (tx[5] - fontSize) / vp.height));
      const width = Math.max(0.01, (it.width || fontSize * it.str.length * 0.5) / vp.width);
      return {
        text: it.str,
        left,
        top,
        right: Math.min(1, left + width),
        bottom: Math.min(1, top + fontSize / vp.height),
        fontSize,
        pageNumber,
      };
    });
  rawItems.sort((a, b) => a.top - b.top || a.left - b.left);
  const lines = [];
  for (const item of cleanRaisedSpans(rawItems)) {
    const last = lines[lines.length - 1];
    if (last && Math.abs(last.top - item.top) < 0.009 && item.left >= last.left && item.left - last.right < 0.016) {
      last.text += (item.left - last.right > 0.004 ? ' ' : '') + item.text;
      last.right = Math.max(last.right, item.right);
      last.bottom = Math.max(last.bottom, item.bottom);
      last.fontSize = Math.max(last.fontSize, item.fontSize);
    } else lines.push({ ...item });
  }
  return { pageNumber, lines };
}

async function loadPdfArrayBuffer(buf, fallbackTitle = 'PDF Document') {
  const myLoadId = ++docLoadId;
  statusEl.textContent = 'Parsing Page 1 (2-Pass XY-Cut)...';
  console.info('[Research Reader Extension] Using 2-Pass XY-Cut fallback (DocLayout-YOLO ONNX not bundled in extension).');
  const doc = await pdfjsLib.getDocument({ data: buf }).promise;
  if (myLoadId !== docLoadId) return doc.destroy();

  const opts = {
    fallbackTitle,
    footnotes: !(skipFootnotesEl?.checked !== false),
    skipHeadersFooters: true,
    equationMode: 'pointer',
  };

  // Page 1 immediately for instant playback!
  const page1 = await extractPdfPageLines(doc, 1);
  if (myLoadId !== docLoadId) return doc.destroy();
  const pages = [page1];
  setLoaded(buildSanitizedChunksFromPages(pages, opts),true);
  statusEl.textContent = `Loaded PDF p1/${doc.numPages} (extracting remaining pages...)`;

  // Lazily extract Pages 2..N in the background without stopping playback
  for (let p = 2; p <= doc.numPages; p++) {
    try {
      const nextPage = await extractPdfPageLines(doc, p);
      if (myLoadId !== docLoadId) return doc.destroy();
      pages.push(nextPage);
      const parsed = buildSanitizedChunksFromPages(pages, opts);
      const nextChunks = applyMicroChunkStart(parsed.chunks, { maxChars: 100, microCount: 3 });
      const activeAnchor = currentChunks[currentIndex]?.sourceId;
      const changed=currentChunks.some((c,i)=>nextChunks[i]?.spokenText!==c.spokenText);
      if(changed){
        producerRunId++;isProducing=false;
        lookahead.clear();
        if(clock)for(const n of clock.nodes.splice(1)){n.onended=null;n.stop();n.disconnect();}
      }
      currentChunks = nextChunks;
      if (activeAnchor) {
        const found = currentChunks.findIndex((c) => c.sourceId === activeAnchor);
        if (found >= 0) currentIndex = found;
      }
      if(waiting && currentIndex+1<currentChunks.length){currentIndex++;void playCurrent();}
      else if(changed && isPlaying && !clock && !currentAudio && !waiting)void playCurrent();
      else if(preparing)void startBackgroundProducer();
      statusEl.textContent = `Loaded PDF · ${p}/${doc.numPages} page(s)`;
    } catch (pageErr) {
      console.warn(`[Research Reader Extension] Skipped page ${p}:`, pageErr);
    }
  }
  if (myLoadId === docLoadId) {
    extracting=false;if(waiting)stop();
    statusEl.textContent = `Loaded PDF · ${doc.numPages} page(s)`;
    updateReadyPill();
  }
}

document.getElementById('ext-read-page').onclick = async () => {
  try {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    if (!tab?.id) return;
    if (isPdfUrl(tab.url)) {
      const resp = await fetch(tab.url);
      if (resp.ok) {
        await loadPdfArrayBuffer(await resp.arrayBuffer(), tab.title || 'Online PDF');
        return;
      }
    }
    const [res] = await chrome.scripting.executeScript({
      target: { tabId: tab.id },
      func: () => ({ html: document.documentElement.outerHTML, title: document.title, url: location.href }),
    });
    if (res?.result?.html) {
      const parsedDom = new DOMParser().parseFromString(res.result.html, 'text/html');
      const extracted = extractArticleFromDocument(parsedDom, {
        ReadabilityClass: Readability,
        fallbackTitle: res.result.title,
      });
      setLoaded(extracted);
      statusEl.textContent = `Loaded article · ${extracted.chunks.length} chunks`;
    }
  } catch (err) {
    statusEl.textContent = `Could not read page: ${err.message || err}`;
  }
};

document.getElementById('ext-read-selection').onclick = async () => {
  try {
    const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
    if (!tab?.id) return;
    const [res] = await chrome.scripting.executeScript({
      target: { tabId: tab.id },
      func: () => String(window.getSelection?.() || '').trim(),
    });
    const text = res?.result || '';
    if (!text) { statusEl.textContent = 'Select text on the page first.'; return; }
    setLoaded(buildChunksFromTextSelection(text, tab.title || 'Selected Text'));
    statusEl.textContent = 'Loaded selection';
  } catch (err) {
    statusEl.textContent = `Selection error: ${err.message || err}`;
  }
};

document.getElementById('ext-pdf-input').onchange = async (e) => {
  const file = e.target.files?.[0];
  if (!file) return;
  const lower = (file.name || '').toLowerCase();
  if (lower.endsWith('.txt') || lower.endsWith('.md') || lower.endsWith('.markdown')) {
    const text = await file.text();
    const parsed = buildChunksFromPlainText(text, {
      title: file.name.replace(/\.(txt|md|markdown)$/i, ''),
      isMarkdown: lower.endsWith('.md') || lower.endsWith('.markdown'),
    });
    setLoaded(parsed);
    statusEl.textContent = `Loaded ${lower.endsWith('.txt') ? 'text' : 'Markdown'} · ${parsed.chunks.length} chunks`;
    return;
  }
  await loadPdfArrayBuffer(await file.arrayBuffer(), file.name.replace(/\.pdf$/i, ''));
};

if (typeof chrome !== 'undefined' && chrome.runtime?.onMessage) {
  chrome.runtime.onMessage.addListener((msg) => {
    if (msg?.type === 'rr-context-read') {
      if (msg.selectionText) {
        setLoaded(buildChunksFromBlocks(msg.pageTitle || 'Selection', '', [msg.selectionText]));
      } else {
        document.getElementById('ext-read-page').click();
      }
    }
  });
}
