import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/omada_groups.dart';
import '../repositories/omada_repository.dart';
import '../services/omada/omada_api.dart';
import '../services/omada/omada_exception.dart';
import 'providers.dart';

/// The controller accepted a group change, but reading it back showed
/// something else (e.g. another admin edited the group at the same time).
class GroupChangeNotApplied implements Exception {
  const GroupChangeNotApplied(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The group was deleted or renamed on the controller since it was loaded.
class GroupNotFound implements Exception {
  const GroupNotFound(this.name);

  final String name;

  @override
  String toString() => 'The group "$name" no longer exists on the controller. Pull to refresh.';
}

// --- Clients ---------------------------------------------------------------------

/// All known clients (online first, then by name), with their DHCP
/// reservation IPs merged in.
class ClientListNotifier extends AsyncNotifier<List<OmadaClient>> {
  @override
  Future<List<OmadaClient>> build() async {
    final (api, siteId) = await resolveSiteApi(ref, watch: true);
    final clients = await api.listClients(siteId);
    Map<String, String> reserved = const {};
    try {
      reserved = {
        for (final r in await api.listDhcpReservations(siteId))
          if (r.enabled) r.mac: r.ip,
      };
    } on OmadaException {
      // Reservations only refine IP-group matching; the list works without them.
    }
    final merged = [for (final c in clients) c.withReservedIp(reserved[c.mac])]
      ..sort((a, b) {
        if (a.active != b.active) return a.active ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    return merged;
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future;
  }
}

final clientListProvider = AsyncNotifierProvider<ClientListNotifier, List<OmadaClient>>(
    ClientListNotifier.new,
    name: 'Load clients');

// --- Groups ------------------------------------------------------------------------

/// The site's IP and MAC groups: MAC groups first, then by name.
class GroupListNotifier extends AsyncNotifier<List<OmadaGroup>> {
  @override
  Future<List<OmadaGroup>> build() async {
    final (api, siteId) = await resolveSiteApi(ref, watch: true);
    return _sorted(await api.listGroups(siteId));
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future;
  }

  void replace(List<OmadaGroup> groups) => state = AsyncData(_sorted(groups));

  static List<OmadaGroup> _sorted(List<OmadaGroup> groups) => [...groups]..sort((a, b) {
        if (a.type != b.type) return a.type == GroupType.mac ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
}

final groupListProvider = AsyncNotifierProvider<GroupListNotifier, List<OmadaGroup>>(
    GroupListNotifier.new,
    name: 'Load groups');

/// Result of adding clients to a group.
class AddResult {
  const AddResult({required this.added, this.alreadyIn = const [], this.noIp = const []});

  final List<OmadaClient> added;
  final List<OmadaClient> alreadyIn;

  /// Clients that couldn't join an IP group because no IP is known for them.
  final List<OmadaClient> noIp;
}

/// Changes group membership on the controller.
///
/// Every change re-reads the group first, so edits made elsewhere aren't
/// overwritten, then sends a single write (never retried) and reads the
/// groups back to confirm. State is the set of group IDs with a change in
/// flight (`''` while a new group is being created).
class GroupEditor extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  /// Adds [clients] to [group]: MAC groups by MAC, IP groups by the client's
  /// reserved or current IP (as a /32).
  Future<AddResult> addClients(OmadaGroup group, List<OmadaClient> clients) {
    return _run(group.id, () async {
      final (api, siteId) = await resolveSiteApi(ref);
      final fresh = await _fresh(api, siteId, group);
      final plan = _plan(fresh, clients);
      if (plan.added.isNotEmpty) {
        final updated = switch (fresh.type) {
          GroupType.mac => fresh.copyWith(macs: [
              ...fresh.macs,
              for (final c in plan.added) MacEntry(mac: c.mac, name: c.name),
            ]),
          GroupType.ip => fresh.copyWith(ips: [
              ...fresh.ips,
              for (final c in plan.added) IpEntry(ip: c.effectiveIp!, description: c.name),
            ]),
        };
        await api.updateGroup(siteId, updated);
        await _confirm(api, siteId, group.id, (g) => plan.added.every((c) => g?.membershipOf(c) != null),
            'Not every client shows up in "${group.name}" after the change.');
      }
      return plan;
    });
  }

  /// Removes one exact entry (a MAC, or a /32 IP) from [group].
  Future<void> removeEntry(OmadaGroup group, {IpEntry? ip, MacEntry? mac}) {
    return _run(group.id, () async {
      final (api, siteId) = await resolveSiteApi(ref);
      final fresh = await _fresh(api, siteId, group);
      final updated = fresh.copyWith(
        ips: [for (final e in fresh.ips) if (ip == null || !(e.ip == ip.ip && e.mask == ip.mask)) e],
        macs: [for (final e in fresh.macs) if (mac == null || e.mac != mac.mac) e],
      );
      if (updated.size == fresh.size) return;
      await api.updateGroup(siteId, updated);
      await _confirm(api, siteId, group.id, (g) => g != null && g.size == updated.size,
          'The entry still shows up in "${group.name}" after the change.');
    });
  }

  /// Creates a group holding [clients] (Omada doesn't allow empty groups).
  Future<AddResult> createGroup(String name, GroupType type, List<OmadaClient> clients) {
    return _run('', () async {
      final (api, siteId) = await resolveSiteApi(ref);
      final draft = OmadaGroup(id: '', name: name.trim(), type: type);
      final plan = _plan(draft, clients);
      if (plan.added.isEmpty) return plan;
      final group = switch (type) {
        GroupType.mac => draft.copyWith(macs: [for (final c in plan.added) MacEntry(mac: c.mac, name: c.name)]),
        GroupType.ip =>
          draft.copyWith(ips: [for (final c in plan.added) IpEntry(ip: c.effectiveIp!, description: c.name)]),
      };
      await api.createGroup(siteId, group);
      final groups = await api.listGroups(siteId);
      ref.read(groupListProvider.notifier).replace(groups);
      if (!groups.any((g) => g.name == group.name && g.type == type)) {
        throw GroupChangeNotApplied('"${group.name}" was not found after creating it.');
      }
      return plan;
    });
  }

  Future<void> deleteGroup(OmadaGroup group) {
    return _run(group.id, () async {
      final (api, siteId) = await resolveSiteApi(ref);
      await api.deleteGroup(siteId, group);
      await _confirm(api, siteId, group.id, (g) => g == null, '"${group.name}" still exists after deleting it.');
    });
  }

  AddResult _plan(OmadaGroup group, List<OmadaClient> clients) {
    final added = <OmadaClient>[];
    final alreadyIn = <OmadaClient>[];
    final noIp = <OmadaClient>[];
    final seen = <String>{};
    for (final c in clients) {
      final key = group.type == GroupType.mac ? c.mac : (c.effectiveIp ?? '');
      if (group.type == GroupType.ip && c.effectiveIp == null) {
        noIp.add(c);
      } else if (group.membershipOf(c) != null || !seen.add(key)) {
        alreadyIn.add(c);
      } else {
        added.add(c);
      }
    }
    return AddResult(added: added, alreadyIn: alreadyIn, noIp: noIp);
  }

  Future<OmadaGroup> _fresh(OmadaApi api, String siteId, OmadaGroup group) async {
    final groups = await api.listGroups(siteId);
    final fresh = groups.where((g) => g.id == group.id && g.type == group.type).firstOrNull;
    if (fresh == null) {
      ref.read(groupListProvider.notifier).replace(groups);
      throw GroupNotFound(group.name);
    }
    if (fresh.builtIn) throw const OmadaException(-33729, 'Built-in group');
    return fresh;
  }

  Future<void> _confirm(OmadaApi api, String siteId, String groupId, bool Function(OmadaGroup?) ok,
      String failure) async {
    final groups = await api.listGroups(siteId);
    if (ref.mounted) ref.read(groupListProvider.notifier).replace(groups);
    if (!ok(groups.where((g) => g.id == groupId).firstOrNull)) throw GroupChangeNotApplied(failure);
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

final groupEditorProvider = NotifierProvider<GroupEditor, Set<String>>(GroupEditor.new);

/// One change at a time per group, shared by [GroupEditor] and the internet
/// controller: both read a group, then write it, so overlapping changes
/// (removing a member while its internet is being switched off) would
/// overwrite each other.
class GroupLocks {
  final _held = <String>{};

  void acquire(String key) {
    if (!_held.add(key)) {
      throw StateError('Another change to this group is still in progress. Try again in a moment.');
    }
  }

  void release(String key) => _held.remove(key);

  bool isHeld(String key) => _held.contains(key);
}

final groupLocksProvider = Provider<GroupLocks>((ref) => GroupLocks());

/// The API and site to use. Providers watch (to rebuild on a new connection);
/// [GroupEditor] methods only read.
Future<(OmadaApi, String)> resolveSiteApi(Ref ref, {bool watch = false}) async {
  final settings =
      await (watch ? ref.watch(settingsProvider.future) : ref.read(settingsProvider.future));
  final siteId = settings.siteId;
  if (siteId == null) throw const NotConfiguredException('No site selected.');
  final connection =
      await (watch ? ref.watch(connectionProvider.future) : ref.read(connectionProvider.future));
  return (connection.api, siteId);
}
