import 'dart:async';
import 'dart:convert';

import 'package:church_portal/data/readings_store.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
      expect(await store404.listCachedDates(), isEmpty);

      final storeEmpty = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((req) async {
          if (req.url.host == 'hosting.example') return http.Response('Not Found', 404);
          return http.Response.bytes(utf8.encode(jsonEncode({'title': '', 'sections': []})), 200);
        }),
      );
      expect(await storeEmpty.fetchReadings('2026-12-21'), isA<ReadingsNotAvailable>());
      expect(await storeEmpty.listCachedDates(), isEmpty);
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

    test('Hosting 500 or timeout returns ReadingsNetworkError immediately without calling Katameros', () async {
      final hostsCalled = <String>[];
      final store500 = ReadingsStore(
        baseUrl: 'https://hosting.example',
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        client: MockClient((req) async {
          hostsCalled.add(req.url.host);
          return http.Response('Bad Gateway', 502);
        }),
      );
      expect(await store500.fetchReadings('2026-12-24'), isA<ReadingsNetworkError>());
      expect(hostsCalled, ['hosting.example']);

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

      // Memory cache also retains the fresh entry instead of reverting to stale disk cache.
      final memRes = await store.fetchReadings('2026-12-01');
      expect(memRes, isA<ReadingsLoaded>());
      expect((memRes as ReadingsLoaded).readings.titleAr, 'تذكار من القطمارس');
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
}
