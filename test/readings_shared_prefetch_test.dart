import 'dart:async';
import 'dart:convert';

import 'package:church_portal/core/connectivity_env.dart';
import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/deferred_chunk_loader.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/readings_store.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/data/synaxarium_source.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/state/notify_bootstrap_io.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/state/readings_providers.dart';
import 'package:church_portal/ui/pages/readings_page.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';

Future<List<String>> _cachedReadingDates() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs
      .getKeys()
      .where((k) => k.startsWith(ReadingsStore.prefix))
      .map((k) => k.substring(ReadingsStore.prefix.length))
      .toList()
    ..sort();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  _registerOfflineFailFastTests();
  _registerCombinedDeadlineTests();
  _registerSharedProviderTests();
  _registerIdlePrefetchWindowTest();
  _registerIdlePrefetchRecoveryTests();
  _registerSynaxariumOfflineAndPrefetchTests();
  _registerSynaxariumReconnectTests();
  _registerSynaxariumMidFlightReconnectTest();
  _registerSynaxariumPendingSuccessTest();
  _registerSynaxariumPendingEmptyTest();
  _registerReadingsPageCacheRetentionTest();
  _registerReadingsPageErrorActionTests();
  _registerReadingsPageErrorLayoutTest();
}

Map<String, dynamic> _sampleReadingJson(String dateIso, {String titleAr = 'قراءات اليوم'}) => {
      'date': dateIso,
      'coptic': '21/3/1743',
      'titleAr': titleAr,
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

class _FakeConnectivityEnv extends ConnectivityEnv {
  bool _online;
  final _ctrl = StreamController<bool>.broadcast();

  _FakeConnectivityEnv([this._online = true]);

  @override
  bool get isOnline => _online;

  @override
  Future<bool> checkOnline() async => _online;

  @override
  Stream<bool> get onOnlineChanged => _ctrl.stream;

  void setOnline(bool next) {
    _online = next;
    _ctrl.add(next);
  }

  void dispose() => unawaited(_ctrl.close());
}

class _LiveSeedRepository extends SeedRepository {
  _LiveSeedRepository(super.seed);

  @override
  bool get isLive => true;
}

class _MinimalSeedData extends SeedData {
  _MinimalSeedData() : super({'settings': const <String, dynamic>{}});
}

ReadingsStore _makeStore({
  required http.Client client,
  bool Function()? isOffline,
}) =>
    ReadingsStore(
      baseUrl: 'https://hosting.example',
      katamerosApiBase: 'https://katameros.example/readings/gregorian',
      client: client,
      isOffline: isOffline,
    );

void _registerOfflineFailFastTests() {
  group('ReadingsStore offline fail-fast', () {
    test('returns ReadingsNetworkError immediately with 0 HTTP calls when offline and uncached', () async {
      var httpCalls = 0;
      final store = _makeStore(
        isOffline: () => true,
        client: MockClient((_) async {
          httpCalls++;
          return http.Response('ok', 200);
        }),
      );

      final res = await store.fetchReadings('2026-12-10');
      expect(res, isA<ReadingsNetworkError>());
      expect(httpCalls, 0);
    });

    test('serves cached readings and falls back to cache on forceFetch when offline', () async {
      SharedPreferences.setMockInitialValues({
        '${ReadingsStore.prefix}2026-12-10': jsonEncode(_sampleReadingJson('2026-12-10')),
      });
      var httpCalls = 0;
      final store = _makeStore(
        isOffline: () => true,
        client: MockClient((_) async {
          httpCalls++;
          return http.Response('error', 500);
        }),
      );

      final cachedRes = await store.fetchReadings('2026-12-10');
      final forcedRes = await store.fetchReadings('2026-12-10', forceFetch: true);
      expect(cachedRes, isA<ReadingsLoaded>());
      expect((forcedRes as ReadingsLoaded).fromCache, isTrue);
      expect(httpCalls, 0);
    });
  });
}

void _registerCombinedDeadlineTests() {
  group('ReadingsStore combined deadline', () {
    test('enforces a single 8s combined deadline across slow Hosting 404 and hanging Katameros', () {
      fakeAsync((async) {
        final katamerosHang = Completer<http.Response>();
        final hosts = <String>[];
        final store = _makeStore(
          client: MockClient((req) async {
            hosts.add(req.url.host);
            if (req.url.host == 'hosting.example') {
              await Future<void>.delayed(const Duration(seconds: 5));
              return http.Response('Not Found', 404);
            }
            return katamerosHang.future;
          }),
        );

        ReadingsFetchResult? out;
        store.fetchReadings('2026-12-11').then((v) => out = v);

        async.elapse(const Duration(seconds: 7, milliseconds: 900));
        expect(out, isNull);

        async.elapse(const Duration(milliseconds: 200));
        expect(out, isA<ReadingsNetworkError>());
        expect(hosts, ['hosting.example', 'katameros.example']);
      });
    });

    test('never starts Katameros fallback if Hosting 404 arrives after combined deadline', () {
      fakeAsync((async) {
        final hostingLate = Completer<http.Response>();
        final hosts = <String>[];
        final store = _makeStore(
          client: MockClient((req) {
            hosts.add(req.url.host);
            return hostingLate.future;
          }),
        );

        ReadingsFetchResult? out;
        store.fetchReadings('2026-12-12').then((v) => out = v);
        async.elapse(const Duration(seconds: 8, milliseconds: 50));
        expect(out, isA<ReadingsNetworkError>());

        hostingLate.complete(http.Response('Not Found', 404));
        async.flushMicrotasks();
        expect(hosts, ['hosting.example']);
      });
    });
  });
}

class _RecordedPeriodicTask {
  final String uniqueName;
  final String taskName;
  final Duration? frequency;
  final Constraints? constraints;
  final ExistingPeriodicWorkPolicy? existingWorkPolicy;

  const _RecordedPeriodicTask({
    required this.uniqueName,
    required this.taskName,
    required this.frequency,
    required this.constraints,
    required this.existingWorkPolicy,
  });
}

class _FakeWorkmanager implements Workmanager {
  final List<_RecordedPeriodicTask> periodicTasks = [];
  bool initialized = false;

  @override
  Future<void> initialize(
    Function callbackDispatcher, {
    bool isInDebugMode = false,
  }) async {
    initialized = true;
  }

  @override
  Future<void> registerPeriodicTask(
    String uniqueName,
    String taskName, {
    Duration? frequency,
    Duration? flexInterval,
    String? tag,
    ExistingPeriodicWorkPolicy? existingWorkPolicy,
    Duration? initialDelay,
    Constraints? constraints,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    Map<String, dynamic>? inputData,
    ForegroundServiceConfig? foregroundServiceConfig,
  }) async {
    periodicTasks.add(
      _RecordedPeriodicTask(
        uniqueName: uniqueName,
        taskName: taskName,
        frequency: frequency,
        constraints: constraints,
        existingWorkPolicy: existingWorkPolicy,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void _registerSharedProviderTests() {
  group('readingsStoreProvider lifecycle and connectivity', () {
    test('retains a single instance across connectivity toggles while updating isOffline live', () async {
      final env = _FakeConnectivityEnv(true);
      final container = ProviderContainer(
        overrides: [connectivityEnvProvider.overrideWithValue(env)],
      );
      addTearDown(() {
        container.dispose();
        env.dispose();
      });

      container.listen(readingsStoreProvider, (_, _) {});
      final first = container.read(readingsStoreProvider);
      expect(first.isOffline?.call(), isFalse);

      env.setOnline(false);
      await Future<void>.delayed(Duration.zero);
      final second = container.read(readingsStoreProvider);
      expect(identical(first, second), isTrue);
      expect(second.isOffline?.call(), isTrue);

      env.setOnline(true);
      await Future<void>.delayed(Duration.zero);
      expect(second.isOffline?.call(), isFalse);
    });

    test('shouldRunForegroundReadingsPrefetch matches web, iOS, and Android', () {
      const cases = [
        (isWeb: true, platform: TargetPlatform.android, expected: true),
        (isWeb: true, platform: TargetPlatform.iOS, expected: true),
        (isWeb: false, platform: TargetPlatform.iOS, expected: true),
        (isWeb: false, platform: TargetPlatform.android, expected: true),
        (isWeb: false, platform: TargetPlatform.linux, expected: false),
        (isWeb: false, platform: TargetPlatform.macOS, expected: false),
        (isWeb: false, platform: TargetPlatform.windows, expected: false),
      ];
      for (final c in cases) {
        expect(
          shouldRunForegroundReadingsPrefetch(isWeb: c.isWeb, platform: c.platform),
          c.expected,
          reason: 'isWeb=${c.isWeb}, platform=${c.platform}',
        );
      }
    });

    test('registerAndroidBackgroundWorkWith registers readings prefetch with NetworkType.connected and update policy',
        () async {
      final wm = _FakeWorkmanager();
      await registerAndroidBackgroundWorkWith(wm);

      expect(wm.initialized, isTrue);
      final readingsTask = wm.periodicTasks.firstWhere((t) => t.taskName == readingsPrefetchTaskName);
      expect(readingsTask.uniqueName, readingsPrefetchUniqueName);
      expect(readingsTask.frequency, const Duration(hours: 24));
      expect(readingsTask.constraints?.networkType, NetworkType.connected);
      expect(readingsTask.constraints?.requiresBatteryNotLow, isTrue);
      expect(readingsTask.existingWorkPolicy, ExistingPeriodicWorkPolicy.update);
    });
  });
}

ProviderContainer _makePrefetchContainer({
  required _FakeConnectivityEnv env,
  required ReadingsStore store,
  required Future<void> Function() idleGate,
}) {
  final fixedToday = CairoTime.at(2026, 12, 10, 10 * 60);
  final container = ProviderContainer(
    overrides: [
      connectivityEnvProvider.overrideWithValue(env),
      repositoryProvider.overrideWithValue(_LiveSeedRepository(_MinimalSeedData())),
      readingsStoreProvider.overrideWithValue(store),
      readingsPrefetchPlatformSupportedProvider.overrideWithValue(true),
      readingsPrefetchIdleGateProvider.overrideWithValue(idleGate),
      cairoDateProvider.overrideWithValue(CairoTime.startOfDay(fixedToday)),
    ],
  );
  addTearDown(() {
    container.dispose();
    env.dispose();
  });
  return container;
}

void _registerIdlePrefetchWindowTest() {
  test('readingsIdlePrefetchProvider waits for idle gate, fetches 7 Cairo days, prunes < yesterday, and throttles',
      () async {
    SharedPreferences.setMockInitialValues({
      '${ReadingsStore.prefix}2026-12-08': jsonEncode(_sampleReadingJson('2026-12-08')),
      '${ReadingsStore.prefix}2026-12-09': jsonEncode(_sampleReadingJson('2026-12-09')),
    });
    final idleGate = Completer<void>();
    final requestedDates = <String>[];
    final store = _makeStore(
      client: MockClient((req) async {
        final date = req.url.pathSegments.last.replaceAll('.json', '');
        requestedDates.add(date);
        return http.Response.bytes(utf8.encode(jsonEncode(_sampleReadingJson(date))), 200);
      }),
    );
    final container = _makePrefetchContainer(
      env: _FakeConnectivityEnv(true),
      store: store,
      idleGate: () => idleGate.future,
    );

    final future = container.read(readingsIdlePrefetchProvider.future);
    await Future<void>.delayed(Duration.zero);
    expect(requestedDates, isEmpty);

    idleGate.complete();
    expect(await future, isTrue);
    const expectedWindow = [
      '2026-12-10',
      '2026-12-11',
      '2026-12-12',
      '2026-12-13',
      '2026-12-14',
      '2026-12-15',
      '2026-12-16',
    ];
    expect(requestedDates, unorderedEquals(expectedWindow));
    expect(await _cachedReadingDates(), ['2026-12-09', ...expectedWindow]);

    // Same Cairo day: throttled with zero additional HTTP calls.
    final fixedToday = CairoTime.at(2026, 12, 10, 10 * 60);
    expect(await store.prefetchForegroundWindow(todayCairo: fixedToday), isFalse);
    expect(requestedDates, hasLength(7));

    // Next Cairo day: runs again and prunes 2026-12-09.
    final nextDay = CairoTime.at(2026, 12, 11, 8 * 60);
    expect(await store.prefetchForegroundWindow(todayCairo: nextDay), isTrue);
    expect(requestedDates.last, '2026-12-17');
    expect(await _cachedReadingDates(), [...expectedWindow, '2026-12-17']);
  });
}

void _registerIdlePrefetchRecoveryTests() {
  group('readingsIdlePrefetchProvider offline recovery and failure safety', () {
    test('skips when offline and runs when connectivity recovers', () async {
      final requestedDates = <String>[];
      final env = _FakeConnectivityEnv(false);
      final store = _makeStore(
        isOffline: () => !env.isOnline,
        client: MockClient((req) async {
          final date = req.url.pathSegments.last.replaceAll('.json', '');
          requestedDates.add(date);
          return http.Response.bytes(utf8.encode(jsonEncode(_sampleReadingJson(date))), 200);
        }),
      );
      final container = _makePrefetchContainer(
        env: env,
        store: store,
        idleGate: () async {},
      );

      container.listen(readingsIdlePrefetchProvider, (_, _) {});
      expect(await container.read(readingsIdlePrefetchProvider.future), isFalse);
      expect(requestedDates, isEmpty);

      env.setOnline(true);
      await Future<void>.delayed(Duration.zero);
      expect(await container.read(readingsIdlePrefetchProvider.future), isTrue);
      expect(
        requestedDates,
        unorderedEquals([
          '2026-12-10',
          '2026-12-11',
          '2026-12-12',
          '2026-12-13',
          '2026-12-14',
          '2026-12-15',
          '2026-12-16',
        ]),
      );
    });

    test('does not stamp throttle key or prune when network fails mid-prefetch', () async {
      SharedPreferences.setMockInitialValues({
        '${ReadingsStore.prefix}2026-12-08': jsonEncode(_sampleReadingJson('2026-12-08')),
      });
      final store = _makeStore(
        client: MockClient((_) async => http.Response('error', 500)),
      );
      final fixedToday = CairoTime.at(2026, 12, 10, 10 * 60);

      expect(await store.prefetchForegroundWindow(todayCairo: fixedToday), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(ReadingsStore.lastForegroundPrefetchKey), isNull);
      expect(await _cachedReadingDates(), ['2026-12-08']);
    });

    test('triggers stale-chunk reload, reports to Sentry, and returns false when readings_providers.loadLibrary fails',
        () async {
      final captured = <(Object, Map<String, String>)>[];
      final reloadCalls = <Object>[];
      ErrorReporting.debugSink = (err, _, tags) => captured.add((err, tags));
      addTearDown(() {
        ErrorReporting.debugSink = null;
        debugLoadHeadlessDeferredChunkOverride = null;
        debugReloadHeadlessDeferredChunkOverride = null;
      });

      final staleErr = DeferredLoadException('part main.dart.js_22.part.js not loaded');
      debugLoadHeadlessDeferredChunkOverride = (section, _) async {
        expect(section, 'readings_prefetch');
        throw staleErr;
      };
      debugReloadHeadlessDeferredChunkOverride = (e) {
        reloadCalls.add(e);
        return true;
      };

      final store = _makeStore(client: MockClient((_) async => http.Response('unexpected', 500)));
      final container1 = _makePrefetchContainer(
        env: _FakeConnectivityEnv(true),
        store: store,
        idleGate: () async {},
      );
      expect(await container1.read(readingsIdlePrefetchProvider.future), isFalse);
      expect(reloadCalls, [same(staleErr)]);
      expect(captured, hasLength(1));
      expect(captured.single.$2['section'], 'readings_prefetch');
      expect(captured.single.$2['source'], 'deferred_chunk_reload');

      // Reload suppressed -> reports source: deferred_chunk and returns false gracefully.
      captured.clear();
      reloadCalls.clear();
      debugReloadHeadlessDeferredChunkOverride = (e) {
        reloadCalls.add(e);
        return false;
      };

      final container2 = _makePrefetchContainer(
        env: _FakeConnectivityEnv(true),
        store: store,
        idleGate: () async {},
      );
      expect(await container2.read(readingsIdlePrefetchProvider.future), isFalse);
      expect(reloadCalls, [same(staleErr)]);
      expect(captured, hasLength(1));
      expect(captured.single.$2['section'], 'readings_prefetch');
      expect(captured.single.$2['source'], 'deferred_chunk');
    });
  });
}

void _registerSynaxariumOfflineAndPrefetchTests() {
  group('synaxariumProvider offline SeedRepository boot & foreground idle prefetch', () {
    tearDown(ContentReady.resetForTest);

    test('synaxariumProvider returns cached today.json on offline cold boot with SeedRepository (isLive == false)',
        () async {
      final fixedNow = CairoTime.at(2026, 12, 10, 10 * 60);
      SharedPreferences.setMockInitialValues({
        SynaxariumSource.storeKey: jsonEncode({
          'days': {
            '2026-12-10': {
              'ar': ['تذكار القديس مكسيموس'],
              'en': ['Commemoration of St. Maximus'],
            },
          },
        }),
      });
      ContentReady.signal();

      final env = _FakeConnectivityEnv(false);
      final container = ProviderContainer(
        overrides: [
          connectivityEnvProvider.overrideWithValue(env),
          repositoryProvider.overrideWithValue(SeedRepository(_MinimalSeedData())),
          nowProvider.overrideWith((_) => Stream.value(fixedNow.toUtc())),
          cairoDateProvider.overrideWithValue(CairoTime.startOfDay(fixedNow)),
        ],
      );
      addTearDown(() {
        container.dispose();
        env.dispose();
      });

      final data = await container.read(synaxariumProvider.future);
      final day = data.dayOf(DateTime(2026, 12, 10));
      expect(day, isNotNull);
      expect(day!.ar, ['تذكار القديس مكسيموس']);
      expect(day.en, ['Commemoration of St. Maximus']);
    });

    test('synaxariumProvider skips Firestore fallback when !isLive even if Hosting lacks requested date', () async {
      final fixedNow = CairoTime.at(2026, 12, 10, 10 * 60);
      ContentReady.signal();

      final env = _FakeConnectivityEnv(true);
      final container = ProviderContainer(
        overrides: [
          connectivityEnvProvider.overrideWithValue(env),
          repositoryProvider.overrideWithValue(SeedRepository(_MinimalSeedData())),
          nowProvider.overrideWith((_) => Stream.value(fixedNow.toUtc())),
          cairoDateProvider.overrideWithValue(CairoTime.startOfDay(fixedNow)),
        ],
      );
      addTearDown(() {
        container.dispose();
        env.dispose();
      });

      final data = await http.runWithClient(
        () => container.read(synaxariumProvider.future),
        () => MockClient((_) async => http.Response.bytes(
              utf8.encode(jsonEncode({
                'days': {
                  '2026-12-09': {
                    'ar': ['تذكار الأمس'],
                    'en': ['Yesterday'],
                  },
                },
              })),
              200,
            )),
      );

      expect(data.days.keys.toSet(), {'2026-12-09'});
    });

    test('synaxariumProvider waits for ContentReady on web and resolves without signal off-web', () async {
      final fixedNow = CairoTime.at(2026, 12, 10, 10 * 60);
      SharedPreferences.setMockInitialValues({
        SynaxariumSource.storeKey: jsonEncode({
          'days': {
            '2026-12-10': {
              'ar': ['تذكار القديس مكسيموس'],
              'en': ['Commemoration of St. Maximus'],
            },
          },
        }),
      });

      // Off-web: resolves without ContentReady.signal().
      ContentReady.resetForTest();
      final offWebEnv = _FakeConnectivityEnv(false);
      final offWebContainer = ProviderContainer(
        overrides: [
          connectivityEnvProvider.overrideWithValue(offWebEnv),
          repositoryProvider.overrideWithValue(SeedRepository(_MinimalSeedData())),
          nowProvider.overrideWith((_) => Stream.value(fixedNow.toUtc())),
          cairoDateProvider.overrideWithValue(CairoTime.startOfDay(fixedNow)),
        ],
      );
      addTearDown(() {
        offWebContainer.dispose();
        offWebEnv.dispose();
      });
      final offWebData = await offWebContainer.read(synaxariumProvider.future);
      expect(offWebData.dayOf(DateTime(2026, 12, 10)), isNotNull);

      // On web: waits for ContentReady.signal() before loading.
      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = true;
      final webEnv = _FakeConnectivityEnv(false);
      final webContainer = ProviderContainer(
        overrides: [
          connectivityEnvProvider.overrideWithValue(webEnv),
          repositoryProvider.overrideWithValue(SeedRepository(_MinimalSeedData())),
          nowProvider.overrideWith((_) => Stream.value(fixedNow.toUtc())),
          cairoDateProvider.overrideWithValue(CairoTime.startOfDay(fixedNow)),
        ],
      );
      addTearDown(() {
        webContainer.dispose();
        webEnv.dispose();
      });

      var completed = false;
      final webFuture = webContainer.read(synaxariumProvider.future).then((data) {
        completed = true;
        return data;
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(completed, isFalse);

      ContentReady.signal();
      final webData = await webFuture;
      expect(completed, isTrue);
      expect(webData.dayOf(DateTime(2026, 12, 10)), isNotNull);
    });

    test('readingsIdlePrefetchProvider warms SynaxariumSource and isolates Synaxarium failures', () async {
      final requestedDates = <String>[];
      final store = _makeStore(
        client: MockClient((req) async {
          final date = req.url.pathSegments.last.replaceAll('.json', '');
          requestedDates.add(date);
          return http.Response.bytes(utf8.encode(jsonEncode(_sampleReadingJson(date))), 200);
        }),
      );
      final container = _makePrefetchContainer(
        env: _FakeConnectivityEnv(true),
        store: store,
        idleGate: () async {},
      );

      var synaxariumGets = 0;
      final ok = await http.runWithClient(
        () => container.read(readingsIdlePrefetchProvider.future),
        () => MockClient((req) async {
          synaxariumGets++;
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'days': {
                '2026-12-10': {
                  'ar': ['تذكار اليوم'],
                  'en': ['Today'],
                },
              },
            })),
            200,
          );
        }),
      );

      expect(ok, isTrue);
      expect(
        requestedDates,
        unorderedEquals([
          '2026-12-10',
          '2026-12-11',
          '2026-12-12',
          '2026-12-13',
          '2026-12-14',
          '2026-12-15',
          '2026-12-16',
        ]),
      );
      expect(synaxariumGets, 1);
      final prefs = await SharedPreferences.getInstance();
      final cachedSynax = SynaxariumSource.parse(prefs.getString(SynaxariumSource.storeKey) ?? '');
      expect(cachedSynax.dayOf(DateTime(2026, 12, 10))?.ar, ['تذكار اليوم']);

      // Failure isolation: Synaxarium HTTP error does not fail Katameros prefetch.
      SharedPreferences.setMockInitialValues({});
      final store2 = _makeStore(
        client: MockClient((req) async {
          final date = req.url.pathSegments.last.replaceAll('.json', '');
          return http.Response.bytes(utf8.encode(jsonEncode(_sampleReadingJson(date))), 200);
        }),
      );
      final container2 = _makePrefetchContainer(
        env: _FakeConnectivityEnv(true),
        store: store2,
        idleGate: () async {},
      );
      final okWithSynaxFailure = await http.runWithClient(
        () => container2.read(readingsIdlePrefetchProvider.future),
        () => MockClient((_) async => throw http.ClientException('network down')),
      );
      expect(okWithSynaxFailure, isTrue);
      expect(await _cachedReadingDates(), [
        '2026-12-10',
        '2026-12-11',
        '2026-12-12',
        '2026-12-13',
        '2026-12-14',
        '2026-12-15',
        '2026-12-16',
      ]);
    });

    test('readingsIdlePrefetchProvider skips Synaxarium load when synaxariumProvider already covers today', () async {
      SynaxariumSource.resetCacheForTest();
      addTearDown(SynaxariumSource.resetCacheForTest);
      ContentReady.signal();

      var parseCalls = 0;
      SynaxariumSource.onParseForTest = () => parseCalls++;

      var synaxGets = 0;
      final store = _makeStore(
        client: MockClient((req) async {
          final date = req.url.pathSegments.last.replaceAll('.json', '');
          return http.Response.bytes(utf8.encode(jsonEncode(_sampleReadingJson(date))), 200);
        }),
      );
      final container = _makeSynaxariumContainer(
        env: _FakeConnectivityEnv(true),
        store: store,
        idleGate: () async {},
      );

      await http.runWithClient(
        () async {
          final synax = await container.read(synaxariumProvider.future);
          expect(synax.dayOf(DateTime(2026, 12, 10))?.ar, ['تذكار القديس مكسيموس']);
          expect(synaxGets, 1);
          expect(parseCalls, 1);

          final ok = await container.read(readingsIdlePrefetchProvider.future);
          expect(ok, isTrue);
          expect(synaxGets, 1);
          expect(parseCalls, 1);
        },
        () => MockClient((_) async {
          synaxGets++;
          return http.Response.bytes(
            utf8.encode(jsonEncode(_sampleSynaxariumJson('2026-12-10'))),
            200,
          );
        }),
      );
    });
  });
}

Map<String, dynamic> _sampleSynaxariumJson(String dateIso) => {
      'days': {
        dateIso: {
          'ar': ['تذكار القديس مكسيموس'],
          'en': ['Commemoration of St. Maximus'],
        },
      },
    };

ProviderContainer _makeSynaxariumContainer({
  required _FakeConnectivityEnv env,
  ReadingsStore? store,
  bool prefetchSupported = true,
  Future<void> Function()? idleGate,
}) {
  final fixedNow = CairoTime.at(2026, 12, 10, 10 * 60);
  final container = ProviderContainer(
    overrides: [
      connectivityEnvProvider.overrideWithValue(env),
      repositoryProvider.overrideWithValue(_LiveSeedRepository(_MinimalSeedData())),
      nowProvider.overrideWith((_) => Stream.value(fixedNow.toUtc())),
      cairoDateProvider.overrideWithValue(CairoTime.startOfDay(fixedNow)),
      readingsPrefetchPlatformSupportedProvider.overrideWithValue(prefetchSupported),
      if (store != null) readingsStoreProvider.overrideWithValue(store),
      if (idleGate != null) readingsPrefetchIdleGateProvider.overrideWithValue(idleGate),
    ],
  );
  addTearDown(() {
    container.dispose();
    env.dispose();
  });
  return container;
}

void _registerSynaxariumReconnectTests() {
  group('synaxariumProvider reconnect refresh', () {
    tearDown(ContentReady.resetForTest);

    test('refreshes from empty to populated after offline cold boot reconnect with prefetch active', () async {
      ContentReady.signal();
      final env = _FakeConnectivityEnv(false);
      final store = _makeStore(
        isOffline: () => !env.isOnline,
        client: MockClient((req) async {
          final date = req.url.pathSegments.last.replaceAll('.json', '');
          return http.Response.bytes(utf8.encode(jsonEncode(_sampleReadingJson(date))), 200);
        }),
      );

      await http.runWithClient(
        () async {
          final container = _makeSynaxariumContainer(env: env, store: store, idleGate: () async {});
          container.listen(synaxariumProvider, (_, _) {});
          container.listen(readingsIdlePrefetchProvider, (_, _) {});
          expect((await container.read(synaxariumProvider.future)).dayOf(DateTime(2026, 12, 10)), isNull);
          expect(await container.read(readingsIdlePrefetchProvider.future), isFalse);

          env.setOnline(true);
          await Future<void>.delayed(Duration.zero);
          expect(await container.read(readingsIdlePrefetchProvider.future), isTrue);
          final refreshed = await container.read(synaxariumProvider.future);
          expect(refreshed.dayOf(DateTime(2026, 12, 10))?.ar, ['تذكار القديس مكسيموس']);
        },
        () => MockClient((_) async => http.Response.bytes(
              utf8.encode(jsonEncode(_sampleSynaxariumJson('2026-12-10'))),
              200,
            )),
      );
    });

    test('readingsIdlePrefetchProvider invalidates empty synaxariumProvider without extra HTTP fetch', () async {
      ContentReady.signal();
      final env = _FakeConnectivityEnv(true);
      final idleGate = Completer<void>();
      final store = _makeStore(
        client: MockClient((req) async {
          final date = req.url.pathSegments.last.replaceAll('.json', '');
          return http.Response.bytes(utf8.encode(jsonEncode(_sampleReadingJson(date))), 200);
        }),
      );

      var synaxGets = 0;
      await http.runWithClient(
        () async {
          final container = _makeSynaxariumContainer(env: env, store: store, idleGate: () => idleGate.future);
          container.listen(synaxariumProvider, (_, _) {});
          container.listen(readingsIdlePrefetchProvider, (_, _) {});

          // Initial fetch fails so synaxariumProvider resolves empty while online.
          expect((await container.read(synaxariumProvider.future)).dayOf(DateTime(2026, 12, 10)), isNull);
          expect(synaxGets, 1);

          // Prefetch warms today.json (2nd HTTP call) and invalidates synaxariumProvider -> reads cache (0 extra calls).
          idleGate.complete();
          expect(await container.read(readingsIdlePrefetchProvider.future), isTrue);
          final refreshed = await container.read(synaxariumProvider.future);
          expect(refreshed.dayOf(DateTime(2026, 12, 10))?.ar, ['تذكار القديس مكسيموس']);
          expect(synaxGets, 2);
        },
        () => MockClient((_) async {
          synaxGets++;
          if (synaxGets == 1) return http.Response('error', 500);
          return http.Response.bytes(
            utf8.encode(jsonEncode(_sampleSynaxariumJson('2026-12-10'))),
            200,
          );
        }),
      );
    });

    test('refreshes on offline-to-online reconnect even when readingsIdlePrefetchProvider is disabled', () async {
      ContentReady.signal();
      final env = _FakeConnectivityEnv(false);

      var synaxGets = 0;
      await http.runWithClient(
        () async {
          final container = _makeSynaxariumContainer(env: env, prefetchSupported: false);
          container.listen(synaxariumProvider, (_, _) {});

          expect((await container.read(synaxariumProvider.future)).dayOf(DateTime(2026, 12, 10)), isNull);
          expect(synaxGets, 0);

          env.setOnline(true);
          await Future<void>.delayed(Duration.zero);
          final refreshed = await container.read(synaxariumProvider.future);
          expect(refreshed.dayOf(DateTime(2026, 12, 10))?.ar, ['تذكار القديس مكسيموس']);
          expect(synaxGets, 1);

          // Going offline then online again must not re-fetch when date is already cached.
          env.setOnline(false);
          await Future<void>.delayed(Duration.zero);
          env.setOnline(true);
          await Future<void>.delayed(Duration.zero);
          final afterFlap = await container.read(synaxariumProvider.future);
          expect(afterFlap.dayOf(DateTime(2026, 12, 10))?.ar, ['تذكار القديس مكسيموس']);
          expect(synaxGets, 1);
        },
        () => MockClient((_) async {
          synaxGets++;
          return http.Response.bytes(
            utf8.encode(jsonEncode(_sampleSynaxariumJson('2026-12-10'))),
            200,
          );
        }),
      );
    });
  });
}

void _registerSynaxariumMidFlightReconnectTest() {
  test('synaxariumProvider recovers when reconnect fires while initial load is still in-flight', () async {
    addTearDown(ContentReady.resetForTest);
    ContentReady.signal();
    final env = _FakeConnectivityEnv(false);
    var synaxGets = 0;
    await http.runWithClient(
      () async {
        final container = _makeSynaxariumContainer(env: env, prefetchSupported: false);
        container.listen(nowProvider, (_, _) {});
        await container.read(nowProvider.future);
        container.listen(synaxariumProvider, (_, _) {});
        // Flip online while initial load is in-flight; provider must not get stuck empty.
        env.setOnline(true);
        await Future<void>.delayed(Duration.zero);
        final first = await container.read(synaxariumProvider.future);
        if (first.dayOf(DateTime(2026, 12, 10)) == null) {
          await Future<void>.delayed(Duration.zero);
        }
        final refreshed = await container.read(synaxariumProvider.future);
        expect(refreshed.dayOf(DateTime(2026, 12, 10))?.ar, ['تذكار القديس مكسيموس']);
        expect(synaxGets, 1);
      },
      () => MockClient((_) async {
        synaxGets++;
        return http.Response.bytes(
          utf8.encode(jsonEncode(_sampleSynaxariumJson('2026-12-10'))),
          200,
        );
      }),
    );
  });
}

ReadingsStore _makeOkReadingsStore() => _makeStore(
      client: MockClient((req) async {
        final date = req.url.pathSegments.last.replaceAll('.json', '');
        return http.Response.bytes(utf8.encode(jsonEncode(_sampleReadingJson(date))), 200);
      }),
    );

void _registerSynaxariumPendingSuccessTest() {
  test('readingsIdlePrefetchProvider does not dispose a pending synaxariumProvider load that later succeeds', () async {
    addTearDown(ContentReady.resetForTest);
    ContentReady.signal();
    final pendingSynax = Completer<http.Response>();
    var synaxGets = 0;
    await http.runWithClient(
      () async {
        final container = _makeSynaxariumContainer(
          env: _FakeConnectivityEnv(true),
          store: _makeOkReadingsStore(),
          idleGate: () async {},
        );
        container.listen(nowProvider, (_, _) {});
        await container.read(nowProvider.future);
        container.listen(synaxariumProvider, (_, _) {});
        await Future<void>.delayed(Duration.zero);
        expect(synaxGets, 1);
        expect(container.read(synaxariumProvider).isLoading, isTrue);

        expect(await container.read(readingsIdlePrefetchProvider.future), isTrue);
        expect(synaxGets, 2);
        // Clear cache to simulate unavailable/failed prefs persistence; a premature
        // replacement load would hit the 500 below instead of recovering from cache.
        await (await SharedPreferences.getInstance()).remove(SynaxariumSource.storeKey);

        pendingSynax.complete(
          http.Response.bytes(utf8.encode(jsonEncode(_sampleSynaxariumJson('2026-12-10'))), 200),
        );
        final resolved = await container.read(synaxariumProvider.future);
        await Future<void>.delayed(Duration.zero);
        expect(resolved.dayOf(DateTime(2026, 12, 10))?.ar, ['تذكار القديس مكسيموس']);
        expect(synaxGets, 2);
      },
      () => MockClient((_) {
        synaxGets++;
        if (synaxGets == 1) return pendingSynax.future;
        if (synaxGets == 2) {
          return Future.value(
            http.Response.bytes(utf8.encode(jsonEncode(_sampleSynaxariumJson('2026-12-10'))), 200),
          );
        }
        return Future.value(http.Response('error', 500));
      }),
    );
  });
}

void _registerSynaxariumPendingEmptyTest() {
  test('readingsIdlePrefetchProvider invalidates pending synaxariumProvider after it settles empty', () async {
    addTearDown(ContentReady.resetForTest);
    ContentReady.signal();
    final pendingSynax = Completer<http.Response>();
    var synaxGets = 0;
    await http.runWithClient(
      () async {
        final container = _makeSynaxariumContainer(
          env: _FakeConnectivityEnv(true),
          store: _makeOkReadingsStore(),
          idleGate: () async {},
        );
        container.listen(nowProvider, (_, _) {});
        await container.read(nowProvider.future);
        container.listen(synaxariumProvider, (_, _) {});
        await Future<void>.delayed(Duration.zero);
        expect(synaxGets, 1);

        expect(await container.read(readingsIdlePrefetchProvider.future), isTrue);
        expect(synaxGets, 2);

        pendingSynax.complete(http.Response('error', 500));
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        final refreshed = await container.read(synaxariumProvider.future);
        expect(refreshed.dayOf(DateTime(2026, 12, 10))?.ar, ['تذكار القديس مكسيموس']);
        expect(synaxGets, 2);
      },
      () => MockClient((_) {
        synaxGets++;
        if (synaxGets == 1) return pendingSynax.future;
        return Future.value(
          http.Response.bytes(utf8.encode(jsonEncode(_sampleSynaxariumJson('2026-12-10'))), 200),
        );
      }),
    );
  });
}

Widget _wrapReadingsHost({
  required ReadingsStore sharedStore,
  required Widget child,
  Locale locale = const Locale('ar'),
  DateTime? fixedNow,
}) {
  final now = fixedNow ?? CairoTime.at(2026, 12, 10, 12 * 60).toUtc();
  return ProviderScope(
    overrides: [
      readingsStoreProvider.overrideWithValue(sharedStore),
      nowProvider.overrideWith((_) => Stream.value(now)),
      dailyVersesProvider.overrideWith((_) async => const []),
      localeProvider.overrideWith(_FixedLocaleNotifier.new),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Directionality(
        textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
        child: Scaffold(body: child),
      ),
    ),
  );
}

class _FixedLocaleNotifier extends LocaleNotifier {
  @override
  Locale build() => const Locale('ar');
}

void _registerReadingsPageCacheRetentionTest() {
  testWidgets('ReadingsPage reuses shared readingsStoreProvider _memoryCache across unmount and remount',
      (tester) async {
    var httpCalls = 0;
    final sharedStore = _makeStore(
      client: MockClient((req) async {
        httpCalls++;
        final date = req.url.pathSegments.last.replaceAll('.json', '');
        return http.Response.bytes(utf8.encode(jsonEncode(_sampleReadingJson(date))), 200);
      }),
    );
    addTearDown(sharedStore.close);

    await tester.pumpWidget(
      _wrapReadingsHost(sharedStore: sharedStore, child: const ReadingsPage(dateIso: '2026-12-10')),
    );
    await tester.pumpAndSettle();
    expect(httpCalls, 1);
    expect(find.byKey(const Key('commemoration_item')), findsOneWidget);

    // Navigate away (unmount ReadingsPage) and wipe SharedPreferences so only _memoryCache can serve.
    await tester.pumpWidget(_wrapReadingsHost(sharedStore: sharedStore, child: const SizedBox()));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();

    // Navigate back to ReadingsPage -> served from shared _memoryCache with zero HTTP calls.
    await tester.pumpWidget(
      _wrapReadingsHost(sharedStore: sharedStore, child: const ReadingsPage(dateIso: '2026-12-10')),
    );
    await tester.pumpAndSettle();
    expect(httpCalls, 1);
    expect(find.byKey(const Key('commemoration_item')), findsOneWidget);
  });
}

void _registerReadingsPageErrorActionTests() {
  group('ReadingsPage error recovery actions', () {
    testWidgets('shows Retry and Go to today on offline network error for non-today date and recovers to today',
        (tester) async {
      const todayIso = '2026-12-10';
      SharedPreferences.setMockInitialValues({
        '${ReadingsStore.prefix}$todayIso': jsonEncode(_sampleReadingJson(todayIso)),
      });
      final sharedStore = _makeStore(
        isOffline: () => true,
        client: MockClient((_) async => throw StateError('must not call HTTP while offline')),
      );
      addTearDown(sharedStore.close);

      await tester.pumpWidget(
        _wrapReadingsHost(sharedStore: sharedStore, child: const ReadingsPage(dateIso: '2026-12-25')),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);
      expect(find.byKey(const Key('readingsRetryButton')), findsOneWidget);
      expect(find.byKey(const Key('readingsGoToTodayButton')), findsOneWidget);

      await tester.tap(find.byKey(const Key('readingsGoToTodayButton')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('commemoration_item')), findsOneWidget);
    });

    testWidgets('hides Go to today on network error when already on today', (tester) async {
      final sharedStore = _makeStore(
        isOffline: () => true,
        client: MockClient((_) async => http.Response('error', 500)),
      );
      addTearDown(sharedStore.close);

      await tester.pumpWidget(
        _wrapReadingsHost(sharedStore: sharedStore, child: const ReadingsPage(dateIso: '2026-12-10')),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('readingsRetryButton')), findsOneWidget);
      expect(find.byKey(const Key('readingsGoToTodayButton')), findsNothing);
    });
  });
}

void _registerReadingsPageErrorLayoutTest() {
  testWidgets('ReadingsPage dual error buttons render without overflow at 320/400/1400 px with 2.0x text scale',
      (tester) async {
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;

    final sharedStore = _makeStore(
      isOffline: () => true,
      client: MockClient((_) async => http.Response('error', 500)),
    );
    addTearDown(sharedStore.close);

    for (final width in [320.0, 400.0, 1400.0]) {
      for (final locale in const [Locale('ar'), Locale('en')]) {
        tester.view.physicalSize = Size(width, 800);
        await tester.pumpWidget(
          _wrapReadingsHost(
            sharedStore: sharedStore,
            locale: locale,
            child: const ReadingsPage(dateIso: '2026-12-25'),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'width=$width locale=$locale');
      }
    }
  });
}
