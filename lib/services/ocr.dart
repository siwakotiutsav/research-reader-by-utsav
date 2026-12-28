import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'package:pdfrx/pdfrx.dart';

// Tesseract receives only an in-memory grayscale page, never a document path.
Future<PdfPageRawText?> recognize(PdfPage page) async {
  if (Platform.isAndroid || Platform.isIOS) return null;
  final scale = min(3.0, 2600 / max(page.width, page.height));
  final image = await page.render(
    fullWidth: page.width * scale,
    fullHeight: page.height * scale,
    backgroundColor: 0xffffffff,
  );
  if (image == null) return null;
  final width = image.width, height = image.height;
  late final Uint8List pixels;
  try {
    pixels = Uint8List.fromList(image.pixels);
  } finally {
    image.dispose();
  }
  return Isolate.run(() => _read(pixels, width, height, scale));
}

Future<PdfPageRawText?> _read(
  Uint8List rgba,
  int w,
  int h,
  double scale,
) async {
  final gray = Uint8List(w * h);
  for (int i = 0; i < gray.length; i++) {
    final k = i * 4;
    gray[i] = (rgba[k] * 29 + rgba[k + 1] * 150 + rgba[k + 2] * 77) >> 8;
  }
  late final Process p;
  try {
    p = await Process.start('tesseract', [
      'stdin',
      'stdout',
      '-l',
      'eng',
      '--dpi',
      '216',
      'tsv',
    ]);
  } on ProcessException {
    return null;
  }
  final result = p.stdout.transform(utf8.decoder).join();
  p.stderr.drain<void>();
  p.stdin
    ..add(ascii.encode('P5\n$w $h\n255\n'))
    ..add(gray);
  await p.stdin.close();
  if (await p.exitCode.timeout(
        const Duration(seconds: 90),
        onTimeout: () {
          p.kill();
          return -1;
        },
      ) !=
      0) {
    return null;
  }
  final text = StringBuffer();
  final boxes = <PdfRect>[];
  String? last;
  for (final row in const LineSplitter().convert(await result)) {
    final cols = row.split('\t');
    if (cols.length < 12 || cols[0] != '5' || cols[11].trim().isEmpty) continue;
    final key = cols.sublist(1, 5).join('.');
    final x = int.parse(cols[6]) / scale, y = (h - int.parse(cols[7])) / scale;
    final rect = PdfRect(
      x,
      y,
      x + int.parse(cols[8]) / scale,
      y - int.parse(cols[9]) / scale,
    );
    if (last != null) {
      text.write(last == key ? ' ' : '\n');
      boxes.add(PdfRect(x, y, x, y));
    }
    last = key;
    text.write(cols[11]);
    boxes.addAll(List.filled(cols[11].length, rect));
  }
  return text.isEmpty ? null : PdfPageRawText(text.toString(), boxes);
}
