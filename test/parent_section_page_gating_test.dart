import 'dart:async' show StreamController;

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/assistant_context.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/custom_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _publicPageApp(
  Widget home, {
  required List<Override> overrides,
  Locale locale = const Locale('ar'),
}) =>
    ProviderScope(
      overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(SeedData(const {}))),
        connectivityProvider.overrideWith((_) => Stream.value(true)),
        ...overrides,
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(locale),
        home: Scaffold(body: home),
      ),
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);

  final presetStart = CairoTime.at(2026, 4, 5, 0).toUtc();
  final presetEnd = CairoTime.at(2026, 4, 12, 23 * 60).toUtc();
  final duringPreset = CairoTime.at(2026, 4, 7, 12 * 60).toUtc();

  final pausedMeetingsFeatures = FeatureSettings(
    sections: const {Sections.meetings: true, Sections.customPages: true, Sections.customSections: true},
    seasonPreset: SeasonPreset(
      seasonId: 'hw-2026',
      seasonKey: 'holy_week',
      startsAt: presetStart,
      endsAt: presetEnd,
      options: const [PresetOption.hideMeetings],
      isStaged: true,
    ),
  ).effectiveAt(CairoTime.fromInstant(duringPreset));

  const visibleCat = CustomCategory(
    id: 'cat-retreat',
    slug: 'retreat',
    nameAr: 'خلوة الشباب',
    visible: true,
  );
  const hiddenCat = CustomCategory(
    id: 'cat-retreat',
    slug: 'retreat',
    nameAr: 'خلوة الشباب',
    visible: false,
  );

  const meetingsSectionPage = CustomPage(
    id: 'p-meet',
    slug: 'meetings-guide',
    titleAr: 'دليل الاجتماعات',
    placement: PagePlacements.section,
    categoryId: BuiltInSections.meetings,
    blocks: [PageBlock(type: BlockTypes.paragraph, textAr: 'تفاصيل الاجتماعات')],
  );
  const customCatSectionPage = CustomPage(
    id: 'p-cat',
    slug: 'retreat-guide',
    titleAr: 'دليل الخلوة',
    placement: PagePlacements.section,
    categoryId: 'cat-retreat',
    blocks: [PageBlock(type: BlockTypes.paragraph, textAr: 'برنامج الخلوة')],
  );
  const standaloneNavPage = CustomPage(
    id: 'p-nav',
    slug: 'about-parish',
    titleAr: 'نبذة عن الكنيسة',
    placement: PagePlacements.nav,
    blocks: [PageBlock(type: BlockTypes.paragraph, textAr: 'مرحباً بكم')],
  );
  const standaloneLinkPage = CustomPage(
    id: 'p-link',
    slug: 'direct-note',
    titleAr: 'ملاحظة مباشرة',
    placement: PagePlacements.link,
    blocks: [PageBlock(type: BlockTypes.paragraph, textAr: 'محتوى مباشر')],
  );

  group('isPageParentVisible & isPageBlockVisible (pure Dart)', () {
    test('checks built-in section toggles, season presets, customSections, and custom category visibility', () {
      expect(
        isPageParentVisible(
          meetingsSectionPage,
          features: const FeatureSettings(sections: {Sections.meetings: false}),
        ),
        isFalse,
      );
      expect(
        isPageParentVisible(meetingsSectionPage, features: pausedMeetingsFeatures),
        isFalse,
      );
      expect(
        isPageParentVisible(meetingsSectionPage, features: FeatureSettings.defaults),
        isTrue,
      );
      expect(
        isPageParentVisible(
          customCatSectionPage,
          features: const FeatureSettings(sections: {Sections.customSections: false}),
          categories: const [visibleCat],
        ),
        isFalse,
      );
      expect(
        isPageParentVisible(
          customCatSectionPage,
          features: FeatureSettings.defaults,
          categories: const [hiddenCat],
        ),
        isFalse,
      );
      expect(
        isPageParentVisible(
          customCatSectionPage,
          features: FeatureSettings.defaults,
          categories: const [visibleCat],
        ),
        isTrue,
      );
      expect(
        isPageParentVisible(
          standaloneNavPage,
          features: const FeatureSettings(sections: {Sections.customSections: false, Sections.meetings: false}),
        ),
        isTrue,
      );
    });

    test('isPageBlockVisible hides buttons/links targeting parent-blocked section pages', () {
      const toMeetings = PageBlock(type: BlockTypes.button, textAr: 'الاجتماعات', url: '/page/meetings-guide');
      const toRetreat = PageBlock(type: BlockTypes.link, textAr: 'الخلوة', url: '/page/retreat-guide');
      const toStandalone = PageBlock(type: BlockTypes.button, textAr: 'نبذة', url: '/page/about-parish');
      const pages = [meetingsSectionPage, customCatSectionPage, standaloneNavPage];

      expect(
        isPageBlockVisible(toMeetings, features: pausedMeetingsFeatures, pages: pages),
        isFalse,
      );
      expect(
        isPageBlockVisible(toMeetings, features: FeatureSettings.defaults, pages: pages),
        isTrue,
      );
      expect(
        isPageBlockVisible(
          toRetreat,
          features: FeatureSettings.defaults,
          pages: pages,
          categories: const [hiddenCat],
        ),
        isFalse,
      );
      expect(
        isPageBlockVisible(
          toRetreat,
          features: const FeatureSettings(sections: {Sections.customSections: false}),
          pages: pages,
          categories: const [visibleCat],
        ),
        isFalse,
      );
      expect(
        isPageBlockVisible(
          toRetreat,
          features: FeatureSettings.defaults,
          pages: pages,
          categories: const [visibleCat],
        ),
        isTrue,
      );
      expect(
        isPageBlockVisible(
          toStandalone,
          features: const FeatureSettings(sections: {Sections.customSections: false}),
          pages: pages,
        ),
        isTrue,
      );
    });
  });

  group('CustomPageView parent-section public route gating', () {
    for (final viewport in const [
      (label: '390px mobile', size: Size(390, 900)),
      (label: '1366px desktop', size: Size(1366, 900)),
    ]) {
      testWidgets(
        '(${viewport.label}) renders ContentUnavailable when parent built-in section is disabled or season-paused',
        (tester) async {
          tester.view.physicalSize = viewport.size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          var categoryReads = 0;
          await tester.pumpWidget(_publicPageApp(
            const CustomPageView(slug: 'meetings-guide'),
            overrides: [
              featuresProvider.overrideWithValue(pausedMeetingsFeatures),
              rawPagesProvider.overrideWith((_) => Stream.value(const [meetingsSectionPage])),
              categoriesProvider.overrideWith((_) {
                categoryReads++;
                return const AsyncData([visibleCat]);
              }),
            ],
          ));
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('pageUnavailable')), findsOneWidget);
          expect(find.byKey(const Key('page-meetings-guide')), findsNothing);
          expect(categoryReads, 0);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        '(${viewport.label}) hides custom-category section page when category is hidden and restores when shown',
        (tester) async {
          tester.view.physicalSize = viewport.size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final catsCtrl = StreamController<List<CustomCategory>>();
          addTearDown(catsCtrl.close);

          await tester.pumpWidget(_publicPageApp(
            const CustomPageView(slug: 'retreat-guide'),
            overrides: [
              featuresProvider.overrideWithValue(FeatureSettings.defaults),
              rawPagesProvider.overrideWith((_) => Stream.value(const [customCatSectionPage])),
              rawCategoriesProvider.overrideWith((_) => catsCtrl.stream),
            ],
          ));
          catsCtrl.add(const [hiddenCat]);
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('pageUnavailable')), findsOneWidget);
          expect(find.byKey(const Key('page-retreat-guide')), findsNothing);

          // Showing the parent category immediately restores the page without editing the page doc.
          catsCtrl.add(const [visibleCat]);
          await tester.pumpAndSettle();

          expect(find.byKey(const Key('pageUnavailable')), findsNothing);
          expect(find.byKey(const Key('page-retreat-guide')), findsOneWidget);
          expect(find.text('دليل الخلوة'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('hides custom-category section page when Sections.customSections is disabled without reading categories',
        (tester) async {
      var categoryReads = 0;
      await tester.pumpWidget(_publicPageApp(
        const CustomPageView(slug: 'retreat-guide'),
        overrides: [
          featuresProvider.overrideWithValue(const FeatureSettings(sections: {Sections.customSections: false})),
          rawPagesProvider.overrideWith((_) => Stream.value(const [customCatSectionPage])),
          categoriesProvider.overrideWith((_) {
            categoryReads++;
            return const AsyncData([visibleCat]);
          }),
        ],
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pageUnavailable')), findsOneWidget);
      expect(categoryReads, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('standalone nav and link pages render normally with zero category subscriptions', (tester) async {
      var categoryReads = 0;
      for (final slug in const ['about-parish', 'direct-note']) {
        await tester.pumpWidget(_publicPageApp(
          CustomPageView(slug: slug),
          overrides: [
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            rawPagesProvider.overrideWith((_) => Stream.value(const [standaloneNavPage, standaloneLinkPage])),
            categoriesProvider.overrideWith((_) {
              categoryReads++;
              return const AsyncData([visibleCat]);
            }),
          ],
        ));
        await tester.pumpAndSettle();

        expect(find.byKey(Key('page-$slug')), findsOneWidget);
        expect(find.byKey(const Key('pageUnavailable')), findsNothing);
      }
      expect(categoryReads, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('hides internal button/link blocks on a public page when target section page parent is blocked',
        (tester) async {
      const hubPage = CustomPage(
        id: 'p-hub',
        slug: 'hub',
        titleAr: 'صفحة الروابط',
        placement: PagePlacements.nav,
        blocks: [
          PageBlock(type: BlockTypes.button, textAr: 'رابط الاجتماعات', url: '/page/meetings-guide'),
          PageBlock(type: BlockTypes.button, textAr: 'رابط الخلوة', url: '/page/retreat-guide'),
          PageBlock(type: BlockTypes.button, textAr: 'رابط النبذة', url: '/page/about-parish'),
        ],
      );

      await tester.pumpWidget(_publicPageApp(
        const CustomPageView(slug: 'hub'),
        overrides: [
          featuresProvider.overrideWithValue(pausedMeetingsFeatures),
          rawPagesProvider.overrideWith(
            (_) => Stream.value(const [hubPage, meetingsSectionPage, customCatSectionPage, standaloneNavPage]),
          ),
          rawCategoriesProvider.overrideWith((_) => Stream.value(const [hiddenCat])),
        ],
      ));
      await tester.pumpAndSettle();

      expect(find.text('رابط الاجتماعات'), findsNothing);
      expect(find.text('رابط الخلوة'), findsNothing);
      expect(find.text('رابط النبذة'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('watchCustomLinkSlugs, CustomContentIndex, and resolvePublicLink exclude parent-blocked section pages',
        (tester) async {
      final index = CustomContentIndex.build(
        pages: const [meetingsSectionPage, customCatSectionPage, standaloneNavPage],
        categories: const [hiddenCat],
        features: pausedMeetingsFeatures,
      );
      expect(index.publicPageSlugs, {'about-parish'});
      expect(
        resolvePublicLink(
          '/page/meetings-guide',
          features: pausedMeetingsFeatures,
          pageSlugs: const {'meetings-guide', 'about-parish'},
          pages: const [meetingsSectionPage, standaloneNavPage],
        ),
        isNull,
      );

      late Set<String>? watchedSlugs;
      await tester.pumpWidget(_publicPageApp(
        Consumer(
          builder: (context, ref, _) {
            watchedSlugs = watchCustomLinkSlugs(
              ref,
              pausedMeetingsFeatures,
              const ['/page/meetings-guide', '/page/retreat-guide', '/page/about-parish'],
            ).pageSlugs;
            return const SizedBox.shrink();
          },
        ),
        overrides: [
          featuresProvider.overrideWithValue(pausedMeetingsFeatures),
          rawPagesProvider.overrideWith(
            (_) => Stream.value(const [meetingsSectionPage, customCatSectionPage, standaloneNavPage]),
          ),
          rawCategoriesProvider.overrideWith((_) => Stream.value(const [hiddenCat])),
        ],
      ));
      await tester.pumpAndSettle();

      expect(watchedSlugs, {'about-parish'});
    });

    test('linkTargets and pageLinkTargetStatus report disabledRoute and hidden for parent-blocked custom pages', () {
      expect(
        pageLinkTargetStatus(
          meetingsSectionPage,
          features: pausedMeetingsFeatures,
          categories: const [hiddenCat],
        ),
        LinkTargetStatus.disabledRoute,
      );
      expect(
        pageLinkTargetStatus(
          customCatSectionPage,
          features: pausedMeetingsFeatures,
          categories: const [hiddenCat],
        ),
        LinkTargetStatus.hidden,
      );
      expect(
        pageLinkTargetStatus(
          standaloneNavPage,
          features: pausedMeetingsFeatures,
          categories: const [hiddenCat],
        ),
        LinkTargetStatus.live,
      );

      final targets = linkTargets(
        customPages: const [meetingsSectionPage, customCatSectionPage, standaloneNavPage],
        customCategories: const [hiddenCat],
        features: pausedMeetingsFeatures,
      );
      final byPath = {for (final t in targets) t.path: t.status};
      expect(byPath['/page/meetings-guide'], LinkTargetStatus.disabledRoute);
      expect(byPath['/page/retreat-guide'], LinkTargetStatus.hidden);
      expect(byPath['/page/about-parish'], LinkTargetStatus.live);
    });

    test('buildAssistantInstruction omits parent-blocked custom pages from topics, details, and link slugs', () {
      final prompt = buildAssistantInstruction(
        AssistantPromptData(
          settings: const ChurchSettings(nameAr: 'كنيسة', nameEn: 'Church', addressAr: 'أ', addressEn: 'A'),
          liturgies: const [],
          seasons: const [],
          meetings: const [],
          activities: const [],
          facilities: const [],
          now: CairoTime.at(2027, 4, 15, 12),
          features: pausedMeetingsFeatures,
          categories: const [hiddenCat],
          pages: const [meetingsSectionPage, customCatSectionPage, standaloneNavPage],
          alerts: const [
            Alert(
              id: 'a-blocked',
              titleAr: 'تنبيه الاجتماع',
              titleEn: 'Meeting Alert',
              bodyAr: 'تفاصيل',
              link: '/page/meetings-guide',
              active: true,
            ),
            Alert(
              id: 'a-open',
              titleAr: 'تنبيه النبذة',
              titleEn: 'About Alert',
              bodyAr: 'تفاصيل',
              link: '/page/about-parish',
              active: true,
            ),
          ],
        ),
      );

      expect(prompt, contains('about-parish'));
      expect(prompt, contains(standaloneNavPage.titleAr));
      expect(prompt, isNot(contains('meetings-guide')));
      expect(prompt, isNot(contains(meetingsSectionPage.titleAr)));
      expect(prompt, isNot(contains('retreat-guide')));
      expect(prompt, isNot(contains(customCatSectionPage.titleAr)));
    });
  });
}
