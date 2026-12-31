import 'dart:typed_data';

class ParsedPcmWav {
  const ParsedPcmWav({
    required this.sampleRate,
    required this.channels,
    required this.bitsPerSample,
    required this.pcmBytes,
  });

  final int sampleRate;
  final int channels;
  final int bitsPerSample;
  final Uint8List pcmBytes;
}

class WavExportItem {
  const WavExportItem({required this.wavBytes, this.isSectionBoundary = false});

  final Uint8List wavBytes;
  final bool isSectionBoundary;
}

/// Stitches synthesized PCM `.wav` segments with clean short silence gaps
/// (~280 ms between sentences, ~600 ms between sections) into a single valid
/// **16-bit mono PCM `.wav`** file playable offline in any media player.
class WavExporter {
  const WavExporter._();

  static const int defaultSentenceGapMs = 280;
  static const int defaultSectionGapMs = 600;
  static const int defaultSampleRate = 24000;

  static ParsedPcmWav? parseWav(Uint8List bytes) {
    if (bytes.lengthInBytes < 44) return null;
    final view = ByteData.sublistView(bytes);
    if (view.getUint32(0, Endian.big) != 0x52494646 ||
        view.getUint32(8, Endian.big) != 0x57415645) {
      return null;
    }
    var sampleRate = defaultSampleRate;
    var channels = 1;
    var bitsPerSample = 16;
    Uint8List? pcm;
    for (var offset = 12; offset + 8 <= bytes.lengthInBytes;) {
      final id = view.getUint32(offset, Endian.big);
      final size = view.getUint32(offset + 4, Endian.little);
      if (offset + 8 + size > bytes.lengthInBytes) break;
      if (id == 0x666d7420 && size >= 16) {
        channels = view.getUint16(offset + 10, Endian.little);
        sampleRate = view.getUint32(offset + 12, Endian.little);
        bitsPerSample = view.getUint16(offset + 22, Endian.little);
      } else if (id == 0x64617461) {
        pcm = Uint8List.sublistView(bytes, offset + 8, offset + 8 + size);
        break;
      }
      offset += 8 + size + (size & 1);
    }
    if (pcm == null || pcm.isEmpty) return null;
    return ParsedPcmWav(
      sampleRate: sampleRate,
      channels: channels,
      bitsPerSample: bitsPerSample,
      pcmBytes: pcm,
    );
  }

  /// Downmixes/normalizes a parsed WAV payload to 16-bit mono PCM bytes.
  static Uint8List toMono16Bit(ParsedPcmWav wav) {
    if (wav.channels == 1 && wav.bitsPerSample == 16) return wav.pcmBytes;
    final src = ByteData.sublistView(wav.pcmBytes);
    final frameBytes = wav.channels * (wav.bitsPerSample ~/ 8);
    if (frameBytes <= 0) return Uint8List(0);
    final frameCount = wav.pcmBytes.lengthInBytes ~/ frameBytes;
    final out = Uint8List(frameCount * 2);
    final dst = ByteData.sublistView(out);
    for (var f = 0; f < frameCount; f++) {
      var sum = 0.0;
      for (var c = 0; c < wav.channels; c++) {
        final pos = f * frameBytes + c * (wav.bitsPerSample ~/ 8);
        if (wav.bitsPerSample == 16 && pos + 2 <= src.lengthInBytes) {
          sum += src.getInt16(pos, Endian.little) / 32768.0;
        } else if (wav.bitsPerSample == 32 && pos + 4 <= src.lengthInBytes) {
          sum += src.getFloat32(pos, Endian.little);
        }
      }
      final mono = (sum / wav.channels).clamp(-1.0, 1.0);
      dst.setInt16(f * 2, (mono * 32767).round(), Endian.little);
    }
    return out;
  }

  /// Builds a valid 16-bit mono PCM RIFF/WAVE file from [items].
  static Uint8List stitchToMono16BitWav(
    List<WavExportItem> items, {
    int sentenceGapMs = defaultSentenceGapMs,
    int sectionGapMs = defaultSectionGapMs,
  }) {
    final segments = <Uint8List>[];
    var sampleRate = defaultSampleRate;
    var totalDataBytes = 0;

    for (var i = 0; i < items.length; i++) {
      final parsed = parseWav(items[i].wavBytes);
      if (parsed == null) continue;
      if (segments.isEmpty) sampleRate = parsed.sampleRate;
      final mono = toMono16Bit(parsed);
      if (mono.isEmpty) continue;
      if (segments.isNotEmpty) {
        final gapMs = items[i].isSectionBoundary ? sectionGapMs : sentenceGapMs;
        final silenceBytes = (sampleRate * gapMs ~/ 1000) * 2;
        if (silenceBytes > 0) {
          segments.add(Uint8List(silenceBytes));
          totalDataBytes += silenceBytes;
        }
      }
      segments.add(mono);
      totalDataBytes += mono.lengthInBytes;
    }

    final result = Uint8List(44 + totalDataBytes);
    final header = ByteData.sublistView(result, 0, 44);
    // "RIFF"
    header.setUint32(0, 0x52494646, Endian.big);
    header.setUint32(4, 36 + totalDataBytes, Endian.little);
    // "WAVE"
    header.setUint32(8, 0x57415645, Endian.big);
    // "fmt "
    header.setUint32(12, 0x666d7420, Endian.big);
    header.setUint32(16, 16, Endian.little); // PCM fmt chunk size
    header.setUint16(20, 1, Endian.little); // PCM format = 1
    header.setUint16(22, 1, Endian.little); // mono = 1 channel
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, sampleRate * 2, Endian.little); // byteRate
    header.setUint16(32, 2, Endian.little); // blockAlign
    header.setUint16(34, 16, Endian.little); // bitsPerSample
    // "data"
    header.setUint32(36, 0x64617461, Endian.big);
    header.setUint32(40, totalDataBytes, Endian.little);

    var writeOffset = 44;
    for (final seg in segments) {
      result.setRange(writeOffset, writeOffset + seg.lengthInBytes, seg);
      writeOffset += seg.lengthInBytes;
    }
    return result;
  }

  static String buildFileName(String paperTitle, String modeLabel) {
    final safeTitle = paperTitle
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9\-_ ]+'), '')
        .replaceAll(RegExp(r'\s+'), '-')
        .toLowerCase();
    final base = safeTitle.isEmpty
        ? 'research-paper'
        : safeTitle.length > 48
        ? safeTitle.substring(0, 48)
        : safeTitle;
    final mode = modeLabel.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '-');
    return '$base-$mode.wav';
  }
}
