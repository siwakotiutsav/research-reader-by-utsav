import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/features/original.dart';
import 'package:research_reader/services/science.dart';
import 'package:research_reader/services/narration.dart';

void main() {
  test('multiline title, repeated margins and end matter across pages', () {
    Line row(String s, double y, {int page = 1, double size = 10}) =>
        Line(s, .1, .8, y, size, page, y < 50 || y > 750, 800);
    final data = structure([
      row('Running head', 20),
      row('A study of', 75, size: 20),
      row('unusual signals', 102, size: 20),
      row('Authors: B. Example', 145),
      row('Abstract', 175),
      row('The experiment included 128 people.', 200),
      row('1 Data', 240),
      row('The data were complete.', 270),
      row('1', 780),
      row('Running head', 20, page: 2),
      row('2.1 Discussion', 90, page: 2),
      row('The second result matters.', 120, page: 2),
      row('Works cited', 180, page: 2),
      row('Not narration.', 200, page: 2),
      row('2', 780, page: 2),
    ], 'fallback');
    expect(data['title'], 'A study of unusual signals');
    expect(data['authors'], 'B. Example');
    final blocks = data['blocks'] as List;
    expect(blocks.last['text'], 'The second result matters.');
    expect(blocks[blocks.length - 2]['depth'], 2);
    expect(blocks.map((b) => b['text']), isNot(contains('Running head')));
    expect(
      areas(blocks.first, const Rect.fromLTWH(10, 20, 500, 800)).first,
      const Rect.fromLTRB(60, 95, 410, 115),
    );
  });
  test('speech override leaves source and coordinates unchanged', () {
    final block = {
      'text': 'EEG [12].',
      'kind': 'body',
      'boxes': [
        [.1, .2, .5, .3],
      ],
      'override': 'Custom voice text',
    };
    expect(spoken(block, {}), 'Custom voice text');
    expect(block['text'], 'EEG [12].');
    expect(
      areas(
        block,
        const Rect.fromLTWH(0, 0, 100, 100),
      ).single.contains(const Offset(15, 25)),
      true,
    );
  });
}
