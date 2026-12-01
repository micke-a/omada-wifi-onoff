/// Error raised for any failed Omada Open API call.
///
/// Omada usually reports business errors as HTTP 200 with a non-zero
/// `errorCode` in the JSON envelope, but some (auth) errors arrive as HTTP 401.
/// Transport problems (timeouts, TLS) are mapped onto negative pseudo codes
/// below `-900000` so callers can treat everything uniformly.
class OmadaException implements Exception {
  const OmadaException(this.code, this.message, {this.httpStatus});

  final int code;
  final String message;
  final int? httpStatus;

  // Pseudo codes for non-API failures.
  static const int network = -900001;
  static const int timeout = -900002;
  static const int certificateMismatch = -900003;
  static const int badResponse = -900004;

  // Documented Omada codes we react to.
  static const int tokenExpired = -44112;
  static const int tokenInvalid = -44113;
  static const int rateLimited = -7132;

  bool get isTokenError => code == tokenExpired || code == tokenInvalid;

  bool get isRateLimited => code == rateLimited || httpStatus == 429;

  /// Human readable explanation for the known codes, falling back to the
  /// controller's own message.
  String get friendlyMessage {
    final hint = _hints[code];
    if (hint != null) return '$hint (code $code)';
    if (code == network) return 'Could not reach the controller: $message';
    if (code == timeout) return 'The request timed out. Is the controller online?';
    if (code == certificateMismatch) {
      return 'The controller presented a different TLS certificate than the one '
          'trusted at setup. Re-test the LAN connection in Settings to trust it again.';
    }
    if (httpStatus == 404 || httpStatus == 405) {
      return 'This controller does not support the endpoint (HTTP $httpStatus). '
          'A newer controller version may be required.';
    }
    return '$message (code $code${httpStatus != null ? ', HTTP $httpStatus' : ''})';
  }

  static const Map<int, String> _hints = {
    -1001: 'Invalid request parameters',
    -1005: 'Operation forbidden — check the credential has Administrator / Full Access',
    -1200: 'Controller not reachable through the cloud — is Cloud Access enabled and the controller on v6.4+?',
    -1600: 'Unsupported API version',
    -7131: 'Controller ID not found on this server — cloud access needs controller v6.4+ and an account-level credential',
    -7132: 'Too many requests, try again in a moment',
    -33000: 'Site does not exist',
    -33004: 'Another operation is running on this site, try again shortly',
    -33702: 'A group with this name already exists',
    -33706: 'The group limit has been reached',
    -33707: 'Another MAC group already has exactly these addresses',
    -33708: 'The group has reached its address limit',
    -33724: 'The IP group limit has been reached',
    -33729: 'The built-in group cannot be edited',
    -33749: 'The MAC group contains duplicate addresses',
    -41002: 'This client does not exist',
    -44106: 'Client ID or client secret is invalid',
    -44112: 'Access token expired',
    -44113: 'Access token invalid',
    -44114: 'Refresh token expired',
    -44116: 'Authorization failed — check the credentials and Omada ID',
    -44121: 'This credential has no permission for the organization',
    -44211: 'API key invalid',
    -44212: 'API key expired',
    -52600: 'Credential name already exists',
    -52601: 'Credential limit reached',
    -52602: 'Credential expired or missing',
    -52603: 'Invalid operation type',
    -52604: 'Credential is disabled',
    -52605: 'Too many authentication attempts',
    -52606: 'API key invalid',
  };

  @override
  String toString() =>
      'OmadaException($code${httpStatus != null ? ', HTTP $httpStatus' : ''}): $message';
}
