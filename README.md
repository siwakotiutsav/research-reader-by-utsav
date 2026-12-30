# Research Reader by Utsav

**Read research. Naturally.**

**Research Reader by Utsav** is an offline-first, cross-platform academic paper reader and research library featuring native Desktop & Android apps (Flutter + PDFium + SQLite FTS5 + Sherpa-ONNX **Kokoro v1.0 `af_heart`** + **LiteRT-LM** & **`llama.cpp`** on-device AI) AND a **100% client-side PWA Web Companion** (`/web`, deployed via GitHub Pages).

> **Current Version:** `2.1.0` · [Download Native Installers](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest) · [Open Web Companion (GitHub Pages)](https://siwakotiutsav.com.np/research-reader-by-utsav/)

---

## Key Features

- **Pure White (`#FFFFFF`) Default + True Black AMOLED (`#000000`) + 10 Palettes from `siwakotiutsav.com.np`**
  - **Pure White (`#FFFFFF`)** default light mode for crisp academic reading clarity, plus **True Black AMOLED (`#000000`)** dark mode so OLED displays turn black pixels completely off.
  - All **10 curated palettes** from [siwakotiutsav.com.np](https://siwakotiutsav.com.np) (**Prism** [default], **Classic**, **Imperial**, **Nebula**, **Forest**, **Ember**, **Arctic**, **Amber**, **Aurora**, **Sakura**) shared between native apps and `/web`, driving both UI chrome and translucent PDF reading highlights.
- **Visual PDF Auto-Open, Live Highlighting & FULL-PAPER Persistent Background Cache**
  - Immediately opens imported PDFs in the visual PDF viewer and synthesizes Chunk 0 (`"<Title>. By <First Author> et al."`) & Chunk 1 for ~1 second startup, while continuing to bake **100% of the entire paper** (never stopping early!) into persistent local cache:
    - **Native:** `appCacheDir/papers/<pdf_sha256>/<voice_id>/manifest.json` + `chunk_XXXX.wav`
    - **Web (`/web`):** Browser IndexedDB (`manifests` + `chunks` stores; never uploaded to GitHub)
  - Real-time progress badge: `"Preparing full paper: X/Y chunks (Z%)"` → `"Full Paper Cached · Ready Offline"`.
  - Pressing **Listen** plays directly from cached audio with zero synthesis wait; jumping to an uncached chunk prioritizes it immediately and resumes baking; reopening any previously baked PDF loads the full cached narration instantaneously.
  - Preserves exact per-sentence and figure/table `(page_index, x0, y0, x1, y1)` bounding boxes with smooth auto-scroll and tap-to-read.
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

### 1. Web Companion (Zero Install — Any Browser)
Open **[https://siwakotiutsav.com.np/research-reader-by-utsav/](https://siwakotiutsav.com.np/research-reader-by-utsav/)** (installable as a PWA on Desktop, iPad, Android, or Chromebook).

### 2. Native Desktop & Android Installers
Download the latest verified release from [GitHub Releases](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest) and verify against `SHA256SUMS.txt`:

- **Windows (x64):** Run `ResearchReader-2.1.0-Windows-x64-Setup.exe`
- **Ubuntu / Debian (x64 or ARM64):**
  ```bash
  sudo apt install ./ResearchReader-2.1.0-Ubuntu-x64.deb
  # or on ARM64:
  sudo apt install ./ResearchReader-2.1.0-Ubuntu-ARM64.deb
  ```
- **macOS (Apple Silicon, macOS 14+):** Open `ResearchReader-2.1.0-macOS-AppleSilicon.dmg` and drag **Research Reader.app** to **Applications**.
- **Android (API 26+):** Sideload `ResearchReader-2.1.0-Android-arm64.apk` (Pixel 10 Pro, Samsung Galaxy Tab S10 FE & modern devices), `armeabi-v7a.apk`, or `x64.apk`.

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
