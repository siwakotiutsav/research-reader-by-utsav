import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/speech_engine/tts_worker_isolate.dart';

void main() {
  group('v4.1.0 GPU-first execution provider & backend badges', () {
    test('prefers DirectML GPU on Windows Desktop with clean CPU fallback', () {
      expect(
        TtsWorkerIsolate.resolveExecutionProvider(
          isAndroid: false,
          isWindows: true,
          useExperimentalNnapi: false,
        ),
        'directml',
      );
      expect(
        TtsWorkerIsolate.formatBackendBadgeLabel('directml'),
        'Kokoro: DirectML GPU',
      );
      expect(
        TtsWorkerIsolate.formatBackendBadgeLabel('webgpu'),
        'Kokoro: WebGPU',
      );
      expect(
        TtsWorkerIsolate.formatBackendBadgeLabel('xnnpack'),
        'Kokoro: XNNPACK CPU',
      );
      expect(TtsWorkerIsolate.formatBackendBadgeLabel('cpu'), 'Kokoro: CPU');
    });
  });
}
