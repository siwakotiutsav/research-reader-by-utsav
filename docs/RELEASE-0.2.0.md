# Research Reader by Utsav 0.2.0

Unsigned development build for Debian 13 x86-64 evaluation. Use trusted PDF files. This build adds optional local Piper and Kokoro speech, desktop Tesseract OCR, synchronized PDF line highlighting, portable ZIP backups, and recoverable duplicate merging.

## Install

Verify the SHA256SUMS file against the downloaded files before installation. For the DEB use the following command from the download directory.

    sudo apt install ./ResearchReader-Linux-x64.deb

For the AppImage, install GTK 3, OpenGL, a desktop portal, ffmpeg, espeak-ng, tesseract-ocr and tesseract-ocr-eng. Then run the following commands.

    chmod +x ResearchReader-Linux-x64.AppImage
    ./ResearchReader-Linux-x64.AppImage --appimage-extract-and-run

Start with Import PDF. Select Settings to install an optional neural voice. No model weights are included in the release. Back up your library before updating. Remove the installed package with sudo apt remove research-reader or remove the AppImage file. Application data is retained.

## Scope

Linux payloads were launched through Xvfb, including document import, reading and virtual audio. Installation and removal on a clean system, audible quality and compatibility with other distributions require validation. Heuristic parsing and OCR can introduce errors. Check scientific content against the original PDF. See docs/STATUS.md in the source for full details. No Android, Windows, macOS or ARM64 packages have been validated for distribution.
