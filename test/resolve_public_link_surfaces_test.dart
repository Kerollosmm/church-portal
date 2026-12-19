import 'dart:async';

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
import 'package:church_portal/ui/widgets/today_widgets.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

final _now = DateTime.utc(2026, 12, 18, 12);

final _livePage = CustomPage(
  id: 'p-live',
  slug: 'live-page',
  titleAr: 'صفحة متاحة',
  titleEn: 'Live Page',
  startsAt: _now.subtract(const Duration(days: 1)),
  endsAt: _now.add(const Duration(days: 5)),
);

const _hiddenPage = CustomPage(
  id: 'p-hidden',
  slug: 'hidden-page',
  titleAr: 'صفحة مخفية',
  titleEn: 'Hidden Page',
  visible: false,
);

final _futurePage = CustomPage(
  id: 'p-future',
  slug: 'future-page',
  titleAr: 'صفحة مستقبلية',
  titleEn: 'Future Page',
  startsAt: _now.add(const Duration(days: 2)),
);

final _expiredPage = CustomPage(
  id: 'p-expired',
  slug: 'expired-page',
  titleAr: 'صفحة منتهية',
  titleEn: 'Expired Page',
  endsAt: _now.subtract(const Duration(hours: 2)),
);

const _renamedPage = CustomPage(
  id: 'p-renamed',
  slug: 'new-slug',
  titleAr: 'صفحة معاد تسميتها',
  titleEn: 'Renamed Page',
);

const _liveCategory = CustomCategory(
  id: 'c-live',
  slug: 'live-section',
  nameAr: 'قسم متاح',
  nameEn: 'Live Section',
);

const _hiddenCategory = CustomCategory(
  id: 'c-hidden',
  slug: 'hidden-section',
  nameAr: 'قسم مخفي',
  nameEn: 'Hidden Section',
  visible: false,
);

const _renamedCategory = CustomCategory(
  id: 'c-renamed',
  slug: 'new-section-slug',
  nameAr: 'قسم جديد',
  nameEn: 'Renamed Section',
);

final _allRawPages = <CustomPage>[_livePage, _hiddenPage, _futurePage, _expiredPage, _renamedPage];
const _allRawCategories = <CustomCategory>[_liveCategory, _hiddenCategory, _renamedCategory];

enum _AlertState { active, inactive, upcoming, expired }

Alert _alert(String id, {String? link, _AlertState state = _AlertState.active}) => Alert(
      id: id,
      titleAr: 'تنبيه $id',
      titleEn: 'Alert $id',
      bodyAr: 'نص $id',
      bodyEn: 'Body $id',
      active: state != _AlertState.inactive,
      startsAt: state == _AlertState.upcoming ? _now.add(const Duration(days: 1)) : null,
      endsAt: state == _AlertState.expired ? _now.subtract(const Duration(days: 1)) : null,
      updatedAt: _now,
      link: link,
    );

class _FakeNewsRepo extends SeedRepository {
  final List<Alert> archiveItems;
  _FakeNewsRepo(this.archiveItems) : super(SeedData(const {}));

  @override
  ValueListenable<bool> get servingSeed => ValueNotifier<bool>(false);

  @override
  Stream<List<Alert>> alerts() => Stream.value(archiveItems);

  @override
  Future<NewsArchivePage> newsArchivePage({int limit = newsArchivePageSize, Object? startAfter}) async =>
      NewsArchivePage(items: archiveItems, lastDoc: null, hasMore: false);
}

GoRouter _testRouter(Widget home, List<String> navigated, {bool wrapScroll = true}) => GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(body: wrapScroll ? SingleChildScrollView(child: home) : home),
        ),
        for (final path in const [
          '/news',
          '/mass-schedule',
          '/church-activities',
          '/page/:slug',
          '/section/:slug',
        ])
          GoRoute(
            path: path,
            builder: (_, state) {
              navigated.add(state.uri.toString());
              return Scaffold(body: Text('DEST:${state.uri}'));
            },
          ),
      ],
    );

Widget _routedApp({
  required GoRouter router,
  required List<Override> overrides,
  ContentRepository? repo,
  Locale locale = const Locale('ar'),
}) =>
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        repositoryProvider.overrideWithValue(repo ?? SeedRepository(SeedData(const {}))),
        connectivityProvider.overrideWith((_) => Stream.value(true)),
        featuresProvider.overrideWithValue(FeatureSettings.defaults),
        featuresReadyProvider.overrideWithValue(true),
        nowProvider.overrideWith((_) => Stream.value(_now)),
        ...overrides,
      ],
      child: MaterialApp.router(
        locale: locale,
        theme: buildTheme(locale),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        routerConfig: router,
      ),
    );

DayEvent _dayEvent(String link) => DayEvent(
      id: 'ev-1',
      titleAr: 'اجتماع النهضة',
      titleEn: 'Revival Gathering',
      date: CairoTime.at(2026, 12, 18),
      endDate: CairoTime.at(2026, 12, 18),
      start: '18:00',
      end: '20:00',
      link: link,
    );

Future<String?> _captureShareClipboard(WidgetTester tester) async {
  String? copied;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      final args = call.arguments as Map<dynamic, dynamic>?;
      copied = args?['text'] as String?;
    }
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  await tester.tap(find.byKey(const Key('topEventShareButton')));
  await tester.pumpAndSettle();
  return copied;
}

Future<String?> _captureCalendarDescription(WidgetTester tester) async {
  String? launched;
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
    final args = call.arguments;
    if (args is Map && args['url'] is String) launched = args['url'] as String;
    return true;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
  await tester.longPress(find.byKey(const Key('topEventCard')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('cardMenuAddToCalendar')));
  await tester.pumpAndSettle();
  if (launched == null) return null;
  return Uri.tryParse(launched!)?.queryParameters['details'];
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('resolvePublicLink /news & customLinkDependencies', () {
    test('resolvePublicLink handles /news based on Sections.alerts and canonicalizes trailing slash', () {
      const alertsOff = FeatureSettings(sections: {Sections.alerts: false});
      expect({
        'canonical': canonicalRoute('/news/'),
        'enabled': resolvePublicLink('/news', features: FeatureSettings.defaults),
        'withQuery': resolvePublicLink('/news/?filter=past', features: FeatureSettings.defaults),
        'disabled': resolvePublicLink('/news', features: alertsOff),
      }, {
        'canonical': '/news',
        'enabled': '/news',
        'withQuery': '/news?filter=past',
        'disabled': null,
      });
    });

    test('customLinkDependencies detects only valid /page/ and /section/ routes', () {
      expect({
        'none': customLinkDependencies(const [null, '', '/news', '/mass-schedule', '/page/donations', 'https://example.org']),
        'malformed': customLinkDependencies(const ['/page/', '/page/Bad_Slug', '/section/a/b', '//host/page/x']),
        'pageOnly': customLinkDependencies(const ['/mass-schedule', '/page/live-page/?x=1']),
        'sectionOnly': customLinkDependencies(const ['/section/live-section/']),
        'both': customLinkDependencies(const ['/page/live-page', '/section/live-section']),
      }, {
        'none': (pages: false, categories: false),
        'malformed': (pages: false, categories: false),
        'pageOnly': (pages: true, categories: false),
        'sectionOnly': (pages: false, categories: true),
        'both': (pages: true, categories: true),
      });
    });
  });

  group('Site search _alertRoute target validation', () {
    test('resolves live custom targets and falls back to / for unavailable, disabled, or external links', () {
      final alerts = [
        _alert('live-page', link: '/page/live-page/?tab=1'),
        _alert('hidden-page', link: '/page/hidden-page'),
        _alert('deleted-page', link: '/page/deleted-page'),
        _alert('renamed-page', link: '/page/old-slug'),
        _alert('future-page', link: '/page/future-page'),
        _alert('expired-page', link: '/page/expired-page'),
        _alert('live-sec', link: '/section/live-section/'),
        _alert('hidden-sec', link: '/section/hidden-section'),
        _alert('deleted-sec', link: '/section/deleted-section'),
        _alert('renamed-sec', link: '/section/old-section-slug'),
        _alert('news', link: '/news'),
        _alert('alias', link: '/activities'),
        _alert('admin', link: '/admin'),
        _alert('unknown', link: '/does-not-exist'),
        _alert('external', link: 'https://example.org/notice'),
      ];
      final results = searchSite(
        'Alert',
        SiteSearchInput(
          now: _now,
          alerts: alerts,
          pages: _allRawPages,
          categories: _allRawCategories,
        ),
      );
      final byId = {for (final r in results.single.items) r.id: r.route};
      expect(byId, {
        'live-page': '/page/live-page?tab=1',
        'hidden-page': '/',
        'deleted-page': '/',
        'renamed-page': '/',
        'future-page': '/',
        'expired-page': '/',
        'live-sec': '/section/live-section',
        'hidden-sec': '/',
        'deleted-sec': '/',
        'renamed-sec': '/',
        'news': '/news',
        'alias': '/church-activities',
        'admin': '/',
        'unknown': '/',
        'external': '/',
      });
    });

    test('falls back to / when Sections.customPages or Sections.customSections is disabled', () {
      const customOff = FeatureSettings(
        sections: {Sections.customPages: false, Sections.customSections: false},
      );
      final results = searchSite(
        'Alert',
        SiteSearchInput(
          features: customOff,
          now: _now,
          alerts: [_alert('p', link: '/page/live-page'), _alert('c', link: '/section/live-section')],
          pages: _allRawPages,
          categories: _allRawCategories,
        ),
      );
      expect({for (final r in results.single.items) r.id: r.route}, {'p': '/', 'c': '/'});
    });
  });

  group('AlertBanner resolvePublicLink & zero-extra-reads', () {
    testWidgets('hides dead custom targets and keeps live, /news, alias, and external links (RTL & LTR)', (tester) async {
      final alerts = [
        _alert('live-p', link: '/page/live-page/'),
        _alert('hidden-p', link: '/page/hidden-page'),
        _alert('deleted-p', link: '/page/deleted-page'),
        _alert('renamed-p', link: '/page/old-slug'),
        _alert('future-p', link: '/page/future-page'),
        _alert('expired-p', link: '/page/expired-page'),
        _alert('live-s', link: '/section/live-section/'),
        _alert('hidden-s', link: '/section/hidden-section'),
        _alert('deleted-s', link: '/section/deleted-section'),
        _alert('news', link: '/news'),
        _alert('alias', link: '/activities'),
        _alert('ext', link: 'https://example.org/info'),
      ];
      final pubPages = publicPages(_allRawPages, now: _now);
      final pubCats = publicCategories(_allRawCategories);

      for (final locale in const [Locale('ar'), Locale('en')]) {
        final navigated = <String>[];
        final router = _testRouter(const AlertBanner(), navigated);
        await tester.pumpWidget(_routedApp(
          router: router,
          locale: locale,
          overrides: [
            visibleAlertsProvider.overrideWithValue(alerts),
            customPagesProvider.overrideWithValue(AsyncData(pubPages)),
            categoriesProvider.overrideWithValue(AsyncData(pubCats)),
          ],
        ));
        await tester.pumpAndSettle();

        // Expand so all 12 alerts are displayed.
        final expandBtn = find.byIcon(Icons.expand_more);
        await tester.tap(expandBtn);
        await tester.pumpAndSettle();

        final label = locale.languageCode == 'ar' ? 'اعرف المزيد' : 'Learn more';
        // Only live-p, live-s, news, alias, ext should show Learn more (5 buttons).
        expect(find.text(label), findsNWidgets(5), reason: 'locale=${locale.languageCode}');

        // Tapping the first button (live-p) navigates to canonical /page/live-page.
        await tester.tap(find.text(label).first);
        await tester.pumpAndSettle();
        expect(navigated.last, '/page/live-page');
      }
    });

    testWidgets('optimistically shows button while customPagesProvider loads, then hides dead target on data',
        (tester) async {
      final pagesCtrl = StreamController<List<CustomPage>>.broadcast();
      addTearDown(pagesCtrl.close);

      final router = _testRouter(const AlertBanner(), []);
      await tester.pumpWidget(_routedApp(
        router: router,
        locale: const Locale('en'),
        overrides: [
          visibleAlertsProvider.overrideWithValue([_alert('dead', link: '/page/expired-page')]),
          rawPagesProvider.overrideWith((_) => pagesCtrl.stream),
        ],
      ));
      await tester.pump();
      expect(find.text('Learn more'), findsOneWidget);

      pagesCtrl.add(_allRawPages);
      await tester.pump();
      await tester.pump();
      expect(find.text('Learn more'), findsNothing);
    });

    testWidgets('does not subscribe to custom providers when displayed alerts have no custom links', (tester) async {
      var pagesWatched = 0;
      var catsWatched = 0;
      final alerts = [
        _alert('a1', link: '/mass-schedule'),
        _alert('a2', link: 'https://example.org'),
        // 3rd alert is collapsed initially, so customPagesProvider must not be watched until expanded.
        _alert('a3', link: '/page/live-page'),
      ];
      final router = _testRouter(const AlertBanner(), []);
      await tester.pumpWidget(_routedApp(
        router: router,
        locale: const Locale('en'),
        overrides: [
          visibleAlertsProvider.overrideWithValue(alerts),
          customPagesProvider.overrideWith((_) {
            pagesWatched++;
            return AsyncData([_livePage]);
          }),
          categoriesProvider.overrideWith((_) {
            catsWatched++;
            return const AsyncData([_liveCategory]);
          }),
        ],
      ));
      await tester.pumpAndSettle();
      expect({'pages': pagesWatched, 'cats': catsWatched}, {'pages': 0, 'cats': 0});

      await tester.tap(find.byIcon(Icons.expand_more));
      await tester.pumpAndSettle();
      expect({'pages': pagesWatched > 0, 'cats': catsWatched}, {'pages': true, 'cats': 0});
    });
  });

  group('NewsPage / _NewsCard resolvePublicLink & zero-extra-reads', () {
    testWidgets('hides dead custom links on active, upcoming, and past notices while keeping valid links (RTL & LTR)',
        (tester) async {
      final items = [
        _alert('active-live', link: '/page/live-page'),
        _alert('active-hidden', link: '/page/hidden-page'),
        _alert('upcoming-future', link: '/page/future-page', state: _AlertState.upcoming),
        _alert('past-expired', link: '/page/expired-page', state: _AlertState.inactive),
        _alert('past-deleted-sec', link: '/section/deleted-section', state: _AlertState.expired),
        _alert('past-live-sec', link: '/section/live-section', state: _AlertState.inactive),
        _alert('active-news', link: '/news'),
        _alert('past-ext', link: 'https://example.org/archive', state: _AlertState.inactive),
      ];
      final pubPages = publicPages(_allRawPages, now: _now);
      final pubCats = publicCategories(_allRawCategories);

      for (final locale in const [Locale('ar'), Locale('en')]) {
        tester.view.physicalSize = const Size(1000, 3000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        final repo = _FakeNewsRepo(items);
        final router = _testRouter(const NewsPage(), [], wrapScroll: false);
        await tester.pumpWidget(_routedApp(
          router: router,
          repo: repo,
          locale: locale,
          overrides: [
            customPagesProvider.overrideWithValue(AsyncData(pubPages)),
            categoriesProvider.overrideWithValue(AsyncData(pubCats)),
          ],
        ));
        await tester.pumpAndSettle();

        final label = locale.languageCode == 'ar' ? 'اعرف المزيد' : 'Learn more';
        bool hasLearnMore(String id) => find
            .descendant(of: find.byKey(Key('newsCard-$id')), matching: find.text(label))
            .evaluate()
            .isNotEmpty;

        expect({
          'active-live': hasLearnMore('active-live'),
          'active-hidden': hasLearnMore('active-hidden'),
          'upcoming-future': hasLearnMore('upcoming-future'),
          'past-expired': hasLearnMore('past-expired'),
          'past-deleted-sec': hasLearnMore('past-deleted-sec'),
          'past-live-sec': hasLearnMore('past-live-sec'),
          'active-news': hasLearnMore('active-news'),
          'past-ext': hasLearnMore('past-ext'),
        }, {
          'active-live': true,
          'active-hidden': false,
          'upcoming-future': false,
          'past-expired': false,
          'past-deleted-sec': false,
          'past-live-sec': true,
          'active-news': true,
          'past-ext': true,
        }, reason: 'locale=${locale.languageCode}');
      }
    });

    testWidgets('optimistically shows button while categoriesProvider loads, then hides dead target on data',
        (tester) async {
      final catsCtrl = StreamController<List<CustomCategory>>.broadcast();
      addTearDown(catsCtrl.close);
      final repo = _FakeNewsRepo([_alert('past-dead-sec', link: '/section/hidden-section', state: _AlertState.inactive)]);
      final router = _testRouter(const NewsPage(), [], wrapScroll: false);
      await tester.pumpWidget(_routedApp(
        router: router,
        repo: repo,
        locale: const Locale('en'),
        overrides: [
          rawCategoriesProvider.overrideWith((_) => catsCtrl.stream),
        ],
      ));
      await tester.pump();
      await tester.pump();
      expect(find.text('Learn more'), findsOneWidget);

      catsCtrl.add(_allRawCategories);
      await tester.pump();
      await tester.pump();
      expect(find.text('Learn more'), findsNothing);
    });

    testWidgets('does not subscribe to custom providers when filtered notices have no custom links', (tester) async {
      var pagesWatched = 0;
      var catsWatched = 0;
      final items = [
        _alert('active-builtin', link: '/mass-schedule'),
        _alert('past-custom', link: '/page/live-page', state: _AlertState.inactive),
      ];
      final repo = _FakeNewsRepo(items);
      final router = _testRouter(const NewsPage(), [], wrapScroll: false);
      await tester.pumpWidget(_routedApp(
        router: router,
        repo: repo,
        locale: const Locale('en'),
        overrides: [
          customPagesProvider.overrideWith((_) {
            pagesWatched++;
            return AsyncData([_livePage]);
          }),
          categoriesProvider.overrideWith((_) {
            catsWatched++;
            return const AsyncData([_liveCategory]);
          }),
        ],
      ));
      await tester.pumpAndSettle();
      // On initial "All" tab, past-custom triggers pagesWatched, not catsWatched.
      expect({'pages': pagesWatched > 0, 'cats': catsWatched}, {'pages': true, 'cats': 0});

      // Now test with only built-in/external items: zero watches.
      var pagesWatched2 = 0;
      var catsWatched2 = 0;
      final repo2 = _FakeNewsRepo([_alert('only-builtin', link: '/news'), _alert('only-ext', link: 'https://example.org')]);
      final router2 = _testRouter(const NewsPage(), [], wrapScroll: false);
      await tester.pumpWidget(_routedApp(
        router: router2,
        repo: repo2,
        locale: const Locale('en'),
        overrides: [
          customPagesProvider.overrideWith((_) {
            pagesWatched2++;
            return AsyncData([_livePage]);
          }),
          categoriesProvider.overrideWith((_) {
            catsWatched2++;
            return const AsyncData([_liveCategory]);
          }),
        ],
      ));
      await tester.pumpAndSettle();
      expect({'pages': pagesWatched2, 'cats': catsWatched2}, {'pages': 0, 'cats': 0});
    });
  });

  group('TopEventCard resolvePublicLink, share, .ics & zero-extra-reads', () {
    Future<void> pumpTopEvent(
      WidgetTester tester, {
      required String link,
      Locale locale = const Locale('ar'),
      List<Override>? customOverrides,
      List<String>? navigated,
    }) async {
      final ev = _dayEvent(link);
      final router = _testRouter(const TopEventCard(), navigated ?? <String>[]);
      await tester.pumpWidget(_routedApp(
        router: router,
        locale: locale,
        overrides: [
          topEventProvider.overrideWithValue(
            TopEvent(kind: TopEventKind.church, titleAr: ev.titleAr, titleEn: ev.titleEn, event: ev),
          ),
          ...(customOverrides ??
              [
                customPagesProvider.overrideWithValue(AsyncData(publicPages(_allRawPages, now: _now))),
                categoriesProvider.overrideWithValue(AsyncData(publicCategories(_allRawCategories))),
              ]),
        ],
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('uses canonical live custom target in Learn more, share text, and .ics export (RTL & LTR)',
        (tester) async {
      for (final locale in const [Locale('ar'), Locale('en')]) {
        final navigated = <String>[];
        await pumpTopEvent(tester, link: '/page/live-page/', locale: locale, navigated: navigated);
        final label = locale.languageCode == 'ar' ? 'اعرف المزيد' : 'Learn more';
        final copied = await _captureShareClipboard(tester);
        final calDesc = await _captureCalendarDescription(tester);
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();

        expect({
          'navigated': navigated.last,
          'shareHasPath': copied?.contains('/page/live-page') ?? false,
          'calHasPath': calDesc?.contains('/page/live-page') ?? false,
        }, {
          'navigated': '/page/live-page',
          'shareHasPath': true,
          'calHasPath': true,
        }, reason: 'locale=${locale.languageCode}');
      }
    });

    testWidgets('hides Learn more and falls back to / in share and .ics for unavailable custom targets',
        (tester) async {
      for (final deadLink in const [
        '/page/hidden-page',
        '/page/deleted-page',
        '/page/old-slug',
        '/page/future-page',
        '/page/expired-page',
        '/section/hidden-section',
        '/section/deleted-section',
        '/section/old-section-slug',
      ]) {
        await pumpTopEvent(tester, link: deadLink, locale: const Locale('en'));
        final hasLearnMore = find.text('Learn more').evaluate().isNotEmpty;
        final copied = await _captureShareClipboard(tester);
        final calDesc = await _captureCalendarDescription(tester);

        expect({
          'hasLearnMore': hasLearnMore,
          'shareContainsDead': copied?.contains(deadLink) ?? true,
          'shareHasRoot': copied?.contains('https://maximos-domadios-church.web.app/?lang=en') ?? false,
          'calContainsDead': calDesc?.contains(deadLink) ?? true,
          'calIsRoot': calDesc == 'https://maximos-domadios-church.web.app/?lang=en',
        }, {
          'hasLearnMore': false,
          'shareContainsDead': false,
          'shareHasRoot': true,
          'calContainsDead': false,
          'calIsRoot': true,
        }, reason: 'deadLink=$deadLink');
      }
    });

    testWidgets('preserves valid /news internal link and external link behavior in button, share, and .ics',
        (tester) async {
      await pumpTopEvent(tester, link: '/news', locale: const Locale('en'));
      final newsShare = await _captureShareClipboard(tester);
      final newsCal = await _captureCalendarDescription(tester);
      final newsBtn = find.text('Learn more').evaluate().isNotEmpty;

      await pumpTopEvent(tester, link: 'https://example.org/event', locale: const Locale('en'));
      final extShare = await _captureShareClipboard(tester);
      final extCal = await _captureCalendarDescription(tester);
      final extBtn = find.text('Learn more').evaluate().isNotEmpty;

      expect({
        'newsBtn': newsBtn,
        'newsShare': newsShare?.contains('/news?lang=en') ?? false,
        'newsCal': newsCal == 'https://maximos-domadios-church.web.app/news?lang=en',
        'extBtn': extBtn,
        'extShareRoot': extShare?.contains('https://maximos-domadios-church.web.app/?lang=en') ?? false,
        'extCalRoot': extCal == 'https://maximos-domadios-church.web.app/?lang=en',
      }, {
        'newsBtn': true,
        'newsShare': true,
        'newsCal': true,
        'extBtn': true,
        'extShareRoot': true,
        'extCalRoot': true,
      });
    });

    testWidgets('optimistically shows button while customPagesProvider loads, then hides dead target on data',
        (tester) async {
      final pagesCtrl = StreamController<List<CustomPage>>.broadcast();
      addTearDown(pagesCtrl.close);
      final ev = _dayEvent('/page/expired-page');
      final router = _testRouter(const TopEventCard(), []);
      await tester.pumpWidget(_routedApp(
        router: router,
        locale: const Locale('en'),
        overrides: [
          topEventProvider.overrideWithValue(
            TopEvent(kind: TopEventKind.church, titleAr: ev.titleAr, titleEn: ev.titleEn, event: ev),
          ),
          rawPagesProvider.overrideWith((_) => pagesCtrl.stream),
        ],
      ));
      await tester.pump();
      expect(find.text('Learn more'), findsOneWidget);

      pagesCtrl.add(_allRawPages);
      await tester.pump();
      await tester.pump();
      expect(find.text('Learn more'), findsNothing);
    });

    testWidgets('does not subscribe to custom providers when event link is built-in, external, or empty',
        (tester) async {
      for (final link in const ['', '/mass-schedule', 'https://example.org/event']) {
        var pagesWatched = 0;
        var catsWatched = 0;
        await pumpTopEvent(
          tester,
          link: link,
          locale: const Locale('en'),
          customOverrides: [
            customPagesProvider.overrideWith((_) {
              pagesWatched++;
              return AsyncData([_livePage]);
            }),
            categoriesProvider.overrideWith((_) {
              catsWatched++;
              return const AsyncData([_liveCategory]);
            }),
          ],
        );
        expect({'pages': pagesWatched, 'cats': catsWatched}, {'pages': 0, 'cats': 0}, reason: 'link=$link');
      }
    });
  });
}
