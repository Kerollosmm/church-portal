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

class _WrapOpts {
  final Locale locale;
  final MediaQueryData media;
  final bool heroMotion;
  final TargetPlatform platform;
  final String? themeKey;
  const _WrapOpts({
    this.locale = const Locale('en'),
    this.media = const MediaQueryData(size: Size(1280, 800)),
    this.heroMotion = false,
    this.platform = TargetPlatform.linux,
    this.themeKey,
  });
}

Widget _wrap(
  Widget child, {
  Locale locale = const Locale('en'),
  MediaQueryData media = const MediaQueryData(size: Size(1280, 800)),
  _WrapOpts? opts,
}) {
  final o = opts ?? _WrapOpts(locale: locale, media: media);
  final themeKey = o.themeKey ?? ThemePresets.goldenHour;
  final palette = ThemePresets.palettes[themeKey] ?? ThemePresets.goldenHourPalette;
  final effectiveFeatures = FeatureSettings.fromMap({
    'liveEnabled': true,
    'liveUrl': _liveSettings.liveUrl,
    'liveLabelAr': _liveSettings.liveLabelAr,
    'liveLabelEn': _liveSettings.liveLabelEn,
    'heroMotion': o.heroMotion,
    if (o.themeKey != null) 'occasions': {'theme': o.themeKey, 'followSeason': false},
  });
  return ProviderScope(
    key: UniqueKey(),
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
      featuresProvider.overrideWithValue(effectiveFeatures),
      featuresReadyProvider.overrideWithValue(true),
      todaySettingsProvider.overrideWithValue(effectiveFeatures.today),
      nowProvider.overrideWith((_) => Stream.value(_now)),
      if (o.themeKey != null)
        activeThemeProvider.overrideWithValue(ActiveTheme(themeKey, ThemeSource.manual, palette)),
    ],
    child: MediaQuery(
      data: o.media,
      child: MaterialApp(
        locale: o.locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        theme: buildTheme(
          o.locale,
          palette: palette,
          key: themeKey,
        ).copyWith(
          platform: o.platform,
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
    MotionEnv.debugSaveDataOverride = null;
    ContentReady.resetForTest();
  });

  group('LiveStreamBanner pause toggle & reduced-motion auto-pause', () {
    testWidgets('_PulseDot auto-pauses under MediaQuery.disableAnimations while allowing manual toggle', (tester) async {
      MotionEnv.debugIsTestOverride = false;

      final handle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(_wrap(
          const LiveStreamBanner(),
          locale: const Locale('en'),
          media: const MediaQueryData(
            size: Size(1280, 800),
            disableAnimations: true,
          ),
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
            const LiveStreamBanner(),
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
        const Column(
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

    testWidgets('omits dead toggle on Android/iOS, Save-Data, and <600px viewports; updates live across 600px resize',
        (tester) async {
      MotionEnv.debugIsTestOverride = false;

      // Native Android and iOS suppress pulsing -> toggle must stay hidden even with showMotionToggle: true.
      for (final platform in const [TargetPlatform.android, TargetPlatform.iOS]) {
        await tester.pumpWidget(_wrap(
          const LiveStreamBanner(showMotionToggle: true),
          opts: _WrapOpts(platform: platform),
        ));
        await tester.pump();
        expect(find.byKey(const Key('liveStreamBanner')), findsOneWidget, reason: platform.name);
        expect(find.byKey(const Key('liveStreamMotionToggle')), findsNothing, reason: platform.name);
      }

      // Save-Data suppresses pulsing -> toggle must stay hidden even on 1280px desktop.
      MotionEnv.debugSaveDataOverride = true;
      await tester.pumpWidget(_wrap(const LiveStreamBanner(showMotionToggle: true)));
      await tester.pump();
      expect(find.byKey(const Key('liveStreamBanner')), findsOneWidget);
      expect(find.byKey(const Key('liveStreamMotionToggle')), findsNothing);
      MotionEnv.debugSaveDataOverride = null;

      // Resizing across the 600px breakpoint immediately toggles visibility without stale state.
      for (final (width, expected) in [(599.0, findsNothing), (600.0, findsOneWidget), (599.0, findsNothing)]) {
        await tester.pumpWidget(_wrap(
          const LiveStreamBanner(),
          media: MediaQueryData(size: Size(width, 844)),
        ));
        await tester.pump();
        expect(find.byKey(const Key('liveStreamMotionToggle')), expected, reason: 'width=$width');
      }
    });

    testWidgets('1366px desktop Home deduplicates toggle when HeroMotionToggle renders and pauses _PulseDot via heroMotionToggle',
        (tester) async {
      MotionEnv.debugIsTestOverride = false;
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(
        const AppShell(
          location: '/',
          child: SizedBox(
            width: 1366,
            height: 420,
            child: HeroStage(image: ArtAssets.heroWide, motion: true),
          ),
        ),
        opts: const _WrapOpts(
          locale: Locale('ar'),
          media: MediaQueryData(size: Size(1366, 900)),
          heroMotion: true,
        ),
      ));
      await tester.pump();

      final banner = find.byKey(const Key('liveStreamBanner'));
      final heroToggle = find.byKey(const Key('heroMotionToggle'));
      expect(banner, findsOneWidget);
      expect(heroToggle, findsOneWidget);
      expect(find.byKey(const Key('liveStreamMotionToggle')), findsNothing);

      // Dot pulses initially on desktop Home.
      await tester.pump(const Duration(milliseconds: 550));
      expect(_dotOpacity(tester, banner), lessThan(1.0));

      // Tapping HeroMotionToggle stops _PulseDot at steady opacity 1.0 (WCAG 2.2 SC 2.2.2).
      await tester.tap(heroToggle);
      await tester.pump();
      expect(userMotionPaused.value, isTrue);
      expect(_dotOpacity(tester, banner), 1.0);
    });

    testWidgets('1366px desktop Home restores liveStreamMotionToggle when HeroMotionToggle scrolls out of view and re-hides when scrolled back',
        (tester) async {
      MotionEnv.debugIsTestOverride = false;
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final scrollController = ScrollController();
      addTearDown(scrollController.dispose);

      await tester.pumpWidget(_wrap(
        AppShell(
          location: '/',
          child: SingleChildScrollView(
            controller: scrollController,
            child: const Column(
              children: [
                SizedBox(
                  width: 1366,
                  height: 420,
                  child: HeroStage(image: ArtAssets.heroWide, motion: true),
                ),
                SizedBox(height: 1600),
              ],
            ),
          ),
        ),
        opts: const _WrapOpts(
          locale: Locale('ar'),
          media: MediaQueryData(size: Size(1366, 900)),
          heroMotion: true,
        ),
      ));
      await tester.pump();

      final banner = find.byKey(const Key('liveStreamBanner'));
      final bannerToggle = find.byKey(const Key('liveStreamMotionToggle'));
      final heroToggle = find.byKey(const Key('heroMotionToggle'));

      // At scroll offset 0, HeroMotionToggle is visible -> banner toggle is suppressed.
      expect(heroToggle, findsOneWidget);
      expect(bannerToggle, findsNothing);

      // Scroll below the hero so HeroMotionToggle leaves the viewport -> banner toggle restores.
      scrollController.jumpTo(520);
      await tester.pump();
      expect(bannerToggle, findsOneWidget);
      expect(tester.getSize(bannerToggle).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(bannerToggle).height, greaterThanOrEqualTo(48));

      // Visitor can pause _PulseDot directly from the persistent live banner while scrolled down.
      await tester.pump(const Duration(milliseconds: 550));
      expect(_dotOpacity(tester, banner), lessThan(1.0));
      await tester.tap(bannerToggle);
      await tester.pump();
      expect(userMotionPaused.value, isTrue);
      expect(_dotOpacity(tester, banner), 1.0);

      // Scrolling back to the hero re-hides the banner toggle and keeps HeroMotionToggle in sync.
      scrollController.jumpTo(0);
      await tester.pump();
      expect(bannerToggle, findsNothing);
      expect(find.descendant(of: heroToggle, matching: find.byIcon(Icons.play_arrow_rounded)), findsOneWidget);
    });

    testWidgets('1366px desktop Home retains liveStreamMotionToggle when HeroMotionToggle is absent (heroMotion: false, Holy Week, or disableAnimations)',
        (tester) async {
      MotionEnv.debugIsTestOverride = false;
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final cases = <(String, _WrapOpts, bool)>[
        (
          'admin heroMotion: false',
          const _WrapOpts(media: MediaQueryData(size: Size(1366, 900)), heroMotion: false),
          false,
        ),
        (
          'Holy Week static hero',
          const _WrapOpts(
            media: MediaQueryData(size: Size(1366, 900)),
            heroMotion: true,
            themeKey: ThemePresets.holyWeek,
          ),
          false,
        ),
        (
          'OS disableAnimations',
          const _WrapOpts(
            media: MediaQueryData(size: Size(1366, 900), disableAnimations: true),
            heroMotion: true,
          ),
          true,
        ),
      ];

      for (final (label, opts, heroStageMotion) in cases) {
        userMotionPaused.value = false;
        await tester.pumpWidget(_wrap(
          AppShell(
            location: '/',
            child: SizedBox(
              width: 1366,
              height: 420,
              child: HeroStage(image: ArtAssets.heroWide, motion: heroStageMotion),
            ),
          ),
          opts: opts,
        ));
        await tester.pump();

        expect(find.byKey(const Key('heroMotionToggle')), findsNothing, reason: label);
        final toggle = find.byKey(const Key('liveStreamMotionToggle'));
        expect(toggle, findsOneWidget, reason: label);
        final size = tester.getSize(toggle);
        expect(size.width, greaterThanOrEqualTo(48), reason: label);
        expect(size.height, greaterThanOrEqualTo(48), reason: label);
      }
    });
  });

  group('TopUtilityBar _LiveBadge bounded pulse (WCAG 2.2 SC 2.2.2)', () {
    testWidgets('_PulseDot inside _LiveBadge stops automatically within 5 seconds at steady opacity 1.0', (tester) async {
      MotionEnv.debugIsTestOverride = false;

      await tester.pumpWidget(_wrap(
        const TopUtilityBar(location: '/readings'),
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
            const AppShell(location: '/', child: SizedBox.expand()),
            locale: const Locale('ar'),
            media: MediaQueryData(size: Size(width, 844)),
          ));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'width=$width');

          // Duplicate live CTA fix intact: banner on '/', badge hidden on '/', dead toggle omitted < 600px.
          final banner = find.byKey(const Key('liveStreamBanner'));
          final toggle = find.byKey(const Key('liveStreamMotionToggle'));
          expect(banner, findsOneWidget, reason: 'width=$width');
          expect(toggle, findsNothing, reason: 'width=$width');
          expect(find.byKey(const Key('topBarLiveBadge')), findsNothing, reason: 'width=$width');

          // Interactive banner semantics without nested buttons.
          final bannerNode = tester.getSemantics(banner);
          expect(bannerNode.flagsCollection.isButton, isTrue);
          expect(_hasNestedButtonSemantics(bannerNode), isFalse);

          // No church seal overlap.
          final sealRect = tester.getRect(find.byKey(const Key('sealTabHome')));
          final bannerRect = tester.getRect(banner);
          expect(sealRect.bottom, lessThanOrEqualTo(bannerRect.top + 0.5), reason: 'width=$width');
        }
      } finally {
        handle.dispose();
      }
    });

    testWidgets('320px at 200% text scale (ar & en): no overflow and dead pause toggle omitted', (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final locale in const [Locale('ar'), Locale('en')]) {
        await tester.pumpWidget(_wrap(
          const LiveStreamBanner(),
          locale: locale,
          media: const MediaQueryData(
            size: Size(320, 900),
            textScaler: TextScaler.linear(2.0),
          ),
        ));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull, reason: locale.languageCode);
        expect(find.byKey(const Key('liveStreamBanner')), findsOneWidget, reason: locale.languageCode);
        expect(find.byKey(const Key('liveStreamMotionToggle')), findsNothing, reason: locale.languageCode);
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
