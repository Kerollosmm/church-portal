import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import '../domain/reminders.dart' show isoDate;
import '../domain/today.dart';
import 'firestore_readings_reader.dart';

/// Loads `/data/today.json` (ADR-040) with a Firestore `readings/<date>`
/// fallback (ADR-166) when the Hosting snapshot lacks the requested date.
/// Cost per visitor: zero Firestore reads while Hosting is fresh; at most ONE
/// Firestore read per uncached stale day — merged results are kept on the device
/// (`shared_preferences`) and re-fetched only when the stored copy lacks the
/// needed date. Any failure returns the stored copy or [SynaxariumData.empty].
class SynaxariumSource {
  SynaxariumSource({
    http.Client? client,
    Future<SharedPreferences> Function()? prefs,
    FirestoreReadingReader? firestoreReader,
  })  : _client = client, // ignore: prefer_initializing_formals
        _prefs = prefs ?? SharedPreferences.getInstance,
        _firestoreReader = firestoreReader ?? readFirestoreReadingDoc;

  final http.Client? _client;
  final Future<SharedPreferences> Function() _prefs;
  final FirestoreReadingReader _firestoreReader;

  static const storeKey = 'today.json';

  /// The live site (Android has no relative origin).
  static const liveUrl = 'https://maximos-domadios-church.web.app/data/today.json';

  static Uri get url =>
      kIsWeb ? Uri.base.resolve('/data/today.json') : Uri.parse('${AppConfig.siteOriginDefine}/data/today.json');

  Future<void> _saveRaw(SharedPreferences? prefs, String raw) async {
    try {
      await prefs?.setString(storeKey, raw);
    } catch (_) {}
  }

  Future<({SynaxariumData? data, String? body})> _fetchHosting() async {
    try {
      final client = _client ?? http.Client();
      try {
        final res = await client.get(url).timeout(const Duration(seconds: 10));
        if (res.statusCode != 200) return (data: null, body: null);
        final body = utf8.decode(res.bodyBytes);
        final fresh = parse(body);
        return fresh.days.isEmpty ? (data: null, body: null) : (data: fresh, body: body);
      } finally {
        if (_client == null) client.close();
      }
    } catch (e) {
      debugPrint('today.json fetch failed: $e');
      return (data: null, body: null);
    }
  }

  Future<SynaxariumDay?> _fetchFirestoreDay(String dateIso) async {
    try {
      final doc = await _firestoreReader(dateIso);
      return doc == null ? null : SynaxariumDay.fromReadingDoc(doc);
    } catch (e) {
      debugPrint('readings/$dateIso fallback failed: $e');
      return null;
    }
  }

  /// The commemoration data covering [date] when possible.
  Future<SynaxariumData> load(DateTime date) async {
    SharedPreferences? prefs;
    var cached = SynaxariumData.empty;
    try {
      prefs = await _prefs();
      final raw = prefs.getString(storeKey);
      if (raw != null) cached = parse(raw);
    } catch (e) {
      debugPrint('today.json cache unavailable: $e');
    }
    if (cached.dayOf(date) != null) return cached;

    final hosting = await _fetchHosting();
    var base = cached;
    if (hosting.data != null) {
      base = hosting.data!;
      await _saveRaw(prefs, hosting.body!);
      if (base.dayOf(date) != null) return base;
    }

    final dateIso = isoDate(date);
    final fsDay = await _fetchFirestoreDay(dateIso);
    if (fsDay == null) return base;

    final merged = SynaxariumData(
      days: {...base.days, dateIso: fsDay},
      fetchedAt: base.fetchedAt ?? DateTime.now().toUtc(),
    );
    await _saveRaw(prefs, jsonEncode(merged.toMap()));
    return merged;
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
