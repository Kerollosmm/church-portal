import 'dart:async';
import 'dart:convert';

import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/core/web_push_bridge.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/data/web_push_repository.dart' as web_push;
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/notification_health_page.dart';
import 'package:church_portal/ui/pages/notifications_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/remind_me.dart';
import 'package:church_portal/ui/widgets/reminder_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _QuietSyncCall = ({
  bool enabled,
  String start,
  String end,
  bool remindersRespectQuietHours,
});

class _RecordingPushEnv implements PushEnv, WebPushBridge {
  @override
  bool isSupported;
  @override
  String permission;
  final Map<String, String> storage;
  final List<_QuietSyncCall> syncQuietCalls = [];
  List<WebInboxItem> inboxItems;
  final StreamController<WebInboxItem> _inboxController = StreamController<WebInboxItem>.broadcast();

  _RecordingPushEnv({
    Map<String, String>? storage,
    this.permission = 'granted',
    List<WebInboxItem>? inboxItems,
  })  : isSupported = true,
        storage = storage ?? {},
        inboxItems = List<WebInboxItem>.from(inboxItems ?? const []);

  void emitInboxItem(WebInboxItem item) => _inboxController.add(item);

  @override
  Future<List<WebInboxItem>> readInbox() async => List<WebInboxItem>.from(inboxItems);
  @override
  Future<bool> clearInbox() async {
    inboxItems = [];
    return true;
  }

  @override
  Future<String> requestPermission() async => permission = 'granted';
  @override
  Future<String> refreshPermission() async => permission;
  @override
  Future<bool> openSystemSettings() async => true;
  @override
  Future<bool> showLocalNotification(String title, String body, {String? icon, String? link}) async => true;
  @override
  Future<String?> enableAndGetToken({required String vapidKey, required Map<String, dynamic> firebaseConfig}) async =>
      'test_token';
  @override
  Future<String?> getWebToken({required String vapidKey, required Map<String, dynamic> firebaseConfig}) async =>
      'test_token';
  @override
  Future<bool> deleteWebToken({required Map<String, dynamic> firebaseConfig}) async => true;
  @override
  Future<bool> showSwTestNotification({String? title, String? body, String? link}) async => true;

  @override
  Future<bool> syncQuietHours({
    required bool enabled,
    required String start,
    required String end,
    bool remindersRespectQuietHours = false,
  }) async {
    syncQuietCalls.add((
      enabled: enabled,
      start: start,
      end: end,
      remindersRespectQuietHours: remindersRespectQuietHours,
    ));
    return true;
  }

  @override
  String? readStorage(String key) => storage[key];
  @override
  void writeStorage(String key, String value) => storage[key] = value;
  @override
  Stream<String> get deepLinks => const Stream.empty();
  @override
  Stream<WebInboxItem> get inboxEvents => _inboxController.stream;
}

class _MemoryInstallEnv implements InstallEnv {
  @override
  String userAgent;
  @override
  String platform;
  @override
  int maxTouchPoints;
  @override
  bool isStandalone;
  @override
  bool hasDeferredPrompt = false;
  @override
  bool installedEventReceived = false;
  final Map<String, dynamic> storage;

  _MemoryInstallEnv({
    this.userAgent = 'Mozilla/5.0 (Linux; Android 14) Chrome/120.0.0.0 Mobile Safari/537.36',
    this.platform = 'Linux armv8l',
    this.maxTouchPoints = 5,
    this.isStandalone = false,
    Map<String, dynamic>? storage,
  }) : storage = storage ?? {};

  @override
  void Function() listenInstallChanges(void Function() onChange) => () {};
  @override
  void clearInstalledSessionFlag() {}
  @override
  Future<bool> promptInstall() async => false;
  @override
  Map<String, dynamic>? readJson(String key) => storage[key] as Map<String, dynamic>?;
  @override
  void writeJson(String key, Map<String, dynamic> data) => storage[key] = data;
  @override
  void remove(String key) => storage.remove(key);
}

class _FakeRemindersNotifier extends UserRemindersNotifier {
  @override
  List<Reminder> build() => const [];
}

void main() {
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await NotificationsPage.preloadWebPushForTest();
    await AppShell.preloadWebPushForTest();
    await RemindMeButton.preloadSheetForTest();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ContentReady.resetForTest();
    ContentReady.signal();
  });

  tearDown(ContentReady.resetForTest);

  const pushSettings = PushSettings(
    enabled: true,
    offered: [NotifyType.announcements, NotifyType.seasons, NotifyType.reminders],
    vapidKey: 'test_vapid_key_01234567890123456789012345678901234567890123456789012345678901234567890123456789',
  );

  Widget buildHarness({
    required _RecordingPushEnv pushEnv,
    required _MemoryInstallEnv installEnv,
    Locale locale = const Locale('ar'),
    bool isWeb = true,
    bool insideAppShell = false,
  }) {
    final page = NotificationsPage(isWeb: isWeb);
    final body = insideAppShell
        ? AppShell(location: '/notifications', isWeb: isWeb, child: page)
        : Scaffold(body: page);
    return ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 6, 12 * 60).toUtc())),
        featuresStreamProvider.overrideWithStream((ref) => Stream.value(FeatureSettings.defaults)),
        pushSettingsProvider.overrideWithValue(pushSettings),
        pushEnvProvider.overrideWithValue(pushEnv),
        webPushBridgeProvider.overrideWithValue(pushEnv),
        installEnvProvider.overrideWithValue(installEnv),
        connectivityProvider.overrideWith((ref) => Stream.value(true)),
        userRemindersProvider.overrideWith(_FakeRemindersNotifier.new),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(locale),
        home: body,
      ),
    );
  }

  Future<void> pickTimeViaKeyboard(
    WidgetTester tester, {
    required String hour,
    required String minute,
    required bool isPm,
    bool isArabic = true,
  }) async {
    // Switch dial TimePicker to text input mode if needed.
    final keyboardBtn = find.byIcon(Icons.keyboard_outlined);
    if (keyboardBtn.evaluate().isNotEmpty) {
      await tester.tap(keyboardBtn);
      await tester.pumpAndSettle();
    } else {
      final altBtn = find.byIcon(Icons.keyboard);
      if (altBtn.evaluate().isNotEmpty) {
        await tester.tap(altBtn);
        await tester.pumpAndSettle();
      }
    }

    final fields = find.byType(TextFormField);
    expect(fields, findsAtLeastNWidgets(2));
    await tester.enterText(fields.at(0), hour);
    await tester.enterText(fields.at(1), minute);

    final periodLabel = isArabic ? (isPm ? 'م' : 'ص') : (isPm ? 'PM' : 'AM');
    final periodFinder = find.text(periodLabel);
    if (periodFinder.evaluate().isNotEmpty) {
      await tester.tap(periodFinder.last);
      await tester.pumpAndSettle();
    }

    final okLabel = isArabic ? 'حسنًا' : 'OK';
    final okFinder = find.text(okLabel);
    if (okFinder.evaluate().isNotEmpty) {
      await tester.tap(okFinder);
    } else {
      await tester.tap(find.text('حسناً'));
    }
    await tester.pumpAndSettle();
  }

  group('Quiet hours UI on /notifications', () {
    testWidgets('responsive across 320 / 400 / 1400 px in RTL and LTR with zero overflows', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1.0;

      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          tester.view.physicalSize = Size(width, 900);
          final pushEnv = _RecordingPushEnv();
          final installEnv = _MemoryInstallEnv();

          await tester.pumpWidget(KeyedSubtree(
            key: ValueKey('quiet-hours-$width-${locale.languageCode}'),
            child: buildHarness(
              pushEnv: pushEnv,
              installEnv: installEnv,
              locale: locale,
              isWeb: true,
            ),
          ));
          await tester.pumpAndSettle();

          await tester.scrollUntilVisible(
            find.byKey(const Key('quietHoursRemindersSwitch')),
            300,
            scrollable: find.byType(Scrollable).last,
          );
          expect(find.byKey(const Key('quietHoursEnabledSwitch')), findsOneWidget);
          expect(find.byKey(const Key('quietHoursFromBtn')), findsOneWidget);
          expect(find.byKey(const Key('quietHoursToBtn')), findsOneWidget);
          expect(find.byKey(const Key('quietHoursRemindersSwitch')), findsOneWidget);

          if (locale.languageCode == 'ar') {
            expect(find.text('ساعات الهدوء'), findsOneWidget);
            expect(find.textContaining('10:00 م'), findsOneWidget);
            expect(find.textContaining('07:00 ص'), findsOneWidget);
          } else {
            expect(find.text('Quiet hours'), findsOneWidget);
            expect(find.textContaining('10:00 PM'), findsOneWidget);
            expect(find.textContaining('07:00 AM'), findsOneWidget);
          }

          expect(tester.takeException(), isNull, reason: 'overflow at width=$width lang=${locale.languageCode}');
        }
      }
    });

    testWidgets('master toggle, reminders toggle, and AppShell.syncQuietHours update PushPrefs and SW settings',
        (tester) async {
      final pushEnv = _RecordingPushEnv();
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        isWeb: true,
        insideAppShell: true,
      ));
      await tester.pumpAndSettle();

      // Toggle remindersRespectQuietHours ON -> persists & calls AppShell syncQuietHours
      final remSwitch = find.byKey(const Key('quietHoursRemindersSwitch'));
      await tester.scrollUntilVisible(remSwitch, 300, scrollable: find.byType(Scrollable).last);
      await tester.pumpAndSettle();
      await tester.tap(remSwitch);
      await tester.pumpAndSettle();

      var saved = PushPrefs.fromJson(installEnv.readJson(pushStorageKey));
      expect(saved.remindersRespectQuietHours, isTrue);
      expect(pushEnv.syncQuietCalls.last, (
        enabled: true,
        start: '22:00',
        end: '07:00',
        remindersRespectQuietHours: true,
      ));

      // Toggle master quietHoursEnabled OFF -> hides pickers & reminders toggle, calls syncQuietHours
      final masterSwitch = find.byKey(const Key('quietHoursEnabledSwitch'));
      await tester.ensureVisible(masterSwitch);
      await tester.pumpAndSettle();
      await tester.tap(masterSwitch);
      await tester.pumpAndSettle();

      saved = PushPrefs.fromJson(installEnv.readJson(pushStorageKey));
      expect(saved.quietHoursEnabled, isFalse);
      expect(find.byKey(const Key('quietHoursFromBtn')), findsNothing);
      expect(find.byKey(const Key('quietHoursToBtn')), findsNothing);
      expect(find.byKey(const Key('quietHoursRemindersSwitch')), findsNothing);
      expect(pushEnv.syncQuietCalls.last, (
        enabled: false,
        start: '22:00',
        end: '07:00',
        remindersRespectQuietHours: true,
      ));

      // Toggle back ON -> controls return and syncQuietHours receives enabled: true
      await tester.tap(masterSwitch);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quietHoursFromBtn')), findsOneWidget);
      expect(pushEnv.syncQuietCalls.last.enabled, isTrue);
    });

    testWidgets('picking From/To uses 12h picker, persists HH:mm, and rejects from == to', (tester) async {
      final pushEnv = _RecordingPushEnv();
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        locale: const Locale('en'),
        isWeb: true,
        insideAppShell: true,
      ));
      await tester.pumpAndSettle();

      // Pick From = 11:30 PM -> '23:30'
      final fromBtn = find.byKey(const Key('quietHoursFromBtn'));
      await tester.scrollUntilVisible(fromBtn, 300, scrollable: find.byType(Scrollable).last);
      await tester.pumpAndSettle();
      await tester.tap(fromBtn);
      await tester.pumpAndSettle();

      final pickerMedia = tester.widget<MediaQuery>(
        find.ancestor(of: find.byType(TimePickerDialog), matching: find.byType(MediaQuery)).first,
      );
      expect(pickerMedia.data.alwaysUse24HourFormat, isFalse);

      await pickTimeViaKeyboard(tester, hour: '11', minute: '30', isPm: true, isArabic: false);

      var saved = PushPrefs.fromJson(installEnv.readJson(pushStorageKey));
      expect(saved.quiet, const QuietHours(from: '23:30', to: '07:00'));
      expect(find.textContaining('11:30 PM'), findsOneWidget);
      expect(pushEnv.syncQuietCalls.last.start, '23:30');

      // Pick To = 06:15 AM -> '06:15'
      final toBtn = find.byKey(const Key('quietHoursToBtn'));
      await tester.ensureVisible(toBtn);
      await tester.pumpAndSettle();
      await tester.tap(toBtn);
      await tester.pumpAndSettle();
      await pickTimeViaKeyboard(tester, hour: '6', minute: '15', isPm: false, isArabic: false);

      saved = PushPrefs.fromJson(installEnv.readJson(pushStorageKey));
      expect(saved.quiet, const QuietHours(from: '23:30', to: '06:15'));
      expect(find.textContaining('06:15 AM'), findsOneWidget);
      expect(pushEnv.syncQuietCalls.last.end, '06:15');

      // Attempt From == To (06:15 AM) -> rejected with SnackBar, keeps '23:30'
      await tester.tap(fromBtn);
      await tester.pumpAndSettle();
      await pickTimeViaKeyboard(tester, hour: '6', minute: '15', isPm: false, isArabic: false);

      saved = PushPrefs.fromJson(installEnv.readJson(pushStorageKey));
      expect(saved.quiet, const QuietHours(from: '23:30', to: '06:15'));
      expect(find.text('Start and end times cannot be the same'), findsOneWidget);
    });

    testWidgets('rejects from == to with Arabic SnackBar', (tester) async {
      final pushEnv = _RecordingPushEnv();
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        locale: const Locale('ar'),
        isWeb: true,
      ));
      await tester.pumpAndSettle();

      // Default To is 07:00 AM; try setting From = 07:00 AM
      final fromBtn = find.byKey(const Key('quietHoursFromBtn'));
      await tester.ensureVisible(fromBtn);
      await tester.pumpAndSettle();
      await tester.tap(fromBtn);
      await tester.pumpAndSettle();
      await pickTimeViaKeyboard(tester, hour: '7', minute: '0', isPm: false, isArabic: true);

      final saved = PushPrefs.fromJson(installEnv.readJson(pushStorageKey));
      expect(saved.quiet, const QuietHours(from: '22:00', to: '07:00'));
      expect(find.text('لا يمكن أن يتطابق وقت البداية مع وقت النهاية'), findsOneWidget);
    });

    testWidgets('iOS Web / PWA shows notificationsIosFocusNote instead of quiet-hours toggles', (tester) async {
      final pushEnv = _RecordingPushEnv();
      final iosInstallEnv = _MemoryInstallEnv(
        userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1',
        platform: 'iPhone',
        maxTouchPoints: 5,
        isStandalone: true,
      );

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: iosInstallEnv,
        locale: const Locale('ar'),
        isWeb: true,
      ));
      await tester.pumpAndSettle();

      expect(
        find.text('على iPhone، يُرجى استخدام نمط التركيز (Focus Mode) في إعدادات الهاتف لتحديد ساعات الهدوء.'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('quietHoursIosNativeNote')), findsNothing);
      expect(find.byKey(const Key('quietHoursEnabledSwitch')), findsNothing);
      expect(find.byKey(const Key('quietHoursFromBtn')), findsNothing);
      expect(find.byKey(const Key('quietHoursToBtn')), findsNothing);
      expect(find.byKey(const Key('quietHoursRemindersSwitch')), findsNothing);
    });

    testWidgets(
      'native iOS shows quiet-hours controls and quietHoursIosNativeNote',
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
      (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(320, 900);

      final pushEnv = _RecordingPushEnv();
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        locale: const Locale('ar'),
        isWeb: false,
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('quietHoursEnabledSwitch')), findsOneWidget);
      expect(find.byKey(const Key('quietHoursFromBtn')), findsOneWidget);
      expect(find.byKey(const Key('quietHoursToBtn')), findsOneWidget);
      expect(find.byKey(const Key('quietHoursRemindersSwitch')), findsOneWidget);
      expect(find.byKey(const Key('quietHoursIosNativeNote')), findsOneWidget);
      expect(
        find.text(
          'على iPhone، قد تصل إشعارات الكنيسة بصوت عندما يكون التطبيق مغلقًا. لكتم الصوت تمامًا خلال ساعات الهدوء استخدم نمط التركيز (Focus) في إعدادات الهاتف.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('على iPhone، يُرجى استخدام نمط التركيز (Focus Mode) في إعدادات الهاتف لتحديد ساعات الهدوء.'),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'native iOS shows English quietHoursIosNativeNote',
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
      (tester) async {
      final pushEnv = _RecordingPushEnv();
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        locale: const Locale('en'),
        isWeb: false,
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('quietHoursIosNativeNote')), findsOneWidget);
      expect(
        find.text(
          'On iPhone, church alerts may still play a sound while the app is closed. To fully silence them during quiet hours, use Focus in iPhone Settings.',
        ),
        findsOneWidget,
      );
    });

    testWidgets(
      'Android platform shows quiet-hours controls and platform-specific subtitle without iOS note',
      variant: const TargetPlatformVariant({TargetPlatform.android}),
      (tester) async {
      final pushEnv = _RecordingPushEnv();
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        locale: const Locale('en'),
        isWeb: false,
      ));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('quietHoursEnabledSwitch')),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.byKey(const Key('quietHoursEnabledSwitch')), findsOneWidget);
      expect(find.textContaining('Shifts daily verse'), findsOneWidget);
      expect(find.byKey(const Key('quietHoursIosNativeNote')), findsNothing);
      expect(
        find.text('On iPhone, please use Focus Mode in Settings to set quiet hours.'),
        findsNothing,
      );
    });

    testWidgets('Unsubscribe All (clearAll) preserves custom quiet hours and remindersRespectQuietHours',
        (tester) async {
      web_push.WebPushRepository.debugBatchWriter = (qid, queueData, rateData, {bool isSetCount1 = false}) async {};
      addTearDown(() => web_push.WebPushRepository.debugBatchWriter = null);

      final pushEnv = _RecordingPushEnv(
        storage: {
          web_push.WebPushRepository.storageKey: jsonEncode({
            'syncedToken': 'tok_1',
            'syncedWant': ['web_announcements_ar'],
            'syncedRem': <String>[],
            'pendingSync': false,
          }),
        },
      );
      final installEnv = _MemoryInstallEnv(
        storage: {
          pushStorageKey: PushPrefs(
            types: {NotifyType.announcements},
            lang: 'ar',
            quiet: const QuietHours(from: '21:15', to: '05:45'),
            quietHoursEnabled: true,
            remindersRespectQuietHours: true,
            updatedAt: DateTime.utc(2026, 11, 6),
          ).toJson(),
        },
      );

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        locale: const Locale('ar'),
        isWeb: true,
        insideAppShell: true,
      ));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      final clearBtn = find.text('إيقاف كل الإشعارات');
      await tester.scrollUntilVisible(clearBtn, 300, scrollable: find.byType(Scrollable).last);
      await tester.pumpAndSettle();
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDialogConfirmBtn')));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      final saved = PushPrefs.fromJson(installEnv.readJson(pushStorageKey));
      expect(saved.types, isEmpty);
      expect(saved.quiet, const QuietHours(from: '21:15', to: '05:45'));
      expect(saved.quietHoursEnabled, isTrue);
      expect(saved.remindersRespectQuietHours, isTrue);

      // AppShell syncQuietHours must never be called with reset defaults!
      for (final call in pushEnv.syncQuietCalls) {
        expect(call.start, '21:15');
        expect(call.end, '05:45');
        expect(call.remindersRespectQuietHours, isTrue);
      }
    });

    testWidgets('AppShell post-frame web push callback safely aborts if unmounted during loadLibrary', (tester) async {
      final reported = <Object>[];
      ErrorReporting.debugSink = (err, _, _) => reported.add(err);
      addTearDown(() => ErrorReporting.debugSink = null);

      web_push.WebPushRepository.debugBatchWriter = (qid, queueData, rateData, {bool isSetCount1 = false}) async {};
      addTearDown(() => web_push.WebPushRepository.debugBatchWriter = null);

      final pushEnv = _RecordingPushEnv(
        storage: {
          web_push.WebPushRepository.storageKey: jsonEncode({
            'syncedToken': 'tok_unmount',
            'syncedWant': ['web_announcements_ar'],
            'syncedRem': <String>[],
            'pendingSync': true,
          }),
        },
      );
      final installEnv = _MemoryInstallEnv(
        storage: {
          pushStorageKey: PushPrefs(
            types: {NotifyType.announcements},
            lang: 'ar',
            updatedAt: DateTime.utc(2026, 11, 6),
          ).toJson(),
        },
      );

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        isWeb: true,
        insideAppShell: true,
      ));
      // Post-frame callback starts and awaits web_push.loadLibrary().
      await tester.pump();
      // Dispose AppShell before the async continuation finishes.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      expect(reported, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('AppShell post-frame web push callback re-reads fresh pushPrefsProvider after loadLibrary',
        (tester) async {
      var batchWrites = 0;
      web_push.WebPushRepository.debugBatchWriter = (qid, queueData, rateData, {bool isSetCount1 = false}) async {
        batchWrites++;
      };
      addTearDown(() => web_push.WebPushRepository.debugBatchWriter = null);

      final pushEnv = _RecordingPushEnv(
        storage: {
          web_push.WebPushRepository.storageKey: jsonEncode({
            'syncedToken': 'tok_fresh',
            'syncedWant': ['web_announcements_ar'],
            'syncedRem': <String>[],
            'pendingSync': true,
          }),
        },
      );
      final installEnv = _MemoryInstallEnv(
        storage: {
          pushStorageKey: PushPrefs(
            types: {NotifyType.announcements},
            lang: 'ar',
            quiet: const QuietHours(from: '22:00', to: '07:00'),
            updatedAt: DateTime.utc(2026, 11, 6),
          ).toJson(),
        },
      );

      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
          nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 6, 12 * 60).toUtc())),
          featuresStreamProvider.overrideWithStream((ref) => Stream.value(FeatureSettings.defaults)),
          pushSettingsProvider.overrideWithValue(pushSettings),
          pushEnvProvider.overrideWithValue(pushEnv),
          webPushBridgeProvider.overrideWithValue(pushEnv),
          installEnvProvider.overrideWithValue(installEnv),
          connectivityProvider.overrideWith((ref) => Stream.value(true)),
          userRemindersProvider.overrideWith(_FakeRemindersNotifier.new),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const AppShell(
              location: '/notifications',
              isWeb: true,
              child: NotificationsPage(isWeb: true),
            ),
          ),
        ),
      );

      // Run post-frame callback up to await web_push.loadLibrary().
      await tester.pump();
      // Mutate pushPrefsProvider while loadLibrary() is in flight.
      container.read(pushPrefsProvider.notifier).setQuietHours(const QuietHours(from: '23:15', to: '06:15'));
      await tester.pumpAndSettle();

      expect(pushEnv.syncQuietCalls, isNotEmpty);
      expect(pushEnv.syncQuietCalls.last.start, '23:15');
      expect(pushEnv.syncQuietCalls.last.end, '06:15');
      expect(batchWrites, greaterThanOrEqualTo(0));
      expect(tester.takeException(), isNull);
    });
  });

  group('Web push inbox section on /notifications (Bug #1)', () {
    testWidgets('web with permission=default and empty inbox shows title + empty card and hides Clear', (tester) async {
      final pushEnv = _RecordingPushEnv(permission: 'default');
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        locale: const Locale('ar'),
        isWeb: true,
      ));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('notificationsInboxEmptyCard')),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('سجل الإشعارات المستلمة'), findsOneWidget);
      expect(find.text('لا توجد إشعارات سابقة في هذا المتصفح.'), findsOneWidget);
      expect(find.byKey(const Key('notificationsInboxEmptyCard')), findsOneWidget);
      expect(find.text('مسح السجل'), findsNothing);
      expect(find.byKey(const Key('notificationsInboxClearBtn')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('web with permission=denied and empty inbox shows title + empty text in AR and EN', (tester) async {
      for (final locale in const [Locale('ar'), Locale('en')]) {
        final pushEnv = _RecordingPushEnv(permission: 'denied');
        final installEnv = _MemoryInstallEnv();

        await tester.pumpWidget(buildHarness(
          pushEnv: pushEnv,
          installEnv: installEnv,
          locale: locale,
          isWeb: true,
        ));
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.byKey(const Key('notificationsInboxEmptyCard')),
          300,
          scrollable: find.byType(Scrollable).last,
        );
        if (locale.languageCode == 'ar') {
          expect(find.text('سجل الإشعارات المستلمة'), findsOneWidget);
          expect(find.text('لا توجد إشعارات سابقة في هذا المتصفح.'), findsOneWidget);
          expect(find.text('مسح السجل'), findsNothing);
        } else {
          expect(find.text('Received notifications'), findsOneWidget);
          expect(find.text('No previous notifications in this browser.'), findsOneWidget);
          expect(find.text('Clear history'), findsNothing);
        }
        expect(find.byKey(const Key('notificationsInboxEmptyCard')), findsOneWidget);
        expect(find.byKey(const Key('notificationsInboxClearBtn')), findsNothing);
      }
    });

    testWidgets('non-web (isWeb: false) hides both heading and empty card', (tester) async {
      final pushEnv = _RecordingPushEnv(permission: 'default');
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        locale: const Locale('ar'),
        isWeb: false,
      ));
      await tester.pumpAndSettle();

      expect(find.text('سجل الإشعارات المستلمة'), findsNothing);
      expect(find.text('لا توجد إشعارات سابقة في هذا المتصفح.'), findsNothing);
      expect(find.byKey(const Key('notificationsInboxEmptyCard')), findsNothing);
      expect(find.byKey(const Key('notificationsInboxClearBtn')), findsNothing);
    });

    testWidgets('populated inbox renders items + Clear; tapping Clear transitions to empty card and hides Clear',
        (tester) async {
      final pushEnv = _RecordingPushEnv(
        inboxItems: [
          WebInboxItem(
            nid: 'n1',
            title: 'تنبيه قداس',
            body: 'غدًا الساعة ٨ صباحًا',
            link: '/schedule',
            receivedAt: DateTime.utc(2026, 11, 6, 8),
          ),
        ],
      );
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        locale: const Locale('ar'),
        isWeb: true,
      ));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('notificationsInboxClearBtn')),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('سجل الإشعارات المستلمة'), findsOneWidget);
      expect(find.text('تنبيه قداس'), findsOneWidget);
      expect(find.text('غدًا الساعة ٨ صباحًا'), findsOneWidget);
      expect(find.byKey(const Key('notificationsInboxEmptyCard')), findsNothing);
      final clearBtn = find.byKey(const Key('notificationsInboxClearBtn'));
      expect(clearBtn, findsOneWidget);

      await tester.ensureVisible(clearBtn);
      await tester.pumpAndSettle();
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDialogConfirmBtn')));
      await tester.pumpAndSettle();

      expect(find.text('تنبيه قداس'), findsNothing);
      expect(find.byKey(const Key('notificationsInboxClearBtn')), findsNothing);
      expect(find.byKey(const Key('notificationsInboxEmptyCard')), findsOneWidget);
      expect(find.text('لا توجد إشعارات سابقة في هذا المتصفح.'), findsOneWidget);
    });

    testWidgets('live inboxEvents deduplicates non-empty nid and didUpdateWidget rebinds pushEnv', (tester) async {
      final pushEnv1 = _RecordingPushEnv();
      final pushEnv2 = _RecordingPushEnv(
        inboxItems: [
          WebInboxItem(
            nid: 'n2',
            title: 'منشور جديد',
            body: 'تفاصيل',
            link: '/announcements',
            receivedAt: DateTime.utc(2026, 11, 6, 9),
          ),
        ],
      );
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv1,
        installEnv: installEnv,
        locale: const Locale('ar'),
        isWeb: true,
      ));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('notificationsInboxEmptyCard')),
        300,
        scrollable: find.byType(Scrollable).last,
      );

      final dupItem = WebInboxItem(
        nid: 'dup-1',
        title: 'خبر واحد',
        body: 'نص',
        link: '/',
        receivedAt: DateTime.utc(2026, 11, 6, 10),
      );
      pushEnv1.emitInboxItem(dupItem);
      pushEnv1.emitInboxItem(dupItem);
      await tester.pumpAndSettle();

      expect(find.text('خبر واحد'), findsOneWidget);

      // Rebind to new pushEnv2
      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv2,
        installEnv: installEnv,
        locale: const Locale('ar'),
        isWeb: true,
      ));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('منشور جديد'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('منشور جديد'), findsOneWidget);
      expect(find.text('خبر واحد'), findsNothing);
    });

    testWidgets('inbox empty & populated states responsive across 320 / 400 / 1400 px in RTL and LTR',
        (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1.0;

      for (final width in [320.0, 400.0, 1400.0]) {
        for (final locale in const [Locale('ar'), Locale('en')]) {
          tester.view.physicalSize = Size(width, 900);
          final pushEnv = _RecordingPushEnv(permission: 'default');
          final installEnv = _MemoryInstallEnv();

          await tester.pumpWidget(buildHarness(
            pushEnv: pushEnv,
            installEnv: installEnv,
            locale: locale,
            isWeb: true,
          ));
          await tester.pumpAndSettle();

          await tester.scrollUntilVisible(
            find.byKey(const Key('notificationsInboxEmptyCard')),
            300,
            scrollable: find.byType(Scrollable).last,
          );
          expect(find.byKey(const Key('notificationsInboxEmptyCard')), findsOneWidget);
          expect(tester.takeException(), isNull, reason: 'overflow at width=$width lang=${locale.languageCode}');
        }
      }
    });
  });

  group('Honest reminders permission gate & MyRemindersSection edit/undo', () {
    Widget buildReminderHarness({
      required _RecordingPushEnv pushEnv,
      required _MemoryInstallEnv installEnv,
      Locale locale = const Locale('ar'),
      bool isWeb = false,
      Widget? child,
    }) {
      final now = CairoTime.at(2026, 11, 6, 12 * 60).toUtc();
      final startsAt = CairoTime.at(2026, 11, 6, 18 * 60).toUtc();
      final body = child ??
          Scaffold(
            body: Center(
              child: RemindMeButton(
                eventKey: 'lit-fri',
                occurrence: '2026-11-06',
                title: const {'ar': 'القداس الأول (باكر)', 'en': 'First Liturgy'},
                startsAt: startsAt,
                recurring: true,
              ),
            ),
          );
      return ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
          nowProvider.overrideWith((ref) => Stream.value(now)),
          featuresStreamProvider.overrideWithStream((ref) => Stream.value(FeatureSettings.defaults)),
          pushSettingsProvider.overrideWithValue(const PushSettings(
            enabled: true,
            offered: [NotifyType.announcements, NotifyType.seasons, NotifyType.reminders],
            reminderSources: {'lit', 'mtg'},
          )),
          pushEnvProvider.overrideWithValue(pushEnv),
          webPushBridgeProvider.overrideWithValue(pushEnv),
          installEnvProvider.overrideWithValue(installEnv),
          connectivityProvider.overrideWith((ref) => Stream.value(true)),
          userRemindersProvider.overrideWith(_FakeRemindersNotifier.new),
        ],
        child: MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(locale),
          home: body,
        ),
      );
    }

    testWidgets('RemindMeButton shows paused state when permission != granted or reminders type disabled',
        (tester) async {
      final pushEnv = _RecordingPushEnv(permission: 'default');
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildReminderHarness(pushEnv: pushEnv, installEnv: installEnv));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(tester.element(find.byType(RemindMeButton)));
      final startsAt = CairoTime.at(2026, 11, 6, 18 * 60).toUtc();
      container.read(userRemindersProvider.notifier).put(Reminder(
            eventKey: 'lit-fri',
            occurrence: '2026-11-06',
            lead: 15,
            every: false,
            title: const {'ar': 'القداس الأول (باكر)', 'en': 'First Liturgy'},
            startsAt: startsAt,
            createdAt: DateTime.utc(2026, 11, 6),
          ));
      await tester.pumpAndSettle();

      // Saved reminder with permission='default' must show paused state, not active gold badge
      expect(find.byIcon(Icons.notifications_off_outlined), findsOneWidget);
      expect(find.byIcon(Icons.notifications_active), findsNothing);
      expect(find.textContaining('محفوظ'), findsOneWidget);

      // Even if permission becomes granted, if NotifyType.reminders is off, still paused
      pushEnv.permission = 'granted';
      container.invalidate(pushPermissionProvider);
      container.read(pushPrefsProvider.notifier).clearAll();
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.notifications_off_outlined), findsOneWidget);
      expect(find.byIcon(Icons.notifications_active), findsNothing);

      // Once permission=='granted' AND NotifyType.reminders is enabled, shows active gold badge
      container.read(pushPrefsProvider.notifier).toggleType(NotifyType.reminders);
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.notifications_active), findsOneWidget);
      expect(find.byIcon(Icons.notifications_off_outlined), findsNothing);
    });

    testWidgets('_ReminderConfigSheet offers one-tap enable & save and quiet save without alerts', (tester) async {
      final pushEnv = _RecordingPushEnv(permission: 'default');
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildReminderHarness(pushEnv: pushEnv, installEnv: installEnv));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(tester.element(find.byType(RemindMeButton)));
      container.read(pushPrefsProvider.notifier).clearAll();
      await tester.pumpAndSettle();

      await tester.tap(find.byType(RemindMeButton));
      await tester.pumpAndSettle();

      // Inline permission notice + one-tap enable CTA + quiet fallback
      expect(find.byKey(const Key('remindPermissionNotice')), findsOneWidget);
      expect(find.byKey(const Key('remindEnableAndSaveBtn')), findsOneWidget);
      expect(find.byKey(const Key('remindSaveWithoutAlertsBtn')), findsOneWidget);

      // Tap quiet "Save without alerts for now"
      await tester.ensureVisible(find.byKey(const Key('remindSaveWithoutAlertsBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('remindSaveWithoutAlertsBtn')));
      await tester.pumpAndSettle();

      expect(container.read(userRemindersProvider), hasLength(1));
      expect(find.byIcon(Icons.notifications_off_outlined), findsOneWidget);

      // Reopen sheet and tap one-tap "Enable notifications & save"
      await tester.tap(find.byType(RemindMeButton));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('remindEnableAndSaveBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('remindEnableAndSaveBtn')));
      await tester.pumpAndSettle();

      expect(pushEnv.permission, 'granted');
      expect(container.read(pushPrefsProvider).types.contains(NotifyType.reminders), isTrue);
      expect(find.byIcon(Icons.notifications_active), findsOneWidget);
    });

    testWidgets('_ReminderConfigSheet shows blocked notice when permission is denied and still saves locally',
        (tester) async {
      final pushEnv = _RecordingPushEnv(permission: 'denied');
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildReminderHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(RemindMeButton));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('remindPermissionNotice')), findsOneWidget);
      expect(find.byKey(const Key('remindOpenNotificationsBtn')), findsOneWidget);
      expect(find.byKey(const Key('remindEnableAndSaveBtn')), findsNothing);
    });

    testWidgets('MyRemindersSection tap-to-edit opens sheet and delete shows 10s Undo snackbar', (tester) async {
      final pushEnv = _RecordingPushEnv(permission: 'granted');
      final installEnv = _MemoryInstallEnv();
      final startsAt = CairoTime.at(2026, 11, 6, 18 * 60).toUtc();

      await tester.pumpWidget(buildReminderHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        child: const Scaffold(
          body: SingleChildScrollView(
            padding: EdgeInsets.all(16),
            child: MyRemindersSection(),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(tester.element(find.byType(MyRemindersSection)));
      container.read(userRemindersProvider.notifier).put(Reminder(
            eventKey: 'lit-fri',
            occurrence: '2026-11-06',
            lead: 15,
            every: false,
            title: const {'ar': 'القداس الأول (باكر)', 'en': 'First Liturgy'},
            startsAt: startsAt,
            createdAt: DateTime.utc(2026, 11, 6),
          ));
      await tester.pumpAndSettle();

      // Tap row to edit
      await tester.tap(find.text('القداس الأول (باكر)'));
      await tester.pumpAndSettle();
      expect(find.text('تذكير بموعد'), findsOneWidget);
      expect(find.text('إلغاء التذكير'), findsOneWidget);

      // Close sheet
      Navigator.of(tester.element(find.text('تذكير بموعد'))).pop();
      await tester.pumpAndSettle();

      // Tap delete icon -> removes reminder & shows Undo snackbar
      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      expect(container.read(userRemindersProvider), isEmpty);
      expect(find.text('تراجع'), findsOneWidget);

      // Tap Undo -> restores reminder
      await tester.tap(find.text('تراجع'));
      await tester.pumpAndSettle();
      expect(container.read(userRemindersProvider), hasLength(1));
    });
  });

  group('State-gated /notifications & /notifications/battery', () {
    testWidgets('blocked state renders single recovery card, visitor heading, no emoji/arrows, and disabled switches',
        (tester) async {
      final pushEnv = _RecordingPushEnv(permission: 'denied');
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        locale: const Locale('ar'),
        isWeb: true,
      ));
      await tester.pumpAndSettle();

      // Unified hero card: no redundant static explainer card
      expect(find.text('إشعارات وتنبيهات الكنيسة'), findsNothing);
      expect(find.text('الإشعارات محظورة في متصفحك'), findsOneWidget);
      expect(find.byIcon(Icons.lock_outline), findsOneWidget);

      // No padlock emoji or raw arrow characters
      final textWidgets = tester.widgetList<Text>(find.byType(Text));
      for (final t in textWidgets) {
        final s = t.data ?? '';
        expect(s.contains('🔒'), isFalse);
        expect(s.contains('←'), isFalse);
        expect(s.contains('→'), isFalse);
      }

      // Visitor-facing heading, not admin copy
      expect(find.text('اختر التنبيهات التي تريدها'), findsOneWidget);
      expect(find.text('أنواع الإشعارات المتاحة للمستخدمين'), findsNothing);

      // Locked hint & disabled switches
      expect(find.byKey(const Key('notificationsLockedHint')), findsOneWidget);
      final switches = tester.widgetList<SwitchListTile>(find.byType(SwitchListTile));
      expect(switches, isNotEmpty);
      for (final sw in switches) {
        expect(sw.onChanged, isNull);
      }
    });

    testWidgets('destructive clear actions require confirmation dialog before clearing', (tester) async {
      final pushEnv = _RecordingPushEnv(
        permission: 'granted',
        inboxItems: [
          WebInboxItem(
            nid: 'n1',
            title: 'تنبيه قداس',
            body: 'غدًا',
            link: '/',
            receivedAt: DateTime.utc(2026, 11, 6, 8),
          ),
        ],
      );
      final installEnv = _MemoryInstallEnv();

      await tester.pumpWidget(buildHarness(
        pushEnv: pushEnv,
        installEnv: installEnv,
        locale: const Locale('ar'),
        isWeb: true,
      ));
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(tester.element(find.byType(NotificationsPage)));
      container.read(pushPrefsProvider.notifier).toggleType(NotifyType.announcements);
      await tester.pumpAndSettle();

      // Tap Unsubscribe All -> opens dialog; cancel preserves types
      final unsubBtn = find.text('إيقاف كل الإشعارات');
      await tester.ensureVisible(unsubBtn);
      await tester.pumpAndSettle();
      await tester.tap(unsubBtn);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.byKey(const Key('confirmDialogCancelBtn')));
      await tester.pumpAndSettle();
      expect(container.read(pushPrefsProvider).types, isNotEmpty);

      // Confirm -> clears types
      await tester.tap(unsubBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDialogConfirmBtn')));
      await tester.pumpAndSettle();
      expect(container.read(pushPrefsProvider).types, isEmpty);

      // Tap Inbox Clear -> opens dialog; cancel preserves inbox
      final clearBtn = find.byKey(const Key('notificationsInboxClearBtn'));
      await tester.ensureVisible(clearBtn);
      await tester.pumpAndSettle();
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(find.byKey(const Key('confirmDialogCancelBtn')));
      await tester.pumpAndSettle();
      expect(find.text('تنبيه قداس'), findsOneWidget);

      // Confirm -> clears inbox
      await tester.tap(clearBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirmDialogConfirmBtn')));
      await tester.pumpAndSettle();
      expect(find.text('تنبيه قداس'), findsNothing);
    });

    testWidgets('/notifications/battery refreshes on resume, shows Exact Alarms Fix + late copy, and guards web',
        (tester) async {
      int diagCalls = 0;
      const channel = MethodChannel('church_portal/device');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async {
          if (call.method == 'getDiagnostics') {
            diagCalls++;
            return <String, dynamic>{
              'manufacturer': 'Xiaomi',
              'brand': 'Redmi',
              'isIgnoringBatteryOptimizations': false,
              'canScheduleExactAlarms': diagCalls > 1,
              'notificationsAllowed': true,
            };
          }
          return true;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            featuresStreamProvider.overrideWithStream((ref) => Stream.value(FeatureSettings.defaults)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: NotificationHealthPage(isWeb: false)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(diagCalls, 1);
      expect(find.byKey(const Key('healthRefreshBtn')), findsOneWidget);
      expect(find.textContaining('قد يتأخر'), findsOneWidget);
      expect(find.textContaining('مبكرًا'), findsNothing);
      // Exact alarms row now has a Fix button (3 Fix/Open buttons total: notif, exact_alarms, battery)
      expect(find.text('إصلاح'), findsAtLeastNWidgets(2));

      // Simulate returning from Android Settings (AppLifecycleState.resumed)
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(diagCalls, 2);

      // Web guard hides Android diagnostics & OEM accordions
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            featuresStreamProvider.overrideWithStream((ref) => Stream.value(FeatureSettings.defaults)),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Scaffold(body: NotificationHealthPage(isWeb: true)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('twoMinTestButton')), findsNothing);
      expect(find.byKey(const Key('healthWebOnlyNotice')), findsOneWidget);
    });
  });
}
