import 'dart:async';

import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_verses.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('first content / loading screen (ADR-038, PR 6G)', () {
    final settings = AsyncData<ChurchSettings>(ChurchSettings.fromMap(const {'nameAr': 'x'}));

    test('waits only for settings and section switches (does not gate on daily verses)', () {
      expect(firstContentArrived(settings: settings, featuresReady: true), isTrue);
      expect(firstContentArrived(settings: const AsyncLoading(), featuresReady: true), isFalse);
      expect(firstContentArrived(settings: settings, featuresReady: false), isFalse);
    });

    test('a failed input never holds the page', () {
      expect(
        firstContentArrived(
          settings: AsyncError(StateError('x'), StackTrace.empty),
          featuresReady: true,
        ),
        isTrue,
      );
    });

    test('signal is idempotent and releases whenIdle', () async {
      var idle = false;
      ContentReady.whenIdle.then((_) => idle = true);
      expect(ContentReady.signalled, isFalse);
      ContentReady.signal();
      ContentReady.signal();
      expect(ContentReady.signalled, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(idle, isTrue);
    });

    testWidgets(
        'HeroVerse renders cleanly without crash or overflow when dailyVersesProvider resolves after contentReadyProvider (320/400/1400 AR/EN & toggle)',
        (tester) async {
      CairoTime.ensureInitialized();
      for (final width in [320.0, 400.0, 1400.0]) {
        for (final localeCode in ['ar', 'en']) {
          for (final enabled in [true, false]) {
            tester.view.physicalSize = Size(width, 900);
            tester.view.devicePixelRatio = 1.0;
            addTearDown(tester.view.reset);

            final completer = Completer<List<Verse>>();
            final features = FeatureSettings.defaults.copyWith(
              sections: {
                ...FeatureSettings.defaults.sections,
                Sections.dailyVerse: enabled,
              },
            );

            await tester.pumpWidget(
              ProviderScope(
                key: ValueKey('$width-$localeCode-$enabled'),
                overrides: [
                  repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
                  settingsProvider.overrideWithValue(
                    const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
                  ),
                  featuresStreamProvider.overrideWithValue(AsyncData(features)),
                  nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 26, 10 * 60))),
                  dailyVersesProvider.overrideWith((ref) => completer.future),
                ],
                child: MaterialApp(
                  locale: Locale(localeCode),
                  supportedLocales: const [Locale('ar'), Locale('en')],
                  localizationsDelegates: GlobalMaterialLocalizations.delegates,
                  home: Scaffold(
                    body: Consumer(
                      builder: (context, ref, _) => Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('ready=${ref.watch(contentReadyProvider)}'),
                          const HeroVerse(),
                          const SizedBox(height: 20),
                          FilledButton(
                            key: const Key('heroCtaButton'),
                            onPressed: () {},
                            child: const Text('CTA'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pump();

            // contentReadyProvider is already true while dailyVersesProvider is still loading.
            expect(find.text('ready=true'), findsOneWidget);
            expect(find.byKey(const Key('heroVerse')), findsNothing);
            expect(find.byKey(const Key('heroVerseLoading')), enabled ? findsOneWidget : findsNothing);
            final ctaBeforeY = tester.getTopLeft(find.byKey(const Key('heroCtaButton'))).dy;
            expect(tester.takeException(), isNull);

            completer.complete(const [
              Verse(
                textAr: 'الرب نوري وخلاصي',
                textEn: 'The Lord is my light and my salvation',
                refAr: 'مزمور ٢٧: ١',
                refEn: 'Psalm 27:1',
              ),
            ]);
            await tester.pump();
            await tester.pump();

            expect(tester.takeException(), isNull);
            final ctaAfterY = tester.getTopLeft(find.byKey(const Key('heroCtaButton'))).dy;
            expect((ctaAfterY - ctaBeforeY).abs(), lessThanOrEqualTo(32.0));
            if (enabled) {
              expect(find.byKey(const Key('heroVerse')), findsOneWidget);
              expect(
                find.text(localeCode == 'ar' ? '«الرب نوري وخلاصي»' : '“The Lord is my light and my salvation”'),
                findsOneWidget,
              );
            } else {
              expect(find.byKey(const Key('heroVerse')), findsNothing);
            }
          }
        }
      }
    });

    testWidgets(
        'HeroVerse keeps loading slot while seasonsProvider is pending before falling through to dailyVersesProvider',
        (tester) async {
      CairoTime.ensureInitialized();
      final seasonsController = StreamController<List<Season>>();
      final versesCompleter = Completer<List<Verse>>();
      addTearDown(seasonsController.close);

      const features = FeatureSettings(
        seasonVerses: SeasonVerses({
          'nativity': [
            Verse(textAr: 'ولد لنا ولد', refAr: 'إشعياء ٩: ٦'),
          ],
        }),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            settingsProvider.overrideWithValue(
              const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A')),
            ),
            featuresStreamProvider.overrideWithValue(AsyncData(features)),
            seasonsProvider.overrideWith((ref) => seasonsController.stream),
            nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 26, 10 * 60))),
            dailyVersesProvider.overrideWith((ref) => versesCompleter.future),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: Scaffold(
              body: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const HeroVerse(),
                  const SizedBox(height: 20),
                  FilledButton(
                    key: const Key('heroCtaButton'),
                    onPressed: () {},
                    child: const Text('CTA'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 1. Both seasons and daily verses pending -> slot reserved, verse hidden.
      expect(find.byKey(const Key('heroVerseLoading')), findsOneWidget);
      expect(find.byKey(const Key('heroVerse')), findsNothing);
      final ctaWhileSeasonsPendingY = tester.getTopLeft(find.byKey(const Key('heroCtaButton'))).dy;

      // 2. Seasons settles empty while daily verses are still pending -> slot preserved without jump.
      seasonsController.add(const []);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('heroVerseLoading')), findsOneWidget);
      expect(find.byKey(const Key('heroVerse')), findsNothing);
      expect(tester.getTopLeft(find.byKey(const Key('heroCtaButton'))).dy, ctaWhileSeasonsPendingY);

      // 3. Daily verses settles -> verse renders cleanly.
      versesCompleter.complete(const [
        Verse(textAr: 'الرب نوري', refAr: 'مزمور ٢٧: ١'),
      ]);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('heroVerse')), findsOneWidget);
      expect(find.byKey(const Key('heroVerseLoading')), findsNothing);
    });

    test('tiered idle queue drains interactive -> ambient -> background FIFO with per-task yields', () async {
      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = true;
      addTearDown(ContentReady.resetForTest);

      final order = <String>[];
      final pendingYields = <void Function()>[];
      ContentReady.debugAfterIdleOverride = (fn) => fn();
      ContentReady.debugYieldIdleOverride = (fn) => pendingYields.add(fn);

      unawaited(ContentReady.whenIdlePriority(IdlePriority.background).then((_) => order.add('bg-1')));
      unawaited(ContentReady.whenIdlePriority(IdlePriority.ambient).then((_) => order.add('amb-1')));
      unawaited(ContentReady.whenIdlePriority(IdlePriority.interactive).then((_) => order.add('int-1')));
      unawaited(ContentReady.whenIdlePriority(IdlePriority.interactive).then((_) => order.add('int-2')));
      unawaited(ContentReady.whenIdle.then((_) => order.add('bg-2-alias')));

      ContentReady.signal();
      await Future<void>.delayed(Duration.zero);
      expect(ContentReady.idle, isTrue);
      expect(order, ['int-1']);
      expect(pendingYields, hasLength(1));

      for (final expected in [
        ['int-1', 'int-2'],
        ['int-1', 'int-2', 'amb-1'],
        ['int-1', 'int-2', 'amb-1', 'bg-1'],
        ['int-1', 'int-2', 'amb-1', 'bg-1', 'bg-2-alias'],
      ]) {
        pendingYields.removeAt(0)();
        await Future<void>.delayed(Duration.zero);
        expect(order, expected);
      }
      expect(pendingYields, isEmpty);
    });

    test('ContentReadyWaiter.waitOnce invokes factory once while armed and enqueues one idle turn', () async {
      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = true;
      addTearDown(ContentReady.resetForTest);

      final pendingYields = <void Function()>[];
      ContentReady.debugAfterIdleOverride = (fn) => fn();
      ContentReady.debugYieldIdleOverride = (fn) => pendingYields.add(fn);

      final waiter = ContentReadyWaiter();
      var factoryCalls = 0;
      var readyCalls = 0;
      Future<void> create() {
        factoryCalls++;
        return ContentReady.whenIdlePriority(IdlePriority.ambient);
      }

      waiter.waitOnce(create, isMounted: () => true, onReady: () => readyCalls++);
      waiter.waitOnce(create, isMounted: () => true, onReady: () => readyCalls++);
      waiter.waitOnce(create, isMounted: () => true, onReady: () => readyCalls++);
      expect(factoryCalls, 1);

      ContentReady.signal();
      await Future<void>.delayed(Duration.zero);
      expect(readyCalls, 0);
      expect(pendingYields, hasLength(1));

      pendingYields.removeAt(0)();
      await Future<void>.delayed(Duration.zero);
      expect(readyCalls, 1);
      expect(pendingYields, isEmpty);
    });
  });

  _registerDeferredIdleTests();
  _registerQuiescenceTests();
}

void _registerDeferredIdleTests() {
  group('deferred ambient/background idle gate', () {
    test('drains interactive immediately while deferring ambient/background until gate fires', () async {
      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = true;
      addTearDown(ContentReady.resetForTest);

      final order = <String>[];
      void Function()? releaseDeferred;
      ContentReady.debugAfterIdleOverride = (fn) => fn();
      ContentReady.debugYieldIdleOverride = (fn) => fn();
      ContentReady.debugAfterDeferredIdleOverride = (fn) => releaseDeferred = fn;

      unawaited(ContentReady.whenIdlePriority(IdlePriority.background).then((_) => order.add('bg')));
      unawaited(ContentReady.whenIdlePriority(IdlePriority.ambient).then((_) => order.add('amb')));
      unawaited(ContentReady.whenIdlePriority(IdlePriority.interactive).then((_) => order.add('int')));

      ContentReady.signal();
      await Future<void>.delayed(Duration.zero);
      expect(order, ['int']);
      expect(releaseDeferred, isNotNull);

      // Late interactive runs immediately; late ambient still waits for deferred gate.
      unawaited(ContentReady.whenIdlePriority(IdlePriority.interactive).then((_) => order.add('int-2')));
      unawaited(ContentReady.whenIdlePriority(IdlePriority.ambient).then((_) => order.add('amb-2')));
      await Future<void>.delayed(Duration.zero);
      expect(order, ['int', 'int-2']);

      releaseDeferred!();
      releaseDeferred!(); // idempotent / no duplicate flush
      await Future<void>.delayed(Duration.zero);
      expect(order, ['int', 'int-2', 'amb', 'amb-2', 'bg']);
    });

    test('late ambient/background on empty queue still waits until deferred gate fires', () async {
      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = true;
      addTearDown(ContentReady.resetForTest);

      void Function()? releaseDeferred;
      ContentReady.debugAfterIdleOverride = (fn) => fn();
      ContentReady.debugAfterDeferredIdleOverride = (fn) => releaseDeferred = fn;

      ContentReady.signal();
      var ambientDone = false;
      var interactiveDone = false;
      unawaited(ContentReady.whenIdlePriority(IdlePriority.ambient).then((_) => ambientDone = true));
      unawaited(ContentReady.whenIdlePriority(IdlePriority.interactive).then((_) => interactiveDone = true));
      await Future<void>.delayed(Duration.zero);
      expect(interactiveDone, isTrue);
      expect(ambientDone, isFalse);

      releaseDeferred!();
      await Future<void>.delayed(Duration.zero);
      expect(ambientDone, isTrue);
    });
  });
}

IdleQuiescenceGate _createTestGate(FakeAsync async) {
  final clock = async.getClock(DateTime(2026));
  return IdleQuiescenceGate(
    now: clock.now,
    scheduleIdleSlice: (cb) => Timer(const Duration(milliseconds: 16), cb),
  );
}

void _wireGateToContentReady(IdleQuiescenceGate gate) {
  ContentReady.debugIsWebOverride = true;
  ContentReady.debugAfterIdleOverride = (fn) => fn();
  ContentReady.debugAfterDeferredIdleOverride = gate.scheduleDeferred;
  ContentReady.debugYieldIdleOverride = gate.yieldIdle;
}

void _registerQuiescenceTests() {
  group('scroll quiescence and scroll-paused yieldIdle', () {
    test('first scroll event never fires afterDeferredIdle synchronously; waits 400 ms after scroll settles', () {
      fakeAsync((async) {
        ContentReady.resetForTest();
        final gate = _createTestGate(async);
        addTearDown(() {
          gate.reset();
          ContentReady.resetForTest();
        });
        _wireGateToContentReady(gate);

        final order = <String>[];
        unawaited(ContentReady.whenIdlePriority(IdlePriority.interactive).then((_) => order.add('int')));
        unawaited(ContentReady.whenIdlePriority(IdlePriority.ambient).then((_) => order.add('amb')));
        unawaited(ContentReady.whenIdlePriority(IdlePriority.background).then((_) => order.add('bg')));

        ContentReady.signal();
        async.flushMicrotasks();
        expect(order, ['int']);

        // 20-step scroll sweep starting 800 ms after idle (every 100 ms): never fires synchronously or mid-scroll.
        async.elapse(const Duration(milliseconds: 800));
        for (var i = 0; i < 20; i++) {
          gate.recordActivity();
          async.flushMicrotasks();
          expect(order, ['int'], reason: 'deferred work must not start during scroll step $i');
          if (i < 19) async.elapse(const Duration(milliseconds: 100));
        }

        // Still quiet for 399 ms -> still deferred.
        async.elapse(const Duration(milliseconds: 399));
        expect(order, ['int']);

        // At 400 ms quiet, deferred gate fires and schedules first waiter in a yielded idle slice (16 ms).
        async.elapse(const Duration(milliseconds: 1));
        expect(order, ['int']);
        async.elapse(const Duration(milliseconds: 16));
        expect(order, ['int', 'amb']);
        async.elapse(const Duration(milliseconds: 16));
        expect(order, ['int', 'amb', 'bg']);
      });
    });

    test('baseline 4500 ms timer fires when no interaction occurs', () {
      fakeAsync((async) {
        ContentReady.resetForTest();
        final gate = _createTestGate(async);
        addTearDown(() {
          gate.reset();
          ContentReady.resetForTest();
        });
        _wireGateToContentReady(gate);

        var bgRan = false;
        unawaited(ContentReady.whenIdlePriority(IdlePriority.background).then((_) => bgRan = true));
        ContentReady.signal();
        async.flushMicrotasks();

        async.elapse(const Duration(milliseconds: 4499));
        expect(bgRan, isFalse);

        async.elapse(const Duration(milliseconds: 1));
        expect(bgRan, isFalse); // scheduled via yielded idle slice
        async.elapse(const Duration(milliseconds: 16));
        expect(bgRan, isTrue);
      });
    });

    test('continuous scrolling hits 10000 ms hard cap and drains in tier-then-FIFO order', () {
      fakeAsync((async) {
        ContentReady.resetForTest();
        final gate = _createTestGate(async);
        addTearDown(() {
          gate.reset();
          ContentReady.resetForTest();
        });
        _wireGateToContentReady(gate);

        final order = <String>[];
        unawaited(ContentReady.whenIdlePriority(IdlePriority.background).then((_) => order.add('bg-1')));
        unawaited(ContentReady.whenIdlePriority(IdlePriority.ambient).then((_) => order.add('amb-1')));
        unawaited(ContentReady.whenIdlePriority(IdlePriority.background).then((_) => order.add('bg-2')));

        ContentReady.signal();
        async.flushMicrotasks();

        // Scroll continuously every 200 ms for 10 seconds (last scroll at 9,800 ms) -> hard cap releases at 10,000 ms.
        for (var elapsed = 0; elapsed < 10000; elapsed += 200) {
          gate.recordActivity();
          async.elapse(const Duration(milliseconds: 200));
        }
        expect(order, isEmpty);

        // Remaining quiet window after 9,800 ms scroll is 200 ms, then 3 yielded slices drain tier-then-FIFO.
        async.elapse(const Duration(milliseconds: 200));
        expect(order, isEmpty);
        async.elapse(const Duration(milliseconds: 16));
        expect(order, ['amb-1']);
        async.elapse(const Duration(milliseconds: 16));
        expect(order, ['amb-1', 'bg-1']);
        async.elapse(const Duration(milliseconds: 16));
        expect(order, ['amb-1', 'bg-1', 'bg-2']);
      });
    });

    test('active scroll mid-drain pauses yieldIdle until 400 ms quiet, bounded by 2000 ms ceiling', () {
      fakeAsync((async) {
        ContentReady.resetForTest();
        final gate = _createTestGate(async);
        addTearDown(() {
          gate.reset();
          ContentReady.resetForTest();
        });
        _wireGateToContentReady(gate);

        final order = <String>[];
        unawaited(ContentReady.whenIdlePriority(IdlePriority.ambient).then((_) => order.add('amb')));
        unawaited(ContentReady.whenIdlePriority(IdlePriority.background).then((_) => order.add('bg-1')));
        unawaited(ContentReady.whenIdlePriority(IdlePriority.background).then((_) => order.add('bg-2')));

        ContentReady.signal();
        async.elapse(const Duration(milliseconds: 4516));
        expect(order, ['amb']);

        // Scroll burst arrives mid-drain: pauses bg-1 until 400 ms quiet after last scroll.
        gate.recordActivity();
        async.elapse(const Duration(milliseconds: 250));
        expect(order, ['amb']);
        gate.recordActivity();
        async.elapse(const Duration(milliseconds: 399));
        expect(order, ['amb']);
        async.elapse(const Duration(milliseconds: 17));
        expect(order, ['amb', 'bg-1']);

        // Continuous scrolling while bg-2 is queued hits the 2,000 ms per-task ceiling.
        for (var elapsed = 0; elapsed < 1900; elapsed += 100) {
          gate.recordActivity();
          async.elapse(const Duration(milliseconds: 100));
        }
        expect(order, ['amb', 'bg-1']);
        async.elapse(const Duration(milliseconds: 100));
        expect(order, ['amb', 'bg-1', 'bg-2']);
      });
    });

    test('reset and resetForTest cancel pending timers and suppress stale callbacks', () {
      fakeAsync((async) {
        ContentReady.resetForTest();
        final gate = _createTestGate(async);
        _wireGateToContentReady(gate);

        var fired = false;
        unawaited(ContentReady.whenIdlePriority(IdlePriority.background).then((_) => fired = true));
        ContentReady.signal();
        async.elapse(const Duration(milliseconds: 500));
        gate.recordActivity();

        gate.reset();
        ContentReady.resetForTest();

        async.elapse(const Duration(seconds: 15));
        expect(fired, isFalse);
        expect(async.pendingTimers, isEmpty);
      });
    });

    test('settled activity before scheduleDeferred fires asynchronously without 4500 ms baseline delay', () {
      fakeAsync((async) {
        ContentReady.resetForTest();
        final gate = _createTestGate(async);
        addTearDown(() {
          gate.reset();
          ContentReady.resetForTest();
        });
        _wireGateToContentReady(gate);
        ContentReady.debugAfterIdleOverride = (fn) => Timer(const Duration(milliseconds: 600), fn);

        var bgRan = false;
        unawaited(ContentReady.whenIdlePriority(IdlePriority.background).then((_) => bgRan = true));
        ContentReady.signal();

        // Activity at 100 ms settles at 500 ms — before the 600 ms afterIdle delay finishes.
        async.elapse(const Duration(milliseconds: 100));
        gate.recordActivity();
        async.elapse(const Duration(milliseconds: 500));
        expect(bgRan, isFalse); // scheduled asynchronously via 0 ms timer + 16 ms idle slice

        async.elapse(const Duration(milliseconds: 16));
        expect(bgRan, isTrue);
      });
    });

    test('yieldMaxWait deadline timer enforces 2000 ms ceiling while an idle slice is pending', () {
      fakeAsync((async) {
        final gate = _createTestGate(async);
        addTearDown(gate.reset);

        var calls = 0;
        gate.recordActivity();
        gate.yieldIdle(() => calls++);

        // Activity at 0, 399, 798, 1197, 1596 ms ends quiet window at 1996 ms;
        // the 16 ms idle slice would fire at 2012 ms unless bounded by the deadline timer.
        for (var i = 0; i < 4; i++) {
          async.elapse(const Duration(milliseconds: 399));
          gate.recordActivity();
        }
        async.elapse(const Duration(milliseconds: 400)); // t = 1996 ms -> schedules 16 ms slice
        expect(calls, 0);

        async.elapse(const Duration(milliseconds: 3)); // t = 1999 ms
        expect(calls, 0);

        async.elapse(const Duration(milliseconds: 1)); // t = 2000 ms -> deadline fires
        expect(calls, 1);

        async.elapse(const Duration(milliseconds: 20)); // t = 2020 ms -> late idle slice is a no-op
        expect(calls, 1);
        expect(async.pendingTimers, isEmpty);
      });
    });
  });
}
