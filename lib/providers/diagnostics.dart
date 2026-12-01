import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/error_text.dart';
import '../models/app_settings.dart';
import '../models/error_report.dart';
import '../repositories/error_log_repository.dart';
import '../repositories/omada_repository.dart';
import '../services/omada/omada_connection.dart';
import '../services/omada/omada_http.dart' show redactBody;
import 'providers.dart';

// --- Log storage ----------------------------------------------------------------

final errorLogRepositoryProvider =
    Provider<ErrorLogRepository>((ref) => ErrorLogRepository(ref.watch(keyValueStoreProvider)));

/// Recorded errors, newest first. Restored from storage on first use.
class ErrorLogNotifier extends Notifier<List<ErrorReport>> {
  Future<void>? _restored;

  @override
  List<ErrorReport> build() {
    _restored = _restore();
    return const [];
  }

  Future<void> _restore() async {
    final saved = await ref.read(errorLogRepositoryProvider).load();
    if (!ref.mounted || saved.isEmpty) return;
    state = [...state, ...saved].take(ErrorLogRepository.maxEntries).toList();
  }

  void add(ErrorReport report) {
    state = [report, ...state].take(ErrorLogRepository.maxEntries).toList();
    unawaited(_persist());
  }

  Future<void> clear() async {
    await _restored;
    state = const [];
    await ref.read(errorLogRepositoryProvider).clear();
  }

  Future<void> _persist() async {
    await _restored;
    if (!ref.mounted) return;
    try {
      await ref.read(errorLogRepositoryProvider).save(state);
    } on Object {
      // Never let logging itself become an error loop.
    }
  }
}

final errorLogProvider =
    NotifierProvider<ErrorLogNotifier, List<ErrorReport>>(ErrorLogNotifier.new);

// --- Reporting ------------------------------------------------------------------

/// Extra destinations for error reports (e.g. telemetry). Empty by default:
/// nothing leaves the device unless a sink is added here.
final extraErrorSinksProvider = Provider<List<ErrorSink>>((ref) => const []);

final errorReporterProvider = Provider<ErrorReporter>(ErrorReporter.new);

/// The single entry point for recording errors.
class ErrorReporter {
  ErrorReporter(this._ref);

  final Ref _ref;
  Object? _last;

  /// Records [error] in the log. The same error object reported twice in a
  /// row (e.g. a connection error surfacing through several providers) is
  /// logged once.
  void report(Object error, StackTrace? stack, {required String source}) {
    if (error is NotConfiguredException) return;
    if (identical(error, _last)) return;
    _last = error;
    final message = describeError(error);
    final technical = error.toString();
    _add(ErrorReport(
      time: DateTime.now(),
      source: source,
      message: sanitizeForReport(message),
      detail: sanitizeForReport([
        if (technical != message) technical,
        ...?stack?.toString().split('\n').where((l) => l.trim().isNotEmpty).take(8),
      ].join('\n')),
    ));
  }

  /// Records a problem that isn't an exception, e.g. an unconfirmed change.
  void note(String message, {required String source}) {
    _last = null;
    _add(ErrorReport(time: DateTime.now(), source: source, message: sanitizeForReport(message)));
  }

  void _add(ErrorReport report) {
    _ref.read(errorLogProvider.notifier).add(report);
    for (final sink in _ref.read(extraErrorSinksProvider)) {
      unawaited(sink.add(report).onError((_, _) {}));
    }
  }
}

final _hexId = RegExp(r'\b[0-9a-fA-F]{32,}\b');
final _authHeader = RegExp(r'AccessToken=[^\s,;"]+');

/// Removes secrets and identifiers before text is stored or shared:
/// passphrases and tokens in JSON bodies, access tokens, and long hex IDs
/// (Omada IDs, client IDs).
String sanitizeForReport(String text) => redactBody(text)!
    .replaceAll(_authHeader, 'AccessToken=***')
    .replaceAll(_hexId, '<id>');

/// Reports every provider that fails (lists, connections) to the error log.
final class ErrorLogObserver extends ProviderObserver {
  const ErrorLogObserver();

  @override
  void providerDidFail(ProviderObserverContext context, Object error, StackTrace stackTrace) {
    final container = context.container;
    final source = context.provider.name ?? 'App';
    // Deferred: providers must not be modified while another one is failing.
    scheduleMicrotask(() {
      try {
        container.read(errorReporterProvider).report(error, stackTrace, source: source);
      } on Object {
        // Container disposed.
      }
    });
  }
}

// --- Shareable report -------------------------------------------------------------

/// Plain-text diagnostics for the user to paste into an email or message.
/// Contains no secrets, SSID names or IDs.
String buildDiagnosticsReport({
  required String? appVersion,
  required String? controllerVersion,
  required AppSettings? settings,
  required OmadaRoute? route,
  required List<ErrorReport> entries,
}) {
  final buffer = StringBuffer()
    ..writeln('Wi-Fi Switch for Omada ${appVersion ?? '(unknown version)'}')
    ..writeln('Platform: ${Platform.operatingSystem} ${Platform.operatingSystemVersion}')
    ..writeln('Controller: ${controllerVersion == null ? 'unknown' : 'v$controllerVersion'}')
    ..writeln('Mode: ${settings?.mode.name ?? 'not configured'}'
        ' · Route: ${route?.name ?? 'none'}'
        ' · LAN set up: ${settings?.lan != null ? 'yes' : 'no'}'
        ' · Cloud set up: ${settings?.cloud != null ? 'yes (${settings!.cloud!.region.name})' : 'no'}')
    ..writeln()
    ..writeln(entries.isEmpty ? 'No errors recorded.' : 'Errors, newest first:');
  for (final e in entries) {
    buffer.writeln(e.format());
  }
  return buffer.toString().trimRight();
}
