import 'dart:io';

/// Optional local OCR bridge for scanned PDFs when a local Tesseract binary
/// is installed on desktop platforms. Never requires cloud services and never
/// invents text if OCR is unavailable.
class LocalOcrBridge {
  const LocalOcrBridge();

  Future<bool> isTesseractAvailable() async {
    if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
      return false;
    }
    try {
      final result = await Process.run('tesseract', ['--version']);
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<String?> runOcrOnImageFile(String imagePath) async {
    if (!await isTesseractAvailable()) return null;
    try {
      final result = await Process.run('tesseract', [
        imagePath,
        'stdout',
        '--psm',
        '1',
      ]);
      if (result.exitCode == 0) {
        return (result.stdout as String).trim();
      }
    } catch (_) {}
    return null;
  }
}
