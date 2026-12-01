import '../models/app_settings.dart';
import '../models/omada_models.dart';
import '../services/omada/omada_api.dart';
import '../services/omada/omada_connection.dart';
import '../services/omada/omada_exception.dart';

class NotConfiguredException implements Exception {
  const NotConfiguredException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Chooses LAN or cloud according to [AppSettings] and builds the connection.
class OmadaRepository {
  OmadaRepository(this.connector, {Future<bool> Function(LanProfile)? lanReachable})
      : _lanReachable = lanReachable;

  final OmadaConnector connector;
  final Future<bool> Function(LanProfile)? _lanReachable;

  static const lanProbeTimeout = Duration(seconds: 2);

  Future<OmadaConnection> connect(AppSettings s) async {
    switch (s.mode) {
      case ConnectionMode.lan:
        if (!s.lanReady) throw const NotConfiguredException('LAN connection is not set up.');
        return connector.lan(s.lan!.credentials);
      case ConnectionMode.cloud:
        if (!s.cloudReady) throw const NotConfiguredException('Cloud connection is not set up.');
        return connector.cloud(s.cloud!.credentials, s.cloud!.org!);
      case ConnectionMode.auto:
        if (s.lanReady && (!s.cloudReady || await isLanReachable(s.lan!))) {
          return connector.lan(s.lan!.credentials);
        }
        if (s.cloudReady) return connector.cloud(s.cloud!.credentials, s.cloud!.org!);
        throw const NotConfiguredException('No connection is set up.');
    }
  }

  /// True when the LAN controller answers within [lanProbeTimeout] with the
  /// trusted certificate. Any HTTP reply counts, even an error envelope.
  Future<bool> isLanReachable(LanProfile lan) async {
    final override = _lanReachable;
    if (override != null) return override(lan);
    try {
      await fetchControllerInfo(
          connector.lanAnonymous(lan.credentials, connectTimeout: lanProbeTimeout), lan.baseUrl);
      return true;
    } on OmadaException catch (e) {
      return e.code != OmadaException.network &&
          e.code != OmadaException.timeout &&
          e.code != OmadaException.certificateMismatch;
    }
  }

  /// Reads controller info on the LAN; used by setup to auto-fill the Omada ID.
  Future<ControllerInfo> lanControllerInfo(LanProfile lan) =>
      fetchControllerInfo(connector.lanAnonymous(lan.credentials), lan.baseUrl);
}
