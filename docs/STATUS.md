# Validation and open work

## 0.2.0 development build

Host environment was Debian 13 on x86-64 with Flutter 3.35.7 and Dart 3.9.2. The workspace used a locally extracted GTK development tree, CMake, Ninja and GCC/G++ through compiler launchers. Hosted Linux jobs use Clang.

### Local checks

- The suite includes 16 unit, widget and native engine cases. The separate integration case launches the Linux app through Xvfb. The standard test command skips the native cases without their environment variables. PDFium, Tesseract, eSpeak NG, ffplay and both downloadable Sherpa models were enabled for the local run.
- The two original fixtures contain invented text. The two-column PDF covers title and abstract recovery, heading order, a numbered subsection, Discussion, equation detection and end matter. PDFium rendered nonuniform pixels. Another PDF contains just an image and tests English OCR. Additional cases check multiline titles, repeated running heads, screen coordinates and speech edits.
- SQLite tests exercise schema version 3, FTS5, nested membership, marks, metadata, Markdown, chunk persistence, WAV eviction, ZIP and folder restore, damage detection, path validation and recoverable merging. No power-loss or large-corpus stress tests.
- The neural test verifies archive size and SHA-256 before extraction, generates a WAV from each model, and checks the header and minimum length. The eSpeak test verifies cache reuse and ffplay decoding on virtual SDL output. This does not measure voice naturalness or physical speaker quality.
- Layout tests use widths of 360, 820 and 1280 logical pixels. They enter the reader, check normalized text, bookmark a paragraph and return. A separate dark theme test checks the selected brightness.
- Android, Windows and macOS remain unbuilt locally. Flutter reported no Android SDK. The Windows build command requires a Windows host and the macOS target is unavailable on this Linux host. The workflow includes Android emulator jobs and native packaging jobs. Its YAML has been parsed locally. Hosted jobs have not run.

### Reproducing offline voice tests

Download the following archives from the [upstream model release](https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models) into a temporary directory. Do not commit model files. Use the Linux check job to set up PDFium, exported PDFIUM_PATH and the desktop dependencies. With the pinned native plugin available in PUB_CACHE, run the following in the repository.

```sh
export VOICE_FIXTURES=/absolute/path/to/downloads
export LD_LIBRARY_PATH="${PUB_CACHE:-$HOME/.pub-cache}/hosted/pub.dev/sherpa_onnx_linux-1.12.20/linux/x64:$LD_LIBRARY_PATH"
TEST_OCR=1 SDL_AUDIODRIVER=dummy flutter test
```

| Archive | SHA-256 |
|---|---|
| vits-piper-en_US-lessac-medium-int8.tar.bz2 | f1c6d0295cf16087b05f80fdca5b44daca5cd78e2c425d419a42ba34929805f9 |
| kokoro-int8-en-v0_19.tar.bz2 | c9f0dd393615805b0bab050c340834d5e684e732aec91c0e860cd30e982c08bd |

The first installation can take time on slower machines. No model is bundled in the app or source. A dedicated worker releases the current engine before loading a different pack.

## Remaining acceptance checks

1. Test a broad permission-cleared research corpus. The parser uses geometry and heuristics. Irregular gutters, figures, tables, long equations, inline symbols, superscripts, note markers and unusual reference headings can cause omissions or reading-order errors. Numbers and bracketed citations are context dependent. Check the PDF before relying on scientific values. There is no Docling engine or full semantic figure reconstruction. OCR is desktop-only and processes pages without embedded text. Tesseract must be on PATH. Metadata extraction relies mainly on labeled fields. Imported documents from version 0.1 retain their earlier cached structure without overlay coordinates.
2. Underlines and highlights apply to paragraphs. Arbitrary PDF text ranges are selectable but do not receive persistent marks. Views toggle between clean and PDF. Merge maps matching paragraph text, keeps unmatched comments in notes and retains the other record in Trash. Groups are local. Sync is an interface only. Large imports can consume substantial memory because records are loaded at startup. Restores replace records and do not erase orphaned files.
3. WAV pause offsets are approximate. System speech is chunk-based. Physical audio, lock-screen controls, interruptions, Android sharing, Android ZIP export, native desktop file dialogs, encrypted documents, in-app network downloads and Windows/macOS playback need validation. No comparative model benchmark or audio quality assessment has been performed.
4. Test large text, high DPI, keyboard-only use, screen readers, reduced motion and large libraries on each native target. The current evidence does not certify accessibility or performance. Android emulator tests only check startup. Windows ARM64 uses system speech because the pinned Sherpa Windows DLLs are x64. There is no verified Windows ARM64 installer.
5. Verify package installation and removal on clean targets, review native dependency provenance and licenses, update security-sensitive libraries, provision signing keys, and validate hosted CI. Android signing can use READER_KEYSTORE, READER_STORE_PASSWORD, READER_KEY_ALIAS and READER_KEY_PASSWORD supplied securely at build time. Without them the build uses a development key. Never publish that build as a store release. Apple notarization and Windows signing are pending.
6. GitHub authentication failed with HTTP 401. Repository ownership, existing work and release readiness need verification before publication. No public release or v1 tag has been created.

## Local run results

The final run passed 16 of 16 tests with all optional cases enabled. Linux integration passed separately (1 of 1). Flutter analysis reported no issues. On Debian 13, the extracted DEB and AppImage in extract-and-run mode imported the original two-column fixture, opened the clean reader, switched to the PDF and generated cached narration. All five PNG captures matched across formats. Pausing showed paragraph 2, resuming advanced to paragraph 4 with the Methods line highlighted. Playback used virtual SDL output. System installation, uninstallation and FUSE mounting remain untested.

To repeat the package smoke test, install ImageMagick and xdotool along with the build dependencies. Use a 1280 × 720 virtual display at default scaling. The script drives the packaged UI by coordinate, so review the resulting screenshots.

```sh
dpkg-deb -x dist/ResearchReader-Linux-x64.deb build/review
xvfb-run -a -s '-screen 0 1280x720x24' packaging/test-linux.sh build/review/opt/research-reader/research_reader build/deb-review
xvfb-run -a -s '-screen 0 1280x720x24' packaging/test-linux.sh dist/ResearchReader-Linux-x64.AppImage build/appimage-review
```
