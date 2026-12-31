// Tests for NotifyPlanner full reschedule on OS notification re-enablement
// and native app resume permission refresh/invalidation.

import 'dart:async';

import 'package:church_portal/core/motion_env.dart';
import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/local_notifications.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/notify_plan.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/remind_me.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLocalNotifier implements LocalNotifier {
  bool notificationsEnabled = false;
  bool exactAlarmsAllowed = true;
  int schedulePlanCalls = 0;
  int applyPlanDiffCalls = 0;
  List<PlannedNotification> scheduledPlan = const [];
  Completer<void>? pendingEnabledGate;
  Object? scheduleError;

  @override
  Future<void> initialize({void Function(String? payload)? onSelectNotification}) async {}

  @override
  Future<bool> requestPermissions() async => notificationsEnabled;

  @override
  Future<bool> areNotificationsEnabled() async {
    final gate = pendingEnabledGate;
    if (gate != null) {
      pendingEnabledGate = null;
      await gate.future;
    }
    return notificationsEnabled;
  }

  @override
  Future<bool> canScheduleExactAlarms() async => exactAlarmsAllowed;

  @override
  Future<void> schedulePlan(List<PlannedNotification> plan, {String? lang}) async {
    if (scheduleError != null) {
      final err = scheduleError!;
      scheduleError = null;
      throw err;
    }
    schedulePlanCalls++;
    scheduledPlan = List<PlannedNotification>.from(plan);
  }

  @override
  Future<void> applyPlanDiff(NotificationPlanDiff diff, {String? lang}) async {
    applyPlanDiffCalls++;
  }

  @override
  Future<void> cancel(int id) async {}

  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> showInstant(
    int id,
    String title,
    String body, {
    String? channelId,
    String? payload,
  }) async {}

  @override
  Future<int> pendingCount() async => scheduledPlan.length;

  @override
  Future<String?> getLaunchPayload() async => null;
}

class _FakePushEnv extends PushEnv {
  String _permission;
  String nextOsPermission;
  bool throwOnRefresh = false;
  int refreshCalls = 0;

  _FakePushEnv({required String initial})
      : _permission = initial,
        nextOsPermission = initial;

  @override
  bool get isSupported => true;

  @override
  String get permission => _permission;

  @override
  Future<String> refreshPermission() async {
    refreshCalls++;
    if (throwOnRefresh) throw StateError('platform probe failed');
    _permission = nextOsPermission;
    return _permission;
  }

  @override
  Stream<String> get deepLinks => const Stream.empty();
}

class _StaticPushPrefsNotifier extends PushPrefsNotifier {
  final PushPrefs _initial;
  _StaticPushPrefsNotifier(this._initial);

  @override
  PushPrefs build() => _initial;
}

class _StaticRemindersNotifier extends UserRemindersNotifier {
  final List<Reminder> _initial;
  _StaticRemindersNotifier(this._initial);

  @override
  List<Reminder> build() => _initial;
}

Reminder _futureReminder() => Reminder(
      eventKey: 'day-test-event',
      occurrence: '2030-05-12',
      lead: 30,
      title: const {'ar': 'قداس الأحد', 'en': 'Sunday Mass'},
      startsAt: CairoTime.at(2030, 5, 12, 8 * 60),
      createdAt: CairoTime.at(2026, 1, 1, 10 * 60),
    );

ProviderContainer _createPlannerContainer({
  required _FakeLocalNotifier notifier,
  _FakePushEnv? pushEnv,
  List<Reminder>? reminders,
}) {
  final env = pushEnv ?? _FakePushEnv(initial: 'denied');
  final activeReminders = reminders ?? [_futureReminder()];
  return ProviderContainer(
    overrides: [
      localNotifierProvider.overrideWithValue(notifier),
      pushEnvProvider.overrideWithValue(env),
      topicSyncProvider.overrideWithValue((_, _) async => true),
      pushPrefsProvider.overrideWith(
        () => _StaticPushPrefsNotifier(PushPrefs(
          types: const {NotifyType.verse_daily, NotifyType.reminders},
          lang: 'ar',
          updatedAt: DateTime.utc(2026, 1, 1),
        )),
      ),
      userRemindersProvider.overrideWith(() => _StaticRemindersNotifier(activeReminders)),
      dailyVersesProvider.overrideWithValue(const AsyncData([
        Verse(
          textAr: 'الرب نوري وخلاصي',
          refAr: 'مزمور ٢٧: ١',
          textEn: 'The Lord is my light',
        ),
      ])),
      featuresStreamProvider.overrideWithValue(
        const AsyncData(FeatureSettings(
          pushSettings: PushSettings(enabled: true, offered: NotifyType.values),
        )),
      ),
    ],
  );
}

Future<void> _simulateResume(WidgetTester tester) async {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void _configurePlatform(TargetPlatform platform) {
  debugDefaultTargetPlatformOverride = platform;
  MotionEnv.debugIsTestOverride = false;
  addTearDown(() {
    debugDefaultTargetPlatformOverride = null;
    MotionEnv.debugIsTestOverride = null;
  });
}

class _RemindMeHost extends ConsumerWidget {
  final Reminder reminder;
  const _RemindMeHost({required this.reminder});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(notifyPlannerProvider);
    return MaterialApp(
      locale: const Locale('ar'),
      theme: buildTheme(const Locale('ar')),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(
        body: Center(
          child: RemindMeButton(
            eventKey: reminder.eventKey,
            occurrence: reminder.occurrence,
            title: reminder.title,
            startsAt: reminder.startsAt,
          ),
        ),
      ),
    );
  }
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('NotifyPlanner Android re-enable full reschedule', () {
    testWidgets('forces full schedulePlan on false -> true resume transition', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = _FakeLocalNotifier()..notificationsEnabled = false;
      final pushEnv = _FakePushEnv(initial: 'denied');
      _configurePlatform(TargetPlatform.android);

      final container = _createPlannerContainer(notifier: notifier, pushEnv: pushEnv);
      addTearDown(container.dispose);

      final planner = container.read(notifyPlannerProvider);
      final initialPlan = await planner.replan(prefs: prefs);
      expect((notifier.schedulePlanCalls, notifier.applyPlanDiffCalls), (1, 0));

      // Re-enable notifications in OS settings and return to the app.
      notifier.notificationsEnabled = true;
      pushEnv.nextOsPermission = 'granted';
      await _simulateResume(tester);

      expect(
        (notifier.schedulePlanCalls, notifier.applyPlanDiffCalls, notifier.scheduledPlan.length),
        (2, 0, initialPlan.length),
      );
      expect(container.read(pushPermissionProvider), 'granted');
    });

    testWidgets('preserves sticky _forceFullReschedule across concurrent _isPlanning queueing',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = _FakeLocalNotifier()..notificationsEnabled = false;
      _configurePlatform(TargetPlatform.android);

      final container = _createPlannerContainer(notifier: notifier);
      addTearDown(container.dispose);

      final planner = container.read(notifyPlannerProvider);
      await planner.replan(prefs: prefs);

      // Start an in-flight replan that pauses while notifications are still disabled.
      final gate = Completer<void>();
      notifier.pendingEnabledGate = gate;
      final inFlight = planner.replan(prefs: prefs);
      await tester.pump();

      // Resume detects false -> true while _isPlanning is true.
      notifier.notificationsEnabled = true;
      await _simulateResume(tester);
      expect(notifier.schedulePlanCalls, 1);

      // Release in-flight replan; queued follow-up must execute full schedulePlan.
      gate.complete();
      await inFlight;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect((notifier.schedulePlanCalls, notifier.applyPlanDiffCalls), (2, 0));

      // Sticky flag must now be cleared: another unchanged replan skips schedulePlan.
      await planner.replan(prefs: prefs);
      expect((notifier.schedulePlanCalls, notifier.applyPlanDiffCalls), (2, 0));
    });

    testWidgets('keeps steady-state incremental diff when notifications stay enabled',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = _FakeLocalNotifier()..notificationsEnabled = true;
      final pushEnv = _FakePushEnv(initial: 'granted');
      _configurePlatform(TargetPlatform.android);

      final container = _createPlannerContainer(notifier: notifier, pushEnv: pushEnv);
      addTearDown(container.dispose);

      final planner = container.read(notifyPlannerProvider);
      await planner.replan(prefs: prefs);
      expect((notifier.schedulePlanCalls, notifier.applyPlanDiffCalls), (1, 0));

      await _simulateResume(tester);
      await planner.replan(prefs: prefs);
      expect((notifier.schedulePlanCalls, notifier.applyPlanDiffCalls), (1, 0));
    });

    testWidgets('retains _forceFullReschedule if schedulePlan throws until retry succeeds',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = _FakeLocalNotifier()..notificationsEnabled = false;
      _configurePlatform(TargetPlatform.android);

      final container = _createPlannerContainer(notifier: notifier);
      addTearDown(container.dispose);

      final planner = container.read(notifyPlannerProvider);
      await planner.replan(prefs: prefs);

      notifier.notificationsEnabled = true;
      notifier.scheduleError = StateError('transient alarm manager error');
      await expectLater(planner.replan(prefs: prefs), throwsStateError);
      expect(notifier.schedulePlanCalls, 1);

      await planner.replan(prefs: prefs);
      expect((notifier.schedulePlanCalls, notifier.applyPlanDiffCalls), (2, 0));
    });
  });

  group('Native resume permission refresh and RemindMeButton update', () {
    testWidgets('updates RemindMeButton outside NotificationsPage on Android resume',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final notifier = _FakeLocalNotifier()..notificationsEnabled = false;
      final pushEnv = _FakePushEnv(initial: 'denied');
      final reminder = _futureReminder();
      _configurePlatform(TargetPlatform.android);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localNotifierProvider.overrideWithValue(notifier),
            pushEnvProvider.overrideWithValue(pushEnv),
            topicSyncProvider.overrideWithValue((_, _) async => true),
            nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 8, 8 * 60))),
            pushSettingsProvider.overrideWithValue(
              const PushSettings(enabled: true, offered: NotifyType.values),
            ),
            pushPrefsProvider.overrideWith(
              () => _StaticPushPrefsNotifier(PushPrefs(
                types: const {NotifyType.reminders},
                lang: 'ar',
                updatedAt: DateTime.utc(2026, 1, 1),
              )),
            ),
            userRemindersProvider.overrideWith(() => _StaticRemindersNotifier([reminder])),
          ],
          child: _RemindMeHost(reminder: reminder),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.notifications_off_outlined), findsOneWidget);
      expect(find.text('محفوظ — الإشعارات متوقفة'), findsOneWidget);

      // User enables notifications in OS Settings and resumes directly on this screen.
      pushEnv.nextOsPermission = 'granted';
      notifier.notificationsEnabled = true;
      await _simulateResume(tester);
      expect((pushEnv.refreshCalls, find.byIcon(Icons.notifications_active).evaluate().length), (1, 1));

      // User later mutes notifications in OS Settings and resumes again.
      pushEnv.nextOsPermission = 'denied';
      notifier.notificationsEnabled = false;
      await _simulateResume(tester);
      expect((pushEnv.refreshCalls, find.byIcon(Icons.notifications_off_outlined).evaluate().length), (2, 1));
    });

    testWidgets('catches resume permission probe errors gracefully and resets on Linux',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = _FakeLocalNotifier()..notificationsEnabled = false;
      final pushEnv = _FakePushEnv(initial: 'denied')..throwOnRefresh = true;
      _configurePlatform(TargetPlatform.iOS);

      final container = _createPlannerContainer(notifier: notifier, pushEnv: pushEnv);
      addTearDown(container.dispose);

      container.read(notifyPlannerProvider);
      await _simulateResume(tester);
      expect((pushEnv.refreshCalls, container.read(pushPermissionProvider)), (1, 'denied'));

      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final linuxPlan = await container.read(notifyPlannerProvider).replan(prefs: prefs);
      expect(linuxPlan, isEmpty);
    });
  });
}
