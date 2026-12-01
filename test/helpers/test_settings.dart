import 'dart:convert';

import 'package:flutter_riverpod/misc.dart';
import 'package:omada_wifi_onoff/models/app_settings.dart';
import 'package:omada_wifi_onoff/models/omada_models.dart';
import 'package:omada_wifi_onoff/providers/providers.dart';
import 'package:omada_wifi_onoff/repositories/settings_repository.dart';
import 'package:omada_wifi_onoff/screens/about_screen.dart';
import 'package:omada_wifi_onoff/services/omada/omada_target.dart';

import 'fake_omada.dart';

const lanProfile = LanProfile(
  baseUrl: FakeOmada.lanUrl,
  omadacId: FakeOmada.omadacId,
  clientId: 'cid',
  clientSecret: 'secret',
);

const cloudProfile = CloudProfile(
  region: OmadaRegion.eu,
  clientId: 'cid',
  clientSecret: 'secret',
  org: OmadaOrg(
    name: 'Home',
    deviceId: FakeOmada.deviceId,
    omadacId: FakeOmada.omadacId,
    serverHost: FakeOmada.serverHost,
  ),
);

AppSettings configured({ConnectionMode mode = ConnectionMode.lan, bool lan = true, bool cloud = false}) =>
    AppSettings(
      mode: mode,
      lan: lan ? lanProfile : null,
      cloud: cloud ? cloudProfile : null,
      siteId: FakeOmada.siteId,
      siteName: 'Home',
    );

InMemoryKeyValueStore storeWith(AppSettings? settings) => InMemoryKeyValueStore({
      if (settings != null) 'omada_settings_v1': jsonEncode(settings.toJson()),
    });

/// Standard overrides wiring the app to [fake] with instant confirmations.
List<Override> fakeOverrides(FakeOmada fake, {AppSettings? settings}) => [
      keyValueStoreProvider.overrideWithValue(storeWith(settings)),
      omadaConnectorProvider.overrideWithValue(fake.connector()),
      toggleConfirmDelaysProvider.overrideWithValue(const [Duration.zero]),
      appVersionProvider.overrideWith((ref) async => '1.0.0 (1)'),
    ];
