import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  _registerHistoryAndLangTests();
  _registerClearButtonTests();
  _registerLiturgyDeepLinkTests();
  _registerBackToSearchTests();
  _registerChurchInfoAndLayoutTests();
  _registerEditorialShellTests();
  _registerSuggestionsAndClampingTests();
  _registerMemoizationAndVirtualizationTests();
}

Map<String, dynamic> _loadSeedRaw() =>
    jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;

Future<void> _pumpFrames(WidgetTester tester, {int count = 12}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

class _TestHarness {
  final ProviderContainer container;
  final GoRouter router;
  const _TestHarness(this.container, this.router);
}

Future<_TestHarness> _pumpApp(
  WidgetTester tester, {
  Locale locale = const Locale('ar'),
  String initialRoute = '/search',
  Size size = const Size(390, 844),
  DateTime? now,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final effectiveRepo = _FixtureSearchRepo(SeedData(_loadSeedRaw()));
  final pinnedNow = now ?? DateTime.utc(2026, 3, 10, 10);
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(effectiveRepo),
    localeProvider.overrideWith(() => _FixedLocale(locale)),
    nowProvider.overrideWith((_) => Stream.value(pinnedNow)),
  ]);
  addTearDown(container.dispose);
  final router = container.read(routerProvider);

  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      routerConfig: router,
    ),
  ));
  router.go(initialRoute);
  await _pumpFrames(tester, count: 16);
  return _TestHarness(container, router);
}

List<Map<String, Object?>> _captureRouteUpdates(WidgetTester tester) {
  final updates = <Map<String, Object?>>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.navigation, (call) async {
    if (call.method == 'routeInformationUpdated') {
      final raw = call.arguments as Map<Object?, Object?>;
      updates.add({for (final e in raw.entries) '${e.key}': e.value});
    }
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.navigation, null));
  return updates;
}

void _registerHistoryAndLangTests() {
  testWidgets('typing pauses on /search replace history in place instead of pushing entries', (tester) async {
    final updates = _captureRouteUpdates(tester);
    final harness = await _pumpApp(tester, initialRoute: '/about');
    harness.router.go('/search');
    await _pumpFrames(tester, count: 12);
    updates.clear();

    await tester.enterText(find.byKey(const Key('site-search-field')), 'قداس');
    await tester.pump(const Duration(milliseconds: 300));
    await _pumpFrames(tester, count: 6);

    await tester.enterText(find.byKey(const Key('site-search-field')), 'قداس الجمعة');
    await tester.pump(const Duration(milliseconds: 300));
    await _pumpFrames(tester, count: 6);

    final searchUpdates = updates.where((u) => (u['uri'] as String? ?? '').startsWith('/search')).toList();
    expect(searchUpdates, isNotEmpty);
    expect(searchUpdates.every((u) => u['replace'] == true), isTrue);
    expect(harness.router.routerDelegate.currentConfiguration.uri.queryParameters['q'], 'قداس الجمعة');
    expect(harness.router.routerDelegate.currentConfiguration.uri.queryParameters.containsKey('lang'), isFalse);
  });

  testWidgets('English mode preserves lang=en on /search replace without duplicate redirects', (tester) async {
    final updates = _captureRouteUpdates(tester);
    final harness = await _pumpApp(tester, locale: const Locale('en'), initialRoute: '/search?lang=en');
    updates.clear();

    await tester.enterText(find.byKey(const Key('site-search-field')), 'ZZYouthUnique');
    await tester.pump(const Duration(milliseconds: 300));
    await _pumpFrames(tester, count: 6);

    final uri = harness.router.routerDelegate.currentConfiguration.uri;
    expect(uri.path, '/search');
    expect(uri.queryParameters['q'], 'ZZYouthUnique');
    expect(uri.queryParameters['lang'], 'en');

    final searchUpdates = updates.where((u) => (u['uri'] as String? ?? '').startsWith('/search')).toList();
    expect(searchUpdates, hasLength(1));
    expect(searchUpdates.single['replace'], isTrue);
  });
}

void _registerClearButtonTests() {
  testWidgets('Clear (x) button appears immediately on first character and disappears immediately on clear',
      (tester) async {
    await _pumpApp(tester, initialRoute: '/search');
    expect(find.byKey(const Key('site-search-clear')), findsNothing);

    // Enter one character and pump a single frame (well before the 250ms debounce).
    await tester.enterText(find.byKey(const Key('site-search-field')), 'ق');
    await tester.pump();
    expect(find.byKey(const Key('site-search-clear')), findsOneWidget);

    await tester.tap(find.byKey(const Key('site-search-clear')));
    await tester.pump();
    expect(find.byKey(const Key('site-search-clear')), findsNothing);
    expect(tester.widget<TextField>(find.byKey(const Key('site-search-field'))).controller!.text, isEmpty);
  });
}

void _registerLiturgyDeepLinkTests() {
  testWidgets('tapping a weekly liturgy opens /mass-schedule on the matching weekday tab and highlights it',
      (tester) async {
    final harness = await _pumpApp(tester, locale: const Locale('en'), initialRoute: '/search?q=ZZFridayMass&lang=en');

    final hit = find.byKey(const ValueKey('search-hit-liturgy-lit-fri'));
    expect(hit, findsOneWidget);
    await tester.tap(hit);
    await _pumpFrames(tester, count: 16);

    final uri = harness.router.routerDelegate.currentConfiguration.uri;
    expect(uri.path, '/mass-schedule');
    expect(uri.queryParameters['day'], 'friday');
    expect(uri.queryParameters['highlight'], 'lit-fri');

    final fridayChip = tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Friday'));
    expect(fridayChip.selected, isTrue);
    expect(find.byKey(const Key('highlighted-target')), findsOneWidget);
  });

  testWidgets('tapping a seasonal liturgy opens /mass-schedule in seasonal mode and highlights it', (tester) async {
    final harness = await _pumpApp(tester, locale: const Locale('en'), initialRoute: '/search?q=ZZHolyWeek&lang=en');

    final hit = find.byKey(const ValueKey('search-hit-liturgy-lit-hw'));
    expect(hit, findsOneWidget);
    await tester.tap(hit);
    await _pumpFrames(tester, count: 16);

    final uri = harness.router.routerDelegate.currentConfiguration.uri;
    expect(uri.path, '/mass-schedule');
    expect(uri.queryParameters['season'], '1');
    expect(uri.queryParameters['highlight'], 'lit-hw');

    final modeToggle = tester.widget<SegmentedButton<bool>>(find.byKey(const Key('scheduleModeToggle')));
    expect(modeToggle.selected, const {true});
    expect(find.byKey(const Key('highlighted-target')), findsOneWidget);
  });
}

void _registerBackToSearchTests() {
  testWidgets('desktop detail Back link returns to /search?q=... with query and lang=en preserved', (tester) async {
    final harness = await _pumpApp(
      tester,
      locale: const Locale('en'),
      initialRoute: '/search?q=ZZYouthUnique&lang=en',
      size: const Size(1280, 900),
    );

    await tester.tap(find.byKey(const ValueKey('search-hit-meeting-search-youth')));
    await _pumpFrames(tester, count: 14);
    expect(harness.router.routerDelegate.currentConfiguration.uri.path, '/church-education/search-youth');

    await tester.tap(find.byKey(const Key('detailBackLink')));
    await _pumpFrames(tester, count: 14);

    final uri = harness.router.routerDelegate.currentConfiguration.uri;
    expect(uri.path, '/search');
    expect(uri.queryParameters['q'], 'ZZYouthUnique');
    expect(uri.queryParameters['lang'], 'en');
    expect(tester.widget<TextField>(find.byKey(const Key('site-search-field'))).controller!.text, 'ZZYouthUnique');
  });

  testWidgets('mobile AppBar Back button from detail page returns to /search?q=... with query preserved',
      (tester) async {
    final harness = await _pumpApp(
      tester,
      locale: const Locale('ar'),
      initialRoute: '/search?q=ZZYouthUnique',
      size: const Size(390, 844),
    );

    await tester.tap(find.byKey(const ValueKey('search-hit-meeting-search-youth')));
    await _pumpFrames(tester, count: 14);
    expect(harness.router.routerDelegate.currentConfiguration.uri.path, '/church-education/search-youth');

    await tester.tap(find.byKey(const Key('backParent')));
    await _pumpFrames(tester, count: 14);

    final uri = harness.router.routerDelegate.currentConfiguration.uri;
    expect(uri.path, '/search');
    expect(uri.queryParameters['q'], 'ZZYouthUnique');
  });
}

void _registerChurchInfoAndLayoutTests() {
  testWidgets('renders ChurchSettings hits, total count, per-group counts, and deep-field snippet on 390x844',
      (tester) async {
    await _pumpApp(tester, locale: const Locale('ar'), initialRoute: '/search?q=كورنيش', size: const Size(390, 844));

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('site-search-total-count')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-group-churchInfo')), findsOneWidget);
    final hitFinder = find.byKey(const ValueKey('search-hit-churchInfo-church-contact'));
    expect(hitFinder, findsOneWidget);

    final tileSize = tester.getSize(hitFinder);
    expect(tileSize.height, greaterThanOrEqualTo(48));
    expect(find.byKey(const ValueKey('search-snippet-churchInfo-church-contact')), findsOneWidget);
  });
}

void _registerEditorialShellTests() {
  testWidgets('site-search-field uses InputBorder.none, balanced padding, and outer focus highlight', (tester) async {
    await _pumpApp(tester, locale: const Locale('ar'), initialRoute: '/search', size: const Size(390, 844));

    final field = tester.widget<TextField>(find.byKey(const Key('site-search-field')));
    final deco = field.decoration!;
    expect(deco.filled, isFalse);
    expect(deco.border, InputBorder.none);
    expect(deco.enabledBorder, InputBorder.none);
    expect(deco.focusedBorder, InputBorder.none);
    expect(deco.contentPadding, const EdgeInsetsDirectional.symmetric(horizontal: 12, vertical: 14));
    expect(field.autofocus, isFalse);

    final unfocusedRing =
        tester.widget<DecoratedBox>(find.byKey(const Key('site-search-bar-focus-ring'))).decoration as BoxDecoration;
    expect(unfocusedRing.border, isNull);

    await tester.tap(find.byKey(const Key('site-search-field')));
    await tester.pump();
    final focusedRing =
        tester.widget<DecoratedBox>(find.byKey(const Key('site-search-bar-focus-ring'))).decoration as BoxDecoration;
    expect(focusedRing.border, isNotNull);
  });

  testWidgets('1366px desktop autofocuses empty search and aligns bar and idle/empty cards to 760px', (tester) async {
    await _pumpApp(tester, locale: const Locale('ar'), initialRoute: '/search', size: const Size(1366, 800));

    final field = tester.widget<TextField>(find.byKey(const Key('site-search-field')));
    expect(field.autofocus, isTrue);

    final barRect = tester.getRect(find.byKey(const Key('site-search-bar-container')));
    final idleRect = tester.getRect(find.byKey(const Key('site-search-idle')));
    expect(barRect.width, closeTo(760, 0.5));
    expect(idleRect.width, closeTo(760, 0.5));
    expect(barRect.left, closeTo(idleRect.left, 0.5));
    expect(barRect.right, closeTo(idleRect.right, 0.5));

    await tester.enterText(find.byKey(const Key('site-search-field')), 'كلمةغيرموجودة999');
    await tester.pump(const Duration(milliseconds: 300));
    await _pumpFrames(tester, count: 6);

    final emptyRect = tester.getRect(find.byKey(const Key('site-search-empty')));
    expect(emptyRect.width, closeTo(760, 0.5));
    expect(emptyRect.left, closeTo(barRect.left, 0.5));
  });

  testWidgets('idle /search does not subscribe to seasonsProvider', (tester) async {
    var seasonsReads = 0;
    tester.view.physicalSize = const Size(1366, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final effectiveRepo = _FixtureSearchRepo(SeedData(_loadSeedRaw()));
    final container = ProviderContainer(overrides: [
      repositoryProvider.overrideWithValue(effectiveRepo),
      localeProvider.overrideWith(() => _FixedLocale(const Locale('ar'))),
      seasonsProvider.overrideWith((ref) {
        seasonsReads++;
        return Stream.value(const <Season>[]);
      }),
    ]);
    addTearDown(container.dispose);
    final router = GoRouter(
      initialLocation: '/search',
      routes: [
        GoRoute(
          path: '/search',
          builder: (_, _) => const Scaffold(body: SearchPage()),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('ar')),
        routerConfig: router,
      ),
    ));
    await _pumpFrames(tester, count: 16);

    expect(find.byKey(const Key('site-search-idle')), findsOneWidget);
    expect(seasonsReads, 0);
  });

  testWidgets('Holy Week /search suppresses paused meetings with zero seasonsProvider subscriptions', (tester) async {
    var seasonsReads = 0;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // 2026-04-08 is Holy Wednesday in Africa/Cairo (Orthodox Easter 2026 is 2026-04-12).
    final holyWeekNow = DateTime.utc(2026, 4, 8, 10, 0);
    final meetingsOnly = FeatureSettings.defaults.copyWith(
      englishEnabled: true,
      sections: const {
        Sections.schedule: false,
        Sections.meetings: true,
        Sections.activities: false,
        Sections.services: false,
        Sections.priests: false,
        Sections.departedPriests: false,
        Sections.saints: false,
        Sections.milestones: false,
        Sections.alerts: false,
        Sections.contactInfo: false,
        Sections.history: false,
        Sections.customSections: false,
        Sections.customPages: false,
      },
    );
    final container = ProviderContainer(overrides: [
      repositoryProvider.overrideWithValue(_FixtureSearchRepo(SeedData(_loadSeedRaw()))),
      localeProvider.overrideWith(() => _FixedLocale(const Locale('en'))),
      featuresProvider.overrideWithValue(meetingsOnly),
      nowProvider.overrideWith((_) => Stream.value(holyWeekNow)),
      seasonsProvider.overrideWith((ref) {
        seasonsReads++;
        return Stream.value(const <Season>[]);
      }),
    ]);
    addTearDown(container.dispose);
    final router = GoRouter(
      initialLocation: '/search',
      routes: [
        GoRoute(
          path: '/search',
          builder: (_, state) => Scaffold(body: SearchPage(initialQuery: state.uri.queryParameters['q'] ?? '')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('en')),
        routerConfig: router,
      ),
    ));
    await _pumpFrames(tester, count: 12);
    expect(find.byKey(const Key('site-search-idle')), findsOneWidget);
    expect(seasonsReads, 0);

    await tester.enterText(find.byKey(const Key('site-search-field')), 'ZZYouthUnique');
    await tester.pump(const Duration(milliseconds: 300));
    await _pumpFrames(tester, count: 8);

    expect(seasonsReads, 0);
    expect(find.byKey(const ValueKey('search-hit-meeting-search-youth')), findsNothing);
    expect(find.byKey(const Key('site-search-empty')), findsOneWidget);
  });

  testWidgets('Holy Week /search suppresses regular weekly masses while keeping seasonal services', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final holyWeekNow = DateTime.utc(2026, 4, 8, 10, 0);
    final container = ProviderContainer(overrides: [
      repositoryProvider.overrideWithValue(_FixtureSearchRepo(SeedData(_loadSeedRaw()))),
      localeProvider.overrideWith(() => _FixedLocale(const Locale('en'))),
      nowProvider.overrideWith((_) => Stream.value(holyWeekNow)),
    ]);
    addTearDown(container.dispose);
    final router = GoRouter(
      initialLocation: '/search?q=ZZFridayMass',
      routes: [
        GoRoute(
          path: '/search',
          builder: (_, state) => Scaffold(body: SearchPage(initialQuery: state.uri.queryParameters['q'] ?? '')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('en')),
        routerConfig: router,
      ),
    ));
    await _pumpFrames(tester, count: 12);

    expect(find.byKey(const ValueKey('search-hit-liturgy-lit-fri')), findsNothing);
    expect(find.byKey(const Key('site-search-empty')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('site-search-field')), 'ZZHolyWeek');
    await tester.pump(const Duration(milliseconds: 300));
    await _pumpFrames(tester, count: 8);
    expect(find.byKey(const ValueKey('search-hit-liturgy-lit-hw')), findsOneWidget);
  });
}

void _registerSuggestionsAndClampingTests() {
  testWidgets('quick suggestions render as PosterDateTab >= 48x48dp and trigger search on tap', (tester) async {
    await _pumpApp(tester, locale: const Locale('ar'), initialRoute: '/search', size: const Size(390, 844));

    expect(find.byType(ActionChip), findsNothing);
    for (final id in const ['mass', 'meeting', 'choir', 'nursery', 'priest', 'address']) {
      final finder = find.byKey(ValueKey('search-suggestion-$id'));
      expect(finder, findsOneWidget);
      expect(tester.widget(finder), isA<PosterDateTab>());
      final size = tester.getSize(finder);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }

    await tester.tap(find.byKey(const ValueKey('search-suggestion-mass')));
    await _pumpFrames(tester, count: 10);
    expect(find.byKey(const Key('site-search-total-count')), findsOneWidget);
  });

  testWidgets('long search result titles clamp to 2 lines with ellipsis without overflow at 390x844 and 1366x800',
      (tester) async {
    for (final size in const [Size(390, 844), Size(1366, 800)]) {
      await _pumpApp(tester, locale: const Locale('ar'), initialRoute: '/search?q=ZZLongTitleToken', size: size);
      expect(tester.takeException(), isNull);

      final hitFinder = find.byKey(const ValueKey('search-hit-meeting-search-long-title'));
      expect(hitFinder, findsOneWidget);
      final tile = tester.widget<ListTile>(hitFinder);
      final titleText = tile.title! as Text;
      expect(titleText.maxLines, 2);
      expect(titleText.overflow, TextOverflow.ellipsis);
    }
  });

  testWidgets('English /search loading state announces "Searching…" without leaking hardcoded Arabic', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(overrides: [
      repositoryProvider.overrideWithValue(_FixtureSearchRepo(SeedData(_loadSeedRaw()))),
      localeProvider.overrideWith(() => _FixedLocale(const Locale('en'))),
      liturgiesProvider.overrideWith((ref) => const Stream.empty()),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('en')),
        home: const Scaffold(body: SearchPage(initialQuery: 'mass')),
      ),
    ));
    await tester.pump();

    final loadingFinder = find.byKey(const Key('site-search-loading'));
    expect(loadingFinder, findsOneWidget);
    final label = tester.getSemantics(loadingFinder).label;
    expect(label, contains('Searching…'));
    expect(label, isNot(contains('جارٍ التحميل')));
  });
}

void _registerMemoizationAndVirtualizationTests() {
  testWidgets(
    'memoizes SearchIndex.query across filter taps and unchanged rebuilds, and re-queries on query or index change',
    _testSearchQueryMemoization,
  );
  testWidgets(
    'virtualizes 100-hit multi-group results on 390x844 and reveals later groups on scroll',
    _testSearchResultsVirtualization,
  );
}

Future<ProviderContainer> _pumpScopedSearchPage(
  WidgetTester tester, {
  required List<Override> overrides,
  String initialLocation = '/search?q=BatchHit',
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(_FixtureSearchRepo(SeedData(_loadSeedRaw()))),
    localeProvider.overrideWith(() => _FixedLocale(const Locale('en'))),
    ...overrides,
  ]);
  addTearDown(container.dispose);
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(
        path: '/search',
        builder: (_, state) => Scaffold(body: SearchPage(initialQuery: state.uri.queryParameters['q'] ?? '')),
      ),
    ],
  );
  addTearDown(router.dispose);

  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      locale: const Locale('en'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(const Locale('en')),
      routerConfig: router,
    ),
  ));
  await _pumpFrames(tester, count: 6);
  return container;
}

Future<void> _testSearchQueryMemoization(WidgetTester tester) async {
  final spy1 = _SpySearchIndex(_buildMultiGroupIndex(perGroup: 2));
  final spy2 = _SpySearchIndex(_buildMultiGroupIndex(perGroup: 3));
  SearchIndex currentIndex = spy1;
  final alertsCtrl = StreamController<List<Alert>>.broadcast();
  addTearDown(alertsCtrl.close);

  final container = await _pumpScopedSearchPage(tester, overrides: [
    alertsProvider.overrideWith((_) => alertsCtrl.stream),
    siteSearchIndexProvider.overrideWith((_) => currentIndex),
  ]);
  final afterInitial = spy1.queryCalls;

  await tester.tap(find.byKey(const ValueKey('search-filter-meeting')));
  await tester.pump();
  final meetingOnlyHiddenAct = find.byKey(const ValueKey('search-group-activity')).evaluate().isEmpty;

  await tester.tap(find.byKey(const ValueKey('search-filter-activity')));
  await tester.pump();
  await tester.tap(find.byKey(const Key('search-filter-all')));
  await tester.pump();
  final afterFilters = spy1.queryCalls;

  alertsCtrl.add(const []);
  await _pumpFrames(tester, count: 4);
  final afterSourcePhaseUpdate = spy1.queryCalls;

  await tester.enterText(find.byKey(const Key('site-search-field')), 'BatchHit 1');
  await tester.pump(const Duration(milliseconds: 300));
  await _pumpFrames(tester, count: 4);
  final afterQueryChange = spy1.queryCalls;

  currentIndex = spy2;
  container.invalidate(siteSearchIndexProvider);
  await _pumpFrames(tester, count: 4);

  expect({
    'afterInitial': afterInitial,
    'meetingOnlyHiddenAct': meetingOnlyHiddenAct,
    'afterFilters': afterFilters,
    'afterSourcePhaseUpdate': afterSourcePhaseUpdate,
    'afterQueryChange': afterQueryChange,
    'spy2Calls': spy2.queryCalls,
  }, {
    'afterInitial': 1,
    'meetingOnlyHiddenAct': true,
    'afterFilters': 1,
    'afterSourcePhaseUpdate': 1,
    'afterQueryChange': 2,
    'spy2Calls': 1,
  });
}

Future<void> _testSearchResultsVirtualization(WidgetTester tester) async {
  final largeIndex = _buildMultiGroupIndex(perGroup: 50);
  await _pumpScopedSearchPage(tester, overrides: [
    siteSearchIndexProvider.overrideWith((_) => largeIndex),
  ]);

  final initialMountedHits = _mountedSearchHitCount();
  final hasMeetingGroupInitially = find.byKey(const ValueKey('search-group-meeting')).evaluate().length == 1;
  final hasActivityGroupInitially = find.byKey(const ValueKey('search-group-activity')).evaluate().isNotEmpty;

  await tester.scrollUntilVisible(
    find.byKey(const ValueKey('search-group-activity')),
    400,
    scrollable: find.byType(Scrollable).first,
    maxScrolls: 40,
  );
  await tester.pump();

  expect({
    'initialVirtualized': initialMountedHits > 0 && initialMountedHits < 25,
    'hasMeetingGroupInitially': hasMeetingGroupInitially,
    'hasActivityGroupInitially': hasActivityGroupInitially,
    'hasActivityGroupAfterScroll': find.byKey(const ValueKey('search-group-activity')).evaluate().length == 1,
    'afterScrollVirtualized': _mountedSearchHitCount() < 25,
  }, {
    'initialVirtualized': true,
    'hasMeetingGroupInitially': true,
    'hasActivityGroupInitially': false,
    'hasActivityGroupAfterScroll': true,
    'afterScrollVirtualized': true,
  });
}

int _mountedSearchHitCount() => find
    .byWidgetPredicate(
      (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('search-hit-'),
      skipOffstage: false,
    )
    .evaluate()
    .length;

SearchIndex _buildMultiGroupIndex({required int perGroup}) => SearchIndex(SiteSearchInput(
      features: FeatureSettings.defaults.copyWith(englishEnabled: true),
      meetings: [
        for (var i = 0; i < perGroup; i++)
          Meeting(
            id: 'meet-$i',
            stage: 'youth',
            nameAr: 'اجتماع $i',
            nameEn: 'BatchHit Meeting $i',
            hallAr: 'القاعة',
            hallEn: 'Main Hall',
          ),
      ],
      activities: [
        for (var i = 0; i < perGroup; i++)
          Activity(
            id: 'act-$i',
            category: 'choir',
            titleAr: 'نشاط $i',
            titleEn: 'BatchHit Activity $i',
          ),
      ],
    ));

class _SpySearchIndex implements SearchIndex {
  final SearchIndex _delegate;
  int queryCalls = 0;
  _SpySearchIndex(this._delegate);

  @override
  int get entryCount => _delegate.entryCount;

  @override
  int get itemCount => _delegate.itemCount;

  @override
  List<SearchResultGroup> query(String query) {
    queryCalls++;
    return _delegate.query(query);
  }

  @override
  List<SearchResultGroup> search(String query) => this.query(query);
}

class _FixedLocale extends LocaleNotifier {
  final Locale locale;
  _FixedLocale(this.locale);
  @override
  Locale build() => locale;
}

class _FixtureSearchRepo extends SeedRepository {
  _FixtureSearchRepo(super.seed);

  @override
  Stream<FeatureSettings> features() => Stream.value(FeatureSettings.defaults.copyWith(englishEnabled: true));

  @override
  Stream<List<Liturgy>> liturgies() => Stream.value(const [
        Liturgy(
          id: 'lit-fri',
          type: 'mass',
          weekday: 5,
          start: '06:30',
          end: '08:30',
          nameAr: 'قداس الجمعة الأول',
          nameEn: 'ZZFridayMass First',
          placeAr: 'الكنيسة الكبرى',
          placeEn: 'Main Church',
        ),
        Liturgy(
          id: 'lit-hw',
          type: 'mass',
          seasonKey: 'holy-week',
          weekday: 4,
          start: '08:00',
          end: '11:00',
          nameAr: 'قداس خميس العهد',
          nameEn: 'ZZHolyWeek Liturgy',
          placeAr: 'الكنيسة الكبرى',
          placeEn: 'Main Church',
        ),
      ]);

  @override
  Stream<List<Season>> seasons() => Stream.value([
        Season(
          id: 'season-hw',
          key: 'holy-week',
          nameAr: 'أسبوع الآلام',
          nameEn: 'Holy Week',
          startsAt: DateTime.utc(2026, 4, 5),
          endsAt: DateTime.utc(2026, 4, 12),
          active: true,
          announceUpcoming: true,
        ),
      ]);

  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      collection == 'meetings'
          ? Stream.value(const [
              Meeting(
                id: 'search-youth',
                stage: 'youth',
                nameAr: 'اجتماع الشباب',
                nameEn: 'ZZYouthUnique meeting',
                hallAr: 'قاعة مكسيموس',
                hallEn: 'Maximus Hall',
              ),
              Meeting(
                id: 'search-long-title',
                stage: 'youth',
                nameAr:
                    'ZZLongTitleToken اجتماع الشباب الجامعي الأسبوعي لدراسة الكتاب المقدس والترانيم والخدمة الكنسية المستمرة طوال العام في القاعة الكبرى بالكنيسة',
                nameEn:
                    'ZZLongTitleToken Weekly University Youth Bible Study Hymns and Parish Service Gathering in the Main Church Hall',
                hallAr: 'قاعة مكسيموس',
                hallEn: 'Maximus Hall',
              ),
            ] as List<T>)
          : super.watchCollection(collection, fromMap, sort: sort);
}
