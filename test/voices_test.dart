import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/platform/models.dart';

void main() {
  final source = Platform.environment['VOICE_FIXTURES'];
  test(
    'verify, unpack and synthesize both offline models',
    () async {
      final dir = Directory.systemTemp.createTempSync();
      final worker = NeuralWorker();
      addTearDown(() async {
        await worker.release();
        await dir.delete(recursive: true);
      });
      for (final m in Model.values) {
        await m.install(File('$source/${m.slug}.tar.bz2'), dir);
        final out = File('${dir.path}/${m.name}.wav');
        await worker.submit(
          m.folder(dir).path,
          'The study included one hundred participants.',
          m.count - 1,
          1,
          out.path,
        );
        expect(out.lengthSync(), greaterThan(12000));
        expect(String.fromCharCodes(out.readAsBytesSync().take(4)), 'RIFF');
      }
    },
    skip: source == null,
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
