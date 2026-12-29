# Changelog

All notable changes to **Research Reader by Utsav** are documented here.

## [0.1.0-beta.1] - 2026-12-29

### Added
- **Zotero-style Research Library:** Resizable/collapsible 3-panel desktop layout, 2-panel tablet layout, and 4-tab phone layout with nested collections, organizational groups, multi-collection membership, colored tags, bulk tagging, and rule-based Smart Collections.
- **Real PDF Import & Viewer:** File picker, multi-PDF import, folder import, desktop drag-and-drop, Android `VIEW`/`SEND` intents, SHA-256/DOI/title duplicate detection & safe merge, PDFium rendering (`pdfrx`) with zoom, in-PDF search, password support, and synchronized active-narration highlight overlays.
- **Scientific Document Parser:** 2D geometric single-column and two-column reading order reconstruction, title/abstract/author/DOI/year extraction, universal section & nested subsection detection, running header/footer/page-number removal, equation/table/figure detection, and References boundary detection.
- **Natural Academic Narration Engine:** Grammar-preserving numeric and author-year citation filtering, scientific number preservation & speech normalization, three equation handling modes (Skip / Announce / Read Simple), built-in & custom scientific pronunciation dictionary, and five reading modes (Full Paper, Abstract Only, Selected Sections, Read From Here, Continue Reading).
- **Offline Speech & Audiobook Player:** Sherpa-ONNX Kokoro-82M & Piper VITS offline voice model manager with streaming downloads, local WAV audio cache, upcoming paragraph prefetch, native OS TTS offline fallback, speed/volume/sleep timer controls, Android media notifications, and persistent reading progress restoration.
- **Notes, Annotations, Search & Backup:** Paragraph notes, highlights, underlines, bookmarks, Markdown export, SQLite FTS5 full-text search, schema migrations, and portable ZIP backup & restore.
- **CI/CD & Packaging:** GitHub Actions CI (`flutter analyze`, `flutter test`) and cross-platform release workflows for Windows x64, macOS Apple Silicon, Ubuntu x64/ARM64, and Android APKs/AAB.
