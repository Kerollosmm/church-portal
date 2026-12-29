// ignore_for_file: subtype_of_sealed_class, must_be_immutable
// Tests for lazy SeedData fallback, SeedGate cold-start deduplication,
// conditional platform stubs, single-frame ContentReady signalling, and
// Firestore bootstrap stream prewarming.
import 'dart:async';

import 'package:church_portal/app.dart';
import 'package:church_portal/core/app_build_info.dart';
import 'package:church_portal/core/app_build_info_stub.dart' as app_build_stub;
import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/data/stream_watchdog.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/notify_bootstrap_stub.dart' as notify_stub;
import 'package:church_portal/state/providers.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

typedef _SeedGateCase = ({
  String name,
  bool serverResult,
  bool? cacheResult,
  void Function(FakeAsync async, SeedGate gate, int Function() serverCalls) drive,
  bool expectedResult,
  int expectedServerCalls,
  bool Function(SeedGate gate) gateCheck,
});

final List<_SeedGateCase> _seedGateCases = [
  (
    name: 'markSeeded during listenerGrace avoids one-shot server read',
    serverResult: true,
    cacheResult: null,
    drive: (async, gate, serverCalls) {
      async.elapse(const Duration(milliseconds: 250));
      expect(serverCalls(), 0);
      gate.markSeeded();
    },
    expectedResult: true,
    expectedServerCalls: 0,
    gateCheck: (gate) => gate.isSeeded,
  ),
  (
    name: 'markAbsent during listenerGrace resolves unseeded without one-shot server read',
    serverResult: false,
    cacheResult: null,
    drive: (async, gate, _) {
      async.elapse(const Duration(milliseconds: 250));
      gate.markAbsent();
    },
    expectedResult: false,
    expectedServerCalls: 0,
    gateCheck: (gate) => gate.markerAbsent,
  ),
  (
    name: 'issues one-shot server read if no settings listener resolves before listenerGrace',
    serverResult: true,
    cacheResult: null,
    drive: (async, _, serverCalls) {
      async.elapse(const Duration(seconds: 2));
      expect(serverCalls(), 0);
      async.elapse(const Duration(seconds: 1));
    },
    expectedResult: true,
    expectedServerCalls: 1,
    gateCheck: (_) => true,
  ),
  (
    name: 'warm cache with listenerGrace skips redundant background server refresh',
    serverResult: true,
    cacheResult: true,
    drive: (_, _, _) {},
    expectedResult: true,
    expectedServerCalls: 0,
    gateCheck: (_) => true,
  ),
];

({bool? result, int serverCalls, SeedGate gate}) _runSeedGateScenario(_SeedGateCase scenario) {
  late ({bool? result, int serverCalls, SeedGate gate}) outcome;
  fakeAsync((async) {
    var serverCalls = 0;
    final gate = SeedGate(
      () async {
        serverCalls++;
        return scenario.serverResult;
      },
      readCache: () async => scenario.cacheResult,
      listenerGrace: const Duration(seconds: 3),
    );
    bool? result;
    gate.check().then((v) => result = v);
    scenario.drive(async, gate, () => serverCalls);
    async.flushMicrotasks();
    outcome = (result: result, serverCalls: serverCalls, gate: gate);
  });
  return outcome;
}

void _registerSeedGateDeduplicationTests() {
  group('SeedGate cold-start deduplication', () {
    for (final scenario in _seedGateCases) {
      test(scenario.name, () {
        final res = _runSeedGateScenario(scenario);
        expect(res.result, scenario.expectedResult);
        expect(scenario.gateCheck(res.gate), isTrue);
        expect(res.serverCalls, scenario.expectedServerCalls);
      });
    }
  });
}

void _registerLazyFallbackTests() {
  group('Lazy SeedData fallback loading', () {
    test('guardSeeded skips loadFallback on online live path and loads on offline failure', () async {
      var loadCalls = 0;
      final online = await guardSeeded<String>(
        gate: SeedGate(() async => true),
        live: () => Stream.value('live-doc'),
        loadFallback: () async {
          loadCalls++;
          return 'seed-doc';
        },
        onSeed: (_) {},
      ).first;
      expect(online, 'live-doc');
      expect(loadCalls, 0);

      final offlineCtrl = StreamController<String>();
      addTearDown(offlineCtrl.close);
      final offline = await guardSeeded<String>(
        gate: SeedGate(() async => false),
        live: () => offlineCtrl.stream,
        loadFallback: () async {
          loadCalls++;
          return 'seed-doc';
        },
        onSeed: (_) {},
      ).first;
      expect(offline, 'seed-doc');
      expect(loadCalls, 1);
    });

    test('watchWithFallback invokes loadFallback only on timeout + cache miss', () {
      fakeAsync((async) {
        var loadCalls = 0;
        final values = <String>[];
        final ctrl = StreamController<String>();
        final sub = watchWithFallback<String>(
          live: ctrl.stream,
          timeout: const Duration(seconds: 2),
          readCache: () async => null,
          loadFallback: () async {
            loadCalls++;
            return 'lazy-seed';
          },
        ).listen(values.add);

        async.elapse(const Duration(seconds: 1));
        expect(loadCalls, 0);

        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();

        expect(loadCalls, 1);
        expect(values, ['lazy-seed']);
        sub.cancel();
        ctrl.close();
      });
    });
  });
}

void _registerPlatformAndContentReadyTests() {
  group('Conditional platform helpers & single-frame ContentReady', () {
    test('app_build_info returns valid build on IO and 1 on web stub', () async {
      expect(await readCurrentAppBuild(), greaterThanOrEqualTo(1));
      expect(await app_build_stub.readCurrentAppBuild(), 1);
      notify_stub.registerAndroidBackgroundWork();
    });

    testWidgets('ContentReady.signal fires on the first painted frame after contentReadyProvider is true',
        (tester) async {
      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = true;
      addTearDown(ContentReady.resetForTest);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            contentReadyProvider.overrideWithValue(true),
          ],
          child: const ChurchPortalApp(),
        ),
      );
      expect(ContentReady.signalled, isTrue);
    });
  });
}

class _FakeSnapshotMetadata implements SnapshotMetadata {
  @override
  final bool isFromCache;
  @override
  final bool hasPendingWrites = false;
  _FakeSnapshotMetadata({this.isFromCache = false});
}

class _FakeDocSnapshot implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;
  @override
  final SnapshotMetadata metadata;

  _FakeDocSnapshot(this.id, this._data, {bool isFromCache = false})
      : metadata = _FakeSnapshotMetadata(isFromCache: isFromCache);

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() => _data;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDocRef implements DocumentReference<Map<String, dynamic>> {
  final String docPath;
  final StreamController<DocumentSnapshot<Map<String, dynamic>>> controller =
      StreamController<DocumentSnapshot<Map<String, dynamic>>>();
  int snapshotListenCount = 0;
  int snapshotCancelCount = 0;

  final Map<String, dynamic>? getData;

  _FakeDocRef(this.docPath, {this.getData});

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    snapshotListenCount++;
    return Stream<DocumentSnapshot<Map<String, dynamic>>>.multi((multi) {
      final sub = controller.stream.listen(
        multi.add,
        onError: multi.addError,
        onDone: multi.close,
      );
      multi.onCancel = () async {
        snapshotCancelCount++;
        await sub.cancel();
      };
    });
  }

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async =>
      _FakeDocSnapshot(docPath.split('/').last, getData);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirestore implements FirebaseFirestore {
  final Map<String, _FakeDocRef> docs = {};

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) =>
      docs.putIfAbsent(path, () => _FakeDocRef(path));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void _registerPrewarmBootstrapTests() {
  group('PrewarmedStream', () {
    test('replays latest buffered value once and forwards live updates from single subscription', () async {
      var listens = 0;
      var cancels = 0;
      final upstream = StreamController<int>(
        onListen: () => listens++,
        onCancel: () => cancels++,
      );
      final pre = PrewarmedStream<int>(upstream.stream);
      expect(listens, 1);

      upstream.add(1);
      upstream.add(2);
      await Future<void>.delayed(Duration.zero);

      final received = <int>[];
      final sub = pre.take().listen(received.add);
      await Future<void>.delayed(Duration.zero);
      expect(received, [2]);
      expect(listens, 1);

      upstream.add(3);
      await Future<void>.delayed(Duration.zero);
      expect(received, [2, 3]);
      expect(listens, 1);

      await sub.cancel();
      expect(cancels, 1);
    });

    test('replays latest error when upstream failed before downstream attached', () async {
      final upstream = StreamController<String>();
      final pre = PrewarmedStream<String>(upstream.stream);
      upstream.add('initial');
      upstream.addError(StateError('boom'));
      await Future<void>.delayed(Duration.zero);

      final values = <String>[];
      final errors = <Object>[];
      final sub = pre.take().listen(values.add, onError: errors.add);
      await Future<void>.delayed(Duration.zero);

      expect(values, ['initial']);
      expect(errors, hasLength(1));
      expect(errors.single, isA<StateError>());
      await sub.cancel();
      await upstream.close();
    });

    test('replays buffered error when upstream failed with no prior value', () async {
      final upstream = StreamController<String>();
      final pre = PrewarmedStream<String>(upstream.stream);
      upstream.addError(StateError('only-error'));
      await Future<void>.delayed(Duration.zero);

      final values = <String>[];
      final errors = <Object>[];
      final sub = pre.take().listen(values.add, onError: errors.add);
      await Future<void>.delayed(Duration.zero);

      expect(values, isEmpty);
      expect(errors, hasLength(1));
      expect(errors.single, isA<StateError>());
      await sub.cancel();
      await upstream.close();
    });

    test('clears buffered error when a recovery value arrives before downstream attached', () async {
      final upstream = StreamController<String>();
      final pre = PrewarmedStream<String>(upstream.stream);
      upstream.addError(StateError('transient'));
      upstream.add('recovered');
      await Future<void>.delayed(Duration.zero);

      final values = <String>[];
      final errors = <Object>[];
      final sub = pre.take().listen(values.add, onError: errors.add);
      await Future<void>.delayed(Duration.zero);

      expect(values, ['recovered']);
      expect(errors, isEmpty);
      await sub.cancel();
      await upstream.close();
    });
  });

  group('FirestoreRepository.prewarmBootstrap', () {
    test('opens single settings/church and settings/features listeners, replays snapshot, and cancels cleanly', () async {
      final db = _FakeFirestore();
      final repo = FirestoreRepository(db, SeedData(const {}));

      repo.prewarmBootstrap();
      repo.prewarmBootstrap(); // idempotent

      final churchDoc = db.docs['settings/church']!;
      final featuresDoc = db.docs['settings/features']!;
      expect(churchDoc.snapshotListenCount, 1);
      expect(featuresDoc.snapshotListenCount, 1);

      churchDoc.controller.add(_FakeDocSnapshot('church', {'nameAr': 'كنيسة مسبقة', 'nameEn': 'Prewarmed'}));
      featuresDoc.controller.add(_FakeDocSnapshot('features', {'errorReporting': false}));
      await Future<void>.delayed(Duration.zero);

      final churchEvents = <ChurchSettings>[];
      final featureEvents = <FeatureSettings>[];
      final churchSub = repo.settings().listen(churchEvents.add);
      final featuresSub = repo.features().listen(featureEvents.add);
      await Future<void>.delayed(Duration.zero);

      expect(churchDoc.snapshotListenCount, 1);
      expect(featuresDoc.snapshotListenCount, 1);
      expect(churchEvents.single.nameAr, 'كنيسة مسبقة');
      expect(featureEvents.single.errorReporting, isFalse);

      // Subsequent live updates reuse the exact same subscription.
      churchDoc.controller.add(_FakeDocSnapshot('church', {'nameAr': 'محدث', 'nameEn': 'Updated'}));
      await Future<void>.delayed(Duration.zero);
      expect(churchEvents.last.nameAr, 'محدث');
      expect(churchDoc.snapshotListenCount, 1);

      await churchSub.cancel();
      await featuresSub.cancel();
      expect(churchDoc.snapshotCancelCount, 1);
      expect(featuresDoc.snapshotCancelCount, 1);
    });
  });
}

class _CountingQueryDoc implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;
  int dataCalls = 0;

  _CountingQueryDoc(this.id, this._data);

  @override
  Map<String, dynamic> data() {
    dataCalls++;
    return _data;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeQuerySnapshot implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  @override
  final List<DocumentChange<Map<String, dynamic>>> docChanges;
  @override
  final SnapshotMetadata metadata;

  _FakeQuerySnapshot({
    required this.docs,
    required bool isFromCache,
    bool hasDocChanges = true,
  })  : docChanges = hasDocChanges
            ? <DocumentChange<Map<String, dynamic>>>[_FakeDocChange()]
            : const <DocumentChange<Map<String, dynamic>>>[],
        metadata = _FakeSnapshotMetadata(isFromCache: isFromCache);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDocChange implements DocumentChange<Map<String, dynamic>> {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeQuery implements Query<Map<String, dynamic>> {
  final StreamController<QuerySnapshot<Map<String, dynamic>>> controller =
      StreamController<QuerySnapshot<Map<String, dynamic>>>();

  @override
  Query<Map<String, dynamic>> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) =>
      this;

  @override
  Query<Map<String, dynamic>> limit(int limit) => this;

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      controller.stream;

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async =>
      _FakeQuerySnapshot(docs: const [], isFromCache: true, hasDocChanges: false);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCollectionRef extends _FakeQuery implements CollectionReference<Map<String, dynamic>> {}

class _CollectionFakeFirestore extends _FakeFirestore {
  final Map<String, _FakeCollectionRef> cols = {};

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) =>
      cols.putIfAbsent(path, () => _FakeCollectionRef());
}

void _registerSingleDocDataReadTests() {
  group('FirestoreRepository._col single d.data() decode', () {
    test('reads d.data() once per doc and skips redundant cache->server metadata sync', () async {
      final db = _CollectionFakeFirestore();
      db.docs['settings/church'] = _FakeDocRef('settings/church', getData: {'nameAr': 'كنيسة'});
      final repo = FirestoreRepository(db, SeedData(const {}));
      final received = <List<Priest>>[];
      final sub = repo
          .watchCollection('priests', Priest.fromMap, sort: (a, b) => a.order.compareTo(b.order))
          .listen(received.add);

      final doc1 = _CountingQueryDoc('p1', {
        'nameAr': 'أبونا',
        'nameEn': 'Fr. One',
        'order': 1,
        'visible': true,
        'deletedAt': null,
      });
      final docDeleted = _CountingQueryDoc('p2', {
        'nameAr': 'محذوف',
        'nameEn': 'Deleted',
        'order': 2,
        'visible': true,
        'deletedAt': '2026-01-01',
      });

      final col = db.cols['priests']!;
      col.controller.add(_FakeQuerySnapshot(docs: [doc1, docDeleted], isFromCache: true, hasDocChanges: true));
      await Future<void>.delayed(Duration.zero);

      expect(doc1.dataCalls, 1);
      expect(docDeleted.dataCalls, 1);
      expect(received.single.map((p) => p.id), ['p1']);

      // Pure cache->server metadata sync with no doc changes must not re-read d.data().
      col.controller.add(_FakeQuerySnapshot(docs: [doc1, docDeleted], isFromCache: false, hasDocChanges: false));
      await Future<void>.delayed(Duration.zero);
      expect(doc1.dataCalls, 1);
      expect(docDeleted.dataCalls, 1);

      await sub.cancel();
      await col.controller.close();
    });
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  _registerSeedGateDeduplicationTests();
  _registerLazyFallbackTests();
  _registerPlatformAndContentReadyTests();
  _registerPrewarmBootstrapTests();
  _registerSingleDocDataReadTests();
}
