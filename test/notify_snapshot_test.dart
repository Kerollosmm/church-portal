// Review fixes for PR B (ADR-058): what the background worker reads back must match the foreground.

import 'dart:convert';

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/data/local_notifications.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/notify_plan.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingLocalNotifier implements LocalNotifier {
  int schedulePlanCalls = 0;
  List<PlannedNotification> lastPlan = const [];

  @override
  Future<void> initialize({void Function(String? payload)? onSelectNotification}) async {}
  @override
  Future<bool> requestPermissions() async => true;
  @override
  Future<bool> areNotificationsEnabled() async => true;
  @override
  Future<bool> canScheduleExactAlarms() async => true;
  @override
  Future<void> schedulePlan(List<PlannedNotification> plan, {String? lang}) async {
    schedulePlanCalls++;
    lastPlan = List<PlannedNotification>.from(plan);
  }
  @override
  Future<void> applyPlanDiff(NotificationPlanDiff diff, {String? lang}) async {}
  @override
  Future<void> cancel(int id) async {}
  @override
  Future<void> cancelAll() async {}
  @override
  Future<void> showInstant(int id, String title, String body, {String? channelId, String? payload}) async {}
  @override
  Future<int> pendingCount() async => lastPlan.length;
  @override
  Future<String?> getLaunchPayload() async => null;
}

class _FixedRemindersNotifier extends UserRemindersNotifier {
  final List<Reminder> _initial;
  _FixedRemindersNotifier(this._initial);

  @override
  List<Reminder> build() => _initial;
}

class _FixedPushPrefsNotifier extends PushPrefsNotifier {
  final PushPrefs _initial;
  _FixedPushPrefsNotifier(this._initial);

  @override
  PushPrefs build() => _initial;
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
  });

  test('planner snapshot keeps the admin push offer and day events (FeatureSettings.toMap omits them)', () {
    final features = FeatureSettings.fromMap({
      'push': true,
      'pushTypes': ['verse_daily', 'reminders'],
      'reminderLeads': [15, 60],
      'reminderDefaultLead': 15,
      'seasonVerses': ['fast\u001fطوبى للجياع\u001fمت ٥: ٦\u001fBlessed are the hungry\u001fMatt 5:6'],
      'dayEvents': [
        'not-a-valid-event', // index 0 is skipped: the next event keeps id e1
        ['2026-11-20', '', '18:00', '21:00', 'نهضة', 'Revival', '', '', '', '', '', '', ''].join(DayEvent.sep),
      ],
    });
    expect(features.dayEvents.single.id, '5d16df6bbc');

    final back = FeatureSettings.fromMap(snapshotFeaturesMap(features));
    expect(back.pushSettings.enabled, isTrue);
    expect(back.pushSettings.offered, [NotifyType.verse_daily, NotifyType.reminders]);
    expect(back.pushSettings.reminderLeads, [15, 60]);
    expect(back.pushSettings.defaultLead, 15);
    final e = back.dayEvents.single;
    expect(e.id, '5d16df6bbc', reason: 'day- reminder keys use persistent hash ID for legacy rows');
    expect(e.start, '18:00');
    expect(e.titleAr, 'نهضة');
    expect(e.firstDay, features.dayEvents.single.firstDay);
    expect(back.seasonVerses.versesFor('fast').single.refEn, 'Matt 5:6');
  });

  test('Android install env keeps what it stores (no longer a no-op stub)', () {
    const env = PlatformInstallEnv();
    env.writeJson('church_portal_test_key', {'a': 1});
    expect(env.readJson('church_portal_test_key'), {'a': 1});
    env.remove('church_portal_test_key');
    expect(env.readJson('church_portal_test_key'), isNull);
  });

  test('plannedLiturgyDaysWindow returns exact 60 Cairo ISO dates [cNow .. cNow + 59 days]', () {
    final cNow = CairoTime.at(2026, 4, 20, 9 * 60);
    final days = plannedLiturgyDaysWindow(cNow);
    expect(days.length, equals(60));
    expect(days.contains('2026-04-20'), isTrue);
    expect(days.contains(isoDate(CairoTime.at(2026, 4, 20 + 59))), isTrue);
    expect(days.contains(isoDate(CairoTime.at(2026, 4, 20 + 60))), isFalse);
  });

  test('NotifyPlanner.replan preserves lit- reminders while liturgiesProvider is unloaded and suppresses them once loaded empty', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    final now = CairoTime.at(2026, 11, 8, 5 * 60); // Sunday
    final reminder = Reminder(
      eventKey: 'lit-sun',
      every: true,
      lead: 60,
      title: const {'ar': 'قداس الأحد', 'en': 'Sunday Mass'},
      startsAt: CairoTime.at(2026, 11, 8, 8 * 60),
      createdAt: now,
    );
    final pushPrefs = PushPrefs(
      types: const {NotifyType.reminders},
      quietHoursEnabled: false,
      updatedAt: now,
    );
    const features = FeatureSettings(
      pushSettings: PushSettings(enabled: true, offered: NotifyType.values),
    );

    // 1. Unloaded liturgiesProvider (AsyncLoading): preserves stored lit- reminder.
    final loadingNotifier = _RecordingLocalNotifier();
    final loadingContainer = ProviderContainer(
      overrides: [
        localNotifierProvider.overrideWithValue(loadingNotifier),
        topicSyncProvider.overrideWithValue((_, _) async => true),
        pushPrefsProvider.overrideWith(() => _FixedPushPrefsNotifier(pushPrefs)),
        featuresProvider.overrideWithValue(features),
        userRemindersProvider.overrideWith(() => _FixedRemindersNotifier([reminder])),
        dailyVersesProvider.overrideWith((ref) async => const <Verse>[]),
        liturgiesProvider.overrideWithValue(const AsyncLoading<List<Liturgy>>()),
        meetingsProvider.overrideWithValue(const AsyncData<List<Meeting>>([])),
        seasonsProvider.overrideWithValue(const AsyncData<List<Season>>([])),
      ],
    );
    addTearDown(loadingContainer.dispose);

    final loadingPlan = await loadingContainer.read(notifyPlannerProvider).replan(now: now, prefs: sp);
    expect(loadingPlan.where((n) => n.type == NotifyType.reminders).length, equals(4));

    // 2. Loaded liturgiesProvider (AsyncData([])): explicit 60-day coverage suppresses lit- reminder.
    final loadedNotifier = _RecordingLocalNotifier();
    final loadedContainer = ProviderContainer(
      overrides: [
        localNotifierProvider.overrideWithValue(loadedNotifier),
        topicSyncProvider.overrideWithValue((_, _) async => true),
        pushPrefsProvider.overrideWith(() => _FixedPushPrefsNotifier(pushPrefs)),
        featuresProvider.overrideWithValue(features),
        userRemindersProvider.overrideWith(() => _FixedRemindersNotifier([reminder])),
        dailyVersesProvider.overrideWith((ref) async => const <Verse>[]),
        liturgiesProvider.overrideWithValue(const AsyncData<List<Liturgy>>([])),
        meetingsProvider.overrideWithValue(const AsyncData<List<Meeting>>([])),
        seasonsProvider.overrideWithValue(const AsyncData<List<Season>>([])),
      ],
    );
    addTearDown(loadedContainer.dispose);

    final loadedPlan = await loadedContainer.read(notifyPlannerProvider).replan(now: now, prefs: sp);
    expect(loadedPlan.where((n) => n.type == NotifyType.reminders), isEmpty);
  });

  test('executeReplenishmentTask replans once after crossing an active season boundary and refreshes snapshot.savedAt', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();

    final savedAt = CairoTime.at(2026, 4, 10, 8 * 60); // Friday before Holy Week
    final seasonStart = CairoTime.at(2026, 4, 12, 0); // Palm Sunday 00:00
    final seasonEnd = CairoTime.at(2026, 4, 18, 23 * 60 + 59);
    final afterStart = CairoTime.at(2026, 4, 12, 5 * 60); // Sunday 05:00 (crossed startsAt)
    final laterSameDay = CairoTime.at(2026, 4, 12, 6 * 60); // Sunday 06:00 (no new boundary crossed)

    final holyWeek = Season(
      id: 'hw-2026',
      key: 'holy_week',
      nameAr: 'أسبوع الآلام',
      nameEn: 'Holy Week',
      startsAt: seasonStart,
      endsAt: seasonEnd,
      active: true,
      replacesRegular: true,
      announceUpcoming: false,
    );
    const regularSun = Liturgy(
      id: 'sun',
      type: 'mass',
      nameAr: 'قداس الأحد',
      nameEn: 'Sunday Mass',
      weekday: 7,
      start: '08:00',
      end: '10:00',
    );
    // Seasonal prayer on Monday so Holy Week is an effective replacing season while leaving day-0 Sunday empty.
    final paschaMon = Liturgy(
      id: 'pascha-mon',
      type: 'mass',
      nameAr: 'بصخة الاثنين',
      nameEn: 'Monday Pascha',
      date: DateTime.utc(2026, 4, 13),
      start: '17:00',
      end: '20:00',
      seasonKey: 'holy_week',
    );
    final reminder = Reminder(
      eventKey: 'lit-sun',
      every: true,
      lead: 60,
      title: const {'ar': 'قداس الأحد', 'en': 'Sunday Mass'},
      startsAt: CairoTime.at(2026, 4, 12, 8 * 60),
      createdAt: savedAt,
    );
    final pushPrefs = PushPrefs(
      types: const {NotifyType.verse_daily, NotifyType.reminders},
      quietHoursEnabled: false,
      updatedAt: savedAt,
    );
    const features = FeatureSettings(
      pushSettings: PushSettings(enabled: true, offered: NotifyType.values),
    );

    // Pre-populate a stale plan with full daily (9 days) and reminder (4 weeks, including 2026-04-12) horizons.
    final stalePlan = <PlannedNotification>[
      for (var d = 0; d < 9; d++)
        PlannedNotification(
          id: 100 + d,
          key: 'local:verse_daily:${isoDate(CairoTime.at(2026, 4, 12 + d))}:verse',
          type: NotifyType.verse_daily,
          scheduledAt: CairoTime.at(2026, 4, 12 + d, 7 * 60),
          titleAr: 'آية',
          titleEn: 'Verse',
          bodyAr: 'نص',
          bodyEn: 'Text',
          channelId: 'verse_daily',
        ),
      for (var w = 0; w < 4; w++)
        PlannedNotification(
          id: 200 + w,
          key: 'local:reminders:${isoDate(CairoTime.at(2026, 4, 12 + w * 7))}:lit-sun:60',
          type: NotifyType.reminders,
          scheduledAt: CairoTime.at(2026, 4, 12 + w * 7, 7 * 60),
          titleAr: 'تذكير',
          titleEn: 'Reminder',
          bodyAr: 'قداس الأحد',
          bodyEn: 'Sunday Mass',
          exact: true,
          channelId: 'reminders',
        ),
    ];
    await sp.setString(notifyPlanStorageKey, jsonEncode(stalePlan.map((n) => n.toJson()).toList()));
    await savePlannerSnapshot(
      prefs: sp,
      now: savedAt,
      pushPrefs: pushPrefs,
      features: features,
      reminders: [reminder],
      verseConfig: DailyVerseConfig.defaults,
      verses: const [Verse(textAr: 'الرب راعيّ', refAr: 'مزمور ٢٣: ١')],
      liturgies: [regularSun, paschaMon],
      meetings: const [],
      seasons: [holyWeek],
    );

    final notifier = _RecordingLocalNotifier();

    // First run after crossing startsAt -> replans once, removes 2026-04-12 reminder, updates snapshot.savedAt.
    await executeReplenishmentTask(now: afterStart, prefs: sp, notifier: notifier);
    expect(notifier.schedulePlanCalls, equals(1));
    final reminderDates = notifier.lastPlan
        .where((n) => n.type == NotifyType.reminders)
        .map((n) => isoDate(CairoTime.fromInstant(n.scheduledAt)))
        .toList();
    expect(reminderDates, isNot(contains('2026-04-12')));
    expect(reminderDates, contains('2026-04-19'));

    final refreshedSnapshot = await loadPlannerSnapshot(prefs: sp);
    expect(refreshedSnapshot, isNotNull);
    expect(refreshedSnapshot!.savedAt.isAtSameMomentAs(afterStart), isTrue);

    // Second run shortly after -> single-shot: no additional boundary crossed, skips rescheduling.
    await executeReplenishmentTask(now: laterSameDay, prefs: sp, notifier: notifier);
    expect(notifier.schedulePlanCalls, equals(1));
  });
}
