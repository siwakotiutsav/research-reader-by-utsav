# Reader audit before changes

Clean main 192dc3c, 2.3.0+8, latest GitHub release v2.3.0. Local baseline branch codex/baseline-2.3.0. Earlier 2.2 added launch warmup, worker pool and two-pass layout. 2.3 defaults to three future chunks with optional full download.

Flutter uses Provider, SQLite, pdfrx, a deterministic parser and pronunciation pipeline, optional AI, native fallback and Sherpa workers. The separate Vite companion uses PDF.js, IndexedDB and a Kokoro worker. No provider benchmarks support changing acceleration. Existing CI runs format, analysis, Flutter tests and Node 22 tests/build. Release jobs package Windows x64, Apple Silicon, Linux x64/arm64 and Android with optional signing, then hash downloads. Pages is separate. No dedicated Windows ARM64 job.

Observed paths, pending hardware measurements

* ReaderScreen calls goToRectInsidePage or goToPage during playback builds. Web unconditionally scrolls highlights. Compact Flutter controls navigate paragraphs. Fixed web footer has a static reserve.
* Web awaits every canvas in extraction order and scans every stored WAV twice on reopen. The 6% join threshold can fuse adjacent columns before gutter detection. Both parsers seek a single main gutter.
* Web awaits persistence before playback and accepts stale completions after jumps. Cache indices alone do not identify revised speech. Check manifest text. Preserve existing files.
* Eight Flutter test files cover audio, parsing, AI, storage, narration, themes, updater and widgets. Four Node baseline cases cover palettes, sanitizer, layout and cache. Device scroll gestures, acoustic gaps and platform packages need independent checks.

## Reproduction

Run node web/tests/bench.mjs from the root. Values are chunk count and median parser milliseconds across ten passes after three warmups. Use the same script on the baseline. Scan is empty text, not OCR.

For browser checks use Node 22 with playwright-core and pdf-lib installed in a parent directory, and Edge installed. Build web with npm install and npm run build in web. From the repository root run node web/tests/reader-smoke.cjs. Set BASELINE_DIST to an independently built 192dc3c web/dist directory, then run node web/tests/compare.cjs. The scripts serve local bundles via intercepted routes and replace the model worker with synthetic silent WAVs. Compare first highlight, final canvas insertion and nominal canvas bytes. These do not measure full rendering or audible speech.

Open the web companion with ?readerMetrics and inspect window.readerMetrics for numeric samples. Use fresh profiles and warm profiles separately. Test real speech on the same document, voice and speed. Capture system loopback with event markers for Play, resume, jump and voice change. Measure actual silence separately from media events. Use browser Performance and Flutter DevTools in profile mode to record frame times, CPU and resident memory while scrolling and changing zoom. Repeat with one column, two columns, equations, tables, a long paper, a scan and notes. Check first interaction, each page boundary, manual scrolling and reopening offline with a saved voice. Never share recordings of private material.

Use node web/tests/paired.mjs <baseline-web-src-sanitizer.js> to alternate both parser versions in one process. Supply the original sanitizer path in an ES module package. Six warmups and twenty timed calls per version.
