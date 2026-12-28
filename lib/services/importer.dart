import 'dart:io';
import 'package:path/path.dart' as path;
import 'package:pdfrx/pdfrx.dart';
import '../domain/paper.dart';
import '../data/library.dart';

abstract interface class Parser {
  Future<Json> parse(PdfDocument doc, String fallback);
}

class Importer {
  final Library library;
  final Parser parser;
  Importer(this.library, this.parser);
  Future<Paper> add(
    File src, {
    bool linked = false,
    PdfPasswordProvider? password,
  }) async {
    if (await src.length() < 8 ||
        !String.fromCharCodes(
          await src.openRead(0, 5).first,
        ).startsWith('%PDF-')) {
      throw const FormatException('Missing PDF signature');
    }
    final id = await digest(src);
    final known = library.papers[id];
    if (known != null) {
      return known;
    }
    final doc = await PdfDocument.openFile(
      src.path,
      passwordProvider: password,
    );
    try {
      if (doc.pages.isEmpty) {
        throw const FormatException('Empty PDF');
      }
      final p = Paper({
        ...await parser.parse(doc, path.basenameWithoutExtension(src.path)),
        'id': id,
        'labels': [],
        'pages': doc.pages.length,
        'imported': DateTime.now().toIso8601String(),
        if (linked) 'path': src.absolute.path,
      });
      if (!linked) {
        final dst = library.file(p);
        final tmp = await src.copy('${dst.path}.part');
        if (await digest(tmp) != id) {
          throw const FormatException('Source changed during import');
        }
        await tmp.rename(dst.path);
      }
      library.save(p);
      return p;
    } finally {
      await doc.dispose();
    }
  }
}
