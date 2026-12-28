import 'dart:convert';
import 'dart:io';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:crypto/crypto.dart';
import '../domain/paper.dart';

abstract interface class Speech {
  Future<List<String>> voices();
  Future<void> say(String text, Json options);
  Future<void> stop();
  Future<void> prepare(String text, Json options);
}

class Synthesis {
  Synthesis(this.directory);
  final Directory directory;
  final _pending = <String, Future<File>>{};
  Future<File> render(String text, Json options) {
    final voice = options['voice'] ?? 'en-us';
    final speed = ((options['speed'] ?? 1) * 165).round();
    final key = sha256.convert(utf8.encode('$voice:$speed:$text')).toString();
    return _pending.putIfAbsent(key, () async {
      try {
        await directory.create(recursive: true);
        final output = File('${directory.path}/$key.wav');
        if (await output.exists() && await output.length() > 44) return output;
        final tmp = File('${directory.path}/$key.part');
        final result = await Process.run('espeak-ng', [
          '-v',
          voice,
          '-s',
          '$speed',
          '-w',
          tmp.path,
          '--',
          text,
        ]);
        if (result.exitCode != 0 ||
            !await tmp.exists() ||
            await tmp.length() <= 44) {
          throw StateError('Cannot generate voice. Check eSpeak NG.');
        }
        return await tmp.rename(output.path);
      } finally {
        _pending.remove(key);
      }
    });
  }
}

abstract interface class TimedSpeech {
  int get elapsed;
}

class WavePlayer {
  final timer = Stopwatch();
  int start = 0, generation = 0;
  int get elapsed => active == null
      ? 0
      : start + (timer.elapsedMilliseconds - 250).clamp(0, 3600000);
  Process? active;
  Future<void> play(File f, double volume, [int offset = 0]) async {
    final token = ++generation;
    final p = await Process.start('ffplay', [
      '-nodisp',
      '-autoexit',
      '-loglevel',
      'error',
      if (offset > 0) ...['-ss', (offset / 1000).toString()],
      '-volume',
      (volume * 100).round().toString(),
      f.path,
    ]);
    if (token != generation) {
      p.kill();
      return;
    }
    active = p;
    timer
      ..reset()
      ..start();
    start = offset;
    p.stdout.drain<void>();
    final errors = p.stderr.transform(utf8.decoder).join();
    final code = await p.exitCode;
    if (active == p) {
      active = null;
      if (code != 0 || (await errors).isNotEmpty) {
        throw StateError(
          'Playback failed. Check your audio output and ffplay.',
        );
      }
    }
  }

  void stop() {
    generation++;
    timer.stop();
    active?.kill();
    active = null;
  }
}

class LinuxSpeech implements Speech {
  LinuxSpeech(this.generator);
  final Synthesis generator;
  final player = WavePlayer();
  int epoch = 0;
  @override
  Future<List<String>> voices() async => [
    'en-us',
    'en-gb',
    'en-sc',
    'en-us+f3',
    'en-gb+m3',
  ];
  @override
  Future<void> say(String text, Json options) async {
    final token = ++epoch;
    final file = await generator.render(text, options);
    if (token == epoch) {
      await player.play(file, options['volume'] ?? 1.0);
    }
  }

  @override
  Future<void> stop() async {
    epoch++;
    player.stop();
  }

  @override
  Future<void> prepare(String text, Json options) async {
    await generator.render(text, options);
  }
}

class SystemSpeech implements Speech {
  final engine = FlutterTts();
  final choices = <String, Map<String, String>>{};
  int epoch = 0;
  @override
  Future<List<String>> voices() async {
    for (final v in await engine.getVoices as List) {
      if (Platform.isAndroid && v['network_required'] != '0') continue;
      if (v['name'] == null || v['locale'] == null) continue;
      choices[v['name']] = {'name': v['name'], 'locale': v['locale']};
    }
    return choices.keys.toList();
  }

  @override
  Future<void> prepare(String text, Json options) async {
    if (choices.isEmpty) {
      await voices();
    }
  }

  @override
  Future<void> say(String text, Json options) async {
    final token = ++epoch;
    if (choices.isEmpty) {
      await voices();
    }
    final voice =
        choices[options['voice']] ??
        choices.values
            .where((v) => v['locale']!.startsWith('en'))
            .firstOrNull ??
        choices.values.firstOrNull;
    if (voice == null || await engine.setVoice(voice) != 1) {
      throw StateError('Install an offline voice in system settings.');
    }
    await engine.awaitSpeakCompletion(true);
    await engine.setSpeechRate(.5 * (options['speed'] ?? 1.0));
    await engine.setVolume(options['volume'] ?? 1.0);
    if (token == epoch && await engine.speak(text) != 1 && token == epoch) {
      throw StateError('Voice unavailable');
    }
  }

  @override
  Future<void> stop() async {
    epoch++;
    await engine.stop();
  }
}
