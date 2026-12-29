import 'dart:convert';

import 'package:church_portal/data/local_notifications.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/notify_plan.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailOnKeyPrefs implements SharedPreferences {
  final SharedPreferences _inner;
  final String failKey;

  _FailOnKeyPrefs(this._inner, {required this.failKey});

  @override
  Future<bool> setString(String key, String value) async {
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
}
