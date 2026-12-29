# Signing, Packaging, and Release Engineering

## Artifact Naming Convention

Release assets include the version tag (`v0.1.0-beta.1`) and verified target architecture:

- `ResearchReader-0.1.0-beta.1-Windows-x64-Setup.exe`
- `ResearchReader-0.1.0-beta.1-macOS-AppleSilicon.dmg`
- `ResearchReader-0.1.0-beta.1-Ubuntu-x64.deb`
- `ResearchReader-0.1.0-beta.1-Ubuntu-ARM64.deb`
- `ResearchReader-0.1.0-beta.1-Android-arm64.apk`
- `ResearchReader-0.1.0-beta.1-Android-armeabi-v7a.apk`
- `ResearchReader-0.1.0-beta.1-Android-x64.apk`
- `ResearchReader-0.1.0-beta.1-Android.aab`
- `SHA256SUMS.txt`

## Platform Compatibility & Known Build Notes

- **Windows ARM64:** Upstream `sherpa_onnx_windows` currently distributes x64 DLLs (`onnxruntime.dll`, `sherpa-onnx-c-api.dll`). We intentionally do **not** rename x64 binaries as ARM64. Windows ARM64 machines can run the x64 installer under Windows 11 Prism emulation, and native ARM64 builds will be published once upstream ARM64 ONNX DLLs are bundled.
- **macOS Intel (`x86_64`):** GitHub retired standard Intel macOS runners; `macos-15` builds native Apple Silicon (`arm64`) binaries.

## Signing Secrets (Future Production Releases)

Never commit signing keys to Git. Configure these optional GitHub Repository Secrets when transitioning from beta to signed production releases:

- **Android:** `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`
- **Windows:** Authenticode code-signing certificate & timestamp server
- **macOS:** Apple Developer ID Application certificate & notarization credentials (`APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_SPECIFIC_PASSWORD`)
