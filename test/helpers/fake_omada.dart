import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:omada_wifi_onoff/services/omada/omada_connection.dart';
import 'package:omada_wifi_onoff/services/omada/omada_transport.dart';

Map<String, dynamic> ok([Object? result]) => {'errorCode': 0, 'msg': 'Success.', 'result': result};

Map<String, dynamic> err(int code, [String msg = 'error']) => {'errorCode': code, 'msg': msg};

class RecordedRequest {
  RecordedRequest(this.method, this.uri, this.headers, this.body);
  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;
  final Object? body;

  String get path => uri.path;
  @override
  String toString() => '$method $uri';
}

typedef FakeHandler = FutureOr<(int, Object?)> Function(RecordedRequest request);

/// Dio adapter that answers from [handler] and records every request.
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.handler);

  final FakeHandler handler;
  final List<RecordedRequest> requests = [];

  @override
  Future<ResponseBody> fetch(
      RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    Object? body;
    if (requestStream != null) {
      final bytes = await requestStream.expand((b) => b).toList();
      final text = utf8.decode(bytes);
      body = text.isEmpty ? null : jsonDecode(text);
    }
    final request = RecordedRequest(options.method, options.uri, options.headers, body);
    requests.add(request);
    final (status, response) = await handler(request);
    return ResponseBody.fromString(
      response is String ? response : jsonEncode(response),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Dio fakeDio(FakeAdapter adapter) => Dio(BaseOptions(
      validateStatus: (_) => true,
      responseType: ResponseType.plain,
    ))
      ..httpClientAdapter = adapter;

/// A tiny in-memory Omada controller covering the endpoints the app uses,
/// reachable both on the LAN and through the cloud relay.
class FakeOmada {
  FakeOmada({
    Map<String, bool>? ssids,
    this.v2Supported = true,
    this.lanCert,
    List<Map<String, dynamic>>? clients,
    List<Map<String, dynamic>>? groups,
  })  : ssidEnabled = ssids ?? {'ssid-home': true, 'ssid-guest': false},
        clients = clients ?? defaultClients(),
        groups = groups ?? defaultGroups() {
    adapter = FakeAdapter(_handle);
  }

  static const omadacId = 'omadac123';
  static const siteId = 'site1';
  static const deviceId = 'DEV1';
  static const serverHost = 'https://euw1-omada-northbound.tplinkcloud.com';
  static const lanUrl = 'https://192.168.0.2:8043';

  final Map<String, bool> ssidEnabled;
  final bool v2Supported;
  final String? lanCert;
  late final FakeAdapter adapter;

  int tokenRequests = 0;

  /// When > 0, that many resource calls fail with "token expired".
  int expireNextCalls = 0;

  /// Makes `PATCH .../enable` fail with this error code.
  int? failEnableWith;

  /// Makes the SSID list fail with this error code.
  int? failSsidListWith;

  /// Known clients (v2 list rows). `active: false` ones are offline.
  final List<Map<String, dynamic>> clients;

  /// DHCP reservations: MAC → IP.
  Map<String, String> reservations = {'AA-AA-AA-AA-AA-03': '192.168.0.30'};

  /// Group profiles as the controller stores them.
  final List<Map<String, dynamic>> groups;
  int _groupSeq = 0;

  /// Makes group writes (POST/PATCH/DELETE) fail with this error code.
  int? failGroupWriteWith;

  /// Gateway ACLs as the controller stores them.
  final List<Map<String, dynamic>> acls = [];
  int _aclSeq = 0;

  /// `capacity.firewall`: false simulates a gateway without ACL support.
  bool firewall = true;

  /// Makes ACL writes fail with this error code.
  int? failAclWriteWith;

  Map<String, dynamic>? acl(String id) => acls.where((a) => a['id'] == id).firstOrNull;

  /// The app's internet rule for a MAC group, if any.
  Map<String, dynamic>? internetRule(String macGroupId) =>
      acls.where((a) => '${a['description']}'.endsWith('MAC group $macGroupId')).firstOrNull;

  static const _aclRequired = [
    'description', 'status', 'policy', 'protocols', 'sourceIds', 'syslog',
    'sourceType', 'destinationType', 'direction', 'stateMode',
  ];

  static List<Map<String, dynamic>> defaultClients() => [
        {'mac': 'AA-AA-AA-AA-AA-01', 'name': 'Alex iPad', 'ip': '192.168.0.21', 'active': true, 'wireless': true, 'ssid': 'HomeWiFi'},
        {'mac': 'AA-AA-AA-AA-AA-02', 'name': 'Sam Phone', 'ip': '192.168.0.22', 'active': true, 'wireless': true, 'ssid': 'HomeWiFi'},
        {'mac': 'AA-AA-AA-AA-AA-03', 'name': 'Living room TV', 'ip': '192.168.0.30', 'active': true, 'wireless': false, 'networkName': 'Default'},
        {'mac': 'AA-AA-AA-AA-AA-04', 'name': 'Old laptop', 'active': false, 'wireless': true, 'lastSeen': 1764000000000},
      ];

  static List<Map<String, dynamic>> defaultGroups() => [
        {'groupId': 'grp-any', 'name': 'IPGroup_Any', 'type': 0, 'count': 1, 'ipList': [{'ip': '0.0.0.0', 'mask': 0}]},
        {'groupId': 'grp-domain', 'name': 'DomainGroup_Any', 'type': 7, 'buildIn': true, 'count': 1},
        {'groupId': 'grp-alex', 'name': 'Alex devices', 'type': 2, 'count': 1, 'macAddressList': [{'ruleId': 1, 'name': 'Alex iPad', 'macAddress': 'AA-AA-AA-AA-AA-01'}]},
        {'groupId': 'grp-tv', 'name': 'TVs', 'type': 0, 'count': 1, 'ipList': [{'ip': '192.168.0.30', 'mask': 32}]},
      ];

  Map<String, dynamic>? group(String id) => groups.where((g) => g['groupId'] == id).firstOrNull;

  /// Ignores enable requests (simulates a controller that doesn't apply them).
  bool ignoreEnable = false;

  List<RecordedRequest> get requests => adapter.requests;

  /// Connector whose Dio instances all hit this fake.
  OmadaConnector connector() => OmadaConnector(
        dioFactory: ({CertTrust? trust, Duration connectTimeout = Duration.zero}) {
          trust?.observedSha256 = lanCert;
          return fakeDio(adapter);
        },
      );

  (int, Object?) _handle(RecordedRequest r) {
    final path = r.path;

    if (path == '/api/info') {
      return (200, ok({'controllerVer': '6.3.0.111', 'apiVer': '3', 'omadacId': omadacId}));
    }
    if (path == '/openapi/authorize/token' || path == '/authorize/account/token') {
      tokenRequests++;
      return (200, ok({'accessToken': 'AT-$tokenRequests', 'tokenType': 'bearer', 'expiresIn': 7200}));
    }
    if (path == '/v1/organizations') {
      return (200, ok({
        'totalRows': 1,
        'data': [
          {
            'orgName': 'Home',
            'online': true,
            'deviceId': deviceId,
            'omadacId': omadacId,
            'orgVersion': '6.4.0.10',
            'deviceType': 'SMB.OMADA.HARDWARECONTROLLER',
            'serverHost': serverHost,
          }
        ]
      }));
    }

    // Resource paths, LAN (/openapi/...) or cloud (/v1/cloudaccess/DEV1/openapi/...).
    final openapi = path.indexOf('/openapi/');
    if (openapi < 0) return (404, '');
    final rest = path.substring(openapi + '/openapi'.length);

    if (expireNextCalls > 0) {
      expireNextCalls--;
      return (200, err(-44112, 'The access token has expired'));
    }
    if (r.headers['Authorization'] is! String ||
        !(r.headers['Authorization'] as String).startsWith('AccessToken=AT-')) {
      return (401, err(-44113, 'The access token is invalid'));
    }

    final base = '/v1/$omadacId/sites';
    if (rest == base) {
      return (200, ok({
        'totalRows': 1,
        'data': [
          {'siteId': siteId, 'name': 'Home'}
        ]
      }));
    }
    if (rest == '/v2/$omadacId/sites/$siteId/wireless-network/ssids') {
      if (failSsidListWith != null) return (200, err(failSsidListWith!, 'list failed'));
      if (!v2Supported) return (404, '');
      return (200, ok({
        'totalRows': ssidEnabled.length,
        'data': [
          for (final id in ssidEnabled.keys)
            {'ssidId': id, 'id': id, 'name': _name(id), 'ssidEnable': ssidEnabled[id], 'band': 3, 'broadcast': true},
        ],
      }));
    }
    if (rest == '$base/$siteId/wireless-network/ssids' && r.uri.queryParameters['type'] == '1') {
      return (200, ok([
        {
          'wlanId': 'wlan1',
          'wlanName': 'Default',
          'ssidList': [
            for (final id in ssidEnabled.keys) {'id': id, 'ssidId': id, 'ssidName': _name(id)},
          ],
        }
      ]));
    }
    if (rest == '/v2/$omadacId/sites/$siteId/clients' && r.method == 'POST') {
      final scope = (r.body as Map)['scope'];
      final rows = [for (final c in clients) if (scope == 0 || c['active'] == true) c];
      return (200, ok({'totalRows': rows.length, 'data': rows}));
    }
    if (rest == '$base/$siteId/clients') {
      final rows = [for (final c in clients) if (c['active'] == true) c];
      return (200, ok({'totalRows': rows.length, 'data': rows}));
    }
    if (rest == '$base/$siteId/setting/service/dhcp') {
      return (200, ok({
        'totalRows': reservations.length,
        'data': [for (final e in reservations.entries) {'mac': e.key, 'ip': e.value, 'status': true}],
      }));
    }
    if (rest == '$base/$siteId/capacity') {
      return (200, ok({'firewall': firewall, 'macFilter': false}));
    }
    if (rest == '$base/$siteId/acls/osg-acls') {
      if (r.method == 'GET') return (200, ok({'totalRows': acls.length, 'data': acls}));
      if (r.method != 'POST') return (405, '');
      if (failAclWriteWith != null) return (200, err(failAclWriteWith!, 'failed'));
      final body = Map<String, dynamic>.from(r.body as Map);
      if (_aclRequired.any((k) => !body.containsKey(k))) return (200, err(-1001, 'missing field'));
      acls.add({...body, 'id': 'acl-${++_aclSeq}', 'index': acls.length + 1});
      return (200, ok());
    }
    final aclPath = RegExp('^$base/$siteId/acls/(osg-acls/)?([^/]+)\$').firstMatch(rest);
    if (aclPath != null && acl(aclPath.group(2)!) != null) {
      final a = acl(aclPath.group(2)!)!;
      if (failAclWriteWith != null) return (200, err(failAclWriteWith!, 'failed'));
      if (aclPath.group(1) == null && r.method == 'DELETE') {
        acls.remove(a);
        return (200, ok());
      }
      if (aclPath.group(1) == null || r.method != 'PUT') return (405, '');
      final body = Map<String, dynamic>.from(r.body as Map);
      if (_aclRequired.any((k) => !body.containsKey(k))) return (200, err(-1001, 'missing field'));
      a.addAll(body);
      return (200, ok());
    }
    if (rest == '$base/$siteId/profiles/groups') {
      if (r.method == 'GET') return (200, ok(groups));
      if (r.method != 'POST') return (405, '');
      if (failGroupWriteWith != null) return (200, err(failGroupWriteWith!, 'failed'));
      final body = Map<String, dynamic>.from(r.body as Map);
      if (groups.any((g) => g['name'] == body['name'])) return (200, err(-33702, 'name exists'));
      final entries = (body['ipList'] ?? body['macAddressList']) as List?;
      if (entries == null || entries.isEmpty) return (200, err(-1001, 'list should not be empty'));
      final id = 'grp-new-${++_groupSeq}';
      groups.add({...body, 'groupId': id, 'count': entries.length});
      return (200, ok({'id': id}));
    }
    final groupPath = RegExp('^$base/$siteId/profiles/groups/([0-9]+)/([^/]+)\$').firstMatch(rest);
    if (groupPath != null) {
      final g = group(groupPath.group(2)!);
      if (g == null || '${g['type']}' != groupPath.group(1)) return (200, err(-33700, 'group not found'));
      if (failGroupWriteWith != null) return (200, err(failGroupWriteWith!, 'failed'));
      if (r.method == 'DELETE') {
        if (acls.any((a) => (a['sourceIds'] as List).contains(g['groupId']))) {
          return (200, err(-33730, 'group is in use'));
        }
        groups.remove(g);
        return (200, ok());
      }
      if (r.method != 'PATCH') return (405, '');
      if (g['name'] == 'IPGroup_Any') return (200, err(-33729, 'default group'));
      final body = Map<String, dynamic>.from(r.body as Map);
      final entries = (body['ipList'] ?? body['macAddressList']) as List? ?? const [];
      if (entries.isEmpty) return (200, err(-1001, 'list should not be empty'));
      g
        ..addAll(body)
        ..['count'] = entries.length;
      return (200, ok());
    }
    final detail = RegExp('^$base/$siteId/wireless-network/ssids/([^/]+)(/enable)?\$').firstMatch(rest);
    if (detail != null) {
      final id = detail.group(1)!;
      if (!ssidEnabled.containsKey(id)) return (200, err(-33000, 'not found'));
      if (detail.group(2) != null) {
        if (r.method != 'PATCH') return (405, '');
        if (failEnableWith != null) return (200, err(failEnableWith!, 'failed'));
        if (!ignoreEnable) ssidEnabled[id] = (r.body as Map)['ssidEnable'] as bool;
        return (200, ok());
      }
      if (r.method != 'GET') return (405, '');
      return (200, ok({
        'id': id,
        'name': _name(id),
        'band': 3,
        'ssidEnable': ssidEnabled[id],
        'pskSetting': {'securityKey': 'hunter2', 'versionPsk': 2},
      }));
    }
    return (404, '');
  }

  static String _name(String id) => id == 'ssid-home' ? 'HomeWiFi' : id == 'ssid-guest' ? 'Guest' : id;
}
