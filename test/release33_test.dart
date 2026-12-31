import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/audio_player/speech_buffer.dart';
import 'package:research_reader/audio_player/wav_exporter.dart';

Uint8List _makePcmWav({
  int sampleRate = 24000,
  int durationMs = 2000,
  int value = 1000,
}) {
  final sampleCount = (sampleRate * durationMs) ~/ 1000;
  final dataBytes = sampleCount * 2;
  final out = Uint8List(44 + dataBytes);
  final view = ByteData.sublistView(out);
  view.setUint32(0, 0x52494646, Endian.big); // RIFF
  view.setUint32(4, 36 + dataBytes, Endian.little);
  view.setUint32(8, 0x57415645, Endian.big); // WAVE
  view.setUint32(12, 0x666d7420, Endian.big); // fmt
  view.setUint32(16, 16, Endian.little);
  view.setUint16(20, 1, Endian.little); // PCM
  view.setUint16(22, 1, Endian.little); // mono
  view.setUint32(24, sampleRate, Endian.little);
  view.setUint32(28, sampleRate * 2, Endian.little);
  view.setUint16(32, 2, Endian.little);
  view.setUint16(34, 16, Endian.little);
  view.setUint32(36, 0x64617461, Endian.big); // data
  view.setUint32(40, dataBytes, Endian.little);
  for (var i = 0; i < sampleCount; i++) {
    view.setInt16(44 + i * 2, value, Endian.little);
  }
  return out;
}

void main() {
  test('SpeechBuffer computes real PCM WAV duration and enforces >=4 chunks / 35s lookahead', () {
    final wav = _makePcmWav(sampleRate: 24000, durationMs: 5000);
    expect(SpeechBuffer.wavDurationMs(wav), 5000);

    final buf = SpeechBuffer();
    expect(buf.targetMs, greaterThanOrEqualTo(35000));

    final ready = <int>{0, 1, 2};
    buf.recordDuration(0, 5000);
    buf.recordDuration(1, 5000);
    buf.recordDuration(2, 5000);

    // Includes active remaining time from currently playing chunk
    expect(
      buf.contiguousMs(0, 10, ready.contains, activeRemainingMs: 2500),
      17500,
    );
    expect(buf.contiguousChunkCount(0, 10, ready.contains), 3);
    expect(
      buf.needsMoreAhead(0, 10, ready.contains, activeRemainingMs: 2500),
      isTrue,
    );
  });

  test('WavExporter stitches segments into valid 16-bit mono PCM WAV with silence gaps', () {
    final a = _makePcmWav(sampleRate: 24000, durationMs: 1000, value: 1200);
    final b = _makePcmWav(sampleRate: 24000, durationMs: 1000, value: -1200);
    final merged = WavExporter.stitchToMono16BitWav(
      [
        WavExportItem(wavBytes: a),
        WavExportItem(wavBytes: b, isSectionBoundary: true),
      ],
      sentenceGapMs: 280,
      sectionGapMs: 600,
    );

    final parsed = WavExporter.parseWav(merged);
    expect(parsed, isNotNull);
    expect(parsed!.channels, 1);
    expect(parsed.bitsPerSample, 16);
    expect(parsed.sampleRate, 24000);
    // 1000ms + 600ms silence + 1000ms = 2600ms
    expect(SpeechBuffer.wavDurationMs(merged), 2600);
    expect(
      WavExporter.buildFileName('Sleep Study: 2026!', 'Summary'),
      'sleep-study-2026-summary.wav',
    );
  });
}
