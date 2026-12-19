import 'dart:async';

import 'package:church_portal/core/document_lang.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/site_search.dart';
import 'package:church_portal/domain/today.dart';
import 'package:church_portal/state/providers.dart';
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
const _hiddenCategory = CustomCategory(id: 'c-hidden', slug: 'hidden-cat', nameAr: 'قسم مخفي', visible: false);
const _renamedCategory = CustomCategory(id: 'c-renamed', slug: 'new-cat', nameAr: 'قسم جديد');

final _allRawPages = [_livePage, _hiddenPage, _futurePage, _expiredPage, _renamedPage];
const _allRawCategories = [_liveCategory, _hiddenCategory, _renamedCategory];

Alert _alert(String id, String? link, {bool active = true, DateTime? startsAt, DateTime? endsAt}) => Alert(
      id: id,
      titleAr: 'إعلان $id',
      titleEn: 'Alert $id',
      bodyAr: 'تفاصيل $id',
      bodyEn: 'Body $id',
      active: active,
      startsAt: startsAt,
      endsAt: endsAt,
      link: link,
    );

class _NewsRepo extends SeedRepository {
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
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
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
      ));
      final groups = index.query('Alert a1');
      return groups.single.items.single.route;
    }

    test('routes live custom targets, /news, and aliases; falls back to / for dead targets', () {
      const activitiesOff = FeatureSettings(sections: {Sections.activities: false});
      const pagesOff = FeatureSettings(sections: {Sections.customPages: false});
      const catsOff = FeatureSettings(sections: {Sections.customSections: false});
      expect(
        {
          'livePage': alertRouteFor('/page/live-page?tab=2'),
          'liveCat': alertRouteFor('/section/live-cat/'),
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
    testWidgets('gates dead custom pages/sections and allows live, /news, and external links', (tester) async {
      final results = <String, bool>{};
      final cases = <String, String>{
        'livePage': '/page/live-page',
        'liveCat': '/section/live-cat',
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
          ],
        );
        results[entry.key] = find.text('اعرف المزيد').evaluate().isNotEmpty;
      }
      expect(results, {
        'livePage': true,
        'liveCat': true,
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
        ],
      );
      final collapsedReads = (pages: pagesReads, cats: catsReads);
      // Expanding reveals a3 (/page/live-page), which then subscribes to customPagesProvider only.
      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pump();
      expect(
        {'collapsed': collapsedReads, 'expandedPages': pagesReads > 0, 'expandedCats': catsReads},
        {'collapsed': (pages: 0, cats: 0), 'expandedPages': true, 'expandedCats': 0},
      );
    });
  });

  group('NewsPage & _NewsCard: active/upcoming/past gating, RTL/LTR & zero reads', () {
    testWidgets('gates dead links across active, upcoming, and archived past notices', (tester) async {
      tester.view.physicalSize = const Size(900, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final items = [
        _alert('active-live', '/page/live-page', active: true),
        _alert('active-dead', '/page/hidden-page', active: true),
        _alert('upcoming-dead', '/section/deleted-cat', active: true, startsAt: CairoTime.at(2026, 7, 1)),
        _alert('past-expired', '/page/expired-page', active: false, endsAt: CairoTime.at(2026, 6, 1)),
        _alert('past-live-cat', '/section/live-cat', active: false, endsAt: CairoTime.at(2026, 6, 1)),
        _alert('past-ext', 'https://example.org/archive', active: false, endsAt: CairoTime.at(2026, 6, 1)),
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
        ],
      );
      bool hasCta(String id) =>
          find.descendant(of: find.byKey(Key('newsCard-$id')), matching: find.text('Learn more')).evaluate().isNotEmpty;
      expect(
        {
          'activeLive': hasCta('active-live'),
          'activeDead': hasCta('active-dead'),
          'upcomingDead': hasCta('upcoming-dead'),
          'pastExpired': hasCta('past-expired'),
          'pastLiveCat': hasCta('past-live-cat'),
          'pastExt': hasCta('past-ext'),
        },
        {
          'activeLive': true,
          'activeDead': false,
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
      await _pumpRouted(
        tester,
        const NewsPage(),
        scroll: false,
        repo: _NewsRepo([
          _alert('n1', '/news', active: true),
          _alert('n2', 'https://example.org', active: false, endsAt: CairoTime.at(2026, 6, 1)),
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
        ],
      );
      expect({'pagesReads': pagesReads, 'catsReads': catsReads}, {'pagesReads': 0, 'catsReads': 0});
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

    testWidgets('gates hidden/deleted/renamed/future/expired custom targets and allows /news', (tester) async {
      final results = <String, bool>{};
      for (final entry in const <String, String>{
        'liveCat': '/section/live-cat',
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

    testWidgets('optimistic loading then hides dead target once categories load; zero extra reads for non-custom link',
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
        ],
      );
      final whileLoading = find.text('اعرف المزيد').evaluate().isNotEmpty;
      ctrl.add(_allRawCategories);
      await tester.pump();
      await tester.pump();
      final afterLoad = find.text('اعرف المزيد').evaluate().isNotEmpty;

      var pagesReads = 0;
      var catsReads = 0;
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
        ],
      );
      expect(
        {'loading': whileLoading, 'loaded': afterLoad, 'pagesReads': pagesReads, 'catsReads': catsReads},
        {'loading': true, 'loaded': false, 'pagesReads': 0, 'catsReads': 0},
      );
    });
  });
}
