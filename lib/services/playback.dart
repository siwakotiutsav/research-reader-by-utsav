import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../domain/paper.dart';
import '../platform/speech.dart';
import 'narration.dart';

List<String> chunks(String s) {
  final result = <String>[];
  while (s.length > 180) {
    var cut = s.lastIndexOf(RegExp(r'[.!?;] '), 178) + 1;
    if (cut < 40) {
      cut = s.lastIndexOf(' ', 180);
    }
    if (cut < 1) {
      cut = 180;
    }
    result.add(s.substring(0, cut));
    s = s.substring(cut).trimLeft();
  }
  if (s.isNotEmpty) {
    result.add(s);
  }
  return result;
}

class Playback {
  Playback(this.voice, this.changed, this.failure);
  final Speech voice;
  final void Function(Paper) changed;
  final void Function(Object) failure;
  int epoch = 0;
  bool playing = false;
  Paper? current;
  Future<void> pause() async {
    if (playing && current != null && voice is TimedSpeech) {
      final ms = (voice as TimedSpeech).elapsed;
      if (ms > 0) current!.data['offset'] = ms;
    }
    epoch++;
    playing = false;
    if (current != null) {
      changed(current!);
    }
    await voice.stop();
  }

  void jump(Paper p, int index, Json options, {int chunk = 0, bool? play}) {
    final resume = play ?? playing;
    epoch++;
    playing = false;
    p.data
      ..['index'] = index.clamp(0, p.blocks.length - 1)
      ..['chunk'] = chunk
      ..['offset'] = 0
      ..['done'] = false;
    current = p;
    changed(p);
    if (resume) {
      start(p, options);
    } else {
      voice.stop();
    }
  }

  List<int> sequence(Paper p) {
    final selected = p.data['selected'] as List?;
    return [
      for (final (i, b) in p.blocks.indexed)
        if (i == 0 || selected == null || selected.contains(b['section'])) i,
    ];
  }

  Future<void> start(Paper p, Json options) async {
    final token = ++epoch;
    playing = true;
    current = p;
    try {
      await voice.stop();
      if (token != epoch) return;
      final order = sequence(p).where((i) => i >= p.index).toList();
      for (final (j, i) in order.indexed) {
        final parts = chunks(spoken(p.blocks[i], options));
        if (j + 1 < order.length) {
          final next = chunks(spoken(p.blocks[order[j + 1]], options));
          if (next.isNotEmpty) {
            unawaited(voice.prepare(next.first, options).catchError((_) {}));
          }
        }
        for (
          int c = i == p.index ? (p.data['chunk'] ?? 0) : 0;
          c < parts.length;
          c++
        ) {
          if (token != epoch) return;
          p.data
            ..['index'] = i
            ..['chunk'] = c;
          final clip = sha256
              .convert(
                utf8.encode(
                  '${options['voice']}|${options['speed']}|${parts[c]}',
                ),
              )
              .toString();
          if (p.data['clip'] != clip) p.data['offset'] = 0;
          p.data['clip'] = clip;
          changed(p);
          await voice.say(parts[c], {
            ...options,
            'offset': p.data['offset'] ?? 0,
          });
          if (token == epoch) p.data['offset'] = 0;
          if (token != epoch) return;
        }
      }
      if (p.data['selected'] == null) {
        p.data['done'] = true;
      }
      p.data['chunk'] = 0;
    } catch (e) {
      if (token == epoch) {
        failure(e);
      }
    } finally {
      if (token == epoch) {
        playing = false;
        changed(p);
      }
    }
  }

  void seek(Paper p, int delta, Json options) {
    int i = p.index, c = (p.data['chunk'] ?? 0) + delta;
    if (c < 0 && i > 0) {
      i--;
      c = chunks(spoken(p.blocks[i], options)).length - 1;
    } else if (c >= chunks(spoken(p.blocks[i], options)).length) {
      i++;
      c = 0;
    }
    jump(p, i, options, chunk: c < 0 ? 0 : c);
  }
}
