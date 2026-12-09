import 'dart:async';
import 'dart:io';

import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/motion_env.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/deferred_loader.dart';
import 'package:church_portal/ui/widgets/feature_gate.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/today_widgets.dart';
import 'package:flutter/semantics.dart' show SemanticsRole;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _appShell(Widget child, {Size size = const Size(1400, 900), bool disableAnimations = false}) => MediaQuery(
      data: MediaQueryData(size: size, disableAnimations: disableAnimations),
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        theme: ThemeData(platform: TargetPlatform.windows),
        home: Scaffold(body: child),
      ),
    );

Future<void> _signalAndFlush(WidgetTester tester) async {
  ContentReady.signal();
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pump();
}

void main() {
  setUp(() {
    CairoTime.ensureInitialized();
    ContentReady.resetForTest();
    MotionEnv.debugIsTestOverride = false;
  });

  tearDown(() {
    MotionEnv.debugIsTestOverride = null;
    ContentReady.resetForTest();
  });

  group('ContentReady.whenSignalled (ADR-129)', () {
    test('resolves immediately off-web without waiting for signal()', () async {
      ContentReady.debugIsWebOverride = false;
      var resolved = false;
      await ContentReady.whenSignalled.then((_) => resolved = true);
      expect(resolved, isTrue);
      expect(ContentReady.signalled, isFalse);
    });

    test('waits for signal() on web and resets cleanly via resetForTest()', () async {
      ContentReady.debugIsWebOverride = true;
      var signalledResolved = false;
      var idleResolved = false;
      ContentReady.whenSignalled.then((_) => signalledResolved = true);
      ContentReady.whenIdle.then((_) => idleResolved = true);
      await Future<void>.delayed(Duration.zero);
      expect(signalledResolved, isFalse);
      expect(idleResolved, isFalse);

      ContentReady.signal();
      await Future<void>.delayed(Duration.zero);
      expect(signalledResolved, isTrue);
      expect(idleResolved, isTrue);

      var secondResolved = false;
      await ContentReady.whenSignalled.then((_) => secondResolved = true);
      expect(secondResolved, isTrue);

      ContentReady.resetForTest();
      expect(ContentReady.signalled, isFalse);
      expect(ContentReady.idle, isFalse);
    });

    test('maxWait is aligned with web/index.html splashDone timeout (<= 9 s) and whenIdle completes post-signal',
        () async {
      final splashJs = File('web/boot_splash.js').readAsStringSync();
      final match = RegExp(r'setTimeout\(splashDone,\s*(\d+)\)').firstMatch(splashJs);
      expect(match, isNotNull, reason: 'web/boot_splash.js must define splashDone fallback timeout');
      final splashTimeoutMs = int.parse(match!.group(1)!);
      expect(ContentReady.maxWait, const Duration(seconds: 9));
      expect(ContentReady.maxWait.inMilliseconds, lessThanOrEqualTo(splashTimeoutMs));

      ContentReady.debugIsWebOverride = true;
      ContentReady.signal();
      await expectLater(ContentReady.whenIdle, completes);
    });

    test('stale afterIdle callback from prior signal() generation does not complete new generation after resetForTest()',
        () async {
      void Function()? pendingIdle;
      ContentReady.debugIsWebOverride = true;
      ContentReady.debugAfterIdleOverride = (fn) => pendingIdle = fn;

      ContentReady.signal();
      expect(pendingIdle, isNotNull);
      expect(ContentReady.signalled, isTrue);
      expect(ContentReady.idle, isFalse);

      ContentReady.resetForTest();
      expect(ContentReady.signalled, isFalse);
      expect(ContentReady.idle, isFalse);

      pendingIdle!();
      await Future<void>.delayed(Duration.zero);
      expect(ContentReady.signalled, isFalse);
      expect(ContentReady.idle, isFalse);
    });
  });

  group('SkeletonBox web gating', () {
    testWidgets('stays static on web until ContentReady.signal(), then pulses', (tester) async {
      ContentReady.debugIsWebOverride = true;
      await tester.pumpWidget(_appShell(const SkeletonBox(height: 24, width: 120)));

      // Static while splash holds readiness (pumpAndSettle must settle with 0 active tickers).
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(SkeletonBox), matching: find.byType(AnimatedBuilder)), findsNothing);

      await _signalAndFlush(tester);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.descendant(of: find.byType(SkeletonBox), matching: find.byType(AnimatedBuilder)), findsOneWidget);
    });

    testWidgets('respects reduced motion / narrow viewport and disposes cleanly before signal', (tester) async {
      ContentReady.debugIsWebOverride = true;
      await tester.pumpWidget(
        _appShell(const SkeletonBox(height: 24, width: 120), size: const Size(390, 844)),
      );
      await tester.pumpAndSettle();
      ContentReady.signal();
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byType(SkeletonBox), matching: find.byType(AnimatedBuilder)), findsNothing);

      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = true;
      await tester.pumpWidget(_appShell(const SkeletonBox(height: 24, width: 120)));
      await tester.pumpWidget(const SizedBox.shrink());
      ContentReady.signal();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('off-web behavior starts pulsing immediately without signal()', (tester) async {
      ContentReady.debugIsWebOverride = false;
      await tester.pumpWidget(_appShell(const SkeletonBox(height: 24, width: 120)));
      expect(find.descendant(of: find.byType(SkeletonBox), matching: find.byType(AnimatedBuilder)), findsOneWidget);
    });
  });

  group('_PulseDot (LiveStreamBanner) web gating', () {
    Widget liveBanner() {
      const liveSettings = TodaySettings(
        liveEnabled: true,
        liveUrl: 'https://example.com/live',
      );
      return ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
          todaySettingsProvider.overrideWithValue(liveSettings),
          nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 12, 7, 10 * 60))),
        ],
        child: _appShell(const LiveStreamBanner()),
      );
    }

    double dotOpacity(WidgetTester tester) => tester
        .widget<FadeTransition>(
          find.descendant(of: find.byKey(const Key('liveStreamBanner')), matching: find.byType(FadeTransition)),
        )
        .opacity
        .value;

    testWidgets('stays solid static on web until ContentReady.signal(), then pulses', (tester) async {
      ContentReady.debugIsWebOverride = true;
      await tester.pumpWidget(liveBanner());
      await tester.pumpAndSettle();
      expect(dotOpacity(tester), 1.0);

      await _signalAndFlush(tester);
      await tester.pump(const Duration(milliseconds: 550));
      expect(dotOpacity(tester), lessThan(1.0));
    });

    testWidgets('disposes before signal and starts immediately off-web', (tester) async {
      ContentReady.debugIsWebOverride = true;
      await tester.pumpWidget(liveBanner());
      await tester.pumpWidget(const SizedBox.shrink());
      ContentReady.signal();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = false;
      await tester.pumpWidget(liveBanner());
      await tester.pump(const Duration(milliseconds: 550));
      expect(dotOpacity(tester), lessThan(1.0));
    });
  });

  group('HeroStage web gating', () {
    Finder kenBurnsTransform() => find.descendant(
          of: find.byType(HeroStage),
          matching: find.ancestor(
            of: find.byKey(const Key('heroStill')),
            matching: find.byType(Transform),
          ),
        );

    testWidgets('waits for ContentReady.whenIdle on web before Ken Burns starts', (tester) async {
      ContentReady.debugIsWebOverride = true;
      await tester.pumpWidget(
        _appShell(const SizedBox(width: 1400, height: 600, child: HeroStage(image: ArtAssets.heroWide, motion: true))),
      );
      await tester.pumpAndSettle();
      expect(kenBurnsTransform(), findsNothing);

      await _signalAndFlush(tester);
      await tester.pump(const Duration(seconds: 15));
      final tx = tester.widget<Transform>(kenBurnsTransform());
      expect(tx.transform.getMaxScaleOnAxis(), greaterThan(1.0));
    });

    testWidgets('never runs Ken Burns when hero video is active on desktop web', (tester) async {
      ContentReady.debugIsWebOverride = true;
      await tester.pumpWidget(
        _appShell(
          const SizedBox(
            width: 1400,
            height: 600,
            child: HeroStage(
              image: ArtAssets.heroWide,
              video: ArtAssets.heroVideo,
              poster: ArtAssets.heroPoster,
              motion: true,
            ),
          ),
        ),
      );
      ContentReady.signal();
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(kenBurnsTransform(), findsNothing);
    });

    testWidgets('stays stopped for motion=false, off-screen, dispose, and starts immediately off-web', (tester) async {
      ContentReady.debugIsWebOverride = true;
      await tester.pumpWidget(
        _appShell(const SizedBox(width: 1400, height: 600, child: HeroStage(image: ArtAssets.heroWide, motion: false))),
      );
      ContentReady.signal();
      await tester.pumpAndSettle();
      expect(kenBurnsTransform(), findsNothing);

      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = true;
      final scroll = ScrollController(initialScrollOffset: 2400);
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        _appShell(
          SingleChildScrollView(
            controller: scroll,
            child: const Column(
              children: [
                SizedBox(width: 1400, height: 600, child: HeroStage(image: ArtAssets.heroWide, motion: true)),
                SizedBox(height: 3000),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      ContentReady.signal();
      await tester.pumpAndSettle();

      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = true;
      await tester.pumpWidget(
        _appShell(const SizedBox(width: 1400, height: 600, child: HeroStage(image: ArtAssets.heroWide, motion: true))),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      ContentReady.signal();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = false;
      await tester.pumpWidget(
        _appShell(const SizedBox(width: 1400, height: 600, child: HeroStage(image: ArtAssets.heroWide, motion: true))),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 15));
      final tx = tester.widget<Transform>(kenBurnsTransform());
      expect(tx.transform.getMaxScaleOnAxis(), greaterThan(1.0));
    });
  });

  group('BootSafeSpinner (FeatureGate / DeferredLoader) web gating', () {
    testWidgets('stays static determinate before ContentReady.signal() and spins after', (tester) async {
      ContentReady.debugIsWebOverride = true;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            featuresReadyProvider.overrideWithValue(false),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
          ],
          child: _appShell(const FeatureGate(path: '/', child: SizedBox())),
        ),
      );
      await tester.pumpAndSettle();
      final before = tester.widget<CircularProgressIndicator>(find.byKey(const Key('featuresLoading')));
      expect(before.value, isNotNull);

      await _signalAndFlush(tester);
      final after = tester.widget<CircularProgressIndicator>(find.byKey(const Key('featuresLoading')));
      expect(after.value, isNull);
    });

    testWidgets('DeferredLoader BootSafeSpinner stays static determinate before signal and spins after',
        (tester) async {
      ContentReady.debugIsWebOverride = true;
      final load = Completer<void>();
      await tester.pumpWidget(
        _appShell(
          DeferredLoader(
            loadLibrary: () => load.future,
            builder: (_) => const Text('ready'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final before = tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator));
      expect(before.value, isNotNull);

      await _signalAndFlush(tester);
      final after = tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator));
      expect(after.value, isNull);

      load.complete();
      await tester.pumpAndSettle();
      expect(find.text('ready'), findsOneWidget);
    });

    testWidgets('BootSafeSpinner exposes loadingSpinner semantics without 75% progress value before signal',
        (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        ContentReady.debugIsWebOverride = true;
        final load = Completer<void>();
        await tester.pumpWidget(
          _appShell(
            DeferredLoader(
              loadLibrary: () => load.future,
              builder: (_) => const Text('ready'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final node = tester.getSemantics(find.byType(BootSafeSpinner));
        expect(node.getSemanticsData().role, SemanticsRole.loadingSpinner);
        expect(node.getSemanticsData().value, isEmpty);
        expect(node.getSemanticsData().label, 'Loading page…');

        await _signalAndFlush(tester);
        final afterNode = tester.getSemantics(find.byType(BootSafeSpinner));
        expect(afterNode.getSemanticsData().role, SemanticsRole.loadingSpinner);
        expect(afterNode.getSemanticsData().value, isEmpty);

        load.complete();
        await tester.pumpAndSettle();
      } finally {
        semantics.dispose();
      }
    });
  });
}
