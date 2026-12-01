import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/error_text.dart';
import '../models/omada_groups.dart';
import '../providers/groups.dart';
import '../providers/internet.dart';
import 'group_actions.dart';

/// Known clients with their IP/MAC group memberships. Tick clients to add
/// them to a group; tap a membership chip's ✕ to remove one.
class ClientsScreen extends ConsumerStatefulWidget {
  const ClientsScreen({super.key});

  @override
  ConsumerState<ClientsScreen> createState() => _ClientsScreenState();
}

class _ClientsScreenState extends ConsumerState<ClientsScreen> {
  final _search = TextEditingController();
  final Set<String> _selected = {};
  bool _showOffline = false;
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh() => Future.wait([
        ref.read(clientListProvider.notifier).refresh(),
        ref.read(groupListProvider.notifier).refresh(),
      ]);

  List<OmadaClient> _visible(List<OmadaClient> all) {
    final q = _query.toLowerCase();
    return [
      for (final c in all)
        if ((_showOffline || c.active || _selected.contains(c.mac)) &&
            (q.isEmpty ||
                c.name.toLowerCase().contains(q) ||
                c.mac.toLowerCase().contains(q) ||
                (c.effectiveIp ?? c.ip ?? '').contains(q) ||
                (c.hostName ?? '').toLowerCase().contains(q)))
          c,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final clients = ref.watch(clientListProvider);
    final groups = ref.watch(groupListProvider);
    final internet = ref.watch(internetProvider).value;
    final theme = Theme.of(context);
    final all = clients.value ?? const <OmadaClient>[];
    final online = all.where((c) => c.active).length;
    final selecting = _selected.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        leading: selecting
            ? IconButton(
                tooltip: 'Clear selection',
                icon: const Icon(Icons.close),
                onPressed: () => setState(_selected.clear),
              )
            : null,
        title: selecting
            ? Text('${_selected.length} selected')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Clients'),
                  Text(
                    clients.hasValue ? '$online online · ${all.length} known' : 'Loading…',
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
        actions: [
          if (selecting)
            TextButton(
              onPressed: () => setState(() => _selected.addAll(_visible(all).map((c) => c.mac))),
              child: const Text('Select all'),
            ),
        ],
      ),
      floatingActionButton: selecting && groups.hasValue
          ? FloatingActionButton.extended(
              key: const Key('addToGroup'),
              onPressed: () async {
                final picked = all.where((c) => _selected.contains(c.mac)).toList();
                final done = await addClientsToGroup(context, ref, picked, _userGroups(groups.value!, internet));
                if (done && mounted) setState(_selected.clear);
              },
              icon: const Icon(Icons.group_add_outlined),
              label: const Text('Add to group'),
            )
          : null,
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: switch ((clients, groups)) {
          (AsyncValue(:final error?), _) || (_, AsyncValue(:final error?)) => _ErrorView(
              error: error,
              onRetry: _refresh,
            ),
          (AsyncValue(hasValue: true), AsyncValue(hasValue: true)) =>
            _list(context, _visible(all), _userGroups(groups.value!, internet), internet),
          _ => const Center(child: CircularProgressIndicator()),
        },
      ),
    );
  }

  /// Groups the user manages: built-in ones (IPGroup_Any matches everyone) and
  /// the app's hidden internet-rule IP groups are left out.
  static List<OmadaGroup> _userGroups(List<OmadaGroup> groups, InternetState? internet) {
    final shadow = internet?.shadowGroupIds ?? const <String>{};
    return [
      for (final g in groups)
        if (!g.builtIn && !shadow.contains(g.id) && !g.name.startsWith('WS-internet ')) g,
    ];
  }

  Widget _list(BuildContext context, List<OmadaClient> visible, List<OmadaGroup> groups, InternetState? internet) {
    final pending = ref.watch(groupEditorProvider);
    return Scrollbar(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          TextField(
            key: const Key('clientSearch'),
            controller: _search,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: 'Search name, IP or MAC',
              isDense: true,
              border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(28))),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear),
                      onPressed: () => setState(() {
                        _search.clear();
                        _query = '';
                      }),
                    ),
            ),
            onChanged: (v) => setState(() => _query = v.trim()),
          ),
          const SizedBox(height: 8),
          Row(children: [
            FilterChip(
              key: const Key('showOffline'),
              label: const Text('Show offline'),
              selected: _showOffline,
              onSelected: (v) => setState(() => _showOffline = v),
            ),
            const Spacer(),
            if (pending.isNotEmpty)
              const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          ]),
          const SizedBox(height: 8),
          if (visible.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 48),
              child: Center(child: Text('No clients match.')),
            ),
          for (final c in visible)
            _ClientTile(
              client: c,
              memberships: [for (final g in groups) ?g.membershipOf(c)],
              blockedGroupIds: {
                for (final g in groups)
                  if (internet?.isBlocked(g) ?? false) g.id,
              },
              selected: _selected.contains(c.mac),
              onSelected: (v) => setState(() => v ? _selected.add(c.mac) : _selected.remove(c.mac)),
            ),
        ],
      ),
    );
  }
}

class _ClientTile extends ConsumerWidget {
  const _ClientTile({
    required this.client,
    required this.memberships,
    required this.blockedGroupIds,
    required this.selected,
    required this.onSelected,
  });

  final OmadaClient client;
  final List<GroupMembership> memberships;

  /// Groups whose internet is off.
  final Set<String> blockedGroupIds;
  final bool selected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final c = client;
    final details = [
      if (c.effectiveIp != null)
        c.reservedIp != null ? '${c.effectiveIp} (reserved)' : c.effectiveIp!
      else if (c.ip != null)
        'last IP ${c.ip}',
      if (c.wireless == true) c.ssid ?? 'Wi-Fi' else c.networkName ?? 'Wired',
      if (!c.active) c.lastSeen == null ? 'offline' : 'last seen ${_ago(c.lastSeen!)}',
    ].join(' · ');

    return Card(
      key: Key('client-${c.mac}'),
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      color: selected ? theme.colorScheme.secondaryContainer : null,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: InkWell(
        onTap: () => onSelected(!selected),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 8, 16, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Checkbox(key: Key('select-${c.mac}'), value: selected, onChanged: (v) => onSelected(v ?? false)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 4),
                    Row(children: [
                      Icon(
                        c.wireless == true ? Icons.wifi : Icons.settings_ethernet,
                        size: 16,
                        color: c.active ? theme.colorScheme.primary : theme.disabledColor,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(c.name,
                            style: theme.textTheme.titleMedium?.copyWith(color: c.active ? null : theme.hintColor),
                            overflow: TextOverflow.ellipsis),
                      ),
                      if (memberships.any((m) => blockedGroupIds.contains(m.group.id)))
                        Tooltip(
                          message: 'Internet is off for '
                              '${memberships.where((m) => blockedGroupIds.contains(m.group.id)).map((m) => m.group.name).join(', ')}',
                          child: Container(
                            key: Key('noInternet-${c.mac}'),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.errorContainer,
                              borderRadius: const BorderRadius.all(Radius.circular(8)),
                            ),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(Icons.public_off, size: 14, color: theme.colorScheme.onErrorContainer),
                              const SizedBox(width: 4),
                              Text('No internet',
                                  style: theme.textTheme.labelSmall
                                      ?.copyWith(color: theme.colorScheme.onErrorContainer)),
                            ]),
                          ),
                        ),
                    ]),
                    const SizedBox(height: 2),
                    Text(details, style: theme.textTheme.bodySmall),
                    Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                      Text(c.mac, style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor)),
                      if (c.randomMac) ...[
                        Tooltip(
                          message: randomMacHelp,
                          triggerMode: TooltipTriggerMode.tap,
                          child: Row(key: Key('randomMac-${c.mac}'), mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.shuffle, size: 14, color: theme.colorScheme.tertiary),
                            const SizedBox(width: 2),
                            Text('random MAC',
                                style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.tertiary)),
                          ]),
                        ),
                      ],
                    ]),
                    if (memberships.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final m in memberships)
                            _MembershipChip(client: c, membership: m, blocked: blockedGroupIds.contains(m.group.id)),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 48) return '${d.inHours} h ago';
    return '${d.inDays} days ago';
  }
}

class _MembershipChip extends ConsumerWidget {
  const _MembershipChip({required this.client, required this.membership, this.blocked = false});

  final OmadaClient client;
  final GroupMembership membership;

  /// Internet is off for the group.
  final bool blocked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final group = membership.group;
    final busy =
        ref.watch(groupEditorProvider).contains(group.id) || ref.watch(internetControllerProvider).contains(group.id);
    final viaSubnet = membership.ipEntry != null && !membership.ipEntry!.isSingleHost;
    return Tooltip(
      message: viaSubnet
          ? 'Matched by ${membership.ipEntry!.label}; remove that range in Groups'
          : blocked
              ? '${group.type.label} · internet off'
              : group.type.label,
      child: InputChip(
        key: Key('member-${client.mac}-${group.id}'),
        avatar: Icon(
          blocked ? Icons.public_off : (group.type == GroupType.mac ? Icons.badge_outlined : Icons.lan_outlined),
          size: 18,
          color: blocked ? Theme.of(context).colorScheme.error : null,
        ),
        side: blocked ? BorderSide(color: Theme.of(context).colorScheme.error) : null,
        label: Text(viaSubnet ? '${group.name} (${membership.ipEntry!.label})' : group.name),
        visualDensity: VisualDensity.compact,
        onPressed: () => context.go('/groups/${group.type.name}/${group.id}'),
        deleteButtonTooltipMessage: 'Remove from ${group.name}',
        onDeleted: !membership.removable || busy
            ? null
            : () => confirmRemoveEntry(
                  context,
                  ref,
                  group,
                  label: '"${client.name}"',
                  ip: membership.ipEntry,
                  mac: membership.macEntry,
                ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.error, required this.onRetry});

  final Object error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(32),
      children: [
        const SizedBox(height: 80),
        Icon(Icons.error_outline, size: 48, color: Theme.of(context).disabledColor),
        const SizedBox(height: 16),
        Text(describeError(error), textAlign: TextAlign.center),
        const SizedBox(height: 16),
        Wrap(alignment: WrapAlignment.center, spacing: 8, children: [
          FilledButton(onPressed: onRetry, child: const Text('Retry')),
          OutlinedButton(onPressed: () => context.go('/about/errors'), child: const Text('Details')),
        ]),
      ],
    );
  }
}
