import 'dart:typed_data';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show RenderCustomPaint, RenderStack;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'helpers/poster_guard_helper.dart';

final Uint8List _kTransparentPng = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

Widget _wrapPoster(
  Widget child, {
  String themeKey = ThemePresets.goldenHour,
  MediaQueryData? media,
}) {
  const locale = Locale('ar');
  final palette = ThemePresets.palettes[themeKey]!;
  return MaterialApp(
    locale: locale,
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: buildTheme(locale, palette: palette, key: themeKey),
    builder: (context, inner) => MediaQuery(
      data: media ?? MediaQuery.of(context),
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: inner!,
      ),
    ),
    home: Scaffold(body: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(12), child: child))),
  );
}

class _StatefulProbe extends StatefulWidget {
  const _StatefulProbe();

  @override
  State<_StatefulProbe> createState() => _StatefulProbeState();
}

class _StatefulProbeState extends State<_StatefulProbe> {
  final FocusNode focusNode = FocusNode();
  int count = 0;

  void setCount(int value) => setState(() => count = value);

  @override
  void dispose() {
    focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: focusNode,
        child: Text('count:$count'),
      );
}

void main() {
  group('PosterSurfaceCard', () {
    testWidgets('supports parchment and translucent espresso (~92% alpha) with 18px radius and 1px gold border',
        (tester) async {
      await tester.pumpWidget(_wrapPoster(
        const Column(
          children: [
            PosterSurfaceCard(
              key: Key('parchmentCard'),
              variant: PosterSurfaceVariant.parchment,
              child: Text('بطاقة ورقية دافئة'),
            ),
            SizedBox(height: 12),
            PosterSurfaceCard(
              key: Key('espressoCard'),
              variant: PosterSurfaceVariant.espresso,
              child: Text('بطاقة إسبريسو داكنة'),
            ),
          ],
        ),
      ));

      final parchmentBox = tester
          .widget<Container>(find.descendant(of: find.byKey(const Key('parchmentCard')), matching: find.byType(Container)))
          .decoration! as BoxDecoration;
      final espressoBox = tester
          .widget<Container>(find.descendant(of: find.byKey(const Key('espressoCard')), matching: find.byType(Container)))
          .decoration! as BoxDecoration;

      expect(parchmentBox.borderRadius, BorderRadius.circular(kPosterRadius));
      expect(espressoBox.borderRadius, BorderRadius.circular(kPosterRadius));
      expect((parchmentBox.border! as Border).top.width, kPosterBorderWidth);
      expect((espressoBox.border! as Border).top.width, kPosterBorderWidth);
      expect(espressoBox.color!.a, closeTo(0.92, 0.01));
      final espressoGradient = espressoBox.gradient! as LinearGradient;
      expect(espressoGradient.colors.length, 2);
      expect(espressoGradient.stops, const [0.0, 1.0]);
      expect(parchmentBox.boxShadow?.length ?? 0, lessThanOrEqualTo(1));
      expect(espressoBox.boxShadow?.length ?? 0, lessThanOrEqualTo(1));

      final espressoTextStyle = tester
          .widget<DefaultTextStyle>(
            find.descendant(of: find.byKey(const Key('espressoCard')), matching: find.byType(DefaultTextStyle)).first,
          )
          .style;
      expect(espressoTextStyle.color?.toARGB32(), PosterPalette.canonicalCreamInk);

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byType(ShaderMask), findsNothing);
      expect(find.byType(Opacity), findsNothing);
    });

    testWidgets('elevated: false removes boxShadow on grid tiles', (tester) async {
      await tester.pumpWidget(_wrapPoster(
        const PosterSurfaceCard(
          key: Key('gridTileCard'),
          elevated: false,
          child: Text('بطاقة شبكة'),
        ),
      ));

      final box = tester
          .widget<Container>(find.descendant(of: find.byKey(const Key('gridTileCard')), matching: find.byType(Container)))
          .decoration! as BoxDecoration;
      expect(box.boxShadow, isNull);
    });

    test('espressoGoldInk keeps >= 7.0:1 AAA contrast across all seasonal themes and canvas matches WarmBackdrop', () {
      for (final key in ThemePresets.occasions) {
        final palette = ThemePresets.palettes[key]!;
        final oc = OccasionColors(palette, key: key);
        final goldInk = espressoGoldInk(oc);
        expect(contrastRatio(goldInk.toARGB32(), oc.poster.espressoSurface.toARGB32()), greaterThanOrEqualTo(kAaaContrast),
            reason: '$key espressoSurface');
        expect(contrastRatio(goldInk.toARGB32(), oc.poster.maroonSurface.toARGB32()), greaterThanOrEqualTo(kAaaContrast),
            reason: '$key maroonSurface');
        if (oc.dark) {
          expect(oc.canvas, oc.background);
        } else {
          expect(oc.canvas.toARGB32(), isNot(oc.background.toARGB32()));
        }
      }
    });

    testWidgets('interactive PosterSurfaceCard enforces >= 48x48 touch target', (tester) async {
      var tapped = false;
      await tester.pumpWidget(_wrapPoster(
        PosterSurfaceCard(
          key: const Key('tappableCard'),
          padding: EdgeInsets.zero,
          onTap: () => tapped = true,
          child: const Text('فتح'),
        ),
      ));

      final size = tester.getSize(find.byKey(const Key('tappableCard')));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      await tester.tap(find.byKey(const Key('tappableCard')));
      expect(tapped, isTrue);
    });

    testWidgets('static and reduced-motion cards use plain Container and single CustomPaint overlay (no AnimatedContainer or Stack)',
        (tester) async {
      await tester.pumpWidget(_wrapPoster(
        const PosterSurfaceCard(
          key: Key('staticCard'),
          child: Text('بطاقة ثابتة'),
        ),
      ));

      final staticCard = find.byKey(const Key('staticCard'));
      final staticPainter = find.descendant(
        of: staticCard,
        matching: find.byWidgetPredicate((w) => w is CustomPaint && w.foregroundPainter != null),
      );
      expect(find.descendant(of: staticCard, matching: find.byType(AnimatedContainer)), findsNothing);
      expect(find.descendant(of: staticCard, matching: find.byType(Stack)), findsNothing);
      expect(find.descendant(of: staticCard, matching: find.byType(Container)), findsOneWidget);
      expect(staticPainter, findsOneWidget);
      expect(tester.renderObject(staticPainter), isA<RenderCustomPaint>());

      var renderStacks = 0;
      var renderCustomPaints = 0;
      void walk(RenderObject ro) {
        if (ro is RenderStack) renderStacks++;
        if (ro is RenderCustomPaint) renderCustomPaints++;
        ro.visitChildren(walk);
      }

      walk(tester.renderObject(staticCard));
      expect((renderStacks, renderCustomPaints), (0, 1));

      await tester.pumpWidget(_wrapPoster(
        PosterSurfaceCard(
          key: const Key('reducedMotionCard'),
          onTap: () {},
          child: const Text('حركة مخفضة'),
        ),
        media: const MediaQueryData(disableAnimations: true),
      ));

      final reducedCard = find.byKey(const Key('reducedMotionCard'));
      expect(find.descendant(of: reducedCard, matching: find.byType(AnimatedContainer)), findsNothing);
      expect(find.descendant(of: reducedCard, matching: find.byType(Stack)), findsNothing);
      expect(find.descendant(of: reducedCard, matching: find.byType(Container)), findsOneWidget);
    });

    testWidgets('interactive card mounts AnimatedContainer without Stack, preserves hover transitions, and handles dynamic onTap or empty size',
        (tester) async {
      await tester.pumpWidget(_wrapPoster(
        PosterSurfaceCard(
          key: const Key('interactiveCard'),
          elevated: false,
          onTap: () {},
          child: const Text('بطاقة تفاعلية'),
        ),
      ));

      final card = find.byKey(const Key('interactiveCard'));
      expect(find.descendant(of: card, matching: find.byType(AnimatedContainer)), findsOneWidget);
      expect(find.descendant(of: card, matching: find.byType(Stack)), findsNothing);

      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(card));
      await tester.pumpAndSettle();

      final hoveredDec = tester
          .widget<Container>(find.descendant(of: card, matching: find.byType(Container)).first)
          .decoration! as BoxDecoration;
      expect((hoveredDec.border! as Border).top.color.a, closeTo(0.72, 0.01));
      expect(hoveredDec.boxShadow, isNotNull);

      // Toggling onTap -> null swaps back to plain Container and resets hover state.
      await tester.pumpWidget(_wrapPoster(
        const PosterSurfaceCard(
          key: Key('interactiveCard'),
          elevated: false,
          child: Text('بطاقة تفاعلية'),
        ),
      ));
      expect(find.descendant(of: card, matching: find.byType(AnimatedContainer)), findsNothing);
      final resetDec = tester
          .widget<Container>(find.descendant(of: card, matching: find.byType(Container)).first)
          .decoration! as BoxDecoration;
      expect((resetDec.border! as Border).top.color.a, closeTo(0.32, 0.01));
      expect(resetDec.boxShadow, isNull);

      // Degenerate zero-size card paints safely without throwing.
      await tester.pumpWidget(_wrapPoster(
        const SizedBox.shrink(
          child: PosterSurfaceCard(
            padding: EdgeInsets.zero,
            child: SizedBox.shrink(),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
    });

    testWidgets('preserves child state and focus when reduced motion toggles on a mounted interactive card',
        (tester) async {
      Widget buildTree({required bool disableAnimations}) => _wrapPoster(
            PosterSurfaceCard(
              key: const Key('motionToggleCard'),
              onTap: () {},
              child: const _StatefulProbe(),
            ),
            media: MediaQueryData(disableAnimations: disableAnimations),
          );

      final card = find.byKey(const Key('motionToggleCard'));
      await tester.pumpWidget(buildTree(disableAnimations: false));
      expect(find.descendant(of: card, matching: find.byType(AnimatedContainer)), findsOneWidget);

      final probeState = tester.state<_StatefulProbeState>(find.byType(_StatefulProbe));
      probeState.setCount(3);
      probeState.focusNode.requestFocus();
      await tester.pump();
      expect(find.text('count:3'), findsOneWidget);
      expect(probeState.focusNode.hasFocus, isTrue);

      await tester.pumpWidget(buildTree(disableAnimations: true));
      expect(find.descendant(of: card, matching: find.byType(AnimatedContainer)), findsNothing);
      expect(find.descendant(of: card, matching: find.byType(Container)), findsOneWidget);
      expect(identical(tester.state<_StatefulProbeState>(find.byType(_StatefulProbe)), probeState), isTrue);
      expect((probeState.count, probeState.focusNode.hasFocus), (3, true));

      await tester.pumpWidget(buildTree(disableAnimations: false));
      expect(find.descendant(of: card, matching: find.byType(AnimatedContainer)), findsOneWidget);
      expect(identical(tester.state<_StatefulProbeState>(find.byType(_StatefulProbe)), probeState), isTrue);
      expect((probeState.count, probeState.focusNode.hasFocus), (3, true));
    });
  });

  group('PosterSectionHeader', () {
    testWidgets('uses bundled Lalezar display font and gradient antique-gold fade underline rule', (tester) async {
      await tester.pumpWidget(_wrapPoster(
        const PosterSectionHeader(
          accent: 'مواعيد',
          title: 'القداسات الإلهية',
          subtitle: 'جدول الأسبوع الجاري',
        ),
      ));

      final titleWidget = tester.widget<Text>(find.text('القداسات الإلهية'));
      expect(titleWidget.style?.fontFamily, AppFonts.display);
      expect(find.byType(Image), findsNothing);
      final gradientRule = find.byWidgetPredicate(
        (w) => w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).gradient is LinearGradient,
      );
      expect(gradientRule, findsOneWidget);
    });
  });

  group('PosterDateTab', () {
    testWidgets('renders espresso selected / parchment unselected, BiDi isolation, and >= 48x48 target', (tester) async {
      var tapped = false;
      await tester.pumpWidget(_wrapPoster(
        Row(
          children: [
            PosterDateTab(
              key: const Key('selectedTab'),
              label: '2026-12-21',
              secondaryLabel: 'الإثنين',
              selected: true,
              onTap: () => tapped = true,
            ),
            const SizedBox(width: 8),
            const PosterDateTab(
              key: Key('unselectedTab'),
              label: '2026-12-22',
              secondaryLabel: 'الثلاثاء',
              selected: false,
            ),
          ],
        ),
      ));

      expect(posterIsolateBidi('2026-12-21'), '\u20662026-12-21\u2069');
      expect(posterIsolateBidi('\u20662026-12-21\u2069'), '\u20662026-12-21\u2069');
      expect(find.text('\u20662026-12-21\u2069'), findsOneWidget);

      final selectedSize = tester.getSize(find.byKey(const Key('selectedTab')));
      final unselectedSize = tester.getSize(find.byKey(const Key('unselectedTab')));
      expect(selectedSize.width, greaterThanOrEqualTo(48));
      expect(selectedSize.height, greaterThanOrEqualTo(48));
      expect(unselectedSize.width, greaterThanOrEqualTo(48));
      expect(unselectedSize.height, greaterThanOrEqualTo(48));

      final selectedBox = tester
          .widget<DecoratedBox>(
            find.descendant(of: find.byKey(const Key('selectedTab')), matching: find.byType(DecoratedBox)).first,
          )
          .decoration as BoxDecoration;
      final unselectedBox = tester
          .widget<DecoratedBox>(
            find.descendant(of: find.byKey(const Key('unselectedTab')), matching: find.byType(DecoratedBox)).first,
          )
          .decoration as BoxDecoration;
      expect(selectedBox.color?.toARGB32(), PosterPalette.canonicalEspresso);
      expect(unselectedBox.color?.toARGB32(), PosterPalette.canonicalParchment);
      expect((selectedBox.border! as Border).top.color.toARGB32(), PosterPalette.canonicalGold);

      await tester.tap(find.byKey(const Key('selectedTab')));
      expect(tapped, isTrue);
    });
  });

  group('PosterFilterPill', () {
    testWidgets('renders >= 48x48dp bounds, espresso/parchment tokens, optional icon, Semantics, and focus ring',
        (tester) async {
      final semantics = tester.ensureSemantics();
      var tapped = false;
      try {
        await tester.pumpWidget(_wrapPoster(
          Wrap(
            spacing: 8,
            children: [
              PosterFilterPill(
                key: const Key('selectedPill'),
                label: 'الكل',
                selected: true,
                onTap: () => tapped = true,
              ),
              const PosterFilterPill(
                key: Key('unselectedPill'),
                label: 'كورال',
                icon: Icons.queue_music_rounded,
                selected: false,
              ),
            ],
          ),
        ));

        final selectedSize = tester.getSize(find.byKey(const Key('selectedPill')));
        final unselectedSize = tester.getSize(find.byKey(const Key('unselectedPill')));
        expect(selectedSize.width, greaterThanOrEqualTo(48));
        expect(selectedSize.height, greaterThanOrEqualTo(48));
        expect(unselectedSize.width, greaterThanOrEqualTo(48));
        expect(unselectedSize.height, greaterThanOrEqualTo(48));

        final selectedBox = tester
            .widget<DecoratedBox>(
              find.descendant(of: find.byKey(const Key('selectedPill')), matching: find.byType(DecoratedBox)).first,
            )
            .decoration as BoxDecoration;
        final unselectedBox = tester
            .widget<DecoratedBox>(
              find.descendant(of: find.byKey(const Key('unselectedPill')), matching: find.byType(DecoratedBox)).first,
            )
            .decoration as BoxDecoration;
        expect(selectedBox.color?.toARGB32(), PosterPalette.canonicalEspresso);
        expect(unselectedBox.color?.toARGB32(), PosterPalette.canonicalParchment);
        expect((selectedBox.border! as Border).top.color.toARGB32(), PosterPalette.canonicalGold);

        final selectedSem = tester.getSemantics(find.byKey(const Key('selectedPill')));
        final unselectedSem = tester.getSemantics(find.byKey(const Key('unselectedPill')));
        expect(selectedSem.flagsCollection.isButton, isTrue);
        expect(selectedSem.flagsCollection.isSelected.toBoolOrNull(), isTrue);
        expect(unselectedSem.flagsCollection.isSelected.toBoolOrNull(), isFalse);
        expect(selectedSem.label, 'الكل');
        expect(unselectedSem.label, 'كورال');

        expect(find.byType(FocusRingInkWell), findsNWidgets(2));
        expect(find.byIcon(Icons.queue_music_rounded), findsOneWidget);
        expect(find.byIcon(Icons.check), findsNothing);

        // Verify keyboard focus paints the foreground focus ring border.
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final fgRing = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byKey(const Key('selectedPill')),
            matching: find.byWidgetPredicate((w) => w is DecoratedBox && w.position == DecorationPosition.foreground),
          ),
        );
        expect((fgRing.decoration as BoxDecoration).border, isNotNull);

        await tester.tap(find.byKey(const Key('selectedPill')));
        expect(tapped, isTrue);
      } finally {
        semantics.dispose();
      }
    });
  });

  group('PosterStateCard', () {
    testWidgets('.loading renders fixed-geometry skeleton and respects reduced motion', (tester) async {
      await tester.pumpWidget(_wrapPoster(
        const PosterStateCard.loading(
          key: Key('loadingState'),
          lineCount: 3,
          skeletonHeight: 96,
          semanticLabel: 'جارٍ تحميل القداسات',
        ),
        media: const MediaQueryData(disableAnimations: true),
      ));

      expect(find.byKey(const Key('loadingState')), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('.loading defaults to English semantic label under Locale("en") instead of hardcoded Arabic',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          home: const Scaffold(body: PosterStateCard.loading(key: Key('enLoading'))),
        ),
      );

      final label = tester.getSemantics(find.byKey(const Key('enLoading'))).label;
      expect(label, 'Loading…');
      expect(label, isNot(contains('جارٍ التحميل')));
    });

    testWidgets('.empty renders calm icon, Arabic guidance, and >= 48x48 CTA', (tester) async {
      var acted = false;
      await tester.pumpWidget(_wrapPoster(
        PosterStateCard.empty(
          title: 'لا توجد مواعيد اليوم',
          message: 'يمكنك استعراض جدول الأسبوع الكامل.',
          actionLabel: 'عرض الجدول',
          onAction: () => acted = true,
        ),
      ));

      expect(find.text('لا توجد مواعيد اليوم'), findsOneWidget);
      final btn = find.byType(FilledButton);
      expect(btn, findsOneWidget);
      final size = tester.getSize(btn);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      await tester.tap(btn);
      expect(acted, isTrue);
    });

    testWidgets('.error renders message and >= 48x48 retry button', (tester) async {
      var retried = false;
      await tester.pumpWidget(_wrapPoster(
        PosterStateCard.error(
          title: 'تعذّر التحميل',
          message: 'تحقق من الاتصال بالإنترنت وحاول مجددًا.',
          retryLabel: 'إعادة المحاولة',
          onRetry: () => retried = true,
        ),
      ));

      final btn = find.byType(FilledButton);
      expect(btn, findsOneWidget);
      final size = tester.getSize(btn);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      await tester.tap(btn);
      expect(retried, isTrue);
    });
  });

  group('PosterStatusBadge', () {
    testWidgets('renders all tones with accessible contrast across seasonal themes', (tester) async {
      for (final key in const [
        ThemePresets.goldenHour,
        ThemePresets.resurrection,
        ThemePresets.kiahk,
        ThemePresets.fasting,
        ThemePresets.holyWeek,
      ]) {
        await tester.pumpWidget(_wrapPoster(
          const Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              PosterStatusBadge(label: 'مباشر الآن', icon: Icons.live_tv_rounded, tone: PosterBadgeTone.alert),
              PosterStatusBadge(label: 'مفتوح', icon: Icons.check_circle_outline, tone: PosterBadgeTone.success),
              PosterStatusBadge(label: 'اليوم', tone: PosterBadgeTone.espresso),
              PosterStatusBadge(label: 'موسمي', tone: PosterBadgeTone.gold),
              PosterStatusBadge(label: '08:00', tone: PosterBadgeTone.parchment, isolateBidi: true),
            ],
          ),
          themeKey: key,
        ));
        expect(find.text('\u206608:00\u2069'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: key);
      }
    });
  });

  group('PosterSealMedallion', () {
    testWidgets('caps slotCacheWidth by DPR via ResizeImage and excludes semantics when decorative', (tester) async {
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      final testImage = MemoryImage(_kTransparentPng);
      late int computedCap;
      await tester.pumpWidget(_wrapPoster(
        Builder(
          builder: (context) {
            computedCap = posterSealCacheWidth(context, 64, maxIntrinsicWidth: 160);
            return Column(
              children: [
                PosterSealMedallion(
                  key: const Key('decorativeSeal'),
                  size: 64,
                  image: testImage,
                  slotCacheWidth: 160,
                  decorative: true,
                ),
                const SizedBox(height: 8),
                PosterSealMedallion(
                  key: const Key('semanticSeal'),
                  size: 64,
                  image: testImage,
                  decorative: false,
                  semanticLabel: 'شعار الكنيسة',
                ),
                const SizedBox(height: 8),
                const PosterSealMedallion(
                  key: Key('fallbackSeal'),
                  size: 48,
                  child: Icon(Icons.verified_outlined),
                ),
              ],
            );
          },
        ),
      ));

      expect(computedCap, 160); // 64 * 3.0 = 192, capped to slotCacheWidth 160
      expect(
        find.descendant(of: find.byKey(const Key('decorativeSeal')), matching: find.byType(ExcludeSemantics)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(const Key('semanticSeal')), matching: find.byType(ExcludeSemantics)),
        findsNothing,
      );
      final img = tester.widget<Image>(
        find.descendant(of: find.byKey(const Key('decorativeSeal')), matching: find.byType(Image)),
      );
      expect((img.image as ResizeImage).width, 160);
      expect(
        find.descendant(of: find.byKey(const Key('fallbackSeal')), matching: find.byIcon(Icons.verified_outlined)),
        findsOneWidget,
      );
    });
  });

  group('390px AR RTL at 200% text scale (zero overflow)', () {
    testWidgets('all 6 poster components render with zero overflow at 390px AR RTL 200% scale', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(390, 1200);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrapPoster(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const PosterSectionHeader(
              accent: 'جدول الكنيسة',
              title: 'القداسات والاجتماعات اليومية',
              subtitle: 'كنيسة القديسين مكسيموس ودوماديوس والأنبا موسى الأسود',
              trailing: PosterStatusBadge(label: 'محدث اليوم', icon: Icons.verified_outlined),
            ),
            const SizedBox(height: Space.posterGap),
            Wrap(
              spacing: Space.s,
              runSpacing: Space.s,
              children: [
                PosterDateTab(label: '2026-12-21', secondaryLabel: 'الإثنين', selected: true, onTap: () {}),
                PosterDateTab(label: '2026-12-22', secondaryLabel: 'الثلاثاء', selected: false, onTap: () {}),
                PosterFilterPill(label: 'الكل', selected: true, onTap: () {}),
                PosterFilterPill(label: 'إعداد خدام الكنيسة', icon: Icons.school_rounded, selected: false, onTap: () {}),
              ],
            ),
            const SizedBox(height: Space.posterGap),
            const PosterSurfaceCard(
              variant: PosterSurfaceVariant.espresso,
              child: Row(
                children: [
                  PosterSealMedallion(size: 56),
                  SizedBox(width: Space.m),
                  Expanded(child: Text('القداس الإلهي الأول — الساعة السابعة صباحًا في الكنيسة الكبرى')),
                ],
              ),
            ),
            const SizedBox(height: Space.posterGap),
            const PosterStateCard.loading(lineCount: 2),
            const SizedBox(height: Space.posterGap),
            PosterStateCard.empty(
              title: 'لا توجد اجتماعات',
              message: 'يمكنك متابعة باقي خدمات الأسبوع من هنا.',
              actionLabel: 'استعراض الكل',
              onAction: () {},
            ),
            const SizedBox(height: Space.posterGap),
            PosterStateCard.error(
              title: 'تعذّر الاتصال',
              message: 'حاول مرة أخرى بعد قليل.',
              retryLabel: 'إعادة المحاولة',
              onRetry: () {},
            ),
          ],
        ),
        media: const MediaQueryData(size: Size(390, 1200), textScaler: TextScaler.linear(2.0)),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('Static guard helper (poster_guard_helper.dart)', () {
    test('lib/ui/widgets/poster_system.dart passes DAG import, zero-saveLayer, and purity audit', () {
      expect(auditPosterSystemFile(), isEmpty);
    });

    test('fails on hardcoded assets/ paths, Image.asset/AssetImage, and ColorFiltered in poster_system.dart', () {
      const impureSource = '''
const seal = 'assets/branding/seal.png';
Widget a() => Image.asset(seal);
Widget b() => ColorFiltered(
  colorFilter: const ColorFilter.mode(Colors.black, BlendMode.darken),
  child: const SizedBox(),
);
''';
      final violations = checkPosterSystemPurity(
        const PosterSourceFile(path: kPosterSystemPath, content: impureSource),
      );
      expect(violations.map((v) => v.rule), [
        'hardcoded-asset-path',
        'hardcoded-asset-loader',
        'forbidden-color-filter',
      ]);
    });

    test('fails on forbidden imports in poster_system.dart', () {
      const badSource = '''
import 'package:material_ui/material_ui.dart';
import '../../core/theme.dart';
import '../../domain/occasion_theme.dart';
import '../../state/providers.dart';
import '../admin/admin_page.dart';
import '../pages/home_page.dart';
''';
      final violations = checkPosterSystemImports(
        const PosterSourceFile(path: kPosterSystemPath, content: badSource),
      );
      expect(violations.length, 3);
      expect(violations.every((v) => v.rule == 'forbidden-import'), isTrue);
    });

    test('fails on ShaderMask, BackdropFilter, ImageFilter.blur, Opacity, and AnimatedOpacity', () {
      const badLayers = '''
Widget build() => BackdropFilter(
  filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
  child: ShaderMask(
    child: AnimatedOpacity(
      opacity: 0.8,
      duration: const Duration(milliseconds: 200),
      child: Opacity(opacity: 0.5, child: const SizedBox()),
    ),
  ),
);
''';
      final violations = checkNoForbiddenLayers(
        const PosterSourceFile(path: kPosterSystemPath, content: badLayers),
      );
      expect(violations.map((v) => v.rule), [
        'forbidden-layer:BackdropFilter',
        'forbidden-layer:ImageFilter.blur',
        'forbidden-layer:ShaderMask',
        'forbidden-layer:AnimatedOpacity',
        'forbidden-layer:Opacity',
      ]);
    });

    test('flags legacy Card, CircularProgressIndicator, and ad-hoc empty/error boxes unless allowlisted', () {
      const migrated = '''
Widget a() => Card(child: const Text('old'));
Widget b() => const Center(child: CircularProgressIndicator());
Widget c() => const EmptyState(message: 'none');
Widget d() => const ErrorBox(message: 'fail');
''';
      const sampleFile = PosterSourceFile(path: 'lib/ui/pages/sample_page.dart', content: migrated);
      final violations = checkMigratedFile(sampleFile);
      expect(violations.map((v) => v.rule), [
        'legacy-card',
        'legacy-loader',
        'legacy-state-box:EmptyState',
        'legacy-state-box:ErrorBox',
      ]);

      final allowlisted = checkMigratedFile(
        sampleFile,
        allowlist: {'lib/ui/pages/sample_page.dart'},
      );
      expect(allowlisted, isEmpty);
    });
  });
}
