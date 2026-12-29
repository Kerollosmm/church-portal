import 'dart:convert';
import 'dart:typed_data';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/image_style.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/about_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/golden.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _FakeMediaRepo implements MediaRepository {
  @override
  Future<Uint8List?> load(String id) async => _tinyPng;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AboutTestRepo extends SeedRepository {
  final ChurchSettings testSettings;
  final List<Milestone> testMilestones;
  final List<Saint> testSaints;
  final List<Priest> testPriests;

  _AboutTestRepo({
    required this.testSettings,
    required this.testMilestones,
    required this.testSaints,
    required this.testPriests,
  }) : super(SeedData(const {}));

  @override
  Stream<ChurchSettings> settings() => Stream.value(testSettings);

  @override
  Stream<List<Milestone>> milestones() => Stream.value(testMilestones);

  @override
  Stream<List<Saint>> saints() => Stream.value(testSaints);

  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      switch (collection) {
        'saints' => Stream.value(testSaints as List<T>),
        'priests' => Stream.value(testPriests as List<T>),
        _ => super.watchCollection(collection, fromMap, sort: sort),
      };
}

_AboutTestRepo _sampleRepo() => _AboutTestRepo(
      testSettings: const ChurchSettings(
        nameAr: 'كنيسة السيدة العذراء مريم',
        nameEn: 'St. Mary Church',
        addressAr: 'الإسكندرية',
        addressEn: 'Alexandria',
        altars: [
          Altar(nameAr: 'مذبح السيدة العذراء', nameEn: 'St. Mary Altar', kind: 'main'),
          Altar(
            nameAr: 'مذبح القديسين مكسيموس ودوماديوس والقوي الأنبا موسى الأسود البحري',
            nameEn: 'North Altar',
            kind: 'side',
          ),
          Altar(nameAr: 'مذبح مارمينا', nameEn: 'St. Mina Altar', kind: 'side'),
        ],
      ),
      testMilestones: const [
        Milestone(
          id: 'ms-short',
          year: 1990,
          titleAr: 'تأسيس الكنيسة',
          titleEn: 'Founding',
          descAr: 'بداية الخدمة.',
        ),
        Milestone(
          id: 'ms-long',
          year: 2005,
          titleAr: 'تدشين المذابح وتوسعة الكنيسة المباركة',
          titleEn: 'Consecration',
          descAr: 'تم تدشين المذابح وتوسعة صحن الكنيسة وافتتاح قاعات الخدمة والاجتماعات لخدمة كل أبناء المنطقة على مدار الأسبوع.',
        ),
      ],
      testSaints: const [
        Saint(
          id: 'st-no-photo',
          nameAr: 'القديس مارمينا العجايبي',
          nameEn: 'St. Mina',
          feastCopticAr: '15 هاتور',
          feastGregorianAr: '24 نوفمبر',
          bioAr: 'أحد أشهر شهداء الكنيسة القبطية الأرثوذكسية في القرن الثالث الميلادي، نشأ في أسرة مسيحية تقية وترك منصبه العسكري ليكرس حياته للعبادة والشهادة للمسيح.',
          imageStyle: ImageStyles.avatar,
          details: ItemDetails(detailsAr: 'سيرة القديس مارمينا.'),
        ),
        Saint(
          id: 'st-with-photo',
          nameAr: 'القديسة دميانة',
          nameEn: 'St. Demiana',
          feastCopticAr: '13 طوبة',
          feastGregorianAr: '21 يناير',
          bioAr: 'قديسة وشهيدة عفيفة.',
          imageStyle: ImageStyles.avatar,
          image: MediaImage.inline('st-photo'),
          details: ItemDetails(detailsAr: 'سيرة القديسة دميانة.'),
        ),
      ],
      testPriests: const [
        Priest(
          id: 'pr-serving-no-photo',
          name: 'القمص يوحنا',
          rank: 'hegumen',
          ordinationDate: '2014-05-12',
          bioAr: 'كاهن الكنيسة المسؤول عن الرعاية الروحية وخدمة الأسر.',
          details: ItemDetails(detailsAr: 'تفاصيل الخدمة.'),
        ),
        Priest(
          id: 'pr-departed-no-photo',
          name: 'القس متى',
          rank: 'priest',
          status: 'departed',
          ordinationDate: '1998-03-04',
          departedDate: '2021-01-10',
          bioAr: 'خدم الكنيسة بأمانة.',
        ),
      ],
    );

Widget _wrapApp(
  Widget home, {
  ContentRepository? repo,
  double textScale = 1.0,
}) {
  final router = GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, _) => home),
      GoRoute(path: '/about/saints/:id', builder: (_, _) => const SizedBox.shrink()),
      GoRoute(path: '/about/priests/:id', builder: (_, _) => const SizedBox.shrink()),
    ],
  );
  return ProviderScope(
    overrides: [
      if (repo != null) repositoryProvider.overrideWithValue(repo),
      mediaRepositoryProvider.overrideWithValue(_FakeMediaRepo()),
      featuresStreamProvider.overrideWithStream((_) => Stream.value(FeatureSettings.defaults)),
    ],
    child: MaterialApp.router(
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(const Locale('ar')),
      routerConfig: router,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
        child: Directionality(textDirection: TextDirection.rtl, child: child!),
      ),
    ),
  );
}

void _registerFallbackTests() {
  testWidgets('PriestCard missing portrait uses HaloPortrait(64) + HaloCrossFill', (tester) async {
    await tester.pumpWidget(_wrapApp(
      const Scaffold(
        body: SizedBox(
          width: 360,
          child: PriestCard(Priest(id: 'p1', name: 'القمص يوحنا', rank: 'hegumen')),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final halo = tester.widget<HaloPortrait>(find.byType(HaloPortrait));
    expect(halo.size, 64);
    expect(find.byType(HaloCrossFill), findsOneWidget);
    expect(find.byIcon(Icons.person), findsNothing);
    expect(find.byType(CircleAvatar), findsNothing);
  });

  testWidgets('SaintCard missing portrait uses HaloPortrait(68) and aligns title with photo sibling', (tester) async {
    tester.view.physicalSize = const Size(1366, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    MediaCache.instance.clear();
    final saints = _sampleRepo().testSaints;
    await tester.pumpWidget(_wrapApp(
      Scaffold(
        body: SizedBox(
          width: 1000,
          child: ResponsiveGrid(
            maxColumns: 2,
            minItemWidth: 340,
            equalRowHeights: true,
            children: [
              SaintCard(saints[0], key: const ValueKey('no-photo')),
              SaintCard(saints[1], key: const ValueKey('with-photo')),
            ],
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final noPhotoCard = find.byKey(const ValueKey('no-photo'));
    final withPhotoCard = find.byKey(const ValueKey('with-photo'));
    final fallbackHalo = tester.widget<HaloPortrait>(
      find.descendant(of: noPhotoCard, matching: find.byType(HaloPortrait)),
    );
    expect(fallbackHalo.size, 68);
    expect(find.descendant(of: noPhotoCard, matching: find.byType(HaloCrossFill)), findsOneWidget);

    final noPhotoCardRect = tester.getRect(noPhotoCard);
    final withPhotoCardRect = tester.getRect(withPhotoCard);
    final noPhotoTitleRect = tester.getRect(find.text('القديس مارمينا العجايبي'));
    final withPhotoTitleRect = tester.getRect(find.text('القديسة دميانة'));
    final noPhotoOffsetFromRight = noPhotoCardRect.right - noPhotoTitleRect.right;
    final withPhotoOffsetFromRight = withPhotoCardRect.right - withPhotoTitleRect.right;
    expect(noPhotoOffsetFromRight, closeTo(withPhotoOffsetFromRight, 1.0));
  });

  testWidgets('_PriestHeaderCard missing portrait uses HaloPortrait(120) + HaloCrossFill with fallback key',
      (tester) async {
    tester.view.physicalSize = const Size(1366, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_wrapApp(
      const ItemDetailPage(kind: DetailKind.priest, id: 'pr-serving-no-photo'),
      repo: _sampleRepo(),
    ));
    await tester.pumpAndSettle();

    final heroCard = find.byKey(const Key('priestHeroCard'));
    expect(heroCard, findsOneWidget);
    final fallback = find.byKey(const Key('priestPortraitFallback'));
    expect(fallback, findsOneWidget);
    final halo = tester.widget<HaloPortrait>(
      find.descendant(of: fallback, matching: find.byType(HaloPortrait)),
    );
    expect(halo.size, 120);
    expect(find.descendant(of: fallback, matching: find.byType(HaloCrossFill)), findsOneWidget);
    expect(find.descendant(of: heroCard, matching: find.byIcon(Icons.person_rounded)), findsNothing);
    expect(find.descendant(of: heroCard, matching: find.byType(CircleAvatar)), findsNothing);
  });
}

void _registerGridLayoutTests() {
  testWidgets('AboutPage at 1366px enables equalRowHeights on all five grids and aligns card rows', (tester) async {
    tester.view.physicalSize = const Size(1366, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    MediaCache.instance.clear();
    await tester.pumpWidget(_wrapApp(const AboutPage(highlightId: 'priests'), repo: _sampleRepo()));
    await tester.pumpAndSettle();

    final grids = tester.widgetList<ResponsiveGrid>(find.byType(ResponsiveGrid)).toList();
    expect(grids, hasLength(5));
    expect(grids.every((g) => g.equalRowHeights), isTrue);
    expect(find.byIcon(Icons.person), findsNothing);

    final altarCards = find.descendant(
      of: find.byType(ResponsiveGrid).first,
      matching: find.byType(PosterSurfaceCard),
    );
    expect(altarCards, findsNWidgets(3));
    final altarHeights = [for (var i = 0; i < 3; i++) tester.getSize(altarCards.at(i)).height];
    expect(altarHeights[0], closeTo(altarHeights[1], 0.5));
    expect(altarHeights[1], closeTo(altarHeights[2], 0.5));

    final msShort = tester.getSize(find.byKey(const ValueKey('aboutCard-ms-short'))).height;
    final msLong = tester.getSize(find.byKey(const ValueKey('aboutCard-ms-long'))).height;
    expect(msShort, closeTo(msLong, 0.5));

    final stA = find.byKey(const ValueKey('aboutCard-st-no-photo'));
    final stB = find.byKey(const ValueKey('aboutCard-st-with-photo'));
    expect(tester.getSize(stA).height, closeTo(tester.getSize(stB).height, 0.5));

    final linkABottom = tester.getRect(find.descendant(of: stA, matching: find.byType(DetailsLink))).bottom;
    final linkBBottom = tester.getRect(find.descendant(of: stB, matching: find.byType(DetailsLink))).bottom;
    expect(linkABottom, closeTo(linkBBottom, 0.5));
  });

  for (final scale in const [1.0, 2.0]) {
    testWidgets('AboutPage at 390px Arabic RTL stacks in single column with zero overflow at ${(scale * 100).round()}% scale',
        (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      MediaCache.instance.clear();
      await tester.pumpWidget(
        _wrapApp(const AboutPage(highlightId: 'priests'), repo: _sampleRepo(), textScale: scale),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final stARect = tester.getRect(find.byKey(const ValueKey('aboutCard-st-no-photo')));
      final stBRect = tester.getRect(find.byKey(const ValueKey('aboutCard-st-with-photo')));
      expect(stBRect.top, greaterThanOrEqualTo(stARect.bottom));

      final msARect = tester.getRect(find.byKey(const ValueKey('aboutCard-ms-short')));
      final msBRect = tester.getRect(find.byKey(const ValueKey('aboutCard-ms-long')));
      expect(msBRect.top, greaterThanOrEqualTo(msARect.bottom));
    });
  }
}

void main() {
  group('HaloPortrait + HaloCrossFill fallbacks', _registerFallbackTests);
  group('AboutPage equal-height grids and RTL responsiveness', _registerGridLayoutTests);
}
