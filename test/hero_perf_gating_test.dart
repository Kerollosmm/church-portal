import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/motion_env.dart';
import 'package:church_portal/ui/widgets/a11y.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/hero_ambient_io.dart' as ambient_io;
import 'package:church_portal/ui/widgets/hero_video_io.dart' as video_io;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _shell(
  Widget child, {
  Size size = const Size(1400, 900),
  bool disableAnimations = false,
  TargetPlatform platform = TargetPlatform.windows,
}) =>
    MediaQuery(
      data: MediaQueryData(size: size, disableAnimations: disableAnimations),
      child: MaterialApp(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: appLocalizationsDelegates,
        theme: ThemeData(platform: platform),
        home: Scaffold(body: child),
      ),
    );

void main() {
  setUp(() {
    ContentReady.resetForTest();
    ContentReady.debugIsWebOverride = true;
    MotionEnv.debugIsTestOverride = false;
    MotionEnv.debugSaveDataOverride = false;
    HeroStage.debugPostQuietDelayOverride = null;
    HeroStage.debugHeroAmbientInDomOverride = true;
    HeroStage.debugOnHeroClipLoad = null;
    HeroStage.debugOnHeroDomLoad = null;
    userMotionPaused.value = false;
  });

  tearDown(() {
    HeroStage.debugPostQuietDelayOverride = null;
    HeroStage.debugHeroAmbientInDomOverride = null;
    HeroStage.debugOnHeroClipLoad = null;
    HeroStage.debugOnHeroDomLoad = null;
    MotionEnv.debugIsTestOverride = null;
    MotionEnv.debugSaveDataOverride = null;
    userMotionPaused.value = false;
    ContentReady.resetForTest();
  });

  group('HeroStage post-quiet idle and viewport gating', () {
    testWidgets('waits for both ContentReady.whenIdle and postQuietDelay before loading hero_clip and hero_dom',
        (tester) async {
      var clipLoads = 0;
      var domLoads = 0;
      HeroStage.debugOnHeroClipLoad = () => clipLoads++;
      HeroStage.debugOnHeroDomLoad = () => domLoads++;

      await tester.pumpWidget(
        _shell(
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
      await tester.pump();

      // Before ContentReady.signal(): nothing loaded.
      expect(clipLoads, 0);
      expect(domLoads, 0);

      // Signal content ready -> whenIdle completes, but postQuietDelay has not elapsed yet.
      ContentReady.signal();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(clipLoads, 0);
      expect(domLoads, 0);

      // Advance past postQuietDelay (1200 ms total).
      await tester.pump(const Duration(milliseconds: 800));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(clipLoads, 1);
      expect(domLoads, 1);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(video_io.HeroVideo), findsOneWidget);
      expect(find.byType(ambient_io.HeroAmbientLayer), findsOneWidget);
    });

    testWidgets('scrolling past HeroStage before postQuietDelay keeps deferred layers unmounted until hero returns',
        (tester) async {
      var clipLoads = 0;
      var domLoads = 0;
      HeroStage.debugOnHeroClipLoad = () => clipLoads++;
      HeroStage.debugOnHeroDomLoad = () => domLoads++;
      final scroll = ScrollController();
      addTearDown(scroll.dispose);

      await tester.pumpWidget(
        _shell(
          SingleChildScrollView(
            controller: scroll,
            child: const Column(
              children: [
                SizedBox(
                  width: 1400,
                  height: 600,
                  child: HeroStage(
                    image: ArtAssets.heroWide,
                    video: ArtAssets.heroVideo,
                    poster: ArtAssets.heroPoster,
                    motion: true,
                  ),
                ),
                SizedBox(height: 3000),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      ContentReady.signal();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      // Visitor scrolls past hero before postQuietDelay completes.
      scroll.jumpTo(1500);
      await tester.pump();
      await tester.pump(HeroStage.postQuietDelay + const Duration(milliseconds: 200));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      expect(clipLoads, 0);
      expect(domLoads, 0);
      expect(find.byType(video_io.HeroVideo), findsNothing);
      expect(find.byType(ambient_io.HeroAmbientLayer), findsNothing);

      // Visitor scrolls back to hero: deferred layers load and mount now.
      scroll.jumpTo(0);
      await tester.pump();
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      expect(clipLoads, 1);
      expect(domLoads, 1);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(video_io.HeroVideo), findsOneWidget);
      expect(find.byType(ambient_io.HeroAmbientLayer), findsOneWidget);
    });

    testWidgets('mobile viewport (< 600 px), reduced motion, Save-Data, and motion=false never load deferred layers',
        (tester) async {
      var clipLoads = 0;
      var domLoads = 0;
      HeroStage.debugOnHeroClipLoad = () => clipLoads++;
      HeroStage.debugOnHeroDomLoad = () => domLoads++;

      Future<void> pumpAndSettlePostQuiet(Widget child) async {
        ContentReady.resetForTest();
        ContentReady.debugIsWebOverride = true;
        await tester.pumpWidget(child);
        await tester.pump();
        ContentReady.signal();
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
        await tester.pump(HeroStage.postQuietDelay + const Duration(milliseconds: 200));
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        await tester.pump();
      }

      const stage = SizedBox(
        width: 500,
        height: 400,
        child: HeroStage(
          image: ArtAssets.heroWide,
          video: ArtAssets.heroVideo,
          poster: ArtAssets.heroPoster,
          motion: true,
        ),
      );

      // 1. Mobile viewport (< 600 px)
      await pumpAndSettlePostQuiet(_shell(stage, size: const Size(390, 844)));
      expect(clipLoads, 0);
      expect(domLoads, 0);

      // 2. Reduced motion
      await pumpAndSettlePostQuiet(_shell(stage, size: const Size(1400, 900), disableAnimations: true));
      expect(clipLoads, 0);
      expect(domLoads, 0);

      // 3. Save-Data
      MotionEnv.debugSaveDataOverride = true;
      await pumpAndSettlePostQuiet(_shell(stage, size: const Size(1400, 900)));
      expect(clipLoads, 0);
      expect(domLoads, 0);
      MotionEnv.debugSaveDataOverride = false;

      // 4. Admin motion=false
      await pumpAndSettlePostQuiet(
        _shell(
          const SizedBox(
            width: 1400,
            height: 600,
            child: HeroStage(
              image: ArtAssets.heroWide,
              video: ArtAssets.heroVideo,
              poster: ArtAssets.heroPoster,
              motion: false,
            ),
          ),
        ),
      );
      expect(clipLoads, 0);
      expect(domLoads, 0);
    });

    testWidgets('pauses video and ambient playback on off-screen scroll, tab backgrounding, and HeroMotionToggle',
        (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);

      await tester.pumpWidget(
        _shell(
          SingleChildScrollView(
            controller: scroll,
            child: const Column(
              children: [
                SizedBox(
                  width: 1400,
                  height: 600,
                  child: HeroStage(
                    image: ArtAssets.heroWide,
                    video: ArtAssets.heroVideo,
                    poster: ArtAssets.heroPoster,
                    motion: true,
                  ),
                ),
                SizedBox(height: 3000),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      ContentReady.signal();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pump(HeroStage.postQuietDelay + const Duration(milliseconds: 200));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      video_io.HeroVideo videoWidget() => tester.widget<video_io.HeroVideo>(find.byType(video_io.HeroVideo));
      ambient_io.HeroAmbientLayer ambientWidget() =>
          tester.widget<ambient_io.HeroAmbientLayer>(find.byType(ambient_io.HeroAmbientLayer));

      expect(videoWidget().play, isTrue);
      expect(ambientWidget().play, isTrue);

      // 1. Scroll off-screen -> play becomes false.
      scroll.jumpTo(1500);
      await tester.pump();
      expect(videoWidget().play, isFalse);
      expect(ambientWidget().play, isFalse);

      // Scroll back -> play resumes.
      scroll.jumpTo(0);
      await tester.pump();
      expect(videoWidget().play, isTrue);
      expect(ambientWidget().play, isTrue);

      // 2. Tab backgrounding -> play becomes false.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(videoWidget().play, isFalse);
      expect(ambientWidget().play, isFalse);

      // Foregrounded -> play resumes.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(videoWidget().play, isTrue);
      expect(ambientWidget().play, isTrue);

      // 3. HeroMotionToggle -> pauses video and suppresses ambient layer.
      await tester.tap(find.byKey(const Key('heroMotionToggle')));
      await tester.pump();
      expect(userMotionPaused.value, isTrue);
      expect(videoWidget().play, isFalse);
      expect(find.byType(ambient_io.HeroAmbientLayer), findsNothing);

      // Toggle back -> resumes both.
      await tester.tap(find.byKey(const Key('heroMotionToggle')));
      await tester.pump();
      expect(userMotionPaused.value, isFalse);
      expect(videoWidget().play, isTrue);
      expect(ambientWidget().play, isTrue);
    });

    testWidgets('defers hero_clip and hero_dom while enclosing Scrollable is actively scrolling', (tester) async {
      var clipLoads = 0;
      var domLoads = 0;
      HeroStage.debugOnHeroClipLoad = () => clipLoads++;
      HeroStage.debugOnHeroDomLoad = () => domLoads++;
      final scroll = ScrollController();
      addTearDown(scroll.dispose);

      await tester.pumpWidget(
        _shell(
          SingleChildScrollView(
            controller: scroll,
            child: const Column(
              children: [
                SizedBox(
                  width: 1400,
                  height: 600,
                  child: HeroStage(
                    image: ArtAssets.heroWide,
                    video: ArtAssets.heroVideo,
                    poster: ArtAssets.heroPoster,
                    motion: true,
                  ),
                ),
                SizedBox(height: 3000),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      ContentReady.signal();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      // Begin an active drag so isScrollingNotifier.value is true when postQuietDelay expires.
      final gesture = await tester.startGesture(const Offset(700, 400));
      await gesture.moveBy(const Offset(0, -100));
      await tester.pump();
      expect(scroll.position.isScrollingNotifier.value, isTrue);

      await tester.pump(HeroStage.postQuietDelay + const Duration(milliseconds: 200));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      expect(clipLoads, 0);
      expect(domLoads, 0);
      expect(find.byType(video_io.HeroVideo), findsNothing);
      expect(find.byType(ambient_io.HeroAmbientLayer), findsNothing);

      // Release drag and let scroll settle with hero still >= 40% visible (~500/600 = 83%).
      await gesture.up();
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      expect(scroll.position.isScrollingNotifier.value, isFalse);
      expect(clipLoads, 1);
      expect(domLoads, 1);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(video_io.HeroVideo), findsOneWidget);
      expect(find.byType(ambient_io.HeroAmbientLayer), findsOneWidget);
    });

    testWidgets('keeps layers unmounted for sliver (< 40%) or viewportLead band until hero returns >= 40%',
        (tester) async {
      var clipLoads = 0;
      var domLoads = 0;
      HeroStage.debugOnHeroClipLoad = () => clipLoads++;
      HeroStage.debugOnHeroDomLoad = () => domLoads++;
      final scroll = ScrollController();
      addTearDown(scroll.dispose);

      await tester.pumpWidget(
        _shell(
          SingleChildScrollView(
            controller: scroll,
            child: const Column(
              children: [
                SizedBox(
                  width: 1400,
                  height: 600,
                  child: HeroStage(
                    key: ValueKey('sliver-hero'),
                    image: ArtAssets.heroWide,
                    video: ArtAssets.heroVideo,
                    poster: ArtAssets.heroPoster,
                    motion: true,
                  ),
                ),
                SizedBox(height: 3000),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      ContentReady.signal();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      // Scroll so hero is within the 120 px viewportLead band (0% visible, but visibleInViewport == true).
      scroll.jumpTo(650);
      await tester.pump();
      final stageState = tester.state(find.byKey(const ValueKey('sliver-hero'))) as dynamic;
      expect(stageState.visibleInViewport, isTrue);
      expect(stageState.visibleViewportFraction, 0.0);

      await tester.pump(HeroStage.postQuietDelay + const Duration(milliseconds: 200));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(clipLoads, 0);
      expect(domLoads, 0);

      // Scroll back slightly to a 10% sliver (60/600 = 0.1 < 0.4; visibleInViewport stays true).
      scroll.jumpTo(540);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(stageState.visibleInViewport, isTrue);
      expect(stageState.visibleViewportFraction, closeTo(0.1, 0.01));
      expect(clipLoads, 0);
      expect(domLoads, 0);
      expect(find.byType(video_io.HeroVideo), findsNothing);
      expect(find.byType(ambient_io.HeroAmbientLayer), findsNothing);

      // Scroll back so >= 40% of the hero is visible (300/600 = 0.5 >= 0.4).
      scroll.jumpTo(300);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(stageState.visibleViewportFraction, closeTo(0.5, 0.01));
      expect(clipLoads, 1);
      expect(domLoads, 1);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(video_io.HeroVideo), findsOneWidget);
      expect(find.byType(ambient_io.HeroAmbientLayer), findsOneWidget);
    });

    testWidgets('guards deferred loadLibrary completion if scrolling starts mid-load without re-loading',
        (tester) async {
      var clipLoads = 0;
      var domLoads = 0;
      final scroll = ScrollController();
      addTearDown(scroll.dispose);

      HeroStage.debugOnHeroClipLoad = () {
        clipLoads++;
        // Simulate scrolling starting right after loadLibrary() is kicked off.
        scroll.position.isScrollingNotifier.value = true;
      };
      HeroStage.debugOnHeroDomLoad = () => domLoads++;

      await tester.pumpWidget(
        _shell(
          SingleChildScrollView(
            controller: scroll,
            child: const Column(
              children: [
                SizedBox(
                  width: 1400,
                  height: 600,
                  child: HeroStage(
                    image: ArtAssets.heroWide,
                    video: ArtAssets.heroVideo,
                    poster: ArtAssets.heroPoster,
                    motion: true,
                  ),
                ),
                SizedBox(height: 3000),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      ContentReady.signal();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      await tester.pump(HeroStage.postQuietDelay + const Duration(milliseconds: 200));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      // hero_clip started loading, then scrolling started -> must not mount mid-scroll.
      expect(clipLoads, 1);
      expect(find.byType(video_io.HeroVideo), findsNothing);
      expect(find.byType(ambient_io.HeroAmbientLayer), findsNothing);

      // Once scroll settles, hero_clip mounts without calling loadLibrary() a second time.
      scroll.position.isScrollingNotifier.value = false;
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 50));

      expect(clipLoads, 1);
      expect(domLoads, 1);
      expect(find.byType(video_io.HeroVideo), findsOneWidget);
      expect(find.byType(ambient_io.HeroAmbientLayer), findsOneWidget);
    });

    testWidgets('disposing HeroStage while scroll-idle listener is armed leaves no dangling listener or error',
        (tester) async {
      final spy = _SpyScrollController();
      addTearDown(spy.dispose);

      await tester.pumpWidget(
        _shell(
          SingleChildScrollView(
            controller: spy,
            child: const Column(
              children: [
                SizedBox(
                  width: 1400,
                  height: 600,
                  child: HeroStage(
                    image: ArtAssets.heroWide,
                    video: ArtAssets.heroVideo,
                    poster: ArtAssets.heroPoster,
                    motion: true,
                  ),
                ),
                SizedBox(height: 3000),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      final baselineListeners = spy.spyPosition.scrollingNotifier.listenerCount;

      ContentReady.signal();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();

      // Mark scrolling active and let postQuietDelay expire so HeroStage arms its one-shot listener.
      spy.spyPosition.scrollingNotifier.value = true;
      await tester.pump(HeroStage.postQuietDelay + const Duration(milliseconds: 200));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
      expect(spy.spyPosition.scrollingNotifier.listenerCount, baselineListeners + 1);

      // Dispose HeroStage inside the still-mounted Scrollable while the one-shot listener is armed.
      await tester.pumpWidget(
        _shell(
          SingleChildScrollView(
            controller: spy,
            child: const SizedBox(height: 3600),
          ),
        ),
      );
      await tester.pump();
      expect(spy.spyPosition.scrollingNotifier.listenerCount, baselineListeners);

      // Toggling the live notifier afterwards must not invoke a disposed state or throw.
      spy.spyPosition.scrollingNotifier.value = false;
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}

class _CountingValueNotifier<T> extends ValueNotifier<T> {
  _CountingValueNotifier(super.value);
  int listenerCount = 0;

  @override
  void addListener(VoidCallback listener) {
    listenerCount++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listenerCount--;
    super.removeListener(listener);
  }
}

class _SpyScrollPosition extends ScrollPositionWithSingleContext {
  _SpyScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.oldPosition,
  });

  final _CountingValueNotifier<bool> scrollingNotifier = _CountingValueNotifier<bool>(false);

  @override
  ValueNotifier<bool> get isScrollingNotifier => scrollingNotifier;
}

class _SpyScrollController extends ScrollController {
  late _SpyScrollPosition spyPosition;

  @override
  ScrollPosition createScrollPosition(ScrollPhysics physics, ScrollContext context, ScrollPosition? oldPosition) =>
      spyPosition = _SpyScrollPosition(
        physics: physics,
        context: context,
        initialPixels: initialScrollOffset,
        oldPosition: oldPosition,
      );
}
