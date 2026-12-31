import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../domain/contact_categories.dart';
import '../domain/revisions.dart';
import 'content_repository.dart';
import 'firestore_timeout.dart';
import 'media_repository.dart';

/// Thrown when an admin attempts to save a document that another admin
/// modified or deleted since it was loaded into the editor.
class StaleDocumentException implements Exception {
  final String path;
  const StaleDocumentException(this.path);

  @override
  String toString() => 'StaleDocumentException($path)';
}

/// Thrown when a multi-chunk batch fails after committing [committed] of [total] ops.
class PartialBatchException implements Exception {
  final int committed;
  final int total;
  final Object cause;
  const PartialBatchException({required this.committed, required this.total, required this.cause});
  @override
  String toString() => 'PartialBatchException($committed/$total: $cause)';
}

/// Thrown when an admin action would leave zero active non-expired owners.
class LastOwnerException implements Exception {
  const LastOwnerException();
  @override
  String toString() => 'LastOwnerException';
}

/// Thrown when creating an `admins/{uid}` document that already exists.
class AdminUidExistsException implements Exception {
  const AdminUidExistsException();
  @override
  String toString() => 'AdminUidExistsException';
}

Never _rethrowPartial(int committed, int total, Object error, StackTrace st) {
  final done = committed + (error is PartialBatchException ? error.committed : 0);
  final cause = error is PartialBatchException ? error.cause : error;
  if (done > 0) Error.throwWithStackTrace(PartialBatchException(committed: done, total: total, cause: cause), st);
  Error.throwWithStackTrace(error, st);
}

DateTime? parseAdminExpiresAt(Object? raw) =>
    raw is DateTime ? raw.toUtc() : (raw is Timestamp ? raw.toDate().toUtc() : null);

bool isActiveOwnerDoc(Map<String, dynamic>? data, DateTime nowUtc) {
  if (data == null || data['role'] != AdminRoles.owner || data['active'] == false) return false;
  final expiresAt = parseAdminExpiresAt(data['expiresAt']);
  return expiresAt == null || nowUtc.toUtc().isBefore(expiresAt);
}

bool wouldLeaveZeroActiveOwners(
  Map<String, Map<String, dynamic>?> currentByPath, {
  required String targetPath,
  Map<String, dynamic>? patch,
  bool delete = false,
  required DateTime nowUtc,
}) =>
    !currentByPath.entries.any((e) {
      final eff = e.key == targetPath ? (delete ? null : {...?e.value, ...?patch}) : e.value;
      return isActiveOwnerDoc(eff, nowUtc);
    });

/// True when both [a] and [b] are null or represent the same instant.
bool sameTimestamp(DateTime? a, DateTime? b) {
  if (a == null || b == null) return a == b;
  return a.isAtSameMomentAs(b);
}

/// True when [current] (read inside a [AdminBackend.saveDocsFresh] transaction)
/// no longer matches the loaded state ([expectedExists] and [expectedUpdatedAt]).
bool isStaleDoc(
  Map<String, dynamic>? current, {
  required bool expectedExists,
  required DateTime? expectedUpdatedAt,
}) {
  if (!expectedExists) return current != null;
  if (current == null) return true;
  final curUpdatedAt = current['updatedAt'] is DateTime ? current['updatedAt'] as DateTime : null;
  return !sameTimestamp(curUpdatedAt, expectedUpdatedAt);
}

/// Collections the public reads with `visible == true && deletedAt == null`
/// (#143, ADR-094). `seasons` filters on `active` instead.
const publicVisibleCollections = {
  'alerts', 'liturgies', 'meetings', 'activities', 'facilities', //
  'priests', 'milestones', 'saints', 'categories', 'entries', 'pages', 'donations',
};

/// [data] for a NEW document of [collection] with the keys the public
/// filtered queries need always present (#143, ADR-094): Firestore equality
/// filters never match a document that lacks the field. `deletedAt: null`
/// and `visible` (`active` on `seasons`, default true like a missing key is
/// read today) are added only when absent; an explicit value is kept.
Map<String, dynamic> withPresenceKeys(String collection, Map<String, dynamic> data) {
  final isSeason = collection == 'seasons';
  if (!isSeason && !publicVisibleCollections.contains(collection)) return data;
  final needsDeleted = !data.containsKey('deletedAt');
  final needsVisibility = isSeason ? !data.containsKey('active') : !data.containsKey('visible');
  if (!needsDeleted && !needsVisibility) return data;
  return {
    ...data,
    if (needsDeleted) 'deletedAt': null,
    if (needsVisibility) (isSeason ? 'active' : 'visible'): true,
  };
}

class AdminDoc {
  final String id;
  final Map<String, dynamic> data;
  const AdminDoc(this.id, this.data);

  DateTime? get updatedAt => data['updatedAt'] is DateTime ? data['updatedAt'] as DateTime : null;
  String get updatedBy => data['updatedBy'] is String ? data['updatedBy'] as String : '';
}

/// Admin roles (admins/{uid}.role). Owners also manage other admins.
class AdminRoles {
  AdminRoles._();
  static const owner = 'owner';
  static const editor = 'editor';
  static const all = [owner, editor];
}

/// Result of a transactional revert (`AdminBackend.revertWithRevision`).
typedef RevertResult = ({
  Map<String, dynamic> docData,
  DateTime? updatedAt,
  AdminRevision? swappedRevision,
});

/// Additional documents to read and conditionally write inside the final
/// atomic transaction of [AdminBackend.revertWithRevision].
typedef RevertExtraPlan = ({
  List<String> readPaths,
  Map<String, Map<String, dynamic>> Function(
    Map<String, dynamic> revertedDoc,
    Map<String, Map<String, dynamic>?> extraDocs,
  ) buildWrites,
});

/// Result of a batched optimistic save (`AdminBackend.saveFreshWithRevision`).
typedef SaveFreshResult = ({
  DateTime? updatedAt,
  AdminRevision? savedRevision,
});

/// Everything the admin UI reads and writes. [AdminRepository] is the
/// Firestore implementation; tests use an in-memory fake.
abstract class AdminBackend {
  /// Email of the signed-in admin (stored as `updatedBy`).
  String get actor;

  /// Image uploads for the editors (null = only pasted URLs).
  MediaRepository? get media => null;

  Stream<List<AdminDoc>> watch(String collection);

  /// Watches up to [limit] documents of [collection] without a `deletedAt`
  /// filter (for collections like `admins` whose documents omit `deletedAt`).
  /// Defaults to slicing [watch] so test fakes only need to implement [watch].
  Stream<List<AdminDoc>> watchBounded(String collection, {int limit = 200}) =>
      watch(collection).map((docs) => docs.length <= limit ? docs : docs.sublist(0, limit));

  /// Watches up to [limit] non-deleted (`deletedAt == null`) documents of
  /// [collection] using a single-field equality filter (no composite index).
  /// Defaults to filtering [watch] so test fakes only need to implement [watch].
  Stream<List<AdminDoc>> watchActive(String collection, {int limit = 200}) =>
      watch(collection).map((docs) {
        final active = [
          for (final d in docs)
            if (d.data['deletedAt'] == null) d,
        ];
        return active.length <= limit ? active : active.sublist(0, limit);
      });

  /// Watches all non-deleted (`deletedAt == null`) documents of [collection]
  /// without a limit cap. Defaults to filtering [watch] so test fakes only
  /// need to implement [watch].
  Stream<List<AdminDoc>> watchActiveAll(String collection) => watch(collection).map((docs) => [
        for (final d in docs)
          if (d.data['deletedAt'] == null) d,
      ]);

  /// One-shot read of all non-deleted (`deletedAt == null`) documents in
  /// [collection] without a limit cap. Defaults to `watchActiveAll(collection).first`
  /// so test fakes work without overriding it.
  Future<List<AdminDoc>> getActiveOnce(String collection) => watchActiveAll(collection).first;

  /// One-shot read of all documents in [collection] (including soft-deleted
  /// trash docs). Defaults to `watch(collection).first` so test fakes work
  /// without overriding it.
  Future<List<AdminDoc>> getCollectionOnce(String collection) => watch(collection).first;

  static int _compareCreatedAtDesc(AdminDoc a, AdminDoc b) {
    final ta = a.data['createdAt'], tb = b.data['createdAt'];
    if (ta is DateTime && tb is DateTime) return tb.compareTo(ta);
    return ta is DateTime ? -1 : (tb is DateTime ? 1 : 0);
  }

  /// Watches up to [limit] documents of [collection] ordered newest-first by
  /// `createdAt` (including soft-deleted docs so legacy documents omitting
  /// `deletedAt` are never excluded by Firestore's `isNull: true` filter;
  /// callers filter soft-deleted items client-side). Defaults to sorting and
  /// slicing [watch] so test fakes only need to implement [watch].
  Stream<List<AdminDoc>> watchLatest(String collection, {int limit = 50}) =>
      watch(collection).map((docs) {
        final sorted = List<AdminDoc>.of(docs)..sort(_compareCreatedAtDesc);
        return sorted.length <= limit ? sorted : sorted.sublist(0, limit);
      });

  /// Watches up to [limit] open (`new` or `contacted`) `contact_messages`
  /// ordered newest-first by `createdAt` (including soft-deleted docs; callers
  /// filter soft-deleted items client-side). Defaults to filtering [watch] so
  /// test fakes only need to implement [watch].
  Stream<List<AdminDoc>> watchOpenMessages({int limit = 100}) =>
      watch('contact_messages').map((docs) {
        final open = [
          for (final d in docs)
            if (messageIsOpen(d.data)) d,
        ]..sort(_compareCreatedAtDesc);
        return open.length <= limit ? open : open.sublist(0, limit);
      });

  /// Watches up to [limit] soft-deleted documents of [collection] ordered
  /// newest-first by `deletedAt`. Defaults to filtering [watch] so test fakes
  /// only need to implement [watch].
  Stream<List<AdminDoc>> watchDeleted(String collection, {int limit = 50}) =>
      watch(collection).map((docs) {
        final deleted = [
          for (final d in docs)
            if (d.data['deletedAt'] != null) d,
        ]..sort((a, b) {
            final ta = a.data['deletedAt'], tb = b.data['deletedAt'];
            if (ta is DateTime && tb is DateTime) return tb.compareTo(ta);
            return ta is DateTime ? -1 : (tb is DateTime ? 1 : 0);
          });
        return deleted.length <= limit ? deleted : deleted.sublist(0, limit);
      });

  Stream<AdminDoc?> watchDoc(String path);

  /// Creates (id == null) or merges a document; stamps updatedAt/updatedBy.
  /// Returns the document id.
  Future<String> save(String collection, String? id, Map<String, dynamic> data);

  /// Saves an existing document at [collection]/[id] inside a transaction
  /// only if its stored `updatedAt` still matches [expectedUpdatedAt],
  /// returning the document's new `updatedAt` after the write.
  /// Throws [StaleDocumentException] when another admin modified or deleted it.
  ///
  /// The default delegates to [save] so in-memory test backends keep
  /// recording collection saves; [AdminRepository] uses [saveDocsFresh].
  Future<DateTime?> saveFresh(
    String collection,
    String id,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
  }) async {
    await save(collection, id, data);
    return expectedUpdatedAt;
  }

  /// Merges a single document (settings/church, settings/features).
  Future<void> saveDoc(String path, Map<String, dynamic> data);

  /// Transactionally saves a single document at [path] only if its stored
  /// `updatedAt` matches [expectedUpdatedAt] (or creates it when missing and
  /// [allowCreate] is true). Returns the new `updatedAt`.
  Future<DateTime?> saveDocFresh(
    String path,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
    bool allowCreate = false,
  }) async {
    await saveDoc(path, data);
    return expectedUpdatedAt;
  }

  /// Transactionally saves [chunks] onto [path] (verifying `updatedAt` matches
  /// [expectedUpdatedAt], or creating when missing and [allowCreate] is true)
  /// and optionally writes [revision] in the final commit transaction (ADR-204).
  ///
  /// The default delegates to [saveFresh]/[saveDocFresh] and [saveRevision] so
  /// in-memory test backends keep recording the same calls.
  Future<SaveFreshResult> saveFreshWithRevision(
    String path,
    List<Map<String, dynamic>> chunks, {
    required DateTime? expectedUpdatedAt,
    bool allowCreate = false,
    AdminRevision? revision,
  }) async {
    var curUpdatedAt = expectedUpdatedAt;
    var skipFresh = false;
    final parts = path.split('/');
    final isSettings = parts.length == 2 && parts.first == 'settings';
    for (final chunk in chunks) {
      if (skipFresh) {
        if (isSettings) {
          await saveDoc(path, chunk);
        } else {
          await save(parts[0], parts[1], chunk);
        }
        continue;
      }
      final next = isSettings
          ? await saveDocFresh(path, chunk, expectedUpdatedAt: curUpdatedAt, allowCreate: allowCreate)
          : await saveFresh(parts[0], parts[1], chunk, expectedUpdatedAt: curUpdatedAt);
      if (next != null) {
        curUpdatedAt = next;
      } else {
        skipFresh = true;
      }
    }
    AdminRevision? savedRev;
    if (revision != null) {
      try {
        savedRev = await saveRevision(
          revision,
          expectedDocUpdatedAt: skipFresh ? null : curUpdatedAt,
        );
      } catch (_) {
        // Best effort: revision tracking never fails a successful save.
      }
    }
    return (updatedAt: skipFresh ? null : curUpdatedAt, savedRevision: savedRev);
  }

  /// Fetches the last-save revision snapshot for [collection]/[docId], or null.
  Future<AdminRevision?> getRevision(String collection, String docId) async => null;

  /// Records (overwriting) the single last-save revision for
  /// [revision.docPath]. When [expectedDocUpdatedAt] is provided, checks
  /// inside a transaction that the target doc still has that timestamp so a
  /// slower write never overwrites a newer admin's revision.
  Future<AdminRevision?> saveRevision(
    AdminRevision revision, {
    DateTime? expectedDocUpdatedAt,
  }) async =>
      null;

  /// Deletes the revision snapshot for [collection]/[docId], if any.
  Future<void> deleteRevision(String collection, String docId) async {}

  /// Applies [docWriteChunks] onto [revision.docPath] and swaps
  /// `admin_revisions/{revId}` atomically (with optimistic preconditions on
  /// both [expectedDocUpdatedAt] and [expectedRevSavedAt] in [AdminRepository]).
  Future<RevertResult> revertWithRevision({
    required AdminRevision revision,
    required List<Map<String, dynamic>> docWriteChunks,
    required Map<String, dynamic> currentDocData,
    required DateTime? expectedDocUpdatedAt,
    required DateTime? expectedRevSavedAt,
    required AdminRevision? Function(Map<String, dynamic> preRevertDoc, AdminRevision currentRev) buildSwappedRevision,
    RevertExtraPlan? extraPlan,
  }) async {
    if (docWriteChunks.isEmpty) {
      throw StateError('revertWithRevision requires at least one write chunk');
    }
    for (final chunk in docWriteChunks) {
      if (revision.collection == 'settings') {
        await saveDoc(revision.docPath, chunk);
      } else {
        await save(revision.collection, revision.docId, chunk);
      }
    }
    final preRevertDoc = revision.pendingPreRevert != null
        ? reconstructPreRevertDoc(currentDocData, revision)
        : currentDocData;
    final revertedDoc = applyRevisionPatch(preRevertDoc, revision);
    if (extraPlan != null) {
      final extraDocs = <String, Map<String, dynamic>?>{
        for (final path in extraPlan.readPaths) path: (await watchDoc(path).first)?.data,
      };
      final extraWrites = extraPlan.buildWrites(revertedDoc, extraDocs);
      if (extraWrites.isNotEmpty) {
        await saveDocs(extraWrites);
      }
    }
    final swapped = buildSwappedRevision(preRevertDoc, revision);
    AdminRevision? savedRev;
    if (swapped != null) {
      savedRev = await saveRevision(swapped);
    } else {
      await deleteRevision(revision.collection, revision.docId);
    }
    return (docData: revertedDoc, updatedAt: expectedDocUpdatedAt, swappedRevision: savedRev);
  }

  /// Merges several documents together (path → fields), atomically on
  /// Firestore (one batch). The default writes them in order (in-memory test
  /// backends). The season preset (ADR-042) uses [saveDocsFresh].
  Future<void> saveDocs(Map<String, Map<String, dynamic>> writes) async {
    for (final e in writes.entries) {
      await saveDoc(e.key, e.value);
    }
  }

  /// Reads each document path in [paths] (server-fresh on [AdminRepository];
  /// `null` when missing).
  Future<Map<String, AdminDoc?>> getDocsFresh(List<String> paths) async {
    if (paths.isEmpty) return const {};
    final entries = await Future.wait([
      for (final p in paths) watchDoc(p).first.then((d) => MapEntry(p, d)),
    ]);
    return Map<String, AdminDoc?>.fromEntries(entries);
  }

  /// Reads [paths] and writes what [plan] makes of their current data
  /// (path → fields; a missing document = null), atomically on Firestore (one
  /// transaction): a switch another admin saved meanwhile is not reverted, a
  /// preset applied or restored meanwhile is seen, and a season deleted
  /// meanwhile is not recreated (ADR-042, CodeRabbit review on PR #33).
  /// [plan] throws to write nothing. The default reads each path's latest
  /// value and calls [saveDocs] (in-memory test backends).
  Future<void> saveDocsFresh(
      List<String> paths, Map<String, Map<String, dynamic>> Function(Map<String, Map<String, dynamic>?> current) plan) async {
    final current = {for (final p in paths) p: (await watchDoc(p).first)?.data};
    await saveDocs(plan(current));
  }

  /// Merges a few fields (visibility switch, message status).
  Future<void> update(String collection, String id, Map<String, dynamic> data);

  /// Transactionally updates an existing document at [collection]/[id] only if
  /// its stored `updatedAt` still matches [expectedUpdatedAt]. Throws
  /// [StaleDocumentException] when another admin modified or deleted it.
  ///
  /// The default delegates to [update] so in-memory test backends keep
  /// recording collection updates; [AdminRepository] uses [saveDocsFresh].
  Future<void> updateFresh(
    String collection,
    String id,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
  }) =>
      update(collection, id, data);

  Future<void> delete(String collection, String id);

  /// Atomically applies document updates and deletions in one WriteBatch.
  /// [updates] maps `(collection, id)` to fields to merge; [deletes] lists
  /// `(collection, id)` pairs to delete. When [existingOnly] is true, every
  /// updated document is expected to already exist, skipping pre-write
  /// existence reads and using `batch.update` in [AdminRepository]. The
  /// default runs sequentially for in-memory test backends.
  Future<void> batchWrite({
    Map<(String, String), Map<String, dynamic>> updates = const {},
    List<(String, String)> deletes = const [],
    bool existingOnly = false,
  }) async {
    for (final e in updates.entries) {
      await update(e.key.$1, e.key.$2, e.value);
    }
    for (final d in deletes) {
      await delete(d.$1, d.$2);
    }
  }

  /// Writes `order` = [base] + 10, 20, 30… following [ids].
  Future<void> reorder(String collection, List<String> ids, {int base = 0});

  /// admins/{uid}: owners only (enforced by firestore.rules).
  Future<void> setAdmin(String uid, {required String email, required String role});
  Future<void> removeAdmin(String uid);
}

/// Splits [updates] and [deletes] into [chunkSize]-sized calls to
/// [AdminBackend.batchWrite] so large bulk operations stay under Firestore's
/// 500-operation WriteBatch limit (default chunk size 400).
///
/// When [onChunkCommitted] is supplied and additional chunks remain, it runs
/// right after each committed chunk before starting the next chunk.
Future<void> batchWriteChunked(
  AdminBackend repo, {
  Map<(String, String), Map<String, dynamic>> updates = const {},
  List<(String, String)> deletes = const [],
  int chunkSize = AdminRepository.maxBatchOps,
  bool existingOnly = false,
  Future<void> Function(
    Map<(String, String), Map<String, dynamic>> chunkUpdates,
    List<(String, String)> chunkDeletes,
  )? onChunkCommitted,
}) async {
  assert(chunkSize > 0);
  final total = updates.length + deletes.length;
  if (total == 0) return;
  if (total <= chunkSize) {
    await repo.batchWrite(updates: updates, deletes: deletes, existingOnly: existingOnly);
    return;
  }
  var chunkUpdates = <(String, String), Map<String, dynamic>>{};
  var chunkDeletes = <(String, String)>[];
  var count = 0;
  var committed = 0;
  Future<void> flush() async {
    if (count == 0) return;
    final chunkCount = count;
    try {
      await repo.batchWrite(updates: chunkUpdates, deletes: deletes.isEmpty ? const [] : chunkDeletes, existingOnly: existingOnly);
    } catch (e, st) {
      _rethrowPartial(committed, total, e, st);
    }
    committed += chunkCount;
    if (onChunkCommitted != null && committed < total) {
      try {
        await onChunkCommitted(
          Map<(String, String), Map<String, dynamic>>.of(chunkUpdates),
          List<(String, String)>.of(chunkDeletes),
        );
      } catch (e, st) {
        _rethrowPartial(committed, total, e, st);
      }
    }
    chunkUpdates = <(String, String), Map<String, dynamic>>{};
    chunkDeletes = <(String, String)>[];
    count = 0;
  }

  for (final e in updates.entries) {
    chunkUpdates[e.key] = e.value;
    if (++count >= chunkSize) await flush();
  }
  for (final d in deletes) {
    chunkDeletes.add(d);
    if (++count >= chunkSize) await flush();
  }
  await flush();
}

/// Content editing for signed-in admins (admins/{uid} must exist; enforced
/// by firestore.rules). Admin lives on web only; offline connectivity is shown
/// via [OfflineBanner] as a hint, while Firestore server-ack timeouts remain
/// the guard against stalled writes.
class AdminRepository implements AdminBackend {
  static const int maxBatchOps = 400;
  static const Duration defaultAuthTimeout = defaultFirestoreOperationTimeout;

  final FirebaseFirestore db;
  final FirebaseAuth auth;
  final Duration readTimeout;
  final Duration writeTimeout;
  final Duration authTimeout;

  AdminRepository(
    this.db,
    this.auth, {
    this.readTimeout = defaultFirestoreOperationTimeout,
    this.writeTimeout = defaultFirestoreOperationTimeout,
    this.authTimeout = defaultAuthTimeout,
  });

  /// Reads [ref] directly from Firestore's backend (`BatchGetDocuments` RPC).
  ///
  /// On Web (`@firebase/firestore`), `ref.get(GetOptions(source: Source.server))`
  /// delegates to `getDocumentViaSnapshotListener`, which can resolve immediately
  /// from an active `snapshots()` watch target with `fromCache == false` and the
  /// pre-commit snapshot before a transaction's commit arrives on the watch
  /// stream. A read-only `runTransaction` bypasses `QueryListener` cache and
  /// always reads committed server state.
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

  Future<DocumentSnapshot<Map<String, dynamic>>> _getServerDoc(
    DocumentReference<Map<String, dynamic>> ref,
  ) =>
      _txRead((tx) => tx.get(ref));

  Future<List<DocumentSnapshot<Map<String, dynamic>>>> _getServerDocs(
    List<DocumentReference<Map<String, dynamic>>> refs,
  ) =>
      _txRead((tx) async {
        final snaps = <DocumentSnapshot<Map<String, dynamic>>>[];
        for (final ref in refs) {
          snaps.add(await tx.get(ref));
        }
        return snaps;
      });

  @override
  late final MediaRepository media = createMediaRepository(
    db,
    () => actor,
    readTimeout: readTimeout,
    writeTimeout: writeTimeout,
  );

  Future<void>? _pendingSignIn;
  int _signInSeq = 0;
  int _latestSignInAttempt = 0;
  int _acceptedSignInAttempt = 0;
  bool _pendingStaleCleanup = false;
  bool _staleSigningOut = false;

  Stream<User?> authChanges() => auth.authStateChanges().map((u) => _staleSigningOut ? null : u);

  /// Signs in with email/password bounded by [authTimeout].
  ///
  /// Uses attempt-ownership tracking so a timed-out request releases the
  /// foreground slot for retries immediately (never wedging behind a hung
  /// Firebase socket), while late or superseded completions can neither change
  /// the accepted session nor leave a stale user signed in.
  Future<void> signIn(String email, String password) {
    final attempt = ++_signInSeq;
    _latestSignInAttempt = attempt;
    var timedOut = false;
    Completer<void>? activeFg;
    return _signInWithOwnership(
      attempt,
      email.trim(),
      password,
      isCancelled: () => timedOut || _latestSignInAttempt != attempt,
      onForegroundStarted: (c) => activeFg = c,
    ).timeout(
      authTimeout,
      onTimeout: () {
        timedOut = true;
        final fg = activeFg;
        if (fg != null) {
          if (identical(_pendingSignIn, fg.future)) {
            _pendingSignIn = null;
          }
          if (!fg.isCompleted) fg.complete();
        }
        throw TimeoutException('Sign-in timed out', authTimeout);
      },
    );
  }

  Future<void> _signInWithOwnership(
    int attempt,
    String email,
    String password, {
    required bool Function() isCancelled,
    required void Function(Completer<void>) onForegroundStarted,
  }) async {
    while (_pendingSignIn != null) {
      await _pendingSignIn;
      if (isCancelled()) return;
    }
    final done = Completer<void>();
    onForegroundStarted(done);
    _pendingSignIn = done.future;
    try {
      await auth.signInWithEmailAndPassword(email: email, password: password);
      if (isCancelled()) {
        await _reconcileStaleSignIn(attempt);
      } else {
        _acceptedSignInAttempt = attempt;
        _pendingStaleCleanup = false;
      }
    } catch (_) {
      if (!isCancelled()) {
        if (_pendingStaleCleanup && _pendingSignIn == null) {
          _pendingStaleCleanup = false;
          await _cleanupStaleSignIn();
        }
        rethrow;
      }
      if (_pendingStaleCleanup && _pendingSignIn == null) {
        _pendingStaleCleanup = false;
        await _cleanupStaleSignIn();
      }
    } finally {
      if (identical(_pendingSignIn, done.future)) {
        _pendingSignIn = null;
      }
      if (!done.isCompleted) {
        done.complete();
      }
    }
  }

  Future<void> _reconcileStaleSignIn(int attempt) async {
    if (_acceptedSignInAttempt < attempt || _acceptedSignInAttempt > attempt) {
      // Either no attempt succeeded after this one timed out, or this stale
      // response arrived after a newer attempt was already accepted and just
      // overwrote FirebaseAuth.currentUser — invalidate accepted state and
      // sign out cleanly when no foreground attempt is actively in flight.
      if (_acceptedSignInAttempt > attempt) {
        _acceptedSignInAttempt = 0;
      }
      if (_pendingSignIn != null) {
        _pendingStaleCleanup = true;
        return;
      }
      _pendingStaleCleanup = false;
      await _cleanupStaleSignIn();
    }
  }

  Future<void> _cleanupStaleSignIn() async {
    _staleSigningOut = true;
    try {
      await auth.signOut().timeout(authTimeout);
    } catch (_) {
      // Best-effort cleanup so a timed-out attempt cannot leave a stale
      // session or block a subsequent sign-in.
    } finally {
      _staleSigningOut = false;
    }
  }

  Future<void> signOut() {
    _acceptedSignInAttempt = 0;
    _pendingStaleCleanup = false;
    return auth.signOut().timeout(authTimeout);
  }

  /// Sends a password-reset email and lets [FirebaseAuthException] and
  /// [TimeoutException] propagate so callers can handle `user-not-found`
  /// silently while surfacing network, timeout, rate-limit, or invalid-email
  /// errors.
  Future<void> sendPasswordResetEmail(String email) =>
      auth.sendPasswordResetEmail(email: email.trim()).timeout(authTimeout);

  /// Sends a reset email. Returns false only for errors that do not reveal
  /// whether the account exists (network, timeout, rate limit, invalid email...).
  Future<bool> sendPasswordReset(String email) async {
    try {
      await sendPasswordResetEmail(email);
      return true;
    } on FirebaseAuthException catch (e) {
      // Same answer as success: never reveal whether an account exists.
      if (e.code == 'user-not-found') return true;
      return false;
    } on TimeoutException {
      return false;
    }
  }

  @override
  String get actor => _staleSigningOut ? '' : (auth.currentUser?.email ?? auth.currentUser?.uid ?? '');

  @override
  Stream<List<AdminDoc>> watch(String collection) => db.collection(collection).snapshots().map(
        (s) => s.docs.map((d) => AdminDoc(d.id, normalizeDoc(d.data()))).toList(),
      );

  @override
  Stream<List<AdminDoc>> watchBounded(String collection, {int limit = 200}) => db
      .collection(collection)
      .limit(limit)
      .snapshots()
      .map((s) => s.docs.map((d) => AdminDoc(d.id, normalizeDoc(d.data()))).toList());

  @override
  Stream<List<AdminDoc>> watchActive(String collection, {int limit = 200}) => db
      .collection(collection)
      .where('deletedAt', isNull: true)
      .limit(limit)
      .snapshots()
      .map((s) => s.docs.map((d) => AdminDoc(d.id, normalizeDoc(d.data()))).toList());

  @override
  Stream<List<AdminDoc>> watchActiveAll(String collection) => db
      .collection(collection)
      .where('deletedAt', isNull: true)
      .snapshots()
      .map((s) => s.docs.map((d) => AdminDoc(d.id, normalizeDoc(d.data()))).toList());

  @override
  Future<List<AdminDoc>> getActiveOnce(String collection) async {
    final snap = await withFirestoreReadTimeout(
      db.collection(collection).where('deletedAt', isNull: true).get(),
      timeout: readTimeout,
    );
    return snap.docs.map((d) => AdminDoc(d.id, normalizeDoc(d.data()))).toList();
  }

  @override
  Future<List<AdminDoc>> getCollectionOnce(String collection) async {
    final snap = await withFirestoreReadTimeout(db.collection(collection).get(), timeout: readTimeout);
    return snap.docs.map((d) => AdminDoc(d.id, normalizeDoc(d.data()))).toList();
  }

  @override
  Stream<List<AdminDoc>> watchLatest(String collection, {int limit = 50}) => db
      .collection(collection)
      .orderBy('createdAt', descending: true)
      .limit(limit)
      .snapshots()
      .map((s) => s.docs.map((d) => AdminDoc(d.id, normalizeDoc(d.data()))).toList());

  @override
  Stream<List<AdminDoc>> watchOpenMessages({int limit = 100}) => db
      .collection('contact_messages')
      .where('status', whereIn: const [MessageStatus.newMsg, MessageStatus.contacted])
      .orderBy('createdAt', descending: true)
      .limit(limit)
      .snapshots()
      .map((s) => s.docs.map((d) => AdminDoc(d.id, normalizeDoc(d.data()))).toList());

  @override
  Stream<List<AdminDoc>> watchDeleted(String collection, {int limit = 50}) => db
      .collection(collection)
      .where('deletedAt', isGreaterThan: Timestamp.fromMillisecondsSinceEpoch(0))
      .orderBy('deletedAt', descending: true)
      .limit(limit)
      .snapshots()
      .map((s) => s.docs.map((d) => AdminDoc(d.id, normalizeDoc(d.data()))).toList());

  @override
  Stream<AdminDoc?> watchDoc(String path) =>
      db.doc(path).snapshots().map((d) => d.exists ? AdminDoc(d.id, normalizeDoc(d.data())) : null);

  Map<String, dynamic> _stamp(Map<String, dynamic> data, {bool stampUpdatedAt = true}) => {
        ...data.map((k, v) => MapEntry(k, _toFirestore(v))),
        if (stampUpdatedAt) 'updatedAt': FieldValue.serverTimestamp(),
        'updatedBy': actor,
      };

  Map<String, dynamic> _expectedPostWriteDoc(Map<String, dynamic>? existing, Map<String, dynamic> data) {
    final next = applyRevisionWriteChunk(existing ?? const <String, dynamic>{}, normalizeDoc(data));
    next['updatedBy'] = actor;
    next.remove('updatedAt');
    return next;
  }

  static bool _matchesExpectedDoc(Map<String, dynamic> actual, Map<String, dynamic> expectedWithoutUpdatedAt) {
    final actualCopy = Map<String, dynamic>.from(actual)..remove('updatedAt');
    return sameRevisionValue(actualCopy, expectedWithoutUpdatedAt);
  }

  static Object? _toFirestore(Object? v) {
    if (v is RevisionDeleteField) return FieldValue.delete();
    if (v is DateTime) return Timestamp.fromDate(v);
    if (v is List) return v.map(_toFirestore).toList();
    if (v is Map) return v.map((k, val) => MapEntry(k.toString(), _toFirestore(val)));
    return v;
  }

  Map<String, dynamic> _revisionToFirestore(AdminRevision r) => {
        'collection': r.collection,
        'docId': r.docId,
        'docPath': r.docPath,
        'previous': _toFirestore(r.previous),
        if (r.removedKeys.isNotEmpty) 'removedKeys': List<String>.from(r.removedKeys),
        if (r.ownerOnly) 'ownerOnly': true,
        'savedAt': FieldValue.serverTimestamp(),
        'savedBy': actor,
      };

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async {
    final col = db.collection(collection);
    if (id == null || id.isEmpty) {
      final ref = col.doc();
      await withFirestoreWriteTimeout(
        ref.set(_stamp(withPresenceKeys(collection, data))),
        timeout: writeTimeout,
        operationId: ref.id,
        operationLabel: 'save($collection)',
      );
      return ref.id;
    }
    final ref = col.doc(id);
    final withKeys = withPresenceKeys(collection, data);
    if (!identical(withKeys, data) && !(await withFirestoreReadTimeout(ref.get(), timeout: readTimeout)).exists) {
      await withFirestoreWriteTimeout(
        ref.set(_stamp(withKeys)),
        timeout: writeTimeout,
        operationId: id,
        operationLabel: 'save($collection)',
      );
      return id;
    }
    await _merge(ref, data);
    return id;
  }

  Future<({DateTime? prevUpdatedAt, Map<String, dynamic> expectedAfter})> _commitFreshChunks(
    String path,
    List<Map<String, dynamic>> chunks, {
    required DateTime? expectedUpdatedAt,
    required bool allowCreate,
    AdminRevision? revision,
  }) async {
    final docRef = db.doc(path);
    final revRef = revision == null ? null : db.doc('$adminRevisionsCollection/${revision.id}');
    final collection = path.split('/').firstWhere((s) => s.isNotEmpty, orElse: () => '');
    DateTime? prevUpdatedAt;
    late Map<String, dynamic> expectedAfter;

    for (var i = 0; i < chunks.length; i++) {
      final isFirst = i == 0;
      final isLast = i == chunks.length - 1;
      final chunk = chunks[i];
      await _txWrite<void>(
        (tx) async {
          final docSnap = await tx.get(docRef);
          final existing = docSnap.exists ? normalizeDoc(docSnap.data()) : null;
          final creating = existing == null && isFirst && allowCreate && expectedUpdatedAt == null;
          if (!creating && isStaleDoc(existing, expectedExists: true, expectedUpdatedAt: expectedUpdatedAt)) {
            throw StaleDocumentException(path);
          }
          final writeData = creating ? withPresenceKeys(collection, chunk) : chunk;
          if (isFirst) {
            prevUpdatedAt = existing?['updatedAt'] is DateTime ? existing!['updatedAt'] as DateTime : null;
          }
          // Non-final chunks leave `updatedAt` untouched so `expectedUpdatedAt`
          // stays the exact precondition for subsequent chunks without a readback.
          final stamped = _stamp(writeData, stampUpdatedAt: isLast);
          tx.set(docRef, stamped, SetOptions(mergeFields: stamped.keys.toList()));
          if (isLast) {
            if (revRef != null && revision != null) {
              tx.set(revRef, _revisionToFirestore(revision));
            }
            expectedAfter = _expectedPostWriteDoc(existing, writeData);
          }
        },
        operationId: path,
        operationLabel: 'saveFresh',
      );
    }
    return (prevUpdatedAt: prevUpdatedAt, expectedAfter: expectedAfter);
  }

  AdminRevision? _parseMatchingRevision(
    DocumentSnapshot<Map<String, dynamic>>? revSnap,
    AdminRevision? expectedRev,
  ) {
    if (revSnap == null || !revSnap.exists || expectedRev == null) return null;
    final parsed = AdminRevision.tryFromMap(normalizeDoc(revSnap.data()));
    if (parsed == null || parsed.savedBy != actor) return null;
    return parsed;
  }

  @override
  Future<SaveFreshResult> saveFreshWithRevision(
    String path,
    List<Map<String, dynamic>> chunks, {
    required DateTime? expectedUpdatedAt,
    bool allowCreate = false,
    AdminRevision? revision,
  }) async {
    if (chunks.isEmpty) {
      return (updatedAt: expectedUpdatedAt, savedRevision: null);
    }
    final committed = await _commitFreshChunks(
      path,
      chunks,
      expectedUpdatedAt: expectedUpdatedAt,
      allowCreate: allowCreate,
      revision: revision,
    );
    final docRef = db.doc(path);
    final revRef = revision == null ? null : db.doc('$adminRevisionsCollection/${revision.id}');
    final List<DocumentSnapshot<Map<String, dynamic>>> snaps;
    try {
      snaps = await _getServerDocs([docRef, ?revRef]);
    } on TimeoutException {
      return (updatedAt: null, savedRevision: null);
    }
    final docSnap = snaps[0];
    if (!docSnap.exists) throw StaleDocumentException(path);
    final actual = normalizeDoc(docSnap.data());
    final actualUpdatedAt = actual['updatedAt'] is DateTime ? actual['updatedAt'] as DateTime : null;
    final unchangedStamp =
        committed.prevUpdatedAt != null && sameTimestamp(actualUpdatedAt, committed.prevUpdatedAt);
    if (actualUpdatedAt == null || unchangedStamp) {
      throw StaleDocumentException(path);
    }
    if (!_matchesExpectedDoc(actual, committed.expectedAfter)) {
      throw StaleDocumentException(path);
    }
    final savedRev = snaps.length > 1 ? _parseMatchingRevision(snaps[1], revision) : null;
    return (updatedAt: actualUpdatedAt, savedRevision: savedRev);
  }

  Future<DateTime?> _commitFreshAndReadUpdatedAt(
    String path,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
    bool allowCreate = false,
  }) async {
    final res = await saveFreshWithRevision(
      path,
      [data],
      expectedUpdatedAt: expectedUpdatedAt,
      allowCreate: allowCreate,
    );
    return res.updatedAt;
  }

  @override
  Future<DateTime?> saveFresh(
    String collection,
    String id,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
  }) =>
      _commitFreshAndReadUpdatedAt('$collection/$id', data, expectedUpdatedAt: expectedUpdatedAt);

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) => _merge(db.doc(path), data);

  @override
  Future<DateTime?> saveDocFresh(
    String path,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
    bool allowCreate = false,
  }) =>
      _commitFreshAndReadUpdatedAt(
        path,
        data,
        expectedUpdatedAt: expectedUpdatedAt,
        allowCreate: allowCreate,
      );

  @override
  Future<AdminRevision?> getRevision(String collection, String docId) async {
    final snap = await withFirestoreReadTimeout(
      db.doc('$adminRevisionsCollection/${revisionDocId(collection, docId)}').get(),
      timeout: readTimeout,
    );
    if (!snap.exists) return null;
    return AdminRevision.tryFromMap(normalizeDoc(snap.data()));
  }

  @override
  Future<AdminRevision?> saveRevision(
    AdminRevision revision, {
    DateTime? expectedDocUpdatedAt,
  }) async {
    final revRef = db.doc('$adminRevisionsCollection/${revision.id}');
    final docRef = db.doc(revision.docPath);
    if (expectedDocUpdatedAt != null) {
      final committed = await _txWrite<bool>(
        (tx) async {
          final docSnap = await tx.get(docRef);
          if (!docSnap.exists) return false;
          final cur = normalizeDoc(docSnap.data());
          final curUpdatedAt = cur['updatedAt'] is DateTime ? cur['updatedAt'] as DateTime : null;
          if (!sameTimestamp(curUpdatedAt, expectedDocUpdatedAt)) return false;
          tx.set(revRef, _revisionToFirestore(revision));
          return true;
        },
        operationId: revision.id,
        operationLabel: 'saveRevision',
      );
      if (!committed) return null;
    } else {
      await withFirestoreWriteTimeout(
        revRef.set(_revisionToFirestore(revision)),
        timeout: writeTimeout,
        operationId: revision.id,
        operationLabel: 'saveRevision',
      );
    }
    try {
      final snap = await _getServerDoc(revRef);
      if (!snap.exists) return null;
      return AdminRevision.tryFromMap(normalizeDoc(snap.data()));
    } on TimeoutException {
      return null;
    }
  }

  @override
  Future<void> deleteRevision(String collection, String docId) {
    final revId = revisionDocId(collection, docId);
    return withFirestoreWriteTimeout(
      db.doc('$adminRevisionsCollection/$revId').delete(),
      timeout: writeTimeout,
      operationId: revId,
      operationLabel: 'deleteRevision',
    );
  }

  @override
  Future<RevertResult> revertWithRevision({
    required AdminRevision revision,
    required List<Map<String, dynamic>> docWriteChunks,
    required Map<String, dynamic> currentDocData,
    required DateTime? expectedDocUpdatedAt,
    required DateTime? expectedRevSavedAt,
    required AdminRevision? Function(Map<String, dynamic> preRevertDoc, AdminRevision currentRev) buildSwappedRevision,
    RevertExtraPlan? extraPlan,
  }) async {
    if (docWriteChunks.isEmpty) {
      throw StateError('revertWithRevision requires at least one write chunk');
    }
    final docRef = db.doc(revision.docPath);
    final revRef = db.doc('$adminRevisionsCollection/${revision.id}');
    final curDocUpdatedAt = expectedDocUpdatedAt;
    late Map<String, dynamic> expectedFinalDoc;
    AdminRevision? expectedSwappedRev;

    for (var i = 0; i < docWriteChunks.length; i++) {
      final isLast = i == docWriteChunks.length - 1;
      final chunk = docWriteChunks[i];
      await _txWrite<void>(
        (tx) async {
          final docSnap = await tx.get(docRef);
          if (!docSnap.exists) throw StaleDocumentException(revision.docPath);
          final curDoc = normalizeDoc(docSnap.data());
          if (isStaleDoc(curDoc, expectedExists: true, expectedUpdatedAt: curDocUpdatedAt)) {
            throw StaleDocumentException(revision.docPath);
          }
          final revSnap = await tx.get(revRef);
          if (!revSnap.exists) throw StaleDocumentException('$adminRevisionsCollection/${revision.id}');
          final curRev = AdminRevision.tryFromMap(normalizeDoc(revSnap.data()));
          final revUpdated = curRev?.savedAt;
          if (curRev == null || !sameTimestamp(revUpdated, expectedRevSavedAt)) {
            throw StaleDocumentException('$adminRevisionsCollection/${revision.id}');
          }

          final extraDocs = <String, Map<String, dynamic>?>{};
          if (isLast && extraPlan != null) {
            for (final path in extraPlan.readPaths) {
              final extraSnap = await tx.get(db.doc(path));
              extraDocs[path] = extraSnap.exists ? normalizeDoc(extraSnap.data()) : null;
            }
          }

          // Non-final chunks leave `updatedAt` untouched so `curDocUpdatedAt`
          // remains the exact precondition for the next chunk without a read-back,
          // while any concurrent save advances `updatedAt` and is rejected.
          final stamped = _stamp(chunk, stampUpdatedAt: isLast);
          tx.set(docRef, stamped, SetOptions(mergeFields: stamped.keys.toList()));

          // Persist the pre-attempt-1 affected fields atomically with chunk 0 so
          // retries after a partial multi-chunk revert reconstruct the full diff.
          if (!isLast && curRev.pendingPreRevert == null) {
            final preRevert = extractAffectedFields(curDoc, curRev.affectedKeys);
            if (preRevert.length <= maxRevisionKeys * 2) {
              tx.set(
                revRef,
                {'pendingPreRevert': _toFirestore(preRevert)},
                SetOptions(mergeFields: const ['pendingPreRevert']),
              );
            }
          }

          if (isLast) {
            final preRevertDoc = curRev.pendingPreRevert != null
                ? reconstructPreRevertDoc(curDoc, curRev)
                : curDoc;
            final swapped = buildSwappedRevision(preRevertDoc, curRev);
            expectedSwappedRev = swapped;
            if (swapped != null) {
              tx.set(revRef, _revisionToFirestore(swapped));
            } else {
              tx.delete(revRef);
            }
            expectedFinalDoc = _expectedPostWriteDoc(curDoc, chunk);
            if (extraPlan != null) {
              final extraWrites = extraPlan.buildWrites(expectedFinalDoc, extraDocs);
              for (final e in extraWrites.entries) {
                if (e.value.isEmpty) continue;
                final extraStamped = _stamp(e.value);
                tx.set(db.doc(e.key), extraStamped, SetOptions(mergeFields: extraStamped.keys.toList()));
              }
            }
          }
        },
        operationId: revision.docPath,
        operationLabel: 'revertWithRevision',
      );
    }

    DocumentSnapshot<Map<String, dynamic>>? finalDocSnap;
    try {
      finalDocSnap = await _getServerDoc(docRef);
    } on TimeoutException {
      finalDocSnap = null;
    }
    final finalDoc = finalDocSnap != null && finalDocSnap.exists
        ? AdminDoc(finalDocSnap.id, normalizeDoc(finalDocSnap.data()))
        : null;
    final docMatchesFinal = finalDoc != null && _matchesExpectedDoc(finalDoc.data, expectedFinalDoc);

    AdminRevision? finalRev;
    if (docMatchesFinal && expectedSwappedRev != null) {
      try {
        final finalRevSnap = await _getServerDoc(revRef);
        if (finalRevSnap.exists) {
          final parsed = AdminRevision.tryFromMap(normalizeDoc(finalRevSnap.data()));
          if (parsed != null &&
              parsed.savedBy == actor &&
              sameRevisionValue(parsed.previous, expectedSwappedRev!.previous) &&
              sameRevisionValue(parsed.removedKeys, expectedSwappedRev!.removedKeys)) {
            finalRev = parsed;
          }
        }
      } on TimeoutException {
        finalRev = null;
      }
    }

    return (
      docData: docMatchesFinal ? finalDoc.data : {...expectedFinalDoc, 'updatedAt': ?curDocUpdatedAt},
      updatedAt: docMatchesFinal ? finalDoc.updatedAt : null,
      swappedRevision: finalRev,
    );
  }

  @override
  Future<void> saveDocs(Map<String, Map<String, dynamic>> writes) {
    final batch = db.batch();
    for (final e in writes.entries) {
      final stamped = _stamp(e.value);
      batch.set(db.doc(e.key), stamped, SetOptions(mergeFields: stamped.keys.toList()));
    }
    return withFirestoreWriteTimeout(
      batch.commit(),
      timeout: writeTimeout,
      operationId: writes.keys.join(','),
      operationLabel: 'saveDocs',
    );
  }

  @override
  Future<Map<String, AdminDoc?>> getDocsFresh(List<String> paths) async {
    if (paths.isEmpty) return const {};
    final out = <String, AdminDoc?>{};
    for (var i = 0; i < paths.length; i += maxBatchOps) {
      final end = (i + maxBatchOps < paths.length) ? i + maxBatchOps : paths.length;
      final slice = paths.sublist(i, end);
      final snaps = await _getServerDocs([for (final p in slice) db.doc(p)]);
      for (var j = 0; j < slice.length; j++) {
        final s = snaps[j];
        out[slice[j]] = s.exists ? AdminDoc(s.id, normalizeDoc(s.data())) : null;
      }
    }
    return out;
  }

  @override
  Future<void> saveDocsFresh(
          List<String> paths, Map<String, Map<String, dynamic>> Function(Map<String, Map<String, dynamic>?> current) plan) =>
      _txWrite(
        (tx) async {
          final current = <String, Map<String, dynamic>?>{};
          for (final p in paths) {
            final snap = await tx.get(db.doc(p));
            current[p] = snap.exists ? normalizeDoc(snap.data()) : null;
          }
          for (final e in plan(current).entries) {
            final stamped = _stamp(e.value);
            tx.set(db.doc(e.key), stamped, SetOptions(mergeFields: stamped.keys.toList()));
          }
        },
        operationId: paths.join(','),
        operationLabel: 'saveDocsFresh',
      );

  /// Writes [data]'s top-level fields and leaves every other field as it is.
  /// A written map field is replaced as a whole (`mergeFields`), never
  /// deep-merged (`merge: true`): a removed page header (settings/features
  /// pageHeaders) or a cover image switched from inline to a link must not
  /// keep its old keys.
  Future<void> _merge(DocumentReference<Map<String, dynamic>> ref, Map<String, dynamic> data) {
    final stamped = _stamp(data);
    return withFirestoreWriteTimeout(
      ref.set(stamped, SetOptions(mergeFields: stamped.keys.toList())),
      timeout: writeTimeout,
      operationId: ref.id,
      operationLabel: 'saveDoc',
    );
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) => withFirestoreWriteTimeout(
        db.collection(collection).doc(id).update(_stamp(data)),
        timeout: writeTimeout,
        operationId: '$collection/$id',
        operationLabel: 'update',
      );

  @override
  Future<void> updateFresh(
    String collection,
    String id,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
  }) {
    final path = '$collection/$id';
    return saveDocsFresh([path], (current) {
      if (isStaleDoc(
        current[path],
        expectedExists: true,
        expectedUpdatedAt: expectedUpdatedAt,
      )) {
        throw StaleDocumentException(path);
      }
      return {path: data};
    });
  }

  @override
  Future<void> delete(String collection, String id) => withFirestoreWriteTimeout(
        db.collection(collection).doc(id).delete(),
        timeout: writeTimeout,
        operationId: '$collection/$id',
        operationLabel: 'delete',
      );

  @override
  Future<void> batchWrite({
    Map<(String, String), Map<String, dynamic>> updates = const {},
    List<(String, String)> deletes = const [],
    bool existingOnly = false,
  }) async {
    if (updates.isEmpty && deletes.isEmpty) return;
    final withKeysByKey = <(String, String), Map<String, dynamic>>{};
    final existsByKey = <(String, String), bool>{};
    if (!existingOnly) {
      final needsExistenceCheck = <(String, String)>[];
      for (final e in updates.entries) {
        final withKeys = withPresenceKeys(e.key.$1, e.value);
        if (!identical(withKeys, e.value)) {
          withKeysByKey[e.key] = withKeys;
          needsExistenceCheck.add(e.key);
        }
      }
      if (needsExistenceCheck.isNotEmpty) {
        final snaps = await Future.wait([
          for (final key in needsExistenceCheck)
            withFirestoreReadTimeout(
              db.collection(key.$1).doc(key.$2).get(),
              timeout: readTimeout,
            ),
        ]);
        for (var i = 0; i < needsExistenceCheck.length; i++) {
          existsByKey[needsExistenceCheck[i]] = snaps[i].exists;
        }
      }
    }

    final total = updates.length + deletes.length;
    var batch = db.batch();
    var count = 0;
    var committed = 0;
    final chunkTargets = <String>[];
    Future<void> flush() async {
      if (count == 0) return;
      final chunkCount = count;
      try {
        await withFirestoreWriteTimeout(
          batch.commit(),
          timeout: writeTimeout,
          operationId: chunkTargets.join(','),
          operationLabel: 'batchWrite',
        );
      } catch (e, st) {
        _rethrowPartial(committed, total, e, st);
      }
      committed += chunkCount;
      batch = db.batch();
      count = 0;
      chunkTargets.clear();
    }

    for (final e in updates.entries) {
      final ref = db.collection(e.key.$1).doc(e.key.$2);
      if (existingOnly) {
        batch.update(ref, _stamp(e.value));
      } else {
        final payload = existsByKey[e.key] == false ? withKeysByKey[e.key]! : e.value;
        final stamped = _stamp(payload);
        batch.set(
          ref,
          stamped,
          SetOptions(mergeFields: stamped.keys.toList()),
        );
      }
      chunkTargets.add('${e.key.$1}/${e.key.$2}');
      if (++count >= maxBatchOps) await flush();
    }
    for (final d in deletes) {
      batch.delete(db.collection(d.$1).doc(d.$2));
      chunkTargets.add('${d.$1}/${d.$2}');
      if (++count >= maxBatchOps) await flush();
    }
    await flush();
  }

  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async {
    if (ids.isEmpty) return;
    var committed = 0;
    for (var start = 0; start < ids.length; start += maxBatchOps) {
      final end = (start + maxBatchOps < ids.length) ? start + maxBatchOps : ids.length;
      final batch = db.batch();
      final chunkIds = ids.sublist(start, end);
      for (var i = start; i < end; i++) {
        batch.update(db.collection(collection).doc(ids[i]), _stamp({'order': base + (i + 1) * 10}));
      }
      try {
        await withFirestoreWriteTimeout(
          batch.commit(),
          timeout: writeTimeout,
          operationId: '$collection:${chunkIds.join(",")}',
          operationLabel: 'reorder',
        );
      } catch (e, st) {
        _rethrowPartial(committed, ids.length, e, st);
      }
      committed = end;
    }
  }

  /// Deletes `admins/{uid}` inside a transaction only if an active owner remains.
  Future<void> removeAdminGuarded(String uid, {required Iterable<String> knownOwnerUids}) {
    final targetPath = 'admins/$uid';
    final paths = {targetPath, for (final id in knownOwnerUids) 'admins/$id'}.toList();
    return _txWrite<void>(
      (tx) async {
        final current = <String, Map<String, dynamic>?>{};
        for (final p in paths) {
          final snap = await tx.get(db.doc(p));
          current[p] = snap.exists ? normalizeDoc(snap.data()) : null;
        }
        if (wouldLeaveZeroActiveOwners(current, targetPath: targetPath, delete: true, nowUtc: DateTime.now().toUtc())) {
          throw const LastOwnerException();
        }
        tx.delete(db.doc(targetPath));
      },
      operationId: targetPath,
      operationLabel: 'removeAdminGuarded',
    );
  }

  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) => withFirestoreWriteTimeout(
        db.doc('admins/$uid').set(_stamp({'email': email.trim(), 'role': role}), SetOptions(merge: true)),
        timeout: writeTimeout,
        operationId: 'admins/$uid',
        operationLabel: 'setAdmin',
      );

  @override
  Future<void> removeAdmin(String uid) => withFirestoreWriteTimeout(
        db.doc('admins/$uid').delete(),
        timeout: writeTimeout,
        operationId: 'admins/$uid',
        operationLabel: 'removeAdmin',
      );
}
