import 'dart:async';

import 'omada_exception.dart';
import 'omada_http.dart';
import 'omada_target.dart';

/// Supplies Open API access tokens.
abstract class TokenProvider {
  Future<String> accessToken();

  /// Drops the cached token so the next call fetches a new one.
  void invalidate();
}

/// Caches a client-credentials token until shortly before it expires.
///
/// Refresh tokens are deliberately not used: the app holds the client secret,
/// so requesting a fresh token is simpler and avoids the single-use refresh
/// token bookkeeping of the cloud (account-level) API.
abstract class _CachingTokenProvider implements TokenProvider {
  _CachingTokenProvider(this.http, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  /// Unauthenticated client used for the token request itself.
  final OmadaHttp http;
  final DateTime Function() _clock;

  String? _token;
  DateTime? _expiresAt;
  Future<String>? _inFlight;

  static const _safetyMargin = Duration(minutes: 2);

  Future<Map<String, dynamic>> requestToken();

  @override
  Future<String> accessToken() {
    final token = _token;
    final expiresAt = _expiresAt;
    if (token != null && expiresAt != null && _clock().isBefore(expiresAt.subtract(_safetyMargin))) {
      return Future.value(token);
    }
    return _inFlight ??= _fetch().whenComplete(() => _inFlight = null);
  }

  Future<String> _fetch() async {
    final result = await requestToken();
    final token = result['accessToken'];
    if (token is! String || token.isEmpty) {
      throw const OmadaException(OmadaException.badResponse, 'Token response had no accessToken');
    }
    final expiresIn = (result['expiresIn'] as num?)?.toInt() ?? 7200;
    _token = token;
    _expiresAt = _clock().add(Duration(seconds: expiresIn));
    return token;
  }

  @override
  void invalidate() {
    _token = null;
    _expiresAt = null;
  }
}

/// Organization-level client credentials against a controller on the LAN:
/// `POST {base}/openapi/authorize/token?grant_type=client_credentials`.
class LanTokenProvider extends _CachingTokenProvider {
  LanTokenProvider(
    super.http, {
    required this.target,
    required this.clientId,
    required this.clientSecret,
    super.clock,
  });

  final LanTarget target;
  final String clientId;
  final String clientSecret;

  @override
  Future<Map<String, dynamic>> requestToken() async {
    final result = await http.post(
      '${target.apiBase}/authorize/token',
      query: {'grant_type': 'client_credentials'},
      body: {
        'omadacId': target.omadacId,
        'client_id': clientId,
        'client_secret': clientSecret,
      },
      auth: false,
    );
    return _asMap(result);
  }
}

/// Account-level client credentials against the Omada cloud (controller
/// v6.4+): `POST {regionHost}/authorize/account/token?type=get_tokens`.
class CloudTokenProvider extends _CachingTokenProvider {
  CloudTokenProvider(
    super.http, {
    required this.region,
    required this.clientId,
    required this.clientSecret,
    super.clock,
  });

  final OmadaRegion region;
  final String clientId;
  final String clientSecret;

  @override
  Future<Map<String, dynamic>> requestToken() async {
    final result = await http.post(
      '${region.host}/authorize/account/token',
      query: {'type': 'get_tokens'},
      body: {'client_id': clientId, 'client_secret': clientSecret},
      auth: false,
    );
    return _asMap(result);
  }
}

Map<String, dynamic> _asMap(Object? result) {
  if (result is Map<String, dynamic>) return result;
  throw const OmadaException(OmadaException.badResponse, 'Token response had no result object');
}
