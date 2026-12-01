import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omada_wifi_onoff/models/omada_groups.dart';
import 'package:omada_wifi_onoff/providers/groups.dart';
import 'package:omada_wifi_onoff/services/omada/omada_exception.dart';

import '../helpers/fake_omada.dart';
import '../helpers/test_settings.dart';

void main() {
  late FakeOmada fake;
  late ProviderContainer c;

  setUp(() {
    fake = FakeOmada();
    c = ProviderContainer(overrides: fakeOverrides(fake, settings: configured()), retry: (_, _) => null);
    addTearDown(c.dispose);
  });

  Future<OmadaGroup> groupNamed(String name) async =>
      (await c.read(groupListProvider.future)).firstWhere((g) => g.name == name);

  Future<OmadaClient> clientNamed(String name) async =>
      (await c.read(clientListProvider.future)).firstWhere((x) => x.name == name);

  int writes() => fake.requests.where((r) => r.method != 'GET' && r.path.contains('/profiles/groups')).length;

  test('lists clients online first, with reserved IPs merged in', () async {
    final clients = await c.read(clientListProvider.future);
    expect(clients.map((x) => x.name), ['Alex iPad', 'Living room TV', 'Sam Phone', 'Old laptop']);
    expect(clients.firstWhere((x) => x.name == 'Living room TV').reservedIp, '192.168.0.30');
    expect(clients.last.active, isFalse);
  });

  test('lists IP and MAC groups only, MAC first', () async {
    final groups = await c.read(groupListProvider.future);
    expect(groups.map((g) => g.name), ['Alex devices', 'IPGroup_Any', 'TVs']);
    expect(groups[1].builtIn, isTrue);
  });

  test('adds clients to a MAC group with one PATCH of the full list', () async {
    final max = await groupNamed('Alex devices');
    final result = await c.read(groupEditorProvider.notifier).addClients(
        max, [await clientNamed('Sam Phone'), await clientNamed('Alex iPad')]);

    expect(result.added.map((x) => x.name), ['Sam Phone']);
    expect(result.alreadyIn.map((x) => x.name), ['Alex iPad']);
    expect(writes(), 1);
    final patch = fake.requests.singleWhere((r) => r.method == 'PATCH');
    expect(patch.path, endsWith('/profiles/groups/2/grp-alex'));
    expect((patch.body as Map)['macAddressList'], [
      {'macAddress': 'AA-AA-AA-AA-AA-01', 'name': 'Alex iPad'},
      {'macAddress': 'AA-AA-AA-AA-AA-02', 'name': 'Sam Phone'},
    ]);
    expect((await groupNamed('Alex devices')).size, 2, reason: 'list refreshed from the controller');
  });

  test('IP groups get /32 entries and skip clients without an IP', () async {
    final tvs = await groupNamed('TVs');
    final result = await c.read(groupEditorProvider.notifier).addClients(
        tvs, [await clientNamed('Sam Phone'), await clientNamed('Old laptop')]);

    expect(result.added.map((x) => x.name), ['Sam Phone']);
    expect(result.noIp.map((x) => x.name), ['Old laptop']);
    expect(fake.group('grp-tv')!['ipList'], [
      {'ip': '192.168.0.30', 'mask': 32},
      {'ip': '192.168.0.22', 'mask': 32, 'description': 'Sam Phone'},
    ]);
  });

  test('removes one entry and keeps the rest', () async {
    fake.group('grp-alex')!['macAddressList'] = [
      {'ruleId': 1, 'macAddress': 'AA-AA-AA-AA-AA-01'},
      {'ruleId': 2, 'macAddress': 'AA-AA-AA-AA-AA-02'},
    ];
    final max = await groupNamed('Alex devices');
    await c.read(groupEditorProvider.notifier).removeEntry(max, mac: max.macs.first);
    expect(fake.group('grp-alex')!['macAddressList'], [
      {'macAddress': 'AA-AA-AA-AA-AA-02'}
    ]);
  });

  test('creates and deletes groups', () async {
    final editor = c.read(groupEditorProvider.notifier);
    await editor.createGroup('TV devices', GroupType.mac, [await clientNamed('Living room TV')]);
    final created = await groupNamed('TV devices');
    expect(created.macs.single.mac, 'AA-AA-AA-AA-AA-03');

    await editor.deleteGroup(created);
    expect((await c.read(groupListProvider.future)).any((g) => g.name == 'TV devices'), isFalse);
  });

  test('a rejected write is reported and not retried', () async {
    fake.failGroupWriteWith = -33708;
    final max = await groupNamed('Alex devices');
    await expectLater(
      c.read(groupEditorProvider.notifier).addClients(max, [await clientNamed('Sam Phone')]),
      throwsA(isA<OmadaException>().having((e) => e.code, 'code', -33708)),
    );
    expect(writes(), 1);
    expect(c.read(groupEditorProvider), isEmpty, reason: 'pending state cleared');
  });

  test('refuses to edit built-in groups', () async {
    final any = await groupNamed('IPGroup_Any');
    await expectLater(
      c.read(groupEditorProvider.notifier).addClients(any, [await clientNamed('Sam Phone')]),
      throwsA(isA<OmadaException>()),
    );
    expect(writes(), 0);
  });

  test('a group deleted elsewhere is reported as gone', () async {
    final max = await groupNamed('Alex devices');
    fake.groups.removeWhere((g) => g['groupId'] == 'grp-alex');
    await expectLater(
      c.read(groupEditorProvider.notifier).addClients(max, [await clientNamed('Sam Phone')]),
      throwsA(isA<GroupNotFound>()),
    );
    expect(writes(), 0);
  });
}
