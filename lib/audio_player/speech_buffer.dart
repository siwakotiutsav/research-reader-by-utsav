import 'dart:typed_data';

/// Duration-based lookahead reserve for instant Priority 0 Kokoro playback.
///
/// Zero upfront reserve gate (`openingMs = 0`): pressing Play or tapping any
/// sentence cancels stale lookahead, synthesizes only that target sentence
/// immediately, and starts speaking the moment it finishes while the producer
/// fills up to **30 seconds** / **4 chunks** ahead.
class SpeechBuffer {
  static const int openingMs = 0;
  static const int minTargetMs = 30000;
  static const int minChunksAhead = 4;
  static const Duration deadline = Duration(seconds: 20);
  static const int maxSegments = 32;

  final Map<int, int> durations = {};
  double? realTimeFactor;
  int misses = 0;

  void observe(int index, int audioMs, int elapsedMs, {int silenceMs = 0}) {
    if (audioMs <= 0) return;
    durations[index] = audioMs;
    if (elapsedMs > 0 && audioMs > silenceMs) {
      final sample = elapsedMs / (audioMs - silenceMs);
      realTimeFactor = realTimeFactor == null
          ? sample
          : 0.75 * realTimeFactor! + 0.25 * sample;
    }
  }

  void recordDuration(int index, int audioMs) {
    if (audioMs > 0) durations[index] = audioMs;
  }

  int get targetMs {
    final ratio = realTimeFactor ?? 0.5;
    if (ratio >= 0.85 || misses > 0) return 60000;
    return ratio >= 0.45 ? 40000 : minTargetMs;
  }

  int contiguousChunkCount(int first, int length, bool Function(int) ready) {
    var count = 0;
    for (
      var i = first;
      i < length && i < first + maxSegments && ready(i);
      i++
    ) {
      count++;
    }
    return count;
  }

  int contiguousMs(
    int first,
    int length,
    bool Function(int) ready, {
    int activeRemainingMs = 0,
  }) {
    var ms = activeRemainingMs > 0 ? activeRemainingMs : 0;
    for (
      var i = first;
      i < length && i < first + maxSegments && ready(i);
      i++
    ) {
      final duration = durations[i] ?? 0;
      if (duration <= 0) break;
      ms += duration;
    }
    return ms;
  }

  bool needsMoreAhead(
    int first,
    int length,
    bool Function(int) ready, {
    int activeRemainingMs = 0,
  }) {
    final count = contiguousChunkCount(first, length, ready);
    if (first + count >= length || count >= maxSegments) return false;
    final ms = contiguousMs(
      first,
      length,
      ready,
      activeRemainingMs: activeRemainingMs,
    );
    return count < minChunksAhead || ms < targetMs;
  }

  static int wavDurationMs(Uint8List bytes) {
    if (bytes.lengthInBytes < 44) return 0;
    final view = ByteData.sublistView(bytes);
    if (view.getUint32(0, Endian.big) != 0x52494646 ||
        view.getUint32(8, Endian.big) != 0x57415645) {
      return 0;
    }
    var byteRate = 0;
    for (var offset = 12; offset + 8 <= bytes.lengthInBytes;) {
      final id = view.getUint32(offset, Endian.big);
      final size = view.getUint32(offset + 4, Endian.little);
      if (offset + 8 + size > bytes.lengthInBytes) return 0;
      if (id == 0x666d7420 && size >= 16) {
        final channels = view.getUint16(offset + 10, Endian.little);
        final sampleRate = view.getUint32(offset + 12, Endian.little);
        final declaredByteRate = view.getUint32(offset + 16, Endian.little);
        final bitsPerSample = view.getUint16(offset + 22, Endian.little);
        final computed = sampleRate * channels * (bitsPerSample ~/ 8);
        byteRate = computed > 0 ? computed : declaredByteRate;
      } else if (id == 0x64617461 && byteRate > 0) {
        return ((size * 1000) / byteRate).round();
      }
      offset += 8 + size + (size & 1);
    }
    return 0;
  }
}
