import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/deferred_chunk_policy.dart';
import 'package:church_portal/ui/widgets/deferred_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('DeferredLoader error reporting telemetry', () {
    late Map<String, String>? capturedTags;
    late Object? capturedError;

    setUp(() {
      capturedTags = null;
      capturedError = null;
      ErrorReporting.debugSink = (error, stack, tags) {
        capturedError = error;
        capturedTags = tags;
      };
    });

    tearDown(() {
      ErrorReporting.debugSink = null;
    });

    testWidgets('captures loadLibrary failure with source and section', (tester) async {
      final failException = Exception('Simulated chunk failure');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeferredLoader(
              source: 'test_chunk_source',
              loadLibrary: () => Future.error(failException),
              builder: (_) => const Text('loaded'),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(capturedError, failException);
      expect(capturedTags?['section'], 'deferred_chunk');
      expect(capturedTags?['source'], 'test_chunk_source');
      expect(find.text('loaded'), findsNothing);
    });

    testWidgets('a deferred-part mismatch shows the retry card on non-web', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeferredLoader(
              loadLibrary: () => Future<void>.error(DeferredLoadException('part not loaded')),
              builder: (_) => const Text('loaded'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ErrorState), findsOneWidget);
      expect(find.text('loaded'), findsNothing);
    });

    testWidgets('when stale chunk reload triggers, blocked reload falls through after 4 s to ErrorState',
        (tester) async {
      debugAttemptStaleChunkReload = (_) => true;
      addTearDown(() => debugAttemptStaleChunkReload = null);

      const mismatch = 'Loading https://maximos-domadios-church.web.app/main.dart.js_15.part.js failed: '
          'Success callback invoked but part main.dart.js_15.part.js not loaded.';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeferredLoader(
              source: 'admin_chunk',
              loadLibrary: () => Future<void>.error(DeferredLoadException(mismatch)),
              builder: (_) => const Text('loaded'),
            ),
          ),
        ),
      );

      // Immediately after mismatch: spinner stays shown while awaiting reload.
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(ErrorState), findsNothing);

      // Still waiting just before 4 s.
      await tester.pump(const Duration(seconds: 3, milliseconds: 900));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(ErrorState), findsNothing);

      // Past 4 s: blocked reload falls through cleanly to ErrorState + telemetry.
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(ErrorState), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(capturedError, isA<DeferredLoadException>());
      expect(capturedTags?['source'], 'admin_chunk');
    });

    testWidgets('Retry on a not-loaded mismatch triggers page reload instead of loadLibrary()', (tester) async {
      var loadCalls = 0;
      var reloadCalls = 0;
      debugAttemptStaleChunkReload = (_) => false;
      debugForcePageReload = () {
        reloadCalls++;
        return true;
      };
      addTearDown(() {
        debugAttemptStaleChunkReload = null;
        debugForcePageReload = null;
      });

      const mismatch = 'Loading https://maximos-domadios-church.web.app/main.dart.js_15.part.js failed: '
          'Success callback invoked but part main.dart.js_15.part.js not loaded.';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeferredLoader(
              loadLibrary: () {
                loadCalls++;
                return Future<void>.error(DeferredLoadException(mismatch));
              },
              builder: (_) => const Text('loaded'),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(loadCalls, 1);
      expect(reloadCalls, 0);
      expect(find.byType(ErrorState), findsOneWidget);

      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pump();
      expect(reloadCalls, 1);
      expect(loadCalls, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // If reload is blocked after Retry too, falls back to ErrorState after 4 s.
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(find.byType(ErrorState), findsOneWidget);
      expect(loadCalls, 1);
    });

    testWidgets('Retry recovers from a bfcache-restored page missing a deleted .part.js chunk on web', (tester) async {
      var loadCalls = 0;
      var autoReloadChecks = 0;
      var forceReloadCalls = 0;
      var allowReload = true;
      debugAttemptStaleChunkReload = (err) {
        autoReloadChecks++;
        return shouldReloadDeferredChunk(err, null);
      };
      debugForcePageReload = () {
        forceReloadCalls++;
        return allowReload;
      };
      addTearDown(() {
        debugAttemptStaleChunkReload = null;
        debugForcePageReload = null;
      });

      // Release A restored from bfcache after Release B removed part 15: browser
      // fails script load without 'not loaded' in the message.
      const missingPart = 'Loading https://maximos-domadios-church.web.app/main.dart.js_15.part.js failed: HTTP 404';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeferredLoader(
              loadLibrary: () {
                loadCalls++;
                if (loadCalls == 1) {
                  return Future<void>.error(DeferredLoadException(missingPart));
                }
                return Future<void>.value();
              },
              builder: (_) => const Text('loaded'),
            ),
          ),
        ),
      );

      // Initial failure shows ErrorState without spending the auto-reload budget.
      await tester.pumpAndSettle();
      expect(loadCalls, 1);
      expect(autoReloadChecks, 1);
      expect(forceReloadCalls, 0);
      expect(find.byType(ErrorState), findsOneWidget);

      // Tapping Retry on web forces a full page reload to fetch Release B cleanly.
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pump();
      expect(forceReloadCalls, 1);
      expect(loadCalls, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // If reload falls back (e.g. non-web or reload blocked), completes after 4 s
      // and a subsequent Retry with reload unavailable re-invokes loadLibrary().
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(find.byType(ErrorState), findsOneWidget);

      allowReload = false;
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pumpAndSettle();
      expect(forceReloadCalls, 2);
      expect(loadCalls, 2);
      expect(find.text('loaded'), findsOneWidget);
    });

    testWidgets('Retry stays in-app via loadLibrary() when failure is not a DeferredLoadException', (tester) async {
      var loadCalls = 0;
      var forceReloadCalls = 0;
      debugForcePageReload = () {
        forceReloadCalls++;
        return true;
      };
      addTearDown(() => debugForcePageReload = null);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeferredLoader(
              loadLibrary: () {
                loadCalls++;
                return loadCalls == 1 ? Future<void>.error(StateError('transient')) : Future<void>.value();
              },
              builder: (_) => const Text('loaded'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pumpAndSettle();
      expect((forceReloadCalls, loadCalls, find.text('loaded').evaluate().length), (0, 2, 1));
    });

    testWidgets('offline Retry calls loadLibrary() in place without page reload and never crashes the app',
        (tester) async {
      var loadCalls = 0;
      var forceReloadCalls = 0;
      debugDeferredLoaderIsOnline = () => false;
      debugAttemptStaleChunkReload = (_) => false;
      debugForcePageReload = () {
        forceReloadCalls++;
        return true;
      };
      addTearDown(() {
        debugDeferredLoaderIsOnline = null;
        debugAttemptStaleChunkReload = null;
        debugForcePageReload = null;
      });

      const offlineErr =
          'Loading https://maximos-domadios-church.web.app/main.dart.js_15.part.js failed: Failed to fetch';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeferredLoader(
              loadLibrary: () {
                loadCalls++;
                if (loadCalls < 3) return Future<void>.error(DeferredLoadException(offlineErr));
                return Future<void>.value();
              },
              builder: (_) => const Text('loaded'),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect((loadCalls, forceReloadCalls, find.byType(ErrorState).evaluate().length), (1, 0, 1));

      // Still offline: Retry invokes loadLibrary() in place and never reloads the page.
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pumpAndSettle();
      expect((loadCalls, forceReloadCalls, find.byType(ErrorState).evaluate().length), (2, 0, 1));

      // Next in-place Retry succeeds without triggering a page reload.
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pumpAndSettle();
      expect((loadCalls, forceReloadCalls, find.text('loaded').evaluate().length), (3, 0, 1));
    });

    testWidgets('online DeferredLoadException triggers page reload on Retry even without 404 text', (tester) async {
      var loadCalls = 0;
      var forceReloadCalls = 0;
      debugDeferredLoaderIsOnline = () => true;
      debugAttemptStaleChunkReload = (_) => false;
      debugForcePageReload = () {
        forceReloadCalls++;
        return true;
      };
      addTearDown(() {
        debugDeferredLoaderIsOnline = null;
        debugAttemptStaleChunkReload = null;
        debugForcePageReload = null;
      });

      // Real dart2js script-load failures often omit "404" in the exception text.
      const scriptLoadErr =
          'Loading https://maximos-domadios-church.web.app/main.dart.js_15.part.js failed: Failed to fetch';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeferredLoader(
              loadLibrary: () {
                loadCalls++;
                return Future<void>.error(DeferredLoadException(scriptLoadErr));
              },
              builder: (_) => const Text('loaded'),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pump();
      expect((loadCalls, forceReloadCalls, find.byType(CircularProgressIndicator).evaluate().length), (1, 1, 1));

      // Complete the 4 s reload fallback timer cleanly so no timers remain pending.
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(find.byType(ErrorState), findsOneWidget);
    });

    testWidgets(
      'Retry on stale not-loaded error when forceReload returns false renders ErrorState with zero unhandled zone errors',
      (tester) async {
        var loadCalls = 0;
        var forceReloadCalls = 0;
        debugDeferredLoaderIsOnline = () => true;
        debugAttemptStaleChunkReload = (_) => false;
        debugForcePageReload = () {
          forceReloadCalls++;
          return false;
        };
        addTearDown(() {
          debugDeferredLoaderIsOnline = null;
          debugAttemptStaleChunkReload = null;
          debugForcePageReload = null;
        });

        const mismatch = 'Loading https://maximos-domadios-church.web.app/main.dart.js_15.part.js failed: '
            'Success callback invoked but part main.dart.js_15.part.js not loaded.';
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DeferredLoader(
                loadLibrary: () {
                  loadCalls++;
                  return Future<void>.error(DeferredLoadException(mismatch));
                },
                builder: (_) => const Text('loaded'),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(find.byType(ErrorState), findsOneWidget);
        expect(loadCalls, 1);

        await tester.tap(find.byIcon(Icons.refresh));
        await tester.pumpAndSettle();

        expect(forceReloadCalls, 1);
        expect(loadCalls, 1);
        expect(find.byType(ErrorState), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });

  test('reload flag is scoped to active bundle id so a later deploy can auto-reload once', () {
    const mismatch = 'Loading https://maximos-domadios-church.web.app/main.dart.js_15.part.js failed: '
        'Success callback invoked but part main.dart.js_15.part.js not loaded.';
    final deployA = activeBundleIdFromUrls([
      'https://www.gstatic.com/firebasejs/13.1.0/firebase-app.js',
      'flutter_bootstrap.js',
      'https://maximos-domadios-church.web.app/main.dart.js_15.part.js',
      'main.a1b2c3d4e5f6.dart.js',
    ]);
    final deployB = activeBundleIdFromUrls([
      'https://maximos-domadios-church.web.app/main.deadbeefcafe.dart.js?v=1',
    ]);
    expect(deployA, 'main.a1b2c3d4e5f6.dart.js');
    expect(deployB, 'main.deadbeefcafe.dart.js');
    expect(activeBundleIdFromUrls(['main.dart.js']), 'main.dart.js');

    // Deploy A reloads once, blocks repeat on Deploy A, allows auto-reload on Deploy B.
    expect(shouldReloadDeferredChunk(DeferredLoadException(mismatch), null, bundleId: deployA), isTrue);
    expect(shouldReloadDeferredChunk(DeferredLoadException(mismatch), deployA, bundleId: deployA), isFalse);
    expect(shouldReloadDeferredChunk(DeferredLoadException(mismatch), deployA, bundleId: deployB), isTrue);
    expect(shouldReloadDeferredChunk(DeferredLoadException(mismatch), deployB, bundleId: deployB), isFalse);
  });

  test('a stale deferred part reloads once per tab', () {
    const mismatch = 'Loading https://maximos-domadios-church.web.app/main.dart.js_15.part.js failed: '
        'Success callback invoked but part main.dart.js_15.part.js not loaded.';
    expect(shouldReloadDeferredChunk(DeferredLoadException(mismatch), null), isTrue);
    expect(shouldReloadDeferredChunk(DeferredLoadException(mismatch), '1'), isFalse);
    expect(
      shouldReloadDeferredChunk(DeferredLoadException('Loading https://x/main.dart.js_15.part.js failed: Failed to fetch'), null),
      isFalse,
    );
    expect(shouldReloadDeferredChunk(Exception('network'), null), isFalse);
  });

  test('shouldForceReloadOnDeferredRetry reloads whenever online with any DeferredLoadException', () {
    const stale = 'Loading https://maximos-domadios-church.web.app/main.dart.js_15.part.js failed: '
        'Success callback invoked but part main.dart.js_15.part.js not loaded.';
    const missing404 = 'Loading https://maximos-domadios-church.web.app/main.dart.js_15.part.js failed: HTTP 404';
    const scriptErrWithout404 =
        'Loading https://maximos-domadios-church.web.app/main.dart.js_15.part.js failed: script load error';
    const failedToFetch =
        'Loading https://maximos-domadios-church.web.app/main.dart.js_15.part.js failed: Failed to fetch';

    final cases = <(Object error, bool isOnline, bool expected)>[
      (DeferredLoadException(stale), true, true),
      (DeferredLoadException(missing404), true, true),
      (DeferredLoadException(scriptErrWithout404), true, true),
      (DeferredLoadException(failedToFetch), true, true),
      (DeferredLoadException(stale), false, false),
      (DeferredLoadException(missing404), false, false),
      (DeferredLoadException(scriptErrWithout404), false, false),
      (DeferredLoadException(failedToFetch), false, false),
      (Exception('HTTP 404'), true, false),
      (StateError('transient'), true, false),
    ];

    for (final (error, online, expected) in cases) {
      expect(
        shouldForceReloadOnDeferredRetry(error, isOnline: online),
        expected,
        reason: 'error=$error online=$online',
      );
    }
  });

  test('unhashed Flutter bundles revalidate after the long-lived js rule', () {
    final cfg = jsonDecode(File('firebase.json').readAsStringSync()) as Map<String, dynamic>;
    final app = (cfg['hosting'] as List).cast<Map<String, dynamic>>().firstWhere((s) => s['target'] == 'app');
    final headers = (app['headers'] as List).cast<Map<String, dynamic>>();
    String cache(String source) {
      final rule = headers.firstWhere((h) => h['source'] == source);
      final list = (rule['headers'] as List).cast<Map<String, dynamic>>();
      return list.firstWhere((h) => h['key'] == 'Cache-Control')['value'] as String;
    }

    final sources = [for (final h in headers) h['source'] as String];
    expect(sources.indexOf('**/*.@(js|mjs|wasm)'), lessThan(sources.indexOf('canvaskit/**')));
    expect(sources.indexOf('**/*.@(js|mjs|wasm)'), lessThan(sources.indexOf('/main.dart.@(js|mjs|wasm)')));
    expect(sources.indexOf('**/*.@(js|mjs|wasm)'), lessThan(sources.indexOf('/main.dart.js_*.part.js')));
    expect(sources.indexOf('**/*.@(js|mjs|wasm)'), lessThan(sources.indexOf('/main.*.dart.@(js|mjs|wasm)')));
    expect(
      sources.indexOf('**/*.@(png|jpg|jpeg|webp|gif|svg|ico|otf|ttf|woff|woff2)'),
      lessThan(sources.indexOf('/assets/fonts/MaterialIcons-Regular.*.otf')),
    );
    expect(cache('/main.*.dart.@(js|mjs|wasm)'), 'public, max-age=31536000, immutable');
    expect(cache('/assets/fonts/MaterialIcons-Regular.*.otf'), 'public, max-age=31536000, immutable');
    expect(cache('/main.dart.@(js|mjs|wasm)'), 'no-cache');
    expect(cache('/main.dart.js_*.part.js'), 'no-cache');
    expect(cache('/'), 'no-cache, max-age=0, must-revalidate');
    expect(
      cache('/@(about|mass-schedule|church-education|church-activities|public-services|contact|readings|section|page|notifications|ask|search|admin)'),
      'no-cache, max-age=0, must-revalidate',
    );
    expect(
      cache('/@(about|church-education|church-activities|public-services|readings|section|page|notifications)/**'),
      'no-cache, max-age=0, must-revalidate',
    );
    expect(cache('**/*.html'), 'no-cache, max-age=0, must-revalidate');
    expect(
      cache(
        '/@(flutter_bootstrap.js|flutter_service_worker.js|index.html|version.json|firebase-messaging-sw.js|push_client.js|boot_font.js|boot_preload.js|boot_prefs.js|boot_splash.js|cf_analytics.js|pwa_update.js)',
      ),
      'no-cache, max-age=0, must-revalidate',
    );
    expect(cache('canvaskit/**'), 'no-cache');
    expect(cache('**/*.@(png|jpg|jpeg|webp|gif|svg|ico|otf|ttf|woff|woff2)'), 'public, max-age=604800');
    expect(sources.indexOf('**'), lessThan(sources.indexOf('**/*.mp4')));
    expect(sources.indexOf('**'), lessThan(sources.indexOf('/assets/assets/verses/daily_verses.json')));
    expect(sources.indexOf('**'), lessThan(sources.indexOf('/assets/assets/seed/seed.json')));
    expect(sources.indexOf('**'), lessThan(sources.indexOf('/assets/AssetManifest.bin*')));
    expect(cache('**/*.mp4'), 'public, max-age=604800');
    expect(cache('/assets/assets/verses/daily_verses.json'), 'public, max-age=86400, stale-while-revalidate=604800');
    expect(cache('/assets/assets/seed/seed.json'), 'public, max-age=86400, stale-while-revalidate=604800');
    expect(cache('/assets/AssetManifest.bin*'), 'public, max-age=86400, stale-while-revalidate=604800');
    expect(cache('/data/readings/**'), 'public, max-age=3600');
    expect(cache('/app/android/version.json'), 'no-cache, no-store, must-revalidate');

    final ignores = (app['ignore'] as List).cast<String>();
    expect(ignores, containsAll(<String>['**/*.test.mjs', '**/README.md', '**/*.map']));
  });

  test('hosting catch-all CSP connect-src allows Flutter web image and fallback font fetches', () {
    final cfg = jsonDecode(File('firebase.json').readAsStringSync()) as Map<String, dynamic>;
    final app = (cfg['hosting'] as List).cast<Map<String, dynamic>>().firstWhere((s) => s['target'] == 'app');
    final headers = (app['headers'] as List).cast<Map<String, dynamic>>();
    final catchAll = headers.firstWhere((h) => h['source'] == '**');
    final list = (catchAll['headers'] as List).cast<Map<String, dynamic>>();
    final csp = list.firstWhere((h) => h['key'] == 'Content-Security-Policy')['value'] as String;
    final connectSrcLine = csp
        .split(';')
        .map((d) => d.trim())
        .firstWhere((d) => d.startsWith('connect-src '));
    final tokens = connectSrcLine.split(RegExp(r'\s+')).skip(1).toList();
    expect(
      tokens,
      containsAll(<String>[
        'https://fonts.gstatic.com',
        'https://i.ytimg.com',
        'https://st-takla.org',
      ]),
    );
    expect(tokens, isNot(contains('https:')));
    expect(tokens, isNot(contains('*')));
  });
}
