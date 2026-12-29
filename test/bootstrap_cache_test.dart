import 'dart:async';
import 'dart:convert';

import 'package:church_portal/core/bootstrap_cache.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/news_archive_service.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// ignore_for_file: subtype_of_sealed_class

void main() {
  _registerCacheHygieneTests();
  _registerBootstrapHydrationTests();
  _registerSourceCacheBypassTests();
}

void _registerCacheHygieneTests() {
  group('WebBootstrapCache hygiene', () {
    test('round-trips church and features snapshots including DateTime and nested maps', () {
      final store = _FakeBootstrapStore();
      var clock = DateTime.utc(2026, 12, 20, 8, 0);
      final cache = WebBootstrapCache(store: store, now: () => clock);

      final church = {
        'nameAr': 'كنيسة القديسين',
        'nameEn': 'Saints Church',
        'phones': [
          {'labelAr': 'المكتب', 'number': '0123456789', 'isMobile': true},
        ],
        'updatedAt': DateTime.utc(2026, 12, 19, 10, 30),
        'badNum': double.nan,
      };
      final features = {
        'errorReporting': false,
        'bannerEnabled': true,
        'bannerEn': 'Blessed Feast',
        'sections': {'schedule': true, 'alerts': false},
      };

      _seedBootstrapCache(cache, church, features);

      final readChurch = cache.read(BootstrapDoc.church);
      final readFeatures = cache.read(BootstrapDoc.features);

      _expectMapSubset(readChurch, const {
        'nameEn': 'Saints Church',
        'updatedAt': '2026-12-19T10:30:00.000Z',
        'badNum': null,
      });
      _expectMapSubset(readFeatures, const {
        'errorReporting': false,
        'bannerEn': 'Blessed Feast',
      });
    });

    test('expires entries past TTL and evicts them', () {
      final store = _FakeBootstrapStore();
      var clock = DateTime.utc(2026, 12, 20, 8, 0);
      final cache = WebBootstrapCache(store: store, now: () => clock);

      cache.write(BootstrapDoc.church, const {'nameEn': 'Cached'});
      clock = clock.add(bootstrapCacheTtl);
      expect(cache.read(BootstrapDoc.church)?['nameEn'], 'Cached');

      clock = clock.add(const Duration(milliseconds: 1));
      expect(cache.read(BootstrapDoc.church), isNull);
      expect(store.hasDoc(BootstrapDoc.church), isFalse);
    });

    test('retains 24h-to-7d entries without eviction when allowStale is true, and evicts past 7d', () {
      final store = _FakeBootstrapStore();
      var clock = DateTime.utc(2026, 12, 20, 8, 0);
      final cache = WebBootstrapCache(store: store, now: () => clock);

      cache.write(BootstrapDoc.church, const {'nameEn': 'Offline Cached'});

      // Past 24h online TTL, within 7-day offline ceiling -> returned and retained.
      clock = clock.add(bootstrapCacheTtl + const Duration(hours: 12));
      expect(cache.read(BootstrapDoc.church, allowStale: true)?['nameEn'], 'Offline Cached');
      expect(store.hasDoc(BootstrapDoc.church), isTrue);

      // Exactly at 7-day offline ceiling -> still valid offline.
      clock = DateTime.utc(2026, 12, 20, 8, 0).add(bootstrapCacheOfflineTtl);
      expect(cache.read(BootstrapDoc.church, allowStale: true)?['nameEn'], 'Offline Cached');
      expect(store.hasDoc(BootstrapDoc.church), isTrue);

      // Past 7-day offline ceiling -> evicted even when offline.
      clock = clock.add(const Duration(milliseconds: 1));
      expect(cache.read(BootstrapDoc.church, allowStale: true), isNull);
      expect(store.hasDoc(BootstrapDoc.church), isFalse);
    });

    test('still evicts corrupt, mismatched-schema, oversized, and invalid-timestamp entries when allowStale is true', () {
      final store = _FakeBootstrapStore();
      final clock = DateTime.utc(2026, 12, 20, 8, 0);
      final cache = WebBootstrapCache(store: store, now: () => clock, maxBytes: 256);

      store.putEnvelope(BootstrapDoc.church, {
        'v': bootstrapCacheSchemaVersion + 1,
        'savedAt': clock.millisecondsSinceEpoch,
        'data': {'nameEn': 'Bad Schema'},
      });
      expect((cache.read(BootstrapDoc.church, allowStale: true), store.hasDoc(BootstrapDoc.church)), (null, false));

      store.putMalformedJson(BootstrapDoc.features);
      expect((cache.read(BootstrapDoc.features, allowStale: true), store.hasDoc(BootstrapDoc.features)), (null, false));

      store.putEnvelope(BootstrapDoc.church, {
        'v': bootstrapCacheSchemaVersion,
        'savedAt': 0,
        'data': {'nameEn': 'Bad Timestamp'},
      });
      expect((cache.read(BootstrapDoc.church, allowStale: true), store.hasDoc(BootstrapDoc.church)), (null, false));

      store.putEnvelope(BootstrapDoc.church, {
        'v': bootstrapCacheSchemaVersion,
        'savedAt': clock.add(const Duration(minutes: 10)).millisecondsSinceEpoch,
        'data': {'nameEn': 'Future Timestamp'},
      });
      expect((cache.read(BootstrapDoc.church, allowStale: true), store.hasDoc(BootstrapDoc.church)), (null, false));

      store.putEnvelope(BootstrapDoc.features, {
        'v': bootstrapCacheSchemaVersion,
        'savedAt': clock.millisecondsSinceEpoch,
        'data': {'bannerEn': 'x' * 300},
      });
      expect((cache.read(BootstrapDoc.features, allowStale: true), store.hasDoc(BootstrapDoc.features)), (null, false));
    });

    test('rejects mismatched schema version, malformed JSON, and oversized payloads', () {
      final store = _FakeBootstrapStore();
      final clock = DateTime.utc(2026, 12, 20, 8, 0);
      final cache = WebBootstrapCache(store: store, now: () => clock, maxBytes: 256);

      store.putEnvelope(BootstrapDoc.church, {
        'v': bootstrapCacheSchemaVersion + 1,
        'savedAt': clock.millisecondsSinceEpoch,
        'data': {'nameEn': 'Old Schema'},
      });
      expect((cache.read(BootstrapDoc.church), store.hasDoc(BootstrapDoc.church)), (null, false));

      store.putMalformedJson(BootstrapDoc.features);
      expect((cache.read(BootstrapDoc.features), store.hasDoc(BootstrapDoc.features)), (null, false));

      cache.write(BootstrapDoc.church, {'nameEn': 'x' * 300});
      expect(store.hasDoc(BootstrapDoc.church), isFalse);
    });

    test('isolates storage SecurityError and QuotaExceededError without throwing', () {
      final cache = WebBootstrapCache(store: _FakeBootstrapStore(mode: _StoreMode.throwing));
      expect(() => cache.write(BootstrapDoc.church, const {'nameEn': 'Test'}), returnsNormally);
      expect(cache.read(BootstrapDoc.church), isNull);
      expect(() => cache.remove(BootstrapDoc.church), returnsNormally);
    });

    test('bootstrapJsonEquals ignores map key order and compares nested structures', () {
      final a = {
        'b': 1,
        'a': [
          {'x': true, 'y': 'ok'},
        ],
      };
      final b = {
        'a': [
          {'y': 'ok', 'x': true},
        ],
        'b': 1,
      };
      expect(bootstrapJsonEquals(a, b), isTrue);
      expect(bootstrapJsonEquals(a, {...b, 'b': 2}), isFalse);
    });
  });
}

void _registerBootstrapHydrationTests() {
  group('FirestoreRepository web bootstrap stale-while-revalidate', () {
    test('hydrates contentReady immediately on cache hit, deduplicates identical live doc, and reconciles edits', () {
      fakeAsync((async) {
        final db = _FakeBootstrapFirestore();
        final store = _FakeBootstrapStore();
        var clock = DateTime.utc(2026, 12, 20, 8, 0);
        final cache = WebBootstrapCache(store: store, now: () => clock);

        _seedBootstrapCache(
          cache,
          const {'nameAr': 'كنيسة مخبأة', 'nameEn': 'Cached Church'},
          const {'errorReporting': false, 'bannerEnabled': true, 'bannerEn': 'V1'},
        );

        final repo = FirestoreRepository(db, _testSeed(), bootstrapCache: cache);
        final container = ProviderContainer(overrides: [repositoryProvider.overrideWithValue(repo)]);
        addTearDown(container.dispose);

        final probe = _HydrationProbe(container, repo);
        probe.subscribe();
        async.flushMicrotasks();

        _expectInitialHydration(probe);

        // Identical live snapshot marks seeded, refreshes savedAt, and avoids redundant emission.
        clock = clock.add(const Duration(minutes: 10));
        db.emitDoc(
          BootstrapDoc.church,
          _FakeDocSnap(exists: true, rawData: const {'nameAr': 'كنيسة مخبأة', 'nameEn': 'Cached Church'}),
        );
        db.emitDoc(
          BootstrapDoc.features,
          _FakeDocSnap(
            exists: true,
            rawData: const {'errorReporting': false, 'bannerEnabled': true, 'bannerEn': 'V1'},
          ),
        );
        async.flushMicrotasks();

        final refreshedChurch = store.decodeDoc(BootstrapDoc.church);
        expect((probe.settingsEvents.length, probe.featureEvents.length, refreshedChurch['savedAt']), (
          1,
          1,
          clock.millisecondsSinceEpoch,
        ));

        // Newer server edit reconciles downstream and overwrites localStorage.
        db.emitDoc(
          BootstrapDoc.church,
          _FakeDocSnap(exists: true, rawData: const {'nameAr': 'كنيسة محدثة', 'nameEn': 'Updated Church'}),
        );
        db.emitDoc(
          BootstrapDoc.features,
          _FakeDocSnap(
            exists: true,
            rawData: const {'errorReporting': true, 'bannerEnabled': true, 'bannerEn': 'V2'},
          ),
        );
        async.flushMicrotasks();

        _expectReconciledUpdates(probe, cache);

        db.dispose();
      });
    });

    test('evicts corrupt cached payload that fails model parsing and falls back to live Firestore', () {
      fakeAsync((async) {
        final db = _FakeBootstrapFirestore();
        final store = _FakeBootstrapStore();
        final cache = WebBootstrapCache(store: store, now: () => DateTime.utc(2026, 12, 20, 8, 0));

        // Valid JSON envelope, but `phones` is a String instead of List -> throws in ChurchSettings.fromMap.
        cache.write(BootstrapDoc.church, const {'nameEn': 'Broken', 'phones': 'not-a-list'});

        final repo = FirestoreRepository(db, _testSeed(), bootstrapCache: cache);
        final settingsGot = <ChurchSettings>[];
        final sub = repo.settings().listen(settingsGot.add);
        async.flushMicrotasks();

        expect((settingsGot.isEmpty, store.hasDoc(BootstrapDoc.church)), (true, false));

        db.emitDoc(
          BootstrapDoc.church,
          _FakeDocSnap(exists: true, rawData: const {'nameAr': 'كنيسة', 'nameEn': 'Recovered Live'}),
        );
        async.flushMicrotasks();

        expect((settingsGot.single.nameEn, cache.read(BootstrapDoc.church)?['nameEn']), (
          'Recovered Live',
          'Recovered Live',
        ));

        sub.cancel();
        db.dispose();
      });
    });

    test('evicts stale cache when live server reports document absent', () {
      fakeAsync((async) {
        final db = _FakeBootstrapFirestore();
        final store = _FakeBootstrapStore();
        final cache = WebBootstrapCache(store: store, now: () => DateTime.utc(2026, 12, 20, 8, 0));
        cache.write(BootstrapDoc.church, const {'nameEn': 'Stale Church'});

        final repo = FirestoreRepository(db, _testSeed(), bootstrapCache: cache);
        final settingsGot = <ChurchSettings>[];
        final sub = repo.settings().listen(settingsGot.add);
        async.flushMicrotasks();
        expect(settingsGot.single.nameEn, 'Stale Church');

        db.emitDoc(BootstrapDoc.church, _FakeDocSnap(exists: false, isFromCache: false));
        async.flushMicrotasks();

        expect((store.hasDoc(BootstrapDoc.church), settingsGot.last.nameEn), (false, 'Seed Church'));

        sub.cancel();
        db.dispose();
      });
    });

    test('hydrates 3-day-old bootstrap cache while offline and refreshes savedAt when live Firestore arrives', () {
      fakeAsync((async) {
        final db = _FakeBootstrapFirestore();
        final store = _FakeBootstrapStore();
        var clock = DateTime.utc(2026, 12, 20, 8, 0);
        final cache = WebBootstrapCache(store: store, now: () => clock);

        _seedBootstrapCache(
          cache,
          const {'nameAr': 'كنيسة مخبأة', 'nameEn': 'Stale Offline Church'},
          const {'errorReporting': false, 'bannerEnabled': true, 'bannerEn': 'Offline V1'},
        );

        // Advance 3 days (> 24h online TTL, < 7d offline TTL) and boot offline.
        clock = clock.add(const Duration(days: 3));
        var offline = true;
        final repo = FirestoreRepository(
          db,
          _testSeed(),
          isOffline: () => offline,
          bootstrapCache: cache,
        );
        final container = ProviderContainer(overrides: [repositoryProvider.overrideWithValue(repo)]);
        addTearDown(container.dispose);

        final probe = _HydrationProbe(container, repo);
        probe.subscribe();
        async.flushMicrotasks();

        expect((probe.settingsEvents.single.nameEn, probe.featureEvents.single.bannerEn), (
          'Stale Offline Church',
          'Offline V1',
        ));
        expect((store.hasDoc(BootstrapDoc.church), store.hasDoc(BootstrapDoc.features)), (true, true));

        // Reconnect and receive live Firestore snapshots -> refreshes savedAt and reconciles payload.
        offline = false;
        clock = clock.add(const Duration(minutes: 5));
        db.emitDoc(
          BootstrapDoc.church,
          _FakeDocSnap(exists: true, rawData: const {'nameAr': 'كنيسة محدثة', 'nameEn': 'Fresh Live Church'}),
        );
        db.emitDoc(
          BootstrapDoc.features,
          _FakeDocSnap(
            exists: true,
            rawData: const {'errorReporting': true, 'bannerEnabled': true, 'bannerEn': 'Live V2'},
          ),
        );
        async.flushMicrotasks();

        expect((probe.settingsEvents.last.nameEn, probe.featureEvents.last.bannerEn), (
          'Fresh Live Church',
          'Live V2',
        ));
        expect((store.decodeDoc(BootstrapDoc.church)['savedAt'], store.decodeDoc(BootstrapDoc.features)['savedAt']), (
          clock.millisecondsSinceEpoch,
          clock.millisecondsSinceEpoch,
        ));
        // Online read now succeeds with the refreshed savedAt.
        expect(cache.read(BootstrapDoc.church)?['nameEn'], 'Fresh Live Church');
        expect(cache.read(BootstrapDoc.features)?['bannerEn'], 'Live V2');

        db.dispose();
      });
    });

    test('preserves 1-7d bootstrap cache on lie-fi online boot and serves it when revalidation fails', () {
      fakeAsync((async) {
        final db = _FakeBootstrapFirestore(stallServerGets: true);
        final store = _FakeBootstrapStore();
        var clock = DateTime.utc(2026, 12, 20, 8, 0);
        final cache = WebBootstrapCache(store: store, now: () => clock);
        cache.write(BootstrapDoc.church, const {'nameAr': 'مخبأ قديم', 'nameEn': '3-Day Cached Church'});
        cache.write(BootstrapDoc.features, const {'bannerEnabled': true, 'bannerEn': '3-Day Cached Banner'});
        clock = clock.add(const Duration(days: 3));

        final churchRest = Completer<Map<String, dynamic>?>();
        final featuresRest = Completer<Map<String, dynamic>?>();
        final repo = FirestoreRepository(
          db,
          _testSeed(),
          isOffline: () => false,
          bootstrapCache: cache,
          bootstrapRestFetch: (doc, {abort}) => doc == BootstrapDoc.church ? churchRest.future : featuresRest.future,
        );

        final settingsGot = <ChurchSettings>[];
        final featureGot = <FeatureSettings>[];
        final errors = <Object>[];
        final sSub = repo.settings().listen(settingsGot.add, onError: errors.add);
        final fSub = repo.features().listen(featureGot.add, onError: errors.add);
        async.flushMicrotasks();

        // Entry > 24h must remain in storage during revalidation instead of being deleted on read.
        expect((store.hasDoc(BootstrapDoc.church), store.hasDoc(BootstrapDoc.features)), (true, true));
        expect((settingsGot.isEmpty, featureGot.isEmpty), (true, true));

        // Simulate lie-fi: REST fails and Firestore never responds before watchdog timeout.
        churchRest.completeError(StateError('lie-fi rest failed'));
        featuresRest.complete(null);
        async.flushMicrotasks();

        expect((store.hasDoc(BootstrapDoc.church), store.hasDoc(BootstrapDoc.features)), (true, true));

        async.elapse(FirestoreRepository.streamWatchdogTimeout);

        expect(errors, isEmpty);
        expect(settingsGot.last.nameEn, '3-Day Cached Church');
        expect(featureGot.last.bannerEn, '3-Day Cached Banner');
        expect(repo.servingSeed.value, isFalse);

        // Live server reconciliation later succeeds and refreshes savedAt.
        clock = clock.add(const Duration(minutes: 5));
        db.emitDoc(BootstrapDoc.church, _FakeDocSnap(exists: true, rawData: const {'nameEn': 'Live Reconciled'}));
        async.flushMicrotasks();
        expect(settingsGot.last.nameEn, 'Live Reconciled');
        expect(cache.read(BootstrapDoc.church)?['nameEn'], 'Live Reconciled');

        sSub.cancel();
        fSub.cancel();
        db.dispose();
      });

      // Also verify direct Firestore stream error after REST failure serves preserved 1-7d cache.
      fakeAsync((async) {
        final db = _FakeBootstrapFirestore(stallServerGets: true);
        final store = _FakeBootstrapStore();
        var clock = DateTime.utc(2026, 12, 20, 8, 0);
        final cache = WebBootstrapCache(store: store, now: () => clock);
        cache.write(BootstrapDoc.church, const {'nameEn': 'Stale OnError Church'});
        cache.write(BootstrapDoc.features, const {'bannerEn': 'Stale OnError Banner'});
        clock = clock.add(const Duration(days: 2));

        final churchRest = Completer<Map<String, dynamic>?>();
        final featuresRest = Completer<Map<String, dynamic>?>();
        final repo = FirestoreRepository(
          db,
          _testSeed(),
          isOffline: () => false,
          bootstrapCache: cache,
          bootstrapRestFetch: (doc, {abort}) => doc == BootstrapDoc.church ? churchRest.future : featuresRest.future,
        );

        final settingsGot = <ChurchSettings>[];
        final featureGot = <FeatureSettings>[];
        final errors = <Object>[];
        final sSub = repo.settings().listen(settingsGot.add, onError: errors.add);
        final fSub = repo.features().listen(featureGot.add, onError: errors.add);
        async.flushMicrotasks();

        // Firestore errors first while REST is pending -> holds until REST settles, then serves stale cache.
        db.emitError(BootstrapDoc.church, StateError('network unreachable'));
        db.emitError(BootstrapDoc.features, StateError('network unreachable'));
        async.flushMicrotasks();
        expect((errors.isEmpty, settingsGot.isEmpty, featureGot.isEmpty), (true, true, true));

        churchRest.complete(null);
        featuresRest.completeError(StateError('rest timeout'));
        async.flushMicrotasks();

        expect(errors, isEmpty);
        expect(settingsGot.single.nameEn, 'Stale OnError Church');
        expect(featureGot.single.bannerEn, 'Stale OnError Banner');
        expect((store.hasDoc(BootstrapDoc.church), store.hasDoc(BootstrapDoc.features)), (true, true));

        sSub.cancel();
        fSub.cancel();
        db.dispose();
      });
    });
  });
}

void _registerSourceCacheBypassTests() {
  group('FirestoreRepository Source.cache bypass on web MemoryLocalCache', () {
    test('cold web boot performs zero Source.cache reads in SeedGate, settings(), and features()', () {
      fakeAsync((async) {
        final db = _FakeBootstrapFirestore();
        final store = _FakeBootstrapStore();
        final cache = WebBootstrapCache(store: store, now: () => DateTime.utc(2026, 12, 20, 8, 0));
        final repo = FirestoreRepository(db, _testSeed(), bootstrapCache: cache);

        final settingsGot = <ChurchSettings>[];
        final featuresGot = <FeatureSettings>[];
        final sSub = repo.settings().listen(settingsGot.add);
        final fSub = repo.features().listen(featuresGot.add);
        async.flushMicrotasks();

        // Trigger streamWatchdogTimeout (8s) while offline/stalled.
        async.elapse(FirestoreRepository.streamWatchdogTimeout);
        expect((db.cacheGets(BootstrapDoc.church), db.cacheGets(BootstrapDoc.features)), (0, 0));
        expect((settingsGot.single.nameEn, featuresGot.single.bannerEn), ('Seed Church', 'Seed Banner'));

        // Live server docs arrive later and populate localStorage.
        db.emitDoc(
          BootstrapDoc.church,
          _FakeDocSnap(exists: true, rawData: const {'nameAr': 'كنيسة حية', 'nameEn': 'Live Church'}),
        );
        db.emitDoc(
          BootstrapDoc.features,
          _FakeDocSnap(exists: true, rawData: const {'bannerEnabled': true, 'bannerEn': 'Live Banner'}),
        );
        async.flushMicrotasks();

        expect((settingsGot.last.nameEn, featuresGot.last.bannerEn), ('Live Church', 'Live Banner'));
        expect((cache.read(BootstrapDoc.church)?['nameEn'], cache.read(BootstrapDoc.features)?['bannerEn']), (
          'Live Church',
          'Live Banner',
        ));

        sSub.cancel();
        fSub.cancel();
        db.dispose();
      });
    });

    test('SeedGate.check() skips Source.cache on web and probes Source.cache on native', () async {
      final webDb = _FakeBootstrapFirestore();
      final webCache = WebBootstrapCache(store: _FakeBootstrapStore());
      final webRepo = FirestoreRepository(webDb, _testSeed(), bootstrapCache: webCache);
      await RepositoryNewsArchiveService(webRepo).newsArchivePage();
      expect((webDb.cacheGets(BootstrapDoc.church), webDb.serverGets(BootstrapDoc.church)), (0, 1));
      webDb.dispose();

      final nativeDb = _FakeBootstrapFirestore();
      final nativeRepo = FirestoreRepository(nativeDb, _testSeed());
      await RepositoryNewsArchiveService(nativeRepo).newsArchivePage();
      expect((nativeDb.cacheGets(BootstrapDoc.church), nativeDb.serverGets(BootstrapDoc.church)), (1, 1));
      nativeDb.dispose();
    });

    test('native mode (bootstrapCache: null) preserves Source.cache probes on watchdog timeout', () {
      fakeAsync((async) {
        final db = _FakeBootstrapFirestore();
        final repo = FirestoreRepository(db, _testSeed());

        final sSub = repo.settings().listen((_) {});
        final fSub = repo.features().listen((_) {});
        async.flushMicrotasks();

        async.elapse(FirestoreRepository.streamWatchdogTimeout);
        expect(db.cacheGets(BootstrapDoc.church), greaterThanOrEqualTo(1));
        expect(db.cacheGets(BootstrapDoc.features), greaterThanOrEqualTo(1));

        sSub.cancel();
        fSub.cancel();
        db.dispose();
      });
    });
  });
}

void _seedBootstrapCache(
  WebBootstrapCache cache,
  Map<String, dynamic> church,
  Map<String, dynamic> features,
) {
  cache.write(BootstrapDoc.church, church);
  cache.write(BootstrapDoc.features, features);
}

void _expectMapSubset(Map<String, dynamic>? actual, Map<String, Object?> expected) {
  final subset = {for (final key in expected.keys) key: actual?[key]};
  expect(subset, expected);
}

class _HydrationProbe {
  final ProviderContainer container;
  final FirestoreRepository repo;
  final List<ChurchSettings> settingsEvents = [];
  final List<FeatureSettings> featureEvents = [];

  _HydrationProbe(this.container, this.repo);

  void subscribe() {
    container.listen(settingsProvider, (_, next) {
      if (next.hasValue) settingsEvents.add(next.value!);
    });
    container.listen(featuresStreamProvider, (_, next) {
      if (next.hasValue) featureEvents.add(next.value!);
    });
    container.listen(contentReadyProvider, (_, _) {});
  }
}

void _expectInitialHydration(_HydrationProbe probe) {
  expect(
    {
      'contentReady': probe.container.read(contentReadyProvider),
      'churchNameEn': probe.settingsEvents.single.nameEn,
      'bannerEn': probe.featureEvents.single.bannerEn,
      'servingSeed': probe.repo.servingSeed.value,
      'errorReporting': probe.container.read(errorReportingSwitchProvider),
      'featuresLive': probe.container.read(featuresLiveProvider),
    },
    const {
      'contentReady': true,
      'churchNameEn': 'Cached Church',
      'bannerEn': 'V1',
      'servingSeed': false,
      'errorReporting': false,
      'featuresLive': true,
    },
  );
}

void _expectReconciledUpdates(_HydrationProbe probe, WebBootstrapCache cache) {
  expect(
    {
      'settingsCount': probe.settingsEvents.length,
      'churchNameEn': probe.settingsEvents.last.nameEn,
      'featuresCount': probe.featureEvents.length,
      'bannerEn': probe.featureEvents.last.bannerEn,
      'cachedChurch': cache.read(BootstrapDoc.church)?['nameEn'],
      'cachedFeatures': cache.read(BootstrapDoc.features)?['bannerEn'],
    },
    const {
      'settingsCount': 2,
      'churchNameEn': 'Updated Church',
      'featuresCount': 2,
      'bannerEn': 'V2',
      'cachedChurch': 'Updated Church',
      'cachedFeatures': 'V2',
    },
  );
}

SeedData _testSeed() => SeedData(const {
      'settings': {
        'church': {'nameAr': 'كنيسة البذرة', 'nameEn': 'Seed Church'},
        'features': {'errorReporting': true, 'bannerEnabled': true, 'bannerEn': 'Seed Banner'},
      },
    });

String _firestorePath(BootstrapDoc doc) => 'settings/${doc.name}';

enum _StoreMode { memory, throwing }

class _FakeBootstrapStore extends BootstrapCacheStore {
  final _StoreMode mode;
  final Map<String, String> data = {};

  _FakeBootstrapStore({this.mode = _StoreMode.memory});

  bool hasDoc(BootstrapDoc doc) => data.containsKey(doc.storageKey);

  void putEnvelope(BootstrapDoc doc, Map<String, dynamic> envelope) =>
      data[doc.storageKey] = jsonEncode(envelope);

  void putMalformedJson(BootstrapDoc doc) => data[doc.storageKey] = '{not valid json';

  Map<String, dynamic> decodeDoc(BootstrapDoc doc) =>
      jsonDecode(data[doc.storageKey]!) as Map<String, dynamic>;

  @override
  String? readRaw(String key) {
    if (mode == _StoreMode.throwing) throw StateError('SecurityError');
    return data[key];
  }

  @override
  void writeRaw(String key, String value) {
    if (mode == _StoreMode.throwing) throw StateError('QuotaExceededError');
    data[key] = value;
  }

  @override
  void removeRaw(String key) {
    if (mode == _StoreMode.throwing) throw StateError('SecurityError');
    data.remove(key);
  }
}

class _FakeMetadata implements SnapshotMetadata {
  @override
  final bool isFromCache;
  @override
  bool get hasPendingWrites => false;
  const _FakeMetadata({required this.isFromCache});
}

class _FakeDocSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final bool exists;
  final Map<String, dynamic>? rawData;
  @override
  final SnapshotMetadata metadata;

  _FakeDocSnap({required this.exists, this.rawData, bool isFromCache = false})
      : metadata = _FakeMetadata(isFromCache: isFromCache);

  @override
  Map<String, dynamic>? data() => rawData;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeDocRef implements DocumentReference<Map<String, dynamic>> {
  @override
  final String path;
  final _FakeBootstrapFirestore db;
  _FakeDocRef(this.path, this.db);

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      db._streamForPath(path).stream;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    if (options?.source == Source.cache) {
      db._cacheGets[path] = (db._cacheGets[path] ?? 0) + 1;
      return _FakeDocSnap(exists: false, isFromCache: true);
    }
    db._serverGets[path] = (db._serverGets[path] ?? 0) + 1;
    if (db.stallServerGets) return Completer<DocumentSnapshot<Map<String, dynamic>>>().future;
    return _FakeDocSnap(exists: false);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeBootstrapFirestore implements FirebaseFirestore {
  final bool stallServerGets;
  final Map<String, StreamController<DocumentSnapshot<Map<String, dynamic>>>> _docStreams = {};
  final Map<String, int> _cacheGets = {};
  final Map<String, int> _serverGets = {};

  _FakeBootstrapFirestore({this.stallServerGets = false});

  int cacheGets(BootstrapDoc doc) => _cacheGets[_firestorePath(doc)] ?? 0;
  int serverGets(BootstrapDoc doc) => _serverGets[_firestorePath(doc)] ?? 0;

  void emitDoc(BootstrapDoc doc, _FakeDocSnap snap) => _streamForPath(_firestorePath(doc)).add(snap);
  void emitError(BootstrapDoc doc, Object error) => _streamForPath(_firestorePath(doc)).addError(error);

  StreamController<DocumentSnapshot<Map<String, dynamic>>> _streamForPath(String path) =>
      _docStreams.putIfAbsent(path, () => StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast());

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => _FakeDocRef(path, this);

  void dispose() {
    for (final c in _docStreams.values) {
      c.close();
    }
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
