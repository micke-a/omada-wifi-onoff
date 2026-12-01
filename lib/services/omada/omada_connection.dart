import 'package:dio/dio.dart';

import '../../models/omada_models.dart';
import 'omada_api.dart';
import 'omada_auth.dart';
import 'omada_http.dart';
import 'omada_target.dart';
import 'omada_transport.dart';

enum OmadaRoute { lan, cloud }

class LanCredentials {
  const LanCredentials({
    required this.baseUrl,
    required this.omadacId,
    required this.clientId,
    required this.clientSecret,
    this.certSha256,
  });

  final String baseUrl;
  final String omadacId;
  final String clientId;
  final String clientSecret;
  final String? certSha256;

  String get host => Uri.tryParse(baseUrl)?.host ?? '';
}

class CloudCredentials {
  const CloudCredentials({
    required this.region,
    required this.clientId,
    required this.clientSecret,
  });

  final OmadaRegion region;
  final String clientId;
  final String clientSecret;
}

/// A ready-to-use API for one controller plus how it is reached.
class OmadaConnection {
  const OmadaConnection({required this.api, required this.route, this.trust});

  final OmadaApi api;
  final OmadaRoute route;

  /// LAN only: certificate trust state (holds the fingerprint observed).
  final CertTrust? trust;
}

typedef DioFactory = Dio Function({CertTrust? trust, Duration connectTimeout});

Dio _defaultDio({CertTrust? trust, Duration connectTimeout = const Duration(seconds: 10)}) =>
    buildOmadaDio(trust: trust, connectTimeout: connectTimeout);

/// Builds Omada clients for LAN and cloud access. Flutter-free so the probe
/// CLI can share it.
class OmadaConnector {
  const OmadaConnector({DioFactory? dioFactory, this.log}) : _dioFactory = dioFactory ?? _defaultDio;

  final DioFactory _dioFactory;
  final OmadaLogger? log;

  CertTrust lanTrust(LanCredentials c) => CertTrust(host: c.host, pinnedSha256: c.certSha256);

  /// Unauthenticated client for a LAN controller (e.g. for `/api/info`).
  OmadaHttp lanAnonymous(LanCredentials c, {Duration connectTimeout = const Duration(seconds: 10)}) =>
      OmadaHttp(_dioFactory(trust: lanTrust(c), connectTimeout: connectTimeout), log: log);

  OmadaConnection lan(LanCredentials c) {
    final trust = lanTrust(c);
    final dio = _dioFactory(trust: trust, connectTimeout: const Duration(seconds: 10));
    final target = LanTarget(baseUrl: c.baseUrl, omadacId: c.omadacId);
    final tokens = LanTokenProvider(
      OmadaHttp(dio, log: log),
      target: target,
      clientId: c.clientId,
      clientSecret: c.clientSecret,
    );
    return OmadaConnection(
      api: OmadaApi(OmadaHttp(dio, tokens: tokens, log: log), target),
      route: OmadaRoute.lan,
      trust: trust,
    );
  }

  /// Token provider + HTTP client for an account-level cloud credential.
  OmadaHttp cloudHttp(CloudCredentials c) {
    final dio = _dioFactory(connectTimeout: const Duration(seconds: 15));
    final tokens = CloudTokenProvider(
      OmadaHttp(dio, log: log),
      region: c.region,
      clientId: c.clientId,
      clientSecret: c.clientSecret,
    );
    return OmadaHttp(dio, tokens: tokens, log: log);
  }

  OmadaAccountApi cloudAccount(CloudCredentials c) => OmadaAccountApi(cloudHttp(c), c.region);

  OmadaConnection cloud(CloudCredentials c, OmadaOrg org) => OmadaConnection(
        api: OmadaApi(
          cloudHttp(c),
          CloudTarget(serverHost: org.serverHost, deviceId: org.deviceId, omadacId: org.omadacId),
        ),
        route: OmadaRoute.cloud,
      );
}
