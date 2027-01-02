import 'package:church_portal/core/install_env.dart';
import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/core/web_push_bridge.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/occasion_theme.dart' show ThemePresets, contrastRatio;
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:church_portal/ui/widgets/remind_me.dart';
import 'package:church_portal/ui/widgets/reminder_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubPushEnv implements PushEnv, WebPushBridge {
  @override
  final String permission;
  _StubPushEnv({this.permission = 'default'});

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
  Future<String?> enableAndGetToken(WebPushTokenRequest request) async => 'tok_1';
  @override
  Future<String?> getWebToken(WebPushTokenRequest request) async => 'tok_1';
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
  String? readStorage(String key) => null;
  @override
  void writeStorage(String key, String value) {}
}

class _StubInstallEnv implements InstallEnv {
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

class _FixedReminders extends UserRemindersNotifier {
  final List<Reminder> _initial;
  _FixedReminders(this._initial);
  @override
  List<Reminder> build() => _initial;
}

class _HarnessConfig {
  final DateTime now;
  final String themeKey;
  final double textScale;
  final String permission;
  final List<Reminder>? reminders;

  static const _defaultPushSettings = PushSettings(
    enabled: true,
    offered: [NotifyType.reminders],
    reminderLeads: [0, 15, 30, 60],
    defaultLead: 0,
  );

  const _HarnessConfig({
    required this.now,
    this.themeKey = ThemePresets.goldenHour,
    this.textScale = 1.0,
    this.permission = 'default',
    this.reminders,
  });

  PushSettings get pushSettings => _defaultPushSettings;
}

Widget _buildHarness(_HarnessConfig cfg, Widget child) {
  final pushEnv = _StubPushEnv(permission: cfg.permission);
  final features = FeatureSettings.fromMap({
    'push': cfg.pushSettings.enabled,
    'pushTypes': cfg.pushSettings.offered.map((t) => t.name).toList(),
    'reminderLeads': cfg.pushSettings.reminderLeads,
    'reminderDefaultLead': cfg.pushSettings.defaultLead,
  });
  return ProviderScope(
    key: UniqueKey(),
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      pushEnvProvider.overrideWithValue(pushEnv),
      webPushBridgeProvider.overrideWithValue(pushEnv),
      installEnvProvider.overrideWithValue(_StubInstallEnv()),
      featuresStreamProvider.overrideWithStream((_) => Stream.value(features)),
      pushSettingsProvider.overrideWithValue(cfg.pushSettings),
      nowProvider.overrideWith((_) => Stream.value(cfg.now)),
      connectivityProvider.overrideWith((_) => Stream.value(true)),
      if (cfg.reminders != null) userRemindersProvider.overrideWith(() => _FixedReminders(cfg.reminders!)),
    ],
    child: MaterialApp(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(
        const Locale('ar'),
        palette: ThemePresets.palettes[cfg.themeKey]!,
        key: cfg.themeKey,
      ),
      builder: (context, inner) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(cfg.textScale)),
        child: inner!,
      ),
      home: Scaffold(body: child),
    ),
  );
}

Future<void> _setViewport(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _openRecurringSheet(WidgetTester tester, _HarnessConfig cfg, DateTime startsAt) async {
  await tester.pumpWidget(
    _buildHarness(
      cfg,
      Builder(
        builder: (ctx) => FilledButton(
          onPressed: () => showReminderSheet(
            ctx,
            eventKey: 'lit-sun',
            title: const {'ar': 'القداس الإلهي الأول', 'en': 'First Divine Liturgy'},
            startsAt: startsAt,
            recurring: true,
            isWeb: true,
          ),
          child: const Text('OPEN'),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('OPEN'));
  await tester.pumpAndSettle();
}

({double size, double ratio}) _resolveButtonContrast(
  WidgetTester tester,
  Finder labelFinder,
  Color cardGround,
) {
  final element = tester.element(labelFinder);
  final text = tester.widget<Text>(labelFinder);
  final inherited = DefaultTextStyle.of(element).style;
  final fg = text.style?.color ?? inherited.color!;
  final size = text.style?.fontSize ?? inherited.fontSize ?? 0;
  final button = tester.widget<ButtonStyleButton>(
    find.ancestor(of: labelFinder, matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)).first,
  );
  final buttonBg = button.style?.backgroundColor?.resolve(const <WidgetState>{});
  final resolvedBg = Color.alphaBlend(buttonBg ?? Colors.transparent, cardGround);
  return (
    size: size,
    ratio: contrastRatio(Color.alphaBlend(fg, resolvedBg).toARGB32(), resolvedBg.toARGB32()),
  );
}

({double size, double ratio}) _resolveNoticeContrast(
  WidgetTester tester,
  Finder textFinder,
  Color cardGround,
) {
  final element = tester.element(textFinder);
  final text = tester.widget<Text>(textFinder);
  final inherited = DefaultTextStyle.of(element).style;
  final fg = text.style?.color ?? inherited.color!;
  final size = text.style?.fontSize ?? inherited.fontSize ?? 0;
  return (
    size: size,
    ratio: contrastRatio(Color.alphaBlend(fg, cardGround).toARGB32(), cardGround.toARGB32()),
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

  group('ReminderConfigSheet Poster, A11y & BiDi parity', () {
    final now = CairoTime.at(2027, 5, 1, 10 * 60).toUtc();
    final startsAt = CairoTime.at(2027, 5, 3, 7 * 60 + 30).toUtc();

    for (final themeKey in [ThemePresets.goldenHour, ThemePresets.holyWeek]) {
      testWidgets('200% text scale at 390px renders >=48dp Poster occurrence ChoiceChips ($themeKey)', (tester) async {
        await _setViewport(tester, const Size(390, 900));
        await _openRecurringSheet(tester, _HarnessConfig(now: now, themeKey: themeKey, textScale: 2.0), startsAt);

        final chips = find.byType(ChoiceChip);
        expect(chips, findsNWidgets(2));

        final chipWidgets = tester.widgetList<ChoiceChip>(chips).toList();
        final chipHeights = [for (var i = 0; i < 2; i++) tester.getSize(chips.at(i)).height];
        expect(chipHeights, everyElement(greaterThanOrEqualTo(48.0)));
        expect(
          chipWidgets,
          everyElement(
            predicate<ChoiceChip>(
              (c) =>
                  c.materialTapTargetSize == MaterialTapTargetSize.padded &&
                  c.visualDensity == VisualDensity.standard &&
                  (c.labelStyle?.fontSize ?? 0) >= 14 &&
                  c.side != null,
            ),
          ),
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('calendar export and paused notice use PosterSurfaceCard with >=14px WCAG contrast ($themeKey)',
          (tester) async {
        await _setViewport(tester, const Size(390, 900));
        await _openRecurringSheet(
          tester,
          _HarnessConfig(now: now, themeKey: themeKey, permission: 'denied'),
          startsAt,
        );

        final exportCard = find.byKey(const Key('remindCalendarExportCard'));
        final noticeCard = find.byKey(const Key('remindPermissionNotice'));
        expect(tester.widget(exportCard), isA<PosterSurfaceCard>());
        expect(tester.widget(noticeCard), isA<PosterSurfaceCard>());

        final exportGround = Theme.of(tester.element(exportCard)).extension<OccasionColors>()!.poster.parchmentSurface;
        final noticeGround = Theme.of(tester.element(noticeCard)).extension<OccasionColors>()!.poster.parchmentSurface;

        final buttonChecks = [
          _resolveButtonContrast(tester, find.text(reminderSheetStrings['remindGoogleCalendar']![0]), exportGround),
          _resolveButtonContrast(tester, find.text(reminderSheetStrings['remindDownloadIcs']![0]), exportGround),
          _resolveButtonContrast(tester, find.text(reminderSheetStrings['remindOpenNotificationsBtn']![0]), noticeGround),
        ];
        final noticeChecks = [
          _resolveNoticeContrast(tester, find.text(reminderSheetStrings['remindWebDelayNotice']![0]), exportGround),
          _resolveNoticeContrast(tester, find.text(reminderSheetStrings['remindLeadZeroNotice']![0]), exportGround),
          _resolveNoticeContrast(tester, find.text(reminderSheetStrings['remindPausedNoticeBlocked']![0]), noticeGround),
        ];
        expect(buttonChecks.every((c) => c.size >= 14 && c.ratio >= 4.5), isTrue);
        expect(noticeChecks.every((c) => c.size >= 14 && c.ratio >= 4.5), isTrue);
      });
    }

    testWidgets('sheet header wraps date in FSI and time in LRI BiDi isolates', (tester) async {
      await _setViewport(tester, const Size(390, 900));
      await _openRecurringSheet(tester, _HarnessConfig(now: now), startsAt);

      final headerFinder = find.byWidgetPredicate(
        (w) => w is Text && (w.data ?? '').contains(' • '),
      );
      expect(headerFinder, findsOneWidget);
      final headerText = tester.widget<Text>(headerFinder).data!;
      final parts = headerText.split(' • ');
      expect(
        parts,
        orderedEquals([
          allOf(startsWith('\u2068'), endsWith('\u2069')),
          allOf(startsWith('\u2066'), endsWith('\u2069')),
        ]),
      );
    });
  });

  group('MyRemindersSection Poster, FocusRing & BiDi parity', () {
    final now = CairoTime.at(2027, 5, 1, 10 * 60).toUtc();
    final startsAt = CairoTime.at(2027, 5, 3, 7 * 60 + 30).toUtc();
    final sampleReminder = Reminder(
      eventKey: 'lit-sun',
      lead: 30,
      every: true,
      title: const {'ar': 'القداس الإلهي الأول', 'en': 'First Divine Liturgy'},
      startsAt: startsAt,
      createdAt: now,
    );

    testWidgets('empty state renders inside PosterSurfaceCard', (tester) async {
      await _setViewport(tester, const Size(390, 844));
      await tester.pumpWidget(
        _buildHarness(
          _HarnessConfig(now: now, reminders: const []),
          const SingleChildScrollView(child: MyRemindersSection()),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(of: find.byType(MyRemindersSection), matching: find.byType(PosterSurfaceCard)),
        findsOneWidget,
      );
      expect(find.text(reminderSheetStrings['myRemindersEmpty']![0]), findsOneWidget);
    });

    for (final viewport in [const Size(390, 844), const Size(1366, 900)]) {
      testWidgets('saved card uses PosterSurfaceCard + FocusRingInkWell and isolates BiDi digits (${viewport.width.toInt()}px)',
          (tester) async {
        await _setViewport(tester, viewport);
        await tester.pumpWidget(
          _buildHarness(
            _HarnessConfig(now: now, reminders: [sampleReminder]),
            const SingleChildScrollView(child: MyRemindersSection()),
          ),
        );
        await tester.pumpAndSettle();

        final cardFinder = find.descendant(of: find.byType(MyRemindersSection), matching: find.byType(PosterSurfaceCard));
        final focusRingFinder = find.descendant(of: cardFinder, matching: find.byType(FocusRingInkWell));
        expect(cardFinder, findsOneWidget);
        expect(focusRingFinder, findsOneWidget);

        // Focus the FocusRingInkWell via keyboard traversal (Focus node inside InkWell) and verify 2.5px ring.
        final ringBoxFinder = find.descendant(of: focusRingFinder, matching: find.byType(DecoratedBox)).first;
        Focus.of(tester.element(ringBoxFinder)).requestFocus();
        await tester.pumpAndSettle();
        final focusDeco = tester.widget<DecoratedBox>(ringBoxFinder);
        final border = (focusDeco.decoration as BoxDecoration).border as Border?;
        expect(border?.top.width, 2.5);

        // Verify BiDi isolation across date, time, and numeric lead.
        final subtitleFinder = find.descendant(
          of: cardFinder,
          matching: find.byWidgetPredicate((w) => w is Text && (w.data ?? '').contains(' • ')),
        );
        final subtitle = tester.widget<Text>(subtitleFinder).data!;
        expect(
          subtitle.split(' • '),
          orderedEquals([
            allOf(startsWith('\u2068'), endsWith('\u2069')),
            allOf(startsWith('\u2066'), endsWith('\u2069')),
            contains('\u206630\u2069'),
          ]),
        );
        expect(tester.getSize(find.byType(IconButton)).height, greaterThanOrEqualTo(48.0));
      });
    }
  });
}
