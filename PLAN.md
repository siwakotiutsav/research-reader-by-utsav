# Research Reader delivery plan
Each numbered commit records its verification below. Partial milestones remain open until the acceptance checks in README pass.

1. Scaffold Flutter native runners, identity, system themes and dependency injection. Check analyzer and launch.
2. Version SQLite schema, store documents and labels, implement search and snapshots. Exercise reopen, migrations and restore.
3. Stream file hashes, manage copies and external paths, integrate PDFium and pickers. Test a generated PDF and duplicates.
4. Segment page geometry into columns, paragraphs and sections. Check reading order, abstract and end matter.
5. Normalize speech independently of stored text. Test ambiguous citations, quantities and math modes.
6. Integrate local voices and audio generation. Test offline synthesis and caching.
7. Queue bounded chunks and persist position. Exercise interruption and navigation.
8. Connect metadata, marks, collection management, full-text filtering and Markdown export. Check round trips.
9. Adapt workspace, reader and playback to compact widths. Check phone, tablet and desktop.
10. Run regression tests and inspect accessibility, visual output and failure paths.
11. Package native builds, check contents and checksums, configure matrix CI for remaining targets.
12. Review licenses, privacy and tracked files. Verify authenticated destination before public push. Gate releases on device acceptance.

## Evidence
- 01 Scaffold native runners and test dark theme
- 02 Test SQLite migration, FTS, labels and verified snapshots
- 03 Validate PDFium rendering, duplicate detection and byte-preserving import
- 04 Check geometric column order, title, abstract, Discussion and references against PDFium
- 05 Test citation, equation, quantity and pronunciation rules
- 06 Synthesize eSpeak WAV and test cache and ffplay on virtual output
- 07 Exercise playback cancellation, resume and bounded chunks
- 08 Test nested filters, metadata, membership, notes and Markdown export
- 09 Connect responsive workspace, reader, speech and branding at three tested widths
- 10 Pass twelve tests and analysis, migrate progress and guard scientific measurements
- 11 Build Linux x64 DEB and AppImage, smoke test via Xvfb and configure review-only CI
- Native integration subsequently passed on Linux x64. The Linux release was rebuilt in isolation and both final package payloads were launched.
- See docs/STATUS.md for remaining acceptance criteria. The milestone commits document increments and do not certify feature completeness.
- 12 Document validation, licensing and publication blocked by GitHub HTTP 401
- 13 Install opt-in, digest-checked Piper and Kokoro packs and verify both synthesize in Sherpa-ONNX
- 14 Test scanner fallback with an image-only fixture, add PDF line overlays and tap-to-read
- 15 Wire Android sharing, media session, interruption handling and notification controls pending SDK validation
- 16 Test ZIP backup, traversal rejection and recoverable duplicate merges with consistent FTS indexing
- 17 Track generated audio with SQLite eviction and save paused WAV offsets
- 18 Added regression coverage for geometry and title parsing, persistent visual position, label search, groups, recent imports and architecture-aware Windows speech selection.
- 19 Validated Linux x64 0.2.0 payloads. Full local suite passed 16/16 and Linux integration passed 1/1. GitHub CLI authentication still returns HTTP 401. No remote configured. Other platform jobs remain unexecuted.
