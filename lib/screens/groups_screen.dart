import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/error_text.dart';
import '../models/omada_groups.dart';
import '../providers/groups.dart';
import '../providers/internet.dart';
import 'group_actions.dart';
import 'internet_section.dart';

/// The site's MAC and IP groups.
class GroupsScreen extends ConsumerWidget {
  const GroupsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(groupListProvider);
    final internet = ref.watch(internetProvider).value;
    final theme = Theme.of(context);
    // Built-in groups (IPGroup_Any = 0.0.0.0/0) only exist for ACL rules to mean
    // "any address", and the app's internet-rule IP groups are managed for you:
    // neither is shown.
    final shadow = internet?.shadowGroupIds ?? const <String>{};
    final list = [
      ...?groups.value?.where((g) => !g.builtIn && !shadow.contains(g.id) && !g.name.startsWith('WS-internet ')),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Groups'),
            Text(
              groups.hasValue
                  ? '${list.where((g) => g.type == GroupType.mac).length} MAC · '
                      '${list.where((g) => g.type == GroupType.ip).length} IP'
                  : 'Loading…',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('newGroup'),
        onPressed: () {
          context.go('/clients');
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Tick the clients for the new group, then tap "Add to group".'),
          ));
        },
        icon: const Icon(Icons.add),
        label: const Text('New group'),
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(groupListProvider.notifier).refresh(),
        child: groups.when(
          skipLoadingOnRefresh: false,
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(32),
            children: [
              const SizedBox(height: 80),
              Text(describeError(e), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              Center(
                child: FilledButton(
                  onPressed: () => ref.read(groupListProvider.notifier).refresh(),
                  child: const Text('Retry'),
                ),
              ),
            ],
          ),
          data: (_) => Scrollbar(
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                for (final type in [GroupType.mac, GroupType.ip]) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                    child: Text('${type.label}s',
                        style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
                  ),
                  if (!list.any((g) => g.type == type))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                      child: Text('None yet.', style: theme.textTheme.bodySmall),
                    ),
                  for (final g in list.where((g) => g.type == type))
                    _GroupTile(group: g, blocked: internet?.isBlocked(g) ?? false),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GroupTile extends StatelessWidget {
  const _GroupTile({required this.group, this.blocked = false});

  final OmadaGroup group;
  final bool blocked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      key: Key('group-${group.id}'),
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: ListTile(
        leading: Icon(
            blocked ? Icons.public_off : (group.type == GroupType.mac ? Icons.badge_outlined : Icons.lan_outlined),
            color: blocked ? theme.colorScheme.error : theme.colorScheme.primary),
        title: Text(group.name),
        subtitle: Text([
          '${group.size} entr${group.size == 1 ? 'y' : 'ies'}',
          if (blocked) 'internet off',
        ].join(' · ')),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => context.go('/groups/${group.type.name}/${group.id}'),
      ),
    );
  }
}

/// One group's entries, matched to known clients, with a remove button each.
class GroupDetailScreen extends ConsumerWidget {
  const GroupDetailScreen({super.key, required this.type, required this.groupId});

  final GroupType type;
  final String groupId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(groupListProvider);
    final clients = ref.watch(clientListProvider).value ?? const <OmadaClient>[];
    final busy = ref.watch(groupEditorProvider).contains(groupId) ||
        ref.watch(internetControllerProvider).contains(groupId);
    final internet = ref.watch(internetProvider).value;
    final theme = Theme.of(context);
    final group = groups.value?.where((g) => g.id == groupId && g.type == type).firstOrNull;

    if (group == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Group')),
        body: Center(
          child: groups.isLoading
              ? const CircularProgressIndicator()
              : const Text('This group no longer exists.'),
        ),
      );
    }

    final entries = <_Entry>[
      if (type == GroupType.mac)
        for (final e in group.macs)
          _Entry(
            title: clients.where((c) => c.mac == e.mac).firstOrNull?.name ?? e.name ?? e.mac,
            subtitle: e.mac,
            mac: e,
          ),
      if (type == GroupType.ip)
        for (final e in group.ips)
          _Entry(
            title: e.isSingleHost
                ? clients.where((c) => c.effectiveIp == e.ip).firstOrNull?.name ?? e.description ?? e.ip
                : e.description ?? 'Range ${e.label}',
            subtitle: e.isSingleHost
                ? e.ip
                : '${e.label} · ${clients.where((c) => e.contains(c.effectiveIp)).length} known clients',
            ip: e,
          ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(group.name),
            Text('${group.type.label} · ${group.size} entr${group.size == 1 ? 'y' : 'ies'}',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
        actions: [
          if (busy)
            const Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          if (!group.builtIn)
            IconButton(
              key: const Key('deleteGroup'),
              tooltip: 'Delete group',
              icon: const Icon(Icons.delete_outline),
              onPressed: busy
                  ? null
                  : () async {
                      final router = GoRouter.of(context);
                      if (await confirmDeleteGroup(context, ref, group)) router.go('/groups');
                    },
            ),
        ],
      ),
      floatingActionButton: group.builtIn
          ? null
          : FloatingActionButton.extended(
              onPressed: () {
                context.go('/clients');
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text('Tick clients, then tap "Add to group" and pick "${group.name}".'),
                ));
              },
              icon: const Icon(Icons.group_add_outlined),
              label: const Text('Add clients'),
            ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(groupListProvider.notifier).refresh(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            if (group.builtIn)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('Built-in group; it can\'t be edited.', style: theme.textTheme.bodySmall),
              ),
            if (type == GroupType.mac && (internet?.supported ?? false)) ...[
              InternetGroupCard(
                group: group,
                rule: internet!.ruleFor(group),
                coverage: coverageOf(group, clients),
                theme: theme,
              ),
              if (internet.ruleFor(group) != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    key: const Key('removeInternetControl'),
                    onPressed: busy ? null : () => _removeControl(context, ref, group),
                    icon: const Icon(Icons.link_off, size: 18),
                    label: const Text('Remove internet rule from router'),
                  ),
                ),
              const SizedBox(height: 8),
              Text('Devices', style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
              const SizedBox(height: 8),
            ],
            if (type == GroupType.ip && !group.builtIn)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'IP groups match addresses, not devices. Give each device a DHCP reservation '
                  'so it keeps its address.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            for (final e in entries)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: const BorderRadius.all(Radius.circular(16)),
                  side: BorderSide(color: theme.colorScheme.outlineVariant),
                ),
                child: ListTile(
                  title: Text(e.title),
                  subtitle: Text(e.mac != null && isRandomMac(e.mac!.mac) ? '${e.subtitle} · random MAC' : e.subtitle),
                  trailing: group.builtIn
                      ? null
                      : IconButton(
                          key: Key('remove-${e.subtitle}'),
                          tooltip: 'Remove',
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: busy
                              ? null
                              : () => confirmRemoveEntry(context, ref, group,
                                  label: '"${e.title}"', ip: e.ip, mac: e.mac),
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> _removeControl(BuildContext context, WidgetRef ref, OmadaGroup group) async {
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.of(context);
  final ok = await confirmAction(
    context,
    'Remove the internet rule?',
    'This deletes the firewall rule and IP group the app created on your router for '
        '"${group.name}". Its devices get internet back. Switching internet off again recreates them.',
    'Remove',
    destructive: true,
  );
  if (!ok) return;
  try {
    await ref.read(internetControllerProvider.notifier).removeControl(group);
    messenger.showSnackBar(SnackBar(content: Text('Removed the internet rule for "${group.name}".')));
  } on Object catch (e, st) {
    showFailure(messenger, router, ref, e, st, 'Remove internet rule');
  }
}

class _Entry {
  const _Entry({required this.title, required this.subtitle, this.ip, this.mac});

  final String title;
  final String subtitle;
  final IpEntry? ip;
  final MacEntry? mac;
}
