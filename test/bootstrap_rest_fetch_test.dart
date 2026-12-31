import 'dart:async';
import 'dart:convert';

import 'package:church_portal/core/bootstrap_cache.dart';
import 'package:church_portal/core/bootstrap_rest_fetch.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/news_archive_service.dart';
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
      final fromSdk = toBootstrapJsonSafe(normalizeDoc(_sampleSdkDoc(updatedAt)));
      final fromRest = decodeFirestoreRestDocument(_sampleRestPayload());

      expect(fromRest, isNotNull);
      expect(bootstrapJsonEquals(fromSdk, fromRest), isTrue);
      expect(fromRest!['count'], isA<int>());
      expect(fromRest['updatedAt'], '2026-12-19T10:30:15.250Z');
      expect(fromRest['emptyList'], isEmpty);
      expect(fromRest['emptyMap'], isEmpty);
      expect((fromRest['nanVal'], fromRest['infVal'], fromRest['location']), (null, null, null));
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

Map<String, dynamic> _sampleSdkDoc(DateTime updatedAt) => <String, dynamic>{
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

String _sampleRestPayload() => jsonEncode({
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
        'nested': _sampleNestedRestField(),
        'location': {
          'geoPointValue': {'latitude': 31.2653, 'longitude': 30.005},
        },
      },
    });

Map<String, dynamic> _sampleNestedRestField() => {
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
    };

void _registerRaceTests() {
  group('FirestoreRepository cold-miss 1-RTT REST race', () {
    test('cold REST win hydrates contentReady, populates cache, and marks SeedGate seeded', () {
      fakeAsync((async) {
        final h = _RestRaceHarness();
        h.repo.prewarmBootstrap();
        async.flushMicrotasks();
        expect(h.requested, [BootstrapDoc.church, BootstrapDoc.features]);

        final container = h.createContainer();
        async.flushMicrotasks();
        expect(container.read(contentReadyProvider), isFalse);

        h.completeRestWin(DateTime.utc(2026, 12, 19, 10, 30));
        async.flushMicrotasks();

        expect(
          {
            'contentReady': container.read(contentReadyProvider),
            'churchNameEn': h.settingsEvents.single.nameEn,
            'bannerEn': h.featureEvents.single.bannerEn,
            'servingSeed': h.repo.servingSeed.value,
            'cachedChurch': h.cache.read(BootstrapDoc.church)?['nameEn'],
            'cachedFeatures': h.cache.read(BootstrapDoc.features)?['bannerEn'],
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
        unawaited(RepositoryNewsArchiveService(h.repo).newsArchivePage());
        async.flushMicrotasks();
        expect(h.db.serverGets(BootstrapDoc.church), 0);

        h.dispose();
      });
    });

    test('identical snapshot after REST win deduplicates and refreshes savedAt; updated snapshot reconciles', () {
      fakeAsync((async) {
        final updatedAt = DateTime.utc(2026, 12, 19, 10, 30);
        final h = _RestRaceHarness();
        h.repo.prewarmBootstrap();
        h.createContainer();
        h.completeRestWin(updatedAt);
        async.flushMicrotasks();

        // Identical .snapshots() arrival later refreshes savedAt and emits 0 duplicates.
        h.clock = h.clock.add(const Duration(minutes: 10));
        h.emitMatchingLiveSnapshots(updatedAt);
        async.flushMicrotasks();

        expect(
          (
            h.settingsEvents.length,
            h.featureEvents.length,
            h.store.decodeDoc(BootstrapDoc.church)['savedAt'],
            h.store.decodeDoc(BootstrapDoc.features)['savedAt'],
          ),
          (1, 1, h.clock.millisecondsSinceEpoch, h.clock.millisecondsSinceEpoch),
        );

        // Updated .snapshots() reconciles downstream and persists to WebBootstrapCache.
        h.db.emitDoc(
          BootstrapDoc.church,
          _FakeDocSnap(exists: true, rawData: const {'nameAr': 'كنيسة محدثة', 'nameEn': 'Updated Church'}),
        );
        h.db.emitDoc(
          BootstrapDoc.features,
          _FakeDocSnap(exists: true, rawData: const {'bannerEnabled': true, 'bannerEn': 'Updated Banner'}),
        );
        async.flushMicrotasks();

        expect(
          (
            h.settingsEvents.length,
            h.settingsEvents.last.nameEn,
            h.featureEvents.length,
            h.featureEvents.last.bannerEn,
            h.cache.read(BootstrapDoc.church)?['nameEn'],
            h.cache.read(BootstrapDoc.features)?['bannerEn'],
          ),
          (2, 'Updated Church', 2, 'Updated Banner', 'Updated Church', 'Updated Banner'),
        );

        h.dispose();
      });
    });

    test('live snapshot winning first aborts REST and discards late REST payload', () {
      fakeAsync((async) {
        final h = _RestRaceHarness();
        final settingsGot = <ChurchSettings>[];
        final featuresGot = <FeatureSettings>[];
        final sSub = h.repo.settings().listen(settingsGot.add);
        final fSub = h.repo.features().listen(featuresGot.add);
        async.flushMicrotasks();

        h.db.emitDoc(
          BootstrapDoc.church,
          _FakeDocSnap(exists: true, rawData: const {'nameAr': 'حي', 'nameEn': 'Live Winner'}),
        );
        h.db.emitDoc(
          BootstrapDoc.features,
          _FakeDocSnap(exists: true, rawData: const {'bannerEnabled': true, 'bannerEn': 'Live Banner'}),
        );
        async.flushMicrotasks();

        expect(
          (h.aborts[BootstrapDoc.church]?.isAborted, h.aborts[BootstrapDoc.features]?.isAborted, h.abortCallbacks),
          (true, true, 2),
        );

        h.restChurch.complete(const {'nameAr': 'قديم', 'nameEn': 'Stale REST'});
        h.restFeatures.complete(const {'bannerEnabled': true, 'bannerEn': 'Stale Banner'});
        async.flushMicrotasks();

        expect(
          (
            settingsGot.single.nameEn,
            featuresGot.single.bannerEn,
            h.cache.read(BootstrapDoc.church)?['nameEn'],
            h.cache.read(BootstrapDoc.features)?['bannerEn'],
          ),
          ('Live Winner', 'Live Banner', 'Live Winner', 'Live Banner'),
        );

        sSub.cancel();
        fSub.cancel();
        h.dispose();
      });
    });

    test('early cancellation aborts in-flight REST and ignores late result', () {
      fakeAsync((async) {
        final h = _RestRaceHarness();
        final settingsGot = <ChurchSettings>[];
        final featuresGot = <FeatureSettings>[];
        final sSub = h.repo.settings().listen(settingsGot.add);
        final fSub = h.repo.features().listen(featuresGot.add);
        async.flushMicrotasks();

        sSub.cancel();
        fSub.cancel();
        async.flushMicrotasks();

        expect((h.aborts[BootstrapDoc.church]?.isAborted, h.aborts[BootstrapDoc.features]?.isAborted), (true, true));

        h.restChurch.complete(const {'nameAr': 'متأخر', 'nameEn': 'Late Church'});
        h.restFeatures.complete(const {'bannerEn': 'Late Banner'});
        async.flushMicrotasks();

        expect(
          (
            settingsGot.isEmpty,
            featuresGot.isEmpty,
            h.store.hasDoc(BootstrapDoc.church),
            h.store.hasDoc(BootstrapDoc.features),
          ),
          (true, true, false, false),
        );

        h.dispose();
      });
    });

    test('warm cache hit issues zero REST calls', () {
      fakeAsync((async) {
        final cache = WebBootstrapCache(store: _FakeBootstrapStore(), now: () => DateTime.utc(2026, 12, 20, 8, 0))
          ..write(BootstrapDoc.church, const {'nameEn': 'Warm Church'})
          ..write(BootstrapDoc.features, const {'bannerEn': 'Warm Banner'});
        expect(_countRestCalls(async, bootstrapCache: cache), 0);
      });
    });

    test('offline mode issues zero REST calls', () {
      fakeAsync((async) {
        final cache = WebBootstrapCache(store: _FakeBootstrapStore(), now: () => DateTime.utc(2026, 12, 20, 8, 0));
        expect(_countRestCalls(async, bootstrapCache: cache, isOffline: () => true), 0);
      });
    });

    test('native mode (bootstrapCache: null) issues zero REST calls', () {
      fakeAsync((async) {
        expect(_countRestCalls(async), 0);
      });
    });

    test('silently absorbs REST network errors and malformed payloads while live snapshots recover', () {
      fakeAsync((async) {
        final db = _FakeFirestore();
        final store = _FakeBootstrapStore();
        final cache = WebBootstrapCache(store: store, now: () => DateTime.utc(2026, 12, 20, 8, 0));
        final repo = FirestoreRepository(
          db,
          _testSeed(),
          bootstrapCache: cache,
          bootstrapRestFetch: (doc, {abort}) async {
            if (doc == BootstrapDoc.features) throw StateError('network down');
            return const {'nameEn': 'Bad', 'phones': 'not-a-list'};
          },
        );

        final sGot = <ChurchSettings>[];
        final fGot = <FeatureSettings>[];
        final errors = <Object>[];
        final sSub = repo.settings().listen(sGot.add, onError: errors.add);
        final fSub = repo.features().listen(fGot.add, onError: errors.add);
        async.flushMicrotasks();

        expect((errors.isEmpty, sGot.isEmpty, fGot.isEmpty, repo.servingSeed.value), (true, true, true, false));
        expect((store.hasDoc(BootstrapDoc.church), store.hasDoc(BootstrapDoc.features)), (false, false));

        db.emitDoc(
          BootstrapDoc.church,
          _FakeDocSnap(exists: true, rawData: const {'nameAr': 'سليم', 'nameEn': 'Recovered Church'}),
        );
        db.emitDoc(
          BootstrapDoc.features,
          _FakeDocSnap(exists: true, rawData: const {'bannerEnabled': true, 'bannerEn': 'Recovered Banner'}),
        );
        async.flushMicrotasks();

        expect((errors.isEmpty, sGot.single.nameEn, fGot.single.bannerEn), (true, 'Recovered Church', 'Recovered Banner'));
        sSub.cancel();
        fSub.cancel();
        db.dispose();
      });
    });

    test('404/timeout null leaves watchWithFallback authoritative at streamWatchdogTimeout', () {
      fakeAsync((async) {
        final db = _FakeFirestore();
        final cache = WebBootstrapCache(store: _FakeBootstrapStore(), now: () => DateTime.utc(2026, 12, 20, 8, 0));
        final repo = FirestoreRepository(
          db,
          _testSeed(),
          bootstrapCache: cache,
          bootstrapRestFetch: (doc, {abort}) async => null,
        );

        final sGot = <ChurchSettings>[];
        final fGot = <FeatureSettings>[];
        final errors = <Object>[];
        final sSub = repo.settings().listen(sGot.add, onError: errors.add);
        final fSub = repo.features().listen(fGot.add, onError: errors.add);
        async.flushMicrotasks();

        expect((errors.isEmpty, sGot.isEmpty, fGot.isEmpty), (true, true, true));

        async.elapse(FirestoreRepository.streamWatchdogTimeout);
        expect((errors.isEmpty, sGot.single.nameEn, fGot.single.bannerEn), (true, 'Seed Church', 'Seed Banner'));

        sSub.cancel();
        fSub.cancel();
        db.dispose();
      });
    });

    test('cache-only snapshot arriving first does not abort REST race for church or features', () {
      fakeAsync((async) {
        final db = _FakeFirestore();
        final store = _FakeBootstrapStore();
        final cache = WebBootstrapCache(store: store, now: () => DateTime.utc(2026, 12, 20, 8, 0));
        final churchRest = Completer<Map<String, dynamic>?>();
        final featuresRest = Completer<Map<String, dynamic>?>();
        var abortedChurch = false;
        var abortedFeatures = false;

        final repo = FirestoreRepository(
          db,
          _testSeed(),
          bootstrapCache: cache,
          bootstrapRestFetch: (doc, {abort}) {
            if (doc == BootstrapDoc.church) {
              abort?.attach(() => abortedChurch = true);
              return churchRest.future;
            }
            abort?.attach(() => abortedFeatures = true);
            return featuresRest.future;
          },
        );

        final sGot = <ChurchSettings>[];
        final fGot = <FeatureSettings>[];
        final sSub = repo.settings().listen(sGot.add);
        final fSub = repo.features().listen(fGot.add);
        async.flushMicrotasks();

        // Provisional cache-only snapshots (e.g. cold IndexedDB miss) must not abort REST.
        db.emitDoc(BootstrapDoc.church, _FakeDocSnap(exists: false, isFromCache: true));
        db.emitDoc(BootstrapDoc.features, _FakeDocSnap(exists: false, isFromCache: true));
        async.flushMicrotasks();

        expect((abortedChurch, abortedFeatures), (false, false));

        churchRest.complete(const {'nameAr': 'مجمع REST', 'nameEn': 'REST After Cache Miss'});
        featuresRest.complete(const {'bannerEnabled': true, 'bannerEn': 'REST Banner'});
        async.flushMicrotasks();

        expect((sGot.single.nameEn, fGot.single.bannerEn), ('REST After Cache Miss', 'REST Banner'));
        sSub.cancel();
        fSub.cancel();
        db.dispose();
      });
    });
  });
}

int _countRestCalls(
  FakeAsync async, {
  WebBootstrapCache? bootstrapCache,
  bool Function()? isOffline,
}) {
  final db = _FakeFirestore();
  var calls = 0;
  final repo = FirestoreRepository(
    db,
    _testSeed(),
    isOffline: isOffline,
    bootstrapCache: bootstrapCache,
    bootstrapRestFetch: (doc, {abort}) async {
      calls++;
      return null;
    },
  );
  final sSub = repo.settings().listen((_) {});
  final fSub = repo.features().listen((_) {});
  async.flushMicrotasks();
  sSub.cancel();
  fSub.cancel();
  db.dispose();
  return calls;
}

class _RestRaceHarness {
  final _FakeFirestore db = _FakeFirestore();
  final _FakeBootstrapStore store = _FakeBootstrapStore();
  DateTime clock = DateTime.utc(2026, 12, 20, 8, 0);
  late final WebBootstrapCache cache = WebBootstrapCache(store: store, now: () => clock);

  final Completer<Map<String, dynamic>?> restChurch = Completer<Map<String, dynamic>?>();
  final Completer<Map<String, dynamic>?> restFeatures = Completer<Map<String, dynamic>?>();
  final List<BootstrapDoc> requested = [];
  final Map<BootstrapDoc, BootstrapRestAbort> aborts = {};
  int abortCallbacks = 0;

  final List<ChurchSettings> settingsEvents = [];
  final List<FeatureSettings> featureEvents = [];
  ProviderContainer? _container;

  late final FirestoreRepository repo = FirestoreRepository(
    db,
    _testSeed(),
    bootstrapCache: cache,
    bootstrapRestFetch: (doc, {abort}) {
      requested.add(doc);
      if (abort != null) {
        aborts[doc] = abort;
        abort.attach(() => abortCallbacks++);
      }
      return doc == BootstrapDoc.church ? restChurch.future : restFeatures.future;
    },
  );

  ProviderContainer createContainer() {
    final container = ProviderContainer(overrides: [repositoryProvider.overrideWithValue(repo)]);
    _container = container;
    container.listen(settingsProvider, (_, next) {
      if (next.hasValue) settingsEvents.add(next.value!);
    });
    container.listen(featuresStreamProvider, (_, next) {
      if (next.hasValue) featureEvents.add(next.value!);
    });
    container.listen(contentReadyProvider, (_, _) {});
    return container;
  }

  void completeRestWin(DateTime updatedAt) {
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
  }

  void emitMatchingLiveSnapshots(DateTime updatedAt) {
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
        rawData: const {'errorReporting': false, 'bannerEnabled': true, 'bannerEn': 'REST Banner'},
      ),
    );
  }

  void dispose() {
    _container?.dispose();
    db.dispose();
  }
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
  Query<Map<String, dynamic>> limit(int limit) => this;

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
