# Changelog

All notable changes to **Research Reader by Utsav** are documented here.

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
