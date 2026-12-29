# Research Reader by Utsav

**Read research. Naturally.**

**Research Reader by Utsav** is an offline-first, cross-platform academic paper reader and research library application built with Flutter, PDFium (`pdfrx`), SQLite (FTS5), Sherpa-ONNX offline neural text-to-speech (**Kokoro v1.0 `af_heart` default** & Piper VITS), and optional **free local AI via Ollama**.

> **Current Version:** `0.2.0` · [Download Latest Release](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest)

---

## Key Features

- **Non-Blocking Background Engine & Instant Voice Switching**
  - PDF layout parsing, archive extraction, Ollama AI summarization, and Sherpa-ONNX TTS synthesis all run off the main UI thread on dedicated background worker isolates with cooperative `CancellationToken` support.
  - The TTS engine loads once as a singleton in-memory pipeline—switching between Kokoro voices (`af_heart`, `af_bella`, `am_michael`, `bf_emma`, `bm_george`) takes 0 ms with zero model reload, immediately flushes stale audio buffers, and resumes cleanly from the exact current sentence.
  - Clear live status states (`Idle`, `Loading PDF`, `Downloading Voice`, `Synthesizing`, `Playing`, `Paused`, `Completed`, `Error`).
- **Kokoro-ONNX (`af_heart`) Default Voice + First-Run Setup Wizard**
  - **Kokoro v1.0 (`af_heart`)** (`kokoro-int8-multi-lang-v1_0`, ~114 MB, Apache 2.0) is the default preferred voice engine.
  - On first launch, a clean Setup Wizard checks for local Kokoro files and offers one-click installation with download progress, retry on error, and skip-for-later support.
- **Smart Research Paper Mode & Abbreviation-Safe Sentence Splitting**
  - Reads papers in natural scholarly order: **Paper Title → `<First Author> et al.` → Abstract (or First Section)** while skipping full author rosters, affiliations, emails, ORCIDs, and submission notices.
  - Splits prose cleanly into sentences without false breaks on `Fig.`, `Eq.`, `et al.`, `vs.`, `e.g.`, `i.e.`, initials, or decimal numbers.
  - Continues seamlessly through every meaningful section & subsection (including Discussion and Conclusion) and stops before References by default.
- **Layout-Aware Multi-Column Parsing & Synchronized PDF Fluency**
  - Dynamic 1D X-gutter column clustering handles symmetric and asymmetric multi-column papers, preserves cross-column and cross-page paragraph continuity, and strips running headers, footers, watermarks, page numbers, footnotes, and raw numeric table cells.
  - Clicking anywhere on a PDF page jumps accurately to that exact column and sentence without selecting random blocks across columns.
- **Two-Stage Local AI Paper-Reading Engine (Zero Paid APIs)**
  - **Stage A (Always-On Deterministic Filter):** Removes citation clutter (`[12, 14]`, `(Smith et al., 2020)`), raw table cells, and LaTeX noise; normalizes percentages, decimals, units, and Greek/math notation; highlights figure/table bounding boxes and reads clean caption summaries.
  - **Stage B (Optional Free Local AI via Ollama):** Auto-detects local Ollama (`http://127.0.0.1:11434`, recommended models: `qwen2.5:14b`, `llama3.1:8b`, `phi-4`). Generates concise spoken summaries for detected figures and tables from caption + surrounding context while highlighting their PDF bounding boxes, falling back seamlessly to Stage A when offline.
- **Built-In GitHub Auto-Updater**
  - Checks `https://api.github.com/repos/siwakotiutsav/research-reader-by-utsav/releases/latest` (both optional startup check and manual **Check for Updates** in Settings).
  - Compares semantic versions, matches your OS/architecture installer, verifies SHA-256 checksums (`SHA256SUMS.txt`), and launches the update installer.
- **Zotero-Inspired Research Library & Local SQLite (FTS5)**
  - Responsive 3-panel desktop, 2-panel tablet, and 4-tab phone layouts with nested collections, colored tags, bulk tagging, Smart Collections, notes, highlights, underlines, bookmarks, Markdown export, and portable ZIP backup & restore.

---

## Installation

### Download Prebuilt Installers
Download the latest verified release from [GitHub Releases](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest) and optionally verify against `SHA256SUMS.txt`:

- **Windows (x64):** Run `ResearchReader-0.2.0-Windows-x64-Setup.exe`
- **Ubuntu / Debian (x64 or ARM64):**
  ```bash
  sudo apt install ./ResearchReader-0.2.0-Ubuntu-x64.deb
  # or on ARM64:
  sudo apt install ./ResearchReader-0.2.0-Ubuntu-ARM64.deb
  ```
- **macOS (Apple Silicon):** Open `ResearchReader-0.2.0-macOS-AppleSilicon.dmg` and drag **Research Reader.app** to **Applications**.
- **Android:** Sideload `ResearchReader-0.2.0-Android-arm64.apk` (modern devices), `armeabi-v7a.apk`, or `x64.apk`.

### First-Run Kokoro (`af_heart`) Voice Setup
1. Launch **Research Reader by Utsav**.
2. On first run, click **Install Voice Engine** in the Kokoro Setup Wizard to download the open-license `kokoro-int8-multi-lang-v1_0` (~114 MB, Apache 2.0) offline bundle containing `af_heart` and companion voices.
3. If you skip setup, the app uses your OS's built-in offline voice and you can install Kokoro anytime via **Settings → Offline Text-to-Speech Voices → Kokoro Setup Wizard**.

### Optional Local AI Mode (Ollama — 100% Free & Local)
1. Install [Ollama](https://ollama.com) and pull a recommended lightweight local model:
   ```bash
   ollama pull llama3.1:8b
   # or: ollama pull qwen2.5:14b / ollama pull phi-4
   ```
2. Open **Settings → Local AI Smart Reading (Free · Ollama)**, click **Detect Ollama**, and toggle **Enable Local AI Smart Reading**.
3. If Ollama is stopped or not installed, Research Reader automatically falls back to Stage A deterministic filtering and caption announcements.

---

## Building From Source

```bash
git clone https://github.com/siwakotiutsav/research-reader-by-utsav.git
cd research-reader-by-utsav
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
flutter run -d windows   # or linux, macos, android
```

---

## Privacy, Security & License

- **Local-First Privacy:** Zero analytics, zero paid APIs, zero mandatory cloud accounts. See [PRIVACY.md](PRIVACY.md) and [SECURITY.md](SECURITY.md).
- **Changelog:** See [CHANGELOG.md](CHANGELOG.md).
- **License:** Apache License 2.0 — see [LICENSE](LICENSE).
