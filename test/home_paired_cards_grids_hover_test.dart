import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/occasion_theme.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:church_portal/ui/widgets/responsive_grid.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

SeedData _seed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

Widget _wrapPoster(Widget child, {String themeKey = ThemePresets.goldenHour}) {
  const locale = Locale('ar');
  final palette = ThemePresets.palettes[themeKey]!;
  return MaterialApp(
    locale: locale,
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: buildTheme(locale, palette: palette, key: themeKey),
    builder: (context, inner) => Directionality(
      textDirection: TextDirection.rtl,
      child: inner!,
    ),
    home: Scaffold(body: Center(child: SizedBox(width: 420, child: child))),
  );
}

Future<void> _pumpHome(WidgetTester tester, {required Size size}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final seed = _seed();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(seed)),
        nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 1, 10 * 60).toUtc())),
        contentReadyProvider.overrideWith((ref) => true),
      ],
      child: MediaQuery(
        data: MediaQueryData(size: size, devicePixelRatio: 1.0),
        child: MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('ar')),
          home: const Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: HomePage()),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

BoxDecoration _cardDecoration(WidgetTester tester, Key key) {
  final container = tester.widget<Container>(
    find.descendant(of: find.byKey(key), matching: find.byType(Container)).first,
  );
  return container.decoration! as BoxDecoration;
}

void _registerHoverTests() {
  testWidgets('PosterSurfaceCard brightens gold border and shadow on desktop hover only when tappable',
      (tester) async {
    await tester.pumpWidget(_wrapPoster(
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PosterSurfaceCard(
            key: const Key('hoverParchment'),
            variant: PosterSurfaceVariant.parchment,
            elevated: false,
            onTap: () {},
            child: const Text('بطاقة قابلة للنقر'),
          ),
          const SizedBox(height: 12),
          PosterSurfaceCard(
            key: const Key('hoverEspresso'),
            variant: PosterSurfaceVariant.espresso,
            onTap: () {},
            child: const Text('بطاقة إسبريسو'),
          ),
          const SizedBox(height: 12),
          const PosterSurfaceCard(
            key: Key('staticParchment'),
            variant: PosterSurfaceVariant.parchment,
            child: Text('بطاقة ثابتة'),
          ),
        ],
      ),
    ));

    // Non-tappable card has no MouseRegion wrapper.
    expect(
      find.descendant(of: find.byKey(const Key('staticParchment')), matching: find.byType(MouseRegion)),
      findsNothing,
    );

    final beforeParchment = _cardDecoration(tester, const Key('hoverParchment'));
    expect((beforeParchment.border! as Border).top.color.a, closeTo(0.32, 0.01));
    expect(beforeParchment.boxShadow, isNull);

    final beforeEspresso = _cardDecoration(tester, const Key('hoverEspresso'));
    expect((beforeEspresso.border! as Border).top.color.a, closeTo(0.42, 0.01));

    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    addTearDown(gesture.removePointer);

    await gesture.moveTo(tester.getCenter(find.byKey(const Key('hoverParchment'))));
    await tester.pumpAndSettle();

    final hoveredParchment = _cardDecoration(tester, const Key('hoverParchment'));
    expect((hoveredParchment.border! as Border).top.color.a, closeTo(0.72, 0.01));
    expect(hoveredParchment.boxShadow, isNotNull);

    await gesture.moveTo(tester.getCenter(find.byKey(const Key('hoverEspresso'))));
    await tester.pumpAndSettle();

    final hoveredEspresso = _cardDecoration(tester, const Key('hoverEspresso'));
    expect((hoveredEspresso.border! as Border).top.color.a, closeTo(0.80, 0.01));

    // Leaving parchment resets its hover state.
    final afterLeaveParchment = _cardDecoration(tester, const Key('hoverParchment'));
    expect((afterLeaveParchment.border! as Border).top.color.a, closeTo(0.32, 0.01));
  });
}

void _registerHeaderTests() {
  testWidgets('PosterSectionHeader centers trailing below _GoldFadeRule when textAlign is center', (tester) async {
    await tester.pumpWidget(_wrapPoster(
      const PosterSectionHeader(
        title: 'شفعاء كنيستنا',
        textAlign: TextAlign.center,
        trailing: Text('عن الكنيسة', key: Key('centeredTrailing')),
      ),
    ));

    final titleCenter = tester.getCenter(find.text('شفعاء كنيستنا'));
    final ruleFinder = find.byWidgetPredicate(
      (w) => w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).gradient is LinearGradient,
    );
    final ruleRect = tester.getRect(ruleFinder);
    final trailingRect = tester.getRect(find.byKey(const Key('centeredTrailing')));

    expect((titleCenter.dx - ruleRect.center.dx).abs(), lessThanOrEqualTo(1.0));
    expect(trailingRect.top, greaterThan(ruleRect.bottom));
    expect((trailingRect.center.dx - ruleRect.center.dx).abs(), lessThanOrEqualTo(1.0));
  });

  testWidgets('PosterSectionHeader keeps inline Wrap trailing for start-aligned headers', (tester) async {
    await tester.pumpWidget(_wrapPoster(
      const PosterSectionHeader(
        title: 'مواعيد',
        textAlign: TextAlign.start,
        trailing: Text('الكل', key: Key('startTrailing')),
      ),
    ));

    final ruleFinder = find.byWidgetPredicate(
      (w) => w is DecoratedBox && w.decoration is BoxDecoration && (w.decoration as BoxDecoration).gradient is LinearGradient,
    );
    final ruleRect = tester.getRect(ruleFinder);
    final trailingRect = tester.getRect(find.byKey(const Key('startTrailing')));
    expect(trailingRect.bottom, lessThanOrEqualTo(ruleRect.top));
  });
}

void _registerHomePairedAndGridTests() {
  testWidgets('Paired NextMassCard stacks cleanly (no nextMassWideRow) and _QuickContacts matches chrome at 1366px',
      (tester) async {
    await _pumpHome(tester, size: const Size(1366, 1200));

    final scrollable = find.byType(Scrollable).first;
    final pairFinder = find.byKey(const ValueKey('home-nextMass+quickContacts'));
    await tester.scrollUntilVisible(pairFinder, 300, scrollable: scrollable);
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('nextMassWideRow')), findsNothing);

    final quickCard = tester.widget<PosterSurfaceCard>(find.byKey(const Key('homeQuickContactsCard')));
    expect(quickCard.padding, const EdgeInsets.all(Space.l));

    final phonesHeading = tester.widget<Text>(
      find.descendant(of: find.byKey(const Key('homeQuickContactsCard')), matching: find.text('أرقام التليفون')),
    );
    expect(phonesHeading.style?.fontFamily, AppFonts.display);
    expect(phonesHeading.style?.fontSize, 22);
    expect(find.byKey(const Key('quickContactsGoldDivider')), findsOneWidget);
  });

  testWidgets('_QuickContacts uses Space.m padding on narrow (<600px) mobile viewport', (tester) async {
    await _pumpHome(tester, size: const Size(390, 900));

    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.byKey(const Key('homeQuickContactsCard')), 300, scrollable: scrollable);
    await tester.pumpAndSettle();

    final quickCard = tester.widget<PosterSurfaceCard>(find.byKey(const Key('homeQuickContactsCard')));
    expect(quickCard.padding, const EdgeInsets.all(Space.m));
    expect(find.byKey(const Key('quickContactsGoldDivider')), findsOneWidget);
  });

  testWidgets('Home milestones and directory grids use single-pass Wrap, clamped subtitles, and chevron cues',
      (tester) async {
    await _pumpHome(tester, size: const Size(1366, 1200));

    final scrollable = find.byType(Scrollable).first;
    final milestonesFinder = find.byKey(const ValueKey('home-milestones'));
    await tester.scrollUntilVisible(milestonesFinder, 400, scrollable: scrollable);
    await tester.pumpAndSettle();

    final milestoneGrid = tester.widget<ResponsiveGrid>(
      find.descendant(of: milestonesFinder, matching: find.byType(ResponsiveGrid)),
    );
    expect(milestoneGrid.equalRowHeights, isFalse);

    final dirFinder = find.byKey(const ValueKey('home-directory'));
    await tester.scrollUntilVisible(dirFinder, 400, scrollable: scrollable);
    await tester.pumpAndSettle();

    final dirGrid = tester.widget<ResponsiveGrid>(
      find.descendant(of: dirFinder, matching: find.byType(ResponsiveGrid)),
    );
    expect(dirGrid.equalRowHeights, isFalse);

    expect(find.descendant(of: dirFinder, matching: find.text('اعرف المزيد')), findsNothing);
    expect(find.descendant(of: dirFinder, matching: find.byIcon(Icons.chevron_right_rounded)), findsWidgets);

    final dirTileCards = find.descendant(of: dirFinder, matching: find.byType(PosterSurfaceCard));
    expect(dirTileCards, findsAtLeastNWidgets(3));
    final firstRowHeight = tester.getSize(dirTileCards.at(0)).height;
    expect(tester.getSize(dirTileCards.at(1)).height, closeTo(firstRowHeight, 0.5));
    expect(tester.getSize(dirTileCards.at(2)).height, closeTo(firstRowHeight, 0.5));
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  group('PosterSurfaceCard hover cues', _registerHoverTests);
  group('PosterSectionHeader centered trailing placement', _registerHeaderTests);
  group('Home paired utility cards and equal-height discovery grids', _registerHomePairedAndGridTests);
}
