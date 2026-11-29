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

/// Builds a map from `mediaId` to deduplicated canonical `<collection>/<docId>`
/// reference lists, capped at [maxRefs] entries per media document.
Map<String, List<String>> computeMediaRefsMap(
  Iterable<({String collection, String docId, Map<String, dynamic> data})> docs, {
  int maxRefs = MediaLimits.maxRefs,
}) {
  final seen = <String, Set<String>>{};
  final ordered = <String, List<String>>{};
  for (final doc in docs) {
    final mediaIds = extractDocMediaIds(doc.data);
    if (mediaIds.isEmpty) continue;
    final ref = canonicalMediaRef(doc.collection, doc.docId);
    for (final mid in mediaIds) {
      final list = ordered.putIfAbsent(mid, () => <String>[]);
      if (list.length >= maxRefs) continue;
      final set = seen.putIfAbsent(mid, () => <String>{});
      if (set.add(ref)) {
        list.add(ref);
      }
    }
  }
  return ordered;
}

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

/// Summary produced by [auditMediaLibrary] for the Owner Orphan Sweep UI.
class MediaAuditResult {
  final int totalCount;
  final int referencedCount;
  final List<MediaListItem> orphanItems;
  final int recentSkippedCount;
  final int reclaimableBytes;
  final Map<String, List<String>> refsMap;
  final Map<String, List<String>> backfillTargets;

  const MediaAuditResult({
    required this.totalCount,
    required this.referencedCount,
    required this.orphanItems,
    required this.recentSkippedCount,
    required this.reclaimableBytes,
    required this.refsMap,
    required this.backfillTargets,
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
    );
  }
}

bool _sameStringList(List<String>? a, List<String> b) {
  if (a == null || a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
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
  final allMediaIds = {for (final item in mediaItems) item.id};
  final rawOrphans = findOrphanedMediaIds(
    allMediaIds: allMediaIds,
    allDocs: [for (final d in docList) d.data],
    allRevisions: allRevisions,
  );
  final refsMap = computeMediaRefsMap(docList);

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
      final expectedRefs = refsMap[item.id] ?? const <String>[];
      if (expectedRefs.isNotEmpty && !_sameStringList(item.refs, expectedRefs)) {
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
  );
}
