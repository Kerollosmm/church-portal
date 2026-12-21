import 'dart:ui' show Tristate;

import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/motion_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/readings_widgets.dart' show kDarkReadingColors;
import 'package:church_portal/ui/widgets/a11y.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/today_widgets.dart';
import 'package:flutter/rendering.dart' show SemanticsNode;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _now = CairoTime.at(2026, 12, 7, 19 * 60);

const _liveSettings = TodaySettings(
  liveEnabled: true,
  liveUrl: 'https://www.youtube.com/live/church-liturgy',
  liveLabelAr: 'قداس الأحد المباشر',
  liveLabelEn: 'Sunday Liturgy Live',
);

Widget _wrap({
  required Widget child,
  Locale locale = const Locale('en'),
  Size size = const Size(1280, 800),
  bool disableAnimations = false,
  double textScale = 1.0,
  FeatureSettings? features,
  TodaySettings? today,
  ThemePalette palette = ThemePresets.goldenHourPalette,
  String themeKey = ThemePresets.goldenHour,
}) {
  final effectiveFeatures = features ??
      FeatureSettings.fromMap({
        'liveEnabled': true,
        'liveUrl': _liveSettings.liveUrl,
        'liveLabelAr': _liveSettings.liveLabelAr,
        'liveLabelEn': _liveSettings.liveLabelEn,
        'heroMotion': false,
      });
  final effectiveToday = today ?? effectiveFeatures.today;
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      featuresProvider.overrideWithValue(effectiveFeatures),
      featuresReadyProvider.overrideWithValue(true),
      todaySettingsProvider.overrideWithValue(effectiveToday),
      nowProvider.overrideWith((_) => Stream.value(_now)),
    ],
    child: MediaQuery(
      data: MediaQueryData(
        size: size,
        disableAnimations: disableAnimations,
        textScaler: TextScaler.linear(textScale),
      ),
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        theme: buildTheme(locale, palette: palette, key: themeKey).copyWith(
          platform: TargetPlatform.linux,
        ),
        home: Scaffold(body: child),
      ),
    ),
  );
}

double _dotOpacity(WidgetTester tester, Finder container) => tester
    .widget<FadeTransition>(
      find.descendant(of: container, matching: find.byType(FadeTransition)),
    )
    .opacity
    .value;

bool _hasNestedButtonSemantics(SemanticsNode node) {
  var nested = false;
  void visit(SemanticsNode child) {
    if (child.flagsCollection.isButton) {
      nested = true;
      return;
    }
    child.visitChildren((c) {
      visit(c);
      return !nested;
    });
  }

  node.visitChildren((c) {
    visit(c);
    return !nested;
  });
  return nested;
}

void main() {
  setUp(() {
    CairoTime.ensureInitialized();
    userMotionPaused.value = false;
    ContentReady.resetForTest();
    ContentReady.debugIsWebOverride = false;
  });

  tearDown(() {
    userMotionPaused.value = false;
    MotionEnv.debugIsTestOverride = null;
    ContentReady.resetForTest();
  });

  group('LiveStreamBanner pause toggle & reduced-motion auto-pause', () {
    testWidgets('_PulseDot auto-pauses under MediaQuery.disableAnimations while allowing manual toggle', (tester) async {
      MotionEnv.debugIsTestOverride = false;

      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(_wrap(
          child: const LiveStreamBanner(),
          disableAnimations: true,
          locale: const Locale('en'),
        ));
        await tester.pump(const Duration(milliseconds: 550));

        // Auto-paused: dot stays steady at opacity 1.0, toggle reflects paused (Play animation).
        final banner = find.byKey(const Key('liveStreamBanner'));
        final toggle = find.byKey(const Key('liveStreamMotionToggle'));
        expect(_dotOpacity(tester, banner), 1.0);
        expect(find.descendant(of: toggle, matching: find.byIcon(Icons.play_arrow_rounded)), findsOneWidget);
        expect(tester.getSemantics(toggle).label, contains('Play animation'));

        // Manual toggle resumes animation despite OS disableAnimations.
        await tester.tap(toggle);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 550));
        expect(_dotOpacity(tester, banner), lessThan(1.0));
        expect(find.descendant(of: toggle, matching: find.byIcon(Icons.pause_rounded)), findsOneWidget);
        expect(tester.getSemantics(toggle).label, contains('Pause animation'));

        // Toggling again returns to paused at steady opacity 1.0.
        await tester.tap(toggle);
        await tester.pump();
        expect(_dotOpacity(tester, banner), 1.0);
        expect(find.descendant(of: toggle, matching: find.byIcon(Icons.play_arrow_rounded)), findsOneWidget);
        expect(tester.getSemantics(toggle).label, contains('Play animation'));
      } finally {
        handle.dispose();
      }
    });

    testWidgets('48x48dp keyboard-focusable (Tab + Enter/Space) toggle with localized Arabic & English semantics without HeroStage',
        (tester) async {
      MotionEnv.debugIsTestOverride = false;

      final handle = tester.ensureSemantics();
      try {
        for (final (locale, pauseLabel, playLabel) in [
          (const Locale('en'), 'Pause animation', 'Play animation'),
          (const Locale('ar'), 'إيقاف الحركة', 'تشغيل الحركة'),
        ]) {
          userMotionPaused.value = false;
          await tester.pumpWidget(_wrap(
            child: const LiveStreamBanner(),
            locale: locale,
          ));
          await tester.pump();

          expect(find.byType(HeroStage), findsNothing);
          expect(find.byKey(const Key('heroMotionToggle')), findsNothing);

          final toggle = find.byKey(const Key('liveStreamMotionToggle'));
          expect(toggle, findsOneWidget);

          final size = tester.getSize(toggle);
          expect(size.width, greaterThanOrEqualTo(48), reason: locale.languageCode);
          expect(size.height, greaterThanOrEqualTo(48), reason: locale.languageCode);

          final toggleNodeBefore = tester.getSemantics(toggle);
          expect(toggleNodeBefore.flagsCollection.isButton, isTrue);
          expect(toggleNodeBefore.flagsCollection.isFocused, isNot(Tristate.none));
          expect(toggleNodeBefore.label, contains(pauseLabel));

          // Move keyboard focus via Tab until liveStreamMotionToggle is focused.
          var reached = false;
          for (var i = 0; i < 6; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
            if (tester.getSemantics(toggle).flagsCollection.isFocused == Tristate.isTrue) {
              reached = true;
              break;
            }
          }
          expect(reached, isTrue, reason: 'Tab must focus liveStreamMotionToggle (${locale.languageCode})');

          // Activate with Enter -> pauses animation & updates label.
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.pump();
          expect(userMotionPaused.value, isTrue);
          expect(tester.getSemantics(toggle).label, contains(playLabel));
          expect(_dotOpacity(tester, find.byKey(const Key('liveStreamBanner'))), 1.0);

          // Activate with Space -> resumes animation & updates label back.
          await tester.sendKeyEvent(LogicalKeyboardKey.space);
          await tester.pump();
          expect(userMotionPaused.value, isFalse);
          expect(tester.getSemantics(toggle).label, contains(pauseLabel));
        }
      } finally {
        handle.dispose();
      }
    });

    testWidgets('stays synchronized with HeroMotionToggle via userMotionPaused', (tester) async {
      MotionEnv.debugIsTestOverride = false;
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(
        child: const Column(
          children: [
            LiveStreamBanner(),
            SizedBox(width: 800, height: 320, child: HeroStage(image: ArtAssets.heroWide, motion: true)),
          ],
        ),
      ));
      await tester.pump();

      final bannerToggle = find.byKey(const Key('liveStreamMotionToggle'));
      final heroToggle = find.byKey(const Key('heroMotionToggle'));
      expect(bannerToggle, findsOneWidget);
      expect(heroToggle, findsOneWidget);

      await tester.tap(bannerToggle);
      await tester.pump();
      expect(userMotionPaused.value, isTrue);
      expect(find.descendant(of: heroToggle, matching: find.byIcon(Icons.play_arrow_rounded)), findsOneWidget);

      await tester.tap(heroToggle);
      await tester.pump();
      expect(userMotionPaused.value, isFalse);
      expect(find.descendant(of: bannerToggle, matching: find.byIcon(Icons.pause_rounded)), findsOneWidget);
    });
  });

  group('TopUtilityBar _LiveBadge bounded pulse (WCAG 2.2 SC 2.2.2)', () {
    testWidgets('_PulseDot inside _LiveBadge stops automatically within 5 seconds at steady opacity 1.0', (tester) async {
      MotionEnv.debugIsTestOverride = false;

      await tester.pumpWidget(_wrap(
        child: const TopUtilityBar(location: '/readings'),
      ));
      await tester.pump();

      final badge = find.byKey(const Key('topBarLiveBadge'));
      expect(badge, findsOneWidget);
      expect(find.byKey(const Key('liveStreamBanner')), findsNothing);

      // Pulses initially.
      await tester.pump(const Duration(milliseconds: 550));
      expect(_dotOpacity(tester, badge), lessThan(1.0));

      // Stops automatically at <= 4.4s (4.0s bound) at steady opacity 1.0.
      await tester.pump(const Duration(milliseconds: 3850));
      expect(_dotOpacity(tester, badge), 1.0);

      // Stays steady at opacity 1.0 afterwards (no further pulsing).
      await tester.pump(const Duration(milliseconds: 550));
      expect(_dotOpacity(tester, badge), 1.0);
    });
  });

  group('Layout, sibling semantics, contrast & duplicate CTA exclusivity', () {
    testWidgets('390px & 500px AppShell: no nested button semantics, no seal overlap, no overflow, duplicate CTA fix intact',
        (tester) async {
      final handle = tester.ensureSemantics();
      try {
        for (final width in [390.0, 500.0]) {
          tester.view.physicalSize = Size(width, 844);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(_wrap(
            size: Size(width, 844),
            locale: const Locale('ar'),
            child: const AppShell(location: '/', child: SizedBox.expand()),
          ));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'width=$width');

          // Duplicate live CTA fix intact: banner on '/', badge hidden on '/'.
          final banner = find.byKey(const Key('liveStreamBanner'));
          final toggle = find.byKey(const Key('liveStreamMotionToggle'));
          expect(banner, findsOneWidget, reason: 'width=$width');
          expect(toggle, findsOneWidget, reason: 'width=$width');
          expect(find.byKey(const Key('topBarLiveBadge')), findsNothing, reason: 'width=$width');

          // Sibling interactive semantics — no nested buttons.
          final bannerNode = tester.getSemantics(banner);
          final toggleNode = tester.getSemantics(toggle);
          expect(bannerNode.flagsCollection.isButton, isTrue);
          expect(toggleNode.flagsCollection.isButton, isTrue);
          expect(_hasNestedButtonSemantics(bannerNode), isFalse);
          expect(bannerNode.id, isNot(toggleNode.id));

          // Touch target >= 48x48dp and fully inside viewport.
          final toggleRect = tester.getRect(toggle);
          expect(toggleRect.width, greaterThanOrEqualTo(48));
          expect(toggleRect.height, greaterThanOrEqualTo(48));
          expect(toggleRect.right, lessThanOrEqualTo(width + 0.5));
          expect(toggleRect.left, greaterThanOrEqualTo(-0.5));

          // No church seal overlap.
          final sealRect = tester.getRect(find.byKey(const Key('sealTabHome')));
          final bannerRect = tester.getRect(banner);
          expect(sealRect.bottom, lessThanOrEqualTo(bannerRect.top + 0.5), reason: 'width=$width');
          expect(sealRect.overlaps(toggleRect), isFalse, reason: 'width=$width');
        }
      } finally {
        handle.dispose();
      }
    });

    testWidgets('320px at 200% text scale (ar & en): no overflow and 48x48 pause target preserved', (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final locale in const [Locale('ar'), Locale('en')]) {
        await tester.pumpWidget(_wrap(
          size: const Size(320, 900),
          locale: locale,
          textScale: 2.0,
          child: const LiveStreamBanner(),
        ));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: locale.languageCode);
        final toggle = find.byKey(const Key('liveStreamMotionToggle'));
        expect(toggle, findsOneWidget);
        final size = tester.getSize(toggle);
        expect(size.width, greaterThanOrEqualTo(48));
        expect(size.height, greaterThanOrEqualTo(48));
      }
    });

    test('onLive vs live contrast >= 3:1 across Golden Hour, Holy Week, and Dark Reading themes', () {
      for (final (name, oc) in [
        ('Golden Hour', OccasionColors(ThemePresets.goldenHourPalette, key: ThemePresets.goldenHour)),
        ('Holy Week', OccasionColors(ThemePresets.palettes[ThemePresets.holyWeek]!, key: ThemePresets.holyWeek)),
        ('Dark Reading', kDarkReadingColors),
      ]) {
        final ratio = contrastRatio(oc.onLive.toARGB32(), oc.live.toARGB32());
        expect(ratio, greaterThanOrEqualTo(3.0), reason: '$name onLive/live contrast was $ratio');
      }
    });
  });
}
