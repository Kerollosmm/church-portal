import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:church_portal/ui/widgets/responsive_grid.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

Map<String, dynamic> _baseSeed() =>
    jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;

SeedData _homeSeedWithUnevenPatronBios() {
  final raw = _baseSeed();
  raw['saints'] = {
    'moses-black': {
      'nameAr': 'القوي الأنبا موسى الأسود',
      'nameEn': 'St. Moses the Black',
      'feastCopticAr': '24 بؤونة',
      'feastGregorianAr': '1 يوليو',
      'bioAr': 'شفيع التوبة والقوة الروحية.',
      'bioEn': 'Patron of repentance.',
      'image': {'source': 'inline', 'mediaId': 'm-moses'},
      'order': 1,
      'visible': true,
    },
    'maximus-domadius': {
      'nameAr': 'القديسان مكسيموس ودوماديوس',
      'nameEn': 'Sts. Maximus & Domadius',
      'feastCopticAr': '14 و17 طوبة',
      'feastGregorianAr': '22 و25 يناير',
      'bioAr':
          'ولدا الإمبراطور فالنتينيان الروماني اللذان تركا المجد الأرضي وجاءا إلى برية شيهيت ليتتلمذا على يد القديس مكاريوس الكبير ويعيشا حياة النسك والصلاة.',
      'bioEn': 'Sons of Emperor Valentinian who came to Scetis.',
      'image': {'source': 'inline', 'mediaId': 'm-maximus'},
      'order': 2,
      'visible': true,
    },
  };
  return SeedData(raw);
}

SeedData _detailSeed() {
  final raw = _baseSeed();
  raw['activities'] = {
    'youth-fellowship': {
      'category': 'fellowship',
      'titleAr': 'خدمة الشباب والأنشطة الكنسية',
      'titleEn': 'Youth Fellowship & Church Activities',
      'descAr': 'لقاء أسبوعي للشباب يتضمن دراسة الكتاب المقدس وصلوات التسبحة والمناقشات الروحية.',
      'scheduleAr': 'الجمعة 6:00 مساءً',
      'roomAr': 'القاعة الكبرى بالكنيسة',
      'leaderAr': 'أبونا القس يوحنا',
      'contactPhone': '0122 345 6789',
      'detailsAr':
          'تهدف خدمة الشباب إلى بناء حياة روحية متكاملة للشباب القبطي من خلال اللقاء الأسبوعي والأنشطة الكنسية المتنوعة.',
      'contactNoteAr': 'للاستفسار أو التسجيل يرجى الاتصال على +20 2 2456 7890 يومياً من 9:00 صباحاً حتى 8:00 مساءً.',
      'extraFields': [
        {'titleAr': 'الفئة العمرية', 'valueAr': '18 - 30 سنة'},
        {
          'titleAr': 'ملاحظات الحضور',
          'valueAr': 'يفضل الحضور قبل الموعد بربع ساعة للاستعداد الروحي والمشاركة في التسبحة الافتتاحية وتنظيم القاعة.',
        },
        {'titleAr': 'نظام الاشتراك', 'valueAr': 'مجاني بالكامل لجميع أبناء الكنيسة'},
      ],
      'visible': true,
      'order': 1,
    },
  };
  return SeedData(raw);
}

Future<void> _pumpHome(
  WidgetTester tester, {
  required Size size,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, _) => const Scaffold(body: HomePage())),
      GoRoute(path: '/about/saints/:id', builder: (_, _) => const SizedBox.shrink()),
    ],
  );

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_homeSeedWithUnevenPatronBios())),
        nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 10 * 60).toUtc())),
        contentReadyProvider.overrideWith((_) => true),
      ],
      child: MaterialApp.router(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('ar')),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(textDirection: TextDirection.rtl, child: child!),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpDetail(
  WidgetTester tester, {
  required Size size,
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final router = GoRouter(
    initialLocation: '/church-activities/youth-fellowship',
    routes: [
      GoRoute(
        path: '/church-activities/:id',
        builder: (_, state) => Scaffold(
          body: ItemDetailPage(
            kind: DetailKind.activity,
            id: state.pathParameters['id']!,
          ),
        ),
      ),
      GoRoute(path: '/church-activities', builder: (_, _) => const SizedBox.shrink()),
    ],
  );

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_detailSeed())),
        featuresStreamProvider.overrideWithStream((_) => Stream.value(FeatureSettings.defaults)),
        nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 10 * 60).toUtc())),
      ],
      child: MaterialApp.router(
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(const Locale('ar')),
        routerConfig: router,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: Directionality(textDirection: TextDirection.rtl, child: child!),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _verifyHomePatronsEqualRowHeights(WidgetTester tester) async {
  await _pumpHome(tester, size: const Size(1366, 1200));

  final scrollable = find.byType(Scrollable).first;
  final patronsBand = find.byKey(const Key('patronsBand'));
  await tester.scrollUntilVisible(patronsBand, 400, scrollable: scrollable);
  await tester.pumpAndSettle();

  final grid = tester.widget<ResponsiveGrid>(
    find.descendant(of: patronsBand, matching: find.byType(ResponsiveGrid)),
  );
  expect(grid.equalRowHeights, isTrue);

  final moses = find.byKey(const ValueKey('homePatron-moses-black'));
  final maximus = find.byKey(const ValueKey('homePatron-maximus-domadius'));
  expect(moses, findsOneWidget);
  expect(maximus, findsOneWidget);

  final mosesRect = tester.getRect(moses);
  final maximusRect = tester.getRect(maximus);
  expect(mosesRect.top, closeTo(maximusRect.top, 0.5));
  expect(mosesRect.height, closeTo(maximusRect.height, 0.5));
  expect(mosesRect.bottom, closeTo(maximusRect.bottom, 0.5));
  expect(tester.takeException(), isNull);
}

Future<void> _verifyDetailExtraFieldsAndPosterParity(WidgetTester tester) async {
  await _pumpDetail(tester, size: const Size(1366, 1600));

  final gridFinder = find.byType(ResponsiveGrid).first;
  final grid = tester.widget<ResponsiveGrid>(gridFinder);
  expect(grid.equalRowHeights, isTrue);

  final fieldCards = find.descendant(of: gridFinder, matching: find.byType(PosterSurfaceCard));
  expect(fieldCards, findsNWidgets(3));

  // Cards 0 (short) and 1 (tall) share Row 1 and must stretch to identical height.
  final rect0 = tester.getRect(fieldCards.at(0));
  final rect1 = tester.getRect(fieldCards.at(1));
  expect(rect0.top, closeTo(rect1.top, 0.5));
  expect(rect0.height, closeTo(rect1.height, 0.5));
  expect(rect0.bottom, closeTo(rect1.bottom, 0.5));

  for (var i = 0; i < 3; i++) {
    final card = tester.widget<PosterSurfaceCard>(fieldCards.at(i));
    expect(card.variant, PosterSurfaceVariant.parchment);
    expect(card.elevated, isFalse);
    expect(card.radius, kPosterRadius);
  }

  final contactNoteFinder = find.byKey(const Key('detailContactNote'));
  expect(contactNoteFinder, findsOneWidget);
  final contactNote = tester.widget<PosterSurfaceCard>(contactNoteFinder);
  expect(contactNote.variant, PosterSurfaceVariant.parchment);
  expect(contactNote.elevated, isFalse);
  expect(contactNote.radius, kPosterRadius);

  // BiDi isolation preserved on phone number inside detailContactNote.
  final noteText = tester.widget<Text>(
    find.descendant(of: contactNoteFinder, matching: find.byType(Text)),
  );
  expect(noteText.data, contains('\u2066'));
  expect(noteText.data, contains('2456 7890'));

  // Zero expensive rendering layers introduced on ItemDetailPage.
  expect(find.byType(BackdropFilter), findsNothing);
  expect(find.byType(ShaderMask), findsNothing);
  expect(tester.takeException(), isNull);
}

Future<void> _verifyDetailFactsCardTextScaleStacking(WidgetTester tester) async {
  // At 1.0x on 760px and 1366px (where inner card width >= 560), horizontal two-column Row is active.
  for (final width in const [760.0, 1366.0]) {
    await _pumpDetail(tester, size: Size(width, 1200), textScale: 1.0);
    expect(find.byKey(const Key('detailFactsWideRow')), findsOneWidget, reason: '1x at ${width.toInt()}px');
    expect(tester.takeException(), isNull, reason: '1x at ${width.toInt()}px');
  }

  // At 2.0x across mobile, tablet, and desktop widths, _DetailFactsCard stacks facts above actions with zero overflow.
  for (final width in const [390.0, 560.0, 640.0, 760.0, 1366.0]) {
    await _pumpDetail(tester, size: Size(width, 1400), textScale: 2.0);
    expect(tester.takeException(), isNull, reason: '2x at ${width.toInt()}px');
    expect(find.byKey(const Key('detailFactsWideRow')), findsNothing, reason: '2x at ${width.toInt()}px');

    final factsCard = find.byKey(const Key('detailFacts'));
    final actions = find.byKey(const Key('detailActions'));
    final firstFact = find.descendant(of: factsCard, matching: find.textContaining('الجمعة')).first;

    expect(tester.getRect(actions).top, greaterThanOrEqualTo(tester.getRect(firstFact).bottom),
        reason: 'actions should sit below facts at 2x ${width.toInt()}px');
  }
}

void main() {
  testWidgets(
    'Home patrons band enables equalRowHeights and aligns both patron panels at 1366px RTL',
    _verifyHomePatronsEqualRowHeights,
  );

  testWidgets(
    'ItemDetailPage extraFields grid enables equalRowHeights and uses parchment PosterSurfaceCard parity',
    _verifyDetailExtraFieldsAndPosterParity,
  );

  testWidgets(
    '_DetailFactsCard uses horizontal row at 1.0x wide and stacks vertically at 2.0x across 390/560/640/760/1366px',
    _verifyDetailFactsCardTextScaleStacking,
  );
}
