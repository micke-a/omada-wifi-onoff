import 'package:flutter_test/flutter_test.dart';
import 'package:omada_wifi_onoff/models/omada_groups.dart';

void main() {
  test('normalizes MACs to AA-BB-CC-DD-EE-FF', () {
    expect(normalizeMac('aa:bb:cc:dd:ee:ff'), 'AA-BB-CC-DD-EE-FF');
    expect(normalizeMac('AABB.CCDD.EEFF'), 'AA-BB-CC-DD-EE-FF');
  });

  test('detects randomized (locally administered) MACs', () {
    expect(isRandomMac('DA-A1-19-00-00-01'), isTrue, reason: 'iOS/Android private address');
    expect(isRandomMac('aa:bb:cc:dd:ee:ff'), isTrue);
    expect(isRandomMac('00-1A-2B-3C-4D-5E'), isFalse, reason: 'vendor (universal) address');
    expect(isRandomMac('F0-9F-C2-00-00-01'), isFalse);
    expect(isRandomMac('bogus'), isFalse);
    expect(const OmadaClient(mac: '3E-00-00-00-00-01', name: 'x').randomMac, isTrue);
  });

  test('an offline client keeps its reservation but not its last IP', () {
    const reserved = OmadaClient(mac: 'AA-AA-AA-AA-AA-03', name: 'TV', ip: '192.168.0.77', reservedIp: '192.168.0.30');
    const stale = OmadaClient(mac: 'AA-AA-AA-AA-AA-06', name: 'Tablet', ip: '192.168.0.30');
    expect(reserved.effectiveIp, '192.168.0.30');
    expect(stale.effectiveIp, isNull);
    const group = OmadaGroup(id: 'g', name: 'TVs', type: GroupType.ip, ips: [IpEntry(ip: '192.168.0.30')]);
    expect(group.membershipOf(stale), isNull, reason: '.30 may belong to another device now');
    expect(group.membershipOf(reserved), isNotNull);
  });

  test('matches IPv4 subnets', () {
    expect(ipInSubnet('192.168.0.30', '192.168.0.30', 32), isTrue);
    expect(ipInSubnet('192.168.0.31', '192.168.0.30', 32), isFalse);
    expect(ipInSubnet('192.168.0.99', '192.168.0.0', 24), isTrue);
    expect(ipInSubnet('192.168.1.1', '192.168.0.0', 24), isFalse);
    expect(ipInSubnet('10.0.0.1', '0.0.0.0', 0), isTrue);
    expect(ipInSubnet('bogus', '192.168.0.0', 24), isFalse);
  });

  group('membership', () {
    const tv = OmadaClient(mac: 'AA-AA-AA-AA-AA-03', name: 'TV', ip: '192.168.0.77', reservedIp: '192.168.0.30');

    test('MAC group matches by MAC', () {
      final g = OmadaGroup.fromJson({
        'groupId': 'g',
        'name': 'TVs',
        'type': 2,
        'macAddressList': [
          {'ruleId': 1, 'macAddress': 'aa:aa:aa:aa:aa:03'}
        ],
      })!;
      final m = g.membershipOf(tv)!;
      expect(m.removable, isTrue);
      expect(m.macEntry!.mac, 'AA-AA-AA-AA-AA-03');
      expect(g.toBody()['macAddressList'], [
        {'macAddress': 'AA-AA-AA-AA-AA-03'}
      ], reason: 'ruleId is not sent back');
    });

    test('IP group matches the reserved IP exactly, or a range without removal', () {
      final exact = OmadaGroup.fromJson({
        'groupId': 'g',
        'name': 'TVs',
        'type': 0,
        'ipList': [
          {'ip': '192.168.0.30', 'mask': 32}
        ],
      })!;
      expect(exact.membershipOf(tv)!.removable, isTrue);

      final range = OmadaGroup.fromJson({
        'groupId': 'r',
        'name': 'LAN',
        'type': 0,
        'ipList': [
          {'ip': '192.168.0.0', 'mask': 24}
        ],
      })!;
      expect(range.membershipOf(tv), isNotNull);
      expect(range.membershipOf(tv)!.removable, isFalse);
    });

    test('IPGroup_Any is built in even without buildIn, and other types are skipped', () {
      final any = OmadaGroup.fromJson({
        'groupId': 'a',
        'name': 'IPGroup_Any',
        'type': 0,
        'ipList': [
          {'ip': '0.0.0.0', 'mask': 0}
        ],
      })!;
      expect(any.builtIn, isTrue);
      expect(any.membershipOf(tv)!.removable, isFalse);
      expect(OmadaGroup.fromJson({'groupId': 'd', 'name': 'Domains', 'type': 7}), isNull);
    });
  });
}
