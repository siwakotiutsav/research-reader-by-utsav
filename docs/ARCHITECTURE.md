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

## From text to audio in 4.2

Native PDFium and web PDF.js provide positioned text. Local gutters and spanning blocks guide column order. Web classification uses geometric rules, including in the layout worker. No trained layout weights are required. Scanned pages without usable text need OCR. Irregular columns, mixed sidebars and split tables can still be misordered.

The planner keeps original display text and source references separate from the speech string. It checks headings, page furniture, citation patterns and back matter before applying dictionary and scientific number rules. Reading options control equations and captions. Explanations use recognizable patterns and captions supply figure descriptions. Optional table ranges require structured numeric data. There is no visual inference of plotted values. Check units, signs and confidence intervals against the PDF.

### Web

- Progressive extraction publishes partial plans while retaining the current source anchor. Long papers batch updates. The player can wait at a temporary frontier. Clause splits must preserve the normalized speech. Highlight positions are approximate within a sentence.
- Web 4.2.1 uses a single producer that checks the current read position and contiguous duration after each result. Consumption, parsing, speed changes and a 500 ms timer can wake it. The default 90 s high and 60 s low targets count playback time. Slow generation moves the refill point to 85% of the target. Inside 15 s the first missing clip has priority over speculative work. A separate reserve holds at most 256 clips with a 24 MiB budget, allowing one oversized required clip. Devices reporting at most 2 GiB use 60 s, 128 clips and 12 MiB. Battery Saver uses 6 s and up to three clips during playback. The queue in `session.js` prioritizes current speech and nearby work over distant preparation, shares pending requests and discards stale work after jumps. Count only contiguous ready clips. Divide synthesis time by spoken duration to estimate pressure on the reserve.
- The reusable memory cache keeps up to 32 WAV clips or 32 MiB in memory. At 1× use AudioContext time to schedule up to three decoded clips. The HTML audio path handles pitch-preserving speed changes and fallback. Boundary timing there depends on browser dispatch.
- In persistent mode, IndexedDB stores reusable speech and paper mappings asynchronously. Speech identity includes normalized text, model, voice, synthesis rate and format. Playback rate is independent. Parsed plans use the full document digest and settings signature. Existing short document IDs still support saved positions. The service worker caches app resources including the inference runtime. Model storage is separate. Site quotas and eviction apply.

### Native

- The controller can start Smart preparation from the saved position and reconcile the preview with a longer plan. It shares pending synthesis, bounds opening work to about 16 seconds or eight clips, and can preload a standby player. The next player resumes on completion, with ordinary playback available if preload fails. OS speech uses its own lifecycle.
- The file cache uses SHA-256 speech identity including voice, model, format, speed and pause settings. It validates PCM before reuse, stages writes through temporary files and serializes metadata updates. Paper manifests and SQLite retain mappings and progress. Native synthesis speed changes may require new audio. Full preparation uses the existing worker pool.

See [voice selection](SPEECH_MODELS.md) and [test results](4.2-performance.md).
