# Research Reader by Utsav

**Read research. Naturally.**

**Research Reader by Utsav** is an offline-first, cross-platform academic paper reader and research library featuring native Desktop & Android apps (Flutter + PDFium + SQLite FTS5 + Sherpa-ONNX **Kokoro v1.0 `af_heart`**) AND a **100% client-side PWA Web Companion** (`/web`, deployable to GitHub Pages).

> **Current Version:** `2.0.0` · [Download Native Installers](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest) · [Open Web Companion (GitHub Pages)](https://siwakotiutsav.github.io/research-reader-by-utsav/)

---

## Key Features

- **Pure White (`#FFFFFF`) Default + True Black AMOLED (`#000000`) + 10 Palettes from `siwakotiutsav.com.np`**
  - **Pure White (`#FFFFFF`)** light default for crisp academic reading clarity, plus **True Black AMOLED (`#000000`)** dark mode so OLED screens turn black pixels completely off.
  - All **10 curated palettes** from [siwakotiutsav.com.np](https://siwakotiutsav.com.np) (**Prism** [default], **Classic**, **Imperial**, **Nebula**, **Forest**, **Ember**, **Arctic**, **Amber**, **Aurora**, **Sakura**) shared between the native apps and `/web` companion, styling the UI chrome and translucent PDF reading highlight overlay.
- **Visual PDF Auto-Open, Live Synchronized Highlighting & Background "Pre-Bake" Cache**
  - Immediately opens imported PDFs in the visual PDF viewer and launches a non-blocking **background pre-phrasing & Kokoro (`af_heart`) pre-synthesis cache** (even before pressing Listen), displaying `"Ready to listen · XX% cached"` → `"Listen Ready"`.
  - Pressing **Listen** starts immediately from cached audio with zero synthesis wait; clicking or tapping any sentence jumps playback + translucent bounding-box highlight immediately with smooth auto-scrolling across columns and pages.
- **Always-On Academic Paper Sanitizer (Zero Raw Clutter)**
  - Enforces mandatory Chunk 0 strictly as **`"<Title>. By <First Author> et al."`** (omitting `"et al."` for single-author papers) and hard-drops co-authors, affiliations, emails, ORCIDs, DOIs, received/accepted dates, arXiv stamps, copyrights, and keywords.
  - Rejoins hyphenated line breaks (`trans-\nformer` → `transformer`) and soft line wraps; strips bracketed citations (`[1]`, `[2–5]`), superscript citations (`¹²`), author-year citations (`(Smith et al., 2020)`), headers/footers, page numbers, raw table cells, and `References` / `Acknowledgments` / `Funding` / `Appendix` by default (toggleable); expands `Fig.` → `Figure`, `Eq.` → `Equation`, `Sec.` → `Section`, `vs.` → `versus`.
- **Cross-Platform Smart Narration AI + Explicit AI Status Badge**
  - **Desktop (Windows / macOS / Linux):** Auto-detects **Ollama** (`http://localhost:11434`) with **`qwen3:8b`** (recommended) or **`qwen3:4b`** (lightweight).
  - **Android Flagship (Pixel 10 Pro / AICore):** Uses **Google ML Kit GenAI (`Summarization` / `Rewriting`)** backed by system **AICore / Gemini Nano** (zero LLM weights in APK).
  - **Android Non-AICore (Samsung Galaxy Tab S10 FE & others):** Integrates **Google AI Edge LiteRT-LM** (`Gemma3-1B-IT` quantized `.litertlm`, ~555 MB) downloaded on-demand into `context.filesDir` (or imported locally) with GPU / XNNPACK CPU auto-detection + optional Wi-Fi LAN Ollama URL.
  - **Always-On Fallback & Diagnostics:** Displays an explicit **AI Status badge** in Settings and silently falls back to the deterministic academic sanitizer whenever AI is unavailable, busy, or offline.
- **100% Client-Side `/web` PWA Companion (GitHub Pages)**
  - Runs `PDF.js` column-aware extraction + `Kokoro-82M-v1.0-ONNX` (`kokoro-js` WebGPU with automatic WASM fallback in a Web Worker) strictly inside your browser—user PDFs and audio **never leave the device or touch GitHub**.
  - Caches the Kokoro model in Cache API, pre-bakes uploaded PDF chunks for instant Listen, and includes **"Clear PDF & audio when tab closes (Ephemeral Mode)"** (default ON) + manual **Clear Local Cache**.
- **Built-In GitHub Auto-Updater & Android APK Installer**
  - Dynamic OS/extension asset matching (`.exe`/`.msi`, `.dmg`/`.pkg`, `.AppImage`/`.deb`, `.apk`), SemVer comparison, SHA-256 verification, explicit HTTP/asset diagnostics, and Android `REQUEST_INSTALL_PACKAGES` + `FileProvider` APK self-installer.

---

## Installation & Setup

### 1. Web Companion (Zero Install — Any Browser)
Open **[https://siwakotiutsav.github.io/research-reader-by-utsav/](https://siwakotiutsav.github.io/research-reader-by-utsav/)** (installable as a PWA on Desktop, iPad, Android, or Chromebook).

### 2. Native Desktop & Android Installers
Download the latest verified release from [GitHub Releases](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest) and verify against `SHA256SUMS.txt`:

- **Windows (x64):** Run `ResearchReader-2.0.0-Windows-x64-Setup.exe`
- **Ubuntu / Debian (x64 or ARM64):**
  ```bash
  sudo apt install ./ResearchReader-2.0.0-Ubuntu-x64.deb
  # or on ARM64:
  sudo apt install ./ResearchReader-2.0.0-Ubuntu-ARM64.deb
  ```
- **macOS (Apple Silicon):** Open `ResearchReader-2.0.0-macOS-AppleSilicon.dmg` and drag **Research Reader.app** to **Applications**.
- **Android (API 26+):** Sideload `ResearchReader-2.0.0-Android-arm64.apk` (Pixel 10 Pro, Samsung Galaxy Tab S10 FE & modern devices), `armeabi-v7a.apk`, or `x64.apk`.

### 3. Platform-Specific AI & Voice Setup
- **Kokoro (`af_heart`) Voice (All Native Platforms):** Click **Install Kokoro (`af_heart`)** in the first-run Setup Wizard (~114 MB, Apache 2.0). Android automatically uses INT8 + **XNNPACK CPU** tuned to performance cores (opt-in NNAPI toggle in Settings, default OFF).
- **Desktop Smart Narration (Ollama + Qwen3):** Install [Ollama](https://ollama.com/download) and pull `qwen3:8b` (`ollama pull qwen3:8b`) or `qwen3:4b` directly from the Setup Wizard / Settings.
- **Pixel 10 Pro (Android AICore / Gemini Nano):** Open the Setup Wizard or **Settings → Smart Narration AI (Android)** to check/enable system AICore (zero bundled LLM weights).
- **Samsung Galaxy Tab S10 FE (Non-AICore Android — LiteRT-LM Gemma 3 1B):** In the Setup Wizard or **Settings → Smart Narration AI (Android)**, tap **Download Gemma 3 1B (~555 MB)** (supply a free Hugging Face token after accepting the Gemma license on `litert-community/Gemma3-1B-IT`) or tap **Import `.litertlm`** to load a local quantized Gemma 3 1B file into app internal storage.
- **Android Release Signing (for seamless in-place APK auto-updates):** Configure optional GitHub Secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD` so release APKs share a consistent signing certificate.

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

- **Local-First Privacy:** Zero analytics, zero paid APIs, zero mandatory cloud accounts, zero user PDFs uploaded anywhere. See [PRIVACY.md](PRIVACY.md) and [SECURITY.md](SECURITY.md).
- **Changelog:** See [CHANGELOG.md](CHANGELOG.md).
- **License:** Apache License 2.0 — see [LICENSE](LICENSE).
