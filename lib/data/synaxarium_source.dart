import 'dart:async' show TimeoutException;
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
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

  Future<void> _saveRaw(SharedPreferences? prefs, String raw) async {
    try {
      await prefs?.setString(storeKey, raw);
    } catch (_) {}
  }

  void _reportFailure(Object error, StackTrace stack, String source) {
    if (_currentlyOffline || _isConnectivityError(error)) return;
    ErrorReporting.capture(error, stack, section: 'content:synaxarium', source: source);
  }

  Future<({SharedPreferences? prefs, SynaxariumData data})> _readCached() async {
    try {
      final prefs = await _prefs();
      final raw = prefs.getString(storeKey);
      return (prefs: prefs, data: raw == null ? SynaxariumData.empty : parse(raw));
    } catch (e) {
      debugPrint('today.json cache unavailable: $e');
      return (prefs: null, data: SynaxariumData.empty);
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

  Future<SynaxariumData> _mergeHosting(
    SharedPreferences? prefs,
    SynaxariumData cached,
    ({SynaxariumData data, String body}) hosting,
    DateTime anchorDate,
  ) async {
    final mergedDays = pruneDays({...cached.days, ...hosting.data.days}, anchorDate);
    final merged = SynaxariumData(
      days: mergedDays,
      fetchedAt: hosting.data.fetchedAt ?? cached.fetchedAt,
    );
    final payload = _hasSameDayKeys(mergedDays, hosting.data.days) ? hosting.body : jsonEncode(merged.toMap());
    await _saveRaw(prefs, payload);
    return merged;
  }

  /// The commemoration data covering [date] when possible.
  Future<SynaxariumData> load(DateTime date) async {
    final anchor = _pruningAnchor();
    final (:prefs, data: cached) = await _readCached();
    if (cached.dayOf(date) != null) {
      final prunedDays = pruneDays(cached.days, anchor);
      if (prunedDays.length == cached.days.length) return cached;
      final pruned = SynaxariumData(days: prunedDays, fetchedAt: cached.fetchedAt);
      await _saveRaw(prefs, jsonEncode(pruned.toMap()));
      return pruned;
    }
    if (_currentlyOffline) return cached;

    final hosting = await _fetchHosting();
    var base = cached;
    if (hosting.data != null) {
      base = await _mergeHosting(prefs, cached, (data: hosting.data!, body: hosting.body!), anchor);
      if (base.dayOf(date) != null) return base;
    }

    if (!allowFirestoreFallback) return base;

    final dateIso = isoDate(date);
    final fsDay = await _fetchFirestoreDay(dateIso);
    if (fsDay == null) return base;

    final fetchedAt = base.fetchedAt ?? DateTime.now().toUtc();
    final storedDays = pruneDays({...base.days, dateIso: fsDay}, anchor);
    final stored = SynaxariumData(days: storedDays, fetchedAt: fetchedAt);
    await _saveRaw(prefs, jsonEncode(stored.toMap()));
    if (storedDays.containsKey(dateIso)) return stored;
    return SynaxariumData(days: {...storedDays, dateIso: fsDay}, fetchedAt: fetchedAt);
  }

  /// Tolerant parse (malformed = empty).
  static SynaxariumData parse(String raw) {
    try {
      final v = jsonDecode(raw);
      return v is Map<String, dynamic> ? SynaxariumData.fromMap(v) : SynaxariumData.empty;
    } catch (_) {
      return SynaxariumData.empty;
    }
  }
}
