// Renders store/website screenshots of the real app against demo data.
//
//   flutter test tool/screenshots --update-goldens
//
// Writes 1080 × 1920 PNGs (9:16, valid for Google Play phone screenshots) to
// tool/screenshots/out/. Nothing here talks to a real controller, and the
// demo names are made up, so the images are safe to publish.
//
// Fonts: tests can't fetch Inter at runtime, so Roboto (bundled with the
// Flutter SDK) is registered as the fallback for the app's Inter text styles.
// The Material icon font comes from the SDK too.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:omada_wifi_onoff/main.dart';

import '../../test/helpers/fake_omada.dart';
import '../../test/helpers/test_settings.dart';

const _size = Size(1080, 1920);
const _dpr = 2.625;

Future<void> _loadFonts() async {
  final flutterRoot = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable).parent.parent.parent.parent.parent.path;
  final fonts = Directory('$flutterRoot/bin/cache/artifacts/material_fonts');
  ByteData bytes(String name) => ByteData.sublistView(File('${fonts.path}/$name').readAsBytesSync());

  // google_fonts names each style `Inter_<weight><style>` (e.g. `Inter_regular`,
  // `Inter_500`, `Inter_700italic`); register the closest Roboto under each.
  const byWeight = {
    100: 'thin', 200: 'thin', 300: 'light', 400: 'regular', 500: 'medium',
    600: 'medium', 700: 'bold', 800: 'black', 900: 'black',
  };
  for (final MapEntry(key: weight, value: file) in byWeight.entries) {
    for (final italic in [false, true]) {
      final family = 'Inter_${weight == 400 ? (italic ? 'italic' : 'regular') : '$weight${italic ? 'italic' : ''}'}';
      final name = italic ? (file == 'regular' ? 'roboto-italic.ttf' : 'roboto-${file}italic.ttf') : 'roboto-$file.ttf';
      await (FontLoader(family)..addFont(Future.value(bytes(name)))).load();
    }
  }
  final text = FontLoader('Inter');
  for (final f in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']) {
    text.addFont(Future.value(bytes(f)));
  }
  await text.load();
  final roboto = FontLoader('Roboto');
  for (final f in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf']) {
    roboto.addFont(Future.value(bytes(f)));
  }
  await roboto.load();
  await (FontLoader('MaterialIcons')..addFont(Future.value(bytes('materialicons-regular.otf')))).load();
}

Map<String, dynamic> _client(String mac, String name, String? ip,
        {bool active = true, bool wireless = true, String ssid = 'Home', String? network}) =>
    {
      'mac': mac,
      'name': name,
      'ip': ?ip,
      'active': active,
      'wireless': wireless,
      if (wireless) 'ssid': ssid else 'networkName': network ?? 'Default',
      if (!active) 'lastSeen': DateTime(2026, 11, 26, 18).millisecondsSinceEpoch,
    };

/// A family network: two kids' device groups (one with internet off), a TV
/// group, and three Wi-Fi networks.
FakeOmada _demo() {
  final fake = FakeOmada(
    ssids: {'Home': true, 'Kids': true, 'Guest': false},
    clients: [
      _client('3C-06-30-4A-11-01', "Emma's iPad", '192.168.20.21', ssid: 'Kids'),
      _client('F0-18-98-2B-11-02', "Emma's laptop", '192.168.20.22', ssid: 'Kids'),
      _client('DA-A1-19-5C-11-03', "Emma's phone", '192.168.20.23', ssid: 'Kids'),
      _client('48-A4-72-0D-22-01', "Leo's tablet", '192.168.20.31', ssid: 'Kids'),
      _client('98-41-5C-6E-22-02', "Leo's console", '192.168.20.32', ssid: 'Kids'),
      _client('64-1C-AE-11-33-01', 'Living room TV', '192.168.1.40', wireless: false),
      _client('B8-27-EB-11-33-02', 'Kitchen speaker', '192.168.1.41'),
      _client('A4-83-E7-77-44-01', "Dad's phone", '192.168.1.11'),
      _client('8C-85-90-77-44-02', "Mum's laptop", '192.168.1.12'),
      _client('00-1B-A9-55-55-01', 'Printer', '192.168.1.50', wireless: false),
      _client('AC-DE-48-66-66-01', 'Work laptop', null, active: false),
    ],
    groups: [
      {'groupId': 'grp-any', 'name': 'IPGroup_Any', 'type': 0, 'ipList': [{'ip': '0.0.0.0', 'mask': 0}]},
      {
        'groupId': 'grp-emma',
        'name': "Emma's devices",
        'type': 2,
        'macAddressList': [
          {'name': "Emma's iPad", 'macAddress': '3C-06-30-4A-11-01'},
          {'name': "Emma's laptop", 'macAddress': 'F0-18-98-2B-11-02'},
          {'name': "Emma's phone", 'macAddress': 'DA-A1-19-5C-11-03'},
        ],
      },
      {
        'groupId': 'grp-leo',
        'name': "Leo's devices",
        'type': 2,
        'macAddressList': [
          {'name': "Leo's tablet", 'macAddress': '48-A4-72-0D-22-01'},
          {'name': "Leo's console", 'macAddress': '98-41-5C-6E-22-02'},
        ],
      },
      {
        'groupId': 'grp-tv',
        'name': 'TV & speakers',
        'type': 2,
        'macAddressList': [
          {'name': 'Living room TV', 'macAddress': '64-1C-AE-11-33-01'},
          {'name': 'Kitchen speaker', 'macAddress': 'B8-27-EB-11-33-02'},
        ],
      },
      {
        'groupId': 'grp-printers',
        'name': 'Printers',
        'type': 0,
        'ipList': [{'ip': '192.168.1.50', 'mask': 32, 'description': 'Printer'}],
      },
      // Internet is off for Emma's devices: the app's shadow IP group + rule.
      {
        'groupId': 'grp-ws-emma',
        'name': 'WS-internet Emmas devices',
        'type': 0,
        'ipList': [
          {'ip': '192.168.20.21', 'mask': 32},
          {'ip': '192.168.20.22', 'mask': 32},
          {'ip': '192.168.20.23', 'mask': 32},
        ],
      },
    ],
  );
  fake.reservations
    ..clear()
    ..addAll({
      '3C-06-30-4A-11-01': '192.168.20.21',
      'F0-18-98-2B-11-02': '192.168.20.22',
      '48-A4-72-0D-22-01': '192.168.20.31',
      '98-41-5C-6E-22-02': '192.168.20.32',
      '64-1C-AE-11-33-01': '192.168.1.40',
      '00-1B-A9-55-55-01': '192.168.1.50',
    });
  fake.acls.add({
    'id': 'acl-1',
    'index': 1,
    'description': 'WiFiSwitch block internet for MAC group grp-emma',
    'status': true,
    'policy': 0,
    'protocols': [256],
    'sourceType': 1,
    'sourceIds': ['grp-ws-emma'],
    'destinationType': 1,
    'destinationIds': ['grp-any'],
    'direction': {'lanToWan': true, 'lanToLan': false, 'wanInIds': <String>[], 'vpnInIds': <String>[]},
    'stateMode': 0,
    'syslog': false,
  });
  return fake;
}

void main() {
  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    WidgetsApp.debugAllowBannerOverride = false;
    await _loadFonts();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pumpAndSettle();
  }

  Future<void> start(WidgetTester tester) async {
    // flutter_test draws shadows as solid outlines by default; use real ones.
    // (Reset at the end of [shoot]: the binding checks it before tear-down.)
    debugDisableShadows = false;
    tester.view.physicalSize = _size;
    tester.view.devicePixelRatio = _dpr;
    addTearDown(tester.view.reset);
    // Touch mode: no keyboard focus outlines, as on a phone.
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTouch;
    await tester.pumpWidget(ProviderScope(
      retry: (_, _) => null,
      overrides: fakeOverrides(_demo(), settings: configured()),
      child: const OmadaWifiApp(),
    ));
    await settle(tester);
  }

  Future<void> tab(WidgetTester tester, String name) async {
    await tester.tap(find.descendant(of: find.byKey(const Key('bottomNav')), matching: find.text(name)));
    await settle(tester);
  }

  Future<void> shoot(WidgetTester tester, String name) async {
    // No focus rings (a phone has no keyboard focus), then capture.
    FocusManager.instance.primaryFocus?.unfocus();
    // Asset images decode on real async time, outside the fake clock.
    await tester.runAsync(() async {
      for (final e in find.byType(Image).evaluate()) {
        await precacheImage((e.widget as Image).image, e);
      }
    });
    await tester.pumpAndSettle();
    try {
      await expectLater(find.byType(OmadaWifiApp), matchesGoldenFile('out/$name.png'));
    } finally {
      debugDisableShadows = true;
    }
  }

  testWidgets('01 home', (tester) async {
    await start(tester);
    await shoot(tester, '01-home');
  });

  testWidgets('02 turn internet off', (tester) async {
    await start(tester);
    await tester.tap(find.byKey(const Key('internetSwitch-grp-leo')));
    await settle(tester);
    await shoot(tester, '02-internet-off-confirm');
  });

  testWidgets('03 wifi networks', (tester) async {
    await start(tester);
    await tester.scrollUntilVisible(find.byKey(const Key('switch-Guest')), 300,
        scrollable: find.byType(Scrollable).first);
    await settle(tester);
    await shoot(tester, '03-wifi-networks');
  });

  testWidgets('04 clients', (tester) async {
    await start(tester);
    await tab(tester, 'Clients');
    await tester.tap(find.text("Dad's phone"));
    await settle(tester);
    await shoot(tester, '04-clients');
  });

  testWidgets('05 groups', (tester) async {
    await start(tester);
    await tab(tester, 'Groups');
    await shoot(tester, '05-groups');
  });

  testWidgets('06 group detail', (tester) async {
    await start(tester);
    await tab(tester, 'Groups');
    await tester.tap(find.text("Emma's devices"));
    await settle(tester);
    await shoot(tester, '06-group-detail');
  });

  // Config isn't captured: its help text uses "→", which the SDK's Roboto
  // lacks (a phone falls back to a system font; the test renders a box).
  testWidgets('07 about', (tester) async {
    await start(tester);
    await tab(tester, 'About');
    await shoot(tester, '07-about');
  });
}
