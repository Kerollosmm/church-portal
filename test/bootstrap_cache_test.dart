import 'dart:async';
import 'dart:convert';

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

void main() {
  _registerCacheHygieneTests();
  _registerBootstrapHydrationTests();
  _registerSourceCacheBypassTests();
}

void _registerCacheHygieneTests() {
  group('WebBootstrapCache hygiene', () {
    test('round-trips church and features snapshots including DateTime and nested maps', () {
      final store = _MemoryBootstrapStore();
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

      cache.write(BootstrapDoc.church, church);
      cache.write(BootstrapDoc.features, features);

      final readChurch = cache.read(BootstrapDoc.church);
      final readFeatures = cache.read(BootstrapDoc.features);

      expect(readChurch?['nameEn'], 'Saints Church');
      expect(readChurch?['updatedAt'], '2026-12-19T10:30:00.000Z');
      expect(readChurch?['badNum'], isNull);
      expect(readFeatures?['errorReporting'], isFalse);
      expect(readFeatures?['bannerEn'], 'Blessed Feast');
    });

    test('expires entries past TTL and evicts them', () {
      final store = _MemoryBootstrapStore();
      var clock = DateTime.utc(2026, 12, 20, 8, 0);
      final cache = WebBootstrapCache(store: store, now: () => clock);

      cache.write(BootstrapDoc.church, const {'nameEn': 'Cached'});
      clock = clock.add(bootstrapCacheTtl);
      expect(cache.read(BootstrapDoc.church)?['nameEn'], 'Cached');

      clock = clock.add(const Duration(milliseconds: 1));
      expect(cache.read(BootstrapDoc.church), isNull);
      expect(store.data.containsKey(BootstrapDoc.church.storageKey), isFalse);
    });

    test('rejects mismatched schema version, malformed JSON, and oversized payloads', () {
      final store = _MemoryBootstrapStore();
      final clock = DateTime.utc(2026, 12, 20, 8, 0);
      final cache = WebBootstrapCache(store: store, now: () => clock, maxBytes: 256);

      store.data[BootstrapDoc.church.storageKey] = jsonEncode({
        'v': bootstrapCacheSchemaVersion + 1,
        'savedAt': clock.millisecondsSinceEpoch,
        'data': {'nameEn': 'Old Schema'},
      });
      expect(cache.read(BootstrapDoc.church), isNull);
      expect(store.data.containsKey(BootstrapDoc.church.storageKey), isFalse);

      store.data[BootstrapDoc.features.storageKey] = '{not valid json';
      expect(cache.read(BootstrapDoc.features), isNull);
      expect(store.data.containsKey(BootstrapDoc.features.storageKey), isFalse);

      cache.write(BootstrapDoc.church, {'nameEn': 'x' * 300});
      expect(store.data.containsKey(BootstrapDoc.church.storageKey), isFalse);
    });

    test('isolates storage SecurityError and QuotaExceededError without throwing', () {
      final cache = WebBootstrapCache(store: _ThrowingBootstrapStore());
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
        final store = _MemoryBootstrapStore();
        var clock = DateTime.utc(2026, 12, 20, 8, 0);
        final cache = WebBootstrapCache(store: store, now: () => clock);

        cache.write(BootstrapDoc.church, const {'nameAr': 'كنيسة مخبأة', 'nameEn': 'Cached Church'});
        cache.write(BootstrapDoc.features, const {'errorReporting': false, 'bannerEnabled': true, 'bannerEn': 'V1'});

        final repo = FirestoreRepository(db, _testSeed(), bootstrapCache: cache);
        final container = ProviderContainer(overrides: [repositoryProvider.overrideWithValue(repo)]);
        addTearDown(container.dispose);

        final settingsEvents = <ChurchSettings>[];
        final featureEvents = <FeatureSettings>[];
        container.listen(settingsProvider, (_, next) {
          if (next.hasValue) settingsEvents.add(next.value!);
        });
        container.listen(featuresStreamProvider, (_, next) {
          if (next.hasValue) featureEvents.add(next.value!);
        });
        container.listen(contentReadyProvider, (_, _) {});
        async.flushMicrotasks();

        // Immediate first-frame hydration before any Firestore snapshot arrives.
        expect(container.read(contentReadyProvider), isTrue);
        expect(settingsEvents.single.nameEn, 'Cached Church');
        expect(featureEvents.single.bannerEn, 'V1');
        expect(repo.servingSeed.value, isFalse);
        expect(container.read(errorReportingSwitchProvider), isFalse);
        expect(container.read(featuresLiveProvider), isTrue);

        // Identical live snapshot marks seeded, refreshes savedAt, and avoids redundant emission.
        clock = clock.add(const Duration(minutes: 10));
        db.docStream('settings/church').add(_FakeDocSnap(
              exists: true,
              rawData: const {'nameAr': 'كنيسة مخبأة', 'nameEn': 'Cached Church'},
            ));
        db.docStream('settings/features').add(_FakeDocSnap(
              exists: true,
              rawData: const {'errorReporting': false, 'bannerEnabled': true, 'bannerEn': 'V1'},
            ));
        async.flushMicrotasks();

        expect(settingsEvents, hasLength(1));
        expect(featureEvents, hasLength(1));
        final refreshedChurch = jsonDecode(store.data[BootstrapDoc.church.storageKey]!) as Map<String, dynamic>;
        expect(refreshedChurch['savedAt'], clock.millisecondsSinceEpoch);

        // Newer server edit reconciles downstream and overwrites localStorage.
        db.docStream('settings/church').add(_FakeDocSnap(
              exists: true,
              rawData: const {'nameAr': 'كنيسة محدثة', 'nameEn': 'Updated Church'},
            ));
        db.docStream('settings/features').add(_FakeDocSnap(
              exists: true,
              rawData: const {'errorReporting': true, 'bannerEnabled': true, 'bannerEn': 'V2'},
            ));
        async.flushMicrotasks();

        expect(settingsEvents, hasLength(2));
        expect(settingsEvents.last.nameEn, 'Updated Church');
        expect(featureEvents, hasLength(2));
        expect(featureEvents.last.bannerEn, 'V2');
        expect(cache.read(BootstrapDoc.church)?['nameEn'], 'Updated Church');
        expect(cache.read(BootstrapDoc.features)?['bannerEn'], 'V2');

        db.dispose();
      });
    });

    test('evicts corrupt cached payload that fails model parsing and falls back to live Firestore', () {
      fakeAsync((async) {
        final db = _FakeBootstrapFirestore();
        final store = _MemoryBootstrapStore();
        final cache = WebBootstrapCache(store: store, now: () => DateTime.utc(2026, 12, 20, 8, 0));

        // Valid JSON envelope, but `phones` is a String instead of List -> throws in ChurchSettings.fromMap.
        cache.write(BootstrapDoc.church, const {'nameEn': 'Broken', 'phones': 'not-a-list'});

        final repo = FirestoreRepository(db, _testSeed(), bootstrapCache: cache);
        final settingsGot = <ChurchSettings>[];
        final sub = repo.settings().listen(settingsGot.add);
        async.flushMicrotasks();

        expect(settingsGot, isEmpty);
        expect(store.data.containsKey(BootstrapDoc.church.storageKey), isFalse);

        db.docStream('settings/church').add(_FakeDocSnap(
              exists: true,
              rawData: const {'nameAr': 'كنيسة', 'nameEn': 'Recovered Live'},
            ));
        async.flushMicrotasks();

        expect(settingsGot.single.nameEn, 'Recovered Live');
        expect(cache.read(BootstrapDoc.church)?['nameEn'], 'Recovered Live');

        sub.cancel();
        db.dispose();
      });
    });

    test('evicts stale cache when live server reports document absent', () {
      fakeAsync((async) {
        final db = _FakeBootstrapFirestore();
        final store = _MemoryBootstrapStore();
        final cache = WebBootstrapCache(store: store, now: () => DateTime.utc(2026, 12, 20, 8, 0));
        cache.write(BootstrapDoc.church, const {'nameEn': 'Stale Church'});

        final repo = FirestoreRepository(db, _testSeed(), bootstrapCache: cache);
        final settingsGot = <ChurchSettings>[];
        final sub = repo.settings().listen(settingsGot.add);
        async.flushMicrotasks();
        expect(settingsGot.single.nameEn, 'Stale Church');

        db.docStream('settings/church').add(_FakeDocSnap(exists: false, isFromCache: false));
        async.flushMicrotasks();

        expect(store.data.containsKey(BootstrapDoc.church.storageKey), isFalse);
        expect(settingsGot.last.nameEn, 'Seed Church');

        sub.cancel();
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
        final store = _MemoryBootstrapStore();
        final cache = WebBootstrapCache(store: store, now: () => DateTime.utc(2026, 12, 20, 8, 0));
        final repo = FirestoreRepository(db, _testSeed(), bootstrapCache: cache);

        final settingsGot = <ChurchSettings>[];
        final featuresGot = <FeatureSettings>[];
        final sSub = repo.settings().listen(settingsGot.add);
        final fSub = repo.features().listen(featuresGot.add);
        async.flushMicrotasks();

        // Trigger streamWatchdogTimeout (8s) while offline/stalled.
        async.elapse(FirestoreRepository.streamWatchdogTimeout);
        expect(db.cacheGets('settings/church'), 0);
        expect(db.cacheGets('settings/features'), 0);
        expect(settingsGot.single.nameEn, 'Seed Church');
        expect(featuresGot.single.bannerEn, 'Seed Banner');

        // Live server docs arrive later and populate localStorage.
        db.docStream('settings/church').add(_FakeDocSnap(
              exists: true,
              rawData: const {'nameAr': 'كنيسة حية', 'nameEn': 'Live Church'},
            ));
        db.docStream('settings/features').add(_FakeDocSnap(
              exists: true,
              rawData: const {'bannerEnabled': true, 'bannerEn': 'Live Banner'},
            ));
        async.flushMicrotasks();

        expect(settingsGot.last.nameEn, 'Live Church');
        expect(featuresGot.last.bannerEn, 'Live Banner');
        expect(cache.read(BootstrapDoc.church)?['nameEn'], 'Live Church');
        expect(cache.read(BootstrapDoc.features)?['bannerEn'], 'Live Banner');

        sSub.cancel();
        fSub.cancel();
        db.dispose();
      });
    });

    test('SeedGate.check() skips Source.cache on web and probes Source.cache on native', () async {
      final webDb = _FakeBootstrapFirestore();
      final webCache = WebBootstrapCache(store: _MemoryBootstrapStore());
      final webRepo = FirestoreRepository(webDb, _testSeed(), bootstrapCache: webCache);
      await webRepo.newsArchivePage();
      expect(webDb.cacheGets('settings/church'), 0);
      expect(webDb.serverGets('settings/church'), 1);
      webDb.dispose();

      final nativeDb = _FakeBootstrapFirestore();
      final nativeRepo = FirestoreRepository(nativeDb, _testSeed());
      await nativeRepo.newsArchivePage();
      expect(nativeDb.cacheGets('settings/church'), 1);
      expect(nativeDb.serverGets('settings/church'), 1);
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
        expect(db.cacheGets('settings/church'), greaterThanOrEqualTo(1));
        expect(db.cacheGets('settings/features'), greaterThanOrEqualTo(1));

        sSub.cancel();
        fSub.cancel();
        db.dispose();
      });
    });
  });
}

SeedData _testSeed() => SeedData(const {
      'settings': {
        'church': {'nameAr': 'كنيسة البذرة', 'nameEn': 'Seed Church'},
        'features': {'errorReporting': true, 'bannerEnabled': true, 'bannerEn': 'Seed Banner'},
      },
    });

class _MemoryBootstrapStore extends BootstrapCacheStore {
  final Map<String, String> data = {};

  @override
  String? readRaw(String key) => data[key];

  @override
  void writeRaw(String key, String value) => data[key] = value;

  @override
  void removeRaw(String key) => data.remove(key);
}

class _ThrowingBootstrapStore extends BootstrapCacheStore {
  @override
  String? readRaw(String key) => throw StateError('SecurityError');

  @override
  void writeRaw(String key, String value) => throw StateError('QuotaExceededError');

  @override
  void removeRaw(String key) => throw StateError('SecurityError');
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
      db.docStream(path).stream;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    if (options?.source == Source.cache) {
      db._cacheGets[path] = (db._cacheGets[path] ?? 0) + 1;
      return _FakeDocSnap(exists: false, isFromCache: true);
    }
    db._serverGets[path] = (db._serverGets[path] ?? 0) + 1;
    return _FakeDocSnap(exists: false);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeBootstrapFirestore implements FirebaseFirestore {
  final Map<String, StreamController<DocumentSnapshot<Map<String, dynamic>>>> _docStreams = {};
  final Map<String, int> _cacheGets = {};
  final Map<String, int> _serverGets = {};

  int cacheGets(String path) => _cacheGets[path] ?? 0;
  int serverGets(String path) => _serverGets[path] ?? 0;

  StreamController<DocumentSnapshot<Map<String, dynamic>>> docStream(String path) =>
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
