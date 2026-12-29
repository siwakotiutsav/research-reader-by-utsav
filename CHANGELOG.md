# Changelog

All notable changes to **Research Reader by Utsav** are documented here.

## [0.2.0] - 2026-12-29

### Added
- **Background Isolate Worker & Cooperative Cancellation:** Moved PDF geometric parsing, archive extraction, Ollama AI calls, and Sherpa-ONNX neural TTS synthesis off the UI thread (`TtsWorkerIsolate`, `CancellationToken`) with full status indicators (`Idle`, `Loading PDF`, `Downloading Voice`, `Synthesizing`, `Playing`, `Paused`, `Completed`, `Error`).
- **Kokoro-ONNX (`af_heart`) Default Voice & First-Run Setup Wizard:** Switched default voice to Kokoro v1.0 (`af_heart`, `sid=3` in `kokoro-int8-multi-lang-v1_0`) with automatic startup setup dialog, download progress bar, error/retry, and skip option. Singleton in-memory model cache enables instant zero-reload voice switching across all Kokoro speakers.
- **Smart Research Paper Mode & Abbreviation-Safe Sentence Splitter:** Reads **Paper Title → `<First Author> et al.` → Abstract (or First Section)** while skipping affiliations, emails, and ORCIDs. Added `SentenceSplitter` handling `Fig.`, `Eq.`, `et al.`, `vs.`, `e.g.`, `i.e.`, initials, and decimals cleanly.
- **Upgraded Multi-Column Sorting & Column-Aware Tap-to-Read:** Dynamic 1D X-gutter column detection, watermark & raw table cell filtering, cross-page paragraph continuity, and accurate PDF tap-to-read bounding-box hit testing.
- **Two-Stage Free Local AI Engine (Stage A + Optional Ollama Stage B):** Always-on deterministic Stage A filter (Greek/math phrasing, figure/table detection & bounding-box highlights) plus optional free local Ollama integration (`qwen2.5:14b`, `llama3.1:8b`, `phi-4`) for figure/table summarization with automatic Stage A fallback.
- **Built-In GitHub Auto-Updater:** Checks `releases/latest` on startup or manually in Settings, compares SemVer tags, downloads matching OS/arch installers, verifies SHA-256 checksums (`SHA256SUMS.txt`), and launches platform installers.

## [0.1.0-beta.1] - 2026-12-29

### Added
- Initial public beta release with Zotero-inspired responsive library, PDFium viewer, scientific document parser, citation filtering, Sherpa-ONNX offline TTS, SQLite FTS5 search, notes/annotations/bookmarks, Markdown export, ZIP backup & restore, and cross-platform CI/CD packaging.
