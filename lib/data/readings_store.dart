import 'dart:convert';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../domain/cairo_time.dart';
import '../domain/readings.dart';
import '../domain/reminders.dart';

/// Outcome of [ReadingsStore.fetchReadings].
sealed class ReadingsFetchResult {
  const ReadingsFetchResult();
}

class ReadingsLoaded extends ReadingsFetchResult {
  final DayReadings readings;
  final bool fromCache;
  const ReadingsLoaded(this.readings, {this.fromCache = false});
}

class ReadingsNotAvailable extends ReadingsFetchResult {
  const ReadingsNotAvailable();
}

class ReadingsNetworkError extends ReadingsFetchResult {
  const ReadingsNetworkError();
}

/// Manages fetching, caching, and pruning of Katameros daily readings.
///
/// Stores daily readings JSON under `church_portal_readings_<date>`.
/// Operates offline from the cache, fetches missing days from Firebase Hosting
/// (falling back to live `api.katameros.app` on Hosting 404), and prunes days
/// older than yesterday.
class ReadingsStore {
  static const String prefix = 'church_portal_readings_';
  static const String defaultKatamerosApiBase = 'https://api.katameros.app/readings/gregorian';
  static const Duration fetchTimeout = Duration(seconds: 8);
  static const int defaultPrefetchConcurrency = 4;
  static const int maxPrefetchConcurrency = 4;
  final http.Client _client;
  final bool _ownsClient;
  final String _baseUrl;
  final String _katamerosApiBase;
  @visibleForTesting
  final Future<void> Function(SharedPreferences prefs, String key, String value)? cacheWriter;
  @visibleForTesting
  final void Function(String dateIso)? onCacheDecode;
  final Map<String, DayReadings> _memoryCache = {};

  ReadingsStore({
    http.Client? client,
    String? baseUrl,
    String? katamerosApiBase,
    this.cacheWriter,
    this.onCacheDecode,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _baseUrl = _trimSlash(baseUrl ?? AppConfig.dataOrigin),
        _katamerosApiBase = _trimSlash(katamerosApiBase ?? defaultKatamerosApiBase);

  static String _trimSlash(String url) => url.endsWith('/') ? url.substring(0, url.length - 1) : url;

  /// Closes the internally owned [http.Client] (no-op if an external client was injected).
  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  DayReadings? _tryDecodeCached(String dateIso, String? cachedJson) {
    if (cachedJson == null || cachedJson.isEmpty) return null;
    onCacheDecode?.call(dateIso);
    try {
      final data = jsonDecode(cachedJson);
      if (data is Map<String, dynamic>) {
        return DayReadings.fromJson(data);
      }
      if (data is Map) {
        return DayReadings.fromJson(Map<String, dynamic>.from(data));
      }
    } catch (_) {
      // Corrupt cache -> ignore
    }
    return null;
  }

  /// Returns `true` when [dateIso] (`YYYY-MM-DD`) is already present in memory
  /// or as a non-empty entry in local storage, without decoding JSON or
  /// constructing [DayReadings].
  Future<bool> hasFreshCachedReadings(
    String dateIso, {
    SharedPreferences? prefs,
  }) async {
    if (_memoryCache.containsKey(dateIso)) return true;
    final sp = prefs ?? await SharedPreferences.getInstance();
    final raw = sp.get('$prefix$dateIso');
    return raw is String && raw.trim().isNotEmpty;
  }

  Future<void> _persistCache(SharedPreferences prefs, String dateIso, String payload) async {
    try {
      final key = '$prefix$dateIso';
      final writer = cacheWriter;
      if (writer != null) {
        await writer(prefs, key, payload);
      } else {
        await prefs.setString(key, payload);
      }
    } catch (_) {
      // Cache persistence is best-effort; never discard a successful live fetch.
    }
  }

  /// Fetches readings for [dateIso] (`YYYY-MM-DD`) and distinguishes not-available
  /// dates (`ReadingsNotAvailable`) from connectivity failures (`ReadingsNetworkError`).
  ///
  /// Tier 1: Hosting `/data/readings/<date>.json`.
  /// Tier 2 (only on Hosting 404/410): live Katameros API with CORS-safelisted
  /// `Accept: application/json` header.
  Future<ReadingsFetchResult> fetchReadings(
    String dateIso, {
    bool forceFetch = false,
  }) async {
    if (!forceFetch && _memoryCache.containsKey(dateIso)) {
      return ReadingsLoaded(_memoryCache[dateIso]!, fromCache: true);
    }

    final prefs = await SharedPreferences.getInstance();
    final rawCached = prefs.get('$prefix$dateIso');
    final cached = _tryDecodeCached(dateIso, rawCached is String ? rawCached : null);
    if (!forceFetch && cached != null) {
      _memoryCache[dateIso] = cached;
      return ReadingsLoaded(cached, fromCache: true);
    }

    // Tier 1: Firebase Hosting static JSON.
    var tryKatamerosFallback = false;
    var katamerosUnavailable = false;
    try {
      final url = Uri.parse('$_baseUrl/data/readings/$dateIso.json');
      final res = await _client.get(url, headers: const {
        'Accept': 'application/json',
      }).timeout(fetchTimeout);

      if (res.statusCode == 200) {
        final body = utf8.decode(res.bodyBytes);
        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) {
          final readings = DayReadings.fromJson(decoded);
          _memoryCache[dateIso] = readings;
          await _persistCache(prefs, dateIso, body);
          return ReadingsLoaded(readings, fromCache: false);
        }
        if (decoded is Map) {
          final readings = DayReadings.fromJson(Map<String, dynamic>.from(decoded));
          _memoryCache[dateIso] = readings;
          await _persistCache(prefs, dateIso, body);
          return ReadingsLoaded(readings, fromCache: false);
        }
      } else if (res.statusCode == 404 || res.statusCode == 410) {
        tryKatamerosFallback = true;
      }
    } catch (_) {
      // Offline, timeout, 5xx, or corrupt JSON -> do NOT stall another 8 s on Tier 2.
    }

    if (tryKatamerosFallback) {
      // Tier 2: Live Katameros API fallback (Accept-only keeps CORS simple GET).
      try {
        final apiDate = formatKatamerosApiDate(dateIso);
        final url = Uri.parse('$_katamerosApiBase/$apiDate?languageId=3');
        final res = await _client.get(url, headers: const {
          'Accept': 'application/json',
        }).timeout(fetchTimeout);

        if (res.statusCode == 200) {
          final body = utf8.decode(res.bodyBytes);
          final decoded = jsonDecode(body);
          final map = decoded is Map<String, dynamic>
              ? decoded
              : (decoded is Map ? Map<String, dynamic>.from(decoded) : null);
          if (map != null) {
            final readings = DayReadings.fromKatamerosApi(map, dateIso);
            if (readings.sections.isEmpty) {
              katamerosUnavailable = true;
            } else {
              _memoryCache[dateIso] = readings;
              await _persistCache(prefs, dateIso, jsonEncode(readings.toJson()));
              return ReadingsLoaded(readings, fromCache: false);
            }
          }
        } else if (res.statusCode == 400 || res.statusCode == 404 || res.statusCode == 410) {
          katamerosUnavailable = true;
        }
      } catch (_) {
        // Network error / timeout / non-JSON on Katameros fallback
      }
    }

    if (cached != null) {
      _memoryCache[dateIso] = cached;
      return ReadingsLoaded(cached, fromCache: true);
    }

    return katamerosUnavailable ? const ReadingsNotAvailable() : const ReadingsNetworkError();
  }

  /// Loads readings for [dateIso] (YYYY-MM-DD), returning `null` if unavailable.
  Future<DayReadings?> getReadings(
    String dateIso, {
    bool forceFetch = false,
  }) async {
    final res = await fetchReadings(dateIso, forceFetch: forceFetch);
    return res is ReadingsLoaded ? res.readings : null;
  }

  /// Saves a readings payload directly into local cache (used by background task or seed).
  Future<void> saveToCache(DayReadings readings) async {
    _memoryCache[readings.date] = readings;
    final prefs = await SharedPreferences.getInstance();
    final jsonStr = jsonEncode(readings.toJson());
    await prefs.setString('$prefix${readings.date}', jsonStr);
  }

  /// Returns all dates currently cached in local storage.
  Future<List<String>> listCachedDates() async {
    final prefs = await SharedPreferences.getInstance();
    final dates = <String>[];
    for (final key in prefs.getKeys()) {
      if (key.startsWith(prefix)) {
        dates.add(key.substring(prefix.length));
      }
    }
    dates.sort();
    return dates;
  }

  /// Prunes cached days older than [yesterdayIso] (YYYY-MM-DD).
  Future<int> pruneOldReadings(String yesterdayIso) async {
    final prefs = await SharedPreferences.getInstance();
    var removed = 0;
    final keys = prefs.getKeys().where((k) => k.startsWith(prefix)).toList();
    for (final key in keys) {
      final date = key.substring(prefix.length);
      if (date.compareTo(yesterdayIso) < 0) {
        await prefs.remove(key);
        _memoryCache.remove(date);
        removed++;
      }
    }
    return removed;
  }

  Future<List<String>> _collectMissingPrefetchDates(
    DateTime today, {
    required int days,
    required int startOffset,
    required SharedPreferences prefs,
  }) async {
    final missingDates = <String>[];
    for (var i = startOffset; i < startOffset + days; i++) {
      final target = CairoTime.at(today.year, today.month, today.day + i);
      final dateIso = isoDate(target);
      if (!await hasFreshCachedReadings(dateIso, prefs: prefs)) {
        missingDates.add(dateIso);
      }
    }
    return missingDates;
  }

  Future<void> _prefetchDatesInPool(List<String> dates, int maxConcurrency) async {
    if (dates.isEmpty) return;
    final concurrency = maxConcurrency.clamp(1, maxPrefetchConcurrency);
    final workerCount = concurrency < dates.length ? concurrency : dates.length;
    var nextIndex = 0;
    Future<void> runWorker() async {
      while (nextIndex < dates.length) {
        final dateIso = dates[nextIndex++];
        await fetchReadings(dateIso);
      }
    }

    await Future.wait(List.generate(workerCount, (_) => runWorker()));
  }

  /// Prefetches [days] starting at `today + startOffset` (default 11 Cairo days:
  /// yesterday through `+9` days), skipping days that already pass
  /// [hasFreshCachedReadings] without JSON decoding, fetching remaining days
  /// through a bounded concurrency pool (capped at [maxPrefetchConcurrency]),
  /// and pruning cached days older than yesterday in Africa/Cairo time.
  Future<void> prefetchUpcomingDays({
    DateTime? todayCairo,
    int days = 11,
    int startOffset = -1,
    int maxConcurrency = defaultPrefetchConcurrency,
  }) async {
    CairoTime.ensureInitialized();
    final base = todayCairo == null ? CairoTime.now() : CairoTime.fromInstant(todayCairo);
    final today = CairoTime.startOfDay(base);
    final prefs = await SharedPreferences.getInstance();
    final missingDates = await _collectMissingPrefetchDates(
      today,
      days: days,
      startOffset: startOffset,
      prefs: prefs,
    );
    await _prefetchDatesInPool(missingDates, maxConcurrency);
    final yesterday = CairoTime.at(today.year, today.month, today.day - 1);
    await pruneOldReadings(isoDate(yesterday));
  }
}
