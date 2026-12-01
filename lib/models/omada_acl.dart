// Gateway ACLs and site capability flags. No Flutter imports.

/// Fields accepted by `POST`/`PUT S/acls/osg-acls` (the spec's request body).
/// A `PUT` must carry the whole rule, so reads keep these and drop the rest
/// (`id`, `index`, hit counters…).
const _aclBodyKeys = {
  'description',
  'status',
  'policy',
  'protocols',
  'sourceIds',
  'destinationIds',
  'syslog',
  'sourceType',
  'destinationType',
  'direction',
  'stateMode',
  'states',
  'timeRangeId',
};

/// A gateway (TL-R605/ER605…) ACL rule.
class GatewayAcl {
  const GatewayAcl({required this.id, required this.raw});

  final String id;

  /// The rule as listed by the controller.
  final Map<String, dynamic> raw;

  String get description => raw['description']?.toString() ?? '';

  /// True when the rule is active.
  bool get status => raw['status'] == true || raw['status'] == 1;

  List<String> get sourceIds => [for (final s in (raw['sourceIds'] as List? ?? const [])) '$s'];

  factory GatewayAcl.fromJson(Map<String, dynamic> json) =>
      GatewayAcl(id: json['id']?.toString() ?? '', raw: json);

  /// Full `PUT` body with [status] replaced.
  Map<String, dynamic> toPutBody({required bool status}) => {
        for (final e in raw.entries)
          if (_aclBodyKeys.contains(e.key) && e.value != null) e.key: e.value,
        'status': status,
      };

  // --- Rules managed by this app ----------------------------------------------------

  static final _tag = RegExp(r'WiFiSwitch block internet for MAC group (\S+)');

  /// The MAC group ID if this rule was created by the app to block a MAC
  /// group's internet access.
  String? get managedMacGroupId => _tag.firstMatch(description)?.group(1);

  /// Body for a new internet-blocking rule: LAN→WAN, drop, all protocols,
  /// from [shadowGroupId] (an IP group) to [anyGroupId] (`IPGroup_Any`).
  /// The description tags the MAC group so the rule can be found again; it
  /// sticks to plain ASCII in case the controller restricts characters.
  static Map<String, dynamic> internetBlockBody({
    required String macGroupId,
    required String shadowGroupId,
    required String anyGroupId,
    required bool status,
  }) =>
      {
        'description': 'WiFiSwitch block internet for MAC group $macGroupId',
        'status': status,
        'policy': 0,
        'protocols': [256],
        'sourceType': 1,
        'sourceIds': [shadowGroupId],
        'destinationType': 1,
        'destinationIds': [anyGroupId],
        'direction': {'lanToWan': true, 'lanToLan': false, 'wanInIds': <String>[], 'vpnInIds': <String>[]},
        'stateMode': 0,
        'syslog': false,
      };
}

/// What the site's gateway supports (`GET S/capacity`).
class SiteCapacity {
  const SiteCapacity({this.firewall = true, this.macFilter = false});

  /// Gateway ACLs.
  final bool firewall;
  final bool macFilter;

  factory SiteCapacity.fromJson(Map<String, dynamic> json) => SiteCapacity(
        firewall: json['firewall'] != false,
        macFilter: json['macFilter'] == true,
      );
}
