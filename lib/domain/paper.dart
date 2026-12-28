typedef Json = Map<String, dynamic>;

class Paper {
  Paper(this.data);
  final Json data;
  String get id => data['id'];
  String get title => data['title'];
  List get blocks => data['blocks'];
  List get labels => data['labels'];
  int get index => data['index'] ?? 0;
  Json get marks => data.putIfAbsent('marks', () => <String, dynamic>{});
  Json mark(int i) => marks.putIfAbsent('$i', () => <String, dynamic>{});
  String markdown() => [
    '# $title',
    data['notes'] ?? '',
    for (final e in marks.entries)
      if (e.value.isNotEmpty)
        '## Page ${blocks[int.parse(e.key)]['page']} · ${e.value.keys.join(', ')}\n\n> ${blocks[int.parse(e.key)]['text']}\n\n${e.value['note'] ?? ''}',
  ].join('\n\n');
}

abstract interface class SyncAdapter {
  Future<void> send(List<Paper> explicitSelection);
}
