// UI-2: Home Screen (/) Lighter & Prettier Poster Adoption + Church/Hero Image Fix.
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/poster_guard_helper.dart';

SeedData _seed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

Future<void> _pumpHome(
  WidgetTester tester, {
  required Size size,
  double dpr = 1.0,
  double textScale = 1.0,
  bool disableAnimations = false,
  Locale locale = const Locale('ar'),
  AsyncValue<ChurchSettings>? settingsOverride,
}) async {
  tester.view.physicalSize = Size(size.width * dpr, size.height * dpr);
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.reset);

  final seed = _seed();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(seed)),
        nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 1, 10 * 60).toUtc())),
        contentReadyProvider.overrideWith((ref) => true),
        if (settingsOverride != null)
          settingsProvider.overrideWith((ref) => settingsOverride.when(
                data: (d) => Stream.value(d),
                loading: () => const Stream.empty(),
                error: (e, st) => Stream.error(e, st),
              )),
      ],
      child: MediaQuery(
        data: MediaQueryData(
          size: size,
          devicePixelRatio: dpr,
          textScaler: TextScaler.linear(textScale),
          disableAnimations: disableAnimations,
        ),
        child: MaterialApp(
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(locale),
          home: Directionality(
            textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
            child: const Scaffold(body: HomePage()),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
  });

  group('UI-2 static guard (poster_guard_helper)', () {
    test('Home migrated files have zero forbidden saveLayers and zero legacy Card/loader/error boxes', () {
      final violations = auditMigratedFiles([
        File('lib/ui/pages/home_page.dart'),
        File('lib/ui/widgets/golden.dart'),
        File('lib/ui/widgets/hero_feather.dart'),
        File('lib/ui/widgets/map_embed.dart'),
        File('lib/ui/widgets/map_embed_web.dart'),
      ]);
      expect(violations, isEmpty, reason: violations.map((v) => v.toString()).join('\n'));
    });
  });

  group('UI-2 responsive hero asset & DPR cap', () {
    test('ArtAssets.heroForWidth selects responsive asset tiers', () {
      expect(ArtAssets.heroForWidth(390), ArtAssets.heroTall);
      expect(ArtAssets.heroForWidth(500), ArtAssets.heroTall);
      expect(ArtAssets.heroForWidth(800), ArtAssets.heroWideSmall);
      expect(ArtAssets.heroForWidth(1000), ArtAssets.heroWideSmall);
      expect(ArtAssets.heroForWidth(1366), ArtAssets.heroWide);
    });

    testWidgets('heroCacheWidth caps DPR at min(dpr, 2.0)', (tester) async {
      int? wideCap;
      int? phoneCap;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(400, 800), devicePixelRatio: 3.0),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Builder(builder: (context) {
              phoneCap = heroCacheWidth(context, ArtAssets.heroWide);
              wideCap = slotCacheWidth(context, ArtAssets.heroWide, 500, maxDpr: kHeroMaxDpr);
              return const SizedBox.shrink();
            }),
          ),
        ),
      );
      // 400 * min(3.0, 2.0) = 800 (not 1200)
      expect(phoneCap, 800);
      // 500 * min(3.0, 2.0) = 1000 (not 1500)
      expect(wideCap, 1000);
    });
  });

  group('UI-2 Hero warmth, mist arc & seal medallion gating', () {
    testWidgets('Hero renders #3B2416 base fill, folded gradient, static mist arc, and zero ShaderMask/BackdropFilter',
        (tester) async {
      await _pumpHome(tester, size: const Size(1366, 900));
      expect(find.byKey(const Key('heroBaseFill')), findsOneWidget);
      final baseFill = tester.widget<ColoredBox>(find.byKey(const Key('heroBaseFill')));
      expect(baseFill.color, AppColors.posterBrown);

      expect(find.byKey(const Key('heroBottomFade')), findsOneWidget);
      final mistFinder = find.byKey(const Key('heroMistArc'));
      expect(mistFinder, findsOneWidget);
      final mistPaint = tester.widget<CustomPaint>(mistFinder);
      expect(mistPaint.painter, isNotNull);
      expect(mistPaint.painter!.shouldRepaint(mistPaint.painter!), isFalse);

      expect(find.byType(ShaderMask), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('Desktop (>= 900px) renders PosterSealMedallion in hero corner; mobile (390px, 500px) hides it',
        (tester) async {
      await _pumpHome(tester, size: const Size(1366, 900));
      expect(find.byKey(const Key('homeHeroSeal')), findsOneWidget);
      expect(find.byType(PosterSealMedallion), findsOneWidget);

      await _pumpHome(tester, size: const Size(390, 844));
      expect(find.byKey(const Key('homeHeroSeal')), findsNothing);

      await _pumpHome(tester, size: const Size(500, 900));
      expect(find.byKey(const Key('homeHeroSeal')), findsNothing);
    });
  });

  group('UI-2 Poster cards, headings, footer & states on Home', () {
    testWidgets('Home adopts PosterSectionHeader, single espresso Next Service card (no maroon bar / no ISO tab), parchment tiles, and gold footer rule',
        (tester) async {
      await _pumpHome(tester, size: const Size(1366, 3600));

      // Daily verse uses PosterSurfaceCard.parchment (check before scrolling down).
      final verse = tester.widget<PosterSurfaceCard>(find.byKey(const Key('heroVerse')));
      expect(verse.variant, PosterSurfaceVariant.parchment);

      // Scroll through page so deferred sections activate.
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.byKey(const Key('homeNextServiceCard')), 300, scrollable: scrollable);
      await tester.pumpAndSettle();

      // Next service uses ONE single PosterSurfaceCard.espresso with gold hairline
      // divider, no maroon header bar, no ISO date tab, and one «الجدول الكامل» (>= 48x48).
      final nextCardFinder = find.byKey(const Key('homeNextServiceCard'));
      final nextCard = tester.widget<PosterSurfaceCard>(nextCardFinder);
      expect(nextCard.variant, PosterSurfaceVariant.espresso);
      expect(find.byKey(const Key('homeNextServiceDateTab')), findsNothing);
      expect(find.byType(PosterDateTab), findsNothing);
      expect(find.byKey(const Key('nextMassBand')), findsNothing);
      expect(find.descendant(of: nextCardFinder, matching: find.byKey(const Key('nextMassPosterHeader'))), findsOneWidget);
      expect(find.descendant(of: nextCardFinder, matching: find.byKey(const Key('nextMassGoldDivider'))), findsOneWidget);
      expect(find.descendant(of: nextCardFinder, matching: find.text('الجدول الكامل')), findsOneWidget);
      final fullScheduleFinder = find.byKey(const Key('nextMassFullScheduleLink'));
      expect(fullScheduleFinder, findsOneWidget);
      final linkSize = tester.getSize(fullScheduleFinder);
      expect(linkSize.width, greaterThanOrEqualTo(48));
      expect(linkSize.height, greaterThanOrEqualTo(48));

      // Section headings use PosterSectionHeader.
      await tester.scrollUntilVisible(find.byKey(const ValueKey('home-directory')), 400, scrollable: scrollable);
      await tester.pumpAndSettle();
      expect(find.byType(PosterSectionHeader), findsWidgets);

      // Service directory tiles use PosterSurfaceCard.parchment with 18px radius.
      final dir = find.byKey(const ValueKey('home-directory'));
      final tiles = tester.widgetList<PosterSurfaceCard>(
        find.descendant(of: dir, matching: find.byType(PosterSurfaceCard)),
      );
      expect(tiles, isNotEmpty);
      for (final tile in tiles) {
        expect(tile.variant, PosterSurfaceVariant.parchment);
        expect(tile.radius, kPosterRadius);
      }

      // Footer preserves footerTopFade and adds antique-gold top hairline rule.
      await tester.scrollUntilVisible(find.byKey(const Key('footerStage')), 600, scrollable: scrollable);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('footerTopFade')), findsOneWidget);
      expect(find.byKey(const Key('footerGoldRule')), findsOneWidget);
    });

    testWidgets('PosterSurfaceCard uses pure-gradient soft edges and Patrons band includes soft edge fade', (tester) async {
      await _pumpHome(tester, size: const Size(1366, 3600));
      final verseCard = find.byKey(const Key('heroVerse'));
      final verseContainer = tester.widget<Container>(
        find.descendant(of: verseCard, matching: find.byType(Container)).first,
      );
      final dec = verseContainer.decoration! as BoxDecoration;
      expect(dec.gradient, isA<LinearGradient>());
      expect((dec.border! as Border).top.color.a, lessThanOrEqualTo(0.35));

      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.byKey(const Key('patronsBand')), 400, scrollable: scrollable);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('patronsBandEdgeFade')), findsOneWidget);
      expect(find.byType(ShaderMask), findsNothing);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('AppShell renders اسأل الكنيسة nav item when assistantVisibleProvider is true (as on live)', (tester) async {
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final seed = _seed();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(seed)),
            nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 1, 10 * 60).toUtc())),
            contentReadyProvider.overrideWith((ref) => true),
            assistantVisibleProvider.overrideWith((ref) => true),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const Directionality(
              textDirection: TextDirection.rtl,
              child: AppShell(location: '/', child: HomePage()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('اسأل الكنيسة'), findsWidgets);
    });

    testWidgets('Home error state uses PosterStateCard', (tester) async {
      await _pumpHome(
        tester,
        size: const Size(390, 844),
        settingsOverride: AsyncValue.error(Exception('offline'), StackTrace.empty),
      );
      expect(find.byKey(const Key('heroError')), findsOneWidget);
      expect(
        find.descendant(of: find.byKey(const Key('heroError')), matching: find.byType(PosterStateCard)),
        findsOneWidget,
      );
    });
  });

  group('UI-2 Elderly-first Arabic RTL & 200% text scale', () {
    for (final width in [390.0, 500.0, 1366.0]) {
      testWidgets('renders with zero overflow in AR RTL at ${width.toInt()}px and 200% text scale (reduced motion)',
          (tester) async {
        await _pumpHome(
          tester,
          size: Size(width, 1000),
          textScale: 2.0,
          disableAnimations: true,
        );
        final scrollable = find.byType(Scrollable).first;
        // Scroll through the page to ensure all sections lay out cleanly at 200% text scale.
        for (var i = 0; i < 6; i++) {
          await tester.drag(scrollable, const Offset(0, -400));
          await tester.pump();
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
