import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/schedule.dart';
import 'package:church_portal/domain/schedule_snapshot.dart';
import 'package:church_portal/domain/season_mode_banner.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/remind_me.dart';
import 'package:church_portal/ui/widgets/today_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

tz.TZDateTime _cairo(int y, int m, int d, [int minutes = 0]) => CairoTime.at(y, m, d, minutes);

class _Repo extends SeedRepository {
  _Repo(super.seed, this._lits, this._seasons);
  final List<Liturgy> _lits;
  final List<Season> _seasons;
  @override
  Stream<List<Liturgy>> liturgies() => Stream.value(_lits);
  @override
  Stream<List<Season>> seasons() => Stream.value(_seasons);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  final rawSeed = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  final seed = SeedData(rawSeed);

  final holyWeek = Season(
    id: 'holy_week',
    key: 'holy_week',
    nameAr: 'أسبوع الآلام',
    nameEn: 'Holy Week',
    startsAt: _cairo(2027, 4, 25),
    endsAt: _cairo(2027, 5, 2), // half-open midnight -> inclusive 1 May
    active: true,
    replacesRegular: true,
  );
  final greatLent = Season(
    id: 'great_lent',
    key: 'great_lent',
    nameAr: 'الصوم الكبير',
    nameEn: 'Great Lent',
    startsAt: _cairo(2027, 2, 16),
    endsAt: _cairo(2027, 4, 19), // half-open midnight -> inclusive 18 Apr
    active: true,
    replacesRegular: false,
    replaceWeekdays: const [1, 2, 3, 4, 5],
  );
  final revival = Season(
    id: 'revival_moses',
    key: 'revival_moses',
    nameAr: 'نهضة الأنبا موسى',
    nameEn: 'St Moses Revival',
    startsAt: _cairo(2027, 6, 22, 18 * 60),
    endsAt: _cairo(2027, 7, 1, 23 * 60 + 59),
    active: true,
    replacesRegular: false,
  );

  group('classifySeasonMode & summaries', () {
    test('classifies fullPause, weekdayShift, and additive seasons with precedence', () {
      expect(classifySeasonMode(holyWeek), SeasonMode.fullPause);
      expect(classifySeasonMode(greatLent), SeasonMode.weekdayShift);
      expect(classifySeasonMode(revival), SeasonMode.additive);

      final feastDateShift = Season(
        id: 'feast',
        key: 'feast',
        nameAr: 'نهضة بالعيد',
        nameEn: 'Feast Revival',
        replacesRegular: false,
        replaceDates: const ['2027-07-01'],
      );
      expect(classifySeasonMode(feastDateShift), SeasonMode.weekdayShift);

      final allDays = Season(
        id: 'all_days',
        key: 'all_days',
        nameAr: 'كل الأيام',
        nameEn: 'All Days',
        replacesRegular: false,
        replaceWeekdays: const [1, 2, 3, 4, 5, 6, 7],
      );
      expect(classifySeasonMode(allDays), SeasonMode.fullPause);

      expect(classifyActiveSeasonsMode(const []), isNull);
      expect(classifyActiveSeasonsMode([revival, greatLent]), SeasonMode.weekdayShift);
      expect(classifyActiveSeasonsMode([revival, greatLent, holyWeek]), SeasonMode.fullPause);
    });

    test('produces distinct AR & EN card labels for each season mode', () {
      for (final (arabic, expected) in [
        (true, ['تتوقف القداسات المعتادة', 'الاثنين إلى الجمعة', 'بجانب القداسات المعتادة']),
        (false, ['Regular masses paused', 'Monday to Friday', 'Alongside regular masses']),
      ]) {
        final labels = [holyWeek, greatLent, revival]
            .map((s) => seasonModeCardLabel([s], arabic: arabic))
            .toList();
        expect(labels.toSet().length, 3);
        expect(labels, expected.map(contains).toList());
      }
    });

    test('produces AR & EN weekday-shift banner texts with date range and remaining days', () {
      final bannerAr = seasonModeBannerText([greatLent], arabic: true);
      expect(
        bannerAr,
        allOf(
          contains('16 فبراير – 18 أبريل'),
          contains('الاثنين إلى الجمعة'),
          contains('السبت والأحد'),
        ),
      );

      final bannerEn = seasonModeBannerText([greatLent], arabic: false);
      expect(
        bannerEn,
        allOf(
          contains('16 Feb – 18 Apr'),
          contains('Monday to Friday'),
          contains('Saturday and Sunday'),
        ),
      );
    });
  });

  group('seasonInclusiveEndDate & liturgyRecurUntil', () {
    test('derives inclusive end date from half-open endsAt in Cairo time', () {
      expect(seasonInclusiveEndDate(greatLent), DateTime(2027, 4, 18));
      expect(seasonInclusiveEndDate(revival), DateTime(2027, 7, 1));
      const openEnded = Season(id: 'open', key: 'open', nameAr: 'م', nameEn: 'O');
      expect(seasonInclusiveEndDate(openEnded), isNull);
    });

    test('inclusiveSeasonEndDate handles standard midnight, April DST spring-forward, and non-midnight end times', () {
      // Standard midnight (EET +02:00): 2026-04-12 00:00 Cairo -> 2026-04-11
      expect(inclusiveSeasonEndDate(_cairo(2026, 4, 12)), DateTime(2026, 4, 11));
      expect(inclusiveSeasonEndDate(_cairo(2026, 4, 12).toUtc()), DateTime(2026, 4, 11));

      // Egypt April DST spring-forward Friday (2026-04-24 01:00 EEST == 2026-04-23T22:00:00Z) -> 2026-04-23
      expect(inclusiveSeasonEndDate(_cairo(2026, 4, 24)), DateTime(2026, 4, 23));
      expect(inclusiveSeasonEndDate(DateTime.utc(2026, 4, 23, 22, 0)), DateTime(2026, 4, 23));

      // 01:01 EEST on spring-forward Friday (strictly after start of day) -> 2026-04-24
      expect(inclusiveSeasonEndDate(_cairo(2026, 4, 24, 61)), DateTime(2026, 4, 24));
      // Mid-day and 23:59 end times keep their same Cairo calendar day
      expect(inclusiveSeasonEndDate(_cairo(2026, 4, 24, 12 * 60)), DateTime(2026, 4, 24));
      expect(inclusiveSeasonEndDate(_cairo(2026, 4, 24, 23 * 60 + 59)), DateTime(2026, 4, 24));

      final dstSeason = Season(
        id: 'dst-end',
        key: 'great_lent',
        nameAr: 'الصوم الكبير',
        nameEn: 'Great Lent',
        startsAt: _cairo(2026, 4, 15),
        endsAt: DateTime.utc(2026, 4, 23, 22, 0), // 2026-04-24 01:00 EEST
        active: true,
      );
      expect(seasonInclusiveEndDate(dstSeason), DateTime(2026, 4, 23));
      expect(formatSeasonDateRange(dstSeason, arabic: false), '15 Apr – 23 Apr');
      expect(formatSeasonDateRange(dstSeason, arabic: true), '15 أبريل – 23 أبريل');
      const lentMass = Liturgy(
        id: 'dst-mass',
        type: 'mass',
        nameAr: 'قداس',
        nameEn: 'Mass',
        weekday: 1,
        start: '08:00',
        end: '10:00',
        seasonKey: 'great_lent',
      );
      expect(liturgyRecurUntil(lentMass, season: dstSeason), DateTime(2026, 4, 23));
    });

    test('inherits parent season inclusive end date for undated seasonal liturgies', () {
      const lentMass = Liturgy(
        id: 'lent-mon',
        type: 'mass',
        nameAr: 'قداس الصوم',
        nameEn: 'Lent Mass',
        weekday: 1,
        start: '13:00',
        end: '15:00',
        seasonKey: 'great_lent',
      );
      expect(
        liturgyRecurUntil(lentMass, seasons: [greatLent], now: _cairo(2027, 3, 1, 10 * 60)),
        DateTime(2027, 4, 18),
      );
      expect(liturgyRecurUntil(lentMass, season: greatLent), DateTime(2027, 4, 18));
    });

    test('returns null for dated seasonal liturgies and preserves validUntil for regular masses', () {
      final datedSeasonal = Liturgy(
        id: 'lent-dated',
        type: 'mass',
        nameAr: 'قداس مؤرخ',
        nameEn: 'Dated Seasonal',
        date: DateTime(2027, 3, 1),
        start: '08:00',
        end: '10:00',
        seasonKey: 'great_lent',
      );
      final regValidUntil = DateTime(2027, 6, 30);
      final regMass = Liturgy(
        id: 'reg-sun',
        type: 'mass',
        nameAr: 'قداس الأحد',
        nameEn: 'Sunday Mass',
        weekday: 7,
        start: '08:00',
        end: '10:00',
        validUntil: regValidUntil,
      );
      final now = _cairo(2027, 3, 1, 10 * 60);
      expect(liturgyRecurUntil(datedSeasonal, seasons: [greatLent], now: now), isNull);
      expect(liturgyRecurUntil(regMass, seasons: [greatLent], now: now), regValidUntil);
    });
  });

  group('Imminent unannounced season lookahead', () {
    final regWed = const Liturgy(
      id: 'reg-wed',
      type: 'mass',
      nameAr: 'قداس الأربعاء المعتاد',
      nameEn: 'Regular Wednesday Mass',
      weekday: 3,
      start: '07:00',
      end: '09:00',
    );
    final unannouncedToday = Season(
      id: 'rev-today',
      key: 'rev_today',
      nameAr: 'نهضة اليوم',
      nameEn: 'Today Revival',
      startsAt: _cairo(2027, 1, 6, 18 * 60),
      endsAt: _cairo(2027, 1, 8),
      active: true,
      replacesRegular: false,
      announceUpcoming: false,
    );
    final unannouncedTomorrow = Season(
      id: 'rev-tmrw',
      key: 'rev_tmrw',
      nameAr: 'صوم الغد',
      nameEn: 'Tomorrow Fast',
      startsAt: _cairo(2027, 1, 7),
      endsAt: _cairo(2027, 1, 9),
      active: true,
      replacesRegular: true,
      announceUpcoming: false,
    );
    final distantUnannounced = Season(
      id: 'rev-far',
      key: 'rev_far',
      nameAr: 'موسم بعيد',
      nameEn: 'Distant Season',
      startsAt: _cairo(2027, 1, 9), // 3 days ahead
      endsAt: _cairo(2027, 1, 12),
      active: true,
      replacesRegular: true,
      announceUpcoming: false,
    );
    final todayEve = Liturgy(
      id: 'rev-today-eve',
      type: 'other',
      nameAr: 'عشية النهضة',
      nameEn: 'Revival Eve',
      date: DateTime(2027, 1, 6),
      start: '18:30',
      end: '21:00',
      seasonKey: 'rev_today',
      program: const ProgramInfo(speakerAr: 'أبونا متى', speakerEn: 'Fr. Matthew'),
    );
    final tomorrowMass = Liturgy(
      id: 'tmrw-mass',
      type: 'mass',
      nameAr: 'قداس الغد الموسمي',
      nameEn: 'Tomorrow Seasonal Mass',
      date: DateTime(2027, 1, 7),
      start: '06:30',
      end: '08:30',
      seasonKey: 'rev_tmrw',
    );
    final distantMass = Liturgy(
      id: 'far-mass',
      type: 'mass',
      nameAr: 'قداس بعيد',
      nameEn: 'Distant Mass',
      date: DateTime(2027, 1, 9),
      start: '06:00',
      end: '08:00',
      seasonKey: 'rev_far',
    );

    test('computeNextMass & resolveDayScheduleSnapshot include today/tomorrow unannounced seasons and hide distant ones', () {
      final wedMorning = _cairo(2027, 1, 6, 10 * 60);
      final resToday = computeNextMass(liturgies: [regWed, todayEve], seasons: [unannouncedToday], now: wedMorning);
      expect(resToday.next?.liturgy.id, 'rev-today-eve');

      final snapToday = resolveDayScheduleSnapshot(
        ScheduleSource(liturgies: [regWed, todayEve], seasons: [unannouncedToday]),
        day: _cairo(2027, 1, 6),
        simInstant: wedMorning,
      );
      expect(snapToday.nextPresentation.result.next?.liturgy.id, 'rev-today-eve');

      final resTmrw = computeNextMass(liturgies: [regWed, tomorrowMass], seasons: [unannouncedTomorrow], now: wedMorning);
      expect(resTmrw.next?.liturgy.id, 'tmrw-mass');

      final snapTmrw = resolveDayScheduleSnapshot(
        ScheduleSource(liturgies: [regWed, tomorrowMass], seasons: [unannouncedTomorrow]),
        day: _cairo(2027, 1, 6),
        simInstant: wedMorning,
      );
      expect(snapTmrw.nextPresentation.result.next?.liturgy.id, 'tmrw-mass');

      final resFar = computeNextMass(liturgies: [distantMass], seasons: [distantUnannounced], now: wedMorning);
      expect(resFar.next, isNull);
    });

    test('programmeServiceAt surfaces same-day unannounced revival and hides tomorrow/distant ones', () {
      final wedMorning = _cairo(2027, 1, 6, 10 * 60);
      expect(programmeServiceAt(wedMorning, [todayEve], [unannouncedToday])?.liturgy.id, 'rev-today-eve');
      final tmrwProg = Liturgy(
        id: 'tmrw-prog',
        type: 'other',
        nameAr: 'برنامج الغد',
        nameEn: 'Tomorrow Program',
        date: DateTime(2027, 1, 7),
        start: '18:30',
        end: '21:00',
        seasonKey: 'rev_tmrw',
        program: const ProgramInfo(speakerAr: 'أبونا', speakerEn: 'Fr.'),
      );
      expect(programmeServiceAt(wedMorning, [tmrwProg], [unannouncedTomorrow]), isNull);
    });
  });

  group('Widget integration: NextMassCard, MassSchedulePage, TopEventCard', () {
    Widget wrap(Widget child, List<dynamic> overrides, {Locale locale = const Locale('ar')}) => ProviderScope(
          key: UniqueKey(),
          overrides: overrides.cast(),
          child: MaterialApp(
            theme: buildTheme(locale,
                palette: ThemePresets.palettes[ThemePresets.goldenHour]!.normalized(), key: ThemePresets.goldenHour),
            locale: locale,
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(body: child),
          ),
        );

    testWidgets('NextMassCard never flashes superseded regular mass during cold load of replacing season', (tester) async {
      final seasonsCtl = StreamController<List<Season>>.broadcast();
      addTearDown(seasonsCtl.close);
      final now = _cairo(2027, 4, 26, 6 * 60); // Monday in Holy Week
      const regMon = Liturgy(
        id: 'reg-mon',
        type: 'mass',
        nameAr: 'قداس الاثنين المعتاد',
        nameEn: 'Regular Monday Mass',
        weekday: 1,
        start: '07:00',
        end: '09:00',
      );
      const pascha = Liturgy(
        id: 'hw-mon',
        type: 'other',
        nameAr: 'بصخة الاثنين',
        nameEn: 'Monday Pascha',
        weekday: 1,
        start: '11:00',
        end: '13:00',
        seasonKey: 'holy_week',
      );

      await tester.pumpWidget(wrap(
        const SingleChildScrollView(child: NextMassCard()),
        [
          repositoryProvider.overrideWithValue(_Repo(seed, [regMon, pascha], [holyWeek])),
          liturgiesProvider.overrideWithValue(const AsyncData([regMon, pascha])),
          seasonsProvider.overrideWith((_) => seasonsCtl.stream),
          nowProvider.overrideWithValue(AsyncData(now)),
        ],
      ));
      await tester.pump();

      expect(find.byType(SkeletonBox), findsWidgets);
      expect(find.textContaining('قداس الاثنين المعتاد'), findsNothing);

      seasonsCtl.add([holyWeek]);
      await tester.pumpAndSettle();

      expect(find.textContaining('قداس الاثنين المعتاد'), findsNothing);
      expect(find.text('بصخة الاثنين'), findsOneWidget);
      expect(find.textContaining('تتوقف القداسات المعتادة'), findsOneWidget);
      final remind = tester.widget<RemindMeButton>(find.byType(RemindMeButton));
      expect(remind.recurUntil, DateTime(2027, 5, 1));
    });

    testWidgets('MassSchedulePage shows weekday-shift banner, weekly toggle, bounded calendar button, and special services across 320/390/1400 px',
        (tester) async {
      final now = _cairo(2027, 3, 1, 10 * 60); // Monday in Great Lent
      const lentMass = Liturgy(
        id: 'lent-1',
        type: 'mass',
        nameAr: 'قداس الصوم الكبير',
        nameEn: 'Great Lent Mass',
        weekday: 1,
        start: '13:00',
        end: '15:00',
        seasonKey: 'great_lent',
      );
      final annunciation = Liturgy(
        id: 'special-annun',
        type: 'mass',
        nameAr: 'قداس عيد البشارة',
        nameEn: 'Annunciation Feast Mass',
        date: DateTime(2027, 4, 7),
        start: '08:00',
        end: '10:30',
      );

      for (final (width, locale) in [
        (320.0, const Locale('ar')),
        (390.0, const Locale('ar')),
        (1400.0, const Locale('en')),
      ]) {
        tester.view.physicalSize = Size(width, 2200);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(wrap(
          const MassSchedulePage(),
          [
            repositoryProvider.overrideWithValue(_Repo(seed, [lentMass, annunciation], [greatLent])),
            nowProvider.overrideWithValue(AsyncData(now)),
          ],
          locale: locale,
        ));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('seasonModeBanner')), findsOneWidget);
        expect(find.byKey(const Key('seasonModeWeeklyLink')), findsOneWidget);

        final lentCard = find.ancestor(
          of: find.text(locale.languageCode == 'ar' ? lentMass.nameAr : lentMass.nameEn),
          matching: find.byType(LiturgyCard),
        );
        await tester.scrollUntilVisible(lentCard, 300, scrollable: find.byType(Scrollable).first);
        expect(find.byType(AddToCalendarButton), findsNothing);
        await tester.longPress(lentCard);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('cardMenuAddToCalendar')), findsOneWidget);
        expect(
          find.text(locale.languageCode == 'ar' ? 'أضف للتقويم (حتى 18 أبريل)' : 'Add to calendar (until 18 Apr)'),
          findsOneWidget,
        );
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        final specialFinder = find.text(locale.languageCode == 'ar' ? 'قداس عيد البشارة' : 'Annunciation Feast Mass');
        await tester.scrollUntilVisible(specialFinder, 300, scrollable: find.byType(Scrollable).first);
        expect(specialFinder, findsOneWidget);
        expect(tester.takeException(), isNull);
      }

      // Tapping the weekly schedule link switches off the seasonal toggle.
      final weeklyLink = find.byKey(const Key('seasonModeWeeklyLink'));
      await tester.scrollUntilVisible(weeklyLink, -300, scrollable: find.byType(Scrollable).first);
      await tester.tap(weeklyLink);
      await tester.pumpAndSettle();
      expect(
        tester.widget<SegmentedButton<bool>>(find.byKey(const Key('scheduleModeToggle'))).selected,
        const {false},
      );
    });

    Future<void> pumpEmptyHolyWeek(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(wrap(
        const MassSchedulePage(),
        [
          repositoryProvider.overrideWithValue(_Repo(seed, const [], [holyWeek])),
          nowProvider.overrideWithValue(AsyncData(_cairo(2027, 4, 26, 10 * 60))),
        ],
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('Active full-pause season with zero liturgies shows banner without weekly link', (tester) async {
      await pumpEmptyHolyWeek(tester);
      expect(find.byKey(const Key('seasonModeBanner')), findsOneWidget);
      expect(find.byKey(const Key('seasonModeWeeklyLink')), findsNothing); // full pause has no regular masses
      expect(find.byKey(const Key('seasonPendingWeeklyLink-holy_week')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Active replacing season with zero liturgies shows named pending notice instead of generic EmptyState',
        (tester) async {
      await pumpEmptyHolyWeek(tester);
      expect(find.byKey(const Key('seasonPendingNotice')), findsOneWidget);
      expect(find.text('أسبوع الآلام'), findsWidgets);
      expect(find.text('لا يوجد محتوى هنا حاليًا'), findsNothing);
      expect(find.byKey(const Key('seasonPendingWeeklyLink-holy_week')), findsNothing);
      expect(find.text(massSchedulePageStrings['seasonPendingFullPauseBody']![0]), findsOneWidget);
      expect(find.text(massSchedulePageStrings['seasonPendingBody']![0]), findsNothing);
      expect(find.byKey(const Key('seasonPendingContactLink-holy_week')), findsOneWidget);
    });

    testWidgets('TopEventCard passes parent season end date as recurUntil for undated seasonal programme service',
        (tester) async {
      final now = _cairo(2027, 6, 23, 12 * 60); // Wednesday during revival
      const revivalNight = Liturgy(
        id: 'rev-wed',
        type: 'other',
        nameAr: 'عشية النهضة',
        nameEn: 'Revival Eve',
        weekday: 3,
        start: '18:30',
        end: '21:00',
        seasonKey: 'revival_moses',
        program: ProgramInfo(speakerAr: 'أبونا بولس', speakerEn: 'Fr. Paul'),
      );

      await tester.pumpWidget(wrap(
        const TopEventCard(),
        [
          repositoryProvider.overrideWithValue(_Repo(seed, const [revivalNight], [revival])),
          featuresLiveProvider.overrideWithValue(true),
          featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
          nowProvider.overrideWithValue(AsyncData(now)),
        ],
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('topEventCard')), findsOneWidget);
      final remind = tester.widget<RemindMeButton>(find.byType(RemindMeButton));
      expect(remind.recurUntil, DateTime(2027, 7, 1));
    });
  });

  group('weekdayShift banner regressions (#1, #2)', () {
    test('does not emit empty remaining-days clause when combined shifted weekdays cover all 7 days (#1)', () {
      final monThu = Season(
        id: 'mon-thu',
        key: 'mon_thu_shift',
        nameAr: 'صوم ١',
        nameEn: 'Fast 1',
        startsAt: _cairo(2027, 3, 1),
        endsAt: _cairo(2027, 3, 14),
        active: true,
        replacesRegular: false,
        replaceWeekdays: const [1, 2, 3, 4],
      );
      final friSun = Season(
        id: 'fri-sun',
        key: 'fri_sun_shift',
        nameAr: 'صوم ٢',
        nameEn: 'Fast 2',
        startsAt: _cairo(2027, 3, 1),
        endsAt: _cairo(2027, 3, 14),
        active: true,
        replacesRegular: false,
        replaceWeekdays: const [5, 6, 7],
      );
      final ar = seasonModeBannerText([monThu, friSun], arabic: true);
      final en = seasonModeBannerText([monThu, friSun], arabic: false);
      expect(ar, isNot(contains('  ')));
      expect(en, isNot(contains('  ')));
      expect(ar, isNot(contains('وتستمر قداسات')));
      expect(en, isNot(contains('regular  masses continue')));
    });

    test('uses natural Arabic connector for 1 or 2 shifted weekdays (#1)', () {
      final oneDayShift = Season(
        id: 'one-day',
        key: 'one_day_shift',
        nameAr: 'صوم يوم',
        nameEn: 'One-Day Fast',
        startsAt: _cairo(2027, 3, 1),
        endsAt: _cairo(2027, 3, 10),
        active: true,
        replacesRegular: false,
        replaceWeekdays: const [DateTime.friday],
      );
      final twoDayShift = Season(
        id: 'two-days',
        key: 'two_day_shift',
        nameAr: 'صوم يومين',
        nameEn: 'Two-Day Fast',
        startsAt: _cairo(2027, 3, 1),
        endsAt: _cairo(2027, 3, 10),
        active: true,
        replacesRegular: false,
        replaceWeekdays: const [DateTime.monday, DateTime.tuesday],
      );
      final arOne = seasonModeBannerText([oneDayShift], arabic: true);
      final arTwo = seasonModeBannerText([twoDayShift], arabic: true);
      expect(arOne, isNot(contains('من الجمعة')));
      expect(arTwo, contains('في يومي الاثنين والثلاثاء'));
    });

    test('mentions selected feast dates when shifted weekdays coexist with replaceDates (#2)', () {
      final lentWithDates = Season(
        id: 'lent-dates',
        key: 'lent_dates',
        nameAr: 'الصوم الكبير',
        nameEn: 'Great Lent',
        startsAt: _cairo(2027, 3, 1),
        endsAt: _cairo(2027, 4, 18),
        active: true,
        replacesRegular: false,
        replaceWeekdays: const [1, 2, 3, 4, 5],
        replaceDates: const ['2027-04-07'],
      );
      final ar = seasonModeBannerText([lentWithDates], arabic: true);
      final en = seasonModeBannerText([lentWithDates], arabic: false);
      expect(ar, contains('أيام محددة'));
      expect(en.toLowerCase(), contains('selected'));
    });
  });

  group('compareSeasonStart', () {
    test('orders dated seasons chronologically and places null startsAt last', () {
      const undatedA = Season(id: 'undated-a', key: 'u', nameAr: 'أ', nameEn: 'A');
      const undatedB = Season(id: 'undated-b', key: 'u', nameAr: 'ب', nameEn: 'B');
      final list = [undatedA, revival, holyWeek, greatLent]..sort(compareSeasonStart);
      expect([for (final s in list) s.id], ['great_lent', 'holy_week', 'revival_moses', 'undated-a']);
      expect(compareSeasonStart(undatedA, undatedB), 0);
    });
  });
}
