import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive_io.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as onnx;
import '../data/library.dart';

enum Model {
  piper(
    'Piper Lessac',
    'vits-piper-en_US-lessac-medium-int8',
    20969179,
    'f1c6d0295cf16087b05f80fdca5b44daca5cd78e2c425d419a42ba34929805f9',
    1,
  ),
  kokoro(
    'Kokoro',
    'kokoro-int8-en-v0_19',
    103248205,
    'c9f0dd393615805b0bab050c340834d5e684e732aec91c0e860cd30e982c08bd',
    11,
  );

  const Model(this.label, this.slug, this.bytes, this.hash, this.count);
  final String label, slug, hash;
  final int bytes, count;
  List<String> get voices => List.generate(count, (i) => '$label ${i + 1}');
  Directory folder(Directory home) => Directory('${home.path}/$slug');
  static Model? from(String? voice) =>
      Model.values.where((m) => m.voices.contains(voice)).firstOrNull;
  Future<void> download(Directory home, void Function(double) progress) async {
    await home.create(recursive: true);
    final temp = await home.createTemp('download-');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    try {
      final target = File('${temp.path}/model.tar.bz2');
      final request = await client.getUrl(
        Uri.https(
          'github.com',
          'k2-fsa/sherpa-onnx/releases/download/tts-models/$slug.tar.bz2',
        ),
      );
      final response = await request.close();
      if (response.statusCode != 200) {
        throw HttpException('Download returned ${response.statusCode}');
      }
      final sink = target.openWrite();
      int received = 0;
      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 45),
        )) {
          received += chunk.length;
          if (received > bytes) {
            throw const FormatException('Unexpected model size');
          }
          sink.add(chunk);
          progress(received / bytes);
        }
      } finally {
        await sink.close();
      }
      await install(target, home);
    } finally {
      client.close(force: true);
      await temp.delete(recursive: true);
    }
  }

  Future<void> install(File source, Directory home) async {
    if (await source.length() != bytes || await digest(source) != hash) {
      throw const FormatException('Voice checksum mismatch');
    }
    await home.create(recursive: true);
    final stage = await home.createTemp('install-');
    try {
      await Isolate.run(() => unpack(source, stage));
      await folder(stage).rename(folder(home).path);
    } finally {
      await stage.delete(recursive: true);
    }
  }

  void unpack(File source, Directory stage) {
    final tar = '${stage.path}/archive.tar';
    final input = InputFileStream(source.path);
    final out = OutputFileStream(tar);
    try {
      BZip2Decoder().decodeStream(input, out);
    } finally {
      out.closeSync();
      input.closeSync();
    }
    final stream = InputFileStream(tar);
    try {
      for (final item in TarDecoder().decodeStream(stream)) {
        if (!item.isFile) continue;
        if (!item.name.startsWith('$slug/') ||
            item.isSymbolicLink ||
            item.name.contains('..') ||
            item.name.contains('\\')) {
          throw const FormatException('Unsafe model entry');
        }
        final file = File('${stage.path}/${item.name}')
          ..createSync(recursive: true);
        final sink = OutputFileStream(file.path);
        try {
          item.writeContent(sink);
        } finally {
          sink.closeSync();
        }
      }
    } finally {
      stream.closeSync();
    }
  }
}

// Serial worker retains one model. Switching packs releases the previous one.
class NeuralWorker {
  Future<SendPort>? _channel;
  Future<SendPort> _spawn() async {
    final ready = ReceivePort();
    await Isolate.spawn(_serve, ready.sendPort);
    try {
      return await ready.first as SendPort;
    } finally {
      ready.close();
    }
  }

  Future<void> submit(
    String? path,
    String text,
    int speaker,
    double speed,
    String output,
  ) async {
    final port = await (_channel ??= _spawn());
    final reply = ReceivePort();
    port.send((reply.sendPort, path, text, speaker, speed, output));
    try {
      final error = await reply.first.timeout(const Duration(minutes: 3));
      if (error != null) throw StateError(error as String);
    } finally {
      reply.close();
    }
  }

  Future<void> release() async {
    if (_channel != null) await submit(null, '', 0, 1, '');
  }

  static void _serve(SendPort ready) {
    final queue = ReceivePort();
    ready.send(queue.sendPort);
    onnx.OfflineTts? engine;
    String? active;
    queue.listen((dynamic data) {
      final (reply, path, text, speaker, speed, output) =
          data as (SendPort, String?, String, int, double, String);
      try {
        if (active != path) {
          engine?.free();
          engine = null;
          active = null;
          if (path != null) {
            onnx.initBindings(
              Platform.isLinux && Platform.environment['VOICE_FIXTURES'] == null
                  ? '${File(Platform.resolvedExecutable).parent.path}/lib'
                  : null,
            );
            final tokens = '$path/tokens.txt', dir = '$path/espeak-ng-data';
            final model = path.endsWith(Model.kokoro.slug)
                ? onnx.OfflineTtsModelConfig(
                    debug: false,
                    numThreads: 2,
                    kokoro: onnx.OfflineTtsKokoroModelConfig(
                      model: '$path/model.int8.onnx',
                      voices: '$path/voices.bin',
                      tokens: tokens,
                      dataDir: dir,
                    ),
                  )
                : onnx.OfflineTtsModelConfig(
                    debug: false,
                    numThreads: 2,
                    vits: onnx.OfflineTtsVitsModelConfig(
                      model: '$path/en_US-lessac-medium.onnx',
                      tokens: tokens,
                      dataDir: dir,
                    ),
                  );
            engine = onnx.OfflineTts(onnx.OfflineTtsConfig(model: model));
            active = path;
          }
        }
        if (engine != null) {
          final audio = engine!.generate(
            text: text,
            sid: speaker,
            speed: speed,
          );
          if (audio.samples.isEmpty ||
              !onnx.writeWave(
                filename: output,
                samples: audio.samples,
                sampleRate: audio.sampleRate,
              )) {
            throw StateError('Empty synthesis');
          }
        }
        reply.send(null);
      } catch (e) {
        reply.send(e.toString());
      }
    });
  }
}
