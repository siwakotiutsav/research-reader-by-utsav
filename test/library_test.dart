import 'package:research_reader/features/catalog.dart';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/data/library.dart';
import 'package:research_reader/domain/paper.dart';

void main() {
  test('migrate, tag, rename, reopen, restore and reject damage', () async {
    final root = Directory.systemTemp.createTempSync();
    addTearDown(() => root.deleteSync(recursive: true));
    var db = Library(root);
    final f = File('${root.path}/source')..writeAsStringSync('abc');
    final id = await digest(f);
    final p = Paper({
      'id': id,
      'title': 'Gravity',
      'blocks': [
        {'text': 'quantized', 'page': 1},
      ],
      'labels': ['A', 'B'],
      'path': f.path,
    });
    db.groups = {
      'A': {},
      'B': {'parent': 'A'},
    };
    p.mark(0)['note'] = 'result';
    db.save(p);
    db.save(p);
    db.rename('A', 'C');
    db.assign(p, "C", false);
    expect(db.list("C", "quant", "title").single.id, id);
    db.assign(p, "C", true);
    p.data["authors"] = "Tester";
    db.save(p);
    expect(db.find("Tester").single.id, id);
    expect(db.groups['B']['parent'], 'C');
    expect(db.find('quant result').single.labels, contains('C'));
    p.data['chunk'] = 3;
    db.save(p, index: false);
    final older = File('${root.path}/${'a' * 64}.wav')
      ..writeAsStringSync('1234');
    final recent = File('${root.path}/${'b' * 64}.wav')
      ..writeAsStringSync('1234');
    db.touchAudio(older, budget: 6);
    db.touchAudio(recent, budget: 6);
    expect(older.existsSync(), false);
    expect(recent.existsSync(), true);
    final backup = await db.backup(root);
    db.db.dispose();
    db = Library(root);
    expect(db.papers[id]!.data['chunk'], 3);
    expect(db.db.userVersion, 3);
    expect(db.papers[id]!.markdown(), contains('result'));
    await db.restore(backup);
    expect(db.find('Gravity').length, 1);
    File('${backup.path}/$id.pdf').writeAsStringSync('broken');
    await expectLater(db.restore(backup), throwsFormatException);
    expect(db.papers.length, 1);
    db.db.dispose();
  });
}
