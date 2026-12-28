import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  _registerHistoryAndLangTests();
  _registerClearButtonTests();
  _registerLiturgyDeepLinkTests();
  _registerBackToSearchTests();
  _registerChurchInfoAndLayoutTests();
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
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final effectiveRepo = _FixtureSearchRepo(SeedData(_loadSeedRaw()));
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(effectiveRepo),
    localeProvider.overrideWith(() => _FixedLocale(locale)),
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
  Stream<List<Season>> seasons() => Stream.value(const [
        Season(
          id: 'season-hw',
          key: 'holy-week',
          nameAr: 'أسبوع الآلام',
          nameEn: 'Holy Week',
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
            ] as List<T>)
          : super.watchCollection(collection, fromMap, sort: sort);
}
