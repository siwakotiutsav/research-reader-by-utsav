# Architecture — Research Reader by Utsav

## Module Overview

```text
lib/
  main.dart                 # Minimal bootstrap (FFI SQLite + PDFium init + CLI args)
  app.dart                  # Dependency injection (MultiProvider) & Material 3 theme root
  core/                     # Domain models, constants, SHA-256 & WAV PCM16 utilities
  design_system/            # Light/Dark/High-Contrast Material 3 themes, breakpoints, branding
  storage/                  # SQLite helper, versioned migrations (v1 -> v2 FTS5), repository
  document_parser/          # PDFium 2D layout extractor, 2-column scientific parser, OCR bridge
  reading_engine/           # Citation filter, number normalizer, equation detector, pronunciation, pipeline
  speech_engine/            # Voice catalog, streaming model downloader, Sherpa-ONNX & native TTS
  audio_player/             # WAV cache manager, Android AudioService handler, NarrationController, UI
  documents/                # PDF validation, deduplicated local import, multi-key duplicate detector
  library/                  # LibraryController + responsive 3-panel/2-panel/phone Zotero UI
  collections/              # Collection, nested subcollection, smart collection & metadata dialogs
  tags/                     # Tag manager & color palette dialog
  pdf_viewer/               # Synchronized Original PDF + Clean Reading View + Outline/Notes/Marks
  notes/                    # Academic Markdown notes exporter
  settings/                 # Appearance, narration rules, offline voice manager, pronunciation, backup
  backup/                   # Portable ZIP backup & transactional restore
```

## Scientific Parsing & Narration Data Flow

1. **PDFium 2D Extraction (`PdfLayoutExtractor`)**: Loads every page via `pdfrx` (`page.loadStructuredText()`), normalizing PDF bottom-left coordinates into top-left `ExtractedTextSpan` geometry with bounding boxes and font heights.
2. **Layout & Structure Reconstruction (`ScientificDocumentParser`)**:
   - Clusters spans into horizontal lines while splitting across column gutters.
   - Detects two-column pages and orders full-width bands + left column top-to-bottom + right column top-to-bottom.
   - Estimates body font size statistically to detect title, headings, nested subsections, running headers/footers, page numbers, equations, captions, and References boundary.
3. **Narration Cleaning (`NarrationPipeline`)**:
   - Filters bibliographic citations (`CitationFilter`) conservatively while preserving grammar, inline author names, intervals, and statistical expressions.
   - Handles standalone and inline equations per user mode (`EquationDetector`).
   - Applies scientific pronunciation rules (`PronunciationDictionary`) and preserves/normalizes numbers (`ScientificNumberNormalizer`).
4. **Offline Synthesis & Caching (`NarrationController`)**:
   - Synthesizes via Sherpa-ONNX (Kokoro-82M or Piper VITS) into local cached WAV chunks (`AudioCacheManager`), prefetching upcoming paragraphs.
   - Gracefully falls back to OS native offline TTS (`NativeOfflineTtsEngine`) when no neural model is installed or when a platform architecture lacks prebuilt ONNX binaries.
   - Persists exact reading progress in SQLite (`reading_progress`) after every segment.
