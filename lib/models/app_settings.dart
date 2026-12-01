import '../services/omada/omada_connection.dart';
import '../services/omada/omada_target.dart';
import 'omada_models.dart';

/// Which route the app uses to reach the controller.
enum ConnectionMode {
  /// LAN when the controller answers quickly, otherwise cloud.
  auto,
  cloud,
  lan;

  static ConnectionMode fromName(String? name) =>
      ConnectionMode.values.firstWhere((m) => m.name == name, orElse: () => ConnectionMode.auto);
}

class CloudProfile {
  const CloudProfile({
    required this.region,
    required this.clientId,
    required this.clientSecret,
    this.org,
  });

  final OmadaRegion region;
  final String clientId;
  final String clientSecret;
  final OmadaOrg? org;

  bool get isReady =>
      clientId.isNotEmpty && clientSecret.isNotEmpty && org != null && org!.deviceId.isNotEmpty;

  CloudCredentials get credentials =>
      CloudCredentials(region: region, clientId: clientId, clientSecret: clientSecret);

  factory CloudProfile.fromJson(Map<String, dynamic> json) => CloudProfile(
        region: OmadaRegion.fromName(json['region'] as String?),
        clientId: json['clientId'] as String? ?? '',
        clientSecret: json['clientSecret'] as String? ?? '',
        org: json['org'] is Map<String, dynamic>
            ? OmadaOrg.fromJson(json['org'] as Map<String, dynamic>)
            : null,
      );

  Map<String, dynamic> toJson() => {
        'region': region.name,
        'clientId': clientId,
        'clientSecret': clientSecret,
        'org': org?.toJson(),
      };
}

class LanProfile {
  const LanProfile({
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

  /// Trusted (pinned) TLS certificate fingerprint, captured at setup.
  final String? certSha256;

  bool get isReady =>
      baseUrl.isNotEmpty && omadacId.isNotEmpty && clientId.isNotEmpty && clientSecret.isNotEmpty;

  LanCredentials get credentials => LanCredentials(
        baseUrl: baseUrl,
        omadacId: omadacId,
        clientId: clientId,
        clientSecret: clientSecret,
        certSha256: certSha256,
      );

  factory LanProfile.fromJson(Map<String, dynamic> json) => LanProfile(
        baseUrl: json['baseUrl'] as String? ?? '',
        omadacId: json['omadacId'] as String? ?? '',
        clientId: json['clientId'] as String? ?? '',
        clientSecret: json['clientSecret'] as String? ?? '',
        certSha256: json['certSha256'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'baseUrl': baseUrl,
        'omadacId': omadacId,
        'clientId': clientId,
        'clientSecret': clientSecret,
        'certSha256': certSha256,
      };
}

class AppSettings {
  const AppSettings({
    this.mode = ConnectionMode.auto,
    this.cloud,
    this.lan,
    this.siteId,
    this.siteName,
  });

  final ConnectionMode mode;
  final CloudProfile? cloud;
  final LanProfile? lan;
  final String? siteId;
  final String? siteName;

  bool get cloudReady => cloud?.isReady ?? false;
  bool get lanReady => lan?.isReady ?? false;

  /// Enough configuration to show the SSID list.
  bool get isConfigured {
    if (siteId == null || siteId!.isEmpty) return false;
    return switch (mode) {
      ConnectionMode.cloud => cloudReady,
      ConnectionMode.lan => lanReady,
      ConnectionMode.auto => cloudReady || lanReady,
    };
  }

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
        mode: ConnectionMode.fromName(json['mode'] as String?),
        cloud: json['cloud'] is Map<String, dynamic>
            ? CloudProfile.fromJson(json['cloud'] as Map<String, dynamic>)
            : null,
        lan: json['lan'] is Map<String, dynamic>
            ? LanProfile.fromJson(json['lan'] as Map<String, dynamic>)
            : null,
        siteId: json['siteId'] as String?,
        siteName: json['siteName'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'mode': mode.name,
        'cloud': cloud?.toJson(),
        'lan': lan?.toJson(),
        'siteId': siteId,
        'siteName': siteName,
      };
}
