import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/app_updater.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/app_update.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/accessible_nav.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/coptic_cross.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/update_banner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

Widget _buildTestApp({
  String initialLocation = '/',
  Locale locale = const Locale('ar'),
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
      locale: locale,
      theme: buildTheme(locale),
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

      // Title and subtitle are both visible with single-line subtitle (no awkward 2-line wrap, P0.3).
      expect(find.byKey(const Key('appBarShortTitle')), findsOneWidget);
      final subtitle = tester.widget<Text>(find.byKey(const Key('appBarSubtitle')));
      expect(subtitle.maxLines, 1);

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

    testWidgets('shrinks desktop logo badge via GPU scale on scroll and restores at top (RTL & LTR)',
        (tester) async {
      for (final locale in const [Locale('ar'), Locale('en')]) {
        tester.view.physicalSize = const Size(1366, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(_buildTestApp(initialLocation: '/scroll', locale: locale));
        await tester.pumpAndSettle();

        final isRtl = locale.languageCode == 'ar';
        final sealFinder = find.byType(SealTabHomeLink);
        final scaleFinder = find.byKey(const Key('sealTabScale'));

        final initialWidget = tester.widget<SealTabHomeLink>(sealFinder);
        expect(initialWidget.width, closeTo(68.0, 0.1));
        expect(initialWidget.height, closeTo(72.0, 0.1));
        final initialRect = tester.getRect(sealFinder);
        expect(initialRect.width, closeTo(68.0, 0.1));
        final initialMatrix = tester.widget<Transform>(scaleFinder).transform;
        expect(initialMatrix.storage[0], closeTo(1.0, 0.001));
        expect(initialMatrix.storage[5], closeTo(1.0, 0.001));

        await tester.drag(find.byType(ListView), const Offset(0, -300));
        await tester.pumpAndSettle();

        // Underlying widget dimensions remain invariant; rendered bounds scale uniformly anchored at top-start.
        final scrolledWidget = tester.widget<SealTabHomeLink>(sealFinder);
        expect(scrolledWidget.width, closeTo(68.0, 0.1));
        expect(scrolledWidget.height, closeTo(72.0, 0.1));
        final scrolledRect = tester.getRect(sealFinder);
        expect(scrolledRect.width, closeTo(58.0, 0.1));
        expect(scrolledRect.top, closeTo(initialRect.top, 0.1));
        if (isRtl) {
          expect(scrolledRect.right, closeTo(initialRect.right, 0.1));
        } else {
          expect(scrolledRect.left, closeTo(initialRect.left, 0.1));
        }
        final scrolledMatrix = tester.widget<Transform>(scaleFinder).transform;
        expect(scrolledMatrix.storage[0], closeTo(58.0 / 68.0, 0.001));
        expect(scrolledMatrix.storage[5], closeTo(58.0 / 68.0, 0.001));

        // Tapping the scaled seal still navigates home.
        await tester.tap(find.byKey(const Key('sealTabHome')));
        await tester.pumpAndSettle();
        expect(find.text('HomeScreen'), findsOneWidget);

        // Return to /scroll and verify restore to 1.0 when scrolling back to top.
        await tester.pumpWidget(_buildTestApp(initialLocation: '/scroll', locale: locale));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, -300));
        await tester.pumpAndSettle();
        await tester.drag(find.byType(ListView), const Offset(0, 300));
        await tester.pumpAndSettle();

        final restoredRect = tester.getRect(sealFinder);
        expect(restoredRect.width, closeTo(68.0, 0.1));
        final restoredMatrix = tester.widget<Transform>(scaleFinder).transform;
        expect(restoredMatrix.storage[0], closeTo(1.0, 0.001));
        expect(restoredMatrix.storage[5], closeTo(1.0, 0.001));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets(
        'crossing 24px vertical scroll scales SealTabHomeLink with zero AppShell/SealTab rebuilds and invariant ResizeImage cache key',
        (tester) async {
      // 1366x800 logical desktop viewport at DPR 2.0.
      tester.view.physicalSize = const Size(2732, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_buildTestApp(initialLocation: '/scroll'));
      await tester.pumpAndSettle();

      final sealImgFinder = find.descendant(of: find.byType(SealTab), matching: find.byType(Image));
      final initialImg = tester.widget<Image>(sealImgFinder);
      expect(initialImg.gaplessPlayback, isTrue);
      expect(initialImg.image, isA<ResizeImage>());
      final expectedCacheWidth = ChurchSeal.cacheWidthFor(tester.element(sealImgFinder), 68.0 * 0.76);
      expect((initialImg.image as ResizeImage).width, expectedCacheWidth);
      final initialProvider = initialImg.image;

      // SealTabHomeLink is wrapped directly inside a RepaintBoundary under Transform.scale.
      expect(
        find.ancestor(of: find.byType(SealTabHomeLink), matching: find.byType(RepaintBoundary)),
        findsWidgets,
      );

      var shellRebuilds = 0;
      var sealTabRebuilds = 0;
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
        if (e.widget is AppShell) shellRebuilds++;
        if (e.widget is SealTab) sealTabRebuilds++;
        prevHook?.call(e, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      // Scroll down past 24px and step through intermediate frames of the 200ms animation.
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        final frameImg = tester.widget<Image>(sealImgFinder);
        expect(frameImg.image, equals(initialProvider));
        expect((frameImg.image as ResizeImage).width, expectedCacheWidth);
        expect(frameImg.gaplessPlayback, isTrue);
      }
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(SealTabHomeLink)).width, closeTo(58.0, 0.1));

      // Scroll back to top and step through intermediate frames.
      await tester.drag(find.byType(ListView), const Offset(0, 300));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 40));
        final frameImg = tester.widget<Image>(sealImgFinder);
        expect(frameImg.image, equals(initialProvider));
        expect((frameImg.image as ResizeImage).width, expectedCacheWidth);
      }
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(SealTabHomeLink)).width, closeTo(68.0, 0.1));

      expect(shellRebuilds, 0, reason: '_AppShellState must not rebuild when crossing 24px vertical scroll');
      expect(sealTabRebuilds, 0, reason: 'SealTab must not rebuild during the GPU scale scroll transition');
    });

    testWidgets('reduced motion snaps desktop seal scale immediately with zero animation frames', (tester) async {
      tester.view.physicalSize = const Size(1366, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(1366, 800), disableAnimations: true),
          child: _buildTestApp(initialLocation: '/scroll'),
        ),
      );
      await tester.pumpAndSettle();

      final scaleFinder = find.byKey(const Key('sealTabScale'));
      expect(tester.widget<Transform>(scaleFinder).transform.storage[0], closeTo(1.0, 0.001));

      await tester.drag(find.byType(ListView), const Offset(0, -300));
      // Single pump (no settle): reduced motion uses Duration.zero so it snaps immediately.
      await tester.pump();
      expect(tester.widget<Transform>(scaleFinder).transform.storage[0], closeTo(58.0 / 68.0, 0.001));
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

  group('Bug 4: dropdown and drawer close on navigation', () {
    GoRouter buildRouter({String initialLocation = '/'}) => GoRouter(
          initialLocation: initialLocation,
          routes: [
            ShellRoute(
              builder: (context, state, child) => AppShell(
                location: state.uri.toString(),
                isWeb: false,
                child: child,
              ),
              routes: [
                GoRoute(path: '/', builder: (_, _) => const Text('HomeScreen')),
                GoRoute(path: '/about', builder: (_, _) => const Text('AboutScreen')),
                GoRoute(path: '/church-education', builder: (_, _) => const Text('EducationScreen')),
                GoRoute(path: '/mass-schedule', builder: (_, _) => const Text('ScheduleScreen')),
                GoRoute(path: '/notifications', builder: (_, _) => const Text('NotificationsScreen')),
                GoRoute(
                  path: '/section/:slug',
                  builder: (_, s) => Text('Section:${s.pathParameters['slug']}'),
                ),
              ],
            ),
          ],
        );

    Widget wrapRouter(GoRouter router, {ContentRepository? repo}) => ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo ?? SeedRepository(SeedData(const {}))),
            featuresProvider.overrideWithValue(
              const FeatureSettings(pushSettings: PushSettings(enabled: true)),
            ),
            featuresReadyProvider.overrideWithValue(true),
            assistantVisibleProvider.overrideWithValue(true),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
          ],
          child: MaterialApp.router(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            routerConfig: router,
          ),
        );

    testWidgets('selecting a built-in Services item closes dropdown immediately and does not remain on new page',
        (tester) async {
      final handle = tester.ensureSemantics();
      try {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final router = buildRouter();
        addTearDown(router.dispose);
        await tester.pumpWidget(wrapRouter(router));
        await tester.pumpAndSettle();

        final menuFinder = find.byKey(const Key('servicesMenuButton'));
        await tester.tap(menuFinder);
        await tester.pumpAndSettle();
        expect(find.byType(PopupMenuItem<String>), findsWidgets);
        expect(tester.getSemantics(menuFinder).flagsCollection.isExpanded, Tristate.isTrue);

        await tester.tap(find.byWidgetPredicate(
          (w) => w is PopupMenuItem<String> && w.value == '/church-education',
        ));
        // Even after a single frame (before 300ms exit transition would finish),
        // the new page renders cleanly with zero open menu overlay left behind.
        await tester.pump();
        await tester.pump();

        expect(find.text('EducationScreen'), findsOneWidget);
        expect(find.byType(PopupMenuItem<String>), findsNothing);
        expect(tester.getSemantics(menuFinder).flagsCollection.isExpanded, Tristate.isFalse);
      } finally {
        handle.dispose();
      }
    });

    testWidgets('selecting a custom Services category closes dropdown immediately and lands cleanly on /section/:slug',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = _CustomNavSeedRepo(
        cats: const [
          CustomCategory(id: 'youth', slug: 'youth', nameAr: 'خدمة الشباب', nameEn: 'Youth', showInNav: true),
        ],
        ents: const [
          CategoryEntry(id: 'e1', categoryId: 'youth', titleAr: 'اجتماع', titleEn: 'Meeting'),
        ],
      );
      final router = buildRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(wrapRouter(router, repo: repo));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('servicesMenuButton')));
      await tester.pumpAndSettle();
      expect(find.text('خدمة الشباب'), findsOneWidget);

      await tester.tap(find.text('خدمة الشباب'));
      await tester.pumpAndSettle();

      expect(find.text('Section:youth'), findsOneWidget);
      expect(find.byType(PopupMenuItem<String>), findsNothing);
    });

    testWidgets('external router navigation while Services or More dropdown is open dismisses popup cleanly',
        (tester) async {
      final handle = tester.ensureSemantics();
      try {
        tester.view.physicalSize = const Size(1180, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final router = buildRouter();
        addTearDown(router.dispose);
        await tester.pumpWidget(wrapRouter(router));
        await tester.pumpAndSettle();

        // 1) Open Services dropdown, then change route externally.
        final servicesBtn = find.byKey(const Key('servicesMenuButton'));
        await tester.ensureVisible(servicesBtn);
        await tester.pumpAndSettle();
        await tester.tap(servicesBtn);
        await tester.pumpAndSettle();
        expect(find.byType(PopupMenuItem<String>), findsWidgets);

        router.go('/about');
        await tester.pumpAndSettle();

        expect(find.text('AboutScreen'), findsOneWidget);
        expect(find.byType(PopupMenuItem<String>), findsNothing);
        expect(tester.getSemantics(servicesBtn).flagsCollection.isExpanded, Tristate.isFalse);

        // 2) Open More overflow menu (present on compact desktop 1180px), then change route externally.
        final moreBtn = find.byKey(const Key('moreMenuButton'));
        expect(moreBtn, findsOneWidget);
        await tester.ensureVisible(moreBtn);
        await tester.pumpAndSettle();
        await tester.tap(moreBtn);
        await tester.pumpAndSettle();
        expect(find.byType(PopupMenuItem<String>), findsWidgets);

        router.go('/church-education');
        await tester.pumpAndSettle();

        expect(find.text('EducationScreen'), findsOneWidget);
        expect(find.byType(PopupMenuItem<String>), findsNothing);
        expect(tester.getSemantics(moreBtn).flagsCollection.isExpanded, Tristate.isFalse);
      } finally {
        handle.dispose();
      }
    });

    testWidgets('navigation right after onOpened before popup first frame dismisses popup cleanly', (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final handle = tester.ensureSemantics();
      try {
        final router = buildRouter();
        addTearDown(router.dispose);
        await tester.pumpWidget(wrapRouter(router));
        await tester.pumpAndSettle();

        final moreBtn = find.byKey(const Key('moreMenuButton'));
        expect(moreBtn, findsOneWidget);

        // Open menu (runs itemBuilder + onOpened) and navigate before pumping the popup's first frame.
        await tester.tap(moreBtn);
        router.go('/church-education');
        await tester.pumpAndSettle();

        expect(find.text('EducationScreen'), findsOneWidget);
        expect(find.byType(PopupMenuItem<String>), findsNothing);
        expect(tester.getSemantics(moreBtn).flagsCollection.isExpanded, Tristate.isFalse);
      } finally {
        handle.dispose();
      }
    });

    testWidgets('mobile endDrawer closes automatically when route changes externally', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final router = buildRouter();
      addTearDown(router.dispose);
      await tester.pumpWidget(wrapRouter(router));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.menu_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(Drawer), findsOneWidget);

      router.go('/about');
      await tester.pumpAndSettle();

      expect(find.text('AboutScreen'), findsOneWidget);
      expect(find.byType(Drawer), findsNothing);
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

class _CustomNavSeedRepo extends SeedRepository {
  final List<CustomCategory> cats;
  final List<CategoryEntry> ents;
  _CustomNavSeedRepo({required this.cats, required this.ents}) : super(SeedData(const {}));

  @override
  Stream<List<CustomCategory>> categories() => Stream.value(cats);

  @override
  Stream<List<CategoryEntry>> entries() => Stream.value(ents);
}
