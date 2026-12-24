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
      expect(readyCalls, 1);
      expect(pendingYields, isEmpty);
    });
  });

  _registerDeferredIdleTests();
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
