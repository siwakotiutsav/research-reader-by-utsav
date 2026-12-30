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
import {
  createReadingRulesPreset,
  DEFAULT_READING_RULES,
  rulesToParserOptions,
} from '../../web/src/reading-rules.js';
import { buildPodcastModeChunks, buildSummaryModeChunks } from '../../web/src/modes.js';
import { askGroundedQuestion, LocalBm25Index } from '../../web/src/bm25.js';
import { detectBrowserLocalAi, runBrowserLocalAiPrompt } from '../../web/src/local-ai.js';
import {
  buildChunksFromBlocks,
  buildChunksFromTextSelection,
  extractArticleFromDocument,
  isPdfUrl,
} from './extractor.js';

pdfjsLib.GlobalWorkerOptions.workerSrc = pdfWorkerUrl;

let currentChunks = [];
let baseChunks = [];
let currentIndex = 0;
let activeMode = 'full';
let activeRules = DEFAULT_READING_RULES;
let activeTheme = DEFAULT_THEME_MODE;
let activePalette = DEFAULT_PALETTE_ID;
let isPlaying = false;
let currentAudio = new Audio();
let currentAudioUrl = null;
let worker = null;
let nextReqId = 1;
const pendingReqs = new Map();
const lookahead = new Map();
const bm25 = new LocalBm25Index();
let aiProvider = { kind: 'deterministic', label: 'Deterministic Sanitizer', available: false };

const statusEl = document.getElementById('ext-status');
const titleEl = document.getElementById('ext-title');
const captionEl = document.getElementById('ext-caption');
const readyPillEl = document.getElementById('ext-ready-pill');
const playBtn = document.getElementById('ext-play-btn');
const paletteSel = document.getElementById('ext-palette');
const themeBtn = document.getElementById('ext-theme-btn');
const ollamaCheck = document.getElementById('ext-ollama-toggle');
const ollamaUrlInput = document.getElementById('ext-ollama-url');
const qaForm = document.getElementById('ext-qa-form');
const qaInput = document.getElementById('ext-qa-input');
const qaLog = document.getElementById('ext-qa-log');
const qaPanel = document.getElementById('ext-qa-panel');

// Theme init (Pure White #FFFFFF default + True AMOLED #000000)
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

// Kokoro Web Worker
function ensureWorker() {
  if (worker) return worker;
  worker = new Worker(new URL('./tts-worker.js', import.meta.url), { type: 'module' });
  worker.onmessage = (ev) => {
    const msg = ev.data || {};
    if (msg.type === 'status') statusEl.textContent = msg.stage;
    else if (msg.type === 'ready') statusEl.textContent = `Kokoro Ready (${msg.backend})`;
    else if (msg.type === 'result') {
      const r = pendingReqs.get(msg.requestId);
      if (r) { pendingReqs.delete(msg.requestId); r(msg); }
    }
  };
  worker.postMessage({ type: 'init', voice: 'af_heart' });
  return worker;
}

async function synthChunk(idx) {
  const chunk = currentChunks[idx];
  if (!chunk) return null;
  const w = ensureWorker();
  const reqId = nextReqId++;
  const res = await new Promise((resolve) => {
    pendingReqs.set(reqId, resolve);
    w.postMessage({
      type: 'synthesize',
      requestId: reqId,
      epoch: 1,
      text: chunk.spokenText,
      voice: chunk.voiceIdOverride || 'af_heart',
      speed: 1.0,
    });
  });
  return res?.ok && res.wavBuffer ? res.wavBuffer : null;
}

function updateReadyPill() {
  let count = 0;
  for (let i = currentIndex + 1; i < currentChunks.length; i++) {
    if (!lookahead.has(i)) break;
    count++;
  }
  readyPillEl.textContent = `● ${count * 4}s ready`;
  readyPillEl.classList.toggle('low', count * 4 < 10);
}

function setLoaded(result) {
  stop();
  lookahead.clear();
  baseChunks = result.chunks || [];
  bm25.indexChunks(baseChunks);
  titleEl.textContent = result.title || 'Loaded Source';
  rebuildModeChunks();
}

function rebuildModeChunks() {
  if (activeMode === 'summary') currentChunks = buildSummaryModeChunks(baseChunks);
  else if (activeMode === 'podcast') currentChunks = buildPodcastModeChunks(baseChunks, activeRules);
  else currentChunks = [...baseChunks];
  currentIndex = 0;
  captionEl.textContent = currentChunks[0]?.displayText || 'Ready to listen';
  updateReadyPill();
}

async function playCurrent() {
  if (!currentChunks.length) return;
  isPlaying = true;
  playBtn.textContent = 'Pause';
  const chunk = currentChunks[currentIndex];
  captionEl.textContent = chunk.displayText;

  const wav = lookahead.get(currentIndex) || (await synthChunk(currentIndex));
  lookahead.delete(currentIndex);
  if (!isPlaying) return;

  if (!wav) {
    if ('speechSynthesis' in window) {
      window.speechSynthesis.cancel();
      const u = new SpeechSynthesisUtterance(chunk.spokenText);
      u.onend = () => { if (isPlaying && currentIndex < currentChunks.length - 1) { currentIndex++; void playCurrent(); } else stop(); };
      window.speechSynthesis.speak(u);
    } else stop();
    return;
  }

  if (currentAudioUrl) URL.revokeObjectURL(currentAudioUrl);
  currentAudioUrl = URL.createObjectURL(new Blob([wav], { type: 'audio/wav' }));
  currentAudio.src = currentAudioUrl;
  currentAudio.onended = () => {
    if (isPlaying && currentIndex < currentChunks.length - 1) {
      currentIndex++;
      void playCurrent();
    } else stop();
  };
  await currentAudio.play().catch(stop);

  // Fill lookahead 2 paragraphs ahead
  for (let i = currentIndex + 1; i <= Math.min(currentChunks.length - 1, currentIndex + 3); i++) {
    if (!lookahead.has(i) && isPlaying) {
      const buf = await synthChunk(i);
      if (buf) lookahead.set(i, buf);
      updateReadyPill();
    }
  }
}

function stop() {
  isPlaying = false;
  currentAudio.pause();
  window.speechSynthesis?.cancel();
  playBtn.textContent = 'Listen';
  updateReadyPill();
}

playBtn.onclick = () => (isPlaying ? stop() : void playCurrent());
document.getElementById('ext-prev-btn').onclick = () => { if (currentIndex > 0) { currentIndex--; void playCurrent(); } };
document.getElementById('ext-next-btn').onclick = () => { if (currentIndex < currentChunks.length - 1) { currentIndex++; void playCurrent(); } };

// Local PDF extraction via PDF.js + shared 2-Pass XY-Cut
async function loadPdfArrayBuffer(buf, fallbackTitle = 'PDF Document') {
  statusEl.textContent = 'Parsing PDF (2-Pass XY-Cut)...';
  const doc = await pdfjsLib.getDocument({ data: buf }).promise;
  const pages = [];
  for (let p = 1; p <= doc.numPages; p++) {
    const pg = await doc.getPage(p);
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
        return { text: it.str, left, top, right: Math.min(1, left + width), bottom: Math.min(1, top + fontSize / vp.height), fontSize, pageNumber: p };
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
    pages.push({ pageNumber: p, lines });
  }
  const parsed = buildSanitizedChunksFromPages(pages, { fallbackTitle, ...rulesToParserOptions(activeRules) });
  setLoaded(parsed);
  statusEl.textContent = `Loaded PDF · ${doc.numPages} page(s)`;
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
      func: () => {
        const html = document.documentElement.outerHTML;
        return { html, title: document.title, url: location.href };
      },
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
  await loadPdfArrayBuffer(await file.arrayBuffer(), file.name.replace(/\.pdf$/i, ''));
};

// Mode selector
document.querySelectorAll('.ext-mode-btn').forEach((btn) => {
  btn.onclick = () => {
    const mode = btn.dataset.mode;
    document.querySelectorAll('.ext-mode-btn').forEach((b) => b.classList.toggle('active', b === btn));
    if (mode === 'qa') {
      qaPanel.classList.remove('hidden');
      return;
    }
    qaPanel.classList.add('hidden');
    activeMode = mode;
    if (mode === 'summary') activeRules = createReadingRulesPreset('quickBrief');
    else if (mode === 'podcast') activeRules = createReadingRulesPreset('podcast');
    else activeRules = createReadingRulesPreset('fullPaper');
    rebuildModeChunks();
  };
});

async function refreshAiProvider() {
  aiProvider = await detectBrowserLocalAi({
    enableOllama: ollamaCheck.checked,
    ollamaUrl: ollamaUrlInput.value.trim(),
  });
  statusEl.textContent = `AI: ${aiProvider.label}`;
}
ollamaCheck.onchange = refreshAiProvider;
ollamaUrlInput.onchange = refreshAiProvider;
void refreshAiProvider();

// Grounded Q&A
qaForm.onsubmit = async (ev) => {
  ev.preventDefault();
  const q = qaInput.value.trim();
  if (!q) return;
  qaInput.value = '';
  const ans = await askGroundedQuestion({
    question: q,
    index: bm25,
    strictFactCheck: true,
    providerName: aiProvider.label,
    generate: aiProvider.available
      ? ({ prompt, temperature }) => runBrowserLocalAiPrompt({ provider: aiProvider, prompt, temperature })
      : null,
  });
  const card = document.createElement('div');
  card.className = 'qa-card';
  card.innerHTML = '';
  const h = document.createElement('strong');
  h.textContent = ans.question;
  const p = document.createElement('p');
  p.textContent = ans.answer;
  const meta = document.createElement('small');
  meta.textContent = ans.isVerified ? `Verified · ${ans.providerUsed}` : 'Unverified numbers stripped';
  card.append(h, p, meta);
  qaLog.prepend(card);
};

// Handle context-menu launches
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
