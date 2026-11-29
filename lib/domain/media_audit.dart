// Pure-Dart media reference auditing & orphan detection (#165).
// No Flutter / Firebase imports so business logic stays unit-testable and
// isolated from main.dart.js (imported only from deferred admin UI & tests).

import 'media.dart';

/// Extracts every inline `media/{id}` referenced inside an `admin_revisions`
/// document map (`previous`, `pendingPreRevert`, or direct `image`/`gallery`).
Set<String> _extractRevisionMapMediaIds(Map<String, dynamic> rev) {
  final ids = <String>{...extractDocMediaIds(rev)};
  final prev = rev['previous'];
  if (prev is Map) {
    ids.addAll(extractDocMediaIds({for (final e in prev.entries) '${e.key}': e.value}));
  }
  final pending = rev['pendingPreRevert'];
  if (pending is Map) {
    ids.addAll(extractDocMediaIds({for (final e in pending.entries) '${e.key}': e.value}));
  }
  return ids;
}

/// Returns every ID in [allMediaIds] that is not referenced by any document in
/// [allDocs] (cover `image` or `gallery`, including soft-deleted trash docs)
/// or any snapshot in [allRevisions] (`admin_revisions`).
Set<String> findOrphanedMediaIds({
  required Set<String> allMediaIds,
  required Iterable<Map<String, dynamic>> allDocs,
  required Iterable<Map<String, dynamic>> allRevisions,
}) {
  final referenced = <String>{};
  for (final doc in allDocs) {
    referenced.addAll(extractDocMediaIds(doc));
  }
  for (final rev in allRevisions) {
    referenced.addAll(_extractRevisionMapMediaIds(rev));
  }
  return allMediaIds.difference(referenced);
}

String? _revisionOwnerRef(Map<String, dynamic> rev) {
  final col = rev['collection'];
  final docId = rev['docId'];
  if (col is String && col.isNotEmpty && docId is String && docId.isNotEmpty) {
    return canonicalMediaRef(col, docId);
  }
  final docPath = rev['docPath'];
  if (docPath is String) {
    final parts = docPath.split('/');
    if (parts.length == 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
      return canonicalMediaRef(parts[0], parts[1]);
    }
  }
  return null;
}

({Map<String, List<String>> refsMap, Set<String> overflowedIds}) _computeMediaRefsAudit(
  Iterable<({String collection, String docId, Map<String, dynamic> data})> docs, {
  Iterable<Map<String, dynamic>> allRevisions = const [],
  int maxRefs = MediaLimits.maxRefs,
}) {
  final seen = <String, Set<String>>{};
  final ordered = <String, List<String>>{};
  final overflowed = <String>{};

  void addOwner(String mid, String ref) {
    if (overflowed.contains(mid)) return;
    final list = ordered.putIfAbsent(mid, () => <String>[]);
    final set = seen.putIfAbsent(mid, () => <String>{});
    if (!set.add(ref)) return;
    if (list.length >= maxRefs) {
      overflowed.add(mid);
      ordered.remove(mid);
      seen.remove(mid);
      return;
    }
    list.add(ref);
  }

  for (final doc in docs) {
    final mediaIds = extractDocMediaIds(doc.data);
    if (mediaIds.isEmpty) continue;
    final ref = canonicalMediaRef(doc.collection, doc.docId);
    for (final mid in mediaIds) {
      addOwner(mid, ref);
    }
  }

  for (final rev in allRevisions) {
    final mediaIds = _extractRevisionMapMediaIds(rev);
    if (mediaIds.isEmpty) continue;
    final ownerRef = _revisionOwnerRef(rev);
    for (final mid in mediaIds) {
      if (ownerRef == null) {
        overflowed.add(mid);
        ordered.remove(mid);
        seen.remove(mid);
      } else {
        addOwner(mid, ownerRef);
      }
    }
  }

  return (refsMap: ordered, overflowedIds: overflowed);
}

/// Builds a map from `mediaId` to deduplicated canonical `<collection>/<docId>`
/// reference lists across [docs] and [allRevisions]. Media exceeding [maxRefs]
/// unique owners (or held by an unattributable revision) is omitted so backfill
/// never writes a truncated `refs` list that could allow unsafe deletion.
Map<String, List<String>> computeMediaRefsMap(
  Iterable<({String collection, String docId, Map<String, dynamic> data})> docs, {
  Iterable<Map<String, dynamic>> allRevisions = const [],
  int maxRefs = MediaLimits.maxRefs,
}) =>
    _computeMediaRefsAudit(docs, allRevisions: allRevisions, maxRefs: maxRefs).refsMap;

/// True when [createdAt] is younger than [window] relative to [now] (or in
/// the future due to clock skew), protecting in-progress unsaved uploads.
bool isProtectedRecentMedia(
  DateTime? createdAt,
  DateTime now, {
  Duration window = MediaLimits.orphanProtectionWindow,
}) {
  if (createdAt == null) return false;
  return now.toUtc().difference(createdAt.toUtc()) < window;
}

/// True when [item] is safe to offer in the admin "Choose existing" library
/// picker: hides very recent uploads (`< 15 min`) whose originating save has
/// not yet recorded a reference (`refs` is null or empty) so another editor
/// cannot select a photo that a failing save may roll back.
bool isSelectableInMediaPicker(
  MediaListItem item,
  DateTime now, {
  Duration protectionWindow = MediaLimits.orphanProtectionWindow,
}) {
  final hasRefs = item.refs != null && item.refs!.isNotEmpty;
  if (hasRefs) return true;
  return !isProtectedRecentMedia(item.createdAt, now, window: protectionWindow);
}

/// Summary produced by [auditMediaLibrary] for the Owner Orphan Sweep UI.
class MediaAuditResult {
  final int totalCount;
  final int referencedCount;
  final List<MediaListItem> orphanItems;
  final int recentSkippedCount;
  final int reclaimableBytes;
  final Map<String, List<String>> refsMap;
  final Map<String, List<String>> backfillTargets;
  final Set<String> overflowedIds;

  const MediaAuditResult({
    required this.totalCount,
    required this.referencedCount,
    required this.orphanItems,
    required this.recentSkippedCount,
    required this.reclaimableBytes,
    required this.refsMap,
    required this.backfillTargets,
    this.overflowedIds = const {},
  });

  MediaAuditResult withoutDeletedIds(Set<String> deletedIds) {
    if (deletedIds.isEmpty) return this;
    final remaining = [
      for (final item in orphanItems)
        if (!deletedIds.contains(item.id)) item,
    ];
    final remainingBytes = remaining.fold<int>(0, (sum, item) => sum + item.bytes);
    return MediaAuditResult(
      totalCount: (totalCount - (orphanItems.length - remaining.length)).clamp(0, totalCount),
      referencedCount: referencedCount,
      orphanItems: remaining,
      recentSkippedCount: recentSkippedCount,
      reclaimableBytes: remainingBytes,
      refsMap: refsMap,
      backfillTargets: backfillTargets,
      overflowedIds: overflowedIds,
    );
  }
}

bool _sameRefsSet(List<String>? a, List<String> b) {
  if (a == null) return false;
  final setA = a.toSet();
  final setB = b.toSet();
  return a.length == setA.length && setA.length == setB.length && setA.containsAll(setB);
}

/// Audits all [mediaItems] against [allDocs] (live + 30-day trash) and
/// [allRevisions] (`admin_revisions`), returning deletable orphans (outside the
/// 15-minute recent upload protection window) plus legacy `refs` backfill
/// targets.
MediaAuditResult auditMediaLibrary({
  required List<MediaListItem> mediaItems,
  required Iterable<({String collection, String docId, Map<String, dynamic> data})> allDocs,
  required Iterable<Map<String, dynamic>> allRevisions,
  required DateTime now,
  Duration protectionWindow = MediaLimits.orphanProtectionWindow,
}) {
  final docList = allDocs.toList();
  final revList = allRevisions.toList();
  final allMediaIds = {for (final item in mediaItems) item.id};
  final rawOrphans = findOrphanedMediaIds(
    allMediaIds: allMediaIds,
    allDocs: [for (final d in docList) d.data],
    allRevisions: revList,
  );
  final computed = _computeMediaRefsAudit(docList, allRevisions: revList);
  final refsMap = computed.refsMap;

  final orphanItems = <MediaListItem>[];
  var recentSkippedCount = 0;
  var reclaimableBytes = 0;
  var referencedCount = 0;
  final backfillTargets = <String, List<String>>{};

  for (final item in mediaItems) {
    if (rawOrphans.contains(item.id)) {
      if (isProtectedRecentMedia(item.createdAt, now, window: protectionWindow)) {
        recentSkippedCount++;
      } else {
        orphanItems.add(item);
        reclaimableBytes += item.bytes;
      }
    } else {
      referencedCount++;
      if (computed.overflowedIds.contains(item.id)) continue;
      final expectedRefs = refsMap[item.id] ?? const <String>[];
      if (expectedRefs.isNotEmpty && !_sameRefsSet(item.refs, expectedRefs)) {
        backfillTargets[item.id] = expectedRefs;
      }
    }
  }

  return MediaAuditResult(
    totalCount: mediaItems.length,
    referencedCount: referencedCount,
    orphanItems: orphanItems,
    recentSkippedCount: recentSkippedCount,
    reclaimableBytes: reclaimableBytes,
    refsMap: refsMap,
    backfillTargets: backfillTargets,
    overflowedIds: computed.overflowedIds,
  );
}
