// Omada Open API probe — verify connectivity and endpoints before using the app.
//
// LAN (controller <= 6.3, or any version on the local network):
//   dart run tool/omada_probe.dart --mode lan --url https://192.168.0.2
//
// Cloud (controller 6.4+, account-level credential from the Omada Cloud Portal):
//   dart run tool/omada_probe.dart --mode cloud --region eu
//
// Settings are taken from command-line flags, then environment variables,
// then a `.env` file in the current directory (see `.env.example`):
// OMADA_URL, OMADA_CLIENT_ID, OMADA_CLIENT_SECRET, OMADA_OMADAC_ID.
//
// Read-only by default. Add `--toggle <ssid id or name> --state on|off` to
// flip an SSID — this re-provisions the APs and drops that Wi-Fi ~15-30 s.
//
// Raw read-only queries: `--get <path>` (repeatable) sends an authenticated
// GET and prints the envelope's `result` as JSON. `{omadacId}` and `{siteId}`
// in the path are filled in; the `/openapi` prefix is optional:
//   dart run tool/omada_probe.dart --get "/v1/{omadacId}/sites/{siteId}/clients"
// Paths and fields: docs/omada-api-reference.md, or tool/omada_spec.dart.
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:omada_wifi_onoff/models/omada_models.dart';
import 'package:omada_wifi_onoff/services/omada/omada_api.dart';
import 'package:omada_wifi_onoff/services/omada/omada_connection.dart';
import 'package:omada_wifi_onoff/services/omada/omada_exception.dart';
import 'package:omada_wifi_onoff/services/omada/omada_http.dart' show redactBody;
import 'package:omada_wifi_onoff/services/omada/omada_target.dart';

Future<void> main(List<String> argv) async {
  final parser = ArgParser()
    ..addOption('mode', allowed: ['lan', 'cloud'], defaultsTo: 'lan')
    ..addOption('url', help: 'LAN controller base URL, e.g. https://192.168.0.2 [OMADA_URL]')
    ..addOption('omadac-id', help: 'Omada ID (LAN; auto-detected if omitted) [OMADA_OMADAC_ID]')
    ..addOption('region', allowed: OmadaRegion.values.map((r) => r.name), defaultsTo: 'eu')
    ..addOption('org', help: 'Cloud: organization name or omadacId when several exist')
    ..addOption('client-id', help: '[OMADA_CLIENT_ID]')
    ..addOption('client-secret', help: '[OMADA_CLIENT_SECRET]')
    ..addOption('cert-sha256', help: 'LAN: expected certificate SHA-256 fingerprint')
    ..addOption('site', help: 'Site name or id (default: first site)')
    ..addOption('toggle', help: 'SSID id or name to switch')
    ..addOption('state', allowed: ['on', 'off'])
    ..addMultiOption('get',
        splitCommas: false,
        help: 'Read-only GET of an Open API path, e.g. "/v1/{omadacId}/sites/{siteId}/clients". '
            'Prints the result as JSON. Repeatable. page=1&pageSize=1000 is added unless given.')
    ..addMultiOption('query',
        splitCommas: false,
        help: 'Extra query parameter for --get, as key=value. Repeatable. Use this instead of '
            '"&" in the path: on Windows dart is a .bat wrapper and cmd swallows "&".')
    ..addFlag('verbose',
        abbr: 'v', help: 'Print raw requests/responses (default on, off with --get)', defaultsTo: true)
    ..addFlag('help', abbr: 'h', negatable: false);

  final ArgResults args;
  try {
    args = parser.parse(argv);
  } on FormatException catch (e) {
    _fail('${e.message}\n\n${parser.usage}');
  }
  if (args.flag('help')) {
    print(parser.usage);
    return;
  }

  final env = _loadEnv();
  final clientId = args.option('client-id') ?? env['OMADA_CLIENT_ID'];
  final clientSecret = args.option('client-secret') ?? env['OMADA_CLIENT_SECRET'];
  if (clientId == null || clientSecret == null) {
    _fail('Provide --client-id/--client-secret, OMADA_CLIENT_ID/OMADA_CLIENT_SECRET, '
        'or a .env file (copy .env.example).');
  }
  if (args.option('toggle') != null && args.option('state') == null) {
    _fail('--toggle requires --state on|off');
  }

  final gets = args.multiOption('get');
  if (gets.isNotEmpty && args.option('toggle') != null) _fail('--get cannot be combined with --toggle');
  final verbose = gets.isEmpty || args.wasParsed('verbose') ? args.flag('verbose') : false;
  // With --get, progress goes to stderr so stdout is just the JSON.
  final void Function(Object?) out = gets.isEmpty ? print : stderr.writeln;
  _out = out;
  final connector = OmadaConnector(log: verbose ? (l) => out('   $l') : null);

  try {
    final OmadaConnection conn;
    if (args.option('mode') == 'lan') {
      conn = await _connectLan(connector, args, env, clientId, clientSecret);
    } else {
      conn = await _connectCloud(connector, args, clientId, clientSecret);
    }

    _step('List sites');
    final sites = await conn.api.listSites();
    for (final s in sites) {
      out('   • ${s.name}  (siteId ${s.id})');
    }
    if (sites.isEmpty) _fail('No sites visible to this credential.');
    final wanted = args.option('site');
    final site = wanted == null
        ? sites.first
        : sites.firstWhere((s) => s.id == wanted || s.name == wanted,
            orElse: () => _fail('Site "$wanted" not found.'));

    if (gets.isNotEmpty) {
      for (final path in gets) {
        _step('GET $path');
        final result = await conn.api.http.get(_resolvePath(conn.api.target, path, site.id),
            query: _query(path, args.multiOption('query')));
        print(redactBody(const JsonEncoder.withIndent('  ').convert(result)));
      }
      return;
    }

    _step('List SSIDs in "${site.name}"');
    final ssids = await conn.api.listSsids(site.id);
    _printSsids(ssids);

    final toggle = args.option('toggle');
    if (toggle != null) {
      final target = ssids.firstWhere((s) => s.id == toggle || s.name == toggle,
          orElse: () => _fail('SSID "$toggle" not found.'));
      final enable = args.option('state') == 'on';
      _step('Set "${target.name}" ${enable ? 'ON' : 'OFF'}');
      await conn.api.setSsidEnabled(site.id, target.id, enable);
      print('   Accepted by controller. Waiting 5 s for re-provisioning…');
      await Future<void>.delayed(const Duration(seconds: 5));
      _step('Read back "${target.name}"');
      final after = await conn.api.getSsid(site.id, target.id);
      final ok = after.enabled == enable;
      print(ok
          ? '   ✓ ssidEnable is now ${after.enabled}'
          : '   ✗ ssidEnable reads ${after.enabled}, expected $enable');
      if (!ok) exitCode = 2;
    }
    print('\nDone.');
  } on OmadaException catch (e) {
    _fail('Omada error: ${e.friendlyMessage}\n   raw: $e');
  }
}

Future<OmadaConnection> _connectLan(
    OmadaConnector connector, ArgResults args, Map<String, String> env, String clientId,
    String clientSecret) async {
  final url = args.option('url') ?? env['OMADA_URL'] ?? _fail('--url or OMADA_URL is required in LAN mode');
  var omadacId = args.option('omadac-id') ?? env['OMADA_OMADAC_ID'];

  _step('Controller info (GET /api/info, unauthenticated)');
  final probeCreds = LanCredentials(
      baseUrl: url, omadacId: '', clientId: '', clientSecret: '', certSha256: args.option('cert-sha256'));
  final anon = connector.lanAnonymous(probeCreds);
  try {
    final info = await fetchControllerInfo(anon, url);
    _out('   controller ${info.controllerVersion}, api ${info.apiVersion}, omadacId ${info.omadacId}');
    omadacId ??= info.omadacId;
  } on OmadaException catch (e) {
    _out('   (not available: ${e.friendlyMessage})');
  }
  if (omadacId == null || omadacId.isEmpty) _fail('Pass --omadac-id (shown on the credential\'s View page).');

  final creds = LanCredentials(
    baseUrl: url,
    omadacId: omadacId,
    clientId: clientId,
    clientSecret: clientSecret,
    certSha256: args.option('cert-sha256'),
  );
  final conn = connector.lan(creds);
  _step('Get access token (client credentials)');
  await conn.api.http.tokens!.accessToken();
  _out('   ✓ token OK. Certificate SHA-256: ${conn.trust?.observedSha256 ?? '(publicly trusted)'}');
  return conn;
}

Future<OmadaConnection> _connectCloud(
    OmadaConnector connector, ArgResults args, String clientId, String clientSecret) async {
  final region = OmadaRegion.fromName(args.option('region'));
  final creds = CloudCredentials(region: region, clientId: clientId, clientSecret: clientSecret);

  _step('Account token + organizations (${region.host})');
  final orgs = await connector.cloudAccount(creds).listOrganizations();
  for (final o in orgs) {
    _out('   • ${o.name}  v${o.version}  online=${o.online}  type=${o.deviceType}\n'
        '     omadacId ${o.omadacId}  deviceId ${o.deviceId}\n     serverHost ${o.serverHost}');
  }
  if (orgs.isEmpty) _fail('No organizations visible to this account credential.');
  final wanted = args.option('org');
  final org = wanted == null
      ? orgs.first
      : orgs.firstWhere((o) => o.name == wanted || o.omadacId == wanted,
          orElse: () => _fail('Organization "$wanted" not found.'));
  if (org.isBelowCloudMinimum) {
    _out('   ! ${org.name} reports v${org.version}; cloud relay needs 6.4+. Continuing anyway.');
  }
  return connector.cloud(creds, org);
}

void _printSsids(List<OmadaSsid> ssids) {
  if (ssids.isEmpty) print('   (none)');
  for (final s in ssids) {
    final state = switch (s.enabled) { true => 'ON ', false => 'OFF', null => '?  ' };
    print('   [$state] ${s.name}  ${s.bandLabel}  (id ${s.id}${s.wlanName != null ? ', WLAN ${s.wlanName}' : ''})');
  }
}

/// Environment variables layered over a `.env` file in the working directory.
/// Empty values are treated as unset.
Map<String, String> _loadEnv() {
  final values = <String, String>{};
  final file = File('.env');
  if (file.existsSync()) {
    for (final raw in file.readAsLinesSync()) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#') || !line.contains('=')) continue;
      final i = line.indexOf('=');
      var value = line.substring(i + 1).trim();
      if (value.length >= 2 &&
          ((value.startsWith('"') && value.endsWith('"')) ||
              (value.startsWith("'") && value.endsWith("'")))) {
        value = value.substring(1, value.length - 1);
      }
      values[line.substring(0, i).trim()] = value;
    }
  }
  values.addAll(Platform.environment);
  values.removeWhere((_, v) => v.isEmpty);
  return values;
}

/// Builds the full URL for a `--get` path: fills in `{omadacId}`/`{siteId}`
/// and accepts the path with or without the `/openapi` prefix.
String _resolvePath(OmadaTarget target, String path, String siteId) {
  var p = path.trim();
  if (!p.startsWith('/')) p = '/$p';
  if (p.startsWith('/openapi/')) p = p.substring('/openapi'.length);
  if (!p.startsWith('/v1/') && !p.startsWith('/v2/') && !p.startsWith('/v3/')) {
    _fail('--get path must start with /v1/, /v2/ or /v3/ (optionally after /openapi): $path');
  }
  p = p.replaceAll('{omadacId}', target.omadacId).replaceAll('{siteId}', siteId);
  return '${target.apiBase}$p';
}

/// Query parameters for `--get`: `--query key=value` pairs, plus default
/// paging (`page=1`, `pageSize=1000`) unless the path or `--query` sets it.
/// Non-paged endpoints ignore the extra parameters.
Map<String, dynamic> _query(String path, List<String> pairs) {
  final query = <String, dynamic>{};
  for (final pair in pairs) {
    final i = pair.indexOf('=');
    if (i <= 0) _fail('--query must be key=value: $pair');
    query[pair.substring(0, i)] = pair.substring(i + 1);
  }
  if (!path.contains('page=') && !query.containsKey('page')) {
    query['page'] = 1;
    query['pageSize'] = 1000;
  }
  return query;
}

/// Progress output: stdout normally, stderr with `--get` so stdout is pure JSON.
void Function(Object?) _out = print;

void _step(String title) => _out('\n== $title');

Never _fail(String message) {
  stderr.writeln('\n$message');
  exit(1);
}
