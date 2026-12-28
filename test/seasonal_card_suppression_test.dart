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
import 'package:church_portal/ui/widgets/ics_download.dart' show debugOnIcsDownload;
import 'package:church_portal/ui/widgets/remind_me.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _church = ChurchSettings(
  nameAr: 'كنيسة مكسيموس ودوماديوس',
  nameEn: 'St. Maximus & St. Domadius Church',
  addressAr: 'أول عباس العقاد',
  addressEn: '1st Abbas El-Akkad',
);

final _mosesSeason = Season(
  id: 'moses-2027',
  key: 'revival_moses',
  nameAr: 'نهضة الأنبا موسى',
  nameEn: 'Anba Moussa Revival',
  startsAt: CairoTime.at(2027, 6, 20),
  endsAt: CairoTime.at(2027, 7, 5),
  replacesRegular: false,
);

final _apostlesSeason = Season(
  id: 'apostles-2027',
  key: 'apostles',
  nameAr: 'صوم الرسل',
  nameEn: "Apostles' Fast",
  startsAt: CairoTime.at(2027, 6, 15),
  endsAt: CairoTime.at(2027, 7, 12),
  replacesRegular: false,
);

final _lentSeason = Season(
  id: 'lent-2026',
  key: 'lent',
  nameAr: 'الصوم الكبير',
  nameEn: 'Great Lent',
  startsAt: CairoTime.at(2026, 3, 1),
  endsAt: CairoTime.at(2026, 4, 15),
  replacesRegular: true,
);

const _mosesWedSample = Liturgy(
  id: 'rev-moses-3',
  nameAr: 'نهضة الأربعاء',
  nameEn: 'Wednesday Revival',
  weekday: 3,
  start: '18:30',
  end: '21:00',
  type: 'other',
  seasonKey: 'revival_moses',
  sample: true,
);

final _apostlesWedDated = Liturgy(
  id: 'apostles-wed-real',
  nameAr: 'عشية الرسل',
  nameEn: 'Apostles Vespers',
  date: DateTime(2027, 6, 23),
  start: '18:30',
  end: '20:30',
  type: 'other',
  seasonKey: 'apostles',
);

const _lentWedUndated = Liturgy(
  id: 'lent-wed',
  nameAr: 'قداس أربعاء الصوم',
  nameEn: 'Lent Wednesday Liturgy',
  weekday: 3,
  start: '08:00',
  end: '10:00',
  type: 'mass',
  seasonKey: 'lent',
);

final _lentFeastDated = Liturgy(
  id: 'lent-annunciation',
  nameAr: 'قداس عيد البشارة',
  nameEn: 'Annunciation Feast Liturgy',
  date: DateTime(2026, 3, 25),
  start: '07:00',
  end: '09:30',
  type: 'mass',
  seasonKey: 'lent',
);

Future<void> _pumpSchedule(
  WidgetTester tester,
  DateTime now,
  List<Liturgy> liturgies,
  List<Season> seasons,
) async {
  tester.view.physicalSize = const Size(900, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        liturgiesProvider.overrideWithValue(AsyncData(liturgies)),
        seasonsProvider.overrideWithValue(AsyncData(seasons)),
        nowProvider.overrideWithValue(AsyncData(now)),
        settingsProvider.overrideWithValue(const AsyncData(_church)),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
        customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
      ],
      child: const MaterialApp(
        locale: Locale('en'),
        supportedLocales: [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Scaffold(body: MassSchedulePage()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<String> _exportCardIcs(WidgetTester tester, Finder card) async {
  final downloaded = <String>[];
  debugCalendarIsWeb = true;
  debugOnIcsDownload = (content, _) => downloaded.add(content);
  addTearDown(() {
    debugCalendarIsWeb = null;
    debugOnIcsDownload = null;
  });
  await tester.ensureVisible(card);
  await tester.pumpAndSettle();
  await tester.longPress(card);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('cardMenuAddToCalendar')));
  await tester.pumpAndSettle();
  return downloaded.single;
}

void _unitTests() {
  group('seasonalServiceHeldOn & nextLiturgyOccurrence', () {
    test('cross-season suppression respects visibleSeasonsFor(seasons, now: now)', () {
      final all = [_mosesWedSample, _apostlesWedDated];
      final seasons = [_mosesSeason, _apostlesSeason];
      final ctxVisible = SeasonalSuppressionContext(all: all, seasons: seasons, now: CairoTime.at(2027, 6, 22, 10 * 60));

      final unannouncedApostles = Season(
        id: 'apostles-unannounced',
        key: 'apostles',
        nameAr: 'صوم الرسل',
        nameEn: "Apostles' Fast",
        startsAt: CairoTime.at(2027, 6, 23),
        endsAt: CairoTime.at(2027, 7, 12),
        announceUpcoming: false,
        replacesRegular: false,
      );
      final ctxHidden = SeasonalSuppressionContext(
        all: all,
        seasons: [_mosesSeason, unannouncedApostles],
        now: CairoTime.at(2027, 6, 22, 10 * 60),
      );

      expect(
        {
          'suppressedWed': seasonalServiceHeldOn(_mosesWedSample, _mosesSeason, CairoTime.at(2027, 6, 23), context: ctxVisible),
          'nextWed': seasonalServiceHeldOn(_mosesWedSample, _mosesSeason, CairoTime.at(2027, 6, 30), context: ctxVisible),
          'unannouncedWed': seasonalServiceHeldOn(_mosesWedSample, _mosesSeason, CairoTime.at(2027, 6, 23), context: ctxHidden),
        },
        {'suppressedWed': false, 'nextWed': true, 'unannouncedWed': true},
      );
    });

    test('same-season dated feast override suppresses undated liturgy on feast day only', () {
      final all = [_lentWedUndated, _lentFeastDated];
      final seasons = [_lentSeason];
      final ctx = SeasonalSuppressionContext(all: all, seasons: seasons, now: CairoTime.at(2026, 3, 25, 6 * 60));

      expect(
        {
          'feastDay': seasonalServiceHeldOn(_lentWedUndated, _lentSeason, CairoTime.at(2026, 3, 25), context: ctx),
          'nextWeek': seasonalServiceHeldOn(_lentWedUndated, _lentSeason, CairoTime.at(2026, 4, 1), context: ctx),
        },
        {'feastDay': false, 'nextWeek': true},
      );
    });

    test('nextLiturgyOccurrence skips suppressed weeks and returns null when all remaining weeks are suppressed', () {
      final all = [_mosesWedSample, _apostlesWedDated];
      final seasons = [_mosesSeason, _apostlesSeason];
      final ctx = SeasonalSuppressionContext(all: all, seasons: seasons, now: CairoTime.at(2027, 6, 22, 10 * 60));
      bool held(DateTime d) => seasonalServiceHeldOn(_mosesWedSample, _mosesSeason, CairoTime.fromInstant(d), context: ctx);

      final skipped = nextLiturgyOccurrence(
        _mosesWedSample,
        CairoTime.at(2027, 6, 22, 10 * 60),
        heldOn: held,
        season: _mosesSeason,
      );

      final shortMoses = Season(
        id: 'moses-short',
        key: 'revival_moses',
        nameAr: 'نهضة قصيرة',
        nameEn: 'Short Revival',
        startsAt: CairoTime.at(2027, 6, 20),
        endsAt: CairoTime.at(2027, 6, 28),
        replacesRegular: false,
      );
      final shortCtx = SeasonalSuppressionContext(all: all, seasons: [shortMoses, _apostlesSeason], now: CairoTime.at(2027, 6, 22, 10 * 60));
      final noneLeft = nextLiturgyOccurrence(
        _mosesWedSample,
        CairoTime.at(2027, 6, 22, 10 * 60),
        heldOn: (d) => seasonalServiceHeldOn(_mosesWedSample, shortMoses, CairoTime.fromInstant(d), context: shortCtx),
        season: shortMoses,
      );

      expect(skipped, CairoTime.at(2027, 6, 30, 18 * 60 + 30));
      expect(noneLeft, isNull);
    });
  });
}

void _widgetTests() {
  group('MassSchedulePage seasonal card suppression wiring', () {
    testWidgets('cross-season suppression skips suppressed date in _weekly revival and _seasonal views', (tester) async {
      final all = [_mosesWedSample, _apostlesWedDated];
      final seasons = [_mosesSeason, _apostlesSeason];
      final wedMorning = CairoTime.at(2027, 6, 23, 10 * 60);

      await _pumpSchedule(tester, wedMorning, all, seasons);
      final weeklyCard = find.ancestor(of: find.text('Wednesday Revival'), matching: find.byType(LiturgyCard));
      final weeklyNotHeld = find.descendant(of: weeklyCard, matching: find.byKey(const Key('notHeldToday'))).evaluate().isNotEmpty;
      final weeklyRemind = tester.widget<RemindMeButton>(find.descendant(of: weeklyCard, matching: find.byType(RemindMeButton))).startsAt;
      final weeklyIcs = await _exportCardIcs(tester, weeklyCard);

      await tester.tap(find.byKey(const Key('scheduleModeSeasons')));
      await tester.pumpAndSettle();
      final seasonalCard = find.ancestor(of: find.text('Wednesday Revival'), matching: find.byType(LiturgyCard));
      final seasonalNotHeld = find.descendant(of: seasonalCard, matching: find.byKey(const Key('notHeldToday'))).evaluate().isNotEmpty;
      final seasonalRemind = tester.widget<RemindMeButton>(find.descendant(of: seasonalCard, matching: find.byType(RemindMeButton))).startsAt;
      final seasonalIcs = await _exportCardIcs(tester, seasonalCard);

      final expectedStart = CairoTime.at(2027, 6, 30, 18 * 60 + 30);
      expect(
        {
          'weeklyNotHeld': weeklyNotHeld,
          'weeklyRemind': weeklyRemind,
          'weeklyIcs': weeklyIcs.contains('DTSTART;TZID=Africa/Cairo:20270630T183000'),
          'seasonalNotHeld': seasonalNotHeld,
          'seasonalRemind': seasonalRemind,
          'seasonalIcs': seasonalIcs.contains('DTSTART;TZID=Africa/Cairo:20270630T183000'),
        },
        {
          'weeklyNotHeld': true,
          'weeklyRemind': expectedStart,
          'weeklyIcs': true,
          'seasonalNotHeld': true,
          'seasonalRemind': expectedStart,
          'seasonalIcs': true,
        },
      );
    });

    testWidgets('same-season dated feast override marks notHeldToday and advances RemindMe + Add to Calendar', (tester) async {
      final all = [_lentWedUndated, _lentFeastDated];
      final seasons = [_lentSeason];
      await _pumpSchedule(tester, CairoTime.at(2026, 3, 25, 6 * 60), all, seasons);

      final card = find.ancestor(of: find.text('Lent Wednesday Liturgy'), matching: find.byType(LiturgyCard));
      final hasNotHeld = find.descendant(of: card, matching: find.byKey(const Key('notHeldToday'))).evaluate().isNotEmpty;
      final remindStart = tester.widget<RemindMeButton>(find.descendant(of: card, matching: find.byType(RemindMeButton))).startsAt;
      final ics = await _exportCardIcs(tester, card);

      expect(
        {
          'notHeldToday': hasNotHeld,
          'remindStart': remindStart,
          'ics': ics.contains('DTSTART;TZID=Africa/Cairo:20260401T080000'),
        },
        {
          'notHeldToday': true,
          'remindStart': CairoTime.at(2026, 4, 1, 8 * 60),
          'ics': true,
        },
      );
    });

    testWidgets('suppressed final week omits RemindMeButton and cardMenuAddToCalendar while keeping Share', (tester) async {
      final shortMoses = Season(
        id: 'moses-short',
        key: 'revival_moses',
        nameAr: 'نهضة قصيرة',
        nameEn: 'Short Revival',
        startsAt: CairoTime.at(2027, 6, 14),
        endsAt: CairoTime.at(2027, 6, 28),
        replacesRegular: false,
      );
      await _pumpSchedule(tester, CairoTime.at(2027, 6, 22, 10 * 60), [_mosesWedSample, _apostlesWedDated], [shortMoses, _apostlesSeason]);

      final card = find.ancestor(of: find.text('Wednesday Revival'), matching: find.byType(LiturgyCard));
      final hasRemind = find.descendant(of: card, matching: find.byType(RemindMeButton)).evaluate().isNotEmpty;
      await tester.longPress(card);
      await tester.pumpAndSettle();

      expect(
        {
          'remind': hasRemind,
          'addToCal': find.byKey(const Key('cardMenuAddToCalendar')).evaluate().isNotEmpty,
          'share': find.byKey(const Key('cardMenuShare')).evaluate().isNotEmpty,
        },
        {'remind': false, 'addToCal': false, 'share': true},
      );
    });
  });
}

void main() {
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await RemindMeButton.preloadSheetForTest();
    await preloadEventCardMenuForTest();
  });
  _unitTests();
  _widgetTests();
}
