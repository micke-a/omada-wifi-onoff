import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omada_wifi_onoff/models/error_report.dart';
import 'package:omada_wifi_onoff/providers/diagnostics.dart';
import 'package:omada_wifi_onoff/providers/providers.dart';
import 'package:omada_wifi_onoff/repositories/omada_repository.dart';
import 'package:omada_wifi_onoff/repositories/settings_repository.dart';
import 'package:omada_wifi_onoff/services/omada/omada_exception.dart';

import '../helpers/fake_omada.dart';
import '../helpers/test_settings.dart';

class _RecordingSink implements ErrorSink {
  final List<ErrorReport> reports = [];

  @override
  Future<void> add(ErrorReport report) async => reports.add(report);
}

void main() {
  ProviderContainer containerWith(InMemoryKeyValueStore store, {List<ErrorSink> sinks = const []}) {
    final c = ProviderContainer(overrides: [
      keyValueStoreProvider.overrideWithValue(store),
      extraErrorSinksProvider.overrideWithValue(sinks),
    ]);
    addTearDown(c.dispose);
    return c;
  }

  test('records friendly message and technical detail', () {
    final c = containerWith(InMemoryKeyValueStore());
    c.read(errorReporterProvider).report(
        const OmadaException(-44106, 'Invalid client'), StackTrace.current, source: 'LAN test');

    final log = c.read(errorLogProvider);
    expect(log, hasLength(1));
    expect(log.single.source, 'LAN test');
    expect(log.single.message, contains('Client ID or client secret is invalid'));
    expect(log.single.detail, contains('OmadaException(-44106)'));
  });

  test('removes secrets and IDs', () {
    expect(sanitizeForReport('{"securityKey":"hunter2","name":"x"}'), isNot(contains('hunter2')));
    expect(sanitizeForReport('Authorization: AccessToken=AT-abc123'), isNot(contains('AT-abc123')));
    expect(sanitizeForReport('omadacId 0123456789abcdef0123456789abcdef missing'),
        'omadacId <id> missing');
  });

  test('skips not-configured errors and repeated reports of one error', () {
    final c = containerWith(InMemoryKeyValueStore());
    final reporter = c.read(errorReporterProvider);
    const error = OmadaException(-1, 'boom');
    reporter.report(const NotConfiguredException('No site'), null, source: 'x');
    reporter.report(error, null, source: 'Connect');
    reporter.report(error, null, source: 'Load networks');
    expect(c.read(errorLogProvider), hasLength(1));
  });

  test('persists across restarts, newest first, capped', () async {
    final store = InMemoryKeyValueStore();
    final first = containerWith(store);
    final reporter = first.read(errorReporterProvider);
    for (var i = 0; i < 60; i++) {
      reporter.note('error $i', source: 'test');
    }
    await Future<void>.delayed(Duration.zero);

    final second = containerWith(store);
    second.read(errorLogProvider);
    await Future<void>.delayed(Duration.zero);
    final restored = second.read(errorLogProvider);
    expect(restored, hasLength(50));
    expect(restored.first.message, 'error 59');

    await second.read(errorLogProvider.notifier).clear();
    expect(second.read(errorLogProvider), isEmpty);
    expect(store.values.containsKey('omada_error_log_v1'), isFalse);
  });

  test('forwards reports to extra sinks', () {
    final sink = _RecordingSink();
    final c = containerWith(InMemoryKeyValueStore(), sinks: [sink]);
    c.read(errorReporterProvider).note('hello', source: 'test');
    expect(sink.reports.single.message, 'hello');
  });

  test('observer logs failing providers under their name', () async {
    final fake = FakeOmada()..failSsidListWith = -1005;
    final c = ProviderContainer(
      overrides: fakeOverrides(fake, settings: configured()),
      observers: const [ErrorLogObserver()],
      retry: (_, _) => null,
    );
    addTearDown(c.dispose);
    final sub = c.listen(ssidListProvider, (_, _) {});
    addTearDown(sub.close);

    await expectLater(c.read(ssidListProvider.future), throwsA(isA<OmadaException>()));
    await Future<void>.delayed(Duration.zero);

    final log = c.read(errorLogProvider);
    expect(log, hasLength(1));
    expect(log.single.source, 'Load networks');
    expect(log.single.message, contains('Operation forbidden'));
  });

  test('diagnostics report has versions and errors but no secrets', () {
    final text = buildDiagnosticsReport(
      appVersion: '1.0.0 (1)',
      controllerVersion: '6.3.0.112',
      settings: configured(),
      route: null,
      entries: [ErrorReport(time: DateTime(2026, 11, 27, 9, 5), source: 'LAN test', message: 'Nope')],
    );
    expect(text, contains('Wi-Fi Switch for Omada 1.0.0 (1)'));
    expect(text, contains('Controller: v6.3.0.112'));
    expect(text, contains('[2026-11-27 09:05:00] LAN test: Nope'));
    expect(text, isNot(contains('secret')));
    expect(text, isNot(contains(FakeOmada.lanUrl)));
  });
}
