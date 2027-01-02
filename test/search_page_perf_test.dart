import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'memoizes SearchIndex.query across filter taps and unchanged rebuilds, and re-queries on query or index change',
    _testSearchQueryMemoization,
  );
  testWidgets(
    'virtualizes 100-hit multi-group results on 390x844 and reveals later groups on scroll',
    _testSearchResultsVirtualization,
  );
}

Future<void> _pumpFrames(WidgetTester tester, {int count = 4}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<ProviderContainer> _pumpScopedSearchPage(
  WidgetTester tester, {
  required List<Override> overrides,
  String initialLocation = '/search?q=BatchHit',
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(SeedRepository(SeedData(raw))),
    featuresProvider.overrideWithValue(FeatureSettings.defaults.copyWith(englishEnabled: true)),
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
  await _pumpFrames(tester);
  final afterSourcePhaseUpdate = spy1.queryCalls;

  await tester.enterText(find.byKey(const Key('site-search-field')), 'BatchHit 1');
  await tester.pump(const Duration(milliseconds: 300));
  await _pumpFrames(tester);
  final afterQueryChange = spy1.queryCalls;

  currentIndex = spy2;
  container.invalidate(siteSearchIndexProvider);
  await _pumpFrames(tester);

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
