import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import 'omada_auth.dart';
import 'omada_exception.dart';

typedef OmadaLogger = void Function(String line);

/// Low-level Omada HTTP client.
///
/// * Parses the `{errorCode, msg, result}` envelope and throws
///   [OmadaException] for anything but `errorCode == 0`.
/// * Adds `Authorization: AccessToken=<token>` and re-authenticates once when
///   the controller reports an expired/invalid token (the request was rejected
///   before being executed, so that retry is safe even for writes).
/// * Serializes requests with a minimum gap, staying well under Omada's
///   10 requests/second limit, and backs off on rate limiting for GETs only.
///   Writes are never retried automatically: each one re-provisions APs.
class OmadaHttp {
  OmadaHttp(
    this._dio, {
    this.tokens,
    this.minGap = const Duration(milliseconds: 150),
    this.rateLimitBackoff = const [Duration(seconds: 1), Duration(seconds: 3)],
    this.log,
  });

  final Dio _dio;
  final TokenProvider? tokens;
  final Duration minGap;
  final List<Duration> rateLimitBackoff;
  final OmadaLogger? log;

  Future<void> _queue = Future.value();
  DateTime _lastRequest = DateTime.fromMillisecondsSinceEpoch(0);

  Future<dynamic> get(String url, {Map<String, dynamic>? query}) =>
      send('GET', url, query: query);

  Future<dynamic> patch(String url, {Object? body}) =>
      send('PATCH', url, body: body);

  Future<dynamic> post(String url, {Map<String, dynamic>? query, Object? body, bool auth = true}) =>
      send('POST', url, query: query, body: body, auth: auth);

  /// Sends a request and returns the envelope's `result`.
  Future<dynamic> send(
    String method,
    String url, {
    Map<String, dynamic>? query,
    Object? body,
    bool auth = true,
  }) {
    final completer = Completer<dynamic>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await _sendWithRetries(method, url, query, body, auth));
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<dynamic> _sendWithRetries(
      String method, String url, Map<String, dynamic>? query, Object? body, bool auth) async {
    var rateLimitAttempt = 0;
    var reauthed = false;
    while (true) {
      try {
        return await _sendOnce(method, url, query, body, auth);
      } on OmadaException catch (e) {
        if (auth && tokens != null && e.isTokenError && !reauthed) {
          reauthed = true;
          tokens!.invalidate();
          continue;
        }
        if (e.isRateLimited && method == 'GET' && rateLimitAttempt < rateLimitBackoff.length) {
          await Future<void>.delayed(rateLimitBackoff[rateLimitAttempt++]);
          continue;
        }
        rethrow;
      }
    }
  }

  Future<dynamic> _sendOnce(String method, String url, Map<String, dynamic>? query,
      Object? body, bool auth) async {
    final headers = <String, dynamic>{};
    if (auth && tokens != null) {
      headers['Authorization'] = 'AccessToken=${await tokens!.accessToken()}';
    }
    if (body != null) headers['Content-Type'] = 'application/json';

    final wait = minGap - DateTime.now().difference(_lastRequest);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    _lastRequest = DateTime.now();

    log?.call('→ $method $url${query == null || query.isEmpty ? '' : ' ${_redact(query)}'}'
        '${body == null ? '' : ' ${_redact(body)}'}');
    final Response<String> response;
    try {
      response = await _dio.request<String>(
        url,
        data: body == null ? null : jsonEncode(body),
        queryParameters: query,
        options: Options(method: method, headers: headers),
      );
    } on DioException catch (e) {
      throw mapDioException(e);
    }
    log?.call('← HTTP ${response.statusCode} ${redactBody(response.data)}');
    return parseEnvelope(response.data, response.statusCode);
  }

  static Object _redact(Object value) {
    if (value is Map) {
      return {
        for (final entry in value.entries)
          entry.key: (entry.key.toString().contains('secret') ||
                  entry.key.toString().contains('password') ||
                  entry.key.toString().contains('refresh_token'))
              ? '***'
              : entry.value,
      };
    }
    return value;
  }
}

final _sensitiveJson = RegExp(
    r'"(securityKey|accessToken|refreshToken|password|radiusPwd|secret|[a-zA-Z]*[Pp]sk[Kk]ey)"\s*:\s*"[^"]*"');

/// Masks Wi-Fi passphrases and tokens in a raw JSON body before logging.
/// SSID detail responses include the PSK in plaintext.
String? redactBody(String? raw) =>
    raw?.replaceAllMapped(_sensitiveJson, (m) => '"${m.group(1)}":"***"');

/// Parses an Omada JSON envelope, returning `result` or throwing.
dynamic parseEnvelope(String? raw, int? status) {
  Object? decoded;
  try {
    decoded = raw == null || raw.isEmpty ? null : jsonDecode(raw);
  } on FormatException {
    decoded = null;
  }
  if (decoded is Map<String, dynamic> && decoded.containsKey('errorCode')) {
    final code = (decoded['errorCode'] as num?)?.toInt() ?? OmadaException.badResponse;
    if (code == 0) return decoded['result'];
    throw OmadaException(code, decoded['msg']?.toString() ?? 'Unknown error', httpStatus: status);
  }
  if (status == 429) {
    throw OmadaException(OmadaException.rateLimited, 'Too many requests', httpStatus: status);
  }
  final snippet = raw == null ? '' : (raw.length > 200 ? '${raw.substring(0, 200)}…' : raw);
  throw OmadaException(
    OmadaException.badResponse,
    'Unexpected response${snippet.isEmpty ? '' : ': $snippet'}',
    httpStatus: status,
  );
}

OmadaException mapDioException(DioException e) {
  switch (e.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.receiveTimeout:
    case DioExceptionType.sendTimeout:
      return OmadaException(OmadaException.timeout, e.message ?? 'Timed out');
    case DioExceptionType.badCertificate:
      return const OmadaException(
          OmadaException.certificateMismatch, 'Certificate fingerprint mismatch');
    default:
      return OmadaException(OmadaException.network, e.error?.toString() ?? e.message ?? 'Network error');
  }
}
