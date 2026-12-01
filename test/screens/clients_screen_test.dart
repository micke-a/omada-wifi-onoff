import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:omada_wifi_onoff/main.dart';

import '../helpers/fake_omada.dart';
import '../helpers/test_settings.dart';

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  /// Lets queued controller requests (spaced 150 ms apart) finish.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  Future<void> pumpTab(WidgetTester tester, FakeOmada fake, String tab) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      retry: (_, _) => null,
      overrides: fakeOverrides(fake, settings: configured()),
      child: const OmadaWifiApp(),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byKey(const Key('bottomNav')), matching: find.text(tab)));
    await tester.pumpAndSettle();
  }

  testWidgets('shows online clients with their group memberships', (tester) async {
    await pumpTab(tester, FakeOmada(), 'Clients');

    expect(find.text('3 online · 4 known'), findsOneWidget);
    expect(find.text('Alex iPad'), findsOneWidget);
    expect(find.text('Old laptop'), findsNothing, reason: 'offline hidden by default');
    expect(find.byKey(const Key('member-AA-AA-AA-AA-AA-01-grp-alex')), findsOneWidget);
    expect(find.byKey(const Key('member-AA-AA-AA-AA-AA-03-grp-tv')), findsOneWidget);
    expect(find.textContaining('192.168.0.30 (reserved)'), findsOneWidget);
    expect(find.byKey(const Key('member-AA-AA-AA-AA-AA-01-grp-any')), findsNothing,
        reason: 'IPGroup_Any matches everyone but is hidden');

    await tester.tap(find.byKey(const Key('showOffline')));
    await tester.pumpAndSettle();
    expect(find.text('Old laptop'), findsOneWidget);
  });

  testWidgets('marks clients with a random MAC', (tester) async {
    final fake = FakeOmada();
    fake.clients.add({
      'mac': '00-1A-2B-3C-4D-5E',
      'name': 'Printer',
      'ip': '192.168.0.40',
      'active': true,
      'wireless': false,
    });
    await pumpTab(tester, fake, 'Clients');

    expect(find.byKey(const Key('randomMac-AA-AA-AA-AA-AA-01')), findsOneWidget,
        reason: 'AA… has the locally administered bit set');
    expect(find.text('Printer'), findsOneWidget);
    expect(find.byKey(const Key('randomMac-00-1A-2B-3C-4D-5E')), findsNothing);
  });

  testWidgets('multi-select adds clients to a MAC group, chip removes one', (tester) async {
    final fake = FakeOmada();
    await pumpTab(tester, fake, 'Clients');

    await tester.tap(find.text('Sam Phone'));
    await tester.tap(find.text('Living room TV'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.byKey(const Key('addToGroup')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Alex devices'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Add 2 clients to the MAC group "Alex devices".'), findsOneWidget);
    expect(find.textContaining('2 use a random (private) Wi-Fi address'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();

    expect((fake.group('grp-alex')!['macAddressList'] as List).length, 3);
    expect(find.text('Added 2 to "Alex devices".'), findsOneWidget);
    expect(find.byKey(const Key('member-AA-AA-AA-AA-AA-02-grp-alex')), findsOneWidget);
    expect(find.text('2 selected'), findsNothing, reason: 'selection cleared');

    // Remove Sam again through the chip's delete icon.
    final chip = find.byKey(const Key('member-AA-AA-AA-AA-AA-02-grp-alex'));
    await tester.tap(find.descendant(of: chip, matching: find.byTooltip('Remove from Alex devices')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect((fake.group('grp-alex')!['macAddressList'] as List).map((e) => (e as Map)['macAddress']),
        isNot(contains('AA-AA-AA-AA-AA-02')));
    expect(chip, findsNothing);
    await settle(tester);
  });

  testWidgets('creates a new MAC group from the selection', (tester) async {
    final fake = FakeOmada();
    await pumpTab(tester, fake, 'Clients');

    await tester.tap(find.text('Living room TV'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('addToGroup')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('newGroup-mac')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('groupName')), 'TV devices');
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    final created = fake.groups.singleWhere((g) => g['name'] == 'TV devices');
    expect(created['type'], 2);
    expect(find.text('Created "TV devices" with 1 entry.'), findsOneWidget);
  });

  testWidgets('groups tab lists groups and the detail removes entries', (tester) async {
    final fake = FakeOmada();
    fake.group('grp-alex')!['macAddressList'] = [
      {'ruleId': 1, 'name': 'Alex iPad', 'macAddress': 'AA-AA-AA-AA-AA-01'},
      {'ruleId': 2, 'macAddress': 'AA-AA-AA-AA-AA-02'},
    ];
    await pumpTab(tester, fake, 'Groups');

    expect(find.text('MAC groups'), findsOneWidget);
    expect(find.text('IP groups'), findsOneWidget);
    expect(find.text('Alex devices'), findsOneWidget);
    expect(find.text('IPGroup_Any'), findsNothing, reason: 'built-in groups are hidden');
    expect(find.text('DomainGroup_Any'), findsNothing);

    await tester.tap(find.text('Alex devices'));
    await tester.pumpAndSettle();
    expect(find.text('MAC group · 2 entries'), findsOneWidget);
    expect(find.text('Sam Phone'), findsOneWidget, reason: 'entry matched to the client alias');

    await tester.tap(find.byKey(const Key('remove-AA-AA-AA-AA-AA-02')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(find.text('MAC group · 1 entry'), findsOneWidget);

    // The last entry can't be removed without deleting the group.
    await tester.tap(find.byKey(const Key('remove-AA-AA-AA-AA-AA-01')));
    await tester.pumpAndSettle();
    expect(find.text('Delete "Alex devices"?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete group'));
    await tester.pumpAndSettle();
    expect(fake.group('grp-alex'), isNull);
  });

  testWidgets('Home switches internet off for a MAC group; Clients and Groups reflect it', (tester) async {
    final fake = FakeOmada();
    await pumpTab(tester, fake, 'Home');

    expect(find.text('Internet access'), findsOneWidget);
    expect(find.byKey(const Key('internet-grp-alex')), findsOneWidget);
    await tester.tap(find.byKey(const Key('internetSwitch-grp-alex')));
    await tester.pumpAndSettle();
    expect(find.text('Turn off internet for "Alex devices"?'), findsOneWidget);
    expect(find.textContaining('Alex iPad lose internet access'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Turn off'));
    await settle(tester);

    expect(fake.internetRule('grp-alex')!['status'], isTrue);
    expect(find.textContaining('Internet off'), findsOneWidget);
    expect(find.textContaining('Internet is off for "Alex devices"'), findsOneWidget);

    await tester.tap(find.descendant(of: find.byKey(const Key('bottomNav')), matching: find.text('Clients')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('noInternet-AA-AA-AA-AA-AA-01')), findsOneWidget);
    expect(find.byKey(const Key('noInternet-AA-AA-AA-AA-AA-02')), findsNothing);
    expect(find.textContaining('WS-internet'), findsNothing, reason: 'shadow IP group hidden');

    await tester.tap(find.descendant(of: find.byKey(const Key('bottomNav')), matching: find.text('Groups')));
    await tester.pumpAndSettle();
    expect(find.textContaining('WS-internet'), findsNothing);
    expect(find.textContaining('internet off'), findsOneWidget);

    // Back on from Home: no confirmation.
    await tester.tap(find.descendant(of: find.byKey(const Key('bottomNav')), matching: find.text('Home')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('internetSwitch-grp-alex')));
    await tester.pumpAndSettle();
    await settle(tester);
    expect(fake.internetRule('grp-alex')!['status'], isFalse);
    expect(find.textContaining('Internet is back on'), findsOneWidget);
  });

  testWidgets('deleting a MAC group with an internet rule removes the rule first', (tester) async {
    final fake = FakeOmada();
    await pumpTab(tester, fake, 'Home');
    await tester.tap(find.byKey(const Key('internetSwitch-grp-alex')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Turn off'));
    await settle(tester);

    await tester.tap(find.descendant(of: find.byKey(const Key('bottomNav')), matching: find.text('Groups')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alex devices'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('deleteGroup')));
    await tester.pumpAndSettle();
    expect(find.textContaining('get internet back'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await settle(tester);

    expect(fake.acls, isEmpty);
    expect(fake.group('grp-alex'), isNull);
    expect(fake.groups.any((g) => '${g['name']}'.startsWith('WS-internet')), isFalse);
  });
}
