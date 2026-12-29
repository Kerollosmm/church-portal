import 'dart:convert';

import 'package:church_portal/data/local_notifications.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/notify_plan.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailOnKeyPrefs implements SharedPreferences {
  final SharedPreferences _inner;
  final String failKey;

  Future<bool> Function(String key, String value)? onSetString;

  _FailOnKeyPrefs(this._inner, {required this.failKey, this.onSetString});

  @override
  Future<bool> setString(String key, String value) async {
    if (onSetString != null && key == failKey) {
      return onSetString!(key, value);
    }
    if (key == failKey) return false;
    return _inner.setString(key, value);
  }

  @override
  Object? get(String key) => _inner.get(key);
  @override
  String? getString(String key) => _inner.getString(key);
  @override
  Set<String> getKeys() => _inner.getKeys();
  @override
  bool containsKey(String key) => _inner.containsKey(key);
  @override
  Future<bool> remove(String key) => _inner.remove(key);
  @override
  Future<void> reload() => _inner.reload();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MutableRemindersNotifier extends UserRemindersNotifier {
  final List<Reminder> _initial;
  _MutableRemindersNotifier(this._initial);
  @override
  List<Reminder> build() => _initial;
  void setReminders(List<Reminder> next) => state = next;
}

class _MutablePushPrefsNotifier extends PushPrefsNotifier {
  final PushPrefs _initial;
  _MutablePushPrefsNotifier(this._initial);
  @override
  PushPrefs build() => _initial;
}

class _NoopLocalNotifier implements LocalNotifier {
  @override
  Future<bool> initialize({void Function(String? payload)? onSelectNotification}) async => true;
  @override
  Future<bool> areNotificationsEnabled() async => true;
  @override
  Future<bool> canScheduleExactAlarms() async => true;
  @override
  Future<bool> requestPermissions() async => true;
  @override
  Future<String?> getLaunchPayload() async => null;
  @override
  Future<void> schedulePlan(List<PlannedNotification> plan, {String? lang}) async {}
  @override
  Future<void> applyPlanDiff(NotificationPlanDiff diff, {String? lang}) async {}
  @override
  Future<int> pendingCount() async => 0;
  @override
  Future<void> showInstant(int id, String title, String body, {String? channelId, String? payload}) async {}
  @override
  Future<void> cancel(int id) async {}
  @override
  Future<void> cancelAll() async {}
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  test('executeReplenishmentTask rolls back plan key if snapshot write fails (#9)', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    SharedPreferences.setMockInitialValues({});
    final rawSp = await SharedPreferences.getInstance();
    final t0 = CairoTime.at(2026, 11, 1, 5 * 60);
    final tNow = CairoTime.at(2026, 11, 8, 9 * 60);
    final initialPlanJson = jsonEncode([
      {
        'id': 1,
        'key': 'local:reminders:2026-11-08:lit-sun:60',
        'type': 'reminders',
        'scheduledAt': t0.add(const Duration(days: 7, hours: 2)).toIso8601String(),
        'titleAr': 'تذكير',
        'titleEn': 'Reminder',
        'bodyAr': 'قديم',
        'bodyEn': 'Old',
        'exact': true,
        'channelId': 'reminders',
      },
    ]);
    await rawSp.setString(notifyPlanStorageKey, initialPlanJson);
    await savePlannerSnapshot(
      prefs: rawSp,
      now: t0,
      pushPrefs: PushPrefs(types: const {NotifyType.reminders}, updatedAt: t0),
      features: const FeatureSettings(),
      reminders: [
        Reminder(
          eventKey: 'lit-sun',
          every: true,
          lead: 60,
          title: const {'ar': 'قداس', 'en': 'Mass'},
          startsAt: CairoTime.at(2026, 11, 1, 8 * 60),
          createdAt: t0,
        ),
      ],
      verseConfig: DailyVerseConfig.defaults,
      verses: const [],
      liturgies: const [
        Liturgy(id: 'sun', type: 'mass', nameAr: 'قداس', nameEn: 'Mass', weekday: DateTime.sunday, start: '08:00', end: '10:00'),
      ],
      liturgiesLoaded: true,
      meetings: const [],
      seasons: const [],
    );

    final failingSnapshotPrefs = _FailOnKeyPrefs(rawSp, failKey: notifySnapshotStorageKey);
    final ok = await executeReplenishmentTask(
      now: tNow,
      prefs: failingSnapshotPrefs,
      notifier: _NoopLocalNotifier(),
    );

    expect(ok, isFalse);
    expect(rawSp.getString(notifyPlanStorageKey), equals(initialPlanJson));
  });

  test('executeReplenishmentTask rollback does not overwrite or remove newer commit saved concurrently', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    SharedPreferences.setMockInitialValues({});
    final rawSp = await SharedPreferences.getInstance();
    final t0 = CairoTime.at(2026, 11, 1, 5 * 60);
    final tNow = CairoTime.at(2026, 11, 8, 9 * 60);
    final tConcurrent = CairoTime.at(2026, 11, 8, 9 * 60 + 5);

    Future<void> seedInitial({required bool includePlan}) async {
      await rawSp.clear();
      if (includePlan) {
        await rawSp.setString(
          notifyPlanStorageKey,
          jsonEncode([
            {
              'id': 1,
              'key': 'local:reminders:2026-11-08:lit-sun:60',
              'type': 'reminders',
              'scheduledAt': t0.add(const Duration(days: 7, hours: 2)).toIso8601String(),
              'titleAr': 'تذكير',
              'titleEn': 'Reminder',
              'bodyAr': 'P0',
              'bodyEn': 'P0',
              'exact': true,
              'channelId': 'reminders',
            },
          ]),
        );
      }
      await savePlannerSnapshot(
        prefs: rawSp,
        now: t0,
        pushPrefs: PushPrefs(types: const {NotifyType.reminders}, updatedAt: t0),
        features: const FeatureSettings(),
        reminders: [
          Reminder(
            eventKey: 'lit-sun',
            every: true,
            lead: 60,
            title: const {'ar': 'قداس', 'en': 'Mass'},
            startsAt: CairoTime.at(2026, 11, 1, 8 * 60),
            createdAt: t0,
          ),
        ],
        verseConfig: DailyVerseConfig.defaults,
        verses: const [],
        liturgies: const [
          Liturgy(id: 'sun', type: 'mass', nameAr: 'قداس', nameEn: 'Mass', weekday: DateTime.sunday, start: '08:00', end: '10:00'),
        ],
        liturgiesLoaded: true,
        meetings: const [],
        seasons: const [],
      );
    }

    for (final hadPreviousPlan in const [true, false]) {
      await seedInitial(includePlan: hadPreviousPlan);
      final p2Json = jsonEncode([
        {
          'id': 99,
          'key': 'concurrent-p2',
          'type': 'reminders',
          'scheduledAt': tConcurrent.toIso8601String(),
          'titleAr': 'جديد',
          'titleEn': 'New P2',
          'bodyAr': 'P2',
          'bodyEn': 'P2',
          'exact': true,
          'channelId': 'reminders',
        },
      ]);

      final prefs = _FailOnKeyPrefs(
        rawSp,
        failKey: notifySnapshotStorageKey,
        onSetString: (_, _) async {
          // Concurrent foreground planner commits P2/S2 while worker awaits snapshot write.
          await rawSp.setString(notifyPlanStorageKey, p2Json);
          await savePlannerSnapshot(
            prefs: rawSp,
            now: tConcurrent,
            pushPrefs: PushPrefs(types: const {NotifyType.reminders}, updatedAt: tConcurrent),
            features: const FeatureSettings(),
            reminders: const [],
            verseConfig: DailyVerseConfig.defaults,
            verses: const [],
            liturgies: const [],
            liturgiesLoaded: true,
            meetings: const [],
            seasons: const [],
          );
          return false;
        },
      );

      final ok = await executeReplenishmentTask(
        now: tNow,
        prefs: prefs,
        notifier: _NoopLocalNotifier(),
      );

      expect(ok, isFalse);
      expect(
        rawSp.getString(notifyPlanStorageKey),
        equals(p2Json),
        reason: 'hadPreviousPlan=$hadPreviousPlan must keep P2 intact',
      );
    }
  });

  test('NotifyPlanner.replan retries both plan and snapshot writes after snapshot rollback and respects concurrent commits',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    SharedPreferences.setMockInitialValues({});
    final rawSp = await SharedPreferences.getInstance();
    final t0 = CairoTime.at(2026, 11, 8, 5 * 60);
    final t1 = t0.add(const Duration(minutes: 1));
    final t2 = t0.add(const Duration(minutes: 2));
    final rem0 = Reminder(
      eventKey: 'lit-sun',
      every: true,
      lead: 60,
      title: const {'ar': 'قداس', 'en': 'Mass 0'},
      startsAt: CairoTime.at(2026, 11, 8, 8 * 60),
      createdAt: t0,
    );
    final rem1 = Reminder(
      eventKey: 'lit-sun',
      every: true,
      lead: 30,
      title: const {'ar': 'قداس', 'en': 'Mass 1'},
      startsAt: CairoTime.at(2026, 11, 8, 8 * 60),
      createdAt: t1,
    );
    final pushPrefs = PushPrefs(
      types: const {NotifyType.reminders},
      quietHoursEnabled: false,
      updatedAt: t0,
    );
    const features = FeatureSettings(
      pushSettings: PushSettings(enabled: true, offered: NotifyType.values),
    );
    const liturgies = [
      Liturgy(id: 'sun', type: 'mass', nameAr: 'قداس', nameEn: 'Mass', weekday: DateTime.sunday, start: '08:00', end: '10:00'),
    ];

    final container = ProviderContainer(
      overrides: [
        localNotifierProvider.overrideWithValue(_NoopLocalNotifier()),
        topicSyncProvider.overrideWithValue((_, _) async => true),
        pushPrefsProvider.overrideWith(() => _MutablePushPrefsNotifier(pushPrefs)),
        featuresProvider.overrideWithValue(features),
        userRemindersProvider.overrideWith(() => _MutableRemindersNotifier([rem0])),
        dailyVersesProvider.overrideWith((ref) async => const <Verse>[]),
        liturgiesProvider.overrideWithValue(const AsyncData(liturgies)),
        meetingsProvider.overrideWithValue(const AsyncData<List<Meeting>>([])),
        seasonsProvider.overrideWithValue(const AsyncData<List<Season>>([])),
      ],
    );
    addTearDown(container.dispose);

    final planner = container.read(notifyPlannerProvider);
    final p0 = await planner.replan(now: t0, prefs: rawSp);
    final p0Json = rawSp.getString(notifyPlanStorageKey)!;
    expect(p0, isNotEmpty);

    // 1. Update reminder -> P1 differs from P0, but snapshot write fails -> rolls back to P0.
    (container.read(userRemindersProvider.notifier) as _MutableRemindersNotifier).setReminders([rem1]);
    final failSnapshot = _FailOnKeyPrefs(rawSp, failKey: notifySnapshotStorageKey);
    final p1 = await planner.replan(now: t1, prefs: failSnapshot);
    final p1Json = jsonEncode(p1.map((n) => n.toJson()).toList());
    expect(p1Json, isNot(equals(p0Json)));
    expect(rawSp.getString(notifyPlanStorageKey), equals(p0Json));

    // 2. Retry with identical inputs -> notification diff is empty, yet both P1 and S1 must be persisted together.
    await planner.replan(now: t1, prefs: rawSp);
    expect(rawSp.getString(notifyPlanStorageKey), equals(p1Json));
    final retriedSnap = await loadPlannerSnapshot(prefs: rawSp);
    expect(retriedSnap?.savedAt.isAtSameMomentAs(t1), isTrue);

    // 3. Another input change fails snapshot while a concurrent planner commits P2/S2 -> foreground rollback leaves P2 intact.
    final p2Json = jsonEncode([
      {
        'id': 88,
        'key': 'concurrent-worker-p2',
        'type': 'reminders',
        'scheduledAt': t2.toIso8601String(),
        'titleAr': 'خلفية',
        'titleEn': 'Worker P2',
        'bodyAr': 'P2',
        'bodyEn': 'P2',
        'exact': true,
        'channelId': 'reminders',
      },
    ]);
    (container.read(userRemindersProvider.notifier) as _MutableRemindersNotifier).setReminders([rem0]);
    final raceSnapshotPrefs = _FailOnKeyPrefs(
      rawSp,
      failKey: notifySnapshotStorageKey,
      onSetString: (_, _) async {
        await rawSp.setString(notifyPlanStorageKey, p2Json);
        await savePlannerSnapshot(
          prefs: rawSp,
          now: t2,
          pushPrefs: pushPrefs,
          features: features,
          reminders: const [],
          verseConfig: DailyVerseConfig.defaults,
          verses: const [],
          liturgies: liturgies,
          meetings: const [],
          seasons: const [],
        );
        return false;
      },
    );
    await planner.replan(now: t2, prefs: raceSnapshotPrefs);
    expect(rawSp.getString(notifyPlanStorageKey), equals(p2Json));
  });
}
