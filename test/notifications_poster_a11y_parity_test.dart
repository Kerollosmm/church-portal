import 'dart:async';

import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/core/web_push_bridge.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/notifications_page.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubPushEnv implements PushEnv, WebPushBridge {
  @override
  bool isSupported;
  @override
  String permission;
  final List<WebInboxItem> inboxItems;
  final Map<String, String> storage = {};

  _StubPushEnv({
    this.isSupported = true,
    this.permission = 'granted',
    this.inboxItems = const [],
  });

  @override
  Future<String> requestPermission() async => permission;
  @override
  Future<String> refreshPermission() async => permission;
  @override
  Future<bool> openSystemSettings() async => true;
  @override
  Future<bool> showLocalNotification(WebPushNotificationPayload payload) async => true;
  @override
  Future<String?> enableAndGetToken(WebPushTokenRequest request) async => 'tok';
  @override
  Future<String?> getWebToken(WebPushTokenRequest request) async => 'tok';
  @override
  Future<bool> showSwTestNotification([
    WebPushTestNotificationPayload payload = (title: null, body: null, link: null),
  ]) async =>
      true;
  @override
  Future<List<WebInboxItem>> readInbox() async => List<WebInboxItem>.from(inboxItems);
  @override
  Future<bool> clearInbox() async => true;
  @override
  Future<bool> syncQuietHours(PushPrefs prefs) async => true;
  @override
  String? readStorage(String key) => storage[key];
  @override
  void writeStorage(String key, String value) => storage[key] = value;
  @override
  Stream<String> get deepLinks => const Stream.empty();
  @override
  Stream<WebInboxItem> get inboxEvents => const Stream.empty();
}

class _StubInstallEnv implements InstallEnv {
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
  final Map<String, dynamic> storage = {};

  _StubInstallEnv({
    this.userAgent = 'Mozilla/5.0 (Linux; Android 14) Chrome/120.0.0.0 Mobile Safari/537.36',
    this.platform = 'Linux armv8l',
    this.isStandalone = false,
  }) : maxTouchPoints = 5;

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

class _EmptyReminders extends UserRemindersNotifier {
  @override
  List<Reminder> build() => const [];
}

class _PageConfig {
  final _StubPushEnv pushEnv;
  final _StubInstallEnv installEnv;
  final PushSettings settings;
  final bool isWeb;
  final Locale locale;
  final Size viewport;
  final double textScale;

  _PageConfig({
    _StubPushEnv? pushEnv,
    _StubInstallEnv? installEnv,
    this.isWeb = true,
    this.viewport = const Size(390, 1400),
    this.textScale = 1.0,
  })  : pushEnv = pushEnv ?? _StubPushEnv(),
        installEnv = installEnv ?? _StubInstallEnv(),
        settings = _defaultSettings,
        locale = const Locale('ar');
}

const _defaultSettings = PushSettings(
  enabled: true,
  offered: [NotifyType.announcements, NotifyType.seasons, NotifyType.reminders],
  vapidKey: 'test_vapid_key_01234567890123456789012345678901234567890123456789012345678901234567890123456789',
);

final _sampleInbox = [
  WebInboxItem(
    nid: 'lit1',
    title: 'تذكير بقداس رأس السنة الميلادية',
    body: 'تبدأ صلوات عشية وتسبحة نصف الليل اليوم في الكنيسة الكبرى.',
    link: '/mass-schedule',
    receivedAt: CairoTime.at(2026, 12, 31, 8 * 60 + 30).toUtc(),
  ),
];

Future<void> _pumpPage(WidgetTester tester, _PageConfig cfg) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = cfg.viewport;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 6, 12 * 60).toUtc())),
        featuresStreamProvider.overrideWithStream((ref) => Stream.value(FeatureSettings.defaults)),
        pushSettingsProvider.overrideWithValue(cfg.settings),
        pushEnvProvider.overrideWithValue(cfg.pushEnv),
        webPushBridgeProvider.overrideWithValue(cfg.pushEnv),
        installEnvProvider.overrideWithValue(cfg.installEnv),
        connectivityProvider.overrideWith((ref) => Stream.value(true)),
        userRemindersProvider.overrideWith(_EmptyReminders.new),
      ],
      child: MaterialApp(
        locale: cfg.locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(cfg.locale),
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(cfg.textScale)),
          child: child!,
        ),
        home: Scaffold(body: NotificationsPage(isWeb: cfg.isWeb)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _expectMinTouchTarget(WidgetTester tester, Finder finder) {
  final size = tester.getSize(finder);
  expect(
    size.width >= 48 && size.height >= 48,
    isTrue,
    reason: 'Expected >= 48x48dp touch target, got $size for $finder',
  );
}

void _expectButtonMinTouchTarget(WidgetTester tester, Finder labelFinder) {
  _expectMinTouchTarget(
    tester,
    find.ancestor(of: labelFinder, matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)),
  );
}

void _expectTextMinSize(WidgetTester tester, Finder finder) {
  final text = tester.widget<Text>(finder.first);
  final size = text.style?.fontSize ?? 14;
  expect(size, greaterThanOrEqualTo(14), reason: 'Expected >=14px for $finder, got $size');
}

Future<void> _verifyAllPermissionStatesPosterCards(WidgetTester tester) async {
  final scenarios = <String, ({_PageConfig config, String statusText})>{
    'inAppBrowser': (
      config: _PageConfig(
        installEnv: _StubInstallEnv(
          userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) Mobile/15E148 Telegram/10.9.1',
          platform: 'iPhone',
        ),
      ),
      statusText: notificationsPageStrings['notificationsInAppBrowser']![0],
    ),
    'iosNeedsInstall': (
      config: _PageConfig(
        installEnv: _StubInstallEnv(
          userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15 Safari/604.1',
          platform: 'iPhone',
          isStandalone: false,
        ),
      ),
      statusText: notificationsPageStrings['notificationsIosNeedsInstallTitle']![0],
    ),
    'iosTooOld': (
      config: _PageConfig(
        pushEnv: _StubPushEnv(isSupported: false),
        installEnv: _StubInstallEnv(
          userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 16_3 like Mac OS X) AppleWebKit/605.1.15',
          platform: 'iPhone',
          isStandalone: true,
        ),
      ),
      statusText: notificationsPageStrings['notificationsIosTooOld']![0],
    ),
    'unsupported': (
      config: _PageConfig(pushEnv: _StubPushEnv(isSupported: false)),
      statusText: notificationsPageStrings['notificationsUnsupported']![0],
    ),
    'denied': (
      config: _PageConfig(pushEnv: _StubPushEnv(permission: 'denied')),
      statusText: notificationsPageStrings['notificationsBlockedTitle']![0],
    ),
    'defaultState': (
      config: _PageConfig(pushEnv: _StubPushEnv(permission: 'default')),
      statusText: notificationsPageStrings['notificationsAllowPromptTitle']![0],
    ),
    'granted': (
      config: _PageConfig(pushEnv: _StubPushEnv(permission: 'granted')),
      statusText: notificationsPageStrings['notificationsEnabledChip']![0],
    ),
  };

  for (final entry in scenarios.entries) {
    await _pumpPage(tester, entry.value.config);
    final statusTextFinder = find.text(entry.value.statusText);
    expect(statusTextFinder, findsOneWidget, reason: 'Status text missing for ${entry.key}');
    final statusCardFinder = find.ancestor(of: statusTextFinder, matching: find.byType(PosterSurfaceCard));
    expect(statusCardFinder, findsOneWidget, reason: 'Status card must use PosterSurfaceCard for ${entry.key}');
    expect(
      tester.widget<PosterSurfaceCard>(statusCardFinder).radius,
      kPosterRadius,
      reason: 'Status card radius mismatch for ${entry.key}',
    );

    final cards = tester.widgetList<PosterSurfaceCard>(find.byType(PosterSurfaceCard)).toList();
    expect(
      (cards.length >= 3, cards.every((c) => c.radius == kPosterRadius), find.byType(BackdropFilter).evaluate().isEmpty),
      (true, true, true),
      reason: 'PosterSurfaceCard check failed for ${entry.key}',
    );
  }
}

Future<void> _verifyEmptyInboxAndIosFocusCards(WidgetTester tester) async {
  await _pumpPage(
    tester,
    _PageConfig(
      pushEnv: _StubPushEnv(permission: 'granted'),
      installEnv: _StubInstallEnv(
        userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15 Safari/604.1',
        platform: 'iPhone',
        isStandalone: true,
      ),
    ),
  );

  final emptyFinder = find.byKey(const Key('notificationsInboxEmptyCard'));
  await tester.scrollUntilVisible(emptyFinder, 300, scrollable: find.byType(Scrollable).last);
  final emptyCard = tester.widget(emptyFinder);
  final iosFocusCard = find.ancestor(
    of: find.textContaining('Focus Mode'),
    matching: find.byType(PosterSurfaceCard),
  );
  expect((emptyCard is PosterStateCard, iosFocusCard.evaluate().length), (true, 1));
}

Future<void> _verifyWebActionTouchTargets(WidgetTester tester) async {
  await _pumpPage(
    tester,
    _PageConfig(
      installEnv: _StubInstallEnv(
        userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) Mobile/15E148 Telegram/10.9.1',
        platform: 'iPhone',
      ),
    ),
  );
  _expectButtonMinTouchTarget(tester, find.text('نسخ الرابط للمتصفح'));

  await _pumpPage(
    tester,
    _PageConfig(pushEnv: _StubPushEnv(permission: 'granted', inboxItems: _sampleInbox)),
  );
  _expectButtonMinTouchTarget(tester, find.text('جرّب إشعارًا'));
  final clearBtn = find.byKey(const Key('notificationsInboxClearBtn'));
  await tester.scrollUntilVisible(clearBtn, 300, scrollable: find.byType(Scrollable).last);
  _expectMinTouchTarget(tester, clearBtn);
}

Future<void> _verifyAndroidActionTouchTargets(WidgetTester tester) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);

  await _pumpPage(
    tester,
    _PageConfig(pushEnv: _StubPushEnv(permission: 'denied'), isWeb: false),
  );
  _expectButtonMinTouchTarget(tester, find.textContaining('فحص البطارية'));
  _expectButtonMinTouchTarget(tester, find.text('فتح إعدادات التطبيق'));
  _expectButtonMinTouchTarget(tester, find.text('التحقق من الإذن مجددًا'));
}

Future<void> _verifyInboxCardFocusRing(WidgetTester tester) async {
  await _pumpPage(
    tester,
    _PageConfig(pushEnv: _StubPushEnv(permission: 'granted', inboxItems: _sampleInbox)),
  );

  final card = find.byKey(const Key('webPushInboxItem-lit1'));
  await tester.scrollUntilVisible(card, 300, scrollable: find.byType(Scrollable).last);
  _expectMinTouchTarget(tester, card);

  final ringBox = find.descendant(
    of: card,
    matching: find.byWidgetPredicate((w) => w is DecoratedBox && w.position == DecorationPosition.foreground),
  );
  final before = tester.widget<DecoratedBox>(ringBox).decoration as BoxDecoration;
  Focus.of(tester.element(ringBox)).requestFocus();
  await tester.pump();
  await tester.pump();
  final after = tester.widget<DecoratedBox>(ringBox).decoration as BoxDecoration;
  final border = after.border as Border?;

  expect(
    (tester.widget(card) is PosterSurfaceCard, before.border, border?.top.width, border?.top.color),
    (true, null, 2.5, tester.element(card).pal.primary),
  );
}

Future<void> _verifyBidiNumeralIsolation(WidgetTester tester) async {
  await _pumpPage(
    tester,
    _PageConfig(pushEnv: _StubPushEnv(permission: 'granted', inboxItems: _sampleInbox)),
  );

  final fromBtn = find.byKey(const Key('quietHoursFromBtn'));
  await tester.scrollUntilVisible(fromBtn, 300, scrollable: find.byType(Scrollable).last);
  final fromText = tester.widget<Text>(find.descendant(of: fromBtn, matching: find.byType(Text))).data!;
  final toText = tester
      .widget<Text>(find.descendant(of: find.byKey(const Key('quietHoursToBtn')), matching: find.byType(Text)))
      .data!;

  final inboxCard = find.byKey(const Key('webPushInboxItem-lit1'));
  await tester.scrollUntilVisible(inboxCard, 300, scrollable: find.byType(Scrollable).last);
  final tsText = tester.widget<Text>(find.descendant(of: inboxCard, matching: find.textContaining('•'))).data!;

  expect(
    (
      fromText.contains('\u206610:00 م\u2069'),
      toText.contains('\u206607:00 ص\u2069'),
      tsText.contains('\u206831 ديسمبر 2026\u2069') && tsText.contains('\u206608:30 ص\u2069'),
    ),
    (true, true, true),
  );
}

Future<void> _verifyTypographyMinSize(WidgetTester tester) async {
  await _pumpPage(
    tester,
    _PageConfig(pushEnv: _StubPushEnv(permission: 'granted', inboxItems: _sampleInbox)),
  );
  _expectTextMinSize(tester, find.textContaining('جرّب إشعارًا'));
  _expectTextMinSize(tester, find.textContaining('آية اليوم وقراءات القطمارس'));
  await tester.scrollUntilVisible(find.byKey(const Key('quietHoursEnabledSwitch')), 300,
      scrollable: find.byType(Scrollable).last);
  _expectTextMinSize(tester, find.textContaining('تصل إشعارات المتصفح بصمت'));
  await tester.scrollUntilVisible(find.byKey(const Key('webPushInboxItem-lit1')), 300,
      scrollable: find.byType(Scrollable).last);
  _expectTextMinSize(tester, find.textContaining('•'));

  await _pumpPage(tester, _PageConfig(pushEnv: _StubPushEnv(permission: 'denied')));
  _expectTextMinSize(tester, find.textContaining('فعّل إذن الإشعارات أولًا'));
  _expectTextMinSize(tester, find.textContaining('لا نجمع أي بيانات شخصية'));

  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') throw PlatformException(code: 'denied');
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  await _pumpPage(
    tester,
    _PageConfig(
      installEnv: _StubInstallEnv(
        userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) Mobile/15E148 Telegram/10.9.1',
        platform: 'iPhone',
      ),
    ),
  );
  await tester.tap(find.text('نسخ الرابط للمتصفح'));
  await tester.pumpAndSettle();
  _expectTextMinSize(tester, find.textContaining('تعذّر النسخ التلقائي'));
  final urlWidget = tester.widget<SelectableText>(find.byType(SelectableText));
  expect(urlWidget.style?.fontSize, greaterThanOrEqualTo(14));
}

Future<void> _verifyScaleReflow(WidgetTester tester) async {
  for (final width in [390.0, 1366.0]) {
    await _pumpPage(
      tester,
      _PageConfig(
        pushEnv: _StubPushEnv(permission: 'granted', inboxItems: _sampleInbox),
        viewport: Size(width, 900),
        textScale: 2.0,
      ),
    );
    final card = find.byKey(const Key('webPushInboxItem-lit1'));
    await tester.scrollUntilVisible(card, 300, scrollable: find.byType(Scrollable).last);
    expect(
      (tester.takeException(), find.byType(ShaderMask).evaluate().isEmpty, find.byType(BackdropFilter).evaluate().isEmpty),
      (null, true, true),
      reason: 'Overflow or forbidden layer at width=$width under 200% text scale',
    );
  }
}

void _testPosterCardsAndStatusStates() {
  group('PosterSurfaceCard and PosterStateCard adoption on /notifications', () {
    testWidgets(
      'all seven PushPermissionState branches render inside PosterSurfaceCard with 18px radius',
      _verifyAllPermissionStatesPosterCards,
    );
    testWidgets(
      'empty inbox renders PosterStateCard.empty and iOS web quiet-hours uses PosterSurfaceCard',
      _verifyEmptyInboxAndIosFocusCards,
    );
  });
}

void _testTouchTargetsAndFocusRing() {
  group('48dp minimum touch targets and FocusRingInkWell parity', () {
    testWidgets(
      'Copy Link, Test Notification, and Clear History buttons enforce >= 48x48dp',
      _verifyWebActionTouchTargets,
    );
    testWidgets(
      'Android battery guide, Open Settings, and Recheck Permission buttons enforce >= 48x48dp',
      _verifyAndroidActionTouchTargets,
    );
    testWidgets(
      '_WebPushInboxCard renders inside PosterSurfaceCard with visible FocusRingInkWell on focus',
      _verifyInboxCardFocusRing,
    );
  });
}

void _testTypographyBidiAndScaling() {
  group('>=14px typography, BiDi numeral isolation, and 200% scale reflow', () {
    testWidgets(
      'quiet-hours buttons and inbox timestamps isolate times with LRI/PDI and localized dates with FSI/PDI',
      _verifyBidiNumeralIsolation,
    );
    testWidgets(
      'all non-reminder helper, instruction, step, and timestamp labels render at >= 14px',
      _verifyTypographyMinSize,
    );
    testWidgets(
      '390px and 1366px viewports render without overflow at 200% text scale in AR RTL',
      _verifyScaleReflow,
    );
  });
}

void main() {
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await NotificationsPage.preloadWebPushForTest();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ContentReady.resetForTest();
    ContentReady.signal();
  });

  tearDown(ContentReady.resetForTest);

  _testPosterCardsAndStatusStates();
  _testTouchTargetsAndFocusRing();
  _testTypographyBidiAndScaling();
}
