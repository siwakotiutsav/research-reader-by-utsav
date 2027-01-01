#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-4.5.0}"
ARCH_LABEL="${2:-AppleSilicon}"
APP_PATH="${3:-build/macos/Build/Products/Release/Research Reader.app}"
OUT_DMG="dist/ResearchReader-${VERSION}-macOS-${ARCH_LABEL}.dmg"

mkdir -p dist
STAGE="build/dmg_stage"
rm -rf "${STAGE}"
mkdir -p "${STAGE}"

cp -R "${APP_PATH}" "${STAGE}/"
ln -s /Applications "${STAGE}/Applications"

# macOS Spotlight indexing can briefly cause "hdiutil: create failed - Resource busy"
# on CI runners; retry up to 5 times with backoff.
SUCCESS=false
for attempt in 1 2 3 4 5; do
  echo "Creating DMG (attempt ${attempt}/5)..."
  rm -f "${OUT_DMG}"
  if hdiutil create \
    -volname "Research Reader by Utsav" \
    -srcfolder "${STAGE}" \
    -ov -format UDZO \
    "${OUT_DMG}"; then
    SUCCESS=true
    break
  fi
  echo "hdiutil busy; waiting before retry..."
  sleep $((attempt * 4))
done

if [ "${SUCCESS}" != "true" ]; then
  echo "Failed to create DMG after 5 attempts."
  exit 1
fi

ls -lh "${OUT_DMG}"
echo "Built ${OUT_DMG}"
