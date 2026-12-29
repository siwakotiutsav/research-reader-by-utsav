# Research Reader by Utsav

**Read research. Naturally.**

**Research Reader by Utsav** is an offline-first, cross-platform academic paper reader and research library application built with Flutter, PDFium (`pdfrx`), SQLite (FTS5), and Sherpa-ONNX offline neural text-to-speech (Kokoro-82M & Piper VITS).

> **Current Version:** `0.1.0-beta.1` (Prerelease)

---

## Key Features

- **Natural Academic Audiobook Narration**
  - Reads papers in natural scholarly order: **Title (once) → Abstract → Every meaningful section & subsection (Introduction, Background, Related Work, Theory, Methods, Experimental Setup, Results, Discussion, Limitations, Future Work, Conclusion, Appendices)**, stopping cleanly before **References / Bibliography** by default.
  - Never hardcodes a fixed section list and never skips Discussion, Conclusion, or subsections.
- **Intelligent Scientific PDF Understanding**
  - Uses PDFium (`pdfrx`) 2D bounding-box extraction for true **single-column and two-column reading order** without mixing columns.
  - Detects title, authors, DOI, year, abstract, headings, nested subsections, equations, tables, figure captions, footnotes, running headers/footers, page numbers, and references.
  - Includes manual extraction error correction without modifying original PDFs.
- **Citation Filtering & Scientific Number Preservation**
  - Removes distracting `[12]`, `[12, 15, 18]`, and `(Author et al., 2021)` interruptions while keeping sentence grammar, inline author names, math intervals (`[0, 1]`), and statistical values (`p < 0.001`) intact.
  - Preserves and normalizes meaningful scientific numbers (`94.5%` → *"ninety-four point five percent"*, `128 participants`, `0.001`, `5,000 samples`, `250 Hz`).
  - Equation handling modes: **Skip (default)**, **Announce**, or **Read Simple**.
  - Built-in + user-customizable **Scientific Pronunciation Dictionary** (`EEG`, `ECG`, `MRI`, `FFT`, `GPU`, `CPU`, `CNN`, `RNN`, `DNA`, `AI`, etc.).
- **Offline Text-to-Speech & Audiobook Player**
  - Supports downloadable open-license **Sherpa-ONNX Kokoro-82M** (Apache 2.0) and **Piper VITS** (MIT) neural voices plus zero-download OS native offline TTS fallback.
  - Local WAV chunk caching, upcoming paragraph prefetching, playback speed (`0.5x–2.5x`), volume, sleep timer, section/paragraph navigation, and Android background media notifications / lock-screen controls.
- **Synchronized Original PDF + Clean Reading View**
  - Side-by-side Split View on desktop, toggleable PDF / Clean View on tablet and phone.
  - Live highlight of the active paragraph, auto-scroll, tap any paragraph to **Read From Here**, in-PDF search, zoom, bookmarks, highlights, underlines, and paragraph notes.
- **Zotero-Inspired Research Library**
  - Three-panel collapsible & resizable desktop layout, adaptive two-panel tablet layout, and bottom-nav single-panel phone layout.
  - Nested collections, subcollections, organizational groups, multi-collection membership without duplicating PDFs, drag-and-drop PDF & folder import, SHA-256 / DOI / title duplicate detection & safe merging, colored tags, bulk tagging, saved-rule Smart Collections, and SQLite FTS5 full-text search.
- **Local-First Storage, Markdown Export & Backup/Restore**
  - All data stored locally in SQLite with schema migrations.
  - Portable ZIP backup & restore (library metadata, collections, tags, notes, annotations, bookmarks, reading progress, and PDFs) plus Markdown note export.

---

## Supported Platforms

| Platform | Target Architectures | Packaging |
| --- | --- | --- |
| Windows | x64 (ARM64 documented in [Signing & Releases](docs/SIGNING_AND_RELEASES.md)) | `.exe` Installer (Inno Setup) |
| macOS | Apple Silicon (arm64) | `.dmg` Disk Image |
| Ubuntu / Linux | x64, ARM64 | `.deb` Package |
| Android | arm64-v8a, armeabi-v7a, x86_64 | `.apk` & `.aab` |

Download verified prerelease builds from [GitHub Releases](https://github.com/siwakotiutsav/research-reader-by-utsav/releases).

---

## Building From Source

### Prerequisites

- Flutter SDK `3.50+` (Dart `3.14+`)
- Platform toolchain:
  - **Windows:** Visual Studio 2022 with *Desktop development with C++*
  - **macOS:** Xcode 15+ and CocoaPods
  - **Linux (Ubuntu):** `clang cmake ninja-build pkg-config libgtk-3-dev libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev`
  - **Android:** Android SDK (API 34+), JDK 17

### Setup & Run

```bash
git clone https://github.com/siwakotiutsav/research-reader-by-utsav.git
cd research-reader-by-utsav
flutter pub get
flutter analyze
flutter test
flutter run -d windows   # or macos, linux, android
```

---

## Architecture

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the complete modular layout covering `core/`, `design_system/`, `storage/`, `document_parser/`, `reading_engine/`, `speech_engine/`, `audio_player/`, `documents/`, `library/`, `pdf_viewer/`, `notes/`, `settings/`, and `backup/`.

---

## Offline Speech Models

See [docs/SPEECH_MODELS.md](docs/SPEECH_MODELS.md) for model details, sizes, CPU performance notes, and verified open-source licenses (Kokoro-82M Apache 2.0, Piper VITS MIT).

---

## Privacy & Security

- **Local-first by default.** No mandatory cloud account, no analytics/telemetry, and private PDFs are never uploaded.
- Network access is only used when you explicitly download an open-license Sherpa-ONNX voice model from GitHub Releases.
- See [PRIVACY.md](PRIVACY.md) and [SECURITY.md](SECURITY.md).

---

## Known Limitations (`0.1.0-beta.1`)

- **Windows ARM64 native Sherpa-ONNX DLLs:** The upstream `sherpa_onnx_windows` Flutter plugin currently bundles x64 Windows DLLs (`onnxruntime.dll`, `sherpa-onnx-c-api.dll`). On Windows ARM64, the application safely falls back to the OS native offline speech synthesizer (`flutter_tts`). Native ARM64 Windows installer builds are tracked for a future update once upstream ARM64 DLLs are packaged.
- **Scanned PDFs (Image-Only):** Scanned PDFs without an embedded text layer require a local Tesseract OCR binary on desktop or manual correction; the parser never invents missing text.
- **Release Signing:** Beta prerelease installers and APKs are unsigned / debug-signed until official code-signing certificates are configured in GitHub Secrets. See [docs/SIGNING_AND_RELEASES.md](docs/SIGNING_AND_RELEASES.md).
- **Additional Formats (DOCX/EPUB/HTML/TXT/MD):** Architecture is prepared for future format extractors; `0.1.0-beta.1` focuses on reliable academic PDF support first.

---

## Contributing & License

Contributions are welcome! Please read [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

Licensed under the **Apache License 2.0** — see [LICENSE](LICENSE).
