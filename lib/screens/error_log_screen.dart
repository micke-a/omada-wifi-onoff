import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/error_report.dart';
import '../providers/diagnostics.dart';
import '../providers/providers.dart';
import 'about_screen.dart';

/// Lists recorded errors and copies them, with app and controller details,
/// as plain text the user can paste into an email or message.
class ErrorLogScreen extends ConsumerWidget {
  const ErrorLogScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(errorLogProvider);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Error log'),
        actions: [
          IconButton(
            key: const Key('clearErrors'),
            tooltip: 'Clear',
            icon: const Icon(Icons.delete_sweep_outlined),
            onPressed: entries.isEmpty ? null : () => _clear(context, ref),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('copyErrors'),
        onPressed: () => _copy(context, ref, entries),
        icon: const Icon(Icons.copy_all),
        label: const Text('Copy report'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          Text(
            'Copy the report and paste it into an email or message to the developer. '
            'It includes the app and controller versions but no passwords, client '
            'secrets or network names.',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 12),
          if (entries.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 48),
              child: Column(children: [
                Icon(Icons.check_circle_outline, size: 48, color: theme.disabledColor),
                const SizedBox(height: 12),
                const Text('No errors recorded.'),
              ]),
            ),
          for (final e in entries) _EntryCard(entry: e),
        ],
      ),
    );
  }

  Future<void> _copy(BuildContext context, WidgetRef ref, List<ErrorReport> entries) async {
    final messenger = ScaffoldMessenger.of(context);
    final text = buildDiagnosticsReport(
      appVersion: ref.read(appVersionProvider).value,
      controllerVersion: ref.read(controllerVersionProvider).value,
      settings: ref.read(settingsProvider).value,
      route: ref.read(connectionProvider).value?.route,
      entries: entries,
    );
    await Clipboard.setData(ClipboardData(text: text));
    messenger.showSnackBar(const SnackBar(
      content: Text('Report copied. Paste it into an email or message.'),
    ));
  }

  Future<void> _clear(BuildContext context, WidgetRef ref) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear the error log?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Clear')),
        ],
      ),
    );
    if (ok == true) await ref.read(errorLogProvider.notifier).clear();
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({required this.entry});

  final ErrorReport entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detail = entry.detail;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: ExpansionTile(
        shape: const Border(),
        leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
        title: Text(entry.message, style: theme.textTheme.bodyMedium),
        subtitle: Text('${entry.timeLabel} · ${entry.source}', style: theme.textTheme.bodySmall),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (detail != null && detail.isNotEmpty)
            SelectableText(detail,
                style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace')),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                await Clipboard.setData(ClipboardData(text: entry.format()));
                messenger.showSnackBar(const SnackBar(content: Text('Error copied.')));
              },
              icon: const Icon(Icons.copy, size: 18),
              label: const Text('Copy'),
            ),
          ),
        ],
      ),
    );
  }
}
