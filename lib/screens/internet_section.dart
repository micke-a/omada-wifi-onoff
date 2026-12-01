import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/error_text.dart';
import '../models/omada_groups.dart';
import '../providers/groups.dart';
import '../providers/internet.dart';
import 'group_actions.dart';

/// Home's "Internet access" section: one card per MAC group with a switch
/// (on = internet allowed).
class InternetSection extends ConsumerWidget {
  const InternetSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final internet = ref.watch(internetProvider);
    final groups = ref.watch(groupListProvider);
    final clients = ref.watch(clientListProvider);
    final theme = Theme.of(context);

    final error = internet.error ?? groups.error ?? clients.error;
    if (error != null && !(internet.hasValue && groups.hasValue && clients.hasValue)) {
      return _InfoCard(
        icon: Icons.error_outline,
        text: describeError(error),
        action: TextButton(
          onPressed: () {
            ref.invalidate(clientListProvider);
            ref.read(groupListProvider.notifier).refresh();
          },
          child: const Text('Retry'),
        ),
      );
    }
    if (!internet.hasValue || !groups.hasValue || !clients.hasValue) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }

    final state = internet.value!;
    if (!state.supported) {
      return const _InfoCard(
        icon: Icons.router_outlined,
        text: 'Your router doesn\'t support firewall rules, so internet access can\'t be '
            'switched per group.',
      );
    }

    final macGroups = groups.value!.where((g) => g.type == GroupType.mac).toList();
    if (macGroups.isEmpty) {
      return _InfoCard(
        key: const Key('internetEmpty'),
        icon: Icons.group_add_outlined,
        text: 'Put devices in a MAC group to switch their internet on and off.',
        action: FilledButton.tonal(
          onPressed: () => context.go('/clients'),
          child: const Text('Choose devices'),
        ),
      );
    }

    return Column(
      children: [
        for (final g in macGroups)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InternetGroupCard(
              group: g,
              rule: state.ruleFor(g),
              coverage: coverageOf(g, clients.value!),
              theme: theme,
            ),
          ),
      ],
    );
  }
}

class InternetGroupCard extends ConsumerWidget {
  const InternetGroupCard({super.key, required this.group, required this.rule, required this.coverage, required this.theme});

  final OmadaGroup group;
  final InternetRule? rule;
  final GroupCoverage coverage;
  final ThemeData theme;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(internetControllerProvider).contains(group.id);
    final blocked = rule?.blocked ?? false;
    final drifted = blocked && rule != null && hasDrifted(rule!, coverage);
    final scheme = theme.colorScheme;
    final fg = blocked ? scheme.onErrorContainer : null;

    final names = [...coverage.members.map((c) => c.name), ...coverage.unknown.map((e) => e.name ?? e.mac)];
    final shown = names.take(3).join(', ');
    final more = names.length > 3 ? ' and ${names.length - 3} more' : '';

    return Card(
      key: Key('internet-${group.id}'),
      margin: EdgeInsets.zero,
      color: blocked ? scheme.errorContainer : null,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        side: BorderSide(color: blocked ? scheme.error : scheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(blocked ? Icons.public_off : Icons.public,
                  color: blocked ? scheme.error : scheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(group.name, style: theme.textTheme.titleMedium?.copyWith(color: fg)),
                    Text(
                      pending
                          ? 'Applying on the router…'
                          : [
                              if (blocked) 'Internet off',
                              '${coverage.size} device${coverage.size == 1 ? '' : 's'}',
                              '${coverage.online} online',
                            ].join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(color: fg),
                    ),
                  ],
                ),
              ),
              if (pending)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2)),
                )
              else
                Switch(
                  key: Key('internetSwitch-${group.id}'),
                  value: !blocked,
                  onChanged: (allowed) => _toggle(context, ref, allowed),
                ),
            ]),
            if (names.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 36, top: 4),
                child: Text('$shown$more', style: theme.textTheme.bodySmall?.copyWith(color: fg)),
              ),
            for (final warning in [
              if (coverage.noIp.isNotEmpty)
                '${coverage.noIp.length} device${coverage.noIp.length == 1 ? ' has' : 's have'} no current IP '
                    '(offline, no fixed IP), so ${coverage.noIp.length == 1 ? 'it isn\'t' : 'they aren\'t'} blocked',
              if (coverage.unknown.isNotEmpty)
                '${coverage.unknown.length} device${coverage.unknown.length == 1 ? ' has' : 's have'} never '
                    'connected, so ${coverage.unknown.length == 1 ? 'it isn\'t' : 'they aren\'t'} covered',
              if (coverage.unreserved.isNotEmpty)
                '${coverage.unreserved.length} device${coverage.unreserved.length == 1 ? ' has' : 's have'} no '
                    'fixed IP, so the block can miss ${coverage.unreserved.length == 1 ? 'it' : 'them'} after '
                    'an IP change',
              if (coverage.randomMacs > 0)
                '${coverage.randomMacs} device${coverage.randomMacs == 1 ? ' uses' : 's use'} a random '
                    'Wi-Fi address; if it changes, ${coverage.randomMacs == 1 ? 'it gets' : 'they get'} '
                    'internet back. Turn the private address off on the device.',
            ])
              Padding(
                padding: const EdgeInsets.only(left: 36, top: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.warning_amber_rounded, size: 16, color: fg ?? theme.colorScheme.tertiary),
                  const SizedBox(width: 4),
                  Expanded(child: Text(warning, style: theme.textTheme.bodySmall?.copyWith(color: fg))),
                ]),
              ),
            if (drifted && !pending)
              Padding(
                padding: const EdgeInsets.only(left: 28),
                child: TextButton.icon(
                  key: Key('internetSync-${group.id}'),
                  onPressed: () => _sync(context, ref),
                  icon: const Icon(Icons.sync, size: 18),
                  label: const Text('Device addresses changed · Update block'),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggle(BuildContext context, WidgetRef ref, bool allowed) async {
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    if (!allowed) {
      final names = coverage.members.map((c) => c.name).toList();
      final who = names.isEmpty
          ? 'Its devices lose'
          : names.length <= 3
              ? '${_join(names)} lose'
              : '${names.take(2).join(', ')} and ${names.length - 2} more lose';
      final ok = await confirmAction(
        context,
        'Turn off internet for "${group.name}"?',
        [
          '$who internet access. Your local network, printing and casting keep working.',
          if (coverage.noIp.isNotEmpty)
            '${coverage.noIp.length} without a current IP (offline, no fixed IP) '
                '${coverage.noIp.length == 1 ? 'isn\'t' : 'aren\'t'} covered until '
                '${coverage.noIp.length == 1 ? 'it comes' : 'they come'} back and you update the block.',
          if (rule == null)
            'The first time, this creates an IP group and a firewall rule on your router, both '
                'starting with "WS-internet" / "WiFiSwitch".',
        ].join('\n\n'),
        'Turn off',
        destructive: true,
      );
      if (!ok) return;
    }
    try {
      await ref.read(internetControllerProvider.notifier).setAllowed(group, allowed: allowed);
      messenger.showSnackBar(SnackBar(
        content: Text(allowed
            ? 'Internet is back on for "${group.name}".'
            : 'Internet is off for "${group.name}". The router applies it within moments.'),
      ));
    } on Object catch (e, st) {
      showFailure(messenger, router, ref, e, st, 'Internet ${allowed ? 'on' : 'off'}');
    }
  }

  Future<void> _sync(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    try {
      await ref.read(internetControllerProvider.notifier).syncAddresses(group);
      messenger.showSnackBar(SnackBar(content: Text('Updated the blocked addresses for "${group.name}".')));
    } on Object catch (e, st) {
      showFailure(messenger, router, ref, e, st, 'Update block');
    }
  }

  static String _join(List<String> names) => names.length == 1
      ? names.single
      : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({super.key, required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Icon(icon, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
          ?action,
        ]),
      ),
    );
  }
}
