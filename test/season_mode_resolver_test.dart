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

tz.TZDateTime _cairo(int y, int m, int d, [int h = 0, int min = 0]) => CairoTime.at(y, m, d, h * 60 + min);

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
    startsAt: _cairo(2027, 4, 25, 0, 0),
    endsAt: _cairo(2027, 5, 2, 0, 0), // half-open midnight -> inclusive 1 May
    active: true,
    replacesRegular: true,
  );
  final greatLent = Season(
    id: 'great_lent',
    key: 'great_lent',
    nameAr: 'الصوم الكبير',
    nameEn: 'Great Lent',
    startsAt: _cairo(2027, 2, 16, 0, 0),
    endsAt: _cairo(2027, 4, 19, 0, 0), // half-open midnight -> inclusive 18 Apr
    active: true,
    replacesRegular: false,
    replaceWeekdays: const [1, 2, 3, 4, 5],
  );
  final revival = Season(
    id: 'revival_moses',
    key: 'revival_moses',
    nameAr: 'نهضة الأنبا موسى',
    nameEn: 'St Moses Revival',
    startsAt: _cairo(2027, 6, 22, 18, 0),
    endsAt: _cairo(2027, 7, 1, 23, 59),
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

    test('produces distinct AR & EN card labels and banner texts for each mode', () {
      final fullAr = seasonModeCardLabel([holyWeek], arabic: true);
      final shiftAr = seasonModeCardLabel([greatLent], arabic: true);
      final addAr = seasonModeCardLabel([revival], arabic: true);
      expect({fullAr, shiftAr, addAr}.length, 3);
      expect(fullAr, contains('تتوقف القداسات المعتادة'));
      expect(shiftAr, contains('الاثنين إلى الجمعة'));
      expect(addAr, contains('بجانب القداسات المعتادة'));

      final fullEn = seasonModeCardLabel([holyWeek], arabic: false);
      final shiftEn = seasonModeCardLabel([greatLent], arabic: false);
      final addEn = seasonModeCardLabel([revival], arabic: false);
      expect({fullEn, shiftEn, addEn}.length, 3);
      expect(fullEn, contains('Regular masses paused'));
      expect(shiftEn, contains('Monday to Friday'));
      expect(addEn, contains('Alongside regular masses'));

      final bannerAr = seasonModeBannerText([greatLent], arabic: true);
      expect(bannerAr, contains('١٦ فبراير – ١٨ أبريل'));
      expect(bannerAr, contains('الاثنين إلى الجمعة'));
      expect(bannerAr, contains('السبت والأحد'));

      final bannerEn = seasonModeBannerText([greatLent], arabic: false);
      expect(bannerEn, contains('16 Feb – 18 Apr'));
      expect(bannerEn, contains('Monday to Friday'));
      expect(bannerEn, contains('Saturday and Sunday'));
    });
  });

  group('seasonInclusiveEndDate & liturgyRecurUntil', () {
    test('derives inclusive end date from half-open endsAt in Cairo time', () {
      expect(seasonInclusiveEndDate(greatLent), DateTime(2027, 4, 18));
      expect(seasonInclusiveEndDate(revival), DateTime(2027, 7, 1));
      const openEnded = Season(id: 'open', key: 'open', nameAr: 'م', nameEn: 'O');
      expect(seasonInclusiveEndDate(openEnded), isNull);
    });

    test('computes season-bounded recurUntil for undated seasonal liturgies only', () {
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

      expect(liturgyRecurUntil(lentMass, seasons: [greatLent], now: _cairo(2027, 3, 1, 10)), DateTime(2027, 4, 18));
      expect(liturgyRecurUntil(lentMass, season: greatLent), DateTime(2027, 4, 18));
      expect(liturgyRecurUntil(datedSeasonal, seasons: [greatLent], now: _cairo(2027, 3, 1, 10)), isNull);
      expect(liturgyRecurUntil(regMass, seasons: [greatLent], now: _cairo(2027, 3, 1, 10)), regValidUntil);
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
      startsAt: _cairo(2027, 1, 6, 18, 0),
      endsAt: _cairo(2027, 1, 8, 0, 0),
      active: true,
      replacesRegular: false,
      announceUpcoming: false,
    );
    final unannouncedTomorrow = Season(
      id: 'rev-tmrw',
      key: 'rev_tmrw',
      nameAr: 'صوم الغد',
      nameEn: 'Tomorrow Fast',
      startsAt: _cairo(2027, 1, 7, 0, 0),
      endsAt: _cairo(2027, 1, 9, 0, 0),
      active: true,
      replacesRegular: true,
      announceUpcoming: false,
    );
    final distantUnannounced = Season(
      id: 'rev-far',
      key: 'rev_far',
      nameAr: 'موسم بعيد',
      nameEn: 'Distant Season',
      startsAt: _cairo(2027, 1, 9, 0, 0), // 3 days ahead
      endsAt: _cairo(2027, 1, 12, 0, 0),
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
      final wedMorning = _cairo(2027, 1, 6, 10, 0);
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
      final wedMorning = _cairo(2027, 1, 6, 10, 0);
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
      final now = _cairo(2027, 4, 26, 6, 0); // Monday in Holy Week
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
      final now = _cairo(2027, 3, 1, 10, 0); // Monday in Great Lent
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

        final calBtnFinder = find.byKey(const ValueKey('liturgyCalendar-lent-1'));
        await tester.scrollUntilVisible(calBtnFinder, 300, scrollable: find.byType(Scrollable).first);
        final calBtn = tester.widget<AddToCalendarButton>(calBtnFinder);
        expect(calBtn.recurUntil, DateTime(2027, 4, 18));
        expect(
          find.text(locale.languageCode == 'ar' ? 'أضف للتقويم (حتى ١٨ أبريل)' : 'Add to calendar (until 18 Apr)'),
          findsOneWidget,
        );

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

    testWidgets('Active replacing season with zero liturgies shows named pending notice instead of generic EmptyState',
        (tester) async {
      final now = _cairo(2027, 4, 26, 10, 0);
      tester.view.physicalSize = const Size(390, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(
        const MassSchedulePage(),
        [
          repositoryProvider.overrideWithValue(_Repo(seed, const [], [holyWeek])),
          nowProvider.overrideWithValue(AsyncData(now)),
        ],
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('seasonModeBanner')), findsOneWidget);
      expect(find.byKey(const Key('seasonModeWeeklyLink')), findsNothing); // full pause has no regular masses
      expect(find.byKey(const Key('seasonPendingNotice')), findsOneWidget);
      expect(find.text('أسبوع الآلام'), findsWidgets);
      expect(find.text('لا توجد بيانات حاليًا'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('TopEventCard passes parent season end date as recurUntil for undated seasonal programme service',
        (tester) async {
      final now = _cairo(2027, 6, 23, 12, 0); // Wednesday during revival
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
}
