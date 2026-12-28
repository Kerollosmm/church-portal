import 'dart:async';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/models.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

// ignore_for_file: subtype_of_sealed_class

/// Records `where`, `limit`, and any unexpected query calls (#143, ADR-094).
class _RecordingQuery implements CollectionReference<Map<String, dynamic>> {
  final String name;
  final List<(Object, Map<Symbol, dynamic>)> calls;
  final List<int> limits;
  final List<Symbol> otherCalls;
  final void Function(String name, bool filtered)? onRead;
  final Stream<QuerySnapshot<Map<String, dynamic>>> Function()? snapshotsFn;
  final Future<QuerySnapshot<Map<String, dynamic>>> Function()? getFn;

  _RecordingQuery(
    this.name, {
    List<(Object, Map<Symbol, dynamic>)>? calls,
    List<int>? limits,
    List<Symbol>? otherCalls,
    this.onRead,
    this.snapshotsFn,
    this.getFn,
  })  : calls = calls ?? [],
        limits = limits ?? [],
        otherCalls = otherCalls ?? [];

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    onRead?.call(name, calls.isNotEmpty);
    return snapshotsFn?.call() ?? const Stream.empty();
  }

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) {
    onRead?.call(name, calls.isNotEmpty);
    return getFn?.call() ?? Future.value(_EmptyQuerySnapshot());
  }

  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName == #where) {
      final named = {for (final e in i.namedArguments.entries) if (e.value != null) e.key: e.value};
      calls.add((i.positionalArguments.first as Object, named));
    } else if (i.memberName == #limit) {
      limits.add(i.positionalArguments.first as int);
    } else {
      otherCalls.add(i.memberName);
    }
    return _RecordingQuery(
      name,
      calls: calls,
      limits: limits,
      otherCalls: otherCalls,
      onRead: onRead,
      snapshotsFn: snapshotsFn,
      getFn: getFn,
    );
  }
}

class _EmptyQuerySnapshot implements QuerySnapshot<Map<String, dynamic>> {
  @override
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get docs => const [];

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeDocSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  bool get exists => true;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeDocRef implements DocumentReference<Map<String, dynamic>> {
  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) => Future.value(_FakeDocSnap());

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _RecordingFirestore implements FirebaseFirestore {
  final Map<String, _RecordingQuery> queries = {};
  final List<String> rawReads = [];
  final List<String> cacheGets = [];
  final List<StreamController<QuerySnapshot<Map<String, dynamic>>>> _controllers = [];

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) {
    final ctl = StreamController<QuerySnapshot<Map<String, dynamic>>>.broadcast();
    _controllers.add(ctl);
    return queries[path] = _RecordingQuery(
      path,
      onRead: (name, filtered) {
        if (!filtered) rawReads.add(name);
      },
      snapshotsFn: () => ctl.stream,
      getFn: () {
        cacheGets.add(path);
        return Future.value(_EmptyQuerySnapshot());
      },
    );
  }

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => _FakeDocRef();

  void dispose() {
    for (final c in _controllers) {
      unawaited(c.close());
    }
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  const visibleCols = [
    'alerts', 'liturgies', 'meetings', 'activities', 'facilities', //
    'priests', 'milestones', 'saints', 'categories', 'entries', 'pages',
  ];

  test('content collections and pages filter visible == true, deletedAt == null, and apply safe limit', () {
    for (final col in visibleCols) {
      final q = _RecordingQuery(col);
      final out = publicContentQuery(q, col) as _RecordingQuery;
      expect(out.calls.length, 2, reason: col);
      expect(out.calls.map((c) => c.$1).toList(), ['visible', 'deletedAt'], reason: col);
      expect(out.calls[0].$2, {#isEqualTo: true}, reason: col);
      expect(out.calls[1].$2, {#isNull: true}, reason: col);
      expect(out.limits, [publicCollectionLimits[col]], reason: col);
      expect(out.otherCalls, isEmpty, reason: col);
    }
  });

  test('seasons filter active == true, deletedAt == null, and apply safe limit', () {
    final out = publicContentQuery(_RecordingQuery('seasons'), 'seasons') as _RecordingQuery;
    expect(out.calls.length, 2);
    expect(out.calls.map((c) => c.$1).toList(), ['active', 'deletedAt']);
    expect(out.calls[0].$2, {#isEqualTo: true});
    expect(out.calls[1].$2, {#isNull: true});
    expect(out.limits, [publicCollectionLimits['seasons']]);
    expect(out.otherCalls, isEmpty);
  });

  test('publicContentQuery accepts explicit limit override and fallback for unknown collections', () {
    final custom = publicContentQuery(_RecordingQuery('entries'), 'entries', limit: 25) as _RecordingQuery;
    expect(custom.limits, [25]);
    expect(custom.otherCalls, isEmpty);

    final fallback = publicContentQuery(_RecordingQuery('other'), 'other') as _RecordingQuery;
    expect(fallback.limits, [defaultPublicCollectionLimit]);
    expect(fallback.otherCalls, isEmpty);
  });

  test('FirestoreRepository routes all 12 public reads and cache fallbacks through publicContentQuery', () {
    fakeAsync((async) {
      final db = _RecordingFirestore();
      final repo = FirestoreRepository(db, SeedData(const {}));
      void ignoreError(Object _, StackTrace _) {}
      final subs = <StreamSubscription<dynamic>>[
        repo.alerts().listen((_) {}, onError: ignoreError),
        repo.seasons().listen((_) {}, onError: ignoreError),
        repo.liturgies().listen((_) {}, onError: ignoreError),
        repo.watchCollection('meetings', Meeting.fromMap).listen((_) {}, onError: ignoreError),
        repo.watchCollection('activities', Activity.fromMap).listen((_) {}, onError: ignoreError),
        repo.watchCollection('facilities', Facility.fromMap).listen((_) {}, onError: ignoreError),
        repo
            .watchCollection('priests', Priest.fromMap, sort: (a, b) => a.order.compareTo(b.order))
            .listen((_) {}, onError: ignoreError),
        repo.milestones().listen((_) {}, onError: ignoreError),
        repo.saints().listen((_) {}, onError: ignoreError),
        repo.categories().listen((_) {}, onError: ignoreError),
        repo.entries().listen((_) {}, onError: ignoreError),
        repo.pages().listen((_) {}, onError: ignoreError),
      ];
      async.flushMicrotasks();
      // Advance past customPatience / streamWatchdogTimeout so Source.cache get() fallbacks run too.
      async.elapse(const Duration(seconds: 9));

      expect(db.queries.keys, containsAll([...visibleCols, 'seasons']));
      expect(db.queries.length, 12);
      for (final col in visibleCols) {
        final q = db.queries[col]!;
        expect(q.calls.length, 2, reason: col);
        expect(q.calls.map((c) => c.$1).toList(), ['visible', 'deletedAt'], reason: col);
        expect(q.calls[0].$2, {#isEqualTo: true}, reason: col);
        expect(q.calls[1].$2, {#isNull: true}, reason: col);
        expect(q.limits, [publicCollectionLimits[col]], reason: col);
        expect(q.otherCalls, isEmpty, reason: col);
      }
      final seasons = db.queries['seasons']!;
      expect(seasons.calls.length, 2);
      expect(seasons.calls.map((c) => c.$1).toList(), ['active', 'deletedAt']);
      expect(seasons.calls[0].$2, {#isEqualTo: true});
      expect(seasons.calls[1].$2, {#isNull: true});
      expect(seasons.limits, [publicCollectionLimits['seasons']]);
      expect(seasons.otherCalls, isEmpty);

      expect(db.cacheGets, containsAll(['seasons', 'liturgies', 'categories', 'entries', 'pages']));
      expect(db.rawReads, isEmpty);

      for (final sub in subs) {
        sub.cancel();
      }
      async.flushMicrotasks();
      db.dispose();
    });
  });
}
