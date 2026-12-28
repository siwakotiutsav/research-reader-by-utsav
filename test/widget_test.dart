import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:research_reader/core/design.dart';

void main() {
  testWidgets('dark scheme', (t) async {
    await t.pumpWidget(const ReaderApp(Text('Reader'), mode: ThemeMode.dark));
    expect(
      Theme.of(t.element(find.text('Reader'))).brightness,
      Brightness.dark,
    );
  });
}
