// ADR-172: Hero CTAs above HeroVerse (0px shift on deferred hydration) and
// synchronized 1.5s season gate, reactive replacing-season mode selection,
// symmetric schedule mode toggle, and inline empty audience filter reset.
import 'dart:async';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);
  testWidgets('Home hero CTAs stay at identical Y on mobile before and after verse hydration', _testHeroCtaMobile);
  testWidgets('Home hero CTAs stay at identical Y on desktop before and after verse hydration', _testHeroCtaDesktop);
  testWidgets('Home hero CTAs split into two tiers and TopEventCard readings CTA is a quiet TextButton',
      _testTwoTierHeroAndQuietKatameros);
  testWidgets('Replacing season never flashes weekly masses in NextMassCard or MassSchedulePage', _testReplacingGate);
  testWidgets('Symmetric mode toggle clears audience filter and respects explicit user choice', _testModeToggle);
  testWidgets('Empty audience-filtered season shows one-tap reset button restoring all audiences', _testAudienceReset);
}

const _church = ChurchSettings(
  nameAr: 'كنيسة القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود',
  nameEn: 'St. Maximos & St. Domadius Church',
  addressAr: 'آخر شارع 45، العصافرة قبلي، الإسكندرية',
  addressEn: 'End of St. 45, El-Asafra, Alexandria',
);

final _hwNow = CairoTime.at(2027, 4, 29, 10 * 60);

const _weeklyMass = Liturgy(
  id: 'weekly-thu',
  type: 'mass',
  nameAr: 'قداس الخميس المعتاد',
  nameEn: 'Regular Thursday Mass',
  weekday: 4,
  start: '07:00',
  end: '09:00',
);

const _paschaService = Liturgy(
  id: 'hw-pascha-day',
  type: 'other',
  nameAr: 'صلاة البصخة المقدسة الصباحية',
  nameEn: 'Morning Pascha Prayer',
  weekday: 4,
  start: '11:00',
  end: '13:00',
  seasonKey: 'holy_week',
);

final _holyWeek = Season(
  id: 'hw-2027',
  key: 'holy_week',
  nameAr: 'أسبوع الآلام المقدس',
  nameEn: 'Holy Week',
  startsAt: DateTime.utc(2027, 4, 25),
  endsAt: DateTime.utc(2027, 5, 2),
  replacesRegular: true,
);

Liturgy _seasonalLit(String id, String nameAr, String audience, {String seasonKey = 'holy_week'}) => Liturgy(
      id: id,
      type: 'other',
      nameAr: nameAr,
      nameEn: id,
      weekday: 4,
      start: '11:00',
      end: '13:00',
      seasonKey: seasonKey,
      program: ProgramInfo(audience: audience),
    );

Widget _appShell(Widget child, List<dynamic> overrides) => ProviderScope(
      overrides: overrides.cast(),
      child: MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: child),
      ),
    );

Future<void> _verifyHeroCtaZeroShift(WidgetTester tester, Size viewport) async {
  tester.view.physicalSize = viewport;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final versesCompleter = Completer<List<Verse>>();
  final overrides = [
    repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
    settingsProvider.overrideWithValue(const AsyncData(_church)),
    featuresStreamProvider.overrideWithValue(
      const AsyncData(FeatureSettings(heroShowAddress: true, heroMotion: false)),
    ),
    nowProvider.overrideWithValue(AsyncData(_hwNow)),
    liturgiesProvider.overrideWithValue(const AsyncData([_weeklyMass])),
    seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
    alertsProvider.overrideWithValue(const AsyncData(<Alert>[])),
    dailyVersesProvider.overrideWith((_) => versesCompleter.future),
  ];

  await tester.pumpWidget(_appShell(const HomePage(), overrides));
  await tester.pump();

  final ctaFinder = find.byKey(const Key('heroCtaCluster'));
  final beforeY = tester.getTopLeft(ctaFinder).dy;
  expect(find.byKey(const Key('heroVerseLoading')), findsOneWidget);

  versesCompleter.complete(const [
    Verse(
      textAr: 'كُلُّ وَاحِدٍ كَمَا يَنْوِي بِقَلْبِهِ، لَيْسَ عَنْ حُزْنٍ أَوِ اضْطِرَارٍ. لأَنَّ الْمُعْطِيَ الْمَسْرُورَ يُحِبُّهُ اللهُ.',
      refAr: 'كورنثوس الثانية ٩ : ٧',
    ),
  ]);
  await tester.pumpAndSettle();

  final afterY = tester.getTopLeft(ctaFinder).dy;
  final verseY = tester.getTopLeft(find.byKey(const Key('heroVerse'))).dy;
  expect(afterY, equals(beforeY), reason: 'Hero CTAs must have 0px vertical displacement');
  expect(verseY, greaterThan(tester.getBottomLeft(ctaFinder).dy));
}

Future<void> _testHeroCtaMobile(WidgetTester tester) => _verifyHeroCtaZeroShift(tester, const Size(390, 844));

Future<void> _testHeroCtaDesktop(WidgetTester tester) => _verifyHeroCtaZeroShift(tester, const Size(1280, 800));

Future<void> _testTwoTierHeroAndQuietKatameros(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final overrides = [
    repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
    settingsProvider.overrideWithValue(const AsyncData(_church)),
    featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings(heroMotion: false))),
    nowProvider.overrideWithValue(AsyncData(_hwNow)),
    liturgiesProvider.overrideWithValue(const AsyncData([_weeklyMass])),
    seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
    alertsProvider.overrideWithValue(const AsyncData(<Alert>[])),
    topEventProvider.overrideWithValue(
      const TopEvent(kind: TopEventKind.feast, titleAr: 'عيد الرسل', titleEn: 'Apostles Feast'),
    ),
    dailyVersesProvider.overrideWithValue(const AsyncData([
      Verse(textAr: 'الرب نوري وخلاصي', refAr: 'مزمور ٢٧: ١'),
    ])),
  ];

  await tester.pumpWidget(_appShell(const HomePage(), overrides));
  await tester.pumpAndSettle();

  final cluster = find.byKey(const Key('heroCtaCluster'));
  final filled = find.descendant(of: cluster, matching: find.byType(FilledButton));
  final outlined = find.descendant(of: cluster, matching: find.byType(OutlinedButton));
  final secondary = find.descendant(of: cluster, matching: find.byType(TextButton));
  expect(filled, findsOneWidget);
  expect(outlined, findsOneWidget);
  expect(secondary, findsNWidgets(2));
  expect(
    tester.getTopLeft(find.byKey(const Key('heroDonationsButton'))).dy,
    greaterThanOrEqualTo(tester.getBottomLeft(find.byKey(const Key('heroReadingsButton'))).dy),
  );
  for (final btn in [
    filled,
    find.byKey(const Key('heroReadingsButton')),
    find.byKey(const Key('heroDonationsButton')),
    find.byKey(const Key('readKatamerosButton')),
  ]) {
    final sz = tester.getSize(btn);
    expect(sz.width >= 48 && sz.height >= 48, isTrue, reason: 'size=$sz');
  }
  expect(tester.widget(find.byKey(const Key('readKatamerosButton'))), isA<TextButton>());
}

Future<void> _testReplacingGate(WidgetTester tester) async {
  tester.view.physicalSize = const Size(420, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final seasonsCtrl = StreamController<List<Season>>.broadcast();
  addTearDown(seasonsCtrl.close);
  final overrides = [
    repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
    settingsProvider.overrideWithValue(const AsyncData(_church)),
    featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
    nowProvider.overrideWithValue(AsyncData(_hwNow)),
    liturgiesProvider.overrideWithValue(const AsyncData([_weeklyMass, _paschaService])),
    seasonsProvider.overrideWith((_) => seasonsCtrl.stream),
    customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
  ];

  await tester.pumpWidget(_appShell(const MassSchedulePage(), overrides));
  await tester.pump();

  // Before seasonsProvider resolves (within 1.5s gate), weekly masses never flash.
  expect(find.text('قداس الخميس المعتاد'), findsNothing);
  expect(find.byType(SkeletonList), findsOneWidget);

  seasonsCtrl.add([_holyWeek]);
  await tester.pumpAndSettle();

  // Directly displays Holy Week seasonal schedule and NextMassCard seasonal prayer.
  final toggle = tester.widget<SegmentedButton<bool>>(find.byKey(const Key('scheduleModeToggle')));
  expect(toggle.selected, const {true});
  expect(find.text('صلاة البصخة المقدسة الصباحية'), findsWidgets);
  expect(find.text('قداس الخميس المعتاد'), findsNothing);
}

Future<void> _testModeToggle(WidgetTester tester) async {
  tester.view.physicalSize = const Size(420, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final seasonsCtrl = StreamController<List<Season>>.broadcast();
  addTearDown(seasonsCtrl.close);
  final youthService = _seasonalLit('hw-youth', 'بصخة الشباب', 'youth');
  final kidsService = _seasonalLit('hw-kids', 'بصخة الأطفال', 'children');
  final overrides = [
    repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
    settingsProvider.overrideWithValue(const AsyncData(_church)),
    featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
    nowProvider.overrideWithValue(AsyncData(_hwNow)),
    liturgiesProvider.overrideWithValue(AsyncData([_weeklyMass, youthService, kidsService])),
    seasonsProvider.overrideWith((_) => seasonsCtrl.stream),
    customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
  ];

  await tester.pumpWidget(_appShell(const MassSchedulePage(), overrides));
  seasonsCtrl.add([_holyWeek]);
  await tester.pumpAndSettle();

  // Filter to youth, then switch to weekly and back -> audience filter resets.
  await tester.tap(find.byKey(const Key('audience-youth')));
  await tester.pumpAndSettle();
  expect(find.text('بصخة الأطفال'), findsNothing);

  await tester.tap(find.byKey(const Key('scheduleModeWeekly')));
  await tester.pumpAndSettle();
  expect(find.text('قداس الخميس المعتاد'), findsWidgets);

  await tester.tap(find.byKey(const Key('scheduleModeSeasons')));
  await tester.pumpAndSettle();
  await tester.scrollUntilVisible(find.text('بصخة الأطفال'), 300, scrollable: find.byType(Scrollable).first);
  expect(find.text('بصخة الأطفال'), findsWidgets);
  expect(find.text('الجدول الأسبوعي'), findsWidgets);
  expect(find.text('المواسم الكنسية'), findsOneWidget);
}

Future<void> _testAudienceReset(WidgetTester tester) async {
  tester.view.physicalSize = const Size(420, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final apostles = Season(
    id: 'apostles-2027',
    key: 'apostles',
    nameAr: 'صوم الرسل',
    nameEn: "Apostles' Fast",
    startsAt: DateTime.utc(2027, 6, 1),
    endsAt: DateTime.utc(2027, 7, 10),
    replacesRegular: false,
  );
  final hwYouth = _seasonalLit('hw-youth', 'بصخة الشباب', 'youth');
  final apKids = _seasonalLit('ap-kids', 'قداس أطفال صوم الرسل', 'children', seasonKey: 'apostles');
  final overrides = [
    repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
    settingsProvider.overrideWithValue(const AsyncData(_church)),
    featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
    nowProvider.overrideWithValue(AsyncData(_hwNow)),
    liturgiesProvider.overrideWithValue(AsyncData([hwYouth, apKids])),
    seasonsProvider.overrideWithValue(AsyncData([_holyWeek, apostles])),
    customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
  ];

  await tester.pumpWidget(_appShell(const MassSchedulePage(), overrides));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const Key('audience-youth')));
  await tester.pumpAndSettle();

  final resetBtn = find.byKey(const Key('resetAudienceFilter-apostles-2027'));
  await tester.scrollUntilVisible(resetBtn, 300, scrollable: find.byType(Scrollable).first);
  expect(resetBtn, findsOneWidget);
  expect(find.text('إظهار كل الفئات'), findsOneWidget);

  await tester.tap(resetBtn);
  await tester.pumpAndSettle();
  expect(find.text('قداس أطفال صوم الرسل'), findsOneWidget);
  expect(resetBtn, findsNothing);
}
