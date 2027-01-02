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
import 'package:church_portal/ui/widgets/milestone_card.dart';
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
  testWidgets('PriestCard without image preserves CircleAvatar + Icons.person placeholder', (tester) async {
    await tester.pumpWidget(_wrapApp(
      const Scaffold(
        body: SizedBox(
          width: 360,
          child: PriestCard(Priest(id: 'p1', name: 'القمص يوحنا', rank: 'hegumen')),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byType(CircleAvatar), findsOneWidget);
    expect(find.byIcon(Icons.person), findsOneWidget);
    expect(find.byType(HaloPortrait), findsNothing);
    expect(find.byType(HaloCrossFill), findsNothing);
  });

  testWidgets('SaintCard without image keeps text-only look with no placeholder', (tester) async {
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
    expect(find.descendant(of: noPhotoCard, matching: find.byType(HaloPortrait)), findsNothing);
    expect(find.descendant(of: noPhotoCard, matching: find.byType(HaloCrossFill)), findsNothing);
    expect(find.descendant(of: noPhotoCard, matching: find.byType(CircleAvatar)), findsNothing);
    expect(find.descendant(of: withPhotoCard, matching: find.byType(HaloPortrait)), findsOneWidget);
  });

  testWidgets('_PriestHeaderCard without image preserves CircleAvatar + Icons.person_rounded placeholder',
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
    final avatar = tester.widget<CircleAvatar>(
      find.descendant(of: fallback, matching: find.byType(CircleAvatar)),
    );
    expect(avatar.radius, 60);
    expect(find.descendant(of: fallback, matching: find.byIcon(Icons.person_rounded)), findsOneWidget);
    expect(find.descendant(of: heroCard, matching: find.byType(HaloPortrait)), findsNothing);
    expect(find.descendant(of: heroCard, matching: find.byType(HaloCrossFill)), findsNothing);
  });
}

_AboutTestRepo _manyItemsRepo() => _AboutTestRepo(
      testSettings: _sampleRepo().testSettings,
      testMilestones: _sampleRepo().testMilestones,
      testSaints: [
        for (var i = 0; i < 12; i++)
          Saint(
            id: 'st-$i',
            nameAr: 'القديس $i',
            nameEn: 'Saint $i',
            feastCopticAr: '15 هاتور',
            bioAr: 'سيرة مختصرة للقديس رقم $i في تاريخ الكنيسة القبطية.',
          ),
      ],
      testPriests: [
        for (var i = 0; i < 12; i++)
          Priest(
            id: 'pr-s-$i',
            name: 'القس خادم $i',
            nameEn: 'Fr. Serving $i',
            ordinationDate: '2015-01-01',
            bioAr: 'سُيم كاهناً عام 2015. يخدم الكنيسة بأمانة.',
          ),
        for (var i = 0; i < 6; i++)
          Priest(
            id: 'pr-d-$i',
            name: 'القمص متنيح $i',
            nameEn: 'Fr. Departed $i',
            status: 'departed',
            ordinationDate: '1990-01-01',
            departedDate: '2020-01-01',
          ),
      ],
    );

void _registerGridLayoutTests() {
  testWidgets('AboutPage at 1366px uses five single-pass SliverResponsiveGrid sections without IntrinsicHeight',
      (tester) async {
    tester.view.physicalSize = const Size(1366, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    MediaCache.instance.clear();
    await tester.pumpWidget(_wrapApp(const AboutPage(highlightId: 'priests'), repo: _sampleRepo()));
    await tester.pumpAndSettle();

    final grids = tester.widgetList<SliverResponsiveGrid>(find.byType(SliverResponsiveGrid)).toList();
    final altarCards = find.descendant(
      of: find.byType(SliverResponsiveGrid).first,
      matching: find.byType(PosterSurfaceCard),
    );
    final altarHeights = [for (var i = 0; i < 3; i++) tester.getSize(altarCards.at(i)).height];

    expect({
      'sliverGridCount': grids.length,
      'allSinglePass': grids.every((g) => !g.equalRowHeights),
      'responsiveGridCount': find.byType(ResponsiveGrid).evaluate().length,
      'intrinsicHeightCount': find.byType(IntrinsicHeight).evaluate().length,
      'personPlaceholderCount': find.byIcon(Icons.person).evaluate().length,
      'altarCardCount': altarCards.evaluate().length,
      'altarMinHeightMet': altarHeights.every((h) => h >= 76),
      'milestoneCount': find.byType(MilestoneCard).evaluate().length,
      'saintDetailsLinks': find.descendant(of: find.byType(SaintCard), matching: find.byType(DetailsLink)).evaluate().length,
    }, {
      'sliverGridCount': 5,
      'allSinglePass': true,
      'responsiveGridCount': 0,
      'intrinsicHeightCount': 0,
      'personPlaceholderCount': 2,
      'altarCardCount': 3,
      'altarMinHeightMet': true,
      'milestoneCount': 2,
      'saintDetailsLinks': 2,
    });
  });

  testWidgets('AboutPage virtualizes off-screen SaintCard and PriestCard rows until scrolled into view', (tester) async {
    tester.view.physicalSize = const Size(1000, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    MediaCache.instance.clear();
    await tester.pumpWidget(_wrapApp(const AboutPage(), repo: _manyItemsRepo()));
    await tester.pumpAndSettle();

    final saintsBefore = find.byType(SaintCard).evaluate().length;
    final priestsBefore = find.byType(PriestCard).evaluate().length;

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('aboutCard-pr-d-5')),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    final priestsAfter = find.byType(PriestCard).evaluate().length;
    expect({
      'intrinsicHeightCount': find.byType(IntrinsicHeight).evaluate().length,
      'saintsDeferred': saintsBefore < 12,
      'priestsDeferredInitially': priestsBefore == 0,
      'priestsBuiltAfterScroll': priestsAfter > 0,
      'tailDepartedVisible': find.byKey(const ValueKey('aboutCard-pr-d-5')).evaluate().isNotEmpty,
    }, {
      'intrinsicHeightCount': 0,
      'saintsDeferred': true,
      'priestsDeferredInitially': true,
      'priestsBuiltAfterScroll': true,
      'tailDepartedVisible': true,
    });
  });

  testWidgets('AboutPage attaches priests highlight target to Departed Priests header when Serving Priests is empty',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final departedOnlyRepo = _AboutTestRepo(
      testSettings: _sampleRepo().testSettings,
      testMilestones: const [],
      testSaints: const [],
      testPriests: const [
        Priest(id: 'pr-dep-only', name: 'القمص متى', status: 'departed', departedDate: '2020-05-01'),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(departedOnlyRepo),
          mediaRepositoryProvider.overrideWithValue(_FakeMediaRepo()),
          featuresStreamProvider.overrideWithStream(
            (_) => Stream.value(FeatureSettings.defaults.copyWith(sections: {...FeatureSettings.defaults.sections, Sections.priests: false})),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('ar')),
          home: const Scaffold(body: AboutPage(highlightId: 'priests')),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect({
      'highlightedTargetCount': find.byKey(const Key('highlighted-target')).evaluate().length,
      'departedCardVisible': find.byKey(const ValueKey('aboutCard-pr-dep-only')).evaluate().isNotEmpty,
      'intrinsicHeightCount': find.byType(IntrinsicHeight).evaluate().length,
    }, {
      'highlightedTargetCount': 1,
      'departedCardVisible': true,
      'intrinsicHeightCount': 0,
    });
  });

  testWidgets('AboutPage scrolls to and highlights priest ErrorState when highlightId is priests', _testPriestsErrorHighlight);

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
      final stARect = tester.getRect(find.byKey(const ValueKey('aboutCard-st-no-photo'), skipOffstage: false));
      final stBRect = tester.getRect(find.byKey(const ValueKey('aboutCard-st-with-photo'), skipOffstage: false));
      expect(stBRect.top, greaterThanOrEqualTo(stARect.bottom));

      final msARect = tester.getRect(find.byKey(const ValueKey('aboutCard-ms-short'), skipOffstage: false));
      final msBRect = tester.getRect(find.byKey(const ValueKey('aboutCard-ms-long'), skipOffstage: false));
      expect(msBRect.top, greaterThanOrEqualTo(msARect.bottom));
    });
  }
}

void main() {
  group('Preserved image-free placeholders', _registerFallbackTests);
  group('AboutPage equal-height grids and RTL responsiveness', _registerGridLayoutTests);
}

class _AboutErrorPriestsRepo extends _AboutTestRepo {
  _AboutErrorPriestsRepo({
    required super.testSettings,
    required super.testMilestones,
    required super.testSaints,
  }) : super(testPriests: const []);

  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      collection == 'priests'
          ? Stream<List<T>>.error(Exception('priests load failed'))
          : super.watchCollection(collection, fromMap, sort: sort);
}

Future<void> _testPriestsErrorHighlight(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final many = _manyItemsRepo();
  final errorRepo = _AboutErrorPriestsRepo(
    testSettings: many.testSettings,
    testMilestones: many.testMilestones,
    testSaints: many.testSaints,
  );
  MediaCache.instance.clear();
  await tester.pumpWidget(_wrapApp(const AboutPage(highlightId: 'priests'), repo: errorRepo));
  await tester.pumpAndSettle();

  final target = find.byKey(const Key('highlighted-target'));
  expect(target, findsOneWidget);
  expect(find.descendant(of: target, matching: find.byType(ErrorState)), findsOneWidget);
  final rect = tester.getRect(target);
  expect(rect.top < 600 && rect.bottom > 0, isTrue, reason: 'Expected priests ErrorState scrolled into view, got $rect');
}
