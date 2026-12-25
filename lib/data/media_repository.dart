// Storage of optional item images (see lib/domain/media.dart).
//
// The project is on the Firebase Spark plan, where Cloud Storage for Firebase
// cannot be provisioned, so images uploaded from a device are stored INLINE in
// Firestore: `media/{mediaId}` = {dataBase64, contentType, w, h, bytes,
// createdAt, createdBy}. Content docs only hold a small `image` map, so lists
// never download image bytes.
//
// Switching to Cloud Storage after a Blaze upgrade: see ADR-017 in
// docs/memory-bank/10-decisions-and-history.md.

import 'dart:async' show TimeoutException;
import 'dart:convert';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../domain/media.dart';
import 'base64_decode_web.dart' if (dart.library.isolate) 'base64_decode_io.dart';
import 'firestore_timeout.dart';

/// A resized + compressed image ready to be stored.
class EncodedImage {
  final Uint8List bytes;
  final String contentType;
  final int w, h;
  const EncodedImage(this.bytes, this.contentType, this.w, this.h);
  int get length => bytes.length;
}

/// Where uploaded images live. The public UI only needs [load] (inline
/// images); url / storage images are rendered straight from their URL.
abstract class MediaRepository {
  /// Value written to `image.source` for uploads.
  String get source;

  /// Inline image bytes, or null when the media doc is missing / unreadable.
  Future<Uint8List?> load(String mediaId);

  /// Stores [img] and returns the `image` map to put on the content doc.
  /// When [initialRef] (`<collection>/<docId>`) is provided, seeds `refs`
  /// with `[initialRef]`; otherwise initializes `refs: []`.
  Future<MediaImage> upload(EncodedImage img, {String alt = '', String? initialRef});

  /// Deletes a stored image only when it is unreferenced (used for uncommitted
  /// upload rollback and Owner Orphan Sweep cleanup). Throws
  /// [MediaReferencedException] if `refs` is non-empty or any committed
  /// document / `admin_revisions` snapshot references [mediaId].
  Future<void> delete(String mediaId);

  /// Batch-deletes unreferenced media documents. When [committedRefsSnapshot]
  /// is omitted, scans all [mediaContentCollections] and `admin_revisions`
  /// once for the whole batch. Each candidate absent from the committed
  /// snapshot runs a single atomic transaction verifying `refs` is empty (or
  /// absent for legacy docs) before deleting.
  Future<({Set<String> deleted, Set<String> skippedReferenced})> deleteUnreferencedBatch(
    Iterable<String> mediaIds, {
    Map<String, List<String>>? committedRefsSnapshot,
  });

  /// True when [mediaId] can accept [docPath] in `refs` (legacy ref-less doc,
  /// already contains [docPath], or `refs.length < MediaLimits.maxRefs`).
  Future<bool> canAddRef(String mediaId, String? docPath);

  /// Adds [docPath] (`<collection>/<docId>`) to `media/{mediaId}.refs`.
  /// No-op for legacy docs without an explicit `refs` list (they stay
  /// untracked, and so never auto-deleted, until the owner sweep backfills
  /// them). Idempotent when [docPath] is already present; throws
  /// [MediaRefLimitException] when `refs` is already at [MediaLimits.maxRefs].
  Future<void> addRef(String mediaId, String docPath);

  /// Removes [docPath] from `media/{mediaId}.refs` and returns the remaining
  /// ref count, or `null` when `media/{mediaId}` is missing or a legacy doc
  /// without an explicit `refs` list.
  Future<int?> removeRef(String mediaId, String docPath);

  /// Releases [docPath] from `media/{mediaId}.refs` and deletes `media/{mediaId}`
  /// only when it has an explicit `refs` list that becomes empty AND no
  /// committed document or `admin_revisions` snapshot references it. Legacy
  /// docs without `refs` are never auto-deleted. Returns `true` if deleted.
  Future<bool> releaseDocMediaRef(String mediaId, String docPath);

  /// Batch version of [releaseDocMediaRef]: removes [docPath] from each
  /// media document's explicit `refs` list and shares a single scan of
  /// [mediaContentCollections] and `admin_revisions` across all candidates
  /// whose `refs` became empty. Legacy docs without `refs` are never
  /// auto-deleted. Returns the set of deleted media IDs.
  Future<Set<String>> releaseDocMediaRefs(Iterable<String> mediaIds, String docPath);

  /// Overwrites `media/{mediaId}.refs` (deduplicated; throws
  /// [MediaRefLimitException] if unique refs exceed [MediaLimits.maxRefs]) for
  /// Owner Orphan Sweep legacy backfill.
  Future<void> setRefs(String mediaId, List<String> refs);

  /// Lists uploaded `media/` documents ordered by `createdAt` descending.
  /// When [decodePreviews] is `false`, skips Base64 preview decoding and leaves
  /// [MediaListItem.previewBytes] as `null` without populating [MediaCache].
  Future<MediaPage> listPage({
    int limit = 12,
    String? startAfterId,
    bool decodePreviews = true,
  });
}

enum _BatchDeleteOutcome { deleted, referenced, missing }

/// Spark-plan implementation: base64 bytes in Firestore `media/{mediaId}`.
class FirestoreMediaRepository implements MediaRepository {
  final FirebaseFirestore db;

  /// Email (or uid) of the signed-in admin, stored as `createdBy`.
  final String Function() actor;
  final Uint8List? Function(Map<String, dynamic>?) decodeDoc;
  final Duration cacheTimeout;
  final Duration serverTimeout;
  final Duration readTimeout;
  final Duration writeTimeout;
  final Map<String, DocumentSnapshot<Map<String, dynamic>>> _pageCursors = {};
  Future<({Map<String, List<String>> refs, Set<String> protectedIds, bool complete})>? _inFlightRefsScan;
  FirestoreMediaRepository(
    this.db,
    this.actor, {
    this.decodeDoc = decodeMediaDoc,
    this.cacheTimeout = mediaCacheReadTimeout,
    this.serverTimeout = mediaServerReadTimeout,
    this.readTimeout = defaultFirestoreOperationTimeout,
    this.writeTimeout = defaultFirestoreOperationTimeout,
  });

  Future<T> _txRead<T>(TransactionHandler<T> handler) => withFirestoreReadTimeout(
        db.runTransaction<T>(handler, timeout: readTimeout),
        timeout: readTimeout,
      );

  Future<T> _txWrite<T>(
    TransactionHandler<T> handler, {
    String? operationId,
    String? operationLabel,
  }) =>
      withFirestoreWriteTimeout(
        db.runTransaction<T>(handler, timeout: writeTimeout),
        timeout: writeTimeout,
        operationId: operationId,
        operationLabel: operationLabel,
      );

  @override
  String get source => MediaSource.inline;

  @override
  Future<Uint8List?> load(String mediaId) => _loadMediaCacheFirst(
        db,
        mediaId,
        cacheTimeout: cacheTimeout,
        serverTimeout: serverTimeout,
      );

  @override
  Future<MediaImage> upload(EncodedImage img, {String alt = '', String? initialRef}) async {
    if (validateMediaBytes(img.length) != null) throw const ImageTooLargeException();
    final ref = db.collection('media').doc();
    final hasRef = initialRef != null && initialRef.isNotEmpty;
    await withFirestoreWriteTimeout(
      ref.set({
        'dataBase64': base64Encode(img.bytes),
        'contentType': img.contentType,
        'w': img.w,
        'h': img.h,
        'bytes': img.length,
        'createdAt': FieldValue.serverTimestamp(),
        'createdBy': actor(),
        'refs': hasRef ? [initialRef] : const <String>[],
      }),
      timeout: writeTimeout,
      operationId: ref.id,
      operationLabel: 'media.upload',
    );
    MediaCache.instance.put(ref.id, img.bytes);
    return MediaImage(source: MediaSource.inline, mediaId: ref.id, alt: alt, w: img.w, h: img.h);
  }

  /// Scans all 10 [mediaContentCollections], best-effort
  /// [ownerMediaContentCollections], and `admin_revisions` once and returns
  /// deduplicated committed references keyed by `mediaId`, protected IDs
  /// (including unattributable revisions), and scan completeness. Concurrent
  /// callers share the same in-flight scan (ADR-204).
  Future<({Map<String, List<String>> refs, Set<String> protectedIds, bool complete})>
      _scanCommittedMediaRefsWithStatus() async {
    final inFlight = _inFlightRefsScan;
    if (inFlight != null) return inFlight;
    final scan = _runCommittedMediaRefsScan();
    _inFlightRefsScan = scan;
    try {
      return await scan;
    } finally {
      if (identical(_inFlightRefsScan, scan)) _inFlightRefsScan = null;
    }
  }

  Future<QuerySnapshot<Map<String, dynamic>>?> _getOwnerCollectionOrNull(String col) async {
    try {
      return await withFirestoreReadTimeout(db.collection(col).get(), timeout: readTimeout);
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') return null;
      rethrow;
    }
  }

  Future<({QuerySnapshot<Map<String, dynamic>> snap, bool complete})> _getReadableRevisions() async {
    try {
      return (
        snap: await withFirestoreReadTimeout(db.collection('admin_revisions').get(), timeout: readTimeout),
        complete: true,
      );
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      return (
        snap: await withFirestoreReadTimeout(
          db.collection('admin_revisions').where('collection', isNotEqualTo: 'donations').get(),
          timeout: readTimeout,
        ),
        complete: false,
      );
    }
  }

  Future<({Map<String, List<String>> refs, Set<String> protectedIds, bool complete})>
      _runCommittedMediaRefsScan() async {
    final found = <String, List<String>>{};
    final seen = <String, Set<String>>{};
    final protectedIds = <String>{};
    void record(String mediaId, String ref) {
      protectedIds.add(mediaId);
      final set = seen.putIfAbsent(mediaId, () => <String>{});
      if (set.add(ref)) {
        found.putIfAbsent(mediaId, () => <String>[]).add(ref);
      }
    }

    late List<QuerySnapshot<Map<String, dynamic>>> colSnaps;
    late List<QuerySnapshot<Map<String, dynamic>>?> ownerSnaps;
    await Future.wait([
      Future.wait([
        for (final col in mediaContentCollections)
          withFirestoreReadTimeout(db.collection(col).get(), timeout: readTimeout),
      ]).then((v) => colSnaps = v),
      Future.wait([
        for (final col in ownerMediaContentCollections) _getOwnerCollectionOrNull(col),
      ]).then((v) => ownerSnaps = v),
    ]);
    // Read revisions strictly after content collections so a concurrent save
    // that atomically moves a media reference from a content document into its
    // revision is observed in at least one of the two reads.
    final revRes = await _getReadableRevisions();

    void recordDocs(String col, QuerySnapshot<Map<String, dynamic>> snap) {
      for (final d in snap.docs) {
        final mediaIds = extractDocMediaIds(d.data());
        if (mediaIds.isEmpty) continue;
        final ref = canonicalMediaRef(col, d.id);
        for (final mid in mediaIds) {
          record(mid, ref);
        }
      }
    }

    for (var i = 0; i < mediaContentCollections.length; i++) {
      recordDocs(mediaContentCollections[i], colSnaps[i]);
    }
    var complete = revRes.complete;
    for (var i = 0; i < ownerMediaContentCollections.length; i++) {
      final snap = ownerSnaps[i];
      if (snap == null) {
        complete = false;
      } else {
        recordDocs(ownerMediaContentCollections[i], snap);
      }
    }
    for (final r in revRes.snap.docs) {
      final data = r.data();
      final mediaIds = _extractAllRevisionMediaIds(data);
      if (mediaIds.isEmpty) continue;
      final col = data['collection'];
      final docId = data['docId'];
      final validOwnerRef = col is String &&
          allMediaContentCollections.contains(col) &&
          docId is String &&
          docId.isNotEmpty;
      if (validOwnerRef) {
        final ref = canonicalMediaRef(col, docId);
        for (final mid in mediaIds) {
          record(mid, ref);
        }
      } else {
        // Protect unattributable revision media from deletion without emitting
        // invalid 'admin_revisions/<id>' backfill refs (disallowed by rules).
        protectedIds.addAll(mediaIds);
      }
    }
    return (refs: found, protectedIds: protectedIds, complete: complete);
  }

  @override
  Future<void> delete(String mediaId) async {
    final ref = db.doc('media/$mediaId');
    final needsScan = await _txRead<bool>((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return false;
      final data = snap.data();
      if (data != null && data['refs'] is List && (data['refs'] as List).isNotEmpty) {
        throw MediaReferencedException(mediaId);
      }
      return true;
    });
    if (!needsScan) return;

    final scan = await _scanCommittedMediaRefsWithStatus();
    if (!scan.complete ||
        scan.protectedIds.contains(mediaId) ||
        (scan.refs[mediaId] ?? const <String>[]).isNotEmpty) {
      throw MediaReferencedException(mediaId);
    }

    await _txWrite<void>(
      (tx) async {
        final snap = await tx.get(ref);
        if (!snap.exists) return;
        final data = snap.data();
        if (data != null && data['refs'] is List && (data['refs'] as List).isNotEmpty) {
          throw MediaReferencedException(mediaId);
        }
        tx.delete(ref);
      },
      operationId: mediaId,
      operationLabel: 'media.delete',
    );
    MediaCache.instance.evict(mediaId);
    _pageCursors.remove(mediaId);
  }

  @override
  Future<({Set<String> deleted, Set<String> skippedReferenced})> deleteUnreferencedBatch(
    Iterable<String> mediaIds, {
    Map<String, List<String>>? committedRefsSnapshot,
    bool committedRefsComplete = false,
  }) async {
    final uniqueIds = <String>[];
    final seen = <String>{};
    for (final id in mediaIds) {
      if (id.isNotEmpty && seen.add(id)) uniqueIds.add(id);
    }
    if (uniqueIds.isEmpty) {
      return (deleted: <String>{}, skippedReferenced: <String>{});
    }

    final scan = committedRefsSnapshot != null
        ? (refs: committedRefsSnapshot, protectedIds: const <String>{}, complete: committedRefsComplete)
        : await _scanCommittedMediaRefsWithStatus();
    final committedRefs = scan.refs;
    final deleted = <String>{};
    final skippedReferenced = <String>{};
    final toDelete = <String>[];
    for (final mediaId in uniqueIds) {
      if (scan.protectedIds.contains(mediaId) || committedRefs[mediaId]?.isNotEmpty == true) {
        skippedReferenced.add(mediaId);
      } else {
        toDelete.add(mediaId);
      }
    }

    for (var i = 0; i < toDelete.length; i += 20) {
      final end = (i + 20) > toDelete.length ? toDelete.length : i + 20;
      final chunk = toDelete.sublist(i, end);
      await Future.wait([
        for (final mediaId in chunk)
          () async {
            final ref = db.doc('media/$mediaId');
            final outcome = await _txWrite<_BatchDeleteOutcome>(
              (tx) async {
                final snap = await tx.get(ref);
                if (!snap.exists) return _BatchDeleteOutcome.missing;
                final data = snap.data();
                final hasRefsField = data != null && data['refs'] is List;
                if (hasRefsField && (data['refs'] as List).isNotEmpty) {
                  return _BatchDeleteOutcome.referenced;
                }
                // Legacy images without a `refs` array require a complete scan
                // (including owner-only collections & revisions) before deletion.
                if (!hasRefsField && !scan.complete) {
                  return _BatchDeleteOutcome.referenced;
                }
                tx.delete(ref);
                return _BatchDeleteOutcome.deleted;
              },
              operationId: mediaId,
              operationLabel: 'media.deleteUnreferencedBatch',
            );
            if (outcome == _BatchDeleteOutcome.deleted) {
              deleted.add(mediaId);
              MediaCache.instance.evict(mediaId);
              _pageCursors.remove(mediaId);
            } else if (outcome == _BatchDeleteOutcome.referenced) {
              skippedReferenced.add(mediaId);
            }
          }(),
      ]);
    }
    return (deleted: deleted, skippedReferenced: skippedReferenced);
  }

  @override
  Future<bool> canAddRef(String mediaId, String? docPath) {
    final ref = db.doc('media/$mediaId');
    return _txRead<bool>((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) return true;
      final data = snap.data();
      if (data == null || data['refs'] is! List) return true;
      final current = [
        for (final r in data['refs'] as List)
          if (r is String) r,
      ];
      if (docPath != null && docPath.isNotEmpty && current.contains(docPath)) return true;
      return current.length < MediaLimits.maxRefs;
    });
  }

  @override
  Future<void> addRef(String mediaId, String docPath) async {
    if (docPath.isEmpty) return;
    final ref = db.doc('media/$mediaId');
    await _txWrite<void>(
      (tx) async {
        final snap = await tx.get(ref);
        if (!snap.exists) return;
        final data = snap.data();
        // Legacy doc with no explicit `refs` list: other docs may still use it
        // without being listed, so seeding `refs: [docPath]` here would let a
        // later release delete a photo those docs still show. Leave it ref-less
        // until the Owner Orphan Sweep backfills complete refs.
        if (data == null || data['refs'] is! List) return;
        final current = [
          for (final r in data['refs'] as List)
            if (r is String) r,
        ];
        if (current.contains(docPath)) return;
        if (current.length >= MediaLimits.maxRefs) {
          throw MediaRefLimitException(mediaId);
        }
        tx.update(ref, {'refs': [...current, docPath]});
      },
      operationId: mediaId,
      operationLabel: 'media.addRef',
    );
  }

  @override
  Future<int?> removeRef(String mediaId, String docPath) {
    final ref = db.doc('media/$mediaId');
    return _txWrite<int?>(
      (tx) async {
        final snap = await tx.get(ref);
        if (!snap.exists) return null;
        final data = snap.data();
        if (data == null || !data.containsKey('refs') || data['refs'] is! List) {
          return null;
        }
        final current = [
          for (final r in data['refs'] as List)
            if (r is String) r,
        ];
        final next = [
          for (final r in current)
            if (r != docPath) r,
        ];
        if (next.length != current.length) {
          tx.update(ref, {'refs': next});
        }
        return next.length;
      },
      operationId: mediaId,
      operationLabel: 'media.removeRef',
    );
  }

  @override
  Future<bool> releaseDocMediaRef(String mediaId, String docPath) async {
    final deleted = await releaseDocMediaRefs([mediaId], docPath);
    return deleted.contains(mediaId);
  }

  DocumentReference<Map<String, dynamic>>? _revisionRefForDocPath(String docPath) {
    final parts = docPath.split('/');
    if (parts.length != 2) return null;
    final col = parts[0];
    final id = parts[1];
    if (col.isEmpty || id.isEmpty) return null;
    if (col == 'contact_messages') return null;
    return db.doc('admin_revisions/${col}__$id');
  }

  Future<List<String>> _detachDocMediaRefs(
    List<String> uniqueIds,
    String docPath,
    DocumentReference<Map<String, dynamic>>? revRef,
  ) async {
    final emptyCandidates = <String>[];
    await Future.wait([
      for (final mediaId in uniqueIds)
        () async {
          final mediaRef = db.doc('media/$mediaId');
          final needsScan = await _txWrite<bool>(
            (tx) async {
              final snap = await tx.get(mediaRef);
              if (!snap.exists) return false;
              final data = snap.data();
              if (data == null || !data.containsKey('refs') || data['refs'] is! List) {
                // Legacy doc with no explicit `refs` field: never auto-delete on edit/delete.
                return false;
              }
              final current = [
                for (final r in data['refs'] as List)
                  if (r is String) r,
              ];
              final next = [
                for (final r in current)
                  if (r != docPath) r,
              ];
              if (next.isNotEmpty) {
                if (next.length != current.length) tx.update(mediaRef, {'refs': next});
                return false;
              }
              if (revRef != null) {
                final revSnap = await tx.get(revRef);
                if (revSnap.exists && _revisionDataReferencesMedia(revSnap.data(), mediaId)) {
                  if (next.length != current.length) tx.update(mediaRef, {'refs': next});
                  return false;
                }
              }
              if (next.length != current.length) tx.update(mediaRef, {'refs': next});
              return true;
            },
            operationId: mediaId,
            operationLabel: 'media.detachRef',
          );
          if (needsScan) emptyCandidates.add(mediaId);
        }(),
    ]);
    return emptyCandidates;
  }

  Future<Set<String>> _deleteEmptyMediaCandidates(
    List<String> emptyCandidates,
    Map<String, List<String>> committedRefsMap,
    DocumentReference<Map<String, dynamic>>? revRef, {
    Set<String> protectedIds = const <String>{},
  }) async {
    final deleted = <String>{};
    await Future.wait([
      for (final mediaId in emptyCandidates)
        () async {
          final mediaRef = db.doc('media/$mediaId');
          final committedRefs = committedRefsMap[mediaId] ?? const <String>[];
          final isProtected = protectedIds.contains(mediaId);
          final didDelete = await _txWrite<bool>(
            (tx) async {
              final snap = await tx.get(mediaRef);
              if (!snap.exists) return false;
              final data = snap.data();
              if (data == null || !data.containsKey('refs') || data['refs'] is! List) return false;
              final current = [
                for (final r in data['refs'] as List)
                  if (r is String) r,
              ];
              if (current.isNotEmpty) return false;
              if (committedRefs.isNotEmpty) {
                if (committedRefs.length <= MediaLimits.maxRefs) {
                  tx.update(mediaRef, {'refs': committedRefs});
                }
                return false;
              }
              if (isProtected) return false;
              if (revRef != null) {
                final revSnap = await tx.get(revRef);
                if (revSnap.exists && _revisionDataReferencesMedia(revSnap.data(), mediaId)) {
                  return false;
                }
              }
              tx.delete(mediaRef);
              return true;
            },
            operationId: mediaId,
            operationLabel: 'media.deleteEmpty',
          );
          if (didDelete) {
            deleted.add(mediaId);
            MediaCache.instance.evict(mediaId);
            _pageCursors.remove(mediaId);
          }
        }(),
    ]);
    return deleted;
  }

  @override
  Future<Set<String>> releaseDocMediaRefs(Iterable<String> mediaIds, String docPath) =>
      releaseMultiDocMediaRefs({docPath: mediaIds});

  /// Releases [mediaIdsByDocPath] across multiple documents while sharing a
  /// single 11-collection `_scanCommittedMediaRefsWithStatus` pass across all
  /// candidates whose `refs` became empty (ADR-204). An incomplete scan
  /// prevents deletion and subsequent backfill rewrites, but does not roll back
  /// `refs` removals already applied by `_detachDocMediaRefs`.
  Future<Set<String>> releaseMultiDocMediaRefs(Map<String, Iterable<String>> mediaIdsByDocPath) async {
    final emptyByDoc = <String, List<String>>{};
    for (final entry in mediaIdsByDocPath.entries) {
      final uniqueIds = <String>[];
      final seen = <String>{};
      for (final id in entry.value) {
        if (id.isNotEmpty && seen.add(id)) uniqueIds.add(id);
      }
      if (uniqueIds.isEmpty) continue;
      final empty = await _detachDocMediaRefs(
        uniqueIds,
        entry.key,
        _revisionRefForDocPath(entry.key),
      );
      if (empty.isNotEmpty) emptyByDoc[entry.key] = empty;
    }
    if (emptyByDoc.isEmpty) return <String>{};

    final scan = await _scanCommittedMediaRefsWithStatus();
    if (!scan.complete) return <String>{};
    final deleted = <String>{};
    for (final entry in emptyByDoc.entries) {
      deleted.addAll(
        await _deleteEmptyMediaCandidates(
          entry.value,
          scan.refs,
          _revisionRefForDocPath(entry.key),
          protectedIds: scan.protectedIds,
        ),
      );
    }
    return deleted;
  }

  @override
  Future<void> setRefs(String mediaId, List<String> refs) async {
    final deduped = <String>[];
    final seen = <String>{};
    for (final r in refs) {
      if (r.isNotEmpty && seen.add(r)) deduped.add(r);
    }
    if (deduped.length > MediaLimits.maxRefs) {
      throw MediaRefLimitException(mediaId);
    }
    final ref = db.doc('media/$mediaId');
    await _txWrite<void>(
      (tx) async {
        final snap = await tx.get(ref);
        if (!snap.exists) return;
        tx.update(ref, {'refs': deduped});
      },
      operationId: mediaId,
      operationLabel: 'media.setRefs',
    );
  }

  @override
  Future<MediaPage> listPage({
    int limit = 12,
    String? startAfterId,
    bool decodePreviews = true,
  }) async {
    final pageSize = limit < 1 ? 1 : limit;
    Query<Map<String, dynamic>> q = db
        .collection('media')
        .orderBy('createdAt', descending: true)
        .limit(pageSize + 1);
    if (startAfterId != null && startAfterId.isNotEmpty) {
      final DocumentSnapshot<Map<String, dynamic>> cursor = _pageCursors[startAfterId] ??
          await withFirestoreReadTimeout(db.doc('media/$startAfterId').get(), timeout: readTimeout);
      if (cursor.exists) {
        q = q.startAfterDocument(cursor);
      }
    }
    final snap = await withFirestoreReadTimeout(q.get(), timeout: readTimeout);
    final docs = snap.docs;
    final hasMore = docs.length > pageSize;
    final pageDocs = hasMore ? docs.sublist(0, pageSize) : docs;
    if (_pageCursors.length > 200) _pageCursors.clear();
    final items = <MediaListItem>[];
    for (final d in pageDocs) {
      _pageCursors[d.id] = d;
      final data = d.data();
      final decoded = decodePreviews
          ? (identical(decodeDoc, decodeMediaDoc)
              ? await decodeMediaDocAsync(data)
              : decodeDoc(data))
          : null;
      if (decoded != null && decoded.isNotEmpty) {
        MediaCache.instance.put(d.id, decoded);
      }
      items.add(_mediaListItemFromDoc(d.id, data, decoded));
    }
    final nextCursor = hasMore && pageDocs.isNotEmpty ? pageDocs.last.id : null;
    return (items: items, nextCursor: nextCursor, hasMore: hasMore);
  }
}

Set<String> _extractAllRevisionMediaIds(Map<String, dynamic>? revData) {
  if (revData == null) return const <String>{};
  final ids = <String>{...extractDocMediaIds(revData)};
  void addFromMap(Object? raw) {
    if (raw is! Map) return;
    ids.addAll(extractDocMediaIds({for (final e in raw.entries) '${e.key}': e.value}));
  }

  addFromMap(revData['previous']);
  addFromMap(revData['pendingPreRevert']);
  return ids;
}

bool _revisionDataReferencesMedia(Map<String, dynamic>? revData, String mediaId) {
  if (revData == null) return false;
  bool hasInMap(Object? raw) {
    if (raw is! Map) return false;
    return extractDocMediaIds({for (final e in raw.entries) '${e.key}': e.value}).contains(mediaId);
  }

  return hasInMap(revData['previous']) || hasInMap(revData['pendingPreRevert']);
}

MediaListItem _mediaListItemFromDoc(String id, Map<String, dynamic> data, Uint8List? decoded) {
  int? optInt(Object? v) => v is int ? v : (v is num ? v.toInt() : null);
  final rawCreated = data['createdAt'];
  DateTime? createdAt;
  if (rawCreated is Timestamp) {
    createdAt = rawCreated.toDate();
  } else if (rawCreated is DateTime) {
    createdAt = rawCreated;
  } else if (rawCreated is String) {
    createdAt = DateTime.tryParse(rawCreated);
  }
  final rawRefs = data['refs'];
  final refs = data.containsKey('refs') && rawRefs is List
      ? [
          for (final r in rawRefs)
            if (r is String) r,
        ]
      : null;
  final b64 = data['dataBase64'];
  final bytes = optInt(data['bytes']) ??
      decoded?.length ??
      (b64 is String ? (b64.length * 3) ~/ 4 : 0);
  return MediaListItem(
    id: id,
    w: optInt(data['w']),
    h: optInt(data['h']),
    bytes: bytes,
    createdAt: createdAt,
    createdBy: data['createdBy'] is String ? data['createdBy'] as String : '',
    refs: refs,
    previewBytes: decoded,
  );
}

/// Bounded timeout for the local Firestore `Source.cache` probe before falling
/// back to the network/default read (ADR-203).
const Duration mediaCacheReadTimeout = Duration(seconds: 3);

/// Bounded timeout for the fallback Firestore `media/{mediaId}` read (ADR-203).
const Duration mediaServerReadTimeout = Duration(seconds: 10);

/// Reads inline `media/{mediaId}` from local Firestore cache first, falling
/// back to the default source only when missing, invalid, or timed out so
/// offline/lie-fi boots render cached photos immediately and never hang.
Future<Uint8List?> _loadMediaCacheFirst(
  FirebaseFirestore db,
  String mediaId, {
  Duration cacheTimeout = mediaCacheReadTimeout,
  Duration serverTimeout = mediaServerReadTimeout,
}) async {
  final ref = db.doc('media/$mediaId');
  try {
    final cached = await ref.get(const GetOptions(source: Source.cache)).timeout(cacheTimeout);
    final bytes = await decodeMediaDocAsync(cached.data());
    if (bytes != null && bytes.isNotEmpty) return bytes;
  } catch (_) {
    // Cache miss, timeout, or unavailable throws in persistence mode; fall back to default.
  }
  try {
    final d = await ref.get().timeout(serverTimeout);
    return await decodeMediaDocAsync(d.data());
  } on TimeoutException {
    return null;
  }
}

/// Base64 character threshold (~32 KB decoded) above which [decodeMediaDocAsync]
/// offloads decoding via [decodeBase64OffThread].
const int mediaAsyncDecodeCharThreshold = 44000;

/// Async counterpart of [decodeMediaDoc]: decodes small payloads inline and
/// offloads payloads above [mediaAsyncDecodeCharThreshold] off the UI isolate
/// on native builds (or yields to the event loop on web).
Future<Uint8List?> decodeMediaDocAsync(Map<String, dynamic>? data) async {
  final b64 = data?['dataBase64'];
  final type = data?['contentType'];
  if (b64 is! String || b64.isEmpty || !MediaLimits.contentTypes.contains(type)) return null;
  if (b64.length <= mediaAsyncDecodeCharThreshold) {
    try {
      return base64Decode(b64);
    } on FormatException {
      return null;
    }
  }
  return decodeBase64OffThread(b64);
}

/// Bytes of a `media/{id}` document, or null when it is not a valid image.
Uint8List? decodeMediaDoc(Map<String, dynamic>? data) {
  final b64 = data?['dataBase64'];
  final type = data?['contentType'];
  if (b64 is! String || b64.isEmpty || !MediaLimits.contentTypes.contains(type)) return null;
  try {
    return base64Decode(b64);
  } on FormatException {
    return null;
  }
}

/// Read-only Spark-plan media loader for the public UI (`media/{id}`).
/// Refuses mutations so public bootstrap never carries `FirebaseAuth` or risks
/// writing media documents with an empty `createdBy`.
class ReadOnlyMediaRepository implements MediaRepository {
  final FirebaseFirestore db;
  final Duration cacheTimeout;
  final Duration serverTimeout;
  const ReadOnlyMediaRepository(
    this.db, {
    this.cacheTimeout = mediaCacheReadTimeout,
    this.serverTimeout = mediaServerReadTimeout,
  });

  @override
  String get source => MediaSource.inline;

  @override
  Future<Uint8List?> load(String mediaId) => _loadMediaCacheFirst(
        db,
        mediaId,
        cacheTimeout: cacheTimeout,
        serverTimeout: serverTimeout,
      );

  @override
  Future<MediaImage> upload(EncodedImage img, {String alt = '', String? initialRef}) =>
      throw UnsupportedError('ReadOnlyMediaRepository cannot upload media.');

  @override
  Future<void> delete(String mediaId) =>
      throw UnsupportedError('ReadOnlyMediaRepository cannot delete media.');

  @override
  Future<({Set<String> deleted, Set<String> skippedReferenced})> deleteUnreferencedBatch(
    Iterable<String> mediaIds, {
    Map<String, List<String>>? committedRefsSnapshot,
  }) =>
      throw UnsupportedError('ReadOnlyMediaRepository cannot delete media.');

  @override
  Future<bool> canAddRef(String mediaId, String? docPath) =>
      throw UnsupportedError('ReadOnlyMediaRepository cannot update media refs.');

  @override
  Future<void> addRef(String mediaId, String docPath) =>
      throw UnsupportedError('ReadOnlyMediaRepository cannot update media refs.');

  @override
  Future<int?> removeRef(String mediaId, String docPath) =>
      throw UnsupportedError('ReadOnlyMediaRepository cannot update media refs.');

  @override
  Future<bool> releaseDocMediaRef(String mediaId, String docPath) =>
      throw UnsupportedError('ReadOnlyMediaRepository cannot release media refs.');

  @override
  Future<Set<String>> releaseDocMediaRefs(Iterable<String> mediaIds, String docPath) =>
      throw UnsupportedError('ReadOnlyMediaRepository cannot release media refs.');

  @override
  Future<void> setRefs(String mediaId, List<String> refs) =>
      throw UnsupportedError('ReadOnlyMediaRepository cannot update media refs.');

  @override
  Future<MediaPage> listPage({
    int limit = 12,
    String? startAfterId,
    bool decodePreviews = true,
  }) =>
      throw UnsupportedError('ReadOnlyMediaRepository cannot list media.');
}

/// Public read-only media backend.
MediaRepository createPublicMediaRepository(FirebaseFirestore db) => ReadOnlyMediaRepository(db);

/// Writable admin media backend.
MediaRepository createMediaRepository(
  FirebaseFirestore db,
  String Function() actor, {
  Duration readTimeout = defaultFirestoreOperationTimeout,
  Duration writeTimeout = defaultFirestoreOperationTimeout,
}) =>
    FirestoreMediaRepository(
      db,
      actor,
      readTimeout: readTimeout,
      writeTimeout: writeTimeout,
    );

class ImageTooLargeException implements Exception {
  const ImageTooLargeException();
  @override
  String toString() => 'Image is still larger than ${MediaLimits.maxBytes ~/ 1000} KB after compression.';
}

class ImageDecodeException implements Exception {
  const ImageDecodeException();
  @override
  String toString() => 'Not a supported image.';
}

class MediaRefLimitException implements Exception {
  final String mediaId;
  const MediaRefLimitException(this.mediaId);
  @override
  String toString() => 'Media $mediaId has reached the maximum of ${MediaLimits.maxRefs} references.';
}

class MediaReferencedException implements Exception {
  final String mediaId;
  const MediaReferencedException(this.mediaId);
  @override
  String toString() => 'Media $mediaId is still referenced and cannot be deleted.';
}

/// In-memory cache of inline image bytes, keyed by media id, so each image is
/// fetched once per session even when several cards / the viewer show it.
class MediaCache {
  final int capacity;
  MediaCache({this.capacity = 60});

  final _entries = <String, Future<Uint8List?>>{};

  /// Shared app-wide instance.
  static final instance = MediaCache();

  void _evictIfSame(String mediaId, Future<Uint8List?> target) {
    if (identical(_entries[mediaId], target)) {
      _entries.remove(mediaId);
    }
  }

  Future<Uint8List?> get(String mediaId, Future<Uint8List?> Function(String) loader) {
    final hit = _entries.remove(mediaId);
    if (hit != null) {
      _entries[mediaId] = hit; // most recently used last
      return hit;
    }
    late final Future<Uint8List?> f;
    f = loader(mediaId).then<Uint8List?>(
      (bytes) {
        if (bytes == null || bytes.isEmpty) {
          _evictIfSame(mediaId, f); // allow retry after null/empty resolution
          return null;
        }
        return bytes;
      },
      onError: (Object _) {
        _evictIfSame(mediaId, f); // retry on the next request
        return null;
      },
    );
    _entries[mediaId] = f;
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
    return f;
  }

  void put(String mediaId, Uint8List bytes) {
    _entries.remove(mediaId);
    _entries[mediaId] = Future<Uint8List?>.value(bytes);
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
  }

  bool contains(String mediaId) => _entries.containsKey(mediaId);
  int get length => _entries.length;
  void evict(String mediaId) => _entries.remove(mediaId);
  void clear() => _entries.clear();
}
