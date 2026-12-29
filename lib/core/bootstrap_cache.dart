import 'dart:convert';

import 'bootstrap_cache_stub.dart'
    if (dart.library.js_interop) 'bootstrap_cache_web.dart' as impl;

/// Schema version for web `localStorage` bootstrap cache envelopes.
/// Bump this whenever the envelope format or cached document contract changes.
const int bootstrapCacheSchemaVersion = 1;

/// Maximum age of a cached bootstrap snapshot before it is treated as expired
/// while online.
const Duration bootstrapCacheTtl = Duration(hours: 24);

/// Maximum age of a cached bootstrap snapshot retained while offline before
/// eviction.
const Duration bootstrapCacheOfflineTtl = Duration(days: 7);

/// Conservative UTF-8 byte ceiling per cached entry (64 KiB).
const int bootstrapCacheMaxBytes = 64 * 1024;

/// Maximum backward clock skew tolerated when validating `savedAt`.
const Duration _maxBackwardClockSkew = Duration(minutes: 5);

/// Public splash-gating documents permitted in the web bootstrap cache.
/// Restricting to this enum guarantees no user, admin, or PII docs are cached.
enum BootstrapDoc {
  church('church_portal_bootstrap_church_v1'),
  features('church_portal_bootstrap_features_v1');

  final String storageKey;
  const BootstrapDoc(this.storageKey);
}

/// Low-level key/value persistence backing [WebBootstrapCache].
abstract class BootstrapCacheStore {
  const BootstrapCacheStore();

  String? readRaw(String key);
  void writeRaw(String key, String value);
  void removeRaw(String key);
}

/// Platform-backed store: `window.localStorage` on web, no-op elsewhere.
class PlatformBootstrapCacheStore extends BootstrapCacheStore {
  const PlatformBootstrapCacheStore();

  @override
  String? readRaw(String key) => impl.readBootstrapRaw(key);

  @override
  void writeRaw(String key, String value) => impl.writeBootstrapRaw(key, value);

  @override
  void removeRaw(String key) => impl.removeBootstrapRaw(key);
}

/// Converts a normalized Firestore map into a JSON-encodable copy
/// (`DateTime` -> UTC ISO-8601 string, non-finite numbers and unsupported
/// objects stripped so `jsonEncode` never throws).
Map<String, dynamic> toBootstrapJsonSafe(Map<String, dynamic> data) =>
    (_jsonSafeValue(data) as Map).cast<String, dynamic>();

Object? _jsonSafeValue(Object? v) {
  if (v == null || v is bool || v is String) return v;
  if (v is num) return v.isFinite ? v : null;
  if (v is DateTime) return v.toUtc().toIso8601String();
  if (v is List) return [for (final item in v) _jsonSafeValue(item)];
  if (v is Map) {
    return {for (final entry in v.entries) entry.key.toString(): _jsonSafeValue(entry.value)};
  }
  return null;
}

/// Structural equality for JSON-safe values (maps, lists, primitives).
bool bootstrapJsonEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) return _mapEquals(a, b);
  if (a is List && b is List) return _listEquals(a, b);
  return a == b;
}

bool _mapEquals(Map a, Map b) {
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key)) return false;
    if (!bootstrapJsonEquals(entry.value, b[entry.key])) return false;
  }
  return true;
}

bool _listEquals(List a, List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!bootstrapJsonEquals(a[i], b[i])) return false;
  }
  return true;
}

/// Versioned, TTL-bounded, size-capped stale-while-revalidate bootstrap cache
/// for `settings/church` and `settings/features` on web `MemoryLocalCache`.
class WebBootstrapCache {
  final BootstrapCacheStore store;
  final DateTime Function()? now;
  final Duration ttl;
  final Duration offlineTtl;
  final int maxBytes;

  const WebBootstrapCache({
    this.store = const PlatformBootstrapCacheStore(),
    this.now,
    this.ttl = bootstrapCacheTtl,
    this.offlineTtl = bootstrapCacheOfflineTtl,
    this.maxBytes = bootstrapCacheMaxBytes,
  });

  DateTime _currentUtc() => (now ?? DateTime.now)().toUtc();

  /// Returns the cached document map if present, valid, matching
  /// [bootstrapCacheSchemaVersion], within [ttl] (or [offlineTtl] when
  /// [allowStale] is `true`), and within [maxBytes].
  /// Returns `null` on miss, corruption, expiry, or storage error.
  /// Decodes the cached map for [doc] without deleting 24h-to-7d entries so
  /// lie-fi revalidation can preserve stale data until network recovery or
  /// failure fallback. Evicts corrupt, malformed, oversized, and >[offlineTtl]
  /// entries.
  ({Map<String, dynamic> data, bool isFresh})? readPreservingStale(BootstrapDoc doc) {
    final envelope = _readValidatedEnvelope(doc, allowStale: true);
    if (envelope == null) return null;
    final data = Map<String, dynamic>.from(envelope['data'] as Map);
    final savedAtMs = envelope['savedAt'] as int;
    final ageMs = _currentUtc().millisecondsSinceEpoch - savedAtMs;
    return (data: data, isFresh: ageMs <= ttl.inMilliseconds);
  }

  Map<String, dynamic>? read(BootstrapDoc doc, {bool allowStale = false}) {
    final envelope = _readValidatedEnvelope(doc, allowStale: allowStale);
    if (envelope == null) return null;
    return Map<String, dynamic>.from(envelope['data'] as Map);
  }

  Map<String, dynamic>? _readValidatedEnvelope(BootstrapDoc doc, {required bool allowStale}) {
    final raw = _safeRead(doc.storageKey);
    if (raw == null || raw.isEmpty) return null;
    if (utf8.encode(raw).length > maxBytes) {
      remove(doc);
      return null;
    }
    final envelope = _decodeEnvelope(raw);
    if (envelope == null || !_isValidEnvelope(envelope, allowStale: allowStale)) {
      remove(doc);
      return null;
    }
    if (envelope['data'] is! Map) {
      remove(doc);
      return null;
    }
    return envelope;
  }

  /// Serializes [jsonSafeData] into a versioned envelope and stores it when
  /// within [maxBytes]. Storage errors are silently ignored.
  void writeJsonSafe(BootstrapDoc doc, Map<String, dynamic> jsonSafeData) {
    try {
      final envelope = <String, dynamic>{
        'v': bootstrapCacheSchemaVersion,
        'savedAt': _currentUtc().millisecondsSinceEpoch,
        'data': jsonSafeData,
      };
      final encoded = jsonEncode(envelope);
      if (utf8.encode(encoded).length > maxBytes) {
        remove(doc);
        return;
      }
      store.writeRaw(doc.storageKey, encoded);
    } catch (_) {}
  }

  /// Normalizes [normalizedData] to JSON-safe values, caches it, and returns
  /// the JSON-safe map for deduplication comparisons.
  Map<String, dynamic> write(BootstrapDoc doc, Map<String, dynamic> normalizedData) {
    final jsonSafe = toBootstrapJsonSafe(normalizedData);
    writeJsonSafe(doc, jsonSafe);
    return jsonSafe;
  }

  /// Best-effort removal of a cached entry.
  void remove(BootstrapDoc doc) {
    try {
      store.removeRaw(doc.storageKey);
    } catch (_) {}
  }

  String? _safeRead(String key) {
    try {
      return store.readRaw(key);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic>? _decodeEnvelope(String raw) {
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  bool _isValidEnvelope(Map<String, dynamic> envelope, {bool allowStale = false}) {
    if (envelope['v'] != bootstrapCacheSchemaVersion) return false;
    final savedAtMs = envelope['savedAt'];
    if (savedAtMs is! int || savedAtMs <= 0) return false;
    final ageMs = _currentUtc().millisecondsSinceEpoch - savedAtMs;
    final effectiveTtl = allowStale && offlineTtl > ttl ? offlineTtl : ttl;
    if (ageMs > effectiveTtl.inMilliseconds) return false;
    if (ageMs < -_maxBackwardClockSkew.inMilliseconds) return false;
    return true;
  }
}
