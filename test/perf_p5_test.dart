import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/app.dart';
import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/data/auth_loader.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/firebase_bootstrap.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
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
  });

  group('deferred auth bootstrap guard', () {
    test('recovers only when web has default app and non-Firebase non-timeout error with auth deferred', () {
      expect(
        isDeferredAuthInitFailure(
          isWeb: true,
          authScriptDeferred: true,
          hasDefaultApp: true,
          error: StateError('Null check operator used on a null value'),
        ),
        isTrue,
      );
      expect(
        isDeferredAuthInitFailure(
          isWeb: false,
          authScriptDeferred: true,
          hasDefaultApp: true,
          error: StateError('x'),
        ),
        isFalse,
      );
      expect(
        isDeferredAuthInitFailure(
          isWeb: true,
          authScriptDeferred: false,
          hasDefaultApp: true,
          error: StateError('x'),
        ),
        isFalse,
      );
      expect(
        isDeferredAuthInitFailure(
          isWeb: true,
          authScriptDeferred: true,
          hasDefaultApp: false,
          error: StateError('x'),
        ),
        isFalse,
      );
      expect(
        isDeferredAuthInitFailure(
          isWeb: true,
          authScriptDeferred: true,
          hasDefaultApp: true,
          error: TimeoutException('10s'),
        ),
        isFalse,
      );
      expect(
        isDeferredAuthInitFailure(
          isWeb: true,
          authScriptDeferred: true,
          hasDefaultApp: true,
          error: FirebaseException(plugin: 'core', code: 'duplicate-app'),
        ),
        isFalse,
      );
    });
  });
}
