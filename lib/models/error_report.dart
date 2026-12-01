/// One recorded error, as shown in the in-app error log and in copied reports.
library;

class ErrorReport {
  const ErrorReport({
    required this.time,
    required this.source,
    required this.message,
    this.detail,
  });

  final DateTime time;

  /// What the app was doing, e.g. "Load networks" or "Toggle SSID".
  final String source;

  /// The user-facing message.
  final String message;

  /// Technical detail: exception type and code, top of the stack trace.
  final String? detail;

  Map<String, dynamic> toJson() => {
        'time': time.toIso8601String(),
        'source': source,
        'message': message,
        if (detail != null) 'detail': detail,
      };

  factory ErrorReport.fromJson(Map<String, dynamic> json) => ErrorReport(
        time: DateTime.tryParse(json['time'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        source: json['source'] as String? ?? 'App',
        message: json['message'] as String? ?? '',
        detail: json['detail'] as String?,
      );

  /// Local time as `yyyy-MM-dd HH:mm:ss`.
  String get timeLabel {
    final t = time.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  /// Plain-text form used when copying the log.
  String format() {
    final buffer = StringBuffer('[$timeLabel] $source: $message');
    final d = detail;
    if (d != null && d.isNotEmpty) {
      for (final line in d.split('\n')) {
        buffer.write('\n    $line');
      }
    }
    return buffer.toString();
  }
}

/// A destination for error reports in addition to the on-device log, for
/// example a telemetry service. Register sinks with `extraErrorSinksProvider`.
abstract interface class ErrorSink {
  Future<void> add(ErrorReport report);
}
