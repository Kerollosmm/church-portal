// Per-device daily question limit for the assistant (ADR-031). Pure Dart.
//
// The counter lives on the device (shared_preferences: localStorage on web,
// SharedPreferences on Android) under a random device id, and resets at
// Africa/Cairo midnight. [AssistantConversation] checks it before every model
// call, including the Android Worker path. Clearing site / app data starts a
// new device id. The Worker adds a separate daily ceiling so a modified APK
// cannot send unlimited questions; it does not replace this counter.

import 'dart:math';

import 'cairo_time.dart';

/// The Cairo calendar day of [instant] as `yyyymmdd`.
String cairoDayKey(DateTime instant) {
  final c = CairoTime.fromInstant(instant);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${c.year}${two(c.month)}${two(c.day)}';
}

class DailyUsage {
  /// `yyyymmdd` (Cairo) the [count] belongs to; '' = never used.
  final String day;
  final int count;
  const DailyUsage(this.day, this.count);
  static const empty = DailyUsage('', 0);

  /// Questions already asked on [today] (0 when the stored day is older).
  int countOn(String today) => day == today ? count : 0;

  bool reached(String today, int limit) => countOn(today) >= limit;

  /// Questions remaining on [today] under [limit], clamped at 0.
  int remaining(String today, int limit) {
    final left = limit - countOn(today);
    return left < 0 ? 0 : left;
  }

  bool _isNewerThan(String other) {
    if (day.length != 8) return false;
    if (other.length != 8) return false;
    return day.compareTo(other) > 0;
  }

  DailyUsage recorded(String today, {bool preserveNewer = false}) {
    if (preserveNewer) {
      if (_isNewerThan(today)) return this;
    }
    return DailyUsage(today, countOn(today) + 1);
  }

  @override
  bool operator ==(Object other) => other is DailyUsage && other.day == day && other.count == count;
  @override
  int get hashCode => Object.hash(day, count);
}

/// Where the device's usage is kept. Synchronous once loaded.
abstract class AssistantUsageStore {
  String get deviceId;
  DailyUsage read();
  void write(DailyUsage usage);
}

/// In-memory store (tests, and the fallback when storage is unavailable).
class MemoryUsageStore implements AssistantUsageStore {
  MemoryUsageStore({String? deviceId, DailyUsage usage = DailyUsage.empty})
      : deviceId = deviceId ?? newDeviceId(),
        _usage = usage; // ignore: prefer_initializing_formals
  @override
  final String deviceId;
  DailyUsage _usage;
  @override
  DailyUsage read() => _usage;
  @override
  void write(DailyUsage usage) => _usage = usage;
}

/// A random 128-bit id as 32 lowercase hex characters.
String newDeviceId([Random? random]) {
  final r = random ?? Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

final _sourceDomainsAllowedCharsRe = RegExp(r'^[a-z0-9., -]+$');
final _domainLabelRe = RegExp(r'^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$');

bool _isValidDomainHost(String host) {
  if (host.length > 100 || !host.contains('.')) return false;
  return host.split('.').every(_domainLabelRe.hasMatch);
}

/// Validates admin `sourceDomains` input strictly in sync with `firestore.rules`
/// `validAssistant`: empty string, or comma/space-separated lowercase dotted
/// hostnames (rejects dotless tokens, leading/trailing hyphens, empty comma
/// segments, consecutive dots, uppercase, schemes, and paths).
bool isValidSourceDomains(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return true;
  if (!_sourceDomainsAllowedCharsRe.hasMatch(trimmed)) return false;
  if (trimmed.startsWith(',') || trimmed.endsWith(',')) return false;
  for (final segment in trimmed.split(',')) {
    final part = segment.trim();
    if (part.isEmpty) return false;
    if (!part.split(RegExp(r' +')).every(_isValidDomainHost)) return false;
  }
  return true;
}

/// Parses the admin's source domains ("st-takla.org, example.org" or one per
/// line): lower-case host names only, scheme / `www.` / paths stripped,
/// invalid entries dropped; empty → [fallback].
List<String> parseSourceDomains(String raw, {List<String> fallback = const ['st-takla.org']}) {
  final out = <String>[];
  for (var p in raw.toLowerCase().split(RegExp(r'[\s,;]+'))) {
    p = p.replaceFirst(RegExp(r'^[a-z]+://'), '').split('/').first.replaceFirst(RegExp(r'^www\.'), '');
    if (RegExp(r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$').hasMatch(p) &&
        p.length <= 100 &&
        !out.contains(p)) {
      out.add(p);
    }
  }
  return out.isEmpty ? fallback : out;
}

/// A Google search restricted to [domains] for [question].
String sourceSearchUrl(List<String> domains, String question) {
  final sites = domains.map((d) => 'site:$d').join(' OR ');
  final q = question.trim().replaceAll(RegExp(r'\s+'), ' ');
  return Uri.https('www.google.com', '/search', {'q': '$sites $q'.trim()}).toString();
}
