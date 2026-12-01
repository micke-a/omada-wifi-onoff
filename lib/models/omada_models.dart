// Omada Open API data models.
//
// Parsing is intentionally defensive: response shapes were derived from the
// published OpenAPI schemas and vary slightly between controller versions.
// Keep this file free of Flutter imports so `tool/omada_probe.dart` can use it.

String? _str(Object? v) => v?.toString();

bool? _bool(Object? v) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) return v == 'true' || v == '1';
  return null;
}

int? _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');

/// Organization (controller) visible to an account-level cloud credential.
class OmadaOrg {
  const OmadaOrg({
    required this.name,
    required this.deviceId,
    required this.omadacId,
    required this.serverHost,
    this.online,
    this.version,
    this.deviceType,
  });

  final String name;
  final String deviceId;
  final String omadacId;
  final String serverHost;
  final bool? online;
  final String? version;
  final String? deviceType;

  factory OmadaOrg.fromJson(Map<String, dynamic> json) => OmadaOrg(
        name: _str(json['orgName'] ?? json['name']) ?? 'Organization',
        deviceId: _str(json['deviceId']) ?? '',
        omadacId: _str(json['omadacId']) ?? '',
        serverHost: _str(json['serverHost']) ?? '',
        online: _bool(json['online']),
        version: _str(json['orgVersion'] ?? json['version']),
        deviceType: _str(json['deviceType']),
      );

  Map<String, dynamic> toJson() => {
        'orgName': name,
        'deviceId': deviceId,
        'omadacId': omadacId,
        'serverHost': serverHost,
        'online': online,
        'orgVersion': version,
        'deviceType': deviceType,
      };

  /// True if [version] is known to be below 6.4, which cannot be reached via
  /// the cloud relay.
  bool get isBelowCloudMinimum {
    final parts = (version ?? '').split('.').map(int.tryParse).toList();
    if (parts.length < 2 || parts[0] == null || parts[1] == null) return false;
    return parts[0]! < 6 || (parts[0] == 6 && parts[1]! < 4);
  }
}

class OmadaSite {
  const OmadaSite({required this.id, required this.name});

  final String id;
  final String name;

  factory OmadaSite.fromJson(Map<String, dynamic> json) => OmadaSite(
        id: _str(json['siteId'] ?? json['id']) ?? '',
        name: _str(json['name']) ?? 'Site',
      );
}

class OmadaSsid {
  const OmadaSsid({
    required this.id,
    required this.name,
    this.enabled,
    this.band,
    this.broadcast,
    this.guest,
    this.wlanId,
    this.wlanName,
  });

  final String id;
  final String name;

  /// Site-wide SSID enable switch (`ssidEnable`, controller 6.3+). Null when
  /// the controller didn't report it.
  final bool? enabled;

  /// Band bitmask: 1 = 2.4 GHz, 2 = 5 GHz, 4 = 6 GHz.
  final int? band;
  final bool? broadcast;
  final bool? guest;
  final String? wlanId;
  final String? wlanName;

  factory OmadaSsid.fromJson(Map<String, dynamic> json, {String? wlanId, String? wlanName}) =>
      OmadaSsid(
        id: _str(json['id'] ?? json['ssidId']) ?? '',
        name: _str(json['name'] ?? json['ssidName']) ?? '(unnamed)',
        enabled: _bool(json['ssidEnable'] ?? json['enable']),
        band: _int(json['band']),
        broadcast: _bool(json['broadcast']),
        guest: _bool(json['guestNetEnable']),
        wlanId: _str(json['wlanId']) ?? wlanId,
        wlanName: _str(json['wlanName']) ?? wlanName,
      );

  OmadaSsid copyWith({bool? enabled}) => OmadaSsid(
        id: id,
        name: name,
        enabled: enabled ?? this.enabled,
        band: band,
        broadcast: broadcast,
        guest: guest,
        wlanId: wlanId,
        wlanName: wlanName,
      );

  /// Fills fields missing from a list entry with values from the detail call.
  OmadaSsid mergeDetail(OmadaSsid detail) => OmadaSsid(
        id: id,
        name: name,
        enabled: detail.enabled ?? enabled,
        band: band ?? detail.band,
        broadcast: broadcast ?? detail.broadcast,
        guest: guest ?? detail.guest,
        wlanId: wlanId ?? detail.wlanId,
        wlanName: wlanName ?? detail.wlanName,
      );

  String get bandLabel {
    final b = band;
    if (b == null) return '';
    return [
      if (b & 1 != 0) '2.4 GHz',
      if (b & 2 != 0) '5 GHz',
      if (b & 4 != 0) '6 GHz',
    ].join(' · ');
  }
}

/// Unauthenticated controller info from `GET {base}/api/info` (LAN only).
class ControllerInfo {
  const ControllerInfo({this.omadacId, this.controllerVersion, this.apiVersion});

  final String? omadacId;
  final String? controllerVersion;
  final String? apiVersion;

  factory ControllerInfo.fromJson(Map<String, dynamic> json) => ControllerInfo(
        omadacId: _str(json['omadacId']),
        controllerVersion: _str(json['controllerVer']),
        apiVersion: _str(json['apiVer']),
      );
}
