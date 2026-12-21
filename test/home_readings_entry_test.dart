import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _ReadingsDisabledFeatures extends FeatureSettings {
  const _ReadingsDisabledFeatures();

  @override
  bool routeEnabled(String path) =>
      path == '/readings' || path.startsWith('/readings/') ? false : super.routeEnabled(path);
}

class _HomePumpOptions {
  const _HomePumpOptions({
    this.locale = const Locale('en'),
    this.size = const Size(1400, 2400),
    this.features = FeatureSettings.defaults,
    this.topEvent,
  });

  final Locale locale;
  final Size size;
  final FeatureSettings features;
  final TopEvent? topEvent;
}

DateTime _cairo(int y, int m, int d, int h) => CairoTime.at(y, m, d, h * 60).toUtc();

SeedData _loadSeed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

GoRouter _buildTestRouter(List<String> navigated) => GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, _) => const Scaffold(body: HomePage())),
        GoRoute(
          path: '/readings',
          builder: (_, state) {
            navigated.add(state.uri.toString());
            return const Scaffold(body: Text('Readings index'));
          },
        ),
        GoRoute(
          path: '/readings/:date',
          builder: (_, state) {
            navigated.add(state.uri.toString());
            return Scaffold(body: Text('Readings ${state.pathParameters['date']}'));
          },
        ),
        GoRoute(path: '/mass-schedule', builder: (_, _) => const Scaffold(body: Text('Mass schedule'))),
        GoRoute(path: '/about', builder: (_, _) => const Scaffold(body: Text('About'))),
        GoRoute(path: '/contact', builder: (_, _) => const Scaffold(body: Text('Contact'))),
      ],
    );

Future<List<String>> _pumpHome(
  WidgetTester tester,
  DateTime now, [
  _HomePumpOptions options = const _HomePumpOptions(),
]) async {
  tester.view.physicalSize = options.size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final navigated = <String>[];
  final router = _buildTestRouter(navigated);
  addTearDown(router.dispose);

  final seed = _loadSeed();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(seed)),
      featuresProvider.overrideWithValue(options.features),
      featuresReadyProvider.overrideWithValue(true),
      featuresLiveProvider.overrideWithValue(true),
      nowProvider.overrideWith((ref) => Stream.value(now)),
      topEventProvider.overrideWithValue(options.topEvent),
    ],
    child: MaterialApp.router(
      locale: options.locale,
      theme: buildTheme(options.locale),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      routerConfig: router,
    ),
  ));
  await tester.pumpAndSettle();
  return navigated;
}

Finder _findHeroReadingsButton() => find.descendant(
      of: find.byKey(const Key('homeHero')),
      matching: find.byKey(const Key('heroReadingsButton')),
    );

Future<Finder> _expectDirectoryReadingsCard(
  WidgetTester tester, {
  required String title,
  required String subtitle,
}) async {
  final dir = find.byKey(const ValueKey('home-directory'));
  await tester.scrollUntilVisible(dir, 400, scrollable: find.byType(Scrollable).last);
  expect(dir, findsOneWidget);
  final card = find.descendant(
    of: dir,
    matching: find.ancestor(of: find.text(title), matching: find.byType(PosterSurfaceCard)),
  );
  expect(card, findsOneWidget);
  expect(find.descendant(of: card, matching: find.byIcon(Icons.menu_book_rounded)), findsOneWidget);
  expect(find.descendant(of: card, matching: find.text(subtitle)), findsOneWidget);
  return card;
}

Future<void> _testHeroReadingsWithAdminEvent(WidgetTester tester) async {
  final event = DayEvent(
    id: 'ev-1',
    titleAr: 'نهضة عيد القديسين',
    titleEn: 'Patron Saints Revival',
    date: DateTime.utc(2026, 11, 4),
    start: '18:30',
    end: '20:30',
  );
  final topEvent = TopEvent(
    kind: TopEventKind.church,
    titleAr: event.titleAr,
    titleEn: event.titleEn,
    event: event,
  );

  final navigated = await _pumpHome(
    tester,
    _cairo(2026, 11, 4, 10),
    _HomePumpOptions(size: const Size(400, 1600), topEvent: topEvent),
  );

  expect(find.byKey(const Key('topEventCard')), findsOneWidget);
  expect(find.text('Patron Saints Revival'), findsOneWidget);
  // TopEventCard keeps its clean event layout without the fallback Katameros button.
  expect(find.byKey(const Key('readKatamerosButton')), findsNothing);

  final heroReadingsBtn = _findHeroReadingsButton();
  expect(heroReadingsBtn, findsOneWidget);
  expect(find.descendant(of: heroReadingsBtn, matching: find.byIcon(Icons.menu_book_rounded)), findsOneWidget);
  expect(find.descendant(of: heroReadingsBtn, matching: find.text('Daily readings')), findsOneWidget);

  await tester.tap(heroReadingsBtn);
  await tester.pumpAndSettle();
  expect(navigated, ['/readings/2026-11-04']);
}

Future<void> _testHeroReadingsWithSeasonalLiturgy(WidgetTester tester) async {
  final liturgy = Liturgy(
    id: 'revival-vespers',
    nameAr: 'عشية النهضة',
    nameEn: 'Revival Vespers & Sermon',
    type: 'vespers',
    start: '18:30',
    end: '20:30',
    seasonKey: 'revival',
    program: const ProgramInfo(speakerAr: 'أبونا بيشوي', speakerEn: 'Fr. Bishoy'),
  );
  final occ = LiturgyOccurrence(
    liturgy,
    CairoTime.at(2026, 11, 4, 18 * 60 + 30),
    CairoTime.at(2026, 11, 4, 20 * 60 + 30),
    0,
  );
  final topEvent = TopEvent(
    kind: TopEventKind.service,
    titleAr: liturgy.nameAr,
    titleEn: liturgy.nameEn,
    service: occ,
    tonight: true,
  );

  // After 18:00 Cairo time: liturgicalDayProvider rolls to tomorrow (2026-11-05).
  final navigated = await _pumpHome(
    tester,
    _cairo(2026, 11, 4, 19),
    _HomePumpOptions(size: const Size(400, 1600), topEvent: topEvent),
  );

  expect(find.byKey(const Key('topEventCard')), findsOneWidget);
  expect(find.text('Revival Vespers & Sermon'), findsOneWidget);
  expect(find.byKey(const Key('readKatamerosButton')), findsNothing);

  final heroReadingsBtn = _findHeroReadingsButton();
  expect(heroReadingsBtn, findsOneWidget);

  await tester.tap(heroReadingsBtn);
  await tester.pumpAndSettle();
  expect(navigated, ['/readings/2026-11-05']);
}

Future<void> _testServiceDirectoryReadingsCard(WidgetTester tester) async {
  // English (LTR)
  final enNavigated = await _pumpHome(tester, _cairo(2026, 11, 4, 10));
  final enCard = await _expectDirectoryReadingsCard(
    tester,
    title: 'Daily readings',
    subtitle: "Today's Katameros and Synaxarium readings",
  );
  await tester.ensureVisible(enCard);
  await tester.pumpAndSettle();
  await tester.tap(enCard);
  await tester.pumpAndSettle();
  expect(enNavigated, ['/readings']);

  // Arabic (RTL)
  await _pumpHome(
    tester,
    _cairo(2026, 11, 4, 10),
    const _HomePumpOptions(locale: Locale('ar')),
  );
  await _expectDirectoryReadingsCard(
    tester,
    title: 'قراءات اليوم',
    subtitle: 'قراءات القطمارس والسنكسار اليومية',
  );
}

Future<void> _testReadingsFeatureToggleHidesEntries(WidgetTester tester) async {
  await _pumpHome(
    tester,
    _cairo(2026, 11, 4, 10),
    const _HomePumpOptions(features: _ReadingsDisabledFeatures()),
  );

  final hero = find.byKey(const Key('homeHero'));
  expect(_findHeroReadingsButton(), findsNothing);
  expect(find.descendant(of: hero, matching: find.text('Daily readings')), findsNothing);

  final dir = find.byKey(const ValueKey('home-directory'));
  await tester.scrollUntilVisible(dir, 400, scrollable: find.byType(Scrollable).last);
  expect(find.descendant(of: dir, matching: find.text('Daily readings')), findsNothing);
  expect(find.descendant(of: dir, matching: find.text("Today's Katameros and Synaxarium readings")), findsNothing);
  // Other directory cards remain visible.
  expect(find.descendant(of: dir, matching: find.text('Mass times')), findsOneWidget);
}

Future<void> _expectResponsiveReadingsEntry(WidgetTester tester, Locale locale, double width) async {
  await _pumpHome(
    tester,
    _cairo(2026, 11, 4, 10),
    _HomePumpOptions(locale: locale, size: Size(width, 2400)),
  );
  expect(tester.takeException(), isNull, reason: 'overflow at ${locale.languageCode} ${width}px');
  expect(find.byKey(const Key('heroReadingsButton')), findsOneWidget,
      reason: 'hero readings button missing at ${locale.languageCode} ${width}px');
  final dir = find.byKey(const ValueKey('home-directory'));
  await tester.scrollUntilVisible(dir, 400, scrollable: find.byType(Scrollable).last);
  expect(
    find.descendant(
      of: dir,
      matching: find.text(locale.languageCode == 'ar' ? 'قراءات اليوم' : 'Daily readings'),
    ),
    findsOneWidget,
    reason: 'directory readings card missing at ${locale.languageCode} ${width}px',
  );
}

Future<void> _testResponsiveViewports(WidgetTester tester) async {
  const cases = [
    (Locale('ar'), 320.0),
    (Locale('ar'), 400.0),
    (Locale('ar'), 1400.0),
    (Locale('en'), 320.0),
    (Locale('en'), 400.0),
    (Locale('en'), 1400.0),
  ];
  for (final (locale, width) in cases) {
    await _expectResponsiveReadingsEntry(tester, locale, width);
  }
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Home hero and service directory daily readings entry points', () {
    testWidgets(
      'hero readings button renders when TopEventCard shows an admin DayEvent',
      _testHeroReadingsWithAdminEvent,
    );
    testWidgets(
      'hero readings button renders when TopEventCard shows a seasonal LiturgyOccurrence',
      _testHeroReadingsWithSeasonalLiturgy,
    );
    testWidgets(
      'service directory renders Daily readings card in Arabic and English and navigates to /readings',
      _testServiceDirectoryReadingsCard,
    );
    testWidgets(
      'hero button and directory card disappear when routeEnabled("/readings") returns false',
      _testReadingsFeatureToggleHidesEntries,
    );
    testWidgets(
      'renders without overflow at 320px, 400px, and 1400px in both RTL Arabic and LTR English',
      _testResponsiveViewports,
    );
  });
}
