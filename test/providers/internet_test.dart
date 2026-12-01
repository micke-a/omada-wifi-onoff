import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omada_wifi_onoff/models/omada_groups.dart';
import 'package:omada_wifi_onoff/providers/groups.dart';
import 'package:omada_wifi_onoff/providers/internet.dart';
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

  Future<OmadaGroup> maxGroup() async =>
      (await c.read(groupListProvider.future)).firstWhere((g) => g.id == 'grp-alex');

  InternetController controller() => c.read(internetControllerProvider.notifier);

  List<String> writes() => [
        for (final r in fake.requests)
          if (r.method != 'GET' && !r.path.endsWith('/clients') && !r.path.contains('/authorize/'))
            '${r.method} ${r.path.split('/sites/${FakeOmada.siteId}/').last}',
      ]..removeWhere((w) => w.startsWith('POST ') && w.contains('/v2/'));

  test('starts with no rules and finds IPGroup_Any', () async {
    final state = await c.read(internetProvider.future);
    expect(state.supported, isTrue);
    expect(state.rules, isEmpty);
    expect(state.anyGroupId, 'grp-any');
  });

  test('first switch-off creates a shadow IP group and an enabled drop rule', () async {
    await controller().setAllowed(await maxGroup(), allowed: false);

    final shadow = fake.groups.singleWhere((g) => g['name'] == 'WS-internet Alex devices');
    expect(shadow['type'], 0);
    expect(shadow['ipList'], [
      {'ip': '192.168.0.21', 'mask': 32, 'description': 'Alex iPad'}
    ]);
    final rule = fake.internetRule('grp-alex')!;
    expect(rule['status'], isTrue);
    expect(rule['policy'], 0);
    expect(rule['protocols'], [256]);
    expect(rule['sourceIds'], [shadow['groupId']]);
    expect(rule['destinationIds'], ['grp-any']);
    expect((rule['direction'] as Map)['lanToWan'], isTrue);
    expect(writes(), ['POST profiles/groups', 'POST acls/osg-acls']);

    final state = await c.read(internetProvider.future);
    expect(state.isBlocked(await maxGroup()), isTrue);
    expect(state.shadowGroupIds, {shadow['groupId']});
  });

  test('switching on sends one full PUT with status false', () async {
    await controller().setAllowed(await maxGroup(), allowed: false);
    fake.requests.clear();

    await controller().setAllowed(await maxGroup(), allowed: true);
    expect(writes(), ['PUT acls/osg-acls/acl-1']);
    final put = fake.requests.singleWhere((r) => r.method == 'PUT');
    expect((put.body as Map)['status'], isFalse);
    expect((put.body as Map).containsKey('id'), isFalse, reason: 'only body fields are sent');
    expect(fake.internetRule('grp-alex')!['status'], isFalse);
    expect((await c.read(internetProvider.future)).isBlocked(await maxGroup()), isFalse);
  });

  test('switching off again re-syncs changed addresses before enabling', () async {
    await controller().setAllowed(await maxGroup(), allowed: false);
    await controller().setAllowed(await maxGroup(), allowed: true);
    fake.clients.firstWhere((x) => x['name'] == 'Alex iPad')['ip'] = '192.168.0.99';
    fake.requests.clear();

    await controller().setAllowed(await maxGroup(), allowed: false);
    expect(writes(), [startsWith('PATCH profiles/groups/0/'), 'PUT acls/osg-acls/acl-1']);
    final shadow = fake.groups.singleWhere((g) => g['name'] == 'WS-internet Alex devices');
    expect((shadow['ipList'] as List).single['ip'], '192.168.0.99');
  });

  test('unchanged addresses are not rewritten', () async {
    await controller().setAllowed(await maxGroup(), allowed: false);
    fake.requests.clear();
    await controller().syncAddresses(await maxGroup());
    expect(writes(), isEmpty);
  });

  test('a group without known IPs gets the placeholder entry', () async {
    fake.groups.add({
      'groupId': 'grp-old',
      'name': 'Old stuff',
      'type': 2,
      'macAddressList': [
        {'macAddress': 'AA-AA-AA-AA-AA-04'}
      ],
    });
    final old = (await c.read(groupListProvider.future)).firstWhere((g) => g.id == 'grp-old');
    await controller().setAllowed(old, allowed: false);
    final shadow = fake.groups.singleWhere((g) => g['name'] == 'WS-internet Old stuff');
    expect(shadow['ipList'], [
      {'ip': '0.0.0.0', 'mask': 32, 'description': 'placeholder'}
    ]);
  });

  test('removing control deletes the rule, then the shadow group', () async {
    await controller().setAllowed(await maxGroup(), allowed: false);
    fake.requests.clear();

    await controller().removeControl(await maxGroup());
    expect(writes(), ['DELETE acls/acl-1', startsWith('DELETE profiles/groups/0/')]);
    expect(fake.acls, isEmpty);
    expect(fake.groups.any((g) => '${g['name']}'.startsWith('WS-internet')), isFalse);
  });

  test('a rejected rule is reported and not retried', () async {
    fake.failAclWriteWith = -1005;
    await expectLater(
      controller().setAllowed(await maxGroup(), allowed: false),
      throwsA(isA<OmadaException>().having((e) => e.code, 'code', -1005)),
    );
    expect(writes().where((w) => w.contains('acls')), ['POST acls/osg-acls']);
    expect(c.read(internetControllerProvider), isEmpty);
  });

  test('a rejected rule removes the shadow group it just created', () async {
    fake.failAclWriteWith = -1005;
    await expectLater(controller().setAllowed(await maxGroup(), allowed: false), throwsA(isA<OmadaException>()));
    expect(writes(), ['POST profiles/groups', 'POST acls/osg-acls', startsWith('DELETE profiles/groups/0/')]);
    expect(fake.groups.any((g) => '${g['name']}'.startsWith('WS-internet')), isFalse);
  });

  test('an unused leftover shadow group is reused instead of adding another', () async {
    fake.groups.add({
      'groupId': 'grp-left',
      'name': 'WS-internet Alex devices',
      'type': 0,
      'ipList': [
        {'ip': '0.0.0.0', 'mask': 32}
      ],
    });
    await controller().setAllowed(await maxGroup(), allowed: false);
    expect(writes(), ['PATCH profiles/groups/0/grp-left', 'POST acls/osg-acls']);
    expect(fake.internetRule('grp-alex')!['sourceIds'], ['grp-left']);
    expect(fake.groups.where((g) => '${g['name']}'.startsWith('WS-internet')).length, 1);
  });

  test('offline members without a reservation are not blocked by their last IP', () async {
    fake.clients.add({
      'mac': 'AA-AA-AA-AA-AA-05',
      'name': 'Alex laptop',
      'ip': '192.168.0.40',
      'active': false,
      'wireless': true,
    });
    (fake.group('grp-alex')!['macAddressList'] as List).add({'name': 'Alex laptop', 'macAddress': 'AA-AA-AA-AA-AA-05'});

    await controller().setAllowed(await maxGroup(), allowed: false);
    final shadow = fake.groups.singleWhere((g) => g['name'] == 'WS-internet Alex devices');
    expect([for (final e in shadow['ipList'] as List) e['ip']], ['192.168.0.21'],
        reason: 'DHCP may have given .40 to another device');
    final cov = coverageOf(await maxGroup(), await c.read(clientListProvider.future));
    expect(cov.noIp.single.name, 'Alex laptop');
  });

  test('members sharing an IP are listed once', () async {
    fake.reservations['AA-AA-AA-AA-AA-02'] = '192.168.0.21';
    (fake.group('grp-alex')!['macAddressList'] as List).add({'name': 'Sam Phone', 'macAddress': 'AA-AA-AA-AA-AA-02'});

    await controller().setAllowed(await maxGroup(), allowed: false);
    final shadow = fake.groups.singleWhere((g) => g['name'] == 'WS-internet Alex devices');
    expect([for (final e in shadow['ipList'] as List) e['ip']], ['192.168.0.21']);
    fake.requests.clear();
    await controller().syncAddresses(await maxGroup());
    expect(writes(), isEmpty, reason: 'nothing changed, so nothing is rewritten');
  });

  test('removing control still succeeds when the shadow group cannot be deleted', () async {
    await controller().setAllowed(await maxGroup(), allowed: false);
    fake.failGroupWriteWith = -1005;
    await controller().removeControl(await maxGroup());
    expect(fake.acls, isEmpty, reason: 'internet is back');
    fake.failGroupWriteWith = null;

    fake.requests.clear();
    await controller().setAllowed(await maxGroup(), allowed: false);
    expect(writes(), ['POST acls/osg-acls'], reason: 'the leftover group is reused as is');
  });

  test('a group edit and an internet change for the same group never overlap', () async {
    final group = await maxGroup();
    final off = controller().setAllowed(group, allowed: false);
    await expectLater(
      c.read(groupEditorProvider.notifier).removeEntry(group, mac: group.macs.single),
      throwsA(isA<StateError>()),
    );
    await off;
    expect(fake.group('grp-alex'), isNotNull);
  });

  test('a gateway without firewall support disables the feature', () async {
    fake.firewall = false;
    expect((await c.read(internetProvider.future)).supported, isFalse);
  });

  test('coverage reports members without IPs, unknown MACs and missing reservations', () async {
    final clients = await c.read(clientListProvider.future);
    const group = OmadaGroup(id: 'g', name: 'Mix', type: GroupType.mac, macs: [
      MacEntry(mac: 'AA-AA-AA-AA-AA-01'),
      MacEntry(mac: 'AA-AA-AA-AA-AA-03'),
      MacEntry(mac: 'AA-AA-AA-AA-AA-04'),
      MacEntry(mac: 'AA-AA-AA-AA-AA-99'),
    ]);
    final cov = coverageOf(group, clients);
    expect(cov.members.length, 3);
    expect(cov.unknown.single.mac, 'AA-AA-AA-AA-AA-99');
    expect(cov.noIp.single.name, 'Old laptop');
    expect(cov.unreserved.single.name, 'Alex iPad');
    expect(cov.ips, {'192.168.0.21', '192.168.0.30'});
  });
}
