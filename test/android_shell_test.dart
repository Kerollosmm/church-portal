import 'package:church_portal/core/locale_storage.dart';
import 'package:church_portal/core/locale_storage_io.dart' as io;
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_quota.dart';
import 'package:church_portal/domain/assistant_settings.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/assistant_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/assistant_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

DateTime cairo(int y, int m, int d, int h, [int min = 0]) => CairoTime.at(y, m, d, h * 60 + min);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);

  group('locale_storage_io unit tests', () {
    test('preloaded cache returns saved language code', () async {
      SharedPreferences.setMockInitialValues({'church_portal_lang': 'en'});
      await io.initLanguageStore();

      expect(io.readLanguage('church_portal_lang'), 'en');
      const store = PlatformLanguageStore();
      expect(store.read(), 'en');
    });

    test('write updates cache immediately and writes through', () async {
      SharedPreferences.setMockInitialValues({'church_portal_lang': 'en'});
      await io.initLanguageStore();

      const store = PlatformLanguageStore();
      expect(store.read(), 'en');

      store.write('ar');
      expect(io.readLanguage('church_portal_lang'), 'ar');
      expect(store.read(), 'ar');
    });

    test('fallback returns null for unknown language codes or missing store', () async {
      SharedPreferences.setMockInitialValues({});
      await io.initLanguageStore();

      const store = PlatformLanguageStore();
      expect(store.read(), isNull);

      // Invalid language code should be rejected by PlatformLanguageStore.read
      store.write('fr');
      expect(store.read(), isNull);
    });
  });

  group('parentRouteOf route hierarchy', () {
    test('detail route navigates to listing section', () {
      expect(parentRouteOf('/church-education/m1'), '/church-education');
      expect(parentRouteOf('/about/priests/p1'), '/about');
      expect(parentRouteOf('/about/saints/s1'), '/about');
      expect(parentRouteOf('/public-services/f1'), '/public-services');
    });

    test('battery route navigates to notifications (INV-NAV-01)', () {
      expect(parentRouteOf('/notifications/battery'), '/notifications');
      expect(parentRouteOf('/notifications/battery/'), '/notifications');
      expect(parentRouteOf('/notifications/battery?brand=xiaomi'), '/notifications');
    });

    test('subpages navigate to root home route', () {
      expect(parentRouteOf('/about'), '/');
      expect(parentRouteOf('/mass-schedule'), '/');
      expect(parentRouteOf('/church-education'), '/');
      expect(parentRouteOf('/church-education'), '/');
      expect(parentRouteOf('/contact'), '/');
      expect(parentRouteOf('/'), '/');
    });

    test('section-placed custom pages navigate back to their parent section', () {
      const pages = [
        CustomPage(
          id: 'p1',
          slug: 'choir-guide',
          titleAr: 'دليل الكورال',
          placement: PagePlacements.section,
          categoryId: BuiltInSections.activities,
        ),
        CustomPage(
          id: 'p2',
          slug: 'youth-camp',
          titleAr: 'معسكر الشباب',
          placement: PagePlacements.section,
          categoryId: 'cat-youth',
        ),
        CustomPage(
          id: 'p3',
          slug: 'standalone',
          titleAr: 'صفحة مستقلة',
          placement: PagePlacements.link,
        ),
      ];
      const cats = [
        CustomCategory(id: 'cat-youth', slug: 'youth', nameAr: 'الشباب', nameEn: 'Youth'),
      ];

      expect(parentRouteOf('/page/choir-guide', FeatureSettings.defaults, pages, cats), '/church-activities');
      expect(parentRouteOf('/page/youth-camp', FeatureSettings.defaults, pages, cats), '/section/youth');
      expect(parentRouteOf('/page/standalone', FeatureSettings.defaults, pages, cats), '/');

      // Falls back to '/' when the parent section or customPages/customSections switch is off.
      const activitiesOff = FeatureSettings(sections: {Sections.activities: false});
      expect(parentRouteOf('/page/choir-guide', activitiesOff, pages, cats), '/');
      const customSectionsOff = FeatureSettings(sections: {Sections.customSections: false});
      expect(parentRouteOf('/page/youth-camp', customSectionsOff, pages, cats), '/');
      const customPagesOff = FeatureSettings(sections: {Sections.customPages: false});
      expect(parentRouteOf('/page/choir-guide', customPagesOff, pages, cats), '/');
    });
  });

  group('AppShell Android back navigation (PopScope)', () {
    late GoRouter testRouter;

    Widget buildTestApp({
      required String initialLocation,
      List<CustomPage> pages = const [],
      List<CustomCategory> categories = const [],
    }) {
      testRouter = GoRouter(
        initialLocation: initialLocation,
        routes: [
          ShellRoute(
            builder: (context, state, child) => AppShell(
              location: state.uri.toString(),
              child: child,
            ),
            routes: [
              GoRoute(path: '/', builder: (context, state) => const Text('HomeScreen')),
              GoRoute(path: '/about', builder: (context, state) => const Text('AboutScreen')),
              GoRoute(path: '/church-education', builder: (context, state) => const Text('EducationScreen')),
              GoRoute(path: '/church-education/:id', builder: (context, state) => const Text('EducationDetailScreen')),
              GoRoute(path: '/church-activities', builder: (context, state) => const Text('ActivitiesScreen')),
              GoRoute(path: '/section/:slug', builder: (context, state) => Text('Section:${state.pathParameters['slug']}')),
              GoRoute(path: '/page/:slug', builder: (context, state) => Text('Page:${state.pathParameters['slug']}')),
              GoRoute(path: '/notifications', builder: (context, state) => const Text('NotificationsScreen')),
              GoRoute(path: '/notifications/battery', builder: (context, state) => const Text('BatteryScreen')),
            ],
          ),
        ],
      );

      return ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          featuresReadyProvider.overrideWithValue(true),
          customPagesProvider.overrideWithValue(AsyncData(pages)),
          categoriesProvider.overrideWithValue(AsyncData(categories)),
          nowProvider.overrideWith((ref) => Stream.value(cairo(2026, 11, 7, 10))),
        ],
        child: MaterialApp.router(
          routerConfig: testRouter,
          locale: const Locale('ar'),
          theme: buildTheme(const Locale('ar')),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
        ),
      );
    }

    testWidgets('detail route navigates to parent route on back press', (tester) async {
      await tester.pumpWidget(buildTestApp(initialLocation: '/church-education/m1'));
      await tester.pumpAndSettle();

      expect(find.text('EducationDetailScreen'), findsOneWidget);

      final popped = await tester.binding.handlePopRoute();
      expect(popped, isTrue);
      await tester.pumpAndSettle();

      expect(find.text('EducationScreen'), findsOneWidget);
    });

    testWidgets('battery route navigates to notifications on back press and shows tooltip', (tester) async {
      await tester.pumpWidget(buildTestApp(initialLocation: '/notifications/battery'));
      await tester.pumpAndSettle();

      expect(find.text('BatteryScreen'), findsOneWidget);
      expect(find.byTooltip('العودة إلى الإشعارات'), findsOneWidget);

      final popped = await tester.binding.handlePopRoute();
      expect(popped, isTrue);
      await tester.pumpAndSettle();

      expect(find.text('NotificationsScreen'), findsOneWidget);
    });

    testWidgets('subpage route navigates to / on back press', (tester) async {
      await tester.pumpWidget(buildTestApp(initialLocation: '/about'));
      await tester.pumpAndSettle();

      expect(find.text('AboutScreen'), findsOneWidget);

      final popped = await tester.binding.handlePopRoute();
      expect(popped, isTrue);
      await tester.pumpAndSettle();

      expect(find.text('HomeScreen'), findsOneWidget);
    });

    testWidgets('section-placed custom pages navigate back to built-in or custom section', (tester) async {
      const pages = [
        CustomPage(
          id: 'p1',
          slug: 'choir-guide',
          titleAr: 'دليل الكورال',
          placement: PagePlacements.section,
          categoryId: BuiltInSections.activities,
        ),
        CustomPage(
          id: 'p2',
          slug: 'youth-camp',
          titleAr: 'معسكر الشباب',
          placement: PagePlacements.section,
          categoryId: 'cat-youth',
        ),
      ];
      const cats = [
        CustomCategory(id: 'cat-youth', slug: 'youth', nameAr: 'الشباب', nameEn: 'Youth'),
      ];

      await tester.pumpWidget(buildTestApp(initialLocation: '/page/choir-guide', pages: pages, categories: cats));
      await tester.pumpAndSettle();
      expect(find.text('Page:choir-guide'), findsOneWidget);
      expect(find.byTooltip('العودة إلى الأنشطة'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('ActivitiesScreen'), findsOneWidget);

      await tester.pumpWidget(buildTestApp(initialLocation: '/page/youth-camp', pages: pages, categories: cats));
      await tester.pumpAndSettle();
      expect(find.text('Page:youth-camp'), findsOneWidget);
      expect(find.byTooltip('العودة إلى الشباب'), findsOneWidget);
      await tester.tap(find.byKey(const Key('backParent')));
      await tester.pumpAndSettle();
      expect(find.text('Section:youth'), findsOneWidget);
    });

    testWidgets('home route shows exit toast on single back and exits on double back within 2s', (tester) async {
      bool didSystemExit = false;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'SystemNavigator.pop') {
            didSystemExit = true;
          }
          return null;
        },
      );

      await tester.pumpWidget(buildTestApp(initialLocation: '/'));
      await tester.pumpAndSettle();

      expect(find.text('HomeScreen'), findsOneWidget);

      // First back press shows confirmation SnackBar
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('اضغط مرة أخرى للخروج من التطبيق'), findsOneWidget);
      expect(didSystemExit, isFalse);

      // Second back press within 2s invokes SystemNavigator.pop()
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(didSystemExit, isTrue);
    });

    testWidgets('back press closes end drawer if open', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(buildTestApp(initialLocation: '/about'));
      await tester.pumpAndSettle();

      // Open drawer using the menu button
      final menuBtn = find.byIcon(Icons.menu_rounded);
      expect(menuBtn, findsOneWidget);
      await tester.tap(menuBtn);
      await tester.pumpAndSettle();

      // Drawer is open
      expect(find.byType(Drawer), findsOneWidget);

      // Back press closes drawer, stays on /about
      final popped = await tester.binding.handlePopRoute();
      expect(popped, isTrue);
      await tester.pumpAndSettle();

      expect(find.byType(Drawer), findsNothing);
      expect(find.text('AboutScreen'), findsOneWidget);
    });
  });

  group('AppShell bounded Android back history stack (ADR-191)', () {
    late GoRouter historyRouter;

    Widget buildHistoryApp({required String initialLocation}) {
      historyRouter = GoRouter(
        initialLocation: initialLocation,
        routes: [
          ShellRoute(
            builder: (context, state, child) => AppShell(
              location: state.uri.path,
              fullLocation: state.uri.toString(),
              isWeb: false,
              child: child,
            ),
            routes: [
              GoRoute(path: '/', builder: (_, _) => const Text('HomeScreen')),
              GoRoute(path: '/mass-schedule', builder: (_, _) => const Text('MassScheduleScreen')),
              GoRoute(path: '/about', builder: (_, _) => const Text('AboutScreen')),
              GoRoute(
                path: '/about/priests/:id',
                builder: (_, s) => Text('Priest:${s.pathParameters['id']}'),
              ),
              GoRoute(
                path: '/readings/:date',
                builder: (_, s) => Text('Reading:${s.pathParameters['date']}:${s.uri.queryParameters['tab'] ?? ''}'),
              ),
              GoRoute(
                path: '/search',
                builder: (_, s) => Text('Search:${s.uri.queryParameters['q'] ?? ''}'),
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
          nowProvider.overrideWith((ref) => Stream.value(cairo(2026, 11, 7, 10))),
        ],
        child: MaterialApp.router(
          routerConfig: historyRouter,
          locale: const Locale('ar'),
          theme: buildTheme(const Locale('ar')),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
        ),
      );
    }

    testWidgets('readings date hops step back while same-date tab switches stay in place', (tester) async {
      await tester.pumpWidget(buildHistoryApp(initialLocation: '/readings/2026-04-12?tab=katameros'));
      await tester.pumpAndSettle();
      expect(find.text('Reading:2026-04-12:katameros'), findsOneWidget);

      // Same-date tab switch replaces in place without adding a Back step.
      historyRouter.replace('/readings/2026-04-12?tab=verse');
      await tester.pumpAndSettle();
      expect(find.text('Reading:2026-04-12:verse'), findsOneWidget);

      // Date switch pushes the prior reading date (with its updated tab).
      historyRouter.go('/readings/2026-04-13?tab=verse');
      await tester.pumpAndSettle();
      expect(find.text('Reading:2026-04-13:verse'), findsOneWidget);

      // Hardware Back returns to 2026-04-12?tab=verse directly.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Reading:2026-04-12:verse'), findsOneWidget);

      // Next Back falls back to / (no extra step for katameros).
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('HomeScreen'), findsOneWidget);
    });

    testWidgets('readings AppBar back arrow goes directly to Home instead of stepping back', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(buildHistoryApp(initialLocation: '/mass-schedule'));
      await tester.pumpAndSettle();

      historyRouter.go('/readings/2026-04-12?tab=katameros');
      await tester.pumpAndSettle();
      historyRouter.go('/readings/2026-04-13?tab=katameros');
      await tester.pumpAndSettle();
      expect(find.text('Reading:2026-04-13:katameros'), findsOneWidget);

      await tester.tap(find.byKey(const Key('backHome')));
      await tester.pumpAndSettle();
      expect(find.text('HomeScreen'), findsOneWidget);
    });

    testWidgets('cross-page and related item hops step back through stack without loops', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(buildHistoryApp(initialLocation: '/mass-schedule'));
      await tester.pumpAndSettle();

      historyRouter.go('/about/priests/p1');
      await tester.pumpAndSettle();
      expect(find.text('Priest:p1'), findsOneWidget);

      historyRouter.go('/about/priests/p2');
      await tester.pumpAndSettle();
      expect(find.text('Priest:p2'), findsOneWidget);

      // Hardware Back -> /about/priests/p1
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Priest:p1'), findsOneWidget);

      // Phone AppBar Back -> /mass-schedule
      await tester.tap(find.byKey(const Key('backParent')));
      await tester.pumpAndSettle();
      expect(find.text('MassScheduleScreen'), findsOneWidget);

      // Hardware Back on empty stack -> / (no loop back to priest detail)
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('HomeScreen'), findsOneWidget);
    });

    testWidgets('search -> detail -> Back preserves /search?q=... query (PR #316)', (tester) async {
      await tester.pumpWidget(buildHistoryApp(initialLocation: '/search?q=mass'));
      await tester.pumpAndSettle();

      historyRouter.go('/about/priests/p1');
      await tester.pumpAndSettle();
      expect(find.text('Priest:p1'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Search:mass'), findsOneWidget);
      expect(historyRouter.routerDelegate.currentConfiguration.uri.toString(), '/search?q=mass');
    });

    testWidgets('cold launch to /about/priests/<id> falls back to /about via parentRouteOf', (tester) async {
      await tester.pumpWidget(buildHistoryApp(initialLocation: '/about/priests/p1'));
      await tester.pumpAndSettle();
      expect(find.text('Priest:p1'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('AboutScreen'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('HomeScreen'), findsOneWidget);
    });

    testWidgets('router normalizes full App Link URIs and blocks /admin and /app/android/ on non-web', (tester) async {
      final container = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
        featuresReadyProvider.overrideWithValue(true),
        isWebProvider.overrideWithValue(false),
        nowProvider.overrideWith((ref) => Stream.value(cairo(2026, 11, 7, 10))),
      ]);
      addTearDown(container.dispose);

      final router = container.read(routerProvider);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: router,
            locale: const Locale('ar'),
            theme: buildTheme(const Locale('ar')),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
          ),
        ),
      );
      await tester.pumpAndSettle();

      router.go('https://maximos-domadios-church.web.app/search?q=mass&lang=en');
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/search');
      expect(router.routerDelegate.currentConfiguration.uri.queryParameters['q'], 'mass');
      expect(router.routerDelegate.currentConfiguration.uri.queryParameters['lang'], 'en');

      router.go('https://maximos-domadios-church.web.app/admin');
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/admin');
      expect(find.byType(AppShell), findsOneWidget);

      router.go('https://maximos-domadios-church.web.app/app/android/church-portal-arm64.apk');
      await tester.pumpAndSettle();
      expect(router.routerDelegate.currentConfiguration.uri.path, '/app/android/church-portal-arm64.apk');
      expect(find.byType(AppShell), findsOneWidget);
    });
  });

  group('AssistantPage on Android', () {
    testWidgets('shows the same chat field as the web page', (tester) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          featuresReadyProvider.overrideWithValue(true),
          assistantVisibleProvider.overrideWithValue(true),
          settingsProvider.overrideWithStream((ref) => Stream.value(const ChurchSettings(
                nameAr: 'كنيسة',
                nameEn: 'Church',
                addressAr: 'الإسكندرية',
                addressEn: 'Alexandria',
              ))),
          assistantSettingsProvider.overrideWith((ref) => Stream.value(AssistantSettings.defaults)),
          assistantUsageStoreProvider.overrideWith((ref) async => MemoryUsageStore()),
        ],
        child: MaterialApp(
          locale: const Locale('ar'),
          theme: buildTheme(const Locale('ar')),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(body: AssistantPage()),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('فتح المساعد في المتصفح'), findsNothing);
      expect(find.byType(TextField), findsOneWidget);
    });
  });
}
