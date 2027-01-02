import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:church_portal/core/document_lang.dart';
import 'package:church_portal/core/l10n.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/about_page.dart';
import 'package:church_portal/ui/pages/custom_page.dart';
import 'package:church_portal/ui/pages/education_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/item_detail_page.dart';
import 'package:church_portal/ui/widgets/accessible_nav.dart' show AccessibleServicesMenu;
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/common.dart';
import 'package:church_portal/ui/widgets/highlight_target.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

class _AlwaysReadyNav extends CustomNavReadyNotifier {
  @override
  bool build() => true;
}

SeedData _loadSeed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

Widget _shellApp({
  required String initialLocation,
  List<CustomPage> customPages = const [],
  Locale locale = const Locale('ar'),
}) {
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      ShellRoute(
        builder: (_, state, child) => AppShell(location: state.uri.path, isWeb: false, child: child),
        routes: [
          GoRoute(path: '/', builder: (_, _) => const Text('Home')),
          GoRoute(path: '/about', builder: (_, _) => const Text('About')),
          GoRoute(path: '/readings', builder: (_, _) => const Text('Readings')),
          GoRoute(path: '/mass-schedule', builder: (_, _) => const Text('Schedule')),
          GoRoute(path: '/church-education', builder: (_, _) => const Text('Education')),
          GoRoute(path: '/church-activities', builder: (_, _) => const Text('Activities')),
          GoRoute(path: '/public-services', builder: (_, _) => const Text('Services')),
          GoRoute(path: '/ask', builder: (_, _) => const Text('Ask')),
          GoRoute(path: '/contact', builder: (_, _) => const Text('Contact')),
          GoRoute(path: '/search', builder: (_, _) => const Text('Search')),
          GoRoute(path: '/page/:slug', builder: (_, s) => Text('Page:${s.pathParameters['slug']}')),
        ],
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
      featuresProvider.overrideWithValue(FeatureSettings.defaults),
      featuresReadyProvider.overrideWithValue(true),
      assistantVisibleProvider.overrideWithValue(true),
      customNavReadyProvider.overrideWith(_AlwaysReadyNav.new),
      if (customPages.isNotEmpty) customPagesProvider.overrideWithValue(AsyncData(customPages)),
      nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 7, 10 * 60))),
    ],
    child: MaterialApp.router(
      routerConfig: router,
      locale: locale,
      theme: buildTheme(locale),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
    ),
  );
}

List<CustomPage> _manyNavPages() => [
      for (var i = 1; i <= 5; i++)
        CustomPage(
          id: 'p$i',
          slug: 'page-$i',
          titleAr: 'صفحة إضافية طويلة رقم $i',
          titleEn: 'Extra Navigation Page $i',
          showInNav: true,
          visible: true,
          order: i,
          blocks: const [PageBlock(type: BlockTypes.paragraph, textAr: 'نص', textEn: 'Text')],
        ),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    CairoTime.ensureInitialized();
    await preloadImageViewerForTest();
    await preloadEventCardMenuForTest();
  });

  group('P18-8c Insight 1: desktop nav overflow & active indicators', () {
    testWidgets('shows scroll controls and overflow drawer button on 1024px desktop when links overflow', (tester) async {
      tester.view.physicalSize = const Size(1024, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_shellApp(initialLocation: '/', customPages: _manyNavPages()));
      await tester.pumpAndSettle();

      final endFinder = find.byKey(const Key('desktopNavScrollEnd'));
      final menuFinder = find.byKey(const Key('desktopNavMenuButton'));
      expect({
        'hasEnd': endFinder.evaluate().isNotEmpty,
        'hasMenu': menuFinder.evaluate().isNotEmpty,
        'endSizeOk': tester.getSize(endFinder).width >= 48 && tester.getSize(endFinder).height >= 48,
        'menuSizeOk': tester.getSize(menuFinder).width >= 48 && tester.getSize(menuFinder).height >= 48,
      }, {
        'hasEnd': true,
        'hasMenu': true,
        'endSizeOk': true,
        'menuSizeOk': true,
      });

      await tester.tap(endFinder);
      await tester.pumpAndSettle();
      final hasStartAfterScroll = find.byKey(const Key('desktopNavScrollStart')).evaluate().isNotEmpty;

      await tester.tap(menuFinder);
      await tester.pumpAndSettle();
      expect(
        {'hasStartAfterScroll': hasStartAfterScroll, 'drawerOpened': find.byType(Drawer).evaluate().isNotEmpty},
        {'hasStartAfterScroll': true, 'drawerOpened': true},
      );
    });

    testWidgets('marks active route inside Services menu and highlights search button on /search', (tester) async {
      tester.view.physicalSize = const Size(1400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_shellApp(initialLocation: '/church-activities'));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(AccessibleServicesMenu));
      await tester.pumpAndSettle();
      final checkVisible = find.byKey(const Key('servicesMenuSelected-activities')).evaluate().isNotEmpty;

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('appBarSearch')));
      await tester.pumpAndSettle();

      final searchSemantics = tester.getSemantics(find.byKey(const Key('appBarSearch')));
      final searchBtn = tester.widget<IconButton>(find.byKey(const Key('appBarSearch')));
      expect({
        'servicesCheck': checkVisible,
        'searchSelectedSemantics': searchSemantics.flagsCollection.isSelected == Tristate.isTrue,
        'searchHasSelectedBg': searchBtn.style?.backgroundColor?.resolve({}) != null,
      }, {
        'servicesCheck': true,
        'searchSelectedSemantics': true,
        'searchHasSelectedBg': true,
      });
    });
  });

  group('P18-8c Insight 2: /priests redirect, About jump chips & HighlightTarget re-scroll', () {
    testWidgets('/priests redirects to /about?highlight=priests preserving query params', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final container = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
        nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60).toUtc())),
      ]);
      addTearDown(container.dispose);
      final router = container.read(routerProvider);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          routerConfig: router,
        ),
      ));
      await tester.pumpAndSettle();

      router.go('/priests?lang=en');
      await tester.pumpAndSettle();
      final uri = router.routerDelegate.currentConfiguration.uri;
      expect(
        {'path': uri.path, 'highlight': uri.queryParameters['highlight'], 'lang': uri.queryParameters['lang']},
        {'path': '/about', 'highlight': 'priests', 'lang': 'en'},
      );
    });

    testWidgets('AboutPage renders >= 48dp section jump chips and jumps smoothly', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60))),
        ],
        child: MaterialApp(
          locale: const Locale('ar'),
          theme: buildTheme(const Locale('ar')),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(body: AboutPage(highlightId: 'priests')),
        ),
      ));
      await tester.pumpAndSettle();

      final priestsJump = find.byKey(const Key('aboutJump-priests'), skipOffstage: false);
      final sz = tester.getSize(priestsJump);
      expect({
        'hasJumpBar': find.byKey(const Key('aboutSectionJumps'), skipOffstage: false).evaluate().isNotEmpty,
        'hasHistoryJump': find.byKey(const Key('aboutJump-history'), skipOffstage: false).evaluate().isNotEmpty,
        'hasPriestsJump': priestsJump.evaluate().isNotEmpty,
        'touchTargetOk': sz.width >= 48 && sz.height >= 48,
      }, {
        'hasJumpBar': true,
        'hasHistoryJump': true,
        'hasPriestsJump': true,
        'touchTargetOk': true,
      });
    });

    testWidgets('HighlightTarget re-scrolls when an upper section expands after initial mount', (tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final topHeight = ValueNotifier<double>(100);
      addTearDown(topHeight.dispose);

      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(const Locale('en')),
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: Column(children: [
              ValueListenableBuilder<double>(
                valueListenable: topHeight,
                builder: (_, h, _) => SizedBox(height: h, width: double.infinity),
              ),
              const SizedBox(height: 500),
              const HighlightTarget(
                highlighted: true,
                child: SizedBox(key: Key('lowerTarget'), height: 80, width: double.infinity, child: Text('Target')),
              ),
              const SizedBox(height: 500),
            ]),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();
      final offsetBefore = scroll.offset;

      topHeight.value = 700;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump();
      final offsetAfter = scroll.offset;
      await tester.pump(const Duration(seconds: 4));

      expect(
        {'scrolledInitially': offsetBefore > 100, 'rescrolledAfterExpand': offsetAfter > offsetBefore + 400},
        {'scrolledInitially': true, 'rescrolledAfterExpand': true},
      );
    });
  });

  group('P18-8c Insight 3: multi-photo gallery swipe in showImageViewer', () {
    testWidgets('showImageViewer supports next/prev buttons, counter pill, and >= 48dp controls', (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final imgs = [
        const MediaImage(source: MediaSource.inline, mediaId: 'g1'),
        const MediaImage(source: MediaSource.inline, mediaId: 'g2'),
        const MediaImage(source: MediaSource.inline, mediaId: 'g3'),
      ];
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          locale: const Locale('en'),
          theme: buildTheme(const Locale('en')),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => showImageViewer(
                  ctx,
                  imgs[1],
                  label: 'Photo 2',
                  gallery: imgs,
                  galleryLabels: const ['Photo 1', 'Photo 2', 'Photo 3'],
                  initialIndex: 1,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final initialCounter = (tester.widget<Text>(find.descendant(
        of: find.byKey(const Key('imageViewerCounter')),
        matching: find.byType(Text),
      ))).data;
      final nextSize = tester.getSize(find.byKey(const Key('imageViewerNext')));
      final prevSize = tester.getSize(find.byKey(const Key('imageViewerPrev')));

      await tester.tap(find.byKey(const Key('imageViewerNext')));
      await tester.pumpAndSettle();
      final afterNextCounter = (tester.widget<Text>(find.descendant(
        of: find.byKey(const Key('imageViewerCounter')),
        matching: find.byType(Text),
      ))).data;

      expect({
        'hasPageView': find.byKey(const Key('imageViewerPageView')).evaluate().isNotEmpty,
        'initialCounter': initialCounter,
        'afterNextCounter': afterNextCounter,
        'touchTargetsOk': nextSize.width >= 48 && nextSize.height >= 48 && prevSize.width >= 48 && prevSize.height >= 48,
      }, {
        'hasPageView': true,
        'initialCounter': '2 / 3',
        'afterNextCounter': '3 / 3',
        'touchTargetsOk': true,
      });
    });

    testWidgets('ItemDetailPage gallery thumbnails open multi-photo viewer at tapped index', (tester) async {
      await tester.binding.setSurfaceSize(const Size(900, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const activity = Activity(
        id: 'ev1',
        category: 'event',
        titleAr: 'نهضة',
        titleEn: 'Revival',
        descAr: 'وصف',
        descEn: 'Desc',
        scheduleAr: 'الجمعة',
        scheduleEn: 'Friday',
        details: ItemDetails(
          gallery: [
            MediaImage(source: MediaSource.inline, mediaId: 'a1'),
            MediaImage(source: MediaSource.inline, mediaId: 'a2'),
          ],
        ),
      );
      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          activitiesProvider.overrideWith((_) => Stream.value([activity])),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: buildTheme(const Locale('en')),
          home: const Scaffold(body: ItemDetailPage(kind: DetailKind.activity, id: 'ev1')),
        ),
      ));
      await tester.pumpAndSettle();

      final secondThumb = find.byKey(const ValueKey('galleryThumb-1'));
      await tester.ensureVisible(secondThumb);
      await tester.tap(secondThumb);
      await tester.pumpAndSettle();

      final counter = tester.widget<Text>(find.descendant(
        of: find.byKey(const Key('imageViewerCounter')),
        matching: find.byType(Text),
      )).data;
      expect(
        {'hasPageView': find.byKey(const Key('imageViewerPageView')).evaluate().isNotEmpty, 'counter': counter},
        {'hasPageView': true, 'counter': '2 / 2'},
      );
    });
  });

  group('P18-8c Insight 4: custom route error state & Home map error recovery', () {
    testWidgets('Home map block renders ErrorState with retry when settingsProvider errors', (tester) async {
      tester.view.physicalSize = const Size(1000, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var fail = true;
      final seed = _loadSeed();
      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(seed)),
          featuresProvider.overrideWithValue(const FeatureSettings(homeOrder: [HomeBlocks.map])),
          nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 1, 12 * 60))),
          settingsProvider.overrideWithStream((_) => fail ? Stream.error(Exception('offline')) : Stream.value(seed.settings)),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: buildTheme(const Locale('en')),
          home: const Scaffold(body: HomePage()),
        ),
      ));
      await tester.pumpAndSettle();

      final hasMapError = find.byKey(const Key('homeMapError')).evaluate().isNotEmpty;
      fail = false;
      await tester.tap(find.descendant(of: find.byKey(const Key('homeMapError')), matching: find.byIcon(Icons.refresh)));
      await tester.pumpAndSettle();

      expect(
        {'hasMapError': hasMapError, 'recovered': find.byKey(const Key('homeMapError')).evaluate().isEmpty},
        {'hasMapError': true, 'recovered': true},
      );
    });

    testWidgets('CustomPageView renders ErrorState with retry when customPagesProvider errors', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          rawPagesProvider.overrideWith((_) => Stream.error(TimeoutException('offline'))),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: buildTheme(const Locale('en')),
          home: const Scaffold(body: CustomPageView(slug: 'donations')),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(ErrorState), findsOneWidget);
    });
  });

  group('P18-8c Insight 5: DocumentHeadSpec og:image:width/height/alt sync', () {
    test('clears og:image dimensions and sets title alt for custom cover images, restores defaults otherwise', () {
      final defaultSpec = routeHeadSpec(path: '/about', indexable: true);
      final customSpec = routeHeadSpec(
        path: '/about/saints/moses-black',
        indexable: true,
        title: 'الأنبا موسى الأسود',
        imageUrl: 'https://maximos-domadios-church.web.app/art/saint-moses-black.webp',
      );
      expect({
        'defaultW': defaultSpec.ogImageWidth,
        'defaultH': defaultSpec.ogImageHeight,
        'defaultAlt': defaultSpec.ogImageAlt,
        'customW': customSpec.ogImageWidth,
        'customH': customSpec.ogImageHeight,
        'customAlt': customSpec.ogImageAlt,
      }, {
        'defaultW': kDefaultOgImageWidth,
        'defaultH': kDefaultOgImageHeight,
        'defaultAlt': kDefaultOgImageAlt,
        'customW': null,
        'customH': null,
        'customAlt': customSpec.title,
      });
    });
  });

  group('P18-8c CodeRabbit review follow-up fixes', () {
    testWidgets('About jump button scrolls to distant Priests section even without highlight', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final longHistory = List.filled(80, 'Long parish history paragraph.').join('\n\n');
      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          settingsProvider.overrideWithStream((_) => Stream.value(
            ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'ع', addressEn: 'A', historyEn: longHistory),
          )),
          milestonesProvider.overrideWith((_) => Stream.value(const <Milestone>[])),
          saintsProvider.overrideWith((_) => Stream.value(const <Saint>[])),
          priestsProvider.overrideWith((_) => Stream.value(const [Priest(id: 'p1', name: 'أبونا بطرس', nameEn: 'Fr. Peter')])),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          theme: buildTheme(const Locale('en')),
          home: const MediaQuery(
            data: MediaQueryData(size: Size(400, 600), disableAnimations: true),
            child: Scaffold(body: AboutPage()),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final scrollBefore = tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;
      await tester.tap(find.byKey(const Key('aboutJump-priests')));
      await tester.pumpAndSettle();
      final scrollAfter = tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;
      final ctx = tester.element(find.byType(AboutPage));
      expect({
        'scrolledDown': scrollAfter > scrollBefore + 100,
        'priestVisible': find.text('Fr. Peter').evaluate().isNotEmpty,
        'l10nKeys': [ctx.tr('aboutJumpHistory'), ctx.tr('aboutJumpMilestones'), ctx.tr('aboutJumpSaints'), ctx.tr('aboutJumpPriests')],
      }, {
        'scrolledDown': true,
        'priestVisible': true,
        'l10nKeys': ['History', 'Milestones', 'Saints', 'Priests'],
      });
    });

    testWidgets('EducationPage weekly meeting without detail opens calendar menu via keyboard Enter', (tester) async {
      const meeting = Meeting(id: 'm1', stage: 'youth', nameAr: 'اجتماع الشباب', nameEn: 'Youth meeting', weekday: 4, start: '19:00');
      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          pushSettingsProvider.overrideWithValue(PushSettings.defaults),
          meetingsProvider.overrideWith((_) => Stream.value(const [meeting])),
          nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 6, 3, 6 * 60))),
        ],
        child: MaterialApp(locale: const Locale('en'), theme: buildTheme(const Locale('en')), home: const Scaffold(body: EducationPage())),
      ));
      await tester.pumpAndSettle();
      final cardFocus = Focus.of(tester.element(find.descendant(of: find.byType(DetailTapArea), matching: find.byType(Material)).first));
      cardFocus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cardMenuAddToCalendar')), findsOneWidget);
    });

    testWidgets('LiturgyCard opens calendar menu via keyboard Space without visible calendar button', (tester) async {
      const liturgy = Liturgy(id: 'l1', nameAr: 'قداس', nameEn: 'Wednesday Liturgy', weekday: 3, start: '07:00', end: '09:00', type: 'mass');
      await tester.pumpWidget(ProviderScope(
        overrides: [
          repositoryProvider.overrideWithValue(SeedRepository(_loadSeed())),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          pushSettingsProvider.overrideWithValue(PushSettings.defaults),
          nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 6, 3, 6 * 60))),
        ],
        child: MaterialApp(locale: const Locale('en'), theme: buildTheme(const Locale('en')), home: const Scaffold(body: LiturgyCard(liturgy: liturgy))),
      ));
      await tester.pumpAndSettle();
      final cardFocus = Focus.of(tester.element(find.text('Wednesday Liturgy')));
      cardFocus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('cardMenuAddToCalendar')), findsOneWidget);
    });
  });
}
