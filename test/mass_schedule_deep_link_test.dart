import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  testWidgets('opening /mass-schedule?day=friday selects Friday tab even during an active replacing season',
      _testDayDeepLinkOverridesReplacingSeason);
  testWidgets('opening /mass-schedule?season=0 keeps weekly schedule even during an active replacing season',
      _testSeasonZeroDeepLinkOverridesReplacingSeason);
  testWidgets('opening /mass-schedule?season=1 activates seasonal view and invalid query params fall back safely',
      _testSeasonDeepLinkAndInvalidFallback);
  testWidgets('updating route query params syncs the mounted MassSchedulePage tab, season switch, and audience filter',
      _testRouteQueryUpdatesMountedPage);
  testWidgets('tapping weekly and seasonal liturgy hits from /search?q=mass&lang=en preserves lang=en',
      _testSearchToSchedulePreservesEnglish);
}

final _testNow = CairoTime.at(2027, 3, 12, 10 * 60);

List<Liturgy> _sampleLiturgies() => [
      const Liturgy(
        id: 'fri-mass',
        type: 'mass',
        nameAr: 'قداس الجمعة',
        nameEn: 'Friday Mass',
        weekday: 5,
        start: '07:00',
        end: '09:00',
      ),
      const Liturgy(
        id: 'sun-mass',
        type: 'mass',
        nameAr: 'قداس الأحد',
        nameEn: 'Sunday Mass',
        weekday: 7,
        start: '08:00',
        end: '10:00',
      ),
      const Liturgy(
        id: 'mon-mass',
        type: 'mass',
        nameAr: 'قداس الإثنين',
        nameEn: 'Monday Mass',
        weekday: 1,
        start: '07:30',
        end: '09:30',
      ),
      const Liturgy(
        id: 'lent-youth',
        type: 'mass',
        nameAr: 'قداس الصوم للشباب',
        nameEn: 'Lent Youth Mass',
        weekday: 5,
        start: '12:00',
        end: '14:00',
        seasonKey: 'lent',
        program: ProgramInfo(audience: 'youth'),
      ),
      const Liturgy(
        id: 'lent-kids',
        type: 'mass',
        nameAr: 'قداس الصوم للأطفال',
        nameEn: 'Lent Kids Mass',
        weekday: 5,
        start: '12:00',
        end: '14:00',
        seasonKey: 'lent',
        program: ProgramInfo(audience: 'children'),
      ),
    ];

Season _lentSeason({required bool replacesRegular}) => Season(
      id: 'lent',
      key: 'lent',
      nameAr: 'الصوم الكبير',
      nameEn: 'Great Lent',
      startsAt: DateTime.utc(2027, 3, 1),
      endsAt: DateTime.utc(2027, 4, 20),
      replacesRegular: replacesRegular,
    );

Future<GoRouter> _pumpRouterApp(
  WidgetTester tester, {
  required List<Season> seasons,
  Locale locale = const Locale('en'),
  String initialRoute = '/mass-schedule',
}) async {
  tester.view.physicalSize = const Size(900, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final lits = _sampleLiturgies();
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(_DeepLinkRepo(lits, seasons)),
    liturgiesProvider.overrideWithValue(AsyncData(lits)),
    seasonsProvider.overrideWithValue(AsyncData(seasons)),
    nowProvider.overrideWithValue(AsyncData(_testNow)),
    settingsProvider.overrideWithValue(
      const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
    ),
    featuresStreamProvider.overrideWithValue(
      AsyncData(FeatureSettings.defaults.copyWith(englishEnabled: true)),
    ),
    customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
    localeProvider.overrideWith(() => _TestLocale(locale)),
  ]);
  addTearDown(container.dispose);

  final router = container.read(routerProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(locale),
        routerConfig: router,
      ),
    ),
  );
  router.go(initialRoute);
  await _settleFrames(tester);
  return router;
}

Future<void> _settleFrames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

ChoiceChip _chipByLabel(WidgetTester tester, String label) =>
    tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, label, skipOffstage: false));

Future<void> _testDayDeepLinkOverridesReplacingSeason(WidgetTester tester) async {
  await _pumpRouterApp(
    tester,
    seasons: [_lentSeason(replacesRegular: true)],
    initialRoute: '/mass-schedule?day=friday&lang=en',
  );

  final modeToggle = tester.widget<SegmentedButton<bool>>(find.byKey(const Key('scheduleModeToggle')));
  expect([modeToggle.selected.single, _chipByLabel(tester, 'Friday').selected], const [false, true]);
  expect(find.text('Friday Mass'), findsOneWidget);
  expect(find.text('Sunday Mass'), findsNothing);
}

Future<void> _testSeasonZeroDeepLinkOverridesReplacingSeason(WidgetTester tester) async {
  await _pumpRouterApp(
    tester,
    seasons: [_lentSeason(replacesRegular: true)],
    initialRoute: '/mass-schedule?season=0&lang=en',
  );

  final modeToggle = tester.widget<SegmentedButton<bool>>(find.byKey(const Key('scheduleModeToggle')));
  expect([modeToggle.selected.single, _chipByLabel(tester, 'All').selected], const [false, true]);
  expect(find.text('Friday Mass'), findsOneWidget);
  expect(find.text('Sunday Mass'), findsOneWidget);
}

Future<void> _testSeasonDeepLinkAndInvalidFallback(WidgetTester tester) async {
  final router = await _pumpRouterApp(
    tester,
    seasons: [_lentSeason(replacesRegular: false)],
    initialRoute: '/mass-schedule?season=1&lang=en',
  );

  expect(tester.widget<SegmentedButton<bool>>(find.byKey(const Key('scheduleModeToggle'))).selected, const {true});
  expect(find.text('Great Lent'), findsAtLeastNWidgets(1));

  // Invalid day & season parameters do not throw and fall back to default weekly view.
  router.go('/mass-schedule?day=bogus&season=maybe&lang=en');
  await _settleFrames(tester);
  expect(tester.widget<SegmentedButton<bool>>(find.byKey(const Key('scheduleModeToggle'))).selected, const {false});
  expect(_chipByLabel(tester, 'All').selected, isTrue);
}

Future<void> _testRouteQueryUpdatesMountedPage(WidgetTester tester) async {
  final router = await _pumpRouterApp(
    tester,
    seasons: [_lentSeason(replacesRegular: false)],
    initialRoute: '/mass-schedule?day=sunday&lang=en',
  );

  expect(_chipByLabel(tester, 'Sunday').selected, isTrue);

  router.go('/mass-schedule?season=1&lang=en');
  await _settleFrames(tester);
  expect(tester.widget<SegmentedButton<bool>>(find.byKey(const Key('scheduleModeToggle'))).selected, const {true});

  // Select a seasonal audience chip, then navigate to another day tab and back to season=1.
  await tester.tap(find.byKey(const Key('audience-youth')));
  await _settleFrames(tester);
  expect(find.text('Lent Kids Mass'), findsNothing);

  router.go('/mass-schedule?day=other&lang=en');
  await _settleFrames(tester);
  expect(_chipByLabel(tester, 'Other days').selected, isTrue);
  await tester.scrollUntilVisible(find.text('Monday Mass'), 300, scrollable: find.byType(Scrollable).first);
  expect(find.text('Monday Mass'), findsOneWidget);

  // Returning to seasonal view resets the audience filter cleanly.
  router.go('/mass-schedule?season=1&lang=en');
  await _settleFrames(tester);
  expect(find.text('Lent Kids Mass'), findsOneWidget);
}

Future<void> _testSearchToSchedulePreservesEnglish(WidgetTester tester) async {
  final router = await _pumpRouterApp(
    tester,
    seasons: [_lentSeason(replacesRegular: false)],
    initialRoute: '/search?q=mass&lang=en',
  );

  await tester.tap(find.byKey(const ValueKey('search-hit-liturgy-fri-mass')));
  await _settleFrames(tester);

  final weeklyUri = router.routeInformationProvider.value.uri;
  expect(weeklyUri.path, '/mass-schedule');
  expect(weeklyUri.queryParameters, const {'day': 'friday', 'highlight': 'fri-mass', 'lang': 'en'});
  expect(_chipByLabel(tester, 'Friday').selected, isTrue);

  router.go('/search?q=lent&lang=en');
  await _settleFrames(tester);
  await tester.tap(find.byKey(const ValueKey('search-hit-liturgy-lent-youth')));
  await _settleFrames(tester);

  final seasonalUri = router.routeInformationProvider.value.uri;
  expect(seasonalUri.path, '/mass-schedule');
  expect(seasonalUri.queryParameters, const {'season': '1', 'highlight': 'lent-youth', 'lang': 'en'});
  expect(
    tester.widget<SegmentedButton<bool>>(find.byKey(const Key('scheduleModeToggle'), skipOffstage: false)).selected,
    const {true},
  );
}

class _TestLocale extends LocaleNotifier {
  final Locale initial;
  _TestLocale(this.initial);
  @override
  Locale build() => initial;
}

class _DeepLinkRepo extends SeedRepository {
  final List<Liturgy> _lits;
  final List<Season> _seasons;
  _DeepLinkRepo(this._lits, this._seasons) : super(SeedData(const {}));

  @override
  Stream<List<Liturgy>> liturgies() => Stream.value(_lits);

  @override
  Stream<List<Season>> seasons() => Stream.value(_seasons);
}
