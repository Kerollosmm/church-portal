import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/app_updater.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/accessible_nav.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/update_banner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

Widget _buildTestApp({
  String initialLocation = '/',
  UpdateDecision? updateDecision,
  AppUpdater? updater,
}) {
  final router = GoRouter(
    initialLocation: initialLocation,
    errorBuilder: (context, state) => AppShell(
      location: state.uri.toString(),
      isWeb: false,
      child: const Text('NotFoundScreen'),
    ),
    routes: [
      ShellRoute(
        builder: (context, state, child) => AppShell(
          location: state.uri.toString(),
          isWeb: false,
          child: child,
        ),
        routes: [
          GoRoute(path: '/', builder: (context, state) => const Text('HomeScreen')),
          GoRoute(path: '/about', builder: (context, state) => const Text('AboutScreen')),
          GoRoute(path: '/readings', builder: (context, state) => const Text('ReadingsScreen')),
          GoRoute(path: '/search', builder: (context, state) => const Text('SearchScreen')),
          GoRoute(path: '/notifications', builder: (context, state) => const Text('NotificationsScreen')),
          GoRoute(path: '/ask', builder: (context, state) => const Text('AskScreen')),
          GoRoute(
            path: '/scroll',
            builder: (context, state) => ListView.builder(
              itemCount: 30,
              itemBuilder: (_, i) => SizedBox(height: 60, child: Text('Row $i')),
            ),
          ),
        ],
      ),
    ],
  );

  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      featuresProvider.overrideWithValue(FeatureSettings.defaults),
      featuresReadyProvider.overrideWithValue(true),
      nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
      if (updateDecision != null) updateDecisionProvider.overrideWith((ref) async => updateDecision),
      if (updater != null) appUpdaterProvider.overrideWithValue(updater),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      locale: const Locale('ar'),
      theme: buildTheme(const Locale('ar')),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
    ),
  );
}

Future<void> _openDrawer(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpAndSettle();

  final scaffoldState = tester.state<ScaffoldState>(find.byType(Scaffold).first);
  scaffoldState.openEndDrawer();
  await tester.pumpAndSettle();
  expect(find.byType(Drawer), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);

  group('AppDrawer navigation uses hostContext after pop', () {
    testWidgets('nav tile tap closes drawer and navigates without deactivated context error', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await _openDrawer(tester);

      final aboutTile = find.descendant(
        of: find.byType(Drawer),
        matching: find.widgetWithText(ListTile, 'عن الكنيسة'),
      );
      expect(aboutTile, findsOneWidget);
      await tester.tap(aboutTile);
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.text('AboutScreen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('drawer search button closes drawer and navigates to /search', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await _openDrawer(tester);

      await tester.tap(find.byKey(const Key('drawerSearch')));
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.text('SearchScreen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('drawer seal long press closes drawer and navigates to /notifications', (tester) async {
      await tester.pumpWidget(_buildTestApp());
      await _openDrawer(tester);

      await tester.longPress(find.byKey(const ValueKey('drawer-seal-open-notifications')));
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.text('NotificationsScreen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('drawer navigation works from GoRouter.errorBuilder outside ShellRoute', (tester) async {
      await tester.pumpWidget(_buildTestApp(initialLocation: '/does-not-exist'));
      await _openDrawer(tester);
      expect(find.text('NotFoundScreen'), findsOneWidget);

      final aboutTile = find.descendant(
        of: find.byType(Drawer),
        matching: find.widgetWithText(ListTile, 'عن الكنيسة'),
      );
      await tester.tap(aboutTile);
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.text('AboutScreen'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('AppShell forced and optional Android updates', () {
    const forcedDecision = UpdateDecision(
      hasUpdate: true,
      forced: true,
      targetBuild: 8,
      targetVersion: '1.0.7',
      notesAr: 'تحديث إلزامي',
      notesEn: 'Required update',
      asset: ApkAsset(url: 'https://example.com/app.apk', sha256: 'abc', size: 1000),
    );

    const optionalDecision = UpdateDecision(
      hasUpdate: true,
      forced: false,
      targetBuild: 9,
      targetVersion: '1.0.8',
      notesAr: 'تحديث اختياري',
      notesEn: 'Optional update',
      asset: ApkAsset(url: 'https://example.com/app.apk', sha256: 'abc', size: 1000),
    );

    testWidgets('auto-opens non-dismissible UpdateSheet on forced update and blocks Back', (tester) async {
      final ctrl = StreamController<UpdateDownloadProgress>.broadcast();
      addTearDown(ctrl.close);
      final updater = _DeterminateDownloadUpdater(ctrl.stream);

      await tester.pumpWidget(_buildTestApp(updateDecision: forcedDecision, updater: updater));
      await tester.pump();
      await tester.pump();
      ctrl.add(const UpdateDownloadProgress(downloadedBytes: 500, totalBytes: 1000, percent: 0.5));
      await tester.pumpAndSettle();

      expect(find.byType(UpdateSheet), findsOneWidget);
      final barrier = tester.widget<ModalBarrier>(find.byType(ModalBarrier).last);
      expect(barrier.dismissible, isFalse);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(UpdateSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('focus mode does not suppress or dismiss forced UpdateSheet and does not stack duplicates',
        (tester) async {
      final ctrl = StreamController<UpdateDownloadProgress>.broadcast();
      addTearDown(ctrl.close);
      final updater = _DeterminateDownloadUpdater(ctrl.stream);

      await tester.pumpWidget(_buildTestApp(
        initialLocation: '/readings',
        updateDecision: forcedDecision,
        updater: updater,
      ));
      final container = ProviderScope.containerOf(tester.element(find.byType(AppShell)));
      container.read(readerFocusModeProvider.notifier).setFocus(true);
      await tester.pump();
      await tester.pump();
      ctrl.add(const UpdateDownloadProgress(downloadedBytes: 500, totalBytes: 1000, percent: 0.5));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('appUpdateBanner')), findsNothing);
      expect(find.byType(UpdateSheet), findsOneWidget);

      // Toggling focus mode off and back on keeps the single modal open without duplicating it.
      container.read(readerFocusModeProvider.notifier).setFocus(false);
      await tester.pumpAndSettle();
      container.read(readerFocusModeProvider.notifier).setFocus(true);
      await tester.pumpAndSettle();
      expect(find.byType(UpdateSheet), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('optional update shows banner without auto-opening UpdateSheet and hides banner in focus mode',
        (tester) async {
      await tester.pumpWidget(_buildTestApp(
        initialLocation: '/readings',
        updateDecision: optionalDecision,
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('appUpdateBanner')), findsOneWidget);
      expect(find.byType(UpdateSheet), findsNothing);

      final container = ProviderScope.containerOf(tester.element(find.byType(AppShell)));
      container.read(readerFocusModeProvider.notifier).setFocus(true);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('appUpdateBanner')), findsNothing);
      expect(find.byType(UpdateSheet), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('Desktop navbar polish', () {
    testWidgets('moves Ask and Notifications into More dropdown below 1280px and restores them at 1280px+',
        (tester) async {
      tester.view.physicalSize = const Size(1150, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
          featuresProvider.overrideWithValue(
            const FeatureSettings(pushSettings: PushSettings(enabled: true)),
          ),
          featuresReadyProvider.overrideWithValue(true),
          assistantVisibleProvider.overrideWithValue(true),
          nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
        ],
        child: MaterialApp.router(
          routerConfig: GoRouter(
            initialLocation: '/',
            routes: [
              ShellRoute(
                builder: (context, state, child) => AppShell(
                  location: state.uri.toString(),
                  isWeb: false,
                  child: child,
                ),
                routes: [
                  GoRoute(path: '/', builder: (context, state) => const Text('HomeScreen')),
                  GoRoute(path: '/ask', builder: (context, state) => const Text('AskScreen')),
                  GoRoute(path: '/notifications', builder: (context, state) => const Text('NotificationsScreen')),
                ],
              ),
            ],
          ),
          locale: const Locale('ar'),
          theme: buildTheme(const Locale('ar')),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
        ),
      ));
      await tester.pumpAndSettle();

      // Title and subtitle are both visible with multi-line subtitle support (no single-line cutoff).
      expect(find.byKey(const Key('appBarShortTitle')), findsOneWidget);
      final subtitle = tester.widget<Text>(find.byKey(const Key('appBarSubtitle')));
      expect(subtitle.maxLines, 2);

      // Below 1280px: More dropdown is shown, direct Ask & Notifications links are hidden from top-level bar.
      final moreBtn = find.byKey(const Key('moreMenuButton'));
      expect(moreBtn, findsOneWidget);
      expect(find.text('اسأل الكنيسة'), findsNothing);
      expect(find.text('الإشعارات'), findsNothing);

      // Open More dropdown and navigate to Notifications.
      await tester.ensureVisible(moreBtn);
      await tester.pumpAndSettle();
      await tester.tap(moreBtn);
      await tester.pumpAndSettle();
      expect(find.text('اسأل الكنيسة'), findsOneWidget);
      expect(find.text('الإشعارات'), findsOneWidget);

      await tester.tap(find.text('الإشعارات'));
      await tester.pumpAndSettle();
      expect(find.text('NotificationsScreen'), findsOneWidget);

      // At 1366px (>= 1280px): More dropdown disappears and Ask & Notifications return to top-level bar.
      tester.view.physicalSize = const Size(1366, 800);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('moreMenuButton')), findsNothing);
      expect(find.text('اسأل الكنيسة'), findsOneWidget);
      expect(find.text('الإشعارات'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('shrinks desktop logo badge on scroll and restores at top', (tester) async {
      tester.view.physicalSize = const Size(1366, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_buildTestApp(initialLocation: '/scroll'));
      await tester.pumpAndSettle();

      final initialSeal = tester.widget<SealTabHomeLink>(find.byType(SealTabHomeLink));
      expect(initialSeal.width, closeTo(88.0, 0.1));
      expect(initialSeal.height, closeTo(108.0, 0.1));

      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();

      final scrolledSeal = tester.widget<SealTabHomeLink>(find.byType(SealTabHomeLink));
      expect(scrolledSeal.width, closeTo(60.0, 0.1));
      expect(scrolledSeal.height, closeTo(72.0, 0.1));

      await tester.drag(find.byType(ListView), const Offset(0, 300));
      await tester.pumpAndSettle();

      final restoredSeal = tester.widget<SealTabHomeLink>(find.byType(SealTabHomeLink));
      expect(restoredSeal.width, closeTo(88.0, 0.1));
      expect(restoredSeal.height, closeTo(108.0, 0.1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('crossing 24px vertical scroll updates SealTabHomeLink without rebuilding _AppShellState',
        (tester) async {
      tester.view.physicalSize = const Size(1366, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_buildTestApp(initialLocation: '/scroll'));
      await tester.pumpAndSettle();

      var shellRebuilds = 0;
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
        if (e.widget is AppShell) shellRebuilds++;
        prevHook?.call(e, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.widget<SealTabHomeLink>(find.byType(SealTabHomeLink)).width, closeTo(60.0, 0.1));

      await tester.drag(find.byType(ListView), const Offset(0, 300));
      await tester.pumpAndSettle();
      expect(tester.widget<SealTabHomeLink>(find.byType(SealTabHomeLink)).width, closeTo(88.0, 0.1));

      expect(shellRebuilds, 0, reason: '_AppShellState must not rebuild when crossing 24px vertical scroll');
    });

    testWidgets('unrelated MediaQuery viewInsets change does not rebuild AppShell via reducedMotionOf', (tester) async {
      tester.view.physicalSize = const Size(1366, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final insets = ValueNotifier<EdgeInsets>(EdgeInsets.zero);
      addTearDown(insets.dispose);
      final app = _buildTestApp(initialLocation: '/scroll');

      await tester.pumpWidget(
        ValueListenableBuilder<EdgeInsets>(
          valueListenable: insets,
          builder: (_, value, child) => MediaQuery(
            data: MediaQueryData(size: const Size(1366, 800), viewInsets: value),
            child: child!,
          ),
          child: app,
        ),
      );
      await tester.pumpAndSettle();

      var shellRebuilds = 0;
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
        if (e.widget is AppShell) shellRebuilds++;
        prevHook?.call(e, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      insets.value = const EdgeInsets.only(bottom: 240);
      await tester.pump();
      expect(shellRebuilds, 0, reason: 'Unrelated viewInsets change must not rebuild AppShell');
    });
  });
}

class _DeterminateDownloadUpdater extends AppUpdater {
  final Stream<UpdateDownloadProgress> _stream;
  _DeterminateDownloadUpdater(this._stream);

  @override
  Stream<UpdateDownloadProgress> downloadUpdate(
    ApkAsset asset, {
    required int build,
    void Function()? onCancel,
  }) =>
      _stream;
}
