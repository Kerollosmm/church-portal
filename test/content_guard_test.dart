import 'dart:async';

import 'package:church_portal/core/bootstrap_cache.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// ignore_for_file: subtype_of_sealed_class

/// Pumps the microtask / event queues so stream events are delivered.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  group('guardSeeded (seed fallback recovery, BUG-05)', () {
    late StreamController<List<int>> live;
    late List<bool> marks;
    late List<List<int>> got;

    setUp(() {
      live = StreamController<List<int>>();
      marks = [];
      got = [];
    });
    tearDown(() => live.close());

    StreamSubscription<List<int>> listen(SeedGate gate) => guardSeeded<List<int>>(
          gate: gate,
          live: () => live.stream,
          fallback: const [0],
          confirms: (v) => v.isNotEmpty,
          onSeed: marks.add,
        ).listen(got.add);

    test('seeded database: live values straight away', () async {
      final sub = listen(SeedGate(() async => true));
      await _settle();
      live.add([1]);
      await _settle();
      expect(got, [
        [1]
      ]);
      expect(marks, [false]);
      await sub.cancel();
    });

    test('a "not seeded yet" answer is re-checked, so seeding while the app is open is picked up', () async {
      var exists = false;
      var reads = 0;
      final sub = listen(SeedGate(() async {
        reads++;
        return exists;
      }));
      await _settle();
      expect(got, [
        [0]
      ]); // the bundled seed first
      live.add([7]); // a non-empty collection does NOT vouch for a known-unseeded database
      await _settle();
      expect(got, [
        [0]
      ]);
      exists = true; // seeding finished (settings/church written last)
      live.add([8]);
      await _settle();
      expect(got.last, [8]);
      expect(marks, [true, false]);
      expect(reads, 3);
      await sub.cancel();
    });

    test('a timed-out check keeps the live subscription and trusts real data', () async {
      final sub = listen(SeedGate(() async => throw TimeoutException('slow')));
      await _settle();
      expect(got, [
        [0]
      ]);
      live.add([]); // empty cache snapshot proves nothing
      await _settle();
      expect(got, [
        [0]
      ]);
      live.add([5]);
      await _settle();
      expect(got.last, [5]);
      expect(marks, [true, false]);
      await sub.cancel();
    });

    test('one stream confirming its own data does not vouch for another stream', () async {
      final gate = SeedGate(() async => throw TimeoutException('slow'));
      final other = StreamController<List<int>>();
      final otherGot = <List<int>>[];
      final a = listen(gate);
      final b = guardSeeded<List<int>>(
        gate: gate,
        live: () => other.stream,
        fallback: const [0],
        confirms: (v) => v.isNotEmpty,
        onSeed: (_) {},
      ).listen(otherGot.add);
      await _settle();
      live.add([5]);
      await _settle();
      other.add([]); // a collection the seed has not written yet
      await _settle();
      expect(otherGot, [
        [0]
      ]);
      await a.cancel();
      await b.cancel();
      await other.close();
    });

    test('a stream error falls back to the seed', () async {
      final sub = listen(SeedGate(() async => true));
      await _settle();
      live.add([1]);
      await _settle();
      live.addError(StateError('permission-denied'));
      await _settle();
      expect(got, [
        [1],
        [0]
      ]);
      expect(marks, [false, true]);
      await sub.cancel();
    });

    test('cancelling a stream that is on the seed clears its fallback mark', () async {
      final sub = listen(SeedGate(() async => false));
      await _settle();
      expect(marks, [true]);
      await sub.cancel();
      expect(marks, [true, false]);
    });

    test('cancelling a stream after an upstream error fallback clears its fallback mark', () async {
      var streamDone = false;
      final sub = guardSeeded<List<int>>(
        gate: SeedGate(() async => true),
        live: () => live.stream,
        fallback: const [0],
        confirms: (v) => v.isNotEmpty,
        onSeed: marks.add,
      ).listen(got.add, onDone: () => streamDone = true);
      await _settle();
      live.add([1]);
      await _settle();
      live.addError(StateError('unavailable'));
      await _settle();
      expect(got, [
        [1],
        [0],
      ]);
      expect(marks, [false, true]);
      expect(streamDone, isFalse, reason: 'output stream stays open until consumer cancels');
      await sub.cancel();
      expect(marks, [false, true, false]);
    });
  });

  group('footer "bundled content" note: proof of seeding arriving later (ADR-038)', () {
    // Live repro (4 Nov 2026): the one-shot settings/church check timed out
    // (8 s) / failed "client is offline" on a slow cold start while the
    // listeners went on to deliver server data. A missing optional doc (code
    // defaults, e.g. settings/contact) or an empty collection gets exactly
    // one snapshot, which cannot vouch for itself, so it stayed on the seed
    // forever and the footer kept saying "Showing bundled content".
    late StreamController<List<int>> live;
    late List<bool> marks;
    late List<List<int>> got;

    setUp(() {
      live = StreamController<List<int>>();
      marks = [];
      got = [];
    });
    // Not awaited: some tests never listen to [live] (close() would wait).
    tearDown(() => unawaited(live.close()));

    StreamSubscription<List<int>> listen(SeedGate gate, {Duration? fallbackDelay}) => guardSeeded<List<int>>(
          gate: gate,
          live: () => live.stream,
          fallback: const [0],
          confirms: (v) => v.isNotEmpty,
          fallbackDelay: fallbackDelay,
          onSeed: marks.add,
        ).listen(got.add);

    test('an empty collection held on the seed is released once settings/church is seen', () async {
      final gate = SeedGate(() async => throw TimeoutException('slow cold start'));
      final sub = listen(gate);
      await _settle();
      live.add([]); // the collection is legitimately empty: its only snapshot
      await _settle();
      expect(got, [
        [0]
      ]);
      expect(marks.last, isTrue); // the note would show
      gate.markSeeded(); // the settings/church listener saw the marker
      await _settle();
      expect(got.last, isEmpty); // the real (empty) list replaces the bundled copy
      expect(marks, [true, false]);
      live.add([3]); // and later values pass straight through
      await _settle();
      expect(got.last, [3]);
      await sub.cancel();
    });

    test('a missing optional doc (value equal to the fallback) is released the same way', () async {
      final gate = SeedGate(() async => throw StateError('client is offline'));
      final values = <String>[];
      final m = <bool>[];
      final docs = StreamController<String>();
      const defaults = 'code defaults';
      final sub = guardSeeded<String>(
        gate: gate,
        live: () => docs.stream,
        fallback: defaults,
        confirms: (v) => !identical(v, defaults),
        onSeed: m.add,
      ).listen(values.add);
      await _settle();
      docs.add(defaults); // settings/contact does not exist: the code defaults
      await _settle();
      expect(m, [true]);
      gate.markSeeded();
      await _settle();
      expect(values, [defaults, defaults]);
      expect(m, [true, false]);
      await sub.cancel();
      unawaited(docs.close());
    });

    test('a proof arriving while a re-check is still in flight wins over its timeout', () async {
      var calls = 0;
      final slow = Completer<bool>();
      final gate = SeedGate(() {
        calls++;
        if (calls == 1) return Future<bool>.error(TimeoutException('first'));
        return slow.future; // the re-check hangs
      });
      final sub = listen(gate);
      await _settle();
      live.add([]);
      await _settle(); // re-check in flight
      gate.markSeeded();
      await _settle();
      slow.completeError(TimeoutException('second'));
      await _settle();
      await _settle();
      expect(got.last, isEmpty);
      expect(marks.last, isFalse);
      expect(gate.isSeeded, isTrue);
      await sub.cancel();
    });

    test('a negative read that lands after the proof does not undo it', () async {
      final read = Completer<bool>();
      final gate = SeedGate(() => read.future);
      final pending = gate.check();
      gate.markSeeded();
      read.complete(false);
      expect(await pending, isTrue);
      expect(gate.markerAbsent, isFalse);
      expect(await gate.check(), isTrue);
    });

    test('a known-unseeded database switches to live data once seeding writes the marker', () async {
      final gate = SeedGate(() async => false);
      final sub = listen(gate);
      await _settle();
      live.add([4]); // non-empty, but the marker is absent: still the seed
      await _settle();
      expect(got, [
        [0]
      ]);
      gate.markSeeded();
      await _settle();
      expect(got.last, [4]);
      expect(marks, [true, false]);
      await sub.cancel();
    });

    test('custom content: the proof cancels the delayed empty fallback', () {
      fakeAsync((async) {
        final gate = SeedGate(() async => throw TimeoutException('slow'));
        final sub = listen(gate, fallbackDelay: const Duration(seconds: 13));
        async.flushMicrotasks();
        gate.markSeeded();
        async.flushMicrotasks();
        async.elapse(const Duration(seconds: 20));
        expect(got, isEmpty); // never "not available" while seeded
        expect(marks, isEmpty);
        live.add([]);
        async.flushMicrotasks();
        expect(got, [<int>[]]);
        expect(marks, [false]);
        sub.cancel();
      });
    });

    test('the live query starts before the seeding check answers (live check)', () {
      fakeAsync((async) {
        final read = Completer<bool>();
        var listened = false;
        final ctl = StreamController<List<int>>(onListen: () => listened = true);
        final sub = guardSeeded<List<int>>(
          gate: SeedGate(() => read.future),
          live: () => ctl.stream,
          fallback: const [0],
          onSeed: marks.add,
        ).listen(got.add);
        async.flushMicrotasks();
        expect(listened, isTrue); // subscribed while the check is still pending
        ctl.add([5]);
        async.flushMicrotasks();
        expect(got, isEmpty); // held until the gate answers
        read.complete(true);
        async.flushMicrotasks();
        expect(got, [
          [5],
        ]);
        expect(marks, [false]);
        sub.cancel();
        unawaited(ctl.close());
      });
    });

    test('custom content: "not available" comes fallbackDelay after opening, not after check + delay', () {
      fakeAsync((async) {
        // The check times out at 8 s (cold start); before, the 13 s delay
        // started only then (21 s of skeletons).
        final gate = SeedGate(
          () => Future<bool>.delayed(const Duration(seconds: 8), () => throw TimeoutException('8 s')),
        );
        final sub = listen(gate, fallbackDelay: const Duration(seconds: 13));
        async.elapse(const Duration(seconds: 12));
        expect(got, isEmpty);
        async.elapse(const Duration(seconds: 1, milliseconds: 10));
        expect(got, [
          [0],
        ]);
        sub.cancel();
      });
    });

    test('custom content: a check slower than the delay settles as soon as it fails', () {
      fakeAsync((async) {
        final gate = SeedGate(
          () => Future<bool>.delayed(const Duration(seconds: 15), () => throw TimeoutException('slow')),
        );
        final sub = listen(gate, fallbackDelay: const Duration(seconds: 13));
        async.elapse(const Duration(seconds: 14));
        expect(got, isEmpty); // the gate has not answered: never decide early
        async.elapse(const Duration(seconds: 1, milliseconds: 10));
        expect(got, [
          [0],
        ]);
        sub.cancel();
      });
    });

    test('custom content on a seeded database never falls back to the empty list', () {
      fakeAsync((async) {
        final sub = listen(SeedGate(() async => true), fallbackDelay: const Duration(seconds: 13));
        async.elapse(const Duration(seconds: 30));
        expect(got, isEmpty); // waits for the live (settleFirst) value
        live.add([]);
        async.flushMicrotasks();
        expect(got, [<int>[]]);
        sub.cancel();
      });
    });

    test('with a working check nothing is ever marked as bundled', () async {
      final sub = listen(SeedGate(() async => true));
      await _settle();
      live.add([]);
      await _settle();
      expect(marks, [false]);
      await sub.cancel();
    });

    test('SeedGate with readCache=true resolves immediately without a server read', () {
      fakeAsync((async) {
        var serverCalls = 0;
        final gate = SeedGate(
          () async {
            serverCalls++;
            return true;
          },
          readCache: () async => true,
        );

        bool? result;
        var seededNotified = false;
        gate.whenSeeded.then((_) => seededNotified = true);
        gate.check().then((v) => result = v);
        async.flushMicrotasks();

        expect(result, isTrue);
        expect(gate.isSeeded, isTrue);
        expect(seededNotified, isTrue);
        expect(serverCalls, 0);
      });
    });

    test('SeedGate with readCache=null/false waits for server check and detects unseeded db', () {
      fakeAsync((async) {
        final server = Completer<bool>();
        var serverCalls = 0;
        final gate = SeedGate(
          () {
            serverCalls++;
            return server.future;
          },
          readCache: () async => null,
        );

        bool? result;
        gate.check().then((v) => result = v);
        async.flushMicrotasks();

        expect(result, isNull);
        expect(serverCalls, 1);

        server.complete(false);
        async.flushMicrotasks();
        expect(result, isFalse);
        expect(gate.isSeeded, isFalse);
        expect(gate.markerAbsent, isTrue);
      });
    });

    test('SeedGate.check() resolves immediately when whenSeeded completes during a slow readCache()', () {
      fakeAsync((async) {
        final slowCache = Completer<bool?>();
        var serverCalls = 0;
        final gate = SeedGate(
          () async {
            serverCalls++;
            return true;
          },
          readCache: () => slowCache.future,
        );

        bool? result;
        gate.check().then((v) => result = v);
        async.flushMicrotasks();
        expect(result, isNull);
        expect(serverCalls, 0);

        // Live settings/church listener proves seeding while readCache() is still pending.
        gate.markSeeded();
        async.flushMicrotasks();

        expect(result, isTrue);
        expect(gate.isSeeded, isTrue);
        expect(serverCalls, 0, reason: 'must not fire background refresh or server RPC after markSeeded');

        // Late cache failure after resolution must not throw unhandled errors.
        slowCache.completeError(StateError('slow cache error'));
        async.flushMicrotasks();
        expect(gate.isSeeded, isTrue);
      });
    });

    test('SeedGate.check() avoids duplicate server _read() while live settings/church listener is active', () {
      fakeAsync((async) {
        var serverCalls = 0;
        final gate = SeedGate(
          () async {
            serverCalls++;
            return true;
          },
          readCache: () async => null,
        );
        gate.setLiveListenerActive(true);

        bool? result;
        gate.check().then((v) => result = v);
        async.flushMicrotasks();

        expect(result, isNull);
        expect(serverCalls, 0, reason: 'must await live listener instead of issuing duplicate server get()');

        gate.markSeeded();
        async.flushMicrotasks();

        expect(result, isTrue);
        expect(gate.isSeeded, isTrue);
        expect(serverCalls, 0);
      });
    });

    test('SeedGate.check() resolves markerAbsent via active live listener without server _read()', () {
      fakeAsync((async) {
        var serverCalls = 0;
        final gate = SeedGate(
          () async {
            serverCalls++;
            return false;
          },
          readCache: () async => null,
        );
        gate.setLiveListenerActive(true);

        bool? result;
        gate.check().then((v) => result = v);
        async.flushMicrotasks();
        expect(serverCalls, 0);

        gate.markMarkerAbsent();
        async.flushMicrotasks();

        expect(result, isFalse);
        expect(gate.markerAbsent, isTrue);
        expect(serverCalls, 0);

        // Subsequent check while listener is still active returns false immediately with 0 RPCs.
        bool? second;
        gate.check().then((v) => second = v);
        async.flushMicrotasks();
        expect(second, isFalse);
        expect(serverCalls, 0);
      });
    });

    test('guardSeeded forwards self-confirming snapshots without pausing on cold gate.check() when markerAbsent is false',
        () {
      fakeAsync((async) {
        final slowGate = Completer<bool>();
        final gate = SeedGate(() => slowGate.future);
        var pauseCount = 0;
        final ctl = StreamController<List<int>>(onPause: () => pauseCount++);
        final values = <List<int>>[];
        final seedMarks = <bool>[];

        final sub = guardSeeded<List<int>>(
          gate: gate,
          live: () => ctl.stream,
          fallback: const [0],
          confirms: (v) => v.isNotEmpty,
          onSeed: seedMarks.add,
        ).listen(values.add);
        async.flushMicrotasks();

        // Live self-confirming snapshot arrives while cold gate.check() is still pending.
        ctl.add([42]);
        async.flushMicrotasks();

        expect(values, [
          [42],
        ]);
        expect(seedMarks, [false]);
        expect(pauseCount, 0, reason: 'must not pause subscription on cold gate.check()');

        // Cold gate completing later does not duplicate or overwrite the live emission.
        slowGate.complete(true);
        async.flushMicrotasks();
        expect(values, [
          [42],
        ]);

        sub.cancel();
        unawaited(ctl.close());
      });
    });

    test('guardSeeded still pauses and re-checks self-confirming snapshots when markerAbsent is true', () {
      fakeAsync((async) {
        var exists = false;
        final gate = SeedGate(() async => exists);
        // Prime markerAbsent = true.
        gate.check();
        async.flushMicrotasks();
        expect(gate.markerAbsent, isTrue);

        var pauseCount = 0;
        final ctl = StreamController<List<int>>(onPause: () => pauseCount++);
        final values = <List<int>>[];
        final seedMarks = <bool>[];

        final sub = guardSeeded<List<int>>(
          gate: gate,
          live: () => ctl.stream,
          fallback: const [0],
          confirms: (v) => v.isNotEmpty,
          onSeed: seedMarks.add,
        ).listen(values.add);
        async.flushMicrotasks();

        ctl.add([42]);
        async.flushMicrotasks();

        expect(pauseCount, greaterThan(0), reason: 'markerAbsent must still pause and re-check');
        expect(values, [
          [0],
        ]);

        exists = true;
        ctl.add([99]);
        async.flushMicrotasks();
        expect(values.last, [99]);
        expect(seedMarks.last, isFalse);

        sub.cancel();
        unawaited(ctl.close());
      });
    });
  });

  group('lazy seed loading and stream-first FirestoreRepository', () {
    test('cold online startup fetches zero seed loads and zero Source.server get() RPCs for settings/church', () {
      fakeAsync((async) {
        final db = _BootFakeFirestore();
        var seedLoads = 0;
        final repo = FirestoreRepository(
          db,
          null,
          loadSeed: () async {
            seedLoads++;
            return SeedData(const {
              'settings': {
                'church': {'nameAr': 'كنيسة البذرة', 'nameEn': 'Seed Church'},
                'features': {'errorReporting': true, 'topEvent': true},
              },
            });
          },
        );

        final settingsGot = <ChurchSettings>[];
        final featuresGot = <FeatureSettings>[];
        final sSub = repo.settings().listen(settingsGot.add);
        final fSub = repo.features().listen(featuresGot.add);
        async.flushMicrotasks();

        // No duplicate Source.server get() RPC for settings/church while live listener is active.
        expect(db.serverGets('settings/church'), 0);
        expect(seedLoads, 0);
        expect(repo.seed, isNull);

        // Live snapshots arrive from Firestore.
        db.docStream('settings/church').add(_BootDocSnap(
              exists: true,
              rawData: const {'nameAr': 'كنيسة حية', 'nameEn': 'Live Church'},
            ));
        db.docStream('settings/features').add(_BootDocSnap(
              exists: true,
              rawData: const {'errorReporting': false, 'topEvent': false},
            ));
        async.flushMicrotasks();

        expect(settingsGot, hasLength(1));
        expect(settingsGot.single.nameEn, 'Live Church');
        expect(featuresGot, hasLength(1));
        expect(featuresGot.single.errorReporting, isFalse);
        expect(seedLoads, 0, reason: 'online boot must never load seed.json');
        expect(repo.seed, isNull);
        expect(db.serverGets('settings/church'), 0);
        expect(repo.servingSeed.value, isFalse);

        sSub.cancel();
        fSub.cancel();
        db.dispose();
      });
    });

    test('lazy seed loads once on unseeded DB and preserves errorReportingSwitch & featuresLive identity checks', () {
      fakeAsync((async) {
        final db = _BootFakeFirestore();
        var seedLoads = 0;
        final repo = FirestoreRepository(
          db,
          null,
          loadSeed: () async {
            seedLoads++;
            return SeedData(const {
              'settings': {
                'church': {'nameAr': 'كنيسة البذرة', 'nameEn': 'Seed Church'},
                'features': {'errorReporting': true, 'topEvent': true},
              },
            });
          },
        );

        final container = ProviderContainer(overrides: [
          repositoryProvider.overrideWithValue(repo),
        ]);
        addTearDown(container.dispose);

        container.listen(settingsProvider, (_, _) {});
        container.listen(featuresStreamProvider, (_, _) {});
        container.listen(errorReportingSwitchProvider, (_, _) {});
        container.listen(featuresLiveProvider, (_, _) {});
        async.flushMicrotasks();

        expect(seedLoads, 0);

        // Server reports settings/church and settings/features do not exist (unseeded DB).
        db.docStream('settings/church').add(_BootDocSnap(exists: false, isFromCache: false));
        db.docStream('settings/features').add(_BootDocSnap(exists: false, isFromCache: false));
        async.flushMicrotasks();

        expect(seedLoads, 1, reason: 'seed loaded lazily once on unseeded fallback');
        expect(repo.seed, isNotNull);
        expect(db.serverGets('settings/church'), 0);
        expect(container.read(settingsProvider).value?.nameEn, 'Seed Church');
        expect(identical(container.read(featuresStreamProvider).value, repo.seed!.features), isTrue);

        // Bundled seed fallback must still be rejected by errorReportingSwitch and featuresLive.
        expect(container.read(errorReportingSwitchProvider), isNull);
        expect(container.read(featuresLiveProvider), isFalse);

        // Once database is seeded and stored docs arrive, both providers accept them immediately.
        db.docStream('settings/church').add(_BootDocSnap(
              exists: true,
              rawData: const {'nameAr': 'كنيسة حية', 'nameEn': 'Live Church'},
            ));
        db.docStream('settings/features').add(_BootDocSnap(
              exists: true,
              rawData: const {'errorReporting': false, 'topEvent': false},
            ));
        async.flushMicrotasks();

        expect(container.read(errorReportingSwitchProvider), isFalse);
        expect(container.read(featuresLiveProvider), isTrue);
        expect(seedLoads, 1);

        db.dispose();
      });
    });
  });

  group('watchGuardedDoc watchdog and error cleanup', () {
    const defaultValue = 'code-default';

    test('seeded gate + stalled listener + native persistence cache hit emits cached doc at 8s and recovers on late live', () {
      fakeAsync((async) {
        final db = _BootFakeFirestore()
          ..serverDocs['settings/church'] = _BootDocSnap(exists: true, rawData: const {'nameEn': 'Live Church'})
          ..cacheDocs['settings/contact'] = _BootDocSnap(
            exists: true,
            isFromCache: true,
            rawData: const {'value': 'cached-contact'},
          );
        final repo = FirestoreRepository(db, null);
        final values = <String>[];

        final sub = repo
            .watchGuardedDoc<String>(
              'contact',
              'settings/contact',
              (data) => data['value'] as String,
              fallback: defaultValue,
            )
            .listen(values.add);
        async.flushMicrotasks();

        // Still loading before the 8s watchdog timeout.
        async.elapse(const Duration(seconds: 7));
        expect(values, isEmpty);
        expect(db.cacheGets('settings/contact'), 0);

        // At 8s watchdog timeout, native persistence reads Source.cache and emits cached doc.
        async.elapse(const Duration(seconds: 1));
        expect(db.cacheGets('settings/contact'), 1);
        expect(values, ['cached-contact']);
        expect(repo.servingSeed.value, isFalse, reason: 'cache hit is real stored data, not fallback');
        expect(db.docStream('settings/contact').hasListener, isTrue);

        // Late live snapshot replaces cached value automatically.
        db.docStream('settings/contact').add(_BootDocSnap(
              exists: true,
              rawData: const {'value': 'live-contact'},
            ));
        async.flushMicrotasks();
        expect(values, ['cached-contact', 'live-contact']);
        expect(repo.servingSeed.value, isFalse);

        sub.cancel();
        db.dispose();
      });
    });

    test('seeded gate + stalled listener + native cache miss emits fallback at 8s and clears mark on late live', () {
      fakeAsync((async) {
        final db = _BootFakeFirestore()
          ..serverDocs['settings/church'] = _BootDocSnap(exists: true, rawData: const {'nameEn': 'Live Church'});
        final repo = FirestoreRepository(db, null);
        final values = <String>[];

        final sub = repo
            .watchGuardedDoc<String>(
              'assistant',
              'settings/assistant',
              (data) => data['value'] as String,
              fallback: defaultValue,
            )
            .listen(values.add);
        async.flushMicrotasks();

        async.elapse(FirestoreRepository.streamWatchdogTimeout);
        expect(db.cacheGets('settings/assistant'), 1);
        expect(values, [defaultValue]);
        expect(repo.servingSeed.value, isTrue);
        expect(db.docStream('settings/assistant').hasListener, isTrue);

        // Late live snapshot replaces fallback and clears assistant_watchdog mark.
        db.docStream('settings/assistant').add(_BootDocSnap(
              exists: true,
              rawData: const {'value': 'live-assistant'},
            ));
        async.flushMicrotasks();
        expect(values, [defaultValue, 'live-assistant']);
        expect(repo.servingSeed.value, isFalse);

        sub.cancel();
        db.dispose();
      });
    });

    test('seeded gate + stalled listener on web (MemoryLocalCache) skips Source.cache and emits fallback at 8s without cache delay', () {
      fakeAsync((async) {
        final db = _BootFakeFirestore()
          ..serverDocs['settings/church'] = _BootDocSnap(exists: true, rawData: const {'nameEn': 'Live Church'})
          ..cacheDelay = const Duration(seconds: 4)
          ..cacheDocs['settings/contact'] = _BootDocSnap(
            exists: true,
            isFromCache: true,
            rawData: const {'value': 'should-not-be-read-on-web'},
          );
        // Passing bootstrapCache sets _hasLocalPersistence = false (mirrors web MemoryLocalCache).
        final repo = FirestoreRepository(db, null, bootstrapCache: const WebBootstrapCache());
        final values = <String>[];

        final sub = repo
            .watchGuardedDoc<String>(
              'contact',
              'settings/contact',
              (data) => data['value'] as String,
              fallback: defaultValue,
            )
            .listen(values.add);
        async.flushMicrotasks();

        // Emits code default promptly at 8s with zero Source.cache probe or 4s delay.
        async.elapse(FirestoreRepository.streamWatchdogTimeout);
        expect(db.cacheGets('settings/contact'), 0);
        expect(values, [defaultValue]);
        expect(repo.servingSeed.value, isTrue);

        // Late live snapshot still recovers and clears the watchdog fallback mark.
        db.docStream('settings/contact').add(_BootDocSnap(
              exists: true,
              rawData: const {'value': 'live-web-contact'},
            ));
        async.flushMicrotasks();
        expect(values, [defaultValue, 'live-web-contact']);
        expect(repo.servingSeed.value, isFalse);

        sub.cancel();
        db.dispose();
      });
    });

    test('cancelling watchGuardedDoc while on watchdog fallback clears servingSeed', () {
      fakeAsync((async) {
        final db = _BootFakeFirestore()
          ..serverDocs['settings/church'] = _BootDocSnap(exists: true, rawData: const {'nameEn': 'Live Church'});
        final repo = FirestoreRepository(db, null, bootstrapCache: const WebBootstrapCache());
        final values = <String>[];

        final sub = repo
            .watchGuardedDoc<String>(
              'contact',
              'settings/contact',
              (data) => data['value'] as String,
              fallback: defaultValue,
            )
            .listen(values.add);
        async.flushMicrotasks();

        async.elapse(FirestoreRepository.streamWatchdogTimeout);
        expect(values, [defaultValue]);
        expect(repo.servingSeed.value, isTrue);

        sub.cancel();
        async.flushMicrotasks();
        expect(repo.servingSeed.value, isFalse);

        db.dispose();
      });
    });

    test('cancelling watchGuardedDoc after an upstream stream error clears servingSeed', () {
      fakeAsync((async) {
        final db = _BootFakeFirestore()
          ..serverDocs['settings/church'] = _BootDocSnap(exists: true, rawData: const {'nameEn': 'Live Church'});
        final repo = FirestoreRepository(db, null, bootstrapCache: const WebBootstrapCache());
        final values = <String>[];

        final sub = repo
            .watchGuardedDoc<String>(
              'contact',
              'settings/contact',
              (data) => data['value'] as String,
              fallback: defaultValue,
            )
            .listen(values.add);
        async.flushMicrotasks();

        db.docStream('settings/contact').addError(StateError('permission-denied'));
        async.flushMicrotasks();
        expect(values, [defaultValue]);
        expect(repo.servingSeed.value, isTrue);

        sub.cancel();
        async.flushMicrotasks();
        expect(repo.servingSeed.value, isFalse);

        db.dispose();
      });
    });
  });
}

class _BootMetadata implements SnapshotMetadata {
  @override
  final bool isFromCache;
  @override
  bool get hasPendingWrites => false;
  const _BootMetadata({required this.isFromCache});
}

class _BootDocSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final bool exists;
  final Map<String, dynamic>? rawData;
  @override
  final SnapshotMetadata metadata;

  _BootDocSnap({required this.exists, this.rawData, bool isFromCache = false})
      : metadata = _BootMetadata(isFromCache: isFromCache);

  @override
  Map<String, dynamic>? data() => rawData;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _BootDocRef implements DocumentReference<Map<String, dynamic>> {
  @override
  final String path;
  final _BootFakeFirestore db;
  _BootDocRef(this.path, this.db);

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      db.docStream(path).stream;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    if (options?.source == Source.server) {
      db._serverGets[path] = (db._serverGets[path] ?? 0) + 1;
      return db.serverDocs[path] ?? _BootDocSnap(exists: false);
    }
    if (options?.source == Source.cache) {
      db._cacheGets[path] = (db._cacheGets[path] ?? 0) + 1;
      if (db.cacheDelay != null) {
        await Future<void>.delayed(db.cacheDelay!);
      }
      return db.cacheDocs[path] ?? _BootDocSnap(exists: false, isFromCache: true);
    }
    return db.cacheDocs[path] ?? _BootDocSnap(exists: false, isFromCache: true);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _BootFakeFirestore implements FirebaseFirestore {
  final Map<String, StreamController<DocumentSnapshot<Map<String, dynamic>>>> _docStreams = {};
  final Map<String, int> _serverGets = {};
  final Map<String, int> _cacheGets = {};
  final Map<String, _BootDocSnap> serverDocs = {};
  final Map<String, _BootDocSnap> cacheDocs = {};
  Duration? cacheDelay;

  int serverGets(String path) => _serverGets[path] ?? 0;
  int cacheGets(String path) => _cacheGets[path] ?? 0;

  StreamController<DocumentSnapshot<Map<String, dynamic>>> docStream(String path) =>
      _docStreams.putIfAbsent(path, () => StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast());

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => _BootDocRef(path, this);

  void dispose() {
    for (final c in _docStreams.values) {
      c.close();
    }
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
