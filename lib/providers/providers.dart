import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/app_settings.dart';
import '../models/omada_models.dart';
import '../repositories/omada_repository.dart';
import '../repositories/settings_repository.dart';
import '../services/omada/omada_connection.dart';
import '../services/omada/omada_exception.dart';

// --- Dependencies -----------------------------------------------------------

final keyValueStoreProvider = Provider<KeyValueStore>((ref) => const SecureKeyValueStore());

final settingsRepositoryProvider =
    Provider<SettingsRepository>((ref) => SettingsRepository(ref.watch(keyValueStoreProvider)));

final omadaConnectorProvider = Provider<OmadaConnector>((ref) => const OmadaConnector());

final omadaRepositoryProvider =
    Provider<OmadaRepository>((ref) => OmadaRepository(ref.watch(omadaConnectorProvider)));

/// Delays before reading an SSID back after a toggle. The controller updates at once; APs take up to a few minutes to
/// re-provision, so the second read is the more meaningful one.
final toggleConfirmDelaysProvider = Provider<List<Duration>>(
    (ref) => const [Duration(seconds: 5), Duration(seconds: 15)]);

// --- Settings ---------------------------------------------------------------

class SettingsNotifier extends AsyncNotifier<AppSettings> {
  @override
  Future<AppSettings> build() async {
    try {
      return await ref.read(settingsRepositoryProvider).load();
    } on Object {
      // Unreadable secure storage (e.g. restored backup): start fresh.
      return const AppSettings();
    }
  }

  Future<void> save(AppSettings settings) async {
    await ref.read(settingsRepositoryProvider).save(settings);
    state = AsyncData(settings);
  }
}

final settingsProvider = AsyncNotifierProvider<SettingsNotifier, AppSettings>(
    SettingsNotifier.new,
    name: 'Load settings');

// --- Connection ---------------------------------------------------------------

/// The active connection (LAN or cloud) for the saved settings. Invalidate to
/// re-evaluate the route in auto mode.
final connectionProvider = FutureProvider<OmadaConnection>((ref) async {
  final settings = await ref.watch(settingsProvider.future);
  return ref.read(omadaRepositoryProvider).connect(settings);
}, name: 'Connect');

// --- SSIDs --------------------------------------------------------------------

class SsidListNotifier extends AsyncNotifier<List<OmadaSsid>> {
  @override
  Future<List<OmadaSsid>> build() async {
    final settings = await ref.watch(settingsProvider.future);
    final siteId = settings.siteId;
    if (siteId == null) throw const NotConfiguredException('No site selected.');
    final connection = await ref.watch(connectionProvider.future);
    return connection.api.listSsids(siteId);
  }

  /// Re-probes the route (auto mode) and reloads the list.
  Future<void> refresh() async {
    ref.invalidate(connectionProvider);
    await future;
  }

  void applyLocal(String ssidId, bool? enabled) {
    final current = state.value;
    if (current == null) return;
    state = AsyncData([
      for (final s in current) s.id == ssidId ? s.copyWith(enabled: enabled) : s,
    ]);
  }
}

final ssidListProvider = AsyncNotifierProvider<SsidListNotifier, List<OmadaSsid>>(
    SsidListNotifier.new,
    name: 'Load networks');

enum ToggleOutcome {
  /// Controller reports the requested state.
  confirmed,

  /// Accepted, but the state couldn't be read back (e.g. we cut our own LAN
  /// connection by switching off the SSID we're on).
  unconfirmed,

  /// Controller reports a different state than requested.
  mismatch,
}

/// Tracks SSIDs with a change in flight: ssidId → requested state.
class SsidToggleController extends Notifier<Map<String, bool>> {
  @override
  Map<String, bool> build() => const {};

  bool isPending(String ssidId) => state.containsKey(ssidId);

  /// Sends the change exactly once (no automatic retries: every write
  /// re-provisions the APs), then reads the SSID back to confirm.
  Future<ToggleOutcome> setEnabled(OmadaSsid ssid, bool enable) async {
    if (isPending(ssid.id)) throw StateError('A change for ${ssid.name} is already in progress');
    final siteId = ref.read(settingsProvider).value?.siteId;
    if (siteId == null) throw const NotConfiguredException('No site selected.');
    final connection = await ref.read(connectionProvider.future);
    final list = ref.read(ssidListProvider.notifier);

    state = {...state, ssid.id: enable};
    try {
      await connection.api.setSsidEnabled(siteId, ssid.id, enable);
    } catch (_) {
      _clear(ssid.id);
      rethrow;
    }
    list.applyLocal(ssid.id, enable);

    var outcome = ToggleOutcome.unconfirmed;
    bool? observed;
    for (final delay in ref.read(toggleConfirmDelaysProvider)) {
      await Future<void>.delayed(delay);
      if (!ref.mounted) return outcome;
      try {
        observed = (await connection.api.getSsid(siteId, ssid.id)).enabled;
        if (observed == enable) {
          outcome = ToggleOutcome.confirmed;
          break;
        }
        if (observed != null) outcome = ToggleOutcome.mismatch;
      } on OmadaException {
        // Expected when the change cut off our own connection; keep trying.
      }
    }
    if (outcome == ToggleOutcome.mismatch) list.applyLocal(ssid.id, observed);
    _clear(ssid.id);
    return outcome;
  }

  void _clear(String ssidId) {
    if (!ref.mounted) return;
    state = {...state}..remove(ssidId);
  }
}

final ssidToggleProvider =
    NotifierProvider<SsidToggleController, Map<String, bool>>(SsidToggleController.new);
