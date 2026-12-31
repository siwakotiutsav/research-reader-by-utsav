import 'dart:typed_data';

/// Duration-based reserve. A cached chunk beyond a hole cannot prevent a stall.
///
/// Tracks actual PCM/WAV durations (`samples / sampleRate`) for every ready
/// chunk so the producer-consumer lookahead loop always targets at least
/// **4 chunks** OR **35 seconds** of contiguous audio ahead of playback.
class SpeechBuffer {
  static const int openingMs = 15000;
  static const int minTargetMs = 35000;
  static const int minChunksAhead = 4;
  static const Duration deadline = Duration(seconds: 20);
  static const int maxSegments = 32;

  final Map<int, int> durations = {};
  double? realTimeFactor;
  int misses = 0;

  void observe(int index, int audioMs, int elapsedMs) {
    if (audioMs <= 0) return;
    durations[index] = audioMs;
    if (elapsedMs > 0) {
      final sample = elapsedMs / audioMs;
      realTimeFactor = realTimeFactor == null
          ? sample
          : 0.75 * realTimeFactor! + 0.25 * sample;
    }
  }

  /// Records a known PCM/WAV duration (e.g. hydrated from disk cache) without
  /// affecting the real-time synthesis speed estimate.
  void recordDuration(int index, int audioMs) {
    if (audioMs > 0) durations[index] = audioMs;
  }

  int get targetMs {
    final ratio = realTimeFactor ?? 0.5;
    if (ratio >= 0.85 || misses > 0) return 60000;
    return ratio >= 0.45 ? 45000 : minTargetMs;
  }

  /// Number of contiguous synthesized chunks ready starting at [first].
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

  /// Total contiguous milliseconds ready starting at [first], optionally
  /// including [activeRemainingMs] from the currently playing chunk.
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
      ms += durations[i] ?? 0;
    }
    return ms;
  }

  /// Whether the background Kokoro producer loop should keep synthesizing ahead.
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

  /// Computes exact PCM/WAV duration in milliseconds by walking RIFF chunks.
  static int wavDurationMs(Uint8List bytes) {
    if (bytes.lengthInBytes < 44) return 0;
    final view = ByteData.sublistView(bytes);
    // "RIFF" = 0x52494646, "WAVE" = 0x57415645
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
