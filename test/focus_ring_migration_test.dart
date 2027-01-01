import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:church_portal/ui/widgets/map_embed.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:church_portal/ui/widgets/safe_markdown.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

late SeedData _seed;

Finder _foregroundRing(Finder root) => find.descendant(
      of: root,
      matching: find.byWidgetPredicate(
        (w) => w is DecoratedBox && w.position == DecorationPosition.foreground,
      ),
    );

BoxDecoration _ringDecoration(WidgetTester tester, Finder root) {
  final ring = _foregroundRing(root);
  expect(ring, findsOneWidget);
  return tester.widget<DecoratedBox>(ring).decoration as BoxDecoration;
}

Future<void> _focusControl(WidgetTester tester, Finder target) async {
  Focus.of(tester.element(_foregroundRing(target))).requestFocus();
  await tester.pump();
  await tester.pump();
}

void _expectRingPainted(BoxDecoration dec, Color color, {BoxShape shape = BoxShape.rectangle}) {
  final border = dec.border as Border?;
  expect(
    (border?.top.width, border?.top.color, dec.shape),
    (2.5, color, shape),
  );
}

Widget _wrapRtl(Widget body, {List<dynamic> overrides = const []}) => ProviderScope(
      overrides: overrides.cast(),
      child: MaterialApp(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('ar')),
        home: Scaffold(body: body),
      ),
    );

Future<void> _pumpShell(
  WidgetTester tester, {
  Size size = const Size(1366, 900),
  double textScale = 1.0,
  TodaySettings today = const TodaySettings(),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final router = GoRouter(
    initialLocation: '/about',
    routes: [
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.uri.path, isWeb: true, child: child),
        routes: [
          GoRoute(path: '/', builder: (_, _) => const Center(child: Text('Home'))),
          GoRoute(path: '/about', builder: (_, _) => const Center(child: Text('About'))),
          GoRoute(path: '/readings', builder: (_, _) => const Center(child: Text('Readings'))),
        ],
      ),
    ],
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_seed)),
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
        featuresReadyProvider.overrideWithValue(true),
        todaySettingsProvider.overrideWithValue(today),
        nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 8, 9 * 60))),
      ],
      child: MaterialApp.router(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('ar')),
        routerConfig: router,
        builder: (ctx, child) => MediaQuery(
          data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _testGlobalChrome() {
  group('Global chrome FocusRingInkWell migration', () {
    testWidgets('AppShell appBarHomeLink paints 2.5px primary ring only when focused', (tester) async {
      await _pumpShell(tester);
      final target = find.byKey(const Key('appBarHomeLink'));
      final expectedColor = tester.element(target).pal.primary;

      expect(_ringDecoration(tester, target).border, isNull);
      await _focusControl(tester, target);
      _expectRingPainted(_ringDecoration(tester, target), expectedColor);
      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('TopUtilityBar copticDateLink and topBarLiveBadge paint antique-gold ring on focus', (tester) async {
      const live = TodaySettings(liveEnabled: true, liveUrl: 'https://example.com/live', liveLabelAr: 'مباشر');
      await _pumpShell(tester, today: live);

      final dateLink = find.byKey(const Key('copticDateLink'));
      final liveBadge = find.byKey(const Key('topBarLiveBadge'));
      final gold = tester.element(dateLink).pal.onBarAccent;

      expect(_ringDecoration(tester, dateLink).border, isNull);
      await _focusControl(tester, dateLink);
      _expectRingPainted(_ringDecoration(tester, dateLink), gold);

      await _focusControl(tester, liveBadge);
      _expectRingPainted(_ringDecoration(tester, liveBadge), gold);
    });

    testWidgets('FocusRingInkWell with canRequestFocus false stays unringed', (tester) async {
      await tester.pumpWidget(_wrapRtl(
        FocusRingInkWell(
          inkWellKey: const Key('inertRing'),
          canRequestFocus: false,
          onTap: () {},
          child: const SizedBox(width: 100, height: 48, child: Text('عنصر غير قابل للتركيز')),
        ),
      ));
      final target = find.byKey(const Key('inertRing'));
      final ring = tester.widget<FocusRingInkWell>(find.byType(FocusRingInkWell));
      expect(ring.canRequestFocus, isFalse);
      expect(_ringDecoration(tester, target).border, isNull);
    });

    testWidgets('Global chrome renders without overflow at 390px and 200% text scale in AR RTL', (tester) async {
      const live = TodaySettings(liveEnabled: true, liveUrl: 'https://example.com/live', liveLabelAr: 'مباشر');
      await _pumpShell(tester, size: const Size(390, 844), textScale: 2.0, today: live);
      await _focusControl(tester, find.byKey(const Key('appBarHomeLink')));
      expect(tester.takeException(), isNull);
    });
  });
}

void _testDetailTapArea() {
  group('DetailTapArea FocusRingInkWell migration', () {
    testWidgets('tappable DetailTapArea paints 2.5px kPosterRadius ring on focus', (tester) async {
      await tester.pumpWidget(_wrapRtl(
        const DetailTapArea(
          path: '/item/saint/maximus-domadius',
          child: SizedBox(width: 240, height: 80, child: Text('بطاقة قديس')),
        ),
      ));

      final area = find.byType(DetailTapArea);
      final inkWell = find.descendant(of: area, matching: find.byType(InkWell));
      final primary = tester.element(area).pal.primary;

      expect(_ringDecoration(tester, area).border, isNull);
      await _focusControl(tester, inkWell);
      final dec = _ringDecoration(tester, area);
      _expectRingPainted(dec, primary);
      expect(dec.borderRadius, const BorderRadius.all(Radius.circular(kPosterRadius)));
    });

    testWidgets('inert DetailTapArea with null path and null onLongPress renders no FocusRingInkWell', (tester) async {
      await tester.pumpWidget(_wrapRtl(
        const DetailTapArea(
          path: null,
          child: Text('بطاقة ثابتة'),
        ),
      ));
      expect(find.byType(FocusRingInkWell), findsNothing);
      expect(find.byType(InkWell), findsNothing);
    });

    testWidgets('DetailTapArea with null path and non-null onLongPress keeps FocusRingInkWell non-focusable',
        (tester) async {
      await tester.pumpWidget(_wrapRtl(
        DetailTapArea(
          path: null,
          onLongPress: () {},
          child: const Text('بطاقة بقائمة'),
        ),
      ));
      final ring = tester.widget<FocusRingInkWell>(find.byType(FocusRingInkWell));
      expect(ring.canRequestFocus, isFalse);
      expect(_ringDecoration(tester, find.byType(DetailTapArea)).border, isNull);
    });
  });
}

void _testItemDetailAndMarkdown() {
  group('Shared content and link FocusRingInkWell migration', () {
    testWidgets('_RelatedLink on ItemDetailPage paints 2.5px ring on focus', (tester) async {
      tester.view.physicalSize = const Size(800, 2800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final firstSaint = _seed.saints.first;
      await tester.pumpWidget(_wrapRtl(
        ItemDetailPage(kind: DetailKind.saint, id: firstSaint.id),
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(_seed)),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          featuresReadyProvider.overrideWithValue(true),
          nowProvider.overrideWith((ref) => Stream.value(CairoTime.at(2026, 11, 8, 9 * 60))),
        ],
      ));
      await tester.pumpAndSettle();

      final related = find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('relatedLink-'),
      );
      expect(related, findsWidgets);
      final target = related.first;
      final primary = tester.element(target).pal.primary;

      expect(_ringDecoration(tester, target).border, isNull);
      await _focusControl(tester, target);
      _expectRingPainted(_ringDecoration(tester, target), primary);
    });

    testWidgets('SafeMarkdown link pill paints 2.5px pill ring on focus', (tester) async {
      await tester.pumpWidget(_wrapRtl(
        const Padding(
          padding: EdgeInsets.all(16),
          child: SafeMarkdown(
            'راجع [مواعيد القداسات](/mass-schedule) لمزيد من التفاصيل.',
            style: TextStyle(fontSize: 15),
          ),
        ),
      ));

      final pill = find.byKey(const Key('safeMarkdownLink_0'));
      final primary = tester.element(pill).pal.primary;

      expect(_ringDecoration(tester, pill).border, isNull);
      await _focusControl(tester, pill);
      final dec = _ringDecoration(tester, pill);
      _expectRingPainted(dec, primary);
      expect(dec.borderRadius, BorderRadius.circular(999));
    });
  });
}

void _testMediaAndMap() {
  group('Shared media and map FocusRingInkWell migration', () {
    testWidgets('EnlargeableImage paints 2.5px rounded-rect and circular focus rings', (tester) async {
      const img = MediaImage.url('https://example.com/photo.jpg');
      await tester.pumpWidget(_wrapRtl(
        Column(
          children: [
            EnlargeableImage(
              image: img,
              label: 'صورة مربعة',
              enlargeOnTap: true,
              radius: 14,
              onTap: () {},
              builder: (_, _) => const SizedBox(width: 80, height: 80),
            ),
            EnlargeableImage(
              image: img,
              label: 'صورة دائرية',
              enlargeOnTap: true,
              circle: true,
              onTap: () {},
              builder: (_, _) => const SizedBox(width: 80, height: 80),
            ),
          ],
        ),
      ));

      final taps = find.byKey(const Key('itemImageTap'));
      final primary = tester.element(taps.first).pal.primary;

      await _focusControl(tester, taps.first);
      _expectRingPainted(_ringDecoration(tester, taps.first), primary);

      await _focusControl(tester, taps.last);
      _expectRingPainted(_ringDecoration(tester, taps.last), primary, shape: BoxShape.circle);
    });

    testWidgets('ChurchMap._fallback paints 2.5px top-rounded ring on focus', (tester) async {
      await tester.pumpWidget(_wrapRtl(
        SingleChildScrollView(
          child: ChurchMap(
            settings: _seed.settings,
            mapView: (_, _, fallback) => fallback,
          ),
        ),
        overrides: [
          connectivityProvider.overrideWith((_) => Stream.value(false)),
        ],
      ));
      await tester.pumpAndSettle();

      final fallback = find.byKey(const Key('mapEmbedFallback'));
      final primary = tester.element(fallback).pal.primary;

      expect(_ringDecoration(tester, fallback).border, isNull);
      await _focusControl(tester, fallback);
      final dec = _ringDecoration(tester, fallback);
      _expectRingPainted(dec, primary);
      expect(dec.borderRadius, const BorderRadius.vertical(top: Radius.circular(kPosterRadius)));
    });
  });
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
    _seed = SeedData(raw);
  });

  _testGlobalChrome();
  _testDetailTapArea();
  _testItemDetailAndMarkdown();
  _testMediaAndMap();
}
