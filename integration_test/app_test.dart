import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:omada_wifi_onoff/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('app boots into config (fresh install) or the SSID list', (tester) async {
    app.main();
    await tester.pumpAndSettle(const Duration(seconds: 2));

    expect(find.byKey(const Key('bottomNav')), findsOneWidget);
    final onConfig = find.text('Controller connection').evaluate().isNotEmpty;
    final onHome = find.textContaining('Site:').evaluate().isNotEmpty;
    expect(onConfig || onHome, isTrue);
  });
}
