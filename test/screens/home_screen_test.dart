import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:omada_wifi_onoff/main.dart';
import 'package:omada_wifi_onoff/providers/diagnostics.dart';

import '../helpers/fake_omada.dart';
import '../helpers/test_settings.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  Future<void> pumpApp(WidgetTester tester, FakeOmada fake, {bool withSettings = true}) async {
    await tester.pumpWidget(ProviderScope(
      retry: (_, _) => null,
      observers: const [ErrorLogObserver()],
      overrides: fakeOverrides(fake, settings: withSettings ? configured() : null),
      child: const OmadaWifiApp(),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('shows SSIDs with their state and the route', (tester) async {
    await pumpApp(tester, FakeOmada());

    expect(find.text('HomeWiFi'), findsOneWidget);
    expect(find.text('Guest'), findsOneWidget);
    expect(find.text('Site: Home · via local network'), findsOneWidget);
    expect(find.byKey(const Key('bottomNav')), findsOneWidget);
    expect(tester.widget<Switch>(find.byKey(const Key('switch-ssid-home'))).value, isTrue);
    expect(tester.widget<Switch>(find.byKey(const Key('switch-ssid-guest'))).value, isFalse);
  });

  testWidgets('turning off asks for confirmation, then applies', (tester) async {
    final fake = FakeOmada();
    await pumpApp(tester, fake);

    await tester.tap(find.byKey(const Key('switch-ssid-home')));
    await tester.pumpAndSettle();
    expect(find.text('Turn off "HomeWiFi"?'), findsOneWidget);
    expect(find.textContaining('connected via the local network'), findsOneWidget);

    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();

    expect(fake.ssidEnabled['ssid-home'], isFalse);
    expect(find.textContaining('"HomeWiFi" is now off.'), findsOneWidget);
    expect(tester.widget<Switch>(find.byKey(const Key('switch-ssid-home'))).value, isFalse);
  });

  testWidgets('cancelling the dialog changes nothing', (tester) async {
    final fake = FakeOmada();
    await pumpApp(tester, fake);

    await tester.tap(find.byKey(const Key('switch-ssid-home')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(fake.ssidEnabled['ssid-home'], isTrue);
    expect(fake.requests.where((r) => r.method == 'PATCH'), isEmpty);
  });

  testWidgets('turning on needs no confirmation', (tester) async {
    final fake = FakeOmada();
    await pumpApp(tester, fake);

    await tester.tap(find.byKey(const Key('switch-ssid-guest')));
    await tester.pumpAndSettle();

    expect(fake.ssidEnabled['ssid-guest'], isTrue);
    expect(find.textContaining('"Guest" is now on.'), findsOneWidget);
  });

  testWidgets('bottom nav switches between About, Home and Config', (tester) async {
    await pumpApp(tester, FakeOmada());

    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    expect(find.text('Wi-Fi Switch for Omada 1.0.0 (1)'), findsOneWidget);
    expect(find.text('v6.3.0.111'), findsOneWidget, reason: 'controller version via /api/info');
    expect(find.text('Local network'), findsOneWidget);

    await tester.tap(find.text('Config'));
    await tester.pumpAndSettle();
    expect(find.text('Controller connection'), findsOneWidget);

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.text('HomeWiFi'), findsOneWidget);
  });

  testWidgets('without settings the app opens config', (tester) async {
    await pumpApp(tester, FakeOmada(), withSettings: false);

    expect(find.text('Controller connection'), findsOneWidget);
    expect(find.text('Omada cloud'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Local network'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Local network'), findsOneWidget);
  });

  testWidgets('a failed toggle is logged and can be copied from the error log', (tester) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() =>
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    final fake = FakeOmada()..failEnableWith = -1005;
    await pumpApp(tester, fake);

    await tester.tap(find.byKey(const Key('switch-ssid-guest')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Failed: Operation forbidden'), findsOneWidget);

    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('Error log'), findsOneWidget);
    expect(find.textContaining('Toggle SSID'), findsOneWidget);

    await tester.tap(find.byKey(const Key('copyErrors')));
    await tester.pumpAndSettle();
    expect(clipboard, contains('Wi-Fi Switch for Omada 1.0.0 (1)'));
    expect(clipboard, contains('Toggle SSID: Operation forbidden'));
    expect(clipboard, isNot(contains('Guest')), reason: 'no network names in reports');
  });

  testWidgets('a failed SSID list offers Details', (tester) async {
    await pumpApp(tester, FakeOmada()..failSsidListWith = -1005);

    expect(find.textContaining('Operation forbidden'), findsOneWidget);
    await tester.tap(find.byKey(const Key('errorDetails')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Load networks'), findsOneWidget);
  });
}
