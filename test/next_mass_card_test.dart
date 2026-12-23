import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/mass_schedule_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/remind_me.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

typedef _WrapFn = Widget Function(Widget child, List<dynamic> overrides);
typedef _OverridesFn = List<dynamic> Function({required dynamic liturgiesOverride, required dynamic seasonsOverride});

class _TimeoutHarness {
  final Liturgy lit;
  final _WrapFn wrapWidget;
  final _OverridesFn buildOverrides;
  const _TimeoutHarness(this.lit, this.wrapWidget, this.buildOverrides);
}

Future<void> _testLiturgiesTimeoutErrorState(WidgetTester tester, _TimeoutHarness h) async {
  var attempts = 0;
  var shouldFail = true;
  final ctl = StreamController<List<Liturgy>>.broadcast();
  addTearDown(ctl.close);

  final overrides = h.buildOverrides(
    liturgiesOverride: liturgiesProvider.overrideWith((_) {
      attempts++;
      if (shouldFail) {
        return Stream<List<Liturgy>>.error(TimeoutException('timed out'));
      }
      return ctl.stream;
    }),
    seasonsOverride: seasonsProvider.overrideWith((_) => const Stream<List<Season>>.empty()),
  );

  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(h.wrapWidget(const MassSchedulePage(), overrides));
  await tester.pump();
  await tester.pump();

  expect(find.byType(ErrorState), findsNWidgets(2));
  expect(find.text('إعادة المحاولة'), findsNWidgets(2));
  expect(find.textContaining('قداس البذرة الوهمي'), findsNothing);

  shouldFail = false;
  final beforeTap = attempts;
  await tester.ensureVisible(find.text('إعادة المحاولة').first);
  await tester.tap(find.text('إعادة المحاولة').first);
  await tester.pump();
  expect(attempts, beforeTap + 1);

  ctl.add([h.lit]);
  await tester.pump(seasonsGateTimeout);
  await tester.pumpAndSettle();
  expect(find.text('قداس اليوم الحي'), findsWidgets);
  expect(find.byType(ErrorState), findsNothing);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  final sampleSeed = SeedData(const {
    'liturgies': [
      {
        'id': 'seed-l1',
        'type': 'mass',
        'nameAr': 'قداس البذرة الوهمي',
        'nameEn': 'Fake Seed Mass',
        'weekday': 7,
        'start': '08:00',
        'end': '10:00',
      },
    ],
  });

  // Match whichever weekday CairoTime.now() is on so MassSchedulePage's initial
  // tab always contains this liturgy without relying on wall-clock day.
  Liturgy todayLiturgy() {
    final nowCairo = CairoTime.now();
    return Liturgy(
      id: 'live-l1',
      type: 'mass',
      nameAr: 'قداس اليوم الحي',
      nameEn: 'Live Today Mass',
      weekday: nowCairo.weekday,
      start: '07:00',
      end: '09:30',
    );
  }

  List<dynamic> baseOverrides({
    required dynamic liturgiesOverride,
    required dynamic seasonsOverride,
  }) =>
      [
        repositoryProvider.overrideWithValue(SeedRepository(sampleSeed)),
        liturgiesOverride,
        seasonsOverride,
        nowProvider.overrideWithValue(AsyncData(CairoTime.at(2026, 11, 22, 6 * 60))),
        settingsProvider.overrideWithValue(
            const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A'))),
        featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
        customPagesProvider.overrideWithValue(const AsyncData(<CustomPage>[])),
      ];

  Widget wrap(Widget child, List<dynamic> overrides, {Locale locale = const Locale('ar')}) => ProviderScope(
        key: UniqueKey(),
        overrides: overrides.cast(),
        child: MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: child),
        ),
      );

  testWidgets('NextMassCard gates on seasonsProvider for 1.5s then falls back when seasonsProvider never emits',
      (tester) async {
    final lit = todayLiturgy();
    for (final (width, locale, expectedName) in [
      (320.0, const Locale('ar'), 'قداس اليوم الحي'),
      (1400.0, const Locale('en'), 'Live Today Mass'),
    ]) {
      final seasonsCtl = StreamController<List<Season>>.broadcast();
      addTearDown(seasonsCtl.close);
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(
        const SingleChildScrollView(child: NextMassCard()),
        baseOverrides(
          liturgiesOverride: liturgiesProvider.overrideWithValue(AsyncData([lit])),
          seasonsOverride: seasonsProvider.overrideWith((_) => seasonsCtl.stream),
        ),
        locale: locale,
      ));
      await tester.pump();

      // Holds skeleton within the 1.5s gate so replacing seasons never flash weekly masses.
      expect(find.byType(SkeletonBox), findsWidgets);
      expect(find.textContaining(expectedName), findsNothing);

      // Falls back cleanly once the 1.5s gate elapses.
      await tester.pump(seasonsGateTimeout);
      await tester.pump();
      expect(find.textContaining(expectedName), findsOneWidget);
      expect(find.byType(SkeletonBox), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('NextMassCard stays in skeleton while seasonsProvider is loading and renders once both emit (ADR-173)',
      (tester) async {
    final lit = todayLiturgy();
    for (final (width, locale, expectedName) in [
      (320.0, const Locale('ar'), 'قداس اليوم الحي'),
      (1400.0, const Locale('en'), 'Live Today Mass'),
    ]) {
      final seasonsCtl = StreamController<List<Season>>.broadcast();
      addTearDown(seasonsCtl.close);
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(
        const SingleChildScrollView(child: NextMassCard()),
        baseOverrides(
          liturgiesOverride: liturgiesProvider.overrideWithValue(AsyncData([lit])),
          seasonsOverride: seasonsProvider.overrideWith((_) => seasonsCtl.stream),
        ),
        locale: locale,
      ));
      await tester.pump();

      // Synchronized loading: never flash a regular mass before seasonsProvider emits.
      expect(find.byType(SkeletonBox), findsWidgets);
      expect(find.textContaining(expectedName), findsNothing);

      seasonsCtl.add(const []);
      await tester.pumpAndSettle();

      expect(find.textContaining(expectedName), findsOneWidget);
      expect(find.byType(SkeletonBox), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('MassSchedulePage weekly view gates on seasonsProvider for 1.5s then falls back when seasonsProvider never emits',
      (tester) async {
    final lit = todayLiturgy();
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(
      const MassSchedulePage(),
      baseOverrides(
        liturgiesOverride: liturgiesProvider.overrideWithValue(AsyncData([lit])),
        seasonsOverride: seasonsProvider.overrideWith((_) => const Stream<List<Season>>.empty()),
      ),
    ));
    await tester.pump();

    expect(find.byType(SkeletonList), findsOneWidget);
    expect(find.byType(LiturgyCard), findsNothing);

    await tester.pump(seasonsGateTimeout);
    await tester.pump();
    expect(find.byType(SkeletonList), findsNothing);
    await tester.scrollUntilVisible(find.byType(LiturgyCard), 300, scrollable: find.byType(Scrollable).first);
    expect(find.byType(LiturgyCard), findsOneWidget);
    expect(find.text('قداس اليوم الحي'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('NextMassCard and MassSchedulePage show ErrorState + retry (never seed) on liturgies timeout',
      (tester) => _testLiturgiesTimeoutErrorState(tester, _TimeoutHarness(todayLiturgy(), wrap, baseOverrides)));

  testWidgets('MassSchedulePage surfaces seasons error notice on weekly view, ErrorState on card and seasonal view',
      (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final lit = todayLiturgy();
    await tester.pumpWidget(wrap(
      const MassSchedulePage(),
      baseOverrides(
        liturgiesOverride: liturgiesProvider.overrideWithValue(AsyncData([lit])),
        seasonsOverride: seasonsProvider.overrideWith((_) => Stream<List<Season>>.error(TimeoutException('seasons'))),
      ),
    ));
    await tester.pump();
    await tester.pump();

    // Weekly schedule stays unblocked while surfacing seasons unavailability notice; NextMassCard waits/errors safely.
    expect(find.byType(ErrorState), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('seasonsErrorNotice')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('seasonsErrorNotice')), findsOneWidget);
    await tester.scrollUntilVisible(find.byType(LiturgyCard), 300, scrollable: find.byType(Scrollable).first);
    expect(find.byType(LiturgyCard), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Switch to seasonal mode -> shows ErrorState + retry instead of fake empty state.
    await tester.scrollUntilVisible(
      find.byKey(const Key('scheduleModeSeasons')),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('scheduleModeSeasons')));
    await tester.pump();
    final nextMassError = find.descendant(of: find.byType(NextMassCard), matching: find.byType(ErrorState));
    await tester.scrollUntilVisible(nextMassError, -300, scrollable: find.byType(Scrollable).first);
    expect(nextMassError, findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pump();
    expect(
      find.byWidgetPredicate((w) => w is ErrorState).evaluate().length,
      greaterThanOrEqualTo(1),
    );
    expect(
      find.byType(ErrorState).evaluate().any(
        (e) => e.findAncestorWidgetOfExactType<NextMassCard>() == null,
      ),
      isTrue,
    );
    expect(find.byKey(const Key('noCurrentSeasons')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('LiturgyCard computes RemindMeButton.startsAt from nowProvider', (tester) async {
    const sundayMass = Liturgy(
      id: 'sun-1',
      type: 'mass',
      nameAr: 'قداس الأحد',
      nameEn: 'Sunday Mass',
      weekday: 7,
      start: '08:00',
      end: '10:00',
    );
    final clock = StreamController<DateTime>.broadcast();
    addTearDown(clock.close);

    final overrides = [
      repositoryProvider.overrideWithValue(SeedRepository(sampleSeed)),
      nowProvider.overrideWith((_) => clock.stream),
      settingsProvider.overrideWithValue(
          const AsyncData(ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A'))),
      featuresStreamProvider.overrideWithValue(const AsyncData(FeatureSettings.defaults)),
    ];

    await tester.pumpWidget(wrap(const LiturgyCard(liturgy: sundayMass), overrides));
    clock.add(CairoTime.at(2026, 11, 22, 7 * 60)); // Sunday 07:00 Cairo -> today 08:00
    await tester.pump();
    await tester.pump();

    var btn = tester.widget<RemindMeButton>(find.byType(RemindMeButton));
    expect(btn.startsAt, CairoTime.at(2026, 11, 22, 8 * 60));

    // Minute ticker moves past 08:00 -> rolls forward to next Sunday 2026-11-29 08:00.
    clock.add(CairoTime.at(2026, 11, 22, 9 * 60));
    await tester.pump();
    await tester.pump();

    btn = tester.widget<RemindMeButton>(find.byType(RemindMeButton));
    expect(btn.startsAt, CairoTime.at(2026, 11, 29, 8 * 60));
  });

  testWidgets('NextMassCard meets WCAG AA contrast in light & dark themes (empty, error) and dark skeleton matches light geometry',
      (tester) async {
    final themes = [
      ('light', buildTheme(const Locale('ar'), palette: ThemePresets.goldenHourPalette, key: ThemePresets.goldenHour)),
      ('dark', buildTheme(const Locale('ar'), palette: ThemePresets.palettes[ThemePresets.holyWeek]!, key: ThemePresets.holyWeek)),
    ];
    Widget themed(ThemeData theme, List<dynamic> overrides) => ProviderScope(
          key: UniqueKey(),
          overrides: overrides.cast(),
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: theme,
            home: const Scaffold(body: SingleChildScrollView(child: NextMassCard())),
          ),
        );
    void expectAa(Color fg, OccasionColors pal, String label) {
      for (final bg in [pal.poster.espressoSurface, pal.poster.maroonSurface]) {
        expect(contrastRatio(fg.toARGB32() | 0xFF000000, bg.toARGB32() | 0xFF000000), greaterThanOrEqualTo(kBodyContrast), reason: label);
      }
    }

    final skeletonSizes = <String, List<Size>>{};
    for (final (mode, theme) in themes) {
      final pal = theme.extension<OccasionColors>()!;
      await tester.pumpWidget(themed(theme, baseOverrides(
        liturgiesOverride: liturgiesProvider.overrideWithValue(const AsyncData(<Liturgy>[])),
        seasonsOverride: seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
      )));
      await tester.pumpAndSettle();
      expectAa(tester.widget<Text>(find.descendant(of: find.byType(EmptyState), matching: find.byType(Text))).style!.color!, pal, '$mode empty');

      await tester.pumpWidget(themed(theme, baseOverrides(
        liturgiesOverride: liturgiesProvider.overrideWith((_) => Stream<List<Liturgy>>.error(TimeoutException('err'))),
        seasonsOverride: seasonsProvider.overrideWithValue(const AsyncData(<Season>[])),
      )));
      await tester.pump();
      await tester.pump();
      expectAa(tester.widget<Text>(find.descendant(of: find.byType(ErrorState), matching: find.byType(Text)).first).style!.color!, pal, '$mode error');
      final retryBtn = tester.widget<TextButton>(find.descendant(of: find.byType(ErrorState), matching: find.byType(TextButton)));
      expectAa(retryBtn.style!.foregroundColor!.resolve({})!, pal, '$mode retry');

      await tester.pumpWidget(themed(theme, baseOverrides(
        liturgiesOverride: liturgiesProvider.overrideWith((_) => const Stream<List<Liturgy>>.empty()),
        seasonsOverride: seasonsProvider.overrideWith((_) => const Stream<List<Season>>.empty()),
      )));
      await tester.pump();
      final boxes = find.descendant(of: find.byType(NextMassCard), matching: find.byType(SkeletonBox));
      expect(boxes, findsNWidgets(3));
      skeletonSizes[mode] = [for (var i = 0; i < 3; i++) tester.getSize(boxes.at(i))];
      final fill = (tester.widget<Container>(find.descendant(of: boxes.first, matching: find.byType(Container))).decoration! as BoxDecoration).color!;
      expect(contrastRatio(fill.toARGB32() | 0xFF000000, pal.poster.espressoSurface.toARGB32() | 0xFF000000), greaterThanOrEqualTo(1.8));
    }
    expect(skeletonSizes['dark'], skeletonSizes['light']);
  });
}
