import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/omada_acl.dart';
import '../models/omada_groups.dart';
import '../services/omada/omada_api.dart';
import '../services/omada/omada_exception.dart';
import 'diagnostics.dart';
import 'groups.dart';

/// Internet on/off for MAC groups.
///
/// The TL-R605 can't filter by MAC (`capacity.macFilter: false`), and gateway
/// ACLs only take IP groups as source. So each controlled MAC group gets:
/// * a *shadow* IP group holding its members' IPs (/32), and
/// * a gateway ACL (LAN→WAN, drop, all) from that IP group to `IPGroup_Any`,
///   tagged with the MAC group's ID in its description.
/// The ACL's `status` is the switch: true = internet off. Everything lives on
/// the controller, so every phone sees the same state.

/// Placeholder for a shadow group with no known IPs: Omada rejects empty
/// groups, and nothing on the LAN uses this address.
const placeholderIp = IpEntry(ip: '0.0.0.0', description: 'placeholder');

class InternetRule {
  const InternetRule({required this.macGroupId, required this.acl, this.shadow});

  final String macGroupId;
  final GatewayAcl acl;

  /// The IP group the rule blocks. Null if it was deleted elsewhere.
  final OmadaGroup? shadow;

  bool get blocked => acl.status;

  /// IPs the router currently blocks for this group (placeholder excluded).
  Set<String> get blockedIps => {
        for (final e in shadow?.ips ?? const <IpEntry>[])
          if (e.isSingleHost && e.ip != placeholderIp.ip) e.ip,
      };
}

class InternetState {
  const InternetState({required this.supported, this.rules = const {}, this.anyGroupId});

  /// False when the gateway can't do ACLs (or the site has no gateway).
  final bool supported;

  /// Rules by MAC group ID.
  final Map<String, InternetRule> rules;

  /// `IPGroup_Any`, the ACL destination meaning "anywhere".
  final String? anyGroupId;

  Set<String> get shadowGroupIds => {for (final r in rules.values) ?r.shadow?.id};

  InternetRule? ruleFor(OmadaGroup group) => rules[group.id];

  bool isBlocked(OmadaGroup group) => rules[group.id]?.blocked ?? false;
}

/// How a MAC group's members map to IPs the router can block.
class GroupCoverage {
  const GroupCoverage({
    required this.members,
    required this.unknown,
    required this.noIp,
    required this.unreserved,
  });

  /// Known clients in the group.
  final List<OmadaClient> members;

  /// Group entries the controller has never seen as a client.
  final List<MacEntry> unknown;

  /// Members without any known IP: they can't be blocked.
  final List<OmadaClient> noIp;

  /// Members whose IP isn't reserved, so it may change.
  final List<OmadaClient> unreserved;

  /// Members and unseen entries with a randomized MAC, which may change and
  /// then slip out of the group (and the block).
  int get randomMacs =>
      members.where((c) => c.randomMac).length + unknown.where((e) => isRandomMac(e.mac)).length;

  Set<String> get ips => {for (final c in members) ?c.effectiveIp};

  int get online => members.where((c) => c.active).length;

  int get size => members.length + unknown.length;
}

GroupCoverage coverageOf(OmadaGroup macGroup, List<OmadaClient> clients) {
  final byMac = {for (final c in clients) c.mac: c};
  final members = <OmadaClient>[];
  final unknown = <MacEntry>[];
  for (final e in macGroup.macs) {
    final c = byMac[e.mac];
    c == null ? unknown.add(e) : members.add(c);
  }
  return GroupCoverage(
    members: members,
    unknown: unknown,
    noIp: [for (final c in members) if (c.effectiveIp == null) c],
    unreserved: [for (final c in members) if (c.effectiveIp != null && c.reservedIp == null) c],
  );
}

/// True when the router blocks different IPs than the group's members have now.
bool hasDrifted(InternetRule rule, GroupCoverage coverage) {
  final want = coverage.ips;
  final have = rule.blockedIps;
  return want.length != have.length || !want.containsAll(have);
}

class InternetNotifier extends AsyncNotifier<InternetState> {
  @override
  Future<InternetState> build() async {
    final (api, siteId) = await resolveSiteApi(ref, watch: true);
    final groups = await ref.watch(groupListProvider.future);
    final capacity = await api.siteCapacity(siteId);
    if (!capacity.firewall) return const InternetState(supported: false);
    return _stateFrom(await api.listGatewayAcls(siteId), groups);
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future;
  }

  /// Shows a freshly read rule list right away (after a change), without
  /// waiting for a full reload.
  void applyAcls(List<GatewayAcl> acls) {
    final groups = ref.read(groupListProvider).value;
    if (groups == null || !(state.value?.supported ?? true)) return;
    state = AsyncData(_stateFrom(acls, groups));
  }
}

InternetState _stateFrom(List<GatewayAcl> acls, List<OmadaGroup> groups) {
  final rules = <String, InternetRule>{};
  for (final acl in acls) {
    final macId = acl.managedMacGroupId;
    if (macId == null || rules.containsKey(macId)) continue;
    final shadow =
        groups.where((g) => g.type == GroupType.ip && acl.sourceIds.contains(g.id)).firstOrNull;
    rules[macId] = InternetRule(macGroupId: macId, acl: acl, shadow: shadow);
  }
  final any = groups.where((g) => g.type == GroupType.ip && g.builtIn).firstOrNull;
  return InternetState(supported: true, rules: rules, anyGroupId: any?.id);
}

final internetProvider = AsyncNotifierProvider<InternetNotifier, InternetState>(
    InternetNotifier.new,
    name: 'Load internet rules');

/// Turns internet on and off for MAC groups. Every step re-reads the
/// controller, sends one write (never retried) and reads back to confirm.
/// State: MAC group IDs with a change in flight.
class InternetController extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  /// [allowed] false blocks the group's internet: the shadow IP group is
  /// brought up to date first, then the rule is enabled (created on first use).
  Future<void> setAllowed(OmadaGroup macGroup, {required bool allowed}) {
    return _run(macGroup.id, () async {
      final (api, siteId) = await resolveSiteApi(ref);
      final acls = await api.listGatewayAcls(siteId);
      final rule = acls.where((a) => a.managedMacGroupId == macGroup.id).firstOrNull;

      if (allowed) {
        if (rule == null || !rule.status) return;
        await api.updateGatewayAcl(siteId, rule.id, rule.toPutBody(status: false));
      } else {
        final groups = await api.listGroups(siteId);
        final fresh = _freshMacGroup(groups, macGroup);
        final ips = await _currentIps(fresh);
        if (rule == null) {
          await _createRule(api, siteId, groups, acls, fresh, ips);
        } else {
          await _syncShadow(api, siteId, groups, rule, ips);
          if (!rule.status) {
            await api.updateGatewayAcl(siteId, rule.id, rule.toPutBody(status: true));
          }
        }
      }
      await _confirm(api, siteId, macGroup.id, (r) => r != null && r.status == !allowed,
          'The router still reports internet ${allowed ? 'off' : 'on'} for "${macGroup.name}".');
    });
  }

  /// Brings the blocked IPs up to date with the group's members, e.g. after
  /// adding/removing devices or when a device got a new IP.
  Future<void> syncAddresses(OmadaGroup macGroup) {
    return _run(macGroup.id, () async {
      final (api, siteId) = await resolveSiteApi(ref);
      final acls = await api.listGatewayAcls(siteId);
      final rule = acls.where((a) => a.managedMacGroupId == macGroup.id).firstOrNull;
      if (rule == null) return;
      final groups = await api.listGroups(siteId);
      final ips = await _currentIps(_freshMacGroup(groups, macGroup));
      await _syncShadow(api, siteId, groups, rule, ips);
      await _confirm(api, siteId, macGroup.id, (r) => r != null, 'The rule disappeared while updating.');
    });
  }

  /// Deletes the group's rule and shadow IP group, which restores internet.
  ///
  /// Once the rule is gone the group's internet is back, so failing to delete
  /// the shadow group only gets logged: it is unused, and the next switch-off
  /// reuses it (see [_createRule]).
  Future<void> removeControl(OmadaGroup macGroup) {
    return _run(macGroup.id, () async {
      final (api, siteId) = await resolveSiteApi(ref);
      final acls = await api.listGatewayAcls(siteId);
      final rule = acls.where((a) => a.managedMacGroupId == macGroup.id).firstOrNull;
      if (rule == null) return;
      await api.deleteAcl(siteId, rule.id);
      try {
        final groups = await api.listGroups(siteId);
        final shadow = groups.where((g) => g.type == GroupType.ip && rule.sourceIds.contains(g.id)).firstOrNull;
        if (shadow != null) await api.deleteGroup(siteId, shadow);
      } on Object catch (e, st) {
        ref.read(errorReporterProvider).report(e, st, source: 'Remove internet rule (leftover IP group)');
      }
      await _confirm(api, siteId, macGroup.id, (r) => r == null, 'The internet rule still exists after deleting it.');
    });
  }

  OmadaGroup _freshMacGroup(List<OmadaGroup> groups, OmadaGroup macGroup) =>
      groups.where((g) => g.id == macGroup.id && g.type == GroupType.mac).firstOrNull ??
      (throw GroupNotFound(macGroup.name));

  /// Members' IPs from a fresh client list (GETs only).
  Future<List<IpEntry>> _currentIps(OmadaGroup macGroup) async {
    await ref.read(clientListProvider.notifier).refresh();
    final clients = await ref.read(clientListProvider.future);
    final coverage = coverageOf(macGroup, clients);
    final seen = <String>{};
    return [
      for (final c in coverage.members)
        // Two members can report the same IP (e.g. a reservation that matches
        // another member's address); the group must list it once.
        if (c.effectiveIp != null && seen.add(c.effectiveIp!)) IpEntry(ip: c.effectiveIp!, description: c.name),
    ];
  }

  /// Creates the shadow IP group and the enabled rule. An unused shadow group
  /// with the expected name (left by an earlier failed attempt, or by a
  /// removal that couldn't delete it) is reused instead of creating another.
  /// If the rule can't be created, a shadow group created here is deleted
  /// again, so failed attempts don't pile up hidden groups.
  Future<void> _createRule(OmadaApi api, String siteId, List<OmadaGroup> groups, List<GatewayAcl> acls,
      OmadaGroup macGroup, List<IpEntry> ips) async {
    final any = groups.where((g) => g.type == GroupType.ip && g.builtIn).firstOrNull;
    if (any == null) {
      throw const OmadaException(OmadaException.badResponse, 'The built-in IPGroup_Any was not found.');
    }
    final referenced = {for (final a in acls) ...a.sourceIds};
    final base = _baseShadowName(macGroup);
    final leftover =
        groups.where((g) => g.type == GroupType.ip && g.name == base && !referenced.contains(g.id)).firstOrNull;

    final OmadaGroup shadow;
    if (leftover != null) {
      await _writeShadowIps(api, siteId, leftover, ips);
      shadow = leftover;
    } else {
      final name = _shadowName(macGroup, groups);
      final draft = OmadaGroup(id: '', name: name, type: GroupType.ip, ips: ips.isEmpty ? [placeholderIp] : ips);
      var shadowId = await api.createGroup(siteId, draft);
      final afterCreate = await api.listGroups(siteId);
      shadowId ??= afterCreate.where((g) => g.name == name && g.type == GroupType.ip).firstOrNull?.id;
      if (shadowId == null) throw GroupChangeNotApplied('The IP group "$name" was not found after creating it.');
      ref.read(groupListProvider.notifier).replace(afterCreate);
      shadow = draft.copyWith(id: shadowId);
    }

    try {
      await api.createGatewayAcl(
        siteId,
        GatewayAcl.internetBlockBody(macGroupId: macGroup.id, shadowGroupId: shadow.id, anyGroupId: any.id, status: true),
      );
    } on Object {
      if (leftover == null) await _deleteQuietly(api, siteId, shadow);
      rethrow;
    }
  }

  /// Best-effort cleanup after a failed create. If the rule was in fact
  /// created (e.g. the response was lost), the controller refuses to delete a
  /// group a rule uses, which is the right outcome too.
  Future<void> _deleteQuietly(OmadaApi api, String siteId, OmadaGroup shadow) async {
    try {
      await api.deleteGroup(siteId, shadow);
      ref.read(groupListProvider.notifier).replace(await api.listGroups(siteId));
    } on Object {
      // Left behind; the next switch-off reuses it.
    }
  }

  Future<void> _syncShadow(
      OmadaApi api, String siteId, List<OmadaGroup> groups, GatewayAcl rule, List<IpEntry> ips) async {
    final shadow = groups.where((g) => g.type == GroupType.ip && rule.sourceIds.contains(g.id)).firstOrNull;
    if (shadow == null) {
      throw const GroupChangeNotApplied(
          'The IP group behind this internet rule is missing. Remove internet control for the group and set it up again.');
    }
    await _writeShadowIps(api, siteId, shadow, ips);
  }

  /// Sets [shadow]'s entries to [ips] (or the placeholder), if they differ.
  Future<void> _writeShadowIps(OmadaApi api, String siteId, OmadaGroup shadow, List<IpEntry> ips) async {
    final want = ips.isEmpty ? [placeholderIp] : ips;
    final have = {for (final e in shadow.ips) '${e.ip}/${e.mask}'};
    final same = want.length == have.length && want.every((e) => have.contains('${e.ip}/${e.mask}'));
    if (same) return;
    await api.updateGroup(siteId, shadow.copyWith(ips: want));
    ref.read(groupListProvider.notifier).replace(await api.listGroups(siteId));
  }

  static String _baseShadowName(OmadaGroup macGroup) {
    final safe = macGroup.name.replaceAll(RegExp(r'[^A-Za-z0-9 _.-]'), '').trim();
    final name = 'WS-internet ${safe.isEmpty ? macGroup.id : safe}';
    return name.length > 64 ? name.substring(0, 64).trimRight() : name;
  }

  static String _shadowName(OmadaGroup macGroup, List<OmadaGroup> groups) {
    final name = _baseShadowName(macGroup);
    if (!groups.any((g) => g.name == name)) return name;
    final id = macGroup.id;
    final suffix = ' ${id.length > 4 ? id.substring(id.length - 4) : id}';
    return '${name.length + suffix.length > 64 ? name.substring(0, 64 - suffix.length) : name}$suffix';
  }

  Future<void> _confirm(OmadaApi api, String siteId, String macGroupId, bool Function(GatewayAcl?) ok,
      String failure) async {
    final acls = await api.listGatewayAcls(siteId);
    if (ref.mounted) ref.read(internetProvider.notifier).applyAcls(acls);
    if (!ok(acls.where((a) => a.managedMacGroupId == macGroupId).firstOrNull)) {
      throw GroupChangeNotApplied(failure);
    }
  }

  Future<T> _run<T>(String key, Future<T> Function() body) async {
    final locks = ref.read(groupLocksProvider)..acquire(key);
    state = {...state, key};
    try {
      return await body();
    } finally {
      locks.release(key);
      if (ref.mounted) state = {...state}..remove(key);
    }
  }
}

final internetControllerProvider =
    NotifierProvider<InternetController, Set<String>>(InternetController.new);
