import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:just_audio/just_audio.dart';
import '../domain/paper.dart';
import 'models.dart';
import 'speech.dart';

class LocalVoice implements Speech, TimedSpeech {
  LocalVoice(this.system, Directory root, this.touch)
    : models = Directory('${root.path}/voices'),
      cache = Directory('${root.path}/audio');
  final Directory models, cache;
  final void Function(File) touch;
  bool mobilePlaying = false;
  @override
  int get elapsed =>
      mobilePlaying ? native!.position.inMilliseconds : desktop.elapsed;
  final Speech system;
  final worker = NeuralWorker();
  final desktop = WavePlayer();
  AudioPlayer? native;
  int epoch = 0;
  final pending = <String, Future<File>>{};
  @override
  Future<List<String>> voices() async => [
    for (final m in Model.values)
      if (m.folder(models).existsSync()) ...m.voices,
    ...await system.voices(),
  ];
  Future<File> render(String text, Json options) {
    final String name = options['voice'];
    final model = Model.from(name)!;
    final double speed = (options['speed'] ?? 1.0).toDouble();
    final key = sha256
        .convert(utf8.encode('${model.hash}|$name|$speed|$text'))
        .toString();
    return pending.putIfAbsent(key, () async {
      try {
        if (!await model.folder(models).exists()) {
          throw StateError('Install ${model.label} in Settings');
        }
        await cache.create(recursive: true);
        final output = File('${cache.path}/$key.wav');
        if (await output.exists() && await output.length() > 44) return output;
        final tmp = File('${output.path}.part');
        await worker.submit(
          model.folder(models).path,
          text,
          model.voices.indexOf(name),
          speed,
          tmp.path,
        );
        return await tmp.rename(output.path);
      } finally {
        pending.remove(key);
      }
    });
  }

  @override
  Future<void> say(String text, Json options) async {
    final token = ++epoch;
    final File audio;
    if (Model.from(options['voice']) != null) {
      audio = await render(text, options);
    } else if (system is LinuxSpeech) {
      audio = await (system as LinuxSpeech).generator.render(text, options);
    } else {
      await system.say(text, options);
      return;
    }
    touch(audio);
    final int offset = options['offset'] ?? 0;
    if (token != epoch) return;
    final double volume = options['volume'] ?? 1.0;
    if (Platform.isAndroid || Platform.isMacOS) {
      final player = native ??= AudioPlayer();
      await player.setVolume(volume);
      if (token != epoch) return;
      await player.setFilePath(audio.path);
      if (token != epoch) return;
      if (offset > 0) await player.seek(Duration(milliseconds: offset));
      if (token != epoch) return;
      mobilePlaying = true;
      try {
        await player.play();
      } finally {
        if (token == epoch) mobilePlaying = false;
      }
    } else {
      await desktop.play(audio, volume, offset);
    }
  }

  @override
  Future<void> stop() async {
    epoch++;
    mobilePlaying = false;
    desktop.stop();
    await native?.stop();
    await system.stop();
  }

  @override
  Future<void> prepare(String text, Json options) async {
    if (Model.from(options['voice']) == null) {
      if (system is LinuxSpeech) {
        touch(await (system as LinuxSpeech).generator.render(text, options));
      } else {
        await system.prepare(text, options);
      }
    } else {
      touch(await render(text, options));
    }
  }

  Future<void> remove(Model m) async {
    await stop();
    await Future.wait(pending.values.toList());
    await worker.release();
    await m.folder(models).delete(recursive: true);
  }
}
