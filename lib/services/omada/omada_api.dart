import '../../models/omada_acl.dart';
import '../../models/omada_groups.dart';
import '../../models/omada_models.dart';
import 'omada_exception.dart';
import 'omada_http.dart';
import 'omada_target.dart';

/// Typed Omada Open API calls for one controller ([target]).
class OmadaApi {
  OmadaApi(this.http, this.target);

  final OmadaHttp http;
  final OmadaTarget target;

  String get _v1 => '${target.apiBase}/v1/${target.omadacId}';
  String get _v2 => '${target.apiBase}/v2/${target.omadacId}';

  static const _page = {'page': 1, 'pageSize': 100};

  Future<List<OmadaSite>> listSites() async {
    final result = await http.get('$_v1/sites', query: _page);
    return _rows(result).map(OmadaSite.fromJson).toList();
  }

  /// Lists the site's SSIDs including their enable state.
  ///
  /// Uses the paged v2 list and falls back to the grouped v1 list on older
  /// controllers. The v2 list carries `ssidEnable` (verified on 6.3.0.112);
  /// the detail is only fetched for entries without it. Detail responses
  /// include the Wi-Fi passphrase, so avoid them where possible.
  Future<List<OmadaSsid>> listSsids(String siteId) async {
    List<OmadaSsid> ssids;
    try {
      final result = await http.get('$_v2/sites/$siteId/wireless-network/ssids', query: _page);
      ssids = _rows(result).map((j) => OmadaSsid.fromJson(j)).toList();
    } on OmadaException catch (e) {
      if (!_isUnsupported(e)) rethrow;
      final result = await http.get('$_v1/sites/$siteId/wireless-network/ssids', query: {'type': 1});
      ssids = [
        for (final group in _rows(result))
          for (final s in _list(group['ssidList']))
            OmadaSsid.fromJson(s,
                wlanId: group['wlanId']?.toString(), wlanName: group['wlanName']?.toString()),
      ];
    }

    final detailed = <OmadaSsid>[];
    for (final s in ssids) {
      if (s.id.isEmpty) continue;
      // The v2 list on 6.3 already carries ssidEnable; only older lists don't.
      if (s.enabled != null) {
        detailed.add(s);
        continue;
      }
      try {
        detailed.add(s.mergeDetail(await getSsid(siteId, s.id)));
      } on OmadaException catch (e) {
        if (!_isUnsupported(e)) rethrow;
        detailed.add(s);
      }
    }
    return detailed;
  }

  Future<OmadaSsid> getSsid(String siteId, String ssidId) async {
    final result = await http.get('$_v1/sites/$siteId/wireless-network/ssids/$ssidId');
    if (result is! Map<String, dynamic>) {
      throw const OmadaException(OmadaException.badResponse, 'SSID detail had no result object');
    }
    return OmadaSsid.fromJson(result);
  }

  /// Turns an SSID on or off for the whole site (controller 6.3+).
  ///
  /// This triggers re-provisioning of all APs (on 6.3.0.112 the APs applied it after 1-4 minutes).
  /// It is sent exactly once; confirm the outcome with [getSsid].
  Future<void> setSsidEnabled(String siteId, String ssidId, bool enabled) async {
    await http.patch(
      '$_v1/sites/$siteId/wireless-network/ssids/$ssidId/enable',
      body: {'ssidEnable': enabled},
    );
  }

  static const _bigPage = {'page': 1, 'pageSize': 1000};

  // --- Clients -----------------------------------------------------------------

  /// All clients known to the site, online and offline (v2 list, `scope: 0`).
  /// Falls back to the v1 list of online clients on older controllers.
  Future<List<OmadaClient>> listClients(String siteId) async {
    Object? result;
    try {
      // A read, despite being a POST.
      result = await http.post('$_v2/sites/$siteId/clients', body: {..._bigPage, 'scope': 0});
    } on OmadaException catch (e) {
      if (!_isUnsupported(e)) rethrow;
      result = await http.get('$_v1/sites/$siteId/clients', query: _bigPage);
    }
    return _rows(result).map(OmadaClient.fromJson).where((c) => c.mac.isNotEmpty).toList();
  }

  Future<List<DhcpReservation>> listDhcpReservations(String siteId) async {
    final result = await http.get('$_v1/sites/$siteId/setting/service/dhcp', query: _bigPage);
    return _rows(result).map(DhcpReservation.fromJson).whereType<DhcpReservation>().toList();
  }

  // --- Group profiles --------------------------------------------------------------

  /// IP and MAC groups of the site (other group types are skipped).
  Future<List<OmadaGroup>> listGroups(String siteId) async {
    final result = await http.get('$_v1/sites/$siteId/profiles/groups');
    return _rows(result).map(OmadaGroup.fromJson).whereType<OmadaGroup>().toList();
  }

  /// Creates [group] and returns its new ID. Sent once.
  Future<String?> createGroup(String siteId, OmadaGroup group) async {
    final result = await http.post('$_v1/sites/$siteId/profiles/groups', body: group.toBody());
    return result is Map ? result['id']?.toString() : null;
  }

  /// Replaces the group's entries with those of [group]. Sent once.
  Future<void> updateGroup(String siteId, OmadaGroup group) => http.patch(
        '$_v1/sites/$siteId/profiles/groups/${group.type.code}/${group.id}',
        body: group.toBody(),
      );

  Future<void> deleteGroup(String siteId, OmadaGroup group) =>
      http.send('DELETE', '$_v1/sites/$siteId/profiles/groups/${group.type.code}/${group.id}');

  // --- Gateway ACLs and capability ------------------------------------------------------

  /// What the gateway supports. Older controllers without the endpoint are
  /// treated as supporting ACLs.
  Future<SiteCapacity> siteCapacity(String siteId) async {
    try {
      final result = await http.get('$_v1/sites/$siteId/capacity');
      return result is Map<String, dynamic> ? SiteCapacity.fromJson(result) : const SiteCapacity();
    } on OmadaException catch (e) {
      if (_isUnsupported(e)) return const SiteCapacity();
      rethrow;
    }
  }

  Future<List<GatewayAcl>> listGatewayAcls(String siteId) async {
    final result = await http.get('$_v1/sites/$siteId/acls/osg-acls', query: _bigPage);
    return _rows(result).map(GatewayAcl.fromJson).toList();
  }

  /// Creates a gateway ACL. The response carries no ID; list the rules to
  /// find it. Sent once.
  Future<void> createGatewayAcl(String siteId, Map<String, dynamic> body) =>
      http.post('$_v1/sites/$siteId/acls/osg-acls', body: body);

  /// Replaces a gateway ACL with [body] (the full rule). Sent once.
  Future<void> updateGatewayAcl(String siteId, String aclId, Map<String, dynamic> body) =>
      http.send('PUT', '$_v1/sites/$siteId/acls/osg-acls/$aclId', body: body);

  Future<void> deleteAcl(String siteId, String aclId) =>
      http.send('DELETE', '$_v1/sites/$siteId/acls/$aclId');

  static bool _isUnsupported(OmadaException e) =>
      e.httpStatus == 404 || e.httpStatus == 405 || e.code == -1600;
}

/// Account-level cloud API (controller v6.4+), authenticated with an
/// account-level credential's token.
class OmadaAccountApi {
  OmadaAccountApi(this.http, this.region);

  final OmadaHttp http;
  final OmadaRegion region;

  Future<List<OmadaOrg>> listOrganizations() async {
    final result = await http.get('${region.host}/v1/organizations', query: OmadaApi._page);
    return _rows(result).map(OmadaOrg.fromJson).toList();
  }
}

/// Reads `GET {baseUrl}/api/info` on a LAN controller (no auth). This is the
/// controller's internal info endpoint; it reports the Omada ID and version.
Future<ControllerInfo> fetchControllerInfo(OmadaHttp http, String baseUrl) async {
  final result = await http.send('GET', '${stripTrailingSlash(baseUrl)}/api/info', auth: false);
  if (result is Map<String, dynamic>) return ControllerInfo.fromJson(result);
  throw const OmadaException(OmadaException.badResponse, 'Controller info had no result object');
}

/// Extracts rows from either a paged `{data: [...]}` result or a bare list.
List<Map<String, dynamic>> _rows(Object? result) {
  if (result is Map<String, dynamic>) return _list(result['data']);
  return _list(result);
}

List<Map<String, dynamic>> _list(Object? value) =>
    value is List ? value.whereType<Map<String, dynamic>>().toList() : const [];
