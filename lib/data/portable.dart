import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive_io.dart';
import 'library.dart';

Future<void> compressSnapshot(Directory dir, File dest) => Isolate.run(() {
  final zip = ZipFileEncoder()..create(dest.path);
  try {
    for (final file in dir.listSync(followLinks: false).whereType<File>()) {
      zip.addFileSync(file, file.uri.pathSegments.last);
    }
  } finally {
    zip.closeSync();
  }
});

Future<void> unpackSnapshot(File input, Directory dir) => Isolate.run(() {
  final stream = InputFileStream(input.path);
  try {
    final entries = ZipDecoder().decodeStream(stream);
    final names = <String>{};
    var bytes = 0;
    for (final item in entries) {
      bytes += item.size;
      if (!item.isFile ||
          item.isSymbolicLink ||
          !RegExp(r'^(library\.json|[0-9a-f]{64}\.pdf)$').hasMatch(item.name) ||
          !names.add(item.name) ||
          bytes > 2147483648) {
        throw const FormatException(
          'Invalid backup or unpacked size above 2 GiB',
        );
      }
      final output = OutputFileStream('${dir.path}/${item.name}');
      try {
        item.writeContent(output);
      } finally {
        output.closeSync();
      }
    }
    if (!names.contains('library.json')) {
      throw const FormatException('Missing library manifest');
    }
  } finally {
    stream.closeSync();
  }
});

extension Portable on Library {
  Future<void> exportZip(File dest) async {
    final temp = await Directory.systemTemp.createTemp('reader-export');
    try {
      await compressSnapshot(await backup(temp), dest);
    } finally {
      await temp.delete(recursive: true);
    }
  }

  Future<void> importZip(File input) async {
    final temp = await Directory.systemTemp.createTemp('reader-restore');
    try {
      await unpackSnapshot(input, temp);
      await restore(temp);
    } finally {
      await temp.delete(recursive: true);
    }
  }
}
