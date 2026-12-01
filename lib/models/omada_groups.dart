// Clients, DHCP reservations and group profiles (IP and MAC groups).
// No Flutter imports, so `tool/omada_probe.dart` can use these too.

String? _str(Object? v) {
  final s = v?.toString().trim();
  return s == null || s.isEmpty ? null : s;
}

bool? _bool(Object? v) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  if (v is String) return v == 'true' || v == '1';
  return null;
}

int? _int(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}');

List<Map<String, dynamic>> _maps(Object? v) =>
    v is List ? v.whereType<Map<String, dynamic>>().toList() : const [];

/// Normalizes a MAC address to Omada's `AA-BB-CC-DD-EE-FF` form.
String normalizeMac(String mac) {
  final hex = mac.replaceAll(RegExp('[^0-9a-fA-F]'), '').toUpperCase();
  if (hex.length != 12) return mac.trim().toUpperCase();
  return [for (var i = 0; i < 12; i += 2) hex.substring(i, i + 2)].join('-');
}

/// True for a locally administered MAC (bit 1 of the first byte set), which is
/// what phones and laptops use for "private" / randomized Wi-Fi addresses.
/// Such a MAC can change (per network, or on rotation), and with it the
/// device's IP and any DHCP reservation or MAC group match.
bool isRandomMac(String mac) {
  final hex = mac.replaceAll(RegExp('[^0-9a-fA-F]'), '');
  if (hex.length != 12) return false;
  return int.parse(hex.substring(0, 2), radix: 16) & 0x02 != 0;
}

/// Parses dotted IPv4 into a 32-bit int, or null.
int? _ipv4(String? ip) {
  final parts = (ip ?? '').trim().split('.');
  if (parts.length != 4) return null;
  var value = 0;
  for (final p in parts) {
    final n = int.tryParse(p);
    if (n == null || n < 0 || n > 255) return null;
    value = (value << 8) | n;
  }
  return value;
}

/// True if [ip] lies within [network]/[mask].
bool ipInSubnet(String ip, String network, int mask) {
  final a = _ipv4(ip);
  final b = _ipv4(network);
  if (a == null || b == null || mask < 0 || mask > 32) return false;
  if (mask == 0) return true;
  final m = (0xFFFFFFFF << (32 - mask)) & 0xFFFFFFFF;
  return (a & m) == (b & m);
}

/// A client known to the controller, online or offline.
class OmadaClient {
  const OmadaClient({
    required this.mac,
    required this.name,
    this.hostName,
    this.ip,
    this.reservedIp,
    this.active = false,
    this.wireless,
    this.ssid,
    this.networkName,
    this.deviceCategory,
    this.lastSeen,
  });

  /// `AA-BB-CC-DD-EE-FF`.
  final String mac;

  /// The alias set in the controller, falling back to the host name or MAC.
  final String name;
  final String? hostName;

  /// Current (or last known) IP address.
  final String? ip;

  /// IP from a DHCP reservation, if the client has one.
  final String? reservedIp;
  final bool active;
  final bool? wireless;
  final String? ssid;
  final String? networkName;
  final String? deviceCategory;
  final DateTime? lastSeen;

  /// The IP that belongs to this client right now: its reservation (what it
  /// always gets back), else its current IP while it is online. An offline
  /// client's last IP is not used, because DHCP may have handed it to another
  /// device since.
  String? get effectiveIp => reservedIp ?? (active ? ip : null);

  /// The device uses a randomized ("private") MAC, which may change.
  bool get randomMac => isRandomMac(mac);

  factory OmadaClient.fromJson(Map<String, dynamic> json) {
    final mac = normalizeMac(_str(json['mac']) ?? '');
    final seen = _int(json['lastSeen']);
    return OmadaClient(
      mac: mac,
      name: _str(json['name']) ?? _str(json['hostName']) ?? mac,
      hostName: _str(json['hostName']),
      ip: _str(json['ip']),
      active: _bool(json['active']) ?? false,
      wireless: _bool(json['wireless']),
      ssid: _str(json['ssid']),
      networkName: _str(json['networkName']),
      deviceCategory: _str(json['deviceCategory']),
      lastSeen: seen == null || seen <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(seen),
    );
  }

  OmadaClient withReservedIp(String? reserved) => OmadaClient(
        mac: mac,
        name: name,
        hostName: hostName,
        ip: ip,
        reservedIp: reserved,
        active: active,
        wireless: wireless,
        ssid: ssid,
        networkName: networkName,
        deviceCategory: deviceCategory,
        lastSeen: lastSeen,
      );
}

/// A DHCP reservation (`GET /setting/service/dhcp`).
class DhcpReservation {
  const DhcpReservation({required this.mac, required this.ip, this.enabled = true});

  final String mac;
  final String ip;
  final bool enabled;

  static DhcpReservation? fromJson(Map<String, dynamic> json) {
    final mac = _str(json['mac']);
    final ip = _str(json['ip']);
    if (mac == null || ip == null) return null;
    return DhcpReservation(mac: normalizeMac(mac), ip: ip, enabled: _bool(json['status']) ?? true);
  }
}

enum GroupType {
  ip(0, 'IP group'),
  mac(2, 'MAC group');

  const GroupType(this.code, this.label);

  /// Omada group profile type code.
  final int code;
  final String label;

  static GroupType? fromCode(int? code) =>
      GroupType.values.where((t) => t.code == code).firstOrNull;
}

/// One entry of an IP group (`ipList`).
class IpEntry {
  const IpEntry({required this.ip, this.mask = 32, this.description});

  final String ip;
  final int mask;
  final String? description;

  bool get isSingleHost => mask == 32;

  bool contains(String? address) => address != null && ipInSubnet(address, ip, mask);

  String get label => isSingleHost ? ip : '$ip/$mask';

  factory IpEntry.fromJson(Map<String, dynamic> json) => IpEntry(
        ip: _str(json['ip']) ?? '',
        mask: _int(json['mask']) ?? 32,
        description: _str(json['description']),
      );

  Map<String, dynamic> toJson() => {
        'ip': ip,
        'mask': mask,
        if (description != null) 'description': _limit(description!, 512),
      };
}

/// One entry of a MAC group (`macAddressList`).
class MacEntry {
  const MacEntry({required this.mac, this.name});

  final String mac;
  final String? name;

  factory MacEntry.fromJson(Map<String, dynamic> json) => MacEntry(
        mac: normalizeMac(_str(json['macAddress']) ?? ''),
        name: _str(json['name']),
      );

  // `ruleId` is deliberately not sent: the create/modify schema has none.
  Map<String, dynamic> toJson() => {
        'macAddress': mac,
        if (name != null) 'name': _limit(name!, 128),
      };
}

String _limit(String s, int max) => s.length <= max ? s : s.substring(0, max);

/// An IP or MAC group profile. Other group types are ignored by the app.
class OmadaGroup {
  const OmadaGroup({
    required this.id,
    required this.name,
    required this.type,
    this.ips = const [],
    this.macs = const [],
    this.builtIn = false,
  });

  final String id;
  final String name;
  final GroupType type;
  final List<IpEntry> ips;
  final List<MacEntry> macs;

  /// Built-in groups (e.g. `IPGroup_Any`) can't be edited (-33729).
  final bool builtIn;

  int get size => type == GroupType.ip ? ips.length : macs.length;

  /// Parses a group profile, or returns null for types the app doesn't use.
  static OmadaGroup? fromJson(Map<String, dynamic> json) {
    final type = GroupType.fromCode(_int(json['type']));
    if (type == null) return null;
    final name = _str(json['name']) ?? '(unnamed)';
    final ips = _maps(json['ipList']).map(IpEntry.fromJson).toList();
    // IPGroup_Any reports buildIn: null on 6.3, so recognise it by its 0.0.0.0/0 entry too.
    final anyGroup = type == GroupType.ip && ips.length == 1 && ips.single.mask == 0;
    return OmadaGroup(
      id: _str(json['groupId'] ?? json['id']) ?? '',
      name: name,
      type: type,
      ips: ips,
      macs: _maps(json['macAddressList']).map(MacEntry.fromJson).toList(),
      builtIn: _bool(json['buildIn']) == true || anyGroup,
    );
  }

  OmadaGroup copyWith({String? id, List<IpEntry>? ips, List<MacEntry>? macs}) => OmadaGroup(
        id: id ?? this.id,
        name: name,
        type: type,
        ips: ips ?? this.ips,
        macs: macs ?? this.macs,
        builtIn: builtIn,
      );

  /// Body for create (`POST /profiles/groups`) and modify (`PATCH`).
  Map<String, dynamic> toBody() => {
        'name': name,
        'type': type.code,
        if (type == GroupType.ip) 'ipList': [for (final e in ips) e.toJson()],
        if (type == GroupType.mac) 'macAddressList': [for (final e in macs) e.toJson()],
      };

  /// How [client] belongs to this group, or null if it doesn't.
  GroupMembership? membershipOf(OmadaClient client) {
    switch (type) {
      case GroupType.mac:
        final hit = macs.where((e) => e.mac == client.mac).firstOrNull;
        return hit == null ? null : GroupMembership(this, macEntry: hit);
      case GroupType.ip:
        // A /32 entry for the client's IP can be removed; a wider subnet only matches.
        final candidates = {client.reservedIp, client.effectiveIp}.whereType<String>();
        for (final address in candidates) {
          final exact = ips.where((e) => e.isSingleHost && e.ip == address).firstOrNull;
          if (exact != null) return GroupMembership(this, ipEntry: exact);
        }
        for (final address in candidates) {
          final subnet = ips.where((e) => !e.isSingleHost && e.contains(address)).firstOrNull;
          if (subnet != null) return GroupMembership(this, ipEntry: subnet);
        }
        return null;
    }
  }
}

/// A client's place in a group: the entry that matches it.
class GroupMembership {
  const GroupMembership(this.group, {this.ipEntry, this.macEntry});

  final OmadaGroup group;
  final IpEntry? ipEntry;
  final MacEntry? macEntry;

  /// Only exact entries (a MAC, or a single /32 IP) can be removed for one
  /// client; a subnet entry covers other devices too.
  bool get removable => !group.builtIn && (macEntry != null || (ipEntry?.isSingleHost ?? false));
}
