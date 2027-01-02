import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier, debugPrint, kIsWeb, visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../domain/cairo_time.dart';
import '../domain/readings.dart';
import '../domain/reminders.dart';
import 'error_reporting.dart';
import 'firestore_readings_reader.dart';

/// Outcome of [ReadingsStore.fetchReadings].
sealed class ReadingsFetchResult {
  const ReadingsFetchResult();
}

class ReadingsLoaded extends ReadingsFetchResult {
  final DayReadings readings;
  final bool fromCache;
  final bool persisted;
  const ReadingsLoaded(
    this.readings, {
    this.fromCache = false,
    this.persisted = true,
  });
}

class ReadingsNotAvailable extends ReadingsFetchResult {
  const ReadingsNotAvailable();
}

class ReadingsNetworkError extends ReadingsFetchResult {
  const ReadingsNetworkError();
}

sealed class _NetworkOutcome {
  const _NetworkOutcome();
}

final class _NetworkPublic extends _NetworkOutcome {
  final ReadingsFetchResult result;
  const _NetworkPublic(this.result);
}

final class _NetworkPersistedOnly extends _NetworkOutcome {
  final bool persisted;
  const _NetworkPersistedOnly({required this.persisted});
}

/// Manages fetching, caching, and pruning of Katameros daily readings.
///
/// Stores daily readings JSON under `church_portal_readings_<date>`.
/// Operates offline from the cache, fails fast when offline, fetches missing
/// days from static hosting (falling back to Firestore `readings/<date>` and
/// then live `api.katameros.app` on Hosting 404/410/5xx within a single
/// combined timeout), and prunes days older than yesterday.
class ReadingsStore {
  static const String prefix = 'church_portal_readings_';

  /// SharedPreferences key storing the last Cairo date (`YYYY-MM-DD`) on which
  /// foreground idle prefetch succeeded. Intentionally does not start with
  /// [prefix] so [fetchReadings] and [pruneOldReadings] ignore it.
  static const String lastForegroundPrefetchKey = 'church_portal_prefetch_readings_date';

  static const String defaultKatamerosApiBase = 'https://api.katameros.app/readings/gregorian';
  static const Duration fetchTimeout = Duration(seconds: 8);
  static const int defaultForegroundPrefetchDays = 7;
  static const int defaultPrefetchConcurrency = 4;
  static const int maxPrefetchConcurrency = 4;
  final http.Client _client;
  final bool _ownsClient;
  final String _baseUrl;
  final String _katamerosApiBase;
  final FirestoreReadingReader? _firestoreReader;
  @visibleForTesting
  final Future<Map<String, dynamic>?> Function(String dateIso, {Duration timeout})? firestoreTimedReader;
  @visibleForTesting
  final Stopwatch Function()? stopwatchFactory;
  final bool Function()? isOffline;
  final Future<void> Function()? yieldBetweenDays;
  @visibleForTesting
  final Future<void> Function(SharedPreferences prefs, String key, String value)? cacheWriter;
  @visibleForTesting
  final Future<SharedPreferences> Function()? prefsProvider;
  @visibleForTesting
  final void Function(String dateIso)? onCacheDecode;
  final Map<String, DayReadings> _memoryCache = {};
  final Map<String, String> _unpersistedRawPayloads = {};
  final Set<String> _unpersistedDates = {};
  final ValueNotifier<int> _cacheRevision = ValueNotifier<int>(0);
  int _revisionBatchDepth = 0;
  bool _revisionBatchDirty = false;
  Future<bool>? _activeForegroundPrefetch;

  /// Increments whenever readings are persisted to or pruned from local storage.
  ValueListenable<int> get cacheRevision => _cacheRevision;

  @visibleForTesting
  int get memoryCacheLength => _memoryCache.length;

  @visibleForTesting
  bool isInMemoryCache(String dateIso) => _memoryCache.containsKey(dateIso);

  @visibleForTesting
  int get unpersistedRawPayloadCount => _unpersistedRawPayloads.length;

  void _markCacheMutated() {
    if (_revisionBatchDepth > 0) {
      _revisionBatchDirty = true;
    } else {
      _cacheRevision.value++;
    }
  }

  Future<T> _runBatchedRevision<T>(Future<T> Function() action) async {
    _revisionBatchDepth++;
    try {
      return await action();
    } finally {
      _revisionBatchDepth--;
      if (_revisionBatchDepth == 0 && _revisionBatchDirty) {
        _revisionBatchDirty = false;
        _cacheRevision.value++;
      }
    }
  }

  ReadingsStore({
    http.Client? client,
    String? baseUrl,
    String? katamerosApiBase,
    FirestoreReadingReader? firestoreReader,
    this.firestoreTimedReader,
    this.stopwatchFactory,
    this.isOffline,
    this.yieldBetweenDays,
    this.cacheWriter,
    this.prefsProvider,
    this.onCacheDecode,
  })  : _client = client ?? http.Client(),
        _ownsClient = client == null,
        _baseUrl = _trimSlash(baseUrl ?? AppConfig.dataOrigin),
        _katamerosApiBase = _trimSlash(katamerosApiBase ?? defaultKatamerosApiBase),
        // ignore: prefer_initializing_formals
        _firestoreReader = firestoreReader;

  static const List<String> _connectivityErrorMarkers = [
    'socketexception',
    'failed host lookup',
    'network is unreachable',
    'connection refused',
    'connection reset',
    'failed to fetch',
    'xmlhttprequest',
    'unavailable',
    'offline',
  ];

  /// Returns `true` when [error] represents a transient connectivity/timeout failure.
  static bool isConnectivityError(Object error) {
    if (error is TimeoutException || error is http.ClientException) return true;
    if (error is FormatException) return false;
    final text = error.toString().toLowerCase();
    return _connectivityErrorMarkers.any(text.contains);
  }

  void _reportFailure(Object error, StackTrace stack, String source) {
    if (_currentlyOffline || isConnectivityError(error)) return;
    ErrorReporting.capture(error, stack, section: 'content:readings', source: source);
  }

  Future<Map<String, dynamic>?> _readFirestoreDoc(String dateIso, Duration timeout) {
    final timedReader = firestoreTimedReader;
    if (timedReader != null) return timedReader(dateIso, timeout: timeout);
    final customReader = _firestoreReader;
    if (customReader != null) return customReader(dateIso).timeout(timeout);
    return readFirestoreReadingDoc(dateIso, timeout: timeout);
  }

  static String _trimSlash(String url) => url.endsWith('/') ? url.substring(0, url.length - 1) : url;

  bool get _currentlyOffline => isOffline?.call() ?? false;

  /// Underlying HTTP client used by this store (closed by [close] when owned).
  http.Client get httpClient => _client;

  /// Closes the internally owned [http.Client] (no-op if an external client was injected).
  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  static Map<String, dynamic>? _asJsonMap(Object? decoded) {
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    return null;
  }

  DayReadings? _tryDecodeCached(String dateIso, String? cachedJson) {
    if (cachedJson == null || cachedJson.isEmpty) return null;
    onCacheDecode?.call(dateIso);
    try {
      final map = _asJsonMap(jsonDecode(cachedJson));
      return map == null ? null : DayReadings.fromJson(map);
    } catch (_) {
      // Corrupt cache -> ignore
    }
    return null;
  }

  Future<SharedPreferences?> _getPrefs() async {
    try {
      return await (prefsProvider?.call() ?? SharedPreferences.getInstance());
    } catch (e) {
      debugPrint('ReadingsStore SharedPreferences unavailable: $e');
      return null;
    }
  }

  bool _hasPersistedReading(SharedPreferences? prefs, String dateIso) {
    if (prefs == null || _unpersistedDates.contains(dateIso)) return false;
    final raw = prefs.get('$prefix$dateIso');
    return raw is String && raw.trim().isNotEmpty;
  }

  bool _allWindowDaysPersisted(SharedPreferences prefs, DateTime today, int days) {
    for (var i = 0; i < days; i++) {
      final dateIso = isoDate(CairoTime.at(today.year, today.month, today.day + i));
      if (!_hasPersistedReading(prefs, dateIso)) return false;
    }
    return true;
  }

  /// Returns `true` when [dateIso] (`YYYY-MM-DD`) is already present in memory
  /// or as a non-empty entry in local storage, without decoding JSON or
  /// constructing [DayReadings].
  Future<bool> hasFreshCachedReadings(
    String dateIso, {
    SharedPreferences? prefs,
  }) async {
    if (_memoryCache.containsKey(dateIso) || _unpersistedRawPayloads.containsKey(dateIso)) {
      return true;
    }
    final sp = prefs ?? await _getPrefs();
    if (sp == null) return false;
    return _hasPersistedReading(sp, dateIso);
  }

  /// Counts how many Cairo days in `[today, today + days - 1]` (default 7)
  /// have non-empty readings persisted in local storage, without decoding JSON.
  Future<int> countCachedWindowDays({
    DateTime? todayCairo,
    int days = defaultForegroundPrefetchDays,
    SharedPreferences? prefs,
  }) async {
    CairoTime.ensureInitialized();
    final base = todayCairo == null ? CairoTime.now() : CairoTime.fromInstant(todayCairo);
    final today = CairoTime.startOfDay(base);
    final sp = prefs ?? await _getPrefs();
    if (sp == null) return 0;
    var count = 0;
    for (var i = 0; i < days; i++) {
      final dateIso = isoDate(CairoTime.at(today.year, today.month, today.day + i));
      if (_hasPersistedReading(sp, dateIso)) {
        count++;
      }
    }
    return count;
  }

  Future<bool> _persistCache(SharedPreferences? prefs, String dateIso, String payload) async {
    if (prefs == null) {
      _unpersistedDates.add(dateIso);
      return false;
    }
    try {
      final key = '$prefix$dateIso';
      final writer = cacheWriter;
      final bool ok;
      if (writer != null) {
        await writer(prefs, key, payload);
        ok = true;
      } else {
        ok = await prefs.setString(key, payload);
      }
      if (ok) {
        _unpersistedDates.remove(dateIso);
        _unpersistedRawPayloads.remove(dateIso);
        _markCacheMutated();
      } else {
        _unpersistedDates.add(dateIso);
      }
      return ok;
    } catch (_) {
      _unpersistedDates.add(dateIso);
      // Cache persistence is best-effort for interactive callers; signal false
      // so foreground prefetch avoids stamping the daily throttle key.
      return false;
    }
  }

  static bool _looksLikeJsonObject(String raw) {
    final trimmed = raw.trim();
    return trimmed.length >= 2 && trimmed.startsWith('{') && trimmed.endsWith('}');
  }

  Future<_NetworkOutcome> _persistRawOnly(
    SharedPreferences? prefs,
    String dateIso,
    String rawPayload, {
    Future<void> Function()? beforePersist,
  }) async {
    _unpersistedDates.add(dateIso);
    if (beforePersist != null) {
      await beforePersist();
    }
    final persisted = await _persistCache(prefs, dateIso, rawPayload);
    if (!persisted) {
      _unpersistedRawPayloads[dateIso] = rawPayload;
    }
    return _NetworkPersistedOnly(persisted: persisted);
  }

  Future<_NetworkOutcome> _storeAndReturn(
    SharedPreferences? prefs,
    String dateIso,
    DayReadings readings,
    String rawPayload, {
    Future<void> Function()? beforePersist,
    bool hydrateMemory = true,
  }) async {
    if (!hydrateMemory) {
      return _persistRawOnly(prefs, dateIso, rawPayload, beforePersist: beforePersist);
    }
    _memoryCache[dateIso] = readings;
    _unpersistedRawPayloads.remove(dateIso);
    _unpersistedDates.add(dateIso);
    if (beforePersist != null) {
      await beforePersist();
    }
    final persisted = await _persistCache(prefs, dateIso, rawPayload);
    return _NetworkPublic(ReadingsLoaded(readings, fromCache: false, persisted: persisted));
  }

  static bool _shouldFallbackFromHosting(int statusCode) {
    if (statusCode == 404 || statusCode == 410) return true;
    return statusCode >= 500 && statusCode <= 599;
  }

  Future<_NetworkOutcome?> _fetchHostingTier(
    String dateIso,
    SharedPreferences? prefs,
    bool Function() isTimedOut,
    Duration Function() remainingBudget, {
    Future<void> Function()? beforePersist,
    bool hydrateMemory = true,
  }) async {
    final remaining = remainingBudget();
    if (remaining <= Duration.zero || isTimedOut()) return const _NetworkPublic(ReadingsNetworkError());
    try {
      final url = Uri.parse('$_baseUrl/data/readings/$dateIso.json');
      final res = await _client.get(url, headers: const {'Accept': 'application/json'}).timeout(remaining);
      if (isTimedOut()) return const _NetworkPublic(ReadingsNetworkError());
      if (res.statusCode == 200) {
        final body = utf8.decode(res.bodyBytes);
        if (!hydrateMemory) {
          if (_looksLikeJsonObject(body)) {
            return await _persistRawOnly(prefs, dateIso, body, beforePersist: beforePersist);
          }
          _reportFailure(const FormatException('Readings hosting JSON is not a map'), StackTrace.current, 'hosting');
        } else {
          final map = _asJsonMap(jsonDecode(body));
          if (map != null) {
            return await _storeAndReturn(
              prefs,
              dateIso,
              DayReadings.fromJson(map),
              body,
              beforePersist: beforePersist,
              hydrateMemory: true,
            );
          }
          _reportFailure(const FormatException('Readings hosting JSON is not a map'), StackTrace.current, 'hosting');
        }
      } else if (res.statusCode == 404 || res.statusCode == 410) {
        return null; // Expected fallback to Firestore / Katameros.
      } else {
        _reportFailure(StateError('Readings hosting HTTP ${res.statusCode}'), StackTrace.current, 'hosting');
        if (_shouldFallbackFromHosting(res.statusCode)) return null;
      }
    } on FormatException catch (_, st) {
      _reportFailure(const FormatException('Readings hosting response parse error'), st, 'hosting');
    } catch (e, st) {
      _reportFailure(e, st, 'hosting');
      // Offline, timeout, client exception, or corrupt JSON -> do NOT stall on fallback tiers.
    }
    return const _NetworkPublic(ReadingsNetworkError());
  }

  Future<_NetworkOutcome?> _fetchFirestoreTier(
    String dateIso,
    SharedPreferences? prefs,
    bool Function() isTimedOut,
    Duration Function() remainingBudget, {
    Future<void> Function()? beforePersist,
    bool hydrateMemory = true,
  }) async {
    final remaining = remainingBudget();
    if (remaining <= Duration.zero || isTimedOut()) return const _NetworkPublic(ReadingsNetworkError());
    try {
      final doc = await _readFirestoreDoc(dateIso, remaining);
      if (isTimedOut()) return const _NetworkPublic(ReadingsNetworkError());
      if (doc == null) return null;
      final readings = DayReadings.fromJson(doc);
      if (readings.sections.isEmpty) return null;
      return await _storeAndReturn(
        prefs,
        dateIso,
        readings,
        jsonEncode(readings.toJson()),
        beforePersist: beforePersist,
        hydrateMemory: hydrateMemory,
      );
    } catch (e, st) {
      _reportFailure(e, st, 'firestore');
      return null;
    }
  }

  Future<_NetworkOutcome> _fetchKatamerosTier(
    String dateIso,
    SharedPreferences? prefs,
    bool Function() isTimedOut,
    Duration Function() remainingBudget, {
    Future<void> Function()? beforePersist,
    bool hydrateMemory = true,
  }) async {
    final remaining = remainingBudget();
    if (remaining <= Duration.zero || isTimedOut()) return const _NetworkPublic(ReadingsNetworkError());
    try {
      final apiDate = formatKatamerosApiDate(dateIso);
      final url = Uri.parse('$_katamerosApiBase/$apiDate?languageId=3');
      final res = await _client.get(url, headers: const {'Accept': 'application/json'}).timeout(remaining);
      if (isTimedOut()) return const _NetworkPublic(ReadingsNetworkError());
      if (res.statusCode == 200) {
        final map = _asJsonMap(jsonDecode(utf8.decode(res.bodyBytes)));
        if (map != null) {
          final readings = DayReadings.fromKatamerosApi(map, dateIso);
          if (readings.sections.isEmpty) return const _NetworkPublic(ReadingsNotAvailable());
          return await _storeAndReturn(
            prefs,
            dateIso,
            readings,
            jsonEncode(readings.toJson()),
            beforePersist: beforePersist,
            hydrateMemory: hydrateMemory,
          );
        }
        _reportFailure(const FormatException('Readings katameros JSON is not a map'), StackTrace.current, 'katameros');
      } else if (res.statusCode == 400 || res.statusCode == 404 || res.statusCode == 410) {
        return const _NetworkPublic(ReadingsNotAvailable());
      } else {
        _reportFailure(StateError('Readings katameros HTTP ${res.statusCode}'), StackTrace.current, 'katameros');
      }
    } on FormatException catch (_, st) {
      _reportFailure(const FormatException('Readings katameros response parse error'), st, 'katameros');
    } catch (e, st) {
      _reportFailure(e, st, 'katameros');
      // Network error / timeout / non-JSON on Katameros fallback
    }
    return const _NetworkPublic(ReadingsNetworkError());
  }

  Future<_NetworkOutcome> _fetchFromNetwork(
    String dateIso,
    SharedPreferences? prefs, {
    Future<void> Function()? beforePersist,
    bool hydrateMemory = true,
  }) async {
    try {
      final stopwatch = (stopwatchFactory?.call() ?? Stopwatch())..start();
      var timedOut = false;
      bool isTimedOut() => timedOut;
      Duration remainingBudget() {
        if (timedOut) return Duration.zero;
        final remaining = fetchTimeout - stopwatch.elapsed;
        return remaining > Duration.zero ? remaining : Duration.zero;
      }

      return await _runNetworkTiers(
        dateIso,
        prefs,
        isTimedOut,
        remainingBudget,
        beforePersist: beforePersist,
        hydrateMemory: hydrateMemory,
      ).timeout(
        fetchTimeout,
        onTimeout: () {
          timedOut = true;
          return const _NetworkPublic(ReadingsNetworkError());
        },
      );
    } catch (e, st) {
      _reportFailure(e, st, 'network');
      return const _NetworkPublic(ReadingsNetworkError());
    }
  }

  Future<_NetworkOutcome> _runNetworkTiers(
    String dateIso,
    SharedPreferences? prefs,
    bool Function() isTimedOut,
    Duration Function() remainingBudget, {
    Future<void> Function()? beforePersist,
    bool hydrateMemory = true,
  }) async {
    final hostingResult = await _fetchHostingTier(
      dateIso,
      prefs,
      isTimedOut,
      remainingBudget,
      beforePersist: beforePersist,
      hydrateMemory: hydrateMemory,
    );
    if (hostingResult != null) return hostingResult;
    if (isTimedOut() || remainingBudget() <= Duration.zero) return const _NetworkPublic(ReadingsNetworkError());
    final firestoreResult = await _fetchFirestoreTier(
      dateIso,
      prefs,
      isTimedOut,
      remainingBudget,
      beforePersist: beforePersist,
      hydrateMemory: hydrateMemory,
    );
    if (firestoreResult != null) return firestoreResult;
    if (isTimedOut() || remainingBudget() <= Duration.zero) return const _NetworkPublic(ReadingsNetworkError());
    return _fetchKatamerosTier(
      dateIso,
      prefs,
      isTimedOut,
      remainingBudget,
      beforePersist: beforePersist,
      hydrateMemory: hydrateMemory,
    );
  }

  /// Fetches readings for [dateIso] (`YYYY-MM-DD`) and distinguishes not-available
  /// dates (`ReadingsNotAvailable`) from connectivity failures (`ReadingsNetworkError`).
  ///
  /// Tier 1: Hosting `/data/readings/<date>.json`.
  /// Tier 2 (only on Hosting 404/410/5xx): Firestore `readings/<date>`.
  /// Tier 3 (only on Hosting 404/410/5xx + Firestore miss/error): live Katameros API
  /// with CORS-safelisted `Accept: application/json` header. All tiers share a
  /// single [fetchTimeout] combined deadline.
  Future<ReadingsFetchResult> fetchReadings(
    String dateIso, {
    bool forceFetch = false,
  }) async {
    if (!forceFetch && _memoryCache.containsKey(dateIso)) {
      return ReadingsLoaded(
        _memoryCache[dateIso]!,
        fromCache: true,
        persisted: !_unpersistedDates.contains(dateIso),
      );
    }

    if (!forceFetch && _unpersistedRawPayloads.containsKey(dateIso)) {
      final rawUnpersisted = _unpersistedRawPayloads.remove(dateIso);
      final decoded = _tryDecodeCached(dateIso, rawUnpersisted);
      if (decoded != null) {
        _memoryCache[dateIso] = decoded;
        return ReadingsLoaded(decoded, fromCache: true, persisted: false);
      }
    }

    final prefs = await _getPrefs();
    final rawCached = prefs?.get('$prefix$dateIso');
    final cached = _tryDecodeCached(dateIso, rawCached is String ? rawCached : null);
    final isPersisted = !_unpersistedDates.contains(dateIso);
    if (!forceFetch && cached != null) {
      _memoryCache[dateIso] = cached;
      return ReadingsLoaded(cached, fromCache: true, persisted: isPersisted);
    }

    if (_currentlyOffline) {
      if (cached != null) {
        _memoryCache[dateIso] = cached;
        return ReadingsLoaded(cached, fromCache: true, persisted: isPersisted);
      }
      return const ReadingsNetworkError();
    }

    final networkOutcome = await _fetchFromNetwork(dateIso, prefs, hydrateMemory: true);
    final networkResult =
        networkOutcome is _NetworkPublic ? networkOutcome.result : const ReadingsNetworkError();
    if (networkResult is ReadingsLoaded) return networkResult;

    if (cached != null) {
      _memoryCache[dateIso] = cached;
      return ReadingsLoaded(cached, fromCache: true, persisted: isPersisted);
    }

    return networkResult;
  }

  /// Prunes cached days older than [yesterdayIso] (YYYY-MM-DD).
  Future<int> pruneOldReadings(String yesterdayIso) async {
    _unpersistedRawPayloads.removeWhere((date, _) => date.compareTo(yesterdayIso) < 0);
    final prefs = await _getPrefs();
    if (prefs == null) return 0;
    var removed = 0;
    final keys = prefs.getKeys().where((k) => k.startsWith(prefix)).toList();
    for (final key in keys) {
      final date = key.substring(prefix.length);
      if (date.compareTo(yesterdayIso) < 0) {
        await prefs.remove(key);
        _memoryCache.remove(date);
        _unpersistedRawPayloads.remove(date);
        _unpersistedDates.remove(date);
        removed++;
      }
    }
    if (removed > 0) {
      _markCacheMutated();
    }
    return removed;
  }

  Future<List<String>> _collectMissingPrefetchDates(
    DateTime today, {
    required int days,
    required int startOffset,
    required SharedPreferences prefs,
    bool requirePersisted = false,
  }) async {
    final missingDates = <String>[];
    for (var i = startOffset; i < startOffset + days; i++) {
      final target = CairoTime.at(today.year, today.month, today.day + i);
      final dateIso = isoDate(target);
      final cached = requirePersisted
          ? _hasPersistedReading(prefs, dateIso)
          : await hasFreshCachedReadings(dateIso, prefs: prefs);
      if (!cached) {
        missingDates.add(dateIso);
      }
    }
    return missingDates;
  }

  Future<({bool ok, bool networkError})> _prefetchSingleDate(
    String dateIso, {
    SharedPreferences? prefs,
    bool verifyPersisted = false,
    Future<void> Function()? beforePersist,
  }) async {
    if (verifyPersisted && prefs != null) {
      final rawUnpersisted = _unpersistedRawPayloads[dateIso];
      if (rawUnpersisted != null) {
        if (beforePersist != null) await beforePersist();
        final persisted = await _persistCache(prefs, dateIso, rawUnpersisted);
        return (ok: persisted, networkError: false);
      }
      final mem = _memoryCache[dateIso];
      if (mem != null) {
        if (beforePersist != null) await beforePersist();
        final persisted = await _persistCache(prefs, dateIso, jsonEncode(mem.toJson()));
        return (ok: persisted, networkError: false);
      }
      if (_currentlyOffline) return (ok: false, networkError: true);
      final outcome = await _fetchFromNetwork(
        dateIso,
        prefs,
        beforePersist: beforePersist,
        hydrateMemory: false,
      );
      return switch (outcome) {
        _NetworkPersistedOnly(:final persisted) => (ok: persisted, networkError: false),
        _NetworkPublic(result: ReadingsNetworkError()) => (ok: false, networkError: true),
        _NetworkPublic(result: ReadingsLoaded(:final persisted)) => (ok: persisted, networkError: false),
        _NetworkPublic() => (ok: false, networkError: false),
      };
    }
    if (_currentlyOffline) return (ok: false, networkError: true);
    final outcome = await _fetchFromNetwork(
      dateIso,
      prefs,
      beforePersist: beforePersist,
      hydrateMemory: false,
    );
    final isNetErr = outcome is _NetworkPublic && outcome.result is ReadingsNetworkError;
    return (ok: !isNetErr, networkError: isNetErr);
  }

  Future<bool> _prefetchDatesInPool(
    List<String> dates,
    int maxConcurrency, {
    bool abortOnNetworkError = false,
    bool verifyPersisted = false,
    SharedPreferences? prefs,
    Future<void> Function()? beforePersist,
    Future<void> Function()? yieldBetweenItems,
  }) async {
    if (dates.isEmpty) return true;
    final concurrency = maxConcurrency.clamp(1, maxPrefetchConcurrency);
    final workerCount = concurrency < dates.length ? concurrency : dates.length;
    var nextIndex = 0;
    var aborted = false;
    var allPersisted = true;
    Future<void> runWorker() async {
      while (nextIndex < dates.length) {
        if (abortOnNetworkError && (aborted || _currentlyOffline)) {
          aborted = true;
          return;
        }
        final current = nextIndex++;
        final dateIso = dates[current];
        final outcome = await _prefetchSingleDate(
          dateIso,
          prefs: prefs,
          verifyPersisted: verifyPersisted,
          beforePersist: beforePersist,
        );
        if (abortOnNetworkError && outcome.networkError) {
          aborted = true;
          return;
        }
        if (verifyPersisted && !outcome.ok) {
          allPersisted = false;
        }
        if (yieldBetweenItems != null && nextIndex < dates.length) {
          await yieldBetweenItems();
        }
      }
    }

    await Future.wait(List.generate(workerCount, (_) => runWorker()));
    return !aborted && allPersisted;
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
    final prefs = await _getPrefs();
    if (prefs == null) return;
    await _runBatchedRevision(() async {
      final missingDates = await _collectMissingPrefetchDates(
        today,
        days: days,
        startOffset: startOffset,
        prefs: prefs,
      );
      await _prefetchDatesInPool(missingDates, maxConcurrency, prefs: prefs);
      final yesterday = CairoTime.at(today.year, today.month, today.day - 1);
      await pruneOldReadings(isoDate(yesterday));
    });
  }

  /// Runs a bounded foreground prefetch of [days] Cairo days (default 7:
  /// today through `+6` days) when online and not already completed for
  /// today's Cairo date. Prunes cached entries older than yesterday in Cairo
  /// time before persisting new prefetched days, and stamps
  /// [lastForegroundPrefetchKey] only when every missing day in the window is
  /// verified as persisted to local storage.
  Future<bool> prefetchForegroundWindow({
    DateTime? todayCairo,
    int days = defaultForegroundPrefetchDays,
  }) {
    final inFlight = _activeForegroundPrefetch;
    if (inFlight != null) return inFlight;
    final run = _runForegroundWindow(todayCairo: todayCairo, days: days);
    _activeForegroundPrefetch = run;
    return run.whenComplete(() {
      if (identical(_activeForegroundPrefetch, run)) {
        _activeForegroundPrefetch = null;
      }
    });
  }

  Future<bool> _runForegroundWindow({
    DateTime? todayCairo,
    required int days,
  }) async {
    if (_currentlyOffline) return false;
    CairoTime.ensureInitialized();
    final base = todayCairo == null ? CairoTime.now() : CairoTime.fromInstant(todayCairo);
    final today = CairoTime.startOfDay(base);
    final todayIso = isoDate(today);
    final yesterdayIso = isoDate(CairoTime.at(today.year, today.month, today.day - 1));

    final prefs = await _getPrefs();
    if (prefs == null) return false;
    if (prefs.getString(lastForegroundPrefetchKey) == todayIso) return false;

    return _runBatchedRevision(() async {
      final missingDates = await _collectMissingPrefetchDates(
        today,
        days: days,
        startOffset: 0,
        prefs: prefs,
        requirePersisted: true,
      );
      Future<void>? pruneFuture;
      Future<void> ensurePrunedBeforePersist() =>
          pruneFuture ??= pruneOldReadings(yesterdayIso).then((_) {});

      if (missingDates.isNotEmpty) {
        if (_currentlyOffline) return false;
        final yieldFn = yieldBetweenDays ??
            (kIsWeb ? () => Future<void>.delayed(const Duration(milliseconds: 50)) : null);
        final ok = await _prefetchDatesInPool(
          missingDates,
          yieldFn != null ? 1 : defaultPrefetchConcurrency,
          abortOnNetworkError: true,
          verifyPersisted: true,
          prefs: prefs,
          beforePersist: ensurePrunedBeforePersist,
          yieldBetweenItems: yieldFn,
        );
        if (!ok || _currentlyOffline) return false;
      } else {
        await ensurePrunedBeforePersist();
      }

      if (!_allWindowDaysPersisted(prefs, today, days)) return false;

      try {
        await prefs.setString(lastForegroundPrefetchKey, todayIso);
      } catch (_) {
        // Best-effort throttle stamp; never fail after verified persistence.
      }
      return true;
    });
  }
}
