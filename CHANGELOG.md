# Changelog

All notable changes to **Research Reader by Utsav** are documented here.

## [4.5.0] - 2027-01-01

- Native Smart preparation now targets 60 seconds. Opening a saved paper checks the requested audio first and defers the rest of the cache scan.
- The extension prepares speech as text arrives, continues across pages and can remember audio on this device. Web playback prioritizes a double-click jump over queued work.
- The web reader adds a draggable reading region and optional DocLayout-YOLO masks for figures, tables, formulas and footnotes. Choose Vision layout in Settings to download the model. Geometry works without the download.

## [4.4.0] - 2026-12-31

### Final Production Stability & Performance Pass
- **Clause-Level Instant First Chunk (`~50–100 chars`):** Tightened opening body sentence splitting across `/web`, `/extension`, and Flutter (`applyMicroChunkStart` default `maxChars: 100`, `minClauseChars: 50`, splitting on commas, semicolons, and em-dashes when display and spoken boundaries agree; added `NarrationPipeline.splitOpeningClauses` on Flutter) so Kokoro starts speaking almost immediately, then ramps smoothly to natural full sentences once past the opening burst.
- **`crossOriginIsolated` Diagnostic Warning:** Added clear console warnings in `/web` and `/extension` TTS workers when `crossOriginIsolated` is `false` and single-threaded WASM (`q8`) is used instead of multi-threaded WASM (`q8`).
- **Floating "Return to Text" Pill:** Added a subtle frosted-glass **Return to Text** pill on both `/web` (`#return-to-text-btn`) and Flutter (`ReaderScreen`) whenever the user manually scrolls away from the active reading sentence, smoothly jumping back on click/tap.
- **Full Release Verification:** Verified all `v4.3.0`/`v4.3.1` safeguards remain intact (`t0 → t4` diagnostics, `AudioContext.resume()`, visible error banner + Retry, `dblclick`/`onDoubleTap`, MV3 `'wasm-unsafe-eval'` CSP + local bundled WASM, 60s concurrent prefetch + SHA-256 cache, multi-page loading, column-first order, `Picture`/`Table`/`Formula` masking, `7–10%` → `"7 to 10 percent"`, and root `manifest.json` in `ResearchReader-4.4.0-Browser-Extension.zip`).

## [4.3.1] - 2026-12-31

### Fixed (P0 Audio Playback Audit, Visible Errors & Double-Click Paragraph Jump)
- **End-to-End Audio Pipeline Fix (`/web`, `/extension`, Flutter):**
  - On `/web`, awaited `AudioContext.resume()` synchronously inside the user gesture handler (`Play` / `double-click`) so `AudioClock` starts cleanly instead of expiring the gesture and failing silently in `audio.play()`. Surfaced `decodeAudioData()`, `audio.play()`, resume, speed-change, and worker crash reasons visibly in `#kokoro-error-banner` with working **Retry Kokoro** recovery, and preserved lookahead errors even if the active chunk starts playing.
  - On `/extension`, fixed missing MV3 `"content_security_policy"` (`'wasm-unsafe-eval'`) in Chrome & Firefox manifests, bundled local `ort-wasm-simd-threaded.jsep.{mjs,wasm}` via `env.wasmPaths` (instead of blocked `cdn.jsdelivr.net`), configured `numThreads` via `@huggingface/transformers` `env`, added `worker.onerror`, gapless `AudioClock`, and an inline error banner with **Retry**.
  - On Flutter (Android / Desktop), added `NeuralTtsBackend.lastError`, verified `model`/`tokens`/`voices` files exist and are non-empty before constructing `OfflineTts` (in both `TtsWorkerIsolate` and `SherpaOnnxTtsEngine`), activated `AudioSession.setActive(true)` before playing, attached `AudioPlayer.onLog` error monitoring, stopped silently falling back to robotic OS TTS when an installed Kokoro model fails synthesis, and added an inline **Retry** error banner in `MiniAudioPlayer`.
  - Added concise `t0 → t4` diagnostic pipeline logs (`playTrigger`, `chunkQueued`, `synthStart`, `pcmReturned` with sample count + sampleRate, `audioStarted`) across `/web`, `/extension`, and Flutter.
- **Double-Click / Double-Tap to Jump to Paragraph:** Switched PDF page and text/Markdown paragraph jumps from single-click (`click`/`onTapUp`/`onTap`) to `dblclick` (`/web`) and `onDoubleTap` (Flutter) so scrolling, clicking, and selecting text never interrupt playback accidentally.

## [4.3.0] - 2026-12-31

### Fixed & Improved (Speed-First Kokoro Playback + Stronger Academic Layout)
- **Instant Warm Engine & WebGPU-First Fallback:** Loaded `Kokoro-82M-v1.0-ONNX` (`af_heart`) as a warm singleton at startup with silent 1-word kernel compilation across Flutter, `/web`, and `/extension`. On `/web` & `/extension`, requests WebGPU (`powerPreference: "high-performance"`) first, then multi-threaded WASM (`q8`, when cross-origin isolated), then single-threaded WASM (`q8`) with zero `speechSynthesis` fallback. On Windows Desktop, fixed `synthesize()` missing `isWindows` and added DirectML → CUDA → CPU fallback.
- **Priority 0 Instant Interrupt & 60-Second Concurrent Prefetch:** Pressing Play or clicking any paragraph/sentence immediately cancels stale lookahead, flushes queued future audio while keeping cached chunks warm (`0 ms` replay), skips blocking SQLite writes on click-to-speak, and starts playback immediately while the background producer builds up to **60 seconds ready ahead** (`SpeechBuffer.minTargetMs = 60000`, `maxSegments = 64`, web/extension default `60s`). Guards against delayed Page-1 streaming downgrading a completed multi-page document.
- **True Column-First Order & Centered Spanning Splits:** Fixed `regions()` (`/web`) and `_regionalOrder` (Flutter) to split bands cleanly around centered solo spanning headers/figures without breaking unequal double columns, and added `col`/`columnIndex` compatibility with spanning-band sorting in `layout-mapper.js` and `VisionLayoutEngine`.
- **Strict Academic Garbage Filtering & Cache Schema Bump:** Hard-masked every PDF text span whose center or `>= 30%` area falls inside a `Picture`, `Table`, or `Formula` bounding box (preserving `Caption` boxes), unified unnumbered formula replacement to `"See the equation in the paper."`, normalized numeric/percentage ranges (`7–10%` → `"7 to 10 percent"`, `2020–2024` → `"2020 to 2024"`) **before** `science()`/punctuation stripping, added Unicode superscript exponent support (`cm⁻³`, `10^5`, `m²`), expanded Page-1 noise filtering, added explicit XY-Cut fallback diagnostics, and bumped layout cache schema (`v43` on web, `layoutSchemaVersion = 2` on Flutter) so stale cached layouts re-parse automatically.
- **Extension Parity:** Upgraded `/extension` sidepanel with launch Kokoro warmup, chunk cache, concurrent 60s background producer, Priority-0 interrupt, and lazy Page-1-first multi-page PDF loading.

## [4.2.1] - 2026-12-31 (web)

- Validate Kokoro warm-up and every clip before playback or storage. Encode mono 24 kHz PCM16 with bounded conversion. Retry failed accelerated inference on CPU, including a watchdog for unresponsive GPU workers.
- Add Auto, WebGPU and CPU/WASM controls. Auto uses CPU/WASM. Recheck older float WAVs when reopening offline. Keep the same voice and speed when falling back.
- Replace the 15-second opening limit with a continuous Smart reserve. By default prepare 90 playable seconds, resume near 60 and prioritize the next gap below 15. Adjust for generation speed, device memory, user target and playback rate.
- Show active precision, synthesis time per second of speech, seconds ahead, job state, next segment, underruns and cache hit rate in Settings. Pause allows Smart to keep preparing.
- Native installers and the extension remain on 4.2.0.

## [4.2.0] - 2026-12-31

- Smart preparation starts near your reading position without playing aloud. Battery Saver limits background work. You can still prepare a whole paper for offline listening.
- Improved handling of scientific units, intervals, equations, captions and section boundaries. Check the original PDF for complex layouts and formulas.
- Web playback reuses speech across speed changes and schedules prepared clips at 1×. Native playback preloads the next clip and validates saved audio before reuse.
- See [measurements and limitations](https://github.com/siwakotiutsav/research-reader-by-utsav/blob/v4.2.0/docs/4.2-performance.md). Uncached speech can still take several seconds on CPU.

## [4.1.0] - 2026-12-30

### Fixed & Added
- **Full Multi-Page Loading (Fixed Page-1 Stuck Bug):** In `/web`, wrapped each page extraction `p = 2..N` in per-page error isolation and progressively flushed newly extracted pages into `currentChunks` without interrupting playback, plus fixed the `layout.worker.js` message protocol (`type: 'detect'`). In Flutter, prevented `ReaderScreen` from locking onto a Page-1-only preview doc and ensured `PaperListPanel` upgrades `narration` to the full multi-page parsed document.
- **Strict Page-1 Front-Matter Rule & Equation Pointer Mode:** Expanded front-matter filtering (corresponding author, preprint, license, CC-BY, URLs, colleges/hospitals/schools/centers) and added `skipHeadersFooters` and `equationMode: 'pointer'` (`"See equation N in the paper."` vs `skip`) options.
- **Polished `/web` Settings Tab (`⚙ Settings`):** Added a dedicated top-bar frosted-glass Settings panel with 4 organized sections — Appearance & Theme, Reading Rules, Voice & Playback (with speed & buffer target sliders), and Vision Layout & Engine Diagnostics (live active backend badge, cache status, and `Clear Cache`) — persisted in `localStorage`.
- **GPU-First Execution Policy:** Requested WebGPU with `powerPreference: "high-performance"` (preferring dedicated NVIDIA GPUs on dual-GPU laptops, `fp16` with `q8` fallback) in `/web` and `/extension` (`tts-worker.js` + `layout.worker.js`), and enabled **DirectML GPU-first** provider resolution on Windows Desktop (automatic CPU fallback) with a live active backend badge in Settings.

## [4.0.0] - 2026-12-30

### Changed & Removed (Lean, Speed-First, Layout-First Release)
- **Removed AI / Podcast / Summary / Q&A Bloat:** Stripped Podcast Mode, Summary Mode, Q&A, `llamadart` / `llama.cpp`, `mlkit_genai`, `litertlm-android`, `Ollama` bridges, `Transformers.js` LLM hooks, and all Hugging Face token prompts across Flutter, Android, `/web`, and `/extension`.
- **Visual Page-by-Page Layout Detection (DocLayout-YOLO ONNX pipeline):** Added `VisionLayoutEngine` (Dart) and `layout-mapper.js` + dedicated `layout.worker.js` (`/web`), capped at **2 CPU threads**, running **Page 1 immediately** and Pages 2+ lazily ahead in background with per-PDF SHA-256 caching. Strictly maps `Formula` → `"See equation N in the paper."` (or `"See the equation in the paper."` if unnumbered), skips `Footnote` / `Page-header` / `Page-footer` / raw `Table` / `Picture` boxes, and reads matching `Caption`.
- **Instant Priority 0 First-Chunk Start + ~30s Lookahead:** Set `SpeechBuffer.openingMs = 0` (`smartPreparation = false` default) and removed `/web`'s `prepareOpening()` 15s wait gate so Play and click-to-read cancel stale lookahead immediately and start speaking Chunk 0 as soon as it finishes, while the concurrent producer keeps ~30s / 4 chunks buffered ahead.
- **Multi-Format Input (`/web` & `/extension`):** Added `.txt`, `.md` / `.markdown`, and **Paste Text** support alongside PDFs (`PDF.js`) and webpages (`@mozilla/readability`), preserving strict Kokoro-only quality (`WebGPU` → `WASM q8`), Pure White (`#FFFFFF`) default, True Black AMOLED (`#000000`) + `Invert PDF Page`, and all 10 `siwakotiutsav.com.np` palettes.

## [3.5.0] - 2026-12-30

### Fixed & Rebuilt
- **Restored Instant Kokoro Reading Speed & Fixed `0s ready` Stall:** Fixed the Priority 0 ordering bug in `/web` where background lookahead (`N+1..N+4`) queued ahead of Chunk `N` in the single-threaded Kokoro worker. Added `[RR Timing]` (`t0 -> t3`) diagnostics and restored true concurrent producer-consumer playback.
- **Rebuilt Summary Mode (4-Part Briefing — Never Stops at Title):** Added deterministic `SectionSplitter` (Dart + JS, with fallback when an explicit `Abstract` heading is omitted) guaranteeing `<Title>. By <First Author> et al.` → full cleaned `Abstract` → plain-English `Results Summary` → `Discussion & Conclusion Summary`.
- **Rebuilt Podcast Mode (6-Segment Paper-Aware Episode):** Replaced verbatim full-paper dumping with a concise, conversational 6-segment episode (`Opening Hook`, `The Context`, `The Approach`, `Key Findings`, `Big Picture & Caveats`, `Quick Wrap-Up`), protected by a strict anti-junk host prompt and deterministic post-filter (`scrubPodcastJunk`) removing citations, URLs, figure tags, table pipes, and raw stat clusters.

## [3.4.0] - 2026-12-30

### Added & Fixed
- **Modern Fluent UI & Selective Glassmorphism (Native & `/web`):** Subtle frosted glass (`BackdropFilter` / `backdrop-filter: blur(12px)`) applied strictly to top bars, docked morphing player chrome, and dialogs (keeping PDF canvases and long-form notes solid & high-contrast), plus a smooth sliding active indicator on the `Full | Summary | Podcast | Q&A` segmented pill and centered max-width dock on desktop/tablets.
- **Android Offline GGUF Auto-Load, Live AI Chip & `Test AI` Diagnostics:** Automatically loads any downloaded `.gguf` model (`Qwen2.5-1.5B-Instruct-GGUF` or `Llama-3.2-1B-Instruct-GGUF`) at launch via `llama.cpp`, routes Summary/Podcast/Q&A directly through it, surfaces a compact live status chip (`AI: Qwen2.5-1.5B` or `Mode: Extractive`) inside the morphing bottom panel, and adds a **Test AI** button in Settings showing exact errors and measured `tok/s`.
- **Strict Kokoro-Only Quality Policy & Micro-Chunk Start (`/web` & `/extension`):** Removed all `window.speechSynthesis` fallbacks. Dedicated Kokoro worker logs `crossOriginIsolated` status and prioritizes `WebGPU` → `WASM (Multi-Threaded)` → `WASM (Single-Threaded)`, caps the first 3 body chunks at ~155 chars for instant first audio, and displays an explicit error banner with **Retry Kokoro** and **Download Native App**.

## [3.3.0] - 2026-12-30

### Fixed & Added
- **Fixed `0s ready` Buffer & Concurrent Producer-Consumer Playback:** Actual PCM/WAV durations (`samples / sampleRate`) populate immediately on synthesis and disk cache hits (never stuck at `0s ready`), include the remaining duration of the active chunk, and drive a concurrent producer loop keeping at least **4 chunks** OR **35 seconds** ready ahead of playback for gapless transitions across Native and `/web`.
- **Morphing Bottom Reading Panel (`Full | Summary | Podcast | Q&A`):** Smoothly transforms the docked bottom panel into scrollable **Summary Notes** (5-part briefing), **Podcast Script Notes**, or an inline **Ask & Answer** card with clickable page citations and **automatic Kokoro (`af_heart`) spoken replies**.
- **One-Click Full Audio Export (`.wav`):** Stitches `Full`, `Summary`, or `Podcast` segments with clean silence gaps (`280 ms` sentence, `600 ms` section) into a valid **16-bit mono PCM `.wav`** file right from the player across Native Desktop, Android, and `/web` (client-side Blob download, zero server uploads).
- **Browser Extension Root Zip, Firefox Manifest & 3-Step Quick Install Modal:** CI verifies `manifest.json` sits directly at the zip root, adds Firefox-compatible `manifest.firefox.json`, and `/web` displays a browser-aware 3-step install modal with `"Copy chrome://extensions"` / `"Copy edge://extensions"` / `"Copy about:debugging"` (and Store URL constants for automatic one-click store redirects once published).
- **Screen-Off Playback Polish:** Added headphone unplug (`becomingNoisyEventStream`) handling alongside `audio_service` foreground `mediaPlayback` and lock-screen controls.

## [3.2.0] - 2026-12-30

### Added & Upgraded
- **Hardware-Aware Download Banner & Extension Link (`/web`):** Detects visitor OS/arch (`navigator.userAgentData` / `navigator.userAgent`), dynamically queries GitHub Releases API to link the matching `.exe`, `.dmg`, `.deb`, or `.apk` installer, provides an "Other platforms" menu, and includes an "Install Browser Extension" link with setup guide.
- **Browser Side Panel Extension (`/extension`, Manifest V3):** Persistent Chrome / Edge / Brave right-hand sidebar reading any webpage (`@mozilla/readability`), online or local PDF (`PDF.js` 2-Pass XY-Cut + Page-1 Tall-Box Gate), or text selection via context menu, powered by Kokoro (`af_heart`) Web Worker and Chrome Built-in AI (`LanguageModel` / Gemini Nano) with optional localhost Ollama bridge.
- **Three Distinct Listening Modes (`Full` | `Summary` | `Podcast`) + Grounded `Q&A`:**
  - **Full Reading Mode:** Strict Page-1 `Title → First Author et al. → Abstract`, footnote skip ON, geometry superscript citation stripping, range normalization (`7–10%` → `"7 to 10 percent"`), and True Black AMOLED PDF inversion.
  - **Summary Mode:** 5-part spoken briefing starting immediately with Title + Abstract while summarizing Intro, Results, and Discussion/Conclusion asynchronously ahead in the queue.
  - **Podcast Mode:** Paragraph-by-paragraph streaming with Single Host (`af_heart`) or Two-Host (`af_heart` + `am_michael`) and selectable tone (`Concise`, `Conversational`, `Deep Dive`).
  - **Grounded Q&A:** Fast in-memory Okapi BM25 retriever (top 3–5 chunks), strict `<source>` prompt at `temperature: 0.0`, instant spoken sentence streaming, and clickable citation chips highlighting exact PDF pages/bounding boxes.
- **Anti-Hallucination Numeric Verifier:** Extracts numbers and percentages from every AI-generated Summary, Podcast paragraph, or Q&A answer and rejects/strips unverified numbers or falls back to the cleaned source text.
- **Granular Reading Rules Screen:** Presets (`Full Paper`, `Quick Brief`, `Podcast`), Front Matter toggles, per-section `Read Verbatim | Summarize | Skip` dropdowns, Figures/Tables/Equations/Footnotes/Citations controls, and `Strict Fact-Check Numbers`.
- **Tiny On-Device AI Option:** Added **`Llama-3.2-1B-Instruct-GGUF` (~0.77 GB)** alongside recommended **`Qwen2.5-1.5B-Instruct-GGUF` (~0.92 GB)** and optional `phi4-mini` on Desktop Ollama.

## [3.1.0] - 2026-12-30

- Follow the current sentence in the player. The pill counts playable seconds up to the first gap and turns amber below ten seconds. The lighter track shows prepared audio ahead.
- Change voice, speed, footnote skipping and PDF inversion directly from the player. AMOLED now inverts the paper itself. Switch inversion off to inspect figures in their original colors.
- Link local or synced folders on desktop and Android. New PDFs enter Inbox. Use the tag icon to set reading status and filter by multiple categories.
- Start narration with the title and first author, then the detected abstract. Skip small footnotes by default, distinguish raised citations from exponents and speak numeric ranges correctly.

## [3.0.0] - 2026-12-30

- Detect uneven columns within page regions and support manual order and exclusion corrections.
- Explain common equations offline, control captions separately and summarize consistent numeric table columns.
- Cache web workers and runtime files for offline PDF reading and preserve web narration filters.

## [2.5.0] - 2026-12-30

- Prepare a short speech reserve on open, with a 20-second wait budget, early start and manual override.
- Refill by measured audio time and synthesis speed. Preserve instant streaming and optional full download.
- Keep useful work across native sentence transitions and avoid an extra timer delay on WAV playback.
- Give ready speech priority over optional AI and display the playable reserve.

## [2.4.0] - 2026-12-29

- Default to manual navigation. Follow reading and Locate use the current scale.
- Add compact sentence controls and preview, cache text checks and column handling.
- Defer offscreen web canvases and add optional local browser timings.

## [2.3.0] - 2026-12-29

### Changed & Added (Instant JIT Streaming + 3-Chunk Lookahead Buffer)
- **Removed Upfront Full-Paper Synthesis Blocker on Import:**
  - Importing a PDF immediately renders Page 1, runs millisecond academic sanitization on Page 1 (Chunk 0 & Chunk 1), and extracts remaining pages' text + bounding boxes in the background without saturating CPU/battery with upfront full-paper TTS.
- **Just-In-Time (JIT) Streaming + 3-Chunk Lookahead Buffer (`[N+1, N+2, N+3]`):**
  - Pressing **Listen** or tapping any sentence immediately synthesizes only that target chunk on Priority 0 (~1s startup) using the pre-warmed singleton Kokoro (`af_heart`) engine, while a quiet single background worker fills only the next 3 chunks (`JIT Buffer · 3/3 ahead`) and pauses once full.
  - Jumping to another sentence, seeking, or switching voices cancels in-flight lookahead, flushes stale queue entries (keeping Kokoro warm in memory), and refills `[target+1..target+3]` seamlessly across Native and `/web`.
- **Lazy Persistent Cache + Opt-In "Download Full Audio for Offline":**
  - Quietly caches every synthesized chunk to local storage (`appCacheDir/papers/<pdf_sha256>/<voice_id>/manifest.json` on Native; IndexedDB honoring Clear-on-Close on `/web`) so re-reading previously listened sections has zero synthesis wait.
  - Added optional **"Download Full Audio for Offline"** toggle (OFF by default) in Settings and `/web` for pre-baking an entire paper before flights or offline travel.

## [2.2.0] - 2026-12-29

### Added & Upgraded (Performance & Multi-Column Accuracy)
- **Pre-Warm Everything at App Launch (Zero Import Lag):**
  - Pre-loads **Kokoro-ONNX (`af_heart`)** + `voices.bin`, executes a **silent 1-word warmup synthesis** on launch to compile ORT/XNNPACK/WebGPU/WASM kernels before PDF import, and warms up the layout parser & academic sanitizer modules.
  - Added top-bar engine status pill (`Warming Engine...` → `Engine Ready (Offline)`) across Desktop, Android, and `/web`.
- **High-Speed FULL-PAPER Parallel Synthesis Pool & Decoupled AI Lane:**
  - Replaced single-loop baking with a bounded **Priority 0 / Priority 1 parallel worker pool** (tunable 2–4 concurrent chunk workers on multi-core Desktop, 1–2 on Android mobile) with ORT intra-op spinning disabled (`session.intra_op.allow_spinning = "0"`), ORT `intra_op_num_threads = 1`, and XNNPACK performance-core tuning.
  - Added per-paper manifest write locking in `AudioCacheManager` so parallel workers write `chunk_XXXX.wav` and `manifest.json` cleanly with zero race conditions.
  - Decoupled Smart Narration AI into an asynchronous background enhancement lane so Kokoro full-paper caching reaches **100%** at peak speed without waiting on an LLM.
  - Updated real-time persistent cache progress badge to `"Caching full paper: X/Y chunks (Z%)"` → `"100% Cached · Ready Offline"`.
- **Multi-Column 2-Pass XY-Cut + Page-1 Tall-Box Gate + Desktop PyMuPDF 2.0 GNN Bridge:**
  - Added Page-1 Front-Matter Tall-Box Gate keeping Title & multi-column author/affiliation grids strictly row-major so the First Author is never scrambled.
  - Upgraded Native Dart (`ScientificDocumentParser`) and `/web` (`sanitizer.js`) to **2-Pass XY-Cut** with vertical span/overlap Tall-Box Gate, horizontal spanning Figure/Table band splitting, and bottom footnote isolation.
  - Added Desktop PyMuPDF 2.0 GNN layout script (`scripts/pymupdf_layout_extractor.py`), `DesktopPythonLayoutBridge` (supporting PyMuPDF 2.0, Marker, and MinerU when installed locally), and Settings toggle.

## [2.1.0] - 2026-12-29

### Added & Upgraded
- **Full-Paper Persistent Background Synthesis Cache (NO Stopping Early):**
  - Immediately on PDF import, synthesizes Chunk 0 (`"<Title>. By <First Author> et al."`) & Chunk 1 for ~1s startup and continues baking **100% of the entire paper** into persistent local cache keyed by `(pdf_sha256, voice_id)`:
    - Native: `appCacheDir/papers/<pdf_sha256>/<voice_id>/manifest.json` + `chunk_XXXX.wav`.
    - Web (`/web`): Browser IndexedDB (`manifests` + `chunks` stores; never uploaded to GitHub).
  - Real-time progress badge (`"Preparing full paper: X/Y chunks (Z%)"` → `"Full Paper Cached · Ready Offline"`), instant reload on reopening a previously cached PDF with zero re-synthesis, and instant priority jump-to-chunk synthesis.
- **Downloadable On-Device Narration AI (Gemma 3 1B with Local HF Token + Ungated Qwen2.5-1.5B-Instruct-GGUF):**
  - Added secure local-only **Hugging Face Token (`hf_...`)** storage (`SecureTokenStorage` + Android KeyStore AES-256-GCM `SecureTokenBridge.kt`) with inline links to `huggingface.co/settings/tokens` and `huggingface.co/litert-community/Gemma3-1B-IT` — never hardcoded or committed to git.
  - Added ungated Apache-2.0 **Qwen2.5-1.5B-Instruct-GGUF** (`qwen2.5-1.5b-instruct-q4_k_m.gguf`, ~0.92 GB, zero token required) running offline via **`llama.cpp` (`llamadart`)** on background threads across Android & Desktop (`LocalGgufLlmService`).
  - Added unified **Narration AI Download Card** right beside Kokoro (`af_heart`) Voice Setup in both the First-Run Setup Wizard and Settings → Narration AI, running AI phrasing/summarization asynchronously ahead of Kokoro inside the background full-paper bake queue without delaying Chunk 0.

## [2.0.0] - 2026-12-29

### Added & Upgraded
- **Pure White (`#FFFFFF`) Default + True Black AMOLED (`#000000`) + 10 Palettes from `siwakotiutsav.com.np`:**
  - Set Pure White (`#FFFFFF`) as the default background mode, True Black AMOLED (`#000000`) for OLED dark mode, and shared all 10 palettes (**Prism** default + 9 alternates) between the native apps and `/web` companion.
- **Background Pre-Bake Caching & Instant Listen on Import:**
  - Automatically starts non-blocking background pre-phrasing and Kokoro (`af_heart`) pre-synthesis into local cache immediately upon PDF import (showing `"Ready to listen · XX% cached"` → `"Listen Ready"`), enabling zero-wait playback when pressing **Listen**.
- **Cross-Platform Smart Narration AI (`AICore` + `LiteRT-LM Gemma 3 1B` + `Ollama Qwen3`) & AI Status Badge:**
  - Added native Android **Google AI Edge LiteRT-LM** bridge (`LiteRtLmBridge.kt` + `AndroidLiteRtLmService`) for on-demand `Gemma3-1B-IT` (`.litertlm`, GPU/XNNPACK auto-detection) on non-AICore Android devices such as Samsung Galaxy Tab S10 FE.
  - Added explicit `AiEngineDiagnostic` status badge in Settings showing the exact active engine or fallback reason.
- **100% Client-Side `/web` PWA Companion (GitHub Pages):**
  - Added `/web` PWA using `PDF.js` column-aware bounding-box extraction, shared `siwakotiutsav.com.np` palettes, `Kokoro-82M-v1.0-ONNX` WebGPU/WASM Web Worker, background pre-baking, Ephemeral clear-on-close mode (default ON), and automated GitHub Pages deployment (`.github/workflows/pages.yml`).
- **Fixed GitHub Auto-Updater & Android FileProvider APK Installer:**
  - Dynamic OS/extension asset matching (`.exe`/`.msi`, `.dmg`/`.pkg`, `.AppImage`/`.deb`, `.apk`), explicit HTTP & matching diagnostics, Android `REQUEST_INSTALL_PACKAGES` + `FileProvider` self-installer (`ApkInstallerBridge.kt`), and CI release keystore support.

## [1.1.0] - 2026-12-29

### Added & Upgraded
- **Curated 10-Palette Theme System (`siwakotiutsav.com.np`) with Prism Default:**
  - Extracted all 10 light and high-contrast dark palettes from `https://siwakotiutsav.com.np` (**Prism** [default], **Classic**, **Imperial**, **Nebula**, **Forest**, **Ember**, **Arctic**, **Amber**, **Aurora**, **Sakura**).
  - Styled shell, toolbar (with Prism 4-tone accent stripe), PDF viewer chrome, setup wizard, settings modal, and translucent PDF sentence & figure/table highlight overlays from the active palette.
  - Added both a top-bar quick Palette Switcher and a full visual palette picker in Settings, persisted locally in SQLite across restarts.
- **Visual PDF Auto-Open & Per-Sentence Live Highlighting:**
  - Importing a PDF immediately opens the visual PDF viewer and starts Page-1 offline **Kokoro (`af_heart`)** narration while background workers finish parsing and prefetch Chunks `N+1..N+3`.
  - Preserved exact `(pageNumber, x0, y0, x1, y1)` line bounding boxes (`TextLineRect` → `PageHighlightRect`) through hyphen rejoining, citation filtering, and sentence splitting so each spoken sentence highlights accurately on the rendered PDF page with smooth auto-scrolling across columns and page boundaries.
  - Expanded Table caption bounding boxes to encompass adjacent raw table cell rows while never speaking raw table cells; clicking or tapping any sentence jumps playback + highlight immediately.
- **Natural Phrasing Polish:** Flattened soft PDF line wraps and rejoined hyphenated line breaks cleanly across `CitationFilter` and `ScientificDocumentParser`.

## [1.0.0] - 2026-12-29

### Added & Upgraded
- **Platform-Aware First-Run Setup Wizard:**
  - Mandatory prompt for **Kokoro-ONNX (`af_heart`)** on all platforms with live progress bar, retry, and Skip.
  - **Android INT8 Kokoro + XNNPACK Execution Provider:** Tuned thread count for performance cores by default, with an opt-in experimental NNAPI/GPU toggle in Settings (default OFF) and safe automatic CPU fallback.
  - **Desktop Smart Narration AI (Ollama Qwen3):** Auto-detects `http://localhost:11434` and offers one-click pulling of **`qwen3:8b`** (~5.2 GB, recommended) or **`qwen3:4b`** (~2.5 GB, lightweight) with streaming progress.
  - **Android On-Device AI (Google ML Kit GenAI / AICore Gemini Nano):** Native Kotlin bridge (`MlKitGenAiBridge`) using `genai-summarization` and `genai-rewriting` backed by system AICore (zero LLM weights bundled in the APK), background launch warmup, `BUSY`/quota error handling, and optional Wi-Fi LAN Ollama URL in Settings.
- **Always-On Academic Paper Sanitizer (Hard Fix):**
  - Enforces Chunk 0 strictly as `"<Title>. By <First Author> et al."` (omitting `"et al."` for single author) and hard-drops all intermediate front matter (other authors, affiliations, universities, emails, ORCIDs, DOIs, arXiv stamps, copyrights, keywords).
  - Strips bracketed numeric citations, Unicode superscript citations (`¹²`), author-year citations, hyphenated line breaks (`algo-\nrithm` → `algorithm`), running headers/footers, page numbers, watermarks, raw table cells, References/Bibliography, and (by default, toggleable) Acknowledgments, Funding, Conflict of Interest, and Appendix sections.
- **Unified Per-Chunk `SmartNarrationProvider` Interface:** Processes one logical paragraph or figure/table caption at a time with strict fallback priority (`Desktop: Ollama Qwen3 → Deterministic Sanitizer`; `Android: ML Kit GenAI AICore → Optional LAN Ollama → Deterministic Sanitizer`) and `AI Ready` status indicator.
- **Instant Page-1 First Audio & 3-Chunk Ring Buffer (`N+1..N+3`):** Page-1-first extraction begins Chunk 0 & Chunk 1 synthesis immediately while full document parsing finishes in the background and workers prefetch chunks `N+1`, `N+2`, and `N+3` into a cancellable ring buffer.

## [0.2.0] - 2026-12-29

### Added
- Background isolate TTS worker (`TtsWorkerIsolate`) with singleton zero-reload voice switching and `CancellationToken`.
- Kokoro-ONNX (`af_heart`) default voice & initial first-run setup dialog.
- Smart Research Paper Mode, abbreviation-safe `SentenceSplitter`, dynamic 1D X-gutter multi-column sorting, and column-aware PDF tap-to-read.
- Two-stage Stage A + local Ollama Stage B engine and built-in GitHub Auto-Updater with SHA-256 checksum verification.

## [0.1.0-beta.1] - 2026-12-29

### Added
- Initial public beta release with Zotero-inspired responsive library, PDFium viewer, scientific document parser, citation filtering, Sherpa-ONNX offline TTS, SQLite FTS5 search, notes/annotations/bookmarks, Markdown export, ZIP backup & restore, and cross-platform CI/CD packaging.
