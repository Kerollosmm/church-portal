import 'dart:convert';
import 'dart:typed_data';

import '../../domain/custom_content.dart' show BlockTypes;
import 'admin_draft_store_stub.dart' if (dart.library.js_interop) 'admin_draft_store_web.dart' as impl;

/// Prefix shared by every scoped admin draft key in `sessionStorage`.
const String kDraftPrefix = 'admin_draft_v1:';

/// Maximum draft lifetime before automatic purge on read.
const Duration kDraftTtl = Duration(minutes: 45);

/// Maximum UTF-8 byte size for a serialized draft payload.
const int kDraftMaxBytes = 128 * 1024;

/// Debounce delay between edits and background `sessionStorage` writes.
const Duration kDraftDebounce = Duration(milliseconds: 1500);

/// Strict Gate 3 allow-list: 11 non-donation public collections + `pages`
/// (with donation pages excluded dynamically by [isDraftEligible]).
const Set<String> kDraftAllowedCollections = {
  'alerts',
  'seasons',
  'liturgies',
  'meetings',
  'facilities',
  'activities',
  'priests',
  'saints',
  'milestones',
  'categories',
  'entries',
  'pages',
};

const String _dateTagKey = '__draftType';
const String _dateTagVal = 'datetime';
const String _dateIsoKey = 'iso';

/// Minimal key/value storage contract backed by `window.sessionStorage` on web.
abstract interface class DraftKeyValueStorage {
  String? getItem(String key);
  void setItem(String key, String value);
  void removeItem(String key);
  List<String> keys();
}

/// Builds the scoped storage key `admin_draft_v1:<uid>:<collection>:<docIdOrNew>`.
String draftStorageKey(String uid, String collection, String? docId) {
  final id = (docId == null || docId.trim().isEmpty) ? 'new' : docId.trim();
  return '$kDraftPrefix$uid:$collection:$id';
}

bool _containsDonationBlock(Object? blocks) {
  if (blocks is! List) return false;
  for (final item in blocks) {
    if (item is Map && item['type'] == BlockTypes.donation) return true;
  }
  return false;
}

/// Returns `true` only when the document belongs to the strict Gate 3
/// allow-list and is not a donation page (by id, slug, or block type).
bool isDraftEligible({
  required String collection,
  required String? docId,
  required Map<String, dynamic> values,
}) {
  if (!kDraftAllowedCollections.contains(collection)) return false;
  if (collection == 'pages') {
    final slug = '${values['slug'] ?? ''}'.trim();
    if (docId == 'donations' || slug == 'donations') return false;
    if (_containsDonationBlock(values['blocks'])) return false;
  }
  return true;
}

bool _isJsonScalar(Object? value) {
  if (value == null || value is bool) return true;
  return value is num || value is String;
}

Map<String, dynamic>? _encodeDraftMap(Map<Object?, Object?> value) {
  if (value['pending'] == true) return null;
  final out = <String, dynamic>{};
  for (final entry in value.entries) {
    final key = '${entry.key}';
    if (!key.startsWith('_pending')) {
      out[key] = _encodeDraftValue(entry.value);
    }
  }
  return out;
}

Object? _encodeDraftValue(Object? value) {
  if (_isJsonScalar(value)) return value;
  if (value is Uint8List) return null;
  if (value is DateTime) {
    return <String, String>{_dateTagKey: _dateTagVal, _dateIsoKey: value.toUtc().toIso8601String()};
  }
  if (value is List) return [for (final item in value) _encodeDraftValue(item)];
  if (value is Map) return _encodeDraftMap(value);
  return null;
}

DateTime? _tryDecodeDraftDate(Map<Object?, Object?> value) {
  if (value[_dateTagKey] != _dateTagVal) return null;
  final iso = value[_dateIsoKey];
  return iso is String ? DateTime.tryParse(iso) : null;
}

Object? _decodeDraftMap(Map<Object?, Object?> value) {
  final date = _tryDecodeDraftDate(value);
  if (date != null) return date;
  return <String, dynamic>{
    for (final entry in value.entries) '${entry.key}': _decodeDraftValue(entry.value),
  };
}

Object? _decodeDraftValue(Object? value) {
  if (value is List) return [for (final item in value) _decodeDraftValue(item)];
  if (value is Map) return _decodeDraftMap(value);
  return value;
}

/// Decoded unsaved draft record scoped to one `(uid, collection, docId)`.
class AdminDraftRecord {
  final String uid;
  final String collection;
  final String? docId;
  final int savedAtMs;
  final Map<String, dynamic> values;

  const AdminDraftRecord({
    required this.uid,
    required this.collection,
    required this.docId,
    required this.savedAtMs,
    required this.values,
  });
}

/// Scoped `sessionStorage` draft store enforcing allow-list, dynamic donation
/// purge, 45-minute TTL, 128 KB UTF-8 cap, and silent quota/JSON resilience.
class AdminDraftStore {
  static AdminDraftStore instance = AdminDraftStore(storage: impl.createDraftStorage());
  static String? activeUid;

  final DraftKeyValueStorage storage;
  final DateTime Function() _now;

  AdminDraftStore({required this.storage, DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// Persists [values] when eligible and within [kDraftMaxBytes].
  ///
  /// Purges any existing draft immediately if eligibility flipped to `false`
  /// (e.g. a `pages` doc switched to `donations`) or if the payload exceeds
  /// the 128 KB UTF-8 cap.
  bool saveDraft({
    required String uid,
    required String collection,
    required String? docId,
    required Map<String, dynamic> values,
  }) {
    final key = draftStorageKey(uid, collection, docId);
    if (!isDraftEligible(collection: collection, docId: docId, values: values)) {
      _safeRemove(key);
      return false;
    }
    try {
      final sanitized = _encodeDraftValue(values);
      if (sanitized is! Map<String, dynamic>) return false;
      final payload = jsonEncode({
        'uid': uid,
        'collection': collection,
        'docId': docId,
        'savedAtMs': _now().toUtc().millisecondsSinceEpoch,
        'values': sanitized,
      });
      if (utf8.encode(payload).length > kDraftMaxBytes) {
        _safeRemove(key);
        return false;
      }
      storage.setItem(key, payload);
      return true;
    } catch (_) {
      return false;
    }
  }

  bool _isDraftFresh(int savedAtMs) {
    final ageMs = _now().toUtc().millisecondsSinceEpoch - savedAtMs;
    return ageMs >= 0 && ageMs <= kDraftTtl.inMilliseconds;
  }

  AdminDraftRecord? _buildDraftRecord(
    Map<Object?, Object?> decoded, {
    required String uid,
    required String collection,
    required String? docId,
  }) {
    final savedAtMs = decoded['savedAtMs'];
    final rawValues = decoded['values'];
    if (savedAtMs is! int || rawValues is! Map) return null;
    if (!_isDraftFresh(savedAtMs)) return null;
    final values = _decodeDraftValue(rawValues) as Map<String, dynamic>;
    if (!isDraftEligible(collection: collection, docId: docId, values: values)) return null;
    return AdminDraftRecord(
      uid: uid,
      collection: collection,
      docId: docId,
      savedAtMs: savedAtMs,
      values: values,
    );
  }

  /// Loads a valid non-expired draft, deleting corrupt or expired entries.
  AdminDraftRecord? loadDraft({
    required String uid,
    required String collection,
    required String? docId,
  }) {
    final key = draftStorageKey(uid, collection, docId);
    try {
      final raw = storage.getItem(key);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      final record = decoded is Map
          ? _buildDraftRecord(decoded, uid: uid, collection: collection, docId: docId)
          : null;
      if (record == null) _safeRemove(key);
      return record;
    } catch (_) {
      _safeRemove(key);
      return null;
    }
  }

  /// Removes a single document draft.
  void clearDraft(String uid, String collection, String? docId) {
    _safeRemove(draftStorageKey(uid, collection, docId));
  }

  /// Removes every `admin_draft_v1:*` entry synchronously.
  void clearAllDrafts() {
    try {
      for (final key in List<String>.of(storage.keys())) {
        if (key.startsWith(kDraftPrefix)) {
          _safeRemove(key);
        }
      }
    } catch (_) {}
  }

  void _safeRemove(String key) {
    try {
      storage.removeItem(key);
    } catch (_) {}
  }
}
