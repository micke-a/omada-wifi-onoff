import 'package:flutter_test/flutter_test.dart';
import 'package:omada_wifi_onoff/models/omada_models.dart';
import 'package:omada_wifi_onoff/services/omada/omada_auth.dart';
import 'package:omada_wifi_onoff/services/omada/omada_connection.dart';
import 'package:omada_wifi_onoff/services/omada/omada_exception.dart';
import 'package:omada_wifi_onoff/services/omada/omada_http.dart';
import 'package:omada_wifi_onoff/services/omada/omada_target.dart';

import '../helpers/fake_omada.dart';

const lanCreds = LanCredentials(
  baseUrl: FakeOmada.lanUrl,
  omadacId: FakeOmada.omadacId,
  clientId: 'cid',
  clientSecret: 'secret',
);

const cloudCreds = CloudCredentials(region: OmadaRegion.eu, clientId: 'cid', clientSecret: 'secret');

const org = OmadaOrg(
  name: 'Home',
  deviceId: FakeOmada.deviceId,
  omadacId: FakeOmada.omadacId,
  serverHost: FakeOmada.serverHost,
);

void main() {
  group('parseEnvelope', () {
    test('returns result on errorCode 0', () {
      expect(parseEnvelope('{"errorCode":0,"msg":"ok","result":{"a":1}}', 200), {'a': 1});
    });

    test('throws OmadaException with code, message and status', () {
      expect(
        () => parseEnvelope('{"errorCode":-44106,"msg":"bad client"}', 401),
        throwsA(isA<OmadaException>()
            .having((e) => e.code, 'code', -44106)
            .having((e) => e.httpStatus, 'status', 401)
            .having((e) => e.friendlyMessage, 'friendly', contains('Client ID or client secret'))),
      );
    });

    test('maps bare 429 to rate limiting and junk to badResponse', () {
      expect(() => parseEnvelope('', 429),
          throwsA(isA<OmadaException>().having((e) => e.isRateLimited, 'rate limited', true)));
      expect(() => parseEnvelope('<html>', 502),
          throwsA(isA<OmadaException>().having((e) => e.code, 'code', OmadaException.badResponse)));
    });
  });

  test('redactBody masks passphrases and tokens', () {
    const raw = '{"pskSetting":{"securityKey":"hunter2","versionPsk":2},'
        '"accessToken":"AT-abc","refreshToken":"RT-def","name":"Home"}';
    final out = redactBody(raw)!;
    expect(out, isNot(contains('hunter2')));
    expect(out, isNot(contains('AT-abc')));
    expect(out, isNot(contains('RT-def')));
    expect(out, contains('"securityKey":"***"'));
    expect(out, contains('"name":"Home"'));
  });

  group('targets', () {
    test('cloud apiBase goes through the cloudaccess relay', () {
      const t = CloudTarget(serverHost: 'https://aps1-x.example/', deviceId: 'D', omadacId: 'O');
      expect(t.apiBase, 'https://aps1-x.example/v1/cloudaccess/D/openapi');
    });

    test('LAN apiBase is the controller /openapi', () {
      const t = LanTarget(baseUrl: 'https://10.0.0.2:8043/', omadacId: 'O');
      expect(t.apiBase, 'https://10.0.0.2:8043/openapi');
    });

    test('region hosts', () {
      expect(OmadaRegion.eu.host, 'https://euw1-omada-northbound.tplinkcloud.com');
      expect(OmadaRegion.us.host, 'https://use1-omada-northbound.tplinkcloud.com');
      expect(OmadaRegion.apac.host, 'https://aps1-omada-northbound.tplinkcloud.com');
    });
  });

  group('LAN', () {
    test('requests a client-credentials token and lists SSIDs with enable state', () async {
      final fake = FakeOmada();
      final conn = fake.connector().lan(lanCreds);

      final ssids = await conn.api.listSsids(FakeOmada.siteId);

      expect(ssids.map((s) => (s.name, s.enabled)), [('HomeWiFi', true), ('Guest', false)]);
      final tokenReq = fake.requests.first;
      expect(tokenReq.uri.toString(),
          '${FakeOmada.lanUrl}/openapi/authorize/token?grant_type=client_credentials');
      expect(tokenReq.body, {'omadacId': FakeOmada.omadacId, 'client_id': 'cid', 'client_secret': 'secret'});
      expect(fake.requests[1].headers['Authorization'], 'AccessToken=AT-1');
      expect(fake.tokenRequests, 1, reason: 'token is cached');
      expect(fake.requests.where((r) => r.path.contains('/ssids/')), isEmpty,
          reason: 'v2 list carries ssidEnable, so no detail (passphrase) calls');
    });

    test('falls back to the v1 grouped SSID list when v2 is missing', () async {
      final fake = FakeOmada(v2Supported: false);
      final ssids = await fake.connector().lan(lanCreds).api.listSsids(FakeOmada.siteId);

      expect(ssids.map((s) => s.name), ['HomeWiFi', 'Guest']);
      expect(ssids.first.wlanName, 'Default');
      expect(ssids.first.enabled, true);
    });

    test('setSsidEnabled PATCHes /enable with ssidEnable', () async {
      final fake = FakeOmada();
      await fake.connector().lan(lanCreds).api.setSsidEnabled(FakeOmada.siteId, 'ssid-home', false);

      final patch = fake.requests.last;
      expect(patch.method, 'PATCH');
      expect(patch.uri.toString(),
          '${FakeOmada.lanUrl}/openapi/v1/${FakeOmada.omadacId}/sites/${FakeOmada.siteId}/wireless-network/ssids/ssid-home/enable');
      expect(patch.body, {'ssidEnable': false});
      expect(fake.ssidEnabled['ssid-home'], false);
    });

    test('re-authenticates once when the token has expired', () async {
      final fake = FakeOmada()..expireNextCalls = 1;
      final sites = await fake.connector().lan(lanCreds).api.listSites();

      expect(sites.single.name, 'Home');
      expect(fake.tokenRequests, 2);
    });

    test('surfaces controller errors from the enable call without retrying', () async {
      final fake = FakeOmada()..failEnableWith = -1005;
      final api = fake.connector().lan(lanCreds).api;

      await expectLater(api.setSsidEnabled(FakeOmada.siteId, 'ssid-home', false),
          throwsA(isA<OmadaException>().having((e) => e.code, 'code', -1005)));
      expect(fake.requests.where((r) => r.method == 'PATCH'), hasLength(1));
    });
  });

  group('cloud', () {
    test('account token, organizations, then calls through the relay', () async {
      final fake = FakeOmada();
      final connector = fake.connector();

      final orgs = await connector.cloudAccount(cloudCreds).listOrganizations();
      expect(orgs.single.deviceId, FakeOmada.deviceId);
      expect(orgs.single.isBelowCloudMinimum, isFalse);

      final conn = connector.cloud(cloudCreds, orgs.single);
      await conn.api.setSsidEnabled(FakeOmada.siteId, 'ssid-guest', true);

      expect(fake.requests.first.uri.toString(),
          '${OmadaRegion.eu.host}/authorize/account/token?type=get_tokens');
      expect(fake.requests.first.body, {'client_id': 'cid', 'client_secret': 'secret'});
      expect(fake.requests.last.uri.toString(),
          '${FakeOmada.serverHost}/v1/cloudaccess/${FakeOmada.deviceId}/openapi/v1/'
          '${FakeOmada.omadacId}/sites/${FakeOmada.siteId}/wireless-network/ssids/ssid-guest/enable');
      expect(fake.ssidEnabled['ssid-guest'], true);
      expect(conn.route, OmadaRoute.cloud);
    });

    test('flags controllers below 6.4', () {
      expect(OmadaOrg.fromJson({'orgVersion': '6.3.0.111'}).isBelowCloudMinimum, isTrue);
      expect(OmadaOrg.fromJson({'orgVersion': '6.4.0.2'}).isBelowCloudMinimum, isFalse);
      expect(OmadaOrg.fromJson({}).isBelowCloudMinimum, isFalse);
    });
  });

  group('token caching', () {
    test('fetches a new token shortly before expiry', () async {
      final fake = FakeOmada();
      var now = DateTime(2026, 1, 1, 12);
      final provider = LanTokenProvider(
        OmadaHttp(fakeDio(fake.adapter), minGap: Duration.zero),
        target: const LanTarget(baseUrl: FakeOmada.lanUrl, omadacId: FakeOmada.omadacId),
        clientId: 'cid',
        clientSecret: 'secret',
        clock: () => now,
      );

      expect(await provider.accessToken(), 'AT-1');
      now = now.add(const Duration(minutes: 100));
      expect(await provider.accessToken(), 'AT-1');
      now = now.add(const Duration(minutes: 19));
      expect(await provider.accessToken(), 'AT-2');
    });
  });

  group('rate limiting', () {
    test('retries GETs on -7132 but never writes', () async {
      var calls = 0;
      final adapter = FakeAdapter((r) {
        calls++;
        return calls == 1 ? (200, err(-7132, 'too many')) : (200, ok('fine'));
      });
      final http = OmadaHttp(fakeDio(adapter),
          minGap: Duration.zero, rateLimitBackoff: const [Duration.zero]);

      expect(await http.get('https://x/openapi/v1/a'), 'fine');
      expect(calls, 2);

      calls = 0;
      await expectLater(http.patch('https://x/openapi/v1/a', body: {}),
          throwsA(isA<OmadaException>().having((e) => e.isRateLimited, 'rate limited', true)));
      expect(calls, 1);
    });
  });
}
