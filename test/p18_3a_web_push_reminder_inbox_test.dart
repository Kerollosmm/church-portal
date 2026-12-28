import 'dart:async';
import 'dart:convert';

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/data/web_push_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/notify_plan.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/domain/schedule.dart' show isHolyWeekDate;
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/notifications_page.dart';
import 'package:church_portal/ui/widgets/deferred_action.dart';
import 'package:church_portal/ui/widgets/reminder_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _MemInstallEnv implements InstallEnv {
  final Map<String, Map<String, dynamic>> store = {};

  @override
  String get userAgent => 'Mozilla/5.0 Chrome/130.0';
  @override
  String get platform => 'Linux';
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
  void Function() listenInstallChanges(void Function() onChange) => () {};
  @override
  Map<String, dynamic>? readJson(String key) => store[key];
  @override
  void writeJson(String key, Map<String, dynamic> data) =>
      store[key] = Map<String, dynamic>.from(data);
  @override
  void remove(String key) => store.remove(key);
}

class _FakePushEnv implements PushEnv, WebPushBridge {
  String _perm;
  String? token;
  Future<String?> Function()? onEnableAndGetToken;
  Future<String?> Function()? onGetWebToken;
  final List<WebInboxItem> items;
  final Map<String, String> storage = {};
  final List<Map<String, Object?>> quietCalls = [];
  final _inboxController = StreamController<WebInboxItem>.broadcast();

  _FakePushEnv({
    String permission = 'granted',
    this.token = 'tok_initial_123',
    this.onEnableAndGetToken,
    this.onGetWebToken,
    List<WebInboxItem>? items,
  })  : _perm = permission,
        items = List<WebInboxItem>.from(items ?? const []);

  @override
  bool get isSupported => true;
  @override
  String get permission => _perm;
  @override
  Future<String> requestPermission() async {
    _perm = 'granted';
    return _perm;
  }

  @override
  Future<String> refreshPermission() async => _perm;
  @override
  Future<bool> openSystemSettings() async => false;
  @override
  Future<bool> showLocalNotification(String title, String body, {String? icon, String? link}) async => true;
  @override
  Future<String?> enableAndGetToken({
    required String vapidKey,
    required Map<String, dynamic> firebaseConfig,
  }) async =>
      onEnableAndGetToken != null ? onEnableAndGetToken!() : token;
  @override
  Future<String?> getWebToken({
    required String vapidKey,
    required Map<String, dynamic> firebaseConfig,
  }) async =>
      onGetWebToken != null ? onGetWebToken!() : token;
  @override
  Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig}) async => true;
  @override
  Future<bool> showSwTestNotification({String? title, String? body, String? link}) async => true;
  @override
  Future<List<WebInboxItem>> readInbox() async => List<WebInboxItem>.from(items);
  @override
  Future<bool> clearInbox() async {
    items.clear();
    return true;
  }

  @override
  Future<bool> syncQuietHours({
    required bool enabled,
    required String start,
    required String end,
    bool remindersRespectQuietHours = false,
  }) async {
    quietCalls.add({
      'enabled': enabled,
      'start': start,
      'end': end,
      'reminders': remindersRespectQuietHours,
    });
    return true;
  }

  @override
  Stream<String> get deepLinks => const Stream.empty();
  @override
  Stream<WebInboxItem> get inboxEvents => _inboxController.stream;
  @override
  String? readStorage(String key) => storage[key];
  @override
  void writeStorage(String key, String value) => storage[key] = value;

  void dispose() => _inboxController.close();
}

Widget _buildRouterApp({
  required _FakePushEnv pushEnv,
  required _MemInstallEnv installEnv,
  required Locale locale,
  required DateTime now,
  required Widget home,
  void Function(String path)? onRoute,
}) {
  final features = FeatureSettings.fromMap({
    'push': true,
    'pushVapidKey': 'test_vapid_key_01234567890123456789012345678901234567890123456789012345678901234567890123456789',
    'pushTypes': ['announcements', 'seasons', 'reminders'],
    'reminderLeads': [15, 60, 1440],
    'reminderDefaultLead': 60,
  });

  final router = GoRouter(
    initialLocation: '/notifications',
    routes: [
      GoRoute(path: '/notifications', builder: (_, _) => home),
      GoRoute(
        path: '/mass-schedule',
        builder: (_, _) {
          onRoute?.call('/mass-schedule');
          return const Scaffold(body: Text('MASS_SCHEDULE_DEST'));
        },
      ),
      GoRoute(
        path: '/',
        builder: (_, _) {
          onRoute?.call('/');
          return const Scaffold(body: Text('HOME_DEST'));
        },
      ),
    ],
  );

  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      pushEnvProvider.overrideWithValue(pushEnv),
      webPushBridgeProvider.overrideWithValue(pushEnv),
      installEnvProvider.overrideWithValue(installEnv),
      featuresStreamProvider.overrideWithStream((_) => Stream.value(features)),
      pushSettingsProvider.overrideWithValue(features.pushSettings),
      nowProvider.overrideWith((_) => Stream.value(now)),
      connectivityProvider.overrideWith((_) => Stream.value(true)),
    ],
    child: MaterialApp.router(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      routerConfig: router,
    ),
  );
}

Future<ProviderContainer> _pumpReminderSheetOpener(
  WidgetTester tester, {
  required _FakePushEnv env,
}) async {
  final installEnv = _MemInstallEnv();
  final now = CairoTime.at(2027, 1, 6, 8 * 60).toUtc();
  final startsAt = CairoTime.at(2027, 1, 7, 9 * 60).toUtc();

  await tester.pumpWidget(_buildRouterApp(
    pushEnv: env,
    installEnv: installEnv,
    locale: const Locale('en'),
    now: now,
    home: Scaffold(
      body: Builder(
        builder: (ctx) => FilledButton(
          onPressed: () => showReminderSheet(
            ctx,
            eventKey: 'lit-sun',
            occurrence: '2027-01-07',
            title: const {'ar': 'قداس الأحد', 'en': 'Sunday Liturgy'},
            startsAt: startsAt,
            isWeb: true,
          ),
          child: const Text('OPEN_SHEET'),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();

  final container = ProviderScope.containerOf(tester.element(find.text('OPEN_SHEET')));
  container.read(pushPrefsProvider.notifier).clearAll();
  await tester.pumpAndSettle();

  await tester.tap(find.text('OPEN_SHEET'));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const Key('remindEnableAndSaveBtn')));
  await tester.pumpAndSettle();
  return container;
}

void main() {
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await NotificationsPage.preloadWebPushForTest();
    await preloadReminderSheetWebPushForTest();
  });

  tearDown(() {
    WebPushRepository.debugBatchWriter = null;
    debugDeferredActionLoader = null;
  });

  group('P18-3a snapshotFeaturesMap (09d2d561 & 1bb085ce)', () {
    test('preserves custom notifyTypes and JSON-safe seasonPreset across JSON roundtrip', () {
      const customType = 'verse_daily\u001f08:15\u001fآية مخصصة\u001fCustom Verse\u001f{verse}\u001f{verse}';
      final startsAt = DateTime.utc(2026, 4, 5, 0, 0);
      final endsAt = DateTime.utc(2026, 4, 12, 23, 59);
      final features = FeatureSettings.fromMap({
        'push': true,
        'notifyTypes': [customType],
        'seasonPreset': {
          'seasonId': 'holy-week-2026',
          'seasonKey': 'holy_week',
          'appliedAt': DateTime.utc(2026, 4, 1).toIso8601String(),
          'startsAt': startsAt.toIso8601String(),
          'endsAt': endsAt.toIso8601String(),
          'options': [PresetOption.hideMeetings],
          'previous': {PresetPrev.meetings: true},
          'staged': {
            'liveUrl': 'https://example.org/live',
            'liveEndsAt': endsAt.toIso8601String(),
          },
        },
      });

      final encoded = jsonEncode(snapshotFeaturesMap(features));
      final decoded = FeatureSettings.fromMap(jsonDecode(encoded) as Map<String, dynamic>);

      expect(decoded.notifyTypes, [customType]);
      expect(decoded.seasonPreset?.seasonId, 'holy-week-2026');
      expect(decoded.seasonPreset?.has(PresetOption.hideMeetings), isTrue);
      expect(decoded.seasonPreset?.isStaged, isTrue);
      expect(decoded.seasonPreset?.startsAt, startsAt);
      expect(decoded.seasonPreset?.endsAt, endsAt);
    });
  });

  group('P18-3a local meeting reminders hideMeetings preset (1bb085ce)', () {
    test('suppresses recurring and one-off meeting reminders inside hideMeetings preset window', () {
      final now = CairoTime.at(2026, 4, 1, 8 * 60).toUtc(); // Wed 1 Apr
      final presetStart = CairoTime.at(2026, 4, 5, 0).toUtc(); // Sun 5 Apr
      final presetEnd = CairoTime.at(2026, 4, 12, 23 * 60 + 59).toUtc(); // Sun 12 Apr

      final features = FeatureSettings.fromMap({
        'push': true,
        'pushTypes': ['reminders'],
        'seasonPreset': {
          'seasonId': 'hw-2026',
          'seasonKey': 'holy_week',
          'startsAt': presetStart.toIso8601String(),
          'endsAt': presetEnd.toIso8601String(),
          'options': [PresetOption.hideMeetings],
          'previous': {PresetPrev.meetings: true},
          'staged': const <String, dynamic>{},
        },
      });

      final meeting = Meeting(
        id: 'youth',
        stage: 'youth',
        nameAr: 'اجتماع الشباب',
        nameEn: 'Youth Meeting',
        weekday: DateTime.friday,
        start: '19:00',
        end: '20:30',
        hallAr: 'القاعة',
        hallEn: 'Hall',
        notes: '',
        sample: false,
      );
      final occurrences = computeMeetingOccurrences([meeting], CairoTime.fromInstant(now));
      final friApr3 = CairoTime.at(2026, 4, 3, 19 * 60).toUtc();
      final friApr10 = CairoTime.at(2026, 4, 10, 19 * 60).toUtc();

      final recurring = Reminder(
        eventKey: 'meeting-youth',
        lead: 30,
        every: true,
        title: const {'ar': 'اجتماع الشباب', 'en': 'Youth Meeting'},
        startsAt: friApr3,
        createdAt: now,
      );
      final oneOffDuringPreset = Reminder(
        eventKey: 'meeting-youth',
        occurrence: '2026-04-10',
        lead: 15,
        every: false,
        title: const {'ar': 'اجتماع الشباب', 'en': 'Youth Meeting'},
        startsAt: friApr10,
        createdAt: now,
      );

      final plan = planNotifications(
        now: now,
        prefs: PushPrefs(types: const {NotifyType.reminders}, updatedAt: now),
        features: features,
        reminders: [recurring, oneOffDuringPreset],
        verseConfig: DailyVerseConfig.defaults,
        verses: const [],
        liturgies: const [],
        meetings: occurrences,
        dayEvents: const [],
        cachedReadings: const {},
        computedFeasts: const [],
      );

      final scheduledDates = plan.map((n) => isoDate(CairoTime.fromInstant(n.scheduledAt))).toList();
      expect(scheduledDates, contains('2026-04-03'));
      expect(scheduledDates, isNot(contains('2026-04-10')));
      expect(scheduledDates, contains('2026-04-17'));
    });
  });

  group('P18-3a WebPushRepository worker guard & token rotation (a610f4e4 & 279ae8d3)', () {
    test('canWriteInEnvironment is false without workerUrl or batchWriter and true when configured', () {
      final env = _FakePushEnv();
      addTearDown(env.dispose);

      final emptyRepo = WebPushRepository(pushEnv: env, bridge: env, workerUrl: '');
      final urlRepo = WebPushRepository(pushEnv: env, bridge: env, workerUrl: 'https://push.example.workers.dev/push-queue');
      final batchRepo = WebPushRepository(
        pushEnv: env,
        bridge: env,
        workerUrl: '',
        batchWriter: (_, _, _, {bool isSetCount1 = false}) async {},
      );
      addTearDown(() {
        emptyRepo.dispose();
        urlRepo.dispose();
        batchRepo.dispose();
      });

      expect(emptyRepo.canWriteInEnvironment, isFalse);
      expect(urlRepo.canWriteInEnvironment, isTrue);
      expect(batchRepo.canWriteInEnvironment, isTrue);
    });

    test('maybeRefreshTokenOnPushSurface syncs rotated token immediately with prevToken when prefs passed', () async {
      final env = _FakePushEnv(token: 'tok_v1');
      addTearDown(env.dispose);
      final writes = <Map<String, dynamic>>[];

      final repo = WebPushRepository(
        pushEnv: env,
        bridge: env,
        batchWriter: (_, queueData, _, {bool isSetCount1 = false}) async {
          writes.add(Map<String, dynamic>.from(queueData));
        },
      );
      addTearDown(repo.dispose);

      await repo.enable(vapidKey: 'vapid');
      env.token = 'tok_v2';
      final prefs = PushPrefs(
        types: const {NotifyType.announcements},
        lang: 'en',
        updatedAt: DateTime.utc(2026, 11, 10),
      );

      await repo.maybeRefreshTokenOnPushSurface(
        vapidKey: 'vapid',
        prefs: prefs,
        reminders: const [],
      );

      expect(writes, hasLength(1));
      expect(writes.single['token'], 'tok_v2');
      expect(writes.single['prevToken'], 'tok_v1');
      expect(repo.pendingPrevToken, isNull);
      expect(repo.hasPendingSync, isFalse);
    });

    test('persists pendingPrevToken across reloads and transmits prevToken on later resumePendingSync', () async {
      final env = _FakePushEnv(token: 'tok_old');
      addTearDown(env.dispose);

      final repo1 = WebPushRepository(pushEnv: env, bridge: env);
      addTearDown(repo1.dispose);
      await repo1.enable(vapidKey: 'vapid');
      env.token = 'tok_new';

      // Called without prefs (simulating startup before prefs loaded)
      await repo1.maybeRefreshTokenOnPushSurface(vapidKey: 'vapid');
      expect(repo1.syncedToken, 'tok_new');
      expect(repo1.pendingPrevToken, 'tok_old');

      // New repository instance reads persisted pendingPrevToken and flushes it
      final writes = <Map<String, dynamic>>[];
      final repo2 = WebPushRepository(
        pushEnv: env,
        bridge: env,
        batchWriter: (_, queueData, _, {bool isSetCount1 = false}) async {
          writes.add(Map<String, dynamic>.from(queueData));
        },
      );
      addTearDown(repo2.dispose);
      expect(repo2.pendingPrevToken, 'tok_old');

      final ok = await repo2.resumePendingSync(
        prefs: PushPrefs(
          types: const {NotifyType.seasons},
          lang: 'ar',
          updatedAt: DateTime.utc(2026, 11, 10),
        ),
        reminders: const [],
      );

      expect(ok, isTrue);
      expect(writes, hasLength(1));
      expect(writes.single['token'], 'tok_new');
      expect(writes.single['prevToken'], 'tok_old');
      expect(repo2.pendingPrevToken, isNull);
    });

    test('earlier flush completion for token A does not clear rotation recorded for token B', () async {
      final env = _FakePushEnv(token: 'tok_A');
      addTearDown(env.dispose);
      final firstWriteGate = Completer<void>();
      final writes = <Map<String, dynamic>>[];

      final repo = WebPushRepository(
        pushEnv: env,
        bridge: env,
        batchWriter: (_, queueData, _, {bool isSetCount1 = false}) async {
          writes.add(Map<String, dynamic>.from(queueData));
          if (writes.length == 1) {
            await firstWriteGate.future;
          }
        },
      );
      addTearDown(repo.dispose);

      await repo.enable(vapidKey: 'vapid');
      final prefs = PushPrefs(
        types: const {NotifyType.announcements},
        lang: 'en',
        updatedAt: DateTime.utc(2026, 11, 10),
      );
      final flushAFuture = repo.syncPreferences(prefs: prefs, reminders: const [], immediate: true);
      await Future<void>.delayed(Duration.zero);

      env.token = 'tok_B';
      final refreshFuture = repo.maybeRefreshTokenOnPushSurface(
        vapidKey: 'vapid',
        prefs: prefs,
        reminders: const [],
      );
      await Future<void>.delayed(Duration.zero);
      expect(repo.syncedToken, 'tok_B');
      expect(repo.pendingPrevToken, 'tok_A');

      firstWriteGate.complete();
      await flushAFuture;
      await refreshFuture;

      expect(writes, hasLength(2));
      expect(writes[0]['token'], 'tok_A');
      expect(writes[1]['token'], 'tok_B');
      expect(writes[1]['prevToken'], 'tok_A');
      expect(repo.pendingPrevToken, isNull);
    });

    test('maybeRefreshTokenOnPushSurface preserves newer opt-out recorded while getWebToken waits', () async {
      final tokenGate = Completer<String?>();
      final env = _FakePushEnv(
        token: 'tok_A',
        onGetWebToken: () => tokenGate.future,
      );
      addTearDown(env.dispose);
      final writes = <Map<String, dynamic>>[];

      final repo = WebPushRepository(
        pushEnv: env,
        bridge: env,
        batchWriter: (_, queueData, _, {bool isSetCount1 = false}) async {
          writes.add(Map<String, dynamic>.from(queueData));
        },
      );
      addTearDown(repo.dispose);

      await repo.enable(vapidKey: 'vapid');
      final optedIn = PushPrefs(
        types: const {NotifyType.announcements},
        lang: 'en',
        updatedAt: DateTime.utc(2026, 11, 10, 10),
      );
      final refreshFuture = repo.maybeRefreshTokenOnPushSurface(
        vapidKey: 'vapid',
        prefs: optedIn,
        reminders: const [],
      );
      await Future<void>.delayed(Duration.zero);

      final optedOut = PushPrefs(
        types: const {},
        lang: 'en',
        updatedAt: DateTime.utc(2026, 11, 10, 10),
      );
      await repo.syncPreferences(prefs: optedOut, reminders: const [], immediate: true);
      writes.clear();

      tokenGate.complete('tok_B');
      await refreshFuture;

      expect(writes, hasLength(1));
      expect(writes.single['token'], 'tok_B');
      expect(writes.single['prevToken'], 'tok_A');
      expect(writes.single['want'], isEmpty);
    });

    test('unsubscribeAll forwards pendingPrevToken after failed rotation so old token is also unsubscribed', () async {
      final env = _FakePushEnv(token: 'tok_A');
      addTearDown(env.dispose);
      var failWrites = true;
      final writes = <Map<String, dynamic>>[];

      final repo = WebPushRepository(
        pushEnv: env,
        bridge: env,
        batchWriter: (_, queueData, _, {bool isSetCount1 = false}) async {
          if (failWrites) throw UnsupportedError('simulated failure');
          writes.add(Map<String, dynamic>.from(queueData));
        },
      );
      addTearDown(repo.dispose);

      await repo.enable(vapidKey: 'vapid');
      env.token = 'tok_B';
      await repo.maybeRefreshTokenOnPushSurface(
        vapidKey: 'vapid',
        prefs: PushPrefs(types: const {NotifyType.announcements}, updatedAt: DateTime.utc(2026, 11, 10)),
        reminders: const [],
      );
      expect(repo.syncedToken, 'tok_B');
      expect(repo.pendingPrevToken, 'tok_A');

      failWrites = false;
      await repo.unsubscribeAll();

      expect(writes, hasLength(1));
      expect(writes.single['token'], 'tok_B');
      expect(writes.single['prevToken'], 'tok_A');
      expect(writes.single['want'], isEmpty);
      expect(repo.pendingPrevToken, isNull);
    });
  });

  group('P18-3a Reminder opt-in sync & non-blocking save (7e6ed826 & 81cf9ff8)', () {
    testWidgets('web opt-in syncs locale, quiet hours, and immediate topic write with the saved reminder',
        (tester) async {
      final env = _FakePushEnv(permission: 'default', token: 'tok_rem_1');
      addTearDown(env.dispose);
      final writes = <Map<String, dynamic>>[];
      WebPushRepository.debugBatchWriter = (_, queueData, _, {bool isSetCount1 = false}) async {
        writes.add(Map<String, dynamic>.from(queueData));
      };

      final container = await _pumpReminderSheetOpener(tester, env: env);
      await tester.tap(find.byKey(const Key('remindEnableAndSaveBtn')));
      await tester.pumpAndSettle();

      expect(container.read(userRemindersProvider), hasLength(1));
      expect(container.read(pushPrefsProvider).lang, 'en');
      expect(env.quietCalls, hasLength(1));
      expect(writes, hasLength(1));
      expect(writes.single['rem'], contains('web_rem_lit-sun_20270107_60_en'));
    });

    testWidgets('reminder sheet and WebPushRepository share nowProvider clock on commit and topic sync',
        (tester) async {
      final env = _FakePushEnv(permission: 'default', token: 'tok_clock_1');
      addTearDown(env.dispose);
      final writes = <Map<String, dynamic>>[];
      WebPushRepository.debugBatchWriter = (_, queueData, _, {bool isSetCount1 = false}) async {
        writes.add(Map<String, dynamic>.from(queueData));
      };
      final pastNow = CairoTime.at(2025, 1, 6, 8 * 60).toUtc();
      final pastStart = CairoTime.at(2025, 1, 7, 9 * 60).toUtc();

      await tester.pumpWidget(_buildRouterApp(
        pushEnv: env,
        installEnv: _MemInstallEnv(),
        locale: const Locale('en'),
        now: pastNow,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => FilledButton(
              onPressed: () => showReminderSheet(
                ctx,
                eventKey: 'lit-sun',
                occurrence: '2025-01-07',
                title: const {'ar': 'قداس الأحد', 'en': 'Sunday Liturgy'},
                startsAt: pastStart,
                isWeb: true,
              ),
              child: const Text('OPEN_SHEET'),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(tester.element(find.text('OPEN_SHEET')));
      final nowSub = container.listen(nowProvider, (_, _) {});
      addTearDown(nowSub.close);
      await tester.pump();
      container.read(pushPrefsProvider.notifier).clearAll();
      await tester.pumpAndSettle();
      await tester.tap(find.text('OPEN_SHEET'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('remindEnableAndSaveBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('remindEnableAndSaveBtn')));
      await tester.pumpAndSettle();

      expect(
        {
          'createdAt': container.read(userRemindersProvider).single.createdAt.toIso8601String(),
          'rem': writes.single['rem'],
        },
        {
          'createdAt': pastNow.toIso8601String(),
          'rem': 'web_rem_lit-sun_20250107_60_en',
        },
      );
    });

    testWidgets('web opt-in still saves reminder locally and shows remindEnableFailed when enable returns null',
        (tester) async {
      final env = _FakePushEnv(permission: 'default', token: null);
      addTearDown(env.dispose);
      WebPushRepository.debugBatchWriter = (_, _, _, {bool isSetCount1 = false}) async {};

      final container = await _pumpReminderSheetOpener(tester, env: env);
      await tester.tap(find.byKey(const Key('remindEnableAndSaveBtn')));
      await tester.pumpAndSettle();

      expect(container.read(userRemindersProvider), hasLength(1));
      expect(find.text(reminderSheetStrings['remindEnableFailed']![1]), findsOneWidget);
      expect(find.text(reminderSheetStrings['remindSyncFailed']![1]), findsNothing);
      expect(find.text(reminderSheetStrings['remindStorageError']![1]), findsNothing);
    });

    testWidgets('web opt-in shows remindSyncFailed when token exists but topic sync fails', (tester) async {
      final env = _FakePushEnv(permission: 'default', token: 'tok_rem_fail');
      addTearDown(env.dispose);
      WebPushRepository.debugBatchWriter = (_, _, _, {bool isSetCount1 = false}) async {
        throw UnsupportedError('simulated worker failure');
      };

      final container = await _pumpReminderSheetOpener(tester, env: env);
      await tester.tap(find.byKey(const Key('remindEnableAndSaveBtn')));
      await tester.pumpAndSettle();

      expect(container.read(userRemindersProvider), hasLength(1));
      expect(find.text(reminderSheetStrings['remindSyncFailed']![1]), findsOneWidget);
      expect(find.text(reminderSheetStrings['remindEnableFailed']![1]), findsNothing);
    });

    testWidgets('web opt-in reconciles opt-out preferences changed while repo.enable awaits token',
        (tester) async {
      final enableGate = Completer<String?>();
      final env = _FakePushEnv(
        permission: 'default',
        token: null,
        onEnableAndGetToken: () => enableGate.future,
      );
      addTearDown(env.dispose);
      final writes = <Map<String, dynamic>>[];
      WebPushRepository.debugBatchWriter = (_, queueData, _, {bool isSetCount1 = false}) async {
        writes.add(Map<String, dynamic>.from(queueData));
      };

      final container = await _pumpReminderSheetOpener(tester, env: env);
      await tester.tap(find.byKey(const Key('remindEnableAndSaveBtn')));
      await tester.pump();

      // User disables notifications while repo.enable is still awaiting token creation.
      container.read(pushPrefsProvider.notifier).clearAll();
      enableGate.complete('tok_reconciled');
      await tester.pumpAndSettle();

      expect(writes, hasLength(1));
      expect(writes.single['want'], isEmpty);
      expect(writes.single['rem'], isEmpty);
      expect(env.quietCalls, isEmpty);
    });
  });

  group('P18-3a Clickable push inbox & chunk error surfacing (41bb7072 & b86903ae)', () {
    testWidgets('inbox cards show formatted Cairo timestamp and navigate to item.link on tap', (tester) async {
      final receivedAt = CairoTime.at(2026, 11, 6, 9 * 60 + 30).toUtc();
      final env = _FakePushEnv(
        items: [
          WebInboxItem(
            nid: 'n42',
            title: 'Liturgy update',
            body: 'Tomorrow at 8:00 AM',
            link: '/mass-schedule',
            receivedAt: receivedAt,
          ),
        ],
      );
      addTearDown(env.dispose);
      final installEnv = _MemInstallEnv();
      String? navigated;

      await tester.pumpWidget(_buildRouterApp(
        pushEnv: env,
        installEnv: installEnv,
        locale: const Locale('en'),
        now: CairoTime.at(2026, 11, 6, 12 * 60).toUtc(),
        home: const Scaffold(body: NotificationsPage(isWeb: true)),
        onRoute: (p) => navigated = p,
      ));
      await tester.pumpAndSettle();

      final card = find.byKey(const Key('webPushInboxItem-n42'));
      await tester.scrollUntilVisible(card, 300, scrollable: find.byType(Scrollable).last);
      await tester.pumpAndSettle();

      expect(card, findsOneWidget);
      expect(find.textContaining('9:30 AM'), findsOneWidget);

      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(navigated, '/mass-schedule');
      expect(find.text('MASS_SCHEDULE_DEST'), findsOneWidget);
    });

    testWidgets('surfaces notificationsSyncFailed snackbar when deferred web_push chunk fails to load',
        (tester) async {
      final env = _FakePushEnv(permission: 'granted');
      addTearDown(env.dispose);
      final installEnv = _MemInstallEnv();
      debugDeferredActionLoader = (source, load) async {
        throw StateError('Simulated chunk load error');
      };

      await tester.pumpWidget(_buildRouterApp(
        pushEnv: env,
        installEnv: installEnv,
        locale: const Locale('en'),
        now: CairoTime.at(2026, 11, 6, 12 * 60).toUtc(),
        home: const Scaffold(body: NotificationsPage(isWeb: true)),
      ));
      await tester.pumpAndSettle();

      final toggle = find.byType(Switch).first;
      await tester.scrollUntilVisible(toggle, 200, scrollable: find.byType(Scrollable).last);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(find.text(notificationsPageStrings['notificationsSyncFailed']![1]), findsOneWidget);
    });
  });

  group('CodeRabbit follow-up fixes (PR #396)', () {
    test('unsubscribeAll retains pending cleanup state and returns false when write fails', () async {
      var deleted = false;
      final env = _FakePushEnv(token: 'tok_keep_1');
      addTearDown(env.dispose);
      final failEnv = _DeleteTrackingPushEnv(env, onDelete: () => deleted = true);

      var failWrites = false;
      final repo = WebPushRepository(
        pushEnv: failEnv,
        bridge: failEnv,
        batchWriter: (_, _, _, {bool isSetCount1 = false}) async {
          if (failWrites) throw UnsupportedError('simulated write failure');
        },
      );
      addTearDown(repo.dispose);

      await repo.enable(vapidKey: 'vapid');
      final now = DateTime.now().toUtc();
      await repo.syncPreferences(
        prefs: PushPrefs(types: const {NotifyType.reminders}, updatedAt: now),
        reminders: [
          Reminder(
            eventKey: 'lit-sun',
            lead: 60,
            every: true,
            title: const {'ar': 'قداس', 'en': 'Liturgy'},
            startsAt: now.add(const Duration(days: 2)),
            createdAt: now,
          ),
        ],
        immediate: true,
      );
      expect(repo.syncedRem, isNotEmpty);

      failWrites = true;
      final ok = await repo.unsubscribeAll();
      expect(ok, isFalse);
      expect(deleted, isFalse);
      expect(repo.syncedToken, 'tok_keep_1');
      expect(repo.syncedRem, isNotEmpty);
      expect(repo.hasPendingSync, isTrue);
    });

    testWidgets('reminder sheet locks selection while saving and handles unmount before permission resolves',
        (tester) async {
      final permCompleter = Completer<String>();
      final env = _SlowPermPushEnv(permCompleter);
      addTearDown(env.dispose);

      final container = await _pumpReminderSheetOpener(tester, env: env);
      await tester.tap(find.byKey(const Key('remindEnableAndSaveBtn')));
      await tester.pump();

      // Lead RadioListTiles must be locked while _enabling is true
      final radios = tester.widgetList<RadioListTile<int>>(find.byType(RadioListTile<int>));
      expect(radios, isNotEmpty);
      for (final r in radios) {
        // ignore: deprecated_member_use
        expect(r.onChanged, isNull);
      }

      // Dismiss sheet before permission resolves -> must not throw, save, or show failure snackbar
      Navigator.of(tester.element(find.byKey(const Key('remindEnableAndSaveBtn')))).pop();
      await tester.pumpAndSettle();
      permCompleter.complete('granted');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(container.read(userRemindersProvider), isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('reminder sheet dismissed during deferred library load completes sync without enableFailed snackbar',
        (tester) async {
      final loadGate = Completer<void>();
      debugDeferredActionLoader = (_, load) async {
        await loadGate.future;
        await load();
      };
      addTearDown(() => debugDeferredActionLoader = null);

      final env = _FakePushEnv(permission: 'granted', token: 'tok_after_dismiss');
      addTearDown(env.dispose);
      final writes = <Map<String, dynamic>>[];
      WebPushRepository.debugBatchWriter = (_, queueData, _, {bool isSetCount1 = false}) async {
        writes.add(Map<String, dynamic>.from(queueData));
      };

      final container = await _pumpReminderSheetOpener(tester, env: env);
      await tester.tap(find.byKey(const Key('remindEnableAndSaveBtn')));
      await tester.pump();

      // Dismiss sheet while loadDeferredLibraryWithStaleReload is in flight.
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await tester.pumpAndSettle();
      loadGate.complete();
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(container.read(userRemindersProvider), isNotEmpty);
      expect(writes, hasLength(1));
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('reminder sheet validates selected lead against current pushSettingsProvider after permission prompt',
        (tester) async {
      final permCompleter = Completer<String>();
      final env = _SlowPermPushEnv(permCompleter);
      addTearDown(env.dispose);
      final installEnv = _MemInstallEnv();
      final now = CairoTime.at(2027, 1, 6, 8 * 60).toUtc();
      final startsAt = CairoTime.at(2027, 1, 7, 9 * 60).toUtc();
      final featuresCtrl = StreamController<FeatureSettings>();
      addTearDown(featuresCtrl.close);

      final initialFeatures = FeatureSettings.fromMap({
        'push': true,
        'pushVapidKey': 'test_vapid_key_01234567890123456789012345678901234567890123456789012345678901234567890123456789',
        'pushTypes': ['reminders'],
        'reminderLeads': [15, 60, 1440],
        'reminderDefaultLead': 60,
      });

      final router = GoRouter(
        initialLocation: '/notifications',
        routes: [
          GoRoute(
            path: '/notifications',
            builder: (_, _) => Scaffold(
              body: Builder(
                builder: (ctx) => FilledButton(
                  onPressed: () => showReminderSheet(
                    ctx,
                    eventKey: 'lit-sun',
                    occurrence: '2027-01-07',
                    title: const {'ar': 'قداس', 'en': 'Liturgy'},
                    startsAt: startsAt,
                    isWeb: true,
                  ),
                  child: const Text('OPEN_SHEET'),
                ),
              ),
            ),
          ),
        ],
      );

      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
          pushEnvProvider.overrideWithValue(env),
          webPushBridgeProvider.overrideWithValue(env),
          installEnvProvider.overrideWithValue(installEnv),
          featuresStreamProvider.overrideWithStream((_) => featuresCtrl.stream),
          nowProvider.overrideWith((_) => Stream.value(now)),
          connectivityProvider.overrideWith((_) => Stream.value(true)),
        ],
        child: MaterialApp.router(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          routerConfig: router,
        ),
      ));
      featuresCtrl.add(initialFeatures);
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(tester.element(find.text('OPEN_SHEET')));
      container.read(pushPrefsProvider.notifier).clearAll();
      await tester.pumpAndSettle();

      await tester.tap(find.text('OPEN_SHEET'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('remindEnableAndSaveBtn')));
      await tester.pumpAndSettle();

      // Default selected lead is 60; start enable+save
      await tester.tap(find.byKey(const Key('remindEnableAndSaveBtn')));
      await tester.pump();

      // Admin removes lead 60 while permission prompt is open
      featuresCtrl.add(FeatureSettings.fromMap({
        'push': true,
        'pushVapidKey': 'test_vapid_key_01234567890123456789012345678901234567890123456789012345678901234567890123456789',
        'pushTypes': ['reminders'],
        'reminderLeads': [15, 1440],
        'reminderDefaultLead': 15,
      }));
      await tester.pump();

      permCompleter.complete('granted');
      await tester.pumpAndSettle();

      // Lead 60 is no longer offered -> must NOT save a reminder with stale lead 60
      expect(container.read(userRemindersProvider), isEmpty);
    });

    test('raw FeatureSettings evaluates future meeting occurrences outside active staged hideMeetings preset', () {
      // Simulate planning WHILE the staged hideMeetings preset is currently active at `now`
      final nowDuringPreset = CairoTime.at(2026, 4, 8, 8 * 60).toUtc(); // Wed 8 Apr (inside Holy Week)
      final presetStart = CairoTime.at(2026, 4, 5, 0).toUtc(); // Sun 5 Apr
      final presetEnd = CairoTime.at(2026, 4, 12, 23 * 60 + 59).toUtc(); // Sun 12 Apr

      final rawFeatures = FeatureSettings.fromMap({
        'push': true,
        'pushTypes': ['reminders'],
        'seasonPreset': {
          'seasonId': 'hw-2026',
          'seasonKey': 'holy_week',
          'startsAt': presetStart.toIso8601String(),
          'endsAt': presetEnd.toIso8601String(),
          'options': [PresetOption.hideMeetings],
          'previous': {PresetPrev.meetings: true},
          'staged': const <String, dynamic>{},
        },
      });

      // Confirm evaluated-at-now features has meetings=false, while raw still has meetings=true
      expect(rawFeatures.effectiveAt(nowDuringPreset).enabled(Sections.meetings), isFalse);
      expect(rawFeatures.enabled(Sections.meetings), isTrue);

      final meeting = Meeting(
        id: 'youth',
        stage: 'youth',
        nameAr: 'اجتماع الشباب',
        nameEn: 'Youth Meeting',
        weekday: DateTime.friday,
        start: '19:00',
        end: '20:30',
        hallAr: 'القاعة',
        hallEn: 'Hall',
        notes: '',
        sample: false,
      );
      final occurrences = computeMeetingOccurrences([meeting], CairoTime.fromInstant(nowDuringPreset));
      final friApr10 = CairoTime.at(2026, 4, 10, 19 * 60).toUtc();
      final recurring = Reminder(
        eventKey: 'meeting-youth',
        lead: 30,
        every: true,
        title: const {'ar': 'اجتماع الشباب', 'en': 'Youth Meeting'},
        startsAt: friApr10,
        createdAt: nowDuringPreset,
      );

      final plan = planNotifications(
        now: nowDuringPreset,
        prefs: PushPrefs(types: const {NotifyType.reminders}, updatedAt: nowDuringPreset),
        features: rawFeatures,
        reminders: [recurring],
        verseConfig: DailyVerseConfig.defaults,
        verses: const [],
        liturgies: const [],
        meetings: occurrences,
        dayEvents: const [],
        cachedReadings: const {},
        computedFeasts: const [],
      );

      final scheduledDates = plan.map((n) => isoDate(CairoTime.fromInstant(n.scheduledAt))).toList();
      expect(scheduledDates, isNot(contains('2026-04-10')));
      expect(scheduledDates, contains('2026-04-17'));
    });

    test('isHolyWeekDate converts UTC instants to Cairo and planNotifications pauses during Holy Week', () {
      // 2026 Easter = Apr 12 -> Holy Week Apr 5..11 Cairo.
      expect(isHolyWeekDate(DateTime.utc(2026, 4, 4, 22, 30)), isTrue); // Apr 5 00:30 Cairo
      expect(isHolyWeekDate(DateTime.utc(2026, 4, 4, 21, 59)), isFalse); // Apr 4 23:59 Cairo
      expect(isHolyWeekDate(DateTime.utc(2026, 4, 11, 22, 30)), isFalse); // Apr 12 00:30 Cairo
      final now = CairoTime.at(2026, 4, 3, 8 * 60).toUtc();
      const satMeeting = Meeting(id: 'sat', stage: 'youth', nameAr: 'اجتماع السبت', nameEn: 'Sat', weekday: 6, start: '19:00', end: '20:30');
      const friMeeting = Meeting(id: 'fri', stage: 'youth', nameAr: 'اجتماع الجمعة', nameEn: 'Fri', weekday: 5, start: '19:00', end: '20:30');
      final occs = computeMeetingOccurrences([satMeeting, friMeeting], CairoTime.fromInstant(now));
      final plan = planNotifications(
        now: now, prefs: PushPrefs(types: const {NotifyType.reminders}, updatedAt: now),
        features: FeatureSettings.fromMap({'push': true, 'pushTypes': ['reminders']}),
        reminders: [
          Reminder(eventKey: 'meeting-fri', lead: 30, every: true, title: const {'ar': 'اجتماع الجمعة', 'en': 'Fri'}, startsAt: CairoTime.at(2026, 4, 10, 19 * 60).toUtc(), createdAt: now),
          Reminder(eventKey: 'meeting-sat', occurrence: '2026-04-11', lead: 15, every: false, title: const {'ar': 'اجتماع السبت', 'en': 'Sat'}, startsAt: CairoTime.at(2026, 4, 11, 19 * 60).toUtc(), createdAt: now),
        ],
        verseConfig: DailyVerseConfig.defaults, verses: const [], liturgies: const [],
        meetings: occs, dayEvents: const [], cachedReadings: const {}, computedFeasts: const [],
      );
      final dates = plan.map((n) => isoDate(CairoTime.fromInstant(n.scheduledAt))).toList();
      expect(dates, isNot(contains('2026-04-10')));
      expect(dates, isNot(contains('2026-04-11')));
      expect(dates, contains('2026-04-17'));
    });

    test('planNotifications reconciles moved meeting time before filtering active hideMeetings pause', () {
      final now = CairoTime.at(2026, 6, 1, 8 * 60).toUtc();
      // Meeting moved 19:00 -> 17:00 (inside hideMeetings window ending Jun 5 18:00 Cairo).
      const friMeeting = Meeting(id: 'fri', stage: 'youth', nameAr: 'اجتماع', nameEn: 'Fri', weekday: 5, start: '17:00', end: '18:30');
      final features = FeatureSettings.fromMap({
        'push': true, 'pushTypes': ['reminders'],
        'seasonPreset': {
          'seasonId': 'rev-1', 'seasonKey': 'revival_moses',
          'startsAt': CairoTime.at(2026, 6, 4, 0).toUtc().toIso8601String(),
          'endsAt': CairoTime.at(2026, 6, 5, 18 * 60).toUtc().toIso8601String(),
          'options': [PresetOption.hideMeetings], 'previous': {PresetPrev.meetings: true}, 'staged': const <String, dynamic>{},
        },
      });
      final occs = computeMeetingOccurrences([friMeeting], CairoTime.fromInstant(now));
      final plan = planNotifications(
        now: now, prefs: PushPrefs(types: const {NotifyType.reminders}, updatedAt: now),
        features: features,
        reminders: [Reminder(eventKey: 'meeting-fri', lead: 30, every: true, title: const {'ar': 'اجتماع', 'en': 'Fri'}, startsAt: CairoTime.at(2026, 6, 5, 19 * 60).toUtc(), createdAt: now)],
        verseConfig: DailyVerseConfig.defaults, verses: const [], liturgies: const [],
        meetings: occs, dayEvents: const [], cachedReadings: const {}, computedFeasts: const [],
      );
      final dates = plan.map((n) => isoDate(CairoTime.fromInstant(n.scheduledAt))).toList();
      expect(dates, isNot(contains('2026-06-05')));
      expect(dates, contains('2026-06-12'));
    });
  });
}

class _DeleteTrackingPushEnv extends _FakePushEnv {
  final _FakePushEnv _inner;
  final void Function() onDelete;
  _DeleteTrackingPushEnv(this._inner, {required this.onDelete}) : super(token: _inner.token);

  @override
  Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig}) async {
    onDelete();
    return _inner.deleteWebToken(firebaseConfig: firebaseConfig);
  }
}

class _SlowPermPushEnv extends _FakePushEnv {
  final Completer<String> _completer;
  _SlowPermPushEnv(this._completer) : super(permission: 'default', token: 'tok_slow');

  @override
  Future<String> requestPermission() async {
    final res = await _completer.future;
    _perm = res;
    return res;
  }
}
