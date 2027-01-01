import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/rules.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/search_page.dart';
import 'package:church_portal/ui/widgets/poster_system.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('normalizeSearchText', () {
    test('unifies alef variants, teh marbuta, alef maksura, and digits', () {
      expect(normalizeSearchText('أحمد'), 'احمد');
      expect(normalizeSearchText('إبراهيم'), 'ابراهيم');
      expect(normalizeSearchText('صلاة'), 'صلاه');
      expect(normalizeSearchText(' موسى '), 'موسي');
      expect(normalizeSearchText('١٢٣'), '123');
    });

    test('strips tashkeel and tatweel, lower-cases Latin, collapses space', () {
      expect(normalizeSearchText('اَلْقُدَّاس'), 'القداس');
      expect(normalizeSearchText('القدــــاس'), 'القداس');
      expect(normalizeSearchText('  Youth   Meeting '), 'youth meeting');
    });

    test('handles Persian digits, all Alef variants, interleaved diacritics, and non-ASCII Latin casing', () {
      expect(normalizeDigits('٠١٢٣٤٥٦٧٨٩-۰۱۲۳۴۵۶۷۸۹'), '0123456789-0123456789');
      expect(normalizeDigits('plain-ascii-123'), 'plain-ascii-123');
      expect(normalizeSearchText('آدم أبيض إنسان ٱسم'), 'ادم ابيض انسان اسم');
      expect(normalizeSearchText('۰۱۲۳٤٥٦'), '0123456');
      expect(normalizeSearchText('foo  \u064B\u0640  bar\t\nÉCOLE'), 'foo bar école');
      expect(normalizeSearchText('   \u064B\u0640   '), '');
    });
  });

  group('searchTokens / matchesSearchTokens', () {
    test('every token must appear', () {
      final hay = normalizeSearchText('اجتماع الشباب الاسبوعي');
      expect(matchesSearchTokens(hay, searchTokens('شباب')), isTrue);
      expect(matchesSearchTokens(hay, searchTokens('اجتماع شباب')), isTrue);
      expect(matchesSearchTokens(hay, searchTokens('شباب قداس')), isFalse);
      expect(searchTokens('   '), isEmpty);
    });
  });

  group('searchSite', () {
    const meetings = [
      Meeting(id: 'y', stage: 'youth', nameAr: 'اجتماع الشباب', nameEn: 'Youth meeting', visible: true),
      Meeting(id: 'h', stage: 'family', nameAr: 'اجتماع مخفي', nameEn: 'Hidden', visible: false),
    ];
    const activities = [
      Activity(id: 'c', titleAr: 'كورال', titleEn: 'Choir', category: 'choir', visible: true),
    ];

    test('matches visible meetings by Arabic or English title and skips hidden', () {
      final groups = searchSite('شباب', const SiteSearchInput(meetings: meetings, activities: activities));
      expect(groups.single.kind, SearchResultKind.meeting);
      expect(groups.single.items.single.id, 'y');
      expect(groups.single.items.single.route, '/church-education/y');

      final en = searchSite('youth', const SiteSearchInput(meetings: meetings));
      expect(en.single.items.single.id, 'y');

      expect(searchSite('مخفي', const SiteSearchInput(meetings: meetings)), isEmpty);
    });

    test('respects feature flags and groups by kind', () {
      final off = FeatureSettings.defaults.copyWith(sections: const {Sections.meetings: false});
      expect(searchSite('شباب', SiteSearchInput(features: off, meetings: meetings)), isEmpty);

      final groups = searchSite('كورال', const SiteSearchInput(meetings: meetings, activities: activities));
      expect(groups.single.kind, SearchResultKind.activity);
      expect(groups.single.items.single.id, 'c');
    });

    test('empty or whitespace query returns no groups', () {
      expect(searchSite('  ', const SiteSearchInput(meetings: meetings)), isEmpty);
    });

    test('excludes unscheduled and expired custom pages and entries (#164)', () {
      final now = DateTime.utc(2026, 12, 5, 10, 0);
      final cats = [
        const CustomCategory(id: 'k-active', slug: 'active-sec', nameAr: 'قسم نشط'),
        const CustomCategory(id: 'k-future', slug: 'future-sec', nameAr: 'قسم قادم'),
      ];
      final entries = [
        CategoryEntry(
          id: 'e-active',
          categoryId: 'k-active',
          titleAr: 'عنصر متاح الآن',
          startsAt: DateTime.utc(2026, 12, 1),
          endsAt: DateTime.utc(2026, 12, 10),
        ),
        CategoryEntry(
          id: 'e-future',
          categoryId: 'k-future',
          titleAr: 'عنصر مستقبلي',
          startsAt: DateTime.utc(2026, 12, 6),
        ),
      ];
      final pages = [
        CustomPage(
          id: 'p-active',
          slug: 'active-p',
          titleAr: 'صفحة متاحة',
          startsAt: DateTime.utc(2026, 12, 1),
          endsAt: DateTime.utc(2026, 12, 10),
        ),
        CustomPage(
          id: 'p-expired',
          slug: 'expired-p',
          titleAr: 'صفحة منتهية',
          endsAt: DateTime.utc(2026, 12, 4),
        ),
      ];

      expect(
        searchSite('متاح', SiteSearchInput(now: now, categories: cats, entries: entries, pages: pages))
            .expand((g) => g.items)
            .map((i) => i.id),
        containsAll(['entry-e-active', 'p-active']),
      );
      expect(searchSite('مستقبلي', SiteSearchInput(now: now, categories: cats, entries: entries, pages: pages)), isEmpty);
      expect(searchSite('منتهية', SiteSearchInput(now: now, categories: cats, entries: entries, pages: pages)), isEmpty);
      // Empty category resulting from unscheduled entry is also excluded.
      expect(searchSite('قادم', SiteSearchInput(now: now, categories: cats, entries: entries, pages: pages)), isEmpty);
    });

    test('routes empty/placeholder facilities to /public-services instead of unavailable detail page (PR 7.4)', () {
      final nursery = Facility.fromMap('nursery', const {
        'type': 'nursery',
        'nameAr': 'حضانة الكنيسة',
        'nameEn': 'Church nursery',
        'descAr': 'حضانة للأطفال — التفاصيل في انتظار تأكيد الكنيسة.',
        'descEn': 'Pending church confirmation.',
        'hoursAr': 'المواعيد في انتظار تأكيد الكنيسة.',
        'visible': true,
      });
      final halls = Facility.fromMap('halls', const {
        'type': 'halls',
        'nameAr': 'القاعات والمناسبات',
        'nameEn': 'Halls',
        'descAr': 'قاعات متاحة للحجز الكنسي',
        'visible': true,
      });
      final hallsDisabled = Facility.fromMap('halls-off', const {
        'type': 'halls',
        'nameAr': 'قاعة مغلقة التفاصيل',
        'descAr': 'قاعة خاصة',
        'detailsEnabled': false,
        'visible': true,
      });

      final nurseryHits = searchSite('حضانة', SiteSearchInput(facilities: [nursery, halls, hallsDisabled]))
          .expand((g) => g.items)
          .toList();
      expect(nurseryHits.single.id, 'nursery');
      expect(nurseryHits.single.route, '/public-services?highlight=nursery');

      final hallsHits = searchSite('القاعات', SiteSearchInput(facilities: [nursery, halls, hallsDisabled]))
          .expand((g) => g.items)
          .toList();
      expect(hallsHits.single.id, 'halls');
      expect(hallsHits.single.route, '/public-services/halls');

      final disabledHits = searchSite('مغلقة', SiteSearchInput(facilities: [nursery, halls, hallsDisabled]))
          .expand((g) => g.items)
          .toList();
      expect(disabledHits.single.id, 'halls-off');
      expect(disabledHits.single.route, '/public-services?highlight=halls-off');
    });

    test('does not leak detailsAr, detailsEn, or extraFields into search when detailsEnabled is false (ADR-176)', () {
      const secretDetails = ItemDetails(
        detailsEnabled: false,
        detailsAr: 'كلمة-سرية-عربي',
        detailsEn: 'ZZSecretDetailText',
        extraFields: [CustomField(titleAr: 'ملحوظة', titleEn: 'Note', valueAr: 'قيمة-سرية', valueEn: 'ZZSecretExtra')],
      );
      final input = SiteSearchInput(
        meetings: const [
          Meeting(id: 'm1', stage: 'youth', nameAr: 'اجتماع عام', nameEn: 'Public Meeting', details: secretDetails),
        ],
        activities: const [
          Activity(id: 'a1', titleAr: 'نشاط عام', titleEn: 'Public Activity', category: 'general', details: secretDetails),
        ],
        facilities: const [
          Facility(id: 'f1', type: 'library', nameAr: 'مكتبة عامة', nameEn: 'Public Library', details: secretDetails),
        ],
        priests: const [
          Priest(id: 'p1', name: 'أبونا مينا', nameEn: 'Fr. Mina', details: secretDetails),
        ],
        saints: const [
          Saint(id: 's1', nameAr: 'مارمينا', nameEn: 'St. Mina', details: secretDetails),
        ],
        milestones: const [
          Milestone(id: 'ms1', year: 2000, titleAr: 'محطة عامة', titleEn: 'Public Milestone', details: secretDetails),
        ],
      );

      for (final secretQuery in const ['كلمة-سرية-عربي', 'ZZSecretDetailText', 'قيمة-سرية', 'ZZSecretExtra']) {
        expect(searchSite(secretQuery, input), isEmpty, reason: 'secret query "$secretQuery" must not match');
      }

      // Public title fields still match and route to list highlight fallbacks.
      final publicHits = searchSite('Public', input).expand((g) => g.items).toList();
      expect(publicHits.map((h) => h.id), containsAll(['m1', 'a1', 'f1', 'ms1']));
      expect(publicHits.every((h) => h.route.contains('?highlight=')), isTrue);
    });

    test('SearchIndex.query matches searchSite across all groups and title-match ordering', () {
      final now = DateTime.utc(2026, 12, 5, 10, 0);
      final input = SiteSearchInput(
        now: now,
        seasons: [
          Season(
            id: 's1',
            key: 'nativity',
            nameAr: 'صوم الميلاد',
            nameEn: 'Nativity Fast',
            active: true,
            startsAt: DateTime.utc(2026, 11, 25),
            endsAt: DateTime.utc(2027, 1, 8),
            replacesRegular: false,
          ),
        ],
        liturgies: const [
          Liturgy(
            id: 'lit-body',
            type: 'mass',
            nameAr: 'قداس صباحي',
            nameEn: 'Morning liturgy',
            placeAr: 'الكنيسة الكبرى شباب',
            weekday: 5,
            start: '07:00',
            end: '09:00',
          ),
          Liturgy(
            id: 'lit-title',
            type: 'mass',
            nameAr: 'قداس الشباب',
            nameEn: 'Youth liturgy',
            weekday: 5,
            start: '09:00',
            end: '11:00',
          ),
        ],
        meetings: const [
          Meeting(id: 'm-body', stage: 'family', nameAr: 'اجتماع الأسرة', nameEn: 'Family meeting', notes: 'كلمة شباب'),
          Meeting(id: 'm-title', stage: 'youth', nameAr: 'اجتماع الشباب', nameEn: 'Youth meeting'),
        ],
        activities: const [
          Activity(id: 'a1', titleAr: 'كورال الشباب', titleEn: 'Youth choir', category: 'choir'),
        ],
        facilities: const [
          Facility(id: 'f1', type: 'library', nameAr: 'مكتبة الشباب', nameEn: 'Youth library', descAr: 'خدمة شباب'),
        ],
        priests: const [
          Priest(id: 'p1', name: 'أبونا بطرس', nameEn: 'Fr. Peter', bioAr: 'مسؤول اجتماع الشباب'),
        ],
        saints: const [
          Saint(id: 'st1', nameAr: 'الأنبا موسى', nameEn: 'St. Moses', bioAr: 'شفيع الشباب'),
        ],
        milestones: const [
          Milestone(id: 'ms1', year: 1995, titleAr: 'خدمة الشباب', titleEn: 'Youth service', descAr: 'بداية الخدمة'),
        ],
        categories: const [
          CustomCategory(id: 'cat1', slug: 'youth-sec', nameAr: 'قسم الشباب'),
          CustomCategory(id: 'cat-empty', slug: 'empty-sec', nameAr: 'قسم شباب فارغ'),
        ],
        entries: const [
          CategoryEntry(id: 'e1', categoryId: 'cat1', titleAr: 'رحلة الشباب', descAr: 'تفاصيل'),
        ],
        pages: const [
          CustomPage(
            id: 'pg1',
            slug: 'youth-page',
            titleAr: 'صفحة الشباب',
            blocks: [
              PageBlock(type: BlockTypes.link, textAr: 'قسم الشباب', url: '/section/youth-sec'),
              PageBlock(type: BlockTypes.link, textAr: 'رابط مخفي', url: '/section/empty-sec'),
            ],
          ),
        ],
      );

      final index = SearchIndex(input);
      for (final q in ['شباب', 'youth', 'رابط مخفي', '١٩٩٥', '   ']) {
        final expected = searchSite(q, input);
        final actual = index.query(q);
        expect(actual.map((g) => g.kind).toList(), expected.map((g) => g.kind).toList(), reason: 'query=$q');
        for (var i = 0; i < expected.length; i++) {
          expect(
            actual[i].items.map((r) => (r.id, r.titleAr, r.titleEn, r.subtitleAr, r.subtitleEn, r.route, r.titleMatched)).toList(),
            expected[i].items.map((r) => (r.id, r.titleAr, r.titleEn, r.subtitleAr, r.subtitleEn, r.route, r.titleMatched)).toList(),
            reason: 'query=$q group=${expected[i].kind}',
          );
        }
      }

      // Title matches must come before body matches within each group.
      final hits = index.query('شباب');
      final litGroup = hits.firstWhere((g) => g.kind == SearchResultKind.liturgy);
      expect(litGroup.items.map((r) => r.id).toList(), ['lit-title', 'lit-body']);
      expect(litGroup.items.first.titleMatched, isTrue);
      expect(litGroup.items.last.titleMatched, isFalse);

      final mtgGroup = hits.firstWhere((g) => g.kind == SearchResultKind.meeting);
      expect(mtgGroup.items.map((r) => r.id).toList(), ['m-title', 'm-body']);
      expect(mtgGroup.items.first.titleMatched, isTrue);
      expect(mtgGroup.items.last.titleMatched, isFalse);

      // Link block pointing to an empty category must not be indexed.
      expect(index.query('رابط مخفي'), isEmpty);
    });
  });

  group('resolveSearchViewState', () {
    const sampleGroups = [
      SearchResultGroup(
        kind: SearchResultKind.meeting,
        items: [
          SearchResult(
            kind: SearchResultKind.meeting,
            id: 'y',
            titleAr: 'اجتماع الشباب',
            titleEn: 'Youth meeting',
            route: '/church-education/y',
          ),
        ],
      ),
    ];

    test('returns idle when hasQuery is false regardless of source phases', () {
      final state = resolveSearchViewState(
        hasQuery: false,
        groups: const [],
        features: FeatureSettings.defaults,
        sources: const SearchSourceStates(
          liturgies: SearchSourcePhase.loading,
          meetings: SearchSourcePhase.error,
        ),
      );
      expect(state, const SearchViewState(kind: SearchViewKind.idle));
    });

    test('returns loading on cold start when groups are empty and any enabled source is loading', () {
      final state = resolveSearchViewState(
        hasQuery: true,
        groups: const [],
        features: FeatureSettings.defaults,
        sources: const SearchSourceStates(
          meetings: SearchSourcePhase.loading,
          pages: SearchSourcePhase.error,
        ),
      );
      expect(
        state,
        const SearchViewState(
          kind: SearchViewKind.loading,
          hasLoadingSources: true,
          hasFailedSources: true,
        ),
      );
    });

    test('returns results immediately while other enabled sources load or fail', () {
      final loadingMore = resolveSearchViewState(
        hasQuery: true,
        groups: sampleGroups,
        features: FeatureSettings.defaults,
        sources: const SearchSourceStates(liturgies: SearchSourcePhase.loading),
      );
      expect(
        loadingMore,
        const SearchViewState(
          kind: SearchViewKind.results,
          hasLoadingSources: true,
          hasFailedSources: false,
        ),
      );

      final partialError = resolveSearchViewState(
        hasQuery: true,
        groups: sampleGroups,
        features: FeatureSettings.defaults,
        sources: const SearchSourceStates(pages: SearchSourcePhase.error),
      );
      expect(
        partialError,
        const SearchViewState(
          kind: SearchViewKind.results,
          hasLoadingSources: false,
          hasFailedSources: true,
        ),
      );

      final both = resolveSearchViewState(
        hasQuery: true,
        groups: sampleGroups,
        features: FeatureSettings.defaults,
        sources: const SearchSourceStates(
          activities: SearchSourcePhase.loading,
          categories: SearchSourcePhase.error,
        ),
      );
      expect(
        both,
        const SearchViewState(
          kind: SearchViewKind.results,
          hasLoadingSources: true,
          hasFailedSources: true,
        ),
      );
    });

    test('returns error when groups are empty, nothing is loading, and any enabled source failed', () {
      final state = resolveSearchViewState(
        hasQuery: true,
        groups: const [],
        features: FeatureSettings.defaults,
        sources: const SearchSourceStates(entries: SearchSourcePhase.error),
      );
      expect(
        state,
        const SearchViewState(
          kind: SearchViewKind.error,
          hasLoadingSources: false,
          hasFailedSources: true,
        ),
      );
    });

    test('returns empty only when all enabled sources are ready and groups are empty', () {
      final state = resolveSearchViewState(
        hasQuery: true,
        groups: const [],
        features: FeatureSettings.defaults,
        sources: const SearchSourceStates(),
      );
      expect(state, const SearchViewState(kind: SearchViewKind.empty));
    });

    test('ignores loading and error phases on disabled FeatureSettings sections', () {
      final features = FeatureSettings.defaults.copyWith(
        sections: const {
          Sections.schedule: false,
          Sections.meetings: false,
          Sections.activities: false,
          Sections.services: false,
          Sections.priests: false,
          Sections.departedPriests: false,
          Sections.saints: false,
          Sections.milestones: false,
          Sections.customSections: false,
          Sections.customPages: false,
        },
      );
      const allPendingOrErrored = SearchSourceStates(
        liturgies: SearchSourcePhase.loading,
        seasons: SearchSourcePhase.error,
        meetings: SearchSourcePhase.loading,
        activities: SearchSourcePhase.error,
        facilities: SearchSourcePhase.loading,
        priests: SearchSourcePhase.error,
        saints: SearchSourcePhase.loading,
        milestones: SearchSourcePhase.error,
        categories: SearchSourcePhase.loading,
        entries: SearchSourcePhase.error,
        pages: SearchSourcePhase.error,
      );

      expect(
        resolveSearchViewState(
          hasQuery: true,
          groups: const [],
          features: features,
          sources: allPendingOrErrored,
        ),
        const SearchViewState(kind: SearchViewKind.empty),
      );
      expect(allPendingOrErrored.failedEnabledSources(features), isEmpty);

      // Enabling only departedPriests activates priests readiness tracking.
      final departedOnly = features.copyWith(sections: {...features.sections, Sections.departedPriests: true});
      expect(
        resolveSearchViewState(
          hasQuery: true,
          groups: const [],
          features: departedOnly,
          sources: allPendingOrErrored,
        ),
        const SearchViewState(kind: SearchViewKind.error, hasFailedSources: true),
      );
      expect(allPendingOrErrored.failedEnabledSources(departedOnly), const [SearchSource.priests]);

      // Enabling schedule checks both liturgies and seasons.
      final scheduleOnly = features.copyWith(sections: {...features.sections, Sections.schedule: true});
      expect(
        resolveSearchViewState(
          hasQuery: true,
          groups: const [],
          features: scheduleOnly,
          sources: const SearchSourceStates(seasons: SearchSourcePhase.loading),
        ),
        const SearchViewState(kind: SearchViewKind.loading, hasLoadingSources: true),
      );

      // Enabling customSections checks both categories and entries.
      final customSecOnly = features.copyWith(sections: {...features.sections, Sections.customSections: true});
      expect(
        const SearchSourceStates(
          categories: SearchSourcePhase.error,
          entries: SearchSourcePhase.error,
          pages: SearchSourcePhase.error,
        ).failedEnabledSources(customSecOnly),
        const [SearchSource.categories, SearchSource.entries],
      );
    });
  });

  group('SearchPage', () {
    Map<String, dynamic> loadSeedRaw() =>
        jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;

    Future<GoRouter> pumpSearchApp(
      WidgetTester tester, {
      required ContentRepository repo,
      Locale locale = const Locale('en'),
      String route = '/search',
      Size size = const Size(900, 1400),
      DateTime? now,
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final pinnedNow = now ?? DateTime.utc(2026, 3, 10, 10);
      final container = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(repo),
        localeProvider.overrideWith(() => _FixedLocale(locale)),
        nowProvider.overrideWith((_) => Stream.value(pinnedNow)),
      ]);
      addTearDown(container.dispose);
      final router = container.read(routerProvider);

      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          locale: locale,
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(locale),
          routerConfig: router,
        ),
      ));
      router.go(route);
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      return router;
    }

    test('searchEmptyHint uses plain visitor guidance with no device caching jargon', () {
      final hint = searchPageStrings['searchEmptyHint']!;
      expect(hint, hasLength(2));
      final ar = hint[0];
      final en = hint[1].toLowerCase();
      expect(ar, isNot(contains('جهازك')));
      expect(ar, isNot(contains('المحمّل')));
      expect(ar, isNot(contains('المحمل')));
      expect(en, isNot(contains('device')));
      expect(en, isNot(contains('loaded')));
      expect(en, isNot(contains('cache')));
    });

    testWidgets('shows plain hint, then SeedRepository results immediately without SkeletonList, then navigates',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final container = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(_SearchSeedRepo(SeedData(loadSeedRaw()))),
        localeProvider.overrideWith(() => _FixedLocale(const Locale('en'))),
      ]);
      addTearDown(container.dispose);
      final router = container.read(routerProvider);

      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          routerConfig: router,
        ),
      ));
      router.go('/search');
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byKey(const Key('site-search-field')), findsOneWidget);
      expect(find.text('Type a word to search liturgies, meetings, services, or pages.'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('site-search-field')), 'ZZYouthUnique');
      await tester.pump(const Duration(milliseconds: 300));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byKey(const Key('site-search-loading')), findsNothing);
      final hit = find.byKey(const ValueKey('search-hit-meeting-search-youth'));
      expect(hit, findsOneWidget);
      await tester.tap(hit);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(router.routerDelegate.currentConfiguration.uri.path, '/church-education/search-youth');
    });

    testWidgets('deep link renders SkeletonList while streams load, then progressive hits + loading-more footer',
        (tester) async {
      final meetingsCtrl = StreamController<List<Meeting>>.broadcast();
      final activitiesCtrl = StreamController<List<Activity>>.broadcast();
      addTearDown(() async {
        await meetingsCtrl.close();
        await activitiesCtrl.close();
      });

      final repo = _ControllableSearchRepo(
        SeedData(loadSeedRaw()),
        meetingsStream: () => meetingsCtrl.stream,
        activitiesStream: () => activitiesCtrl.stream,
      );

      await pumpSearchApp(tester, repo: repo, route: '/search?q=ZZYouthUnique');

      expect(find.byKey(const Key('site-search-loading')), findsOneWidget);
      expect(find.byType(PosterStateCard), findsOneWidget);
      expect(find.byKey(const Key('site-search-empty')), findsNothing);

      // Emit matching meeting while activities is still pending -> progressive hit + loading-more notice.
      meetingsCtrl.add(const [
        Meeting(
          id: 'search-youth',
          stage: 'youth',
          nameAr: 'اجتماع تجربة',
          nameEn: 'ZZYouthUnique meeting',
        ),
      ]);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byKey(const Key('site-search-loading')), findsNothing);
      expect(find.byKey(const ValueKey('search-hit-meeting-search-youth')), findsOneWidget);
      expect(find.byKey(const Key('site-search-loading-more')), findsOneWidget);

      // Settle remaining pending stream -> loading-more notice disappears.
      activitiesCtrl.add(const []);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byKey(const ValueKey('search-hit-meeting-search-youth')), findsOneWidget);
      expect(find.byKey(const Key('site-search-loading-more')), findsNothing);
    });

    testWidgets(
        'errored streams with zero hits show ErrorState, transition to SkeletonList while retrying, and invalidate only failed underlying StreamProviders (including rawCategoriesProvider and rawPagesProvider)',
        (tester) async {
      var meetingsSubCount = 0;
      var activitiesSubCount = 0;
      var categoriesSubCount = 0;
      var pagesSubCount = 0;
      var failActivities = true;
      var failCategories = true;
      var failPages = true;

      final retryActivitiesCtrl = StreamController<List<Activity>>.broadcast();
      final retryCategoriesCtrl = StreamController<List<CustomCategory>>.broadcast();
      final retryPagesCtrl = StreamController<List<CustomPage>>.broadcast();
      addTearDown(() async {
        await retryActivitiesCtrl.close();
        await retryCategoriesCtrl.close();
        await retryPagesCtrl.close();
      });

      final repo = _ControllableSearchRepo(
        SeedData(loadSeedRaw()),
        meetingsStream: () {
          meetingsSubCount++;
          return Stream.value(const <Meeting>[]);
        },
        activitiesStream: () {
          activitiesSubCount++;
          if (failActivities) return Stream<List<Activity>>.error(StateError('activities failed'));
          return retryActivitiesCtrl.stream;
        },
        categoriesStream: () {
          categoriesSubCount++;
          if (failCategories) return Stream<List<CustomCategory>>.error(StateError('categories failed'));
          return retryCategoriesCtrl.stream;
        },
        entriesStream: () => Stream.value(const [
          CategoryEntry(id: 'entry-1', categoryId: 'cat-1', titleAr: 'عنصر', titleEn: 'Item'),
        ]),
        pagesStream: () {
          pagesSubCount++;
          if (failPages) return Stream<List<CustomPage>>.error(StateError('pages failed'));
          return retryPagesCtrl.stream;
        },
      );

      await pumpSearchApp(tester, repo: repo, route: '/search?q=ZZRecover');

      expect(find.byKey(const Key('site-search-error')), findsOneWidget);
      expect(find.byType(PosterStateCard), findsOneWidget);
      expect(find.byKey(const Key('site-search-empty')), findsNothing);
      expect(meetingsSubCount, 1);
      expect(activitiesSubCount, 1);
      expect(categoriesSubCount, 1);
      expect(pagesSubCount, 1);

      final retryBtn = find.descendant(of: find.byType(PosterStateCard), matching: find.byType(FilledButton));
      expect(retryBtn, findsOneWidget);
      final retrySize = tester.getSize(retryBtn);
      expect(retrySize.width, greaterThanOrEqualTo(48));
      expect(retrySize.height, greaterThanOrEqualTo(48));

      // Tapping Retry must immediately show SkeletonList while the invalidated
      // streams are still pending (Riverpod keeps previous error with isLoading=true).
      failActivities = false;
      failCategories = false;
      failPages = false;
      await tester.tap(retryBtn);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(meetingsSubCount, 1);
      expect(activitiesSubCount, 2);
      expect(categoriesSubCount, 2);
      expect(pagesSubCount, 2);
      expect(find.byKey(const Key('site-search-error')), findsNothing);
      expect(find.byKey(const Key('site-search-loading')), findsOneWidget);
      expect(find.byType(PosterStateCard), findsOneWidget);

      // Resolving the direct StreamProvider first must keep SkeletonList visible
      // while derived providers (categoriesProvider / customPagesProvider) are still reloading.
      retryActivitiesCtrl.add(const <Activity>[]);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byKey(const Key('site-search-error')), findsNothing);
      expect(find.byKey(const Key('site-search-loading')), findsOneWidget);

      // Emit recovered data on the remaining retried streams.
      retryCategoriesCtrl.add(const [
        CustomCategory(id: 'cat-1', slug: 'youth-cat', nameAr: 'قسم شباب', nameEn: 'ZZRecoverSection'),
      ]);
      retryPagesCtrl.add(const [
        CustomPage(id: 'page-1', slug: 'youth-page', titleAr: 'صفحة شباب', titleEn: 'ZZRecoverPage'),
      ]);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byKey(const Key('site-search-loading')), findsNothing);
      expect(find.byKey(const Key('site-search-error')), findsNothing);
      expect(find.byKey(const ValueKey('search-hit-customSection-cat-cat-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('search-hit-customPage-page-1')), findsOneWidget);
    });

    testWidgets('partial failure keeps existing hits visible, shows loading feedback while retrying, and recovers',
        (tester) async {
      var meetingsSubCount = 0;
      var activitiesSubCount = 0;
      var pagesSubCount = 0;
      var failActivities = true;
      var failPages = true;
      final retryActivitiesCtrl = StreamController<List<Activity>>.broadcast();
      final retryPagesCtrl = StreamController<List<CustomPage>>.broadcast();
      addTearDown(() async {
        await retryActivitiesCtrl.close();
        await retryPagesCtrl.close();
      });

      final repo = _ControllableSearchRepo(
        SeedData(loadSeedRaw()),
        meetingsStream: () {
          meetingsSubCount++;
          return Stream.value(const [
            Meeting(
              id: 'search-youth',
              stage: 'youth',
              nameAr: 'اجتماع الشباب',
              nameEn: 'ZZYouthUnique meeting',
            ),
          ]);
        },
        activitiesStream: () {
          activitiesSubCount++;
          if (failActivities) return Stream<List<Activity>>.error(StateError('activities failed'));
          return retryActivitiesCtrl.stream;
        },
        pagesStream: () {
          pagesSubCount++;
          if (failPages) return Stream<List<CustomPage>>.error(StateError('pages failed'));
          return retryPagesCtrl.stream;
        },
      );

      await pumpSearchApp(tester, repo: repo, route: '/search?q=ZZYouthUnique');

      expect(find.byKey(const ValueKey('search-hit-meeting-search-youth')), findsOneWidget);
      expect(find.byKey(const Key('site-search-partial-error')), findsOneWidget);
      expect(find.text('Some church sections could not load right now.'), findsOneWidget);

      final retryBtn = find.byKey(const Key('site-search-partial-retry'));
      expect(retryBtn, findsOneWidget);
      final retrySize = tester.getSize(retryBtn);
      expect(retrySize.width, greaterThanOrEqualTo(48));
      expect(retrySize.height, greaterThanOrEqualTo(48));

      // While the retried streams are pending, the partial error banner switches to loading-more.
      failActivities = false;
      failPages = false;
      await tester.tap(retryBtn);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(meetingsSubCount, 1);
      expect(activitiesSubCount, 2);
      expect(pagesSubCount, 2);
      expect(find.byKey(const ValueKey('search-hit-meeting-search-youth')), findsOneWidget);
      expect(find.byKey(const Key('site-search-partial-error')), findsNothing);
      expect(find.byKey(const Key('site-search-loading-more')), findsOneWidget);

      // Resolving pages first must keep loading-more visible while direct activitiesProvider is still reloading.
      retryPagesCtrl.add(const <CustomPage>[]);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byKey(const Key('site-search-partial-error')), findsNothing);
      expect(find.byKey(const Key('site-search-loading-more')), findsOneWidget);

      retryActivitiesCtrl.add(const <Activity>[]);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byKey(const ValueKey('search-hit-meeting-search-youth')), findsOneWidget);
      expect(find.byKey(const Key('site-search-partial-error')), findsNothing);
      expect(find.byKey(const Key('site-search-loading-more')), findsNothing);
    });

    testWidgets('partial error banner renders cleanly across 320px, 400px, and 1400px in Arabic RTL and English LTR',
        (tester) async {
      final raw = loadSeedRaw();
      for (final locale in const [Locale('ar'), Locale('en')]) {
        for (final width in const [320.0, 400.0, 1400.0]) {
          final repo = _ControllableSearchRepo(
            SeedData(raw),
            meetingsStream: () => Stream.value(const [
              Meeting(
                id: 'search-youth',
                stage: 'youth',
                nameAr: 'اجتماع الشباب',
                nameEn: 'ZZYouthUnique meeting',
              ),
            ]),
            pagesStream: () => Stream<List<CustomPage>>.error(StateError('pages failed')),
          );

          await pumpSearchApp(
            tester,
            repo: repo,
            locale: locale,
            route: '/search?q=ZZYouthUnique',
            size: Size(width, 900),
          );

          expect(tester.takeException(), isNull, reason: 'overflow at ${locale.languageCode} ${width}px');
          expect(find.byKey(const ValueKey('search-hit-meeting-search-youth')), findsOneWidget);
          expect(find.byKey(const Key('site-search-partial-error')), findsOneWidget);
          final retrySize = tester.getSize(find.byKey(const Key('site-search-partial-retry')));
          expect(retrySize.width, greaterThanOrEqualTo(48));
          expect(retrySize.height, greaterThanOrEqualTo(48));
        }
      }
    });

    testWidgets('debounced commits and clear preserve lang=en and replace history without redundant redirects',
        (tester) async {
      final navUpdates = _recordNavigationUpdates();
      final repo = _SearchSeedRepo(SeedData(loadSeedRaw()));
      final router = await pumpSearchApp(tester, repo: repo, route: '/search?lang=en');
      navUpdates.clear();

      await _enterDebouncedQuery(tester, 'ZZYouth');
      expect(navUpdates, [(uri: '/search?lang=en&q=ZZYouth', replace: true)]);
      expect(router.routeInformationProvider.value.uri.toString(), '/search?lang=en&q=ZZYouth');

      await _enterDebouncedQuery(tester, 'ZZYouthUnique');
      expect(navUpdates.length, 2);
      expect(navUpdates.last, (uri: '/search?lang=en&q=ZZYouthUnique', replace: true));

      await _enterDebouncedQuery(tester, 'ZZYouthUnique ');
      expect(navUpdates.length, 2);

      await tester.tap(find.byKey(const Key('site-search-clear')));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(navUpdates.length, 3);
      expect(navUpdates.last, (uri: '/search?lang=en', replace: true));
      expect(navUpdates.every((u) => u.replace), isTrue);
    });

    testWidgets('changing query across multiple searches reuses the same SearchIndex without rebuilding',
        (tester) async {
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final fixedNow = DateTime.utc(2026, 12, 5, 10, 0);
      final repo = _ControllableSearchRepo(
        SeedData(loadSeedRaw()),
        meetingsStream: () => Stream.value(const [
          Meeting(id: 'm1', stage: 'youth', nameAr: 'اجتماع الشباب', nameEn: 'ZZAlpha meeting'),
          Meeting(id: 'm2', stage: 'family', nameAr: 'اجتماع الأسرة', nameEn: 'ZZBeta meeting'),
        ]),
      );

      final container = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(repo),
        localeProvider.overrideWith(() => _FixedLocale(const Locale('en'))),
        nowProvider.overrideWith((ref) => Stream.value(fixedNow)),
      ]);
      addTearDown(container.dispose);
      final router = container.read(routerProvider);

      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          routerConfig: router,
        ),
      ));
      router.go('/search?q=ZZAlpha');
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.byKey(const ValueKey('search-hit-meeting-m1')), findsOneWidget);
      final firstIndex = container.read(searchIndexProvider).index;

      // Change query to ZZBeta -> results update, but SearchIndex instance is identical.
      await tester.enterText(find.byKey(const Key('site-search-field')), 'ZZBeta');
      await tester.pump(const Duration(milliseconds: 300));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(const ValueKey('search-hit-meeting-m2')), findsOneWidget);
      expect(find.byKey(const ValueKey('search-hit-meeting-m1')), findsNothing);
      final secondIndex = container.read(searchIndexProvider).index;
      expect(identical(firstIndex, secondIndex), isTrue);

      // Change query to a non-matching term -> still reuses exact same SearchIndex.
      await tester.enterText(find.byKey(const Key('site-search-field')), 'ZZNoMatch');
      await tester.pump(const Duration(milliseconds: 300));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.byKey(const Key('site-search-empty')), findsOneWidget);
      final thirdIndex = container.read(searchIndexProvider).index;
      expect(identical(firstIndex, thirdIndex), isTrue);
    });

    test('searchIndexProvider ignores non-boundary clock ticks and rebuilds on collection, feature, or boundary changes',
        () async {
      final meetingsCtrl = StreamController<List<Meeting>>.broadcast();
      final featuresCtrl = StreamController<FeatureSettings>.broadcast();
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(() async {
        await meetingsCtrl.close();
        await featuresCtrl.close();
        await nowCtrl.close();
      });

      final entryStart = DateTime.utc(2026, 12, 5, 12, 0);
      final seasonAnnounce = DateTime.utc(2026, 12, 5, 14, 0);
      final repo = _ControllableSearchRepo(
        SeedData(loadSeedRaw()),
        featuresStream: () => featuresCtrl.stream,
        meetingsStream: () => meetingsCtrl.stream,
        liturgiesStream: () => Stream.value([
          Liturgy(
            id: 'lit-oneoff',
            type: 'mass',
            nameAr: 'قداس اليوم',
            nameEn: 'ZZOneOffMass',
            date: DateTime.utc(2026, 12, 5),
            start: '08:00',
            end: '10:00',
          ),
          const Liturgy(
            id: 'lit-season',
            type: 'mass',
            nameAr: 'قداس موسمي',
            nameEn: 'ZZSeasonMass',
            seasonKey: 'advent',
            weekday: 5,
            start: '07:00',
            end: '09:00',
          ),
        ]),
        seasonsStream: () => Stream.value([
          Season(
            id: 's-adv',
            key: 'advent',
            nameAr: 'صوم الميلاد',
            nameEn: 'Nativity Fast',
            active: true,
            startsAt: DateTime.utc(2026, 12, 10),
            endsAt: DateTime.utc(2027, 1, 8),
            announceUpcoming: true,
            announceFrom: seasonAnnounce,
          ),
        ]),
        categoriesStream: () => Stream.value(const [
          CustomCategory(id: 'c1', slug: 'events', nameAr: 'فعاليات'),
        ]),
        entriesStream: () => Stream.value([
          CategoryEntry(
            id: 'e-sched',
            categoryId: 'c1',
            titleAr: 'حدث مجدول',
            titleEn: 'ZZScheduledEntry',
            startsAt: entryStart,
          ),
        ]),
      );

      final container = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(repo),
        nowProvider.overrideWith((ref) => nowCtrl.stream),
      ]);
      addTearDown(container.dispose);

      Future<void> flush() async {
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }

      // Keep provider alive and track rebuilds.
      final sub = container.listen(searchIndexProvider, (_, _) {});
      addTearDown(sub.close);
      await flush();

      featuresCtrl.add(FeatureSettings.defaults);
      meetingsCtrl.add(const [
        Meeting(id: 'm1', stage: 'youth', nameAr: 'اجتماع الشباب', nameEn: 'ZZInitialMeeting'),
      ]);
      nowCtrl.add(DateTime.utc(2026, 12, 5, 10, 0));
      await Future.wait([
        container.read(liturgiesProvider.future),
        container.read(seasonsProvider.future),
        container.read(meetingsProvider.future),
        container.read(rawCategoriesProvider.future),
        container.read(entriesProvider.future),
        container.read(nowProvider.future),
      ]);
      await flush();

      final baseIndex = container.read(searchIndexProvider).index;
      expect(baseIndex.query('ZZInitialMeeting'), isNotEmpty);
      expect(baseIndex.query('ZZScheduledEntry'), isEmpty);
      expect(baseIndex.query('ZZSeasonMass'), isEmpty);
      expect(baseIndex.query('ZZOneOffMass'), isNotEmpty);

      // 1. Non-boundary 30s clock tick -> must NOT rebuild SearchIndex.
      nowCtrl.add(DateTime.utc(2026, 12, 5, 10, 0, 30));
      await flush();
      expect(identical(container.read(searchIndexProvider).index, baseIndex), isTrue);

      // 2. Collection update -> MUST rebuild SearchIndex.
      meetingsCtrl.add(const [
        Meeting(id: 'm1', stage: 'youth', nameAr: 'اجتماع الشباب', nameEn: 'ZZInitialMeeting'),
        Meeting(id: 'm2', stage: 'youth', nameAr: 'اجتماع جديد', nameEn: 'ZZAddedMeeting'),
      ]);
      await flush();
      final afterCollection = container.read(searchIndexProvider).index;
      expect(identical(afterCollection, baseIndex), isFalse);
      expect(afterCollection.query('ZZAddedMeeting'), isNotEmpty);

      // 3. Feature toggle update -> MUST rebuild SearchIndex.
      featuresCtrl.add(FeatureSettings.defaults.copyWith(sections: const {Sections.meetings: false}));
      await flush();
      final afterFeature = container.read(searchIndexProvider).index;
      expect(identical(afterFeature, afterCollection), isFalse);
      expect(afterFeature.query('ZZAddedMeeting'), isEmpty);

      // 4. Custom entry schedule boundary crossed -> MUST rebuild SearchIndex.
      nowCtrl.add(DateTime.utc(2026, 12, 5, 12, 0));
      await flush();
      final afterEntryBoundary = container.read(searchIndexProvider).index;
      expect(identical(afterEntryBoundary, afterFeature), isFalse);
      expect(afterEntryBoundary.query('ZZScheduledEntry'), isNotEmpty);

      // 5. Season announceFrom boundary crossed -> MUST rebuild SearchIndex.
      nowCtrl.add(DateTime.utc(2026, 12, 5, 14, 0));
      await flush();
      final afterSeasonBoundary = container.read(searchIndexProvider).index;
      expect(identical(afterSeasonBoundary, afterEntryBoundary), isFalse);
      expect(afterSeasonBoundary.query('ZZSeasonMass'), isNotEmpty);

      // 6. Cairo midnight day boundary crossed -> past one-off liturgy drops out.
      nowCtrl.add(DateTime.utc(2026, 12, 6, 0, 5));
      await flush();
      final afterDayBoundary = container.read(searchIndexProvider).index;
      expect(identical(afterDayBoundary, afterSeasonBoundary), isFalse);
      expect(afterDayBoundary.query('ZZOneOffMass'), isEmpty);
    });
  });

  _registerDeepLinkAndChurchInfoTests();
}

void _registerDeepLinkAndChurchInfoTests() {
  group('deep-link & highlight routes', () {
    test('weekly liturgy builds /mass-schedule?tab=<weekday>&highlight=<id>', () {
      const sun = Liturgy(
        id: 'lit-sun',
        type: 'mass',
        nameAr: 'قداس الأحد',
        nameEn: 'Sunday Liturgy',
        weekday: 7,
        start: '07:00',
        end: '09:00',
      );
      const mon = Liturgy(
        id: 'lit-mon',
        type: 'mass',
        nameAr: 'قداس الاثنين',
        nameEn: 'Monday Liturgy',
        weekday: 1,
        start: '07:00',
        end: '09:00',
      );
      final sunHits = searchSite('الاحد', const SiteSearchInput(liturgies: [sun])).expand((g) => g.items).toList();
      final monHits = searchSite('الاثنين', const SiteSearchInput(liturgies: [mon])).expand((g) => g.items).toList();
      expect(sunHits.single.route, '/mass-schedule?day=sunday&highlight=lit-sun');
      expect(monHits.single.route, '/mass-schedule?day=other&highlight=lit-mon');
    });

    test('seasonal liturgy builds /mass-schedule?season=1&highlight=<id>', () {
      final pascha = Liturgy(
        id: 'lit-pascha',
        type: 'vespers',
        nameAr: 'بصخة مسائية',
        nameEn: 'Evening Pascha',
        seasonKey: 'holy_week',
        date: DateTime.utc(2026, 4, 8),
        start: '18:00',
        end: '20:30',
      );
      final season = Season(
        id: 's1',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: DateTime.utc(2026, 4, 5),
        endsAt: DateTime.utc(2026, 4, 13),
        active: true,
      );
      final hits = searchSite(
        'بصخه',
        SiteSearchInput(liturgies: [pascha], seasons: [season], now: DateTime.utc(2026, 4, 8)),
      ).expand((g) => g.items).toList();
      expect(hits.single.route, '/mass-schedule?season=1&highlight=lit-pascha');
    });

    test('non-detail custom entry appends ?highlight=<id>', () {
      const cat = CustomCategory(id: 'cat1', slug: 'library', nameAr: 'المكتبة', visible: true);
      const entry = CategoryEntry(
        id: 'e1',
        categoryId: 'cat1',
        titleAr: 'كتاب البستان',
        visible: true,
      );
      final hits = searchSite(
        'البستان',
        const SiteSearchInput(categories: [cat], entries: [entry]),
      ).expand((g) => g.items).toList();
      expect(hits.single.route, '/section/library?highlight=e1');
    });
  });

  group('ChurchSettings indexing', () {
    const sampleSettings = ChurchSettings(
      nameAr: 'كنيسة القديسين مكسيموس ودوماديوس',
      nameEn: 'Sts. Maximos & Domadios Church',
      addressAr: 'شارع ٤٥ العصافرة قبلي الإسكندرية',
      addressEn: '45 St, Asafra Qebly, Alexandria',
      transportAr: 'ترام فيكتوريا ثم ميكروباص شارع ٤٥',
      transportEn: 'Victoria tram then 45 St microbus',
      phones: [
        PhoneEntry(labelAr: 'سكرتارية الكنيسة', labelEn: 'Church office', number: '03-5551234'),
      ],
      historyAr: 'تأسست الكنيسة عام ١٩٧٨ في قلب العصافرة',
      historyEn: 'Founded in 1978 in the heart of Asafra',
      bishopAr: 'نيافة الأنبا إيلاريون',
      bishopEn: 'H.G. Bishop Hilarion',
      altars: [
        Altar(nameAr: 'مذبح القديسين مكسيموس ودوماديوس', nameEn: 'Sts. Maximos & Domadios Altar', kind: 'main'),
      ],
    );

    test('matches phone, address, and transport as churchInfo -> /contact?highlight=...', () {
      final phoneHits = searchSite('5551234', const SiteSearchInput(settings: sampleSettings));
      final addrHits = searchSite('العصافره', const SiteSearchInput(settings: sampleSettings));
      final transHits = searchSite('ميكروباص', const SiteSearchInput(settings: sampleSettings));
      expect(phoneHits.single.kind, SearchResultKind.churchInfo);
      expect(phoneHits.single.items.single.route, '/contact?highlight=contact');
      expect(addrHits.first.items.any((i) => i.route == '/contact?highlight=contact'), isTrue);
      expect(transHits.single.items.single.route, '/contact?highlight=contact');
    });

    test('matches history, bishop, and altars as churchInfo -> /about?highlight=...', () {
      final histHits = searchSite('1978', const SiteSearchInput(settings: sampleSettings));
      final bishopHits = searchSite('ايلاريون', const SiteSearchInput(settings: sampleSettings));
      final altarHits = searchSite('مذبح', const SiteSearchInput(settings: sampleSettings));
      expect(histHits.single.items.single.route, '/about?highlight=history');
      expect(bishopHits.single.items.single.route, '/about?highlight=history');
      expect(altarHits.single.items.single.route, '/about?highlight=altars');
    });

    test('respects contactInfo and history feature flags', () {
      const noContact = FeatureSettings(sections: {Sections.contactInfo: false, Sections.history: true});
      const noHistory = FeatureSettings(sections: {Sections.contactInfo: true, Sections.history: false});
      final phoneHidden = searchSite('5551234', const SiteSearchInput(settings: sampleSettings, features: noContact));
      final altarHidden = searchSite('مذبح', const SiteSearchInput(settings: sampleSettings, features: noHistory));
      expect(phoneHidden, isEmpty);
      expect(altarHidden, isEmpty);
    });

    test('resolveSearchViewState gates SearchSource.settings on contactInfo || history', () {
      const bothOff = FeatureSettings(sections: {Sections.contactInfo: false, Sections.history: false});
      final idleSettled = resolveSearchViewState(
        hasQuery: true,
        groups: const [],
        features: bothOff,
        sources: const SearchSourceStates(settings: SearchSourcePhase.loading),
      );
      final loadingWhenOn = resolveSearchViewState(
        hasQuery: true,
        groups: const [],
        features: FeatureSettings.defaults,
        sources: const SearchSourceStates(settings: SearchSourcePhase.loading),
      );
      expect(idleSettled.kind, SearchViewKind.empty);
      expect(loadingWhenOn.kind, SearchViewKind.loading);
    });
  });

  group('deep-field match snippets', () {
    test('populates matchSnippetAr/En when query matches deep field only', () {
      const meeting = Meeting(
        id: 'm1',
        stage: 'youth',
        nameAr: 'اجتماع الشباب',
        nameEn: 'Youth Meeting',
        details: ItemDetails(
          detailsAr: 'دراسة إنجيل يوحنا مع كورال الكنيسة',
          detailsEn: 'Gospel of John study with the church choir',
        ),
        program: ProgramInfo(speakerAr: 'أبونا مرقس'),
        visible: true,
      );
      final deepHit = searchSite('يوحنا', const SiteSearchInput(meetings: [meeting])).single.items.single;
      final titleHit = searchSite('الشباب', const SiteSearchInput(meetings: [meeting])).single.items.single;
      expect(deepHit.matchSnippetAr, contains('يوحنا'));
      expect(deepHit.matchSnippetEn, isNotEmpty);
      expect(titleHit.matchSnippetAr, isEmpty);
    });
  });

  group('custom-page block financial indexing', () {
    test('list blocks skip style tokens and index item text as page content', _testListBlockIndexing);
    test('packed and legacy donation blocks index financial fields cleanly', _testDonationBlockIndexing);
    test('non-donation blocks ignore stray account, instapay, and wallet values', _testNonDonationStrayFields);
  });

  group('Bug 2: search season settings consistency & ranking', () {
    test('additive Kiahk season returns active season + continuing weekly masses, prioritized ahead of future announced seasons', () {
      final now = CairoTime.at(2027, 1, 2, 10 * 60); // Saturday
      final kiahk = Season(
        id: 'kiahk-2027',
        key: 'kiahk',
        nameAr: 'كيهك',
        nameEn: 'Kiahk',
        startsAt: CairoTime.at(2026, 12, 10),
        endsAt: CairoTime.at(2027, 1, 6, 23 * 60 + 59),
        replacesRegular: false,
        active: true,
      );
      final futureHolyWeek = Season(
        id: 'hw-2027',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: CairoTime.at(2027, 4, 25),
        endsAt: CairoTime.at(2027, 5, 2),
        announceUpcoming: true,
        replacesRegular: true,
        active: true,
      );
      const kiahkMass = Liturgy(
        id: 'lit-kiahk',
        type: 'mass',
        nameAr: 'قداس مسائي',
        nameEn: 'Evening Liturgy Prayer',
        seasonKey: 'kiahk',
        weekday: 6,
        start: '18:00',
        end: '20:00',
      );
      const regularMass = Liturgy(
        id: 'lit-reg',
        type: 'mass',
        nameAr: 'قداس الأحد المعتاد',
        nameEn: 'Regular Sunday Liturgy',
        weekday: 7,
        start: '07:00',
        end: '09:00',
      );
      final futureMass = Liturgy(
        id: 'lit-hw',
        type: 'mass',
        nameAr: 'قداس خميس العهد',
        nameEn: 'Covenant Thursday Mass',
        seasonKey: 'holy_week',
        date: DateTime.utc(2027, 4, 29),
        start: '08:00',
        end: '12:00',
      );

      final input = SiteSearchInput(
        now: now,
        seasons: [futureHolyWeek, kiahk],
        liturgies: [futureMass, regularMass, kiahkMass],
      );

      // Searching season name "كيهك" finds both the active season header and its seasonal service.
      final bySeasonName = searchSite('كيهك', input).expand((g) => g.items).map((r) => r.id).toList();
      expect(bySeasonName, containsAll(['season-kiahk-2027', 'lit-kiahk']));

      // Searching "قداس" returns active Kiahk service first, regular weekly continuing second, future season last.
      final massHits = searchSite('قداس', input).expand((g) => g.items).toList();
      final massIds = [for (final h in massHits) h.id];
      expect(massIds, containsAll(['lit-kiahk', 'lit-reg', 'lit-hw']));
      expect(massIds.indexOf('lit-kiahk'), lessThan(massIds.indexOf('lit-reg')));
      expect(massIds.indexOf('lit-reg'), lessThan(massIds.indexOf('lit-hw')));

      final kiahkHit = massHits.firstWhere((r) => r.id == 'lit-kiahk');
      final regHit = massHits.firstWhere((r) => r.id == 'lit-reg');
      final futureHit = massHits.firstWhere((r) => r.id == 'lit-hw');
      expect(kiahkHit.subtitleAr, contains('كيهك'));
      expect(kiahkHit.subtitleEn, contains('Active season'));
      expect(regHit.subtitleEn, contains('Weekly schedule'));
      expect(futureHit.subtitleEn, contains('Upcoming'));
    });

    test('weekday-shift fast suppresses replaced weekdays from search while keeping continuing weekend masses', () {
      final now = CairoTime.at(2027, 3, 10, 10 * 60); // Wednesday inside Lent
      final lent = Season(
        id: 'lent-2027',
        key: 'great_lent',
        nameAr: 'الصوم الكبير',
        nameEn: 'Great Lent',
        startsAt: CairoTime.at(2027, 2, 16),
        endsAt: CairoTime.at(2027, 4, 18),
        replacesRegular: false,
        replaceWeekdays: const [1, 2, 3, 4, 5],
        active: true,
      );
      const lentWed = Liturgy(
        id: 'lent-wed',
        type: 'mass',
        nameAr: 'قداس الصوم الكبير',
        nameEn: 'Lent Mass',
        seasonKey: 'great_lent',
        weekday: 3,
        start: '12:00',
        end: '14:30',
      );
      const regWed = Liturgy(
        id: 'reg-wed',
        type: 'mass',
        nameAr: 'قداس الأربعاء المعتاد',
        nameEn: 'Regular Wednesday Mass',
        weekday: 3,
        start: '07:00',
        end: '09:00',
      );
      const regSun = Liturgy(
        id: 'reg-sun',
        type: 'mass',
        nameAr: 'قداس الأحد المعتاد',
        nameEn: 'Regular Sunday Mass',
        weekday: 7,
        start: '07:00',
        end: '09:00',
      );

      final ids = searchSite(
        'قداس',
        SiteSearchInput(now: now, seasons: [lent], liturgies: const [regWed, regSun, lentWed]),
      ).expand((g) => g.items).map((r) => r.id).toList();

      expect(ids, containsAll(['lent-wed', 'reg-sun']));
      expect(ids, isNot(contains('reg-wed')));
    });

    test('full-pause season omits regular weekly masses from search', () {
      final now = CairoTime.at(2027, 4, 28, 10 * 60);
      final holyWeek = Season(
        id: 'hw-2027',
        key: 'holy_week',
        nameAr: 'أسبوع الآلام',
        nameEn: 'Holy Week',
        startsAt: CairoTime.at(2027, 4, 25),
        endsAt: CairoTime.at(2027, 5, 2),
        replacesRegular: true,
        active: true,
      );
      const pascha = Liturgy(
        id: 'pascha-1',
        type: 'praise',
        nameAr: 'بصخة يوم الأربعاء',
        nameEn: 'Wednesday Pascha',
        seasonKey: 'holy_week',
        weekday: 3,
        start: '18:00',
        end: '20:00',
      );
      const regSun = Liturgy(
        id: 'reg-sun',
        type: 'mass',
        nameAr: 'قداس الأحد المعتاد',
        nameEn: 'Regular Sunday Mass',
        weekday: 7,
        start: '07:00',
        end: '09:00',
      );

      final ids = searchSite(
        'قداس',
        SiteSearchInput(now: now, seasons: [holyWeek], liturgies: const [regSun, pascha]),
      ).expand((g) => g.items).map((r) => r.id).toList();

      expect(ids, isNot(contains('reg-sun')));
    });

    test('unbounded weekday-shift season with only a dated prayer does not suppress regular weekly liturgy', () {
      final now = CairoTime.at(2027, 3, 10, 10 * 60); // Wednesday
      const season = Season(
        id: 'unbounded-ws',
        key: 'ws_key',
        nameAr: 'صوم خاص',
        nameEn: 'Special Fast',
        active: true,
        replacesRegular: false,
        replaceWeekdays: [3],
      );
      final datedPast = Liturgy(
        id: 'ws-past',
        type: 'mass',
        nameAr: 'قداس خاص سابق',
        nameEn: 'Past Special Mass',
        seasonKey: 'ws_key',
        date: CairoTime.at(2027, 3, 3), // Past Wednesday
        start: '08:00',
        end: '10:00',
      );
      const regWed = Liturgy(
        id: 'reg-wed',
        type: 'mass',
        nameAr: 'قداس الأربعاء المعتاد',
        nameEn: 'Regular Wednesday Mass',
        weekday: 3,
        start: '07:00',
        end: '09:00',
      );

      final ids = searchSite(
        'قداس',
        SiteSearchInput(now: now, seasons: const [season], liturgies: [regWed, datedPast]),
      ).expand((g) => g.items).map((r) => r.id).toList();

      expect(ids, contains('reg-wed'));
    });

    test('ended-today season is labeled ended rather than upcoming in search results', () {
      final now = CairoTime.at(2027, 4, 28, 16 * 60);
      final endedToday = Season(
        id: 'ended-today',
        key: 'ended_key',
        nameAr: 'موسم ينتهي اليوم',
        nameEn: 'Season Ending Today',
        startsAt: CairoTime.at(2027, 4, 27, 0),
        endsAt: CairoTime.at(2027, 4, 28, 12 * 60),
        active: true,
        announceUpcoming: true,
      );
      final todayPrayer = Liturgy(
        id: 'ended-prayer',
        type: 'mass',
        nameAr: 'قداس الصباح',
        nameEn: 'Morning Ended Prayer',
        seasonKey: 'ended_key',
        date: CairoTime.at(2027, 4, 28),
        start: '08:00',
        end: '10:00',
      );

      final hits = searchSite(
        'Ended',
        SiteSearchInput(now: now, seasons: [endedToday], liturgies: [todayPrayer]),
      ).expand((g) => g.items).toList();

      final seasonHit = hits.firstWhere((r) => r.id == 'season-ended-today');
      final prayerHit = hits.firstWhere((r) => r.id == 'ended-prayer');
      expect(seasonHit.subtitleEn, contains('Ended season'));
      expect(seasonHit.subtitleAr, contains('موسم انتهى'));
      expect(seasonHit.subtitleEn, isNot(contains('Upcoming season')));
      expect(prayerHit.subtitleEn, contains('Ended season'));
      expect(prayerHit.subtitleEn, isNot(contains('Upcoming season')));
    });

    test('active undated season claims shared liturgy ID before an earlier-listed future season', () {
      final now = CairoTime.at(2027, 5, 10, 10 * 60);
      final upcoming = Season(
        id: 's-future',
        key: 'shared_key',
        nameAr: 'نهضة قادمة',
        nameEn: 'Future Revival',
        startsAt: CairoTime.at(2027, 5, 20, 0),
        endsAt: CairoTime.at(2027, 5, 25, 0),
        active: true,
        announceUpcoming: true,
      );
      const activeUndated = Season(
        id: 's-active',
        key: 'shared_key',
        nameAr: 'نهضة حالية',
        nameEn: 'Current Revival',
        active: true,
      );
      const sharedPrayer = Liturgy(
        id: 'shared-liturgy',
        type: 'praise',
        nameAr: 'تسبحة مشتركة',
        nameEn: 'Shared Praise Service',
        seasonKey: 'shared_key',
        weekday: 1, // Monday (2027-05-10 is Monday)
        start: '18:00',
        end: '20:00',
      );

      final hits = searchSite(
        'Shared Praise',
        SiteSearchInput(now: now, seasons: [upcoming, activeUndated], liturgies: const [sharedPrayer]),
      ).expand((g) => g.items).toList();

      final hit = hits.singleWhere((r) => r.id == 'shared-liturgy');
      expect(hit.subtitleEn, contains('Active season'));
      expect(hit.subtitleEn, isNot(contains('Upcoming season')));
    });

    test('parent-blocked section custom page and preset-paused custom targets are excluded from search', () {
      final now = DateTime.utc(2027, 4, 15, 10);
      final presetFeatures = FeatureSettings(
        seasonPreset: SeasonPreset(
          seasonId: 'hw',
          seasonKey: 'holy_week',
          appliedAt: DateTime.utc(2027, 4, 10),
          startsAt: DateTime.utc(2027, 4, 14),
          endsAt: DateTime.utc(2027, 4, 20),
          options: const [PresetOption.hideMeetings],
          isStaged: true,
        ),
      );
      const hiddenParentPage = CustomPage(
        id: 'pg-meetings',
        slug: 'meetings-guide',
        titleAr: 'دليل الاجتماعات المخفي',
        titleEn: 'Meetings Hidden Guide',
        placement: PagePlacements.section,
        categoryId: BuiltInSections.meetings,
      );
      const visibleStandAlonePage = CustomPage(
        id: 'pg-open',
        slug: 'open-guide',
        titleAr: 'دليل مفتوح',
        titleEn: 'Open Standalone Guide',
        placement: PagePlacements.link,
      );
      const hiddenCatPage = CustomPage(
        id: 'pg-cat-hidden',
        slug: 'cat-hidden-guide',
        titleAr: 'دليل قسم مخفي',
        titleEn: 'Hidden Category Guide',
        placement: PagePlacements.section,
        categoryId: 'cat-off',
      );
      const hiddenCat = CustomCategory(
        id: 'cat-off',
        slug: 'hidden-cat',
        nameAr: 'قسم متوقف',
        nameEn: 'Hidden Cat',
        visible: false,
      );

      final hits = searchSite(
        'Guide',
        SiteSearchInput(
          now: now,
          features: presetFeatures,
          categories: const [hiddenCat],
          pages: const [hiddenParentPage, visibleStandAlonePage, hiddenCatPage],
        ),
      ).expand((g) => g.items).map((r) => r.id).toList();

      expect(hits, ['pg-open']);
    });

    test('replaceWeekdays season suppresses regular occurrences inside window while keeping occurrences starting outside it', () {
      final now = CairoTime.at(2027, 4, 14, 10 * 60); // Wednesday 10:00
      final morningShift = Season(
        id: 'wed-morning',
        key: 'wed_morning',
        nameAr: 'صلاة صباحية',
        nameEn: 'Morning Shift',
        startsAt: CairoTime.at(2027, 4, 14, 9 * 60),
        endsAt: CairoTime.at(2027, 4, 14, 12 * 60),
        replacesRegular: false,
        replaceWeekdays: const [3],
        active: true,
      );
      const seasonalWed = Liturgy(
        id: 'seas-wed-11',
        type: 'mass',
        nameAr: 'قداس موسمي 11',
        nameEn: 'Seasonal 11 Mass',
        seasonKey: 'wed_morning',
        weekday: 3,
        start: '11:00',
        end: '12:00',
      );
      const regWedIn = Liturgy(
        id: 'reg-wed-10',
        type: 'mass',
        nameAr: 'قداس الأربعاء 10',
        nameEn: 'Regular 10 Mass',
        weekday: 3,
        start: '10:00',
        end: '11:30',
      );
      const regWedOut = Liturgy(
        id: 'reg-wed-18',
        type: 'mass',
        nameAr: 'قداس الأربعاء المسائي 18',
        nameEn: 'Regular 18 Mass',
        weekday: 3,
        start: '18:00',
        end: '20:00',
      );

      final ids = searchSite(
        'قداس',
        SiteSearchInput(
          now: now,
          seasons: [morningShift],
          liturgies: const [seasonalWed, regWedIn, regWedOut],
        ),
      ).expand((g) => g.items).map((r) => r.id).toList();

      expect(ids, containsAll(['seas-wed-11', 'reg-wed-18']));
      expect(ids, isNot(contains('reg-wed-10')));
    });

    test('replaceWeekdays season excludes regular occurrences superseded by overnight seasonal carryover while keeping outside-window services that run', () {
      final now = CairoTime.at(2027, 4, 14, 23 * 60); // Wednesday 23:00
      final vigilSeason = Season(
        id: 'wed-vigil',
        key: 'wed_vigil',
        nameAr: 'سهرة الأربعاء',
        nameEn: 'Wednesday Vigil',
        startsAt: CairoTime.at(2027, 4, 14, 22 * 60),
        endsAt: CairoTime.at(2027, 4, 15, 30), // Thursday 00:30
        replacesRegular: false,
        replaceWeekdays: const [3, 4],
        active: true,
      );
      const wedOvernight = Liturgy(
        id: 'seas-wed-vigil',
        type: 'praise',
        nameAr: 'سهرة ليلية',
        nameEn: 'Overnight Vigil',
        seasonKey: 'wed_vigil',
        weekday: 3,
        start: '23:00',
        end: '03:00',
      );
      const regThuOverlapped = Liturgy(
        id: 'reg-thu-01',
        type: 'mass',
        nameAr: 'قداس الخميس المبكر',
        nameEn: 'Early Thursday Mass',
        weekday: 4,
        start: '01:00',
        end: '02:00',
      );
      const regThuLater = Liturgy(
        id: 'reg-thu-05',
        type: 'mass',
        nameAr: 'قداس الخميس الصباحي',
        nameEn: 'Morning Thursday Mass',
        weekday: 4,
        start: '05:00',
        end: '07:00',
      );

      final ids = searchSite(
        'الخميس',
        SiteSearchInput(
          now: now,
          seasons: [vigilSeason],
          liturgies: const [wedOvernight, regThuOverlapped, regThuLater],
        ),
      ).expand((g) => g.items).map((r) => r.id).toList();

      expect(ids, contains('reg-thu-05'));
      expect(ids, isNot(contains('reg-thu-01')));
    });

    test('announced not-yet-started season real service hides active sample overnight carryover without dropping regular mass early', () {
      final now = CairoTime.at(2027, 4, 14, 22 * 60); // Wednesday 22:00
      final activeSampleSeason = Season(
        id: 'season-a',
        key: 'season_a',
        nameAr: 'نهضة أ',
        nameEn: 'Season A',
        startsAt: CairoTime.at(2027, 4, 14, 20 * 60),
        endsAt: CairoTime.at(2027, 4, 16, 0),
        replacesRegular: false,
        active: true,
      );
      final upcomingRealSeason = Season(
        id: 'season-b',
        key: 'season_b',
        nameAr: 'نهضة ب',
        nameEn: 'Season B',
        startsAt: CairoTime.at(2027, 4, 14, 22 * 60 + 30),
        endsAt: CairoTime.at(2027, 4, 15, 10 * 60),
        replacesRegular: false,
        announceUpcoming: true,
        active: true,
      );
      const wedSampleVigil = Liturgy(
        id: 'samp-wed-vigil',
        type: 'praise',
        nameAr: 'سهرة عينة',
        nameEn: 'Sample Vigil',
        seasonKey: 'season_a',
        weekday: 3,
        start: '23:00',
        end: '03:00',
        sample: true,
      );
      const wedRealPraise = Liturgy(
        id: 'real-wed-23',
        type: 'praise',
        nameAr: 'تسبحة فعلية',
        nameEn: 'Real Wed Praise',
        seasonKey: 'season_b',
        weekday: 3,
        start: '23:00',
        end: '23:30',
        sample: false,
      );
      const thuRealMass = Liturgy(
        id: 'real-thu-08',
        type: 'mass',
        nameAr: 'قداس موسمي 8',
        nameEn: 'Seasonal Thu 8 Mass',
        seasonKey: 'season_b',
        weekday: 4,
        start: '08:00',
        end: '09:30',
        sample: false,
      );
      const regThuSampleMass = Liturgy(
        id: 'reg-thu-01',
        type: 'mass',
        nameAr: 'قداس الخميس المبكر',
        nameEn: 'Early Thursday Mass',
        weekday: 4,
        start: '01:00',
        end: '02:00',
        sample: true,
      );
      const regThuDayMass = Liturgy(
        id: 'reg-thu-08',
        type: 'mass',
        nameAr: 'قداس الخميس الصباحي',
        nameEn: 'Morning Thursday Mass',
        weekday: 4,
        start: '08:00',
        end: '09:30',
        sample: false,
      );

      final ids = searchSite(
        'الخميس',
        SiteSearchInput(
          now: now,
          seasons: [activeSampleSeason, upcomingRealSeason],
          liturgies: const [wedSampleVigil, wedRealPraise, thuRealMass, regThuSampleMass, regThuDayMass],
        ),
      ).expand((g) => g.items).map((r) => r.id).toList();

      expect(ids, containsAll(['reg-thu-01', 'reg-thu-08']));
    });

    test('prior-day ended season real service still hides active sample overnight carryover at early morning search time', () {
      final now = CairoTime.at(2027, 4, 15, 1 * 60 + 30); // Thursday 01:30
      final activeSampleSeason = Season(
        id: 'season-a',
        key: 'season_a',
        nameAr: 'نهضة أ',
        nameEn: 'Season A',
        startsAt: CairoTime.at(2027, 4, 14, 20 * 60),
        endsAt: CairoTime.at(2027, 4, 16, 0),
        replacesRegular: false,
        active: true,
      );
      final endedRealSeason = Season(
        id: 'season-b',
        key: 'season_b',
        nameAr: 'نهضة ب',
        nameEn: 'Season B',
        startsAt: CairoTime.at(2027, 4, 14, 22 * 60 + 30),
        endsAt: CairoTime.at(2027, 4, 14, 23 * 60 + 45),
        replacesRegular: false,
        announceUpcoming: false,
        active: true,
      );
      const wedSampleVigil = Liturgy(
        id: 'samp-wed-vigil',
        type: 'praise',
        nameAr: 'سهرة عينة',
        nameEn: 'Sample Vigil',
        seasonKey: 'season_a',
        weekday: 3,
        start: '23:00',
        end: '03:00',
        sample: true,
      );
      const wedRealPraise = Liturgy(
        id: 'real-wed-23',
        type: 'praise',
        nameAr: 'تسبحة فعلية',
        nameEn: 'Real Wed Praise',
        seasonKey: 'season_b',
        weekday: 3,
        start: '23:00',
        end: '23:30',
        sample: false,
      );
      const regThuSampleMass = Liturgy(
        id: 'reg-thu-01',
        type: 'mass',
        nameAr: 'قداس الخميس المبكر',
        nameEn: 'Early Thursday Mass',
        weekday: 4,
        start: '01:00',
        end: '02:00',
        sample: true,
      );

      final ids = searchSite(
        'الخميس',
        SiteSearchInput(
          now: now,
          seasons: [activeSampleSeason, endedRealSeason],
          liturgies: const [wedSampleVigil, wedRealPraise, regThuSampleMass],
        ),
      ).expand((g) => g.items).map((r) => r.id).toList();

      expect(ids, contains('reg-thu-01'));
    });
  });
}

SearchResult _singlePageHit(String q, List<CustomPage> pages) =>
    searchSite(q, SiteSearchInput(pages: pages)).single.items.single;

void _testListBlockIndexing() {
  final pages = [
    CustomPage(
      id: 'pg-list', slug: 'guidelines', titleAr: 'إرشادات الخدمة',
      blocks: [
        PageBlock.list(style: ListStyles.bullet, items: const [(ar: 'إحضار الكتاب المقدس', en: 'Bring the Holy Bible')]),
        PageBlock.list(style: ListStyles.numbered, items: const [(ar: 'الحضور قبل الموعد', en: 'Arrive before start')]),
      ],
    ),
  ];
  for (final q in ['bullet', 'numbered', 'num']) {
    expect(searchSite(q, SiteSearchInput(pages: pages)), isEmpty, reason: 'query=$q');
  }
  final arHit = _singlePageHit('الكتاب المقدس', pages);
  expect(arHit.matchSnippetAr, startsWith('تطابق في محتوى الصفحة:'));
  expect(arHit.matchSnippetEn, startsWith('Matched in page content:'));
  expect(_singlePageHit('Arrive before', pages).matchSnippetEn, startsWith('Matched in page content:'));

  final literalPage = [
    CustomPage(id: 'pg-lit', slug: 'notes', titleAr: 'ملاحظات', blocks: [
      PageBlock.list(style: ListStyles.numbered, items: const [(ar: 'نقطة bullet مهمة', en: 'Important bullet note')]),
    ]),
  ];
  expect(_singlePageHit('bullet', literalPage).matchSnippetAr, startsWith('تطابق في محتوى الصفحة:'));
  expect(_singlePageHit('bullet', literalPage).matchSnippetEn, startsWith('Matched in page content:'));
}

void _testDonationBlockIndexing() {
  final packed = [
    CustomPage(id: 'pg-don-packed', slug: 'give-packed', titleAr: 'التبرعات', blocks: [
      PageBlock.donation((
        bank: 'البنك الأهلي المصري', account: '100200300400', iban: 'EG380019000500000000263180002',
        instapay: 'church.pack@instapay', wallet: '01200011223',
        notesAr: 'لخدمة إخوة الرب', notesEn: 'For charity ministry', warningAr: 'التحويل الرسمي فقط', warningEn: 'Official transfers only',
      )),
    ]),
  ];
  for (final q in ['الأهلي', '100200300400', 'EG380019000500000000263180002']) {
    expect(_singlePageHit(q, packed).matchSnippetAr, startsWith('تطابق في بيانات الحساب:'), reason: q);
    expect(_singlePageHit(q, packed).matchSnippetEn, startsWith('Matched in account:'), reason: q);
  }
  expect(_singlePageHit('church.pack@instapay', packed).matchSnippetAr, startsWith('تطابق في إنستاباي:'));
  expect(_singlePageHit('church.pack@instapay', packed).matchSnippetEn, startsWith('Matched in InstaPay:'));
  expect(_singlePageHit('01200011223', packed).matchSnippetAr, startsWith('تطابق في المحفظة:'));
  expect(_singlePageHit('01200011223', packed).matchSnippetEn, startsWith('Matched in wallet:'));

  const legacy = [
    CustomPage(id: 'pg-don-legacy', slug: 'give-legacy', titleAr: 'تبرع قديم', blocks: [
      PageBlock(type: BlockTypes.donation, account: '555666777888', instapay: ' legacy@instapay ', wallet: ' 01099887766 '),
      PageBlock(type: BlockTypes.donation, account: '111222', instapay: '   ', wallet: '   '),
    ]),
  ];
  expect(_singlePageHit('555666777888', legacy).matchSnippetEn, startsWith('Matched in account:'));
  expect(_singlePageHit('legacy@instapay', legacy).matchSnippetEn, startsWith('Matched in InstaPay:'));
  expect(_singlePageHit('01099887766', legacy).matchSnippetEn, startsWith('Matched in wallet:'));
  expect(_singlePageHit('111222', legacy).matchSnippetEn, startsWith('Matched in account:'));
}

void _testNonDonationStrayFields() {
  const pages = [
    CustomPage(id: 'pg-stray', slug: 'stray-fields', titleAr: 'صفحة عامة', blocks: [
      PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة تعريفية', account: '999888777', instapay: 'stray@instapay', wallet: '01511122233'),
      PageBlock(type: BlockTypes.details, textAr: 'سؤال\u001eإجابة', account: '444333222', instapay: 'details@instapay', wallet: '01144455566'),
    ]),
  ];
  for (final q in ['999888777', 'stray@instapay', '01511122233', '444333222', 'details@instapay', '01144455566']) {
    expect(searchSite(q, const SiteSearchInput(pages: pages)), isEmpty, reason: 'query=$q');
  }
  expect(_singlePageHit('فقرة تعريفية', pages).matchSnippetAr, startsWith('تطابق في محتوى الصفحة:'));
}

Future<void> _enterDebouncedQuery(WidgetTester tester, String value) async {
  await tester.enterText(find.byKey(const Key('site-search-field')), value);
  await tester.pump(const Duration(milliseconds: 300));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

List<({String uri, bool replace})> _recordNavigationUpdates() {
  final updates = <({String uri, bool replace})>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(SystemChannels.navigation, (call) async {
    if (call.method == 'routeInformationUpdated') {
      final args = call.arguments as Map<Object?, Object?>;
      updates.add((
        uri: (args['uri'] ?? args['location']).toString(),
        replace: args['replace'] == true,
      ));
    }
    return null;
  });
  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.navigation, null);
  });
  return updates;
}

class _FixedLocale extends LocaleNotifier {
  final Locale locale;
  _FixedLocale(this.locale);
  @override
  Locale build() => locale;
}

class _SearchSeedRepo extends SeedRepository {
  _SearchSeedRepo(super.seed);

  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      collection == 'meetings'
          ? Stream.value(const [
              Meeting(
                id: 'search-youth',
                stage: 'youth',
                nameAr: 'اجتماع تجربة',
                nameEn: 'ZZYouthUnique meeting',
              ),
            ] as List<T>)
          : super.watchCollection(collection, fromMap, sort: sort);
}

class _ControllableSearchRepo extends SeedRepository {
  final Stream<FeatureSettings> Function()? featuresStream;
  final Stream<List<Liturgy>> Function()? liturgiesStream;
  final Stream<List<Season>> Function()? seasonsStream;
  final Stream<List<Meeting>> Function()? meetingsStream;
  final Stream<List<Activity>> Function()? activitiesStream;
  final Stream<List<CustomCategory>> Function()? categoriesStream;
  final Stream<List<CategoryEntry>> Function()? entriesStream;
  final Stream<List<CustomPage>> Function()? pagesStream;

  _ControllableSearchRepo(
    super.seed, {
    this.featuresStream,
    this.liturgiesStream,
    this.seasonsStream,
    this.meetingsStream,
    this.activitiesStream,
    this.categoriesStream,
    this.entriesStream,
    this.pagesStream,
  });

  @override
  Stream<FeatureSettings> features() => featuresStream?.call() ?? super.features();

  @override
  Stream<List<Liturgy>> liturgies() => liturgiesStream?.call() ?? super.liturgies();

  @override
  Stream<List<Season>> seasons() => seasonsStream?.call() ?? super.seasons();

  @override
  Stream<List<T>> watchCollection<T>(
    String collection,
    T Function(String id, Map<String, dynamic> data) fromMap, {
    int Function(T a, T b)? sort,
  }) =>
      switch (collection) {
        'meetings' when meetingsStream != null => meetingsStream!() as Stream<List<T>>,
        'activities' when activitiesStream != null => activitiesStream!() as Stream<List<T>>,
        _ => super.watchCollection(collection, fromMap, sort: sort),
      };

  @override
  Stream<List<CustomCategory>> categories() => categoriesStream?.call() ?? super.categories();

  @override
  Stream<List<CategoryEntry>> entries() => entriesStream?.call() ?? super.entries();

  @override
  Stream<List<CustomPage>> pages() => pagesStream?.call() ?? super.pages();
}
