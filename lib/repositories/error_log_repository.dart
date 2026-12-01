import 'dart:convert';

import '../models/error_report.dart';
import 'settings_repository.dart';

/// Persists the most recent errors on the device so they survive a restart
/// and can be copied into a bug report later.
class ErrorLogRepository {
  const ErrorLogRepository(this._store);

  static const _key = 'omada_error_log_v1';
  static const maxEntries = 50;

  final KeyValueStore _store;

  Future<List<ErrorReport>> load() async {
    try {
      final raw = await _store.read(_key);
      if (raw == null || raw.isEmpty) return const [];
      return [
        for (final e in jsonDecode(raw) as List)
          if (e is Map<String, dynamic>) ErrorReport.fromJson(e),
      ];
    } on Object {
      return const [];
    }
  }

  Future<void> save(List<ErrorReport> entries) => _store.write(
      _key, jsonEncode([for (final e in entries.take(maxEntries)) e.toJson()]));

  Future<void> clear() => _store.delete(_key);
}
