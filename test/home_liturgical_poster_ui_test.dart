import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart' show HeroVerse, HomePage;
import 'package:church_portal/ui/widgets/cards.dart' show DirectoryCard;
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/poster_guard_helper.dart';

String _assetName(ImageProvider provider) {
  final image = provider is ResizeImage ? provider.imageProvider : provider;
  return (image as AssetImage).assetName;
}

SeedData _loadSeed() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

Future<GoRouter> _pumpHome(
  WidgetTester tester,
  SeedData seed, {
  Size size = const Size(1366, 4800),
  double dpr = 1.0,
  double textScale = 1.0,
  String themePreset = ThemePresets.goldenHour,
}) async {
  tester.view.physicalSize = size * dpr;
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(SeedRepository(seed)),
    nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 4, 15, 10 * 60).toUtc())),
  ]);
  addTearDown(container.dispose);

  final router = container.read(routerProvider);
  const locale = Locale('ar');
  final palette = ThemePresets.palettes[themePreset]!;
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp.router(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale, palette: palette, key: themePreset),
      routerConfig: router,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: Directionality(textDirection: TextDirection.rtl, child: child!),
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return router;
}

void main() {
  group('UI-2 static guards & assets', () {
    test('Home and map migrated files pass poster_guard_helper with zero forbidden layers or legacy cards', () {
      final violations = auditMigratedFiles([
        File('lib/ui/pages/home_page.dart'),
        File('lib/ui/widgets/map_embed.dart'),
        File('lib/ui/widgets/map_embed_web.dart'),
      ]);
      expect(violations, isEmpty, reason: violations.map((v) => v.toString()).join('\n'));
    });

    test('responsive church and seal WebP assets exist and meet above-fold transfer budgets', () {
      final church800 = File(ArtAssets.church800);
      final church1000 = File(ArtAssets.church1000);
      final church1200 = File(ArtAssets.church1200);
      final seal200 = File(ArtAssets.seal200);
      final seal512 = File(ArtAssets.seal512);

      for (final f in [church800, church1000, church1200, seal200, seal512]) {
        expect(f.existsSync(), isTrue, reason: 'Missing asset ${f.path}');
      }

      // Mobile (< 700px): church-800 only, no hero seal <= 95 KB.
      expect(ArtAssets.churchHeroForWidth(390), ArtAssets.church800);
      expect(ArtAssets.churchHeroForWidth(500), ArtAssets.church800);
      expect(church800.lengthSync(), lessThanOrEqualTo(95 * 1024));

      // Desktop (1366px): church-1000 + seal-200 <= 170 KB.
      expect(ArtAssets.churchHeroForWidth(1366), ArtAssets.church1000);
      expect(ArtAssets.sealForSlot(72, dpr: 1.0), ArtAssets.seal200);
      expect(ArtAssets.sealForSlot(72, dpr: 2.0), ArtAssets.seal200);
      expect(church1000.lengthSync() + seal200.lengthSync(), lessThanOrEqualTo(170 * 1024));

      // Ultra-wide & large seal slots select higher-res assets.
      expect(ArtAssets.churchHeroForWidth(1600), ArtAssets.church1200);
      expect(ArtAssets.sealForSlot(160, dpr: 2.0), ArtAssets.seal512);
    });

    test('HeroMistArcPainter is static (shouldRepaint => false) and heroGoldenPosterGradient covers all presets', () {
      final painterA = HeroMistArcPainter(mistColor: const Color(0xFFF6EFE0));
      final painterB = HeroMistArcPainter(mistColor: const Color(0xFFE0D0B0));
      expect(painterA.shouldRepaint(painterA), isFalse);
      expect(painterA.shouldRepaint(painterB), isFalse);

      for (final entry in ThemePresets.palettes.entries) {
        final pal = buildTheme(const Locale('ar'), palette: entry.value, key: entry.key).extension<OccasionColors>()!;
        final gradient = heroGoldenPosterGradient(pal, includeSeasonTint: true);
        expect(gradient.colors.length, 5, reason: 'Unexpected stops for ${entry.key}');
        expect(gradient.colors.last, pal.background);
      }
    });

    testWidgets('slotCacheWidth caps DPR at 2.0 to avoid 3x over-decoding', (tester) async {
      int? decodedAt3x;
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(size: Size(390, 844), devicePixelRatio: 3.0),
        child: Builder(builder: (context) {
          decodedAt3x = slotCacheWidth(context, ArtAssets.seal512, 72, maxDpr: 2.0);
          return const SizedBox.shrink();
        }),
      ));
      expect(decodedAt3x, 144);
    });
  });

  group('UI-2 Home poster layout & RTL', () {
    testWidgets('desktop 1366px AR RTL renders transparent church, hero seal, espresso Next Service, 0-shadow grid, and footer rule',
        (tester) async {
      await _pumpHome(tester, _loadSeed(), size: const Size(1366, 4800));

      expect(tester.takeException(), isNull);
      final homeTree = find.byType(HomePage);
      expect(find.descendant(of: homeTree, matching: find.byType(ShaderMask)), findsNothing);
      expect(find.descendant(of: homeTree, matching: find.byType(BackdropFilter)), findsNothing);
      expect(find.descendant(of: homeTree, matching: find.byType(Opacity)), findsNothing);

      final heroImg = tester.widget<Image>(find.byKey(const Key('heroStill')));
      expect(_assetName(heroImg.image), ArtAssets.church1000);
      expect(heroImg.fit, BoxFit.contain);
      expect(heroImg.alignment, Alignment.bottomCenter);

      expect(find.byKey(const Key('heroWarmthBackdrop')), findsOneWidget);
      expect(find.byKey(const Key('heroBottomFade')), findsOneWidget);
      expect(find.byKey(const Key('heroMistArc')), findsOneWidget);
      expect(find.byKey(const Key('homeHeroSeal')), findsOneWidget);
      expect(find.byType(PosterSealMedallion), findsOneWidget);

      // Next Service card uses espresso PosterSurfaceCard + PosterDateTab.
      expect(find.byKey(const Key('homeNextServiceCard')), findsOneWidget);
      final nextCard = tester.widget<PosterSurfaceCard>(find.byKey(const Key('homeNextServiceCard')));
      expect(nextCard.variant, PosterSurfaceVariant.espresso);
      expect(find.byKey(const Key('homeNextServiceDateTab')), findsOneWidget);
      final dateTabSize = tester.getSize(find.byKey(const Key('homeNextServiceDateTab')));
      expect(dateTabSize.height, greaterThanOrEqualTo(48));

      // Daily Verse uses parchment PosterSurfaceCard with <= 1 shadow.
      final verseCard = tester.widget<PosterSurfaceCard>(
        find.descendant(of: find.byType(HeroVerse), matching: find.byType(PosterSurfaceCard)),
      );
      expect(verseCard.variant, PosterSurfaceVariant.parchment);

      // Directory grid tiles use 0 shadows (Card elevation 0).
      final dirCard = find.byType(DirectoryCard).first;
      final dirCardCtx = tester.element(dirCard);
      expect(Theme.of(dirCardCtx).cardTheme.elevation, 0);

      // Footer has antique-gold top rule, top fade, and <= 1 shadow on panel.
      expect(find.byKey(const Key('footerGoldTopRule')), findsOneWidget);
      expect(find.byKey(const Key('footerTopFade')), findsOneWidget);
      final footerBox = tester.widget<Container>(find.byKey(const Key('footerPanel'))).decoration! as BoxDecoration;
      expect(footerBox.boxShadow?.length ?? 0, lessThanOrEqualTo(1));

      // Patrons fade uses gradient scrim without ShaderMask.
      expect(find.byKey(const Key('paintedPatronFade')), findsWidgets);
    });

    testWidgets('mobile 390px and 500px AR RTL omit hero seal, select church-800, and satisfy >= 48px targets with no overflow',
        (tester) async {
      for (final width in [390.0, 500.0]) {
        await _pumpHome(tester, _loadSeed(), size: Size(width, 4800));
        expect(tester.takeException(), isNull, reason: 'Overflow at width=$width');

        final heroImg = tester.widget<Image>(find.byKey(const Key('heroStill')));
        expect(_assetName(heroImg.image), ArtAssets.church800);
        expect(find.byKey(const Key('homeHeroSeal')), findsNothing);

        final readingsBtn = tester.getSize(find.byKey(const Key('heroReadingsButton')));
        expect(readingsBtn.height, greaterThanOrEqualTo(48));
        expect(readingsBtn.width, greaterThanOrEqualTo(48));
      }
    });

    testWidgets('mobile 390px at 200% text scaling renders with zero overflow', (tester) async {
      await _pumpHome(tester, _loadSeed(), size: const Size(390, 6400), textScale: 2.0);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('heroTitle')), findsOneWidget);
      expect(find.byKey(const Key('homeNextServiceCard')), findsOneWidget);
    });
  });
}
