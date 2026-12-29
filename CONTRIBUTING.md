# Contributing to Research Reader by Utsav

Thank you for contributing to **Research Reader by Utsav**!

## Development Workflow

1. Fork and clone `https://github.com/siwakotiutsav/research-reader-by-utsav`.
2. Run `flutter pub get`.
3. Make modular changes following the architecture in `docs/ARCHITECTURE.md`.
4. Add unit or widget tests in `test/` for any parser, narration, storage, or UI behavior you change.
5. Before opening a Pull Request, ensure all checks pass:
   ```bash
   dart format --output=none --set-exit-if-changed lib test
   flutter analyze
   flutter test
   ```
6. Never commit copyrighted PDFs, private datasets, or signing keys.
