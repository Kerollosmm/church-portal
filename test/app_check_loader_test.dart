import 'dart:async';
import 'dart:io';

import 'package:church_portal/data/app_check_loader.dart';
import 'package:church_portal/data/app_check_providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    resetAppCheckLoaderForTesting();
    resetAppCheckActivationForTesting();
  });
  tearDown(() {
    resetAppCheckLoaderForTesting();
    resetAppCheckActivationForTesting();
  });

  group('app_check_loader single-flight', () {
    test('concurrent and repeated calls invoke loader only once', () async {
      var calls = 0;
      final gate = Completer<void>();
      Future<void> loader() {
        calls++;
        return gate.future;
      }

      final first = ensureFirebaseAppCheckLoaded(loader: loader);
      final second = ensureFirebaseAppCheckLoaded(loader: loader);
      expect(identical(first, second), isTrue);
      expect(calls, 1);

      gate.complete();
      await Future.wait([first, second]);

      await ensureFirebaseAppCheckLoaded(loader: loader);
      expect(calls, 1);
    });

    test('failed load resets cached future so subsequent retry succeeds', () async {
      var calls = 0;
      Future<void> loader() async {
        calls++;
        if (calls == 1) throw StateError('script load failed');
      }

      final first = ensureFirebaseAppCheckLoaded(loader: loader);
      final second = ensureFirebaseAppCheckLoaded(loader: loader);
      expect(identical(first, second), isTrue);

      await expectLater(first, throwsA(isA<StateError>()));
      await expectLater(second, throwsA(isA<StateError>()));
      expect(calls, 1);

      await ensureFirebaseAppCheckLoaded(loader: loader);
      expect(calls, 2);

      await ensureFirebaseAppCheckLoaded(loader: loader);
      expect(calls, 2);
    });

    test('stalled load exceeds timeout, fails shared callers, and clears cache for retry', () async {
      expect(kAppCheckScriptLoadTimeout, const Duration(seconds: 10));

      var calls = 0;
      final neverCompletes = Completer<void>();
      Future<void> loader() {
        calls++;
        return calls == 1 ? neverCompletes.future : Future<void>.value();
      }

      final first = ensureFirebaseAppCheckLoaded(
        loader: loader,
        timeout: const Duration(milliseconds: 20),
      );
      final second = ensureFirebaseAppCheckLoaded(
        loader: loader,
        timeout: const Duration(milliseconds: 20),
      );
      expect(identical(first, second), isTrue);
      expect(calls, 1);

      await expectLater(first, throwsA(isA<TimeoutException>()));
      await expectLater(second, throwsA(isA<TimeoutException>()));

      await ensureFirebaseAppCheckLoaded(loader: loader);
      expect(calls, 2);
    });

    test('late failure of timed-out attempt emits no uncaught zone errors and permits retry', () async {
      final uncaught = <Object>[];
      var calls = 0;

      await runZonedGuarded(
        () async {
          final gate = Completer<void>();
          await expectLater(
            ensureFirebaseAppCheckLoaded(
              loader: () {
                calls++;
                return calls == 1 ? gate.future : Future<void>.value();
              },
              timeout: const Duration(milliseconds: 15),
            ),
            throwsA(isA<TimeoutException>()),
          );

          gate.completeError(StateError('late network reset'));
          await Future<void>.delayed(Duration.zero);

          await ensureFirebaseAppCheckLoaded(
            loader: () async {
              calls++;
            },
          );
        },
        (error, _) => uncaught.add(error),
      );

      expect(uncaught, isEmpty);
      expect(calls, 2);
    });

    test('appCheckScriptUrlForAttempt uses canonical URL on 0 and retry query param thereafter', () {
      const base = 'https://www.gstatic.com/firebasejs/13.1.0/firebase-app-check.js';
      expect(appCheckScriptUrlForAttempt(base, -1), base);
      expect(appCheckScriptUrlForAttempt(base, 0), base);
      expect(appCheckScriptUrlForAttempt(base, 1), '$base?retry=1');
      expect(appCheckScriptUrlForAttempt(base, 2), '$base?retry=2');
      expect(appCheckScriptUrlForAttempt('$base?v=1', 1), '$base?v=1&retry=1');
    });

    test('web app_check_loader_web uses importModule, firebase_app_check global, and cache-busting retry URLs', () {
      final webLoader = File('lib/data/app_check_loader_web.dart').readAsStringSync();
      expect(webLoader, contains('importModule('));
      expect(webLoader, contains('firebaseSDKVersion'));
      expect(webLoader, contains('firebase-app-check.js'));
      expect(webLoader, contains('urlForBase'));
      expect(webLoader, contains("globalContext['firebase_app_check'] ??= module"));
      expect(webLoader, isNot(contains('injectSrcScript')));
    });

    test('app_check_providers lazily loads firebase-app-check.js on web before activate', () {
      final src = File('lib/data/app_check_providers.dart').readAsStringSync();
      final loadIdx = src.indexOf('await ensureFirebaseAppCheckLoaded();');
      final activateIdx = src.indexOf('FirebaseAppCheck.instance');
      expect(loadIdx, greaterThan(0));
      expect(loadIdx, lessThan(activateIdx));
      expect(src, contains('if (kIsWeb)'));
    });
  });

  group('ensureAppCheckActivated retry & caching', () {
    final activePlan = selectAppCheckPlan(isWeb: false, debug: false, siteKey: '');
    final disabledPlan = selectAppCheckPlan(isWeb: true, debug: false, siteKey: '');

    test('shares in-flight activation and caches success', () async {
      var loadCalls = 0;
      var activateCalls = 0;
      final gate = Completer<void>();

      final first = ensureAppCheckActivated(
        planOverride: activePlan,
        loadSdk: () async => loadCalls++,
        activateProvider: (_) {
          activateCalls++;
          return gate.future;
        },
      );
      final second = ensureAppCheckActivated(
        planOverride: activePlan,
        loadSdk: () async => loadCalls++,
        activateProvider: (_) async => activateCalls++,
      );
      expect(identical(first, second), isTrue);

      gate.complete();
      final results = await Future.wait([first, second]);
      expect(results, [true, true]);
      expect(loadCalls, 1);
      expect(activateCalls, 1);

      expect(
        await ensureAppCheckActivated(
          planOverride: activePlan,
          loadSdk: () async => loadCalls++,
          activateProvider: (_) async => activateCalls++,
        ),
        isTrue,
      );
      expect(loadCalls, 1);
      expect(activateCalls, 1);
    });

    test('clears cached activation on transient failure and timeout so retry succeeds and then caches', () async {
      var loadCalls = 0;
      var activateCalls = 0;

      // 1. Async SDK load failure.
      expect(
        await ensureAppCheckActivated(
          planOverride: activePlan,
          loadSdk: () async {
            loadCalls++;
            throw StateError('transient sdk failure');
          },
          activateProvider: (_) async => activateCalls++,
        ),
        isFalse,
      );
      expect(loadCalls, 1);
      expect(activateCalls, 0);

      // 2. Synchronous SDK load throw also clears/skips cache.
      expect(
        await ensureAppCheckActivated(
          planOverride: activePlan,
          loadSdk: () {
            loadCalls++;
            throw StateError('sync sdk failure');
          },
          activateProvider: (_) async => activateCalls++,
        ),
        isFalse,
      );
      expect(loadCalls, 2);
      expect(activateCalls, 0);

      // 3. Activation timeout clears cache.
      expect(
        await ensureAppCheckActivated(
          planOverride: activePlan,
          loadSdk: () async => loadCalls++,
          activateProvider: (_) {
            activateCalls++;
            return Completer<void>().future;
          },
          timeout: const Duration(milliseconds: 15),
        ),
        isFalse,
      );
      expect(loadCalls, 3);
      expect(activateCalls, 1);

      // 4. Subsequent retry succeeds and stays cached.
      expect(
        await ensureAppCheckActivated(
          planOverride: activePlan,
          loadSdk: () async => loadCalls++,
          activateProvider: (_) async => activateCalls++,
        ),
        isTrue,
      );
      expect(loadCalls, 4);
      expect(activateCalls, 2);

      expect(
        await ensureAppCheckActivated(
          planOverride: activePlan,
          loadSdk: () async => loadCalls++,
          activateProvider: (_) async => activateCalls++,
        ),
        isTrue,
      );
      expect(loadCalls, 4);
      expect(activateCalls, 2);
    });

    test('caches non-retryable !plan.activate without invoking loader or activator', () async {
      var loadCalls = 0;
      var activateCalls = 0;

      final first = ensureAppCheckActivated(
        planOverride: disabledPlan,
        loadSdk: () async => loadCalls++,
        activateProvider: (_) async => activateCalls++,
      );
      expect(await first, isFalse);
      final second = ensureAppCheckActivated(
        planOverride: activePlan,
        loadSdk: () async => loadCalls++,
        activateProvider: (_) async => activateCalls++,
      );
      expect(identical(first, second), isTrue);
      expect(await second, isFalse);
      expect(loadCalls, 0);
      expect(activateCalls, 0);
    });
  });
}
