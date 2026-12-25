// Pure-Dart revision snapshots for admin "Revert Last Save" (#160, ADR-096).
// No Flutter / Firebase imports so business logic stays unit-testable and
// isolated from main.dart.js.

import 'dart:convert';

import 'custom_content.dart' show BlockTypes;
import 'media.dart';
import 'models.dart' show parseDate;

/// Firestore collection holding at most one previous snapshot per edited doc.
const adminRevisionsCollection = 'admin_revisions';

/// Firestore rules cap `previous` and `removedKeys` at 80 entries each.
const maxRevisionKeys = 80;

/// Safety margin below Firestore's 1 MiB document size cap (Risk 3).
const maxRevisionPayloadBytes = 800 * 1024;

/// Metadata keys never stored in revision diffs.
const _ignoredMetaKeys = {'id', 'updatedAt', 'updatedBy', 'createdAt', 'deletedAt'};

/// Single-document paths whose revisions are restricted to owners.
const ownerOnlyRevisionPaths = {'settings/contact'};

/// Collections whose revisions are restricted to owners.
const ownerOnlyRevisionCollections = {'admins', 'donations'};

/// Keys on `settings/assistant` whose revisions require owner role (ADR-198).
/// Mirrors `ownerOnlyAssistantKeys()` in `firestore.rules`.
const ownerOnlyAssistantRevisionKeys = {
  'model',
  'sourceDomains',
  'maxChars',
  'perMinute',
  'perDay',
  'perDaySeason',
  'exceptionalSeasons',
  'perSession',
};

/// Keys on `settings/features` whose revisions require owner role.
/// Matches `ownerOnlyFeaturesKeys()` in `firestore.rules`.
const ownerOnlyFeaturesRevisionKeys = {
  'englishEnabled',
  'errorReporting',
  'push',
  'pushVapidKey',
  'venues',
  'audiences',
  'seasonVerses',
  'installPrompt',
  'installTitleAr',
  'installTitleEn',
  'installBodyAr',
  'installBodyEn',
  'installAndroidUrl',
  'installAndroidUrl32',
  'installApkVersion',
  'installApkBuild',
  'installApkSizeMb',
  'installApkSize32Mb',
  'installReshowDays',
  'installRemindDays',
};

/// Top-level `settings/features` keys managed by `BannerScreen`.
const bannerFeatureRevisionKeys = {
  'bannerEnabled',
  'bannerAr',
  'bannerEn',
  'bannerLink',
};

/// Top-level `settings/features` keys managed by `AppearanceScreen`.
const appearanceFeatureRevisionKeys = {
  'theme',
  'occasions',
  'themeColors',
  'heroSeasonTint',
  'imageStyles',
};

/// Top-level `settings/features` keys managed by `FeaturesScreen`
/// (Sections & home page).
const sectionsAndHomeRevisionKeys = {
  'sections',
  'homeOrder',
  'homeHidden',
  'heroTitleAr',
  'heroTitleEn',
  'heroSubtitleAr',
  'heroSubtitleEn',
  'pageHeaders',
  'footer',
  'heroMotion',
  'heroShowAddress',
  'aboutMilestones',
  'dailyVerse',
  'englishEnabled',
};

/// Pure-Dart sentinel telling write backends to delete an added field on revert
/// (`FieldValue.delete()` on Firestore, `map.remove(key)` in test fakes).
class RevisionDeleteField {
  const RevisionDeleteField._();
}

const revisionDeleteField = RevisionDeleteField._();

/// Deterministic 1-per-doc revision id (`<collection>__<docId>`).
String revisionDocId(String collection, String docId) => '${collection}__$docId';

/// Splits a 2-segment `<collection>/<docId>` path; returns null if malformed.
({String collection, String docId})? parseRevisionTargetPath(String path) {
  final parts = path.split('/');
  if (parts.length != 2) return null;
  final col = parts[0].trim();
  final id = parts[1].trim();
  if (col.isEmpty || id.isEmpty || col.length > 40 || id.length > 128) return null;
  return (collection: col, docId: id);
}

/// Deep structural equality matching `sameValue` semantics plus timezone-safe
/// `DateTime` comparison (`isAtSameMomentAs`).
bool sameRevisionValue(Object? a, Object? b) {
  if (a is DateTime && b is DateTime) return a.isAtSameMomentAs(b);
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!sameRevisionValue(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !sameRevisionValue(a[k], b[k])) return false;
    }
    return true;
  }
  return a == b;
}

Object? deepCopyRevisionValue(Object? v) {
  if (v is Map) {
    return <String, dynamic>{
      for (final e in v.entries) '${e.key}': deepCopyRevisionValue(e.value),
    };
  }
  if (v is List) {
    return <dynamic>[for (final e in v) deepCopyRevisionValue(e)];
  }
  return v;
}

/// One previous-state snapshot for a single edited Firestore document.
class AdminRevision {
  final String collection;
  final String docId;
  final String docPath;
  final Map<String, dynamic> previous;
  final List<String> removedKeys;
  final bool ownerOnly;
  final Map<String, dynamic>? pendingPreRevert;
  final DateTime? savedAt;
  final String savedBy;

  const AdminRevision({
    required this.collection,
    required this.docId,
    required this.docPath,
    required this.previous,
    this.removedKeys = const [],
    this.ownerOnly = false,
    this.pendingPreRevert,
    this.savedAt,
    this.savedBy = '',
  });

  String get id => revisionDocId(collection, docId);
  bool get isEmpty => previous.isEmpty && removedKeys.isEmpty;
  Set<String> get affectedKeys => {...previous.keys, ...removedKeys};

  /// Parses a normalized revision map (`Timestamp`s converted to `DateTime`).
  /// Returns null when malformed or empty.
  static AdminRevision? tryFromMap(Map<String, dynamic>? m) {
    if (m == null) return null;
    final col = m['collection'];
    final docId = m['docId'];
    final rawPrev = m['previous'];
    if (col is! String || col.isEmpty || docId is! String || docId.isEmpty || rawPrev is! Map) {
      return null;
    }
    final expectedPath = '$col/$docId';
    final docPath = m['docPath'] is String && (m['docPath'] as String).isNotEmpty
        ? m['docPath'] as String
        : expectedPath;
    if (docPath != expectedPath) return null;
    final previous = <String, dynamic>{
      for (final e in rawPrev.entries) '${e.key}': deepCopyRevisionValue(e.value),
    };
    final rawRemoved = m['removedKeys'];
    final removedKeys = <String>[
      if (rawRemoved is List)
        for (final k in rawRemoved)
          if (k is String && k.isNotEmpty) k,
    ];
    final rawPending = m['pendingPreRevert'];
    final pendingPreRevert = rawPending is Map
        ? <String, dynamic>{
            for (final e in rawPending.entries) '${e.key}': deepCopyRevisionValue(e.value),
          }
        : null;
    final rev = AdminRevision(
      collection: col,
      docId: docId,
      docPath: docPath,
      previous: previous,
      removedKeys: removedKeys,
      ownerOnly: m['ownerOnly'] == true,
      pendingPreRevert: pendingPreRevert,
      savedAt: parseDate(m['savedAt']),
      savedBy: m['savedBy'] is String ? m['savedBy'] as String : '',
    );
    return rev.isEmpty ? null : rev;
  }

  Map<String, dynamic> toMap({Object? savedAtOverride, String? savedByOverride}) => {
        'collection': collection,
        'docId': docId,
        'docPath': docPath,
        'previous': deepCopyRevisionValue(previous),
        if (removedKeys.isNotEmpty) 'removedKeys': List<String>.from(removedKeys),
        if (ownerOnly) 'ownerOnly': true,
        if (pendingPreRevert != null) 'pendingPreRevert': deepCopyRevisionValue(pendingPreRevert),
        'savedAt': savedAtOverride ?? savedAt,
        'savedBy': savedByOverride ?? savedBy,
      };
}

bool _hasDonationBlock(Object? rawBlocks) {
  if (rawBlocks is! List) return false;
  for (final block in rawBlocks) {
    if (block is Map && block['type'] == BlockTypes.donation) return true;
  }
  return false;
}

bool _isDonationPageRevision(
  String collection,
  String docId,
  Map<String, dynamic> before,
  Map<String, dynamic> after,
) {
  if (collection != 'pages') return false;
  return docId == 'donations' ||
      before['slug'] == 'donations' ||
      after['slug'] == 'donations' ||
      _hasDonationBlock(before['blocks']) ||
      _hasDonationBlock(after['blocks']);
}

/// Computes a compact changed-fields revision from [before] to [after].
/// Returns `null` if nothing changed or the serialized snapshot exceeds limits.
AdminRevision? buildRevisionPayload(
  String collection,
  String docId,
  Map<String, dynamic> before,
  Map<String, dynamic> after, {
  Set<String> ownerOnlyKeys = const {},
  String savedBy = '',
  DateTime? savedAt,
}) {
  if (collection.isEmpty || collection.length > 40 || docId.isEmpty || docId.length > 128) {
    return null;
  }
  final previous = <String, dynamic>{};
  final removedKeys = <String>[];

  for (final e in after.entries) {
    final k = e.key;
    if (_ignoredMetaKeys.contains(k)) continue;
    if (!before.containsKey(k)) {
      removedKeys.add(k);
    } else if (!sameRevisionValue(before[k], e.value)) {
      previous[k] = deepCopyRevisionValue(before[k]);
    }
  }
  for (final e in before.entries) {
    final k = e.key;
    if (_ignoredMetaKeys.contains(k)) continue;
    if (!after.containsKey(k)) {
      previous[k] = deepCopyRevisionValue(e.value);
    }
  }

  if (previous.isEmpty && removedKeys.isEmpty) return null;
  if (previous.length > maxRevisionKeys || removedKeys.length > maxRevisionKeys) return null;

  final docPath = '$collection/$docId';
  final affected = {...previous.keys, ...removedKeys};
  final isOwnerOnly = ownerOnlyRevisionPaths.contains(docPath) ||
      ownerOnlyRevisionCollections.contains(collection) ||
      _isDonationPageRevision(collection, docId, before, after) ||
      (docPath == 'settings/features' && affected.any(ownerOnlyFeaturesRevisionKeys.contains)) ||
      (docPath == 'settings/assistant' && affected.any(ownerOnlyAssistantRevisionKeys.contains)) ||
      (ownerOnlyKeys.isNotEmpty && affected.any(ownerOnlyKeys.contains));

  final rev = AdminRevision(
    collection: collection,
    docId: docId,
    docPath: docPath,
    previous: previous,
    removedKeys: removedKeys..sort(),
    ownerOnly: isOwnerOnly,
    savedAt: savedAt,
    savedBy: savedBy,
  );

  if (_estimateUtf8Bytes(rev.toMap()) > maxRevisionPayloadBytes) {
    return null;
  }
  return rev;
}

int _estimateUtf8Bytes(Map<String, dynamic> map) {
  final encoded = jsonEncode(
    map,
    toEncodable: (v) => v is DateTime ? v.toUtc().toIso8601String() : v.toString(),
  );
  return utf8.encode(encoded).length;
}

/// Applies [revision] onto [current] in memory, returning the reverted document
/// map without mutating [current].
Map<String, dynamic> applyRevisionPatch(Map<String, dynamic> current, AdminRevision revision) {
  final next = <String, dynamic>{
    for (final e in current.entries) e.key: deepCopyRevisionValue(e.value),
  };
  for (final k in revision.removedKeys) {
    next.remove(k);
  }
  for (final e in revision.previous.entries) {
    next[e.key] = deepCopyRevisionValue(e.value);
  }
  return next;
}

/// Builds a partial Firestore merge payload for reverting [revision]:
/// `previous` entries are restored and `removedKeys` carry [revisionDeleteField].
Map<String, dynamic> buildRevertWriteFields(AdminRevision revision) => {
      for (final e in revision.previous.entries) e.key: deepCopyRevisionValue(e.value),
      for (final k in revision.removedKeys) k: revisionDeleteField,
    };

/// Applies a merge [chunk] (which may contain [RevisionDeleteField] sentinels)
/// onto [current] in memory without mutating [current].
Map<String, dynamic> applyRevisionWriteChunk(Map<String, dynamic> current, Map<String, dynamic> chunk) {
  final next = <String, dynamic>{
    for (final e in current.entries) e.key: deepCopyRevisionValue(e.value),
  };
  for (final e in chunk.entries) {
    if (e.value is RevisionDeleteField) {
      next.remove(e.key);
    } else {
      next[e.key] = deepCopyRevisionValue(e.value);
    }
  }
  return next;
}

/// Extracts all inline `media/{id}` IDs referenced inside [revision.previous].
Set<String> extractRevisionMediaIds(AdminRevision? revision) =>
    revision == null ? const <String>{} : extractDocMediaIds(revision.previous);

/// True when [revision] is non-empty and every affected field belongs to
/// [allowedKeys] (used to isolate screens sharing `settings/features`).
bool isRevisionApplicableToKeys(AdminRevision? revision, Set<String> allowedKeys) {
  if (revision == null || revision.isEmpty) return false;
  return revision.affectedKeys.every(allowedKeys.contains);
}

/// Captures the subset of [doc] keys listed in [affectedKeys] (deep-copied)
/// so a multi-chunk revert can persist pre-revert values before chunk 0 commits.
Map<String, dynamic> extractAffectedFields(Map<String, dynamic> doc, Iterable<String> affectedKeys) => {
      for (final k in affectedKeys)
        if (doc.containsKey(k)) k: deepCopyRevisionValue(doc[k]),
    };

/// Reconstructs the pre-attempt-1 document state from [curDoc] and
/// [revision.pendingPreRevert] so retries after a partial multi-chunk revert
/// capture every reverted field in the swapped revision.
Map<String, dynamic> reconstructPreRevertDoc(Map<String, dynamic> curDoc, AdminRevision revision) {
  final next = <String, dynamic>{
    for (final e in curDoc.entries) e.key: deepCopyRevisionValue(e.value),
  };
  final pending = revision.pendingPreRevert;
  if (pending == null) return next;
  for (final k in revision.affectedKeys) {
    next.remove(k);
  }
  for (final e in pending.entries) {
    next[e.key] = deepCopyRevisionValue(e.value);
  }
  return next;
}
