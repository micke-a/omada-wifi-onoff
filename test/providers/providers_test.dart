import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omada_wifi_onoff/models/app_settings.dart';
import 'package:omada_wifi_onoff/providers/providers.dart';
import 'package:omada_wifi_onoff/repositories/omada_repository.dart';
import 'package:omada_wifi_onoff/repositories/settings_repository.dart';
import 'package:omada_wifi_onoff/services/omada/omada_connection.dart';

import '../helpers/fake_omada.dart';
import '../helpers/test_settings.dart';

void main() {
  group('settings', () {
    test('round-trips through the store, secrets included', () async {
      final store = InMemoryKeyValueStore();
      final repo = SettingsRepository(store);
      await repo.save(configured(mode: ConnectionMode.auto, cloud: true));

      final loaded = await repo.load();
      expect(loaded.mode, ConnectionMode.auto);
      expect(loaded.lan!.clientSecret, 'secret');
      expect(loaded.cloud!.org!.deviceId, FakeOmada.deviceId);
      expect(loaded.isConfigured, isTrue);
    });

    test('is not configured without a site or a ready profile', () {
      expect(const AppSettings().isConfigured, isFalse);
      expect(configured(mode: ConnectionMode.cloud, cloud: false).isConfigured, isFalse);
      expect(configured(mode: ConnectionMode.auto, lan: false, cloud: true).isConfigured, isTrue);
    });
  });

  group('route selection (auto mode)', () {
    OmadaRepository repo(bool lanUp) =>
        OmadaRepository(FakeOmada().connector(), lanReachable: (_) async => lanUp);

    test('prefers LAN when reachable', () async {
      final c = await repo(true).connect(configured(mode: ConnectionMode.auto, cloud: true));
      expect(c.route, OmadaRoute.lan);
    });

    test('falls back to cloud when LAN is unreachable', () async {
      final c = await repo(false).connect(configured(mode: ConnectionMode.auto, cloud: true));
      expect(c.route, OmadaRoute.cloud);
    });

    test('uses LAN without probing when cloud is not set up', () async {
      final c = await repo(false).connect(configured(mode: ConnectionMode.auto));
      expect(c.route, OmadaRoute.lan);
    });

    test('explicit cloud mode requires a cloud profile', () {
      expect(repo(true).connect(configured(mode: ConnectionMode.cloud)),
          throwsA(isA<NotConfiguredException>()));
    });

    test('real LAN probe treats any HTTP reply as reachable', () async {
      final r = OmadaRepository(FakeOmada().connector());
      expect(await r.isLanReachable(lanProfile), isTrue);
    });
  });

  group('SSID toggle', () {
    test('sends the change once and confirms by reading back', () async {
      final fake = FakeOmada();
      final container = ProviderContainer.test(overrides: fakeOverrides(fake, settings: configured()));

      final ssids = await container.read(ssidListProvider.future);
      final home = ssids.firstWhere((s) => s.id == 'ssid-home');
      expect(home.enabled, isTrue);

      final pendingDuring = <Map<String, bool>>[];
      container.listen(ssidToggleProvider, (_, next) => pendingDuring.add(next));

      final outcome = await container.read(ssidToggleProvider.notifier).setEnabled(home, false);

      expect(outcome, ToggleOutcome.confirmed);
      expect(fake.ssidEnabled['ssid-home'], isFalse);
      expect(fake.requests.where((r) => r.method == 'PATCH'), hasLength(1));
      expect(pendingDuring.first, {'ssid-home': false});
      expect(container.read(ssidToggleProvider), isEmpty);
      expect(container.read(ssidListProvider).value!.firstWhere((s) => s.id == 'ssid-home').enabled,
          isFalse);
    });

    test('reports a mismatch and restores the observed state', () async {
      final fake = FakeOmada()..ignoreEnable = true;
      final container = ProviderContainer.test(overrides: fakeOverrides(fake, settings: configured()));
      final home = (await container.read(ssidListProvider.future)).first;

      final outcome = await container.read(ssidToggleProvider.notifier).setEnabled(home, false);

      expect(outcome, ToggleOutcome.mismatch);
      expect(container.read(ssidListProvider).value!.first.enabled, isTrue);
    });

    test('clears pending state and rethrows when the controller rejects it', () async {
      final fake = FakeOmada()..failEnableWith = -1005;
      final container = ProviderContainer.test(overrides: fakeOverrides(fake, settings: configured()));
      final home = (await container.read(ssidListProvider.future)).first;

      await expectLater(
          container.read(ssidToggleProvider.notifier).setEnabled(home, false), throwsA(anything));
      expect(container.read(ssidToggleProvider), isEmpty);
      expect(container.read(ssidListProvider).value!.first.enabled, isTrue);
    });
  });
}
