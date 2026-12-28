#!/usr/bin/env bash
set -euo pipefail
case "$(uname -m)" in
x86_64) cpu=x64; arch=amd64 ;;
aarch64) cpu=arm64; arch=arm64 ;;
*) exit 2 ;;
esac
base=build/linux/$cpu/release
sdk=$(dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")
cmp "$base/bundle/lib/libflutter_linux_gtk.so" "$sdk/bin/cache/artifacts/engine/linux-$cpu-release/libflutter_linux_gtk.so" || { echo "Release engine mismatch. Rebuild Linux release in isolation."; exit 1; }
stage=$(mktemp -d)
prefix="$stage/opt/research-reader"
mkdir -p "$stage"/{DEBIAN,usr/share/applications,usr/share/icons/hicolor/512x512/apps} "$prefix" dist
cp -a "$base/bundle/." "$prefix/"
cp LICENSE "$prefix/"
cp -r packaging/notices "$prefix/"
mkdir "$prefix/pdfium-notices"
cp -r "$base"/pdfium/*/{LICENSE,licenses} "$prefix/pdfium-notices/"
cp assets/icon.png "$stage/usr/share/icons/hicolor/512x512/apps/research-reader.png"
cat >"$stage/DEBIAN/control" <<CONTROL
Package: research-reader
Version: 0.2.0
Architecture: $arch
Maintainer: Utsav <developer@localhost>
Depends: libgtk-3-0 | libgtk-3-0t64, libstdc++6, libgl1, espeak-ng, tesseract-ocr, tesseract-ocr-eng, ffmpeg, xdg-desktop-portal
Description: Research Reader by Utsav - local academic reading and narration
CONTROL
cat >"$stage/usr/share/applications/research-reader.desktop" <<DESKTOP
[Desktop Entry]
Name=Research Reader
Icon=research-reader
Exec=/opt/research-reader/research_reader %F
Type=Application
Categories=Education;
MimeType=application/pdf;
Terminal=false
DESKTOP
chmod -R a+rX "$stage"
chmod 755 "$stage" "$stage/DEBIAN"
dpkg-deb -Zxz -z2 --root-owner-group --build "$stage" "dist/ResearchReader-Linux-$cpu.deb"
if [[ -n "${APPIMAGETOOL:-}" ]]; then
  sed 's|/opt/research-reader/research_reader|research_reader|' "$stage/usr/share/applications/research-reader.desktop" >"$prefix/research-reader.desktop"
  cp assets/icon.png "$prefix/research-reader.png"
  ln -s research_reader "$prefix/AppRun"
  ARCH=$(uname -m) "$APPIMAGETOOL" --runtime-file "$RUNTIME" "$prefix" "dist/ResearchReader-Linux-$cpu.AppImage"
fi
