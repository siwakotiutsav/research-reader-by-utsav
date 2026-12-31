# Research Reader by Utsav

**Read research. Naturally.**

**Research Reader by Utsav** is an offline-first, cross-platform academic paper reader and research library featuring native Desktop & Android apps (Flutter + PDFium + SQLite FTS5 + Sherpa-ONNX **Kokoro v1.0 `af_heart`** + **LiteRT-LM** & **`llama.cpp`** on-device AI) AND a **100% client-side PWA Web Companion** (`/web`, deployed via GitHub Pages).

> **Current Version:** `4.1.0` · [Download Native Installers](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest) · [GitHub Packages](https://github.com/siwakotiutsav/research-reader-by-utsav/pkgs/container/research-reader-by-utsav) · [Open Web Companion (GitHub Pages)](https://siwakotiutsav.com.np/research-reader-by-utsav/)

---

## New in 4.1.0

- **Full Multi-Page Loading (Fixed Page-1 Stuck Bug):** Progressive per-page extraction (`1..N`) with error isolation in `/web` and guarded full-document upgrade in Flutter `ReaderScreen` so narration flows continuously through the entire paper.
- **Dedicated `/web` Settings Tab (`⚙ Settings`):** Organized frosted-glass Settings panel covering Appearance & Theme (`Pure White` / `AMOLED Black` / `Invert PDF Page` / 10 palettes), Reading Rules, Voice & Playback, and Vision Layout & GPU Diagnostics (active backend badge + cache status + `Clear Cache`), persisted in `localStorage`.
- **GPU-First Execution Policy:** WebGPU requests `{ powerPreference: "high-performance" }` (NVIDIA dual-GPU preference) and Windows Desktop tries **DirectML GPU** first with automatic CPU fallback and live backend badge (`Kokoro: WebGPU`, `Kokoro: DirectML GPU`, `Kokoro: XNNPACK CPU`, or `Kokoro: WASM CPU`).
- **Strict Page-1 Front-Matter Rule & Equation Pointer:** Speaks strictly `Title. By First Author et al.` → `Abstract` and maps equations to `"See equation N in the paper."` (or skips them).

## New in 4.0.0 (Lean, Speed-First, Layout-First)

- **Zero AI / LLM Bloat:** Removed Podcast Mode, Summary Mode, Q&A, `llama.cpp`, `LiteRT-LM`, `ML Kit GenAI`, `Ollama` hooks, and Hugging Face token prompts — keeping the app ultra-fast, lightweight, and distraction-free.
- **Visual Page-by-Page Layout Detection (DocLayout-YOLO ONNX pipeline):** Dedicated background worker/isolate capped at **2 CPU threads**, processing **Page 1 first** and caching detected boxes per PDF SHA-256 hash. Maps `Formula` → `"See equation N in the paper."` (zero raw math glyphs read aloud), skips `Footnote` / `Page-header` / `Page-footer` / raw `Table` / `Picture` dumps, and reads matching `Caption`.
- **Instant Priority 0 First-Chunk Start + ~30s Lookahead:** Zero 13–15s upfront wait on Play or clicking any sentence; cancels stale lookahead immediately and plays Chunk 0 as soon as it finishes while the concurrent producer fills ~30s ahead.
- **Multi-Format Reading (`/web` & `/extension`):** Open `.pdf`, `.txt`, `.md`, webpages (`@mozilla/readability`), text selections, or pasted text with strict Kokoro-only (`af_heart`) narration.

## New in 3.5.0

- **Restored Instant Kokoro Reading Speed & Fixed `0s ready` Stall:** Fixed Priority 0 synthesis ordering in `/web`, added `[RR Timing]` (`t0 -> t3`) diagnostics, and restored true concurrent producer-consumer lookahead.
- **Rebuilt Summary Mode (4-Part Briefing):** Deterministic `SectionSplitter` (with missing-Abstract fallback) guarantees `<Title>. By <First Author> et al.` → full cleaned `Abstract` → `Results Summary` → `Discussion & Conclusion`.
- **Rebuilt Podcast Mode (6-Segment Episode):** Concise, conversational 6-segment episode with strict anti-junk prompt and deterministic `scrubPodcastJunk` post-filter (zero raw table dumps, citations, or URLs).

## New in 3.4.0

- **Modern Fluent UI & Selective Glassmorphism (Native & `/web`):** Frosted glass chrome strictly on top bars, morphing bottom dock, and dialogs (solid PDF canvas & notes), smooth sliding active indicator on `Full | Summary | Podcast | Q&A`, and centered desktop dock.
- **Android Offline GGUF Auto-Load, Live AI Chip & `Test AI` Button:** Auto-loads downloaded `.gguf` models at launch, displays `AI: Qwen2.5-1.5B` / `Mode: Extractive` live inside the dock, and provides a **Test AI** sanity check showing `tok/s` and errors.
- **Strict Kokoro-Only Policy & Micro-Chunk Start (`/web` & `/extension`):** Zero `window.speechSynthesis` fallback, explicit `crossOriginIsolated` diagnostic, micro-chunk start (`<=155` chars for first 3 body chunks), and Retry / Download Native App banner on failure.

## New in 3.3.0

- **Fixed `0s ready` Buffer & Concurrent Producer-Consumer Playback:** Actual PCM/WAV durations (`samples / sampleRate`) populate on cache hits and synthesis, include remaining active playback time, and maintain **≥ 4 chunks / 35s** ahead for gapless transitions across Native and `/web`.
- **Morphing Bottom Reading Panel (`Full | Summary | Podcast | Q&A`):** Transforms the docked bottom panel inline into **Summary Notes**, **Podcast Script Notes**, or **Ask & Answer** with clickable citations and auto-spoken Kokoro replies.
- **One-Click Full Audio Export (`.wav`):** Exports a single valid **16-bit mono PCM `.wav`** file for `Full`, `Summary`, or `Podcast` mode across Native Desktop, Android, and `/web` (100% client-side).
- **Extension Install UX & Root-Verified Zip:** CI confirms `manifest.json` sits directly at the `.zip` root, includes `manifest.firefox.json`, and `/web` shows a 3-step quick install modal with browser-aware URL copy.

## New in 3.2.0

- **Hardware-Aware Download Banner & Extension Link (`/web`):** Automatically highlights the right installer for Windows (`.exe`), macOS (`.dmg`), Linux (`.deb`), or Android (`.apk`) by querying GitHub Releases dynamically, alongside an **Other platforms** menu and **Install Browser Extension** button.
- **Browser Side Panel Extension (`/extension`, Manifest V3):** Persistent Gemini-style right-hand sidebar for Chrome, Edge, and Brave reading webpages (`@mozilla/readability`), online/local PDFs (`PDF.js` 2-Pass XY-Cut), and right-click text selections with local **Kokoro (`af_heart`)** voice.
- **Listening Modes (`Full` | `Summary` | `Podcast`) + Grounded `Q&A`:** 5-part Summary briefing, paragraph-by-paragraph Podcast streaming (Single or Two-Host `af_heart` + `am_michael`), and in-memory BM25 Grounded Q&A with clickable page citation chips.
- **Anti-Hallucination Numeric Verifier & Granular Reading Rules:** Strict `<source>` prompting (`temp 0.0`) with deterministic number/percentage verification, plus a **Reading Rules** panel (`Full Paper`, `Quick Brief`, `Podcast` presets) and optional tiny **`Llama-3.2-1B-Instruct-GGUF`** (~0.77 GB) model.

## New in 3.1.0

- Follow the current sentence in the player. The pill counts playable seconds up to the first gap and turns amber below ten seconds. The lighter track shows prepared audio ahead.
- Change voice, speed, footnote skipping and PDF inversion directly from the player. AMOLED now inverts the paper itself. Switch inversion off to inspect figures in their original colors.
- Link local or synced folders on desktop and Android. New PDFs enter Inbox. Use the tag icon to set reading status and filter by multiple categories.
- Start narration with the title and first author, then the detected abstract. Skip small footnotes by default, distinguish raised citations from exponents and speak numeric ranges correctly.

**Watch folders** are available in the native Library. Desktop checks the Zotero storage folder in your home directory automatically. Use **Link Watch Folder** for another location or grant access through the Android folder picker. For offline reading, keep synced files available locally. Initial indexing reads PDF contents to compute SHA-256 and may trigger downloads from a cloud provider. The app never queries Zotero or copies the library into its own storage.

The reader checks linked folders every five minutes while open. You can also rescan manually. It skips unchanged files by path or URI, size and modification time and extracts text on first open. Unlinking stops scans and keeps library entries. Keep the originals accessible. Status and category changes stay in Research Reader. Select several category chips to require all of them.

**Invert PDF Page** defaults on for AMOLED and off for Pure White. Each mode remembers your choice. The highlight stays in the active accent color.

## Paper-aware reading

Open **Reading mode** (headphones) on a tablet or desktop. Use **Reanalyze paper offline** for older imports after checking the warning about saved corrections. Toggle order numbers on the PDF, then edit the current page to move blocks within a section or exclude them. Settings offers separate controls for figure captions, table captions and equation handling. Saved equation preferences carry over. Select **Explain** to hear short rule-based explanations. Unknown formulas get a pointer to the paper.

The built-in parser looks for local gutters around spanning material. Check the order on unusual layouts and scanned pages. Table ranges require a clearly separated header and consistent numeric cells. Always consult the original before relying on extracted numbers.

Download a native voice while online. The web companion caches its shell after the first successful online load. Expand the player for reading order and filters. For offline playback, turn off clear-on-close, prepare the full audio online, keep the original PDF, then reopen it in the same browser profile with the same voice and speed. Browser storage can be evicted.

## Key Features

- **Pure White (`#FFFFFF`) Default + True Black AMOLED (`#000000`) + 10 Palettes from `siwakotiutsav.com.np`**
  - **Pure White (`#FFFFFF`)** default light mode for crisp academic reading clarity, plus **True Black AMOLED (`#000000`)** dark mode so OLED displays turn black pixels completely off.
  - All **10 curated palettes** from [siwakotiutsav.com.np](https://siwakotiutsav.com.np) (**Prism** [default], **Classic**, **Imperial**, **Nebula**, **Forest**, **Ember**, **Arctic**, **Amber**, **Aurora**, **Sakura**) shared between native apps and `/web`, driving both UI chrome and translucent PDF reading highlights.
- **Smart preparation**
  - Opening a paper starts a limited speech reserve without autoplay. The PDF stays interactive. Listen can start early at 15 seconds of contiguous audio, at the end of a short queue, or when the 20-second preparation budget expires. The first audio still requires a working voice. Use Play now to skip the reserve wait.
  - During playback the target is 25, 40 or 60 seconds, capped at 32 upcoming segments. Faster synthesis needs a smaller reserve. Pausing stops new lookahead. Explicit jumps skip the preparation window.
  - Disable Smart preparation for the original three-segment streaming policy. Download Full Audio for Offline remains available when sustained synthesis is too slow.
  - Native smart mode gives speech priority. Optional AI can refine distant segments when enough audio is ready. The original PDF and display text remain intact. No AI model is required.
- **Multi-Column 2-Pass XY-Cut + Page-1 Tall-Box Gate (Native + `/web` + Optional Desktop PyMuPDF 2.0 GNN)**
  - Enforces an explicit **Page-1 Tall-Box Gate** keeping Title & multi-column author/affiliation grids strictly row-major so the **First Author** is never scrambled behind later columns/rows.
  - Splits pages via **2-Pass XY-Cut** around spanning Figures, Tables, and Abstracts with bottom footnote isolation, reading each true column completely top-to-bottom across pages with synchronized bounding-box highlighting.
  - Optional Desktop **Advanced Layout Engine** toggle in Settings supports locally installed **PyMuPDF 2.0** (`pymupdf.layout` GNN / `pymupdf4llm` via `scripts/pymupdf_layout_extractor.py`) and **Marker** / **MinerU** for heavy scanned PDFs and complex tables.
- **Always-On Academic Paper Sanitizer (Zero Raw Clutter)**
  - Enforces mandatory Chunk 0 strictly as **`"<Title>. By <First Author> et al."`** (omitting `"et al."` for single-author papers) and hard-drops co-authors, affiliations, emails, ORCIDs, DOIs, received/accepted dates, arXiv stamps, copyrights, and keywords.
  - Rejoins hyphenated line breaks (`trans-\nformer` → `transformer`) and soft line wraps; strips bracketed citations (`[1]`, `[2–5]`), superscript citations (`¹²`), author-year citations (`(Smith et al., 2020)`), headers/footers, page numbers, raw table cells, and `References` / `Acknowledgments` / `Funding` / `Appendix` by default (toggleable); expands `Fig.` → `Figure`, `Eq.` → `Equation`, `Sec.` → `Section`, `vs.` → `versus`.
- **Downloadable On-Device Narration AI + Local-Only HF Token + Explicit AI Status Badge**
  - Shown right beside Kokoro (`af_heart`) Voice Setup in both the **First-Run Setup Wizard** and **Settings → Narration AI**, running asynchronously **ahead of Kokoro** in the background full-paper bake queue so Chunk 0 is never delayed:
    1. **Gemma 3 1B IT (LiteRT-LM, ~555 MB, gated):** Uses a private, local-only **Hugging Face Token (`hf_...`)** stored securely on-device (Android KeyStore AES-256-GCM / OS local storage — never hardcoded or committed to GitHub), running on Pixel 10 Pro, Samsung Galaxy Tab S10 FE, and any Android device without needing AICore.
    2. **Qwen2.5-1.5B-Instruct-GGUF (Apache-2.0, ~0.92 GB, ungated — ZERO token needed):** Direct download of `qwen2.5-1.5b-instruct-q4_k_m.gguf` running locally on background threads via **`llama.cpp` (`llamadart`)** across Android and Desktop.
  - **Optional Platform Upgrades:** Auto-detects **Ollama** (`http://localhost:11434`, `qwen3:8b` / `qwen3:4b`) on Desktop, optional **LAN Ollama URL** over Wi-Fi on Android, and system **ML Kit GenAI (AICore / Gemini Nano)** when supported. Always falls back cleanly to the built-in Deterministic Sanitizer with an explicit **AI Status badge**.
- **100% Client-Side `/web` PWA Companion (GitHub Pages)**
  - Runs `PDF.js` column-aware extraction + `Kokoro-82M-v1.0-ONNX` (`kokoro-js` WebGPU with automatic WASM fallback in a Web Worker) strictly inside your browser—user PDFs and audio **never leave the device or touch GitHub**.
  - Caches Kokoro model weights + full-paper synthesized audio & manifests in IndexedDB, with a **"Clear PDF & audio when tab closes"** privacy toggle + manual **Clear Local Cache**.
- **Built-In GitHub Auto-Updater & Android FileProvider APK Installer**
  - Dynamic OS/extension asset matching (`.exe`/`.msi`, `.dmg`/`.pkg`, `.AppImage`/`.deb`, `.apk`), SemVer comparison, SHA-256 checksum verification, explicit HTTP/asset diagnostics, and Android `REQUEST_INSTALL_PACKAGES` + `FileProvider` APK self-installation.

---

## Installation & Setup

### Android migration from 2.3.0 and earlier

Android 2.3.0 used a debug certificate. Versions starting with 2.4.0 use a permanent release key, so Android will reject an in-place update from a different signer. Uninstalling removes app data.

1. Keep the old app installed. In Settings, open **Backup, Cache & Privacy** and choose **Export Full Library Backup (.zip)**. Save it outside app storage and copy it to a computer.
2. Check that the ZIP opens, contains library_backup.json and includes your PDFs. Ideally test a restore on another device first. **If export fails or the archive is incomplete, do not uninstall.** Older Android builds may fail at the save dialog. Keep the original app and files until you have a verified backup.
3. Only after verification, remove the old app, install the matching APK and choose **Restore Library from Backup (.zip)**. Check papers, notes and progress. Download voice models again if needed.

Release certificate SHA-256 is 376d8203b868ae65c2c05651f4caa89dbe9f8b8f4692df250b1263fa89d78d0b.

### 1. Web Companion (Zero Install — Any Browser)
Open **[https://siwakotiutsav.com.np/research-reader-by-utsav/](https://siwakotiutsav.com.np/research-reader-by-utsav/)** (installable as a PWA on Desktop, iPad, Android, or Chromebook).

### 2. Native Desktop & Android Installers

For a single installer, use GitHub Releases. To download all nine 3.2.0 files together from GitHub Packages, use [ORAS](https://oras.land/) in an empty folder. The package contains installers and checksums, so use `oras pull` to extract the files.

```sh
oras pull ghcr.io/siwakotiutsav/research-reader-by-utsav:4.1.0
sha256sum -c SHA256SUMS.txt
```

Download the latest verified release from [GitHub Releases](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest) and verify against `SHA256SUMS.txt`:

- **Windows (x64):** Run `ResearchReader-4.1.0-Windows-x64-Setup.exe`
- **Ubuntu / Debian (x64 or ARM64):**
  ```bash
  sudo apt install ./ResearchReader-4.1.0-Ubuntu-x64.deb
  # or on ARM64:
  sudo apt install ./ResearchReader-4.1.0-Ubuntu-ARM64.deb
  ```
- **macOS (Apple Silicon, macOS 14+):** Open `ResearchReader-4.1.0-macOS-AppleSilicon.dmg` and drag **Research Reader.app** to **Applications**.
- **Android (API 26+):** Sideload `ResearchReader-4.1.0-Android-arm64.apk` (Pixel 10 Pro, Samsung Galaxy Tab S10 FE & modern devices), `armeabi-v7a.apk`, or `x64.apk`.
- **Browser Extension (Chrome / Edge / Brave / Firefox):** Unzip `ResearchReader-4.1.0-Browser-Extension.zip`, open `chrome://extensions`, enable **Developer mode**, and drag the unzipped folder onto the page.

### 3. Voice & On-Device AI Setup
- **Kokoro (`af_heart`) Voice (All Native Platforms):** Click **Install Kokoro (`af_heart`)** in the Setup Wizard (~114 MB, Apache 2.0). Android uses INT8 + **XNNPACK CPU** tuned to performance cores by default (opt-in experimental NNAPI toggle in Settings, default OFF).
- **Option 1 — Gemma 3 1B IT (LiteRT-LM, Gated · Local HF Token):**
  1. Accept the Gemma 3 license at https://huggingface.co/litert-community/Gemma3-1B-IT.
  2. Create a free read-only access token at https://huggingface.co/settings/tokens.
  3. Paste your `hf_...` token into the **Local Hugging Face Token** field in the Setup Wizard or **Settings → Narration AI** (saved privately on your device only) and tap **Download Gemma 3 1B (~555 MB)**.
- **Option 2 — Qwen2.5-1.5B-Instruct-GGUF (Apache-2.0 · Zero Token Needed):**
  - Tap **Download Qwen2.5-1.5B (~0.92 GB · No Token)** in the Setup Wizard or **Settings → Narration AI**. Runs completely offline via `llama.cpp` on Android and Desktop with zero account or token required.
- **Optional Desktop Ollama (`qwen3:8b` / `qwen3:4b`) & Android AICore:** Automatically detected when present; Android Settings also includes an optional Wi-Fi LAN Ollama URL.
- **Android Release Signing (for in-place APK auto-updates):** Configure optional GitHub Secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD` so release APKs share a consistent signing certificate.

---

## Building From Source

### Native Apps (Flutter)
```bash
git clone https://github.com/siwakotiutsav/research-reader-by-utsav.git
cd research-reader-by-utsav
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

### Web Companion (`/web`)
```bash
cd web
npm install
npm test
npm run build
npm run preview
```

---

## Privacy, Security & License

- **Local-First Privacy:** Zero analytics, zero paid APIs, zero mandatory cloud accounts, zero user PDFs uploaded anywhere, and zero tokens ever committed to git. See [PRIVACY.md](PRIVACY.md) and [SECURITY.md](SECURITY.md).
- **Changelog:** See [CHANGELOG.md](CHANGELOG.md).
- **License:** Apache License 2.0 — see [LICENSE](LICENSE).
