import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

class HashUtils {
  HashUtils._();

  static Future<String> sha256File(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  static String sha256String(String input) {
    return sha256.convert(input.codeUnits).toString();
  }

  static String normalizeTitleForComparison(String title) {
    return title
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}

/// Encodes mono Float32 PCM samples [-1.0, 1.0] into standard 16-bit PCM WAV bytes.
class WavEncoder {
  WavEncoder._();

  static Uint8List encodePcm16({
    required Float32List samples,
    required int sampleRate,
    int channels = 1,
    int trailingSilenceMs = 0,
  }) {
    final extraSamples = trailingSilenceMs > 0
        ? ((sampleRate * trailingSilenceMs) ~/ 1000)
        : 0;
    final totalSamples = samples.length + extraSamples;
    final dataSize = totalSamples * channels * 2;
    final byteData = ByteData(44 + dataSize);

    void writeAscii(int offset, String text) {
      for (var i = 0; i < text.length; i++) {
        byteData.setUint8(offset + i, text.codeUnitAt(i));
      }
    }

    writeAscii(0, 'RIFF');
    byteData.setUint32(4, 36 + dataSize, Endian.little);
    writeAscii(8, 'WAVE');
    writeAscii(12, 'fmt ');
    byteData.setUint32(16, 16, Endian.little); // PCM chunk size
    byteData.setUint16(20, 1, Endian.little); // PCM format
    byteData.setUint16(22, channels, Endian.little);
    byteData.setUint32(24, sampleRate, Endian.little);
    byteData.setUint32(28, sampleRate * channels * 2, Endian.little);
    byteData.setUint16(32, channels * 2, Endian.little);
    byteData.setUint16(34, 16, Endian.little);
    writeAscii(36, 'data');
    byteData.setUint32(40, dataSize, Endian.little);

    var offset = 44;
    for (var i = 0; i < samples.length; i++) {
      final clamped = samples[i].clamp(-1.0, 1.0);
      final pcm = (clamped * 32767.0).round().clamp(-32768, 32767);
      byteData.setInt16(offset, pcm, Endian.little);
      offset += 2;
    }
    // Trailing silence stays 0
    return byteData.buffer.asUint8List();
  }
}
