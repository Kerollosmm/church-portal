import 'dart:async';
import 'dart:convert';

import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/readings_store.dart';
import 'package:church_portal/data/synaxarium_source.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:church_portal/state/readings_providers.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<List<String>> _cachedReadingDates() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs
      .getKeys()
      .where((k) => k.startsWith(ReadingsStore.prefix))
      .map((k) => k.substring(ReadingsStore.prefix.length))
      .toList()
    ..sort();
}

class _TrackingClient extends http.BaseClient {
  final Future<http.Response> Function(http.Request) _handler;
  int closeCalls = 0;

  _TrackingClient(this._handler);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final req = http.Request(request.method, request.url)..headers.addAll(request.headers);
    final res = await _handler(req);
    return http.StreamedResponse(
      Stream.value(res.bodyBytes),
      res.statusCode,
      headers: res.headers,
      request: request,
    );
  }

  @override
  void close() {
    closeCalls++;
    super.close();
  }
}

class _SpyReadingsStore extends ReadingsStore {
  final bool shouldThrow;
  int closeCalls = 0;

  _SpyReadingsStore({this.shouldThrow = false, super.client});

  @override
  Future<void> prefetchUpcomingDays({
    DateTime? todayCairo,
    int days = 11,
    int startOffset = -1,
    int maxConcurrency = ReadingsStore.defaultPrefetchConcurrency,
  }) async {
    if (shouldThrow) {
      throw StateError('simulated prefetch failure');
    }
  }

  @override
  void close() {
    closeCalls++;
    super.close();
  }
}

class _BlockingPruneReadingsStore extends ReadingsStore {
  final Completer<void> pruneStarted = Completer<void>();
  final Completer<void> pruneGate = Completer<void>();
  int pruneCalls = 0;

  _BlockingPruneReadingsStore({super.baseUrl, super.client, super.cacheWriter});

  @override
  Future<int> pruneOldReadings(String yesterdayIso) async {
    pruneCalls++;
    if (!pruneStarted.isCompleted) pruneStarted.complete();
    await pruneGate.future;
    return super.pruneOldReadings(yesterdayIso);
  }
}

/// Simulates legacy `SharedPreferences.setString`, which caches the value in
/// memory before the platform write returns `false` without throwing.
class _FailingSetStringPrefs implements SharedPreferences {
  final SharedPreferences _inner;
  bool Function(String key) shouldFailKey;

  _FailingSetStringPrefs(this._inner, {required this.shouldFailKey});

  @override
  Future<bool> setString(String key, String value) async {
    await _inner.setString(key, value);
    return !shouldFailKey(key);
  }

  @override
  Object? get(String key) => _inner.get(key);
  @override
  String? getString(String key) => _inner.getString(key);
  @override
  Set<String> getKeys() => _inner.getKeys();
  @override
  bool containsKey(String key) => _inner.containsKey(key);
  @override
  Future<bool> remove(String key) => _inner.remove(key);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  final hostingJson = {
    'date': '2026-11-30',
    'coptic': '21/3/1743',
    'titleAr': 'قراءات اليوم',
    'titleEn': '',
    'sections': [
      {
        'key': 'liturgy',
        'titleAr': 'القداس',
        'titleEn': 'Liturgy',
        'readings': [
          {
            'kind': 'gospel',
            'titleAr': 'الإنجيل',
            'titleEn': 'Gospel',
            'refAr': 'يوحنا 3:16',
            'refEn': 'John 3:16',
            'introAr': '',
            'introEn': '',
            'textAr': 'لأنه هكذا أحب الله العالم',
            'textEn': '',
            'conclusionAr': '',
            'conclusionEn': '',
          },
        ],
      },
    ],
    'source': 'api.katameros.app',
    'bibleAr': 'Van Dyck',
    'bibleEn': 'refs-only',
  };

  final katamerosRaw = {
    'title': 'تذكار من القطمارس',
    'copticDate': '22/3/1743',
    'sections': [
      {
        'id': 3,
        'title': 'القداس',
        'subSections': [
          {
            'id': 1,
            'title': 'المزمور والإنجيل',
            'readings': [
              {
                'passages': [
                  {
                    'bookId': 19,
                    'bookTranslation': 'مزامير',
                    'ref': '1:1',
                    'verses': [
                      {'text': 'طوبى للرجل'},
                    ],
                  },
                ],
              },
            ],
          },
        ],
      },
    ],
  };

  group('ReadingsStore two-tier fetchReadings', () {
    test('Hosting 200 returns ReadingsLoaded(fromCache: false) and never hits Katameros API', () async {
      final urls = <String>[];
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((req) async {
          urls.add(req.url.toString());
          return http.Response.bytes(utf8.encode(jsonEncode(hostingJson)), 200);
        }),
      );

      final res = await store.fetchReadings('2026-11-30');
      expect(res, isA<ReadingsLoaded>());
      final loaded = res as ReadingsLoaded;
      expect(loaded.fromCache, isFalse);
      expect(loaded.readings.titleAr, 'قراءات اليوم');
      expect(urls, ['https://hosting.example/data/readings/2026-11-30.json']);
    });

    test('Hosting 404 + Katameros 200 parses, caches, and serves subsequent offline hit from cache', () async {
      final requests = <http.Request>[];
      var offline = false;
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((req) async {
          requests.add(req);
          if (offline) throw Exception('offline');
          if (req.url.host == 'hosting.example') {
            return http.Response('Not Found', 404);
          }
          return http.Response.bytes(utf8.encode(jsonEncode(katamerosRaw)), 200);
        }),
      );

      final res1 = await store.fetchReadings('2026-12-01');
      expect(res1, isA<ReadingsLoaded>());
      final loaded1 = res1 as ReadingsLoaded;
      expect(loaded1.fromCache, isFalse);
      expect(loaded1.readings.date, '2026-12-01');
      expect(loaded1.readings.coptic, '22/3/1743');
      expect(loaded1.readings.sections.single.readings.single.refEn, 'Psalms 1:1');

      // Verify Tier 2 URL and CORS-safelisted Accept-only headers.
      expect(requests, hasLength(2));
      final kReq = requests[1];
      expect(kReq.url.toString(), 'https://katameros.example/readings/gregorian/01-12-2026?languageId=3');
      expect(kReq.headers, {'Accept': 'application/json'});
      expect(kReq.headers.containsKey('User-Agent'), isFalse);

      // Subsequent lookup hits cache without network.
      offline = true;
      final res2 = await store.fetchReadings('2026-12-01');
      expect(res2, isA<ReadingsLoaded>());
      expect((res2 as ReadingsLoaded).fromCache, isTrue);
      expect(requests, hasLength(2));
    });

    test('Hosting 404 + Katameros 404 or empty sections returns ReadingsNotAvailable and never caches', () async {
      final store404 = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) async => http.Response('Not Found', 404)),
      );
      expect(await store404.fetchReadings('2026-12-20'), isA<ReadingsNotAvailable>());
      expect(await _cachedReadingDates(), isEmpty);

      final storeEmpty = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((req) async {
          if (req.url.host == 'hosting.example') return http.Response('Not Found', 404);
          return http.Response.bytes(utf8.encode(jsonEncode({'title': '', 'sections': []})), 200);
        }),
      );
      expect(await storeEmpty.fetchReadings('2026-12-21'), isA<ReadingsNotAvailable>());
      expect(await _cachedReadingDates(), isEmpty);
    });

    test('Hosting 404 + Katameros 500 or timeout returns ReadingsNetworkError', () async {
      final store500 = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((req) async {
          if (req.url.host == 'hosting.example') return http.Response('Not Found', 404);
          return http.Response('Server Error', 500);
        }),
      );
      expect(await store500.fetchReadings('2026-12-22'), isA<ReadingsNetworkError>());

      fakeAsync((async) {
        final never = Completer<http.Response>();
        final storeTimeout = ReadingsStore(
          baseUrl: 'https://hosting.example',
          katamerosApiBase: 'https://katameros.example/readings/gregorian',
          client: MockClient((req) async {
            if (req.url.host == 'hosting.example') return http.Response('Not Found', 404);
            return never.future;
          }),
        );
        ReadingsFetchResult? out;
        storeTimeout.fetchReadings('2026-12-23').then((v) => out = v);
        async.elapse(const Duration(seconds: 7));
        expect(out, isNull);
        async.elapse(const Duration(seconds: 1, milliseconds: 10));
        expect(out, isA<ReadingsNetworkError>());
      });
    });

    test('Hosting 5xx falls back to Firestore and Katameros while timeout returns ReadingsNetworkError immediately',
        () async {
      final hostsCalled = <String>[];
      var firestoreCalls = 0;
      final store502 = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        firestoreReader: (_) async {
          firestoreCalls++;
          return null;
        },
        client: MockClient((req) async {
          hostsCalled.add(req.url.host);
          if (req.url.host == 'hosting.example') return http.Response('Bad Gateway', 502);
          return http.Response('Upstream Error', 502);
        }),
      );
      expect(await store502.fetchReadings('2026-12-24'), isA<ReadingsNetworkError>());
      expect(hostsCalled, ['hosting.example', 'katameros.example']);
      expect(firestoreCalls, 1);

      fakeAsync((async) {
        final never = Completer<http.Response>();
        final timeoutHosts = <String>[];
        final storeTimeout = ReadingsStore(
          baseUrl: 'https://hosting.example',
          katamerosApiBase: 'https://katameros.example/readings/gregorian',
          client: MockClient((req) {
            timeoutHosts.add(req.url.host);
            return never.future;
          }),
        );
        ReadingsFetchResult? out;
        storeTimeout.fetchReadings('2026-12-25').then((v) => out = v);
        async.elapse(const Duration(seconds: 8, milliseconds: 10));
        expect(out, isA<ReadingsNetworkError>());
        expect(timeoutHosts, ['hosting.example']);
      });
    });

    test('offline outside-window date returns ReadingsNetworkError immediately without calling Katameros (#109)',
        () async {
      final hostsCalled = <String>[];
      final storeOffline = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((req) async {
          hostsCalled.add(req.url.host);
          throw Exception('offline');
        }),
      );

      final res = await storeOffline.fetchReadings('2026-12-25');
      expect(res, isA<ReadingsNetworkError>());
      expect(hostsCalled, ['hosting.example']);
    });

    test('forceFetch falls back to valid cached JSON when network fails', () async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-30': jsonEncode(hostingJson),
      });
      await SharedPreferences.getInstance();

      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) async => throw Exception('offline')),
      );
      final res = await store.fetchReadings('2026-11-30', forceFetch: true);
      expect(res, isA<ReadingsLoaded>());
      final loaded = res as ReadingsLoaded;
      expect(loaded.fromCache, isTrue);
      expect(loaded.readings.date, '2026-11-30');
    });

    test('forceFetch preserves valid cached readings when Hosting and Katameros return 404 or empty', () async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-30': jsonEncode(hostingJson),
      });
      await SharedPreferences.getInstance();

      final store404 = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((_) async => http.Response('Not Found', 404)),
      );
      final res404 = await store404.fetchReadings('2026-11-30', forceFetch: true);
      expect(res404, isA<ReadingsLoaded>());
      expect((res404 as ReadingsLoaded).fromCache, isTrue);
      expect(res404.readings.titleAr, 'قراءات اليوم');

      final storeEmpty = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((req) async {
          if (req.url.host == 'hosting.example') return http.Response('Not Found', 404);
          return http.Response.bytes(utf8.encode(jsonEncode({'title': '', 'sections': []})), 200);
        }),
      );
      final resEmpty = await storeEmpty.fetchReadings('2026-11-30', forceFetch: true);
      expect(resEmpty, isA<ReadingsLoaded>());
      expect((resEmpty as ReadingsLoaded).fromCache, isTrue);
    });

    test('returns fresh live readings even if SharedPreferences cache write throws', () async {
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-12-01': jsonEncode(hostingJson),
      });
      await SharedPreferences.getInstance();

      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        cacheWriter: (_, _, _) async => throw Exception('quota exceeded'),
        client: MockClient((req) async {
          if (req.url.host == 'hosting.example') return http.Response('Not Found', 404);
          return http.Response.bytes(utf8.encode(jsonEncode(katamerosRaw)), 200);
        }),
      );

      final res = await store.fetchReadings('2026-12-01', forceFetch: true);
      expect(res, isA<ReadingsLoaded>());
      final loaded = res as ReadingsLoaded;
      expect(loaded.fromCache, isFalse);
      expect(loaded.readings.titleAr, 'تذكار من القطمارس');

      // Memory cache also retains the fresh entry instead of reverting to stale disk cache,
      // and preserves persisted: false until a subsequent write succeeds.
      final memRes = await store.fetchReadings('2026-12-01');
      expect(memRes, isA<ReadingsLoaded>());
      expect((memRes as ReadingsLoaded).readings.titleAr, 'تذكار من القطمارس');
      expect(memRes.persisted, isFalse);
    });

    test('Hosting 404/410 falls back to Firestore readings/<date> before Katameros and caches in SharedPreferences',
        () async {
      final hostsCalled = <String>[];
      final fsDates = <String>[];
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        firestoreReader: (dateIso) async {
          fsDates.add(dateIso);
          return {...hostingJson, 'date': dateIso, 'titleAr': 'قراءات من فايرستور'};
        },
        client: MockClient((req) async {
          hostsCalled.add(req.url.host);
          return http.Response('Not Found', req.url.path.contains('12-05') ? 404 : 410);
        }),
      );

      final res = await store.fetchReadings('2026-12-05');
      expect(res, isA<ReadingsLoaded>());
      expect((res as ReadingsLoaded).readings.titleAr, 'قراءات من فايرستور');
      expect(hostsCalled, ['hosting.example']);
      expect(fsDates, ['2026-12-05']);

      // Persisted in SharedPreferences so a fresh store instance serves from cache with 0 reads.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('${ReadingsStore.prefix}2026-12-05'), contains('قراءات من فايرستور'));
      final freshStore = ReadingsStore(
        baseUrl: 'https://hosting.example',
        firestoreReader: (_) async => fail('Should not query Firestore when cached'),
        client: MockClient((_) async => fail('Should not hit network when cached')),
      );
      final cachedRes = await freshStore.fetchReadings('2026-12-05');
      expect((cachedRes as ReadingsLoaded).fromCache, isTrue);
    });

    test('Hosting 404 + Firestore miss/error falls back to live Katameros API; Hosting 200 skips Firestore', () async {
      var fsCalls = 0;
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        firestoreReader: (_) async {
          fsCalls++;
          throw Exception('firestore unavailable');
        },
        client: MockClient((req) async {
          if (req.url.path.contains('11-30')) {
            return http.Response.bytes(utf8.encode(jsonEncode(hostingJson)), 200);
          }
          if (req.url.host == 'hosting.example') return http.Response('Not Found', 404);
          return http.Response.bytes(utf8.encode(jsonEncode(katamerosRaw)), 200);
        }),
      );

      // Hosting 200 -> skips Firestore
      expect(await store.fetchReadings('2026-11-30'), isA<ReadingsLoaded>());
      expect(fsCalls, 0);

      // Hosting 404 -> tries Firestore -> falls back to Katameros
      final res = await store.fetchReadings('2026-12-06');
      expect(res, isA<ReadingsLoaded>());
      expect(fsCalls, 1);
      expect((res as ReadingsLoaded).readings.titleAr, 'تذكار من القطمارس');
    });
  });

  group('hasFreshCachedReadings and bounded parallel prefetch (ADR-167)', () {
    Map<String, dynamic> fixtureFor(String iso) => {...hostingJson, 'date': iso};

    test('hasFreshCachedReadings checks memory and non-empty disk entries without decoding JSON', () async {
      var decodeCalls = 0;
      SharedPreferences.setMockInitialValues({
        'church_portal_readings_2026-11-30': jsonEncode(fixtureFor('2026-11-30')),
        'church_portal_readings_2026-12-01': '',
        'church_portal_readings_2026-12-02': '   ',
      });
      await SharedPreferences.getInstance();

      final store = ReadingsStore(
        onCacheDecode: (_) => decodeCalls++,
        client: MockClient((_) async => throw StateError('unexpected HTTP')),
      );

      expect(await store.hasFreshCachedReadings('2026-11-30'), isTrue);
      expect(await store.hasFreshCachedReadings('2026-12-01'), isFalse);
      expect(await store.hasFreshCachedReadings('2026-12-02'), isFalse);
      expect(await store.hasFreshCachedReadings('2026-12-03'), isFalse);
      expect(decodeCalls, 0);

      // Memory cache hit also avoids JSON decoding.
      final loaded = await store.fetchReadings('2026-11-30');
      expect(loaded, isA<ReadingsLoaded>());
      expect(decodeCalls, 1);
      SharedPreferences.setMockInitialValues({});
      await SharedPreferences.getInstance();
      expect(await store.hasFreshCachedReadings('2026-11-30'), isTrue);
      expect(decodeCalls, 1);
    });

    test('benchmark: bounded parallel prefetch over 11 uncached days completes in <= 40% of sequential baseline and respects concurrency cap',
        () {
      fakeAsync((async) {
        const requestDelay = Duration(milliseconds: 100);
        const sequentialBaselineMs = 11 * 100; // 1100 ms
        final baseTime = DateTime.utc(2026, 7, 15, 10, 0);

        for (final concurrency in [3, 4]) {
          SharedPreferences.setMockInitialValues({});
          var inFlight = 0;
          var maxInFlight = 0;
          var requestCount = 0;

          final store = ReadingsStore(
            baseUrl: 'https://hosting.example',
            client: MockClient((req) async {
              inFlight++;
              if (inFlight > maxInFlight) maxInFlight = inFlight;
              requestCount++;
              try {
                await Future<void>.delayed(requestDelay);
                final iso = req.url.pathSegments.last.replaceAll('.json', '');
                return http.Response.bytes(utf8.encode(jsonEncode(fixtureFor(iso))), 200);
              } finally {
                inFlight--;
              }
            }),
          );

          final startElapsed = async.elapsed;
          var completed = false;
          store.prefetchUpcomingDays(todayCairo: baseTime, maxConcurrency: concurrency).then((_) {
            completed = true;
          });

          // Advance simulated clock in 50 ms increments until completion.
          while (!completed && (async.elapsed - startElapsed).inMilliseconds < sequentialBaselineMs) {
            async.elapse(const Duration(milliseconds: 50));
          }

          final parallelMs = (async.elapsed - startElapsed).inMilliseconds;
          expect(completed, isTrue, reason: 'prefetch with concurrency $concurrency did not complete');
          expect(requestCount, 11);
          expect(maxInFlight, concurrency);
          expect(maxInFlight, lessThanOrEqualTo(ReadingsStore.maxPrefetchConcurrency));
          expect(
            parallelMs,
            lessThanOrEqualTo((sequentialBaselineMs * 0.40).round()),
            reason: 'concurrency $concurrency took ${parallelMs}ms vs ${sequentialBaselineMs}ms baseline',
          );
        }
      });
    });

    test('warm prefetch on 11 cached days performs 0 HTTP requests and 0 JSON decodes while pruning expired dates',
        () async {
      final initial = <String, Object>{
        'church_portal_readings_2026-07-12': jsonEncode(fixtureFor('2026-07-12')), // older -> pruned
        'church_portal_readings_2026-07-13': jsonEncode(fixtureFor('2026-07-13')), // older -> pruned
      };
      // Seed 11 warm days: 2026-07-14 (yesterday) through 2026-07-24 (+9).
      for (var day = 14; day <= 24; day++) {
        final iso = '2026-07-${day.toString().padLeft(2, '0')}';
        initial['church_portal_readings_$iso'] = jsonEncode(fixtureFor(iso));
      }
      SharedPreferences.setMockInitialValues(initial);
      await SharedPreferences.getInstance();

      var httpCalls = 0;
      var decodeCalls = 0;
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        onCacheDecode: (_) => decodeCalls++,
        client: MockClient((_) async {
          httpCalls++;
          return http.Response('unexpected', 500);
        }),
      );

      await store.prefetchUpcomingDays(todayCairo: DateTime.utc(2026, 7, 15, 10, 0));

      expect(httpCalls, 0);
      expect(decodeCalls, 0);
      final remaining = await _cachedReadingDates();
      expect(remaining, hasLength(11));
      expect(remaining, isNot(contains('2026-07-12')));
      expect(remaining, isNot(contains('2026-07-13')));
      expect(remaining.first, '2026-07-14');
      expect(remaining.last, '2026-07-24');
    });

    test('Hosting 404 falls back to Katameros API inside bounded prefetch pool without stalling other days', () async {
      final katamerosDates = <String>[];
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((req) async {
          if (req.url.host == 'hosting.example') {
            final iso = req.url.pathSegments.last.replaceAll('.json', '');
            if (iso == '2026-07-23' || iso == '2026-07-24') {
              return http.Response('Not Found', 404);
            }
            return http.Response.bytes(utf8.encode(jsonEncode(fixtureFor(iso))), 200);
          }
          katamerosDates.add(req.url.pathSegments.last);
          return http.Response.bytes(utf8.encode(jsonEncode(katamerosRaw)), 200);
        }),
      );

      await store.prefetchUpcomingDays(todayCairo: DateTime.utc(2026, 7, 15, 10, 0));

      expect(katamerosDates, unorderedEquals(['23-07-2026', '24-07-2026']));
      expect(await _cachedReadingDates(), hasLength(11));
    });
  });

  group('executeReadingsPrefetchTask and readingsStoreProvider lifecycle (ADR-167)', () {
    test('executeReadingsPrefetchTask closes owned ReadingsStore and http.Client on normal completion', () async {
      final trackingClient = _TrackingClient(
        (_) async => http.Response.bytes(utf8.encode(jsonEncode(hostingJson)), 200),
      );

      final result = await http.runWithClient(
        () => executeReadingsPrefetchTask(now: DateTime.utc(2026, 7, 15, 10, 0)),
        () => trackingClient,
      );

      expect(result, isTrue);
      expect(trackingClient.closeCalls, 1);
    });

    test('executeReadingsPrefetchTask closes owned ReadingsStore and http.Client when prefetch throws', () async {
      final trackingClient = _TrackingClient(
        (_) async => http.Response('unused', 200),
      );
      late _SpyReadingsStore createdStore;

      await expectLater(
        () => http.runWithClient(
          () => executeReadingsPrefetchTask(
            now: DateTime.utc(2026, 7, 15, 10, 0),
            storeFactory: () => createdStore = _SpyReadingsStore(shouldThrow: true),
          ),
          () => trackingClient,
        ),
        throwsStateError,
      );

      expect(createdStore.closeCalls, 1);
      expect(trackingClient.closeCalls, 1);
    });

    test('executeReadingsPrefetchTask does not close an externally injected ReadingsStore', () async {
      final externalClient = _TrackingClient(
        (_) async => http.Response.bytes(utf8.encode(jsonEncode(hostingJson)), 200),
      );
      final externalStore = _SpyReadingsStore(client: externalClient);

      final result = await executeReadingsPrefetchTask(
        now: DateTime.utc(2026, 7, 15, 10, 0),
        store: externalStore,
      );

      expect(result, isTrue);
      expect(externalStore.closeCalls, 0);
      expect(externalClient.closeCalls, 0);
    });

    test('executeReadingsPrefetchTask warms SynaxariumSource for Cairo today without Firestore fallback', () async {
      final trackingClient = _TrackingClient((req) async {
        if (req.url.path.endsWith('/today.json')) {
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'days': {
                '2026-07-16': {
                  'ar': ['تذكار 16 يوليو'],
                  'en': ['July 16 commemoration'],
                },
              },
            })),
            200,
          );
        }
        return http.Response.bytes(utf8.encode(jsonEncode(hostingJson)), 200);
      });

      // 2026-07-15 21:15Z == 2026-07-16 00:15 EEST (Cairo rollover).
      final result = await http.runWithClient(
        () => executeReadingsPrefetchTask(now: DateTime.utc(2026, 7, 15, 21, 15)),
        () => trackingClient,
      );

      expect(result, isTrue);
      expect(trackingClient.closeCalls, 1);
      final prefs = await SharedPreferences.getInstance();
      final cached = SynaxariumSource.parse(prefs.getString(SynaxariumSource.storeKey) ?? '');
      expect(cached.dayOf(DateTime(2026, 7, 16))?.ar, ['تذكار 16 يوليو']);
    });

    test('executeReadingsPrefetchTask isolates Synaxarium failures and still closes owned ReadingsStore', () async {
      late _SpyReadingsStore createdStore;
      final result = await executeReadingsPrefetchTask(
        now: DateTime.utc(2026, 7, 15, 10, 0),
        storeFactory: () => createdStore = _SpyReadingsStore(),
        synaxariumSourceFactory: () => throw StateError('simulated synaxarium failure'),
      );

      expect(result, isTrue);
      expect(createdStore.closeCalls, 1);
    });

    test('disposing ProviderContainer invokes ReadingsStore.close() via readingsStoreProvider ref.onDispose', () {
      final trackingClient = _TrackingClient((_) async => http.Response('unused', 200));

      http.runWithClient(() {
        final container = ProviderContainer();
        final store1 = container.read(readingsStoreProvider);
        final store2 = container.read(readingsStoreProvider);
        expect(identical(store1, store2), isTrue);
        expect(trackingClient.closeCalls, 0);

        container.dispose();
        expect(trackingClient.closeCalls, 1);
      }, () => trackingClient);
    });

    test('prefetchForegroundWindow yields between sequential day fetches (not after final day)', () async {
      var yieldCalls = 0;
      final events = <String>[];
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        yieldBetweenDays: () async {
          yieldCalls++;
          events.add('yield-$yieldCalls');
        },
        client: MockClient((req) async {
          final iso = req.url.pathSegments.last.replaceAll('.json', '');
          events.add('fetch-$iso');
          return http.Response.bytes(
            utf8.encode(jsonEncode({...hostingJson, 'date': iso})),
            200,
          );
        }),
      );

      final ok = await store.prefetchForegroundWindow(
        todayCairo: DateTime.utc(2026, 7, 15, 10, 0),
        days: 3,
      );
      expect(ok, isTrue);
      expect(yieldCalls, 2);
      expect(events, [
        'fetch-2026-07-15',
        'yield-1',
        'fetch-2026-07-16',
        'yield-2',
        'fetch-2026-07-17',
      ]);
    });

    test('prefetchForegroundWindow prunes expired entries before persisting new days and retries after write failure',
        () async {
      SharedPreferences.setMockInitialValues({
        '${ReadingsStore.prefix}2026-07-12': jsonEncode({...hostingJson, 'date': '2026-07-12'}),
        '${ReadingsStore.prefix}2026-07-14': jsonEncode({...hostingJson, 'date': '2026-07-14'}),
        '${ReadingsStore.prefix}2026-07-15': jsonEncode({...hostingJson, 'date': '2026-07-15'}),
      });
      var failDay17 = true;
      var prunedBeforeFirstWrite = false;
      var checkedFirstWrite = false;
      final fetched = <String>[];
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        cacheWriter: (prefs, key, value) async {
          if (!checkedFirstWrite) {
            checkedFirstWrite = true;
            prunedBeforeFirstWrite = !prefs.containsKey('${ReadingsStore.prefix}2026-07-12');
          }
          if (failDay17 && key == '${ReadingsStore.prefix}2026-07-17') {
            throw Exception('quota exceeded');
          }
          await prefs.setString(key, value);
        },
        client: MockClient((req) async {
          final iso = req.url.pathSegments.last.replaceAll('.json', '');
          fetched.add(iso);
          return http.Response.bytes(
            utf8.encode(jsonEncode({...hostingJson, 'date': iso})),
            200,
          );
        }),
      );

      final today = DateTime.utc(2026, 7, 15, 10, 0);
      // Run 1: day 17 fails to persist -> returns false, leaves throttle unstamped, keeps day 17 in memory.
      final firstRun = await store.prefetchForegroundWindow(todayCairo: today);
      expect(firstRun, isFalse);
      expect(prunedBeforeFirstWrite, isTrue);
      expect(fetched, isNot(contains('2026-07-15'))); // already persisted -> skipped
      expect(fetched, hasLength(6));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(ReadingsStore.lastForegroundPrefetchKey), isNull);
      expect(await store.countCachedWindowDays(todayCairo: today), 6);

      // Interactive fetch still returns the in-memory DayReadings for day 17.
      final memRes = await store.fetchReadings('2026-07-17');
      expect(memRes, isA<ReadingsLoaded>());

      // Run 2: storage pressure clears -> retries day 17, persists all 7 days, stamps throttle key.
      failDay17 = false;
      final secondRun = await store.prefetchForegroundWindow(todayCairo: today);
      expect(secondRun, isTrue);
      expect(prefs.getString(ReadingsStore.lastForegroundPrefetchKey), '2026-07-15');
      expect(await store.countCachedWindowDays(todayCairo: today), 7);
      expect(await _cachedReadingDates(), [
        '2026-07-14',
        '2026-07-15',
        '2026-07-16',
        '2026-07-17',
        '2026-07-18',
        '2026-07-19',
        '2026-07-20',
        '2026-07-21',
      ]);
    });

    test('countCachedWindowDays counts persisted 7-day Cairo window without JSON decoding and cacheRevision ticks',
        () async {
      var decodeCalls = 0;
      SharedPreferences.setMockInitialValues({
        '${ReadingsStore.prefix}2026-07-14': jsonEncode({...hostingJson, 'date': '2026-07-14'}), // yesterday (excluded)
        '${ReadingsStore.prefix}2026-07-15': jsonEncode({...hostingJson, 'date': '2026-07-15'}),
        '${ReadingsStore.prefix}2026-07-16': '', // blank (excluded)
        '${ReadingsStore.prefix}2026-07-18': jsonEncode({...hostingJson, 'date': '2026-07-18'}),
      });
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        onCacheDecode: (_) => decodeCalls++,
        client: MockClient((req) async {
          final iso = req.url.pathSegments.last.replaceAll('.json', '');
          return http.Response.bytes(utf8.encode(jsonEncode({...hostingJson, 'date': iso})), 200);
        }),
      );
      var revisions = 0;
      store.cacheRevision.addListener(() => revisions++);

      final today = DateTime.utc(2026, 7, 15, 10, 0);
      expect(await store.countCachedWindowDays(todayCairo: today), 2);
      expect(decodeCalls, 0);

      await store.fetchReadings('2026-07-17');
      expect(revisions, greaterThan(0));
      expect(await store.countCachedWindowDays(todayCairo: today), 3);
    });

    test('concurrent prefetch workers await shared pruneOldReadings Future before persisting', () async {
      SharedPreferences.setMockInitialValues({
        '${ReadingsStore.prefix}2026-07-12': jsonEncode({...hostingJson, 'date': '2026-07-12'}),
      });
      var writes = 0;
      var writesWhilePruning = 0;
      late _BlockingPruneReadingsStore store;
      store = _BlockingPruneReadingsStore(
        baseUrl: 'https://hosting.example',
        cacheWriter: (prefs, key, value) async {
          writes++;
          if (!store.pruneGate.isCompleted) writesWhilePruning++;
          await prefs.setString(key, value);
        },
        client: MockClient((req) async {
          final iso = req.url.pathSegments.last.replaceAll('.json', '');
          return http.Response.bytes(utf8.encode(jsonEncode({...hostingJson, 'date': iso})), 200);
        }),
      );

      final today = DateTime.utc(2026, 7, 15, 10, 0);
      final run = store.prefetchForegroundWindow(todayCairo: today, days: 4);
      await store.pruneStarted.future;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(store.pruneCalls, 1);
      expect(writes, 0);

      store.pruneGate.complete();
      expect(await run, isTrue);
      expect(store.pruneCalls, 1);
      expect(writesWhilePruning, 0);
      expect(writes, 4);
    });

    test('setString returning false without throwing keeps day unpersisted until retry succeeds', () async {
      final innerPrefs = await SharedPreferences.getInstance();
      var failDay17 = true;
      final fakePrefs = _FailingSetStringPrefs(
        innerPrefs,
        shouldFailKey: (k) => failDay17 && k == '${ReadingsStore.prefix}2026-07-17',
      );
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        prefsProvider: () async => fakePrefs,
        client: MockClient((req) async {
          final iso = req.url.pathSegments.last.replaceAll('.json', '');
          return http.Response.bytes(utf8.encode(jsonEncode({...hostingJson, 'date': iso})), 200);
        }),
      );

      final today = DateTime.utc(2026, 7, 15, 10, 0);
      expect(await store.prefetchForegroundWindow(todayCairo: today), isFalse);
      // Even though legacy SharedPreferences cached the failed key in memory, it must not count as persisted.
      expect(fakePrefs.get('${ReadingsStore.prefix}2026-07-17'), isNotNull);
      expect(fakePrefs.getString(ReadingsStore.lastForegroundPrefetchKey), isNull);
      expect(await store.countCachedWindowDays(todayCairo: today), 6);
      expect((await store.fetchReadings('2026-07-17') as ReadingsLoaded).persisted, isFalse);

      // Still failing -> retry keeps throttle unstamped.
      expect(await store.prefetchForegroundWindow(todayCairo: today), isFalse);
      expect(fakePrefs.getString(ReadingsStore.lastForegroundPrefetchKey), isNull);

      // Succeeds -> counts 7/7, flips memory-hit persisted to true, stamps throttle.
      failDay17 = false;
      expect(await store.prefetchForegroundWindow(todayCairo: today), isTrue);
      expect(fakePrefs.getString(ReadingsStore.lastForegroundPrefetchKey), '2026-07-15');
      expect(await store.countCachedWindowDays(todayCairo: today), 7);
      expect((await store.fetchReadings('2026-07-17') as ReadingsLoaded).persisted, isTrue);
    });

    test('fetchReadings marks persisted false and skips cacheRevision when setString returns false', () async {
      final innerPrefs = await SharedPreferences.getInstance();
      var shouldFail = true;
      final fakePrefs = _FailingSetStringPrefs(innerPrefs, shouldFailKey: (_) => shouldFail);
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        prefsProvider: () async => fakePrefs,
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(jsonEncode({...hostingJson, 'date': '2026-07-15'})),
              200,
            )),
      );
      var revisions = 0;
      store.cacheRevision.addListener(() => revisions++);

      final today = DateTime.utc(2026, 7, 15, 10, 0);

      final firstRes = await store.fetchReadings('2026-07-15');
      expect(firstRes, isA<ReadingsLoaded>());
      expect((firstRes as ReadingsLoaded).persisted, isFalse);
      expect(revisions, 0);
      expect(await store.countCachedWindowDays(todayCairo: today), 0);
      expect((await store.fetchReadings('2026-07-15') as ReadingsLoaded).persisted, isFalse);

      shouldFail = false;
      final retryRes = await store.fetchReadings('2026-07-15', forceFetch: true);
      expect(retryRes, isA<ReadingsLoaded>());
      expect((retryRes as ReadingsLoaded).persisted, isTrue);
      expect(revisions, 1);
      expect(await store.countCachedWindowDays(todayCairo: today), 1);
      expect((await store.fetchReadings('2026-07-15') as ReadingsLoaded).persisted, isTrue);
    });
  });

  group('ReadingsStore observability and remaining-budget hardening', () {
    tearDown(() => ErrorReporting.debugSink = null);

    test('reports Hosting 5xx, non-map 200 JSON, and malformed JSON with PII-free tags', () async {
      final events = <({Object error, Map<String, String> tags})>[];
      ErrorReporting.debugSink = (e, _, tags) => events.add((error: e, tags: Map<String, String>.from(tags)));

      final store500 = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        firestoreReader: (_) async => null,
        client: MockClient((req) async {
          if (req.url.host == 'hosting.example') return http.Response('err', 503);
          return http.Response.bytes(utf8.encode(jsonEncode(katamerosRaw)), 200);
        }),
      );
      expect(await store500.fetchReadings('2026-12-10'), isA<ReadingsLoaded>());
      expect(events, hasLength(1));
      expect(events.single.tags, {'section': 'content:readings', 'source': 'hosting'});
      expect(events.single.error.toString(), contains('503'));
      expect(events.single.error.toString(), isNot(contains('2026-12-10')));

      events.clear();
      final storeNonMap = ReadingsStore(
        baseUrl: 'https://hosting.example',
        client: MockClient((_) async => http.Response('[]', 200)),
      );
      expect(await storeNonMap.fetchReadings('2026-12-11'), isA<ReadingsNetworkError>());
      expect(events, hasLength(1));
      expect(events.single.tags, {'section': 'content:readings', 'source': 'hosting'});

      events.clear();
      final storeBadJson = ReadingsStore(
        baseUrl: 'https://hosting.example',
        client: MockClient((_) async => http.Response('<html><a href="/login?client=secret">offline</a></html>', 200)),
      );
      expect(await storeBadJson.fetchReadings('2026-12-12'), isA<ReadingsNetworkError>());
      expect(events, hasLength(1));
      expect(events.single.tags, {'section': 'content:readings', 'source': 'hosting'});
      expect(events.single.error, isA<FormatException>());
      expect((events.single.error as FormatException).source, isNull);
      expect(events.single.error.toString(), isNot(contains('/login?client=secret')));
      expect(events.single.error.toString(), isNot(contains('offline')));
    });

    test('isConnectivityError excludes FormatException even when source text contains connectivity markers', () {
      expect(
        ReadingsStore.isConnectivityError(
          const FormatException('Unexpected character', '<html>Service offline / unavailable</html>', 0),
        ),
        isFalse,
      );
      expect(ReadingsStore.isConnectivityError(TimeoutException('timed out')), isTrue);
      expect(ReadingsStore.isConnectivityError(http.ClientException('Failed to fetch')), isTrue);
      expect(ReadingsStore.isConnectivityError(Exception('device offline')), isTrue);
    });

    test('reports Firestore non-connectivity and parse errors, and Katameros 5xx/non-map/parse errors', () async {
      final events = <({Object error, Map<String, String> tags})>[];
      ErrorReporting.debugSink = (e, _, tags) => events.add((error: e, tags: Map<String, String>.from(tags)));

      final storeFsAndKat500 = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        firestoreReader: (_) async => throw StateError('permission-denied'),
        client: MockClient((req) async {
          if (req.url.host == 'hosting.example') return http.Response('Not Found', 404);
          return http.Response('Internal Error', 500);
        }),
      );
      expect(await storeFsAndKat500.fetchReadings('2026-12-13'), isA<ReadingsNetworkError>());
      expect(events.map((e) => e.tags).toList(), [
        {'section': 'content:readings', 'source': 'firestore'},
        {'section': 'content:readings', 'source': 'katameros'},
      ]);

      events.clear();
      final storeFsParseAndKatNonMap = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        firestoreReader: (_) async => {'date': 123},
        client: MockClient((req) async {
          if (req.url.host == 'hosting.example') return http.Response('Not Found', 404);
          return http.Response('"not-a-map"', 200);
        }),
      );
      expect(await storeFsParseAndKatNonMap.fetchReadings('2026-12-14'), isA<ReadingsNetworkError>());
      expect(events.map((e) => e.tags).toList(), [
        {'section': 'content:readings', 'source': 'firestore'},
        {'section': 'content:readings', 'source': 'katameros'},
      ]);

      events.clear();
      final storeKatBadJson = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        firestoreReader: (_) async => null,
        client: MockClient((req) async {
          if (req.url.host == 'hosting.example') return http.Response('Not Found', 404);
          return http.Response('<html><a href="/login?client=token123">offline</a></html>', 200);
        }),
      );
      expect(await storeKatBadJson.fetchReadings('2026-12-15'), isA<ReadingsNetworkError>());
      expect(events.map((e) => e.tags).toList(), [
        {'section': 'content:readings', 'source': 'katameros'},
      ]);
      expect(events.single.error, isA<FormatException>());
      expect((events.single.error as FormatException).source, isNull);
      expect(events.single.error.toString(), isNot(contains('/login?client=token123')));
      expect(events.single.error.toString(), isNot(contains('offline')));

      events.clear();
      final storeNetworkWrapperError = ReadingsStore(
        baseUrl: 'https://hosting.example',
        stopwatchFactory: () => throw StateError('unexpected clock error'),
      );
      expect(await storeNetworkWrapperError.fetchReadings('2026-12-22'), isA<ReadingsNetworkError>());
      expect(events.map((e) => e.tags).toList(), [
        {'section': 'content:readings', 'source': 'network'},
      ]);
    });

    test('suppresses offline loads, connectivity errors, Hosting 404/410, and Katameros 400/404/410', () async {
      final events = <Map<String, String>>[];
      ErrorReporting.debugSink = (_, _, tags) => events.add(tags);

      final offlineStore = ReadingsStore(
        isOffline: () => true,
        client: MockClient((_) async => http.Response('err', 500)),
        firestoreReader: (_) async => throw StateError('should not run'),
      );
      expect(await offlineStore.fetchReadings('2026-12-16'), isA<ReadingsNetworkError>());

      for (final hostingCode in [404, 410]) {
        for (final katCode in [400, 404, 410]) {
          final s = ReadingsStore(
            baseUrl: 'https://hosting.example',
            katamerosApiBase: 'https://katameros.example/readings/gregorian',
            firestoreReader: (_) async => null,
            client: MockClient((req) async {
              if (req.url.host == 'hosting.example') return http.Response('gone', hostingCode);
              return http.Response('missing', katCode);
            }),
          );
          expect(await s.fetchReadings('2026-12-17'), isA<ReadingsNotAvailable>());
        }
      }

      for (final err in <Object>[
        TimeoutException('timed out'),
        http.ClientException('Failed to fetch'),
        Exception('SocketException: Failed host lookup'),
        Exception('firestore unavailable'),
        Exception('device offline'),
      ]) {
        final s = ReadingsStore(
          baseUrl: 'https://hosting.example',
          katamerosApiBase: 'https://katameros.example/readings/gregorian',
          firestoreReader: (_) async => throw err,
          client: MockClient((req) async {
            if (req.url.host == 'hosting.example') return http.Response('Not Found', 404);
            throw err;
          }),
        );
        expect(await s.fetchReadings('2026-12-18'), isA<ReadingsNetworkError>());
      }

      expect(events, isEmpty);
    });

    test('passes only remaining timeout budget to Firestore and skips Firestore when deadline expired', () {
      fakeAsync((async) {
        final clock = async.getClock(DateTime.utc(2026, 12, 1));
        final observedTimeouts = <Duration>[];
        final store = ReadingsStore(
          baseUrl: 'https://hosting.example',
          katamerosApiBase: 'https://katameros.example/readings/gregorian',
          stopwatchFactory: clock.stopwatch,
          firestoreTimedReader: (dateIso, {Duration timeout = ReadingsStore.fetchTimeout}) async {
            observedTimeouts.add(timeout);
            return {...hostingJson, 'date': dateIso};
          },
          client: MockClient((req) async {
            await Future<void>.delayed(const Duration(seconds: 5));
            return http.Response('Not Found', 404);
          }),
        );

        ReadingsFetchResult? result;
        store.fetchReadings('2026-12-19').then((v) => result = v);
        async.elapse(const Duration(seconds: 5, milliseconds: 50));

        expect(result, isA<ReadingsLoaded>());
        expect(observedTimeouts, [const Duration(seconds: 3)]);
      });

      fakeAsync((async) {
        final clock = async.getClock(DateTime.utc(2026, 12, 1));
        var fsCalls = 0;
        var katCalls = 0;
        final events = <Map<String, String>>[];
        ErrorReporting.debugSink = (_, _, tags) => events.add(tags);

        final store = ReadingsStore(
          baseUrl: 'https://hosting.example',
          katamerosApiBase: 'https://katameros.example/readings/gregorian',
          stopwatchFactory: clock.stopwatch,
          firestoreTimedReader: (_, {Duration timeout = ReadingsStore.fetchTimeout}) async {
            fsCalls++;
            return null;
          },
          client: MockClient((req) async {
            if (req.url.host == 'hosting.example') {
              await Future<void>.delayed(const Duration(seconds: 8));
              return http.Response('Not Found', 404);
            }
            katCalls++;
            return http.Response.bytes(utf8.encode(jsonEncode(katamerosRaw)), 200);
          }),
        );

        ReadingsFetchResult? result;
        store.fetchReadings('2026-12-20').then((v) => result = v);
        async.elapse(const Duration(seconds: 9));

        expect(result, isA<ReadingsNetworkError>());
        expect(fsCalls, 0);
        expect(katCalls, 0);
        expect(events, isEmpty);
      });

      fakeAsync((async) {
        final clock = async.getClock(DateTime.utc(2026, 12, 1));
        final neverFs = Completer<Map<String, dynamic>?>();
        var katCalls = 0;
        final store = ReadingsStore(
          baseUrl: 'https://hosting.example',
          katamerosApiBase: 'https://katameros.example/readings/gregorian',
          stopwatchFactory: clock.stopwatch,
          firestoreReader: (_) => neverFs.future,
          client: MockClient((req) async {
            if (req.url.host == 'hosting.example') {
              await Future<void>.delayed(const Duration(seconds: 5));
              return http.Response('Not Found', 404);
            }
            katCalls++;
            return http.Response('Not Found', 404);
          }),
        );

        ReadingsFetchResult? result;
        store.fetchReadings('2026-12-21').then((v) => result = v);
        async.elapse(const Duration(seconds: 7, milliseconds: 900));
        expect(result, isNull);
        async.elapse(const Duration(milliseconds: 200));
        expect(result, isA<ReadingsNetworkError>());
        expect(katCalls, 0);
      });
    });
  });

  group('ReadingsStore SharedPreferences failure degradation', () {
    test('fetchReadings falls back to network and memory cache with persisted false when prefsProvider throws',
        () async {
      var httpCalls = 0;
      var offline = false;
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        isOffline: () => offline,
        prefsProvider: () => Future<SharedPreferences>.error(StateError('prefs unavailable')),
        client: MockClient((req) async {
          httpCalls++;
          final iso = req.url.pathSegments.last.replaceAll('.json', '');
          return http.Response.bytes(utf8.encode(jsonEncode({...hostingJson, 'date': iso})), 200);
        }),
      );
      var revisions = 0;
      store.cacheRevision.addListener(() => revisions++);

      final first = await store.fetchReadings('2026-07-15');
      expect(first, isA<ReadingsLoaded>());
      expect((first as ReadingsLoaded).fromCache, isFalse);
      expect(first.persisted, isFalse);
      expect(httpCalls, 1);
      expect(revisions, 0);

      final second = await store.fetchReadings('2026-07-15');
      expect(second, isA<ReadingsLoaded>());
      expect((second as ReadingsLoaded).fromCache, isTrue);
      expect(second.persisted, isFalse);
      expect(httpCalls, 1);
      expect(await store.hasFreshCachedReadings('2026-07-15'), isTrue);
      expect(await store.hasFreshCachedReadings('2026-07-16'), isFalse);

      offline = true;
      expect(await store.fetchReadings('2026-07-16'), isA<ReadingsNetworkError>());
    });

    test('read-only, prune, and prefetch methods degrade safely when prefsProvider throws and recover later', () async {
      var failPrefs = true;
      var httpCalls = 0;
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        prefsProvider: () async {
          if (failPrefs) throw StateError('prefs unavailable');
          return SharedPreferences.getInstance();
        },
        client: MockClient((req) async {
          httpCalls++;
          final iso = req.url.pathSegments.last.replaceAll('.json', '');
          return http.Response.bytes(utf8.encode(jsonEncode({...hostingJson, 'date': iso})), 200);
        }),
      );
      final today = DateTime.utc(2026, 7, 15, 10, 0);

      expect(await store.countCachedWindowDays(todayCairo: today), 0);
      expect(await store.pruneOldReadings('2026-07-14'), 0);
      await store.prefetchUpcomingDays(todayCairo: today);
      expect(await store.prefetchForegroundWindow(todayCairo: today), isFalse);
      expect(httpCalls, 0);

      failPrefs = false;
      expect(await store.prefetchForegroundWindow(todayCairo: today), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(ReadingsStore.lastForegroundPrefetchKey), '2026-07-15');
      expect(await store.countCachedWindowDays(todayCairo: today), 7);
    });

    test(
      'prefetchForegroundWindow persists 7 Hosting days lazily without _memoryCache hydration and batches cacheRevision',
      () async {
        SharedPreferences.setMockInitialValues({
          '${ReadingsStore.prefix}2026-07-12': jsonEncode({...hostingJson, 'date': '2026-07-12'}),
        });
        var decodeCalls = 0;
        var httpCalls = 0;
        final store = ReadingsStore(
          baseUrl: 'https://hosting.example',
          onCacheDecode: (_) => decodeCalls++,
          client: MockClient((req) async {
            httpCalls++;
            final iso = req.url.pathSegments.last.replaceAll('.json', '');
            return http.Response.bytes(utf8.encode(jsonEncode({...hostingJson, 'date': iso})), 200);
          }),
        );
        var revisions = 0;
        store.cacheRevision.addListener(() => revisions++);

        final today = DateTime.utc(2026, 7, 15, 10, 0);
        expect(await store.prefetchForegroundWindow(todayCairo: today), isTrue);
        expect(httpCalls, 7);
        expect(decodeCalls, 0);
        expect(store.memoryCacheLength, 0);
        expect(store.unpersistedRawPayloadCount, 0);
        expect(revisions, 1);
        expect(await store.countCachedWindowDays(todayCairo: today), 7);

        // First interactive fetch decodes lazily from persisted storage (0 extra HTTP).
        final first = await store.fetchReadings('2026-07-15');
        expect(first, isA<ReadingsLoaded>());
        final loaded = first as ReadingsLoaded;
        expect(loaded.fromCache, isTrue);
        expect(loaded.persisted, isTrue);
        expect(httpCalls, 7);
        expect(decodeCalls, 1);
        expect(store.memoryCacheLength, 1);
        expect(store.isInMemoryCache('2026-07-15'), isTrue);

        // Second interactive fetch hits _memoryCache without re-decoding.
        final second = await store.fetchReadings('2026-07-15');
        expect(second, isA<ReadingsLoaded>());
        expect(decodeCalls, 1);
        expect(httpCalls, 7);
      },
    );

    test(
      'persist-only prefetch retains failed-write raw payload lazily and retries or serves interactively with zero extra HTTP',
      () async {
        final innerPrefs = await SharedPreferences.getInstance();
        var failDay17 = true;
        final fakePrefs = _FailingSetStringPrefs(
          innerPrefs,
          shouldFailKey: (k) => failDay17 && k == '${ReadingsStore.prefix}2026-07-17',
        );
        var httpCalls = 0;
        var decodeCalls = 0;
        final store = ReadingsStore(
          baseUrl: 'https://hosting.example',
          prefsProvider: () async => fakePrefs,
          onCacheDecode: (_) => decodeCalls++,
          client: MockClient((req) async {
            httpCalls++;
            final iso = req.url.pathSegments.last.replaceAll('.json', '');
            return http.Response.bytes(utf8.encode(jsonEncode({...hostingJson, 'date': iso})), 200);
          }),
        );

        final today = DateTime.utc(2026, 7, 15, 10, 0);
        expect(await store.prefetchForegroundWindow(todayCairo: today), isFalse);
        expect(httpCalls, 7);
        expect(decodeCalls, 0);
        expect(store.memoryCacheLength, 0);
        expect(store.unpersistedRawPayloadCount, 1);
        expect(await store.countCachedWindowDays(todayCairo: today), 6);

        // Retry without viewing day 17: persists from _unpersistedRawPayloads with 0 extra HTTP and 0 decodes.
        failDay17 = false;
        expect(await store.prefetchForegroundWindow(todayCairo: today), isTrue);
        expect(httpCalls, 7);
        expect(decodeCalls, 0);
        expect(store.memoryCacheLength, 0);
        expect(store.unpersistedRawPayloadCount, 0);
        expect(await store.countCachedWindowDays(todayCairo: today), 7);

        // Interactive fallback when a day is still unpersisted decodes lazily with 0 extra HTTP.
        SharedPreferences.setMockInitialValues({});
        final innerPrefs2 = await SharedPreferences.getInstance();
        final fakePrefs2 = _FailingSetStringPrefs(
          innerPrefs2,
          shouldFailKey: (k) => k == '${ReadingsStore.prefix}2026-07-17',
        );
        var httpCalls2 = 0;
        var decodeCalls2 = 0;
        final store2 = ReadingsStore(
          baseUrl: 'https://hosting.example',
          prefsProvider: () async => fakePrefs2,
          onCacheDecode: (_) => decodeCalls2++,
          client: MockClient((req) async {
            httpCalls2++;
            final iso = req.url.pathSegments.last.replaceAll('.json', '');
            return http.Response.bytes(utf8.encode(jsonEncode({...hostingJson, 'date': iso})), 200);
          }),
        );
        expect(await store2.prefetchForegroundWindow(todayCairo: today), isFalse);
        expect(store2.memoryCacheLength, 0);
        expect(store2.unpersistedRawPayloadCount, 1);
        final res = await store2.fetchReadings('2026-07-17');
        expect(res, isA<ReadingsLoaded>());
        expect((res as ReadingsLoaded).fromCache, isTrue);
        expect(res.persisted, isFalse);
        expect(httpCalls2, 7);
        expect(decodeCalls2, 1);
        expect(store2.isInMemoryCache('2026-07-17'), isTrue);
      },
    );

    test('persist-only prefetch rejects malformed non-object HTTP 200 Hosting payloads before persisting', () async {
      final store = ReadingsStore(
        baseUrl: 'https://hosting.example',
        client: MockClient((_) async => http.Response('<html><body>502 Bad Gateway</body></html>', 200)),
      );
      final today = DateTime.utc(2026, 7, 15, 10, 0);
      expect(await store.prefetchForegroundWindow(todayCairo: today, days: 1), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.get('${ReadingsStore.prefix}2026-07-15'), isNull);
      expect(store.memoryCacheLength, 0);
      expect(store.unpersistedRawPayloadCount, 0);
    });
  });
}
