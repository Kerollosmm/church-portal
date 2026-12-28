import 'dart:async';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/data/stream_watchdog.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// ignore_for_file: subtype_of_sealed_class

void main() {
  group('watchWithFallback', () {
    test('1. live emits before timeout -> emits live value, cache not read', () {
      fakeAsync((async) {
        final live = StreamController<String>();
        var cacheReads = 0;
        final values = <String>[];
        final errors = <Object>[];

        final sub = watchWithFallback<String>(
          live: live.stream,
          timeout: const Duration(seconds: 8),
          readCache: () async {
            cacheReads++;
            return 'cached';
          },
          fallback: 'seed',
        ).listen(values.add, onError: errors.add);

        async.elapse(const Duration(seconds: 3));
        live.add('live-1');
        async.elapse(const Duration(seconds: 10));

        expect(values, ['live-1']);
        expect(errors, isEmpty);
        expect(cacheReads, 0);

        sub.cancel();
        live.close();
      });
    });

    test('2. silent live stream + cache hit -> after timeout emits cached value', () {
      fakeAsync((async) {
        final live = StreamController<String>();
        var cacheReads = 0;
        final values = <String>[];
        final fallbackMarks = <bool>[];

        final sub = watchWithFallback<String>(
          live: live.stream,
          timeout: const Duration(seconds: 8),
          readCache: () async {
            cacheReads++;
            return 'cached-1';
          },
          fallback: 'seed',
          onFallback: fallbackMarks.add,
        ).listen(values.add);

        async.elapse(const Duration(seconds: 7));
        expect(values, isEmpty);
        expect(cacheReads, 0);

        async.elapse(const Duration(seconds: 1));
        expect(cacheReads, 1);
        expect(values, ['cached-1']);
        // Cache hit is real stored data, not bundled seed fallback.
        expect(fallbackMarks, isEmpty);

        sub.cancel();
        live.close();
      });
    });

    test('3. silent live stream + cache miss with fallback != null -> after timeout emits fallback and onFallback(true)', () {
      fakeAsync((async) {
        final live = StreamController<String>();
        final values = <String>[];
        final fallbackMarks = <bool>[];

        final sub = watchWithFallback<String>(
          live: live.stream,
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          fallback: 'seed',
          onFallback: fallbackMarks.add,
        ).listen(values.add);

        async.elapse(const Duration(seconds: 8));
        expect(values, ['seed']);
        expect(fallbackMarks, [true]);

        sub.cancel();
        live.close();
      });
    });

    test('4. silent live stream + cache miss with fallback == null and onMissError != null -> emits error and keeps live subscribed', () {
      fakeAsync((async) {
        final live = StreamController<List<String>>();
        final values = <List<String>>[];
        final errors = <Object>[];

        final sub = watchWithFallback<List<String>>(
          live: live.stream,
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          onMissError: () => TimeoutException('liturgies timed out'),
        ).listen(values.add, onError: errors.add);

        async.elapse(const Duration(seconds: 8));
        expect(values, isEmpty);
        expect(errors, hasLength(1));
        expect(errors.single, isA<TimeoutException>());
        expect(live.hasListener, isTrue);

        // Late live emission still recovers automatically after error.
        live.add(['live-liturgy']);
        async.flushMicrotasks();
        expect(values, [
          ['live-liturgy'],
        ]);

        sub.cancel();
        live.close();
      });
    });

    test('5. silent live stream emits late after fallback -> emits late live value and calls onFallback(false)', () {
      fakeAsync((async) {
        final live = StreamController<String>();
        final values = <String>[];
        final fallbackMarks = <bool>[];

        final sub = watchWithFallback<String>(
          live: live.stream,
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          fallback: 'seed',
          onFallback: fallbackMarks.add,
        ).listen(values.add);

        async.elapse(const Duration(seconds: 8));
        expect(values, ['seed']);
        expect(fallbackMarks, [true]);

        live.add('live-recovered');
        async.flushMicrotasks();
        expect(values, ['seed', 'live-recovered']);
        expect(fallbackMarks, [true, false]);

        sub.cancel();
        live.close();
      });
    });

    test('6. stream cancelled before timeout -> timer cancelled, no emissions or errors', () {
      fakeAsync((async) {
        final live = StreamController<String>();
        var cacheReads = 0;
        final values = <String>[];
        final errors = <Object>[];

        final sub = watchWithFallback<String>(
          live: live.stream,
          timeout: const Duration(seconds: 8),
          readCache: () async {
            cacheReads++;
            return 'cached';
          },
          onMissError: () => TimeoutException('should not fire'),
        ).listen(values.add, onError: errors.add);

        async.elapse(const Duration(seconds: 4));
        sub.cancel();
        async.elapse(const Duration(seconds: 10));

        expect(cacheReads, 0);
        expect(values, isEmpty);
        expect(errors, isEmpty);
        expect(live.hasListener, isFalse);

        live.close();
      });
    });

    test('7. silent live + cache hit + refreshServer emits cache then updates from server immediately without second watchdog', () {
      fakeAsync((async) {
        final live = StreamController<String>();
        final serverRefresh = Completer<String?>();
        final values = <String>[];
        var refreshCalls = 0;

        final sub = watchWithFallback<String>(
          live: live.stream,
          timeout: const Duration(seconds: 8),
          readCache: () async => 'cached-features',
          refreshServer: () {
            refreshCalls++;
            return serverRefresh.future;
          },
          fallback: 'seed-features',
        ).listen(values.add);

        async.elapse(const Duration(seconds: 8));
        expect(values, ['cached-features']);
        expect(refreshCalls, 1);

        serverRefresh.complete('server-features');
        async.flushMicrotasks();
        expect(values, ['cached-features', 'server-features']);

        live.add('live-features-2');
        async.flushMicrotasks();
        expect(values, ['cached-features', 'server-features', 'live-features-2']);

        sub.cancel();
        live.close();
      });
    });
  });

  group('guardTimeSensitive', () {
    test('holds empty isFromCache snapshot, emits onMissError on cache miss (never seed), recovers on late live', () {
      fakeAsync((async) {
        final raw = StreamController<({List<String> value, bool isFromCache})>();
        final seedMarks = <bool>[];
        final values = <List<String>>[];
        final errors = <Object>[];

        final sub = guardTimeSensitive<String>(
          raw: raw.stream,
          gate: SeedGate(() async => true),
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          unseededFallback: const ['seed-mass'],
          onSeed: seedMarks.add,
          onMissError: () => TimeoutException('liturgies timed out'),
        ).listen(values.add, onError: errors.add);

        // Cold persistence emits empty cache snapshot right away: must NOT count as live `[]`.
        raw.add((value: const [], isFromCache: true));
        async.flushMicrotasks();
        expect(values, isEmpty);
        expect(errors, isEmpty);

        async.elapse(const Duration(seconds: 8));
        expect(values, isEmpty);
        expect(errors, hasLength(1));
        expect(errors.single, isA<TimeoutException>());
        expect(seedMarks, isNot(contains(true)));

        raw.add((value: const ['live-mass'], isFromCache: false));
        async.flushMicrotasks();
        expect(values, [
          ['live-mass'],
        ]);

        sub.cancel();
        raw.close();
      });
    });

    test('empty isFromCache snapshot held back -> cache hit after timeout emits cached items without seed', () {
      fakeAsync((async) {
        final raw = StreamController<({List<String> value, bool isFromCache})>();
        final values = <List<String>>[];
        final seedMarks = <bool>[];

        final sub = guardTimeSensitive<String>(
          raw: raw.stream,
          gate: SeedGate(() async => true),
          timeout: const Duration(seconds: 8),
          readCache: () async => const ['cached-mass'],
          unseededFallback: const ['seed-mass'],
          onSeed: seedMarks.add,
          onMissError: () => TimeoutException('timeout'),
        ).listen(values.add);

        raw.add((value: const [], isFromCache: true));
        async.elapse(const Duration(seconds: 8));

        expect(values, [
          ['cached-mass'],
        ]);
        expect(seedMarks, isNot(contains(true)));

        sub.cancel();
        raw.close();
      });
    });

    test('empty server snapshot on known-unseeded DB (markerAbsent) emits unseededFallback and clears mark on cancel', () {
      fakeAsync((async) {
        final raw = StreamController<({List<String> value, bool isFromCache})>();
        final values = <List<String>>[];
        final seedMarks = <bool>[];

        final sub = guardTimeSensitive<String>(
          raw: raw.stream,
          gate: SeedGate(() async => false),
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          unseededFallback: const ['seed-mass'],
          onSeed: seedMarks.add,
          onMissError: () => TimeoutException('timeout'),
        ).listen(values.add);

        raw.add((value: const [], isFromCache: false));
        async.flushMicrotasks();

        expect(values, [
          ['seed-mass'],
        ]);
        expect(seedMarks, [true]);

        sub.cancel();
        async.flushMicrotasks();
        expect(seedMarks, [true, false]);

        raw.close();
      });
    });

    test('empty server snapshot held on uncertain gate is released once whenSeeded fires', () {
      fakeAsync((async) {
        final raw = StreamController<({List<String> value, bool isFromCache})>();
        final gate = SeedGate(() async => throw TimeoutException('settings read stalled'));
        final values = <List<String>>[];
        final errors = <Object>[];

        final sub = guardTimeSensitive<String>(
          raw: raw.stream,
          gate: gate,
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          unseededFallback: const ['seed-season'],
          onSeed: (_) {},
          onMissError: () => TimeoutException('timeout'),
        ).listen(values.add, onError: errors.add);

        raw.add((value: const [], isFromCache: false));
        async.flushMicrotasks();
        expect(values, isEmpty);

        // Settings listener later proves the DB is seeded (ADR-038): held empty `[]` releases immediately.
        gate.markSeeded();
        async.flushMicrotasks();
        expect(values, [<String>[]]);
        expect(errors, isEmpty);

        // Watchdog timer was satisfied by `[]`, so advancing past 8s does not emit TimeoutException.
        async.elapse(const Duration(seconds: 10));
        expect(errors, isEmpty);

        sub.cancel();
        raw.close();
      });
    });

    test('markerAbsent empty server snapshot releases [] and clears seed mark once whenSeeded fires', () {
      fakeAsync((async) {
        final raw = StreamController<({List<String> value, bool isFromCache})>();
        var isSeeded = false;
        final gate = SeedGate(() async => isSeeded);
        final values = <List<String>>[];
        final seedMarks = <bool>[];

        final sub = guardTimeSensitive<String>(
          raw: raw.stream,
          gate: gate,
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          unseededFallback: const ['seed-season'],
          onSeed: seedMarks.add,
          onMissError: () => TimeoutException('timeout'),
        ).listen(values.add);

        raw.add((value: const [], isFromCache: false));
        async.flushMicrotasks();
        expect(values, [
          ['seed-season'],
        ]);
        expect(seedMarks, [true]);

        // Later settings/church appears -> gate.markSeeded() must release [] and clear mark.
        isSeeded = true;
        gate.markSeeded();
        async.flushMicrotasks();
        expect(values, [
          ['seed-season'],
          <String>[],
        ]);
        expect(seedMarks, [true, false]);

        sub.cancel();
        raw.close();
      });
    });

    test('markerAbsent holds partial non-empty live snapshot on seed until settings/church confirms', () {
      fakeAsync((async) {
        final raw = StreamController<({List<String> value, bool isFromCache})>();
        var seeded = false;
        final gate = SeedGate(() async => seeded);
        final values = <List<String>>[];
        final seedMarks = <bool>[];

        final sub = guardTimeSensitive<String>(
          raw: raw.stream,
          gate: gate,
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          unseededFallback: const ['seed-mass'],
          onSeed: seedMarks.add,
          onMissError: () => TimeoutException('timeout'),
        ).listen(values.add);

        // First establish markerAbsent == true cleanly.
        raw.add((value: const [], isFromCache: false));
        async.flushMicrotasks();
        expect(values, [
          ['seed-mass'],
        ]);

        // Mid-seed partial write reaches liturgies before settings/church exists.
        raw.add((value: const ['partial-liturgy'], isFromCache: false));
        async.flushMicrotasks();
        expect(values.last, ['seed-mass']);
        expect(seedMarks, [true]);

        // Once settings/church is written last, partial value is released as live.
        seeded = true;
        gate.markSeeded();
        async.flushMicrotasks();
        expect(values.last, ['partial-liturgy']);
        expect(seedMarks, [true, false]);

        sub.cancel();
        raw.close();
      });
    });

    test('forwards empty cache snapshot deletion after a usable non-empty live value was accepted', () {
      fakeAsync((async) {
        final raw = StreamController<({List<String> value, bool isFromCache})>();
        final gate = SeedGate(() async => true);
        final values = <List<String>>[];

        final sub = guardTimeSensitive<String>(
          raw: raw.stream,
          gate: gate,
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          unseededFallback: const ['seed-mass'],
          onSeed: (_) {},
          onMissError: () => TimeoutException('timeout'),
        ).listen(values.add);

        raw.add((value: const ['live-mass'], isFromCache: false));
        async.flushMicrotasks();
        expect(values, [
          ['live-mass'],
        ]);

        // Subsequent deletion while offline emits empty isFromCache snapshot -> must reach UI.
        raw.add((value: const [], isFromCache: true));
        async.flushMicrotasks();
        expect(values, [
          ['live-mass'],
          <String>[],
        ]);

        sub.cancel();
        raw.close();
      });
    });

    test('warm non-empty cache emits at 0 ms even while SeedGate check hangs', () {
      fakeAsync((async) {
        final raw = StreamController<({List<String> value, bool isFromCache})>();
        final stalledGate = Completer<bool>();
        final gate = SeedGate(() => stalledGate.future);
        final values = <List<String>>[];

        final sub = guardTimeSensitive<String>(
          raw: raw.stream,
          gate: gate,
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          unseededFallback: const ['seed-mass'],
          onSeed: (_) {},
          onMissError: () => TimeoutException('timeout'),
        ).listen(values.add);

        raw.add((value: const ['cached-mass'], isFromCache: true));
        async.flushMicrotasks();

        expect(values, [
          ['cached-mass'],
        ]);

        sub.cancel();
        raw.close();
      });
    });

    test('non-empty server snapshot on uncertain gate (check failed) emits live data', () {
      fakeAsync((async) {
        final raw = StreamController<({List<String> value, bool isFromCache})>();
        final gate = SeedGate(() async => throw TimeoutException('settings read stalled'));
        final values = <List<String>>[];
        final seedMarks = <bool>[];

        final sub = guardTimeSensitive<String>(
          raw: raw.stream,
          gate: gate,
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          unseededFallback: const ['seed-mass'],
          onSeed: seedMarks.add,
          onMissError: () => TimeoutException('timeout'),
        ).listen(values.add);

        raw.add((value: const ['live-mass'], isFromCache: false));
        async.flushMicrotasks();

        expect(values, [
          ['live-mass'],
        ]);
        expect(seedMarks, isNot(contains(true)));

        sub.cancel();
        raw.close();
      });
    });

    test('cancelling while watchdog readCache awaits gate.check() does not set seed mark', () {
      fakeAsync((async) {
        final raw = StreamController<({List<String> value, bool isFromCache})>();
        var calls = 0;
        final secondCheck = Completer<bool>();
        final gate = SeedGate(() {
          calls++;
          if (calls == 1) return Future<bool>.value(false);
          return secondCheck.future;
        });
        final values = <List<String>>[];
        final seedMarks = <bool>[];

        final sub = guardTimeSensitive<String>(
          raw: raw.stream,
          gate: gate,
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          unseededFallback: const ['seed-mass'],
          onSeed: seedMarks.add,
          onMissError: () => TimeoutException('timeout'),
        ).listen(values.add);

        // Initial check runs at onListen -> markerAbsent = true.
        async.flushMicrotasks();
        expect(gate.markerAbsent, isTrue);

        // Cold empty cache stalls 8 s -> watchdog readCache awaits gate.check() (secondCheck).
        raw.add((value: const [], isFromCache: true));
        async.elapse(const Duration(seconds: 8));
        expect(calls, 2);

        // Cancel before the re-check completes; resolving false afterwards must not mark onSeed(true).
        sub.cancel();
        async.flushMicrotasks();
        secondCheck.complete(false);
        async.flushMicrotasks();

        expect(values, isEmpty);
        expect(seedMarks, isEmpty);

        raw.close();
      });
    });

    test('warm non-empty cache switches to unseededFallback once gate proves markerAbsent', () {
      fakeAsync((async) {
        final raw = StreamController<({List<String> value, bool isFromCache})>();
        final gateRead = Completer<bool>();
        var isSeeded = false;
        final gate = SeedGate(() => gateRead.future.then((v) => isSeeded || v));
        final values = <List<String>>[];
        final seedMarks = <bool>[];

        final sub = guardTimeSensitive<String>(
          raw: raw.stream,
          gate: gate,
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          unseededFallback: const ['seed-mass'],
          onSeed: seedMarks.add,
          onMissError: () => TimeoutException('timeout'),
        ).listen(values.add);

        // Warm cache arrives before gate.check() finishes -> immediate 0 ms delivery.
        raw.add((value: const ['cached-mass'], isFromCache: true));
        async.flushMicrotasks();
        expect(values, [
          ['cached-mass'],
        ]);
        expect(seedMarks, isEmpty);

        // gate.check() resolves false -> markerAbsent becomes true -> switches to seed fallback.
        gateRead.complete(false);
        async.flushMicrotasks();
        expect(values, [
          ['cached-mass'],
          ['seed-mass'],
        ]);
        expect(seedMarks, [true]);

        // Later partial non-empty snapshot while still unseeded stays held behind seed.
        raw.add((value: const ['partial-mass'], isFromCache: false));
        async.flushMicrotasks();
        expect(values.last, ['seed-mass']);
        expect(seedMarks, [true]);

        // Once settings/church is written, held value releases and seed mark clears.
        isSeeded = true;
        gate.markSeeded();
        async.flushMicrotasks();
        expect(values.last, ['partial-mass']);
        expect(seedMarks, [true, false]);

        sub.cancel();
        raw.close();
      });
    });

    test('warm cache followed by non-empty snapshot emits unseededFallback when markerAbsent', () {
      fakeAsync((async) {
        final raw = StreamController<({List<String> value, bool isFromCache})>();
        final checkGate = Completer<bool>();
        var calls = 0;
        final gate = SeedGate(() {
          calls++;
          if (calls == 1) return checkGate.future;
          return Future<bool>.value(false);
        });
        final values = <List<String>>[];
        final seedMarks = <bool>[];

        final sub = guardTimeSensitive<String>(
          raw: raw.stream,
          gate: gate,
          timeout: const Duration(seconds: 8),
          readCache: () async => null,
          unseededFallback: const ['seed-mass'],
          onSeed: seedMarks.add,
          onMissError: () => TimeoutException('timeout'),
        ).listen(values.add);

        raw.add((value: const ['cached-mass'], isFromCache: true));
        async.flushMicrotasks();
        expect(values, [
          ['cached-mass'],
        ]);

        // Another snapshot arrives after markerAbsent is discovered via subsequent check.
        checkGate.complete(false);
        raw.add((value: const ['partial-mass'], isFromCache: false));
        async.flushMicrotasks();

        expect(values, [
          ['cached-mass'],
          ['seed-mass'],
        ]);
        expect(seedMarks, [true]);

        sub.cancel();
        raw.close();
      });
    });
  });

  group('_col watchdog (facilities / alerts)', () {
    test('1. warm non-empty cache emits immediately (0 ms) without waiting for server', () {
      fakeAsync((async) {
        final db = _FakeFirestore();
        final repo = FirestoreRepository(db, _colSeed());
        final values = <List<Facility>>[];
        final errors = <Object>[];

        final sub = repo.watchCollection('facilities', Facility.fromMap).listen(values.add, onError: errors.add);
        async.flushMicrotasks();

        expect(db.metadataFlags['facilities'], isFalse);
        db.stream('facilities').add(_FakeQuerySnapshot(
              docs: [_facilityDoc('fac-cached', 'Cached Hall')],
              isFromCache: true,
              docChanges: [_FakeDocChange()],
            ));
        async.flushMicrotasks();

        expect(errors, isEmpty);
        expect(values, hasLength(1));
        expect(values.single.map((f) => f.id), ['fac-cached']);

        // Subsequent cache->server sync with no docChanges is deduplicated cleanly.
        db.stream('facilities').add(_FakeQuerySnapshot(
              docs: [_facilityDoc('fac-cached', 'Cached Hall')],
              isFromCache: false,
              docChanges: const [],
            ));
        async.flushMicrotasks();
        expect(values, hasLength(1));

        sub.cancel();
        db.dispose();
      });
    });

    test('2. cold empty cache stalling > 8 s emits TimeoutException (not seed) and recovers when server arrives', () {
      fakeAsync((async) {
        final db = _FakeFirestore()..churchExists = true;
        final repo = FirestoreRepository(db, _colSeed());
        final values = <List<Facility>>[];
        final errors = <Object>[];

        final sub = repo.watchCollection('facilities', Facility.fromMap).listen(values.add, onError: errors.add);
        async.flushMicrotasks();

        // Cold empty persistence snapshot arrives first — must NOT emit `[]` or clear timer.
        db.stream('facilities').add(_FakeQuerySnapshot(
              docs: const [],
              isFromCache: true,
              docChanges: const [],
            ));
        async.flushMicrotasks();
        expect(values, isEmpty);
        expect(errors, isEmpty);

        async.elapse(const Duration(seconds: 8));
        expect(values, isEmpty);
        expect(errors, hasLength(1));
        expect(errors.single, isA<TimeoutException>());
        expect(repo.servingSeed.value, isFalse);

        // Subscription remains alive for late server recovery.
        db.stream('facilities').add(_FakeQuerySnapshot(
              docs: [_facilityDoc('fac-live', 'Live Hall')],
              isFromCache: false,
              docChanges: [_FakeDocChange()],
            ));
        async.flushMicrotasks();
        expect(values.single.map((f) => f.id), ['fac-live']);

        sub.cancel();
        db.dispose();
      });
    });

    test('3. unseeded DB (settings/church absent) falls back to seed', () {
      fakeAsync((async) {
        final db = _FakeFirestore()..churchExists = false;
        final repo = FirestoreRepository(db, _colSeed());
        final values = <List<Facility>>[];
        final errors = <Object>[];

        final sub = repo.watchCollection('facilities', Facility.fromMap).listen(values.add, onError: errors.add);
        async.flushMicrotasks();

        db.stream('facilities').add(_FakeQuerySnapshot(
              docs: const [],
              isFromCache: false,
              docChanges: const [],
            ));
        async.flushMicrotasks();

        expect(errors, isEmpty);
        expect(values, hasLength(1));
        expect(values.single.map((f) => f.id), ['fac-seed']);
        expect(repo.servingSeed.value, isTrue);

        sub.cancel();
        db.dispose();
      });
    });

    test('4. server-confirmed empty [] on seeded DB emits [] (EmptyState)', () {
      fakeAsync((async) {
        final db = _FakeFirestore()..churchExists = true;
        final repo = FirestoreRepository(db, _colSeed());
        final values = <List<Facility>>[];
        final errors = <Object>[];

        final sub = repo.watchCollection('facilities', Facility.fromMap).listen(values.add, onError: errors.add);
        async.flushMicrotasks();

        db.stream('facilities').add(_FakeQuerySnapshot(
              docs: const [],
              isFromCache: false,
              docChanges: const [],
            ));
        async.flushMicrotasks();

        expect(errors, isEmpty);
        expect(values, [<Facility>[]]);
        expect(repo.servingSeed.value, isFalse);

        sub.cancel();
        db.dispose();
      });
    });

    testWidgets('5. AlertBanner ignores alerts TimeoutException silently on HomePage', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            featuresStreamProvider.overrideWithStream((ref) => Stream.value(FeatureSettings())),
            alertsProvider.overrideWith((ref) => Stream<List<Alert>>.error(TimeoutException('alerts timed out'))),
          ],
          child: const MaterialApp(
            home: Scaffold(body: AlertBanner()),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(AlertBanner), findsOneWidget);
      expect(find.byType(Text), findsNothing);
    });

    test('6. fresh repo with unseeded DB holds partial non-empty server snapshot behind seed', () {
      fakeAsync((async) {
        final db = _FakeFirestore()..churchExists = false;
        final repo = FirestoreRepository(db, _colSeed());
        final values = <List<Facility>>[];
        final errors = <Object>[];

        final sub = repo.watchCollection('facilities', Facility.fromMap).listen(values.add, onError: errors.add);
        async.flushMicrotasks();

        // Mid-seed partial write reaches facilities before settings/church exists.
        db.stream('facilities').add(_FakeQuerySnapshot(
              docs: [_facilityDoc('fac-partial', 'Partial Hall')],
              isFromCache: false,
              docChanges: [_FakeDocChange()],
            ));
        async.flushMicrotasks();

        expect(errors, isEmpty);
        expect(values, hasLength(1));
        expect(values.single.map((f) => f.id), ['fac-seed']);
        expect(repo.servingSeed.value, isTrue);

        // Once settings/church is written, the next snapshot delivers live data.
        db.churchExists = true;
        db.stream('facilities').add(_FakeQuerySnapshot(
              docs: [_facilityDoc('fac-live', 'Live Hall')],
              isFromCache: false,
              docChanges: [_FakeDocChange()],
            ));
        async.flushMicrotasks();

        expect(values.last.map((f) => f.id), ['fac-live']);
        expect(repo.servingSeed.value, isFalse);

        sub.cancel();
        db.dispose();
      });
    });

    test('7. fresh repo with unseeded DB serves seed after cold empty cache + 8 s silence', () {
      fakeAsync((async) {
        final db = _FakeFirestore()..churchExists = false;
        final repo = FirestoreRepository(db, _colSeed());
        final values = <List<Facility>>[];
        final errors = <Object>[];

        final sub = repo.watchCollection('facilities', Facility.fromMap).listen(values.add, onError: errors.add);
        async.flushMicrotasks();

        db.stream('facilities').add(_FakeQuerySnapshot(
              docs: const [],
              isFromCache: true,
              docChanges: const [],
            ));
        async.flushMicrotasks();
        expect(values, isEmpty);

        async.elapse(const Duration(seconds: 8));

        expect(errors, isEmpty);
        expect(values, hasLength(1));
        expect(values.single.map((f) => f.id), ['fac-seed']);
        expect(repo.servingSeed.value, isTrue);

        sub.cancel();
        db.dispose();
      });
    });

    test('8. _custom avoids duplicate cache->server metadata transitions and redundant doc parsing', () {
      fakeAsync((async) {
        final db = _FakeFirestore()..churchExists = true;
        final repo = FirestoreRepository(db, _colSeed());
        final values = <List<CustomPage>>[];
        var dataReads = 0;

        final doc = _CountingQueryDocSnap('page-1', {
          'slug': 'about-us',
          'titleAr': 'صفحة',
          'titleEn': 'Page',
          'visible': true,
          'deletedAt': null,
          'order': 1,
        }, onRead: () => dataReads++);

        final sub = repo.pages().listen(values.add);
        async.flushMicrotasks();

        // Warm non-empty cache arrives first.
        db.stream('pages').add(_FakeQuerySnapshot(
              docs: [doc],
              isFromCache: true,
              docChanges: [_FakeDocChange()],
            ));
        async.flushMicrotasks();
        final readsAfterCache = dataReads;
        expect(readsAfterCache, greaterThan(0));
        expect(values, isEmpty);

        // Server confirms the same docs with no docChanges: settles without re-parsing docs.
        db.stream('pages').add(_FakeQuerySnapshot(
              docs: [doc],
              isFromCache: false,
              docChanges: const [],
            ));
        async.flushMicrotasks();
        expect(values, hasLength(1));
        expect(values.single.map((p) => p.slug), ['about-us']);
        expect(dataReads, readsAfterCache);

        // Subsequent metadata-only sync event with no docChanges is dropped before parsing or emitting.
        db.stream('pages').add(_FakeQuerySnapshot(
              docs: [doc],
              isFromCache: false,
              docChanges: const [],
            ));
        async.flushMicrotasks();
        expect(values, hasLength(1));
        expect(dataReads, readsAfterCache);

        sub.cancel();
        db.dispose();
      });
    });
  });
}

SeedData _colSeed() => SeedData({
      'facilities': {
        'fac-seed': {
          'nameAr': 'قاعة البذرة',
          'nameEn': 'Seed Hall',
          'visible': true,
          'order': 1,
        },
      },
      'alerts': {
        'alert-seed': {
          'titleAr': 'تنبيه',
          'titleEn': 'Seed Alert',
          'visible': true,
          'order': 1,
        },
      },
    });

_FakeQueryDocSnap _facilityDoc(String id, String nameEn) => _FakeQueryDocSnap(id, {
      'nameAr': nameEn,
      'nameEn': nameEn,
      'visible': true,
      'deletedAt': null,
      'order': 1,
    });

class _FakeMetadata implements SnapshotMetadata {
  @override
  final bool isFromCache;
  @override
  bool get hasPendingWrites => false;
  const _FakeMetadata({required this.isFromCache});
}

class _FakeDocChange implements DocumentChange<Map<String, dynamic>> {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _CountingQueryDocSnap implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;
  final void Function() onRead;
  _CountingQueryDocSnap(this.id, this._data, {required this.onRead});
  @override
  Map<String, dynamic> data() {
    onRead();
    return _data;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeQueryDocSnap implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;
  _FakeQueryDocSnap(this.id, this._data);
  @override
  Map<String, dynamic> data() => _data;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeQuerySnapshot implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  @override
  final SnapshotMetadata metadata;
  @override
  final List<DocumentChange<Map<String, dynamic>>> docChanges;

  _FakeQuerySnapshot({
    required this.docs,
    required bool isFromCache,
    required this.docChanges,
  }) : metadata = _FakeMetadata(isFromCache: isFromCache);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeCollectionQuery implements CollectionReference<Map<String, dynamic>> {
  final String name;
  final _FakeFirestore db;
  _FakeCollectionQuery(this.name, this.db);

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    db.metadataFlags[name] = includeMetadataChanges;
    return db.stream(name).stream;
  }

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    return _FakeQuerySnapshot(
      docs: db.cacheDocs[name] ?? const [],
      isFromCache: true,
      docChanges: const [],
    );
  }

  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName == #where || i.memberName == #limit) return this;
    return super.noSuchMethod(i);
  }
}

class _FakeDocSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final bool exists;
  _FakeDocSnap(this.exists);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeDocRef implements DocumentReference<Map<String, dynamic>> {
  final _FakeFirestore db;
  _FakeDocRef(this.db);

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    if (options?.source == Source.cache) {
      return _FakeDocSnap(db.churchCacheExists);
    }
    return _FakeDocSnap(db.churchExists);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeFirestore implements FirebaseFirestore {
  bool churchExists = true;
  bool churchCacheExists = false;
  final Map<String, bool> metadataFlags = {};
  final Map<String, List<QueryDocumentSnapshot<Map<String, dynamic>>>> cacheDocs = {};
  final Map<String, StreamController<QuerySnapshot<Map<String, dynamic>>>> _streams = {};

  StreamController<QuerySnapshot<Map<String, dynamic>>> stream(String name) =>
      _streams.putIfAbsent(name, () => StreamController<QuerySnapshot<Map<String, dynamic>>>.broadcast());

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => _FakeCollectionQuery(path, this);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => _FakeDocRef(this);

  void dispose() {
    for (final c in _streams.values) {
      c.close();
    }
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
