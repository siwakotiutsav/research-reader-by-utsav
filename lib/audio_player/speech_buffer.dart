/// Duration-based reserve. A cached chunk beyond a hole cannot prevent a stall.
class SpeechBuffer {
  static const openingMs = 15000;
  static const deadline = Duration(seconds: 20);
  static const maxSegments = 32;
  final Map<int, int> durations = {};
  double? realTimeFactor;
  int misses = 0;

  void observe(int index, int audioMs, int elapsedMs) {
    if (audioMs <= 0) return;
    durations[index] = audioMs;
    final sample = elapsedMs / audioMs;
    realTimeFactor = realTimeFactor == null
        ? sample
        : .75 * realTimeFactor! + .25 * sample;
  }

  int get targetMs {
    final ratio = realTimeFactor ?? .5;
    if (ratio >= .85 || misses > 0) return 60000;
    return ratio >= .45 ? 40000 : 25000;
  }

  int contiguousMs(int first, int length, bool Function(int) ready) {
    var ms = 0;
    for (
      var i = first;
      i < length && i < first + maxSegments && ready(i);
      i++
    ) {
      ms += durations[i] ?? 0;
    }
    return ms;
  }
}
