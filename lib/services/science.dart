import 'ocr.dart';
import 'dart:isolate';
import 'dart:math';
import 'package:pdfrx/pdfrx.dart';
import '../domain/paper.dart';
import 'importer.dart';

class Line {
  Line(
    this.text,
    this.x,
    this.right,
    this.y,
    this.size,
    this.page,
    this.edge,
    this.height,
  );
  final double height;
  List<double> get box => [x, y / height, right, (y + size) / height];
  final String text;
  final double x, right, y, size;
  final int page;
  final bool edge;
}

List<Line> lines(PdfPageRawText raw, double width, double height, int page) {
  final rows = <Line>[];
  int start = 0;
  void flush(int end) {
    final text = raw.fullText.substring(start, end).trim();
    if (text.isEmpty) return;
    final boxes = raw.charRects
        .sublist(start, end)
        .where((b) => b.height > 0)
        .toList();
    if (boxes.isEmpty) return;
    final y = height - boxes.map((b) => b.top).reduce(max);
    rows.add(
      Line(
        text,
        boxes.first.left / width,
        boxes.last.right / width,
        y,
        boxes.map((b) => b.height).reduce(max),
        page,
        y < height * .08 || y > height * .92,
        height,
      ),
    );
  }

  final n = min(raw.fullText.length, raw.charRects.length);
  for (var i = 0; i < n; i++) {
    if ('\r\n'.contains(raw.fullText[i])) {
      flush(i);
      start = i + 1;
    } else if (i > start &&
        raw.charRects[i].left - raw.charRects[i - 1].right > width * .055) {
      flush(i);
      start = i;
    }
  }
  flush(n);
  rows.sort((a, b) => a.y.compareTo(b.y));
  if (rows.where((l) => l.x >= .48).length < 3 ||
      rows.where((l) => l.right < .51).length < 3) {
    return rows;
  }
  final result = <Line>[], pending = <Line>[];
  for (final l in rows) {
    if (l.x >= .48) {
      pending.add(l);
    } else {
      if (l.right > .53) {
        result.addAll(pending);
        pending.clear();
      }
      result.add(l);
    }
  }
  return [...result, ...pending];
}

final equation = RegExp(
  r'^(?:\$\$?.+\$\$?|\\(?:begin|frac|sum|int|left).*|(?![nNpP]\s*=)[a-zA-Zα-ωΑ-Ω](?:[0-9²_]|\([^)]*\))?\s*[=≈≤≥∝]\s*[^?!]+)$',
);
final abstract = RegExp(r'^abstract\b[\s:—.–-]*', caseSensitive: false);

class ScientificParser implements Parser {
  @override
  Future<Json> parse(PdfDocument doc, String fallback) async {
    final all = <Line>[];
    final scanned = <int>[], missing = <int>[];
    for (final page in doc.pages) {
      var raw = await page.loadText();
      if (raw == null || raw.fullText.trim().isEmpty) {
        raw = await recognize(page);
        if (raw == null) {
          missing.add(page.pageNumber);
        } else {
          scanned.add(page.pageNumber);
        }
      }
      if (raw != null) {
        all.addAll(lines(raw, page.width, page.height, page.pageNumber));
      }
    }
    final data = await Isolate.run(() => structure(all, fallback));
    return {...data, 'ocr': scanned, 'missing': missing};
  }
}

Json structure(List<Line> all, String fallback) {
  final repeats = <String, Set<int>>{};
  for (final l in all.where((l) => l.edge)) {
    (repeats[l.text] ??= {}).add(l.page);
  }
  final rows = all
      .where(
        (l) =>
            !(l.edge &&
                ((repeats[l.text]?.length ?? 0) > 1 ||
                    RegExp(r'^(Page )?\d+( / \d+)?$').hasMatch(l.text))),
      )
      .toList();
  final sizes = rows.map((l) => l.size).toList()..sort();
  final body = sizes.isEmpty ? 10 : sizes[sizes.length ~/ 2];
  final first = rows
      .take(6)
      .takeWhile((l) => !abstract.hasMatch(l.text) && l.page == 1)
      .toList();
  final titleLine = first.isEmpty
      ? null
      : first.reduce((a, b) => a.size >= b.size ? a : b);
  final titleLines = <Line>[if (titleLine != null) titleLine];
  if (titleLine != null && titleLine.size > body * 1.2) {
    for (final l in first.skip(first.indexOf(titleLine) + 1)) {
      if (l.size < titleLine.size * .9 ||
          l.y - titleLines.last.y > 2.2 * titleLine.size ||
          l.y <= titleLines.last.y) {
        break;
      }
      titleLines.add(l);
    }
  }
  final title = titleLines.isEmpty
      ? fallback
      : titleLines.map((l) => l.text).join(' ');
  final blocks = <Json>[
    {
      'kind': 'title',
      'boxes': [for (final line in titleLines) line.box],
      'page': 1,
      'text': title,
      'section': 0,
    },
  ];
  int section = 0;
  final abs = rows.indexWhere((l) => abstract.hasMatch(l.text));
  Line? prev;
  for (final (i, l) in rows.indexed) {
    var s = l.text;
    if (titleLines.contains(l) || s == title || (i < abs && l.page == 1)) {
      continue;
    }
    if (RegExp(
      r'^(?:\d+[. ]+)?(?:references|bibliography|literature cited|works cited)\s*:?$',
      caseSensitive: false,
    ).hasMatch(s)) {
      break;
    }
    String kind = 'body';
    if (abstract.hasMatch(s)) {
      section = blocks.length;
      blocks.add({
        'text': 'Abstract',
        'boxes': [l.box],
        'kind': 'heading',
        'page': l.page,
        'section': section,
      });
      s = s.replaceFirst(abstract, '').trim();
      prev = null;
      if (s.isEmpty) continue;
    }
    if (RegExp(r'^(?:\S+\s{2,}){2,}\S+').hasMatch(s) &&
        RegExp(r'\d').hasMatch(s)) {
      kind = 'table';
    } else if (l.edge &&
        l.size < body * .8 &&
        RegExp(r'^(?:\d+|[*†‡])\s+').hasMatch(s)) {
      kind = 'footnote';
    } else if (equation.hasMatch(s)) {
      kind = 'math';
    } else if (RegExp(
      r'^(?:Figure|Fig\.|Table)\s+\d+',
      caseSensitive: false,
    ).hasMatch(s)) {
      kind = 'caption';
    } else if (s.length < 110 &&
        !RegExp(r'[.!?]$').hasMatch(s) &&
        (RegExp(
              r'^(?:\d+(?:\.\d+)*\.?|[IVX]+\.?)\s+[A-Z]|^[A-Z][a-zA-Z-]*(?: [A-Z][a-zA-Z-]*){0,5}$',
            ).hasMatch(s) ||
            l.size > body * 1.16)) {
      kind = 'heading';
      section = blocks.length;
    }
    if (kind == 'body' &&
        blocks.last['kind'] == 'body' &&
        prev != null &&
        prev.page == l.page &&
        l.y > prev.y &&
        l.y - prev.y < 1.95 * body &&
        (l.x - prev.x).abs() < .018 &&
        !RegExp(r'[.?!:]$').hasMatch(prev.text)) {
      blocks.last['boxes'].add(l.box);
      final String old = blocks.last['text'];
      blocks.last['text'] = old.endsWith('-')
          ? old.substring(0, old.length - 1) + s
          : '$old $s';
    } else {
      blocks.add({
        'text': s,
        'boxes': [l.box],
        'kind': kind,
        'page': l.page,
        'section': section,
        'depth':
            RegExp(r'^\d+(\.\d+)*').firstMatch(s)?[0]?.split('.').length ?? 1,
      });
    }
    prev = l;
  }
  final raw = rows.map((l) => l.text).join('\n');
  return {
    'title': title,
    'blocks': blocks,
    'abstract': blocks
        .skipWhile((b) => b['text'] != 'Abstract')
        .skip(1)
        .takeWhile((b) => b['kind'] != 'heading')
        .map((b) => b['text'])
        .join(' '),
    'authors':
        RegExp(
          r'^Authors?\s*[:—-]\s*(.+)',
          multiLine: true,
          caseSensitive: false,
        ).firstMatch(raw)?[1] ??
        '',
    'journal':
        RegExp(
          r'^Journal\s*[:—-]\s*(.+)',
          multiLine: true,
          caseSensitive: false,
        ).firstMatch(raw)?[1] ??
        '',
    'year':
        RegExp(
          r'^(?:Published|Year)\s*[:—-]?\s*((?:19|20)\d\d)',
          multiLine: true,
          caseSensitive: false,
        ).firstMatch(raw)?[1] ??
        '',
    'doi': RegExp(r'10\.\d{4,9}/[^\s]+').firstMatch(raw)?[0] ?? '',
    'keywords':
        RegExp(
          r'Keywords?\s*[:—-]\s*(.+)',
          caseSensitive: false,
        ).firstMatch(raw)?[1] ??
        '',
    'fullText': all.map((l) => l.text).join('\n'),
  };
}
