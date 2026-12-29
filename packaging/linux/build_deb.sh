#!/usr/bin/env bash
set -euo pipefail

VERSION="${1:-0.1.0-beta.1}"
ARCH="${2:-amd64}" # amd64 or arm64
BUNDLE_DIR="${3:-build/linux/x64/release/bundle}"
OUT_NAME="${4:-ResearchReader-${VERSION}-Ubuntu-x64.deb}"

PKG_ROOT="build/deb_pkg"
rm -rf "${PKG_ROOT}"
mkdir -p "${PKG_ROOT}/DEBIAN"
mkdir -p "${PKG_ROOT}/opt/research-reader-by-utsav"
mkdir -p "${PKG_ROOT}/usr/bin"
mkdir -p "${PKG_ROOT}/usr/share/applications"
mkdir -p "${PKG_ROOT}/usr/share/icons/hicolor/512x512/apps"

cp -r "${BUNDLE_DIR}/"* "${PKG_ROOT}/opt/research-reader-by-utsav/"
cp "linux/app_icon.png" "${PKG_ROOT}/usr/share/icons/hicolor/512x512/apps/research-reader-by-utsav.png"

cat > "${PKG_ROOT}/usr/bin/research-reader" << 'EOF'
#!/usr/bin/env bash
exec /opt/research-reader-by-utsav/research_reader "$@"
EOF
chmod 0755 "${PKG_ROOT}/usr/bin/research-reader"

cat > "${PKG_ROOT}/usr/share/applications/research-reader-by-utsav.desktop" << 'EOF'
[Desktop Entry]
Name=Research Reader by Utsav
Comment=Read research. Naturally.
Exec=/usr/bin/research-reader %F
Icon=research-reader-by-utsav
Terminal=false
Type=Application
Categories=Education;Science;Office;Audio;
MimeType=application/pdf;
StartupWMClass=com.utsav.research_reader
EOF

# Debian Version must start with digit and use tilde for prerelease sorting
DEB_VERSION="${VERSION//-/\~}"

cat > "${PKG_ROOT}/DEBIAN/control" << EOF
Package: research-reader-by-utsav
Version: ${DEB_VERSION}
Section: science
Priority: optional
Architecture: ${ARCH}
Maintainer: Utsav Siwakoti <55313114+siwakotiutsav@users.noreply.github.com>
Depends: libgtk-3-0, libgstreamer1.0-0, gstreamer1.0-plugins-base, gstreamer1.0-plugins-good
Homepage: https://github.com/siwakotiutsav/research-reader-by-utsav
Description: Research Reader by Utsav
 Offline-first academic paper reader featuring natural scientific narration,
 intelligent PDF processing, and Zotero-inspired research library management.
EOF

mkdir -p dist
dpkg-deb --build --root-owner-group "${PKG_ROOT}" "dist/${OUT_NAME}"
echo "Built dist/${OUT_NAME}"
