import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/error_text.dart';
import '../models/app_settings.dart';
import '../models/omada_models.dart';
import '../providers/diagnostics.dart';
import '../providers/providers.dart';
import '../services/omada/omada_exception.dart';
import '../services/omada/omada_target.dart';

class SetupScreen extends ConsumerStatefulWidget {
  const SetupScreen({super.key});

  @override
  ConsumerState<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends ConsumerState<SetupScreen> {
  final _cloudId = TextEditingController();
  final _cloudSecret = TextEditingController();
  final _lanUrl = TextEditingController();
  final _lanOmadacId = TextEditingController();
  final _lanId = TextEditingController();
  final _lanSecret = TextEditingController();

  ConnectionMode _mode = ConnectionMode.auto;
  OmadaRegion _region = OmadaRegion.eu;
  List<OmadaOrg> _orgs = const [];
  OmadaOrg? _org;
  String? _lanCert;
  List<OmadaSite> _sites = const [];
  String? _siteId;
  String? _siteName;

  bool _cloudBusy = false;
  bool _lanBusy = false;
  String? _cloudStatus;
  String? _lanStatus;
  bool _lanCertMismatch = false;

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsProvider).value ?? const AppSettings();
    _mode = s.mode;
    final cloud = s.cloud;
    if (cloud != null) {
      _region = cloud.region;
      _cloudId.text = cloud.clientId;
      _cloudSecret.text = cloud.clientSecret;
      _org = cloud.org;
      if (cloud.org != null) _orgs = [cloud.org!];
    }
    final lan = s.lan;
    if (lan != null) {
      _lanUrl.text = lan.baseUrl;
      _lanOmadacId.text = lan.omadacId;
      _lanId.text = lan.clientId;
      _lanSecret.text = lan.clientSecret;
      _lanCert = lan.certSha256;
    }
    _siteId = s.siteId;
    _siteName = s.siteName;
    if (s.siteId != null) _sites = [OmadaSite(id: s.siteId!, name: s.siteName ?? s.siteId!)];
  }

  @override
  void dispose() {
    for (final c in [_cloudId, _cloudSecret, _lanUrl, _lanOmadacId, _lanId, _lanSecret]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _showCloud => _mode != ConnectionMode.lan;
  bool get _showLan => _mode != ConnectionMode.cloud;

  CloudProfile get _cloudProfile => CloudProfile(
        region: _region,
        clientId: _cloudId.text.trim(),
        clientSecret: _cloudSecret.text.trim(),
        org: _org,
      );

  LanProfile get _lanProfile => LanProfile(
        baseUrl: _normalizeUrl(_lanUrl.text),
        omadacId: _lanOmadacId.text.trim(),
        clientId: _lanId.text.trim(),
        clientSecret: _lanSecret.text.trim(),
        certSha256: _lanCert,
      );

  static String _normalizeUrl(String input) {
    var url = stripTrailingSlash(input.trim());
    if (url.isEmpty) return url;
    // Keep the port as typed: OC200 uses 443, software controllers 8043.
    if (!url.contains('://')) url = 'https://$url';
    return url;
  }

  void _setSites(List<OmadaSite> sites) {
    _sites = sites;
    final keep = sites.where((s) => s.id == _siteId).firstOrNull;
    final pick = keep ?? (sites.isNotEmpty ? sites.first : null);
    _siteId = pick?.id;
    _siteName = pick?.name;
  }

  /// Records a failure in the error log and returns the text to show.
  String _failed(Object error, StackTrace stack, String source) {
    ref.read(errorReporterProvider).report(error, stack, source: source);
    return describeError(error);
  }

  // --- Cloud -------------------------------------------------------------

  Future<void> _connectCloud() async {
    final profile = _cloudProfile;
    if (profile.clientId.isEmpty || profile.clientSecret.isEmpty) {
      setState(() => _cloudStatus = 'Enter the client ID and secret.');
      return;
    }
    setState(() {
      _cloudBusy = true;
      _cloudStatus = null;
    });
    try {
      final connector = ref.read(omadaConnectorProvider);
      final orgs = await connector.cloudAccount(profile.credentials).listOrganizations();
      if (!mounted) return;
      final previous = orgs.where((o) => o.omadacId == _org?.omadacId).firstOrNull;
      setState(() {
        _orgs = orgs;
        _org = previous ?? (orgs.isNotEmpty ? orgs.first : null);
        _cloudStatus = orgs.isEmpty ? 'No controllers are visible to this credential.' : null;
      });
      if (_org != null) await _loadCloudSites();
    } on Object catch (e, st) {
      if (mounted) setState(() => _cloudStatus = _failed(e, st, 'Cloud connect'));
    } finally {
      if (mounted) setState(() => _cloudBusy = false);
    }
  }

  Future<void> _loadCloudSites() async {
    final org = _org;
    if (org == null) return;
    setState(() {
      _cloudBusy = true;
      _cloudStatus = null;
    });
    try {
      final conn = ref.read(omadaConnectorProvider).cloud(_cloudProfile.credentials, org);
      final sites = await conn.api.listSites();
      if (!mounted) return;
      setState(() {
        _setSites(sites);
        _cloudStatus = '✓ Connected via cloud — ${sites.length} site(s).';
      });
    } on Object catch (e, st) {
      if (mounted) setState(() => _cloudStatus = _failed(e, st, 'Cloud sites'));
    } finally {
      if (mounted) setState(() => _cloudBusy = false);
    }
  }

  // --- LAN ---------------------------------------------------------------

  Future<void> _detectOmadacId() async {
    final profile = _lanProfile;
    if (profile.baseUrl.isEmpty) {
      setState(() => _lanStatus = 'Enter the controller URL first.');
      return;
    }
    setState(() {
      _lanBusy = true;
      _lanStatus = null;
    });
    try {
      final info = await ref.read(omadaRepositoryProvider).lanControllerInfo(profile);
      if (!mounted) return;
      setState(() {
        if (info.omadacId != null) _lanOmadacId.text = info.omadacId!;
        _lanStatus = 'Controller ${info.controllerVersion ?? '(unknown version)'}'
            '${info.omadacId == null ? ' — Omada ID not reported, enter it manually.' : ''}';
      });
    } on Object catch (e, st) {
      if (mounted) setState(() => _lanStatus = _failed(e, st, 'Detect Omada ID'));
    } finally {
      if (mounted) setState(() => _lanBusy = false);
    }
  }

  Future<void> _testLan({bool retrust = false}) async {
    if (retrust) _lanCert = null;
    final profile = _lanProfile;
    if (!profile.isReady) {
      setState(() => _lanStatus = 'Fill in URL, Omada ID, client ID and secret.');
      return;
    }
    setState(() {
      _lanBusy = true;
      _lanStatus = null;
      _lanCertMismatch = false;
    });
    try {
      final conn = ref.read(omadaConnectorProvider).lan(profile.credentials);
      final sites = await conn.api.listSites();
      if (!mounted) return;
      setState(() {
        _lanCert = conn.trust?.observedSha256 ?? _lanCert;
        _setSites(sites);
        _lanStatus = '✓ Connected on LAN — ${sites.length} site(s).';
      });
    } on OmadaException catch (e, st) {
      if (mounted) {
        setState(() {
          _lanStatus = _failed(e, st, 'LAN test');
          _lanCertMismatch = e.code == OmadaException.certificateMismatch;
        });
      }
    } on Object catch (e, st) {
      if (mounted) setState(() => _lanStatus = _failed(e, st, 'LAN test'));
    } finally {
      if (mounted) setState(() => _lanBusy = false);
    }
  }

  // --- Save --------------------------------------------------------------

  Future<void> _save() async {
    final cloud = _cloudProfile;
    final lan = _lanProfile;
    final settings = AppSettings(
      mode: _mode,
      cloud: cloud.clientId.isEmpty ? null : cloud,
      lan: lan.baseUrl.isEmpty ? null : lan,
      siteId: _siteId,
      siteName: _siteName,
    );
    if (!settings.isConfigured) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Test a connection and pick a site before saving.'),
      ));
      return;
    }
    await ref.read(settingsProvider.notifier).save(settings);
    ref.invalidate(connectionProvider);
    if (mounted) context.go('/home');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Config'),
            Text('Controller connection',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Text('How should the app reach your controller?',
              style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          SegmentedButton<ConnectionMode>(
            key: const Key('modeSelector'),
            segments: const [
              ButtonSegment(value: ConnectionMode.auto, label: Text('Auto'), icon: Icon(Icons.auto_mode)),
              ButtonSegment(value: ConnectionMode.cloud, label: Text('Cloud'), icon: Icon(Icons.cloud)),
              ButtonSegment(value: ConnectionMode.lan, label: Text('LAN'), icon: Icon(Icons.lan)),
            ],
            selected: {_mode},
            onSelectionChanged: (s) => setState(() => _mode = s.first),
          ),
          const SizedBox(height: 4),
          Text(
            switch (_mode) {
              ConnectionMode.auto => 'Uses the LAN when the controller answers, otherwise the cloud.',
              ConnectionMode.cloud => 'Always via the Omada cloud (works away from home).',
              ConnectionMode.lan => 'Only on the local network.',
            },
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (_showCloud) ...[const SizedBox(height: 16), _cloudCard(context)],
          if (_showLan) ...[const SizedBox(height: 16), _lanCard(context)],
          const SizedBox(height: 16),
          _siteCard(context),
          const SizedBox(height: 24),
          FilledButton.icon(
            key: const Key('saveButton'),
            onPressed: _save,
            icon: const Icon(Icons.check),
            label: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Widget _cloudCard(BuildContext context) {
    return _Section(
      title: 'Omada cloud',
      icon: Icons.cloud,
      help: 'Requires controller v6.4 or later with Cloud Access enabled. Create an '
          'account-level Open API credential (Client mode, full access) in the Omada '
          'Cloud Portal and enter it here.',
      busy: _cloudBusy,
      status: _cloudStatus,
      children: [
        DropdownButtonFormField<OmadaRegion>(
          initialValue: _region,
          decoration: const InputDecoration(labelText: 'Region'),
          items: [
            for (final r in OmadaRegion.values) DropdownMenuItem(value: r, child: Text(r.label)),
          ],
          onChanged: (r) => setState(() => _region = r ?? _region),
        ),
        TextField(
          key: const Key('cloudClientId'),
          controller: _cloudId,
          decoration: const InputDecoration(labelText: 'Client ID'),
          autocorrect: false,
        ),
        _SecretField(key: const Key('cloudClientSecret'), controller: _cloudSecret),
        if (_orgs.isNotEmpty)
          DropdownButtonFormField<String>(
            initialValue: _org?.omadacId,
            decoration: const InputDecoration(labelText: 'Controller'),
            items: [
              for (final o in _orgs)
                DropdownMenuItem(
                  value: o.omadacId,
                  child: Text('${o.name}${o.version != null ? ' · v${o.version}' : ''}'
                      '${o.online == false ? ' · offline' : ''}'),
                ),
            ],
            onChanged: (id) {
              setState(() => _org = _orgs.firstWhere((o) => o.omadacId == id));
              _loadCloudSites();
            },
          ),
        if (_org?.isBelowCloudMinimum ?? false)
          const Text('This controller is below v6.4 and cannot be reached via the cloud.',
              style: TextStyle(color: Colors.orange)),
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton(
            onPressed: _cloudBusy ? null : _connectCloud,
            child: const Text('Connect'),
          ),
        ),
      ],
    );
  }

  Widget _lanCard(BuildContext context) {
    return _Section(
      title: 'Local network',
      icon: Icons.lan,
      help: 'On the controller: Global View → Settings → Platform Integration → Open API → '
          'Add New Credential (Mode: Client, Role: Administrator). Use the credential\'s '
          'Interface Access Address as the URL.',
      busy: _lanBusy,
      status: _lanStatus,
      children: [
        TextField(
          key: const Key('lanUrl'),
          controller: _lanUrl,
          decoration: const InputDecoration(
              labelText: 'Controller URL', hintText: 'https://192.168.0.2'),
          keyboardType: TextInputType.url,
          autocorrect: false,
        ),
        TextField(
          key: const Key('lanOmadacId'),
          controller: _lanOmadacId,
          decoration: InputDecoration(
            labelText: 'Omada ID',
            suffixIcon: IconButton(
              tooltip: 'Detect from controller',
              icon: const Icon(Icons.search),
              onPressed: _lanBusy ? null : _detectOmadacId,
            ),
          ),
          autocorrect: false,
        ),
        TextField(
          key: const Key('lanClientId'),
          controller: _lanId,
          decoration: const InputDecoration(labelText: 'Client ID'),
          autocorrect: false,
        ),
        _SecretField(key: const Key('lanClientSecret'), controller: _lanSecret),
        if (_lanCert != null)
          Text('Trusted certificate SHA-256: ${_lanCert!.substring(0, 16)}…',
              style: Theme.of(context).textTheme.bodySmall),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 8,
          children: [
            if (_lanCertMismatch)
              TextButton(
                onPressed: _lanBusy ? null : () => _testLan(retrust: true),
                child: const Text('Trust new certificate'),
              ),
            OutlinedButton(
              onPressed: _lanBusy ? null : _testLan,
              child: const Text('Test'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _siteCard(BuildContext context) {
    return _Section(
      title: 'Site',
      icon: Icons.home_work_outlined,
      help: _sites.isEmpty ? 'Connect or test a connection above to load the sites.' : null,
      children: [
        if (_sites.isNotEmpty)
          DropdownButtonFormField<String>(
            key: ValueKey(_sites.map((s) => s.id).join()),
            initialValue: _siteId,
            decoration: const InputDecoration(labelText: 'Site'),
            items: [
              for (final s in _sites) DropdownMenuItem(value: s.id, child: Text(s.name)),
            ],
            onChanged: (id) => setState(() {
              _siteId = id;
              _siteName = _sites.firstWhere((s) => s.id == id).name;
            }),
          ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.icon,
    required this.children,
    this.help,
    this.busy = false,
    this.status,
  });

  final String title;
  final IconData icon;
  final String? help;
  final bool busy;
  final String? status;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ok = status?.startsWith('✓') ?? false;
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(16)),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Row(children: [
              Icon(icon, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
              if (busy) const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            ]),
            if (help != null) Text(help!, style: theme.textTheme.bodySmall),
            ...children,
            if (status != null)
              Text(status!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                      color: ok ? Colors.green.shade700 : theme.colorScheme.error)),
          ],
        ),
      ),
    );
  }
}

class _SecretField extends StatefulWidget {
  const _SecretField({super.key, required this.controller});

  final TextEditingController controller;

  @override
  State<_SecretField> createState() => _SecretFieldState();
}

class _SecretFieldState extends State<_SecretField> {
  bool _obscure = true;

  @override
  Widget build(BuildContext context) => TextField(
        controller: widget.controller,
        obscureText: _obscure,
        autocorrect: false,
        enableSuggestions: false,
        decoration: InputDecoration(
          labelText: 'Client secret',
          suffixIcon: IconButton(
            icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
            onPressed: () => setState(() => _obscure = !_obscure),
          ),
        ),
      );
}
