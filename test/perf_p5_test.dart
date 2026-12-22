import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/app.dart';
import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/auth_loader.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/poster_system.dart' show PosterStateCard;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _StubFirestore implements FirebaseFirestore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubAuth implements FirebaseAuth {
  @override
  User? get currentUser => null;

  @override
  Stream<User?> authStateChanges() => Stream<User?>.value(null);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SeedData _loadSeed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  setUp(resetAuthLoaderForTesting);
  tearDown(resetAuthLoaderForTesting);

  group('auth_loader single-flight', () {
    test('concurrent and repeated calls invoke loader only once', () async {
      var calls = 0;
      final gate = Completer<void>();
      Future<void> loader() {
        calls++;
        return gate.future;
      }

      final first = ensureFirebaseAuthLoaded(loader: loader);
      final second = ensureFirebaseAuthLoaded(loader: loader);
      expect(identical(first, second), isTrue);
      expect(calls, 1);

      gate.complete();
      await Future.wait([first, second]);

      await ensureFirebaseAuthLoaded(loader: loader);
      expect(calls, 1);
    });

    test('failed load resets cached future so subsequent retry succeeds', () async {
      var calls = 0;
      Future<void> loader() async {
        calls++;
        if (calls == 1) throw StateError('script load failed');
      }

      final first = ensureFirebaseAuthLoaded(loader: loader);
      final second = ensureFirebaseAuthLoaded(loader: loader);
      expect(identical(first, second), isTrue);

      await expectLater(first, throwsA(isA<StateError>()));
      await expectLater(second, throwsA(isA<StateError>()));
      expect(calls, 1);

      await ensureFirebaseAuthLoaded(loader: loader);
      expect(calls, 2);

      await ensureFirebaseAuthLoaded(loader: loader);
      expect(calls, 2);
    });

    test('stalled load exceeds timeout, fails shared callers, and clears cache for retry', () async {
      expect(kAuthScriptLoadTimeout, const Duration(seconds: 10));

      var calls = 0;
      final neverCompletes = Completer<void>();
      Future<void> loader() {
        calls++;
        return calls == 1 ? neverCompletes.future : Future<void>.value();
      }

      final first = ensureFirebaseAuthLoaded(
        loader: loader,
        timeout: const Duration(milliseconds: 20),
      );
      final second = ensureFirebaseAuthLoaded(
        loader: loader,
        timeout: const Duration(milliseconds: 20),
      );
      expect(identical(first, second), isTrue);
      expect(calls, 1);

      await expectLater(first, throwsA(isA<TimeoutException>()));
      await expectLater(second, throwsA(isA<TimeoutException>()));

      await ensureFirebaseAuthLoaded(loader: loader);
      expect(calls, 2);
    });

    test('late failure of timed-out attempt emits no uncaught zone errors and permits retry', () async {
      final uncaught = <Object>[];
      var calls = 0;

      await runZonedGuarded(
        () async {
          final gate = Completer<void>();
          await expectLater(
            ensureFirebaseAuthLoaded(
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

          await ensureFirebaseAuthLoaded(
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

    test('authScriptUrlForAttempt uses canonical URL on 0 and retry query param thereafter', () {
      const base = 'https://www.gstatic.com/firebasejs/13.1.0/firebase-auth.js';
      expect(authScriptUrlForAttempt(base, -1), base);
      expect(authScriptUrlForAttempt(base, 0), base);
      expect(authScriptUrlForAttempt(base, 1), '$base?retry=1');
      expect(authScriptUrlForAttempt(base, 2), '$base?retry=2');
      expect(authScriptUrlForAttempt('$base?v=1', 1), '$base?v=1&retry=1');
    });

    test('web auth_loader_web uses importModule and cache-busting retry URLs', () {
      final webLoader = File('lib/data/auth_loader_web.dart').readAsStringSync();
      expect(webLoader, contains('importModule('));
      expect(webLoader, contains('firebaseSDKVersion'));
      expect(webLoader, contains('urlForBase'));
      expect(webLoader, contains("globalContext['firebase_auth'] ??= module"));
      expect(webLoader, isNot(contains('injectSrcScript')));
    });
  });

  group('lazy auth isolation & AdminPage gate', () {
    testWidgets('public boot of ChurchPortalApp on / never triggers ensureFirebaseAuthLoaded', (tester) async {
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var authLoadCalls = 0;
      debugOnEnsureFirebaseAuthLoaded = () {
        authLoadCalls++;
        fail('ensureFirebaseAuthLoaded must not be called on public routes');
      };

      final container = ProviderContainer(
        overrides: [
          firebaseStatusProvider.overrideWithValue(
            const FirebaseStatus(available: true, appCheckActive: true),
          ),
          repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
          nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const ChurchPortalApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HomePage), findsOneWidget);
      expect(authLoadCalls, 0);
    });

    test('adminAuthLoadedProvider calls ensureFirebaseAuthLoaded only when Firebase is available', () async {
      var calls = 0;
      debugOnEnsureFirebaseAuthLoaded = () => calls++;

      final unavailable = ProviderContainer(
        overrides: [firebaseStatusProvider.overrideWithValue(FirebaseStatus.unavailable)],
      );
      addTearDown(unavailable.dispose);
      expect(await unavailable.read(adminAuthLoadedProvider.future), isFalse);
      expect(calls, 0);

      final available = ProviderContainer(
        overrides: [firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true))],
      );
      addTearDown(available.dispose);
      expect(await available.read(adminAuthLoadedProvider.future), isTrue);
      expect(calls, 1);
    });

    testWidgets('AdminPage shows loading indicator while adminAuthLoadedProvider is pending', (tester) async {
      final completer = Completer<bool>();
      addTearDown(() {
        if (!completer.isCompleted) completer.complete(false);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            adminAuthLoadedProvider.overrideWith((ref) => completer.future),
          ],
          child: const MaterialApp(
            locale: Locale('ar'),
            supportedLocales: [Locale('ar'), Locale('en')],
            localizationsDelegates: appLocalizationsDelegates,
            home: AdminPage(),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(PosterStateCard), findsOneWidget);
      expect(find.text('لوحة التحكم تتطلب إعداد Firebase.'), findsNothing);
    });

    testWidgets('AdminPage renders adminUnavailable when firebaseStatusProvider is unavailable', (tester) async {
      var calls = 0;
      debugOnEnsureFirebaseAuthLoaded = () => calls++;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(FirebaseStatus.unavailable),
          ],
          child: const MaterialApp(
            locale: Locale('ar'),
            supportedLocales: [Locale('ar'), Locale('en')],
            localizationsDelegates: appLocalizationsDelegates,
            home: AdminPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(calls, 0);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('لوحة التحكم تتطلب إعداد Firebase.'), findsOneWidget);
    });

    testWidgets('AdminPage renders ErrorState on auth load failure and recovers on retry', (tester) async {
      Object? capturedError;
      Map<String, String>? capturedTags;
      ErrorReporting.debugSink = (error, stack, tags) {
        capturedError = error;
        capturedTags = tags;
      };
      addTearDown(() => ErrorReporting.debugSink = null);

      var attempts = 0;
      final retryGate = Completer<void>();
      debugAuthScriptLoader = () {
        attempts++;
        if (attempts == 1) {
          return Future<void>.error(TimeoutException('auth load timed out'));
        }
        return retryGate.future;
      };
      final repo = AdminRepository(_StubFirestore(), _StubAuth());

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
            adminRepositoryProvider.overrideWith((ref) {
              final ready = ref.watch(adminAuthLoadedProvider).value ?? false;
              return ready ? repo : null;
            }),
          ],
          child: const MaterialApp(
            locale: Locale('ar'),
            supportedLocales: [Locale('ar'), Locale('en')],
            localizationsDelegates: appLocalizationsDelegates,
            home: AdminPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Immediate ErrorState with retry button — NOT inaccurate adminUnavailable.
      expect(attempts, 1);
      expect(capturedError, isA<TimeoutException>());
      expect(capturedTags?['section'], 'deferred_chunk');
      expect(capturedTags?['source'], 'firebase_auth');
      expect(find.byType(PosterStateCard), findsOneWidget);
      expect(find.text('لوحة التحكم تتطلب إعداد Firebase.'), findsNothing);
      final retryBtn = find.descendant(of: find.byType(PosterStateCard), matching: find.byType(FilledButton));
      expect(retryBtn, findsOneWidget);

      await tester.tap(retryBtn);
      await tester.pump();
      expect(attempts, 2);
      expect(find.byType(PosterStateCard), findsOneWidget);

      retryGate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(PosterStateCard), findsNothing);
      expect(find.byType(AdminLoginForm), findsOneWidget);
    });

    test('adminAuthLoadedProvider is autoDispose so leaving /admin clears failed state', () async {
      expect(adminAuthLoadedProvider.isAutoDispose, isTrue);
      expect(adminRepositoryProvider.isAutoDispose, isTrue);

      var attempts = 0;
      ErrorReporting.debugSink = (_, _, _) {};
      addTearDown(() => ErrorReporting.debugSink = null);

      debugAuthScriptLoader = () async {
        attempts++;
        if (attempts == 1) throw Exception('network offline');
      };

      final container = ProviderContainer(
        overrides: [
          firebaseStatusProvider.overrideWithValue(const FirebaseStatus(available: true)),
        ],
      );
      addTearDown(container.dispose);

      // Listen and let the first attempt fail, then cancel listener (simulates leaving /admin).
      final sub1 = container.listen(adminAuthLoadedProvider, (_, _) {});
      await expectLater(container.read(adminAuthLoadedProvider.future), throwsException);
      sub1.close();
      await Future<void>.delayed(Duration.zero);

      // Re-subscribing after autoDispose triggers a fresh load without manual invalidation.
      final sub2 = container.listen(adminAuthLoadedProvider, (_, _) {});
      addTearDown(sub2.close);
      expect(await container.read(adminAuthLoadedProvider.future), isTrue);
      expect(attempts, 2);
    });
  });

  group('deferred auth bootstrap guard', () {
    test('recovers on Auth-specific interop failures when web auth script is deferred', () {
      expect(
        isDeferredAuthInitFailure(
          webAuthDeferred: true,
          hasDefaultApp: true,
          error: StateError("TypeError: Cannot read properties of undefined (reading 'indexedDBLocalPersistence')"),
        ),
        isTrue,
      );
      expect(
        isDeferredAuthInitFailure(
          webAuthDeferred: true,
          hasDefaultApp: true,
          error: StateError("TypeError: undefined is not an object (evaluating 's.firebase_auth.initializeAuth')"),
        ),
        isTrue,
      );
      expect(
        isDeferredAuthInitFailure(
          webAuthDeferred: true,
          hasDefaultApp: true,
          error: StateError('Null check operator used on a null value'),
          stackTrace: StackTrace.fromString('#0 getAuthInstance (package:firebase_auth_web/src/interop/auth.dart:22)'),
        ),
        isTrue,
      );
    });

    test('preserves unavailable fallback for App Check, unrelated, timeout, or non-deferred failures', () {
      expect(
        isDeferredAuthInitFailure(
          webAuthDeferred: true,
          hasDefaultApp: true,
          error: StateError(
            "SecurityError: Failed to read the 'localStorage' property from 'Window': Access is denied for this document.",
          ),
          stackTrace: StackTrace.fromString(
            '#0 FirebaseAppCheckWeb.registerWith.<anonymous closure> '
            '(package:firebase_app_check_web/firebase_app_check_web.dart:48)',
          ),
        ),
        isFalse,
      );
      expect(
        isDeferredAuthInitFailure(
          webAuthDeferred: true,
          hasDefaultApp: true,
          error: StateError('Null check operator used on a null value'),
        ),
        isFalse,
      );
      expect(
        isDeferredAuthInitFailure(
          webAuthDeferred: false,
          hasDefaultApp: true,
          error: StateError("Cannot read properties of undefined (reading 'indexedDBLocalPersistence')"),
        ),
        isFalse,
      );
      expect(
        isDeferredAuthInitFailure(
          webAuthDeferred: true,
          hasDefaultApp: false,
          error: StateError("Cannot read properties of undefined (reading 'indexedDBLocalPersistence')"),
        ),
        isFalse,
      );
      expect(
        isDeferredAuthInitFailure(
          webAuthDeferred: true,
          hasDefaultApp: true,
          error: TimeoutException('10s'),
        ),
        isFalse,
      );
      expect(
        isDeferredAuthInitFailure(
          webAuthDeferred: true,
          hasDefaultApp: true,
          error: FirebaseException(plugin: 'core', code: 'duplicate-app'),
        ),
        isFalse,
      );
    });
  });
}
