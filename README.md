# Research Reader by Utsav

**Read research. Naturally.**

**Research Reader by Utsav** is an offline-first, cross-platform academic paper reader and research library application built with Flutter, PDFium (`pdfrx`), SQLite (FTS5), Sherpa-ONNX offline neural text-to-speech (**Kokoro v1.0 `af_heart` default** & Piper VITS), **10 curated color palettes from [siwakotiutsav.com.np](https://siwakotiutsav.com.np)** (**Prism** default), and platform-native local Smart Narration AI (**Desktop Ollama `qwen3:8b`/`qwen3:4b`** + **Android Google ML Kit GenAI / System AICore Gemini Nano**).

> **Current Version:** `1.1.0` · [Download Latest Release](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest)

---

## Key Features

- **Curated 10-Palette Theme System from `siwakotiutsav.com.np` (Prism Default)**
  - **Prism** (`#1A73E8`, `#1E8E3E`, `#F9AB00`, `#D93025`) is the default theme across the app shell, toolbar, PDF viewer chrome, setup wizard, settings, and live translucent PDF reading highlight.
  - Switch instantly from the top bar or **Settings → Appearance & Accessibility** across all **10 palettes** in Light & High-Contrast Dark modes (persisted across restarts):
    - **Prism** (Default · Multi-Tone Blue/Emerald/Amber/Coral), **Classic** (KU Blue & Crimson), **Imperial** (Royal Purple & Gold), **Nebula** (Cyan & Magenta), **Forest** (Emerald & Copper), **Ember** (Crimson & Gold), **Arctic** (Steel Blue & Ice Teal), **Amber** (Burnt Amber & Terracotta), **Aurora** (Borealis Teal & Violet), and **Sakura** (Dusty Rose & Plum).
- **Visual PDF Auto-Open & Live Per-Sentence Synchronized Highlighting**
  - Importing a PDF immediately opens the rendered visual PDF viewer (never dumps into plain text), extracts Page 1 first, and starts offline **Kokoro (`af_heart`)** narration for Chunk 0 (`"<Title>. By <First Author> et al."`) & Chunk 1 while background workers finish parsing and prefetch Chunks `N+1..N+3`.
  - **Single Source of Truth:** Preserves exact `(pageNumber, x0, y0, x1, y1)` line bounding boxes through hyphen rejoining, citation cleanup, and sentence splitting—drawing smooth translucent palette-tinted highlight overlays over each spoken sentence (or the full figure/table bounding box) with automatic scrolling across columns and pages.
  - **Click / Tap-to-Read:** Clicking or tapping any sentence on the PDF immediately cancels active audio, jumps straight to that sentence, updates the highlight, and resumes seamlessly.
- **Always-On Academic Paper Sanitizer (Zero Raw Clutter)**
  - Enforces mandatory Chunk 0 strictly as **`"<Title>. By <First Author> et al."`** (omitting `"et al."` for single-author papers) and hard-drops extra authors, affiliations, universities, emails, ORCIDs, DOIs, arXiv stamps, dates, copyrights, and keywords before the Abstract / Introduction.
  - Rejoins hyphenated line breaks (`trans-\nformer` → `transformer`) and soft line wraps; strips bracketed numeric citations (`[1]`, `[2, 4]`, `[3–7]`), superscript citations (`¹²`), author-year citations (`(Smith et al., 2020)`), running headers/footers, page numbers, watermarks, raw table cells, References/Bibliography, and (toggleable) Acknowledgments, Funding, Conflict of Interest, and Appendix sections.
  - Expands scientific abbreviations (`Fig.` → `Figure`, `Eq.` → `Equation`, `Sec.` → `Section`, `vs.` → `versus`) while preserving exact scientific numbers, units, and Greek symbols.
- **Platform-Aware First-Run Setup Wizard & Per-Chunk Smart Narration**
  - **All Platforms:** Checks and installs **Kokoro-ONNX (`af_heart`)** (`kokoro-int8-multi-lang-v1_0`, ~114 MB, Apache 2.0) with live download progress, retry, and Skip. Warm singleton model switches voices instantaneously with zero reloads.
  - **Android (Pixel 10 Pro / Tensor G5 & Supported Devices):** Runs INT8 Kokoro via **XNNPACK Execution Provider** tuned to CPU performance cores by default (opt-in experimental NNAPI/GPU toggle in Settings, default OFF). Uses **Google ML Kit GenAI APIs** (system **AICore / Gemini Nano**, zero LLM weights in APK) + optional Wi-Fi LAN Ollama URL.
  - **Desktop (Windows / macOS / Linux):** Auto-detects **Ollama** (`http://localhost:11434`) and offers one-click model pulling for **`qwen3:8b`** (~5.2 GB, recommended) or **`qwen3:4b`** (~2.5 GB, lightweight).
  - **Always-On Fallback:** Falls back silently to the deterministic academic sanitizer whenever AI is offline, busy, or skipped.
- **Built-In GitHub Auto-Updater & Zotero-Inspired Library**
  - Startup and manual checks against GitHub Releases with SemVer comparison, SHA-256 checksum verification (`SHA256SUMS.txt`), and OS installer launch.
  - Responsive 3-panel desktop, 2-panel tablet, and 4-tab phone layouts with nested collections, colored tags, Smart Collections, FTS5 search, notes, highlights, underlines, bookmarks, Markdown export, and ZIP backup/restore.

---

## Installation

### Download Prebuilt Installers
Download the latest verified release from [GitHub Releases](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest) and verify against `SHA256SUMS.txt`:

- **Windows (x64):** Run `ResearchReader-1.1.0-Windows-x64-Setup.exe`
- **Ubuntu / Debian (x64 or ARM64):**
  ```bash
  sudo apt install ./ResearchReader-1.1.0-Ubuntu-x64.deb
  # or on ARM64:
  sudo apt install ./ResearchReader-1.1.0-Ubuntu-ARM64.deb
  ```
- **macOS (Apple Silicon):** Open `ResearchReader-1.1.0-macOS-AppleSilicon.dmg` and drag **Research Reader.app** to **Applications**.
- **Android (API 26+):** Sideload `ResearchReader-1.1.0-Android-arm64.apk` (modern devices), `armeabi-v7a.apk`, or `x64.apk`.

### Setup Guide

#### 1. Kokoro (`af_heart`) Offline Voice Engine (All Platforms)
1. Launch **Research Reader by Utsav**.
2. Click **Install Kokoro (`af_heart`)** in the Welcome Setup Wizard to download `kokoro-int8-multi-lang-v1_0` (~114 MB, Apache 2.0).
3. If skipped, install anytime via **Settings → Offline Text-to-Speech Voices → Setup Wizard**.

#### 2. Theme & Color Palettes (`siwakotiutsav.com.np`)
- **Prism** is active out of the box. Click the palette pill in the top bar (or open **Settings → Appearance & Accessibility**) to switch between **Prism, Classic, Imperial, Nebula, Forest, Ember, Arctic, Amber, Aurora, and Sakura** and Light / Dark / System mode.

#### 3. Desktop Smart Narration AI (Ollama + Qwen3)
1. Install [Ollama](https://ollama.com/download) (`http://localhost:11434`).
2. Pull `qwen3:8b` (recommended) or `qwen3:4b` (lightweight) directly in the Setup Wizard / Settings or via CLI:
   ```bash
   ollama pull qwen3:8b    # Recommended (~5.2 GB)
   ollama pull qwen3:4b    # Lightweight (~2.5 GB)
   ```

#### 4. Android On-Device Smart Narration (Google ML Kit GenAI / AICore)
- On supported devices (e.g., Pixel 10 Pro / Tensor G5), open the Setup Wizard or **Settings → Smart Narration AI (Android)** to check AICore status and enable Gemini Nano without bundling LLM weights in the APK.
- Optionally enter a **Wi-Fi LAN Ollama URL** (e.g., `http://192.168.1.50:11434`) in Settings.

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
