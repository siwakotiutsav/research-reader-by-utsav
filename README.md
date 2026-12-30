# Research Reader by Utsav

**Read research. Naturally.**

**Research Reader by Utsav** is an offline-first, cross-platform academic paper reader and research library featuring native Desktop & Android apps (Flutter + PDFium + SQLite FTS5 + Sherpa-ONNX **Kokoro v1.0 `af_heart`** + **LiteRT-LM** & **`llama.cpp`** on-device AI) AND a **100% client-side PWA Web Companion** (`/web`, deployed via GitHub Pages).

> **Current Version:** `2.4.0` · [Download Native Installers](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest) · [Open Web Companion (GitHub Pages)](https://siwakotiutsav.com.np/research-reader-by-utsav/)

---

## Key Features

- **Pure White (`#FFFFFF`) Default + True Black AMOLED (`#000000`) + 10 Palettes from `siwakotiutsav.com.np`**
  - **Pure White (`#FFFFFF`)** default light mode for crisp academic reading clarity, plus **True Black AMOLED (`#000000`)** dark mode so OLED displays turn black pixels completely off.
  - All **10 curated palettes** from [siwakotiutsav.com.np](https://siwakotiutsav.com.np) (**Prism** [default], **Classic**, **Imperial**, **Nebula**, **Forest**, **Ember**, **Arctic**, **Amber**, **Aurora**, **Sakura**) shared between native apps and `/web`, driving both UI chrome and translucent PDF reading highlights.
- **Instant Just-In-Time (JIT) Streaming + 3-Chunk Lookahead Buffer & Lazy Cache**
  - Immediately on app launch (Desktop, Android, & `/web`), pre-warms **Kokoro-ONNX (`af_heart`)** + `voices.bin` with a **silent 1-word warmup synthesis** so ONNX Runtime / XNNPACK / WebGPU / WASM kernels compile before any PDF is imported (`Warming Engine...` → `Engine Ready (Offline)`).
  - **Zero Upfront TTS Blocker on Import:** Importing a PDF renders Page 1 immediately, sanitizes Page 1 in milliseconds, and extracts remaining pages' text + bounding boxes cleanly in the background — without saturating CPU or battery with upfront whole-paper synthesis.
  - **JIT Streaming + 3-Chunk Lookahead (`[N+1, N+2, N+3]`):** Clicking **Listen** or tapping any sentence immediately synthesizes **only that single chunk** on Priority 0 (~1s startup), while a quiet single background worker pre-synthesizes only the next 3 chunks (`JIT Buffer · 3/3 ahead`) for gapless transitions and pauses once full. Jumping or switching voices cancels stale lookahead instantly without reloading Kokoro.
  - **Lazy Background Cache + Opt-In Offline Download:** Every listened chunk is lazily saved to local cache (`appCacheDir/papers/<pdf_sha256>/<voice_id>/manifest.json` on Native; IndexedDB honoring Clear-on-Close on `/web`) so re-reading already-listened sections plays with zero synthesis. An optional **"Download Full Audio for Offline"** toggle (OFF by default) lets users pre-bake a full paper for flights or travel.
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

The previous Android build used a debug certificate. Version 2.4.0 uses a permanent release key, so Android will reject an in-place update from a different signer. Uninstalling removes app data.

1. Keep the old app installed. In Settings, open **Backup, Cache & Privacy** and choose **Export Full Library Backup (.zip)**. Save it outside app storage and copy it to a computer.
2. Check that the ZIP opens, contains library_backup.json and includes your PDFs. Ideally test a restore on another device first. **If export fails or the archive is incomplete, do not uninstall.** Older Android builds may fail at the save dialog. Keep the original app and files until you have a verified backup.
3. Only after verification, remove the old app, install the matching APK and choose **Restore Library from Backup (.zip)**. Check papers, notes and progress. Download voice models again if needed.

Release certificate SHA-256 is 376d8203b868ae65c2c05651f4caa89dbe9f8b8f4692df250b1263fa89d78d0b.

### 1. Web Companion (Zero Install — Any Browser)
Open **[https://siwakotiutsav.com.np/research-reader-by-utsav/](https://siwakotiutsav.com.np/research-reader-by-utsav/)** (installable as a PWA on Desktop, iPad, Android, or Chromebook).

### 2. Native Desktop & Android Installers
Download the latest verified release from [GitHub Releases](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest) and verify against `SHA256SUMS.txt`:

- **Windows (x64):** Run `ResearchReader-2.4.0-Windows-x64-Setup.exe`
- **Ubuntu / Debian (x64 or ARM64):**
  ```bash
  sudo apt install ./ResearchReader-2.4.0-Ubuntu-x64.deb
  # or on ARM64:
  sudo apt install ./ResearchReader-2.4.0-Ubuntu-ARM64.deb
  ```
- **macOS (Apple Silicon, macOS 14+):** Open `ResearchReader-2.4.0-macOS-AppleSilicon.dmg` and drag **Research Reader.app** to **Applications**.
- **Android (API 26+):** Sideload `ResearchReader-2.4.0-Android-arm64.apk` (Pixel 10 Pro, Samsung Galaxy Tab S10 FE & modern devices), `armeabi-v7a.apk`, or `x64.apk`.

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
