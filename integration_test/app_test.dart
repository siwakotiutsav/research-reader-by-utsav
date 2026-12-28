import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:research_reader/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('launch native library', (tester) async {
    await app.main([]);
    await tester.pumpAndSettle();
    expect(find.text('Research Reader'), findsOneWidget);
    expect(find.text('All papers'), findsWidgets);
  });
}
