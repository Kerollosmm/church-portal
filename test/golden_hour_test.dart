// "Golden hour" identity (ADR-022, branch design/coptic-identity): poster
// fonts, seal tab, poster headings, patrons band, footer signature, hero
// motion gating (reduced motion, admin switch) and art assets.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:church_portal/core/content_ready.dart';
import 'package:church_portal/core/date_localizations.dart';
import 'package:church_portal/core/motion_env.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/pages/home_page.dart' show HaloText, HeroVerse, HomePage;
import 'package:church_portal/ui/widgets/a11y.dart' show heroMotionToggleVisible;
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

String _assetName(ImageProvider provider) {
  final image = provider is ResizeImage ? provider.imageProvider : provider;
  return (image as AssetImage).assetName;
}

SeedData _seedWith(Map<String, bool> sections, {Map<String, dynamic> features = const {}}) {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  final f = Map<String, dynamic>.from(raw['settings']['features'] as Map);
  f['sections'] = {...(f['sections'] as Map), ...sections};
  f.addAll(features);
  raw['settings']['features'] = f;
  return SeedData(raw);
}

class _English extends LocaleNotifier {
  @override
  Locale build() => const Locale('en');
}

Future<GoRouter> _pump(WidgetTester tester, SeedData seed,
        {Size size = const Size(1400, 5000), bool reduceMotion = false}) =>
    _pumpWithOptions(
      tester,
      seed,
      options: (size: size, reduceMotion: reduceMotion, themePreset: ThemePresets.goldenHour),
    );

Future<GoRouter> _pumpWithOptions(
  WidgetTester tester,
  SeedData seed, {
  required ({Size size, bool reduceMotion, String themePreset}) options,
}) async {
  tester.view.physicalSize = options.size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(SeedRepository(seed)),
    nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
    localeProvider.overrideWith(_English.new),
  ]);
  addTearDown(container.dispose);
  final router = container.read(routerProvider);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MediaQuery(
      data: MediaQueryData(size: options.size, disableAnimations: options.reduceMotion),
      child: MaterialApp.router(
        locale: const Locale('en'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(
          const Locale('en'),
          palette: ThemePresets.palettes[options.themePreset]!,
          key: options.themePreset,
        ),
        routerConfig: router,
      ),
    ),
  ));
  await tester.pumpAndSettle();
  return router;
}

void main() {
  test('theme: Plex body, Lalezar headings in both languages, Ruqaa accent; fonts bundled with licences', () {
    for (final l in const [Locale('ar'), Locale('en')]) {
      final t = buildTheme(l);
      expect(t.textTheme.bodyMedium?.fontFamily, AppFonts.body);
      expect(t.textTheme.headlineSmall?.fontFamily, AppFonts.display);
    }
    expect(AppFonts.script().fontFamily, AppFonts.accent);
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final f in const ['IBMPlexSansArabic-Regular.ttf', 'IBMPlexSansArabic-Bold.ttf', 'Lalezar-Regular.ttf', 'ArefRuqaa-Bold.ttf']) {
      expect(pubspec, contains('assets/fonts/$f'));
      expect(File('assets/fonts/$f').existsSync(), isTrue, reason: f);
    }
    for (final l in const ['IBMPlexSansArabic', 'Lalezar', 'ArefRuqaa']) {
      expect(File('assets/fonts/$l-OFL.txt').readAsStringSync(), contains('SIL Open Font License'));
    }
    expect(pubspec.contains('google_fonts'), isFalse, reason: 'no runtime font fetching');
  });

  test('art assets exist, are WebP, and stay light', () {
    const art = [
      ArtAssets.heroWide, ArtAssets.heroWideSmall, ArtAssets.heroTall, ArtAssets.nile, ArtAssets.clouds, //
      ArtAssets.saintMoses, ArtAssets.saintMaximusDomadius,
    ];
    var total = 0;
    for (final a in art) {
      final f = File(a);
      expect(f.existsSync(), isTrue, reason: a);
      final head = f.readAsBytesSync().sublist(0, 12);
      expect(String.fromCharCodes(head.sublist(8, 12)), 'WEBP', reason: a);
      total += f.lengthSync();
    }
    expect(total, lessThan(400 * 1024), reason: 'decorative art budget');
    for (final v in const [ArtAssets.heroVideo]) {
      final video = File(v);
      expect(video.existsSync(), isTrue, reason: v);
      expect(video.lengthSync(), lessThan(1024 * 1024), reason: 'hero loop under 1 MB');
    }
    for (final p in const [ArtAssets.heroPoster, ArtAssets.heroPosterTall]) {
      final head = File(p).readAsBytesSync().sublist(0, 12);
      expect(String.fromCharCodes(head.sublist(8, 12)), 'WEBP', reason: p);
    }
    expect(ArtAssets.paintingForSaint('moses-black'), ArtAssets.saintMoses);
    expect(ArtAssets.paintingForSaint('unknown'), isNull);
  });

  test('heroMotion: default on, parsed, saved only when off or already stored', () {
    expect(FeatureSettings.defaults.heroMotion, isTrue);
    expect(FeatureSettings.fromMap(const {'heroMotion': false}).heroMotion, isFalse);
    expect(FeatureSettings.fromMap(const {'heroMotion': 'no'}).heroMotion, isTrue);
    final on = featuresSaveWrites(const FeatureSettings(), const {'theme': 'burgundy'}).first;
    expect(on.containsKey('heroMotion'), isFalse, reason: 'rules that predate the key keep accepting saves');
    final off = featuresSaveWrites(const FeatureSettings(heroMotion: false), const {}).first;
    expect(off['heroMotion'], isFalse);
    final back = featuresSaveWrites(const FeatureSettings(), const {'heroMotion': false}).first;
    expect(back['heroMotion'], isTrue);
  });

  test('heroShowAddress: default off, parsed, saved only when on or already stored; rules allow a bool', () {
    expect(FeatureSettings.defaults.heroShowAddress, isFalse);
    expect(FeatureSettings.fromMap(const {'heroShowAddress': true}).heroShowAddress, isTrue);
    expect(FeatureSettings.fromMap(const {'heroShowAddress': 'yes'}).heroShowAddress, isFalse);
    final off = featuresSaveWrites(const FeatureSettings(), const {'theme': 'burgundy'}).first;
    expect(off.containsKey('heroShowAddress'), isFalse, reason: 'rules that predate the key keep accepting saves');
    final on = featuresSaveWrites(const FeatureSettings(heroShowAddress: true), const {}).first;
    expect(on['heroShowAddress'], isTrue);
    final back = featuresSaveWrites(const FeatureSettings(), const {'heroShowAddress': true}).first;
    expect(back['heroShowAddress'], isFalse);
    final rules = File('firestore.rules').readAsStringSync();
    expect(rules.substring(rules.indexOf('function validFeatures(')), contains("'heroShowAddress'"));
    expect(rules, contains("d.get('heroShowAddress', false)"));
    expect(rules, contains(".hasOnly([true, false])"));
  });

  // The hero verse's colours are checked on the scene colour at verseScrimAlpha
  // (verseGrounds). The radial glow fades towards wide line ends, so the glyph
  // halo must give that ground next to every stroke on its own — over the
  // darkest and the lightest frame, for every theme.
  testWidgets('hero verse halo: the ground beside every stroke keeps ink and gold >= 4.5:1', (tester) async {
    final failures = <String>[];
    for (final entry in ThemePresets.palettes.entries) {
      final p = entry.value;
      for (final frame in const [Color(0xFF000000), Color(0xFFFFFFFF)]) {
        for (final fg in [p.ink, p.goldText]) {
          final key = GlobalKey();
          await tester.pumpWidget(Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: RepaintBoundary(
                key: key,
                child: ColoredBox(
                  color: frame,
                  child: Padding(
                    padding: const EdgeInsets.all(30),
                    child: HaloText('x x',
                        ground: Color(p.background), style: TextStyle(fontSize: 13, color: Color(fg))),
                  ),
                ),
              ),
            ),
          ));
          final ro = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final w = ro.size.width.toInt(), h = ro.size.height.toInt();
          final bytes = (await tester.runAsync(() async {
            final img = await ro.toImage();
            return img.toByteData(format: ui.ImageByteFormat.rawRgba);
          }))!;
          int px(int x, int y) {
            final i = (y * w + x) * 4;
            return 0xFF000000 | bytes.getUint8(i) << 16 | bytes.getUint8(i + 1) << 8 | bytes.getUint8(i + 2);
          }

          // Glyph = exactly the text colour; ground = the pixels 2 px off a glyph
          // pixel that are not glyph and not anti-aliased (no glyph within 1 px).
          bool glyph(int x, int y) => x >= 0 && y >= 0 && x < w && y < h && px(x, y) == (fg | 0xFF000000);
          var worst = 99.0, grounds = 0;
          for (var y = 2; y < h - 2; y++) {
            for (var x = 2; x < w - 2; x++) {
              if (glyph(x, y)) continue;
              var near = false, touching = false;
              for (var dy = -2; dy <= 2; dy++) {
                for (var dx = -2; dx <= 2; dx++) {
                  if (!glyph(x + dx, y + dy)) continue;
                  if (dx.abs() <= 1 && dy.abs() <= 1) touching = true;
                  near = true;
                }
              }
              if (!near || touching) continue;
              grounds++;
              final r = contrastRatio(fg, px(x, y));
              if (r < worst) worst = r;
            }
          }
          if (grounds == 0) failures.add('${entry.key}: no glyph found');
          if (worst < 4.5) {
            failures.add('${entry.key} ${colorToHex(fg)} over ${colorToHex(frame.toARGB32())}: ${worst.toStringAsFixed(2)}');
          }
        }
      }
    }
    expect(failures, isEmpty);
  });

  testWidgets('desktop: Church services menu groups the enabled services only', (tester) async {
    final router = await _pump(tester, _seedWith(const {'activities': false}));
    await tester.tap(find.byTooltip('Church services'));
    await tester.pumpAndSettle();
    final menu = find.byType(PopupMenuItem<String>);
    expect(menu, findsNWidgets(4));
    expect(find.descendant(of: menu, matching: find.text('Activities')), findsNothing);
    await tester.tap(find.descendant(of: menu, matching: find.text('Church education')));
    await tester.pumpAndSettle();
    expect(router.routerDelegate.currentConfiguration.uri.path, '/church-education');
  });

  testWidgets('seal tab hangs from the bar, follows the preset and links Home', (tester) async {
    final router = await _pump(tester, _seedWith(const {}));
    router.go('/about');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sealTab')), findsOneWidget);
    await tester.tap(find.byKey(const Key('sealTabHome')));
    await tester.pumpAndSettle();
    expect(router.routerDelegate.currentConfiguration.uri.path, '/');
  });

  testWidgets('phone drawer: maroon seal header with close, two labelled groups; tab hidden while open', (tester) async {
    await _pump(tester, _seedWith(const {}), size: const Size(420, 1600));
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sealTab')), findsNothing);
    final drawer = find.byType(Drawer);
    final services = tester.getTopLeft(find.descendant(of: drawer, matching: find.text('Church services')));
    final about = tester.getTopLeft(find.descendant(of: drawer, matching: find.text('About')));
    final mass = tester.getTopLeft(find.descendant(of: drawer, matching: find.text('Mass times')));
    expect(about.dy, lessThan(services.dy));
    expect(mass.dy, greaterThan(services.dy));
    await tester.tap(find.descendant(of: drawer, matching: find.byTooltip('Close')));
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsNothing);
    expect(find.byKey(const Key('sealTab')), findsOneWidget);
  });

  testWidgets('home: hero stage, accent + title, patrons band follows the saints switch', (tester) async {
    await _pump(tester, _seedWith(const {}));
    expect(find.byKey(const Key('homeHero')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('homeHero')), matching: find.byType(HeroStage)), findsOneWidget);
    expect(find.text('Welcome to'), findsOneWidget);
    expect(find.byKey(const ValueKey('homePatron-maximus-domadius')), findsOneWidget);
    // No uploaded icon (golden rule 9): the painted patron fills the halo.
    expect(find.byType(HaloPortrait), findsNWidgets(2));
    expect(find.byKey(const Key('patronsBand')), findsOneWidget);
  });

  testWidgets('home: saints off removes the patrons band', (tester) async {
    await _pump(tester, _seedWith(const {'saints': false}));
    expect(find.byKey(const ValueKey('homePatron-maximus-domadius')), findsNothing);
    expect(find.byKey(const Key('patronsBand')), findsNothing);
  });

  testWidgets('page header: accent word, title in the display face (primary), subtitle ribbon', (tester) async {
    final router = await _pump(tester, _seedWith(const {}));
    router.go('/mass-schedule');
    await tester.pumpAndSettle();
    final header = find.byType(PageHeader);
    expect(header, findsOneWidget);
    expect(find.descendant(of: header, matching: find.text('Come, let us pray')), findsOneWidget);
    expect(find.descendant(of: header, matching: find.byType(TitleRibbon)), findsOneWidget);
    final title = tester.widget<Text>(find.descendant(of: header, matching: find.text('Mass times')));
    expect(title.style?.fontFamily, AppFonts.display);
    expect(title.style?.color, AppColors.burgundy);
  });

  testWidgets('saint page: halo portrait over the Nile', (tester) async {
    final router = await _pump(tester, _seedWith(const {}));
    router.go('/about/saints/moses-black');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('saintHalo')), findsOneWidget);
    expect(find.text('Lives of the saints'), findsOneWidget);
  });

  testWidgets('footer: warm panel, signature line with Facebook / WhatsApp, three columns on desktop', (tester) async {
    await _pump(tester, _seedWith(const {}));
    final footer = find.byType(Footer);
    expect(find.descendant(of: footer, matching: find.byKey(const Key('footerPanel'))), findsOneWidget);
    expect(find.descendant(of: footer, matching: find.byKey(const Key('footerSignature'))), findsOneWidget);
    expect(find.text('Church of Sts Maximus & Domadius and the Strong Anba Moussa the Black – El-Asafra 45'), findsOneWidget);
    expect(find.byKey(const Key('footerSig-facebook')), findsOneWidget);
    expect(find.byKey(const Key('footerSig-whatsapp')), findsOneWidget);
    final links = tester.getTopLeft(find.byKey(const Key('footerQuickLinks')));
    final denom = tester.getTopLeft(find.descendant(of: footer, matching: find.text('Coptic Orthodox Church')));
    expect((links.dy - denom.dy).abs(), lessThan(160), reason: 'side by side on desktop');
  });

  testWidgets('footer: socials off hides the signature icons, keeps the line', (tester) async {
    await _pump(tester, _seedWith(const {'socials': false}));
    expect(find.byKey(const Key('footerSignature')), findsOneWidget);
    expect(find.byKey(const Key('footerSig-facebook')), findsNothing);
  });

  test('heroAmbientLoopAllowed truth table (INV-PERF-01)', () {
    expect(heroAmbientLoopAllowed(platform: TargetPlatform.android), isFalse);
    expect(heroAmbientLoopAllowed(platform: TargetPlatform.iOS), isFalse);
    expect(heroAmbientLoopAllowed(width: 320), isFalse);
    expect(heroAmbientLoopAllowed(width: 599), isFalse);
    expect(heroAmbientLoopAllowed(platform: TargetPlatform.windows), isTrue);
    expect(heroAmbientLoopAllowed(platform: TargetPlatform.macOS), isTrue);
    expect(heroAmbientLoopAllowed(platform: TargetPlatform.linux), isTrue);
    expect(heroAmbientLoopAllowed(platform: TargetPlatform.windows, width: 1024), isTrue);
    expect(heroAmbientLoopAllowed(platform: TargetPlatform.macOS, width: 1440), isTrue);
  });

  test('heroVideoPlatformAllowed is desktop web only, so phones never fetch the clip', () {
    expect(heroVideoPlatformAllowed(isWeb: true, platform: TargetPlatform.windows, width: 1024), isTrue);
    expect(heroVideoPlatformAllowed(isWeb: true, platform: TargetPlatform.macOS, width: 1440), isTrue);
    expect(heroVideoPlatformAllowed(isWeb: true, platform: TargetPlatform.linux, width: 600), isTrue);
    expect(heroVideoPlatformAllowed(isWeb: true, platform: TargetPlatform.windows, width: 599), isFalse);
    expect(heroVideoPlatformAllowed(isWeb: true, platform: TargetPlatform.android, width: 1400), isFalse);
    expect(heroVideoPlatformAllowed(isWeb: true, platform: TargetPlatform.iOS, width: 390), isFalse);
    expect(heroVideoPlatformAllowed(isWeb: false, platform: TargetPlatform.android, width: 1400), isFalse);
    expect(heroVideoPlatformAllowed(isWeb: false, platform: TargetPlatform.iOS, width: 800), isFalse);
    expect(heroVideoPlatformAllowed(isWeb: false, platform: TargetPlatform.linux, width: 1400), isFalse);
  });

  test('heroStillAsset: poster on phones and under a playing clip; painting when desktop video is off', () {
    expect(
      heroStillAsset(image: ArtAssets.heroTall, poster: ArtAssets.heroPosterTall, videoPlaying: false, phoneLike: true),
      ArtAssets.heroPosterTall,
    );
    expect(
      heroStillAsset(image: ArtAssets.heroWide, poster: ArtAssets.heroPoster, videoPlaying: true, phoneLike: false),
      ArtAssets.heroPoster,
    );
    expect(
      heroStillAsset(image: ArtAssets.heroWide, poster: ArtAssets.heroPoster, videoPlaying: false, phoneLike: false),
      ArtAssets.heroWide,
    );
    expect(heroStillAsset(image: ArtAssets.heroTall, poster: null, videoPlaying: false, phoneLike: true), ArtAssets.heroTall);
  });

  test('reduced motion covers disableAnimations on all platforms and accessibleNavigation off web only', () {
    expect(reducedMotionRequested(const MediaQueryData(disableAnimations: true), isWeb: false), isTrue);
    expect(reducedMotionRequested(const MediaQueryData(disableAnimations: true), isWeb: true), isTrue);
    expect(reducedMotionRequested(const MediaQueryData(accessibleNavigation: true), isWeb: false), isTrue);
    expect(reducedMotionRequested(const MediaQueryData(accessibleNavigation: true), isWeb: true), isFalse);
    expect(reducedMotionRequested(const MediaQueryData(), isWeb: false), isFalse);
    expect(reducedMotionRequested(const MediaQueryData(), isWeb: true), isFalse);
  });

  testWidgets('motion gating: tests, reduced motion and the admin switch keep the stage still', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }),
    ));
    expect(ambientMotionOn(ctx), isFalse);
    expect(heroVideoAllowed(ctx, adminOn: true), isFalse);
    await tester.pumpWidget(Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    }));
    // Under flutter test ambient loops never run (pumpAndSettle must settle).
    expect(ambientMotionOn(ctx), isFalse);
    expect(heroVideoAllowed(ctx, adminOn: false), isFalse);
  });

  testWidgets('reduced motion: reveals render directly without Opacity or FadeTransition wrappers', (tester) async {
    await _pump(tester, _seedWith(const {}), reduceMotion: true);
    expect(find.descendant(of: find.byType(Reveal), matching: find.byType(Opacity)), findsNothing);
    expect(find.descendant(of: find.byType(Reveal), matching: find.byType(FadeTransition)), findsNothing);
  });

  testWidgets('unrevealed Reveal keeps off-screen child in the semantics tree at opacity 0 via FadeTransition',
      (tester) async {
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(size: Size(1200, 800)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Theme(
            data: ThemeData(platform: TargetPlatform.linux),
            child: const SingleChildScrollView(
              child: Column(
                children: [
                  SizedBox(height: 3000),
                  Reveal(child: Text('Below fold section')),
                ],
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(find.descendant(of: find.byType(Reveal), matching: find.byType(Opacity)), findsNothing);
      final fade = tester.widget<FadeTransition>(
        find.descendant(of: find.byType(Reveal), matching: find.byType(FadeTransition)),
      );
      expect(fade.alwaysIncludeSemantics, isTrue);
      expect(fade.opacity.value, 0);
      expect(find.bySemanticsLabel('Below fold section'), findsOneWidget);
    } finally {
      handle.dispose();
    }
  });

  test('bottom feather: opaque at the top, fully transparent at the bottom edge (CSS mask matches)', () {
    expect(BottomFeather.alphas.first, 1);
    expect(BottomFeather.alphas.last, 0);
    expect(BottomFeather.stops.last, 1);
    expect(BottomFeather.stops.length, BottomFeather.alphas.length);
    for (var i = 1; i < BottomFeather.alphas.length; i++) {
      expect(BottomFeather.alphas[i], lessThanOrEqualTo(BottomFeather.alphas[i - 1]), reason: 'monotonic');
      expect(BottomFeather.stops[i], greaterThan(BottomFeather.stops[i - 1]));
    }
    // Smooth start: the first step of the ramp is tiny (no visible line).
    expect(1 - BottomFeather.alphas[2], lessThan(0.05));
    expect(BottomFeather.cssMask, startsWith('linear-gradient(to bottom, rgba(0,0,0,1.0) 0.0%, '));
    expect(BottomFeather.cssMask, endsWith('rgba(0,0,0,0.0) 100.0%)'));
  });

  testWidgets('hero seams: every stage layer is full-bleed (not capped at 1200), feathered, scrims bleed', (tester) async {
    await _pump(tester, _seedWith(const {}), size: const Size(1600, 5000));
    final hero = find.byKey(const Key('homeHero'));
    final heroRect = tester.getRect(hero);
    expect(heroRect.width, 1600, reason: 'full width, outside the content cap');
    final stage = find.descendant(of: hero, matching: find.byType(HeroStage));
    expect(tester.getRect(stage), heroRect);
    // Still + rays dissolve into the page via a full-bleed canvas scrim (no line where the hero ends).
    final bottomFade = find.descendant(of: stage, matching: find.byKey(const Key('heroBottomFade')));
    expect(bottomFade, findsOneWidget);
    expect(tester.getRect(bottomFade), heroRect);
    expect(tester.getRect(find.descendant(of: stage, matching: find.byKey(const Key('heroStill')))), heroRect);
    // The title glow is a radial bleed bigger than the text, not a box.
    final scrim = find.ancestor(
        of: find.descendant(of: hero, matching: find.byKey(const Key('heroTitle'))), matching: find.byType(TextScrim));
    final glow = tester.getRect(find.descendant(of: scrim, matching: find.byKey(const Key('textScrimGlow'))));
    final text = tester.getRect(find.descendant(of: scrim, matching: find.byKey(const Key('heroTitle'))));
    expect(glow.left, lessThan(text.left - 40));
    expect(glow.top, lessThan(text.top - 30));
    expect(glow.bottom, greaterThan(text.bottom + 30));
    // The verse of the day sits on a warm parchment PosterSurfaceCard (UI-2).
    final verse = find.descendant(of: hero, matching: find.byKey(const Key('heroVerse')));
    if (verse.evaluate().isNotEmpty) {
      expect(tester.widget(verse), isA<PosterSurfaceCard>());
      final vRect = tester.getRect(verse);
      final vText = tester.getRect(find.descendant(of: verse, matching: find.byKey(const Key('dailyVerseText'))));
      expect(vRect.left, lessThanOrEqualTo(vText.left));
      expect(vRect.top, lessThanOrEqualTo(vText.top));
    }
  });

  testWidgets('phone home hero is a static poster: no video, haze, or blurred rays', (tester) async {
    await _pump(tester, _seedWith(const {}), size: const Size(390, 3000));
    final stage = tester.widget<HeroStage>(
        find.descendant(of: find.byKey(const Key('homeHero')), matching: find.byType(HeroStage)));
    expect(stage.video, ArtAssets.heroVideo, reason: 'the clip stays configured for desktop widths');
    expect(stage.poster, ArtAssets.heroPosterTall);
    expect(stage.image, ArtAssets.heroTall);
    expect(stage.motion, isTrue, reason: 'heroMotion defaults on');
    final still = tester.widget<Image>(find.descendant(of: find.byType(HeroStage), matching: find.byKey(const Key('heroStill'))));
    expect(_assetName(still.image), ArtAssets.heroPosterTall);
    expect(find.byKey(const Key('heroStill')), findsOneWidget);
    expect(find.byKey(const Key('heroHaze')), findsNothing);
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is LightRaysPainter), findsNothing);
  });

  testWidgets('desktop home hero keeps the wide clip and the light rays', (tester) async {
    await _pump(tester, _seedWith(const {}), size: const Size(1400, 3000));
    final stage = tester.widget<HeroStage>(
        find.descendant(of: find.byKey(const Key('homeHero')), matching: find.byType(HeroStage)));
    expect(stage.video, ArtAssets.heroVideo);
    expect(stage.poster, ArtAssets.heroPoster);
    final still = tester.widget<Image>(find.descendant(of: find.byType(HeroStage), matching: find.byKey(const Key('heroStill'))));
    // flutter test freezes motion, so the painting shows instead of the poster-under-video.
    expect(_assetName(still.image), ArtAssets.heroWide);
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is LightRaysPainter), findsOneWidget);
  });

  testWidgets('hero plays only the bundled clip, even with a stored YouTube library (ADR-036)', (tester) async {
    await _pump(
        tester,
        _seedWith(const {}, features: const {
          'heroVideos': {
            'items': {
              'v1': {'name': 'A', 'url': 'https://www.youtube.com/watch?v=aaaaaaaaaaa'},
            },
            'active': 'v1',
          },
        }),
        size: const Size(1280, 3000));
    final stage = tester.widget<HeroStage>(
        find.descendant(of: find.byKey(const Key('homeHero')), matching: find.byType(HeroStage)));
    expect(stage.video, ArtAssets.heroVideo);
    expect(stage.poster, ArtAssets.heroPoster);
    expect(stage.image, ArtAssets.heroWide);
  });

  testWidgets('seal tab: new seal on a gold ring with a soft shadow', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Center(child: SealTab()))));
    final img = tester.widget<Image>(find.descendant(of: find.byType(SealTab), matching: find.byType(Image)));
    expect(_assetName(img.image), 'assets/branding/seal.png');
    final ring = tester
        .widgetList<Container>(find.descendant(of: find.byType(SealTab), matching: find.byType(Container)))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .firstWhere((d) => d.shape == BoxShape.circle);
    expect(ring.gradient, isA<SweepGradient>());
    expect(ring.boxShadow, isNotEmpty);
  });

  group('PR 11.2: 7-occasion contrast & token checks', () {
    for (final key in ThemePresets.occasions) {
      test('$key: onAlert keeps >= 4.5:1 on alert in SceneAccents & ColorScheme', () {
        final p = ThemePresets.palettes[key]!;
        final accents = SceneAccents.of(key, p);
        final oc = OccasionColors(p, key: key);
        expect(accents.all, contains(accents.onAlert));
        expect(accents.checks(p).where((c) => c.role == 'onAlert' && c.passes), isNotEmpty);
        expect((oc.onAlert, buildTheme(const Locale('ar'), palette: p, key: key).colorScheme.onError),
            (Color(accents.onAlert), oc.onAlert));
        expect(contrastRatio(oc.onAlert.toARGB32(), oc.alert.toARGB32()), greaterThanOrEqualTo(kBodyContrast));
      });

      test('$key: translucent AppBar foregrounds (primary & ink) keep >= 4.5:1', () {
        final p = ThemePresets.palettes[key]!;
        final theme = buildTheme(const Locale('ar'), palette: p, key: key);
        final grounds = [
          p.background,
          blendOver(p.background, 0.92, p.surface),
          blendOver(p.background, 0.92, kBlack),
          blendOver(p.background, 0.92, kWhite),
        ];
        expect((theme.appBarTheme.backgroundColor!.toARGB32() >> 24) & 0xFF, lessThan(255));
        expect([for (final g in grounds) if (contrastRatio(p.primary, g) < kBodyContrast) colorToHex(g)], isEmpty);
        expect([for (final g in grounds) if (contrastRatio(p.ink, g) < kBodyContrast) colorToHex(g)], isEmpty);
      });

      test('$key: disabled FilledButton spinners keep >= 3:1 contrast', () {
        final p = ThemePresets.palettes[key]!;
        final oc = OccasionColors(p, key: key);
        final bad = [
          for (final s in [oc.disabledSpinnerFor(), oc.disabledSpinnerFor(oc.alert)])
            for (final g in oc.disabledButtonGrounds)
              if (contrastRatio(s.toARGB32(), g.toARGB32()) < kNonTextContrast) colorToHex(g.toARGB32()),
        ];
        expect(bad, isEmpty);
      });

      test('$key: admin status pills keep >= 4.5:1 contrast', () {
        final p = ThemePresets.palettes[key]!;
        final oc = OccasionColors(p, key: key);
        final bad = [
          for (final tint in [oc.primary, oc.success, oc.goldText, oc.alert, oc.muted])
            for (final base in [oc.surface, oc.surfaceAlt, oc.background])
              for (final bg in [base.toARGB32(), Color.alphaBlend(tint.withValues(alpha: 0.14), base).toARGB32()])
                if (contrastRatio(oc.pillForeground(tint).toARGB32(), bg) < kBodyContrast) colorToHex(bg),
        ];
        expect(bad, isEmpty);
      });

      test('$key: Android update button foreground keeps >= 4.5:1 on primary', () {
        final p = ThemePresets.palettes[key]!;
        final oc = OccasionColors(p, key: key);
        final fg = readableOn(oc.onPrimary, [oc.primary]);
        expect(fg, oc.onPrimary);
        expect(contrastRatio(fg.toARGB32(), oc.primary.toARGB32()), greaterThanOrEqualTo(kBodyContrast));
      });
    }
  });

  group('Phase 4 saveLayer elimination', () {
    test('foldBottomFeatherIntoGradient merges smoothstep stops and ends at 1.0 with 0.0 alpha', () {
      const baseColors = [Color(0x80AA0000), Color(0xCCAA0000), Color(0xFFAA0000)];
      const baseStops = [0.0, 0.5, 1.0];
      final folded = foldBottomFeatherIntoGradient(baseColors, baseStops);
      expect(folded.colors.length, folded.stops.length);
      expect(folded.stops.first, 0.0);
      expect(folded.stops.last, 1.0);
      expect(folded.colors.last.a, 0.0);
      expect(folded.colors.first.a, closeTo(baseColors.first.a, 0.002));
      for (var i = 1; i < folded.stops.length; i++) {
        expect(folded.stops[i], greaterThan(folded.stops[i - 1]));
      }
      final midIdx = folded.stops.indexOf(0.5);
      expect(midIdx, greaterThan(0));
      expect(folded.colors[midIdx].a, closeTo(baseColors[1].a, 0.002));
    });

    test('bottomFadeScrimGradient is monotonic from transparent at 0.0 to opaque canvas at 1.0', () {
      const canvas = Color(0xFFFBF3E4);
      final gradient = bottomFadeScrimGradient(canvas);
      final stops = gradient.stops!;
      expect(gradient.colors.length, stops.length);
      expect(stops.first, 0.0);
      expect(stops.last, 1.0);
      expect(gradient.colors.first.a, 0.0);
      expect(gradient.colors.last.a, 1.0);
      expect(gradient.colors.last.toARGB32(), canvas.toARGB32());
      for (var i = 1; i < stops.length; i++) {
        expect(stops[i], greaterThan(stops[i - 1]));
        expect(gradient.colors[i].a, greaterThanOrEqualTo(gradient.colors[i - 1].a));
      }
    });

    testWidgets(
      'HeroStage, patronsBand, and footerStage use zero ShaderMask and render heroBottomFade, paintedPatronFade, heroSeasonTint, and footerTopFade',
      (tester) async {
        await _pumpWithOptions(
          tester,
          _seedWith(const {}),
          options: (size: const Size(1400, 3000), reduceMotion: false, themePreset: ThemePresets.resurrection),
        );
        final stage = find.byType(HeroStage);
        expect(stage, findsWidgets);
        final firstStage = stage.first;
        expect(find.descendant(of: firstStage, matching: find.byType(AnimatedOpacity)), findsNothing);
        expect(find.descendant(of: firstStage, matching: find.byType(ShaderMask)), findsNothing);
        expect(find.descendant(of: firstStage, matching: find.byKey(const Key('heroBottomFade'))), findsOneWidget);
        expect(find.descendant(of: firstStage, matching: find.byKey(const Key('heroSeasonTint'))), findsOneWidget);

        final patronsBand = find.byKey(const Key('patronsBand'));
        expect(patronsBand, findsOneWidget);
        expect(find.descendant(of: patronsBand, matching: find.byType(ShaderMask)), findsNothing);
        expect(find.descendant(of: patronsBand, matching: find.byKey(const Key('paintedPatronFade'))), findsWidgets);

        final footerStage = find.byKey(const Key('footerStage'));
        final scrollable = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(footerStage, 600, scrollable: scrollable);
        await tester.pumpAndSettle();
        expect(footerStage, findsOneWidget);
        expect(find.descendant(of: footerStage, matching: find.byType(ShaderMask)), findsNothing);
        expect(find.descendant(of: footerStage, matching: find.byKey(const Key('footerTopFade'))), findsOneWidget);
      },
    );

    testWidgets('HeroStage with active Ken Burns renders zero ShaderMask and overlays heroBottomFade', (tester) async {
      ContentReady.resetForTest();
      ContentReady.debugIsWebOverride = true;
      MotionEnv.debugIsTestOverride = false;
      MotionEnv.debugSaveDataOverride = false;
      HeroStage.debugHeroAmbientInDomOverride = true;
      addTearDown(() {
        HeroStage.debugHeroAmbientInDomOverride = null;
        MotionEnv.debugIsTestOverride = null;
        MotionEnv.debugSaveDataOverride = null;
        ContentReady.resetForTest();
      });

      ContentReady.signal();
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(size: Size(1400, 900)),
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: appLocalizationsDelegates,
            theme: ThemeData(platform: TargetPlatform.windows),
            home: const Scaffold(
              body: SizedBox(
                width: 1400,
                height: 600,
                child: HeroStage(image: ArtAssets.heroWide, motion: true),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      final stage = find.byType(HeroStage);
      expect(stage, findsOneWidget);
      expect(
        find.descendant(
          of: stage,
          matching: find.ancestor(of: find.byKey(const Key('heroStill')), matching: find.byType(Transform)),
        ),
        findsOneWidget,
      );
      expect(find.descendant(of: stage, matching: find.byType(ShaderMask)), findsNothing);
      expect(find.descendant(of: stage, matching: find.byKey(const Key('heroBottomFade'))), findsOneWidget);
    });
  });

  group('ViewportVisibility detachment, FadeTransition unwrap, and scoped reducedMotionOf', () {
    testWidgets('Reveal detaches ScrollPosition listener after reveal and unwraps all animation wrappers',
        (tester) async {
      final spy = _SpyScrollController();
      addTearDown(spy.dispose);

      Future<void> pumpScroll({required Widget body}) => tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(size: Size(1200, 800)),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Theme(
                  data: ThemeData(platform: TargetPlatform.linux),
                  child: SingleChildScrollView(controller: spy, child: body),
                ),
              ),
            ),
          );

      // Baseline listener count for an empty SingleChildScrollView.
      await pumpScroll(body: const SizedBox(height: 3000));
      await tester.pump();
      final baselineListeners = spy.spyPosition.activeListeners.length;

      // Unrevealed below-the-fold Reveal attaches exactly 1 ScrollPosition listener.
      await pumpScroll(
        body: const Column(children: [
          SizedBox(height: 2400),
          Reveal(key: ValueKey('r1'), child: SizedBox(height: 120, child: Text('Deferred reveal'))),
          SizedBox(height: 600),
        ]),
      );
      await tester.pump();
      expect(spy.spyPosition.activeListeners.length, baselineListeners + 1);

      // Scroll into view: Reveal starts animating via FadeTransition (no Opacity) and immediately detaches listener.
      spy.jumpTo(2000);
      await tester.pump();
      expect(spy.spyPosition.activeListeners.length, baselineListeners);
      expect(find.descendant(of: find.byType(Reveal), matching: find.byType(Opacity)), findsNothing);
      expect(find.descendant(of: find.byType(Reveal), matching: find.byType(FadeTransition)), findsOneWidget);

      // Subsequent scroll ticks invoke zero extra listeners beyond Scrollable baseline.
      spy.spyPosition.resetNotificationCounts();
      spy.jumpTo(2050);
      await tester.pump();
      expect(spy.spyPosition.activeListeners.length, baselineListeners);

      // After 700ms completion, Reveal unwraps directly to widget.child (no FadeTransition/Transform/SizeChangedLayoutNotifier).
      await tester.pump(const Duration(milliseconds: 750));
      await tester.pump();
      expect(find.descendant(of: find.byType(Reveal), matching: find.byType(Opacity)), findsNothing);
      expect(find.descendant(of: find.byType(Reveal), matching: find.byType(FadeTransition)), findsNothing);
      expect(find.descendant(of: find.byType(Reveal), matching: find.byType(Transform)), findsNothing);
      expect(find.descendant(of: find.byType(Reveal), matching: find.byType(SizeChangedLayoutNotifier)), findsNothing);
      expect(find.text('Deferred reveal'), findsOneWidget);
    });

    testWidgets('Reveal attaches zero ScrollPosition listeners in static/reduced-motion or PageStorage-restored mode',
        (tester) async {
      final spy = _SpyScrollController();
      addTearDown(spy.dispose);
      final bucket = PageStorageBucket();

      Future<void> pumpWith({required bool disableAnimations, required Widget child}) => tester.pumpWidget(
            MediaQuery(
              data: MediaQueryData(size: const Size(1200, 800), disableAnimations: disableAnimations),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Theme(
                  data: ThemeData(platform: TargetPlatform.linux),
                  child: PageStorage(
                    bucket: bucket,
                    child: SingleChildScrollView(controller: spy, child: child),
                  ),
                ),
              ),
            ),
          );

      await pumpWith(disableAnimations: true, child: const SizedBox(height: 2000));
      await tester.pump();
      final baseline = spy.spyPosition.activeListeners.length;

      // Static reduced-motion mode attaches zero ViewportVisibility listeners.
      await pumpWith(
        disableAnimations: true,
        child: const Column(children: [
          SizedBox(height: 1800),
          Reveal(storageKey: 'static-r', child: Text('Static child')),
        ]),
      );
      await tester.pump();
      expect(spy.spyPosition.activeListeners.length, baseline);
      expect(find.descendant(of: find.byType(Reveal), matching: find.byType(FadeTransition)), findsNothing);

      // Pre-populated PageStorage entry also attaches zero ViewportVisibility listeners on mount.
      bucket.writeState(tester.element(find.byType(SingleChildScrollView)), true, identifier: ('reveal', 'restored-r'));
      await pumpWith(
        disableAnimations: false,
        child: const Column(children: [
          SizedBox(height: 1800),
          Reveal(storageKey: 'restored-r', child: Text('Restored child')),
        ]),
      );
      await tester.pump();
      expect(spy.spyPosition.activeListeners.length, baseline);
      expect(find.descendant(of: find.byType(Reveal), matching: find.byType(FadeTransition)), findsNothing);
    });

    testWidgets('LazyArt detaches ScrollPosition listener once loaded; HeroStage keeps continuous tracking',
        (tester) async {
      final spy = _SpyScrollController();
      addTearDown(spy.dispose);

      Future<void> pumpScroll(Widget child) => tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(size: Size(1200, 800)),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Theme(
                  data: ThemeData(platform: TargetPlatform.linux),
                  child: SingleChildScrollView(controller: spy, child: child),
                ),
              ),
            ),
          );

      await pumpScroll(const SizedBox(height: 3000));
      await tester.pump();
      final baseline = spy.spyPosition.activeListeners.length;

      // LazyArt below fold attaches 1 listener, then detaches once loaded.
      await pumpScroll(
        Column(children: [
          const SizedBox(height: 2400),
          SizedBox(
            height: 200,
            child: LazyArt(
              placeholder: const Text('placeholder'),
              builder: (_) => const Text('loaded-art'),
            ),
          ),
          const SizedBox(height: 600),
        ]),
      );
      await tester.pump();
      expect(find.text('placeholder'), findsOneWidget);
      expect(spy.spyPosition.activeListeners.length, baseline + 1);

      spy.jumpTo(1500); // within viewportLead (600)
      await tester.pump();
      expect(find.text('loaded-art'), findsOneWidget);
      expect(spy.spyPosition.activeListeners.length, baseline);

      // HeroStage keeps its ScrollPosition listener and updates visibleInViewport off-screen and back on-screen.
      spy.jumpTo(0);
      await pumpScroll(
        const Column(children: [
          SizedBox(
            height: 400,
            child: HeroStage(
              key: ValueKey('stage-track'),
              image: ArtAssets.heroWide,
              motion: false,
            ),
          ),
          SizedBox(height: 2600),
        ]),
      );
      await tester.pump();
      expect(spy.spyPosition.activeListeners.length, baseline + 1);
      final stageState = tester.state(find.byKey(const ValueKey('stage-track'))) as dynamic;
      expect(stageState.visibleInViewport, isTrue);

      spy.jumpTo(1200);
      await tester.pump();
      expect(stageState.visibleInViewport, isFalse);

      spy.jumpTo(0);
      await tester.pump();
      expect(stageState.visibleInViewport, isTrue);
      expect(spy.spyPosition.activeListeners.length, baseline + 1);
    });

    testWidgets('reducedMotionOf scopes MediaQuery subscriptions and preserves ADR-084 web semantics', (tester) async {
      late bool webAccessible;
      late bool nativeAccessible;
      late bool webDisabled;

      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(accessibleNavigation: true, disableAnimations: false),
        child: Builder(builder: (context) {
          webAccessible = reducedMotionOf(context, isWeb: true);
          nativeAccessible = reducedMotionOf(context, isWeb: false);
          return const SizedBox();
        }),
      ));
      expect(webAccessible, isFalse);
      expect(nativeAccessible, isTrue);

      await tester.pumpWidget(MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Builder(builder: (context) {
          webDisabled = reducedMotionOf(context, isWeb: true);
          return const SizedBox();
        }),
      ));
      expect(webDisabled, isTrue);

      // Unrelated MediaQuery changes (padding / viewInsets) do not rebuild Reveal.
      final mq = ValueNotifier<MediaQueryData>(const MediaQueryData(size: Size(1200, 800)));
      addTearDown(mq.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder<MediaQueryData>(
          valueListenable: mq,
          builder: (_, data, child) => MediaQuery(data: data, child: child!),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Theme(
              data: ThemeData(platform: TargetPlatform.linux),
              child: const SingleChildScrollView(
                child: Reveal(child: Text('Scoped child')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      var revealRebuilds = 0;
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (Element e, bool builtOnce) {
        if (e.widget is Reveal) revealRebuilds++;
        prevHook?.call(e, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      mq.value = const MediaQueryData(
        size: Size(1200, 800),
        padding: EdgeInsets.only(top: 44),
        viewInsets: EdgeInsets.only(bottom: 240),
      );
      await tester.pump();
      expect(revealRebuilds, 0);
    });

    testWidgets('HeroVerse fades via FadeTransition without Opacity and unwraps on completion or disableAnimations',
        (tester) async {
      final seed = _seedWith(const {});
      Widget wrap({required bool disableAnimations}) => ProviderScope(
            overrides: [
              repositoryProvider.overrideWithValue(SeedRepository(seed)),
              featuresReadyProvider.overrideWithValue(true),
              nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
            ],
            child: MediaQuery(
              data: MediaQueryData(size: const Size(1200, 800), disableAnimations: disableAnimations),
              child: MaterialApp(
                locale: const Locale('ar'),
                theme: buildTheme(const Locale('ar')),
                supportedLocales: const [Locale('ar'), Locale('en')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                home: const Scaffold(body: Center(child: HeroVerse())),
              ),
            ),
          );

      // Animated path: FadeTransition present during 240ms fade, zero Opacity, unwrapped after completion.
      await tester.pumpWidget(wrap(disableAnimations: false));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const Key('heroVerse')), findsOneWidget);
      expect(find.descendant(of: find.byType(HeroVerse), matching: find.byType(Opacity)), findsNothing);
      expect(find.descendant(of: find.byType(HeroVerse), matching: find.byType(FadeTransition)), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.descendant(of: find.byType(HeroVerse), matching: find.byType(FadeTransition)), findsNothing);
      expect(find.descendant(of: find.byType(HeroVerse), matching: find.byType(Opacity)), findsNothing);

      // Reduced-motion path: renders verseContent directly without FadeTransition or Opacity.
      await tester.pumpWidget(wrap(disableAnimations: true));
      await tester.pump();
      expect(find.byKey(const Key('heroVerse')), findsOneWidget);
      expect(find.descendant(of: find.byType(HeroVerse), matching: find.byType(FadeTransition)), findsNothing);
      expect(find.descendant(of: find.byType(HeroVerse), matching: find.byType(Opacity)), findsNothing);
    });

    testWidgets('_DeferredHomeSection detaches both ViewportVisibility and _onScroll listeners after activation',
        (tester) async {
      final spy = _SpyScrollController();
      addTearDown(spy.dispose);
      final seed = _seedWith(const {});

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(seed)),
            featuresReadyProvider.overrideWithValue(true),
            nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
          ],
          child: MediaQuery(
            data: const MediaQueryData(size: Size(1200, 800), disableAnimations: true),
            child: MaterialApp(
              locale: const Locale('ar'),
              theme: buildTheme(const Locale('ar')),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: PrimaryScrollController(
                controller: spy,
                child: const Scaffold(body: HomePage()),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll through the whole HomePage so every _DeferredHomeSection activates.
      final maxExtent = spy.spyPosition.maxScrollExtent;
      for (var offset = 300.0; offset <= maxExtent; offset += 400.0) {
        spy.jumpTo(offset.clamp(0.0, maxExtent));
        await tester.pump();
      }
      spy.jumpTo(maxExtent);
      await tester.pumpAndSettle();

      final listenersAfterAllActivated = spy.spyPosition.activeListeners.length;
      // Only HeroStage (if mounted) + Scrollable internals may remain; scrolling again must not leak or grow listeners.
      spy.jumpTo((maxExtent - 200).clamp(0.0, maxExtent));
      await tester.pump();
      spy.jumpTo(maxExtent);
      await tester.pump();
      expect(spy.spyPosition.activeListeners.length, lessThanOrEqualTo(listenersAfterAllActivated));
      // At the bottom of HomePage (HeroStage unmounted by SliverList, Reveal static), zero deferred listeners remain.
      expect(spy.spyPosition.removedCount, greaterThanOrEqualTo(1));
    });

    testWidgets('HeroStage skips toggle geometry walks when off-screen and coalesces same-frame scroll ticks',
        (tester) async {
      MotionEnv.debugIsTestOverride = false;
      addTearDown(() => MotionEnv.debugIsTestOverride = null);
      final spy = _SpyScrollController();
      addTearDown(spy.dispose);

      var geometryChecks = 0;
      HeroStage.debugOnHeroToggleGeometryCheck = () => geometryChecks++;
      addTearDown(() => HeroStage.debugOnHeroToggleGeometryCheck = null);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          theme: buildTheme(const Locale('en')).copyWith(platform: TargetPlatform.linux),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: MediaQuery(
            data: const MediaQueryData(size: Size(1200, 800), disableAnimations: false),
            child: Scaffold(
              body: SingleChildScrollView(
                controller: spy,
                child: const Column(children: [
                  SizedBox(
                    height: 400,
                    child: HeroStage(
                      key: ValueKey('stage-short-circuit'),
                      image: ArtAssets.heroWide,
                      motion: true,
                    ),
                  ),
                  SizedBox(height: 2600),
                ]),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      // Initially on-screen: toggle geometry is checked and heroMotionToggleVisible is true.
      expect(geometryChecks, greaterThanOrEqualTo(1));
      expect(heroMotionToggleVisible.value, isTrue);

      // Coalesce multiple scroll ticks before a frame into 1 check.
      geometryChecks = 0;
      spy.jumpTo(10);
      spy.jumpTo(20);
      spy.jumpTo(30);
      await tester.pump();
      expect(geometryChecks, 1);
      expect(heroMotionToggleVisible.value, isTrue);

      // Unchanged scroll offset skips redundant check.
      geometryChecks = 0;
      spy.jumpTo(30);
      await tester.pump();
      expect(geometryChecks, 0);

      // Scroll HeroStage completely off-screen: heroMotionToggleVisible turns false.
      spy.jumpTo(1200);
      await tester.pump();
      expect(heroMotionToggleVisible.value, isFalse);

      // Subsequent off-screen scroll ticks must perform zero toggle/scrollable geometry walks.
      geometryChecks = 0;
      for (final offset in [1400.0, 1700.0, 2000.0]) {
        spy.jumpTo(offset);
        await tester.pump();
      }
      expect(geometryChecks, 0);
      expect(heroMotionToggleVisible.value, isFalse);

      // Scrolling back to the top restores toggle visibility accurately.
      spy.jumpTo(0);
      await tester.pump();
      expect(geometryChecks, greaterThanOrEqualTo(1));
      expect(heroMotionToggleVisible.value, isTrue);
    });

    testWidgets('Each inactive _DeferredHomeSection registers at most 1 ScrollPosition listener (not 2)',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final spy = _SpyScrollController();
      addTearDown(spy.dispose);
      final seed = _seedWith(const {});

      Future<void> pumpBody(Widget body) => tester.pumpWidget(
            ProviderScope(
              overrides: [
                repositoryProvider.overrideWithValue(SeedRepository(seed)),
                featuresReadyProvider.overrideWithValue(true),
                nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
              ],
              child: MaterialApp(
                locale: const Locale('ar'),
                theme: buildTheme(const Locale('ar')),
                supportedLocales: const [Locale('ar'), Locale('en')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                home: MediaQuery(
                  data: const MediaQueryData(size: Size(1280, 720), disableAnimations: true),
                  child: PrimaryScrollController(
                    controller: spy,
                    child: Scaffold(body: body),
                  ),
                ),
              ),
            ),
          );

      // Measure baseline ScrollPosition listener count for an empty PageBody.
      await pumpBody(const PageBody(children: [SizedBox(height: 1200)]));
      await tester.pump();
      final baseline = spy.spyPosition.activeListeners.length;

      // Mount HomePage on a 1280x720 viewport so below-the-fold
      // _DeferredHomeSection placeholders stay inactive on initial paint:
      // each mounted inactive section registers exactly 1 ScrollPosition listener.
      await pumpBody(const HomePage());
      final mountedHeroStages = find.byType(HeroStage).evaluate().length;
      final extraListeners = spy.spyPosition.activeListeners.length - baseline - mountedHeroStages;
      final deferredCount = find
          .byWidgetPredicate((w) => w.runtimeType.toString() == '_DeferredHomeSection')
          .evaluate()
          .length;
      expect(deferredCount, greaterThanOrEqualTo(1));
      expect(extraListeners, deferredCount);
    });
  });
}

class _SpyScrollController extends ScrollController {
  late _SpyScrollPosition spyPosition;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    spyPosition = _SpyScrollPosition(
      physics: physics,
      context: context,
      initialPixels: initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
    );
    return spyPosition;
  }
}

class _SpyScrollPosition extends ScrollPositionWithSingleContext {
  _SpyScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
  });

  final Set<VoidCallback> activeListeners = <VoidCallback>{};
  int removedCount = 0;

  void resetNotificationCounts() {}

  @override
  void addListener(VoidCallback listener) {
    activeListeners.add(listener);
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    if (activeListeners.remove(listener)) {
      removedCount++;
    }
    super.removeListener(listener);
  }
}
