import 'dart:ui' show Tristate;

import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/accessible_nav.dart' show AccessibleServicesMenu;
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _TrackingRepo extends SeedRepository {
  _TrackingRepo(super.seed, {this.customCategories = const [], this.customEntries = const [], this.customPages = const []});

  final List<CustomCategory> customCategories;
  final List<CategoryEntry> customEntries;
  final List<CustomPage> customPages;

  int milestonesCalls = 0;
  int saintsCalls = 0;
  int categoriesCalls = 0;
  int entriesCalls = 0;
  int pagesCalls = 0;

  @override
  Stream<List<Milestone>> milestones() {
    milestonesCalls++;
    return super.milestones();
  }

  @override
  Stream<List<Saint>> saints() {
    saintsCalls++;
    return super.saints();
  }

  @override
  Stream<List<CustomCategory>> categories() {
    categoriesCalls++;
    return Stream.value(customCategories);
  }

  @override
  Stream<List<CategoryEntry>> entries() {
    entriesCalls++;
    return Stream.value(customEntries);
  }

  @override
  Stream<List<CustomPage>> pages() {
    pagesCalls++;
    return Stream.value(customPages);
  }
}

SeedData _sampleSeed({Map<String, dynamic> sections = const {}}) => SeedData({
      'settings': {
        'church': {
          'nameAr': 'كنيسة القديسين',
          'nameEn': 'Saints Church',
          'phones': [
            {'labelAr': 'مكتب الكنيسة', 'labelEn': 'Office', 'number': '01000000000', 'isMobile': true},
          ],
        },
        'features': {
          'sections': sections,
        },
      },
      'liturgies': {
        'sun-1': {
          'titleAr': 'القداس الأول',
          'titleEn': 'First Liturgy',
          'dayOfWeek': 7,
          'start': '07:00',
          'end': '09:00',
          'visible': true,
        },
      },
      'milestones': {
        'ms-1': {'year': '1990', 'titleAr': 'تأسيس الكنيسة', 'titleEn': 'Founding', 'visible': true},
      },
      'saints': {
        'maximus-domadius': {
          'nameAr': 'القديسان مكسيموس ودوماديوس',
          'nameEn': 'Sts Maximus & Domadius',
          'bioAr': 'سيرة',
          'bioEn': 'Bio',
          'visible': true,
        },
      },
    });

_TrackingRepo _sampleTrackingRepo({Map<String, dynamic> sections = const {}}) => _TrackingRepo(
      _sampleSeed(sections: sections),
      customCategories: const [
        CustomCategory(id: 'cat-1', slug: 'youth', nameAr: 'خدمة الشباب', nameEn: 'Youth', showInNav: true),
      ],
      customEntries: const [
        CategoryEntry(id: 'ent-1', categoryId: 'cat-1', titleAr: 'اجتماع الشباب', titleEn: 'Youth Meeting'),
      ],
      customPages: const [
        CustomPage(id: 'pg-1', slug: 'guide', titleAr: 'دليل الكنيسة', titleEn: 'Church Guide', showInNav: true, featured: true),
      ],
    );

Widget _shellApp({required String location, required _TrackingRepo repo}) {
  final router = GoRouter(
    initialLocation: location,
    routes: [
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.uri.toString(), isWeb: false, child: child),
        routes: [
          GoRoute(path: '/', builder: (_, _) => const Text('HomeStub')),
          GoRoute(path: '/mass-schedule', builder: (_, _) => const Text('MassStub')),
          GoRoute(path: '/readings', builder: (_, _) => const Text('ReadingsStub')),
          GoRoute(path: '/contact', builder: (_, _) => const Text('ContactStub')),
          GoRoute(path: '/section/:slug', builder: (_, state) => Text('SectionStub:${state.pathParameters['slug']}')),
        ],
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(repo),
      nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
      dailyVersesProvider.overrideWith((ref) async => const []),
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

Widget _homeApp({required _TrackingRepo repo}) {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, _) => const Scaffold(body: HomePage())),
    ],
  );
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(repo),
      nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
      dailyVersesProvider.overrideWith((ref) async => const []),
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

void _registerAppShellTests() {
  group('AppShell customNavItems narrow viewport gating', () {
    testWidgets('/readings on narrow viewport with closed drawer does not subscribe to custom collections',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repo = _sampleTrackingRepo();

      await tester.pumpWidget(_shellApp(location: '/readings', repo: repo));
      await tester.pumpAndSettle();

      expect(find.text('ReadingsStub'), findsOneWidget);
      expect((repo.categoriesCalls, repo.pagesCalls, repo.entriesCalls), (0, 0, 0));
    });

    testWidgets('/contact on narrow viewport with closed drawer does not subscribe, drawer open attaches listeners',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repo = _sampleTrackingRepo();

      await tester.pumpWidget(_shellApp(location: '/contact', repo: repo));
      await tester.pumpAndSettle();

      expect((repo.categoriesCalls, repo.pagesCalls, repo.entriesCalls), (0, 0, 0));

      final scaffold = tester.state<ScaffoldState>(find.byType(Scaffold).first);
      scaffold.openEndDrawer();
      await tester.pumpAndSettle();

      expect(repo.categoriesCalls, greaterThan(0));
      expect(repo.pagesCalls, greaterThan(0));
      expect(find.text('خدمة الشباب'), findsOneWidget);
    });
  });

  group('AppShell desktop _ServicesMenu lazy custom category gating', () {
    for (final route in const ['/', '/mass-schedule']) {
      testWidgets('desktop $route does not subscribe to categories/entries until Services menu opens', (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final repo = _sampleTrackingRepo();

        await tester.pumpWidget(_shellApp(location: route, repo: repo));
        await tester.pumpAndSettle();

        expect((repo.categoriesCalls, repo.entriesCalls), (0, 0));

        await tester.tap(find.byKey(const Key('servicesMenuButton')));
        await tester.pumpAndSettle();

        expect(repo.categoriesCalls, greaterThan(0));
        expect(repo.entriesCalls, greaterThan(0));
        expect(find.text('خدمة الشباب'), findsOneWidget);

        await tester.tap(find.text('خدمة الشباب'));
        await tester.pumpAndSettle();
        expect(find.text('SectionStub:youth'), findsOneWidget);
      });
    }

    testWidgets('desktop /section/<slug> marks Services menu selected and loads custom categories', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final repo = _sampleTrackingRepo();

        await tester.pumpWidget(_shellApp(location: '/section/youth', repo: repo));
        await tester.pumpAndSettle();

        expect(repo.categoriesCalls, greaterThan(0));
        expect(repo.entriesCalls, greaterThan(0));
        final menuFinder = find.byKey(const Key('servicesMenuButton'));
        expect(tester.getSemantics(find.byType(AccessibleServicesMenu)).flagsCollection.isSelected, Tristate.isTrue);

        await tester.tap(menuFinder);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('servicesMenuSelected-cat-youth')), findsOneWidget);
      } finally {
        handle.dispose();
      }
    });
  });
}

void _registerHomeDeferralTests() {
  group('HomePage deferred off-screen listeners', () {
    testWidgets('renders above-the-fold immediately and keeps all 5 below-the-fold streams unsubscribed after ContentReady.whenIdle until scrolled',
        (tester) async {
      ContentReady.debugIsWebOverride = true;
      ContentReady.debugAfterIdleOverride = (cb) => cb();
      addTearDown(ContentReady.resetForTest);

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repo = _sampleTrackingRepo();

      await tester.pumpWidget(_homeApp(repo: repo));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('homeHero')), findsOneWidget);
      expect(
        (repo.milestonesCalls, repo.saintsCalls, repo.categoriesCalls, repo.entriesCalls, repo.pagesCalls),
        (0, 0, 0, 0, 0),
      );
      expect(find.byKey(const Key('patronsBandSkeleton')), findsNothing);

      ContentReady.signal();
      await tester.pumpAndSettle();

      // Even after ContentReady.whenIdle completes, all 5 below-the-fold streams remain unsubscribed until scrolled.
      expect(
        (repo.milestonesCalls, repo.saintsCalls, repo.categoriesCalls, repo.entriesCalls, repo.pagesCalls),
        (0, 0, 0, 0, 0),
      );

      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('featuredPage-guide')),
        400,
        scrollable: scrollable,
      );
      expect(repo.pagesCalls, 1);
      expect(find.byKey(const Key('featuredPage-guide')), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('homePatron-maximus-domadius')),
        400,
        scrollable: scrollable,
      );
      expect(repo.saintsCalls, 1);
      expect(find.byKey(const ValueKey('homePatron-maximus-domadius')), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('homeMilestone-ms-1')),
        200,
        scrollable: scrollable,
      );
      expect(repo.milestonesCalls, 1);
      expect(find.byKey(const ValueKey('homeMilestone-ms-1')), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('dir-cat-youth')),
        400,
        scrollable: scrollable,
      );
      expect(repo.categoriesCalls, 1);
      expect(repo.entriesCalls, 1);
      expect(find.byKey(const ValueKey('dir-cat-youth')), findsOneWidget);
    });

    testWidgets('scrolling to off-screen sections triggers deferred listeners even before idle completes',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repo = _sampleTrackingRepo();

      await tester.pumpWidget(_homeApp(repo: repo));
      await tester.pump();
      await tester.pump();

      expect(repo.milestonesCalls, 0);
      expect(repo.saintsCalls, 0);

      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('homePatron-maximus-domadius')),
        400,
        scrollable: scrollable,
      );
      expect(repo.saintsCalls, 1);
      expect(find.byKey(const ValueKey('homePatron-maximus-domadius')), findsOneWidget);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('homeMilestone-ms-1')),
        200,
        scrollable: scrollable,
      );
      expect(repo.milestonesCalls, 1);
      expect(find.byKey(const ValueKey('homeMilestone-ms-1')), findsOneWidget);
    });
  });
}

void _registerFeatureToggleTests() {
  group('Feature toggles prevent listener subscriptions when off', () {
    testWidgets('disabled sections never subscribe even after idle and drawer open', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final repo = _sampleTrackingRepo(sections: const {
        Sections.milestones: false,
        Sections.saints: false,
        Sections.customSections: false,
        Sections.customPages: false,
      });

      await tester.pumpWidget(_homeApp(repo: repo));
      await tester.pumpAndSettle();

      expect(
        (repo.milestonesCalls, repo.saintsCalls, repo.categoriesCalls, repo.entriesCalls, repo.pagesCalls),
        (0, 0, 0, 0, 0),
      );
    });

    test('shouldSubscribeCustomNav gates narrow closed-drawer built-in routes', () {
      final results = [
        shouldSubscribeCustomNav(wide: false, drawerOpen: false, location: '/readings'),
        shouldSubscribeCustomNav(wide: false, drawerOpen: false, location: '/contact'),
        shouldSubscribeCustomNav(wide: false, drawerOpen: true, location: '/contact'),
        shouldSubscribeCustomNav(wide: false, drawerOpen: false, location: '/section/youth'),
      ];
      expect(results, [false, false, true, true]);
    });
  });
}

const _builtInServicesOff = <String, dynamic>{
  Sections.schedule: false,
  Sections.meetings: false,
  Sections.activities: false,
  Sections.services: false,
  Sections.customPages: false,
  Sections.customSections: true,
};

void _registerEmptyServicesMenuTests() {
  group('AppShell desktop _ServicesMenu empty-menu hiding', () {
    for (final route in const ['/', '/section/missing']) {
      testWidgets('hides servicesMenuButton on desktop $route when built-in routes are off and no nav custom categories exist',
          (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final repo = _TrackingRepo(
          _sampleSeed(sections: _builtInServicesOff),
          customCategories: const [
            CustomCategory(id: 'cat-hidden', slug: 'hidden', nameAr: 'مخفي', nameEn: 'Hidden', showInNav: false),
            CustomCategory(id: 'cat-empty', slug: 'empty', nameAr: 'فارغ', nameEn: 'Empty', showInNav: true),
          ],
          customEntries: const [
            CategoryEntry(id: 'ent-hidden', categoryId: 'cat-hidden', titleAr: 'عنصر', titleEn: 'Entry'),
          ],
        );

        await tester.pumpWidget(_shellApp(location: route, repo: repo));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('servicesMenuButton')), findsNothing);
      });
    }

    testWidgets('shows servicesMenuButton with custom category when built-in routes are off and navigates on tap',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final repo = _sampleTrackingRepo(sections: _builtInServicesOff);

      await tester.pumpWidget(_shellApp(location: '/', repo: repo));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('servicesMenuButton')), findsOneWidget);
      await tester.tap(find.byKey(const Key('servicesMenuButton')));
      await tester.pumpAndSettle();
      expect(find.text('خدمة الشباب'), findsOneWidget);

      await tester.tap(find.text('خدمة الشباب'));
      await tester.pumpAndSettle();
      expect(find.text('SectionStub:youth'), findsOneWidget);
    });

    testWidgets('on simulated web with built-in routes off, stays hidden without attaching custom listeners until idle resolves',
        (tester) async {
      ContentReady.debugIsWebOverride = true;
      ContentReady.debugAfterIdleOverride = (cb) => cb();
      addTearDown(ContentReady.resetForTest);

      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final repo = _sampleTrackingRepo(sections: _builtInServicesOff);

      await tester.pumpWidget(_shellApp(location: '/', repo: repo));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const Key('servicesMenuButton')), findsNothing);
      expect((repo.categoriesCalls, repo.entriesCalls), (0, 0));

      ContentReady.signal();
      await tester.pumpAndSettle();

      expect(repo.categoriesCalls, greaterThan(0));
      expect(repo.entriesCalls, greaterThan(0));
      expect(find.byKey(const Key('servicesMenuButton')), findsOneWidget);
    });
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);
  _registerAppShellTests();
  _registerEmptyServicesMenuTests();
  _registerHomeDeferralTests();
  _registerFeatureToggleTests();
}
