/// Where Omada Open API calls are sent.
///
/// Both variants expose [apiBase] (ending in `/openapi`), so resource paths
/// such as `/v1/{omadacId}/sites` are identical in cloud and LAN mode.
library;

/// Omada cloud regions hosting the northbound (Open API) service.
enum OmadaRegion {
  eu('euw1', 'Europe'),
  us('use1', 'United States'),
  apac('aps1', 'Singapore / APAC');

  const OmadaRegion(this.prefix, this.label);

  final String prefix;
  final String label;

  /// Base URL of the account-level API (token + organization listing).
  String get host => 'https://$prefix-omada-northbound.tplinkcloud.com';

  static OmadaRegion fromName(String? name) =>
      OmadaRegion.values.firstWhere((r) => r.name == name, orElse: () => OmadaRegion.eu);
}

String stripTrailingSlash(String url) =>
    url.endsWith('/') ? url.substring(0, url.length - 1) : url;

sealed class OmadaTarget {
  const OmadaTarget();

  String get omadacId;

  /// Prefix for all `/v1/{omadacId}/...` resource paths.
  String get apiBase;
}

/// An on-prem hardware controller (OC200 etc.) reached through the TP-Link
/// cloud relay. Requires controller v6.4.0+ with Cloud Access enabled and an
/// account-level Open API credential.
class CloudTarget extends OmadaTarget {
  const CloudTarget({
    required this.serverHost,
    required this.deviceId,
    required this.omadacId,
  });

  /// `serverHost` reported by `GET /v1/organizations`.
  final String serverHost;

  /// `deviceId` reported by `GET /v1/organizations`.
  final String deviceId;

  @override
  final String omadacId;

  @override
  String get apiBase =>
      '${stripTrailingSlash(serverHost)}/v1/cloudaccess/$deviceId/openapi';
}

/// A controller reached directly on the local network, e.g.
/// `https://192.168.0.2` (OC200, port 443) or `https://host:8043` (software
/// controller) — the credential's "Interface Access Address".
class LanTarget extends OmadaTarget {
  const LanTarget({required this.baseUrl, required this.omadacId});

  final String baseUrl;

  @override
  final String omadacId;

  @override
  String get apiBase => '${stripTrailingSlash(baseUrl)}/openapi';
}
