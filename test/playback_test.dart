import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/domain/paper.dart';
import 'package:research_reader/services/playback.dart';
import 'package:research_reader/platform/speech.dart';

class Gate implements Speech {
  final calls = <String>[];
  Completer<void>? pending;
  @override
  Future<void> say(String text, Json options) async {
    calls.add(text);
    pending = Completer();
    await pending!.future;
  }

  @override
  Future<void> stop() async {
    pending?.complete();
    pending = null;
  }

  @override
  Future<void> prepare(String text, Json options) async {}
  @override
  Future<List<String>> voices() async => [];
}

void main() {
  test('pause cancels continuation and resume keeps position', () async {
    final g = Gate();
    final p = Paper({
      'blocks': [
        {'text': 'Paper'},
        {'text': 'Discussion'},
        {'text': 'x = 2'},
      ],
    });
    final q = Playback(g, (_) {}, (e) => fail('$e'));
    expect(chunks('word ' * 170).every((s) => s.length <= 180), true);
    final first = q.start(p, {});
    await Future<void>.delayed(Duration.zero);
    await q.pause();
    await first;
    expect(g.calls, ['Paper']);
    q.jump(p, 1, {});
    final second = q.start(p, {});
    await Future<void>.delayed(Duration.zero);
    expect(p.index, 1);
    await g.stop();
    await second;
    expect(g.calls, ['Paper', 'Discussion']);
    expect(p.data['done'], true);
  });
}
