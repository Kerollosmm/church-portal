import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

const _allSearchableOff = <String, bool>{
  Sections.schedule: false,
  Sections.meetings: false,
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
};

FeatureSettings _featuresWith(Map<String, bool> overrides) =>
    FeatureSettings.defaults.copyWith(sections: {..._allSearchableOff, ...overrides});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CairoTime.ensureInitialized);

  group('Arabic hamza carrier normalization', _registerHamzaTests);
  group('Alerts search indexing & routing', _registerAlertSearchTests);
  group('/search routeSections gating', _registerRouteSectionTests);
  group('SearchPage provider gating & alerts UI', _registerSearchPageTests);
  group('AppShell & FeatureGate /search hiding', _registerShellGateTests);
}

void _registerHamzaTests() {
  test('normalizes ؤ to و and ئ to ي', () {
    expect(normalizeSearchText('مؤتمر'), 'موتمر');
    expect(normalizeSearchText('عائلة'), 'عايله');
    expect(normalizeSearchText('شؤون الرئاسات'), 'شوون الرياسات');
  });

  test('matches hamza-free Arabic queries in public searchSite', () {
    const meetings = [
      Meeting(id: 'conf', stage: 'youth', nameAr: 'مؤتمر الشباب السنوي', nameEn: 'Annual Youth Conference'),
      Meeting(id: 'fam', stage: 'family', nameAr: 'اجتماع عائلة القديسين', nameEn: 'Saints Family Meeting'),
    ];
    final confHits = searchSite('موتمر', const SiteSearchInput(meetings: meetings));
    expect(confHits.single.items.single.id, 'conf');

    final famHits = searchSite('عايله', const SiteSearchInput(meetings: meetings));
    expect(famHits.single.items.single.id, 'fam');
  });

  test('matches hamza-free Arabic queries in admin list filterAdminDocs', () {
    final def = adminCollections.firstWhere((c) => c.id == 'meetings');
    final docs = [
      AdminDoc('conf', {'nameAr': 'مؤتمر الشباب', 'visible': true}),
      AdminDoc('fam', {'nameAr': 'اجتماع عائلة', 'visible': true}),
    ];
    expect(filterAdminDocs(def, docs, query: 'موتمر').map((d) => d.id), ['conf']);
    expect(filterAdminDocs(def, docs, query: 'عايله').map((d) => d.id), ['fam']);
  });
}

void _registerAlertSearchTests() {
  final now = DateTime.utc(2026, 12, 10, 12, 0);
  final sampleAlerts = [
    Alert(
      id: 'a-live',
      titleAr: 'تنبيه قداس العيد',
      titleEn: 'Feast Liturgy Notice',
      bodyAr: 'تغيير موعد القداس',
      bodyEn: 'Schedule updated',
      active: true,
      startsAt: DateTime.utc(2026, 12, 1),
      endsAt: DateTime.utc(2026, 12, 20),
      link: '/mass-schedule',
    ),
    Alert(
      id: 'a-expired',
      titleAr: 'تنبيه منتهي',
      titleEn: 'Expired Notice',
      active: true,
      endsAt: DateTime.utc(2026, 12, 5),
    ),
    Alert(
      id: 'a-future',
      titleAr: 'تنبيه قادم',
      titleEn: 'Future Notice',
      active: true,
      startsAt: DateTime.utc(2026, 12, 15),
    ),
    const Alert(id: 'a-inactive', titleAr: 'تنبيه موقوف', titleEn: 'Inactive Notice', active: false),
    const Alert(id: 'a-hidden', titleAr: 'تنبيه مخفي', titleEn: 'Hidden Notice', visible: false),
  ];

  test('includes only active, visible, in-window alerts under SearchResultKind.alert', () {
    final groups = searchSite('Notice', SiteSearchInput(now: now, alerts: sampleAlerts));
    expect(groups.single.kind, SearchResultKind.alert);
    expect(groups.single.items.single.id, 'a-live');
    expect(groups.single.items.single.route, '/mass-schedule');
  });

  test('excludes alerts when Sections.alerts is disabled', () {
    final off = FeatureSettings.defaults.copyWith(sections: const {Sections.alerts: false});
    final groups = searchSite('Notice', SiteSearchInput(features: off, now: now, alerts: sampleAlerts));
    expect(groups, isEmpty);
  });

  test('routes alert link only when internal and enabled, else falls back to /', () {
    final noSchedule = FeatureSettings.defaults.copyWith(sections: const {Sections.schedule: false});
    final disabledTarget = searchSite('Notice', SiteSearchInput(features: noSchedule, now: now, alerts: sampleAlerts));
    expect(disabledTarget.single.items.single.route, '/');

    const externalAlerts = [
      Alert(id: 'ext', titleAr: 'إعلان خارجي', titleEn: 'External Alert', link: 'https://example.com'),
      Alert(id: 'proto', titleAr: 'إعلان بروتوكول', titleEn: 'Proto Alert', link: '//evil.example'),
      Alert(id: 'empty', titleAr: 'إعلان بدون رابط', titleEn: 'Plain Alert'),
    ];
    final routes = searchSite('Alert', const SiteSearchInput(alerts: externalAlerts))
        .single
        .items
        .map((r) => r.route)
        .toSet();
    expect(routes, {'/'});
  });

  test('SearchSourceStates gates SearchSource.alerts on Sections.alerts', () {
    final off = _featuresWith(const {});
    const errored = SearchSourceStates(alerts: SearchSourcePhase.error);
    expect(errored.enabledSources(off), isEmpty);
    expect(errored.failedEnabledSources(off), isEmpty);

    final alertsOnly = _featuresWith(const {Sections.alerts: true});
    expect(errored.failedEnabledSources(alertsOnly), const [SearchSource.alerts]);
  });
}

void _registerRouteSectionTests() {
  test('routeSections maps /search to all 13 searchable sections', () {
    expect(sectionsForPath('/search'), const [
      Sections.schedule,
      Sections.meetings,
      Sections.activities,
      Sections.services,
      Sections.priests,
      Sections.departedPriests,
      Sections.saints,
      Sections.milestones,
      Sections.alerts,
      Sections.contactInfo,
      Sections.history,
      Sections.customSections,
      Sections.customPages,
    ]);
  });

  test('routeEnabled(/search) is false only when every searchable section is off', () {
    final allOff = _featuresWith(const {});
    expect(allOff.routeEnabled('/search'), isFalse);
    expect(allOff.routeEnabled('/search/'), isFalse);

    final alertsOnly = _featuresWith(const {Sections.alerts: true});
    expect(alertsOnly.routeEnabled('/search'), isTrue);
  });
}

void _registerSearchPageTests() {
  testWidgets('empty query watches zero collection providers; non-empty watches only enabled sections', (tester) async {
    final watched = <String>{};
    final overrides = _trackingOverrides(
      features: _featuresWith(const {Sections.meetings: true}),
      watched: watched,
    );
    await _pumpIsolatedSearch(tester, overrides: overrides);
    expect(watched, isEmpty);

    await tester.enterText(find.byKey(const Key('site-search-field')), 'Youth');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(watched, {'meetings'});
  });

  testWidgets('displays active announcements when Sections.alerts is on and skips alertsProvider when off',
      (tester) async {
    final watched = <String>{};
    final overrides = _trackingOverrides(
      features: _featuresWith(const {Sections.alerts: true}),
      watched: watched,
      alerts: [
        Alert(
          id: 'urgent-1',
          titleAr: 'تنبيه هام للقداس',
          titleEn: 'Urgent Feast Notice',
          startsAt: DateTime.utc(2026, 12, 1),
          endsAt: DateTime.utc(2026, 12, 20),
          link: '/mass-schedule',
        ),
      ],
    );
    await _pumpIsolatedSearch(tester, overrides: overrides, initialQuery: 'Urgent');
    expect(watched, {'alerts'});
    expect(find.byKey(const ValueKey('search-group-alert')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-hit-alert-urgent-1')), findsOneWidget);
    expect(find.text('Announcements (1)'), findsOneWidget);
  });

  testWidgets('retrying failed alertsProvider invalidates alertsProvider and recovers', (tester) async {
    var alertSubs = 0;
    var fail = true;
    final ctrl = StreamController<List<Alert>>.broadcast();
    addTearDown(ctrl.close);

    final overrides = _trackingOverrides(
      features: _featuresWith(const {Sections.alerts: true}),
      watched: <String>{},
      alertsOverride: alertsProvider.overrideWith((ref) {
        alertSubs++;
        return fail ? Stream<List<Alert>>.error(StateError('alerts down')) : ctrl.stream;
      }),
    );
    await _pumpIsolatedSearch(tester, overrides: overrides, initialQuery: 'Recovered');
    expect(find.byKey(const Key('site-search-error')), findsOneWidget);
    expect(alertSubs, 1);

    fail = false;
    await tester.tap(find.descendant(of: find.byKey(const Key('site-search-error')), matching: find.byType(FilledButton)));
    await tester.pump();
    expect(alertSubs, 2);

    ctrl.add(const [Alert(id: 'rec-1', titleAr: 'إعلان', titleEn: 'Recovered Notice')]);
    await tester.pump();
    expect(find.byKey(const ValueKey('search-hit-alert-rec-1')), findsOneWidget);
  });
}

void _registerShellGateTests() {
  testWidgets('hides appBarSearch and drawerSearch when all searchable sections are off', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        ShellRoute(
          builder: (_, state, child) => AppShell(location: state.uri.toString(), isWeb: false, child: child),
          routes: [GoRoute(path: '/', builder: (_, _) => const Text('Home'))],
        ),
      ],
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        featuresProvider.overrideWithValue(_featuresWith(const {})),
        featuresReadyProvider.overrideWithValue(true),
        nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
      ],
      child: MaterialApp.router(
        routerConfig: router,
        locale: const Locale('en'),
        theme: buildTheme(const Locale('en')),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('appBarSearch')), findsNothing);

    tester.state<ScaffoldState>(find.byType(Scaffold).first).openEndDrawer();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('drawerSearch')), findsNothing);
  });

  testWidgets('FeatureGate blocks direct navigation to /search when all searchable sections are off', (tester) async {
    final container = ProviderContainer(overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      featuresProvider.overrideWithValue(_featuresWith(const {})),
      featuresReadyProvider.overrideWithValue(true),
      nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
    ]);
    addTearDown(container.dispose);
    final router = container.read(routerProvider);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        locale: const Locale('en'),
        theme: buildTheme(const Locale('en')),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
      ),
    ));
    router.go('/search');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sectionUnavailable')), findsOneWidget);
    expect(find.byKey(const Key('site-search-field')), findsNothing);
  });
}

List<dynamic> _trackingOverrides({
  required FeatureSettings features,
  required Set<String> watched,
  List<Alert> alerts = const [],
  Object? alertsOverride,
}) {
  Stream<List<T>> track<T>(String name, List<T> value) {
    watched.add(name);
    return Stream.value(value);
  }

  return [
    repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
    featuresProvider.overrideWithValue(features),
    featuresReadyProvider.overrideWithValue(true),
    nowProvider.overrideWith((_) => Stream.value(DateTime.utc(2026, 12, 10, 12, 0))),
    liturgiesProvider.overrideWith((_) => track('liturgies', const <Liturgy>[])),
    seasonsProvider.overrideWith((_) => track('seasons', const <Season>[])),
    meetingsProvider.overrideWith(
      (_) => track('meetings', const [Meeting(id: 'm1', stage: 'youth', nameAr: 'شباب', nameEn: 'Youth')]),
    ),
    activitiesProvider.overrideWith((_) => track('activities', const <Activity>[])),
    facilitiesProvider.overrideWith((_) => track('facilities', const <Facility>[])),
    priestsProvider.overrideWith((_) => track('priests', const <Priest>[])),
    saintsProvider.overrideWith((_) => track('saints', const <Saint>[])),
    milestonesProvider.overrideWith((_) => track('milestones', const <Milestone>[])),
    alertsOverride ?? alertsProvider.overrideWith((_) => track('alerts', alerts)),
    categoriesProvider.overrideWith((_) {
      watched.add('categories');
      return const AsyncData<List<CustomCategory>>([]);
    }),
    entriesProvider.overrideWith((_) => track('entries', const <CategoryEntry>[])),
    customPagesProvider.overrideWith((_) {
      watched.add('pages');
      return const AsyncData<List<CustomPage>>([]);
    }),
  ];
}

Future<void> _pumpIsolatedSearch(
  WidgetTester tester, {
  required List<dynamic> overrides,
  String initialQuery = '',
}) async {
  final router = GoRouter(
    initialLocation: initialQuery.isEmpty ? '/search' : '/search?q=$initialQuery',
    routes: [
      GoRoute(
        path: '/search',
        builder: (_, state) => Scaffold(
          body: SearchPage(initialQuery: state.uri.queryParameters['q'] ?? initialQuery),
        ),
      ),
    ],
  );
  await tester.pumpWidget(ProviderScope(
    overrides: overrides.cast(),
    child: MaterialApp.router(
      routerConfig: router,
      locale: const Locale('en'),
      theme: buildTheme(const Locale('en')),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}
