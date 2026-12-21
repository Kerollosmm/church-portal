import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/config/app_config.dart';
import 'package:church_portal/data/app_updater_io.dart';
import 'package:church_portal/data/readings_store.dart';
import 'package:church_portal/data/synaxarium_source.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/media.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pagesOrigin = 'https://maximos-domadios-church.pages.dev';
const _pagesManifest = '$_pagesOrigin/app/android/version.json';
const _webAppManifest = 'https://maximos-domadios-church.web.app/app/android/version.json';
const _githubManifest = 'https://github.com/Kerollosmm/church-portal/releases/latest/download/version.json';

Map<String, dynamic> _sampleReadingDoc(String dateIso) => {
      'date': dateIso,
      'coptic': '12/4/1743',
      'titleAr': 'قراءات اليوم',
      'titleEn': 'Daily Readings',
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
    };

Map<String, dynamic> _sampleKatamerosPayload() => {
      'title': 'تذكار من القطمارس',
      'copticDate': '12/4/1743',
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

String _sampleManifestJson({int build = 25, String version = '1.6.0'}) => jsonEncode({
      'schema': 1,
      'version': version,
      'build': build,
      'minSupportedBuild': 1,
      'publishedAt': '2026-12-20T12:00:00Z',
      'notesAr': 'تحديث جديد',
      'notesEn': 'New update',
      'certSha256': '',
      'apks': {
        'arm64-v8a': {
          'url': 'https://example.com/church-portal-arm64.apk',
          'sha256': 'abc123',
          'size': 12345,
        },
      },
    });

typedef _ManifestResponder = Future<_FakeResponseData> Function(Uri uri);

class _FakeResponseData {
  final int statusCode;
  final String body;
  const _FakeResponseData(this.statusCode, this.body);
}

class _FakeHttpClient implements HttpClient {
  final _ManifestResponder _responder;
  @override
  Duration? connectionTimeout;

  _FakeHttpClient(this._responder);

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _FakeHttpClientRequest(url, _responder);

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientRequest implements HttpClientRequest {
  final Uri _url;
  final _ManifestResponder _responder;
  final _headers = _FakeHttpHeaders();

  _FakeHttpClientRequest(this._url, this._responder);

  @override
  HttpHeaders get headers => _headers;

  @override
  Future<HttpClientResponse> close() async {
    final data = await _responder(_url);
    return _FakeHttpClientResponse(data.statusCode, utf8.encode(data.body));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeHttpClientResponse extends Stream<List<int>> implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _bytes;

  _FakeHttpClientResponse(this.statusCode, this._bytes);

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      Stream<List<int>>.value(_bytes).listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void _registerOriginDefaultTests() {
  group('Unified non-web origin defaults', () {
    test('AppConfig, SynaxariumSource, ReadingsStore, and PlatformAppUpdater default to pages.dev', () async {
      final requestedUrls = <String>[];
      final readingsStore = ReadingsStore(
        client: MockClient((req) async {
          requestedUrls.add(req.url.toString());
          return http.Response.bytes(utf8.encode(jsonEncode(_sampleReadingDoc('2026-12-20'))), 200);
        }),
      );
      await readingsStore.fetchReadings('2026-12-20');

      final updater = PlatformAppUpdater();
      final factoryUpdater = createPlatformAppUpdater();

      expect(
        {
          'mediaDefault': kDefaultMediaSiteOrigin,
          'siteOrigin': AppConfig.siteOrigin,
          'siteOriginDefine': AppConfig.siteOriginDefine,
          'dataOrigin': AppConfig.dataOrigin,
          'synaxariumLiveUrl': SynaxariumSource.liveUrl,
          'synaxariumUrl': SynaxariumSource.url.toString(),
          'readingsUrl': requestedUrls.single,
          'updaterDefault': updater.defaultManifestUrl,
          'factoryDefault': factoryUpdater.defaultManifestUrl,
        },
        {
          'mediaDefault': _pagesOrigin,
          'siteOrigin': _pagesOrigin,
          'siteOriginDefine': _pagesOrigin,
          'dataOrigin': _pagesOrigin,
          'synaxariumLiveUrl': '$_pagesOrigin/data/today.json',
          'synaxariumUrl': '$_pagesOrigin/data/today.json',
          'readingsUrl': '$_pagesOrigin/data/readings/2026-12-20.json',
          'updaterDefault': _pagesManifest,
          'factoryDefault': _pagesManifest,
        },
      );
    });
  });
}

void _registerReadingsFallbackTests() {
  group('ReadingsStore 5xx/509 fallback behavior', () {
    test('HTTP 509 falls back to Tier 2 Firestore and caches result', () async {
      final requestedUrls = <String>[];
      var firestoreCalls = 0;
      final store = ReadingsStore(
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        firestoreReader: (dateIso) async {
          firestoreCalls++;
          return _sampleReadingDoc(dateIso);
        },
        client: MockClient((req) async {
          requestedUrls.add(req.url.toString());
          return http.Response('Bandwidth Limit Exceeded', 509);
        }),
      );

      final result = await store.fetchReadings('2026-12-20');
      expect(result, isA<ReadingsLoaded>());
      expect(firestoreCalls, 1);
      expect(requestedUrls, ['$_pagesOrigin/data/readings/2026-12-20.json']);
    });

    test('HTTP 503 with Firestore miss falls back to Tier 3 Katameros API', () async {
      final requestedHosts = <String>[];
      var firestoreCalls = 0;
      final store = ReadingsStore(
        katamerosApiBase: 'https://katameros.example/readings/gregorian',
        firestoreReader: (_) async {
          firestoreCalls++;
          return null;
        },
        client: MockClient((req) async {
          requestedHosts.add(req.url.host);
          if (req.url.host == 'katameros.example') {
            return http.Response.bytes(utf8.encode(jsonEncode(_sampleKatamerosPayload())), 200);
          }
          return http.Response('Service Unavailable', 503);
        }),
      );

      final result = await store.fetchReadings('2026-12-21');
      expect(result, isA<ReadingsLoaded>());
      expect(firestoreCalls, 1);
      expect(requestedHosts, ['maximos-domadios-church.pages.dev', 'katameros.example']);
    });

    test('offline flag and client socket exceptions return ReadingsNetworkError without falling through', () async {
      var firestoreCalls = 0;
      var httpCalls = 0;
      final offlineStore = ReadingsStore(
        isOffline: () => true,
        firestoreReader: (_) async {
          firestoreCalls++;
          return _sampleReadingDoc('2026-12-22');
        },
        client: MockClient((_) async {
          httpCalls++;
          return http.Response('ok', 200);
        }),
      );
      expect(await offlineStore.fetchReadings('2026-12-22'), isA<ReadingsNetworkError>());

      final socketStore = ReadingsStore(
        firestoreReader: (_) async {
          firestoreCalls++;
          return _sampleReadingDoc('2026-12-22');
        },
        client: MockClient((_) async {
          httpCalls++;
          throw const SocketException('Network is unreachable');
        }),
      );
      expect(await socketStore.fetchReadings('2026-12-22'), isA<ReadingsNetworkError>());
      expect(firestoreCalls, 0);
      expect(httpCalls, 1);
    });
  });
}

void _registerUpdaterFallbackTests() {
  group('PlatformAppUpdater multi-host manifest fallback', () {
    test('candidate list mirrors deploy.yml chain by default and honors explicit overrides', () {
      final defaultUpdater = PlatformAppUpdater();
      final customUpdater = PlatformAppUpdater(defaultManifestUrl: 'https://staging.example/version.json');

      expect(defaultUpdater.manifestCandidateUrls(), [_pagesManifest, _webAppManifest, _githubManifest]);
      expect(
        defaultUpdater.manifestCandidateUrls(manifestUrl: 'https://override.example/version.json'),
        ['https://override.example/version.json'],
      );
      expect(customUpdater.manifestCandidateUrls(), ['https://staging.example/version.json']);
    });

    test('falls back from pages.dev HTTP 509 to web.app and returns UpdateDecision', () async {
      final visited = <String>[];
      final updater = PlatformAppUpdater(
        clientFactory: () => _FakeHttpClient((uri) async {
          visited.add(uri.toString());
          if (uri.toString() == _pagesManifest) {
            return const _FakeResponseData(509, 'Bandwidth Limit Exceeded');
          }
          return _FakeResponseData(200, _sampleManifestJson(build: 25));
        }),
      );

      final decision = await updater.checkForUpdate(currentBuild: 17, installApkBuild: 25);
      expect(decision?.hasUpdate, isTrue);
      expect(decision?.targetBuild, 25);
      expect(visited, [_pagesManifest, _webAppManifest]);
    });

    test('falls back across pages.dev 509 and web.app 503 to GitHub Releases', () async {
      final visited = <String>[];
      final updater = PlatformAppUpdater(
        clientFactory: () => _FakeHttpClient((uri) async {
          visited.add(uri.toString());
          if (uri.toString() == _githubManifest) {
            return _FakeResponseData(200, _sampleManifestJson(build: 30, version: '1.7.0'));
          }
          return const _FakeResponseData(503, 'Unavailable');
        }),
      );

      final decision = await updater.checkForUpdate(currentBuild: 17, installApkBuild: 30);
      expect(decision?.hasUpdate, isTrue);
      expect(decision?.targetBuild, 30);
      expect(visited, [_pagesManifest, _webAppManifest, _githubManifest]);
    });

    test('falls back within timeout budget when primary host stalls', () async {
      final visited = <String>[];
      final updater = PlatformAppUpdater(
        timeout: const Duration(milliseconds: 240),
        clientFactory: () => _FakeHttpClient((uri) async {
          visited.add(uri.toString());
          if (uri.toString() == _pagesManifest) {
            await Completer<void>().future;
          }
          return _FakeResponseData(200, _sampleManifestJson(build: 28));
        }),
      );

      final stopwatch = Stopwatch()..start();
      final decision = await updater.checkForUpdate(currentBuild: 17, installApkBuild: 28);
      stopwatch.stop();

      expect(decision?.hasUpdate, isTrue);
      expect(decision?.targetBuild, 28);
      expect(visited, [_pagesManifest, _webAppManifest]);
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  _registerOriginDefaultTests();
  _registerReadingsFallbackTests();
  _registerUpdaterFallbackTests();
}
