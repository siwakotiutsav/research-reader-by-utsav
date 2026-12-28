# Third-party notices

The root MIT license covers original Research Reader work, including the synthetic study fixture. Preserve the upstream terms on Flutter-generated platform code, Dart packages and native libraries.

- Flutter and Dart ship their own licenses. Flutter assembles package notices in the application assets. Use Settings, About, then View licenses.
- pdfrx and its engine use PDFium. Linux packages include the PDFium license and upstream third-party notices under pdfium-notices. The package recipe uses the library resolved by pdfium_flutter. Verify the upstream archive before public distribution.
- SQLite is public domain. The sqlite3 bindings and native packaging plugins have their own licenses. The app also uses file_picker, desktop_drop, path_provider, path, crypto, scrollable_positioned_list and flutter_tts. See pubspec.lock for resolved versions.
- Linux invokes separately installed eSpeak NG and FFmpeg/ffplay. Those binaries and voice data are provided by the OS distribution. System fonts and voices are not part of the project license. No Kokoro, Piper or other model weights are included. Downloads use the [Sherpa TTS release](https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models). Review the included Kokoro LICENSE and Piper MODEL_CARD before redistributing voices. The pinned sherpa_onnx 1.12.20 runtime is Apache-2.0. Linux packaging includes the Sherpa license, Microsoft ONNX Runtime 1.17.1 license and third-party notices. Tesseract is an external desktop dependency. just_audio, audio_service, audio_session and archive are resolved in pubspec.lock.
- AppImage contains a type-2 runtime. Consult the AppImage/type2-runtime project for its terms. The development packaging tool was appimagetool 1.9.1. The runtime came from its upstream continuous build. Pin and verify runtime and native binary digests before public release.

A local inventory found LICENSE files for resolved hosted Dart packages. This is not a complete binary provenance or legal review. Audit all native distributions and platform-specific notices before publication.
