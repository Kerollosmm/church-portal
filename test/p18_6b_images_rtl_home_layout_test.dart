import 'dart:async';
import 'dart:typed_data';

import 'package:church_portal/core/l10n.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/banner_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/page_preview.dart';
import 'package:church_portal/ui/pages/category_page.dart';
import 'package:church_portal/ui/pages/custom_page.dart';
import 'package:church_portal/ui/widgets/styled_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin/admin_test_helpers.dart';

Widget _app(
  Widget child, {
  Locale locale = const Locale('ar'),
  double textScale = 1.0,
}) =>
    MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      builder: (ctx, w) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(textScale)),
        child: Directionality(
          textDirection: locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
          child: w!,
        ),
      ),
      home: Scaffold(body: child),
    );

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  group('2b0ef45b: global features.showImages gating', () {
    test('isPageBlockVisible gates BlockTypes.image on features.showImages', () {
      const imgBlock = PageBlock(type: BlockTypes.image, url: 'https://example.org/a.jpg');
      const mediaOff = FeatureSettings(sections: {Sections.media: false});
      expect(
        {
          'on': isPageBlockVisible(imgBlock, features: FeatureSettings.defaults),
          'off': isPageBlockVisible(imgBlock, features: mediaOff),
        },
        {'on': true, 'off': false},
      );
    });

    testWidgets('CustomPageView hides hero and image blocks when showImages is false', (tester) async {
      _setSize(tester, const Size(900, 1200));
      const page = CustomPage(
        id: 'p1',
        slug: 'media-test',
        titleAr: 'صفحة الصور',
        image: MediaImage.url('https://example.org/hero.jpg'),
        blocks: [
          PageBlock(type: BlockTypes.image, url: 'https://example.org/b.jpg', textAr: 'صورة'),
          PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة ظاهرة'),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            rawPagesProvider.overrideWith((_) => Stream.value(const [page])),
            featuresProvider.overrideWithValue(const FeatureSettings(sections: {Sections.media: false})),
          ],
          child: _app(const CustomPageView(slug: 'media-test')),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        {
          'hero': find.byKey(const Key('pageHero')).evaluate().length,
          'covers': find.byType(FittedCover).evaluate().length,
          'paragraph': find.text('فقرة ظاهرة').evaluate().length,
        },
        {'hero': 0, 'covers': 0, 'paragraph': 1},
      );
    });

    testWidgets('PagePreviewScreen hides hero & pendingHeroBytes and shows badge when showImages is false',
        (tester) async {
      _setSize(tester, const Size(900, 1200));
      const page = CustomPage(
        id: 'p1',
        slug: 'preview-img',
        titleAr: 'معاينة',
        image: MediaImage.url('https://example.org/hero.jpg'),
        blocks: [
          PageBlock(type: BlockTypes.image, url: 'https://example.org/b.jpg'),
          PageBlock(type: BlockTypes.paragraph, textAr: 'نص'),
        ],
      );
      await tester.pumpWidget(
        _app(
          PagePreviewScreen(
            page: page,
            pendingHeroBytes: Uint8List.fromList([1, 2, 3]),
            features: const FeatureSettings(sections: {Sections.media: false}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        {
          'offBadge': find.byKey(const Key('preview-images-off-badge')).evaluate().length,
          'hiddenBlocks': find.byKey(const Key('preview-hidden-blocks-badge')).evaluate().length,
          'hero': find.byKey(const Key('pageHero')).evaluate().length,
        },
        {'offBadge': 1, 'hiddenBlocks': 1, 'hero': 0},
      );
    });
  });

  group('e10ff6c8: empty state, link labels/icons & trimmed pickBilingual', () {
    test('pickBilingual trims whitespace before checking emptiness', () {
      expect(
        {
          'arWs': pickBilingual('   ', '  English  ', isAr: true),
          'enWs': pickBilingual('  عربي  ', ' \t\n ', isAr: false),
          'both': pickBilingual(' عربي ', ' English ', isAr: true),
        },
        {'arWs': 'English', 'enWs': 'عربي', 'both': 'عربي'},
      );
    });

    testWidgets('CustomPageView renders localized EmptyState when visibleBlocks is empty', (tester) async {
      _setSize(tester, const Size(800, 1000));
      const page = CustomPage(
        id: 'p-empty',
        slug: 'empty-page',
        titleAr: 'صفحة فارغة',
        titleEn: 'Empty page',
        blocks: [PageBlock(type: BlockTypes.image, url: 'https://example.org/x.jpg')],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
            rawPagesProvider.overrideWith((_) => Stream.value(const [page])),
            featuresProvider.overrideWithValue(const FeatureSettings(sections: {Sections.media: false})),
          ],
          child: _app(const CustomPageView(slug: 'empty-page'), locale: const Locale('en')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('pageEmptyContent')), findsOneWidget);
      expect(find.text('No content on this page yet'), findsOneWidget);
    });

    testWidgets('PageBlockView link uses learnMore fallback, internal/external icons & >=48dp target', (tester) async {
      final tapped = <String>[];
      await tester.pumpWidget(
        _app(
          Column(children: [
            PageBlockView(
              block: const PageBlock(type: BlockTypes.link, url: '/mass-schedule'),
              onLinkTap: tapped.add,
            ),
            PageBlockView(
              block: const PageBlock(type: BlockTypes.link, url: 'https://example.org', textAr: 'موقع خارجي'),
              onLinkTap: tapped.add,
            ),
          ]),
        ),
      );
      await tester.tap(find.text('اعرف المزيد'));
      await tester.pump();
      final btnSize = tester.getSize(find.byType(TextButton).first);
      expect(
        {
          'tapped': tapped,
          'internalIcon': find.byIcon(Icons.arrow_forward_rounded).evaluate().length,
          'externalIcon': find.byIcon(Icons.open_in_new_rounded).evaluate().length,
        },
        {'tapped': ['/mass-schedule'], 'internalIcon': 1, 'externalIcon': 1},
      );
      expect(btnSize.height, greaterThanOrEqualTo(48));
    });

    testWidgets('EntryCard picks arrow_forward_rounded for internal links and open_in_new_rounded for external',
        (tester) async {
      const cat = CustomCategory(id: 'c1', slug: 'sec', nameAr: 'قسم');
      await tester.pumpWidget(
        ProviderScope(
          child: _app(
            const Column(children: [
              EntryCard(
                entry: CategoryEntry(id: 'e1', categoryId: 'c1', titleAr: 'داخلي', externalUrl: '/about'),
                category: cat,
              ),
              EntryCard(
                entry: CategoryEntry(id: 'e2', categoryId: 'c1', titleAr: 'خارجي', externalUrl: 'https://example.org'),
                category: cat,
              ),
            ]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);
      expect(find.byIcon(Icons.open_in_new_rounded), findsOneWidget);
    });
  });

  group('b74df386 & 90657417: admin switch dedup, banner conflicts, badges & Home Layout R2 anchors', () {
    test('CustomizablePages.routes and banner conflict helpers cover all states', () {
      const disabledBanner = FeatureSettings(bannerEnabled: false, bannerAr: 'إعلان');
      const emptyBanner = FeatureSettings(bannerEnabled: true, bannerAr: '   ');
      const hiddenBanner = FeatureSettings(
        bannerEnabled: true,
        bannerAr: 'إعلان',
        homeHidden: {HomeBlocks.banner},
      );
      expect(
        {
          'routeCount': CustomizablePages.routes.length,
          'homeDisabled': homeLayoutBannerConflict(disabledBanner),
          'homeEmpty': homeLayoutBannerConflict(emptyBanner),
          'editorHidden': bannerEditorConflict(hiddenBanner),
          'editorEmpty': bannerEditorConflict(emptyBanner),
        },
        {
          'routeCount': CustomizablePages.all.length,
          'homeDisabled': BannerConflict.disabledInBannerScreen,
          'homeEmpty': BannerConflict.emptyText,
          'editorHidden': BannerConflict.hiddenInHomeLayout,
          'editorEmpty': BannerConflict.emptyText,
        },
      );
    });

    testWidgets('FeaturesEditor deduplicates dailyVerse, shows banner conflict, disabled badge & R2 anchors',
        (tester) async {
      _setSize(tester, const Size(1000, 6000));
      final opened = <String>[];
      const initial = FeatureSettings(
        sections: {
          Sections.schedule: false,
          Sections.dailyVerse: false,
          Sections.customPages: false,
          Sections.saints: false,
        },
        bannerEnabled: false,
        today: TodaySettings(topEvent: false),
      );
      await tester.pumpWidget(
        _app(
          FeaturesEditor(initial: initial, onSave: (_) async {}, onOpen: opened.add),
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        {
          'dupDailyVerse': find.byKey(const ValueKey('section-dailyVerse')).evaluate().length,
          'bannerConflict': find.byKey(const ValueKey('home-banner-conflict')).evaluate().length,
          'topEventAnchor': find.byKey(const ValueKey('home-anchor-topEvent')).evaluate().length,
          'featuredAnchor': find.byKey(const ValueKey('home-anchor-featuredPages')).evaluate().length,
          'patronsAnchor': find.byKey(const ValueKey('home-anchor-patrons')).evaluate().length,
        },
        {
          'dupDailyVerse': 0,
          'bannerConflict': 1,
          'topEventAnchor': 1,
          'featuredAnchor': 1,
          'patronsAnchor': 1,
        },
      );

      await tester.tap(find.byKey(const ValueKey('home-banner-open-btn')));
      await tester.tap(find.byKey(const ValueKey('home-anchor-open-today')));
      await tester.tap(find.byKey(const ValueKey('home-anchor-open-pages')));
      expect(opened, ['banner', 'today', 'pages']);

      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      expect(
        {
          'canonicalDailyVerse': find.byKey(const ValueKey('features-dailyVerse-enabled')).evaluate().length,
          'dupDailyVerse': find.byKey(const ValueKey('section-dailyVerse')).evaluate().length,
        },
        {'canonicalDailyVerse': 1, 'dupDailyVerse': 0},
      );

      await tester.tap(find.byKey(const ValueKey('features-tab-pages')));
      await tester.pumpAndSettle();
      expect(
        {
          'pageDisabled': find.byKey(const ValueKey('pageDisabled-schedule')).evaluate().length,
          'dupDailyVerse': find.byKey(const ValueKey('section-dailyVerse')).evaluate().length,
        },
        {'pageDisabled': 1, 'dupDailyVerse': 0},
      );
    });

    testWidgets('BannerEditor shows hidden conflict, linkTargets picker & disabled-route warning', (tester) async {
      _setSize(tester, const Size(900, 1200));
      final opened = <String>[];
      const initial = FeatureSettings(
        bannerEnabled: true,
        bannerAr: 'إعلان هام',
        homeHidden: {HomeBlocks.banner},
        sections: {Sections.schedule: false},
      );
      await tester.pumpWidget(
        _app(
          BannerEditor(initial: initial, onSave: (_) async {}, onOpen: opened.add),
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('banner-open-features-btn')));
      await tester.tap(find.byKey(const ValueKey('linkPick-bannerLink')));
      await tester.pumpAndSettle();
      final massTargetInPicker = find.byKey(const ValueKey('linkTarget-/mass-schedule')).evaluate().length;
      Navigator.of(tester.element(find.byType(SimpleDialog))).pop();
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('features-bannerLink')), '/mass-schedule');
      await tester.pumpAndSettle();

      expect(
        {
          'opened': opened,
          'massTargetInPicker': massTargetInPicker,
          'conflict': find.byKey(const ValueKey('banner-visibility-conflict')).evaluate().length,
          'disabledLink': find.byKey(const ValueKey('banner-link-disabled-route')).evaluate().length,
          'previewLearnMore': find
              .descendant(of: find.byKey(const ValueKey('banner-mobile-preview')), matching: find.text('Learn more'))
              .evaluate()
              .length,
        },
        {'opened': ['features'], 'massTargetInPicker': 0, 'conflict': 1, 'disabledLink': 1, 'previewLearnMore': 0},
      );
    });

    for (final locale in const [Locale('ar'), Locale('en')]) {
      testWidgets('320px at 200% text scale renders without overflow (${locale.languageCode})', (tester) async {
        _setSize(tester, const Size(320, 1200));
        await tester.pumpWidget(
          _app(
            FeaturesEditor(
              initial: const FeatureSettings(bannerEnabled: false, sections: {Sections.schedule: false}),
              onSave: (_) async {},
              onOpen: (_) {},
            ),
            locale: locale,
            textScale: 2.0,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(
          _app(
            BannerEditor(
              initial: const FeatureSettings(
                bannerEnabled: true,
                bannerAr: 'إعلان',
                bannerLink: '/mass-schedule',
                homeHidden: {HomeBlocks.banner},
                sections: {Sections.schedule: false},
              ),
              onSave: (_) async {},
              onOpen: (_) {},
            ),
            locale: locale,
            textScale: 2.0,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('BannerScreen rejects stale link target loads from a previous repository', (tester) async {
      _setSize(tester, const Size(900, 1200));
      final pagesA = StreamController<List<AdminDoc>>();
      addTearDown(pagesA.close);
      final repoA = SilentOverviewBackend(
        initialDocs: const {
          'settings/features': {'bannerEnabled': true, 'bannerAr': 'إعلان أ'},
        },
        onWatchCollection: (c) => c == 'pages' ? pagesA.stream : Stream.value(const []),
      );
      final repoB = TestAdminBackend(
        initialDocs: const {
          'settings/features': {'bannerEnabled': true, 'bannerAr': 'إعلان ب'},
        },
        initialCollections: {
          'pages': [
            AdminDoc('b1', {'slug': 'repo-b-page', 'titleAr': 'صفحة ب', 'titleEn': 'Repo B Page', 'visible': true}),
          ],
        },
      );

      await tester.pumpWidget(_app(BannerScreen(repo: repoA), locale: const Locale('en')));
      await tester.pump();
      await tester.pumpWidget(_app(BannerScreen(repo: repoB), locale: const Locale('en')));
      await tester.pumpAndSettle();

      pagesA.add([
        AdminDoc('a1', {'slug': 'stale-a-page', 'titleAr': 'صفحة أ', 'titleEn': 'Stale A Page', 'visible': true}),
      ]);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('linkPick-bannerLink')));
      await tester.pumpAndSettle();
      expect(
        {
          'repoB': find.byKey(const ValueKey('linkTarget-/page/repo-b-page')).evaluate().length,
          'staleA': find.byKey(const ValueKey('linkTarget-/page/stale-a-page')).evaluate().length,
        },
        {'repoB': 1, 'staleA': 0},
      );
    });

    testWidgets('AdminDashboard onOpen confirms discard before replacing dirty FeaturesScreen and BannerScreen',
        (tester) async {
      _setSize(tester, const Size(1200, 1400));
      final repo = TestAdminBackend(
        initialDocs: const {
          'settings/features': {
            'bannerEnabled': false,
            'bannerAr': 'إعلان',
            'homeHidden': ['banner'],
          },
        },
      );
      await tester.pumpWidget(
        ProviderScope(
          child: _app(
            AdminDashboard(
              repo: repo,
              uid: 'u1',
              email: 'admin@church.org',
              role: 'owner',
              onSignOut: () {},
              initial: 'features',
            ),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('section-schedule')));
      await tester.pumpAndSettle();
      final openToday = find.byKey(const ValueKey('home-anchor-open-today'));
      final scroll = find.descendant(of: find.byType(FeaturesEditor), matching: find.byType(Scrollable)).first;
      await tester.scrollUntilVisible(openToday, 200, scrollable: scroll);
      await tester.ensureVisible(openToday);
      await tester.pumpAndSettle();
      await tester.tap(openToday);
      await tester.pumpAndSettle();
      final dialogShown = find.byKey(const ValueKey('discard-keep')).evaluate().length;
      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();

      expect(
        {
          'dialogShown': dialogShown,
          'stillOnFeatures': find.byType(FeaturesEditor).evaluate().length,
        },
        {'dialogShown': 1, 'stillOnFeatures': 1},
      );
    });
  });
}
