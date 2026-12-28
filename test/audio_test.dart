import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/platform/speech.dart';

void main() {
  test(
    'real offline WAV, cache reuse and ffplay output',
    () async {
      final d = Directory.systemTemp.createTempSync();
      addTearDown(() => d.deleteSync(recursive: true));
      final s = Synthesis(d);
      final f = await s.render('Research Reader', {});
      expect(String.fromCharCodes(f.readAsBytesSync().take(4)), 'RIFF');
      expect(f.lengthSync(), greaterThan(10000));
      final stamp = f.statSync().modified;
      expect(
        (await s.render('Research Reader', {})).statSync().modified,
        stamp,
      );
      await WavePlayer().play(f, 0.6);
    },
    skip: Platform.environment['SDL_AUDIODRIVER'] != 'dummy',
  );
}
