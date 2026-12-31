# Research Reader by Utsav

Read a paper in its original PDF while listening to local narration. The native Flutter app includes a searchable library. The web companion runs in your browser. Both use Kokoro v1.0 with Heart as the preferred voice.

> **Web, Native & Extension** `4.4.0` · [Download Native Installers](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest) · [GitHub Packages](https://github.com/siwakotiutsav/research-reader-by-utsav/pkgs/container/research-reader-by-utsav) · [Open Web Companion (GitHub Pages)](https://siwakotiutsav.com.np/research-reader-by-utsav/)

## New in 4.4.0

- **Clause-Level Instant First Chunk (`~50–100 chars`):** Opening sentences split at natural clause boundaries (`,`, `;`, `—`) across `/web`, `/extension`, and Flutter for minimal TTFB, then ramp smoothly to full sentences for natural prosody.
- **Floating "Return to Text" Pill:** Manually scrolling away while reading shows a subtle **Return to Text** pill that jumps smoothly back to the active sentence on both `/web` and Flutter.
- **`crossOriginIsolated` Diagnostic Warning:** TTS workers log a clear warning when running single-threaded WASM (`q8`) without COOP/COEP isolation.

## New in 4.3.1

- **End-to-End Kokoro Audio Fix & Visible Errors:** Fixed silent `AudioContext`/playback failures across `/web`, `/extension`, and Flutter (`AudioContext.resume()` awaited inside gesture handler, `AudioSession.setActive(true)` on mobile, non-empty model file verification, local bundled WASM paths + MV3 `'wasm-unsafe-eval'` CSP in `/extension`, and inline error banners with **Retry** instead of silent failure or silent OS-voice fallback).
- **Double-Click / Double-Tap to Jump to Paragraph:** Single-clicking inside a PDF or Clean reading view no longer interrupts reading; **double-click** (or **double-tap** on Flutter) immediately cancels stale lookahead and starts speaking from that paragraph with `t0 → t4` diagnostics.

## New in 4.3.0

- **Instant Warm Engine, Priority 0 Interrupt & 60s Prefetch:** Kokoro (`af_heart`) warms up once at launch across Flutter, `/web`, and `/extension` with WebGPU (`high-performance`) → multi-threaded WASM `q8` → single-threaded WASM `q8` on web/extension and DirectML → CUDA → CPU on Windows Desktop. Clicking any paragraph immediately cancels stale lookahead, plays with zero upfront multi-chunk wait, and builds up to **60 seconds ready ahead** (with `0 ms` replay cache).
- **Stronger Academic Layout & Filtering:** Splits columns cleanly below centered spanning titles/figures, hard-masks spans inside `Picture`/`Table` boxes (`>= 30%` area or center, keeping captions), unifies formula pointers to `"See the equation in the paper."`, normalizes numeric/percentage ranges before punctuation stripping (`7–10%` → `"7 to 10 percent"`), logs explicit XY-Cut fallback diagnostics, and bumps layout cache schema (`v43` / `layoutSchemaVersion = 2`).
- **Extension Parity:** Side Panel now warms Kokoro at launch, runs a concurrent 60s background producer, caches replay chunks, and loads multi-page PDFs lazily Page-1-first.

## Web narration hotfix 4.2.1

In Settings, **Auto** uses CPU/WASM for consistent Kokoro audio. Choose WebGPU to try acceleration. If the sound is distorted, choose **CPU/WASM**. This bypasses recordings made in WebGPU mode. The active engine, precision and buffer statistics appear in Settings.

Smart starts preparing the next 90 seconds as soon as the paper has readable text. It normally refills at 60 seconds. Battery Saver, lower-memory devices and custom targets use smaller reserves. If synthesis cannot keep up, pause to let Smart refill or prepare the full recording offline.

## New in 4.2.0

- Smart preparation starts near your reading position without playing aloud. Battery Saver limits background work. You can still prepare a whole paper for offline listening.
- Improved handling of scientific units, intervals, equations, captions and section boundaries. Check the original PDF for complex layouts and formulas.
- Web playback reuses speech across speed changes and schedules prepared clips at 1×. Native playback preloads the next clip and validates saved audio before reuse.
- See [measurements and limitations](https://github.com/siwakotiutsav/research-reader-by-utsav/blob/v4.2.0/docs/4.2-performance.md). Uncached speech can still take several seconds on CPU.

## Start listening

Open a PDF with selectable text. Check the highlighted reading order, choose a voice and press Listen when ready. Smart prepares a short opening reserve. For a slow processor or a long trip, allow time to prepare the full recording. Speech can run behind playback on slower hardware.

The web player has a pronunciation editor. Add one substitution per line using `term=reading` and check the speech preview. In the native app use the pronunciation dictionary in Settings.

**Watch folders** are available in the native Library. Desktop checks the Zotero storage folder in your home directory automatically. Use **Link Watch Folder** for another location or grant access through the Android folder picker. For offline reading, keep synced files available locally. Initial indexing reads PDF contents to compute SHA-256 and may trigger downloads from a cloud provider. The app never queries Zotero or copies the library into its own storage.

The reader checks linked folders every five minutes while open. You can also rescan manually. It skips unchanged files by path or URI, size and modification time and extracts text on first open. Unlinking stops scans and keeps library entries. Keep the originals accessible. Status and category changes stay in Research Reader. Select several category chips to require all of them.

**Invert PDF Page** defaults on for AMOLED and off for Pure White. Each mode remembers your choice. The highlight stays in the active accent color.

## Paper-aware reading

Open **Reading mode** (headphones) on a tablet or desktop. Use **Reanalyze paper offline** for older imports after checking the warning about saved corrections. Toggle order numbers on the PDF, then edit the current page to move blocks within a section or exclude them. Settings offers separate controls for figure captions, table captions and equation handling. Saved equation preferences carry over. Select **Explain** to hear short rule-based explanations. Unknown formulas get a pointer to the paper.

The built-in parser looks for local gutters around spanning material. Check the order on unusual layouts and scanned pages. Table ranges require a clearly separated header and consistent numeric cells. Always consult the original before relying on extracted numbers.

Download a native voice while online. The web companion caches its shell after the first successful online load. Expand the player for reading order and filters. For offline playback, turn off clear-on-close, prepare the full audio online, keep the original PDF, then reopen it in the same browser profile with the same voice and reading settings. Browser storage can be evicted.

## Installation & Setup

### Android migration from 2.3.0 and earlier

Android 2.3.0 used a debug certificate. Versions starting with 2.4.0 use a permanent release key, so Android will reject an in-place update from a different signer. Uninstalling removes app data.

1. Keep the old app installed. In Settings, open **Backup, Cache & Privacy** and choose **Export Full Library Backup (.zip)**. Save it outside app storage and copy it to a computer.
2. Check that the ZIP opens, contains library_backup.json and includes your PDFs. Ideally test a restore on another device first. **If export fails or the archive is incomplete, do not uninstall.** Older Android builds may fail at the save dialog. Keep the original app and files until you have a verified backup.
3. Only after verification, remove the old app, install the matching APK and choose **Restore Library from Backup (.zip)**. Check papers, notes and progress. Download voice models again if needed.

Release certificate SHA-256 is 376d8203b868ae65c2c05651f4caa89dbe9f8b8f4692df250b1263fa89d78d0b.

### 1. Web Companion (Compatible modern browsers)
Open **[https://siwakotiutsav.com.np/research-reader-by-utsav/](https://siwakotiutsav.com.np/research-reader-by-utsav/)** (installable as a PWA on Desktop, iPad, Android, or Chromebook).

### 2. Native Desktop & Android Installers

For a single installer, use GitHub Releases. To download all nine 4.4.0 files together from GitHub Packages, use [ORAS](https://oras.land/) in an empty folder. The package contains installers and checksums, so use `oras pull` to extract the files.

```sh
oras pull ghcr.io/siwakotiutsav/research-reader-by-utsav:4.4.0
sha256sum -c SHA256SUMS.txt
```

Download the latest verified release from [GitHub Releases](https://github.com/siwakotiutsav/research-reader-by-utsav/releases/latest) and verify against `SHA256SUMS.txt`:

- **Windows (x64):** Run `ResearchReader-4.4.0-Windows-x64-Setup.exe`
- **Ubuntu / Debian (x64 or ARM64):**
  ```bash
  sudo apt install ./ResearchReader-4.4.0-Ubuntu-x64.deb
  # or on ARM64:
  sudo apt install ./ResearchReader-4.4.0-Ubuntu-ARM64.deb
  ```
- **macOS (Apple Silicon, macOS 14+):** Open `ResearchReader-4.4.0-macOS-AppleSilicon.dmg` and drag **Research Reader.app** to **Applications**.
- **Android (API 26+):** Sideload `ResearchReader-4.4.0-Android-arm64.apk` (Pixel 10 Pro, Samsung Galaxy Tab S10 FE & modern devices), `armeabi-v7a.apk`, or `x64.apk`.
- **Browser Extension (Chrome / Edge / Brave / Firefox):** Unzip `ResearchReader-4.4.0-Browser-Extension.zip`, open `chrome://extensions`, enable **Developer mode**, and drag the unzipped folder onto the page.

### 3. Voice setup

Install a voice from native Settings or choose an offline system voice. On the web, allow the first model download to finish online. Keep browser site data for offline use. See [voice engines](docs/SPEECH_MODELS.md) and [how narration works](docs/ARCHITECTURE.md).

## Building From Source

### Native Apps (Flutter)
```bash
git clone https://github.com/siwakotiutsav/research-reader-by-utsav.git
cd research-reader-by-utsav
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

### Web Companion (`/web`)
```bash
cd web
npm install
npm test
npm run build
npm run preview
```

---

## Privacy, Security & License

- **Local-First Privacy:** PDF parsing and neural narration run locally. Voice downloads require network access. See [PRIVACY.md](PRIVACY.md) and [SECURITY.md](SECURITY.md).
- **Changelog:** See [CHANGELOG.md](CHANGELOG.md).
- **License:** Apache License 2.0 — see [LICENSE](LICENSE).
