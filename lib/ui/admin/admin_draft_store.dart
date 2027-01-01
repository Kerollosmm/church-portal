import 'dart:convert';

import '../../domain/custom_content.dart' show PageBlock;
import '../../domain/revisions.dart'
    show appearanceFeatureRevisionKeys, bannerFeatureRevisionKeys, sectionsAndHomeRevisionKeys;
import 'admin_draft_codec.dart';
import 'admin_draft_store_stub.dart' if (dart.library.js_interop) 'admin_draft_store_web.dart' as impl;

/// Prefix shared by every scoped admin draft key in `sessionStorage`.
const String kDraftPrefix = 'admin_draft_v1:';

/// Collection namespace for standalone (non-DocEditor) admin form drafts.
///
/// Keys follow `admin_draft_v1:<uid>:form:<formId>` under [kDraftPrefix],
/// ensuring all 7 `clearAllDrafts()` wipe paths purge them synchronously.
const String kDraftFormCollection = 'form';

/// Maximum draft lifetime before automatic purge on read.
const Duration kDraftTtl = Duration(minutes: 45);

/// Maximum backward clock skew tolerated when checking draft freshness
/// (e.g., minor NTP or mobile carrier clock adjustments).
const Duration kDraftMaxClockSkew = Duration(minutes: 5);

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

/// Strict Gate 3 allow-list of standalone (non-DocEditor) admin form IDs mapped
/// to their explicitly allowed serializable field keys.
///
/// Strictly excludes `pushVapidKey`, `donations`, `admins`, `contact_messages`,
/// `settings/church` (including `heroImageUrl`), and any credential/PII fields.
const Map<String, Set<String>> kDraftAllowedFormFields = {
  'notifications_composer': {
    'id',
    'editingExisting',
    'soon',
    'day',
    'minutes',
    'targets',
    'link',
    'linkLabelAr',
    'linkLabelEn',
    'eventKey',
    'titleAr',
    'titleEn',
    'bodyAr',
    'bodyEn',
  },
  'banner_editor': bannerFeatureRevisionKeys,
  'features_editor': sectionsAndHomeRevisionKeys,
  'appearance_editor': appearanceFeatureRevisionKeys,
  'contact_admin': {
    'categories',
    'retiredSubtypes',
    'retiredSlots',
  },
};

/// Allowed standalone form IDs (keys of [kDraftAllowedFormFields]).
final Set<String> kDraftAllowedForms = Set.unmodifiable(kDraftAllowedFormFields.keys);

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

/// Builds the scoped storage key `admin_draft_v1:<uid>:form:<formId>`.
String formDraftStorageKey(String uid, String formId) =>
    draftStorageKey(uid, kDraftFormCollection, formId);

/// Returns `true` only when [formId] is in the strict Gate 3 form allow-list.
bool isFormDraftAllowed(String formId) => kDraftAllowedFormFields.containsKey(formId);

/// Filters [values] to only the explicitly allow-listed keys for [formId].
///
/// Returns `null` when [formId] is not allow-listed.
Map<String, dynamic>? filterAllowedFormValues(String formId, Map<String, dynamic> values) {
  final allowedKeys = kDraftAllowedFormFields[formId];
  if (allowedKeys == null) return null;
  final out = <String, dynamic>{};
  for (final entry in values.entries) {
    if (allowedKeys.contains(entry.key)) {
      out[entry.key] = entry.value;
    }
  }
  return out;
}

bool _containsDonationBlock(Object? blocks) =>
    blocks is List && blocks.any((item) => PageBlock.fromStored(item)?.isDonation == true);

bool _isDonationPage(String? docId, Map<String, dynamic> values) {
  final slug = '${values['slug'] ?? ''}'.trim();
  if (docId == 'donations' || slug == 'donations') return true;
  return _containsDonationBlock(values['blocks']);
}

/// Returns `true` only when the document belongs to the strict Gate 3
/// allow-list and is not a donation page (by id, slug, or block type).
bool isDraftEligible({
  required String collection,
  required String? docId,
  required Map<String, dynamic> values,
}) {
  if (!kDraftAllowedCollections.contains(collection)) return false;
  return collection != 'pages' || !_isDonationPage(docId, values);
}

/// Decoded unsaved draft record scoped to one `(uid, collection, docId)`.
class AdminDraftRecord {
  final String uid;
  final String collection;
  final String? docId;
  final int savedAtMs;
  final Map<String, dynamic> values;
  final Map<String, dynamic>? workspace;

  const AdminDraftRecord({
    required this.uid,
    required this.collection,
    required this.docId,
    required this.savedAtMs,
    required this.values,
    this.workspace,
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

  /// Persists [values] (and optional [workspace] state) when eligible and
  /// within [kDraftMaxBytes].
  ///
  /// Purges any existing draft immediately if eligibility flipped to `false`
  /// (e.g. a `pages` doc switched to `donations`) or if the payload exceeds
  /// the 128 KB UTF-8 cap.
  bool saveDraft({
    required String uid,
    required String collection,
    required String? docId,
    required Map<String, dynamic> values,
    Map<String, dynamic>? workspace,
  }) {
    final key = draftStorageKey(uid, collection, docId);
    if (!isDraftEligible(collection: collection, docId: docId, values: values)) {
      _safeRemove(key);
      return false;
    }
    try {
      final sanitized = encodeDraftValue(values);
      if (sanitized is! Map<String, dynamic>) return false;
      final encodedWorkspace = workspace == null ? null : encodeDraftValue(workspace);
      if (workspace != null && encodedWorkspace is! Map<String, dynamic>) return false;
      final payload = jsonEncode({
        'uid': uid,
        'collection': collection,
        'docId': docId,
        'savedAtMs': _now().toUtc().millisecondsSinceEpoch,
        'values': sanitized,
        'workspace': ?encodedWorkspace,
      });
      if (utf8.encode(payload).length > kDraftMaxBytes) {
        _safeRemove(key);
        return false;
      }
      storage.setItem(key, payload);
      return true;
    } catch (_) {
      _safeRemove(key);
      return false;
    }
  }

  bool _isDraftFresh(int savedAtMs) {
    final ageMs = _now().toUtc().millisecondsSinceEpoch - savedAtMs;
    return ageMs >= -kDraftMaxClockSkew.inMilliseconds && ageMs <= kDraftTtl.inMilliseconds;
  }

  AdminDraftRecord? _buildDraftRecord(
    Map<Object?, Object?> decoded, {
    required String uid,
    required String collection,
    required String? docId,
  }) {
    final savedAtMs = decoded['savedAtMs'];
    final rawValues = decoded['values'];
    final rawWorkspace = decoded['workspace'];
    if (savedAtMs is! int || rawValues is! Map) return null;
    if (rawWorkspace != null && rawWorkspace is! Map) return null;
    if (!_isDraftFresh(savedAtMs)) return null;
    final values = decodeDraftValue(rawValues) as Map<String, dynamic>;
    if (!isDraftEligible(collection: collection, docId: docId, values: values)) return null;
    final workspace = rawWorkspace == null ? null : decodeDraftValue(rawWorkspace);
    if (rawWorkspace != null && workspace is! Map<String, dynamic>) return null;
    return AdminDraftRecord(
      uid: uid,
      collection: collection,
      docId: docId,
      savedAtMs: savedAtMs,
      values: values,
      workspace: workspace as Map<String, dynamic>?,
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

  /// Persists allow-listed [values] for a standalone (non-DocEditor) admin form
  /// under `admin_draft_v1:<uid>:form:<formId>`.
  ///
  /// Strictly rejects non-allow-listed forms and strips any non-allow-listed
  /// field keys (such as `pushVapidKey` or `heroImageUrl`). Purges any existing
  /// entry when the form is disallowed, no allow-listed fields remain, or the
  /// serialized payload exceeds [kDraftMaxBytes].
  bool saveFormDraft({
    required String uid,
    required String formId,
    required Map<String, dynamic> values,
  }) {
    final key = formDraftStorageKey(uid, formId);
    final filtered = filterAllowedFormValues(formId, values);
    if (filtered == null || filtered.isEmpty) {
      _safeRemove(key);
      return false;
    }
    try {
      final sanitized = encodeDraftValue(filtered);
      if (sanitized is! Map<String, dynamic> || sanitized.isEmpty) {
        _safeRemove(key);
        return false;
      }
      final payload = jsonEncode({
        'uid': uid,
        'collection': kDraftFormCollection,
        'docId': formId,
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
      _safeRemove(key);
      return false;
    }
  }

  AdminDraftRecord? _buildFormDraftRecord(
    Map<Object?, Object?> decoded, {
    required String uid,
    required String formId,
  }) {
    final savedAtMs = decoded['savedAtMs'];
    final rawValues = decoded['values'];
    if (savedAtMs is! int || rawValues is! Map) return null;
    if (!_isDraftFresh(savedAtMs)) return null;
    final decodedValues = decodeDraftValue(rawValues);
    if (decodedValues is! Map<String, dynamic>) return null;
    final filtered = filterAllowedFormValues(formId, decodedValues);
    if (filtered == null || filtered.isEmpty) return null;
    return AdminDraftRecord(
      uid: uid,
      collection: kDraftFormCollection,
      docId: formId,
      savedAtMs: savedAtMs,
      values: filtered,
    );
  }

  /// Loads a valid non-expired standalone form draft, re-enforcing the per-form
  /// allow-list and deleting corrupt, expired, or disallowed entries.
  AdminDraftRecord? loadFormDraft({
    required String uid,
    required String formId,
  }) {
    final key = formDraftStorageKey(uid, formId);
    if (!isFormDraftAllowed(formId)) {
      _safeRemove(key);
      return null;
    }
    try {
      final raw = storage.getItem(key);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      final record = decoded is Map
          ? _buildFormDraftRecord(decoded, uid: uid, formId: formId)
          : null;
      if (record == null) _safeRemove(key);
      return record;
    } catch (_) {
      _safeRemove(key);
      return null;
    }
  }

  /// Removes a single standalone form draft.
  void clearFormDraft(String uid, String formId) {
    _safeRemove(formDraftStorageKey(uid, formId));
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
