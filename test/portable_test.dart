import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/data/library.dart';
import 'package:research_reader/data/portable.dart';
import 'package:research_reader/domain/paper.dart';

void main() {
  test(
    'merge marks and positions, ZIP round trip and reject traversal',
    () async {
      final home = Directory.systemTemp.createTempSync();
      final db = Library(home);
      addTearDown(() {
        db.db.dispose();
        home.deleteSync(recursive: true);
      });
      Future<Paper> add(String name) async {
        final source = File('test/fixtures/$name.pdf');
        final p = Paper({
          'id': await digest(source),
          'title': name,
          'labels': <String>[],
          'blocks': [
            {'text': name, 'page': 1},
            {'text': 'Discussion', 'page': 1},
          ],
        });
        await source.copy(db.file(p).path);
        db.save(p);
        return p;
      }

      final keep = await add('study'), other = await add('scan');
      keep.mark(1)['note'] = 'first';
      other.mark(1)
        ..['note'] = 'second'
        ..['Highlight'] = true;
      other.mark(0)['note'] = 'unmatched';
      other.data['index'] = 1;
      db.merge(keep, other);
      expect(keep.index, 1);
      expect(keep.mark(1)['note'], 'first\n\nsecond');
      expect(other.data['trash'], true);
      final zip = File('${home.path}/test.zip');
      await db.exportZip(zip);
      keep.data['notes'] = 'changed';
      db.save(keep);
      await db.importZip(zip);
      expect(db.find('unmatched').map((p) => p.id), contains(keep.id));
      expect(db.papers[keep.id]!.mark(1)['Highlight'], true);
      final unsafe = Archive()..addFile(ArchiveFile.string('../escape', 'a'));
      zip.writeAsBytesSync(ZipEncoder().encode(unsafe));
      await expectLater(db.importZip(zip), throwsFormatException);
      expect(db.papers.length, 2);
    },
  );
}
