import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;

import '../utils/date_utils.dart';
import 'storage_service.dart';
import 'vakit_api_service.dart';

/// Displays API-sourced Hijri dates for the screen’s Gregorian day.
class DailyHijriDate {
  DailyHijriDate({
    required StorageService storage,
    required VakitApiService api,
    required void Function() onChanged,
  })  : _storage = storage,
        _api = api,
        _onChanged = onChanged;

  final StorageService _storage;
  final VakitApiService _api;
  final void Function() _onChanged;

  static const _unavailable = '—';
  String _display = _unavailable;
  String get display => _display;
  String? _dateKey;
  bool _suspended = false;
  bool _loading = false;
  DateTime? _retryAt;
  int _generation = 0;
  bool _disposed = false;

  /// Clears yesterday’s value immediately, before looking up the new day.
  void update(DateTime now, {bool suspended = false}) {
    if (_disposed) return;
    final dateKey =
        '${now.year}-${_twoDigits(now.month)}-${_twoDigits(now.day)}';
    if (_dateKey != dateKey || _suspended != suspended) {
      _dateKey = dateKey;
      _suspended = suspended;
      _generation++;
      _display = _unavailable;
      _loading = false;
      _retryAt = now;
    }

    final retryAt = _retryAt;
    if (suspended || _loading || retryAt == null || now.isBefore(retryAt)) {
      return;
    }

    _loading = true;
    _retryAt = now.add(const Duration(hours: 1));
    unawaited(_load(now, dateKey, _generation));
  }

  /// Uses a same-day Hijri value from a successful prayer-times response.
  void acceptApiDate(String dateKey, String value) {
    if (_disposed || _suspended || _dateKey != dateKey || value.isEmpty) {
      return;
    }
    _generation++;
    _loading = false;
    _retryAt = null;
    _publish(value);
    unawaited(_cacheApiDate(value, dateKey));
  }

  Future<void> _cacheApiDate(String value, String dateKey) async {
    try {
      await _storage.cacheHijriDate(value, dateKey);
    } catch (error) {
      debugPrint('Hicri tarih önbelleğe alınamadı: $error');
    }
  }

  Future<void> _load(DateTime now, String dateKey, int generation) async {
    try {
      final cached = await _storage.loadSpCachedHijriDate(dateKey);
      if (!_isCurrent(generation)) return;
      if (cached != null) {
        _retryAt = null;
        _publish(cached);
        return;
      }

      final hijri = await _api.getHijriDate(now).timeout(
            const Duration(seconds: 10),
            onTimeout: () => null,
          );
      if (!_isCurrent(generation)) return;
      if (hijri != null) {
        final value = DateUtils.formatHijriFromApi(hijri);
        _retryAt = null;
        _publish(value);
        await _cacheApiDate(value, dateKey);
      }
    } catch (error) {
      debugPrint('Hicri tarih yenileme hatası: $error');
    } finally {
      if (_isCurrent(generation)) _loading = false;
    }
  }

  void _publish(String value) {
    if (_display == value) return;
    _display = value;
    _onChanged();
  }

  bool _isCurrent(int generation) => !_disposed && generation == _generation;

  static String _twoDigits(int value) => value.toString().padLeft(2, '0');

  void dispose() => _disposed = true;
}
