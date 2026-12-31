import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/l10n.dart';
import '../../data/admin_repository.dart';
import '../../data/error_reporting.dart';
import '../../data/media_repository.dart';
import '../../domain/features.dart';
import '../../domain/media.dart';
import '../../domain/models.dart';
import '../../domain/revisions.dart';
import '../../domain/season_preset.dart';
import 'admin_schema.dart';
import 'admin_validators.dart';

/// Buffers soft-delete undo windows (default 10 s) before finalizing entry in
/// «المحذوفات مؤخرًا» (Recently Deleted trash).
///
/// Deletion immediately marks the document in Firestore with `deletedAt`,
/// removing it from public views and sitemap. After the 10-second Undo bar
/// closes, the document remains in Firestore trash for 30 days
/// ([softDeleteRetention]) until permanently deleted or purged via
/// [purgeExpiredSoftDeletes] / the daily Worker pass (#146, ADR-095).
class PendingDelete {
  final Duration window;

  PendingDelete({this.window = const Duration(seconds: 10)});

  final Map<String, _PendingCommit> _pending = {};
  int _nextHoldSeq = 0;

  bool get hasPending => _pending.isNotEmpty;
  Set<String> get pendingIds => _pending.keys.toSet();
  bool isPending(String id) => _pending.containsKey(id);

  void schedule(String id, Future<void> Function() commit) {
    _pending[id]?.cancel();
    late final _PendingCommit item;
    item = _PendingCommit(
      Timer(window, () => _onTimerFired(id, item)),
      commit,
    );
    _pending[id] = item;
  }

  Future<void> _onTimerFired(String id, _PendingCommit item) async {
    if (!identical(_pending[id], item)) return;
    if (item.holdCount > 0) {
      item.expiredWhileHeld = true;
      return;
    }
    await _commitItem(id);
  }

  /// Suspends timer expiry for [ids] with per-hold identity tokens whose [window]
  /// anchor starts at hold acquisition (matching the `deletedAt` timestamp written
  /// for the batch) so successful renewals align expiry with backend `deletedAt + window`.
  Map<String, Object> holdAll(Iterable<String> ids) {
    final tokens = <String, Object>{};
    for (final id in ids) {
      final item = _pending[id];
      if (item == null) continue;
      if (item.activeHolds.isEmpty) {
        item.expiredWhileHeld = false;
        item.extendingHold?.anchorTimer.cancel();
        item.extendingHold = null;
      }
      late final _PendingHold hold;
      hold = _PendingHold(
        ++_nextHoldSeq,
        Timer(window, () => _onHoldAnchorFired(id, item, hold)),
      );
      item.activeHolds.add(hold);
      tokens[id] = hold;
    }
    return tokens;
  }

  void _onHoldAnchorFired(String id, _PendingCommit item, _PendingHold hold) {
    hold.anchorExpired = true;
    if (!identical(_pending[id], item)) return;
    // Adopted as active item timer either via item.timer or via pending extendingHold.
    if (identical(item.timer, hold.anchorTimer)) {
      if (item.activeHolds.isNotEmpty) {
        item.expiredWhileHeld = true;
      } else {
        unawaited(_commitItem(id));
      }
      return;
    }
    if (item.activeHolds.isEmpty && identical(item.extendingHold, hold)) {
      item.extendingHold = null;
      unawaited(_commitItem(id));
    }
  }

  /// Releases one hold on [id] matching [token]: ignores stale tokens from undone/replaced
  /// entries, preserves the newest extending hold across out-of-order completions, and when
  /// the last hold releases either adopts the winning hold's anchor timer (committing
  /// immediately if its anchor already elapsed) or keeps/commits the original deadline.
  Future<void> releaseHold(String id, {required bool extend, Object? token}) async {
    final item = _pending[id];
    if (item == null) return;
    _PendingHold? released;
    if (token != null) {
      final idx = item.activeHolds.indexWhere((h) => identical(h, token));
      if (idx == -1) return;
      released = item.activeHolds.removeAt(idx);
    } else if (item.activeHolds.isNotEmpty) {
      released = item.activeHolds.removeLast();
    } else {
      return;
    }
    if (extend) {
      final prev = item.extendingHold;
      if (prev == null || released.seq > prev.seq) {
        prev?.anchorTimer.cancel();
        item.extendingHold = released;
      } else {
        released.anchorTimer.cancel();
      }
    } else {
      released.anchorTimer.cancel();
    }
    if (item.activeHolds.isNotEmpty) return;
    final winner = item.extendingHold;
    final expired = item.expiredWhileHeld;
    item.expiredWhileHeld = false;
    if (winner != null) {
      item.timer.cancel();
      if (winner.anchorExpired) {
        item.extendingHold = null;
        winner.anchorTimer.cancel();
        await _commitItem(id);
      } else {
        // Adopt the anchorTimer already counting from the renewed deletedAt timestamp.
        item.timer = winner.anchorTimer;
        item.extendingHold = null;
      }
    } else if (expired) {
      await _commitItem(id);
    }
  }

  Future<void> _commitItem(String id) async {
    final item = _pending.remove(id);
    if (item != null) {
      await item.execute();
    }
  }

  bool undo(String id) {
    final item = _pending.remove(id);
    if (item != null) {
      item.cancel();
      return true;
    }
    return false;
  }

  void dispose() {
    for (final item in _pending.values) {
      item.cancel();
    }
    _pending.clear();
  }
}

class _PendingHold {
  final int seq;
  final Timer anchorTimer;
  bool anchorExpired = false;
  _PendingHold(this.seq, this.anchorTimer);
}

class _PendingCommit {
  Timer timer;
  final Future<void> Function() commit;
  final List<_PendingHold> activeHolds = [];
  _PendingHold? extendingHold;
  bool expiredWhileHeld = false;
  bool _executed = false;

  int get holdCount => activeHolds.length;

  _PendingCommit(this.timer, this.commit);

  void cancel() {
    timer.cancel();
    for (final h in activeHolds) {
      h.anchorTimer.cancel();
    }
    activeHolds.clear();
    extendingHold?.anchorTimer.cancel();
    extendingHold = null;
  }

  Future<void> execute() async {
    if (_executed) return;
    _executed = true;
    cancel();
    try {
      await commit();
    } catch (_) {}
  }
}

/// Deletes a document's `admin_revisions` snapshot (#160) and returns the
/// inline media IDs (`docData` + deleted revision) that should be released.
Future<Set<String>> _deleteDocRevisionAndCollectMedia(
  AdminBackend repo,
  String collection,
  String id,
  Map<String, dynamic>? docData, {
  required bool removeMedia,
}) async {
  AdminRevision? rev;
  final hasRevision = collection != 'contact_messages';
  if (hasRevision && removeMedia && repo.media != null) {
    try {
      rev = await repo.getRevision(collection, id);
    } catch (_) {}
  }
  if (hasRevision) {
    try {
      await repo.deleteRevision(collection, id);
    } catch (_) {}
  }
  if (!removeMedia || repo.media == null) return const {};
  return <String>{
    if (docData != null) ...extractDocMediaIds(docData),
    ...extractRevisionMediaIds(rev),
  };
}

/// Best-effort cleanup of a permanently deleted document's `admin_revisions`
/// snapshot (#160) and ref-safe release of its inline media (#165).
Future<void> _cleanupDeletedDocExtras(
  AdminBackend repo,
  String collection,
  String id,
  Map<String, dynamic>? docData, {
  required bool removeMedia,
}) async {
  final allIds = await _deleteDocRevisionAndCollectMedia(
    repo,
    collection,
    id,
    docData,
    removeMedia: removeMedia,
  );
  if (allIds.isNotEmpty && repo.media != null) {
    await repo.media!.releaseDocMediaRefs(allIds, '$collection/$id').catchError((Object _) => <String>{});
  }
}

/// Atomically clears `settings/features.seasonPreset` (and restores legacy
/// live switches) when [seasonId] still owns the preset, without touching
/// `seasons/$seasonId`.
Future<void> _clearSeasonPresetForDeletedSeason(AdminBackend repo, String seasonId) =>
    repo.saveDocsFresh(['settings/features'], (cur) {
      final f = FeatureSettings.fromMap(cur['settings/features']);
      final p = f.seasonPreset;
      if (p == null || p.seasonId != seasonId) return const {};
      final plan = planRestore(
        p,
        sections: {for (final k in Sections.all) k: f.enabled(k)},
        sectionKeys: Sections.all,
      );
      return {'settings/features': plan.features};
    });

/// Purges soft-deleted documents whose grace window has expired.
///
/// Runs lazily on admin open or collection snapshot updates. Batches inline
/// media ref releases across all purged documents into one committed-refs scan
/// (ADR-204).
Future<void> purgeExpiredSoftDeletes(
  AdminBackend repo,
  CollectionDef def,
  Iterable<AdminDoc> docs, {
  DateTime Function()? clock,
  bool Function(String id)? isLocalPending,
  bool Function(AdminDoc doc)? shouldSkip,
  Set<String>? purging,
  bool removeMedia = true,
}) async {
  final now = (clock?.call() ?? DateTime.now()).toUtc();
  final mediaByDocPath = <String, Set<String>>{};
  for (final d in List<AdminDoc>.from(docs)) {
    if (shouldSkip?.call(d) ?? (isLocalPending?.call(d.id) == true)) continue;
    if (!isExpiredSoftDelete(d.data, now)) continue;
    if (purging != null && !purging.add(d.id)) continue;
    try {
      if (def.name == 'seasons') {
        await _clearSeasonPresetForDeletedSeason(repo, d.id);
      }
      await repo.delete(def.name, d.id);
      final ids = await _deleteDocRevisionAndCollectMedia(
        repo,
        def.name,
        d.id,
        d.data,
        removeMedia: removeMedia,
      );
      if (ids.isNotEmpty) mediaByDocPath['${def.name}/${d.id}'] = ids;
    } catch (e, st) {
      ErrorReporting.capture(e, st, section: 'admin.purge');
    } finally {
      purging?.remove(d.id);
    }
  }
  final media = repo.media;
  if (mediaByDocPath.isEmpty || media == null) return;
  if (media is FirestoreMediaRepository) {
    await media.releaseMultiDocMediaRefs(mediaByDocPath).catchError((Object _) => <String>{});
    return;
  }
  for (final entry in mediaByDocPath.entries) {
    await media.releaseDocMediaRefs(entry.value, entry.key).catchError((Object _) => <String>{});
  }
}

typedef _UndoEntry = ({
  AdminBackend repo,
  String collection,
  String title,
  Map<(String, String), Map<String, dynamic>>? rollback,
  Future<void> Function()? customUndo,
});

typedef _RestoreItem = ({
  String id,
  AdminBackend repo,
  String collection,
  Map<(String, String), Map<String, dynamic>>? rollback,
  Future<void> Function()? customUndo,
  int undoGen,
});

/// Coordinates 10s batch soft-delete Undo bars, serialized per-ID write guards,
/// batched "Undo all" SnackBar presentation, deferred non-undo SnackBars,
/// trash restore / permanent delete, and 30-day lazy purge across admin list
/// screens (`CollectionListScreen` and `MessagesScreen`).
class SoftDeleteUndo {
  final PendingDelete _pending;
  final bool Function() isMounted;
  final void Function() onChanged;
  final ValueChanged<bool>? onBarChanged;
  final bool removeMedia;
  /// Optional per-item conflict check run in [_undoAll] before restoring a
  /// pending delete. Returning a non-null message skips restoring that item
  /// (leaving it soft-deleted) and displays the message after the Undo bar closes.
  final String? Function(String collection, String id)? undoConflict;
  /// Optional hook invoked after one or more pending soft-deletes are
  /// successfully rolled back by the 10-second Undo action.
  final void Function(String collection, List<String> ids)? onUndoSuccess;
  /// Optional hook invoked when soft-delete `deletedAt` timestamps are
  /// assigned (or renewed while queued/batched) for pending items.
  final void Function(String collection, Map<String, DateTime> deletedAtById)? onDeletedAtAssigned;
  /// Optional UTC/local clock override for deterministic tests.
  final DateTime Function()? clock;

  final Map<String, _UndoEntry> _entries = {};
  final Map<String, DateTime> _pendingDeletedAt = {};
  final Map<String, DateTime> _undoneCutoffs = {};
  final Map<String, Future<bool>> _inFlightWrites = {};
  final Map<String, int> _gen = {};
  final Set<String> _restoringIds = {};
  final Set<String> _purging = {};
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? _controller;
  final ValueNotifier<({int count, String title})?> _barState = ValueNotifier(null);
  Timer? _barTimer;
  bool _barMounted = false;
  bool _pendingBarTimerOnMount = false;
  bool _queuedMountDelayed = false;
  int _barMountSeq = 0;
  final Map<String, Object> _queuedBarHolds = {};
  final List<SnackBar> _deferredSnacks = [];

  SoftDeleteUndo({
    required this.isMounted,
    required this.onChanged,
    this.onBarChanged,
    this.removeMedia = true,
    this.undoConflict,
    this.onUndoSuccess,
    this.onDeletedAtAssigned,
    this.clock,
    Duration window = const Duration(seconds: 10),
  }) : _pending = PendingDelete(window: window);

  DateTime _nowUtc() => (clock?.call() ?? DateTime.now()).toUtc();

  bool get hasPending => _pending.hasPending;
  bool get hasActiveBar => _controller != null;
  bool isPending(String id) => _pending.isPending(id);
  bool isRestoring(String id) => _restoringIds.contains(id);

  bool isVisible(AdminDoc d) =>
      (!isSoftDeleted(d.data) || _restoringIds.contains(d.id)) && !_pending.isPending(d.id);

  bool isTrashed(AdminDoc d) =>
      (isSoftDeleted(d.data) || _pending.isPending(d.id)) && !_restoringIds.contains(d.id);

  bool isProtectedFromPurge(String id, [Map<String, dynamic>? data]) {
    if (_pending.isPending(id) || _restoringIds.contains(id) || _inFlightWrites.containsKey(id)) {
      return true;
    }
    final cutoff = _undoneCutoffs[id];
    final ts = data?['deletedAt'];
    if (cutoff != null && ts is DateTime && !ts.toUtc().isAfter(cutoff)) {
      return true;
    }
    return false;
  }

  void clearTransitionState() {
    _restoringIds.clear();
    _deferredSnacks.clear();
  }

  void checkLazyPurge(
    AdminBackend repo,
    CollectionDef def,
    List<AdminDoc> docs,
  ) {
    final now = _nowUtc();
    if (docs.any((d) => isExpiredSoftDelete(d.data, now) && !isProtectedFromPurge(d.id, d.data))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (isMounted()) {
          purgeExpiredSoftDeletes(
            repo,
            def,
            docs,
            clock: clock,
            shouldSkip: (d) => isProtectedFromPurge(d.id, d.data),
            purging: _purging,
            removeMedia: removeMedia,
          );
        }
      });
    }
  }

  void showSnack(ScaffoldMessengerState? messenger, SnackBar bar, {bool deferWhileUndo = false}) {
    if (!isMounted() || messenger == null || !messenger.mounted) return;
    if (deferWhileUndo && _controller != null) {
      _deferredSnacks.add(bar);
      return;
    }
    messenger.showSnackBar(bar);
  }

  void flushDeferredSnacks(ScaffoldMessengerState? messenger) {
    if (!isMounted() || messenger == null || !messenger.mounted) return;
    if (_controller != null || _deferredSnacks.isEmpty) return;
    for (final bar in _deferredSnacks) {
      messenger.showSnackBar(bar);
    }
    _deferredSnacks.clear();
  }

  Future<bool> _enqueueWrite(String id, Future<bool> Function(Future<bool>? prev) fn) {
    final prev = _inFlightWrites[id];
    final next = fn(prev);
    _inFlightWrites[id] = next;
    unawaited(
      next.whenComplete(() {
        if (identical(_inFlightWrites[id], next)) {
          _inFlightWrites.remove(id);
        }
      }).then<void>((_) {}, onError: (_) {}),
    );
    return next;
  }

  void _scheduleSoftDelete({
    required AdminBackend repo,
    required String collection,
    required String id,
    required Map<String, dynamic> docData,
    required ScaffoldMessengerState? messenger,
    required String failedMsg,
    required String undoLabel,
    required String undoAllLabel,
  }) {
    // After the 10-second Undo window closes, leave the document in
    // «المحذوفات مؤخرًا» (30-day trash) and keep inline media intact (#146).
    _pending.schedule(id, () async {
      _entries.remove(id);
      _pendingDeletedAt.remove(id);
      // Yield a microtask so synchronous expiry inside `_onBarMounted`
      // (`initState`) never calls `removeCurrentSnackBar` during `build`.
      await Future<void>.microtask(() {});
      if (!isMounted()) return;
      _syncAfterExpiry(
        messenger,
        failedMsg: failedMsg,
        undoLabel: undoLabel,
        undoAllLabel: undoAllLabel,
      );
    });
  }

  /// Restores [id] from «المحذوفات مؤخرًا» (`deletedAt: null`, plus optional
  /// [newSlug] on slug collision and `visible: true` when [restoreVisible] is
  /// true), cancelling any active 10s Undo entry and serializing after any
  /// in-flight soft-delete write.
  Future<bool> restoreFromTrash({
    required AdminBackend repo,
    required String collection,
    required String id,
    String? newSlug,
    bool restoreVisible = false,
    ScaffoldMessengerState? messenger,
    String undoFailedMsg = '',
    String undoLabel = '',
    String undoAllLabel = '',
  }) async {
    final wasPending = _pending.undo(id);
    final restoreGen = (_gen[id] ?? 0) + 1;
    _gen[id] = restoreGen;
    _entries.remove(id);
    final pendingTs = _pendingDeletedAt.remove(id);
    if (pendingTs != null) _undoneCutoffs[id] = pendingTs;
    _restoringIds.add(id);
    if (isMounted()) {
      onChanged();
      if (wasPending) {
        _syncAfterExpiry(
          messenger,
          failedMsg: undoFailedMsg,
          undoLabel: undoLabel,
          undoAllLabel: undoAllLabel,
        );
      }
    }
    var ok = false;
    await _enqueueWrite(id, (prev) async {
      if (prev != null) {
        try {
          await prev;
        } catch (_) {}
      }
      try {
        await repo.update(collection, id, {
          'deletedAt': null,
          if (restoreVisible) 'visible': true,
          'slug': ?newSlug,
        });
        ok = true;
        return false;
      } catch (_) {
        ok = false;
        rethrow;
      } finally {
        if (_gen[id] == restoreGen) _restoringIds.remove(id);
        if (isMounted()) onChanged();
      }
    });
    return ok;
  }

  /// Permanently deletes [id] from Firestore (and removes orphaned inline media
  /// when [removeMedia] is true), cancelling any active 10s Undo entry and
  /// serializing after any in-flight soft-delete write.
  Future<void> permanentDeleteFromTrash({
    required AdminBackend repo,
    required String collection,
    required String id,
    required Map<String, dynamic> docData,
    ScaffoldMessengerState? messenger,
    String undoFailedMsg = '',
    String undoLabel = '',
    String undoAllLabel = '',
  }) async {
    final wasPending = _pending.undo(id);
    final delGen = (_gen[id] ?? 0) + 1;
    _gen[id] = delGen;
    _entries.remove(id);
    _pendingDeletedAt.remove(id);
    _restoringIds.remove(id);
    _purging.add(id);
    if (isMounted()) {
      onChanged();
      if (wasPending) {
        _syncAfterExpiry(
          messenger,
          failedMsg: undoFailedMsg,
          undoLabel: undoLabel,
          undoAllLabel: undoAllLabel,
        );
      }
    }
    try {
      await _enqueueWrite(id, (prev) async {
        if (prev != null) {
          try {
            await prev;
          } catch (_) {}
        }
        if (collection == 'seasons') {
          await _clearSeasonPresetForDeletedSeason(repo, id);
        }
        await repo.delete(collection, id);
        await _cleanupDeletedDocExtras(repo, collection, id, docData, removeMedia: removeMedia);
        return false;
      });
    } finally {
      _purging.remove(id);
    }
  }

  Future<void> delete({
    required AdminBackend repo,
    required String collection,
    required AdminDoc doc,
    required String title,
    required ScaffoldMessengerState? messenger,
    required String failedMsg,
    required String undoLabel,
    required String undoAllLabel,
  }) async {
    final id = doc.id;
    if (_pending.isPending(id)) return;
    final docData = doc.data;
    final prevCutoff = _undoneCutoffs[id];
    var deleteNow = _nowUtc();
    if (prevCutoff != null && !deleteNow.isAfter(prevCutoff)) {
      deleteNow = prevCutoff.add(const Duration(milliseconds: 1));
    }
    final gen = (_gen[id] ?? 0) + 1;
    _gen[id] = gen;
    _restoringIds.remove(id);
    _pendingDeletedAt[id] = deleteNow;

    final priorPending = [
      for (final entry in _entries.entries.toList())
        if (entry.key != id && _pending.isPending(entry.key)) (id: entry.key, info: entry.value),
    ];

    // Register before awaiting Firestore so rapid consecutive deletes and immediate
    // "Undo all" taps always operate on the full batch atomically.
    _entries[id] = (repo: repo, collection: collection, title: title, rollback: null, customUndo: null);
    _scheduleSoftDelete(
      repo: repo,
      collection: collection,
      id: id,
      docData: docData,
      messenger: messenger,
      failedMsg: failedMsg,
      undoLabel: undoLabel,
      undoAllLabel: undoAllLabel,
    );
    onChanged();

    // Acquire holds BEFORE scheduling _barTimer so renewal anchors stay aligned at t = 10s.
    final initialToken = _pending.holdAll([id])[id];
    final priorTokens = priorPending.isEmpty
        ? const <String, Object>{}
        : _pending.holdAll([for (final p in priorPending) p.id]);

    _presentBar(
      messenger,
      title: title,
      fallbackRepo: repo,
      fallbackCollection: collection,
      failedMsg: failedMsg,
      undoLabel: undoLabel,
      undoAllLabel: undoAllLabel,
      resetTimer: true,
    );

    unawaited(_enqueueWrite(id, (priorSelfWrite) async {
      if (priorSelfWrite != null) {
        try {
          await priorSelfWrite;
        } catch (_) {}
      }
      var written = false;
      try {
        await repo.update(collection, id, {'deletedAt': deleteNow});
        written = true;
      } catch (e) {
        if (isMounted() && _gen[id] == gen) {
          _pending.undo(id);
          _entries.remove(id);
          _pendingDeletedAt.remove(id);
          onChanged();
          _syncAfterExpiry(
            messenger,
            failedMsg: failedMsg,
            undoLabel: undoLabel,
            undoAllLabel: undoAllLabel,
          );
          showSnack(
            messenger,
            SnackBar(content: Text(failedMsg.replaceAll('{e}', formatAdminError(e)))),
            deferWhileUndo: true,
          );
        }
        return false;
      }
      if (!isMounted()) return written;
      if (_gen[id] == gen) {
        await _pending.releaseHold(id, extend: true, token: initialToken);
        if (isMounted()) {
          _syncAfterExpiry(
            messenger,
            failedMsg: failedMsg,
            undoLabel: undoLabel,
            undoAllLabel: undoAllLabel,
          );
        }
      }
      return written;
    }));

    // Renew deletedAt for prior pending items, serialized per item so slower earlier
    // renewals never overwrite newer deletedAt timestamps.
    _renewPriorPending(
      priorPending,
      priorTokens,
      deleteNow,
      messenger,
      failedMsg: failedMsg,
      undoLabel: undoLabel,
      undoAllLabel: undoAllLabel,
    );
  }

  /// Soft-deletes [items] in one chunked WriteBatch (up to 400 ops/batch),
  /// registers them in the shared 10-second Undo window, and commits hard
  /// deletes on expiry unless undone.
  Future<void> deleteBatch({
    required AdminBackend repo,
    required String collection,
    required List<({AdminDoc doc, String title})> items,
    required ScaffoldMessengerState? messenger,
    required String failedMsg,
    required String undoLabel,
    required String undoAllLabel,
    Map<(String, String), Map<String, dynamic>> extraUpdates = const {},
    Map<String, Map<(String, String), Map<String, dynamic>>> rollbackById = const {},
    Map<String, dynamic> Function(String id, DateTime deleteNow)? docPatch,
    Future<void> Function(List<String> batchIds, DateTime deleteNow)? customCommit,
    Future<void> Function(String id)? customUndo,
    VoidCallback? onBatchCommitted,
    VoidCallback? onBatchRollback,
  }) async {
    final batchItems = [
      for (final item in items)
        if (!_pending.isPending(item.doc.id)) item,
    ];
    if (batchItems.isEmpty) return;

    var deleteNow = _nowUtc();
    for (final item in batchItems) {
      final prevCutoff = _undoneCutoffs[item.doc.id];
      if (prevCutoff != null && !deleteNow.isAfter(prevCutoff)) {
        deleteNow = prevCutoff.add(const Duration(milliseconds: 1));
      }
    }

    final batchIds = [for (final item in batchItems) item.doc.id];
    final batchIdSet = batchIds.toSet();
    final priorPending = [
      for (final entry in _entries.entries.toList())
        if (!batchIdSet.contains(entry.key) && _pending.isPending(entry.key))
          (id: entry.key, info: entry.value),
    ];

    final gens = <String, int>{};
    for (final item in batchItems) {
      final id = item.doc.id;
      final docData = item.doc.data;
      final gen = (_gen[id] ?? 0) + 1;
      _gen[id] = gen;
      gens[id] = gen;
      _restoringIds.remove(id);
      _pendingDeletedAt[id] = deleteNow;
      _entries[id] = (
        repo: repo,
        collection: collection,
        title: item.title,
        rollback: rollbackById[id],
        customUndo: customUndo == null ? null : () => customUndo(id),
      );
      _scheduleSoftDelete(
        repo: repo,
        collection: collection,
        id: id,
        docData: docData,
        messenger: messenger,
        failedMsg: failedMsg,
        undoLabel: undoLabel,
        undoAllLabel: undoAllLabel,
      );
    }
    onChanged();

    final batchTokens = _pending.holdAll(batchIds);
    final priorTokens = priorPending.isEmpty
        ? const <String, Object>{}
        : _pending.holdAll([for (final p in priorPending) p.id]);

    _presentBar(
      messenger,
      title: batchItems.last.title,
      fallbackRepo: repo,
      fallbackCollection: collection,
      failedMsg: failedMsg,
      undoLabel: undoLabel,
      undoAllLabel: undoAllLabel,
      resetTimer: true,
    );

    final priorSelfWrites = <Future<bool>>[
      for (final id in batchIds) ?_inFlightWrites[id],
    ];
    final batchFuture = () async {
      for (final prev in priorSelfWrites) {
        try {
          await prev;
        } catch (_) {}
      }
      var written = false;
      var keepForRecovery = false;
      try {
        if (customCommit != null) {
          await customCommit(batchIds, deleteNow);
          written = true;
          onDeletedAtAssigned?.call(collection, {for (final id in batchIds) id: deleteNow});
          onBatchCommitted?.call();
        } else {
          final updates = <(String, String), Map<String, dynamic>>{
            ...extraUpdates,
            for (final id in batchIds)
              (collection, id): docPatch != null ? docPatch(id, deleteNow) : {'deletedAt': deleteNow},
          };
          final fullRollback = <(String, String), Map<String, dynamic>>{
            for (final id in batchIds) (collection, id): {'deletedAt': null},
            for (final rb in rollbackById.values) ...rb,
          };
          final unrecovered = await _commitBatchWithRollback(
            repo,
            updates: updates,
            fullRollback: fullRollback,
          );
          if (unrecovered != null) {
            keepForRecovery = true;
            written = true;
            _retainPartialRollback(batchIds, gens, rollbackById, unrecovered);
            if (isMounted()) {
              showSnack(
                messenger,
                SnackBar(content: Text(failedMsg.replaceAll('{e}', formatAdminError(unrecovered.error)))),
                deferWhileUndo: true,
              );
            }
          } else {
            written = true;
            onDeletedAtAssigned?.call(collection, {for (final id in batchIds) id: deleteNow});
            onBatchCommitted?.call();
          }
        }
      } catch (e) {
        onBatchRollback?.call();
        if (isMounted()) {
          var anyRolledBack = false;
          for (final id in batchIds) {
            if (_gen[id] == gens[id]) {
              _pending.undo(id);
              _entries.remove(id);
              _pendingDeletedAt.remove(id);
              anyRolledBack = true;
            }
          }
          if (anyRolledBack) {
            onChanged();
            _syncAfterExpiry(
              messenger,
              failedMsg: failedMsg,
              undoLabel: undoLabel,
              undoAllLabel: undoAllLabel,
            );
            showSnack(
              messenger,
              SnackBar(content: Text(failedMsg.replaceAll('{e}', formatAdminError(e)))),
              deferWhileUndo: true,
            );
          }
        }
        return false;
      }
      if (!isMounted()) return written;
      for (final id in batchIds) {
        if (_gen[id] == gens[id]) {
          await _pending.releaseHold(id, extend: !keepForRecovery, token: batchTokens[id]);
        }
      }
      if (isMounted()) {
        _syncAfterExpiry(
          messenger,
          failedMsg: failedMsg,
          undoLabel: undoLabel,
          undoAllLabel: undoAllLabel,
        );
      }
      return written;
    }();
    for (final id in batchIds) {
      _inFlightWrites[id] = batchFuture;
      unawaited(batchFuture.whenComplete(() {
        if (identical(_inFlightWrites[id], batchFuture)) {
          _inFlightWrites.remove(id);
        }
      }));
    }

    _renewPriorPending(
      priorPending,
      priorTokens,
      deleteNow,
      messenger,
      failedMsg: failedMsg,
      undoLabel: undoLabel,
      undoAllLabel: undoAllLabel,
    );
  }

  void _retainPartialRollback(
    List<String> batchIds,
    Map<String, int> gens,
    Map<String, Map<(String, String), Map<String, dynamic>>> rollbackById,
    ({Object error, Map<(String, String), Map<String, dynamic>> rollback}) unrecovered,
  ) {
    final committed = unrecovered.rollback;
    for (final id in batchIds) {
      if (_gen[id] != gens[id]) continue;
      final entry = _entries[id];
      if (entry == null) continue;
      final scoped = rollbackById[id];
      final narrowed = scoped == null
          ? {if (committed.containsKey((entry.collection, id))) (entry.collection, id): committed[(entry.collection, id)]!}
          : {for (final k in scoped.keys) if (committed.containsKey(k)) k: committed[k]!};
      if (narrowed.isEmpty) {
        _pending.undo(id);
        _entries.remove(id);
        _pendingDeletedAt.remove(id);
      } else {
        _entries[id] = (repo: entry.repo, collection: entry.collection, title: entry.title, rollback: narrowed, customUndo: entry.customUndo);
      }
    }
  }

  void _renewPriorPending(
    List<({String id, _UndoEntry info})> priorPending,
    Map<String, Object> priorTokens,
    DateTime deleteNow,
    ScaffoldMessengerState? messenger, {
    required String failedMsg,
    required String undoLabel,
    required String undoAllLabel,
  }) {
    for (final p in priorPending) {
      final token = priorTokens[p.id];
      final priorGen = _gen[p.id];
      _pendingDeletedAt[p.id] = deleteNow;
      unawaited(_enqueueWrite(p.id, (prevChain) async {
        var priorWritten = true;
        if (prevChain != null) {
          try {
            priorWritten = await prevChain;
          } catch (_) {
            priorWritten = false;
          }
        }
        if (!isMounted() || _gen[p.id] != priorGen || !_pending.isPending(p.id)) {
          return priorWritten;
        }
        var renewed = false;
        try {
          await p.info.repo.update(p.info.collection, p.id, {'deletedAt': deleteNow});
          renewed = true;
          onDeletedAtAssigned?.call(p.info.collection, {p.id: deleteNow});
        } catch (_) {}
        if (!isMounted()) return priorWritten || renewed;
        if (_gen[p.id] == priorGen) {
          await _pending.releaseHold(p.id, extend: renewed, token: token);
          if (isMounted()) {
            _syncAfterExpiry(
              messenger,
              failedMsg: failedMsg,
              undoLabel: undoLabel,
              undoAllLabel: undoAllLabel,
            );
          }
        }
        return priorWritten || renewed;
      }));
    }
  }

  void _clearActiveBarState() {
    _barTimer?.cancel();
    _barTimer = null;
    _controller = null;
    _barState.value = null;
    _barMounted = false;
    _pendingBarTimerOnMount = false;
    _queuedMountDelayed = false;
  }

  void _dismissController(
    ScaffoldMessengerState? messenger,
    ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? ctrl,
    bool wasMounted, {
    bool dismissUnrelatedIfIdle = false,
  }) {
    if (messenger == null || !messenger.mounted) return;
    if (wasMounted || (ctrl == null && dismissUnrelatedIfIdle)) {
      messenger.removeCurrentSnackBar();
    }
  }

  void _holdPendingWhileQueued(int seq) {
    if (!_queuedMountDelayed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!isMounted() || _controller == null || seq != _barMountSeq || _barMounted) return;
        _queuedMountDelayed = true;
      });
    }
    final missing = [
      for (final pid in _pending.pendingIds)
        if (!_queuedBarHolds.containsKey(pid)) pid,
    ];
    if (missing.isEmpty) return;
    _queuedBarHolds.addAll(_pending.holdAll(missing));
  }

  void _onBarMounted(
    int seq,
    ScaffoldMessengerState messenger, {
    required String failedMsg,
    required String undoLabel,
    required String undoAllLabel,
  }) {
    if (!isMounted() || _controller == null || seq != _barMountSeq) return;
    _barMounted = true;
    final delayed = _queuedMountDelayed;
    _queuedMountDelayed = false;
    if (_pendingBarTimerOnMount) {
      _pendingBarTimerOnMount = false;
      _scheduleBarTimer(
        messenger,
        failedMsg: failedMsg,
        undoLabel: undoLabel,
        undoAllLabel: undoAllLabel,
      );
    }
    if (_queuedBarHolds.isEmpty) return;
    final holds = Map<String, Object>.from(_queuedBarHolds);
    _queuedBarHolds.clear();
    final mountNow = _nowUtc();
    final delayedIds = delayed
        ? [
            for (final pid in holds.keys)
              if (_pending.isPending(pid)) pid,
          ]
        : const <String>[];
    if (delayedIds.isEmpty) {
      for (final e in holds.entries) {
        unawaited(_pending.releaseHold(e.key, extend: false, token: e.value));
      }
      return;
    }
    final freshTokens = _pending.holdAll(delayedIds);
    for (final e in holds.entries) {
      unawaited(_pending.releaseHold(e.key, extend: false, token: e.value));
    }
    for (final pid in delayedIds) {
      final info = _entries[pid];
      final freshToken = freshTokens[pid];
      final gen = _gen[pid];
      if (info == null || freshToken == null || gen == null) {
        if (freshToken != null) {
          unawaited(_pending.releaseHold(pid, extend: false, token: freshToken));
        }
        continue;
      }
      final prevCutoff = _undoneCutoffs[pid];
      var renewedAt = mountNow;
      if (prevCutoff != null && !renewedAt.isAfter(prevCutoff)) {
        renewedAt = prevCutoff.add(const Duration(milliseconds: 1));
      }
      _pendingDeletedAt[pid] = renewedAt;
      unawaited(_enqueueWrite(pid, (prevChain) async {
        var priorWritten = true;
        if (prevChain != null) {
          try {
            priorWritten = await prevChain;
          } catch (_) {
            priorWritten = false;
          }
        }
        if (!isMounted() || _gen[pid] != gen || !_pending.isPending(pid)) {
          return priorWritten;
        }
        var renewed = false;
        try {
          await info.repo.update(info.collection, pid, {'deletedAt': renewedAt});
          renewed = true;
          onDeletedAtAssigned?.call(info.collection, {pid: renewedAt});
        } catch (_) {}
        if (!isMounted()) return priorWritten || renewed;
        if (_gen[pid] == gen) {
          await _pending.releaseHold(pid, extend: renewed, token: freshToken);
          if (isMounted()) {
            _syncAfterExpiry(
              messenger,
              failedMsg: failedMsg,
              undoLabel: undoLabel,
              undoAllLabel: undoAllLabel,
            );
          }
        }
        return priorWritten || renewed;
      }));
    }
  }

  void _syncAfterExpiry(
    ScaffoldMessengerState? messenger, {
    required String failedMsg,
    required String undoLabel,
    required String undoAllLabel,
  }) {
    if (!isMounted()) return;
    if (!_pending.hasPending) {
      final prevCtrl = _controller;
      final wasMounted = _barMounted;
      _clearActiveBarState();
      if (prevCtrl != null) {
        onBarChanged?.call(false);
        _dismissController(messenger, prevCtrl, wasMounted);
        onChanged();
      }
      flushDeferredSnacks(messenger);
      return;
    }
    final pendingCount = _pending.pendingIds.length;
    if (_controller == null || _barState.value?.count == pendingCount) return;
    final last = _entries.values.isNotEmpty ? _entries.values.last : null;
    if (last == null) return;
    _presentBar(
      messenger,
      title: last.title,
      fallbackRepo: last.repo,
      fallbackCollection: last.collection,
      failedMsg: failedMsg,
      undoLabel: undoLabel,
      undoAllLabel: undoAllLabel,
      resetTimer: false,
    );
  }

  void _scheduleBarTimer(
    ScaffoldMessengerState messenger, {
    required String failedMsg,
    required String undoLabel,
    required String undoAllLabel,
  }) {
    _barTimer?.cancel();
    _barTimer = Timer(_pending.window, () {
      if (!isMounted()) return;
      if (_pending.hasPending && _entries.values.isNotEmpty) {
        final last = _entries.values.last;
        _presentBar(
          messenger,
          title: last.title,
          fallbackRepo: last.repo,
          fallbackCollection: last.collection,
          failedMsg: failedMsg,
          undoLabel: undoLabel,
          undoAllLabel: undoAllLabel,
          resetTimer: true,
        );
        return;
      }
      final prevCtrl = _controller;
      final wasMounted = _barMounted;
      _clearActiveBarState();
      if (prevCtrl != null) {
        onBarChanged?.call(false);
        _dismissController(messenger, prevCtrl, wasMounted);
        onChanged();
      }
      flushDeferredSnacks(messenger);
    });
  }

  Future<void> _undoAll(
    ScaffoldMessengerState messenger, {
    required AdminBackend fallbackRepo,
    required String fallbackCollection,
    required String failedMsg,
  }) async {
    final prevCtrl = _controller;
    final wasMounted = _barMounted;
    _clearActiveBarState();
    _queuedBarHolds.clear();
    if (prevCtrl != null) onBarChanged?.call(false);
    _dismissController(messenger, prevCtrl, wasMounted);

    final ids = _pending.pendingIds.toList();
    final undone = <({
      String id,
      AdminBackend repo,
      String collection,
      Map<(String, String), Map<String, dynamic>>? rollback,
      Future<void> Function()? customUndo,
      Future<bool>? inFlight,
      int undoGen,
    })>[];
    String? conflictMsg;
    for (final pid in ids) {
      final entry = _entries[pid];
      final collection = entry?.collection ?? fallbackCollection;
      final conflict = undoConflict?.call(collection, pid);
      if (conflict != null) {
        _pending.undo(pid);
        _entries.remove(pid);
        _pendingDeletedAt.remove(pid);
        conflictMsg = conflict;
        continue;
      }
      if (_pending.undo(pid)) {
        final undoGen = (_gen[pid] ?? 0) + 1;
        _gen[pid] = undoGen;
        _entries.remove(pid);
        final deletedAt = _pendingDeletedAt.remove(pid);
        if (deletedAt != null) _undoneCutoffs[pid] = deletedAt;
        _restoringIds.add(pid);
        undone.add((
          id: pid,
          repo: entry?.repo ?? fallbackRepo,
          collection: collection,
          rollback: entry?.rollback,
          customUndo: entry?.customUndo,
          inFlight: _inFlightWrites[pid],
          undoGen: undoGen,
        ));
      }
    }
    if (isMounted() && (prevCtrl != null || undone.isNotEmpty || conflictMsg != null)) onChanged();
    // Yield past SnackBarAction._handlePressed()'s trailing hideCurrentSnackBar call
    // so flushed errors are not immediately dismissed as if they were the Undo bar.
    await Future<void>.microtask(() {});
    flushDeferredSnacks(messenger);
    if (conflictMsg != null) {
      showSnack(messenger, SnackBar(content: Text(conflictMsg)));
    }
    if (undone.isEmpty) return;

    if (undone.length == 1) {
      final item = undone.single;
      await _enqueueWrite(item.id, (_) async {
        var hadSoftDeleteWrite = true;
        if (item.inFlight != null) {
          try {
            hadSoftDeleteWrite = await item.inFlight!;
          } catch (_) {
            hadSoftDeleteWrite = false;
          }
        }
        if (!hadSoftDeleteWrite) {
          if (_gen[item.id] == item.undoGen) _restoringIds.remove(item.id);
          if (isMounted()) onChanged();
          return false;
        }
        try {
          final rb = item.rollback;
          if (item.customUndo != null) {
            await item.customUndo!();
          } else if (rb != null && rb.isNotEmpty) {
            await batchWriteChunked(item.repo, updates: rb, existingOnly: true);
          } else {
            await item.repo.update(item.collection, item.id, {'deletedAt': null});
          }
          onUndoSuccess?.call(item.collection, [item.id]);
          return false;
        } catch (e) {
          if (isMounted()) {
            showSnack(
              messenger,
              SnackBar(content: Text(failedMsg.replaceAll('{e}', formatAdminError(e)))),
              deferWhileUndo: true,
            );
          }
          return true;
        } finally {
          if (_gen[item.id] == item.undoGen) _restoringIds.remove(item.id);
          if (isMounted()) onChanged();
        }
      });
      return;
    }

    // Batch-restore multiple undone items per repo using chunked WriteBatch.
    final toRestore = <_RestoreItem>[];
    final readyChecks = <Future<void>>[];
    for (final item in undone) {
      readyChecks.add(() async {
        var hadSoftDeleteWrite = true;
        if (item.inFlight != null) {
          try {
            hadSoftDeleteWrite = await item.inFlight!;
          } catch (_) {
            hadSoftDeleteWrite = false;
          }
        }
        if (!hadSoftDeleteWrite) {
          if (_gen[item.id] == item.undoGen) _restoringIds.remove(item.id);
          return;
        }
        toRestore.add((
          id: item.id,
          repo: item.repo,
          collection: item.collection,
          rollback: item.rollback,
          customUndo: item.customUndo,
          undoGen: item.undoGen,
        ));
      }());
    }
    await Future.wait(readyChecks);
    if (toRestore.isEmpty) {
      if (isMounted()) onChanged();
      return;
    }

    final byRepo = <AdminBackend, List<_RestoreItem>>{};
    for (final item in toRestore) {
      (byRepo[item.repo] ??= []).add(item);
    }
    final restoreFutures = <Future<void>>[];
    for (final entry in byRepo.entries) {
      final repo = entry.key;
      final group = entry.value;
      final future = () async {
        try {
          final updates = <(String, String), Map<String, dynamic>>{};
          final customUndos = <Future<void> Function()>[];
          for (final item in group) {
            if (item.customUndo != null) {
              customUndos.add(item.customUndo!);
            } else {
              final rb = item.rollback;
              updates.addAll(rb != null && rb.isNotEmpty ? rb : {(item.collection, item.id): {'deletedAt': null}});
            }
          }
          if (updates.isNotEmpty) await batchWriteChunked(repo, updates: updates, existingOnly: true);
          Object? firstError;
          for (final fn in customUndos) {
            try {
              await fn();
            } catch (e) {
              firstError ??= e;
            }
          }
          if (firstError != null) throw firstError;
          if (onUndoSuccess != null) {
            final byCol = <String, List<String>>{};
            for (final item in group) {
              (byCol[item.collection] ??= []).add(item.id);
            }
            for (final e in byCol.entries) {
              onUndoSuccess!(e.key, e.value);
            }
          }
          return false;
        } catch (e) {
          if (isMounted()) {
            showSnack(
              messenger,
              SnackBar(content: Text(failedMsg.replaceAll('{e}', formatAdminError(e)))),
              deferWhileUndo: true,
            );
          }
          return true;
        } finally {
          for (final item in group) {
            if (_gen[item.id] == item.undoGen) _restoringIds.remove(item.id);
          }
          if (isMounted()) onChanged();
        }
      }();
      for (final item in group) {
        _inFlightWrites[item.id] = future;
        unawaited(future.whenComplete(() {
          if (identical(_inFlightWrites[item.id], future)) {
            _inFlightWrites.remove(item.id);
          }
        }));
      }
      restoreFutures.add(future);
    }
    await Future.wait(restoreFutures);
  }

  void _presentBar(
    ScaffoldMessengerState? messenger, {
    required String title,
    required AdminBackend fallbackRepo,
    required String fallbackCollection,
    required String failedMsg,
    required String undoLabel,
    required String undoAllLabel,
    required bool resetTimer,
  }) {
    if (!isMounted() || messenger == null || !messenger.mounted) return;
    final pendingCount = _pending.pendingIds.length;
    if (pendingCount == 0) return;
    final wantMulti = pendingCount > 1;
    final prevMulti = (_barState.value?.count ?? 0) > 1;
    _barState.value = (count: pendingCount, title: title);
    onBarChanged?.call(true);

    if (_controller != null && prevMulti == wantMulti) {
      if (!_barMounted) {
        _holdPendingWhileQueued(_barMountSeq);
        if (resetTimer) _pendingBarTimerOnMount = true;
        return;
      }
      if (resetTimer) {
        _scheduleBarTimer(
          messenger,
          failedMsg: failedMsg,
          undoLabel: undoLabel,
          undoAllLabel: undoAllLabel,
        );
      }
      return;
    }

    final prevCtrl = _controller;
    final wasMounted = _barMounted;
    if (resetTimer) {
      _barTimer?.cancel();
      _barTimer = null;
    }
    _controller = null;
    _barMounted = false;
    _dismissController(
      messenger,
      prevCtrl,
      wasMounted,
      dismissUnrelatedIfIdle: resetTimer,
    );
    final mountSeq = ++_barMountSeq;
    if (resetTimer || !wasMounted) {
      _holdPendingWhileQueued(mountSeq);
      _pendingBarTimerOnMount = true;
    }
    final undoController = messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.fixed,
        duration: _pending.window,
        persist: true,
        content: _UndoBarContent(
          barState: _barState,
          initialCount: pendingCount,
          initialTitle: title,
          messenger: messenger,
          isActive: () => isMounted() && _controller != null && mountSeq == _barMountSeq,
          onMount: () => _onBarMounted(
            mountSeq,
            messenger,
            failedMsg: failedMsg,
            undoLabel: undoLabel,
            undoAllLabel: undoAllLabel,
          ),
        ),
        action: SnackBarAction(
          label: wantMulti ? undoAllLabel : undoLabel,
          onPressed: () => _undoAll(
            messenger,
            fallbackRepo: fallbackRepo,
            fallbackCollection: fallbackCollection,
            failedMsg: failedMsg,
          ),
        ),
      ),
    );
    _controller = undoController;
    onChanged();
    undoController.closed.then((_) {
      if (identical(_controller, undoController)) {
        final holds = Map<String, Object>.from(_queuedBarHolds);
        _queuedBarHolds.clear();
        _clearActiveBarState();
        for (final e in holds.entries) {
          unawaited(_pending.releaseHold(e.key, extend: false, token: e.value));
        }
        onBarChanged?.call(false);
        onChanged();
        flushDeferredSnacks(messenger);
      }
    });
  }

  void dispose() {
    _barTimer?.cancel();
    _barTimer = null;
    final wasMounted = _barMounted;
    _barMounted = false;
    _pendingBarTimerOnMount = false;
    _queuedMountDelayed = false;
    _queuedBarHolds.clear();
    _barMountSeq++;
    final ctrl = _controller;
    _controller = null;
    if (ctrl != null) {
      if (wasMounted) {
        // Defer close() out of State.dispose()'s locked finalizeTree phase, and keep
        // _barState alive until the ~250 ms exit transition finishes so late or sibling
        // Scaffold rebuilds never observe a disposed ValueNotifier.
        Future<void>.microtask(() {
          try {
            ctrl.close();
          } catch (_) {}
        });
      }
      unawaited(ctrl.closed.whenComplete(_barState.dispose));
    } else {
      _barState.dispose();
    }
    _deferredSnacks.clear();
    _pending.dispose();
    _entries.clear();
    _pendingDeletedAt.clear();
    _undoneCutoffs.clear();
    _inFlightWrites.clear();
    _gen.clear();
    _restoringIds.clear();
  }
}

Future<({Object error, Map<(String, String), Map<String, dynamic>> rollback})?> _commitBatchWithRollback(
  AdminBackend repo, {
  required Map<(String, String), Map<String, dynamic>> updates,
  required Map<(String, String), Map<String, dynamic>> fullRollback,
  int chunkSize = AdminRepository.maxBatchOps,
}) async {
  if (updates.length <= chunkSize) {
    await repo.batchWrite(updates: updates, existingOnly: true);
    return null;
  }
  final committedKeys = <(String, String)>{};
  final entries = updates.entries.toList(growable: false);
  try {
    for (var i = 0; i < entries.length; i += chunkSize) {
      final end = (i + chunkSize < entries.length) ? i + chunkSize : entries.length;
      final chunk = {for (var j = i; j < end; j++) entries[j].key: entries[j].value};
      await repo.batchWrite(updates: chunk, existingOnly: true);
      committedKeys.addAll(chunk.keys);
    }
    return null;
  } catch (e) {
    if (committedKeys.isEmpty) rethrow;
    final partialRollback = {
      for (final k in committedKeys)
        if (fullRollback.containsKey(k)) k: fullRollback[k]!,
    };
    if (partialRollback.isEmpty) rethrow;
    try {
      await batchWriteChunked(repo, updates: partialRollback, chunkSize: chunkSize, existingOnly: true);
    } catch (_) {
      return (error: e, rollback: partialRollback);
    }
    rethrow;
  }
}

class _UndoBarContent extends StatefulWidget {
  final ValueNotifier<({int count, String title})?> barState;
  final int initialCount;
  final String initialTitle;
  final ScaffoldMessengerState messenger;
  final bool Function() isActive;
  final VoidCallback onMount;

  const _UndoBarContent({
    required this.barState,
    required this.initialCount,
    required this.initialTitle,
    required this.messenger,
    required this.isActive,
    required this.onMount,
  });

  @override
  State<_UndoBarContent> createState() => _UndoBarContentState();
}

class _UndoBarContentState extends State<_UndoBarContent> {
  bool _obsolete = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    if (!widget.isActive()) {
      _obsolete = true;
      Future<void>.microtask(() {
        if (!_disposed && widget.messenger.mounted) {
          widget.messenger.removeCurrentSnackBar();
        }
      });
      return;
    }
    widget.onMount();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_obsolete) return const SizedBox.shrink();
    return ValueListenableBuilder<({int count, String title})?>(
      valueListenable: widget.barState,
      builder: (ctx, state, _) {
        final count = state?.count ?? widget.initialCount;
        final lastTitle = state?.title ?? widget.initialTitle;
        final text = count > 1
            ? ctx.tr('deletedItemMultiUndo', {'n': '$count', 'last': lastTitle})
            : ctx.tr('deletedItemUndo', {'n': lastTitle});
        return Text(text);
      },
    );
  }
}
