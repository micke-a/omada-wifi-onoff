// Offline lookup in the official Omada Open API spec (OpenAPI 3, ~1900 paths).
//
//   dart run tool/omada_spec.dart search acl              # regex over path, summary, operationId
//   dart run tool/omada_spec.dart describe createOsgAcl   # params, body, response, error codes
//   dart run tool/omada_spec.dart describe "/sites/{siteId}/clients$"
//
// The spec is downloaded once from TP-Link's public northbound docs and cached
// in .dart_tool/ (gitignored). Use --refresh to download it again.
// It describes the newest controller; check older controllers with
// `tool/omada_probe.dart --get` before relying on a new endpoint.
// ignore_for_file: avoid_print

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';

const _specUrl = 'https://use1-omada-northbound.tplinkcloud.com/v3/api-docs/00%20All';
final _cache = File('.dart_tool/omada_openapi_spec.json');

Future<void> main(List<String> argv) async {
  final parser = ArgParser()
    ..addFlag('refresh', negatable: false, help: 'Download the spec again')
    ..addFlag('msp', negatable: false, help: 'Include MSP-level (/msp/) paths in search')
    ..addOption('depth', defaultsTo: '4', help: 'Schema nesting depth for describe')
    ..addFlag('help', abbr: 'h', negatable: false);
  final args = parser.parse(argv);
  if (args.flag('help') || args.rest.length < 2 || !{'search', 'describe'}.contains(args.rest.first)) {
    print('Usage: dart run tool/omada_spec.dart <search|describe> <pattern> [options]\n${parser.usage}');
    exit(args.flag('help') ? 0 : 64);
  }

  final spec = await _loadSpec(refresh: args.flag('refresh'));
  final pattern = args.rest.sublist(1).join(' ');
  final ops = _operations(spec);

  if (args.rest.first == 'search') {
    final re = RegExp(pattern, caseSensitive: false);
    final hits = ops.where((o) =>
        (args.flag('msp') || !o.path.contains('/msp/')) &&
        (re.hasMatch(o.path) || re.hasMatch(o.summary) || re.hasMatch(o.id)));
    for (final o in hits) {
      print('${o.method.padRight(6)} ${o.path}  |  ${o.summary}  |  ${o.id}');
    }
    stderr.writeln('${hits.length} match(es)');
    return;
  }

  final exact = ops.where((o) => o.id == pattern).toList();
  final re = RegExp(pattern, caseSensitive: false);
  final matches = exact.isNotEmpty ? exact : ops.where((o) => re.hasMatch(o.path)).toList();
  if (matches.isEmpty) {
    stderr.writeln('No operation matches "$pattern". Try: search $pattern');
    exit(1);
  }
  final schemas = (spec['components'] as Map)['schemas'] as Map<String, dynamic>;
  final depth = int.parse(args.option('depth')!);
  for (final o in matches.take(10)) {
    _describe(o, schemas, depth);
  }
  if (matches.length > 10) stderr.writeln('… ${matches.length - 10} more; narrow the pattern.');
}

class _Op {
  _Op(this.method, this.path, this.raw);
  final String method;
  final String path;
  final Map<String, dynamic> raw;
  String get id => raw['operationId'] as String? ?? '';
  String get summary => (raw['summary'] as String? ?? '').trim();
}

List<_Op> _operations(Map<String, dynamic> spec) {
  const methods = {'get', 'post', 'put', 'patch', 'delete'};
  final paths = spec['paths'] as Map<String, dynamic>;
  final keys = paths.keys.toList()..sort();
  return [
    for (final p in keys)
      for (final e in (paths[p] as Map<String, dynamic>).entries)
        if (methods.contains(e.key)) _Op(e.key.toUpperCase(), p, e.value as Map<String, dynamic>),
  ];
}

Future<Map<String, dynamic>> _loadSpec({required bool refresh}) async {
  if (refresh || !_cache.existsSync()) {
    stderr.writeln('Downloading $_specUrl …');
    final client = HttpClient();
    try {
      final response = await (await client.getUrl(Uri.parse(_specUrl))).close();
      if (response.statusCode != 200) {
        stderr.writeln('Download failed: HTTP ${response.statusCode}');
        exit(1);
      }
      _cache.parent.createSync(recursive: true);
      await response.pipe(_cache.openWrite());
    } finally {
      client.close();
    }
  }
  return jsonDecode(_cache.readAsStringSync()) as Map<String, dynamic>;
}

void _describe(_Op o, Map<String, dynamic> schemas, int depth) {
  print('\n${'=' * 8} ${o.method} ${o.path}');
  print('${o.summary}  [${o.id}]');
  final desc = (o.raw['description'] as String? ?? '')
      .replaceAll(RegExp(r'<br\s*/?>'), '\n')
      .replaceAll(RegExp(r'\n{2,}'), '\n')
      .trim();
  if (desc.isNotEmpty) print(desc.split('\n').map((l) => '  $l').join('\n'));

  for (final p in (o.raw['parameters'] as List? ?? const [])) {
    final m = p as Map<String, dynamic>;
    final req = m['required'] == true ? '*' : '';
    print('  param ${m['in']} ${m['name']}$req — ${_oneLine(m['description'])}');
  }
  final body = ((o.raw['requestBody'] as Map?)?['content'] as Map?)?.values.firstOrNull as Map?;
  if (body != null) {
    print('  BODY:');
    _schema(body['schema'] as Map<String, dynamic>, schemas, 2, depth, {});
  }
  final ok = (((o.raw['responses'] as Map?)?['200'] as Map?)?['content'] as Map?)?.values.firstOrNull as Map?;
  if (ok != null) {
    print('  RESPONSE:');
    _schema(ok['schema'] as Map<String, dynamic>, schemas, 2, depth, {});
  }
}

void _schema(Map<String, dynamic> s, Map<String, dynamic> schemas, int indent, int depth, Set<String> seen) {
  final ref = s[r'$ref'] as String?;
  if (ref != null) {
    final name = ref.split('/').last;
    if (seen.contains(name) || depth <= 0) {
      print('${'  ' * indent}<$name>');
      return;
    }
    _schema(schemas[name] as Map<String, dynamic>, schemas, indent, depth - 1, {...seen, name});
    return;
  }
  if (s['type'] == 'array' && s['items'] is Map) {
    _schema(s['items'] as Map<String, dynamic>, schemas, indent, depth, seen);
    return;
  }
  final props = s['properties'] as Map<String, dynamic>? ?? const {};
  final required = (s['required'] as List?)?.cast<String>() ?? const [];
  for (final e in props.entries) {
    final v = e.value as Map<String, dynamic>;
    final items = v['items'] as Map<String, dynamic>?;
    String typeOf(Map<String, dynamic> m) =>
        m['type'] as String? ?? (m[r'$ref'] as String?)?.split('/').last ?? '';
    final type = items != null ? 'array<${typeOf(items)}>' : typeOf(v);
    print('${'  ' * indent}${e.key}${required.contains(e.key) ? '*' : ''}: $type — ${_oneLine(v['description'])}');
    final nested = v.containsKey(r'$ref') ? v : (items != null && items.containsKey(r'$ref') ? items : null);
    if (nested != null) _schema(nested, schemas, indent + 1, depth - 1, seen);
  }
}

String _oneLine(Object? text) => (text as String? ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
