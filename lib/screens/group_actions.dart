import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/error_text.dart';
import '../models/omada_groups.dart';
import '../providers/diagnostics.dart';
import '../providers/groups.dart';
import '../providers/internet.dart';

/// Confirm-then-write flows shared by the Clients and Groups screens. Each
/// write is sent once; failures are shown in a snackbar and logged.

/// Explains the "random MAC" marker on clients.
const randomMacHelp = 'This device uses a private (random) Wi-Fi address. It differs per Wi-Fi '
    'network and may change over time, and then the device drops out of its MAC groups and '
    'gets a new IP. To keep it in a group, turn the private address off for your home Wi-Fi on '
    'the device (iPhone: Wi-Fi ⓘ › Private Wi-Fi Address › Off; Android: network › Privacy › '
    'Use device MAC).';

Future<bool> confirmAction(BuildContext context, String title, String body, String action,
    {bool destructive = false}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error)
              : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok == true;
}

void showFailure(ScaffoldMessengerState messenger, GoRouter router, WidgetRef ref, Object e,
    StackTrace st, String source) {
  ref.read(errorReporterProvider).report(e, st, source: source);
  messenger.showSnackBar(SnackBar(
    content: Text('Failed: ${describeError(e)}'),
    action: SnackBarAction(label: 'Details', onPressed: () => router.go('/about/errors')),
  ));
}

/// Removes one entry ([label] describes it) from [group]. Removing the last
/// entry deletes the group, because Omada doesn't allow empty groups.
Future<void> confirmRemoveEntry(BuildContext context, WidgetRef ref, OmadaGroup group,
    {required String label, IpEntry? ip, MacEntry? mac}) async {
  final last = group.size <= 1;
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.of(context);
  final rule = ref.read(internetProvider).value?.ruleFor(group);
  final ok = await confirmAction(
    context,
    last ? 'Delete "${group.name}"?' : 'Remove from "${group.name}"?',
    last
        ? '$label is the only entry in this ${group.type.label}, and groups can\'t be empty, '
            'so the group will be deleted.'
            '${rule != null ? ' Its internet rule is removed too, so its devices get internet back.' : ''}'
        : 'Remove $label from the ${group.type.label} "${group.name}"?'
            '${rule?.blocked ?? false ? ' Internet is off for this group, so $label gets internet back.' : ''}',
    last ? 'Delete group' : 'Remove',
    destructive: true,
  );
  if (!ok) return;
  try {
    final editor = ref.read(groupEditorProvider.notifier);
    if (last) {
      if (rule != null) await ref.read(internetControllerProvider.notifier).removeControl(group);
      await editor.deleteGroup(group);
      messenger.showSnackBar(SnackBar(content: Text('Deleted "${group.name}".')));
    } else {
      await editor.removeEntry(group, ip: ip, mac: mac);
      if (rule?.blocked ?? false) {
        if (!await _syncBlock(messenger, router, ref, group,
            'Removed $label from "${group.name}", but the router still blocks its address.')) {
          return;
        }
      }
      messenger.showSnackBar(SnackBar(content: Text('Removed $label from "${group.name}".')));
    }
  } on Object catch (e, st) {
    showFailure(messenger, router, ref, e, st, 'Edit group');
  }
}

/// Re-syncs a blocked group's addresses after its membership changed. The
/// membership change has already been made, so a failure here says so
/// ([partial]) instead of a plain "Failed", and points to Home's
/// "Update block" button, which shows up because the addresses now differ.
Future<bool> _syncBlock(
    ScaffoldMessengerState messenger, GoRouter router, WidgetRef ref, OmadaGroup group, String partial) async {
  try {
    await ref.read(internetControllerProvider.notifier).syncAddresses(group);
    return true;
  } on Object catch (e, st) {
    ref.read(errorReporterProvider).report(e, st, source: 'Update block');
    messenger.showSnackBar(SnackBar(
      duration: const Duration(seconds: 8),
      content: Text('$partial Use "Update block" on Home to retry. (${describeError(e)})'),
      action: SnackBarAction(label: 'Home', onPressed: () => router.go('/home')),
    ));
    return false;
  }
}

Future<bool> confirmDeleteGroup(BuildContext context, WidgetRef ref, OmadaGroup group) async {
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.of(context);
  final rule = ref.read(internetProvider).value?.ruleFor(group);
  final ok = await confirmAction(
    context,
    'Delete "${group.name}"?',
    'This deletes the ${group.type.label} with its ${group.size} entr${group.size == 1 ? 'y' : 'ies'}. '
        '${rule != null ? 'Its internet rule is removed too, so its devices get internet back.' : 'The controller refuses if a rule still uses it.'}',
    'Delete',
    destructive: true,
  );
  if (!ok) return false;
  try {
    if (rule != null) await ref.read(internetControllerProvider.notifier).removeControl(group);
    await ref.read(groupEditorProvider.notifier).deleteGroup(group);
    messenger.showSnackBar(SnackBar(content: Text('Deleted "${group.name}".')));
    return true;
  } on Object catch (e, st) {
    showFailure(messenger, router, ref, e, st, 'Delete group');
    return false;
  }
}

/// What the group picker returned: an existing group, or a new one of [newType].
class GroupChoice {
  const GroupChoice.existing(OmadaGroup this.group) : newType = null;
  const GroupChoice.create(GroupType this.newType) : group = null;

  final OmadaGroup? group;
  final GroupType? newType;
}

Future<GroupChoice?> pickGroup(BuildContext context, List<OmadaGroup> groups) {
  final editable = groups.where((g) => !g.builtIn).toList();
  return showModalBottomSheet<GroupChoice>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) {
      final theme = Theme.of(context);
      Widget header(String text) => Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
            child: Text(text, style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
          );
      List<Widget> section(GroupType type) => [
            header('${type.label}s'),
            for (final g in editable.where((g) => g.type == type))
              ListTile(
                leading: Icon(type == GroupType.mac ? Icons.badge_outlined : Icons.lan_outlined),
                title: Text(g.name),
                subtitle: Text('${g.size} entr${g.size == 1 ? 'y' : 'ies'}'),
                onTap: () => Navigator.pop(context, GroupChoice.existing(g)),
              ),
            ListTile(
              key: Key('newGroup-${type.name}'),
              leading: const Icon(Icons.add),
              title: Text('New ${type.label}…'),
              onTap: () => Navigator.pop(context, GroupChoice.create(type)),
            ),
          ];
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  'MAC groups follow a device across networks. IP groups match its IP address, '
                  'so they work best with DHCP reservations.',
                  style: theme.textTheme.bodySmall,
                ),
              ),
              ...section(GroupType.mac),
              ...section(GroupType.ip),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
    },
  );
}

Future<String?> _askName(BuildContext context, GroupType type) =>
    showDialog<String>(context: context, builder: (_) => _NameDialog(type: type));

/// Owns its controller so it is disposed only after the closing animation.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.type});

  final GroupType type;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text('New ${widget.type.label}'),
        content: TextField(
          key: const Key('groupName'),
          controller: _controller,
          autofocus: true,
          maxLength: 64,
          decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Alex devices'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, _controller.text), child: const Text('Next')),
        ],
      );
}

/// Picks a group (or a new one) and adds [clients] to it after confirming.
/// Returns true when the controller accepted the change.
Future<bool> addClientsToGroup(
    BuildContext context, WidgetRef ref, List<OmadaClient> clients, List<OmadaGroup> groups) async {
  final messenger = ScaffoldMessenger.of(context);
  final router = GoRouter.of(context);
  final choice = await pickGroup(context, groups);
  if (choice == null || !context.mounted) return false;

  final type = choice.group?.type ?? choice.newType!;
  String? newName;
  if (choice.newType != null) {
    newName = (await _askName(context, type))?.trim();
    if (newName == null || newName.isEmpty || !context.mounted) return false;
  }
  final target = choice.group;
  final noIp = type == GroupType.ip ? clients.where((c) => c.effectiveIp == null).toList() : const [];
  final already = target == null ? const [] : clients.where((c) => target.membershipOf(c) != null).toList();
  final toAdd = clients.where((c) => !noIp.contains(c) && !already.contains(c)).toList();
  final unreserved = type == GroupType.ip ? toAdd.where((c) => c.reservedIp == null).length : 0;
  final random = toAdd.where((c) => c.randomMac).length;
  final name = target?.name ?? newName!;

  if (toAdd.isEmpty) {
    messenger.showSnackBar(SnackBar(
      content: Text(already.isNotEmpty
          ? 'Already in "$name".'
          : 'No IP address is known for the selected clients.'),
    ));
    return false;
  }

  final blockedTarget = target != null && (ref.read(internetProvider).value?.isBlocked(target) ?? false);
  final notes = [
    if (blockedTarget) 'Internet is off for "$name", so they lose internet access right away.',
    if (already.isNotEmpty) '${already.length} already in the group.',
    if (noIp.isNotEmpty) '${noIp.length} skipped: no IP address known.',
    if (unreserved > 0)
      '$unreserved ${unreserved == 1 ? 'has' : 'have'} no DHCP reservation, so the group stops '
          'matching if ${unreserved == 1 ? 'its' : 'their'} IP changes.',
    if (random > 0)
      '$random ${random == 1 ? 'uses' : 'use'} a random (private) Wi-Fi address, which can change '
          'and then the group no longer matches. Turn the private address off for your home Wi-Fi '
          'on ${random == 1 ? 'that device' : 'those devices'} to be sure.',
  ];
  final count = toAdd.length == 1 ? toAdd.single.name : '${toAdd.length} clients';
  if (!context.mounted) return false;
  final ok = await confirmAction(
    context,
    target == null ? 'Create "$name"?' : 'Add to "$name"?',
    [
      target == null
          ? 'Create the ${type.label} "$name" with $count.'
          : 'Add $count to the ${type.label} "$name".',
      ...notes,
    ].join('\n\n'),
    target == null ? 'Create' : 'Add',
  );
  if (!ok) return false;

  try {
    final editor = ref.read(groupEditorProvider.notifier);
    final result = target == null
        ? await editor.createGroup(name, type, toAdd)
        : await editor.addClients(target, toAdd);
    if (blockedTarget &&
        !await _syncBlock(messenger, router, ref, target,
            'Added ${result.added.length} to "$name", but the router block wasn\'t updated, so '
            '${result.added.length == 1 ? 'it still has' : 'they still have'} internet.')) {
      return true;
    }
    messenger.showSnackBar(SnackBar(
      content: Text(target == null
          ? 'Created "$name" with ${result.added.length} entr${result.added.length == 1 ? 'y' : 'ies'}.'
          : 'Added ${result.added.length} to "$name".'),
    ));
    return true;
  } on Object catch (e, st) {
    showFailure(messenger, router, ref, e, st, target == null ? 'Create group' : 'Edit group');
    return false;
  }
}
