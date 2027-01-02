import 'dart:convert';
import 'dart:io';

import 'dart:ui' show Tristate;

import 'package:church_portal/core/push_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/local_notifications.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/notify_plan.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/domain/reminders.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/notify_providers.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/notifications_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/landmarks.dart';
import 'package:church_portal/ui/widgets/poster_system.dart' show PosterFilterPill;
import 'package:church_portal/ui/widgets/remind_me.dart';
import 'package:church_portal/ui/widgets/today_widgets.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixedLocale extends LocaleNotifier {
  final Locale locale;
  _FixedLocale(this.locale);
  @override
  Locale build() => locale;
}

class _FakeNotifier implements LocalNotifier {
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

class _StaticReminders extends UserRemindersNotifier {
  final List<Reminder> initial;
  _StaticReminders(this.initial);
  @override
  List<Reminder> build() => initial;
}

class _StaticPushPrefs extends PushPrefsNotifier {
  final PushPrefs initial;
  _StaticPushPrefs(this.initial);
  @override
  PushPrefs build() => initial;
}

class _FakePushEnv extends PlatformPushEnv {
  @override
  final bool isSupported;
  @override
  final String permission;
  const _FakePushEnv({this.isSupported = true, this.permission = 'granted'});
}

final _now = CairoTime.at(2026, 11, 1, 12 * 60).toUtc();

SeedData _buildSeed({Map<String, dynamic> featuresOverride = const {}, bool withBanners = false}) {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  final features = Map<String, dynamic>.from(raw['settings']['features'] as Map);
  features['sections'] = {...(features['sections'] as Map), 'meetings': true, 'alerts': true};
  features.addAll(featuresOverride);
  if (withBanners) {
    features['bannerEnabled'] = true;
    features['bannerAr'] = 'إعلان نهضة القديسين';
    features['bannerEn'] = 'Saints revival notice';
    features['bannerLink'] = '/mass-schedule';
    raw['alerts'] = {
      'revival-alert': {
        'titleAr': 'تنبيه القداس',
        'titleEn': 'Liturgy alert',
        'bodyAr': 'تفاصيل القداس',
        'bodyEn': 'Liturgy details',
        'link': '/mass-schedule',
        'active': true,
        'order': 1,
      },
    };
  }
  raw['settings']['features'] = features;
  return SeedData(raw);
}

Future<(GoRouter, ProviderContainer)> _pumpPortal(
  WidgetTester tester, {
  required Size size,
  required Locale locale,
  SeedData? seed,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(SeedRepository(seed ?? _buildSeed())),
    nowProvider.overrideWith((ref) => Stream.value(_now)),
    connectivityProvider.overrideWith((ref) => Stream.value(false)),
    localNotifierProvider.overrideWithValue(_FakeNotifier()),
    localeProvider.overrideWith(() => _FixedLocale(locale)),
  ]);
  addTearDown(container.dispose);
  final router = container.read(routerProvider);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: Consumer(builder: (context, ref, _) {
      final l = ref.watch(localeProvider);
      final active = ref.watch(activeThemeProvider);
      return MaterialApp.router(
        locale: l,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(l, palette: active.palette, key: active.key),
        routerConfig: router,
      );
    }),
  ));
  await tester.pumpAndSettle();
  return (router, container);
}

void _expectContrastAtLeast(Color fg, Color bg, double min, String reason) {
  final ratio = contrastRatio(fg.toARGB32() | 0xFF000000, bg.toARGB32() | 0xFF000000);
  expect(ratio, greaterThanOrEqualTo(min), reason: '$reason (${ratio.toStringAsFixed(2)}:1 < $min:1)');
}

Widget _wrapHarness(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('P17-1 contrast: interactive borders, switches & chips', () {
    test('controlBorder and selectedChipBorder meet >= 3:1 across all presets while preserving hairline', () {
      for (final entry in ThemePresets.palettes.entries) {
        final theme = buildTheme(const Locale('en'), palette: entry.value, key: entry.key);
        final oc = theme.extension<OccasionColors>()!;
        final grounds = [oc.surface, oc.surfaceAlt, oc.background];
        for (final g in grounds) {
          _expectContrastAtLeast(oc.controlBorder, g, kNonTextContrast, '${entry.key} controlBorder');
          _expectContrastAtLeast(oc.selectedChipBorder, g, kNonTextContrast, '${entry.key} selectedChipBorder');
        }
        expect((theme.inputDecorationTheme.enabledBorder as OutlineInputBorder).borderSide.color, oc.controlBorder);
        expect(theme.outlinedButtonTheme.style!.side!.resolve({})!.color, oc.controlBorder);
        final chipSide = theme.chipTheme.side! as WidgetStateBorderSide;
        expect(chipSide.resolve({})!.color, oc.controlBorder);
        expect(chipSide.resolve({WidgetState.selected})!.color, oc.selectedChipBorder);
        expect(theme.dividerTheme.color, oc.hairline);
      }
    });

    test('switchTheme and chipTheme state contrast meet WCAG AA across all presets', () {
      for (final entry in ThemePresets.palettes.entries) {
        final theme = buildTheme(const Locale('en'), palette: entry.value, key: entry.key);
        final oc = theme.extension<OccasionColors>()!;
        final onTrack = theme.switchTheme.trackColor!.resolve({WidgetState.selected})!;
        final onThumb = theme.switchTheme.thumbColor!.resolve({WidgetState.selected})!;
        final offThumb = theme.switchTheme.thumbColor!.resolve({})!;
        final offOutline = theme.switchTheme.trackOutlineColor!.resolve({})!;
        _expectContrastAtLeast(onTrack, oc.surface, kNonTextContrast, '${entry.key} switchOnTrack');
        _expectContrastAtLeast(onThumb, onTrack, kNonTextContrast, '${entry.key} switchOnThumb');
        _expectContrastAtLeast(offThumb, oc.surfaceAlt, kNonTextContrast, '${entry.key} switchOffThumb');
        _expectContrastAtLeast(offOutline, oc.surface, kNonTextContrast, '${entry.key} switchOffOutline');
        _expectContrastAtLeast(theme.chipTheme.checkmarkColor!, theme.chipTheme.selectedColor!, kBodyContrast,
            '${entry.key} chip checkmark');
      }
    });

    testWidgets('NotificationsPage SwitchListTile sets activeTrackColor and activeThumbColor with >= 3:1 contrast',
        (tester) async {
      tester.view.physicalSize = const Size(400, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(_buildSeed())),
          nowProvider.overrideWith((ref) => Stream.value(_now)),
          connectivityProvider.overrideWith((ref) => Stream.value(false)),
          pushEnvProvider.overrideWithValue(const _FakePushEnv(isSupported: true, permission: 'granted')),
          pushSettingsProvider.overrideWithValue(const PushSettings(enabled: true, vapidKey: 'test-key')),
        ],
        child: _wrapHarness(const NotificationsPage()),
      ));
      await tester.pumpAndSettle();
      final tiles = tester.widgetList<SwitchListTile>(find.byType(SwitchListTile)).toList();
      expect(tiles, isNotEmpty);
      for (final tile in tiles) {
        expect(tile.activeTrackColor, isNotNull);
        expect(tile.activeThumbColor, isNotNull);
        _expectContrastAtLeast(tile.activeThumbColor!, tile.activeTrackColor!, kNonTextContrast, 'SwitchListTile');
      }
    });

    testWidgets('MassSchedulePage ChoiceChips show checkmarks and Activities/Education use PosterFilterPill',
        (tester) async {
      final (router, _) = await _pumpPortal(tester, size: const Size(1400, 1400), locale: const Locale('en'));
      router.go('/mass-schedule');
      await tester.pumpAndSettle();
      final chips = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip)).toList();
      expect(chips, isNotEmpty, reason: '/mass-schedule');
      for (final chip in chips) {
        expect(chip.showCheckmark, isNot(false), reason: '/mass-schedule ChoiceChip must not suppress checkmark');
      }
      for (final route in const ['/church-activities', '/church-education']) {
        router.go(route);
        await tester.pumpAndSettle();
        final pills = tester.widgetList<PosterFilterPill>(find.byType(PosterFilterPill)).toList();
        expect(pills, isNotEmpty, reason: route);
        expect(pills.any((p) => p.selected), isTrue, reason: '$route must mark an active PosterFilterPill');
      }
    });
  });

  group('P17-1 landmarks, skip link & desktop nav keyboard focus', () {
    testWidgets('SkipToMainLink receives first Tab focus, activates main landmark, and nav has selected/expanded state',
        (tester) async {
      final handle = tester.ensureSemantics();
      try {
        final (router, _) = await _pumpPortal(tester, size: const Size(1400, 4000), locale: const Locale('en'));
        expect(find.byType(SkipToMainLink), findsOneWidget);
        expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.role == SemanticsRole.navigation),
            findsWidgets);
        expect(find.byWidgetPredicate((w) => w is SliverSemantics && w.properties.role == SemanticsRole.main),
            findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        final skipOpacity = tester.widget<Opacity>(
          find.descendant(of: find.byType(SkipToMainLink), matching: find.byType(Opacity)),
        );
        expect(skipOpacity.opacity, 1.0);

        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'mainContent');

        final sealInk = find.byKey(const Key('sealTabHome'));
        expect(tester.widget<InkWell>(sealInk).onTap, isNotNull);
        final sealSem = tester.getSemantics(find.ancestor(of: sealInk, matching: find.byType(Semantics)).first);
        expect(sealSem.flagsCollection.isLink, isTrue);
        expect(sealSem.flagsCollection.isButton, isFalse);

        final menuFinder = find.byKey(const Key('servicesMenuButton'));
        expect(menuFinder, findsOneWidget);
        final collapsed = tester.getSemantics(menuFinder);
        expect(collapsed.flagsCollection.isExpanded, Tristate.isFalse);
        await tester.tap(menuFinder);
        await tester.pumpAndSettle();
        expect(tester.getSemantics(menuFinder).flagsCollection.isExpanded, Tristate.isTrue);

        // Navigate to /about (shorter page where Footer is mounted at 4000 px) to verify contentInfo landmark.
        router.go('/about');
        await tester.pumpAndSettle();
        expect(find.byType(PopupMenuItem<String>), findsNothing);
        expect(tester.getSemantics(menuFinder).flagsCollection.isExpanded, Tristate.isFalse);
        expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.role == SemanticsRole.contentInfo),
            findsOneWidget);
      } finally {
        handle.dispose();
      }
    });
  });

  group('P17-1 focus semantics, roles & accessible names', () {
    testWidgets('ActionChipButton, DetailsLink, and LiveStreamBanner keep focus semantics without role conflicts',
        (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(ProviderScope(
          overrides: [
            todaySettingsProvider.overrideWithValue(
              const TodaySettings(liveEnabled: true, liveUrl: 'https://example.org/live', liveLabelEn: 'Sunday Liturgy'),
            ),
            nowProvider.overrideWith((ref) => Stream.value(_now)),
          ],
          child: _wrapHarness(Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ActionChipButton(
                icon: Icons.call,
                label: 'Call',
                color: AppColors.burgundy,
                semanticLabel: 'Call — Office',
                onTap: () {},
              ),
              const DetailsLink(path: '/church-education/angels', title: 'Angels', id: 'angels'),
              const LiveStreamBanner(),
            ],
          )),
        ));
        await tester.pumpAndSettle();

        final actionNode = tester.getSemantics(find.byType(ActionChipButton));
        expect(actionNode.flagsCollection.isButton, isTrue);
        expect(actionNode.flagsCollection.isFocused, isNot(Tristate.none));
        expect(actionNode.label, contains('Call — Office'));

        final detailsNode = tester.getSemantics(find.byKey(const ValueKey('detailsLink-angels')));
        expect(detailsNode.flagsCollection.isLink, isTrue);
        expect(detailsNode.flagsCollection.isButton, isFalse);
        expect(detailsNode.flagsCollection.isFocused, isNot(Tristate.none));

        final liveNode = tester.getSemantics(find.byKey(const Key('liveStreamBanner')));
        expect(liveNode.flagsCollection.isButton, isTrue);
        expect(liveNode.flagsCollection.isFocused, isNot(Tristate.none));
      } finally {
        handle.dispose();
      }
    });

    testWidgets('RemindMeButton satisfies WCAG 2.5.3 Label in Name without nested button roles', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        final futureStart = _now.add(const Duration(hours: 3));
        Future<void> checkState({required List<Reminder> reminders, required String perm, required String visible}) async {
          await tester.pumpWidget(ProviderScope(
            key: ValueKey('$perm-${reminders.length}'),
            overrides: [
              nowProvider.overrideWith((ref) => Stream.value(_now)),
              pushSettingsProvider.overrideWithValue(const PushSettings(enabled: true)),
              pushEnvProvider.overrideWithValue(_FakePushEnv(isSupported: true, permission: perm)),
              pushPermissionProvider.overrideWith((ref) => perm),
              pushPrefsProvider
                  .overrideWith(() => _StaticPushPrefs(PushPrefs(types: const {NotifyType.reminders}, updatedAt: _now))),
              userRemindersProvider.overrideWith(() => _StaticReminders(reminders)),
            ],
            child: _wrapHarness(RemindMeButton(
              eventKey: EventKey.liturgy('fri'),
              title: const {'ar': 'قداس الجمعة', 'en': 'Friday Liturgy'},
              startsAt: futureStart,
            )),
          ));
          await tester.pumpAndSettle();
          final btn = find.byType(RemindMeButton);
          expect(find.descendant(of: btn, matching: find.textContaining(visible)), findsOneWidget);
          final node = tester.getSemantics(btn);
          expect(node.flagsCollection.isButton, isTrue);
          expect(node.label, contains(visible));
          expect(node.label, contains('Friday Liturgy'));
          final outerButtonSem = find.descendant(
            of: btn,
            matching: find.byWidgetPredicate((w) => w is Semantics && w.properties.button == true),
          );
          expect(outerButtonSem, findsOneWidget);
        }

        await checkState(reminders: const [], perm: 'granted', visible: 'Remind me');
        await checkState(
          reminders: [
            Reminder(
              eventKey: EventKey.liturgy('fri'),
              title: const {'ar': 'قداس الجمعة', 'en': 'Friday Liturgy'},
              startsAt: futureStart,
              lead: 30,
              createdAt: _now,
            ),
          ],
          perm: 'granted',
          visible: 'Set',
        );
        await checkState(
          reminders: [
            Reminder(
              eventKey: EventKey.liturgy('fri'),
              title: const {'ar': 'قداس الجمعة', 'en': 'Friday Liturgy'},
              startsAt: futureStart,
              lead: 30,
              createdAt: _now,
            ),
          ],
          perm: 'denied',
          visible: 'Saved',
        );
      } finally {
        handle.dispose();
      }
    });

    testWidgets('AlertBanner and _AnnouncementBanner Learn more buttons include descriptive context', (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await _pumpPortal(tester, size: const Size(1400, 2000), locale: const Locale('en'), seed: _buildSeed(withBanners: true));
        expect(find.bySemanticsLabel('Learn more — Saints revival notice'), findsOneWidget);
        expect(find.bySemanticsLabel('Learn more — Liturgy alert'), findsOneWidget);
      } finally {
        handle.dispose();
      }
    });
  });

  group('P17-1 responsive RTL & LTR matrix (320 / 400 / 1400 px)', () {
    for (final width in const [320.0, 400.0, 1400.0]) {
      for (final lang in const ['ar', 'en']) {
        testWidgets('renders cleanly with landmarks at ${width.toInt()} px ($lang)', (tester) async {
          final handle = tester.ensureSemantics();
          try {
            await _pumpPortal(
              tester,
              size: Size(width, 1600),
              locale: Locale(lang),
              seed: _buildSeed(withBanners: true),
            );
            expect(tester.takeException(), isNull);
            expect(find.byType(SkipToMainLink), findsOneWidget);
            expect(find.byWidgetPredicate((w) => w is SliverSemantics && w.properties.role == SemanticsRole.main),
                findsOneWidget);
          } finally {
            handle.dispose();
          }
        });
      }
    }
  });
}
