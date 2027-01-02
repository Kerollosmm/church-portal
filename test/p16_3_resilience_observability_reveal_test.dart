// P16-3 (ADR-203): Media cache timeouts & null eviction, SynaxariumSource
// offline short-circuit / error capture / non-destructive merge / pruning,
// Sentry type hygiene, and Reveal / section state persistence across lazy
// PageBody scroll unmounts.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/error_reporting_sentry.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/data/synaxarium_source.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/error_privacy.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/state/synaxarium_fetch_web.dart' as synaxarium_web;
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ignore: subtype_of_sealed_class
class _FakeDocSnap implements DocumentSnapshot<Map<String, dynamic>> {
  final Map<String, dynamic>? _data;
  _FakeDocSnap(this._data);
  @override
  Map<String, dynamic>? data() => _data;
  @override
  bool get exists => _data != null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _DelayedDocRef implements DocumentReference<Map<String, dynamic>> {
  final Future<Map<String, dynamic>?> Function(GetOptions?) onGet;
  final List<Source?> calls;
  _DelayedDocRef(this.onGet, this.calls);
  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    calls.add(options?.source);
    return _FakeDocSnap(await onGet(options));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DelayedFirestoreDb implements FirebaseFirestore {
  final Future<Map<String, dynamic>?> Function(GetOptions?) onGet;
  final List<Source?> calls;
  _DelayedFirestoreDb({required this.onGet, required this.calls});
  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) => _DelayedDocRef(onGet, calls);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _OpaqueReleaseError implements Exception {
  final String detail;
  const _OpaqueReleaseError(this.detail);
  @override
  String toString() => detail;
}

String _synaxariumJson(Map<String, String> days) => jsonEncode({
      'days': {
        for (final e in days.entries)
          e.key: {
            'ar': ['تذكار ${e.value}'],
            'en': ['Commemoration ${e.value}'],
          },
      },
    });

Widget _pageBodyHarness({
  required List<Widget> children,
  List<Alert> alerts = const [],
}) =>
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
        visibleAlertsProvider.overrideWithValue(alerts),
      ],
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('en')).copyWith(platform: TargetPlatform.linux),
        home: MediaQuery(
          data: const MediaQueryData(size: Size(1200, 800)),
          child: Scaffold(
            body: PageBody(
              cacheExtent: 0,
              children: children,
            ),
          ),
        ),
      ),
    );

List<Alert> _sampleAlerts() => [
      for (var i = 1; i <= 4; i++)
        Alert(
          id: 'a$i',
          titleAr: 'تنبيه $i',
          titleEn: 'Alert $i',
          bodyAr: 'تفاصيل $i',
          bodyEn: 'Body $i',
          priority: i,
          visible: true,
        ),
    ];

Future<Set<String>> _storedSynaxariumKeys() async {
  final raw = (await SharedPreferences.getInstance()).getString(SynaxariumSource.storeKey)!;
  return SynaxariumSource.parse(raw).days.keys.toSet();
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Media cache timeouts & null eviction (P16-3)', () {
    test('Source.cache timeout falls back to default read and returns decoded bytes', () async {
      final calls = <Source?>[];
      final db = _DelayedFirestoreDb(
        calls: calls,
        onGet: (opts) async {
          if (opts?.source == Source.cache) {
            await Completer<void>().future;
          }
          return {'dataBase64': base64Encode([7, 8, 9]), 'contentType': 'image/jpeg'};
        },
      );
      final repo = ReadOnlyMediaRepository(
        db,
        cacheTimeout: const Duration(milliseconds: 25),
        serverTimeout: const Duration(milliseconds: 200),
      );
      expect(await repo.load('m-timeout-cache'), [7, 8, 9]);
      expect(calls, [Source.cache, null]);
    });

    test('default ref.get() timeout returns null cleanly instead of hanging', () async {
      final calls = <Source?>[];
      final db = _DelayedFirestoreDb(
        calls: calls,
        onGet: (_) => Completer<Map<String, dynamic>?>().future,
      );
      final repo = FirestoreMediaRepository(
        db,
        () => 'admin@test',
        cacheTimeout: const Duration(milliseconds: 20),
        serverTimeout: const Duration(milliseconds: 30),
      );
      expect(await repo.load('m-timeout-server'), isNull);
      expect(calls, [Source.cache, null]);
    });

    test('MediaCache evicts null and empty results so subsequent requests retry', () async {
      final cache = MediaCache(capacity: 4);
      var attempts = 0;
      Future<Uint8List?> loader(String id) async {
        attempts++;
        if (attempts == 1) return null;
        if (attempts == 2) return Uint8List(0);
        return Uint8List.fromList([42]);
      }

      final first = await cache.get('m1', loader);
      final cachedAfterNull = cache.contains('m1');
      final second = await cache.get('m1', loader);
      final cachedAfterEmpty = cache.contains('m1');
      final third = await cache.get('m1', loader);
      expect({
        'first': first,
        'cachedAfterNull': cachedAfterNull,
        'second': second,
        'cachedAfterEmpty': cachedAfterEmpty,
        'third': third,
        'cachedAfterHit': cache.contains('m1'),
        'attempts': attempts,
      }, {
        'first': null,
        'cachedAfterNull': false,
        'second': null,
        'cachedAfterEmpty': false,
        'third': [42],
        'cachedAfterHit': true,
        'attempts': 3,
      });
    });

    test('MediaCache deduplicates in-flight null load and preserves concurrent put()', () async {
      final cache = MediaCache(capacity: 4);
      final gate = Completer<Uint8List?>();
      var calls = 0;
      Future<Uint8List?> slowNull(String id) {
        calls++;
        return gate.future;
      }

      final f1 = cache.get('m2', slowNull);
      final f2 = cache.get('m2', slowNull);
      cache.put('m2', Uint8List.fromList([9, 9]));
      gate.complete(null);
      expect({
        'f1': await f1,
        'f2': await f2,
        'contains': cache.contains('m2'),
        'next': await cache.get('m2', slowNull),
        'calls': calls,
      }, {
        'f1': null,
        'f2': null,
        'contains': true,
        'next': [9, 9],
        'calls': 1,
      });
    });
  });

  group('SynaxariumSource offline, error capture, merge & pruning (P16-3)', () {
    tearDown(() => ErrorReporting.debugSink = null);

    test('offline short-circuit skips HTTP, Firestore, and ErrorReporting', () async {
      SharedPreferences.setMockInitialValues({
        SynaxariumSource.storeKey: _synaxariumJson({'2026-11-09': 'yesterday'}),
      });
      var httpGets = 0;
      var fsGets = 0;
      final captured = <Object>[];
      ErrorReporting.debugSink = (e, _, _) => captured.add(e);

      final src = SynaxariumSource(
        isOffline: () => true,
        now: () => DateTime.utc(2026, 11, 10),
        client: MockClient((_) async {
          httpGets++;
          return http.Response('err', 500);
        }),
        prefs: SharedPreferences.getInstance,
        firestoreReader: (_) async {
          fsGets++;
          throw StateError('should not query');
        },
      );

      final data = await src.load(DateTime.utc(2026, 11, 10));
      expect(
        (httpGets, fsGets, captured.isEmpty, data.dayOf(DateTime.utc(2026, 11, 9)) != null),
        (0, 0, true, true),
      );
    });

    test('captures non-connectivity failures and suppresses connectivity errors', () async {
      SharedPreferences.setMockInitialValues({});
      final captured = <Map<String, String>>[];
      ErrorReporting.debugSink = (_, _, tags) => captured.add(tags);

      final nonConnSrc = SynaxariumSource(
        isOffline: () => false,
        now: () => DateTime.utc(2026, 11, 10),
        client: MockClient((_) async => http.Response('server error', 500)),
        prefs: SharedPreferences.getInstance,
        firestoreReader: (_) async => throw StateError('permission-denied'),
      );
      await nonConnSrc.load(DateTime.utc(2026, 11, 10));
      expect(captured, [
        {'section': 'content:synaxarium', 'source': 'hosting'},
        {'section': 'content:synaxarium', 'source': 'firestore'},
      ]);

      captured.clear();
      final connSrc = SynaxariumSource(
        isOffline: () => false,
        now: () => DateTime.utc(2026, 11, 10),
        client: MockClient((_) async => throw http.ClientException('Failed to fetch')),
        prefs: SharedPreferences.getInstance,
        firestoreReader: (_) async => throw TimeoutException('slow network'),
      );
      await connSrc.load(DateTime.utc(2026, 11, 10));
      expect(captured, isEmpty);
    });

    test('non-destructively merges Hosting with non-expired cached days and prunes expired days', () async {
      SharedPreferences.setMockInitialValues({
        SynaxariumSource.storeKey: _synaxariumJson({
          '2026-11-05': 'expired-old',
          '2026-11-09': 'kept-yesterday',
        }),
      });
      final src = SynaxariumSource(
        isOffline: () => false,
        now: () => DateTime.utc(2026, 11, 10),
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(_synaxariumJson({
                '2026-11-06': 'expired-hosting',
                '2026-11-10': 'fresh-today',
              })),
              200,
            )),
        prefs: SharedPreferences.getInstance,
      );

      final loaded = await src.load(DateTime.utc(2026, 11, 10));
      expect(loaded.days.keys.toSet(), {'2026-11-09', '2026-11-10'});
      expect(await _storedSynaxariumKeys(), {'2026-11-09', '2026-11-10'});
    });

    test('prunes expired days from SharedPreferences even on cache hits', () async {
      SharedPreferences.setMockInitialValues({
        SynaxariumSource.storeKey: _synaxariumJson({
          '2026-11-01': 'expired',
          '2026-11-10': 'today',
        }),
      });
      final src = SynaxariumSource(
        isOffline: () => false,
        now: () => DateTime.utc(2026, 11, 10),
        client: MockClient((_) async => throw StateError('no HTTP expected')),
        prefs: SharedPreferences.getInstance,
      );
      final loaded = await src.load(DateTime.utc(2026, 11, 10));
      expect(loaded.days.keys.toSet(), {'2026-11-10'});
      expect(await _storedSynaxariumKeys(), {'2026-11-10'});
    });

    test('future-date load retains Cairo yesterday and today across cache hit, Hosting merge, and Firestore merge',
        () async {
      DateTime cairoToday() => DateTime.utc(2026, 11, 10, 10, 0);

      // 1. Cache hit for +5 days keeps yesterday (Nov 9) and today (Nov 10), prunes expired (Nov 8).
      SharedPreferences.setMockInitialValues({
        SynaxariumSource.storeKey: _synaxariumJson({
          '2026-11-08': 'expired',
          '2026-11-09': 'yesterday',
          '2026-11-10': 'today',
          '2026-11-15': 'future-cached',
        }),
      });
      final cacheHitSrc = SynaxariumSource(
        isOffline: () => false,
        now: cairoToday,
        client: MockClient((_) async => throw StateError('no HTTP expected')),
        prefs: SharedPreferences.getInstance,
      );
      final cacheHit = await cacheHitSrc.load(DateTime.utc(2026, 11, 15));
      expect(cacheHit.days.keys.toSet(), {'2026-11-09', '2026-11-10', '2026-11-15'});
      expect(await _storedSynaxariumKeys(), {'2026-11-09', '2026-11-10', '2026-11-15'});

      // 2. Hosting merge for +4 days keeps yesterday (Nov 9) and today (Nov 10).
      SharedPreferences.setMockInitialValues({
        SynaxariumSource.storeKey: _synaxariumJson({
          '2026-11-08': 'expired',
          '2026-11-09': 'yesterday',
          '2026-11-10': 'today',
        }),
      });
      final hostingSrc = SynaxariumSource(
        isOffline: () => false,
        now: cairoToday,
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(_synaxariumJson({'2026-11-14': 'future-hosting'})),
              200,
            )),
        prefs: SharedPreferences.getInstance,
      );
      final hostingMerged = await hostingSrc.load(DateTime.utc(2026, 11, 14));
      expect(hostingMerged.days.keys.toSet(), {'2026-11-09', '2026-11-10', '2026-11-14'});
      expect(await _storedSynaxariumKeys(), {'2026-11-09', '2026-11-10', '2026-11-14'});

      // 3. Firestore fallback merge for +7 days keeps yesterday (Nov 9) and today (Nov 10).
      SharedPreferences.setMockInitialValues({
        SynaxariumSource.storeKey: _synaxariumJson({
          '2026-11-08': 'expired',
          '2026-11-09': 'yesterday',
          '2026-11-10': 'today',
        }),
      });
      final fsSrc = SynaxariumSource(
        isOffline: () => false,
        now: cairoToday,
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(_synaxariumJson({'2026-11-11': 'tomorrow'})),
              200,
            )),
        prefs: SharedPreferences.getInstance,
        firestoreReader: (dateIso) async => {
          'date': dateIso,
          'synaxariumAr': ['تذكار $dateIso'],
          'synaxariumEn': ['Commemoration $dateIso'],
        },
      );
      final fsMerged = await fsSrc.load(DateTime.utc(2026, 11, 17));
      expect(fsMerged.days.keys.toSet(), {'2026-11-09', '2026-11-10', '2026-11-11', '2026-11-17'});
      expect(await _storedSynaxariumKeys(), {'2026-11-09', '2026-11-10', '2026-11-11', '2026-11-17'});
    });

    test('allowFirestoreFallback: false skips Firestore fallback when Hosting lacks requested date', () async {
      SharedPreferences.setMockInitialValues({});
      var fsGets = 0;
      final src = SynaxariumSource(
        isOffline: () => false,
        allowFirestoreFallback: false,
        now: () => DateTime.utc(2026, 11, 10),
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(_synaxariumJson({'2026-11-09': 'yesterday'})),
              200,
            )),
        prefs: SharedPreferences.getInstance,
        firestoreReader: (_) async {
          fsGets++;
          throw StateError('Firestore must not be called');
        },
      );

      final loaded = await src.load(DateTime.utc(2026, 11, 10));
      expect(fsGets, 0);
      expect(loaded.days.keys.toSet(), {'2026-11-09'});
    });

    test('concurrent loads preserve days cached by another in-flight load', () async {
      DateTime cairoToday() => DateTime.utc(2026, 11, 10, 19, 0);
      SharedPreferences.setMockInitialValues({
        SynaxariumSource.storeKey: _synaxariumJson({'2026-11-09': 'yesterday'}),
      });

      final slowHosting = Completer<http.Response>();
      final prefetchSrc = SynaxariumSource(
        isOffline: () => false,
        now: cairoToday,
        client: MockClient((_) => slowHosting.future),
        prefs: SharedPreferences.getInstance,
      );
      final pageSrc = SynaxariumSource(
        isOffline: () => false,
        now: cairoToday,
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(_synaxariumJson({'2026-11-10': 'today-fast'})),
              200,
            )),
        prefs: SharedPreferences.getInstance,
        firestoreReader: (dateIso) async => {
          'date': dateIso,
          'synaxariumAr': ['تذكار $dateIso'],
          'synaxariumEn': ['Commemoration $dateIso'],
        },
      );

      // Start prefetch (civil date) and page load (next liturgical date) concurrently.
      final prefetchFuture = prefetchSrc.load(DateTime.utc(2026, 11, 10));
      final pageResult = await pageSrc.load(DateTime.utc(2026, 11, 11));
      expect(pageResult.days.keys.toSet(), {'2026-11-09', '2026-11-10', '2026-11-11'});
      expect(await _storedSynaxariumKeys(), {'2026-11-09', '2026-11-10', '2026-11-11'});

      // Prefetch Hosting response arrives after the page's Firestore save.
      slowHosting.complete(http.Response.bytes(
        utf8.encode(_synaxariumJson({'2026-11-10': 'today-slow'})),
        200,
      ));
      final prefetchResult = await prefetchFuture;
      expect(prefetchResult.days.keys.toSet(), {'2026-11-09', '2026-11-10', '2026-11-11'});
      expect(await _storedSynaxariumKeys(), {'2026-11-09', '2026-11-10', '2026-11-11'});
    });

    test('historical date load returns requested day across cache-hit and Hosting merge while keeping storage pruned',
        () async {
      DateTime cairoToday() => DateTime.utc(2026, 11, 10, 10, 0);

      // 1. Cache-hit path (offline): returns historical day while pruning storage to Cairo today.
      SharedPreferences.setMockInitialValues({
        SynaxariumSource.storeKey: _synaxariumJson({
          '2026-11-05': 'historical-cached',
          '2026-11-10': 'today',
        }),
      });
      final offlineCacheSrc = SynaxariumSource(
        isOffline: () => true,
        now: cairoToday,
        client: MockClient((_) async => throw StateError('no HTTP expected')),
        prefs: SharedPreferences.getInstance,
      );
      final cachedResult = await offlineCacheSrc.load(DateTime.utc(2026, 11, 5));
      expect(cachedResult.dayOf(DateTime.utc(2026, 11, 5))?.ar, ['تذكار historical-cached']);
      expect(cachedResult.days.keys.toSet(), {'2026-11-05', '2026-11-10'});
      expect(await _storedSynaxariumKeys(), {'2026-11-10'});

      // 2. Hosting merge path (allowFirestoreFallback: false): returns historical day while keeping storage pruned.
      SharedPreferences.setMockInitialValues({});
      var fsCalls = 0;
      final hostingSrc = SynaxariumSource(
        isOffline: () => false,
        allowFirestoreFallback: false,
        now: cairoToday,
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(_synaxariumJson({
                '2026-11-05': 'historical-hosting',
                '2026-11-10': 'today',
              })),
              200,
            )),
        prefs: SharedPreferences.getInstance,
        firestoreReader: (_) async {
          fsCalls++;
          return null;
        },
      );
      final hostingResult = await hostingSrc.load(DateTime.utc(2026, 11, 5));
      expect(fsCalls, 0);
      expect(hostingResult.dayOf(DateTime.utc(2026, 11, 5))?.ar, ['تذكار historical-hosting']);
      expect(hostingResult.days.keys.toSet(), {'2026-11-05', '2026-11-10'});
      expect(await _storedSynaxariumKeys(), {'2026-11-10'});
    });

    test('Firestore fallback merge does not overwrite fresher entry saved concurrently (#28)', () async {
      SharedPreferences.setMockInitialValues({});
      final fsStarted = Completer<void>();
      final fsRelease = Completer<void>();
      final sp = await SharedPreferences.getInstance();

      final src = SynaxariumSource(
        isOffline: () => false,
        now: () => DateTime.utc(2026, 11, 10, 10, 0),
        client: MockClient((_) async => http.Response.bytes(
              utf8.encode(_synaxariumJson({'2026-11-10': 'today'})),
              200,
            )),
        prefs: () async => sp,
        firestoreReader: (dateIso) async {
          fsStarted.complete();
          await fsRelease.future;
          return {
            'date': dateIso,
            'synaxariumAr': ['سير قديمة'],
            'synaxariumEn': ['Stale Firestore'],
          };
        },
      );

      final loadFuture = src.load(DateTime.utc(2026, 11, 12));
      await fsStarted.future;

      // Concurrent writer saves fresher Hosting data for 2026-11-12 before Firestore returns.
      await sp.setString(
        SynaxariumSource.storeKey,
        _synaxariumJson({'2026-11-10': 'today', '2026-11-12': 'fresh-concurrent'}),
      );
      fsRelease.complete();

      final res = await loadFuture;
      expect(res.dayOf(DateTime.utc(2026, 11, 12))?.en, ['Commemoration fresh-concurrent']);
    });

    test(
      'SynaxariumSource avoids duplicate today.json parses on uncontended prune/merge paths, reuses static cache, and coalesces in-flight loads',
      () async {
        SynaxariumSource.resetCacheForTest();
        addTearDown(SynaxariumSource.resetCacheForTest);
        var parseCalls = 0;
        SynaxariumSource.onParseForTest = () => parseCalls++;
        DateTime cairoToday() => DateTime.utc(2026, 11, 10, 10, 0);

        // 1. Uncontended prune path: parses once and subsequent load reuses static parsed cache (0 extra parses).
        SharedPreferences.setMockInitialValues({
          SynaxariumSource.storeKey: _synaxariumJson({
            '2026-11-05': 'expired',
            '2026-11-10': 'today',
          }),
        });
        final pruneSrc = SynaxariumSource(
          isOffline: () => true,
          now: cairoToday,
          client: MockClient((_) async => throw StateError('no HTTP expected')),
          prefs: SharedPreferences.getInstance,
        );
        final pruned = await pruneSrc.load(DateTime.utc(2026, 11, 10));
        expect(pruned.days.keys.toSet(), {'2026-11-10'});
        expect(parseCalls, 1);

        final repeated = await SynaxariumSource(
          isOffline: () => true,
          now: cairoToday,
          client: MockClient((_) async => throw StateError('no HTTP expected')),
          prefs: SharedPreferences.getInstance,
        ).load(DateTime.utc(2026, 11, 10));
        expect(repeated.days.keys.toSet(), {'2026-11-10'});
        expect(parseCalls, 1);

        // 2. Uncontended Hosting + Firestore merge path: parses only the Hosting response once (0 storage re-parses).
        SynaxariumSource.resetCacheForTest();
        parseCalls = 0;
        SynaxariumSource.onParseForTest = () => parseCalls++;
        SharedPreferences.setMockInitialValues({});
        final mergeSrc = SynaxariumSource(
          isOffline: () => false,
          now: cairoToday,
          client: MockClient((_) async => http.Response.bytes(
                utf8.encode(_synaxariumJson({'2026-11-09': 'yesterday'})),
                200,
              )),
          prefs: SharedPreferences.getInstance,
          firestoreReader: (dateIso) async => {
            'date': dateIso,
            'synaxariumAr': ['تذكار $dateIso'],
            'synaxariumEn': ['Commemoration $dateIso'],
          },
        );
        final merged = await mergeSrc.load(DateTime.utc(2026, 11, 10));
        expect(merged.days.keys.toSet(), {'2026-11-09', '2026-11-10'});
        expect(parseCalls, 1);

        // 3. In-flight coalescing on the same SynaxariumSource instance shares a single HTTP request.
        SynaxariumSource.resetCacheForTest();
        SharedPreferences.setMockInitialValues({});
        final gate = Completer<http.Response>();
        var httpGets = 0;
        final coalescedSrc = SynaxariumSource(
          isOffline: () => false,
          now: cairoToday,
          client: MockClient((_) {
            httpGets++;
            return gate.future;
          }),
          prefs: SharedPreferences.getInstance,
        );
        final f1 = coalescedSrc.load(DateTime.utc(2026, 11, 10));
        final f2 = coalescedSrc.load(DateTime.utc(2026, 11, 10));
        gate.complete(http.Response.bytes(
          utf8.encode(_synaxariumJson({'2026-11-10': 'coalesced'})),
          200,
        ));
        final results = await Future.wait([f1, f2]);
        expect(httpGets, 1);
        expect(results[0].dayOf(DateTime.utc(2026, 11, 10))?.en, ['Commemoration coalesced']);
        expect(results[1].dayOf(DateTime.utc(2026, 11, 10))?.en, ['Commemoration coalesced']);
      },
    );

    test('synaxarium_fetch_web reports deferred chunk failures and triggers stale chunk reload (#17)', () async {
      final captured = <(Object, Map<String, String>)>[];
      ErrorReporting.debugSink = (err, _, tags) => captured.add((err, tags));
      addTearDown(() {
        ErrorReporting.debugSink = null;
        synaxarium_web.debugLoadSynaxariumLibraryOverride = null;
        synaxarium_web.debugReloadStaleSynaxariumChunkOverride = null;
      });

      final reloadCalls = <Object>[];
      synaxarium_web.debugReloadStaleSynaxariumChunkOverride = (e) {
        reloadCalls.add(e);
        return true;
      };
      synaxarium_web.debugLoadSynaxariumLibraryOverride = () async => throw StateError('chunk fetch error');

      final data = await synaxarium_web.loadSynaxariumData(
        date: DateTime.utc(2026, 11, 10),
        allowFirestoreFallback: true,
        isOffline: () => false,
        now: () => DateTime.utc(2026, 11, 10),
      );

      expect(data.days, isEmpty);
      expect(reloadCalls, hasLength(1));
      expect(captured, hasLength(1));
      expect(captured.single.$2['section'], 'content:synaxarium');
      expect(captured.single.$2['source'], 'deferred_chunk_reload');

      // When reload does not trigger (e.g. offline), falls back to deferred_chunk capture.
      captured.clear();
      synaxarium_web.debugReloadStaleSynaxariumChunkOverride = (_) => false;
      await synaxarium_web.loadSynaxariumData(
        date: DateTime.utc(2026, 11, 10),
        allowFirestoreFallback: true,
        isOffline: () => true,
        now: () => DateTime.utc(2026, 11, 10),
      );
      expect(captured, hasLength(1));
      expect(captured.single.$2['source'], 'deferred_chunk');
    });
  });

  group('Sentry type hygiene & ADR-034 privacy (P16-3)', () {
    test('AssistantFailure.from and ContactSubmitFailure.from emit stable non-minified types and scrub PII', () {
      const secret = 'Call Mina at 01234567890 about Marina';
      final timeoutFail = AssistantFailure.from(
        TimeoutException('Timed out for $secret'),
        [secret],
      );
      expect(
        (timeoutFail.type, timeoutFail.stableType, timeoutFail.message.contains('Mina')),
        ('TimeoutException', 'AssistantFailure(TimeoutException)', false),
      );

      final firestoreFail = ContactSubmitFailure.from(
        const _OpaqueReleaseError('[cloud_firestore/permission-denied] for mina@example.com 01234567890'),
      );
      expect(
        (
          firestoreFail.type,
          firestoreFail.stableType,
          firestoreFail.message.contains('mina@example.com'),
          firestoreFail.message.contains('01234567890'),
        ),
        ('FirebaseException', 'ContactSubmitFailure(FirebaseException)', false, false),
      );
    });

    test('normalizeErrorTypeName and scrubEvent normalize minified types and set stable fingerprint', () {
      final normalized = [
        normalizeErrorTypeName('minified:aB', value: 'AssistantFailure(TimeoutException): slow'),
        normalizeErrorTypeName('minified:x1<y2>', value: '[cloud_firestore/unavailable] retry'),
        normalizeErrorTypeName('_TypeError', value: 'Null check'),
        normalizeErrorTypeName('ab', value: 'unrecognized failure'),
      ];
      expect(normalized, ['AssistantFailure(TimeoutException)', 'FirebaseException', 'TypeError', 'MinifiedError']);

      final event = scrubEvent(SentryEvent(
        tags: {'section': 'contact', 'source': 'permission-denied', 'email': 'drop@me.com'},
        exceptions: [
          SentryException(
            type: 'minified:k4',
            value: 'ContactSubmitFailure(FirebaseException): [cloud_firestore/permission-denied] mina@example.com',
          ),
        ],
      ));
      expect({
        'type': event.exceptions!.single.type,
        'leaksEmail': event.exceptions!.single.value!.contains('mina@example.com'),
        'tags': event.tags,
        'fingerprint': event.fingerprint,
      }, {
        'type': 'ContactSubmitFailure(FirebaseException)',
        'leaksEmail': false,
        'tags': {'section': 'contact', 'source': 'permission-denied'},
        'fingerprint': ['contact', 'permission-denied', 'ContactSubmitFailure(FirebaseException)'],
      });
    });

    test('scrubEventJson normalizes minified JS exception types while scrubbing PII', () {
      final out = scrubEventJson({
        'exception': {
          'values': [
            {'type': 'minified:q9', 'value': 'Bad state: user mina@example.com'},
          ],
        },
      });
      final ex = ((out['exception'] as Map)['values'] as List).single as Map;
      expect((ex['type'], ex['value']), ('StateError', 'Bad state: user [email]'));
    });
  });

  group('Reveal & section state persistence across lazy PageBody unmounts (P16-3)', () {
    testWidgets('Reveal does not replay 700ms fade-in after lazy scroll unmount and remount', (tester) async {
      await tester.pumpWidget(_pageBodyHarness(
        children: const [
          SizedBox(key: ValueKey('top-sec'), height: 200, child: Text('Top Section')),
          SizedBox(key: ValueKey('spacer'), height: 2200),
          SizedBox(key: ValueKey('bottom-sec'), height: 200, child: Text('Bottom Section')),
        ],
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));

      final scrollable = find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable));
      await tester.drag(scrollable, const Offset(0, -1800));
      await tester.pumpAndSettle();
      expect(find.text('Top Section'), findsNothing);

      await tester.drag(scrollable, const Offset(0, 1800));
      await tester.pump();
      final topReveal = find.ancestor(of: find.text('Top Section'), matching: find.byType(Reveal));
      expect(find.descendant(of: topReveal, matching: find.byType(Opacity)), findsNothing);
      expect(find.descendant(of: topReveal, matching: find.byType(FadeTransition)), findsNothing);
      expect(find.text('Top Section'), findsOneWidget);
    });

    testWidgets('AlertBanner keeps expanded state after lazy PageBody scroll unmount and remount', (tester) async {
      await tester.pumpWidget(_pageBodyHarness(
        alerts: _sampleAlerts(),
        children: const [
          KeyedSubtree(key: ValueKey('home-alerts'), child: AlertBanner()),
          SizedBox(key: ValueKey('spacer'), height: 2400),
          SizedBox(key: ValueKey('bottom-sec'), height: 200, child: Text('Bottom Section')),
        ],
      ));
      await tester.pumpAndSettle();
      expect(find.text('Alert 3'), findsNothing);

      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pumpAndSettle();
      expect(find.text('Alert 4'), findsOneWidget);

      final scrollable = find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable));
      await tester.drag(scrollable, const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(find.byType(AlertBanner), findsNothing);

      await tester.drag(scrollable, const Offset(0, 2000));
      await tester.pumpAndSettle();
      expect((find.text('Alert 3').evaluate().length, find.text('Alert 4').evaluate().length), (1, 1));
    });
  });
}
