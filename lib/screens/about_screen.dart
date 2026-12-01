import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../models/app_settings.dart';
import '../providers/diagnostics.dart';
import '../providers/providers.dart';
import '../services/omada/omada_connection.dart';

/// App version, e.g. "1.0.0 (1)". Overridden in tests.
final appVersionProvider = FutureProvider<String>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return '${info.version} (${info.buildNumber})';
});

/// Controller software version for the active connection, if it can be read.
final controllerVersionProvider = FutureProvider<String?>((ref) async {
  final settings = await ref.watch(settingsProvider.future);
  final connection = await ref.watch(connectionProvider.future);
  if (connection.route == OmadaRoute.cloud) return settings.cloud?.org?.version;
  final lan = settings.lan;
  if (lan == null) return null;
  try {
    return (await ref.read(omadaRepositoryProvider).lanControllerInfo(lan)).controllerVersion;
  } on Object {
    return null;
  }
});

class AboutScreen extends ConsumerWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final version = ref.watch(appVersionProvider).value;
    final settings = ref.watch(settingsProvider).value;
    final connection = ref.watch(connectionProvider);
    final controllerVersion = ref.watch(controllerVersionProvider).value;
    final errorCount = ref.watch(errorLogProvider).length;

    final route = connection.value?.route;
    final routeText = switch (route) {
      OmadaRoute.lan => 'Local network',
      OmadaRoute.cloud => 'Omada cloud (${settings?.cloud?.region.label ?? ''})',
      null => connection.isLoading ? 'Connecting…' : 'Not connected',
    };

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('About'),
            Text('Wi-Fi Switch for Omada${version == null ? '' : ' $version'}',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Center(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: Image.asset('assets/icon/app_icon.png', width: 112, height: 112),
            ),
          ),
          const SizedBox(height: 16),
          Text('Wi-Fi Switch for Omada', textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text(
            'Switches Wi-Fi networks, and internet access for groups of devices, on and off on your Omada network, at home or away.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 24),
          _InfoTile(
            icon: Icons.router_outlined,
            label: 'Controller',
            value: controllerVersion == null ? '—' : 'v$controllerVersion',
          ),
          _InfoTile(
            icon: route == OmadaRoute.lan ? Icons.lan_outlined : Icons.cloud_outlined,
            label: 'Route',
            value: routeText,
          ),
          _InfoTile(icon: Icons.home_work_outlined, label: 'Site', value: settings?.siteName ?? '—'),
          _InfoTile(
            icon: Icons.tune,
            label: 'Mode',
            value: switch (settings?.mode ?? ConnectionMode.auto) {
              ConnectionMode.auto => 'Auto (LAN first, then cloud)',
              ConnectionMode.cloud => 'Cloud only',
              ConnectionMode.lan => 'Local network only',
            },
          ),
          _InfoTile(
            key: const Key('errorLogTile'),
            icon: Icons.bug_report_outlined,
            label: 'Error log',
            value: switch (errorCount) {
              0 => 'No errors recorded',
              1 => '1 error · tap to view and copy',
              _ => '$errorCount errors · tap to view and copy',
            },
            onTap: () => context.go('/about/errors'),
          ),
          const SizedBox(height: 16),
          Text(
            'Each change is applied by the controller right away; the access points can take '
            'a few minutes to follow.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Text(
            'Not affiliated with or endorsed by TP-Link. Omada is a trademark of TP-Link.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
          ),
        ],
      ),
    );
  }
}

class _InfoTile extends StatelessWidget {
  const _InfoTile({super.key, required this.icon, required this.label, required this.value, this.onTap});

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: ListTile(
        leading: Icon(icon, color: theme.colorScheme.primary),
        title: Text(label, style: theme.textTheme.bodySmall),
        subtitle: Text(value, style: theme.textTheme.titleSmall),
        trailing: onTap == null ? null : const Icon(Icons.chevron_right),
        onTap: onTap,
      ),
    );
  }
}
