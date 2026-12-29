#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-0.1.0-beta.1}"
ARCH_LABEL="${2:-AppleSilicon}"
APP_PATH="${3:-build/macos/Build/Products/Release/Research Reader.app}"
OUT_DMG="dist/ResearchReader-${VERSION}-macOS-${ARCH_LABEL}.dmg"

mkdir -p dist
STAGE="build/dmg_stage"
rm -rf "${STAGE}"
mkdir -p "${STAGE}"

cp -R "${APP_PATH}" "${STAGE}/"
ln -s /Applications "${STAGE}/Applications"

hdiutil create \
  -volname "Research Reader by Utsav" \
  -srcfolder "${STAGE}" \
  -ov -format UDZO \
  "${OUT_DMG}"

echo "Built ${OUT_DMG}"
