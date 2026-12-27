// Unit and widget tests for live Cairo-time reminder reconciliation and
// MyRemindersSection status badges (moved, superseded/changed, paused, expired).

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/core/theme.dart';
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

class _TestRemindersNotifier extends UserRemindersNotifier {
  final List<Reminder> _initial;
  _TestRemindersNotifier(this._initial);

  @override
  List<Reminder> build() => _initial;
}

class _NoopInstallEnv implements InstallEnv {
  final Map<String, Map<String, dynamic>> _storage = {};
  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};
  @override
  String get userAgent => 'Test';
  @override
  String get platform => 'Test';
  @override
  int get maxTouchPoints => 0;
  @override
  bool get isStandalone => false;
  @override
  bool get hasDeferredPrompt => false;
  @override
  bool get installedEventReceived => false;
  @override
  void clearInstalledSessionFlag() {}
  @override
  Future<bool> promptInstall() async => false;
  @override
  Map<String, dynamic>? readJson(String key) => _storage[key];
  @override
  void writeJson(String key, Map<String, dynamic> data) => _storage[key] = data;
  @override
  void remove(String key) => _storage.remove(key);
}

class _NoopPushEnv implements PushEnv {
  @override
  bool get isSupported => true;
  @override
  String get permission => 'granted';
  @override
  Future<String> requestPermission() async => 'granted';
  @override
  Future<String> refreshPermission() async => 'granted';
  @override
  Future<bool> openSystemSettings() async => true;
  @override
  Future<bool> showLocalNotification(String title, String body, {String? icon, String? link}) async => true;
  @override
  Future<String?> enableAndGetToken({required String vapidKey, required Map<String, dynamic> firebaseConfig}) async => 'tok';
  @override
  Future<String?> getWebToken({required String vapidKey, required Map<String, dynamic> firebaseConfig}) async => 'tok';
  @override
  Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig}) async => true;
  @override
  Future<bool> showSwTestNotification({String? title, String? body, String? link}) async => true;
  @override
  Future<List<WebInboxItem>> readInbox() async => const [];
  @override
  Future<bool> clearInbox() async => true;
  @override
  Future<bool> syncQuietHours({
    required bool enabled,
    required String start,
    required String end,
    bool remindersRespectQuietHours = false,
  }) async =>
      true;
  @override
  String? readStorage(String key) => null;
  @override
  void writeStorage(String key, String value) {}
  @override
  Stream<String> get deepLinks => const Stream.empty();
  @override
  Stream<WebInboxItem> get inboxEvents => const Stream.empty();
}

Widget _wrapSection({
  required Locale locale,
  required DateTime now,
  required List<Reminder> reminders,
  List<Liturgy> liturgies = const [],
  List<Season> seasons = const [],
  List<Meeting> meetings = const [],
  FeatureSettings features = FeatureSettings.defaults,
}) {
  return ProviderScope(
    overrides: [
      installEnvProvider.overrideWithValue(_NoopInstallEnv()),
      pushEnvProvider.overrideWithValue(_NoopPushEnv()),
      localeProvider.overrideWith(() => _FixedLocaleNotifier(locale)),
      nowProvider.overrideWith((_) => Stream.value(now)),
      userRemindersProvider.overrideWith(() => _TestRemindersNotifier(reminders)),
      liturgiesProvider.overrideWith((_) => Stream.value(liturgies)),
      seasonsProvider.overrideWith((_) => Stream.value(seasons)),
      meetingsProvider.overrideWith((_) => Stream.value(meetings)),
      featuresStreamProvider.overrideWith((_) => Stream.value(features)),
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

class _FixedLocaleNotifier extends LocaleNotifier {
  final Locale _initial;
  _FixedLocaleNotifier(this._initial);

  @override
  Locale build() => _initial;
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('reconcileLiveReminders (pure Dart)', () {
    test('matches UTC-stored reminder against Cairo TZDateTime without false moved state', () {
      // Sat 7 Nov 2026 10:00 Cairo; next Sunday is 8 Nov 2026 07:00 Cairo (05:00 UTC)
      final now = CairoTime.at(2026, 11, 7, 10 * 60);
      final sundayMass = const Liturgy(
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
    });

    test('detects moved liturgy, Holy Week seasonal override, paused meeting, moved day event, and expired one-off', () {
      // Sat 18 Apr 2026 10:00 Cairo (Holy Week starts Sun 19 Apr 2026)
      final now = CairoTime.at(2026, 4, 18, 10 * 60);

      final holyWeek = Season(
        id: 'hw-2026',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: CairoTime.at(2026, 4, 19, 0),
        endsAt: CairoTime.at(2026, 4, 25, 23 * 60 + 59),
        active: true,
        replacesRegular: true,
      );

      final regularSunday = const Liturgy(
        id: 'sun-reg',
        type: 'mass',
        nameAr: 'قداس الأحد المعتاد',
        nameEn: 'Regular Sunday Mass',
        weekday: 7,
        start: '07:00',
        end: '09:30',
      );

      // A dated liturgy on 20 Apr 2026 moved from 07:00 to 08:30 Cairo
      final movedPascha = Liturgy(
        id: 'pascha-mon',
        type: 'mass',
        nameAr: 'قداس الاثنين',
        nameEn: 'Monday Liturgy',
        date: DateTime.utc(2026, 4, 20),
        start: '08:30',
        end: '10:30',
        seasonKey: 'holy_week',
      );

      final youthMeeting = const Meeting(
        id: 'youth',
        stage: 'youth',
        nameAr: 'اجتماع الشباب',
        nameEn: 'Youth Meeting',
        weekday: 5, // Friday 24 Apr 2026 (inside Holy Week preset)
        start: '19:00',
        end: '21:00',
      );

      final preset = SeasonPreset(
        seasonId: 'hw-2026',
        seasonKey: 'holy_week',
        startsAt: CairoTime.at(2026, 4, 19, 0),
        endsAt: CairoTime.at(2026, 4, 25, 23 * 60 + 59),
        options: const [PresetOption.replaceRegular, PresetOption.hideMeetings],
        isStaged: true,
      );

      final dayEvent = DayEvent.fromMap('ev-1', {
        'date': '2026-04-21',
        'start': '18:00',
        'end': '20:00',
        'titleAr': 'نهضة مسائية',
        'titleEn': 'Evening Revival',
        'visible': true,
      });

      final features = FeatureSettings(
        seasonPreset: preset,
        dayEvents: [dayEvent],
      );

      final reminders = [
        // 1. Superseded by Holy Week
        Reminder(
          eventKey: EventKey.liturgy('sun-reg'),
          lead: 60,
          every: true,
          title: const {'ar': 'قداس الأحد المعتاد', 'en': 'Regular Sunday Mass'},
          startsAt: CairoTime.at(2026, 4, 19, 7 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 4, 1),
        ),
        // 2. Moved from 07:00 -> 08:30
        Reminder(
          eventKey: EventKey.liturgy('pascha-mon'),
          occurrence: '2026-04-20',
          lead: 30,
          title: const {'ar': 'قداس الاثنين', 'en': 'Monday Liturgy'},
          startsAt: CairoTime.at(2026, 4, 20, 7 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 4, 1),
        ),
        // 3. Paused meeting during Holy Week
        Reminder(
          eventKey: EventKey.meeting('youth'),
          lead: 60,
          every: true,
          title: const {'ar': 'اجتماع الشباب', 'en': 'Youth Meeting'},
          startsAt: CairoTime.at(2026, 4, 24, 19 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 4, 1),
        ),
        // 4. Moved day event (17:00 -> 18:00)
        Reminder(
          eventKey: EventKey.dayEvent('ev-1'),
          occurrence: '2026-04-21',
          lead: 15,
          title: const {'ar': 'نهضة مسائية', 'en': 'Evening Revival'},
          startsAt: CairoTime.at(2026, 4, 21, 17 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 4, 1),
        ),
        // 5. Expired one-off
        Reminder(
          eventKey: EventKey.liturgy('past-mass'),
          occurrence: '2026-04-10',
          lead: 15,
          title: const {'ar': 'قداس سابق', 'en': 'Past Mass'},
          startsAt: CairoTime.at(2026, 4, 10, 7 * 60).toUtc(),
          createdAt: DateTime.utc(2026, 4, 1),
        ),
      ];

      final live = reconcileLiveReminders(
        reminders: reminders,
        now: now,
        liturgies: [regularSunday, movedPascha],
        seasons: [holyWeek],
        meetings: [youthMeeting],
        features: features,
      );

      final byKey = {for (final item in live.reconciled.items) item.reminder.eventKey: item};

      expect(byKey[EventKey.liturgy('sun-reg')]!.state, ReminderState.changed);
      expect(live.isSuperseded(reminders[0]), isTrue);
      expect(live.isPaused(reminders[0]), isFalse);

      expect(byKey[EventKey.liturgy('pascha-mon')]!.state, ReminderState.moved);
      final movedStart = CairoTime.fromInstant(byKey[EventKey.liturgy('pascha-mon')]!.newStartsAt!);
      expect([movedStart.hour, movedStart.minute], [8, 30]);

      expect(byKey[EventKey.meeting('youth')]!.state, ReminderState.changed);
      expect(live.isPaused(reminders[2]), isTrue);

      expect(byKey[EventKey.dayEvent('ev-1')]!.state, ReminderState.moved);
      final movedDayStart = CairoTime.fromInstant(byKey[EventKey.dayEvent('ev-1')]!.newStartsAt!);
      expect([movedDayStart.hour, movedDayStart.minute], [18, 0]);

      expect(byKey[EventKey.liturgy('past-mass')]!.state, ReminderState.expired);
    });

    test('preserves Africa/Cairo wall-clock hour across Egypt DST spring-forward and fall-back transitions', () {
      // Egypt DST spring-forward in 2026: last Friday of April (2026-04-24 00:00 UTC+2 -> 01:00 UTC+3)
      // Reminder created before DST on Sun 19 Apr 2026 07:00 Cairo (UTC+2 = 05:00 UTC).
      // Now is Sat 25 Apr 2026 10:00 Cairo (UTC+3). Next occurrence is Sun 26 Apr 2026 07:00 Cairo (UTC+3 = 04:00 UTC).
      final sundayMass = const Liturgy(
        id: 'sun-dst',
        type: 'mass',
        nameAr: 'قداس الأحد',
        nameEn: 'Sunday Mass',
        weekday: 7,
        start: '07:00',
        end: '09:30',
      );
      final preDstStart = CairoTime.at(2026, 4, 19, 7 * 60);
      final postSpringNow = CairoTime.at(2026, 4, 25, 10 * 60);
      final springReminder = Reminder(
        eventKey: EventKey.liturgy('sun-dst'),
        lead: 30,
        every: true,
        title: const {'ar': 'قداس الأحد', 'en': 'Sunday Mass'},
        startsAt: preDstStart.toUtc(),
        createdAt: DateTime.utc(2026, 4, 1),
      );

      final springLive = reconcileLiveReminders(
        reminders: [springReminder],
        now: postSpringNow,
        liturgies: [sundayMass],
        seasons: const [],
        meetings: const [],
        features: FeatureSettings.defaults,
      );
      expect(springLive.reconciled.items.single.state, ReminderState.scheduled);
      final springNext = CairoTime.fromInstant(springReminder.nextStartsAt(postSpringNow));
      expect([springNext.year, springNext.month, springNext.day, springNext.hour, springNext.minute],
          [2026, 4, 26, 7, 0]);

      // Egypt DST fall-back in 2026: last Thursday of October (2026-10-29 24:00 UTC+3 -> UTC+2)
      // Reminder created in summer on Sun 25 Oct 2026 07:00 Cairo (UTC+3 = 04:00 UTC).
      // Now is Sat 31 Oct 2026 10:00 Cairo (UTC+2). Next occurrence is Sun 1 Nov 2026 07:00 Cairo (UTC+2 = 05:00 UTC).
      final preFallStart = CairoTime.at(2026, 10, 25, 7 * 60);
      final postFallNow = CairoTime.at(2026, 10, 31, 10 * 60);
      final fallReminder = Reminder(
        eventKey: EventKey.liturgy('sun-dst'),
        lead: 30,
        every: true,
        title: const {'ar': 'قداس الأحد', 'en': 'Sunday Mass'},
        startsAt: preFallStart.toUtc(),
        createdAt: DateTime.utc(2026, 10, 1),
      );

      final fallLive = reconcileLiveReminders(
        reminders: [fallReminder],
        now: postFallNow,
        liturgies: [sundayMass],
        seasons: const [],
        meetings: const [],
        features: FeatureSettings.defaults,
      );
      expect(fallLive.reconciled.items.single.state, ReminderState.scheduled);
      final fallNext = CairoTime.fromInstant(fallReminder.nextStartsAt(postFallNow));
      expect([fallNext.year, fallNext.month, fallNext.day, fallNext.hour, fallNext.minute],
          [2026, 11, 1, 7, 0]);
    });
  });

  group('MyRemindersSection reconciled UI (RTL Arabic & LTR English)', () {
    final now = CairoTime.at(2026, 4, 18, 10 * 60);
    final holyWeek = Season(
      id: 'hw-2026',
      key: 'holy_week',
      nameAr: 'أسبوع الآلام',
      nameEn: 'Holy Week',
      startsAt: CairoTime.at(2026, 4, 19, 0),
      endsAt: CairoTime.at(2026, 4, 25, 23 * 60 + 59),
      active: true,
      replacesRegular: true,
    );
    final liturgies = [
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
    final meetings = [
      const Meeting(
        id: 'youth',
        stage: 'youth',
        nameAr: 'اجتماع الشباب',
        nameEn: 'Youth Meeting',
        weekday: 5,
        start: '19:00',
        end: '21:00',
      ),
    ];
    final features = FeatureSettings(
      seasonPreset: SeasonPreset(
        seasonId: 'hw-2026',
        seasonKey: 'holy_week',
        startsAt: CairoTime.at(2026, 4, 19, 0),
        endsAt: CairoTime.at(2026, 4, 25, 23 * 60 + 59),
        options: const [PresetOption.replaceRegular, PresetOption.hideMeetings],
        isStaged: true,
      ),
    );
    final reminders = [
      Reminder(
        eventKey: EventKey.liturgy('pascha-mon'),
        occurrence: '2026-04-20',
        lead: 30,
        title: const {'ar': 'قداس الاثنين', 'en': 'Monday Liturgy'},
        startsAt: CairoTime.at(2026, 4, 20, 7 * 60).toUtc(),
        createdAt: DateTime.utc(2026, 4, 1),
      ),
      Reminder(
        eventKey: EventKey.liturgy('sun-reg'),
        lead: 60,
        every: true,
        title: const {'ar': 'قداس الأحد المعتاد', 'en': 'Regular Sunday Mass'},
        startsAt: CairoTime.at(2026, 4, 19, 7 * 60).toUtc(),
        createdAt: DateTime.utc(2026, 4, 1),
      ),
      Reminder(
        eventKey: EventKey.meeting('youth'),
        lead: 60,
        every: true,
        title: const {'ar': 'اجتماع الشباب', 'en': 'Youth Meeting'},
        startsAt: CairoTime.at(2026, 4, 24, 19 * 60).toUtc(),
        createdAt: DateTime.utc(2026, 4, 1),
      ),
      Reminder(
        eventKey: EventKey.liturgy('past-mass'),
        occurrence: '2026-04-10',
        lead: 15,
        title: const {'ar': 'قداس سابق', 'en': 'Past Mass'},
        startsAt: CairoTime.at(2026, 4, 10, 7 * 60).toUtc(),
        createdAt: DateTime.utc(2026, 4, 1),
      ),
    ];

    testWidgets('renders Arabic RTL badges, BiDi-isolated Western Cairo time, and >=48dp touch targets', (tester) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrapSection(
        locale: const Locale('ar'),
        now: now,
        reminders: reminders,
        liturgies: liturgies,
        seasons: [holyWeek],
        meetings: meetings,
        features: features,
      ));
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
      final clearSize = tester.getSize(find.widgetWithText(TextButton, 'مسح التذكيرات المنتهية'));
      expect(clearSize.height, greaterThanOrEqualTo(48));

      // Tapping moved reminder opens sheet with reconciled startsAt (08:30 ص)
      await tester.tap(find.text('قداس الاثنين'));
      await tester.pumpAndSettle();
      expect(find.text('تذكير بموعد'), findsOneWidget);
      expect(find.textContaining('08:30 ص'), findsAtLeastNWidgets(1));
    });

    testWidgets('renders English LTR badges and updated Cairo time without overflow at 320px', (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(_wrapSection(
        locale: const Locale('en'),
        now: now,
        reminders: reminders,
        liturgies: liturgies,
        seasons: [holyWeek],
        meetings: meetings,
        features: features,
      ));
      await tester.pumpAndSettle();

      expect(find.text('Time changed'), findsOneWidget);
      expect(find.text('Superseded / changed'), findsOneWidget);
      expect(find.text('Paused'), findsOneWidget);
      expect(find.text('Expired'), findsOneWidget);
      expect(find.text('Clear expired reminders'), findsOneWidget);
      expect(find.textContaining('\u206608:30 AM\u2069'), findsOneWidget);
    });
  });
}
