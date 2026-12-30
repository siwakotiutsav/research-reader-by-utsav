/// Only compare explicit, consistently delimited cells. Preserve source precision.
String tableRange(List<String> rows) {
  if (rows.length < 3) return '';
  final grid = rows
      .map(
        (r) => r
            .replaceAll(RegExp(r'^\||\|$'), '')
            .split('|')
            .map((s) => s.trim())
            .toList(),
      )
      .toList();
  final header = grid.first;
  if (header.length < 2 ||
      grid.any((r) => r.length != header.length || r.contains(''))) {
    return '';
  }
  for (var col = 1; col < header.length; col++) {
    final label = header[col];
    if (!RegExp('[A-Za-z]').hasMatch(label) || label.length > 48) continue;
    final values = grid.skip(1).map((row) => row[col]).toList();
    if (!values.every(
      (v) =>
          RegExp(r'^[+-]?\d+(?:\.\d+)?%?$').hasMatch(v) &&
          v.endsWith('%') == values.first.endsWith('%'),
    )) {
      continue;
    }
    double number(String v) => double.parse(v.replaceAll('%', ''));
    values.sort((a, b) => number(a).compareTo(number(b)));
    return ' Across ${values.length} rows, $label ranges from ${values.first} to ${values.last}.';
  }
  return '';
}
