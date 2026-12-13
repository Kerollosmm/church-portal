import 'dart:convert';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../domain/cairo_time.dart';
import '../domain/readings.dart';
import '../domain/reminders.dart';
import 'firestore_readings_reader.dart';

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
/// (falling back to Firestore `readings/<date>` and then live `api.katameros.app`
/// on Hosting 404/410), and prunes days older than yesterday.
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
  final FirestoreReadingReader _firestoreReader;
  @visibleForTesting
  final Future<void> Function(SharedPreferences prefs, String key, String value)? cacheWriter;
  @visibleForTesting
  final void Function(String dateIso)? onCacheDecode;
  final Map<String, DayReadings> _memoryCache = {};

  ReadingsStore({
    http.Client? client,
    String? baseUrl,
    String? katamerosApiBase,
    FirestoreReadingReader? firestoreReader,
    this.cacheWriter,
    this.onCacheDecode,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _baseUrl = _trimSlash(baseUrl ?? AppConfig.dataOrigin),
        _katamerosApiBase = _trimSlash(katamerosApiBase ?? defaultKatamerosApiBase),
        _firestoreReader = firestoreReader ?? _defaultFirestoreReader;

  static Future<Map<String, dynamic>?> _defaultFirestoreReader(String dateIso) =>
      readFirestoreReadingDoc(dateIso, timeout: fetchTimeout);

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
      final map = _asJsonMap(data);
      if (map != null) return DayReadings.fromJson(map);
    } catch (_) {
      // Corrupt cache -> ignore
    }
    return null;
  }

  static Map<String, dynamic>? _asJsonMap(Object? data) {
    if (data is Map<String, dynamic>) return data;
    if (data is Map) return Map<String, dynamic>.from(data);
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

  Future<ReadingsLoaded> _storeAndReturn(
    SharedPreferences prefs,
    String dateIso,
    DayReadings readings,
    String rawPayload,
  ) async {
    _memoryCache[dateIso] = readings;
    await _persistCache(prefs, dateIso, rawPayload);
    return ReadingsLoaded(readings, fromCache: false);
  }

  Future<({DayReadings? readings, String? body, bool missing})> _fetchFromHosting(String dateIso) async {
    try {
      final url = Uri.parse('$_baseUrl/data/readings/$dateIso.json');
      final res = await _client.get(url, headers: const {'Accept': 'application/json'}).timeout(fetchTimeout);
      if (res.statusCode == 200) {
        final body = utf8.decode(res.bodyBytes);
        final map = _asJsonMap(jsonDecode(body));
        if (map != null) return (readings: DayReadings.fromJson(map), body: body, missing: false);
      } else if (res.statusCode == 404 || res.statusCode == 410) {
        return (readings: null, body: null, missing: true);
      }
    } catch (_) {
      // Offline, timeout, 5xx, or corrupt JSON -> do NOT stall on fallback tiers.
    }
    return (readings: null, body: null, missing: false);
  }

  Future<DayReadings?> _fetchFromFirestore(String dateIso) async {
    try {
      final doc = await _firestoreReader(dateIso).timeout(fetchTimeout);
      if (doc == null) return null;
      final readings = DayReadings.fromJson(doc);
      return readings.sections.isNotEmpty ? readings : null;
    } catch (_) {
      return null;
    }
  }

  Future<({DayReadings? readings, bool unavailable})> _fetchFromKatameros(String dateIso) async {
    try {
      final apiDate = formatKatamerosApiDate(dateIso);
      final url = Uri.parse('$_katamerosApiBase/$apiDate?languageId=3');
      final res = await _client.get(url, headers: const {'Accept': 'application/json'}).timeout(fetchTimeout);
      if (res.statusCode == 200) {
        final map = _asJsonMap(jsonDecode(utf8.decode(res.bodyBytes)));
        if (map != null) {
          final readings = DayReadings.fromKatamerosApi(map, dateIso);
          return readings.sections.isEmpty
              ? (readings: null, unavailable: true)
              : (readings: readings, unavailable: false);
        }
      } else if (res.statusCode == 400 || res.statusCode == 404 || res.statusCode == 410) {
        return (readings: null, unavailable: true);
      }
    } catch (_) {
      // Network error / timeout / non-JSON on Katameros fallback
    }
    return (readings: null, unavailable: false);
  }

  /// Fetches readings for [dateIso] (`YYYY-MM-DD`) and distinguishes not-available
  /// dates (`ReadingsNotAvailable`) from connectivity failures (`ReadingsNetworkError`).
  ///
  /// Tier 1: Hosting `/data/readings/<date>.json`.
  /// Tier 2 (only on Hosting 404/410): Firestore `readings/<date>`.
  /// Tier 3 (only on Hosting 404/410 + Firestore miss/error): live Katameros API
  /// with CORS-safelisted `Accept: application/json` header.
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

    final hosting = await _fetchFromHosting(dateIso);
    if (hosting.readings != null) {
      return _storeAndReturn(prefs, dateIso, hosting.readings!, hosting.body!);
    }

    var katamerosUnavailable = false;
    if (hosting.missing) {
      final fsReadings = await _fetchFromFirestore(dateIso);
      if (fsReadings != null) {
        return _storeAndReturn(prefs, dateIso, fsReadings, jsonEncode(fsReadings.toJson()));
      }
      final katameros = await _fetchFromKatameros(dateIso);
      if (katameros.readings != null) {
        return _storeAndReturn(prefs, dateIso, katameros.readings!, jsonEncode(katameros.readings!.toJson()));
      }
      katamerosUnavailable = katameros.unavailable;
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
