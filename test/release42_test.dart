import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/audio_player/speech_buffer.dart';
import 'package:research_reader/core/models/app_settings.dart';
import 'package:research_reader/reading_engine/citation_filter.dart';
import 'package:research_reader/reading_engine/pronunciation_dictionary.dart';
import 'package:research_reader/reading_engine/scientific_number_normalizer.dart';

void main() {
  test('Measurement units, index notation, confidence bounds and overrides survive', () {
    const n = ScientificNumberNormalizer();
    const c = CitationFilter();
    expect(c.filter('CI [1, 8] and x[2] [13–15].'), 'CI [1, 8] and x[2].');
    expect(n.normalizeForSpeech('3 T at 5 MeV and 7 mGy'), contains('tesla'));
    expect(n.normalizeForSpeech('5 MeV'), contains('mega electron volts'));
    expect(n.normalizeForSpeech('7 mGy'), contains('milligray'));
    expect(n.normalizeForSpeech('9 m/s²'), contains('meters per second'));
    expect(
      const PronunciationDictionary().apply(
        'DFT by Nyquist',
        customOverrides: {'Nyquist': 'Nye quist'},
      ),
      'D F T by Nye quist',
    );
  });
  test(
    'Only count contiguous measured durations and exclude pauses from RTF',
    () {
      final b = SpeechBuffer();
      b.observe(0, 1500, 500, silenceMs: 500);
      b.recordDuration(2, 3000);
      expect(b.realTimeFactor, .5);
      expect(b.contiguousMs(0, 3, (_) => true), 1500);
    },
  );
  test(
    'Existing explicit battery preferences survive, table ranges are opt-in',
    () {
      const settings = NarrationSettings(
        smartPreparation: false,
        includeTableRanges: true,
      );
      final restored = NarrationSettings.fromJson(settings.toJson());
      expect(restored.smartPreparation, isFalse);
      expect(restored.includeTableRanges, isTrue);
      expect(const AppSettings().narration.includeTableRanges, isFalse);
    },
  );
}
