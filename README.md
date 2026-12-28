# Research Reader by Utsav

**Read research. Naturally.**

A local Flutter library for organizing papers, comparing PDFs with editable narration, and listening offline. Version 0.2.0 is an unsigned development build. Use trusted PDFs and keep independent copies of your research.

![Three-panel library with the generated study](docs/library.png)

## Try it on Linux x64

The DEB and AppImage were built on Debian 13 x86-64. Ubuntu compatibility needs a separate test. Compare the SHA-256 digest against the supplied checksums before use.

```sh
sha256sum ResearchReader-Linux-x64.deb
sudo apt install ./ResearchReader-Linux-x64.deb
/opt/research-reader/research_reader
# To uninstall the application
sudo apt remove research-reader
```

The app also appears under Research Reader in the desktop menu. The AppImage needs GTK 3, OpenGL, a desktop file portal, eSpeak NG and ffplay from FFmpeg on the host. On a Debian desktop run the following from the download folder.

```sh
sudo apt install espeak-ng ffmpeg xdg-desktop-portal libgtk-3-0t64 libgl1 tesseract-ocr tesseract-ocr-eng
chmod +x ResearchReader-Linux-x64.AppImage
./ResearchReader-Linux-x64.AppImage --appimage-extract-and-run
```

Uninstalling leaves the library in the user application support directory. Back up before moving or deleting any data.

## First paper

1. Import a PDF with Ctrl+O, the import menu, or a drop onto the central pane. Select a folder to include subfolders. On Linux and Windows, Link keeps a dependency on the original file path. Managed copies are the default. An exact duplicate reuses the existing record, including its trash state.
2. Select a row to edit details and notes. Use the sidebar plus controls to create nested collections, colored tags, or saved full-text queries. Select several rows to organize them together. Search combines word prefixes with AND.
3. Open with the row arrow. Choose a paragraph to narrate from there. Ctrl+Space toggles playback. The outline jumps to headings and marks. The sliders icon selects full paper, abstract or individual sections. Use each paragraph menu to edit speech, add a note, underline, highlight or bookmark. Esc returns to the library.
4. Switch to the original PDF to inspect equations and verify values. The PDF toolbar offers zoom, page navigation, fit and search. Paragraph marks appear as line overlays on newly parsed PDFs. Turn on Tap PDF to read to start from a mapped line. Annotations never change the PDF.
5. Settings controls appearance, speed, volume, pronunciation and equation handling. The expanded player offers chunk and section navigation. Desktop backups include linked files. Portable ZIP backups also work through the file picker. Restore replaces the catalog, so create a separate backup first.

![Editable speech view](docs/reader.png)
![PDFium view of the original two-column fixture](docs/original.png)

## New in 0.2.0

- Choose Settings → Optional neural voices → Install. Piper Lessac medium INT8 downloads about 21 MB. Kokoro English v0.19 INT8 downloads about 103 MB and provides 11 speaker indices. After installation, tap the voice row to switch and the speaker icon to preview. Allow at least 500 MB during installation. The model manager verifies a fixed SHA-256 digest before extraction. Removal and audio-cache clearing are separate actions.
- Linux and Windows x64 neural playback requires ffplay on PATH. Android and macOS use just_audio. Windows ARM64 falls back to system voices because the pinned Windows Sherpa binaries are x64. Linux and neural WAV playback save an approximate pause offset. System TTS resumes at the current chunk. The managed WAV cache has a 256 MiB eviction budget.
- Select two distinct records, then the merge icon. The first selected record is kept. Notes transfer to identical paragraphs. An unmatched annotation becomes a quoted paper note. Trash retains the original record and its progress.
- Settings → Export library ZIP includes managed and linked papers and private notes. The mobile export picker is limited to 128 MiB compressed. Restore accepts a flat Reader ZIP up to 2 GiB uncompressed. Voice weights and generated audio stay on the original device. Use trusted backups only.
- Android code handles PDF share intents, media controls and audio interruptions. These features await native validation. Android emulator smoke jobs cover launch on a phone and tablet when CI runs.

## Platform evidence

| Target | Status |
|---|---|
| Debian 13 x64 | Release bundle built. Extracted DEB and AppImage extract-and-run smoke tested. No system installation, removal or physical audio check. |
| Ubuntu x64 and ARM64 | DEB jobs configured. No Ubuntu runner results. |
| Windows x64 and ARM64 | Flutter runners and Inno Setup recipe. Requires Visual Studio C++ tools, supported native dependencies, Inno Setup and signing. ARM64 experimental. |
| macOS Apple Silicon and Intel | Xcode and CocoaPods required. DMG workflow checks architecture. Signing and notarization outstanding. |
| Android ARM64 and ARMv7 | Phone and tablet widget tests on Linux only. Android SDK, JDK, Gradle, offline voices and real devices required. CI artifacts use development keys. |

See [validation and gaps](docs/STATUS.md) for limits. No production release or hosted repository is claimed.

## Build from source

Use Flutter 3.35.7 stable with Dart 3.9.2. For Linux install clang, cmake, ninja-build, pkg-config, libgtk-3-dev, libstdc++ development headers, libsqlite3-dev, xvfb, espeak-ng, tesseract-ocr, tesseract-ocr-eng and ffmpeg. First builds require network access for dependencies, including PDFium and SQLite. The native Flutter runner generates platform intermediates automatically.

```sh
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test integration_test
flutter analyze
flutter test
flutter run -d linux
```

For the optional PDFium, OCR and eSpeak checks use the Linux check job in [.github/workflows/build.yml](.github/workflows/build.yml). It places PDFium beside the Flutter test engine in a disposable SDK and uses a virtual SDL audio device. Run builds sequentially. Debug and release builds share Flutter intermediates.

```sh
xvfb-run -a flutter test -d linux integration_test/app_test.dart
flutter build linux --release
packaging/linux.sh
```

To additionally produce an AppImage, set APPIMAGETOOL to an executable appimagetool path and RUNTIME to the matching type-2 runtime file when invoking the packaging script. The local build used appimagetool 1.9.1. For other native hosts run `flutter build windows`, `flutter build macos`, or `flutter build apk --split-per-abi` and `flutter build appbundle`. Inspect the CI recipes before packaging. Release signing must use protected credentials. Never distribute Android builds signed with the development key as store releases.

## Architecture and dependencies

- `core` provides adaptive light, dark and high-contrast themes. `presentation` composes a state-driven workspace, inspector, reader and settings. `features` holds catalog filters, dialogs and the PDF viewer.
- `domain` defines Paper and a future opt-in synchronization interface. `data` owns SQLite schema migration, FTS5, position updates, snapshots and managed storage. Label membership references a single SHA-256 content identity.
- `services` streams file hashes, parses PDFium text geometry with pdfrx, derives speech without modifying stored text and sequences chunks. `platform` separates Linux WAV synthesis from playback and adapts flutter_tts for other hosts. Services are passed through constructors. See pubspec.lock for resolved versions.
- The native PDFium worker supplies glyph coordinates. Local heuristics group lines, split columns around a central gutter, suppress repeated margins and recognize headings and end matter. No Python or Docling runtime is required. Textless desktop pages are rendered in memory and passed to local English Tesseract when available. Android uses the embedded text layer.
- Linux uses eSpeak NG English voices and FFmpeg's ffplay as separate installed programs. Sherpa-ONNX loads optional voice packs in a dedicated isolate. No voice weights are bundled. Android requests system voices marked as local. Windows and macOS offer system speech. See [engineering notes](docs/STATUS.md) before choosing this build for scientific reading.

MIT for original code and artwork. Third-party software remains under its own terms. See [notices](docs/DEPENDENCIES.md), [privacy](PRIVACY.md), [security](SECURITY.md), [changes](CHANGELOG.md) and [contributing](CONTRIBUTING.md).

![Original PDF following the spoken Methods heading](docs/resumed.png)
