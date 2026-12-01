import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/error_text.dart';
import '../models/omada_models.dart';
import '../providers/diagnostics.dart';
import '../providers/providers.dart';
import '../services/omada/omada_connection.dart';
import 'internet_section.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider).value;
    final route = ref.watch(connectionProvider).value?.route;
    final ssids = ref.watch(ssidListProvider);

    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Home'),
            Row(
              key: const Key('routeLabel'),
              children: [
                Icon(
                  route == OmadaRoute.lan ? Icons.lan_outlined : Icons.cloud_outlined,
                  size: 14,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    [
                      'Site: ${settings?.siteName ?? '—'}',
                      if (route != null) route == OmadaRoute.lan ? 'via local network' : 'via Omada cloud',
                    ].join(' · '),
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      body: RefreshIndicator(
        // Re-probes the route; clients, groups and internet rules follow the connection.
        onRefresh: () => ref.read(ssidListProvider.notifier).refresh(),
        child: Scrollbar(
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              const _SectionHeader('Internet access'),
              const InternetSection(),
              const _SectionHeader('Wi-Fi networks'),
              ...ssids.when(
                skipLoadingOnRefresh: false,
                data: (list) => list.isEmpty
                    ? [const _Message(icon: Icons.wifi_off, text: 'No Wi-Fi networks on this site.')]
                    : [
                        for (final ssid in list) ...[
                          _SsidCard(ssid: ssid, route: route),
                          const SizedBox(height: 8),
                        ],
                      ],
                loading: () => [
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ],
                error: (e, _) => [
                  _Message(
                    icon: Icons.error_outline,
                    text: describeError(e),
                    action: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      children: [
                        FilledButton(
                          onPressed: () => ref.read(ssidListProvider.notifier).refresh(),
                          child: const Text('Retry'),
                        ),
                        OutlinedButton(
                          key: const Key('errorDetails'),
                          onPressed: () => context.go('/about/errors'),
                          child: const Text('Details'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.arrow_downward, size: 14, color: theme.hintColor),
                  const SizedBox(width: 4),
                  Text('Pull down to refresh',
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SsidCard extends ConsumerWidget {
  const _SsidCard({required this.ssid, required this.route});

  final OmadaSsid ssid;
  final OmadaRoute? route;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pending = ref.watch(ssidToggleProvider)[ssid.id];
    final enabled = ssid.enabled ?? false;
    final theme = Theme.of(context);
    final details = [
      if (ssid.bandLabel.isNotEmpty) ssid.bandLabel,
      if (ssid.guest ?? false) 'Guest',
      if (ssid.broadcast == false) 'Hidden',
      if (ssid.enabled == null) 'State unknown',
    ].join(' · ');

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: Icon(
          enabled ? Icons.wifi : Icons.wifi_off,
          color: enabled ? theme.colorScheme.primary : theme.disabledColor,
        ),
        title: Text(ssid.name, style: theme.textTheme.titleMedium),
        subtitle: Text(pending != null
            ? 'Turning ${pending ? 'on' : 'off'}… updating the controller'
            : details),
        trailing: pending != null
            ? const SizedBox.square(dimension: 24, child: CircularProgressIndicator(strokeWidth: 2))
            : Switch(
                key: Key('switch-${ssid.id}'),
                value: enabled,
                onChanged: (value) => _toggle(context, ref, value),
              ),
      ),
    );
  }

  Future<void> _toggle(BuildContext context, WidgetRef ref, bool enable) async {
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    final reporter = ref.read(errorReporterProvider);
    if (!enable) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Turn off "${ssid.name}"?'),
          content: Text([
            'All devices on this network will be disconnected. Other networks may '
                'blip briefly while the access points update, which can take a few minutes.',
            if (route == OmadaRoute.lan)
              '\n\nYou are connected via the local network. If this phone is on '
                  '"${ssid.name}", you will lose the connection — turn it back on '
                  'later over mobile data (needs the cloud connection set up).',
          ].join()),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Turn off')),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    try {
      final outcome = await ref.read(ssidToggleProvider.notifier).setEnabled(ssid, enable);
      final state = enable ? 'on' : 'off';
      if (outcome == ToggleOutcome.mismatch) {
        reporter.note('Controller still reports the old state after turning an SSID $state.',
            source: 'Toggle SSID');
      }
      messenger.showSnackBar(SnackBar(
        content: Text(switch (outcome) {
          ToggleOutcome.confirmed =>
            '"${ssid.name}" is now $state. Access points apply it within a few minutes.',
          ToggleOutcome.unconfirmed =>
            'Change sent, but could not confirm "${ssid.name}" is $state yet. Pull to refresh.',
          ToggleOutcome.mismatch => 'Controller still reports "${ssid.name}" in the old state.',
        }),
      ));
    } on Object catch (e, st) {
      reporter.report(e, st, source: 'Toggle SSID');
      messenger.showSnackBar(SnackBar(
        content: Text('Failed: ${describeError(e)}'),
        action: SnackBarAction(label: 'Details', onPressed: () => router.go('/about/errors')),
      ));
    }
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Text(text, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, this.action});

  final IconData icon;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      child: Column(
        children: [
          Icon(icon, size: 48, color: Theme.of(context).disabledColor),
          const SizedBox(height: 16),
          Text(text, textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 16), Center(child: action)],
        ],
      ),
    );
  }
}
