import 'dart:async';
import 'dart:convert';

import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/core/web_push_bridge.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/data/web_push_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/deferred_action.dart';
import 'package:church_portal/ui/widgets/ics_download.dart';
import 'package:church_portal/ui/widgets/remind_me.dart';
import 'package:church_portal/ui/widgets/reminder_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestPushEnv implements PushEnv, WebPushBridge {
  @override
  final String permission;
  final Map<String, String> _storage;

  _TestPushEnv({
    this.permission = 'granted',
    Map<String, String>? initialStorage,
  }) : _storage = Map<String, String>.from(initialStorage ?? const {});

  @override
  bool get isSupported => true;
  @override
  Future<String> requestPermission() async => permission;
  @override
  Future<String> refreshPermission() async => permission;
  @override
  Future<bool> openSystemSettings() async => false;
  @override
  Future<bool> showLocalNotification(WebPushNotificationPayload payload) async => true;
  @override
  Future<String?> enableAndGetToken(WebPushTokenRequest request) async => 'tok_test_1';
  @override
  Future<String?> getWebToken(WebPushTokenRequest request) async => 'tok_test_1';
  @override
  Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig}) async => true;
  @override
  Future<bool> showSwTestNotification([
    WebPushTestNotificationPayload payload = (title: null, body: null, link: null),
  ]) async =>
      true;
  @override
  Future<List<WebInboxItem>> readInbox() async => const [];
  @override
  Future<bool> clearInbox() async => true;
  @override
  Future<bool> syncQuietHours(PushPrefs prefs) async => true;
  @override
  Stream<String> get deepLinks => const Stream.empty();
  @override
  Stream<WebInboxItem> get inboxEvents => const Stream.empty();
  @override
  String? readStorage(String key) => _storage[key];
  @override
  void writeStorage(String key, String value) => _storage[key] = value;
}

class _TestInstallEnv implements InstallEnv {
  final Map<String, Map<String, dynamic>> _store = {};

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
  Map<String, dynamic>? readJson(String key) => _store[key];
  @override
  void writeJson(String key, Map<String, dynamic> data) => _store[key] = Map<String, dynamic>.from(data);
  @override
  void remove(String key) => _store.remove(key);
}

Widget _buildSheetApp({
  required DateTime now,
  required PushSettings pushSettings,
  required _TestPushEnv pushEnv,
  required Widget Function(BuildContext context) builder,
  Locale locale = const Locale('ar'),
}) {
  final features = FeatureSettings.fromMap({
    'push': pushSettings.enabled,
    'pushVapidKey': pushSettings.vapidKey,
    'pushTypes': pushSettings.offered.map((t) => t.name).toList(),
    'reminderLeads': pushSettings.reminderLeads,
    'reminderDefaultLead': pushSettings.defaultLead,
  });
  return ProviderScope(
    key: UniqueKey(),
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      pushEnvProvider.overrideWithValue(pushEnv),
      webPushBridgeProvider.overrideWithValue(pushEnv),
      installEnvProvider.overrideWithValue(_TestInstallEnv()),
      featuresStreamProvider.overrideWithStream((_) => Stream.value(features)),
      pushSettingsProvider.overrideWithValue(pushSettings),
      nowProvider.overrideWith((_) => Stream.value(now)),
      connectivityProvider.overrideWith((_) => Stream.value(true)),
    ],
    child: MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Scaffold(body: Builder(builder: builder)),
    ),
  );
}

void main() {
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await RemindMeButton.preloadSheetForTest();
    await preloadReminderSheetWebPushForTest();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    WebPushRepository.debugBatchWriter = null;
    debugDeferredActionLoader = null;
    debugOnIcsDownload = null;
    debugCalendarIsWeb = null;
  });

  group('Web 40-min lead window vs past labels', () {
    testWidgets('distinguishes future <40-min Web leads from truly past leads and shows Web-window notice',
        (tester) async {
      final now = CairoTime.at(2026, 11, 6, 12 * 60).toUtc();
      // Event starts in 45 min (12:45 Cairo):
      // - lead 60 -> fires at 11:45 (past)
      // - lead 30 -> fires at 12:15 (future, +15m < 40m -> webTooSoon)
      // - lead 15 -> fires at 12:30 (future, +30m < 40m -> webTooSoon)
      final startsAt = CairoTime.at(2026, 11, 6, 12 * 60 + 45).toUtc();
      final env = _TestPushEnv();

      await tester.pumpWidget(_buildSheetApp(
        now: now,
        pushEnv: env,
        pushSettings: const PushSettings(
          enabled: true,
          offered: [NotifyType.reminders],
          reminderLeads: [15, 30, 60],
          defaultLead: 30,
        ),
        builder: (ctx) => FilledButton(
          onPressed: () => showReminderSheet(
            ctx,
            eventKey: 'lit-fri',
            title: const {'ar': 'قداس الجمعة', 'en': 'Friday Liturgy'},
            startsAt: startsAt,
            isWeb: true,
          ),
          child: const Text('OPEN'),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      // Only lead 60 is genuinely past -> exactly 1 remindLeadPast label.
      expect(find.text(reminderSheetStrings['remindLeadPast']![0]), findsOneWidget);
      // Leads 15 and 30 are future inside the 40-min Web window -> 2 remindLeadWebTooSoon labels with BiDi-isolated 40.
      final webTooSoonLabel = reminderSheetStrings['remindLeadWebTooSoon']![0];
      expect(webTooSoonLabel, contains('\u206640\u2069'));
      expect(find.text(webTooSoonLabel), findsNWidgets(2));

      // Bottom notice explains the 40-min Web window rather than claiming all times passed.
      final webWindowNotice = reminderSheetStrings['remindNoLeadWebWindow']![0];
      expect(webWindowNotice, contains('\u206640\u2069'));
      expect(find.text(webWindowNotice), findsOneWidget);
      expect(find.text(reminderSheetStrings['remindNoLeadLeft']![0]), findsNothing);
    });

    testWidgets('shows remindNoLeadLeft when every lead is genuinely past', (tester) async {
      final now = CairoTime.at(2026, 11, 6, 12 * 60).toUtc();
      // Event starts in 10 min (12:10 Cairo): leads [15, 30, 60] are all genuinely past.
      final startsAt = CairoTime.at(2026, 11, 6, 12 * 60 + 10).toUtc();
      final env = _TestPushEnv();

      await tester.pumpWidget(_buildSheetApp(
        now: now,
        pushEnv: env,
        pushSettings: const PushSettings(
          enabled: true,
          offered: [NotifyType.reminders],
          reminderLeads: [15, 30, 60],
          defaultLead: 15,
        ),
        builder: (ctx) => FilledButton(
          onPressed: () => showReminderSheet(
            ctx,
            eventKey: 'lit-fri',
            title: const {'ar': 'قداس الجمعة', 'en': 'Friday Liturgy'},
            startsAt: startsAt,
            isWeb: true,
          ),
          child: const Text('OPEN'),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      expect(find.text(reminderSheetStrings['remindLeadPast']![0]), findsNWidgets(3));
      expect(find.text(reminderSheetStrings['remindLeadWebTooSoon']![0]), findsNothing);
      expect(find.text(reminderSheetStrings['remindNoLeadLeft']![0]), findsOneWidget);
      expect(find.text(reminderSheetStrings['remindNoLeadWebWindow']![0]), findsNothing);
    });
  });

  group('Web Save awaits topic sync and surfaces failures', () {
    _TestPushEnv syncedEnv() => _TestPushEnv(
          permission: 'granted',
          initialStorage: {
            webPushStorageKey: jsonEncode({
              'syncedToken': 'tok_active_1',
              'syncedWant': <String>[],
              'syncedRem': <String>[],
              'pendingSync': false,
            }),
          },
        );

    Future<ProviderContainer> openActiveWebSheet(
      WidgetTester tester, {
      required _TestPushEnv env,
    }) async {
      final now = CairoTime.at(2026, 11, 6, 8 * 60).toUtc();
      final startsAt = CairoTime.at(2026, 11, 7, 9 * 60).toUtc();
      await tester.pumpWidget(_buildSheetApp(
        now: now,
        pushEnv: env,
        pushSettings: const PushSettings(
          enabled: true,
          vapidKey: 'test_vapid_key_012345678901234567890123456789012345678901234567890123456789',
          offered: [NotifyType.reminders],
          reminderLeads: [15, 60, 1440],
          defaultLead: 60,
        ),
        builder: (ctx) => FilledButton(
          onPressed: () => showReminderSheet(
            ctx,
            eventKey: 'lit-sun',
            occurrence: '2026-11-07',
            title: const {'ar': 'قداس الأحد', 'en': 'Sunday Liturgy'},
            startsAt: startsAt,
            isWeb: true,
          ),
          child: const Text('OPEN'),
        ),
      ));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(tester.element(find.text('OPEN')));
      final nowSub = container.listen(nowProvider, (_, _) {});
      addTearDown(nowSub.close);
      container.read(pushPrefsProvider.notifier).toggleType(NotifyType.reminders);
      await tester.pumpAndSettle();

      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('awaits immediate sync with loading state and shows remindSyncFailed when sync returns false',
        (tester) async {
      final gate = Completer<void>();
      var batchCalls = 0;
      WebPushRepository.debugBatchWriter = (_, _, _, {bool isSetCount1 = false}) async {
        batchCalls++;
        await gate.future;
        throw StateError('simulated network failure');
      };

      final container = await openActiveWebSheet(tester, env: syncedEnv());
      final saveFinder = find.widgetWithText(FilledButton, reminderSheetStrings['remindSaveButton']![0]);
      await tester.ensureVisible(saveFinder);
      await tester.tap(saveFinder);
      await tester.pump(const Duration(milliseconds: 10));

      // While in-flight: local reminder is saved, sync was triggered immediately, and spinner is visible.
      expect(container.read(userRemindersProvider), hasLength(1));
      expect(batchCalls, 1);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();

      // Sheet popped and Arabic remindSyncFailed snackbar is displayed.
      expect(find.text(reminderSheetStrings['remindSheetTitle']![0]), findsNothing);
      expect(find.text(reminderSheetStrings['remindSyncFailed']![0]), findsOneWidget);
    });

    testWidgets('shows remindSyncFailed when Web Push sync throws during deferred load', (tester) async {
      debugDeferredActionLoader = (_, _) => Future<void>.error(StateError('chunk failed'));
      WebPushRepository.debugBatchWriter = (_, _, _, {bool isSetCount1 = false}) async {};

      final container = await openActiveWebSheet(tester, env: syncedEnv());
      final saveFinder = find.widgetWithText(FilledButton, reminderSheetStrings['remindSaveButton']![0]);
      await tester.ensureVisible(saveFinder);
      await tester.tap(saveFinder);
      await tester.pumpAndSettle();

      expect(container.read(userRemindersProvider), hasLength(1));
      expect(find.text(reminderSheetStrings['remindSheetTitle']![0]), findsNothing);
      expect(find.text(reminderSheetStrings['remindSyncFailed']![0]), findsOneWidget);
    });

    testWidgets('closes cleanly without failure snackbar when immediate sync succeeds', (tester) async {
      final written = <Map<String, dynamic>>[];
      WebPushRepository.debugBatchWriter = (_, queueData, _, {bool isSetCount1 = false}) async {
        written.add(Map<String, dynamic>.from(queueData));
      };

      final container = await openActiveWebSheet(tester, env: syncedEnv());
      final saveFinder = find.widgetWithText(FilledButton, reminderSheetStrings['remindSaveButton']![0]);
      await tester.ensureVisible(saveFinder);
      await tester.tap(saveFinder);
      await tester.pumpAndSettle();

      expect(container.read(userRemindersProvider), hasLength(1));
      expect(written, hasLength(1));
      expect(written.single['rem'], 'web_rem_lit-sun_20261107_60_ar');
      expect(find.text(reminderSheetStrings['remindSyncFailed']![0]), findsNothing);
    });
  });

  group('Cross-platform calendar export, metadata threading, and leadMinutes', () {
    testWidgets('native Android (isWeb: false) exposes >=48dp Google Calendar with metadata and hides Web-only controls',
        (tester) async {
      final launched = <String>[];
      const urlChannel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(urlChannel, (call) async {
        final args = call.arguments;
        if (args is Map && args['url'] is String) launched.add(args['url'] as String);
        return true;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(urlChannel, null));

      final now = CairoTime.at(2026, 11, 6, 8 * 60).toUtc();
      final startsAt = CairoTime.at(2026, 11, 6, 10 * 60).toUtc();
      final endsAt = CairoTime.at(2026, 11, 6, 12 * 60).toUtc();

      await tester.pumpWidget(_buildSheetApp(
        now: now,
        pushEnv: _TestPushEnv(),
        pushSettings: const PushSettings(enabled: true, offered: [NotifyType.reminders]),
        builder: (ctx) => FilledButton(
          onPressed: () => showReminderSheet(
            ctx,
            eventKey: 'lit-fri',
            title: const {'ar': 'قداس الجمعة', 'en': 'Friday Liturgy'},
            startsAt: startsAt,
            endsAt: endsAt,
            recurring: true,
            location: 'الكنيسة الكبيرة — كنيسة القديسين مكسيموس ودوماديوس',
            description: 'https://maximos-domadios-church.web.app/mass-schedule?highlight=lit-fri',
            isWeb: false,
          ),
          child: const Text('OPEN'),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      // Web-only delay notice and .ics download are hidden on native Android.
      expect(find.text(reminderSheetStrings['remindWebDelayNotice']![0]), findsNothing);
      expect(find.text(reminderSheetStrings['remindDownloadIcs']![0]), findsNothing);

      // Google Calendar button is visible and meets >= 48x48dp in RTL.
      final gCalBtn = find.widgetWithText(OutlinedButton, reminderSheetStrings['remindGoogleCalendar']![0]);
      expect(gCalBtn, findsOneWidget);
      final gCalSize = tester.getSize(gCalBtn);
      expect(gCalSize.height, greaterThanOrEqualTo(48));
      expect(gCalSize.width, greaterThanOrEqualTo(48));

      // Toggle recurring and tap Google Calendar.
      await tester.ensureVisible(find.text(reminderSheetStrings['remindOccurrenceEvery']![0]));
      await tester.tap(find.text(reminderSheetStrings['remindOccurrenceEvery']![0]));
      await tester.pumpAndSettle();

      await tester.ensureVisible(gCalBtn);
      await tester.tap(gCalBtn);
      await tester.pump();

      expect(launched, hasLength(1));
      final uri = Uri.parse(launched.single);
      expect(uri.queryParameters['location'], 'الكنيسة الكبيرة — كنيسة القديسين مكسيموس ودوماديوس');
      expect(uri.queryParameters['details'], 'https://maximos-domadios-church.web.app/mass-schedule?highlight=lit-fri');
      expect(uri.queryParameters['recur'], 'RRULE:FREQ=WEEKLY;BYDAY=FR');
    });

    testWidgets('Web sheet threads location, description, and selected leadMinutes into .ics and meets >=48dp sizing',
        (tester) async {
      final downloaded = <({String content, String filename})>[];
      debugOnIcsDownload = (content, filename) => downloaded.add((content: content, filename: filename));

      final now = CairoTime.at(2026, 11, 6, 8 * 60).toUtc();
      final startsAt = CairoTime.at(2026, 11, 7, 9 * 60).toUtc();
      final endsAt = CairoTime.at(2026, 11, 7, 11 * 60).toUtc();

      await tester.pumpWidget(_buildSheetApp(
        now: now,
        pushEnv: _TestPushEnv(),
        pushSettings: const PushSettings(
          enabled: true,
          offered: [NotifyType.reminders],
          reminderLeads: [15, 60, 1440],
          defaultLead: 60,
        ),
        builder: (ctx) => FilledButton(
          onPressed: () => showReminderSheet(
            ctx,
            eventKey: 'lit-sat',
            title: const {'ar': 'قداس السبت', 'en': 'Saturday Liturgy'},
            startsAt: startsAt,
            endsAt: endsAt,
            recurring: true,
            location: 'مذبح الأنبا موسى',
            description: 'https://maximos-domadios-church.web.app/mass-schedule?highlight=lit-sat',
            isWeb: true,
          ),
          child: const Text('OPEN'),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();

      final gCalBtn = find.widgetWithText(OutlinedButton, reminderSheetStrings['remindGoogleCalendar']![0]);
      final icsBtn = find.widgetWithText(OutlinedButton, reminderSheetStrings['remindDownloadIcs']![0]);
      expect(tester.getSize(gCalBtn).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(icsBtn).height, greaterThanOrEqualTo(48));

      await tester.ensureVisible(find.text(reminderSheetStrings['remindOccurrenceEvery']![0]));
      await tester.tap(find.text(reminderSheetStrings['remindOccurrenceEvery']![0]));
      await tester.pumpAndSettle();

      await tester.ensureVisible(icsBtn);
      await tester.tap(icsBtn);
      await tester.pump();

      expect(downloaded, hasLength(1));
      final unfolded = downloaded.single.content.replaceAll('\r\n ', '');
      expect(unfolded, contains('BEGIN:VTIMEZONE\r\n'));
      expect(unfolded, contains('TZID:Africa/Cairo\r\n'));
      expect(unfolded, contains('TRIGGER:-PT60M\r\n'));
      expect(unfolded, contains('LOCATION:مذبح الأنبا موسى\r\n'));
      expect(unfolded, contains('DESCRIPTION:https://maximos-domadios-church.web.app/mass-schedule?highlight=lit-sat\r\n'));
    });

    test('exportCalendarEventDeferred honors custom leadMinutes and defaults to 15', () async {
      final downloaded = <({String content, String filename})>[];
      debugOnIcsDownload = (content, filename) => downloaded.add((content: content, filename: filename));
      debugCalendarIsWeb = true;

      final startsAt = CairoTime.at(2026, 11, 7, 9 * 60).toUtc();

      await exportCalendarEventDeferred(
        uid: 'lit-default@maximos-domadios',
        title: 'قداس السبت',
        startsAt: startsAt,
        filename: 'lit_default.ics',
      );
      await exportCalendarEventDeferred(
        uid: 'lit-custom@maximos-domadios',
        title: 'قداس السبت',
        startsAt: startsAt,
        leadMinutes: 60,
        filename: 'lit_custom.ics',
      );

      expect(downloaded, hasLength(2));
      expect(downloaded[0].content, contains('TRIGGER:-PT15M\r\n'));
      expect(downloaded[1].content, contains('TRIGGER:-PT60M\r\n'));
    });

    testWidgets('liturgyCalendarData preserves season and highlight query parameters', _testLiturgyCalendarDataPreservesQuery);

    testWidgets('LiturgyCard preserves query params and updates reminder location reactively', _testLiturgyCardReminderReactiveLocation);
  });
}

Future<void> _testLiturgyCalendarDataPreservesQuery(WidgetTester tester) async {
  const seasonal = Liturgy(
    id: 'lit-seasonal',
    type: 'mass',
    nameAr: 'قداس العيد',
    nameEn: 'Feast Liturgy',
    weekday: 5,
    start: '08:00',
    end: '10:00',
    seasonKey: 'nativity',
  );
  final startsAt = CairoTime.at(2026, 11, 6, 8 * 60).toUtc();
  final endsAt = CairoTime.at(2026, 11, 6, 10 * 60).toUtc();
  final urls = <String>[];

  for (final locale in const [Locale('ar'), Locale('en')]) {
    await tester.pumpWidget(MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Builder(builder: (ctx) {
        final data = liturgyCalendarData(
          ctx,
          seasonal,
          schedule: (startsAt: startsAt, endsAt: endsAt, recurUntil: null),
          target: (location: 'الكنيسة الكبرى', path: '/mass-schedule?season=1&highlight=lit-seasonal'),
        );
        urls.add(data.description);
        return const SizedBox.shrink();
      }),
    ));
    await tester.pump();
  }

  expect(urls, [
    'https://maximos-domadios-church.web.app/mass-schedule?season=1&highlight=lit-seasonal',
    'https://maximos-domadios-church.web.app/mass-schedule?season=1&highlight=lit-seasonal&lang=en',
  ]);
}

Future<void> _testLiturgyCardReminderReactiveLocation(WidgetTester tester) async {
  final now = CairoTime.at(2026, 11, 5, 10 * 60).toUtc();
  const seasonal = Liturgy(
    id: 'lit-seasonal',
    type: 'mass',
    nameAr: 'قداس العيد',
    nameEn: 'Feast Liturgy',
    weekday: 5,
    start: '08:00',
    end: '10:00',
    placeAr: 'الكنيسة الكبرى',
    seasonKey: 'nativity',
  );
  final settingsCtrl = StreamController<ChurchSettings>();
  final featuresCtrl = StreamController<FeatureSettings>();
  addTearDown(() async {
    await settingsCtrl.close();
    await featuresCtrl.close();
  });

  await tester.pumpWidget(ProviderScope(
    key: UniqueKey(),
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      settingsProvider.overrideWithStream((_) => settingsCtrl.stream),
      featuresStreamProvider.overrideWithStream((_) => featuresCtrl.stream),
      seasonsProvider.overrideWith((_) => Stream.value(const <Season>[])),
      nowProvider.overrideWith((_) => Stream.value(now)),
      connectivityProvider.overrideWith((_) => Stream.value(true)),
    ],
    child: MaterialApp(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(const Locale('ar')),
      home: const Scaffold(body: LiturgyCard(liturgy: seasonal)),
    ),
  ));
  await tester.pumpAndSettle();

  RemindMeButton currentBtn() => tester.widget<RemindMeButton>(find.byType(RemindMeButton));

  expect(
    currentBtn().description,
    'https://maximos-domadios-church.web.app/mass-schedule?season=1&highlight=lit-seasonal',
  );
  expect(currentBtn().location, 'الكنيسة الكبرى');

  // Settings resolve after cold start: church name and address appear in location.
  settingsCtrl.add(const ChurchSettings(
    nameAr: 'كنيسة مكسيموس',
    nameEn: 'St. Maximos Church',
    addressAr: 'العصافرة',
    addressEn: 'Asafra',
  ));
  await tester.pumpAndSettle();
  expect(currentBtn().location, contains('الكنيسة الكبرى'));
  expect(currentBtn().location, contains('كنيسة مكسيموس'));
  expect(currentBtn().location, contains('العصافرة'));

  // Contact info switched off: church name/address are omitted while place remains.
  featuresCtrl.add(FeatureSettings.fromMap(const {
    'sections': {'contactInfo': false},
  }));
  await tester.pumpAndSettle();
  expect(currentBtn().location, 'الكنيسة الكبرى');
}
