import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../core/bootstrap_cache.dart';
import '../core/bootstrap_rest_fetch.dart';
import '../domain/custom_content.dart';
import '../domain/features.dart';
import '../domain/models.dart';
import 'error_reporting.dart';
import 'firebase_bootstrap.dart' show firestoreSettings;
import 'seed_data.dart';
import 'stream_watchdog.dart';

class ContactUnavailableException implements Exception {
  @override
  String toString() => 'Contact form is unavailable (Firebase not configured).';
}

/// Outcome of a public contact form submission ([ContentRepository.submitContact]).
enum ContactSubmitStatus { sent, queuedOffline }

class ContactSubmitResult {
  final ContactSubmitStatus status;

  /// Generated document ID in `contact_messages/{msgId}` for this submission.
  final String? msgId;

  /// When [status] is [ContactSubmitStatus.queuedOffline], completes when
  /// Firestore syncs the queued batch or errors if security rules reject it.
  final Future<void>? pendingCommit;

  const ContactSubmitResult._(this.status, {this.msgId, this.pendingCommit});

  static const sent = ContactSubmitResult._(ContactSubmitStatus.sent);

  const ContactSubmitResult.queuedOffline({String? msgId, Future<void>? pendingCommit})
      : this._(ContactSubmitStatus.queuedOffline, msgId: msgId, pendingCommit: pendingCommit);

  bool get isSent => status == ContactSubmitStatus.sent;
  bool get isQueuedOffline => status == ContactSubmitStatus.queuedOffline;
}

/// Default page size for the `/news` archive cursor pagination (ADR-224).
const int newsArchivePageSize = 20;

/// One page of `/news` archive announcements sorted newest-first.
class NewsArchivePage {
  final List<Alert> items;
  final Object? lastDoc;
  final bool hasMore;
  const NewsArchivePage({required this.items, this.lastDoc, this.hasMore = false});
}

int compareNewsAlerts(Alert a, Alert b) {
  final da = a.updatedAt ?? a.startsAt ?? a.endsAt ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  final db = b.updatedAt ?? b.startsAt ?? b.endsAt ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  final byDate = db.compareTo(da);
  if (byDate != 0) return byDate;
  final byOrder = a.order.compareTo(b.order);
  return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
}

class _NewsArchiveCursor {
  final List<Alert> items;
  final int offset;
  const _NewsArchiveCursor(this.items, this.offset);
}

NewsArchivePage _sliceNewsArchive(List<Alert> sorted, {required int limit, int offset = 0}) {
  final pageSize = limit < 1 ? 1 : limit;
  final start = offset > 0 ? offset : 0;
  if (start >= sorted.length) return const NewsArchivePage(items: []);
  final end = start + pageSize < sorted.length ? start + pageSize : sorted.length;
  final hasMore = end < sorted.length;
  return NewsArchivePage(
    items: sorted.sublist(start, end),
    lastDoc: hasMore ? _NewsArchiveCursor(sorted, end) : null,
    hasMore: hasMore,
  );
}

NewsArchivePage _paginateSeedAlerts(Iterable<Alert> alerts, {required int limit, Object? startAfter}) {
  if (startAfter is _NewsArchiveCursor) {
    return _sliceNewsArchive(startAfter.items, limit: limit, offset: startAfter.offset);
  }
  final sorted = alerts.where((a) => a.visible && !isTestOrDraftAlert(a)).toList()..sort(compareNewsAlerts);
  return _sliceNewsArchive(sorted, limit: limit, offset: startAfter is int ? startAfter : 0);
}

/// Read access to the public content + the one public write (contact form).
abstract class ContentRepository {
  /// True when content comes from Firestore (false = bundled seed data).
  bool get isLive;

  /// True while any visible content is being served from the bundled seed
  /// (no Firebase, database not seeded yet, or a query fell back).
  ValueListenable<bool> get servingSeed;

  /// Synchronously available `settings/church` decoded before first build
  /// (e.g. `WebBootstrapCache` on web warm boot or [SeedRepository]), or `null`
  /// when callers must wait for [settings].
  ChurchSettings? get initialSettings => null;

  /// Synchronously available `settings/features` decoded before first build
  /// (e.g. `WebBootstrapCache` on web warm boot or [SeedRepository]), or `null`
  /// when callers must wait for [features].
  FeatureSettings? get initialFeatures => null;

  Stream<ChurchSettings> settings();

  /// Section toggles + home layout (`settings/features`; defaults = all on).
  Stream<FeatureSettings> features();
  Stream<List<Alert>> alerts();

  /// One newest-first page of public announcements for `/news` (ADR-224).
  Future<NewsArchivePage> newsArchivePage({int limit = newsArchivePageSize, Object? startAfter});
  Stream<List<Season>> seasons();
  Stream<List<Liturgy>> liturgies();
  Stream<List<Meeting>> meetings();
  Stream<List<Activity>> activities();
  Stream<List<Facility>> facilities();
  Stream<List<Priest>> priests();
  Stream<List<Milestone>> milestones();
  Stream<List<Saint>> saints();

  /// Admin-defined categories, their items and custom pages (ADR-027). Not
  /// in the bundled seed: empty until an admin creates some.
  Stream<List<CustomCategory>> categories();
  Stream<List<CategoryEntry>> entries();
  Stream<List<CustomPage>> pages();

  /// Generic guarded stream for an admin-defined public collection (e.g.
  /// `donations/{id}`): empty in seed, public reads published documents only.
  Stream<List<T>> watchCustomCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap,
  );

  /// Generic guarded stream for a single settings document (e.g.
  /// `settings/contact`, `settings/assistant`); missing = [fallback].
  Stream<T> watchGuardedDoc<T>(
    String key,
    String docPath,
    T Function(Map<String, dynamic> data) fromMap, {
    required T fallback,
  });

  /// Writes a validated contact message (payload from validateContactForm).
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang});

  /// Best-effort check after restart whether previously queued offline writes
  /// have been flushed to Firestore and exist on the server (returns true only
  /// when the server confirms the document exists).
  Future<bool> verifyPendingContactWrites({
    String? msgId,
    Duration timeout = const Duration(seconds: 5),
  });
}

/// Offline / unconfigured implementation backed by assets/seed/seed.json.
class SeedRepository implements ContentRepository {
  final SeedData seed;
  SeedRepository(this.seed);

  @override
  bool get isLive => false;

  @override
  final ValueListenable<bool> servingSeed = ValueNotifier<bool>(true);

  Stream<T> _once<T>(T v) => Stream<T>.value(v);

  @override
  ChurchSettings? get initialSettings => runtimeType == SeedRepository ? seed.settings : null;

  @override
  FeatureSettings? get initialFeatures => runtimeType == SeedRepository ? seed.features : null;

  @override
  Stream<ChurchSettings> settings() => _once(seed.settings);
  @override
  Stream<FeatureSettings> features() => _once(seed.features);
  @override
  Stream<List<Alert>> alerts() => _once(seed.alerts);
  @override
  Future<NewsArchivePage> newsArchivePage({int limit = newsArchivePageSize, Object? startAfter}) async =>
      _paginateSeedAlerts(seed.alerts, limit: limit, startAfter: startAfter);
  @override
  Stream<List<Season>> seasons() => _once(seed.seasons);
  @override
  Stream<List<Liturgy>> liturgies() => _once(seed.liturgies);
  @override
  Stream<List<Meeting>> meetings() => _once(seed.meetings);
  @override
  Stream<List<Activity>> activities() => _once(seed.activities);
  @override
  Stream<List<Facility>> facilities() => _once(seed.facilities);
  @override
  Stream<List<Priest>> priests() => _once(seed.priests);
  @override
  Stream<List<Milestone>> milestones() => _once(seed.milestones);
  @override
  Stream<List<Saint>> saints() => _once(seed.saints);
  @override
  Stream<List<CustomCategory>> categories() => _once(const []);
  @override
  Stream<List<CategoryEntry>> entries() => _once(const []);
  @override
  Stream<List<CustomPage>> pages() => _once(const []);
  @override
  Stream<List<T>> watchCustomCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap,
  ) =>
      _once<List<T>>(const []);
  @override
  Stream<T> watchGuardedDoc<T>(
    String key,
    String docPath,
    T Function(Map<String, dynamic> data) fromMap, {
    required T fallback,
  }) =>
      _once(fallback);

  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async =>
      throw ContactUnavailableException();

  @override
  Future<bool> verifyPendingContactWrites({
    String? msgId,
    Duration timeout = const Duration(seconds: 5),
  }) async =>
      false;
}

/// Converts Firestore-specific values to plain Dart (Timestamp -> UTC DateTime).
Object? normalizeFirestoreValue(Object? v) {
  if (v is Timestamp) return v.toDate().toUtc();
  if (v is Map) return v.map((k, val) => MapEntry(k.toString(), normalizeFirestoreValue(val)));
  if (v is List) return v.map(normalizeFirestoreValue).toList();
  return v;
}

Map<String, dynamic> normalizeDoc(Map<String, dynamic>? data) =>
    (normalizeFirestoreValue(data ?? const {}) as Map).cast<String, dynamic>();

/// Whether the database is seeded (`settings/church` exists).
///
/// Only a positive answer is cached; a "not there yet" answer or a failed /
/// timed-out read is not, so a later check (the next subscription, or the next
/// live value of a stream still on the seed) sees the database once it is
/// seeded — e.g. when seeding runs while the app is open.
///
/// The marker can also be proven without this check: the live
/// `settings/church` listener calls [markSeeded] as soon as a snapshot shows
/// the document (ADR-038). [whenSeeded] then lets every stream still on the
/// bundled copy switch to the live value it already holds — a missing
/// optional doc (code defaults) or an empty collection gets no second
/// snapshot from Firestore, so it could otherwise never recover from a
/// seeding check that timed out on a slow cold start.
@visibleForTesting
class SeedGate {
  SeedGate(
    this._read, {
    this.readCache,
    this.listenerGrace = Duration.zero,
    this.hasLiveListener,
  });
  static const _liveListenerTimeout = Duration(seconds: 8);
  final Future<bool> Function() _read;
  final Future<bool?> Function()? readCache;
  final Duration listenerGrace;
  final bool Function()? hasLiveListener;

  bool get _hasActiveListener => listenerGrace > Duration.zero && (hasLiveListener?.call() ?? true);
  Future<bool>? _pending;
  Future<bool?>? _cachePending;
  Future<void>? _gracePending;
  Completer<void>? _absentSignal;
  Completer<bool>? _liveResult;
  bool _liveListenerActive = false;
  bool _liveListenerAnsweredAbsent = false;
  bool _seeded = false;
  bool _markerAbsent = false;
  final Completer<void> _seededSignal = Completer<void>();

  /// The last check that could answer found no `settings/church` (known
  /// unseeded, as opposed to "could not tell").
  bool get markerAbsent => _markerAbsent;

  /// The database is known to be seeded (a check said so, or [markSeeded]).
  bool get isSeeded => _seeded;

  /// Completes once the database is known to be seeded.
  Future<void> get whenSeeded => _seededSignal.future;

  Completer<bool>? _takeLive() {
    final pending = _liveResult;
    _liveResult = null;
    return (pending != null && !pending.isCompleted) ? pending : null;
  }

  /// Marks whether a live `settings/church` snapshot listener is active.
  /// While active, cold [check] calls wait on the live listener instead of
  /// issuing a duplicate `Source.server` `get()` RPC.
  void setLiveListenerActive(bool active) {
    _liveListenerActive = active;
    if (active) return;
    _liveListenerAnsweredAbsent = false;
    final pending = _takeLive();
    if (pending == null) return;
    if (_seeded) {
      pending.complete(true);
    } else {
      unawaited(_read().then(pending.complete, onError: pending.completeError));
    }
  }

  /// Records proof that `settings/church` exists (a live snapshot of it).
  void markSeeded() {
    _seeded = true;
    _markerAbsent = false;
    _liveListenerAnsweredAbsent = false;
    if (!_seededSignal.isCompleted) _seededSignal.complete();
    _takeLive()?.complete(true);
  }

  /// Records a server-confirmed absence of `settings/church` from the live
  /// listener (unseeded database).
  void markMarkerAbsent() {
    if (_seeded) return;
    _markerAbsent = true;
    if (_liveListenerActive) _liveListenerAnsweredAbsent = true;
    final absent = _absentSignal;
    if (absent != null && !absent.isCompleted) absent.complete();
    _takeLive()?.complete(false);
  }

  /// Records that the live `settings/church` listener failed before answering.
  void markLiveListenerError(Object error, StackTrace stackTrace) {
    _liveListenerAnsweredAbsent = false;
    _takeLive()?.completeError(error, stackTrace);
  }

  /// Records proof from the live server `settings/church` listener that the
  /// marker document does not exist, avoiding a duplicate one-shot server read.
  void markAbsent() => markMarkerAbsent();

  Future<void> _waitForListenerGrace() {
    final existing = _gracePending;
    if (existing != null) return existing;
    final absent = _absentSignal ??= Completer<void>();
    final wait = Future.any<void>([
      whenSeeded,
      absent.future,
      Future<void>.delayed(listenerGrace),
    ]).whenComplete(() {
      _gracePending = null;
      _absentSignal = null;
    });
    _gracePending = wait;
    return wait;
  }

  Future<bool> check() async {
    if (_seeded) return true;
    final cacheReader = readCache;
    if (cacheReader != null && _pending == null) {
      try {
        // Race local cache against live settings/church proof so a slow cold
        // cache probe never blocks once the live listener has already answered.
        final cached = await Future.any<bool>([
          (_cachePending ??= cacheReader()).then((v) => v == true),
          whenSeeded.then((_) => true),
        ]);
        if (_seeded) {
          _cachePending = null;
          return true;
        }
        _cachePending = null;
        if (cached) {
          markSeeded();
          return true;
        }
      } catch (_) {
        _cachePending = null;
        if (_seeded) return true;
      }
    }
    if (_liveListenerActive && _liveListenerAnsweredAbsent && !_seeded) {
      return false;
    }
    if (_hasActiveListener && !_markerAbsent && _pending == null) {
      await _waitForListenerGrace();
      if (_seeded) return true;
      if (_markerAbsent) return false;
    }
    try {
      // A proof from the settings/church listener ([markSeeded]) answers at
      // once instead of waiting for this read's timeout (ADR-038). When the
      // live settings/church listener is already active, await it instead of
      // firing a duplicate Source.server get() RPC.
      final pending = _pending ??= _liveListenerActive
          ? (_liveResult ??= Completer<bool>()).future.timeout(_liveListenerTimeout)
          : _read();
      final seeded = await Future.any<bool>([pending, whenSeeded.then((_) => true)]);
      _pending = null;
      if (seeded) {
        markSeeded();
      } else if (!_seeded) {
        _markerAbsent = true;
      }
      // A proof that arrived while this read was in flight wins over it.
      return _seeded;
    } catch (e) {
      debugPrint('settings/church check failed, serving seed: $e');
      _pending = null;
      if (!_seeded) _markerAbsent = false;
      return _seeded;
    }
  }
}

/// Serves [live] once the database is known to be seeded, else [fallback].
///
/// A failed or timed-out seeding check (cold start, weak signal, offline) no
/// longer ends the stream: the seed is shown first and the live query stays
/// subscribed. Each live value re-checks [gate]; it replaces the seed when the
/// check succeeds or — only when the check could not answer at all — when the
/// value itself proves its own data exists ([confirms], e.g. a non-empty
/// collection; this never vouches for other streams). A database known to be
/// unseeded keeps serving the seed until a later check finds the marker.
/// When the gate learns later that the database is seeded
/// ([SeedGate.whenSeeded], e.g. from the `settings/church` listener), the last
/// live value held back is emitted at once and later values pass straight
/// through (ADR-038: an empty collection or a missing optional doc produces
/// no further snapshot, so waiting for "the next value" stranded the seed and
/// the footer's "bundled content" note).
/// [onSeed] reports whether this stream is on the seed; a stream cancelled
/// while on the seed reports false so the "bundled content" banner is never
/// stranded.
@visibleForTesting
Stream<T> guardSeeded<T>({
  required SeedGate gate,
  required Stream<T> Function() live,
  T? fallback,
  FutureOr<T> Function()? loadFallback,
  required void Function(bool onSeed) onSeed,
  bool Function(T v)? confirms,
  Duration? fallbackDelay,
  String label = '',
}) {
  assert(fallback != null || loadFallback != null, 'guardSeeded requires fallback or loadFallback');
  // A plain controller (not an async* generator) so cancelling takes effect
  // at once, even while waiting for the next snapshot.
  late final StreamController<T> out;
  StreamSubscription<T>? sub;
  var onSeedNow = false;
  var cancelled = false;
  var done = false;
  var emitted = false;
  var confirmed = false;
  // A live value is waiting for its seeding re-check: the delayed fallback
  // must not overtake it ([fallbackDue] then fires once the re-check fails).
  var rechecking = false;
  var fallbackDue = false;
  Timer? fallbackTimer;
  // The last live value the gate has not vouched for yet (see whenSeeded).
  T? heldLive;
  var holding = false;
  void mark(bool v) {
    onSeedNow = v;
    onSeed(v);
  }

  void emit(T v, {required bool seed}) {
    if (out.isClosed) return;
    fallbackTimer?.cancel();
    emitted = true;
    mark(seed);
    out.add(v);
  }

  Future<void> emitFallback({bool closeAfter = false}) async {
    if (cancelled || out.isClosed || (!closeAfter && (done || confirmed || emitted))) return;
    final resolved = loadFallback != null ? await loadFallback() : fallback as T;
    if (cancelled || out.isClosed || (!closeAfter && (done || confirmed || emitted))) return;
    emit(resolved, seed: true);
    if (closeAfter) {
      done = true;
      await out.close();
    }
  }

  out = StreamController<T>(
    onListen: () async {
      // The live query is subscribed at once (ADR-038, live check): its first
      // values wait for the seeding answer in onData instead of the query
      // starting only after the check (up to 8 s on a slow cold start).
      var checkDone = false;
      if (fallbackDelay != null) {
        // No bundled copy worth showing (custom content): give the live query
        // [fallbackDelay] to answer before settling on the fallback, so a page
        // never says "not available" while its data is on its way. The delay
        // counts from here, when the live query starts, not from the end of
        // the seeding check (ADR-038, live check: a missing /page/<x> sat on
        // skeletons for 15-24 s). It only fires once the check has said "not
        // seeded / could not tell"; a live value still on its re-check defers
        // it until the re-check has answered (it may confirm the value).
        fallbackTimer = Timer(fallbackDelay, () {
          if (cancelled || emitted || confirmed) return;
          if (rechecking || !checkDone) {
            fallbackDue = true;
          } else {
            unawaited(emitFallback());
          }
        });
      }
      // Proof of seeding that arrives later (another stream's check, or the
      // settings/church listener) releases the value held back.
      unawaited(gate.whenSeeded.then((_) {
        if (cancelled || done || confirmed) return;
        confirmed = true;
        fallbackTimer?.cancel(); // seeded: wait for the live value instead
        fallbackDue = false;
        if (holding) {
          holding = false;
          final v = heldLive as T;
          heldLive = null;
          emit(v, seed: false);
        }
      }));
      final s = live().listen(null);
      sub = s;
      s.onData((v) async {
        if (!confirmed) {
          // On a cold gate.check() round-trip, a live snapshot that proves
          // itself (`confirms(v)`) forwards immediately without pausing unless
          // the database is already known to be unseeded (`markerAbsent`).
          if (gate.isSeeded || (!checkDone && !gate.markerAbsent && (confirms?.call(v) ?? false))) {
            confirmed = true;
          } else {
            s.pause(); // keep values in order while re-checking
            rechecking = true;
            try {
              final seeded = await gate.check();
              // `confirmed` may have been set meanwhile by whenSeeded.
              confirmed = confirmed || seeded || (!gate.markerAbsent && (confirms?.call(v) ?? false));
            } finally {
              rechecking = false;
              if (!cancelled) s.resume();
            }
            if (cancelled) return;
            if (!confirmed) {
              heldLive = v;
              holding = true;
              if (fallbackDue && !emitted) {
                fallbackDue = false;
                await emitFallback();
              }
              return;
            }
          }
        }
        holding = false;
        heldLive = null;
        emit(v, seed: false);
      });
      s.onError((Object e, StackTrace st) {
        debugPrint('Firestore stream $label failed, serving seed: $e');
        ErrorReporting.capture(e, st, section: 'content:$label');
        done = true; // keeps showing the seed: the "bundled content" mark stays
        unawaited(s.cancel());
        unawaited(emitFallback(closeAfter: true));
      });
      s.onDone(() {
        fallbackTimer?.cancel();
        done = true;
        out.close();
      });
      final seeded = await gate.check();
      checkDone = true;
      if (cancelled || done) return;
      if (seeded) {
        confirmed = true;
        fallbackTimer?.cancel(); // seeded: wait for the live value instead
        fallbackDue = false;
        // A live value held back by an earlier, failed re-check goes out now.
        if (holding) {
          holding = false;
          final v = heldLive as T;
          heldLive = null;
          emit(v, seed: false);
        }
        return;
      }
      // A live value already went out (proved by whenSeeded or by itself).
      if (confirmed || emitted) return;
      if (fallbackDelay == null) {
        await emitFallback();
      } else if (fallbackDue && !rechecking) {
        fallbackDue = false;
        await emitFallback();
      }
    },
    onCancel: () async {
      cancelled = true;
      fallbackTimer?.cancel();
      // Cancelled by the listener while on the seed: this stream no longer
      // serves anything, so it must not keep the banner on.
      if (!done && onSeedNow) onSeed(false);
      await sub?.cancel();
    },
  );
  return out.stream;
}

/// One live reading of a query: its [value], whether it is only
/// [provisional] (served from the local cache, not yet confirmed by the
/// server) and whether it [changed] anything compared with the previous
/// reading (false for a metadata-only event such as "now in sync").
typedef LiveReading<T> = ({T value, bool provisional, bool changed});

/// The first value of [source] that a page may trust (PR #23).
///
/// Before anything is emitted, provisional readings (cache only) are held
/// back: the first server-confirmed reading is emitted at once; when none
/// arrives within [patience] (offline, slow or stalled connection) the last
/// held reading is emitted instead, or, when the listener has said nothing
/// at all, the value of [onTimeout] (a cache read). So a page shows its
/// loading state until its data has actually loaded, never a provisional
/// "not available" / "empty", and never stays loading forever. After the
/// first emission every reading that [changed] something is forwarded.
@visibleForTesting
Stream<T> settleFirst<T>({
  required Stream<LiveReading<T>> source,
  required Duration patience,
  Future<T?> Function()? onTimeout,
  bool Function()? isOffline,
  Duration nonEmptyCachePatience = const Duration(milliseconds: 1500),
  bool Function(T v)? isNonEmpty,
}) {
  late final StreamController<T> out;
  StreamSubscription<LiveReading<T>>? sub;
  Timer? timer;
  Timer? nonEmptyTimer;
  var emitted = false;
  var emittedFromServer = false;
  var closed = false;
  LiveReading<T>? held;

  void cancelTimers() {
    timer?.cancel();
    timer = null;
    nonEmptyTimer?.cancel();
    nonEmptyTimer = null;
  }

  void emit(T v, {bool fromServer = false}) {
    if (closed) return;
    cancelTimers();
    emitted = true;
    if (fromServer) emittedFromServer = true;
    out.add(v);
  }

  Future<void> onPatience() async {
    if (emitted || closed) return;
    final h = held;
    if (h != null) {
      emit(h.value);
      return;
    }
    T? v;
    try {
      v = await onTimeout?.call();
    } catch (e) {
      debugPrint('settleFirst: cache read failed: $e');
    }
    if (!emitted && v != null) emit(v);
  }

  out = StreamController<T>(
    onListen: () {
      timer = Timer(patience, onPatience);
      sub = source.listen(
        (r) {
          if (emitted) {
            if (r.changed || (!r.provisional && !emittedFromServer)) {
              emit(r.value, fromServer: !r.provisional);
            }
          } else if (r.provisional) {
            held = r;
            final nonEmpty = isNonEmpty?.call(r.value);
            if ((isOffline?.call() ?? false) && (nonEmpty ?? true)) {
              emit(r.value);
            } else if (nonEmpty == true) {
              nonEmptyTimer ??= Timer(nonEmptyCachePatience, onPatience);
            } else if (nonEmpty == false) {
              nonEmptyTimer?.cancel();
              nonEmptyTimer = null;
            }
          } else {
            emit(r.value, fromServer: true);
          }
        },
        onError: (Object e, StackTrace st) {
          if (!closed) out.addError(e, st);
        },
        onDone: () {
          cancelTimers();
          final h = held;
          if (!emitted && h != null) emit(h.value);
          closed = true;
          out.close();
        },
      );
    },
    onPause: () => sub?.pause(),
    onResume: () => sub?.resume(),
    onCancel: () async {
      closed = true;
      cancelTimers();
      await sub?.cancel();
    },
  );
  return out.stream;
}

/// Time-sensitive collection guard (`liturgies`, `seasons`, PR 6D / ADR-089).
///
/// Holds back provisional empty cache snapshots (`isFromCache && value.isEmpty`)
/// so a cold empty persistence cache lets the [watchWithFallback] timer fire
/// rather than clearing it with `[]`. On timeout + cache miss, emits
/// [onMissError] while keeping [raw] subscribed for recovery. Empty server
/// snapshots on an uncertain [gate] wait on [SeedGate.whenSeeded] (ADR-038),
/// while an explicitly unseeded database (`gate.markerAbsent == true`) still
/// serves [unseededFallback].
@visibleForTesting
Stream<List<T>> guardTimeSensitive<T>({
  required Stream<({List<T> value, bool isFromCache})> raw,
  required SeedGate gate,
  required Duration timeout,
  required Future<List<T>?> Function() readCache,
  List<T>? unseededFallback,
  FutureOr<List<T>> Function()? loadUnseededFallback,
  required void Function(bool onSeed) onSeed,
  required Object Function() onMissError,
  void Function(Object e, StackTrace st)? onStreamError,
}) {
  assert(
    unseededFallback != null || loadUnseededFallback != null,
    'guardTimeSensitive requires unseededFallback or loadUnseededFallback',
  );
  late final StreamController<List<T>> filtered;
  StreamSubscription<({List<T> value, bool isFromCache})>? sub;
  var cancelled = false;
  var onSeedNow = false;
  var holdingEmptyServer = false;
  var hasAcceptedValue = false;
  List<T>? heldLive;
  List<T>? lastAcceptedCache;

  void setSeedMark(bool v) {
    if (onSeedNow == v) return;
    onSeedNow = v;
    onSeed(v);
  }

  Future<List<T>> resolveUnseededFallback() async =>
      loadUnseededFallback != null ? await loadUnseededFallback() : unseededFallback!;

  Future<void> emitUnseededFallback() async {
    final fb = await resolveUnseededFallback();
    if (cancelled || filtered.isClosed || gate.isSeeded) return;
    setSeedMark(true);
    filtered.add(fb);
  }

  filtered = StreamController<List<T>>(
    onListen: () {
      if (!gate.isSeeded) {
        unawaited(gate.check().then((seeded) async {
          if (cancelled || filtered.isClosed) return;
          if (!seeded && !gate.isSeeded && gate.markerAbsent && !onSeedNow && lastAcceptedCache != null) {
            heldLive ??= lastAcceptedCache;
            lastAcceptedCache = null;
            holdingEmptyServer = false;
            await emitUnseededFallback();
          }
        }));
      }
      unawaited(gate.whenSeeded.then((_) {
        if (cancelled || filtered.isClosed) return;
        if (heldLive != null) {
          final v = heldLive!;
          heldLive = null;
          lastAcceptedCache = null;
          holdingEmptyServer = false;
          hasAcceptedValue = true;
          setSeedMark(false);
          filtered.add(v);
          return;
        }
        if (!holdingEmptyServer) return;
        holdingEmptyServer = false;
        hasAcceptedValue = true;
        setSeedMark(false);
        filtered.add(const []);
      }));
      sub = raw.listen(
        (snap) async {
          if (snap.value.isNotEmpty) {
            // Keep partial writes hidden behind the bundled seed while settings/church
            // is absent (e.g. mid-seed collection-first upload); warm cache snapshots
            // emit immediately unless the database is already known to be unseeded.
            if (!gate.isSeeded && (gate.markerAbsent || !snap.isFromCache)) {
              sub?.pause();
              var seeded = false;
              try {
                seeded = await gate.check();
              } finally {
                if (!cancelled) sub?.resume();
              }
              if (cancelled || filtered.isClosed) return;
              if (!seeded && !gate.isSeeded && gate.markerAbsent) {
                final wasOnSeed = onSeedNow;
                heldLive = snap.value;
                lastAcceptedCache = null;
                holdingEmptyServer = false;
                hasAcceptedValue = true;
                if (!wasOnSeed) {
                  unawaited(emitUnseededFallback());
                } else {
                  setSeedMark(true);
                }
                return;
              }
            }
            heldLive = null;
            lastAcceptedCache = snap.isFromCache ? snap.value : null;
            holdingEmptyServer = false;
            hasAcceptedValue = true;
            setSeedMark(false);
            if (!filtered.isClosed) filtered.add(snap.value);
            return;
          }
          if (snap.isFromCache && !hasAcceptedValue) return;
          sub?.pause();
          var seeded = gate.isSeeded;
          try {
            if (!seeded) seeded = await gate.check();
          } finally {
            if (!cancelled) sub?.resume();
          }
          if (cancelled || filtered.isClosed) return;
          if (seeded || gate.isSeeded) {
            heldLive = null;
            lastAcceptedCache = null;
            holdingEmptyServer = false;
            hasAcceptedValue = true;
            setSeedMark(false);
            filtered.add(const []);
          } else if (gate.markerAbsent) {
            heldLive = null;
            lastAcceptedCache = null;
            holdingEmptyServer = true;
            await emitUnseededFallback();
          } else {
            holdingEmptyServer = true;
          }
        },
        onError: (Object e, StackTrace st) {
          onStreamError?.call(e, st);
          if (!filtered.isClosed) filtered.addError(e, st);
        },
        onDone: () {
          if (!filtered.isClosed) filtered.close();
        },
      );
    },
    onPause: () => sub?.pause(),
    onResume: () => sub?.resume(),
    onCancel: () async {
      cancelled = true;
      heldLive = null;
      lastAcceptedCache = null;
      holdingEmptyServer = false;
      setSeedMark(false);
      await sub?.cancel();
    },
  );

  return watchWithFallback<List<T>>(
    live: filtered.stream,
    timeout: timeout,
    readCache: () async {
      if (!gate.isSeeded && gate.markerAbsent) {
        final seeded = await gate.check();
        if (cancelled || filtered.isClosed) return null;
        if (!seeded && !gate.isSeeded) {
          final fb = await resolveUnseededFallback();
          if (cancelled || filtered.isClosed || gate.isSeeded) return null;
          setSeedMark(true);
          return fb;
        }
      }
      return readCache();
    },
    onMissError: onMissError,
  );
}

/// Safe per-collection upper bounds for public Firestore listeners so no public
/// query streams an unbounded collection.
const Map<String, int> publicCollectionLimits = {
  'alerts': 50,
  'seasons': 50,
  'liturgies': 100,
  'meetings': 100,
  'activities': 100,
  'facilities': 100,
  'priests': 50,
  'milestones': 100,
  'saints': 50,
  'categories': 50,
  'entries': 300,
  'pages': 100,
  'donations': 50,
};

/// Fallback upper bound when [publicContentQuery] is called for a collection
/// not listed in [publicCollectionLimits].
const int defaultPublicCollectionLimit = 200;

/// The public read of content collection [name] (#143, ADR-094): only
/// documents the tightened rules let anyone read — `visible == true` (on
/// `seasons`: `active == true`) and `deletedAt == null`. Equality filters
/// only, sorted client-side, so no composite index is needed. A document
/// lacking either field never matches (ADR-094 backfill + `withPresenceKeys`).
/// Applies a safe `.limit()` upper bound (overridable via [limit]) so no public
/// listener is unbounded. Admin reads stay bare (`AdminRepository.watch`).
Query<Map<String, dynamic>> publicContentQuery(
  Query<Map<String, dynamic>> col,
  String name, {
  int? limit,
}) {
  final effectiveLimit = limit ?? publicCollectionLimits[name] ?? defaultPublicCollectionLimit;
  final filtered =
      col.where(name == 'seasons' ? 'active' : 'visible', isEqualTo: true).where('deletedAt', isNull: true);
  return effectiveLimit > 0 ? filtered.limit(effectiveLimit) : filtered;
}

/// Single-subscription replay-1 wrapper used by [FirestoreRepository.prewarmBootstrap]
/// so `settings/church` and `settings/features` open immediately without issuing
/// a second Firestore listener when providers later attach.
@visibleForTesting
class PrewarmedStream<T> {
  StreamSubscription<T>? _sub;
  StreamController<T>? _downstream;
  T? _latestValue;
  bool _hasValue = false;
  Object? _latestError;
  StackTrace? _latestStack;
  bool _hasError = false;
  bool _done = false;
  bool _consumed = false;

  PrewarmedStream(Stream<T> source) {
    _sub = source.listen(
      (value) {
        _latestValue = value;
        _hasValue = true;
        _latestError = null;
        _latestStack = null;
        _hasError = false;
        final d = _downstream;
        if (d != null && !d.isClosed) d.add(value);
      },
      onError: (Object error, StackTrace stack) {
        _latestError = error;
        _latestStack = stack;
        _hasError = true;
        final d = _downstream;
        if (d != null && !d.isClosed) d.addError(error, stack);
      },
      onDone: () {
        _done = true;
        final d = _downstream;
        if (d != null && !d.isClosed) d.close();
      },
    );
  }

  /// Whether [take] has already handed this stream to a downstream consumer.
  bool get isConsumed => _consumed;

  /// The most recent buffered value, or `null` if none has arrived yet.
  T? get latestValue => _hasValue ? _latestValue : null;

  /// Consumes the prewarmed stream, immediately replaying the buffered latest
  /// value and/or error (value first, then error) before forwarding subsequent
  /// events from the same subscription.
  Stream<T> take() {
    assert(!_consumed, 'PrewarmedStream.take() may only be called once');
    _consumed = true;
    late final StreamController<T> out;
    out = StreamController<T>(
      onListen: () {
        _downstream = out;
        if (_hasValue) {
          out.add(_latestValue as T);
        }
        if (_hasError) {
          out.addError(_latestError!, _latestStack);
        }
        if (_done) {
          out.close();
        }
      },
      onPause: () => _sub?.pause(),
      onResume: () => _sub?.resume(),
      onCancel: () async {
        _downstream = null;
        final s = _sub;
        _sub = null;
        await s?.cancel();
      },
    );
    return out.stream;
  }
}

/// Live Firestore implementation (offline persistence is enabled at startup).
///
/// Fallback rules: if `settings/church` does not exist (database not seeded
/// yet) every stream serves the bundled seed; if a query fails (permissions,
/// network with empty cache, ...) that stream falls back to the seed too.
class FirestoreRepository implements ContentRepository {
  static const defaultContactSubmitTimeout = Duration(seconds: 15);

  final FirebaseFirestore db;
  final Future<SeedData> Function() _loadSeed;
  SeedData? _seed;
  Future<SeedData>? _seedPending;
  final bool Function()? isOffline;
  final Duration contactSubmitTimeout;
  final bool _hasLocalPersistence;
  final WebBootstrapCache? _bootstrapCache;
  final BootstrapRestFetcher _restFetch;
  FirestoreRepository(
    this.db,
    SeedData? seed, {
    this.isOffline,
    Future<SeedData> Function()? loadSeed,
    this.contactSubmitTimeout = defaultContactSubmitTimeout,
    WebBootstrapCache? bootstrapCache,
    BootstrapRestFetcher? bootstrapRestFetch,
  })  : _seed = seed,
        _loadSeed = loadSeed ?? SeedData.load,
        _hasLocalPersistence =
            bootstrapCache == null && (firestoreSettings(isWeb: kIsWeb).persistenceEnabled ?? true),
        _bootstrapCache = bootstrapCache ??
            ((firestoreSettings(isWeb: kIsWeb).persistenceEnabled ?? true) ? null : const WebBootstrapCache()),
        _restFetch = bootstrapRestFetch ?? fetchBootstrapDocRest;

  /// The already-loaded bundled seed, or `null` while no fallback has needed
  /// `assets/seed/seed.json`.
  SeedData? get seed => _seed;

  Future<SeedData> _ensureSeed() {
    final existing = _seed;
    if (existing != null) return Future<SeedData>.value(existing);
    return _seedPending ??= _loadSeed().then((data) {
      _seed = data;
      _seedPending = null;
      return data;
    });
  }

  @override
  bool get isLive => true;

  final ValueNotifier<bool> _servingSeed = ValueNotifier<bool>(false);
  final Set<String> _fallbackStreams = {};
  int _settingsListenerCount = 0;
  PrewarmedStream<ChurchSettings>? _prewarmedSettings;
  PrewarmedStream<FeatureSettings>? _prewarmedFeatures;
  ChurchSettings? _initialSettings;
  FeatureSettings? _initialFeatures;

  @override
  ChurchSettings? get initialSettings =>
      _gate.markerAbsent ? null : (_prewarmedSettings?.latestValue ?? _initialSettings);

  @override
  FeatureSettings? get initialFeatures =>
      _gate.markerAbsent ? null : (_prewarmedFeatures?.latestValue ?? _initialFeatures);

  /// Starts the `settings/church` and `settings/features` snapshot listeners
  /// immediately on cold boot so the browser dispatches those requests before
  /// the first Flutter frame finishes building (zero duplicate listeners).
  void prewarmBootstrap() {
    _prewarmedSettings ??= PrewarmedStream<ChurchSettings>(_settingsLive());
    _prewarmedFeatures ??= PrewarmedStream<FeatureSettings>(_featuresLive());
  }

  @override
  ValueListenable<bool> get servingSeed => _servingSeed;

  void _markFallback(String key, bool onSeed) {
    if (onSeed) {
      _fallbackStreams.add(key);
    } else {
      _fallbackStreams.remove(key);
    }
    _servingSeed.value = _fallbackStreams.isNotEmpty;
  }

  void _onSettingsListener(int delta) {
    final wasActive = _settingsListenerCount > 0;
    final next = _settingsListenerCount + delta;
    _settingsListenerCount = next < 0 ? 0 : next;
    if (wasActive != (_settingsListenerCount > 0)) {
      _gate.setLiveListenerActive(_settingsListenerCount > 0);
    }
  }

  /// `settings/church` existence check (the "database is seeded" marker),
  /// probing local persistence first when cached, letting the live
  /// `settings/church` snapshot listener resolve `_gate` first on cold boot,
  /// and issuing a one-shot server read only if no listener is active.
  late final SeedGate _gate = SeedGate(
    () => db
        .doc('settings/church')
        .get(const GetOptions(source: Source.server))
        .timeout(const Duration(seconds: 8))
        .then((d) => d.exists),
    readCache: _hasLocalPersistence
        ? () async {
            final d =
                await db.doc('settings/church').get(const GetOptions(source: Source.cache)).timeout(customCacheRead);
            return d.exists ? true : null;
          }
        : null,
  );

  Stream<T> _guard<T>(
    String key,
    Stream<T> Function() live, {
    T? fallback,
    FutureOr<T> Function()? loadFallback,
    bool Function(T v)? confirms,
    Duration? fallbackDelay,
  }) =>
      guardSeeded(
        gate: _gate,
        live: live,
        fallback: fallback,
        loadFallback: loadFallback,
        confirms: confirms,
        fallbackDelay: fallbackDelay,
        onSeed: (onSeed) => _markFallback(key, onSeed),
        label: key,
      );

  /// How long custom content (no bundled copy) waits for the server before
  /// settling on the held / cached reading ([settleFirst] patience).
  static const customPatience = Duration(seconds: 8);

  /// Timeout before the stream watchdog falls back to `Source.cache`,
  /// bundled seed (`settings`/`features`), or an explicit timeout error
  /// (`liturgies`/`seasons`).
  static const streamWatchdogTimeout = Duration(seconds: 8);

  /// Timeout of the `Source.cache` read [settleFirst] and stream watchdogs fall back to.
  static const customCacheRead = Duration(seconds: 4);

  /// How long the seeding fallback (the empty list) waits when the seeding
  /// check cannot answer, counted from when the live query starts (ADR-038).
  /// Longer than [customPatience] + [customCacheRead] (+1 s margin), measured
  /// from that same moment, so the cached list [settleFirst] emits at its
  /// patience always reaches the guard first and "not available" never wins.
  static const customFallbackDelay = Duration(seconds: 13);

  Query<Map<String, dynamic>> _publicQuery(String name) => publicContentQuery(db.collection(name), name);

  List<T> _docs<T>(
    QuerySnapshot<Map<String, dynamic>> snap,
    T Function(String, Map<String, dynamic>) f, {
    int Function(T a, T b)? sort,
  }) {
    final list = <T>[];
    for (final d in snap.docs) {
      final raw = d.data();
      if (isSoftDeleted(raw)) continue;
      list.add(f(d.id, normalizeDoc(raw)));
    }
    if (sort != null) list.sort(sort);
    return list;
  }

  /// Admin-defined collections (categories, entries, pages; ADR-027): there
  /// is no bundled copy, so a cold offline start, slow timeout, or stream
  /// error must emit an error (showing Retry) rather than an empty list that
  /// looks like "this does not exist" (ADR-223).
  Stream<List<T>> _custom<T>(String name, T Function(String, Map<String, dynamic>) f) {
    final col = _publicQuery(name);
    List<T>? cachedDocs;
    var settled = false, fromServer = false;
    final source = col.snapshots(includeMetadataChanges: true).where((snap) => !settled || snap.docChanges.isNotEmpty).map((snap) {
      final docs = (snap.docChanges.isEmpty && cachedDocs != null) ? cachedDocs! : _docs(snap, f);
      cachedDocs = docs;
      if (!snap.metadata.isFromCache) fromServer = true;
      return (value: docs, provisional: snap.metadata.isFromCache, changed: snap.docChanges.isNotEmpty);
    });
    final raw = settleFirst<List<T>>(
      source: source,
      patience: customPatience,
      isOffline: isOffline,
      isNonEmpty: (list) => list.isNotEmpty,
    ).map((list) {
      if (fromServer || list.isNotEmpty) settled = true;
      return (value: list, isFromCache: !fromServer);
    });
    return guardTimeSensitive<T>(
      raw: raw,
      gate: _gate,
      timeout: customPatience,
      readCache: () async {
        final snap = await col.get(const GetOptions(source: Source.cache)).timeout(customCacheRead);
        final list = _docs(snap, f);
        return list.isEmpty ? null : list;
      },
      unseededFallback: const [],
      onSeed: (onSeed) => _markFallback(name, onSeed),
      onMissError: () => TimeoutException('Firestore stream $name timed out', customPatience),
      onStreamError: (e, st) => ErrorReporting.capture(e, st, section: 'content:$name'),
    );
  }

  Stream<List<T>> _col<T>(
    String name,
    T Function(String, Map<String, dynamic>) f, {
    int Function(T a, T b)? sort,
  }) {
    var hasForwardedNonEmpty = false;
    final raw = _publicQuery(name).snapshots().where((snap) {
      // Skip pure cache->server metadata sync transitions that add no doc changes.
      return !(hasForwardedNonEmpty && snap.docChanges.isEmpty && !snap.metadata.isFromCache);
    }).map((snap) {
      final list = _docs(snap, f, sort: sort);
      if (list.isNotEmpty) hasForwardedNonEmpty = true;
      return (
        value: list,
        isFromCache: snap.metadata.isFromCache,
      );
    });
    return guardTimeSensitive<T>(
      raw: raw,
      gate: _gate,
      timeout: streamWatchdogTimeout,
      readCache: () async {
        final snap = await _publicQuery(name).get(const GetOptions(source: Source.cache)).timeout(customCacheRead);
        final list = _docs(snap, f, sort: sort);
        return list.isEmpty ? null : list;
      },
      loadUnseededFallback: () async => (await _ensureSeed()).list(name, f, sort: sort),
      onSeed: (onSeed) => _markFallback(name, onSeed),
      onMissError: () => TimeoutException('Firestore stream $name timed out', streamWatchdogTimeout),
      onStreamError: (e, st) => ErrorReporting.capture(e, st, section: 'content:$name'),
    );
  }

  ({T value, Map<String, dynamic> raw})? _readBootstrapDoc<T>(
    BootstrapDoc doc,
    T Function(Map<String, dynamic> data) parse,
  ) {
    final cache = _bootstrapCache;
    if (cache == null) return null;
    final raw = cache.read(doc, allowStale: isOffline?.call() ?? false);
    if (raw == null) return null;
    try {
      return (value: parse(raw), raw: raw);
    } catch (_) {
      cache.remove(doc);
      return null;
    }
  }

  ({bool unchanged, Map<String, dynamic>? json}) _cacheLiveBootstrapDoc(
    BootstrapDoc doc,
    Map<String, dynamic> normalized,
    Map<String, dynamic>? previous,
  ) {
    final cache = _bootstrapCache;
    if (cache == null) return (unchanged: false, json: null);
    final next = cache.write(doc, normalized);
    return (unchanged: previous != null && bootstrapJsonEquals(previous, next), json: next);
  }

  void _raceBootstrapRest<T>({
    required BootstrapDoc doc,
    required BootstrapRestAbort abort,
    required T Function(Map<String, dynamic> data) parse,
    required bool Function() canEmit,
    required void Function(T value, Map<String, dynamic> raw) onWin,
  }) {
    unawaited(() async {
      try {
        final raw = await _restFetch(doc, abort: abort);
        if (raw == null || abort.isAborted || !canEmit()) return;
        final value = parse(raw);
        if (abort.isAborted || !canEmit()) return;
        onWin(value, raw);
      } catch (_) {}
    }());
  }

  Stream<ChurchSettings> _settingsLive() {
    late final StreamController<ChurchSettings> controller;
    StreamSubscription<ChurchSettings>? sub;
    Map<String, dynamic>? lastJson;
    var liveArrived = false;
    var cancelled = false;
    BootstrapRestAbort? restAbort;
    void cancelRest() {
      restAbort?.abort();
      restAbort = null;
    }

    controller = StreamController<ChurchSettings>(
      onListen: () {
        _onSettingsListener(1);
        final cached = _readBootstrapDoc(BootstrapDoc.church, ChurchSettings.fromMap);
        if (cached != null) {
          _initialSettings = cached.value;
          lastJson = cached.raw;
          controller.add(cached.value);
        } else if (_bootstrapCache != null && isOffline?.call() != true) {
          restAbort = BootstrapRestAbort();
          _raceBootstrapRest<ChurchSettings>(
            doc: BootstrapDoc.church,
            abort: restAbort!,
            parse: ChurchSettings.fromMap,
            canEmit: () => !liveArrived && !cancelled && !controller.isClosed,
            onWin: (value, raw) {
              _gate.markSeeded();
              final rec = _cacheLiveBootstrapDoc(BootstrapDoc.church, raw, lastJson);
              lastJson = rec.json;
              controller.add(value);
            },
          );
        }
        sub = db.doc('settings/church').snapshots().asyncExpand<ChurchSettings>((d) async* {
          liveArrived = true;
          cancelRest();
          if (d.exists) {
            _gate.markSeeded();
            final normalized = normalizeDoc(d.data());
            final rec = _cacheLiveBootstrapDoc(BootstrapDoc.church, normalized, lastJson);
            lastJson = rec.json;
            if (!rec.unchanged) yield ChurchSettings.fromMap(normalized);
            return;
          }
          if (!d.metadata.isFromCache) {
            _gate.markMarkerAbsent();
            _bootstrapCache?.remove(BootstrapDoc.church);
          }
          lastJson = null;
          yield _seed?.settings ?? await _seedSettings();
        }).listen(
          controller.add,
          onError: (Object e, StackTrace st) {
            _gate.markLiveListenerError(e, st);
            controller.addError(e, st);
          },
          onDone: () {
            cancelled = true;
            cancelRest();
            if (sub != null) {
              sub = null;
              _onSettingsListener(-1);
            }
            controller.close();
          },
        );
      },
      onPause: () => sub?.pause(),
      onResume: () => sub?.resume(),
      onCancel: () {
        cancelled = true;
        cancelRest();
        final s = sub;
        if (s == null) return null;
        sub = null;
        _onSettingsListener(-1);
        return s.cancel();
      },
    );
    return controller.stream;
  }

  Stream<FeatureSettings> _featuresLive() {
    late final StreamController<FeatureSettings> controller;
    StreamSubscription<FeatureSettings>? sub;
    Map<String, dynamic>? lastJson;
    var liveArrived = false;
    var cancelled = false;
    BootstrapRestAbort? restAbort;
    void cancelRest() {
      restAbort?.abort();
      restAbort = null;
    }

    controller = StreamController<FeatureSettings>(
      onListen: () {
        final cached = _readBootstrapDoc(BootstrapDoc.features, FeatureSettings.fromMap);
        if (cached != null) {
          _initialFeatures = cached.value;
          lastJson = cached.raw;
          controller.add(cached.value);
        } else if (_bootstrapCache != null && isOffline?.call() != true) {
          restAbort = BootstrapRestAbort();
          _raceBootstrapRest<FeatureSettings>(
            doc: BootstrapDoc.features,
            abort: restAbort!,
            parse: FeatureSettings.fromMap,
            canEmit: () => !liveArrived && !cancelled && !controller.isClosed,
            onWin: (value, raw) {
              final rec = _cacheLiveBootstrapDoc(BootstrapDoc.features, raw, lastJson);
              lastJson = rec.json;
              controller.add(value);
            },
          );
        }
        sub = db.doc('settings/features').snapshots().asyncExpand<FeatureSettings>((d) async* {
          liveArrived = true;
          cancelRest();
          if (d.exists) {
            final normalized = normalizeDoc(d.data());
            final rec = _cacheLiveBootstrapDoc(BootstrapDoc.features, normalized, lastJson);
            lastJson = rec.json;
            if (!rec.unchanged) yield FeatureSettings.fromMap(normalized);
            return;
          }
          if (!d.metadata.isFromCache) _bootstrapCache?.remove(BootstrapDoc.features);
          lastJson = null;
          yield _seed?.features ?? await _seedFeatures();
        }).listen(
          controller.add,
          onError: controller.addError,
          onDone: () {
            cancelled = true;
            cancelRest();
            controller.close();
          },
        );
      },
      onPause: () => sub?.pause(),
      onResume: () => sub?.resume(),
      onCancel: () {
        cancelled = true;
        cancelRest();
        return sub?.cancel();
      },
    );
    return controller.stream;
  }

  Stream<ChurchSettings> _takeSettingsLive() {
    final pre = _prewarmedSettings;
    if (pre != null && !pre.isConsumed) {
      _initialSettings = pre.latestValue ?? _initialSettings;
      _prewarmedSettings = null;
      return pre.take();
    }
    return _settingsLive();
  }

  Stream<FeatureSettings> _takeFeaturesLive() {
    final pre = _prewarmedFeatures;
    if (pre != null && !pre.isConsumed) {
      _initialFeatures = pre.latestValue ?? _initialFeatures;
      _prewarmedFeatures = null;
      return pre.take();
    }
    return _featuresLive();
  }

  Future<ChurchSettings?> _readSettingsCache() async {
    if (!_hasLocalPersistence) return null;
    final d = await db.doc('settings/church').get(const GetOptions(source: Source.cache)).timeout(customCacheRead);
    if (!d.exists) return null;
    _gate.markSeeded();
    return ChurchSettings.fromMap(normalizeDoc(d.data()));
  }

  Future<FeatureSettings?> _readFeaturesCache() async {
    if (!_hasLocalPersistence) return null;
    final d = await db.doc('settings/features').get(const GetOptions(source: Source.cache)).timeout(customCacheRead);
    if (!d.exists) return null;
    return FeatureSettings.fromMap(normalizeDoc(d.data()));
  }

  Future<ChurchSettings> _seedSettings() => _ensureSeed().then((s) => s.settings);
  Future<FeatureSettings> _seedFeatures() => _ensureSeed().then((s) => s.features);

  @override
  Stream<ChurchSettings> settings() => _guard(
        'settings',
        () => watchWithFallback<ChurchSettings>(
          live: _takeSettingsLive(),
          timeout: streamWatchdogTimeout,
          readCache: _readSettingsCache,
          loadFallback: _seedSettings,
          onFallback: (onFallback) => _markFallback('settings_watchdog', onFallback),
        ),
        loadFallback: _seedSettings,
        // settings/church IS the seeding marker: a live snapshot of it that
        // differs from the seed proves it exists.
        confirms: (v) => !identical(v, seed?.settings),
      );
  @override
  Stream<FeatureSettings> features() => _guard(
        'features',
        () => watchWithFallback<FeatureSettings>(
          live: _takeFeaturesLive(),
          timeout: streamWatchdogTimeout,
          readCache: _readFeaturesCache,
          refreshServer: () async {
            final d = await db
                .doc('settings/features')
                .get(const GetOptions(source: Source.server))
                .timeout(streamWatchdogTimeout);
            return d.exists ? FeatureSettings.fromMap(normalizeDoc(d.data())) : await _seedFeatures();
          },
          loadFallback: _seedFeatures,
          onFallback: (onFallback) => _markFallback('features_watchdog', onFallback),
        ),
        loadFallback: _seedFeatures,
        // A stored settings/features proves itself too (PR #23).
        confirms: (v) => !identical(v, seed?.features),
      );
  @override
  Stream<List<Alert>> alerts() => _col('alerts', Alert.fromMap);

  Future<bool> _isSeededForArchive() async {
    if (!_gate.isSeeded && _servingSeed.value) return false;
    try {
      return await _gate.check().timeout(streamWatchdogTimeout);
    } catch (_) {
      return false;
    }
  }

  @override
  Future<NewsArchivePage> newsArchivePage({int limit = newsArchivePageSize, Object? startAfter}) async {
    final pageSize = limit < 1 ? 1 : limit;
    if (startAfter is _NewsArchiveCursor) {
      return _sliceNewsArchive(startAfter.items, limit: pageSize, offset: startAfter.offset);
    }
    if (startAfter is int) {
      return _paginateSeedAlerts((await _ensureSeed()).alerts, limit: pageSize, startAfter: startAfter);
    }
    if (!await _isSeededForArchive()) {
      return _paginateSeedAlerts((await _ensureSeed()).alerts, limit: pageSize);
    }
    // Equality-only public query (no orderBy('updatedAt')): requires zero
    // composite indexes, includes seeded alerts that omit updatedAt
    // (preserving tool/seed_firestore.js admin-edit provenance), and sorts
    // the full public archive newest-first before slicing so pagination never
    // drops newer items or silently truncates on error.
    final snap = await publicContentQuery(db.collection('alerts'), 'alerts', limit: 0)
        .get()
        .timeout(streamWatchdogTimeout);
    final items = _docs(snap, Alert.fromMap, sort: compareNewsAlerts)
        .where((a) => !isTestOrDraftAlert(a))
        .toList();
    return _sliceNewsArchive(items, limit: pageSize);
  }
  @override
  Stream<List<Season>> seasons() => _col('seasons', Season.fromMap);
  @override
  Stream<List<Liturgy>> liturgies() => _col('liturgies', Liturgy.fromMap);
  @override
  Stream<List<Meeting>> meetings() => _col('meetings', Meeting.fromMap);
  @override
  Stream<List<Activity>> activities() => _col('activities', Activity.fromMap);
  @override
  Stream<List<Facility>> facilities() => _col('facilities', Facility.fromMap);
  @override
  Stream<List<Priest>> priests() => _col('priests', Priest.fromMap, sort: (a, b) => a.order.compareTo(b.order));
  @override
  Stream<List<Milestone>> milestones() => _col('milestones', Milestone.fromMap, sort: compareMilestonesByYear);
  @override
  Stream<List<Saint>> saints() => _col('saints', Saint.fromMap, sort: (a, b) => a.order.compareTo(b.order));
  @override
  Stream<List<CustomCategory>> categories() => _custom('categories', CustomCategory.fromMap);
  @override
  Stream<List<CategoryEntry>> entries() => _custom('entries', CategoryEntry.fromMap);
  @override
  Stream<List<CustomPage>> pages() => _custom('pages', CustomPage.fromMap);
  @override
  Stream<List<T>> watchCustomCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap,
  ) =>
      _custom(collection, fromMap);
  @override
  Stream<T> watchGuardedDoc<T>(
    String key,
    String docPath,
    T Function(Map<String, dynamic> data) fromMap, {
    required T fallback,
  }) =>
      _guard(
        key,
        () => db
            .doc(docPath)
            .snapshots()
            .map((d) => d.exists ? fromMap(normalizeDoc(d.data())) : fallback),
        fallback: fallback,
        // A stored settings document proves itself: it replaces the code
        // defaults even while the seeding check cannot answer (PR #23).
        confirms: (v) => !identical(v, fallback),
      );

  @override
  Future<ContactSubmitResult> submitContact(Map<String, dynamic> payload, {required String lang}) async {
    // Batched with a global throttle doc so the rules can rate-limit public
    // submissions on the server (see firestore.rules: meta/contact_rate).
    // meta/contact_rate.lastMsgId names the message created in the same
    // batch, so the rules can reject a standalone write to the throttle doc.
    final batch = db.batch();
    final msgRef = db.collection('contact_messages').doc();
    // The payload's own keys only: an anonymous message (ADR-028) has no
    // name / phone / email key at all.
    batch.set(msgRef, {
      ...payload,
      'lang': lang,
      'status': 'new',
      'deletedAt': null,
      'createdAt': FieldValue.serverTimestamp(),
    });
    batch.set(db.doc('meta/contact_rate'), {
      'lastAt': FieldValue.serverTimestamp(),
      'lastMsgId': msgRef.id,
    });
    final commitFuture = batch.commit();
    if (isOffline?.call() ?? false) {
      final result = await _checkQueuedOrSent(commitFuture, msgRef);
      if (result != null) return result;
    }
    try {
      await commitFuture.timeout(contactSubmitTimeout);
      return ContactSubmitResult.sent;
    } on TimeoutException {
      // On slow / lie-fi networks where navigator.onLine stays true, Firestore
      // may still have queued the batch in local persistence before the 15 s
      // timeout fired. Hand off to the pending-write queue so the marker is
      // persisted and commitFuture is observed; otherwise absorb late errors
      // on the orphaned future before propagating TimeoutException (ADR-181).
      final result = await _checkQueuedOrSent(commitFuture, msgRef);
      if (result != null) return result;
      commitFuture.ignore();
      rethrow;
    }
  }

  static Future<ContactSubmitResult?> _checkQueuedOrSent(
    Future<void> commitFuture,
    DocumentReference<Map<String, dynamic>> msgRef,
  ) async {
    var done = false;
    String outcome;
    try {
      outcome = await Future.any<String>([
        commitFuture.then((_) => 'sent'),
        _waitForPendingWrite(msgRef, isDone: () => done).then((observed) => observed ? 'queued' : 'unobserved'),
      ]);
    } finally {
      done = true;
    }
    if (outcome == 'sent') return ContactSubmitResult.sent;
    if (outcome == 'queued') {
      return ContactSubmitResult.queuedOffline(msgId: msgRef.id, pendingCommit: commitFuture);
    }
    return null;
  }

  @override
  Future<bool> verifyPendingContactWrites({
    String? msgId,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (isOffline?.call() ?? false) return false;
    final id = msgId?.trim() ?? '';
    if (id.isEmpty) return false;
    try {
      await db.waitForPendingWrites().timeout(timeout);
      if (isOffline?.call() ?? false) return false;
      final snap = await db
          .collection('contact_messages')
          .doc(id)
          .get(const GetOptions(source: Source.server))
          .timeout(timeout);
      if (isOffline?.call() ?? false) return false;
      return snap.exists && !snap.metadata.isFromCache && !snap.metadata.hasPendingWrites;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _waitForPendingWrite(
    DocumentReference<Map<String, dynamic>> ref, {
    bool Function()? isDone,
  }) async {
    for (var i = 0; i < 40; i++) {
      if (isDone?.call() ?? false) return false;
      try {
        final snap = await ref.get(const GetOptions(source: Source.cache));
        if (snap.exists && snap.metadata.hasPendingWrites) return true;
      } catch (_) {
        // Not yet in local persistence cache; poll briefly until queued.
      }
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    return false;
  }
}
