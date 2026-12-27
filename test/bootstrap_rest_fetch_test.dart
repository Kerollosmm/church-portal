import 'dart:async';
import 'dart:convert';

import 'package:church_portal/core/bootstrap_cache.dart';
import 'package:church_portal/core/bootstrap_rest_fetch.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/firebase_options.dart';
import 'package:church_portal/state/providers.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// ignore_for_file: subtype_of_sealed_class

void main() {
  _registerDecoderAndUrlTests();
  _registerRaceTests();
}

void _registerDecoderAndUrlTests() {
  group('bootstrapRestUrl & BootstrapRestAbort', () {
    test('builds public settings URLs strictly for church and features', () {
      final pid = DefaultFirebaseOptions.web.projectId;
      expect(
        bootstrapRestUrl(BootstrapDoc.church),
        'https://firestore.googleapis.com/v1/projects/$pid/databases/(default)/documents/settings/church',
      );
      expect(
        bootstrapRestUrl(BootstrapDoc.features),
        'https://firestore.googleapis.com/v1/projects/$pid/databases/(default)/documents/settings/features',
      );
      expect(
        bootstrapRestUrl(BootstrapDoc.church, projectId: 'custom-proj'),
        'https://firestore.googleapis.com/v1/projects/custom-proj/databases/(default)/documents/settings/church',
      );
    });

    test('BootstrapRestAbort is idempotent and invokes late-attached callbacks immediately', () {
      var calls = 0;
      final abort = BootstrapRestAbort();
      abort.attach(() => calls++);
      expect(abort.isAborted, isFalse);
      abort.abort();
      abort.abort();
      expect((abort.isAborted, calls), (true, 1));

      var lateCalls = 0;
      abort.attach(() => lateCalls++);
      expect(lateCalls, 1);

      // Throwing callback is safely isolated.
      final throwingAbort = BootstrapRestAbort()..attach(() => throw StateError('boom'));
      expect(throwingAbort.abort, returnsNormally);
    });
  });

  group('Firestore REST v1 decoder', () {
    test('round-trips identically to toBootstrapJsonSafe(normalizeDoc(...)) across all value types', () {
      final updatedAt = DateTime.utc(2026, 12, 19, 10, 30, 15, 250);
      final sdkData = <String, dynamic>{
        'nameAr': 'كنيسة القديسين',
        'nameEn': 'Saints Church',
        'enabled': true,
        'disabled': false,
        'count': 42,
        'negative': -7,
        'lat': 31.2653,
        'nanVal': double.nan,
        'infVal': double.infinity,
        'updatedAt': Timestamp.fromDate(updatedAt),
        'nullable': null,
        'emptyList': <dynamic>[],
        'emptyMap': <String, dynamic>{},
        'phones': [
          {'labelAr': 'المكتب', 'number': '0123456789', 'isMobile': true, 'order': 1},
        ],
        'nested': {
          'sections': {'schedule': true, 'alerts': false},
          'tags': ['a', 2, null],
        },
        'location': const GeoPoint(31.2653, 30.005),
      };

      final restPayload = jsonEncode({
        'name': 'projects/asafra-church-portal/databases/(default)/documents/settings/church',
        'fields': {
          'nameAr': {'stringValue': 'كنيسة القديسين'},
          'nameEn': {'stringValue': 'Saints Church'},
          'enabled': {'booleanValue': true},
          'disabled': {'booleanValue': false},
          'count': {'integerValue': '42'},
          'negative': {'integerValue': '-7'},
          'lat': {'doubleValue': 31.2653},
          'nanVal': {'doubleValue': 'NaN'},
          'infVal': {'doubleValue': 'Infinity'},
          'updatedAt': {'timestampValue': '2026-12-19T12:30:15.250+02:00'},
          'nullable': {'nullValue': null},
          'emptyList': {'arrayValue': {}},
          'emptyMap': {'mapValue': {}},
          'phones': {
            'arrayValue': {
              'values': [
                {
                  'mapValue': {
                    'fields': {
                      'labelAr': {'stringValue': 'المكتب'},
                      'number': {'stringValue': '0123456789'},
                      'isMobile': {'booleanValue': true},
                      'order': {'integerValue': '1'},
                    },
                  },
                },
              ],
            },
          },
          'nested': {
            'mapValue': {
              'fields': {
                'sections': {
                  'mapValue': {
                    'fields': {
                      'schedule': {'booleanValue': true},
                      'alerts': {'booleanValue': false},
                    },
                  },
                },
                'tags': {
                  'arrayValue': {
                    'values': [
                      {'stringValue': 'a'},
                      {'integerValue': '2'},
                      {'nullValue': null},
                    ],
                  },
                },
              },
            },
          },
          'location': {
            'geoPointValue': {'latitude': 31.2653, 'longitude': 30.005},
          },
        },
      });

      final fromSdk = toBootstrapJsonSafe(normalizeDoc(sdkData));
      final fromRest = decodeFirestoreRestDocument(restPayload);

      expect(fromRest, isNotNull);
      expect(bootstrapJsonEquals(fromSdk, fromRest), isTrue);
      expect(fromRest!['count'], isA<int>());
      expect(fromRest['updatedAt'], '2026-12-19T10:30:15.250Z');
      expect(fromRest['emptyList'], isEmpty);
      expect(fromRest['emptyMap'], isEmpty);
      expect(fromRest['nanVal'], isNull);
      expect(fromRest['infVal'], isNull);
      expect(fromRest['location'], isNull);
    });

    test('decodes referenceValue to null matching toBootstrapJsonSafe and handles empty docs', () {
      final refDoc = decodeFirestoreRestDocument(jsonEncode({
        'name': 'projects/p/databases/(default)/documents/settings/church',
        'fields': {
          'ref': {'referenceValue': 'projects/p/databases/(default)/documents/other/1'},
        },
      }));
      expect(refDoc, {'ref': null});

      final emptyDoc = decodeFirestoreRestDocument(jsonEncode({
        'name': 'projects/p/databases/(default)/documents/settings/church',
      }));
      expect(emptyDoc, <String, dynamic>{});
    });

    test('returns null for malformed JSON, non-object JSON, error envelopes, and invalid fields', () {
      expect(decodeFirestoreRestDocument('{not json'), isNull);
      expect(decodeFirestoreRestDocument('[]'), isNull);
      expect(decodeFirestoreRestDocument('"text"'), isNull);
      expect(decodeFirestoreRestDocument('{}'), isNull);
      expect(
        decodeFirestoreRestDocument(jsonEncode({
          'error': {'code': 404, 'message': 'Document not found', 'status': 'NOT_FOUND'},
        })),
        isNull,
      );
      expect(
        decodeFirestoreRestDocument(jsonEncode({
          'name': 'projects/p/databases/(default)/documents/settings/church',
          'fields': 'not-a-map',
        })),
        isNull,
      );
    });
  });
}

void _registerRaceTests() {
  group('FirestoreRepository cold-miss 1-RTT REST race', () {
    test('cold REST win hydrates contentReady, marks SeedGate seeded, deduplicates identical snapshot, and reconciles edits', () {
      fakeAsync((async) {
        final db = _FakeFirestore();
        final store = _FakeBootstrapStore();
        var clock = DateTime.utc(2026, 12, 20, 8, 0);
        final cache = WebBootstrapCache(store: store, now: () => clock);

        final updatedAt = DateTime.utc(2026, 12, 19, 10, 30);
        final restChurch = Completer<Map<String, dynamic>?>();
        final restFeatures = Completer<Map<String, dynamic>?>();
        final requested = <BootstrapDoc>[];

        final repo = FirestoreRepository(
          db,
          _testSeed(),
          bootstrapCache: cache,
          bootstrapRestFetch: (doc, {abort}) {
            requested.add(doc);
            return doc == BootstrapDoc.church ? restChurch.future : restFeatures.future;
          },
        );
        repo.prewarmBootstrap();
        async.flushMicrotasks();

        expect(requested, [BootstrapDoc.church, BootstrapDoc.features]);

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

        expect(container.read(contentReadyProvider), isFalse);

        // REST wins before .snapshots() resolves.
        restChurch.complete(decodeFirestoreRestDocument(jsonEncode({
          'name': 'projects/p/databases/(default)/documents/settings/church',
          'fields': {
            'nameAr': {'stringValue': 'كنيسة سريعة'},
            'nameEn': {'stringValue': 'REST Church'},
            'phones': {
              'arrayValue': {
                'values': [
                  {
                    'mapValue': {
                      'fields': {
                        'labelAr': {'stringValue': 'المكتب'},
                        'number': {'stringValue': '0123456789'},
                        'isMobile': {'booleanValue': true},
                      },
                    },
                  },
                ],
              },
            },
            'updatedAt': {'timestampValue': updatedAt.toIso8601String()},
          },
        })));
        restFeatures.complete(decodeFirestoreRestDocument(jsonEncode({
          'name': 'projects/p/databases/(default)/documents/settings/features',
          'fields': {
            'errorReporting': {'booleanValue': false},
            'bannerEnabled': {'booleanValue': true},
            'bannerEn': {'stringValue': 'REST Banner'},
          },
        })));
        async.flushMicrotasks();

        expect(
          {
            'contentReady': container.read(contentReadyProvider),
            'churchNameEn': settingsEvents.single.nameEn,
            'bannerEn': featureEvents.single.bannerEn,
            'servingSeed': repo.servingSeed.value,
            'cachedChurch': cache.read(BootstrapDoc.church)?['nameEn'],
            'cachedFeatures': cache.read(BootstrapDoc.features)?['bannerEn'],
          },
          const {
            'contentReady': true,
            'churchNameEn': 'REST Church',
            'bannerEn': 'REST Banner',
            'servingSeed': false,
            'cachedChurch': 'REST Church',
            'cachedFeatures': 'REST Banner',
          },
        );

        // SeedGate.isSeeded is true: newsArchivePage() does not issue a server get for settings/church.
        unawaited(repo.newsArchivePage());
        async.flushMicrotasks();
        expect(db.serverGets(BootstrapDoc.church), 0);

        // Identical .snapshots() arrival later refreshes savedAt and emits 0 duplicates.
        clock = clock.add(const Duration(minutes: 10));
        db.emitDoc(
          BootstrapDoc.church,
          _FakeDocSnap(
            exists: true,
            rawData: {
              'nameAr': 'كنيسة سريعة',
              'nameEn': 'REST Church',
              'phones': [
                {'labelAr': 'المكتب', 'number': '0123456789', 'isMobile': true},
              ],
              'updatedAt': Timestamp.fromDate(updatedAt),
            },
          ),
        );
        db.emitDoc(
          BootstrapDoc.features,
          _FakeDocSnap(
            exists: true,
            rawData: const {
              'errorReporting': false,
              'bannerEnabled': true,
              'bannerEn': 'REST Banner',
            },
          ),
        );
        async.flushMicrotasks();

        expect(
          (
            settingsEvents.length,
            featureEvents.length,
            store.decodeDoc(BootstrapDoc.church)['savedAt'],
            store.decodeDoc(BootstrapDoc.features)['savedAt'],
          ),
          (1, 1, clock.millisecondsSinceEpoch, clock.millisecondsSinceEpoch),
        );

        // Updated .snapshots() reconciles downstream and persists to WebBootstrapCache.
        db.emitDoc(
          BootstrapDoc.church,
          _FakeDocSnap(exists: true, rawData: const {'nameAr': 'كنيسة محدثة', 'nameEn': 'Updated Church'}),
        );
        db.emitDoc(
          BootstrapDoc.features,
          _FakeDocSnap(exists: true, rawData: const {'bannerEnabled': true, 'bannerEn': 'Updated Banner'}),
        );
        async.flushMicrotasks();

        expect(
          (
            settingsEvents.length,
            settingsEvents.last.nameEn,
            featureEvents.length,
            featureEvents.last.bannerEn,
            cache.read(BootstrapDoc.church)?['nameEn'],
            cache.read(BootstrapDoc.features)?['bannerEn'],
          ),
          (2, 'Updated Church', 2, 'Updated Banner', 'Updated Church', 'Updated Banner'),
        );

        db.dispose();
      });
    });

    test('live snapshot winning first aborts REST and discards late REST payload', () {
      fakeAsync((async) {
        final db = _FakeFirestore();
        final store = _FakeBootstrapStore();
        final cache = WebBootstrapCache(store: store, now: () => DateTime.utc(2026, 12, 20, 8, 0));

        final restChurch = Completer<Map<String, dynamic>?>();
        final restFeatures = Completer<Map<String, dynamic>?>();
        final aborts = <BootstrapDoc, BootstrapRestAbort>{};
        var abortCallbacks = 0;

        final repo = FirestoreRepository(
          db,
          _testSeed(),
          bootstrapCache: cache,
          bootstrapRestFetch: (doc, {abort}) {
            if (abort != null) {
              aborts[doc] = abort;
              abort.attach(() => abortCallbacks++);
            }
            return doc == BootstrapDoc.church ? restChurch.future : restFeatures.future;
          },
        );

        final settingsGot = <ChurchSettings>[];
        final featuresGot = <FeatureSettings>[];
        final sSub = repo.settings().listen(settingsGot.add);
        final fSub = repo.features().listen(featuresGot.add);
        async.flushMicrotasks();

        // Live snapshots arrive first.
        db.emitDoc(
          BootstrapDoc.church,
          _FakeDocSnap(exists: true, rawData: const {'nameAr': 'حي', 'nameEn': 'Live Winner'}),
        );
        db.emitDoc(
          BootstrapDoc.features,
          _FakeDocSnap(exists: true, rawData: const {'bannerEnabled': true, 'bannerEn': 'Live Banner'}),
        );
        async.flushMicrotasks();

        expect(
          (aborts[BootstrapDoc.church]?.isAborted, aborts[BootstrapDoc.features]?.isAborted, abortCallbacks),
          (true, true, 2),
        );

        // Late REST responses must be discarded without emitting or overwriting cache.
        restChurch.complete(const {'nameAr': 'قديم', 'nameEn': 'Stale REST'});
        restFeatures.complete(const {'bannerEnabled': true, 'bannerEn': 'Stale Banner'});
        async.flushMicrotasks();

        expect(
          (
            settingsGot.single.nameEn,
            featuresGot.single.bannerEn,
            cache.read(BootstrapDoc.church)?['nameEn'],
            cache.read(BootstrapDoc.features)?['bannerEn'],
          ),
          ('Live Winner', 'Live Banner', 'Live Winner', 'Live Banner'),
        );

        sSub.cancel();
        fSub.cancel();
        db.dispose();
      });
    });

    test('early cancellation aborts in-flight REST and ignores late result', () {
      fakeAsync((async) {
        final db = _FakeFirestore();
        final store = _FakeBootstrapStore();
        final cache = WebBootstrapCache(store: store, now: () => DateTime.utc(2026, 12, 20, 8, 0));

        final restChurch = Completer<Map<String, dynamic>?>();
        final restFeatures = Completer<Map<String, dynamic>?>();
        final aborts = <BootstrapDoc, BootstrapRestAbort>{};

        final repo = FirestoreRepository(
          db,
          _testSeed(),
          bootstrapCache: cache,
          bootstrapRestFetch: (doc, {abort}) {
            if (abort != null) aborts[doc] = abort;
            return doc == BootstrapDoc.church ? restChurch.future : restFeatures.future;
          },
        );

        final settingsGot = <ChurchSettings>[];
        final featuresGot = <FeatureSettings>[];
        final sSub = repo.settings().listen(settingsGot.add);
        final fSub = repo.features().listen(featuresGot.add);
        async.flushMicrotasks();

        sSub.cancel();
        fSub.cancel();
        async.flushMicrotasks();

        expect((aborts[BootstrapDoc.church]?.isAborted, aborts[BootstrapDoc.features]?.isAborted), (true, true));

        restChurch.complete(const {'nameAr': 'متأخر', 'nameEn': 'Late Church'});
        restFeatures.complete(const {'bannerEn': 'Late Banner'});
        async.flushMicrotasks();

        expect((settingsGot.isEmpty, featuresGot.isEmpty, store.hasDoc(BootstrapDoc.church), store.hasDoc(BootstrapDoc.features)), (
          true,
          true,
          false,
          false,
        ));

        db.dispose();
      });
    });

    test('warm cache hit, offline mode, and native mode issue zero REST calls', () {
      fakeAsync((async) {
        final clock = DateTime.utc(2026, 12, 20, 8, 0);

        // 1. Warm cache hit.
        final warmDb = _FakeFirestore();
        final warmCache = WebBootstrapCache(store: _FakeBootstrapStore(), now: () => clock)
          ..write(BootstrapDoc.church, const {'nameEn': 'Warm Church'})
          ..write(BootstrapDoc.features, const {'bannerEn': 'Warm Banner'});
        var warmCalls = 0;
        final warmRepo = FirestoreRepository(
          warmDb,
          _testSeed(),
          bootstrapCache: warmCache,
          bootstrapRestFetch: (doc, {abort}) async {
            warmCalls++;
            return null;
          },
        );
        final s1 = warmRepo.settings().listen((_) {});
        final f1 = warmRepo.features().listen((_) {});
        async.flushMicrotasks();
        expect(warmCalls, 0);
        s1.cancel();
        f1.cancel();
        warmDb.dispose();

        // 2. Offline mode.
        final offlineDb = _FakeFirestore();
        final offlineCache = WebBootstrapCache(store: _FakeBootstrapStore(), now: () => clock);
        var offlineCalls = 0;
        final offlineRepo = FirestoreRepository(
          offlineDb,
          _testSeed(),
          isOffline: () => true,
          bootstrapCache: offlineCache,
          bootstrapRestFetch: (doc, {abort}) async {
            offlineCalls++;
            return null;
          },
        );
        final s2 = offlineRepo.settings().listen((_) {});
        final f2 = offlineRepo.features().listen((_) {});
        async.flushMicrotasks();
        expect(offlineCalls, 0);
        s2.cancel();
        f2.cancel();
        offlineDb.dispose();

        // 3. Native mode (bootstrapCache: null).
        final nativeDb = _FakeFirestore();
        var nativeCalls = 0;
        final nativeRepo = FirestoreRepository(
          nativeDb,
          _testSeed(),
          bootstrapRestFetch: (doc, {abort}) async {
            nativeCalls++;
            return null;
          },
        );
        final s3 = nativeRepo.settings().listen((_) {});
        final f3 = nativeRepo.features().listen((_) {});
        async.flushMicrotasks();
        expect(nativeCalls, 0);
        s3.cancel();
        f3.cancel();
        nativeDb.dispose();
      });
    });

    test('silently absorbs REST network errors, 404/timeout nulls, and malformed payloads without stream errors', () {
      fakeAsync((async) {
        // A. Malformed model payload on church + network error on features -> absorbed; live snapshots win cleanly.
        final db1 = _FakeFirestore();
        final store1 = _FakeBootstrapStore();
        final cache1 = WebBootstrapCache(store: store1, now: () => DateTime.utc(2026, 12, 20, 8, 0));
        final repo1 = FirestoreRepository(
          db1,
          _testSeed(),
          bootstrapCache: cache1,
          bootstrapRestFetch: (doc, {abort}) async {
            if (doc == BootstrapDoc.features) throw StateError('network down');
            return const {'nameEn': 'Bad', 'phones': 'not-a-list'};
          },
        );

        final s1Got = <ChurchSettings>[];
        final f1Got = <FeatureSettings>[];
        final errors1 = <Object>[];
        final s1Sub = repo1.settings().listen(s1Got.add, onError: errors1.add);
        final f1Sub = repo1.features().listen(f1Got.add, onError: errors1.add);
        async.flushMicrotasks();

        expect((errors1.isEmpty, s1Got.isEmpty, f1Got.isEmpty, repo1.servingSeed.value), (true, true, true, false));
        expect((store1.hasDoc(BootstrapDoc.church), store1.hasDoc(BootstrapDoc.features)), (false, false));

        db1.emitDoc(
          BootstrapDoc.church,
          _FakeDocSnap(exists: true, rawData: const {'nameAr': 'سليم', 'nameEn': 'Recovered Church'}),
        );
        db1.emitDoc(
          BootstrapDoc.features,
          _FakeDocSnap(exists: true, rawData: const {'bannerEnabled': true, 'bannerEn': 'Recovered Banner'}),
        );
        async.flushMicrotasks();

        expect((errors1.isEmpty, s1Got.single.nameEn, f1Got.single.bannerEn), (
          true,
          'Recovered Church',
          'Recovered Banner',
        ));
        s1Sub.cancel();
        f1Sub.cancel();
        db1.dispose();

        // B. 404 / timeout (returns null) -> watchWithFallback remains authoritative at streamWatchdogTimeout.
        final db2 = _FakeFirestore();
        final cache2 = WebBootstrapCache(store: _FakeBootstrapStore(), now: () => DateTime.utc(2026, 12, 20, 8, 0));
        final repo2 = FirestoreRepository(
          db2,
          _testSeed(),
          bootstrapCache: cache2,
          bootstrapRestFetch: (doc, {abort}) async => null,
        );

        final s2Got = <ChurchSettings>[];
        final f2Got = <FeatureSettings>[];
        final errors2 = <Object>[];
        final s2Sub = repo2.settings().listen(s2Got.add, onError: errors2.add);
        final f2Sub = repo2.features().listen(f2Got.add, onError: errors2.add);
        async.flushMicrotasks();

        expect((errors2.isEmpty, s2Got.isEmpty, f2Got.isEmpty), (true, true, true));

        async.elapse(FirestoreRepository.streamWatchdogTimeout);
        expect((errors2.isEmpty, s2Got.single.nameEn, f2Got.single.bannerEn), (true, 'Seed Church', 'Seed Banner'));

        s2Sub.cancel();
        f2Sub.cancel();
        db2.dispose();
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

String _firestorePath(BootstrapDoc doc) => 'settings/${doc.name}';

class _FakeBootstrapStore extends BootstrapCacheStore {
  final Map<String, String> data = {};

  bool hasDoc(BootstrapDoc doc) => data.containsKey(doc.storageKey);

  Map<String, dynamic> decodeDoc(BootstrapDoc doc) =>
      jsonDecode(data[doc.storageKey]!) as Map<String, dynamic>;

  @override
  String? readRaw(String key) => data[key];

  @override
  void writeRaw(String key, String value) => data[key] = value;

  @override
  void removeRaw(String key) => data.remove(key);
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
  final _FakeFirestore db;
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
      return _FakeDocSnap(exists: false, isFromCache: true);
    }
    db._serverGets[path] = (db._serverGets[path] ?? 0) + 1;
    return _FakeDocSnap(exists: false);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeQuery implements Query<Map<String, dynamic>> {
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
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async => _FakeQuerySnap();

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeCollectionRef extends _FakeQuery implements CollectionReference<Map<String, dynamic>> {}

class _FakeQuerySnap implements QuerySnapshot<Map<String, dynamic>> {
  @override
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get docs => const [];
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeFirestore implements FirebaseFirestore {
  final Map<String, StreamController<DocumentSnapshot<Map<String, dynamic>>>> _docStreams = {};
  final Map<String, int> _serverGets = {};

  int serverGets(BootstrapDoc doc) => _serverGets[_firestorePath(doc)] ?? 0;

  void emitDoc(BootstrapDoc doc, _FakeDocSnap snap) => _streamForPath(_firestorePath(doc)).add(snap);

  StreamController<DocumentSnapshot<Map<String, dynamic>>> _streamForPath(String path) =>
      _docStreams.putIfAbsent(path, () => StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast());

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => _FakeDocRef(path, this);

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) => _FakeCollectionRef();

  void dispose() {
    for (final c in _docStreams.values) {
      c.close();
    }
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}
