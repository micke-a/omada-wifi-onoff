import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';

/// Trust-on-first-use policy for a LAN controller's self-signed certificate.
///
/// Certificates for [host] are accepted even when they don't chain to a
/// trusted root. If [pinnedSha256] is set, the leaf certificate's SHA-256
/// fingerprint must match it; otherwise the fingerprint seen is recorded in
/// [observedSha256] so the caller can persist it after a successful test.
class CertTrust {
  CertTrust({required this.host, this.pinnedSha256});

  final String host;
  final String? pinnedSha256;
  String? observedSha256;

  static String fingerprint(X509Certificate cert) =>
      sha256.convert(cert.der).toString();
}

/// Builds a Dio instance suitable for Omada calls.
///
/// All HTTP statuses are passed through so the JSON envelope can be parsed
/// even for 401/4xx replies.
Dio buildOmadaDio({
  CertTrust? trust,
  Duration connectTimeout = const Duration(seconds: 10),
  Duration receiveTimeout = const Duration(seconds: 30),
}) {
  final dio = Dio(BaseOptions(
    connectTimeout: connectTimeout,
    receiveTimeout: receiveTimeout,
    sendTimeout: const Duration(seconds: 15),
    validateStatus: (_) => true,
    responseType: ResponseType.plain,
    headers: {'Accept': 'application/json'},
  ));
  if (trust != null) {
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        client.badCertificateCallback = (cert, host, port) =>
            host.toLowerCase() == trust.host.toLowerCase();
        return client;
      },
      validateCertificate: (cert, host, port) {
        if (host.toLowerCase() != trust.host.toLowerCase()) return true;
        if (cert == null) return trust.pinnedSha256 == null;
        final fp = CertTrust.fingerprint(cert);
        trust.observedSha256 = fp;
        return trust.pinnedSha256 == null || trust.pinnedSha256 == fp;
      },
    );
  }
  return dio;
}
