import 'dart:async';

import 'package:church_portal/core/document_lang.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/news_archive_service.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/pages/custom_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:church_portal/ui/pages/news_page.dart';
import 'package:church_portal/ui/widgets/cards.dart';
import 'package:church_portal/ui/widgets/ics_download.dart' show debugOnIcsDownload;
import 'package:church_portal/ui/widgets/remind_me.dart' show RemindMeButton, debugCalendarIsWeb;
import 'package:church_portal/ui/widgets/today_widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

final _now = CairoTime.at(2026, 6, 15, 12 * 60);

final _livePage = CustomPage(
  id: 'p-live',
  slug: 'live-page',
  titleAr: 'صفحة متاحة',
  titleEn: 'Live Page',
  startsAt: CairoTime.at(2026, 6, 1),
  endsAt: CairoTime.at(2026, 6, 30),
);
const _hiddenPage = CustomPage(id: 'p-hidden', slug: 'hidden-page', titleAr: 'صفحة مخفية', visible: false);
final _futurePage = CustomPage(
  id: 'p-future',
  slug: 'future-page',
  titleAr: 'صفحة قادمة',
  startsAt: CairoTime.at(2026, 7, 1),
);
final _expiredPage = CustomPage(
  id: 'p-expired',
  slug: 'expired-page',
  titleAr: 'صفحة منتهية',
  endsAt: CairoTime.at(2026, 6, 10),
);
const _renamedPage = CustomPage(id: 'p-renamed', slug: 'new-slug', titleAr: 'صفحة معاد تسميتها');

const _liveCategory = CustomCategory(id: 'c-live', slug: 'live-cat', nameAr: 'قسم متاح', nameEn: 'Live Section');
const _sectionPageCategory =
    CustomCategory(id: 'c-page', slug: 'page-cat', nameAr: 'قسم بصفحة', nameEn: 'Page Section');
const _emptyCategory = CustomCategory(id: 'c-empty', slug: 'empty-cat', nameAr: 'قسم فارغ', nameEn: 'Empty Section');
const _hiddenCategory = CustomCategory(id: 'c-hidden', slug: 'hidden-cat', nameAr: 'قسم مخفي', visible: false);
const _renamedCategory = CustomCategory(id: 'c-renamed', slug: 'new-cat', nameAr: 'قسم جديد');

final _liveEntry = CategoryEntry(
  id: 'e-live',
  categoryId: _liveCategory.id,
  titleAr: 'عنصر متاح',
  titleEn: 'Live Entry',
  startsAt: CairoTime.at(2026, 6, 1),
  endsAt: CairoTime.at(2026, 6, 30),
);
final _futureEntry = CategoryEntry(
  id: 'e-future',
  categoryId: _emptyCategory.id,
  titleAr: 'عنصر قادم',
  titleEn: 'Future Entry',
  startsAt: CairoTime.at(2026, 7, 1),
);
const _hiddenEntry = CategoryEntry(
  id: 'e-hidden',
  categoryId: 'c-empty',
  titleAr: 'عنصر مخفي',
  titleEn: 'Hidden Entry',
  visible: false,
);
final _liveSectionPage = CustomPage(
  id: 'p-sec-live',
  slug: 'sec-live-page',
  titleAr: 'صفحة قسم',
  titleEn: 'Section Page',
  placement: PagePlacements.section,
  categoryId: _sectionPageCategory.id,
  startsAt: CairoTime.at(2026, 6, 1),
  endsAt: CairoTime.at(2026, 6, 30),
);

final _allRawPages = [_livePage, _liveSectionPage, _hiddenPage, _futurePage, _expiredPage, _renamedPage];
const _allRawCategories = [_liveCategory, _sectionPageCategory, _emptyCategory, _hiddenCategory, _renamedCategory];
final _allRawEntries = [_liveEntry, _futureEntry, _hiddenEntry];

Alert _alert(String id, String? link, {DateTime? startsAt, DateTime? endsAt}) => Alert(
      id: id,
      titleAr: 'إعلان $id',
      titleEn: 'Alert $id',
      bodyAr: 'تفاصيل $id',
      bodyEn: 'Body $id',
      active: endsAt == null,
      startsAt: startsAt,
      endsAt: endsAt,
      link: link,
    );

class _NewsRepo extends SeedRepository implements NewsArchiveService {
  final List<Alert> items;
  _NewsRepo(this.items) : super(SeedData(const {}));

  @override
  Future<NewsArchivePage> newsArchivePage({int limit = newsArchivePageSize, Object? startAfter}) async =>
      NewsArchivePage(items: items, lastDoc: null, hasMore: false);
}

DayEvent _dayEvent(String id, String link) => DayEvent(
      id: id,
      titleAr: 'حدث $id',
      titleEn: 'Event $id',
      date: CairoTime.at(2026, 6, 15),
      endDate: CairoTime.at(2026, 6, 15),
      start: '18:00',
      end: '20:00',
      link: link,
    );

GoRouter _testRouter(Widget child, void Function(String) onRoute, {bool scroll = true}) => GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, _) => Scaffold(body: scroll ? SingleChildScrollView(child: child) : child)),
        GoRoute(
          path: '/news',
          builder: (_, s) {
            onRoute(s.uri.toString());
            return const Scaffold(body: Text('Dest:/news'));
          },
        ),
        GoRoute(
          path: '/church-activities',
          builder: (_, s) {
            onRoute(s.uri.toString());
            return const Scaffold(body: Text('Dest:/church-activities'));
          },
        ),
        GoRoute(
          path: '/page/:slug',
          builder: (_, s) {
            onRoute(s.uri.toString());
            return Scaffold(body: Text('Dest:${s.uri}'));
          },
        ),
        GoRoute(
          path: '/section/:slug',
          builder: (_, s) {
            onRoute(s.uri.toString());
            return Scaffold(body: Text('Dest:${s.uri}'));
          },
        ),
      ],
    );

Future<void> _pumpRouted(
  WidgetTester tester,
  Widget child, {
  ContentRepository? repo,
  FeatureSettings features = FeatureSettings.defaults,
  List<Override> overrides = const [],
  Locale locale = const Locale('ar'),
  void Function(String)? onRoute,
  bool scroll = true,
}) async {
  final router = _testRouter(child, onRoute ?? (_) {}, scroll: scroll);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(repo ?? SeedRepository(SeedData(const {}))),
        connectivityProvider.overrideWith((_) => Stream.value(true)),
        nowProvider.overrideWithValue(AsyncData(_now)),
        featuresProvider.overrideWithValue(features),
        ...overrides,
      ],
      child: MaterialApp.router(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(locale),
        routerConfig: router,
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  await tester.pump();
}

Future<String> _captureClipboard(WidgetTester tester, Finder button) async {
  var copied = '';
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copied = ((call.arguments as Map)['text'] as String?) ?? '';
    }
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  await tester.tap(button);
  await tester.pump();
  return copied;
}

Future<String> _captureTopEventIcs(WidgetTester tester) async {
  String? captured;
  debugCalendarIsWeb = true;
  debugOnIcsDownload = (content, _) => captured = content;
  addTearDown(() {
    debugCalendarIsWeb = null;
    debugOnIcsDownload = null;
  });
  await tester.longPress(find.byKey(const Key('topEventCard')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(find.byKey(const Key('cardMenuAddToCalendar')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  return captured ?? '';
}

void main() {
  setUpAll(() async {
    await preloadEventCardMenuForTest();
    await RemindMeButton.preloadSheetForTest();
  });

  group('Domain: /news canonicalization & customLinkTargets', () {
    test('resolvePublicLink handles /news enabled/disabled and preserves query', () {
      const alertsOff = FeatureSettings(sections: {Sections.alerts: false});
      expect(
        {
          'canon': canonicalRoute('/news/'),
          'enabled': resolvePublicLink('/news', features: FeatureSettings.defaults),
          'query': resolvePublicLink('/news?filter=past', features: FeatureSettings.defaults),
          'disabled': resolvePublicLink('/news', features: alertsOff),
        },
        {
          'canon': '/news',
          'enabled': '/news',
          'query': '/news?filter=past',
          'disabled': null,
        },
      );
    });

    test('customLinkTargets detects /page/ and /section/ only for valid custom targets', () {
      expect(
        {
          'empty': customLinkTargets(const [null, '', '/news', '/mass-schedule', 'https://example.org']),
          'donationsAlias': customLinkTargets(const ['/page/donations', '/page/Bad_Slug', '/admin']),
          'pageOnly': customLinkTargets(const ['/page/live-page?tab=1']),
          'catOnly': customLinkTargets(const ['/section/live-cat/']),
          'both': customLinkTargets(const ['/page/live-page', '/section/live-cat']),
        },
        {
          'empty': (pages: false, categories: false),
          'donationsAlias': (pages: false, categories: false),
          'pageOnly': (pages: true, categories: false),
          'catOnly': (pages: false, categories: true),
          'both': (pages: true, categories: true),
        },
      );
    });
  });

  group('SiteSearch: _alertRoute & _indexAlerts custom target gating', () {
    String alertRouteFor(String? link, {FeatureSettings features = FeatureSettings.defaults}) {
      final index = SearchIndex(SiteSearchInput(
        features: features,
        now: _now,
        alerts: [_alert('a1', link)],
        pages: _allRawPages,
        categories: _allRawCategories,
        entries: _allRawEntries,
      ));
      final groups = index.query('Alert a1');
      return groups.single.items.single.route;
    }

    test('routes live custom targets, /news, and aliases; falls back to / for dead or empty targets', () {
      const activitiesOff = FeatureSettings(sections: {Sections.activities: false});
      const pagesOff = FeatureSettings(sections: {Sections.customPages: false});
      const catsOff = FeatureSettings(sections: {Sections.customSections: false});
      expect(
        {
          'livePage': alertRouteFor('/page/live-page?tab=2'),
          'liveCat': alertRouteFor('/section/live-cat/'),
          'pageCat': alertRouteFor('/section/page-cat'),
          'pageCatWithPagesOff': alertRouteFor('/section/page-cat', features: pagesOff),
          'emptyCat': alertRouteFor('/section/empty-cat'),
          'news': alertRouteFor('/news'),
          'alias': alertRouteFor('/activities'),
          'aliasOff': alertRouteFor('/activities', features: activitiesOff),
          'hiddenPage': alertRouteFor('/page/hidden-page'),
          'deletedPage': alertRouteFor('/page/deleted-page'),
          'renamedPage': alertRouteFor('/page/old-slug'),
          'futurePage': alertRouteFor('/page/future-page'),
          'expiredPage': alertRouteFor('/page/expired-page'),
          'pagesOff': alertRouteFor('/page/live-page', features: pagesOff),
          'hiddenCat': alertRouteFor('/section/hidden-cat'),
          'deletedCat': alertRouteFor('/section/deleted-cat'),
          'renamedCat': alertRouteFor('/section/old-cat'),
          'catsOff': alertRouteFor('/section/live-cat', features: catsOff),
          'external': alertRouteFor('https://example.org/x'),
          'admin': alertRouteFor('/admin'),
          'unknown': alertRouteFor('/clinics'),
        },
        {
          'livePage': '/page/live-page?tab=2',
          'liveCat': '/section/live-cat',
          'pageCat': '/section/page-cat',
          'pageCatWithPagesOff': '/',
          'emptyCat': '/',
          'news': '/news',
          'alias': '/church-activities',
          'aliasOff': '/',
          'hiddenPage': '/',
          'deletedPage': '/',
          'renamedPage': '/',
          'futurePage': '/',
          'expiredPage': '/',
          'pagesOff': '/',
          'hiddenCat': '/',
          'deletedCat': '/',
          'renamedCat': '/',
          'catsOff': '/',
          'external': '/',
          'admin': '/',
          'unknown': '/',
        },
      );
    });
  });

  group('AlertBanner: custom link gating, optimistic loading, RTL/LTR & zero reads', () {
    testWidgets('gates dead and empty custom pages/sections and allows live, /news, and external links',
        (tester) async {
      final results = <String, bool>{};
      final cases = <String, String>{
        'livePage': '/page/live-page',
        'liveCat': '/section/live-cat',
        'pageCat': '/section/page-cat',
        'emptyCat': '/section/empty-cat',
        'hiddenPage': '/page/hidden-page',
        'deletedPage': '/page/deleted-page',
        'renamedPage': '/page/old-slug',
        'futurePage': '/page/future-page',
        'expiredPage': '/page/expired-page',
        'hiddenCat': '/section/hidden-cat',
        'deletedCat': '/section/deleted-cat',
        'renamedCat': '/section/old-cat',
        'news': '/news',
        'external': 'https://example.org/info',
        'admin': '/admin',
      };
      for (final entry in cases.entries) {
        await _pumpRouted(
          tester,
          const AlertBanner(),
          overrides: [
            alertsProvider.overrideWith((_) => Stream.value([_alert('a1', entry.value)])),
            rawPagesProvider.overrideWith((_) => Stream.value(_allRawPages)),
            rawCategoriesProvider.overrideWith((_) => Stream.value(_allRawCategories)),
            entriesProvider.overrideWith((_) => Stream.value(_allRawEntries)),
          ],
        );
        results[entry.key] = find.text('اعرف المزيد').evaluate().isNotEmpty;
      }
      expect(results, {
        'livePage': true,
        'liveCat': true,
        'pageCat': true,
        'emptyCat': false,
        'hiddenPage': false,
        'deletedPage': false,
        'renamedPage': false,
        'futurePage': false,
        'expiredPage': false,
        'hiddenCat': false,
        'deletedCat': false,
        'renamedCat': false,
        'news': true,
        'external': true,
        'admin': false,
      });
    });

    testWidgets('preserves optimistic loading then hides dead target on data arrival', (tester) async {
      final ctrl = StreamController<List<CustomPage>>();
      addTearDown(ctrl.close);
      await _pumpRouted(
        tester,
        const AlertBanner(),
        overrides: [
          alertsProvider.overrideWith((_) => Stream.value([_alert('a1', '/page/expired-page')])),
          rawPagesProvider.overrideWith((_) => ctrl.stream),
        ],
      );
      final whileLoading = find.text('اعرف المزيد').evaluate().isNotEmpty;
      ctrl.add(_allRawPages);
      await tester.pump();
      await tester.pump();
      final afterLoad = find.text('اعرف المزيد').evaluate().isNotEmpty;
      expect({'loading': whileLoading, 'loaded': afterLoad}, {'loading': true, 'loaded': false});
    });

    testWidgets('preserves optimistic loading while entriesProvider loads, then hides empty section on arrival',
        (tester) async {
      final entriesCtrl = StreamController<List<CategoryEntry>>();
      addTearDown(entriesCtrl.close);
      await _pumpRouted(
        tester,
        const AlertBanner(),
        overrides: [
          alertsProvider.overrideWith((_) => Stream.value([_alert('a1', '/section/empty-cat')])),
          rawCategoriesProvider.overrideWith((_) => Stream.value(_allRawCategories)),
          rawPagesProvider.overrideWith((_) => Stream.value(_allRawPages)),
          entriesProvider.overrideWith((_) => entriesCtrl.stream),
        ],
      );
      final whileLoading = find.text('اعرف المزيد').evaluate().isNotEmpty;
      entriesCtrl.add(_allRawEntries);
      await tester.pump();
      await tester.pump();
      final afterLoad = find.text('اعرف المزيد').evaluate().isNotEmpty;
      expect({'loading': whileLoading, 'loaded': afterLoad}, {'loading': true, 'loaded': false});
    });

    testWidgets('navigates to canonical custom link in Arabic RTL and English LTR', (tester) async {
      final navigated = <String>[];
      await _pumpRouted(
        tester,
        const AlertBanner(),
        locale: const Locale('en'),
        onRoute: navigated.add,
        overrides: [
          alertsProvider.overrideWith((_) => Stream.value([_alert('a1', '/section/live-cat/')])),
          rawCategoriesProvider.overrideWith((_) => Stream.value(_allRawCategories)),
          entriesProvider.overrideWith((_) => Stream.value(_allRawEntries)),
          rawPagesProvider.overrideWith((_) => Stream.value(_allRawPages)),
        ],
      );
      await tester.tap(find.text('Learn more'));
      await tester.pumpAndSettle();
      expect(navigated, ['/section/live-cat']);
    });

    testWidgets('zero extra reads when displayed alerts have no custom links (even if collapsed alert has one)',
        (tester) async {
      var pagesReads = 0;
      var catsReads = 0;
      var entriesReads = 0;
      var nonEmptyReads = 0;
      await _pumpRouted(
        tester,
        const AlertBanner(),
        overrides: [
          alertsProvider.overrideWith((_) => Stream.value([
                _alert('a1', '/news'),
                _alert('a2', 'https://example.org'),
                _alert('a3', '/page/live-page'),
              ])),
          customPagesProvider.overrideWith((ref) {
            pagesReads++;
            return AsyncData([_livePage]);
          }),
          categoriesProvider.overrideWith((ref) {
            catsReads++;
            return const AsyncData([_liveCategory]);
          }),
          entriesProvider.overrideWith((ref) {
            entriesReads++;
            return Stream.value(_allRawEntries);
          }),
          publicNonEmptyCategoriesProvider.overrideWith((ref) {
            nonEmptyReads++;
            return const AsyncData([_liveCategory]);
          }),
        ],
      );
      final collapsedReads = (pages: pagesReads, cats: catsReads, entries: entriesReads, nonEmpty: nonEmptyReads);
      // Expanding reveals a3 (/page/live-page), which then subscribes to customPagesProvider only.
      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pump();
      expect(
        {
          'collapsed': collapsedReads,
          'expandedPages': pagesReads > 0,
          'expandedCats': catsReads,
          'expandedEntries': entriesReads,
          'expandedNonEmpty': nonEmptyReads,
        },
        {
          'collapsed': (pages: 0, cats: 0, entries: 0, nonEmpty: 0),
          'expandedPages': true,
          'expandedCats': 0,
          'expandedEntries': 0,
          'expandedNonEmpty': 0,
        },
      );
    });
  });

  group('NewsPage & _NewsCard: active/upcoming/past gating, RTL/LTR & zero reads', () {
    testWidgets('gates dead and empty links across active, upcoming, and archived past notices', (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final items = [
        _alert('active-live', '/page/live-page'),
        _alert('active-dead', '/page/hidden-page'),
        _alert('active-empty-cat', '/section/empty-cat'),
        _alert('upcoming-dead', '/section/deleted-cat', startsAt: CairoTime.at(2026, 7, 1)),
        _alert('past-expired', '/page/expired-page', endsAt: CairoTime.at(2026, 6, 1)),
        _alert('past-live-cat', '/section/live-cat', endsAt: CairoTime.at(2026, 6, 1)),
        _alert('past-ext', 'https://example.org/archive', endsAt: CairoTime.at(2026, 6, 1)),
      ];
      await _pumpRouted(
        tester,
        const NewsPage(),
        locale: const Locale('en'),
        scroll: false,
        repo: _NewsRepo(items),
        overrides: [
          rawPagesProvider.overrideWith((_) => Stream.value(_allRawPages)),
          rawCategoriesProvider.overrideWith((_) => Stream.value(_allRawCategories)),
          entriesProvider.overrideWith((_) => Stream.value(_allRawEntries)),
        ],
      );
      bool hasCta(String id) =>
          find.descendant(of: find.byKey(Key('newsCard-$id')), matching: find.text('Learn more')).evaluate().isNotEmpty;
      expect(
        {
          'activeLive': hasCta('active-live'),
          'activeDead': hasCta('active-dead'),
          'activeEmptyCat': hasCta('active-empty-cat'),
          'upcomingDead': hasCta('upcoming-dead'),
          'pastExpired': hasCta('past-expired'),
          'pastLiveCat': hasCta('past-live-cat'),
          'pastExt': hasCta('past-ext'),
        },
        {
          'activeLive': true,
          'activeDead': false,
          'activeEmptyCat': false,
          'upcomingDead': false,
          'pastExpired': false,
          'pastLiveCat': true,
          'pastExt': true,
        },
      );
    });

    testWidgets('zero extra reads when filtered notices have no custom links', (tester) async {
      var pagesReads = 0;
      var catsReads = 0;
      var entriesReads = 0;
      var nonEmptyReads = 0;
      await _pumpRouted(
        tester,
        const NewsPage(),
        scroll: false,
        repo: _NewsRepo([
          _alert('n1', '/news'),
          _alert('n2', 'https://example.org', endsAt: CairoTime.at(2026, 6, 1)),
        ]),
        overrides: [
          customPagesProvider.overrideWith((ref) {
            pagesReads++;
            return AsyncData([_livePage]);
          }),
          categoriesProvider.overrideWith((ref) {
            catsReads++;
            return const AsyncData([_liveCategory]);
          }),
          entriesProvider.overrideWith((ref) {
            entriesReads++;
            return Stream.value(_allRawEntries);
          }),
          publicNonEmptyCategoriesProvider.overrideWith((ref) {
            nonEmptyReads++;
            return const AsyncData([_liveCategory]);
          }),
        ],
      );
      expect(
        {'pagesReads': pagesReads, 'catsReads': catsReads, 'entriesReads': entriesReads, 'nonEmptyReads': nonEmptyReads},
        {'pagesReads': 0, 'catsReads': 0, 'entriesReads': 0, 'nonEmptyReads': 0},
      );
    });

    testWidgets('optimistic loading on NewsPage hides dead custom link once stream emits', (tester) async {
      final ctrl = StreamController<List<CustomPage>>();
      addTearDown(ctrl.close);
      await _pumpRouted(
        tester,
        const NewsPage(),
        scroll: false,
        repo: _NewsRepo([_alert('n1', '/page/future-page')]),
        overrides: [
          rawPagesProvider.overrideWith((_) => ctrl.stream),
        ],
      );
      final loading = find.text('اعرف المزيد').evaluate().isNotEmpty;
      ctrl.add(_allRawPages);
      await tester.pump();
      await tester.pump();
      final loaded = find.text('اعرف المزيد').evaluate().isNotEmpty;
      expect({'loading': loading, 'loaded': loaded}, {'loading': true, 'loaded': false});
    });
  });

  group('TopEventCard: button, share text, .ics export, optimistic loading & zero reads', () {
    List<Override> topEventOverrides(DayEvent ev, {List<Override> extra = const []}) => [
          topEventProvider.overrideWithValue(
            TopEvent(kind: TopEventKind.church, titleAr: ev.titleAr, titleEn: ev.titleEn, event: ev),
          ),
          rawPagesProvider.overrideWith((_) => Stream.value(_allRawPages)),
          rawCategoriesProvider.overrideWith((_) => Stream.value(_allRawCategories)),
          entriesProvider.overrideWith((_) => Stream.value(_allRawEntries)),
          ...extra,
        ];

    testWidgets('live custom page shows Learn more, shares canonical path, and exports canonical .ics URL',
        (tester) async {
      final navigated = <String>[];
      await _pumpRouted(
        tester,
        const TopEventCard(),
        locale: const Locale('en'),
        onRoute: navigated.add,
        overrides: topEventOverrides(_dayEvent('live', '/page/live-page/')),
      );
      final hasButton = find.text('Learn more').evaluate().isNotEmpty;
      final shared = await _captureClipboard(tester, find.byKey(const Key('topEventShareButton')));
      final ics = await _captureTopEventIcs(tester);
      await tester.tap(find.text('Learn more'));
      await tester.pumpAndSettle();

      final expectedUrl = shareableUrlForPath('/page/live-page', english: true);
      expect(
        {
          'hasButton': hasButton,
          'sharedHasUrl': shared.contains(expectedUrl),
          'icsHasUrl': ics.contains(expectedUrl),
          'navigated': navigated,
        },
        {
          'hasButton': true,
          'sharedHasUrl': true,
          'icsHasUrl': true,
          'navigated': ['/page/live-page'],
        },
      );
    });

    testWidgets('unavailable custom page hides Learn more and falls back to / in share text and .ics (AR RTL)',
        (tester) async {
      await _pumpRouted(
        tester,
        const TopEventCard(),
        locale: const Locale('ar'),
        overrides: topEventOverrides(_dayEvent('expired', '/page/expired-page')),
      );
      final hasButton = find.text('اعرف المزيد').evaluate().isNotEmpty;
      final shared = await _captureClipboard(tester, find.byKey(const Key('topEventShareButton')));
      final ics = await _captureTopEventIcs(tester);
      final rootUrl = shareableUrlForPath('/', english: false);
      expect(
        {
          'hasButton': hasButton,
          'sharedNoDead': !shared.contains('/page/expired-page'),
          'sharedRoot': shared.contains(rootUrl),
          'icsNoDead': !ics.contains('/page/expired-page'),
          'icsRoot': ics.contains(rootUrl),
        },
        {
          'hasButton': false,
          'sharedNoDead': true,
          'sharedRoot': true,
          'icsNoDead': true,
          'icsRoot': true,
        },
      );
    });

    testWidgets('external URL shows Learn more while share text and .ics fall back to /', (tester) async {
      await _pumpRouted(
        tester,
        const TopEventCard(),
        locale: const Locale('en'),
        overrides: topEventOverrides(_dayEvent('ext', 'https://example.org/event')),
      );
      final hasButton = find.text('Learn more').evaluate().isNotEmpty;
      final shared = await _captureClipboard(tester, find.byKey(const Key('topEventShareButton')));
      final ics = await _captureTopEventIcs(tester);
      final rootUrl = shareableUrlForPath('/', english: true);
      expect(
        {
          'hasButton': hasButton,
          'sharedRoot': shared.contains(rootUrl) && !shared.contains('example.org'),
          'icsRoot': ics.contains(rootUrl) && !ics.contains('example.org'),
        },
        {'hasButton': true, 'sharedRoot': true, 'icsRoot': true},
      );
    });

    testWidgets('gates hidden/deleted/renamed/future/expired/empty custom targets and allows /news', (tester) async {
      final results = <String, bool>{};
      for (final entry in const <String, String>{
        'liveCat': '/section/live-cat',
        'pageCat': '/section/page-cat',
        'emptyCat': '/section/empty-cat',
        'hiddenPage': '/page/hidden-page',
        'deletedPage': '/page/deleted-page',
        'renamedPage': '/page/old-slug',
        'futurePage': '/page/future-page',
        'hiddenCat': '/section/hidden-cat',
        'deletedCat': '/section/deleted-cat',
        'renamedCat': '/section/old-cat',
        'news': '/news',
        'admin': '/admin',
      }.entries) {
        await _pumpRouted(
          tester,
          const TopEventCard(),
          overrides: topEventOverrides(_dayEvent(entry.key, entry.value)),
        );
        results[entry.key] = find.text('اعرف المزيد').evaluate().isNotEmpty;
      }
      expect(results, {
        'liveCat': true,
        'pageCat': true,
        'emptyCat': false,
        'hiddenPage': false,
        'deletedPage': false,
        'renamedPage': false,
        'futurePage': false,
        'hiddenCat': false,
        'deletedCat': false,
        'renamedCat': false,
        'news': true,
        'admin': false,
      });
    });

    testWidgets('optimistic loading then hides dead target once categories/entries load; zero extra reads for non-custom link',
        (tester) async {
      final ctrl = StreamController<List<CustomCategory>>();
      addTearDown(ctrl.close);
      final evDead = _dayEvent('cat-dead', '/section/deleted-cat');
      await _pumpRouted(
        tester,
        const TopEventCard(),
        overrides: [
          topEventProvider.overrideWithValue(
            TopEvent(kind: TopEventKind.church, titleAr: evDead.titleAr, titleEn: evDead.titleEn, event: evDead),
          ),
          rawCategoriesProvider.overrideWith((_) => ctrl.stream),
          entriesProvider.overrideWith((_) => Stream.value(_allRawEntries)),
          rawPagesProvider.overrideWith((_) => Stream.value(_allRawPages)),
        ],
      );
      final whileLoading = find.text('اعرف المزيد').evaluate().isNotEmpty;
      ctrl.add(_allRawCategories);
      await tester.pump();
      await tester.pump();
      final afterLoad = find.text('اعرف المزيد').evaluate().isNotEmpty;

      var pagesReads = 0;
      var catsReads = 0;
      var entriesReads = 0;
      var nonEmptyReads = 0;
      final evBuiltin = _dayEvent('builtin', '/news');
      await _pumpRouted(
        tester,
        const TopEventCard(),
        overrides: [
          topEventProvider.overrideWithValue(
            TopEvent(kind: TopEventKind.church, titleAr: evBuiltin.titleAr, titleEn: evBuiltin.titleEn, event: evBuiltin),
          ),
          customPagesProvider.overrideWith((ref) {
            pagesReads++;
            return AsyncData([_livePage]);
          }),
          categoriesProvider.overrideWith((ref) {
            catsReads++;
            return const AsyncData([_liveCategory]);
          }),
          entriesProvider.overrideWith((ref) {
            entriesReads++;
            return Stream.value(_allRawEntries);
          }),
          publicNonEmptyCategoriesProvider.overrideWith((ref) {
            nonEmptyReads++;
            return const AsyncData([_liveCategory]);
          }),
        ],
      );
      expect(
        {
          'loading': whileLoading,
          'loaded': afterLoad,
          'pagesReads': pagesReads,
          'catsReads': catsReads,
          'entriesReads': entriesReads,
          'nonEmptyReads': nonEmptyReads,
        },
        {
          'loading': true,
          'loaded': false,
          'pagesReads': 0,
          'catsReads': 0,
          'entriesReads': 0,
          'nonEmptyReads': 0,
        },
      );
    });
  });

  group('publicNonEmptyCategoriesProvider: loading, schedule boundaries & feature toggles', () {
    test('stays AsyncLoading until categories, entries, and enabled pages all emit', () async {
      final catsCtrl = StreamController<List<CustomCategory>>();
      final entriesCtrl = StreamController<List<CategoryEntry>>();
      final pagesCtrl = StreamController<List<CustomPage>>();
      addTearDown(catsCtrl.close);
      addTearDown(entriesCtrl.close);
      addTearDown(pagesCtrl.close);

      final container = ProviderContainer(
        overrides: [
          nowProvider.overrideWithValue(AsyncData(_now)),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          rawCategoriesProvider.overrideWith((_) => catsCtrl.stream),
          entriesProvider.overrideWith((_) => entriesCtrl.stream),
          rawPagesProvider.overrideWith((_) => pagesCtrl.stream),
        ],
      );
      addTearDown(container.dispose);

      container.listen(publicNonEmptyCategoriesProvider, (_, _) {});
      expect(container.read(publicNonEmptyCategoriesProvider).value, isNull);

      catsCtrl.add(_allRawCategories);
      await Future<void>.delayed(Duration.zero);
      // entries & pages still loading -> must remain loading (optimistic null value)
      expect(container.read(publicNonEmptyCategoriesProvider).isLoading, isTrue);
      expect(container.read(publicNonEmptyCategoriesProvider).value, isNull);

      entriesCtrl.add(_allRawEntries);
      await Future<void>.delayed(Duration.zero);
      // pages still loading while customPages enabled -> still loading
      expect(container.read(publicNonEmptyCategoriesProvider).isLoading, isTrue);

      pagesCtrl.add(_allRawPages);
      await Future<void>.delayed(Duration.zero);
      final resolved = container.read(publicNonEmptyCategoriesProvider).value;
      expect(resolved?.map((c) => c.slug).toList(), ['live-cat', 'page-cat']);
    });

    test('skips rawPagesProvider/customPagesProvider and ignores section pages when Sections.customPages is off',
        () async {
      var pagesReads = 0;
      final container = ProviderContainer(
        overrides: [
          nowProvider.overrideWithValue(AsyncData(_now)),
          featuresProvider.overrideWithValue(const FeatureSettings(sections: {Sections.customPages: false})),
          rawCategoriesProvider.overrideWith((_) => Stream.value(_allRawCategories)),
          entriesProvider.overrideWith((_) => Stream.value(_allRawEntries)),
          rawPagesProvider.overrideWith((_) {
            pagesReads++;
            return Stream.value(_allRawPages);
          }),
        ],
      );
      addTearDown(container.dispose);

      container.listen(publicNonEmptyCategoriesProvider, (_, _) {});
      await Future<void>.delayed(Duration.zero);
      final resolved = container.read(publicNonEmptyCategoriesProvider).value;
      expect(pagesReads, 0);
      expect(resolved?.map((c) => c.slug).toList(), ['live-cat']);
    });

    test('updates at scheduled entry startsAt/endsAt boundaries and skips clock when unscheduled', () async {
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);
      var clockReads = 0;

      // 1. Unscheduled content does not subscribe to nowProvider.
      final unscheduledEntry = const CategoryEntry(
        id: 'e-plain',
        categoryId: 'c-live',
        titleAr: 'عنصر',
        titleEn: 'Plain',
      );
      final unscheduledContainer = ProviderContainer(
        overrides: [
          nowProvider.overrideWith((_) {
            clockReads++;
            return nowCtrl.stream;
          }),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          rawCategoriesProvider.overrideWith((_) => Stream.value([_liveCategory, _emptyCategory])),
          entriesProvider.overrideWith((_) => Stream.value([unscheduledEntry])),
          rawPagesProvider.overrideWith((_) => Stream.value(const <CustomPage>[])),
        ],
      );
      addTearDown(unscheduledContainer.dispose);
      unscheduledContainer.listen(publicNonEmptyCategoriesProvider, (_, _) {});
      await Future.wait([
        unscheduledContainer.read(rawCategoriesProvider.future),
        unscheduledContainer.read(entriesProvider.future),
        unscheduledContainer.read(rawPagesProvider.future),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(clockReads, 0);
      expect(unscheduledContainer.read(publicNonEmptyCategoriesProvider).value?.map((c) => c.slug).toList(),
          ['live-cat']);

      // 2. Scheduled entry toggles category visibility across startsAt / endsAt boundaries.
      final schedEntry = CategoryEntry(
        id: 'e-sched',
        categoryId: _emptyCategory.id,
        titleAr: 'مجدول',
        titleEn: 'Scheduled',
        startsAt: CairoTime.at(2026, 6, 20, 10 * 60),
        endsAt: CairoTime.at(2026, 6, 20, 12 * 60),
      );
      final schedContainer = ProviderContainer(
        overrides: [
          nowProvider.overrideWith((_) => nowCtrl.stream),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          rawCategoriesProvider.overrideWith((_) => Stream.value([_emptyCategory])),
          entriesProvider.overrideWith((_) => Stream.value([schedEntry])),
          rawPagesProvider.overrideWith((_) => Stream.value(const <CustomPage>[])),
        ],
      );
      addTearDown(schedContainer.dispose);
      schedContainer.listen(publicNonEmptyCategoriesProvider, (_, _) {});
      await Future.wait([
        schedContainer.read(rawCategoriesProvider.future),
        schedContainer.read(entriesProvider.future),
        schedContainer.read(rawPagesProvider.future),
      ]);

      nowCtrl.add(CairoTime.at(2026, 6, 20, 9 * 60));
      await Future<void>.delayed(Duration.zero);
      expect(schedContainer.read(publicNonEmptyCategoriesProvider).value, isEmpty);

      nowCtrl.add(CairoTime.at(2026, 6, 20, 11 * 60));
      await Future<void>.delayed(Duration.zero);
      expect(schedContainer.read(publicNonEmptyCategoriesProvider).value?.map((c) => c.slug).toList(), ['empty-cat']);

      nowCtrl.add(CairoTime.at(2026, 6, 20, 13 * 60));
      await Future<void>.delayed(Duration.zero);
      expect(schedContainer.read(publicNonEmptyCategoriesProvider).value, isEmpty);
    });

    test('handles mixed scheduled entry and scheduled section page across all boundaries', () async {
      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);

      // Entry on empty-cat active 10:00–12:00; section page on page-cat active 08:30–18:00.
      final schedEntry = CategoryEntry(
        id: 'e-mixed',
        categoryId: _emptyCategory.id,
        titleAr: 'عنصر مجدول',
        titleEn: 'Mixed Entry',
        startsAt: CairoTime.at(2026, 6, 20, 10 * 60),
        endsAt: CairoTime.at(2026, 6, 20, 12 * 60),
      );
      final schedSectionPage = CustomPage(
        id: 'p-mixed-sec',
        slug: 'mixed-sec',
        titleAr: 'صفحة قسم مجدولة',
        titleEn: 'Mixed Section Page',
        placement: PagePlacements.section,
        categoryId: _sectionPageCategory.id,
        startsAt: CairoTime.at(2026, 6, 20, 8 * 60 + 30),
        endsAt: CairoTime.at(2026, 6, 20, 18 * 60),
      );

      final container = ProviderContainer(
        overrides: [
          nowProvider.overrideWith((_) => nowCtrl.stream),
          featuresProvider.overrideWithValue(FeatureSettings.defaults),
          rawCategoriesProvider.overrideWith((_) => Stream.value([_emptyCategory, _sectionPageCategory])),
          entriesProvider.overrideWith((_) => Stream.value([schedEntry])),
          rawPagesProvider.overrideWith((_) => Stream.value([schedSectionPage])),
        ],
      );
      addTearDown(container.dispose);
      container.listen(publicNonEmptyCategoriesProvider, (_, _) {});
      await Future.wait([
        container.read(rawCategoriesProvider.future),
        container.read(entriesProvider.future),
        container.read(rawPagesProvider.future),
      ]);

      Future<List<String>?> slugsAt(int minutes) async {
        nowCtrl.add(CairoTime.at(2026, 6, 20, minutes));
        await Future<void>.delayed(Duration.zero);
        return container.read(publicNonEmptyCategoriesProvider).value?.map((c) => c.slug).toList();
      }

      // 08:00: neither active yet.
      expect(await slugsAt(8 * 60), isEmpty);
      // 09:00: section page started at 08:30, entry not yet started (starts 10:00).
      expect(await slugsAt(9 * 60), ['page-cat']);
      // 10:00: entry starts while section page boundary has NOT changed -> both must be visible.
      expect(await slugsAt(10 * 60), ['empty-cat', 'page-cat']);
      // 12:00: inclusive endsAt -> both still visible.
      expect(await slugsAt(12 * 60), ['empty-cat', 'page-cat']);
      // 12:01: entry ended while section page is still active -> only page-cat remains visible.
      expect(await slugsAt(12 * 60 + 1), ['page-cat']);
      // 18:00: inclusive endsAt on section page -> page-cat still visible.
      expect(await slugsAt(18 * 60), ['page-cat']);
      // 18:01: section page ended -> neither is visible.
      expect(await slugsAt(18 * 60 + 1), isEmpty);
    });
  });

  group('CustomPageView: non-empty section block gating, optimistic loading & zero reads', () {
    final pageWithSectionBlocks = CustomPage(
      id: 'p-links',
      slug: 'section-links',
      titleAr: 'صفحة الروابط',
      titleEn: 'Links Page',
      blocks: const [
        PageBlock(type: BlockTypes.button, textAr: 'زر متاح', textEn: 'Live Button', url: '/section/live-cat'),
        PageBlock(type: BlockTypes.link, textAr: 'رابط صفحة قسم', textEn: 'Page Cat Link', url: '/section/page-cat'),
        PageBlock(type: BlockTypes.button, textAr: 'زر فارغ', textEn: 'Empty Button', url: '/section/empty-cat'),
        PageBlock(type: BlockTypes.link, textAr: 'رابط فارغ', textEn: 'Empty Link', url: '/section/empty-cat'),
      ],
    );

    testWidgets('hides button/link blocks targeting empty custom sections and shows non-empty ones', (tester) async {
      await _pumpRouted(
        tester,
        const CustomPageView(slug: 'section-links'),
        locale: const Locale('en'),
        scroll: false,
        overrides: [
          rawPagesProvider.overrideWith((_) => Stream.value([..._allRawPages, pageWithSectionBlocks])),
          rawCategoriesProvider.overrideWith((_) => Stream.value(_allRawCategories)),
          entriesProvider.overrideWith((_) => Stream.value(_allRawEntries)),
        ],
      );
      expect(
        {
          'liveBtn': find.text('Live Button').evaluate().isNotEmpty,
          'pageCatLink': find.text('Page Cat Link').evaluate().isNotEmpty,
          'emptyBtn': find.text('Empty Button').evaluate().isNotEmpty,
          'emptyLink': find.text('Empty Link').evaluate().isNotEmpty,
        },
        {
          'liveBtn': true,
          'pageCatLink': true,
          'emptyBtn': false,
          'emptyLink': false,
        },
      );
    });

    testWidgets('preserves optimistic loading while entriesProvider loads then hides empty section block',
        (tester) async {
      final entriesCtrl = StreamController<List<CategoryEntry>>();
      addTearDown(entriesCtrl.close);
      await _pumpRouted(
        tester,
        const CustomPageView(slug: 'section-links'),
        locale: const Locale('en'),
        scroll: false,
        overrides: [
          rawPagesProvider.overrideWith((_) => Stream.value([..._allRawPages, pageWithSectionBlocks])),
          rawCategoriesProvider.overrideWith((_) => Stream.value(_allRawCategories)),
          entriesProvider.overrideWith((_) => entriesCtrl.stream),
        ],
      );
      final emptyBtnWhileLoading = find.text('Empty Button').evaluate().isNotEmpty;
      entriesCtrl.add(_allRawEntries);
      await tester.pump();
      await tester.pump();
      final emptyBtnAfterLoad = find.text('Empty Button').evaluate().isNotEmpty;
      final liveBtnAfterLoad = find.text('Live Button').evaluate().isNotEmpty;
      expect(
        {'loading': emptyBtnWhileLoading, 'emptyLoaded': emptyBtnAfterLoad, 'liveLoaded': liveBtnAfterLoad},
        {'loading': true, 'emptyLoaded': false, 'liveLoaded': true},
      );
    });

    testWidgets('zero reads of categories/entries/publicNonEmptyCategories when page has no /section/ links',
        (tester) async {
      var catsReads = 0;
      var entriesReads = 0;
      var nonEmptyReads = 0;
      const plainPage = CustomPage(
        id: 'p-plain',
        slug: 'plain-page',
        titleAr: 'صفحة عادية',
        titleEn: 'Plain Page',
        blocks: [
          PageBlock(type: BlockTypes.paragraph, textAr: 'نص', textEn: 'Paragraph'),
          PageBlock(type: BlockTypes.button, textAr: 'الأخبار', textEn: 'News', url: '/news'),
        ],
      );
      await _pumpRouted(
        tester,
        const CustomPageView(slug: 'plain-page'),
        locale: const Locale('en'),
        scroll: false,
        overrides: [
          rawPagesProvider.overrideWith((_) => Stream.value([plainPage])),
          categoriesProvider.overrideWith((_) {
            catsReads++;
            return const AsyncData([_liveCategory]);
          }),
          entriesProvider.overrideWith((_) {
            entriesReads++;
            return Stream.value(_allRawEntries);
          }),
          publicNonEmptyCategoriesProvider.overrideWith((_) {
            nonEmptyReads++;
            return const AsyncData([_liveCategory]);
          }),
        ],
      );
      expect(
        {'catsReads': catsReads, 'entriesReads': entriesReads, 'nonEmptyReads': nonEmptyReads},
        {'catsReads': 0, 'entriesReads': 0, 'nonEmptyReads': 0},
      );
    });
  });

  group('HomePage._AnnouncementBanner: non-empty section link gating & zero reads', () {
    FeatureSettings bannerFeatures(String link) => FeatureSettings(
          bannerEnabled: true,
          bannerAr: 'إعلان هام',
          bannerEn: 'Important announcement',
          bannerLink: link,
          homeHidden: {for (final b in HomeBlocks.defaultOrder) if (b != HomeBlocks.banner) b},
          today: const TodaySettings(topEvent: false),
        );

    testWidgets('hides CTA for empty /section/ and keeps live /section/, /page/, built-in, and external links',
        (tester) async {
      tester.view.physicalSize = const Size(900, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final results = <String, bool>{};
      for (final entry in const <String, String>{
        'emptyCat': '/section/empty-cat',
        'liveCat': '/section/live-cat',
        'pageCat': '/section/page-cat',
        'livePage': '/page/live-page',
        'news': '/news',
        'external': 'https://example.org/banner',
      }.entries) {
        await _pumpRouted(
          tester,
          const HomePage(isWebOverride: false),
          locale: const Locale('en'),
          scroll: false,
          features: bannerFeatures(entry.value),
          overrides: [
            rawPagesProvider.overrideWith((_) => Stream.value(_allRawPages)),
            rawCategoriesProvider.overrideWith((_) => Stream.value(_allRawCategories)),
            entriesProvider.overrideWith((_) => Stream.value(_allRawEntries)),
          ],
        );
        results[entry.key] = find.text('Learn more').evaluate().isNotEmpty;
      }
      expect(results, {
        'emptyCat': false,
        'liveCat': true,
        'pageCat': true,
        'livePage': true,
        'news': true,
        'external': true,
      });
    });

    testWidgets('zero reads of categories/entries/publicNonEmptyCategories when banner link has no /section/ target',
        (tester) async {
      tester.view.physicalSize = const Size(900, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      var catsReads = 0;
      var entriesReads = 0;
      var nonEmptyReads = 0;
      await _pumpRouted(
        tester,
        const HomePage(isWebOverride: false),
        locale: const Locale('en'),
        scroll: false,
        features: bannerFeatures('/news'),
        overrides: [
          categoriesProvider.overrideWith((_) {
            catsReads++;
            return const AsyncData([_liveCategory]);
          }),
          entriesProvider.overrideWith((_) {
            entriesReads++;
            return Stream.value(_allRawEntries);
          }),
          publicNonEmptyCategoriesProvider.overrideWith((_) {
            nonEmptyReads++;
            return const AsyncData([_liveCategory]);
          }),
        ],
      );
      expect(
        {
          'hasCta': find.text('Learn more').evaluate().isNotEmpty,
          'catsReads': catsReads,
          'entriesReads': entriesReads,
          'nonEmptyReads': nonEmptyReads,
        },
        {'hasCta': true, 'catsReads': 0, 'entriesReads': 0, 'nonEmptyReads': 0},
      );
    });
  });
}
