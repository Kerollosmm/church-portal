// ADR-142: the weekly and seasonal parallel-hall lines never name a service
// that is not held (a superseded regular mass) or lives in a disjoint season.
import 'dart:async';

import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/remind_me.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);
  testWidgets('a regular mass superseded today is not named in another service\'s parallel line', _testWeeklySupersededExcluded);
  testWidgets('two non-overlapping seasons do not cross-pair undated weekly services', _testSeasonalDisjointExcluded);
  test('Cairo chronological ordering handles same-day UTC timestamps, midnight vigils, and dated vespers', _testCairoChronologicalOrdering);
  test('computeNextMass agrees across the 23:59-00:01 Cairo midnight boundary for vigils', _testMidnightBoundaryAgreement);
  testWidgets('/mass-schedule renders empty state cleanly and formats season dates with Western BiDi isolation', _testEmptyAndWesternBidi);
  testWidgets('groups days with Today badge, removes card day badge, and switches desktop/mobile LiturgyCard layouts', _testDayGroupingAndResponsiveCard);
  testWidgets('merges dated and weekly entries on the same Cairo day without duplicating headers or Today badges', _testMixedDatedAndWeeklyDeduplication);
  testWidgets('seasonal tab marks superseded special liturgies not held today, omits reminders, and excludes their hall from parallel lines', _testSeasonalSpecialSuperseded);
  testWidgets('Bug 1: active Kiahk additive season keeps regular weekly schedule and clearly separates/labels both across 320/400/1400 px', _testBug1KiahkAdditiveSeparationAndLabeling);
  testWidgets('overlapping additive and weekday-shift seasons suppress regularScheduleContinuesHint', (tester) async {
    final now = CairoTime.at(2027, 4, 14, 10 * 60); // Wednesday
    final additiveRevival = Season(
      id: 'revival',
      key: 'revival_key',
      nameAr: 'نهضة مسائية',
      nameEn: 'Evening Revival',
      startsAt: CairoTime.at(2027, 4, 12),
      endsAt: CairoTime.at(2027, 4, 18),
      replacesRegular: false,
    );
    final weekdayShiftFast = Season(
      id: 'ws-fast',
      key: 'ws_key',
      nameAr: 'صوم مع تبديل الأربعاء',
      nameEn: 'Wednesday Shift Fast',
      startsAt: CairoTime.at(2027, 4, 12),
      endsAt: CairoTime.at(2027, 4, 18),
      replacesRegular: false,
      replaceWeekdays: const [3],
    );
    const revivalService = Liturgy(
      id: 'rev-vespers',
      type: 'vespers',
      nameAr: 'عشية النهضة',
      nameEn: 'Revival Vespers',
      seasonKey: 'revival_key',
      weekday: 3,
      start: '19:00',
      end: '20:30',
    );
    const shiftWed = Liturgy(
      id: 'shift-wed',
      type: 'mass',
      nameAr: 'قداس الأربعاء الموسمي',
      nameEn: 'Seasonal Wednesday Mass',
      seasonKey: 'ws_key',
      weekday: 3,
      start: '12:00',
      end: '14:00',
    );
    const regSun = Liturgy(
      id: 'reg-sun',
      type: 'mass',
      nameAr: 'قداس الأحد المعتاد',
      nameEn: 'Regular Sunday Mass',
      weekday: 7,
      start: '07:00',
      end: '09:00',
    );
    const regWed = Liturgy(
      id: 'reg-wed',
      type: 'mass',
      nameAr: 'قداس الأربعاء المعتاد',
      nameEn: 'Regular Wednesday Mass',
      weekday: 3,
      start: '07:00',
      end: '09:00',
    );
    await _pumpPage(
      tester,
      liturgies: const [revivalService, shiftWed, regSun, regWed],
      seasons: [additiveRevival, weekdayShiftFast],
      now: now,
    );
    if (find.byKey(const Key('seasonModeWeeklyLink')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('seasonModeWeeklyLink')));
      await tester.pumpAndSettle();
    }
    expect(find.byKey(const Key('regularScheduleContinuesHint')), findsNothing);
    expect(find.text('Regular Sunday Mass'), findsOneWidget);
  });

  testWidgets('additive seasonal mass overriding an individual regular mass suppresses unconditional continuation claims while keeping timetable visible', (tester) async {
    final now = CairoTime.at(2027, 4, 12, 10 * 60); // Monday
    final additiveSeason = Season(
      id: 'add-mon',
      key: 'add_mon_key',
      nameAr: 'موسم إضافي',
      nameEn: 'Additive Season',
      startsAt: CairoTime.at(2027, 4, 12),
      endsAt: CairoTime.at(2027, 4, 18),
      replacesRegular: false,
      active: true,
    );
    const seasonalMonMass = Liturgy(
      id: 'seas-mon',
      type: 'mass',
      nameAr: 'قداس موسمي الاثنين',
      nameEn: 'Seasonal Monday Mass',
      seasonKey: 'add_mon_key',
      weekday: 1,
      start: '05:00',
      end: '08:00',
    );
    const regMonMass = Liturgy(
      id: 'reg-mon',
      type: 'mass',
      nameAr: 'قداس الاثنين المعتاد',
      nameEn: 'Regular Monday Mass',
      weekday: 1,
      start: '07:00',
      end: '09:30',
    );
    const regSunMass = Liturgy(
      id: 'reg-sun',
      type: 'mass',
      nameAr: 'قداس الأحد المعتاد',
      nameEn: 'Regular Sunday Mass',
      weekday: 7,
      start: '07:00',
      end: '09:00',
    );

    await _pumpPage(
      tester,
      liturgies: const [seasonalMonMass, regMonMass, regSunMass],
      seasons: [additiveSeason],
      now: now,
    );

    expect(find.byKey(const ValueKey('liturgy-reg-mon')), findsOneWidget);
    expect(find.byKey(const ValueKey('liturgy-reg-sun')), findsOneWidget);
    expect(find.text('Not held today'), findsOneWidget);
    expect(find.byKey(const Key('regularScheduleContinuesHint')), findsNothing);
    expect(find.byKey(const ValueKey('additiveSeasonNote-add-mon')), findsNothing);
    expect(find.byKey(const ValueKey('additiveSeasonExceptionNote-add-mon')), findsOneWidget);
    expect(find.byKey(const Key('regularScheduleExceptedHint')), findsOneWidget);
    expect(find.text(massSchedulePageStrings['seasonRunsAlongsideException']![1]), findsOneWidget);
    expect(find.text(massSchedulePageStrings['regularScheduleExceptedHint']![1]), findsOneWidget);

    await _pumpPage(
      tester,
      liturgies: const [seasonalMonMass, regMonMass, regSunMass],
      seasons: [additiveSeason],
      now: now,
      locale: const Locale('ar'),
    );
    expect(find.byKey(const Key('regularScheduleContinuesHint')), findsNothing);
    expect(find.byKey(const ValueKey('additiveSeasonNote-add-mon')), findsNothing);
    expect(find.byKey(const ValueKey('additiveSeasonExceptionNote-add-mon')), findsOneWidget);
    expect(find.byKey(const Key('regularScheduleExceptedHint')), findsOneWidget);
    expect(find.text(massSchedulePageStrings['seasonRunsAlongsideException']![0]), findsOneWidget);
    expect(find.text(massSchedulePageStrings['regularScheduleExceptedHint']![0]), findsOneWidget);
  });
  testWidgets('two additive seasons: real non-mass hiding sample seasonal mass avoids contradictory exception notes', _testTwoSeasonSampleHiddenByRealNoContradiction);
  testWidgets('additive replacesDay cancellation and future-day overlap use broad English notices without card-only or overlap claims', _testAdditiveReplacesDayBroadEnglishNotices);
  testWidgets('virtualizes 50-liturgy weekly schedule and ?day= filter on a bounded viewport', _testWeeklyVirtualizationAndDayParam);
  testWidgets('virtualizes 50-liturgy ?season=1 schedule and memoizes localized notHeldOn pills across locales', _testSeasonalVirtualizationAndMemoizedNotHeldOn);
  testWidgets('?highlight=<id> keeps eager mounting and scrolls off-screen card into view', _testHighlightEagerMountsAndScrollsOffScreenCard);
  testWidgets('toggling an unrelated FeatureSettings flag does not rebuild MassSchedulePage in seasonal mode', _testSeasonalUnrelatedFeatureFlagNoRebuild);
}

Future<void> _pumpPage(
  WidgetTester tester, {
  required List<Liturgy> liturgies,
  required List<Season> seasons,
  required DateTime now,
  Locale locale = const Locale('en'),
  double width = 400,
  double height = 3200,
  bool reminders = false,
  MassSchedulePage page = const MassSchedulePage(),
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        liturgiesProvider.overrideWithValue(AsyncData(liturgies)),
        seasonsProvider.overrideWithValue(AsyncData(seasons)),
        nowProvider.overrideWithValue(AsyncData(now)),
        settingsProvider.overrideWithValue(
            const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A'))),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
        if (reminders) pushSettingsProvider.overrideWithValue(const PushSettings(enabled: true)),
        customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: page),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<String> _parallelLines(WidgetTester tester) => [
      for (final text in tester.widgetList<Text>(find.textContaining('At the same time'))) text.data ?? '',
    ];

Future<void> _testWeeklySupersededExcluded(WidgetTester tester) async {
    final day = CairoTime.at(2027, 3, 12); // a Friday
    final weekday = day.weekday;
    final superseded = Liturgy(
      id: 'superseded-mass',
      type: 'mass',
      nameAr: 'قداس معتاد',
      nameEn: 'Regular Mass',
      weekday: weekday,
      start: '07:00',
      end: '09:00',
      program: const ProgramInfo(venue: 'main'),
    );
    final feast = Liturgy(
      id: 'feast-mass',
      type: 'mass',
      nameAr: 'قداس العيد',
      nameEn: 'Feast Mass',
      weekday: weekday,
      start: '07:00',
      end: '09:00',
      replacesDay: true,
      program: const ProgramInfo(venue: 'services'),
    );
    final revivalService = Liturgy(
      id: 'revival-service',
      type: 'vespers',
      nameAr: 'نهضة',
      nameEn: 'Revival',
      weekday: weekday,
      start: '07:00',
      end: '09:00',
      seasonKey: 'revival',
      program: const ProgramInfo(venue: 'lower'),
    );
    final revival = Season(
      id: 'revival',
      key: 'revival',
      nameAr: 'نهضة',
      nameEn: 'Revival season',
      startsAt: DateTime.utc(2027, 3, 10),
      endsAt: DateTime.utc(2027, 3, 20),
      replacesRegular: false,
    );

    await _pumpPage(
      tester,
      liturgies: [superseded, feast, revivalService],
      seasons: [revival],
      now: CairoTime.at(2027, 3, 12, 7 * 60 + 30),
    );

    // The superseded mass is still listed, marked «Not held today»…
    expect(find.text('Regular Mass'), findsOneWidget);
    expect(find.byKey(const Key('notHeldToday')), findsOneWidget);
    // …and the two services that ARE held still name each other.
    expect(_parallelLines(tester), isNotEmpty);
    // …but the superseded mass is never named as a parallel hall.
    expect(_parallelLines(tester).every((line) => !line.contains('Main church')), isTrue,
        reason: 'a service not held today leaked into a parallel-hall line: ${_parallelLines(tester)}');
  }

Future<void> _testSeasonalDisjointExcluded(WidgetTester tester) async {
    final lent = Season(
      id: 'lent',
      key: 'lent',
      nameAr: 'الصوم الكبير',
      nameEn: 'Great Lent',
      startsAt: DateTime.utc(2027, 3, 1),
      endsAt: DateTime.utc(2027, 3, 20),
      replacesRegular: false,
    );
    final apostles = Season(
      id: 'apostles',
      key: 'apostles',
      nameAr: 'صوم الرسل',
      nameEn: "Apostles' Fast",
      startsAt: DateTime.utc(2027, 6, 1),
      endsAt: DateTime.utc(2027, 7, 10),
      replacesRegular: false,
    );
    final lentService = Liturgy(
      id: 'lent-fri',
      type: 'mass',
      nameAr: 'قداس الصوم',
      nameEn: 'Lent Mass',
      weekday: 5,
      start: '19:00',
      end: '21:00',
      seasonKey: 'lent',
      program: const ProgramInfo(venue: 'main'),
    );
    final apostlesService = Liturgy(
      id: 'apostles-fri',
      type: 'mass',
      nameAr: 'قداس الرسل',
      nameEn: 'Apostles Mass',
      weekday: 5,
      start: '19:00',
      end: '21:00',
      seasonKey: 'apostles',
      program: const ProgramInfo(venue: 'lower'),
    );

    await _pumpPage(
      tester,
      liturgies: [lentService, apostlesService],
      seasons: [lent, apostles],
      now: CairoTime.at(2027, 3, 12, 12),
    );

    await tester.tap(find.byKey(const Key('scheduleModeSeasons')));
    await tester.pumpAndSettle();

    expect(find.text('Great Lent'), findsAtLeastNWidgets(1));
    expect(find.text("Apostles' Fast"), findsAtLeastNWidgets(1));
    expect(find.text('Lent Mass'), findsAtLeastNWidgets(1));
    expect(find.text('Apostles Mass'), findsAtLeastNWidgets(1));
    expect(_parallelLines(tester), isEmpty,
        reason: 'disjoint seasons cross-paired their weekly services: ${_parallelLines(tester)}');
  }

void _testCairoChronologicalOrdering() {
  final kiahk = Season(
    id: 'kiahk', key: 'kiahk', nameAr: 'كيهك', nameEn: 'Kiahk',
    startsAt: CairoTime.at(2027, 1, 1), endsAt: CairoTime.at(2027, 1, 10),
  );
  // Same Cairo day (2027-01-06) stored with different UTC hours: morning must sort before vigil.
  final vigil = Liturgy(
    id: 'vigil', type: 'mass', nameAr: 'تسبحة وقداس', nameEn: 'Vigil', seasonKey: 'kiahk',
    date: DateTime.utc(2027, 1, 6, 4, 0), start: '22:00', end: '01:30',
  );
  final morning = Liturgy(
    id: 'morning', type: 'mass', nameAr: 'قداس الصباح', nameEn: 'Morning', seasonKey: 'kiahk',
    date: DateTime.utc(2027, 1, 6, 18, 0), start: '07:00', end: '09:00',
  );
  final nextDay = Liturgy(
    id: 'feast', type: 'mass', nameAr: 'قداس العيد', nameEn: 'Feast', seasonKey: 'kiahk',
    date: DateTime.utc(2027, 1, 6, 22, 30), start: '08:00', end: '10:00', // 2027-01-07 00:30 Cairo
  );
  final ordered = seasonalSchedule([kiahk], [nextDay, vigil, morning], now: CairoTime.at(2027, 1, 6, 6 * 60))[kiahk]!;
  expect(ordered.map((l) => l.id).toList(), ['morning', 'vigil', 'feast']);

  final datedVespers = Liturgy(
    id: 'dv', type: 'vespers', nameAr: 'عشية', nameEn: 'Vespers',
    date: DateTime.utc(2027, 1, 9, 12, 0), start: '19:00', end: '21:00', // Saturday (6)
  );
  const wedVespers = Liturgy(id: 'wv', type: 'vespers', nameAr: 'عشية الأربعاء', nameEn: 'Wed Vespers', weekday: 3, start: '18:00', end: '20:00');
  expect(vespersAndPraiseForTab([datedVespers, wedVespers], ScheduleTab.all, now: CairoTime.at(2027, 1, 6, 12 * 60)).map((l) => l.id).toList(), ['wv', 'dv']);
}

void _testMidnightBoundaryAgreement() {
  const vigil = Liturgy(id: 'sat-vigil', type: 'mass', nameAr: 'سهرة كيهك', nameEn: 'Vigil', weekday: 6, start: '22:00', end: '01:00');
  const sunMorning = Liturgy(id: 'sun-am', type: 'mass', nameAr: 'قداس الأحد', nameEn: 'Sun Mass', weekday: 7, start: '07:00', end: '09:00');
  final before = computeNextMass(liturgies: const [sunMorning, vigil], seasons: const [], now: CairoTime.at(2027, 1, 9, 23 * 60 + 59));
  final after = computeNextMass(liturgies: const [sunMorning, vigil], seasons: const [], now: CairoTime.at(2027, 1, 10, 1));
  expect(before.happeningNow?.liturgy.id, 'sat-vigil');
  expect(after.happeningNow?.liturgy.id, 'sat-vigil');
  expect(before.next?.liturgy.id, 'sun-am');
  expect(after.next?.liturgy.id, 'sun-am');
  expect(before.next?.dayOffset, 1);
  expect(after.next?.dayOffset, 0);
  expect(computeNextMass(liturgies: const [], seasons: const [], now: CairoTime.at(2027, 1, 10, 1)).isEmpty, isTrue);
}

Future<void> _testEmptyAndWesternBidi(WidgetTester tester) async {
  await _pumpPage(tester, liturgies: const [], seasons: const [], now: CairoTime.at(2027, 1, 10, 1));
  expect(find.byType(EmptyState), findsNWidgets(2));

  final lent = Season(
    id: 'lent', key: 'lent', nameAr: 'الصوم الكبير', nameEn: 'Great Lent',
    startsAt: CairoTime.at(2027, 2, 16), endsAt: CairoTime.at(2027, 4, 19), replacesRegular: true,
  );
  await _pumpPage(tester, liturgies: const [], seasons: [lent], now: CairoTime.at(2027, 3, 1, 10 * 60), locale: const Locale('ar'));
  final bannerText = tester.widgetList<Text>(find.descendant(of: find.byKey(const Key('seasonModeBanner')), matching: find.byType(Text))).map((t) => t.data ?? '').join(' ');
  expect(bannerText, contains('\u206616\u2069'));
  expect(bannerText, contains('\u206618\u2069'));
  expect(RegExp(r'[\u0660-\u0669]').hasMatch(bannerText), isFalse);
}

Future<void> _testDayGroupingAndResponsiveCard(WidgetTester tester) async {
  final now = CairoTime.at(2027, 3, 11, 6 * 60); // Thursday
  const thu1 = Liturgy(id: 'f1', type: 'mass', nameAr: 'قداس أول', nameEn: 'First Mass', weekday: 4, start: '07:00', end: '09:00', placeAr: 'المذبح الرئيسي');
  const vigil = Liturgy(id: 'f2', type: 'mass', nameAr: 'سهرة تسبحة كيهكية', nameEn: 'Kiahk Vigil', weekday: 4, start: '21:00', end: '01:00');
  final week = [for (final w in [1, 2, 3, 5, 6, 7]) Liturgy(id: 'd$w', type: 'mass', nameAr: 'قداس $w', nameEn: 'Mass $w', weekday: w, start: '08:00', end: '10:00')];
  final sDay1 = Liturgy(id: 's1', type: 'praise', nameAr: 'تسبحة نصف الليل', nameEn: 'Midnight Praise', seasonKey: 'hw', date: DateTime.utc(2027, 3, 11, 6), start: '22:00', end: '01:00');
  final sDay2 = Liturgy(id: 's2', type: 'mass', nameAr: 'قداس موسمي ٢', nameEn: 'Season 2', seasonKey: 'hw', date: DateTime.utc(2027, 3, 12, 6), start: '08:00', end: '10:00');
  final hw = Season(id: 'hw', key: 'hw', nameAr: 'أسبوع الآلام', nameEn: 'Holy Week', startsAt: DateTime.utc(2027, 3, 11), endsAt: DateTime.utc(2027, 3, 20), replacesRegular: false);
  for (final width in [320.0, 390.0, 800.0]) {
    await _pumpPage(tester, liturgies: [thu1, vigil, ...week, sDay1, sDay2], seasons: [hw], now: now, locale: const Locale('ar'), width: width, height: 4400, reminders: true);
    final ys = [for (final w in [4, 5, 6, 7, 1, 2, 3]) tester.getTopLeft(find.byKey(ValueKey('scheduleDay-w-$w'))).dy];
    for (var i = 1; i < ys.length; i++) { expect(ys[i], greaterThan(ys[i - 1])); }
    expect(find.byKey(const Key('scheduleTodayBadge')), findsAtLeastNWidgets(1));
    expect(find.descendant(of: find.byKey(const ValueKey('liturgy-f1')), matching: find.text('الخميس')), findsNothing);
    expect(find.byKey(ValueKey(width >= 720 ? 'liturgyDesktopRow-f1' : 'liturgyMobileLayout-f1')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('liturgyTime-f1')), matching: find.byIcon(Icons.church_rounded)), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('liturgyTime-f2')), matching: find.byIcon(Icons.nightlight_round)), findsOneWidget);
    expect(find.byIcon(Icons.music_note_rounded), findsNothing);
    if (width == 390.0) {
      final (t, s) = (tester.getRect(find.byKey(const ValueKey('liturgyTime-f1'))), tester.getRect(find.byKey(const ValueKey('liturgyShare-f1'))));
      expect((t.center.dy - s.center.dy).abs() < 12 && t.left - s.right > 40, isTrue);
    }
    final timeText = tester.widget<Text>(find.descendant(of: find.byKey(const ValueKey('liturgyTime-f1')), matching: find.byType(Text))).data!;
    expect(timeText, allOf(contains('\u206607:00\u2069'), contains('\u206609:00\u2069'), isNot(matches(RegExp(r'[\u0660-\u0669]')))));
    expect(tester.getSize(find.byKey(const ValueKey('liturgyShare-f1'))).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(find.descendant(of: find.byKey(const ValueKey('liturgy-f1')), matching: find.byType(RemindMeButton))).height, greaterThanOrEqualTo(48));
  }
  await tester.tap(find.byKey(const Key('scheduleModeSeasons')));
  await tester.pumpAndSettle();
  expect(find.descendant(of: find.byKey(const ValueKey('liturgyTime-s1')), matching: find.byIcon(Icons.nightlight_round)), findsOneWidget);
  for (final d in [11, 12]) { expect(find.byKey(ValueKey('scheduleDay-d-2027-3-$d')), findsOneWidget); }
}

Future<void> _testMixedDatedAndWeeklyDeduplication(WidgetTester tester) async {
  final now = CairoTime.at(2027, 3, 11, 6 * 60); // Thursday 2027-03-11
  final season = Season(
    id: 'lent-mix', key: 'lent-mix', nameAr: 'صوم مختلط', nameEn: 'Mixed Season',
    startsAt: CairoTime.at(2027, 3, 10), endsAt: CairoTime.at(2027, 3, 25), replacesRegular: false,
  );
  // 1) Mixed dated (07:00) + weekly (19:00) on today Thu 2027-03-11 + multi-week dated Thu 2027-03-18.
  final datedThuToday = Liturgy(id: 'dated-thu-11', type: 'mass', nameAr: 'قداس الخميس المؤرخ', nameEn: 'Dated Thu Mass', seasonKey: 'lent-mix', date: DateTime.utc(2027, 3, 11, 6), start: '07:00', end: '09:00');
  const weeklyThu = Liturgy(id: 'weekly-thu', type: 'vespers', nameAr: 'عشية الخميس الأسبوعية', nameEn: 'Weekly Thu Vespers', seasonKey: 'lent-mix', weekday: 4, start: '19:00', end: '20:30');
  final datedThuNext = Liturgy(id: 'dated-thu-18', type: 'mass', nameAr: 'قداس الخميس القادم', nameEn: 'Next Thu Mass', seasonKey: 'lent-mix', date: DateTime.utc(2027, 3, 18, 6), start: '08:00', end: '10:00');
  // 2) Mixed dated (18:00) + weekly (20:00) on single-day Saturday tab (Sat 2027-03-13).
  final datedSatV = Liturgy(id: 'dated-sat-v', type: 'vespers', nameAr: 'عشية السبت المؤرخة', nameEn: 'Dated Sat Vespers', date: DateTime.utc(2027, 3, 13, 12), start: '18:00', end: '19:30');
  const weeklySatV = Liturgy(id: 'weekly-sat-v', type: 'vespers', nameAr: 'عشية السبت الأسبوعية', nameEn: 'Weekly Sat Vespers', weekday: 6, start: '20:00', end: '21:30');
  const weeklySatM = Liturgy(id: 'weekly-sat-m', type: 'mass', nameAr: 'قداس السبت', nameEn: 'Sat Mass', weekday: 6, start: '07:00', end: '09:00');

  await _pumpPage(tester, liturgies: [datedThuToday, weeklyThu, datedThuNext, datedSatV, weeklySatV, weeklySatM], seasons: [season], now: now, locale: const Locale('ar'), width: 390);

  // Weekly view: >= 4 day tabs + single-day Saturday tab merges dated + weekly into 1 Saturday header.
  expect(tester.widgetList<ChoiceChip>(find.byType(ChoiceChip)).length, greaterThanOrEqualTo(4));
  await tester.tap(find.widgetWithText(ChoiceChip, 'السبت'));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('scheduleDay-d-2027-3-13')), findsOneWidget);
  expect(find.byKey(const ValueKey('scheduleDay-w-6')), findsNothing);
  expect(tester.getTopLeft(find.byKey(const ValueKey('liturgy-weekly-sat-v'))).dy, greaterThan(tester.getTopLeft(find.byKey(const ValueKey('liturgy-dated-sat-v'))).dy));

  // Seasonal view: today merges dated + weekly into 1 header & 1 Today badge, time-sorted; next Thu stays separate.
  await tester.tap(find.byKey(const Key('scheduleModeSeasons')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('scheduleDay-d-2027-3-11')), findsOneWidget);
  expect(find.byKey(const ValueKey('scheduleDay-w-4')), findsNothing);
  expect(find.byKey(const Key('scheduleTodayBadge')), findsOneWidget);
  expect(find.byKey(const ValueKey('scheduleDay-d-2027-3-18')), findsOneWidget);
  final ys = [
    for (final k in const ['scheduleDay-d-2027-3-11', 'liturgy-dated-thu-11', 'liturgy-weekly-thu', 'scheduleDay-d-2027-3-18', 'liturgy-dated-thu-18'])
      tester.getTopLeft(find.byKey(ValueKey(k))).dy,
  ];
  for (var i = 1; i < ys.length; i++) {
    expect(ys[i], greaterThan(ys[i - 1]));
  }
}

Future<void> _testSeasonalSpecialSuperseded(WidgetTester tester) async {
  final today = DateTime.utc(2027, 3, 12, 6);
  final tomorrow = DateTime.utc(2027, 3, 13, 6);
  final now = CairoTime.at(2027, 3, 12, 6 * 60); // Friday 06:00 Cairo (before 07:00 services)
  final replacingSeason = Season(
    id: 'holy-week',
    key: 'holy-week',
    nameAr: 'أسبوع الآلام',
    nameEn: 'Holy Week',
    startsAt: CairoTime.at(2027, 3, 10),
    endsAt: CairoTime.at(2027, 3, 20),
    replacesRegular: true,
  );
  final supersededSpecial = Liturgy(
    id: 'special-superseded',
    type: 'mass',
    nameAr: 'قداس خاص ملغى',
    nameEn: 'Superseded Special Mass',
    date: today,
    start: '07:00',
    end: '09:00',
    program: const ProgramInfo(venue: 'main'),
  );
  final heldSpecialA = Liturgy(
    id: 'special-held-a',
    type: 'mass',
    nameAr: 'قداس خاص قائم أ',
    nameEn: 'Held Special Mass A',
    date: today,
    start: '07:00',
    end: '09:00',
    replacesDay: true,
    program: const ProgramInfo(venue: 'services'),
  );
  final heldSpecialB = Liturgy(
    id: 'special-held-b',
    type: 'mass',
    nameAr: 'قداس خاص قائم ب',
    nameEn: 'Held Special Mass B',
    date: today,
    start: '07:00',
    end: '09:00',
    replacesDay: true,
    program: const ProgramInfo(venue: 'lower'),
  );
  final futureSpecial = Liturgy(
    id: 'special-future',
    type: 'mass',
    nameAr: 'قداس خاص غداً',
    nameEn: 'Future Special Mass',
    date: tomorrow,
    start: '08:00',
    end: '10:00',
    program: const ProgramInfo(venue: 'main'),
  );

  // Active replacing season auto-selects the Seasonal tab via _applySeasonDefault.
  await _pumpPage(
    tester,
    liturgies: [supersededSpecial, heldSpecialA, heldSpecialB, futureSpecial],
    seasons: [replacingSeason],
    now: now,
    reminders: true,
  );

  final supersededCard = find.byKey(const ValueKey('liturgy-special-superseded'));
  final heldCardA = find.byKey(const ValueKey('liturgy-special-held-a'));
  final heldCardB = find.byKey(const ValueKey('liturgy-special-held-b'));
  final futureCard = find.byKey(const ValueKey('liturgy-special-future'));

  expect(supersededCard, findsOneWidget);
  expect(heldCardA, findsOneWidget);
  expect(heldCardB, findsOneWidget);
  expect(futureCard, findsOneWidget);

  // Superseded special liturgy shows «Not held today» badge and suppresses RemindMeButton.
  expect(find.descendant(of: supersededCard, matching: find.byKey(const Key('notHeldToday'))), findsOneWidget);
  expect(find.descendant(of: supersededCard, matching: find.byType(RemindMeButton)), findsNothing);

  // Held today and future-dated special liturgies remain active without «Not held today».
  for (final card in [heldCardA, heldCardB, futureCard]) {
    expect(find.descendant(of: card, matching: find.byKey(const Key('notHeldToday'))), findsNothing);
    expect(find.descendant(of: card, matching: find.byType(RemindMeButton)), findsOneWidget);
  }

  // Parallel-service lines pair held halls with each other, never naming the superseded hall.
  final lines = _parallelLines(tester);
  expect(lines, isNotEmpty);
  expect(lines.every((line) => !line.contains('Main church')), isTrue,
      reason: 'a superseded special liturgy leaked into a parallel-hall line: $lines');

  // Arabic RTL rendering: badge appears, RemindMeButton suppressed, Western numerals with BiDi isolation.
  await _pumpPage(
    tester,
    liturgies: [supersededSpecial, heldSpecialA, heldSpecialB, futureSpecial],
    seasons: [replacingSeason],
    now: now,
    locale: const Locale('ar'),
    width: 390,
    reminders: true,
  );
  expect(find.descendant(of: supersededCard, matching: find.byKey(const Key('notHeldToday'))), findsOneWidget);
  expect(find.descendant(of: supersededCard, matching: find.byType(RemindMeButton)), findsNothing);
  expect(find.descendant(of: heldCardA, matching: find.byType(RemindMeButton)), findsOneWidget);
  final arTimeText = tester.widget<Text>(
    find.descendant(of: find.byKey(const ValueKey('liturgyTime-special-superseded')), matching: find.byType(Text)),
  ).data!;
  expect(arTimeText, allOf(contains('\u206607:00\u2069'), contains('\u206609:00\u2069'), isNot(matches(RegExp(r'[\u0660-\u0669]')))));
}

Future<void> _testBug1KiahkAdditiveSeparationAndLabeling(WidgetTester tester) async {
  final now = CairoTime.at(2027, 1, 2, 10 * 60); // Saturday during Kiahk
  final kiahk = Season(
    id: 'kiahk-2027',
    key: 'kiahk',
    nameAr: 'شهر كيهك',
    nameEn: 'Month of Kiahk',
    startsAt: CairoTime.at(2026, 12, 10),
    endsAt: CairoTime.at(2027, 1, 6, 23 * 60 + 59),
    replacesRegular: false,
    active: true,
  );
  const kiahkPraise = Liturgy(
    id: 'kiahk-praise',
    type: 'praise',
    nameAr: 'تسبحة كيهك',
    nameEn: 'Kiahk Midnight Praise',
    seasonKey: 'kiahk',
    weekday: 6,
    start: '20:00',
    end: '23:00',
  );
  const regularSunday = Liturgy(
    id: 'reg-sun',
    type: 'mass',
    nameAr: 'القداس الإلهي',
    nameEn: 'Sunday Divine Liturgy',
    weekday: 7,
    start: '07:00',
    end: '09:00',
  );

  for (final cfg in [
    (locale: const Locale('ar'), width: 320.0),
    (locale: const Locale('en'), width: 400.0),
    (locale: const Locale('ar'), width: 1400.0),
  ]) {
    await _pumpPage(
      tester,
      liturgies: const [kiahkPraise, regularSunday],
      seasons: [kiahk],
      now: now,
      locale: cfg.locale,
      width: cfg.width,
    );

    // Kiahk has replacesRegular == false -> Weekly mode stays active with both schedules shown.
    expect(
      tester.widget<SegmentedButton<bool>>(find.byKey(const Key('scheduleModeToggle'))).selected,
      {false},
      reason: 'additive season should keep default weekly view selected',
    );
    expect(find.byKey(const ValueKey('liturgy-kiahk-praise')), findsOneWidget);
    expect(find.byKey(const ValueKey('liturgy-reg-sun')), findsOneWidget);

    // Clear banner, separated active additive season card, date range, and continuing regular hint.
    expect(find.byKey(const Key('seasonModeBanner')), findsOneWidget);
    expect(find.byKey(const Key('seasonModeWeeklyLink')), findsNothing);
    final additiveCard = find.byKey(const ValueKey('activeAdditiveSeasonCard-kiahk-2027'));
    expect(additiveCard, findsOneWidget);
    expect(find.byKey(const ValueKey('additiveSeasonNote-kiahk-2027')), findsOneWidget);
    expect(find.byKey(const Key('regularScheduleSection')), findsOneWidget);
    expect(find.byKey(const Key('regularScheduleContinuesHint')), findsOneWidget);

    final additiveBottom = tester.getBottomLeft(additiveCard).dy;
    final regularHeaderTop = tester.getTopLeft(find.byKey(const Key('regularScheduleSection'))).dy;
    expect(regularHeaderTop, greaterThanOrEqualTo(additiveBottom),
        reason: 'active Kiahk card must be clearly separated above the continuing regular weekly section');
    expect(tester.takeException(), isNull);
  }

  // When NO season is active: regular weekly renders cleanly without banner/additive card/continues hint.
  await _pumpPage(
    tester,
    liturgies: const [regularSunday],
    seasons: const [],
    now: now,
    locale: const Locale('en'),
    width: 400,
  );
  expect(find.byKey(const Key('seasonModeBanner')), findsNothing);
  expect(find.byKey(const ValueKey('activeAdditiveSeasonCard-kiahk-2027')), findsNothing);
  expect(find.byKey(const Key('regularScheduleContinuesHint')), findsNothing);
  expect(find.byKey(const ValueKey('liturgy-reg-sun')), findsOneWidget);
}

Future<void> _testTwoSeasonSampleHiddenByRealNoContradiction(WidgetTester tester) async {
  final now = CairoTime.at(2027, 4, 12, 10 * 60); // Monday
  final seasonA = Season(
    id: 'season-a',
    key: 'season_a',
    nameAr: 'موسم أ',
    nameEn: 'Season A',
    startsAt: CairoTime.at(2027, 4, 12),
    endsAt: CairoTime.at(2027, 4, 18),
    replacesRegular: false,
    active: true,
  );
  final seasonB = Season(
    id: 'season-b',
    key: 'season_b',
    nameAr: 'موسم ب',
    nameEn: 'Season B',
    startsAt: CairoTime.at(2027, 4, 12),
    endsAt: CairoTime.at(2027, 4, 18),
    replacesRegular: false,
    active: true,
  );
  const sampleMassA = Liturgy(
    id: 'seas-a-sample',
    type: 'mass',
    nameAr: 'قداس أ تجريبي',
    nameEn: 'Sample A Mass',
    seasonKey: 'season_a',
    weekday: 1,
    start: '07:00',
    end: '09:00',
    sample: true,
  );
  const sampleEveningA = Liturgy(
    id: 'seas-a-evening',
    type: 'other',
    nameAr: 'عشية أ تجريبية',
    nameEn: 'Sample A Evening',
    seasonKey: 'season_a',
    weekday: 2,
    start: '18:00',
    end: '20:00',
    sample: true,
  );
  const realOtherB = Liturgy(
    id: 'seas-b-real',
    type: 'other',
    nameAr: 'نهضة ب حقيقية',
    nameEn: 'Real B Revival',
    seasonKey: 'season_b',
    weekday: 1,
    start: '07:00',
    end: '09:00',
    sample: false,
  );
  const regSampleMon = Liturgy(
    id: 'reg-mon-sample',
    type: 'mass',
    nameAr: 'قداس الاثنين المعتاد',
    nameEn: 'Regular Monday Mass',
    weekday: 1,
    start: '07:00',
    end: '09:00',
    sample: true,
  );

  await _pumpPage(
    tester,
    liturgies: const [sampleMassA, sampleEveningA, realOtherB, regSampleMon],
    seasons: [seasonA, seasonB],
    now: now,
  );

  expect(find.byKey(const Key('regularScheduleContinuesHint')), findsOneWidget);
  expect(find.byKey(const Key('regularScheduleExceptedHint')), findsNothing);
  expect(find.byKey(const ValueKey('additiveSeasonNote-season-a')), findsOneWidget);
  expect(find.byKey(const ValueKey('additiveSeasonExceptionNote-season-a')), findsNothing);
  expect(find.byKey(const ValueKey('additiveSeasonNote-season-b')), findsOneWidget);
  expect(find.byKey(const ValueKey('additiveSeasonExceptionNote-season-b')), findsNothing);

  await _verifyThreeSeasonMergedExceptionNotes(
    tester,
    now: now,
    seasonA: seasonA,
    seasonB: seasonB,
    baseLiturgies: const [sampleMassA, sampleEveningA, realOtherB, regSampleMon],
  );
}

Future<void> _verifyThreeSeasonMergedExceptionNotes(
  WidgetTester tester, {
  required DateTime now,
  required Season seasonA,
  required Season seasonB,
  required List<Liturgy> baseLiturgies,
}) async {
  final seasonC = Season(
    id: 'season-c',
    key: 'season_c',
    nameAr: 'موسم ج',
    nameEn: 'Season C',
    startsAt: CairoTime.at(2027, 4, 12),
    endsAt: CairoTime.at(2027, 4, 18),
    replacesRegular: false,
    active: true,
  );
  const realMassC = Liturgy(
    id: 'seas-c-real',
    type: 'mass',
    nameAr: 'قداس ج حقيقي',
    nameEn: 'Real C Mass',
    seasonKey: 'season_c',
    weekday: 3,
    start: '07:00',
    end: '09:00',
    sample: false,
  );
  const regWedMass = Liturgy(
    id: 'reg-wed-mass',
    type: 'mass',
    nameAr: 'قداس الأربعاء المعتاد',
    nameEn: 'Regular Wednesday Mass',
    weekday: 3,
    start: '07:00',
    end: '09:00',
    sample: false,
  );

  await _pumpPage(
    tester,
    liturgies: [...baseLiturgies, realMassC, regWedMass],
    seasons: [seasonA, seasonB, seasonC],
    now: now,
  );

  expect(find.byKey(const Key('regularScheduleExceptedHint')), findsOneWidget);
  expect(find.byKey(const Key('regularScheduleContinuesHint')), findsNothing);
  expect(find.byKey(const ValueKey('additiveSeasonNote-season-a')), findsOneWidget);
  expect(find.byKey(const ValueKey('additiveSeasonExceptionNote-season-a')), findsNothing);
  expect(find.byKey(const ValueKey('additiveSeasonNote-season-b')), findsOneWidget);
  expect(find.byKey(const ValueKey('additiveSeasonExceptionNote-season-b')), findsNothing);
  expect(find.byKey(const ValueKey('additiveSeasonExceptionNote-season-c')), findsOneWidget);
  expect(find.byKey(const ValueKey('additiveSeasonNote-season-c')), findsNothing);
}

Future<void> _testAdditiveReplacesDayBroadEnglishNotices(WidgetTester tester) async {
  final now = CairoTime.at(2027, 4, 12, 10 * 60); // Monday
  final additiveSeason = Season(
    id: 'feast-add',
    key: 'feast_add',
    nameAr: 'عيد إضافي',
    nameEn: 'Additive Feast',
    startsAt: CairoTime.at(2027, 4, 12),
    endsAt: CairoTime.at(2027, 4, 18),
    replacesRegular: false,
    active: true,
  );
  const nonOverlappingReplacesDay = Liturgy(
    id: 'seas-feast-mon',
    type: 'mass',
    nameAr: 'قداس العيد',
    nameEn: 'Feast Mass',
    seasonKey: 'feast_add',
    weekday: 1,
    start: '12:00',
    end: '14:00',
    replacesDay: true,
  );
  const regMorningMon = Liturgy(
    id: 'reg-mon-07',
    type: 'mass',
    nameAr: 'قداس الاثنين',
    nameEn: 'Regular Monday Mass',
    weekday: 1,
    start: '07:00',
    end: '09:00',
  );

  await _pumpPage(
    tester,
    liturgies: const [nonOverlappingReplacesDay, regMorningMon],
    seasons: [additiveSeason],
    now: now,
  );

  final seasonNote = massSchedulePageStrings['seasonRunsAlongsideException']![1];
  final hintNote = massSchedulePageStrings['regularScheduleExceptedHint']![1];
  expect(find.text(seasonNote), findsOneWidget);
  expect(find.text(hintNote), findsOneWidget);
  expect(seasonNote, isNot(contains('overlapping')));
  expect(hintNote, isNot(contains('where a card notes')));

  // Monday viewing a Wednesday overlapping seasonal mass still triggers broad notice.
  const wedSeasonal = Liturgy(
    id: 'seas-wed-07',
    type: 'mass',
    nameAr: 'قداس الأربعاء الموسمي',
    nameEn: 'Seasonal Wednesday Mass',
    seasonKey: 'feast_add',
    weekday: 3,
    start: '07:00',
    end: '09:00',
  );
  const regWed = Liturgy(
    id: 'reg-wed-07',
    type: 'mass',
    nameAr: 'قداس الأربعاء المعتاد',
    nameEn: 'Regular Wednesday Mass',
    weekday: 3,
    start: '07:00',
    end: '09:00',
  );
  await _pumpPage(
    tester,
    liturgies: const [wedSeasonal, regWed],
    seasons: [additiveSeason],
    now: now,
  );
  expect(find.byKey(const Key('regularScheduleExceptedHint')), findsOneWidget);
  expect(find.text('Not held today'), findsNothing);
}

List<Liturgy> _manyLiturgies(int count, {String? seasonKey, int? fixedWeekday, bool sample = false}) => [
      for (var i = 0; i < count; i++)
        Liturgy(
          id: '${seasonKey ?? 'wk'}-$i',
          type: 'mass',
          nameAr: 'قداس $i',
          nameEn: 'Liturgy $i',
          seasonKey: seasonKey,
          weekday: fixedWeekday ?? ((i % 7) + 1),
          start: '${(6 + (i % 12)).toString().padLeft(2, '0')}:00',
          end: '${(8 + (i % 12)).toString().padLeft(2, '0')}:00',
          order: i,
          sample: sample,
        ),
    ];

Future<void> _testWeeklyVirtualizationAndDayParam(WidgetTester tester) async {
  final now = CairoTime.at(2027, 3, 14, 6 * 60); // Sunday
  await _pumpPage(tester, liturgies: _manyLiturgies(50), seasons: const [], now: now, width: 400, height: 1200);
  final defaultMounted = tester.widgetList(find.byType(LiturgyCard, skipOffstage: false)).length;
  expect(defaultMounted, allOf(greaterThan(0), lessThan(15)));

  await _pumpPage(
    tester,
    liturgies: _manyLiturgies(50, fixedWeekday: 7),
    seasons: const [],
    now: now,
    width: 400,
    height: 1200,
    page: const MassSchedulePage(initialDay: 'sunday'),
  );
  final dayMounted = tester.widgetList(find.byType(LiturgyCard, skipOffstage: false)).length;
  expect(dayMounted, allOf(greaterThan(0), lessThan(15)));

  await tester.scrollUntilVisible(
    find.byKey(const ValueKey('liturgy-wk-49')),
    600,
    scrollable: find.byType(Scrollable).first,
  );
  expect(find.byKey(const ValueKey('liturgy-wk-49')), findsOneWidget);
}

({List<Season> seasons, List<Liturgy> liturgies}) _seasonalNotHeldFixture({DateTime? lentEndsAt}) => (
      seasons: [
        Season(
          id: 'lent',
          key: 'lent',
          nameAr: 'الصوم الكبير',
          nameEn: 'Great Lent',
          startsAt: CairoTime.at(2027, 3, 1),
          endsAt: lentEndsAt ?? CairoTime.at(2027, 4, 20),
          replacesRegular: false,
        ),
        Season(
          id: 'feast',
          key: 'feast',
          nameAr: 'عيد البشارة',
          nameEn: 'Annunciation',
          startsAt: CairoTime.at(2027, 3, 15),
          endsAt: CairoTime.at(2027, 3, 16),
          replacesRegular: true,
        ),
      ],
      liturgies: [
        ..._manyLiturgies(50, seasonKey: 'lent', fixedWeekday: 1, sample: true),
        Liturgy(
          id: 'feast-mon',
          type: 'mass',
          nameAr: 'قداس البشارة',
          nameEn: 'Annunciation Mass',
          seasonKey: 'feast',
          date: DateTime.utc(2027, 3, 15, 6),
          start: '06:00',
          end: '08:00',
          sample: false,
        ),
      ],
    );

Future<void> _testSeasonalVirtualizationAndMemoizedNotHeldOn(WidgetTester tester) async {
  final now = CairoTime.at(2027, 3, 1, 6 * 60); // Monday
  final fixture = _seasonalNotHeldFixture();
  final seasonsCtrl = StreamController<List<Season>>.broadcast();
  addTearDown(seasonsCtrl.close);
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
    liturgiesProvider.overrideWithValue(AsyncData(fixture.liturgies)),
    seasonsProvider.overrideWith((_) => seasonsCtrl.stream),
    nowProvider.overrideWithValue(AsyncData(now)),
    settingsProvider.overrideWithValue(
      const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
    ),
    featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
    customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
  ]);
  addTearDown(container.dispose);
  tester.view.physicalSize = const Size(400, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  Widget buildApp(Locale locale) => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(body: MassSchedulePage(initialSeason: '1')),
        ),
      );

  await tester.pumpWidget(buildApp(const Locale('ar')));
  seasonsCtrl.add(fixture.seasons);
  await tester.pumpAndSettle();
  await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
  await tester.pumpAndSettle();
  final mounted = tester.widgetList(find.byType(LiturgyCard, skipOffstage: false)).length;
  final arNotHeld = tester.widget<Text>(
    find.descendant(of: find.byKey(const Key('notHeldOn')).first, matching: find.byType(Text)),
  ).data!;
  expect(
    [mounted, find.byKey(const ValueKey('scheduleDay-w-1')).evaluate().length, find.byKey(const Key('scheduleTodayBadge')).evaluate().length, arNotHeld],
    [allOf(greaterThan(0), lessThan(15)), 1, 1, 'لا يُقام \u206615\u2069 مارس'],
  );

  // Switching locale with unchanged scheduleIndex/now must not return stale Arabic notHeldOn text.
  await tester.pumpWidget(buildApp(const Locale('en')));
  await tester.pumpAndSettle();
  final enNotHeld = tester.widget<Text>(
    find.descendant(of: find.byKey(const Key('notHeldOn')).first, matching: find.byType(Text)),
  ).data!;
  expect(enNotHeld, 'Not held \u206615\u2069 Mar');

  // Shortening the season via seasonsProvider without remounting replaces scheduleIndex and clears cached exceptions.
  seasonsCtrl.add(_seasonalNotHeldFixture(lentEndsAt: CairoTime.at(2027, 3, 10)).seasons);
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('notHeldOn')), findsNothing);
}

Future<void> _testHighlightEagerMountsAndScrollsOffScreenCard(WidgetTester tester) async {
  final now = CairoTime.at(2027, 3, 1, 6 * 60);
  final lent = Season(
    id: 'lent',
    key: 'lent',
    nameAr: 'الصوم الكبير',
    nameEn: 'Great Lent',
    startsAt: CairoTime.at(2027, 3, 1),
    endsAt: CairoTime.at(2027, 4, 20),
    replacesRegular: false,
  );
  await _pumpPage(
    tester,
    liturgies: _manyLiturgies(50, seasonKey: 'lent', fixedWeekday: 1),
    seasons: [lent],
    now: now,
    width: 400,
    height: 800,
    page: const MassSchedulePage(initialSeason: '1', highlightId: 'lent-49'),
  );
  final target = find.byKey(const ValueKey('liturgy-lent-49'));
  expect(target, findsOneWidget);
  final rect = tester.getRect(target);
  expect(rect.top, allOf(greaterThanOrEqualTo(0), lessThan(800)));
  expect(find.byKey(const Key('scheduleModeToggle')), findsOneWidget);
}

Future<void> _testSeasonalUnrelatedFeatureFlagNoRebuild(WidgetTester tester) async {
  final now = CairoTime.at(2027, 3, 1, 6 * 60);
  final lent = Season(
    id: 'lent',
    key: 'lent',
    nameAr: 'الصوم الكبير',
    nameEn: 'Great Lent',
    startsAt: CairoTime.at(2027, 3, 1),
    endsAt: CairoTime.at(2027, 4, 20),
    replacesRegular: true,
  );
  final featuresCtrl = StreamController<FeatureSettings>.broadcast();
  addTearDown(featuresCtrl.close);
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        liturgiesProvider.overrideWithValue(AsyncData(_manyLiturgies(10, seasonKey: 'lent', fixedWeekday: 1))),
        seasonsProvider.overrideWithValue(AsyncData([lent])),
        nowProvider.overrideWithValue(AsyncData(now)),
        settingsProvider.overrideWithValue(
          const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
        ),
        featuresStreamProvider.overrideWithStream((_) => featuresCtrl.stream),
        customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
      ],
      child: const MaterialApp(
        locale: Locale('en'),
        supportedLocales: [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: MassSchedulePage(initialSeason: '1')),
      ),
    ),
  );
  featuresCtrl.add(FeatureSettings.defaults);
  await tester.pumpAndSettle();

  var rebuilds = 0;
  final prev = debugOnRebuildDirtyWidget;
  debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
    if (builtOnce && e.widget is MassSchedulePage) rebuilds++;
    prev?.call(e, builtOnce);
  };
  try {
    featuresCtrl.add(FeatureSettings.defaults.copyWith(bannerEnabled: !FeatureSettings.defaults.bannerEnabled));
    await tester.pumpAndSettle();
  } finally {
    debugOnRebuildDirtyWidget = prev;
  }
  expect(rebuilds, 0);
}

