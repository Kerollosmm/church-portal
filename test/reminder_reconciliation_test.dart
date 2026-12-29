// Unit and widget tests for live Cairo-time reminder reconciliation and
// MyRemindersSection status badges (moved, superseded/changed, paused, expired).

import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/reminder_store.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/reminder_reconciliation.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/reminder_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'notifications_page_widget_test.dart'
    show FakeTestInstallEnv, FakeTestPushEnv;

class _TestRemindersNotifier extends UserRemindersNotifier {
  final List<Reminder> _initial;
  _TestRemindersNotifier(this._initial);

  @override
  List<Reminder> build() => _initial;
}

class _FixedLocaleNotifier extends LocaleNotifier {
  final Locale _initial;
  _FixedLocaleNotifier(this._initial);

  @override
  Locale build() => _initial;
}

List<Liturgy> _eveningSeasonLiturgies() => [
      const Liturgy(
        id: 'wed-mass',
        type: 'mass',
        nameAr: 'قداس الأربعاء',
        nameEn: 'Wednesday Mass',
        weekday: DateTime.wednesday,
        start: '07:00',
        end: '09:00',
      ),
      const Liturgy(
        id: 'wed-vespers',
        type: 'vespers',
        nameAr: 'عشية الأربعاء',
        nameEn: 'Wednesday Vespers',
        weekday: DateTime.wednesday,
        start: '19:00',
        end: '20:30',
      ),
      Liturgy(
        id: 'paramoun-eve',
        type: 'vespers',
        nameAr: 'عشية البرامون',
        nameEn: 'Paramoun Vespers',
        date: DateTime.utc(2027, 1, 6),
        start: '18:00',
        end: '19:30',
        seasonKey: 'nativity_eve',
      ),
    ];

Reminder _eveReminder(String eventKey, String ar, String en, int hour) => Reminder(
      eventKey: eventKey,
      occurrence: '2027-01-06',
      lead: 30,
      title: {'ar': ar, 'en': en},
      startsAt: CairoTime.at(2027, 1, 6, hour * 60).toUtc(),
      createdAt: DateTime.utc(2027, 1, 1),
    );

({DateTime now, Season season, List<Liturgy> liturgies, Reminder morning, Reminder evening})
    _eveningSeasonFixture() => (
          now: CairoTime.at(2027, 1, 5, 10 * 60),
          season: Season(
            id: 'eve-season',
            key: 'nativity_eve',
            nameAr: 'برامون',
            nameEn: 'Paramoun Eve',
            startsAt: CairoTime.at(2027, 1, 6, 18 * 60),
            endsAt: CairoTime.at(2027, 1, 7, 23 * 60),
            active: true,
            replacesRegular: true,
          ),
          liturgies: _eveningSeasonLiturgies(),
          morning: _eveReminder('lit-wed-mass', 'قداس الأربعاء', 'Wednesday Mass', 7),
          evening: _eveReminder('lit-wed-vespers', 'عشية الأربعاء', 'Wednesday Vespers', 19),
        );

class _HolyWeekFixture {
  final DateTime now = CairoTime.at(2026, 4, 18, 10 * 60);
  late final Season holyWeek = _buildHolyWeekSeason();
  late final List<Liturgy> liturgies = _buildLiturgies();
  late final List<Meeting> meetings = _buildMeetings();
  late final FeatureSettings features = _buildFeatures();
  late final List<Reminder> reminders = _buildReminders();

  Season _buildHolyWeekSeason() => Season(
        id: 'hw-2026',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: CairoTime.at(2026, 4, 19, 0),
        endsAt: CairoTime.at(2026, 4, 25, 23 * 60 + 59),
        active: true,
        replacesRegular: true,
      );

  List<Liturgy> _buildLiturgies() => [
        const Liturgy(
          id: 'sun-reg',
          type: 'mass',
          nameAr: 'قداس الأحد المعتاد',
          nameEn: 'Regular Sunday Mass',
          weekday: 7,
          start: '07:00',
          end: '09:30',
        ),
        Liturgy(
          id: 'pascha-mon',
          type: 'mass',
          nameAr: 'قداس الاثنين',
          nameEn: 'Monday Liturgy',
          date: DateTime.utc(2026, 4, 20),
          start: '08:30',
          end: '10:30',
          seasonKey: 'holy_week',
        ),
      ];

  List<Meeting> _buildMeetings() => const [
        Meeting(
          id: 'youth',
          stage: 'youth',
          nameAr: 'اجتماع الشباب',
          nameEn: 'Youth Meeting',
          weekday: 5, // Friday 24 Apr 2026 (inside Holy Week preset)
          start: '19:00',
          end: '21:00',
        ),
      ];

  FeatureSettings _buildFeatures() => FeatureSettings(
        seasonPreset: SeasonPreset(
          seasonId: 'hw-2026',
          seasonKey: 'holy_week',
          startsAt: CairoTime.at(2026, 4, 19, 0),
          endsAt: CairoTime.at(2026, 4, 25, 23 * 60 + 59),
          options: const [
            PresetOption.replaceRegular,
            PresetOption.hideMeetings,
          ],
          isStaged: true,
        ),
        dayEvents: [
          DayEvent.fromMap('ev-1', {
            'date': '2026-04-21',
            'start': '18:00',
            'end': '20:00',
            'titleAr': 'نهضة مسائية',
            'titleEn': 'Evening Revival',
            'visible': true,
          }),
        ],
      );

  List<Reminder> _buildReminders() => [
        // 0. Superseded by Holy Week
        Reminder(
          eventKey: EventKey.liturgy('sun-reg'),
          lead: 60,
          every: true,
          title: const {'ar': 'قداس الأحد المعتاد', 'en': 'Regular Sunday Mass'},
          startsAt: CairoTime.at(2026, 4, 19, 7 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 4, 1),
        ),
        // 1. Moved from 07:00 -> 08:30
        Reminder(
          eventKey: EventKey.liturgy('pascha-mon'),
          occurrence: '2026-04-20',
          lead: 30,
          title: const {'ar': 'قداس الاثنين', 'en': 'Monday Liturgy'},
          startsAt: CairoTime.at(2026, 4, 20, 7 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 4, 1),
        ),
        // 2. Paused meeting during Holy Week
        Reminder(
          eventKey: EventKey.meeting('youth'),
          lead: 60,
          every: true,
          title: const {'ar': 'اجتماع الشباب', 'en': 'Youth Meeting'},
          startsAt: CairoTime.at(2026, 4, 24, 19 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 4, 1),
        ),
        // 3. Moved day event (17:00 -> 18:00)
        Reminder(
          eventKey: EventKey.dayEvent('ev-1'),
          occurrence: '2026-04-21',
          lead: 15,
          title: const {'ar': 'نهضة مسائية', 'en': 'Evening Revival'},
          startsAt: CairoTime.at(2026, 4, 21, 17 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 4, 1),
        ),
        // 4. Expired one-off
        Reminder(
          eventKey: EventKey.liturgy('past-mass'),
          occurrence: '2026-04-10',
          lead: 15,
          title: const {'ar': 'قداس سابق', 'en': 'Past Mass'},
          startsAt: CairoTime.at(2026, 4, 10, 7 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 4, 1),
        ),
      ];

  LiveReminderReconciliation reconcile() => reconcileLiveReminders(
        reminders: reminders,
        now: now,
        liturgies: liturgies,
        seasons: [holyWeek],
        meetings: meetings,
        features: features,
      );

  /// Subset used by MyRemindersSection widget tests (one of each badge type).
  List<Reminder> get widgetReminders => [
        reminders[1], // moved
        reminders[0], // superseded/changed
        reminders[2], // paused
        reminders[4], // expired
      ];
}

Widget _wrapSection(Locale locale, _HolyWeekFixture fixture) {
  return ProviderScope(
    overrides: [
      installEnvProvider.overrideWithValue(FakeTestInstallEnv()),
      pushEnvProvider.overrideWithValue(FakeTestPushEnv(permission: 'granted')),
      localeProvider.overrideWith(() => _FixedLocaleNotifier(locale)),
      nowProvider.overrideWith((_) => Stream.value(fixture.now)),
      userRemindersProvider
          .overrideWith(() => _TestRemindersNotifier(fixture.widgetReminders)),
      liturgiesProvider.overrideWith((_) => Stream.value(fixture.liturgies)),
      seasonsProvider.overrideWith((_) => Stream.value([fixture.holyWeek])),
      meetingsProvider.overrideWith((_) => Stream.value(fixture.meetings)),
      featuresStreamProvider
          .overrideWithStream((_) => Stream.value(fixture.features)),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: const Scaffold(
        body: SingleChildScrollView(
          padding: EdgeInsets.all(16),
          child: MyRemindersSection(),
        ),
      ),
    ),
  );
}

const _sundayDstMass = Liturgy(
  id: 'sun-dst',
  type: 'mass',
  nameAr: 'قداس الأحد',
  nameEn: 'Sunday Mass',
  weekday: 7,
  start: '07:00',
  end: '09:30',
);

class _DstCase {
  final DateTime initialStart;
  final DateTime now;
  final DateTime expectedNext;

  const _DstCase({
    required this.initialStart,
    required this.now,
    required this.expectedNext,
  });
}

void _expectDstWallClockPreserved(_DstCase dst) {
  final reminder = Reminder(
    eventKey: EventKey.liturgy('sun-dst'),
    lead: 30,
    every: true,
    title: const {'ar': 'قداس الأحد', 'en': 'Sunday Mass'},
    startsAt: dst.initialStart.toUtc(),
    createdAt: DateTime.utc(2026, 4, 1),
  );

  final live = reconcileLiveReminders(
    reminders: [reminder],
    now: dst.now,
    liturgies: const [_sundayDstMass],
    seasons: const [],
    meetings: const [],
    features: FeatureSettings.defaults,
  );
  expect(live.reconciled.items.single.state, ReminderState.scheduled);

  final actual = CairoTime.fromInstant(reminder.nextStartsAt(dst.now));
  final expected = CairoTime.fromInstant(dst.expectedNext);
  expect(
    [actual.year, actual.month, actual.day, actual.hour, actual.minute],
    [expected.year, expected.month, expected.day, expected.hour, expected.minute],
  );
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('reconcileLiveReminders (pure Dart)', () {
    test(
      'matches UTC-stored reminder against Cairo TZDateTime without false moved state',
      () {
        // Sat 7 Nov 2026 10:00 Cairo; next Sunday is 8 Nov 2026 07:00 Cairo (05:00 UTC)
        final now = CairoTime.at(2026, 11, 7, 10 * 60);
        const sundayMass = Liturgy(
          id: 'sun-1',
          type: 'mass',
          nameAr: 'قداس الأحد',
          nameEn: 'Sunday Mass',
          weekday: 7,
          start: '07:00',
          end: '09:30',
        );
        final reminder = Reminder(
          eventKey: EventKey.liturgy('sun-1'),
          lead: 30,
          every: true,
          title: const {'ar': 'قداس الأحد', 'en': 'Sunday Mass'},
          startsAt: DateTime.utc(2026, 11, 8, 5, 0), // 07:00 Cairo in UTC
          createdAt: DateTime.utc(2026, 11, 1),
        );

        final live = reconcileLiveReminders(
          reminders: [reminder],
          now: now,
          liturgies: [sundayMass],
          seasons: const [],
          meetings: const [],
          features: FeatureSettings.defaults,
        );

        expect(live.reconciled.kept, hasLength(1));
        expect(live.reconciled.moved, isEmpty);
        expect(live.reconciled.changed, isEmpty);
        expect(live.reconciled.items.single.state, ReminderState.scheduled);
      },
    );

    test('detects Holy Week seasonal override and paused meeting', () {
      final fixture = _HolyWeekFixture();
      final live = fixture.reconcile();
      final byKey = {
        for (final item in live.reconciled.items) item.reminder.eventKey: item,
      };

      expect(byKey[EventKey.liturgy('sun-reg')]!.state, ReminderState.changed);
      expect(live.isSuperseded(fixture.reminders[0]), isTrue);
      expect(live.isPaused(fixture.reminders[0]), isFalse);

      expect(byKey[EventKey.meeting('youth')]!.state, ReminderState.changed);
      expect(live.isPaused(fixture.reminders[2]), isTrue);
    });

    test('detects moved liturgy, moved day event, and expired one-off', () {
      final fixture = _HolyWeekFixture();
      final live = fixture.reconcile();
      final byKey = {
        for (final item in live.reconciled.items) item.reminder.eventKey: item,
      };

      expect(byKey[EventKey.liturgy('pascha-mon')]!.state, ReminderState.moved);
      final movedStart = CairoTime.fromInstant(
        byKey[EventKey.liturgy('pascha-mon')]!.newStartsAt!,
      );
      expect([movedStart.hour, movedStart.minute], [8, 30]);

      expect(byKey[EventKey.dayEvent('ev-1')]!.state, ReminderState.moved);
      final movedDayStart = CairoTime.fromInstant(
        byKey[EventKey.dayEvent('ev-1')]!.newStartsAt!,
      );
      expect([movedDayStart.hour, movedDayStart.minute], [18, 0]);

      expect(
        byKey[EventKey.liturgy('past-mass')]!.state,
        ReminderState.expired,
      );
    });

    test('preserves Africa/Cairo wall-clock hour across Egypt DST spring-forward', () {
      // Egypt DST spring-forward in 2026: last Friday of April (2026-04-24 UTC+2 -> UTC+3)
      _expectDstWallClockPreserved(_DstCase(
        initialStart: CairoTime.at(2026, 4, 19, 7 * 60),
        now: CairoTime.at(2026, 4, 25, 10 * 60),
        expectedNext: CairoTime.at(2026, 4, 26, 7 * 60),
      ));
    });

    test('preserves Africa/Cairo wall-clock hour across Egypt DST fall-back', () {
      // Egypt DST fall-back in 2026: last Thursday of October (2026-10-29 UTC+3 -> UTC+2)
      _expectDstWallClockPreserved(_DstCase(
        initialStart: CairoTime.at(2026, 10, 25, 7 * 60),
        now: CairoTime.at(2026, 10, 31, 10 * 60),
        expectedNext: CairoTime.at(2026, 11, 1, 7 * 60),
      ));
    });

    test('marks past one-off meeting expired instead of moved to next week', () {
      // Fri 6 Nov 2026 19:00 reconciled on Sat 7 Nov 2026 10:00 Cairo;
      // the weekly Friday meeting is unchanged (next occurrence is 13 Nov).
      final now = CairoTime.at(2026, 11, 7, 10 * 60);
      const fridayMeeting = Meeting(
        id: 'youth',
        stage: 'youth',
        nameAr: 'اجتماع الشباب',
        nameEn: 'Youth Meeting',
        weekday: 5, // Friday
        start: '19:00',
        end: '21:00',
      );
      final pastOneOff = Reminder(
        eventKey: EventKey.meeting('youth'),
        occurrence: '2026-11-06',
        lead: 30,
        title: const {'ar': 'اجتماع الشباب', 'en': 'Youth Meeting'},
        startsAt: CairoTime.at(2026, 11, 6, 19 * 60).toUtc(),
        createdAt: DateTime.utc(2026, 11, 1),
      );

      final live = reconcileLiveReminders(
        reminders: [pastOneOff],
        now: now,
        liturgies: const [],
        seasons: const [],
        meetings: const [fridayMeeting],
        features: FeatureSettings.defaults,
      );

      expect(live.reconciled.items.single.state, ReminderState.expired);
      expect(live.reconciled.expired, [pastOneOff]);
      expect(live.reconciled.moved, isEmpty);
    });

    test('applies 60-day horizon guard before moved-meeting fallback', () {
      final now = CairoTime.at(2026, 11, 7, 10 * 60);
      // Meeting moved to Saturday, but reminder is a one-off 75 days out.
      const saturdayMeeting = Meeting(
        id: 'youth',
        stage: 'youth',
        nameAr: 'اجتماع الشباب',
        nameEn: 'Youth Meeting',
        weekday: 6, // Saturday
        start: '19:00',
        end: '21:00',
      );
      final farOneOff = Reminder(
        eventKey: EventKey.meeting('youth'),
        occurrence: '2027-01-22',
        lead: 30,
        title: const {'ar': 'اجتماع الشباب', 'en': 'Youth Meeting'},
        startsAt: CairoTime.at(2027, 1, 22, 19 * 60).toUtc(),
        createdAt: DateTime.utc(2026, 11, 1),
      );
      final nearRecurring = Reminder(
        eventKey: EventKey.meeting('youth'),
        lead: 30,
        every: true,
        title: const {'ar': 'اجتماع الشباب', 'en': 'Youth Meeting'},
        startsAt: CairoTime.at(2026, 11, 13, 19 * 60).toUtc(),
        createdAt: DateTime.utc(2026, 11, 1),
      );

      final live = reconcileLiveReminders(
        reminders: [farOneOff, nearRecurring],
        now: now,
        liturgies: const [],
        seasons: const [],
        meetings: const [saturdayMeeting],
        features: FeatureSettings.defaults,
      );

      expect(live.reconciled.items[0].state, ReminderState.scheduled);
      expect(live.reconciled.items[1].state, ReminderState.moved);
    });

    test('distinguishes authoritative empty schedule from unloaded sources', () {
      final now = CairoTime.at(2026, 11, 7, 10 * 60);
      final litReminder = Reminder(
        eventKey: EventKey.liturgy('sun-1'),
        lead: 30,
        every: true,
        title: const {'ar': 'قداس الأحد', 'en': 'Sunday Mass'},
        startsAt: CairoTime.at(2026, 11, 8, 7 * 60).toUtc(),
        createdAt: DateTime.utc(2026, 11, 1),
      );
      final meetingReminder = Reminder(
        eventKey: EventKey.meeting('youth'),
        lead: 30,
        every: true,
        title: const {'ar': 'اجتماع الشباب', 'en': 'Youth Meeting'},
        startsAt: CairoTime.at(2026, 11, 13, 19 * 60).toUtc(),
        createdAt: DateTime.utc(2026, 11, 1),
      );

      final whileLoading = reconcileLiveReminders(
        reminders: [litReminder, meetingReminder],
        now: now,
        liturgies: const [],
        seasons: const [],
        meetings: const [],
        features: FeatureSettings.defaults,
        liturgiesLoaded: false,
        meetingsLoaded: false,
      );
      expect(whileLoading.reconciled.kept, hasLength(2));
      expect(whileLoading.reconciled.changed, isEmpty);

      final afterLoadedEmpty = reconcileLiveReminders(
        reminders: [litReminder, meetingReminder],
        now: now,
        liturgies: const [],
        seasons: const [],
        meetings: const [],
        features: FeatureSettings.defaults,
        liturgiesLoaded: true,
        meetingsLoaded: true,
      );
      expect(afterLoadedEmpty.reconciled.changed, hasLength(2));
      expect(afterLoadedEmpty.isSuperseded(litReminder), isTrue);
    });
  });

  group('MyRemindersSection reconciled UI (RTL Arabic & LTR English)', () {
    testWidgets(
      'renders Arabic RTL badges, BiDi-isolated Western Cairo time, and >=48dp touch targets',
      (tester) async {
        tester.view.physicalSize = const Size(360, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(_wrapSection(const Locale('ar'), _HolyWeekFixture()));
        await tester.pumpAndSettle();

        // Distinct Arabic badges
        expect(find.text('تغيّر الموعد'), findsOneWidget);
        expect(find.text('استُبدل أو أُلغي'), findsOneWidget);
        expect(find.text('متوقف مؤقتًا'), findsOneWidget);
        expect(find.text('منتهٍ'), findsOneWidget);
        expect(find.text('مسح التذكيرات المنتهية'), findsOneWidget);

        // Updated Cairo time (08:30 ص) wrapped with LRI/PDI BiDi isolation and Western digits
        expect(find.textContaining('\u206608:30 ص\u2069'), findsOneWidget);

        // Verify >= 48x48dp touch targets on delete buttons and clear-expired action
        for (final elem in find.byType(IconButton).evaluate()) {
          final size = elem.size!;
          expect(size.width, greaterThanOrEqualTo(48));
          expect(size.height, greaterThanOrEqualTo(48));
        }
        final clearSize =
            tester.getSize(find.widgetWithText(TextButton, 'مسح التذكيرات المنتهية'));
        expect(clearSize.height, greaterThanOrEqualTo(48));

        // Tapping moved reminder opens sheet with reconciled startsAt (08:30 ص)
        await tester.tap(find.text('قداس الاثنين'));
        await tester.pumpAndSettle();
        expect(find.text('تذكير بموعد'), findsOneWidget);
        expect(find.textContaining('08:30 ص'), findsAtLeastNWidgets(1));
      },
    );

    testWidgets(
      'renders English LTR badges and updated Cairo time without overflow at 320px',
      (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(_wrapSection(const Locale('en'), _HolyWeekFixture()));
        await tester.pumpAndSettle();

        expect(find.text('Time changed'), findsOneWidget);
        expect(find.text('Superseded / changed'), findsOneWidget);
        expect(find.text('Paused'), findsOneWidget);
        expect(find.text('Expired'), findsOneWidget);
        expect(find.text('Clear expired reminders'), findsOneWidget);
        expect(find.textContaining('\u206608:30 AM\u2069'), findsOneWidget);
      },
    );

    testWidgets(
      'saving a moved one-off updates its occurrence date and replaces the old record',
      (tester) async {
        final now = CairoTime.at(2026, 11, 8, 10 * 60);
        final installEnv = FakeTestInstallEnv();
        final original = Reminder(
          eventKey: EventKey.liturgy('dated-1'),
          occurrence: '2026-11-09',
          lead: 30,
          title: const {'ar': 'قداس خاص', 'en': 'Special Mass'},
          startsAt: CairoTime.at(2026, 11, 9, 7 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 11, 1),
        );
        ReminderStore(env: installEnv).save([original]);

        final movedLiturgy = Liturgy(
          id: 'dated-1',
          type: 'mass',
          nameAr: 'قداس خاص',
          nameEn: 'Special Mass',
          date: DateTime.utc(2026, 11, 10),
          start: '08:30',
          end: '10:30',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              installEnvProvider.overrideWithValue(installEnv),
              pushEnvProvider.overrideWithValue(FakeTestPushEnv(permission: 'granted')),
              localeProvider.overrideWith(() => _FixedLocaleNotifier(const Locale('en'))),
              nowProvider.overrideWith((_) => Stream.value(now)),
              liturgiesProvider.overrideWith((_) => Stream.value([movedLiturgy])),
              seasonsProvider.overrideWith((_) => Stream.value(const <Season>[])),
              meetingsProvider.overrideWith((_) => Stream.value(const <Meeting>[])),
              featuresStreamProvider.overrideWithStream((_) => Stream.value(FeatureSettings.defaults)),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(const Locale('en')),
              home: const Scaffold(
                body: SingleChildScrollView(child: MyRemindersSection()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Time changed'), findsOneWidget);
        await tester.tap(find.text('Special Mass'));
        await tester.pumpAndSettle();

        final saveBtn = find.byKey(const Key('remindSaveWithoutAlertsBtn'));
        await tester.ensureVisible(saveBtn);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        final saved = ReminderStore(env: installEnv).load();
        expect(saved, hasLength(1));
        expect(saved.single.occurrence, '2026-11-10');
        final savedCairo = CairoTime.fromInstant(saved.single.startsAt);
        expect([savedCairo.year, savedCairo.month, savedCairo.day, savedCairo.hour, savedCairo.minute],
            [2026, 11, 10, 8, 30]);
      },
    );

    testWidgets(
      'clear-expired removes only reconciled expired items and preserves moved future reminders',
      (tester) async {
        // Now is Nov 9 10:00 Cairo: moved reminder's stored startsAt (Nov 9 07:00)
        // is already in the past, but its live liturgy moved to Nov 10 08:30.
        final now = CairoTime.at(2026, 11, 9, 10 * 60);
        final installEnv = FakeTestInstallEnv();
        final movedFuture = Reminder(
          eventKey: EventKey.liturgy('dated-1'),
          occurrence: '2026-11-09',
          lead: 30,
          title: const {'ar': 'قداس مؤجل', 'en': 'Moved Mass'},
          startsAt: CairoTime.at(2026, 11, 9, 7 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 11, 1),
        );
        final expiredOneOff = Reminder(
          eventKey: EventKey.liturgy('past-1'),
          occurrence: '2026-11-05',
          lead: 30,
          title: const {'ar': 'قداس منتهي', 'en': 'Expired Mass'},
          startsAt: CairoTime.at(2026, 11, 5, 7 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 11, 1),
        );
        ReminderStore(env: installEnv).save([movedFuture, expiredOneOff]);

        final movedLiturgy = Liturgy(
          id: 'dated-1',
          type: 'mass',
          nameAr: 'قداس مؤجل',
          nameEn: 'Moved Mass',
          date: DateTime.utc(2026, 11, 10),
          start: '08:30',
          end: '10:30',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              installEnvProvider.overrideWithValue(installEnv),
              pushEnvProvider.overrideWithValue(FakeTestPushEnv(permission: 'granted')),
              localeProvider.overrideWith(() => _FixedLocaleNotifier(const Locale('en'))),
              nowProvider.overrideWith((_) => Stream.value(now)),
              liturgiesProvider.overrideWith((_) => Stream.value([movedLiturgy])),
              seasonsProvider.overrideWith((_) => Stream.value(const <Season>[])),
              meetingsProvider.overrideWith((_) => Stream.value(const <Meeting>[])),
              featuresStreamProvider.overrideWithStream((_) => Stream.value(FeatureSettings.defaults)),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(const Locale('en')),
              home: const Scaffold(
                body: SingleChildScrollView(child: MyRemindersSection()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Time changed'), findsOneWidget);
        expect(find.text('Expired'), findsOneWidget);

        await tester.tap(find.text('Clear expired reminders'));
        await tester.pumpAndSettle();

        final remaining = ReminderStore(env: installEnv).load();
        expect(remaining, hasLength(1));
        expect(remaining.single.eventKey, EventKey.liturgy('dated-1'));
        expect(find.text('Moved Mass'), findsOneWidget);
        expect(find.text('Expired Mass'), findsNothing);
      },
    );

    testWidgets(
      'MyRemindersSection preserves reminders while streams load and marks changed on empty loaded list',
      (tester) async {
        final now = CairoTime.at(2026, 11, 7, 10 * 60);
        final liturgiesCtrl = StreamController<List<Liturgy>>();
        addTearDown(liturgiesCtrl.close);
        final reminder = Reminder(
          eventKey: EventKey.liturgy('sun-1'),
          lead: 30,
          every: true,
          title: const {'ar': 'قداس الأحد', 'en': 'Sunday Mass'},
          startsAt: CairoTime.at(2026, 11, 8, 7 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 11, 1),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              installEnvProvider.overrideWithValue(FakeTestInstallEnv()),
              pushEnvProvider.overrideWithValue(FakeTestPushEnv(permission: 'granted')),
              localeProvider.overrideWith(() => _FixedLocaleNotifier(const Locale('en'))),
              nowProvider.overrideWith((_) => Stream.value(now)),
              userRemindersProvider.overrideWith(() => _TestRemindersNotifier([reminder])),
              liturgiesProvider.overrideWith((_) => liturgiesCtrl.stream),
              seasonsProvider.overrideWith((_) => Stream.value(const <Season>[])),
              meetingsProvider.overrideWith((_) => Stream.value(const <Meeting>[])),
              featuresStreamProvider.overrideWithStream((_) => Stream.value(FeatureSettings.defaults)),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              theme: buildTheme(const Locale('en')),
              home: const Scaffold(
                body: SingleChildScrollView(child: MyRemindersSection()),
              ),
            ),
          ),
        );
        await tester.pump();

        // While liturgiesProvider is still loading, reminder stays scheduled.
        expect(find.text('Superseded / changed'), findsNothing);

        // Once authoritative empty schedule loads, reminder is marked changed.
        liturgiesCtrl.add(const []);
        await tester.pumpAndSettle();
        expect(find.text('Superseded / changed'), findsOneWidget);
      },
    );

    test('preserves multi-day DayEvent occurrence day when occurrence has timezone offset (#6)', () {
      final now = CairoTime.at(2026, 11, 9, 10 * 60);
      final multiDay = DayEvent(
        id: 'revival-1',
        titleAr: 'نهضة',
        titleEn: 'Revival',
        date: DateTime.utc(2026, 11, 10),
        endDate: DateTime.utc(2026, 11, 12),
        start: '18:00',
        end: '20:00',
      );
      final features = FeatureSettings(dayEvents: [multiDay]);
      // Nov 12 in UTC-equivalent offset that parses with isUtc=true and time > 00:00Z,
      // previously failing !parsedOcc.isAfter(e.lastDay!) and resetting to Nov 10.
      final r = Reminder(
        eventKey: 'day-revival-1',
        occurrence: '2026-11-12T12:00:00Z',
        lead: 30,
        title: const {'ar': 'نهضة', 'en': 'Revival'},
        startsAt: CairoTime.at(2026, 11, 12, 18 * 60).toUtc(),
        createdAt: DateTime.utc(2026, 11, 1),
      );

      final res = reconcileLiveReminders(
        reminders: [r],
        now: now,
        liturgies: const [],
        seasons: const [],
        meetings: const [],
        features: features,
      );

      final item = res.reconciled.items.single;
      expect(item.state, ReminderState.scheduled);
      expect(item.newStartsAt, isNull);

      // Also verify when event start hour moves, it moves to Nov 12 19:00 instead of resetting to Nov 10.
      final shiftedFeatures = FeatureSettings(
        dayEvents: [
          DayEvent(
            id: 'revival-1',
            titleAr: 'نهضة',
            titleEn: 'Revival',
            date: DateTime.utc(2026, 11, 10),
            endDate: DateTime.utc(2026, 11, 12),
            start: '19:00',
            end: '21:00',
          ),
        ],
      );
      final movedRes = reconcileLiveReminders(
        reminders: [r],
        now: now,
        liturgies: const [],
        seasons: const [],
        meetings: const [],
        features: shiftedFeatures,
      );
      final movedCairo = CairoTime.fromInstant(movedRes.reconciled.items.single.newStartsAt!);
      expect([movedCairo.year, movedCairo.month, movedCairo.day, movedCairo.hour], [2026, 11, 12, 19]);
    });

    test('checks season active window against liturgy time instead of day midnight (#11)', () {
      final f = _eveningSeasonFixture();
      // Even before liturgies load (liturgiesLoaded: false), _seasonReplacesDay uses
      // cTarget (19:00 >= 18:00 -> superseded) rather than dayStart midnight (00:00).
      final coldRes = reconcileLiveReminders(
        reminders: [f.morning, f.evening],
        now: f.now,
        liturgies: const [],
        liturgiesLoaded: false,
        seasons: [f.season],
        meetings: const [],
        features: FeatureSettings.defaults,
      );
      expect(coldRes.isSuperseded(f.morning), isFalse);
      expect(coldRes.isSuperseded(f.evening), isTrue);

      // When liturgies are loaded with the evening seasonal service, 19:00 is superseded and 07:00 stays scheduled.
      final liveRes = reconcileLiveReminders(
        reminders: [f.morning, f.evening],
        now: f.now,
        liturgies: f.liturgies,
        seasons: [f.season],
        meetings: const [],
        features: FeatureSettings.defaults,
      );
      expect(liveRes.isSuperseded(f.morning), isFalse);
      expect(liveRes.isSuperseded(f.evening), isTrue);
    });

    testWidgets('MyRemindersSection passes raw featuresStreamProvider so active-now preset does not pause post-season reminder (#21)', (tester) async {
      final realNow = CairoTime.fromInstant(DateTime.now());
      final presetStart = realNow.subtract(const Duration(days: 1));
      final presetEnd = realNow.add(const Duration(days: 2));
      final afterSeason = CairoTime.fromInstant(presetEnd.add(const Duration(days: 7)));
      final afterFriday = afterSeason.add(Duration(days: (DateTime.friday - afterSeason.weekday + 7) % 7));
      final occurrenceIso = '${afterFriday.year.toString().padLeft(4, '0')}-${afterFriday.month.toString().padLeft(2, '0')}-${afterFriday.day.toString().padLeft(2, '0')}';

      final featuresCtrl = StreamController<FeatureSettings>();
      addTearDown(featuresCtrl.close);
      final youth = const Meeting(
        id: 'youth',
        stage: 'youth',
        nameAr: 'اجتماع الشباب',
        nameEn: 'Youth Meeting',
        weekday: DateTime.friday,
        start: '19:00',
        end: '21:00',
      );
      final reminder = Reminder(
        eventKey: 'meeting-youth',
        occurrence: occurrenceIso,
        lead: 30,
        title: const {'ar': 'اجتماع الشباب', 'en': 'Youth Meeting'},
        startsAt: CairoTime.at(afterFriday.year, afterFriday.month, afterFriday.day, 19 * 60).toUtc(),
        createdAt: realNow.subtract(const Duration(days: 2)).toUtc(),
      );
      featuresCtrl.add(
        FeatureSettings(
          seasonPreset: SeasonPreset(
            seasonId: 'hw',
            seasonKey: 'holy_week',
            startsAt: presetStart,
            endsAt: presetEnd,
            options: const [PresetOption.hideMeetings],
            isStaged: true,
          ),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            installEnvProvider.overrideWithValue(FakeTestInstallEnv()),
            pushEnvProvider.overrideWithValue(FakeTestPushEnv(permission: 'granted')),
            localeProvider.overrideWith(() => _FixedLocaleNotifier(const Locale('en'))),
            nowProvider.overrideWith((_) => Stream.value(realNow)),
            userRemindersProvider.overrideWith(() => _TestRemindersNotifier([reminder])),
            liturgiesProvider.overrideWith((_) => Stream.value(const <Liturgy>[])),
            seasonsProvider.overrideWith((_) => Stream.value(const <Season>[])),
            meetingsProvider.overrideWith((_) => Stream.value([youth])),
            featuresStreamProvider.overrideWithStream((_) => featuresCtrl.stream),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            home: const Scaffold(
              body: SingleChildScrollView(child: MyRemindersSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // The reminder is after presetEnd, so raw features.effectiveAt(targetStartsAt)
      // must NOT mark it paused even though the staged preset is active right now.
      expect(find.textContaining('Paused'), findsNothing);
    });
  });
}
