import 'dart:async';

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/cards.dart'
    show AddToCalendarButton, CalendarExportData, preloadEventCardMenuForTest, showEventCardMenu;
import 'package:church_portal/ui/widgets/common.dart' show Footer, preloadInstallGuideForTest;
import 'package:church_portal/ui/widgets/deferred_action.dart';
import 'package:church_portal/ui/widgets/install_banner.dart';
import 'package:church_portal/ui/widgets/item_image.dart' show preloadImageViewerForTest, showImageViewer;
import 'package:church_portal/ui/widgets/remind_me.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeInstallEnv implements InstallEnv {
  @override
  final String userAgent =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Safari/604.1';
  @override
  final String platform = 'iPhone';
  @override
  final bool isStandalone = false;
  @override
  final bool hasDeferredPrompt = false;
  @override
  bool installedEventReceived = false;

  _FakeInstallEnv();

  @override
  int get maxTouchPoints => 5;
  @override
  void clearInstalledSessionFlag() {}
  @override
  Future<bool> promptInstall() async => false;
  @override
  Map<String, dynamic>? readJson(String key) => null;
  @override
  void writeJson(String key, Map<String, dynamic> data) {}
  @override
  void remove(String key) {}
  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};
}

Widget _wrapApp({
  required Widget child,
  Locale locale = const Locale('en'),
  bool wrapInScaffold = true,
}) {
  final installEnv = _FakeInstallEnv();
  const installSettings = InstallSettings(enabled: true);
  final featuresMap = {
    'installPrompt': installSettings.enabled,
    'installAndroidUrl': installSettings.androidUrl,
    'installApkSizeMb': installSettings.apkSizeMb,
  };
  final features = FeatureSettings.fromMap(featuresMap);
  final seed = SeedData({
    'settings': {
      'church': const <String, dynamic>{},
      'features': featuresMap,
    },
  });
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(seed)),
      installEnvProvider.overrideWithValue(installEnv),
      installSettingsProvider.overrideWithValue(installSettings),
      contentReadyProvider.overrideWithValue(true),
      featuresProvider.overrideWithValue(features),
      featuresReadyProvider.overrideWithValue(true),
      settingsProvider.overrideWithStream((_) => Stream.value(ChurchSettings.fromMap(const {}))),
      nowProvider.overrideWith((_) => Stream.value(DateTime.utc(2026, 12, 1, 8, 0))),
      pushSettingsProvider.overrideWithValue(const PushSettings(enabled: true)),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: wrapInScaffold ? Scaffold(body: child) : child,
    ),
  );
}

void main() {
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await RemindMeButton.preloadSheetForTest();
    await InstallBanner.preloadGuideForTest();
    await preloadInstallGuideForTest();
    await preloadImageViewerForTest();
    await preloadEventCardMenuForTest();
  });

  late Object? capturedError;
  late Map<String, String>? capturedTags;

  setUp(() {
    capturedError = null;
    capturedTags = null;
    ErrorReporting.debugSink = (error, stack, tags) {
      capturedError = error;
      capturedTags = tags;
    };
  });

  tearDown(() {
    ErrorReporting.debugSink = null;
    debugDeferredActionLoader = null;
    debugDeferredActionAttemptReload = null;
    debugDeferredActionForceReload = null;
    debugDeferredActionIsOnline = null;
    debugCalendarIsWeb = null;
  });

  group('RemindMeButton deferred loading, error & retry (AR & EN)', () {
    for (final (locale, expectedErr, expectedRetry) in [
      (const Locale('ar'), 'تعذّر تحميل المحتوى الآن', 'إعادة المحاولة'),
      (const Locale('en'), 'Could not load data', 'Retry'),
    ]) {
      testWidgets('shows inline spinner, blocks duplicate taps, and retries on network failure (${locale.languageCode})',
          (tester) async {
        var loadCalls = 0;
        final firstCompleter = Completer<void>();
        debugDeferredActionLoader = (source, load) {
          expect(source, 'reminder_sheet');
          loadCalls++;
          if (loadCalls == 1) return firstCompleter.future;
          return load();
        };

        await tester.pumpWidget(
          _wrapApp(
            locale: locale,
            child: RemindMeButton(
              eventKey: 'lit-1',
              title: const {'ar': 'القداس الإلهي', 'en': 'Divine Liturgy'},
              startsAt: DateTime.utc(2026, 12, 10, 7, 0),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final btn = find.byType(RemindMeButton);
        expect(find.byType(DeferredActionSpinner), findsNothing);

        // First tap starts loading and shows inline spinner.
        await tester.tap(btn);
        await tester.pump();
        expect(loadCalls, 1);
        expect(find.byType(DeferredActionSpinner), findsOneWidget);

        // Duplicate tap while loading is ignored.
        await tester.tap(btn);
        await tester.pump();
        expect(loadCalls, 1);

        // Fail first attempt with transient network error.
        firstCompleter.completeError(Exception('Failed to fetch chunk'));
        await tester.pumpAndSettle();

        expect(find.byType(DeferredActionSpinner), findsNothing);
        expect(capturedError, isA<Exception>());
        expect(capturedTags?['section'], 'deferred_chunk');
        expect(capturedTags?['source'], 'reminder_sheet');
        expect(find.text(expectedErr), findsOneWidget);
        expect(find.text(expectedRetry), findsOneWidget);

        // Tapping Retry re-runs loadLibrary() and opens the reminder sheet.
        await tester.tap(find.text(expectedRetry));
        await tester.pumpAndSettle();
        expect(loadCalls, 2);
        expect(find.byType(BottomSheet), findsOneWidget);
      });
    }

    testWidgets('stale DeferredLoadException triggers auto-reload with 4s fallback and Retry calls forceReload',
        (tester) async {
      var autoReloadCalls = 0;
      var forceReloadCalls = 0;
      var loadCalls = 0;

      const mismatch = 'Loading https://maximos-domadios-church.web.app/main.dart.js_12.part.js failed: '
          'Success callback invoked but part main.dart.js_12.part.js not loaded.';
      debugDeferredActionLoader = (source, load) {
        loadCalls++;
        return Future<void>.error(DeferredLoadException(mismatch));
      };
      debugDeferredActionAttemptReload = (err) {
        autoReloadCalls++;
        return true;
      };
      debugDeferredActionForceReload = () {
        forceReloadCalls++;
        return true;
      };

      await tester.pumpWidget(
        _wrapApp(
          locale: const Locale('en'),
          child: RemindMeButton(
            eventKey: 'lit-stale',
            title: const {'ar': 'القداس', 'en': 'Divine Liturgy'},
            startsAt: DateTime.utc(2026, 12, 10, 7, 0),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(RemindMeButton));
      await tester.pump();

      // Auto-reload triggered; spinner stays visible for 4s before fallback snackbar.
      expect(autoReloadCalls, 1);
      expect(find.byType(DeferredActionSpinner), findsOneWidget);
      expect(find.text('Could not load data'), findsNothing);

      await tester.pump(const Duration(seconds: 3, milliseconds: 900));
      expect(find.byType(DeferredActionSpinner), findsOneWidget);
      expect(find.text('Could not load data'), findsNothing);

      // Past 4s: falls back to retry snackbar + ErrorReporting.
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.byType(DeferredActionSpinner), findsNothing);
      expect(capturedError, isA<DeferredLoadException>());
      expect(capturedTags?['source'], 'reminder_sheet');
      expect(find.text('Could not load data'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      // Tapping Retry invokes forceReloadStaleDeferredChunk instead of loadLibrary().
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(forceReloadCalls, 1);
      expect(loadCalls, 1);
      expect(find.byType(DeferredActionSpinner), findsOneWidget);

      // Complete the 4s fallback timer cleanly so no timers remain pending.
      await tester.pump(const Duration(seconds: 4, milliseconds: 100));
      await tester.pumpAndSettle();
      expect(find.byType(DeferredActionSpinner), findsNothing);
    });

    testWidgets('Retry ignores forceReload when action is already in flight', (tester) async {
      var forceReloadCalls = 0;
      var loadCalls = 0;
      final secondCompleter = Completer<void>();

      debugDeferredActionLoader = (source, load) {
        loadCalls++;
        if (loadCalls == 1) {
          return Future<void>.error(DeferredLoadException('stale chunk not loaded'));
        }
        return secondCompleter.future;
      };
      debugDeferredActionAttemptReload = (_) => false;
      debugDeferredActionForceReload = () {
        forceReloadCalls++;
        return true;
      };

      await tester.pumpWidget(
        _wrapApp(
          child: RemindMeButton(
            eventKey: 'lit-inflight',
            title: const {'ar': 'القداس', 'en': 'Divine Liturgy'},
            startsAt: DateTime.utc(2026, 12, 10, 7, 0),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // First tap fails immediately and displays the Retry snackbar.
      await tester.tap(find.byType(RemindMeButton));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);

      // Start a second in-flight action on the same guardKey before tapping Retry.
      await tester.tap(find.byType(RemindMeButton));
      await tester.pump();
      expect(loadCalls, 2);
      expect(find.byType(DeferredActionSpinner), findsOneWidget);

      // Tapping Retry while in flight must NOT call forceReload().
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(forceReloadCalls, 0);

      secondCompleter.completeError(Exception('done'));
      await tester.pumpAndSettle();
    });

    testWidgets('Retry ignores forceReload after leaving the page (unmounted context)', (tester) async {
      var forceReloadCalls = 0;
      var loadCalls = 0;

      debugDeferredActionLoader = (source, load) {
        loadCalls++;
        return Future<void>.error(DeferredLoadException('stale chunk not loaded'));
      };
      debugDeferredActionAttemptReload = (_) => false;
      debugDeferredActionForceReload = () {
        forceReloadCalls++;
        return true;
      };

      late NavigatorState nav;
      await tester.pumpWidget(
        _wrapApp(
          wrapInScaffold: false,
          child: Builder(
            builder: (ctx) {
              nav = Navigator.of(ctx);
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      unawaited(
        nav.push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: RemindMeButton(
                eventKey: 'lit-unmount',
                title: const {'ar': 'القداس', 'en': 'Divine Liturgy'},
                startsAt: DateTime.utc(2026, 12, 10, 7, 0),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(RemindMeButton));
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);

      // Leave the page so the button's context is unmounted while the snackbar remains.
      nav.pop();
      await tester.pumpAndSettle();
      expect(find.byType(RemindMeButton), findsNothing);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(forceReloadCalls, 0);
      expect(loadCalls, 1);
    });

    testWidgets('Retry clears loading and releases guard when fallback wait is cancelled', (tester) async {
      var forceReloadCalls = 0;
      var loadCalls = 0;
      final loadingStates = <bool>[];
      final handle = DeferredActionHandle();
      addTearDown(handle.dispose);

      debugDeferredActionLoader = (source, load) {
        loadCalls++;
        if (loadCalls == 1) {
          return Future<void>.error(DeferredLoadException('stale chunk not loaded'));
        }
        return Future<void>.value();
      };
      debugDeferredActionAttemptReload = (_) => false;
      debugDeferredActionForceReload = () {
        forceReloadCalls++;
        return true;
      };

      late BuildContext hostContext;
      await tester.pumpWidget(
        _wrapApp(
          child: Builder(
            builder: (ctx) {
              hostContext = ctx;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await runDeferredAction(
        context: hostContext,
        loadLibrary: () async {},
        source: 'test_cancel',
        onLoaded: () async {},
        onLoadingChanged: loadingStates.add,
        handle: handle,
      );
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);
      loadingStates.clear();

      // Tap Retry to enter forceReload fallback wait, then cancel handle before 4s timeout.
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(forceReloadCalls, 1);
      expect(loadingStates, [true]);

      handle.dispose();
      await tester.pump();
      expect(loadingStates, [true, false]);

      // In-flight guard must also be released so a subsequent action can proceed.
      var loaded = false;
      await runDeferredAction(
        context: hostContext,
        loadLibrary: () async {},
        source: 'test_cancel',
        onLoaded: () async {
          loaded = true;
        },
      );
      expect(loaded, isTrue);
    });

    testWidgets('offline DeferredLoadException Retry runs in place without page reload', (tester) async {
      var loadCalls = 0;
      var forceReloadCalls = 0;

      const offlineErr =
          'Loading https://maximos-domadios-church.web.app/main.dart.js_12.part.js failed: Failed to fetch';
      debugDeferredActionIsOnline = () => false;
      debugDeferredActionAttemptReload = (_) => false;
      debugDeferredActionForceReload = () {
        forceReloadCalls++;
        return true;
      };
      debugDeferredActionLoader = (source, load) {
        loadCalls++;
        if (loadCalls < 3) return Future<void>.error(DeferredLoadException(offlineErr));
        return load();
      };

      await tester.pumpWidget(
        _wrapApp(
          locale: const Locale('en'),
          child: RemindMeButton(
            eventKey: 'lit-offline',
            title: const {'ar': 'القداس', 'en': 'Divine Liturgy'},
            startsAt: DateTime.utc(2026, 12, 10, 7, 0),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(RemindMeButton));
      await tester.pumpAndSettle();
      expect((loadCalls, forceReloadCalls, find.text('Retry').evaluate().length), (1, 0, 1));

      // Still offline: tapping Retry invokes runDeferredAction in place, never forceReload.
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect((loadCalls, forceReloadCalls, find.text('Retry').evaluate().length), (2, 0, 1));

      // Subsequent in-place Retry opens the reminder sheet without page reload.
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect((loadCalls, forceReloadCalls, find.byType(BottomSheet).evaluate().length), (3, 0, 1));
    });

    testWidgets('online DeferredLoadException Retry triggers forceReload even without 404 text', (tester) async {
      var loadCalls = 0;
      var forceReloadCalls = 0;

      const missingPartNo404 =
          'Loading https://maximos-domadios-church.web.app/main.dart.js_12.part.js failed: script load error';
      debugDeferredActionIsOnline = () => true;
      debugDeferredActionAttemptReload = (_) => false;
      debugDeferredActionForceReload = () {
        forceReloadCalls++;
        return true;
      };
      debugDeferredActionLoader = (source, load) {
        loadCalls++;
        return Future<void>.error(DeferredLoadException(missingPartNo404));
      };

      await tester.pumpWidget(
        _wrapApp(
          locale: const Locale('en'),
          child: RemindMeButton(
            eventKey: 'lit-404',
            title: const {'ar': 'القداس', 'en': 'Divine Liturgy'},
            startsAt: DateTime.utc(2026, 12, 10, 7, 0),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(RemindMeButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect((forceReloadCalls, loadCalls), (1, 1));

      await tester.pump(const Duration(seconds: 4, milliseconds: 100));
      await tester.pumpAndSettle();
    });
  });

  group('AddToCalendarButton deferred loading, error & retry (AR & EN)', () {
    for (final (locale, expectedErr, expectedRetry) in [
      (const Locale('ar'), 'تعذّر تحميل المحتوى الآن', 'إعادة المحاولة'),
      (const Locale('en'), 'Could not load data', 'Retry'),
    ]) {
      testWidgets('shows spinner, blocks duplicate taps, and retries calendar export (${locale.languageCode})',
          (tester) async {
        final launched = <String>[];
        const channel = MethodChannel('plugins.flutter.io/url_launcher');
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
          final args = call.arguments;
          if (args is Map && args['url'] is String) launched.add(args['url'] as String);
          return true;
        });
        addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
        debugCalendarIsWeb = false;

        var loadCalls = 0;
        final firstCompleter = Completer<void>();
        debugDeferredActionLoader = (source, load) {
          expect(source, 'reminder_sheet');
          loadCalls++;
          if (loadCalls == 1) return firstCompleter.future;
          return load();
        };

        await tester.pumpWidget(
          _wrapApp(
            locale: locale,
            child: AddToCalendarButton(
              uid: 'lit-cal-1',
              title: 'Divine Liturgy',
              startsAt: DateTime.utc(2026, 12, 10, 7, 0),
              filename: 'divine_liturgy.ics',
            ),
          ),
        );
        await tester.pumpAndSettle();

        final btn = find.byType(AddToCalendarButton);
        await tester.tap(btn);
        await tester.pump();
        expect(loadCalls, 1);
        expect(find.byType(DeferredActionSpinner), findsOneWidget);

        // Duplicate tap ignored while loading.
        await tester.tap(btn);
        await tester.pump();
        expect(loadCalls, 1);

        // Transient error shows localized retry snackbar.
        firstCompleter.completeError(Exception('network error'));
        await tester.pumpAndSettle();

        expect(find.byType(DeferredActionSpinner), findsNothing);
        expect(capturedTags?['section'], 'deferred_chunk');
        expect(capturedTags?['source'], 'reminder_sheet');
        expect(find.text(expectedErr), findsOneWidget);
        expect(launched, isEmpty);

        // Retry succeeds and exports calendar event.
        await tester.tap(find.text(expectedRetry));
        await tester.pumpAndSettle();
        expect(loadCalls, 2);
        expect(launched, isNotEmpty);
        expect(launched.single, contains('calendar.google.com'));
      });
    }
  });

  group('InstallBanner deferred loading, error & retry (AR & EN)', () {
    for (final (locale, expectedErr, expectedRetry, expectedSheetTitle) in [
      (const Locale('ar'), 'تعذّر تحميل المحتوى الآن', 'إعادة المحاولة', 'إضافة الموقع للشاشة الرئيسية'),
      (const Locale('en'), 'Could not load data', 'Retry', 'Add site to Home Screen'),
    ]) {
      testWidgets('shows spinner, blocks duplicate taps, and retries install sheet (${locale.languageCode})',
          (tester) async {
        var loadCalls = 0;
        final firstCompleter = Completer<void>();
        debugDeferredActionLoader = (source, load) {
          expect(source, 'apk_install_guide');
          loadCalls++;
          if (loadCalls == 1) return firstCompleter.future;
          return load();
        };

        await tester.pumpWidget(
          _wrapApp(
            locale: locale,
            child: const InstallBanner(currentPath: '/', delay: Duration.zero, isWeb: true),
          ),
        );
        await tester.pumpAndSettle();

        final btn = find.byType(FilledButton);
        await tester.tap(btn);
        await tester.pump();
        expect(loadCalls, 1);
        expect(find.byType(DeferredActionSpinner), findsOneWidget);

        // Duplicate tap ignored while loading.
        await tester.tap(btn);
        await tester.pump();
        expect(loadCalls, 1);

        firstCompleter.completeError(Exception('offline'));
        await tester.pumpAndSettle();

        expect(find.byType(DeferredActionSpinner), findsNothing);
        expect(capturedTags?['section'], 'deferred_chunk');
        expect(capturedTags?['source'], 'apk_install_guide');
        expect(find.text(expectedErr), findsOneWidget);

        await tester.tap(find.text(expectedRetry));
        await tester.pumpAndSettle();
        expect(loadCalls, 2);
        expect(find.text(expectedSheetTitle), findsOneWidget);
      });
    }
  });

  group('Footer & Drawer install entry deferred loading, error & retry', () {
    testWidgets('Footer install button shows spinner, blocks duplicate taps, and retries on failure', (tester) async {
      var loadCalls = 0;
      final firstCompleter = Completer<void>();
      debugDeferredActionLoader = (source, load) {
        expect(source, 'apk_install_guide');
        loadCalls++;
        if (loadCalls == 1) return firstCompleter.future;
        return load();
      };

      await tester.pumpWidget(
        _wrapApp(
          locale: const Locale('en'),
          child: const SingleChildScrollView(child: Footer(isWeb: true)),
        ),
      );
      await tester.pumpAndSettle();

      final btn = find.byKey(const Key('footerInstallApp'));
      await tester.ensureVisible(btn);
      await tester.tap(btn);
      await tester.pump();
      expect(loadCalls, 1);
      expect(find.byType(DeferredActionSpinner), findsOneWidget);

      await tester.tap(btn);
      await tester.pump();
      expect(loadCalls, 1);

      firstCompleter.completeError(Exception('chunk fetch failed'));
      await tester.pumpAndSettle();

      expect(find.byType(DeferredActionSpinner), findsNothing);
      expect(capturedTags?['source'], 'apk_install_guide');
      expect(find.text('Could not load data'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(loadCalls, 2);
      expect(find.text('Add site to Home Screen'), findsOneWidget);
    });

    testWidgets('Drawer Get the app pops drawer and surfaces retry snackbar on hostContext', (tester) async {
      tester.view.physicalSize = const Size(390, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var loadCalls = 0;
      debugDeferredActionLoader = (source, load) {
        expect(source, 'apk_install_guide');
        loadCalls++;
        if (loadCalls == 1) return Future<void>.error(Exception('drawer fetch error'));
        return load();
      };

      await tester.pumpWidget(
        _wrapApp(
          locale: const Locale('ar'),
          wrapInScaffold: false,
          child: const AppShell(
            location: '/',
            isWeb: true,
            child: SizedBox(height: 400),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('القائمة'));
      await tester.pumpAndSettle();

      final drawerItem = find.byKey(const Key('drawerInstallApp'));
      expect(drawerItem, findsOneWidget);
      await tester.ensureVisible(drawerItem);
      await tester.tap(drawerItem);
      await tester.pumpAndSettle();

      // Drawer is closed, and retry snackbar appears on hostContext.
      expect(find.byKey(const Key('drawerInstallApp')), findsNothing);
      expect(capturedTags?['section'], 'deferred_chunk');
      expect(capturedTags?['source'], 'apk_install_guide');
      expect(find.text('تعذّر تحميل المحتوى الآن'), findsOneWidget);
      expect(find.text('إعادة المحاولة'), findsOneWidget);

      // Tapping Retry on hostContext opens the install sheet.
      await tester.tap(find.text('إعادة المحاولة'));
      await tester.pumpAndSettle();
      expect(loadCalls, 2);
      expect(find.text('إضافة الموقع للشاشة الرئيسية'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('Loading buttons preserve 48x48 touch targets and zero overflow across 320/400/1400 px (AR & EN)',
      (tester) async {
    addTearDown(tester.view.reset);

    for (final c in [
      (width: 320.0, locale: const Locale('ar')),
      (width: 400.0, locale: const Locale('en')),
      (width: 1400.0, locale: const Locale('ar')),
    ]) {
      final completer = Completer<void>();
      debugDeferredActionLoader = (source, load) => completer.future;

      tester.view.physicalSize = Size(c.width, 720);
      tester.view.devicePixelRatio = 1.0;

      await tester.pumpWidget(
        KeyedSubtree(
          key: UniqueKey(),
          child: _wrapApp(
            locale: c.locale,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      RemindMeButton(
                        eventKey: 'lit-resp',
                        title: const {'ar': 'القداس', 'en': 'Divine Liturgy'},
                        startsAt: DateTime.utc(2026, 12, 10, 7, 0),
                      ),
                      AddToCalendarButton(
                        uid: 'lit-resp',
                        title: 'Divine Liturgy',
                        startsAt: DateTime.utc(2026, 12, 10, 7, 0),
                        filename: 'lit.ics',
                      ),
                    ],
                  ),
                  const InstallBanner(currentPath: '/', delay: Duration.zero, isWeb: true),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(RemindMeButton));
      await tester.tap(find.byType(AddToCalendarButton));
      await tester.pump();

      expect(find.byType(DeferredActionSpinner), findsNWidgets(2));
      expect(tester.getSize(find.byType(RemindMeButton)).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(find.byType(AddToCalendarButton)).height, greaterThanOrEqualTo(48));
      expect(tester.takeException(), isNull, reason: 'width=${c.width} locale=${c.locale}');

      completer.completeError(Exception('cancel'));
      await tester.pumpAndSettle();
    }
  });

  group('loadDeferredLibraryWithStaleReload', () {
    testWidgets('returns true on success without calling reload', (tester) async {
      var reloadCalled = false;
      debugDeferredActionLoader = (source, load) async {};
      debugDeferredActionAttemptReload = (_) {
        reloadCalled = true;
        return false;
      };
      addTearDown(() {
        debugDeferredActionLoader = null;
        debugDeferredActionAttemptReload = null;
      });

      final ok = await loadDeferredLibraryWithStaleReload(
        loadLibrary: () async {},
        section: 'notifications',
        source: 'web_push_sync',
      );
      expect(ok, isTrue);
      expect(reloadCalled, isFalse);
    });

    testWidgets('triggers stale-chunk reload and falls back to false after 4s timeout', (tester) async {
      var reloadCalled = false;
      debugDeferredActionLoader = (source, load) async {
        throw DeferredLoadException('Loading web_push failed: not loaded');
      };
      debugDeferredActionAttemptReload = (_) {
        reloadCalled = true;
        return true;
      };
      addTearDown(() {
        debugDeferredActionLoader = null;
        debugDeferredActionAttemptReload = null;
      });

      final handle = DeferredActionHandle();
      addTearDown(handle.dispose);

      bool? result;
      unawaited(
        loadDeferredLibraryWithStaleReload(
          loadLibrary: () async {},
          section: 'deferred_chunk',
          source: 'web_push_repository',
          handle: handle,
        ).then((v) => result = v),
      );
      await tester.pump();
      expect(reloadCalled, isTrue);
      expect(result, isNull);

      await tester.pump(const Duration(seconds: 4));
      expect(result, isFalse);
    });

    testWidgets('returns false immediately when reload is not attempted', (tester) async {
      debugDeferredActionLoader = (source, load) async {
        throw Exception('network error');
      };
      debugDeferredActionAttemptReload = (_) => false;
      addTearDown(() {
        debugDeferredActionLoader = null;
        debugDeferredActionAttemptReload = null;
      });

      final ok = await loadDeferredLibraryWithStaleReload(
        loadLibrary: () async {},
        section: 'notifications',
        source: 'web_push_resume',
      );
      expect(ok, isFalse);
    });

    testWidgets('skips stale-chunk reload when owner handle is already disposed', (tester) async {
      final completer = Completer<void>();
      var reloadCalled = false;
      debugDeferredActionLoader = (source, load) => completer.future;
      debugDeferredActionAttemptReload = (_) {
        reloadCalled = true;
        return true;
      };
      addTearDown(() {
        debugDeferredActionLoader = null;
        debugDeferredActionAttemptReload = null;
      });

      final handle = DeferredActionHandle();
      final future = loadDeferredLibraryWithStaleReload(
        loadLibrary: () async {},
        section: 'deferred_chunk',
        source: 'web_push_repository',
        handle: handle,
      );
      handle.dispose();
      completer.completeError(DeferredLoadException('Loading web_push failed: not loaded'));

      final ok = await future;
      expect(ok, isFalse);
      expect(reloadCalled, isFalse);
    });
  });

  group('showImageViewer deferred loading, stale-chunk reload & retry (AR & EN)', () {
    for (final (locale, expectedErr, expectedRetry) in [
      (const Locale('ar'), 'تعذّر تحميل المحتوى الآن', 'إعادة المحاولة'),
      (const Locale('en'), 'Could not load data', 'Retry'),
    ]) {
      testWidgets('deduplicates rapid taps and retries on transient failure (${locale.languageCode})', (tester) async {
        var loadCalls = 0;
        final firstCompleter = Completer<void>();
        debugDeferredActionLoader = (source, load) {
          expect(source, 'image_viewer_dialog');
          loadCalls++;
          if (loadCalls == 1) return firstCompleter.future;
          return load();
        };

        await tester.pumpWidget(_wrapApp(
          locale: locale,
          child: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showImageViewer(ctx, const MediaImage.url('https://example.com/a.jpg')),
              child: const Text('Open'),
            ),
          ),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.tap(find.text('Open'));
        await tester.pump();
        expect(loadCalls, 1);

        firstCompleter.completeError(Exception('chunk offline'));
        await tester.pumpAndSettle();
        expect(
          (capturedTags?['section'], capturedTags?['source'], find.text(expectedErr).evaluate().length),
          ('deferred_chunk', 'image_viewer_dialog', 1),
        );

        await tester.tap(find.text(expectedRetry));
        await tester.pumpAndSettle();
        expect((loadCalls, find.byKey(const Key('imageViewerClose')).evaluate().length), (2, 1));
      });
    }

    testWidgets('stale DeferredLoadException triggers auto-reload and Retry calls forceReload', (tester) async {
      var autoReloadCalls = 0;
      var forceReloadCalls = 0;
      debugDeferredActionLoader = (_, _) => Future<void>.error(DeferredLoadException('stale image chunk not loaded'));
      debugDeferredActionAttemptReload = (_) {
        autoReloadCalls++;
        return true;
      };
      debugDeferredActionForceReload = () {
        forceReloadCalls++;
        return true;
      };

      await tester.pumpWidget(_wrapApp(
        child: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () => showImageViewer(ctx, const MediaImage.url('https://example.com/b.jpg')),
            child: const Text('Open'),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pump();
      expect((autoReloadCalls, find.text('Retry').evaluate().length), (1, 0));

      await tester.pump(const Duration(seconds: 4, milliseconds: 100));
      await tester.pumpAndSettle();
      expect((capturedTags?['source'], find.text('Retry').evaluate().length), ('image_viewer_dialog', 1));

      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(forceReloadCalls, 1);

      await tester.pump(const Duration(seconds: 4, milliseconds: 100));
      await tester.pumpAndSettle();
    });
  });

  group('showEventCardMenu deferred loading, stale-chunk reload & retry (AR & EN)', () {
    for (final (locale, expectedErr, expectedRetry) in [
      (const Locale('ar'), 'تعذّر تحميل المحتوى الآن', 'إعادة المحاولة'),
      (const Locale('en'), 'Could not load data', 'Retry'),
    ]) {
      testWidgets('deduplicates rapid taps and retries on transient failure (${locale.languageCode})', (tester) async {
        var loadCalls = 0;
        final firstCompleter = Completer<void>();
        debugDeferredActionLoader = (source, load) {
          expect(source, 'event_card_menu');
          loadCalls++;
          if (loadCalls == 1) return firstCompleter.future;
          return load();
        };

        await tester.pumpWidget(_wrapApp(
          locale: locale,
          child: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showEventCardMenu(
                ctx,
                title: 'Divine Liturgy',
                calendar: CalendarExportData(
                  uid: 'lit-1',
                  title: 'Divine Liturgy',
                  startsAt: DateTime.utc(2026, 12, 10, 7, 0),
                  filename: 'lit.ics',
                ),
                onShare: () {},
              ),
              child: const Text('Menu'),
            ),
          ),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Menu'));
        await tester.pump();
        await tester.tap(find.text('Menu'));
        await tester.pump();
        expect(loadCalls, 1);

        firstCompleter.completeError(Exception('chunk offline'));
        await tester.pumpAndSettle();
        expect(
          (capturedTags?['section'], capturedTags?['source'], find.text(expectedErr).evaluate().length),
          ('deferred_chunk', 'event_card_menu', 1),
        );

        await tester.tap(find.text(expectedRetry));
        await tester.pumpAndSettle();
        expect(
          (
            loadCalls,
            find.byKey(const Key('cardMenuAddToCalendar')).evaluate().length,
            find.byKey(const Key('cardMenuShare')).evaluate().length,
          ),
          (2, 1, 1),
        );
      });
    }

    testWidgets('stale DeferredLoadException triggers auto-reload and Retry calls forceReload', (tester) async {
      var autoReloadCalls = 0;
      var forceReloadCalls = 0;
      debugDeferredActionLoader = (_, _) => Future<void>.error(DeferredLoadException('stale menu chunk not loaded'));
      debugDeferredActionAttemptReload = (_) {
        autoReloadCalls++;
        return true;
      };
      debugDeferredActionForceReload = () {
        forceReloadCalls++;
        return true;
      };

      await tester.pumpWidget(_wrapApp(
        child: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () => showEventCardMenu(ctx, title: 'Vespers', onShare: () {}),
            child: const Text('Menu'),
          ),
        ),
      ));
      await tester.tap(find.text('Menu'));
      await tester.pump();
      expect((autoReloadCalls, find.text('Retry').evaluate().length), (1, 0));

      await tester.pump(const Duration(seconds: 4, milliseconds: 100));
      await tester.pumpAndSettle();
      expect((capturedTags?['source'], find.text('Retry').evaluate().length), ('event_card_menu', 1));

      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(forceReloadCalls, 1);

      await tester.pump(const Duration(seconds: 4, milliseconds: 100));
      await tester.pumpAndSettle();
    });
  });
}
