# Research Reader by Utsav

**Read research. Naturally.**

**Research Reader by Utsav** is an offline-first, cross-platform academic paper reader and research library application built with Flutter, PDFium (`pdfrx`), SQLite (FTS5), Sherpa-ONNX offline neural text-to-speech (**Kokoro v1.0 `af_heart` default** & Piper VITS), and platform-native local Smart Narration AI (**Desktop Ollama `qwen3:8b`/`qwen3:4b`** + **Android Google ML Kit GenAI / System AICore Gemini Nano**).

> **Current Version:** `1.0.0` · [Download Latest Release](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest)

---

## Key Features

- **Platform-Aware First-Run Setup Wizard**
  - **Voice Engine (All Platforms):** Checks and installs **Kokoro-ONNX (`af_heart`)** (`kokoro-int8-multi-lang-v1_0`, ~114 MB, Apache 2.0) with live download progress, retry, and Skip.
  - **Android INT8 + XNNPACK Acceleration:** Runs INT8-quantized Kokoro via the **XNNPACK Execution Provider** tuned to CPU performance cores by default; includes an opt-in experimental NNAPI/GPU toggle in Settings (default OFF).
  - **Desktop Smart Narration AI:** Auto-detects local **Ollama** (`http://localhost:11434`) and offers one-click model pulling for **`qwen3:8b`** (~5.2 GB, recommended) or **`qwen3:4b`** (~2.5 GB, lightweight).
  - **Android On-Device AI (Pixel 10 Pro / Tensor G5 & Supported Devices):** Uses **Google ML Kit GenAI APIs** (Summarization & Rewriting backed by system **AICore / Gemini Nano**) with zero LLM weights bundled in the APK, plus an optional Wi-Fi LAN Ollama URL in Settings.
- **Always-On Academic Paper Sanitizer (Zero Raw Clutter)**
  - Enforces mandatory Chunk 0 strictly as **`"<Title>. By <First Author> et al."`** (omitting `"et al."` for single-author papers) and hard-drops extra authors, affiliations, universities, emails, ORCIDs, DOIs, arXiv stamps, dates, copyrights, and keywords before the Abstract / Introduction.
  - Strips bracketed numeric citations (`[1]`, `[2, 4]`, `[3–7]`), superscript citations (`¹²`), author-year citations (`(Smith et al., 2020)`), hyphenated line breaks (`algo-\nrithm` → `algorithm`), running headers/footers, page numbers, watermarks, raw table cells, References/Bibliography, and (by default, toggleable) Acknowledgments, Funding, Conflict of Interest, and Appendix sections.
  - Preserves scientific percentages, decimals, units, and Greek/math phrasing while expanding abbreviations (`Fig.` → `Figure`, `Eq.` → `Equation`) and splitting sentences without false breaks.
- **Per-Chunk `SmartNarrationProvider` Pipeline**
  - Processes one logical paragraph or figure/table caption at a time (never the whole PDF at once), highlighting figure/table bounding boxes in the PDF viewer and speaking concise 1–2 sentence summaries.
  - Strict platform fallback chain:
    - **Desktop:** `Ollama (qwen3:8b / qwen3:4b)` → `Deterministic Sanitizer`
    - **Android:** `ML Kit GenAI (AICore / Gemini Nano)` → `Optional LAN Ollama` → `Deterministic Sanitizer`
- **Zero-Lag Import, 3-Chunk Ring Buffer & Instant Voice Switching**
  - All PDF parsing, sanitizing, AI narration, and Kokoro synthesis run on dedicated background workers with cooperative `CancellationToken` support.
  - Extracts Page 1 immediately on import so Chunk 0 & Chunk 1 start synthesizing right away while background workers parse remaining pages and prefetch chunks `N+1`, `N+2`, and `N+3` into a ring buffer.
  - Singleton in-memory Kokoro worker switches voices instantaneously with 0 model reloads, immediately flushing stale audio buffers and resuming from the exact current sentence.
  - Live status states: `Idle`, `Loading PDF`, `Downloading Voice`, `Synthesizing`, `Playing`, `Paused`, `AI Ready`, `Completed`, `Error`.
- **Built-In GitHub Auto-Updater & Zotero-Inspired Library**
  - Startup and manual checks against GitHub Releases with SemVer comparison, SHA-256 checksum verification (`SHA256SUMS.txt`), and OS installer launch.
  - Responsive 3-panel desktop, 2-panel tablet, and 4-tab phone layouts with nested collections, colored tags, Smart Collections, FTS5 search, notes, highlights, underlines, bookmarks, Markdown export, and ZIP backup/restore.

---

## Installation

### Download Prebuilt Installers
Download the latest verified release from [GitHub Releases](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest) and verify against `SHA256SUMS.txt`:

- **Windows (x64):** Run `ResearchReader-1.0.0-Windows-x64-Setup.exe`
- **Ubuntu / Debian (x64 or ARM64):**
  ```bash
  sudo apt install ./ResearchReader-1.0.0-Ubuntu-x64.deb
  # or on ARM64:
  sudo apt install ./ResearchReader-1.0.0-Ubuntu-ARM64.deb
  ```
- **macOS (Apple Silicon):** Open `ResearchReader-1.0.0-macOS-AppleSilicon.dmg` and drag **Research Reader.app** to **Applications**.
- **Android (API 26+):** Sideload `ResearchReader-1.0.0-Android-arm64.apk` (modern devices), `armeabi-v7a.apk`, or `x64.apk`.

### First-Run Setup

#### 1. Kokoro (`af_heart`) Offline Voice Engine (All Platforms)
1. Launch **Research Reader by Utsav**.
2. Click **Install Kokoro (`af_heart`)** in the Welcome Setup Wizard to download `kokoro-int8-multi-lang-v1_0` (~114 MB, Apache 2.0).
3. If skipped, you can install Kokoro anytime in **Settings → Offline Text-to-Speech Voices → Setup Wizard**.

#### 2. Desktop Smart Narration AI (Ollama + Qwen3)
1. Install [Ollama](https://ollama.com/download) and start it (`http://localhost:11434`).
2. Pull a recommended Qwen3 model directly inside the app's Setup Wizard / Settings, or via CLI:
   ```bash
   ollama pull qwen3:8b    # Recommended (~5.2 GB)
   # or lightweight:
   ollama pull qwen3:4b    # Lightweight (~2.5 GB)
   ```
3. If Ollama is offline, Research Reader falls back seamlessly to the always-on Deterministic Sanitizer.

#### 3. Android On-Device Smart Narration (Google ML Kit GenAI / AICore)
- On supported devices (e.g., Pixel 10 Pro / Tensor G5 with system AICore), open the Setup Wizard or **Settings → Smart Narration AI (Android)** to check AICore status and download the lightweight on-device Gemini Nano adapter if needed.
- Optionally configure a **Wi-Fi LAN Ollama URL** (e.g., `http://192.168.1.50:11434`) in Settings to connect your Android device to a desktop running Ollama.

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

- **Local-First Privacy:** Zero analytics, zero paid APIs, zero mandatory cloud accounts, and zero bundled LLM weights in the Android APK. See [PRIVACY.md](PRIVACY.md) and [SECURITY.md](SECURITY.md).
- **Changelog:** See [CHANGELOG.md](CHANGELOG.md).
- **License:** Apache License 2.0 — see [LICENSE](LICENSE).
