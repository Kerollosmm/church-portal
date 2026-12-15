import 'dart:async';

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/data/local_notifications.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/notify_plan.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryInstallEnv extends InstallEnv {
  final Map<String, Map<String, dynamic>> _store = {};

  @override
  String get userAgent => '';
  @override
  String get platform => '';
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
  Map<String, dynamic>? readJson(String key) => _store[key];
  @override
  void writeJson(String key, Map<String, dynamic> data) => _store[key] = data;
  @override
  void remove(String key) => _store.remove(key);
  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};
}

class _FakeLocalNotifier implements LocalNotifier {
  @override
  Future<void> initialize({void Function(String? payload)? onSelectNotification}) async {}
  @override
  Future<bool> requestPermissions() async => true;
  @override
  Future<bool> areNotificationsEnabled() async => true;
  @override
  Future<bool> canScheduleExactAlarms() async => true;
  @override
  Future<void> schedulePlan(List<PlannedNotification> plan, {String? lang}) async {}
  @override
  Future<void> applyPlanDiff(NotificationPlanDiff diff, {String? lang}) async {}
  @override
  Future<void> cancel(int id) async {}
  @override
  Future<void> cancelAll() async {}
  @override
  Future<void> showInstant(int id, String title, String body, {String? channelId, String? payload}) async {}
  @override
  Future<int> pendingCount() async => 0;
  @override
  Future<String?> getLaunchPayload() async => null;
}

void main() {
  group('channelOf and isLocalOwned', () {
    test('APK (app) channel ownership', () {
      expect(channelOf(NotifyType.verse_daily, 'app'), PlatformOwnerChannel.local);
      expect(channelOf(NotifyType.katameros_daily, 'app'), PlatformOwnerChannel.local);
      expect(channelOf(NotifyType.feasts, 'app'), PlatformOwnerChannel.local);
      expect(channelOf(NotifyType.reminders, 'app'), PlatformOwnerChannel.local);

      expect(channelOf(NotifyType.announcements, 'app'), PlatformOwnerChannel.remote);
      expect(channelOf(NotifyType.seasons, 'app'), PlatformOwnerChannel.remote);

      expect(isLocalOwned(NotifyType.verse_daily, 'app'), isTrue);
      expect(isLocalOwned(NotifyType.katameros_daily, 'app'), isTrue);
      expect(isLocalOwned(NotifyType.feasts, 'app'), isTrue);
      expect(isLocalOwned(NotifyType.reminders, 'app'), isTrue);
      expect(isLocalOwned(NotifyType.announcements, 'app'), isFalse);
      expect(isLocalOwned(NotifyType.seasons, 'app'), isFalse);
    });

    test('Web / iPhone PWA channel ownership', () {
      expect(channelOf(NotifyType.verse_daily, 'web'), PlatformOwnerChannel.none);
      expect(channelOf(NotifyType.katameros_daily, 'web'), PlatformOwnerChannel.none);
      expect(channelOf(NotifyType.feasts, 'web'), PlatformOwnerChannel.none);

      expect(channelOf(NotifyType.announcements, 'web'), PlatformOwnerChannel.remote);
      expect(channelOf(NotifyType.seasons, 'web'), PlatformOwnerChannel.remote);
      expect(channelOf(NotifyType.reminders, 'web'), PlatformOwnerChannel.remote);

      expect(isLocalOwned(NotifyType.verse_daily, 'web'), isFalse);
      expect(isLocalOwned(NotifyType.katameros_daily, 'web'), isFalse);
      expect(isLocalOwned(NotifyType.feasts, 'web'), isFalse);
      expect(isLocalOwned(NotifyType.reminders, 'web'), isFalse);
    });
  });

  group('reminderTopic', () {
    test('formats single occurrence reminder topic', () {
      final topic = reminderTopic(
        eventKey: 'lit-123',
        occurrence: '2027-04-30',
        lead: 60,
        lang: 'ar',
      );
      expect(topic, 'web_rem_lit-123_20270430_60_ar');
      expect(RegExp(r'^[a-zA-Z0-9-_.~%]+$').hasMatch(topic), isTrue);
    });

    test('formats recurring every-time reminder topic', () {
      final topic = reminderTopic(
        eventKey: 'lit-sunday-morning',
        occurrence: '2027-04-30',
        lead: 15,
        lang: 'en',
        every: true,
      );
      expect(topic, 'web_rem_lit-sunday-morning_15_en');
      expect(RegExp(r'^[a-zA-Z0-9-_.~%]+$').hasMatch(topic), isTrue);
    });
  });

  group('PushPrefs', () {
    test('JSON roundtrip serialization', () {
      final original = PushPrefs(
        types: {NotifyType.announcements, NotifyType.seasons},
        lang: 'en',
        quiet: const QuietHours(from: '23:00', to: '06:30'),
        updatedAt: DateTime.utc(2026, 11, 7, 10, 30),
      );

      final json = original.toJson();
      final decoded = PushPrefs.fromJson(json);

      expect(decoded, equals(original));
      expect(decoded.types, {NotifyType.announcements, NotifyType.seasons});
      expect(decoded.lang, 'en');
      expect(decoded.quiet.from, '23:00');
      expect(decoded.quiet.to, '06:30');
      expect(decoded.updatedAt, original.updatedAt);
    });

    test('handles null, empty, or corrupt JSON gracefully', () {
      final fromNull = PushPrefs.fromJson(null);
      expect(fromNull.types, isEmpty);
      expect(fromNull.lang, 'ar');
      expect(fromNull.quiet.from, '22:00');

      final fromCorrupt = PushPrefs.fromJson({
        'types': 'not a list',
        'lang': 1234,
        'quiet': 'not a map',
        'updatedAt': 'not a date',
      });
      expect(fromCorrupt.types, isEmpty);
      expect(fromCorrupt.lang, 'ar');
      expect(fromCorrupt.quiet.from, '22:00');
    });

    test('drops unknown types and filters by offered types', () {
      final parsed = PushPrefs.fromJson(
        {
          'types': ['announcements', 'occasions', 'unknown_type', 'seasons', 'feasts'],
        },
        offered: [NotifyType.announcements, NotifyType.seasons],
      );

      expect(parsed.types, {NotifyType.announcements, NotifyType.seasons});
    });
  });

  group('safeNotificationLink', () {
    test('allows relative in-app paths', () {
      expect(safeNotificationLink('/mass-schedule'), '/mass-schedule');
      expect(safeNotificationLink('/page/liturgies?view=list#today'), '/page/liturgies?view=list#today');
      expect(safeNotificationLink('/'), '/');
    });

    test('rejects external URLs, protocol links, and scheme-relative URLs', () {
      expect(safeNotificationLink('https://evil.com'), '/');
      expect(safeNotificationLink('http://example.com/mass-schedule'), '/');
      expect(safeNotificationLink('javascript:alert(1)'), '/');
      expect(safeNotificationLink('data:text/html,evil'), '/');
      expect(safeNotificationLink('//evil.com/phish'), '/');
      expect(safeNotificationLink(''), '/');
      expect(safeNotificationLink(null), '/');
    });
  });

  group('PushSettings fromMap', () {
    test('handles null and empty map with default values', () {
      expect(PushSettings.fromMap(null), PushSettings.defaults);
      expect(PushSettings.fromMap({}), PushSettings.defaults);
    });

    test('parses custom valid fields', () {
      final s = PushSettings.fromMap({
        'push': true,
        'pushVapidKey': 'BKAGkFj27-exampleVapidKey890123456789012345678901234567890123456789012345678901234567890',
        'pushTypes': ['announcements', 'seasons', 'reminders'],
        'reminderLeads': [0, 15, 60],
        'reminderDefaultLead': 15,
      });

      expect(s.enabled, isTrue);
      expect(s.webReady, isTrue);
      expect(s.offered, [NotifyType.announcements, NotifyType.seasons, NotifyType.reminders]);
      expect(s.reminderLeads, [0, 15, 60]);
      expect(s.defaultLead, 15);
    });

    test('sanitizes unsupported leads and out-of-bounds defaultLead', () {
      final s = PushSettings.fromMap({
        'reminderLeads': [7, 45, 999], // None in allowed ReminderLeads
        'reminderDefaultLead': 99,
      });

      expect(s.reminderLeads, [0, 15, 60, 1440]);
      expect(s.defaultLead, 60);
    });
  });

  group('PushPrefsNotifier quiet hours setters', () {
    test('setQuietHoursEnabled, setQuietHours, and setRemindersRespectQuietHours persist to InstallEnv', () {
      final env = _MemoryInstallEnv();
      final container = ProviderContainer(
        overrides: [
          installEnvProvider.overrideWithValue(env),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(pushPrefsProvider.notifier);
      expect(container.read(pushPrefsProvider).quietHoursEnabled, isTrue);
      expect(container.read(pushPrefsProvider).quiet, const QuietHours(from: '22:00', to: '07:00'));
      expect(container.read(pushPrefsProvider).remindersRespectQuietHours, isFalse);

      notifier.setQuietHoursEnabled(false);
      expect(container.read(pushPrefsProvider).quietHoursEnabled, isFalse);
      expect(PushPrefs.fromJson(env.readJson(pushStorageKey)).quietHoursEnabled, isFalse);

      notifier.setQuietHours(const QuietHours(from: '23:30', to: '06:15'));
      expect(container.read(pushPrefsProvider).quiet, const QuietHours(from: '23:30', to: '06:15'));
      expect(
        PushPrefs.fromJson(env.readJson(pushStorageKey)).quiet,
        const QuietHours(from: '23:30', to: '06:15'),
      );

      notifier.setRemindersRespectQuietHours(true);
      expect(container.read(pushPrefsProvider).remindersRespectQuietHours, isTrue);
      expect(PushPrefs.fromJson(env.readJson(pushStorageKey)).remindersRespectQuietHours, isTrue);
    });
  });

  group('NotifyPlanner quiet-hours topic sync guard', () {
    test('quiet-hours-only change schedules replan without calling topicSync', () async {
      final env = _MemoryInstallEnv();
      var syncCalls = 0;

      final container = ProviderContainer(
        overrides: [
          installEnvProvider.overrideWithValue(env),
          localNotifierProvider.overrideWithValue(_FakeLocalNotifier()),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          liturgiesProvider.overrideWith((_) => const Stream.empty()),
          meetingsProvider.overrideWith((_) => const Stream.empty()),
          seasonsProvider.overrideWith((_) => const Stream.empty()),
          dailyVersesProvider.overrideWith((_) async => const []),
          connectivityProvider.overrideWith((_) => const Stream.empty()),
          topicSyncProvider.overrideWithValue((prefs, lang) async {
            syncCalls++;
            return true;
          }),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(notifyPlannerProvider, (_, _) {});
      final planner = sub.read();
      await Future<void>.delayed(Duration.zero);
      expect(syncCalls, 1);

      // Changing quiet hours must schedule a replan but NOT re-run topic sync.
      container.read(pushPrefsProvider.notifier).setQuietHoursEnabled(false);
      container.read(pushPrefsProvider.notifier).setQuietHours(const QuietHours(from: '21:00', to: '06:00'));
      container.read(pushPrefsProvider.notifier).setRemindersRespectQuietHours(true);
      await Future<void>.delayed(Duration.zero);

      expect(planner.hasActiveDebounce, isTrue);
      expect(syncCalls, 1);

      // Changing types DOES re-run topic sync.
      container.read(pushPrefsProvider.notifier).toggleType(NotifyType.announcements);
      await Future<void>.delayed(Duration.zero);
      expect(syncCalls, 2);

      // Changing lang DOES re-run topic sync.
      container.read(pushPrefsProvider.notifier).setLang('en');
      await Future<void>.delayed(Duration.zero);
      expect(syncCalls, 3);
    });
  });

  group('shouldSilencePush', () {
    test('evaluates overnight window, disabled state, and reminder opt-in in Cairo time', () {
      CairoTime.ensureInitialized();
      final prefs = PushPrefs(
        quiet: const QuietHours(from: '22:00', to: '07:00'),
        quietHoursEnabled: true,
        remindersRespectQuietHours: false,
        updatedAt: DateTime.utc(2026),
      );

      final night = CairoTime.at(2026, 11, 8, 23 * 60);
      final day = CairoTime.at(2026, 11, 8, 12 * 60);

      expect(shouldSilencePush(now: night, prefs: prefs), isTrue);
      expect(shouldSilencePush(now: day, prefs: prefs), isFalse);
      expect(shouldSilencePush(now: night, prefs: prefs, isPersonalReminder: true), isFalse);

      final respectReminders = prefs.copyWith(remindersRespectQuietHours: true);
      expect(shouldSilencePush(now: night, prefs: respectReminders, isPersonalReminder: true), isTrue);

      final disabled = prefs.copyWith(quietHoursEnabled: false);
      expect(shouldSilencePush(now: night, prefs: disabled), isFalse);
    });
  });
}
