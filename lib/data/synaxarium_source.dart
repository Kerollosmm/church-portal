import 'dart:async' show Completer, TimeoutException;
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import '../domain/admin_serialization.dart';
import '../domain/cairo_time.dart';
import '../domain/reminders.dart' show isoDate;
import '../domain/today.dart';
import 'error_reporting.dart';
import 'firestore_readings_reader.dart';

const _connectivityErrorMarkers = <String>[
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

bool _isConnectivityError(Object error) {
  if (error is TimeoutException || error is http.ClientException) return true;
  final text = error.toString().toLowerCase();
  return _connectivityErrorMarkers.any(text.contains);
}

bool _hasSameDayKeys(Map<String, SynaxariumDay> a, Map<String, SynaxariumDay> b) =>
    a.length == b.length && a.keys.every(b.containsKey);

/// Loads `/data/today.json` (ADR-040) with a Firestore `readings/<date>`
/// fallback (ADR-166) when the Hosting snapshot lacks the requested date.
/// Cost per visitor: zero Firestore reads while Hosting is fresh; at most ONE
/// Firestore read per uncached stale day — merged results are kept on the device
/// (`shared_preferences`), expired days older than yesterday are pruned
/// (ADR-203), and re-fetches run only when the stored copy lacks the needed
/// date and the device is online. Any failure returns the stored copy or
/// [SynaxariumData.empty].
class SynaxariumSource {
  SynaxariumSource({
    http.Client? client,
    Future<SharedPreferences> Function()? prefs,
    FirestoreReadingReader? firestoreReader,
    this.allowFirestoreFallback = true,
    this.isOffline,
    DateTime Function()? now,
  })  : _client = client, // ignore: prefer_initializing_formals
        _prefs = prefs ?? SharedPreferences.getInstance,
        _firestoreReader = firestoreReader ?? readFirestoreReadingDoc,
        _now = now ?? CairoTime.now;

  final http.Client? _client;
  final Future<SharedPreferences> Function() _prefs;
  final FirestoreReadingReader _firestoreReader;
  final bool allowFirestoreFallback;
  final bool Function()? isOffline;
  final DateTime Function() _now;

  static const storeKey = 'today.json';
  static const int retentionPastDays = 1;

  /// The live site (Android has no relative origin).
  static const liveUrl = '${AppConfig.siteOrigin}/data/today.json';

  static Uri get url => kIsWeb
      ? Uri.base.resolve('/data/today.json')
      : Uri.parse(AppConfig.dataOrigin).resolve('/data/today.json');

  bool get _currentlyOffline => isOffline?.call() ?? false;

  DateTime _pruningAnchor() => CairoTime.calendarDate(_now());

  static String _cutoffIso(DateTime anchorDate) => isoDate(
        DateTime.utc(anchorDate.year, anchorDate.month, anchorDate.day)
            .subtract(const Duration(days: retentionPastDays)),
      );

  /// Removes cached days strictly older than yesterday relative to [anchorDate].
  static Map<String, SynaxariumDay> pruneDays(Map<String, SynaxariumDay> days, DateTime anchorDate) {
    final cutoff = _cutoffIso(anchorDate);
    return {
      for (final e in days.entries)
        if (e.key.compareTo(cutoff) >= 0) e.key: e.value,
    };
  }

  static Future<void> _writeQueue = Future<void>.value();
  static int _storageRevision = 0;
  static String? _cachedRaw;
  static SynaxariumData? _cachedParsed;

  /// Optional test hook invoked whenever [parse] decodes raw JSON.
  @visibleForTesting
  static void Function()? onParseForTest;

  /// Resets the static in-memory parsed cache and revision counter between tests.
  @visibleForTesting
  static void resetCacheForTest() {
    _storageRevision = 0;
    _cachedRaw = null;
    _cachedParsed = null;
    onParseForTest = null;
  }

  /// Shared entry point used by `synaxarium_fetch_web.dart` and
  /// `synaxarium_fetch_stub.dart`, reusing the static parsed cache and storage
  /// revision tracker across callers while preserving each caller's lifecycle.
  static Future<SynaxariumData> loadShared({
    required DateTime date,
    required bool allowFirestoreFallback,
    required bool Function() isOffline,
    required DateTime Function() now,
  }) =>
      SynaxariumSource(
        allowFirestoreFallback: allowFirestoreFallback,
        isOffline: isOffline,
        now: now,
      ).load(date);

  final Map<String, Future<SynaxariumData>> _inFlightLoads = {};

  static SynaxariumData _parseCached(String raw) {
    if (_cachedRaw == raw && _cachedParsed != null) {
      return _cachedParsed!;
    }
    final parsed = parse(raw);
    _cachedRaw = raw;
    _cachedParsed = parsed;
    return parsed;
  }

  static Future<T> _serializedWrite<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _writeQueue = _writeQueue.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<void> _saveRaw(SharedPreferences? prefs, String raw, {SynaxariumData? parsed}) async {
    try {
      if (prefs == null) return;
      await prefs.setString(storeKey, raw);
      _storageRevision++;
      if (parsed != null) {
        _cachedRaw = raw;
        _cachedParsed = parsed;
      } else if (_cachedRaw != raw) {
        _cachedRaw = null;
        _cachedParsed = null;
      }
    } catch (_) {}
  }

  SynaxariumData _readCurrentOrReuse(
    SharedPreferences? prefs,
    SynaxariumData baseData,
    String? baseRaw,
    int baseRevision,
  ) {
    if (prefs == null) return baseData;
    try {
      final currentRaw = prefs.getString(storeKey);
      if (_storageRevision == baseRevision && currentRaw == baseRaw) {
        return baseData;
      }
      return currentRaw == null ? SynaxariumData.empty : _parseCached(currentRaw);
    } catch (_) {
      return baseData;
    }
  }

  void _reportFailure(Object error, StackTrace stack, String source) {
    if (_currentlyOffline || _isConnectivityError(error)) return;
    ErrorReporting.capture(error, stack, section: 'content:synaxarium', source: source);
  }

  Future<({SharedPreferences? prefs, SynaxariumData data, String? raw, int revision})> _readCached() async {
    try {
      final prefs = await _prefs();
      final revision = _storageRevision;
      final raw = prefs.getString(storeKey);
      return (
        prefs: prefs,
        data: raw == null ? SynaxariumData.empty : _parseCached(raw),
        raw: raw,
        revision: revision,
      );
    } catch (e) {
      debugPrint('today.json cache unavailable: $e');
      return (prefs: null, data: SynaxariumData.empty, raw: null, revision: _storageRevision);
    }
  }

  Future<({SynaxariumData? data, String? body})> _fetchHosting() async {
    try {
      final client = _client ?? http.Client();
      try {
        final res = await client.get(url).timeout(const Duration(seconds: 10));
        if (res.statusCode != 200) {
          _reportFailure(StateError('today.json HTTP ${res.statusCode}'), StackTrace.current, 'hosting');
          return (data: null, body: null);
        }
        final body = utf8.decode(res.bodyBytes);
        final fresh = parse(body);
        if (fresh.days.isEmpty) {
          _reportFailure(const FormatException('today.json empty or malformed'), StackTrace.current, 'hosting');
          return (data: null, body: null);
        }
        return (data: fresh, body: body);
      } finally {
        if (_client == null) client.close();
      }
    } catch (e, st) {
      debugPrint('today.json fetch failed: $e');
      _reportFailure(e, st, 'hosting');
      return (data: null, body: null);
    }
  }

  Future<SynaxariumDay?> _fetchFirestoreDay(String dateIso) async {
    try {
      final doc = await _firestoreReader(dateIso);
      return doc == null ? null : SynaxariumDay.fromReadingDoc(doc);
    } catch (e, st) {
      debugPrint('readings/$dateIso fallback failed: $e');
      _reportFailure(e, st, 'firestore');
      return null;
    }
  }

  Future<({SynaxariumData data, String? raw, int revision})> _mergeHosting(
    SharedPreferences? prefs,
    SynaxariumData baseCached,
    String? baseRaw,
    int baseRevision,
    ({SynaxariumData data, String body}) hosting,
    DateTime anchorDate,
    String requestedIso,
  ) =>
      _serializedWrite(() async {
        final current = _readCurrentOrReuse(prefs, baseCached, baseRaw, baseRevision);
        final unprunedDays = {...current.days, ...hosting.data.days};
        final mergedDays = pruneDays(unprunedDays, anchorDate);
        final fetchedAt = hosting.data.fetchedAt ?? current.fetchedAt;
        final stored = SynaxariumData(
          days: mergedDays,
          fetchedAt: fetchedAt,
        );
        final payload = _hasSameDayKeys(mergedDays, hosting.data.days) ? hosting.body : jsonEncode(stored.toMap());
        await _saveRaw(prefs, payload, parsed: stored);
        final postRevision = _storageRevision;
        final requestedDay = unprunedDays[requestedIso];
        if (requestedDay != null && !mergedDays.containsKey(requestedIso)) {
          return (
            data: SynaxariumData(days: {...mergedDays, requestedIso: requestedDay}, fetchedAt: fetchedAt),
            raw: payload,
            revision: postRevision,
          );
        }
        return (data: stored, raw: payload, revision: postRevision);
      });

  /// The commemoration data covering [date] when possible.
  Future<SynaxariumData> load(DateTime date) {
    final dateIso = isoDate(date);
    final key = '$dateIso|$allowFirestoreFallback|$_currentlyOffline';
    final existing = _inFlightLoads[key];
    if (existing != null) return existing;
    final future = _loadUncoalesced(date, dateIso);
    _inFlightLoads[key] = future;
    return future.whenComplete(() {
      if (identical(_inFlightLoads[key], future)) {
        _inFlightLoads.remove(key);
      }
    });
  }

  Future<SynaxariumData> _loadUncoalesced(DateTime date, String dateIso) async {
    final anchor = _pruningAnchor();
    final (:prefs, data: cached, raw: readRaw, revision: readRevision) = await _readCached();
    final cachedDay = cached.dayOf(date);
    if (cachedDay != null) {
      if (pruneDays(cached.days, anchor).length == cached.days.length) return cached;
      return _serializedWrite(() async {
        final current = _readCurrentOrReuse(prefs, cached, readRaw, readRevision);
        final prunedDays = pruneDays(current.days, anchor);
        final fetchedAt = current.fetchedAt ?? cached.fetchedAt;
        final pruned = SynaxariumData(days: prunedDays, fetchedAt: fetchedAt);
        if (prunedDays.length != current.days.length) {
          await _saveRaw(prefs, jsonEncode(pruned.toMap()), parsed: pruned);
        }
        if (prunedDays.containsKey(dateIso)) return pruned;
        return SynaxariumData(days: {...prunedDays, dateIso: cachedDay}, fetchedAt: fetchedAt);
      });
    }
    if (_currentlyOffline) return cached;

    final hosting = await _fetchHosting();
    var base = cached;
    var baseRaw = readRaw;
    var baseRevision = readRevision;
    if (hosting.data != null) {
      final merged = await _mergeHosting(
        prefs,
        cached,
        readRaw,
        readRevision,
        (data: hosting.data!, body: hosting.body!),
        anchor,
        dateIso,
      );
      base = merged.data;
      baseRaw = merged.raw;
      baseRevision = merged.revision;
      if (base.dayOf(date) != null) return base;
    }

    if (!allowFirestoreFallback) return base;

    final fsDay = await _fetchFirestoreDay(dateIso);
    if (fsDay == null) return base;

    return _serializedWrite(() async {
      final current = _readCurrentOrReuse(prefs, base, baseRaw, baseRevision);
      final fetchedAt = current.fetchedAt ?? base.fetchedAt ?? DateTime.now().toUtc();
      final storedDays = pruneDays({...base.days, dateIso: fsDay, ...current.days}, anchor);
      final stored = SynaxariumData(days: storedDays, fetchedAt: fetchedAt);
      await _saveRaw(prefs, jsonEncode(stored.toMap()), parsed: stored);
      if (storedDays.containsKey(dateIso)) return stored;
      return SynaxariumData(days: {...storedDays, dateIso: fsDay}, fetchedAt: fetchedAt);
    });
  }

  /// Tolerant parse (malformed = empty).
  static SynaxariumData parse(String raw) {
    onParseForTest?.call();
    try {
      final v = jsonDecode(raw);
      return v is Map<String, dynamic> ? SynaxariumData.fromMap(v) : SynaxariumData.empty;
    } catch (_) {
      return SynaxariumData.empty;
    }
  }
}
