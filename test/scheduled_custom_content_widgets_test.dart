import 'dart:async';

import 'package:church_portal/core/document_lang.dart';
import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/widgets/app_shell.dart';
import 'package:church_portal/ui/widgets/common.dart' show EmptyState;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:timezone/timezone.dart' as tz;

tz.TZDateTime _cairo(int y, int m, int d, [int h = 0, int min = 0, int sec = 0]) =>
    tz.TZDateTime.from(CairoTime.at(y, m, d, h * 60 + min).add(Duration(seconds: sec)), CairoTime.location);

class _FakeAdminBackend extends AdminBackend {
  final Map<String, List<AdminDoc>> lists;
  _FakeAdminBackend(this.lists);

  @override
  String get actor => 'admin@church.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(lists[collection] ?? const []);

  @override
  Stream<AdminDoc?> watchDoc(String path) => Stream.value(null);

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async => id ?? 'new-1';

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {}

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {}

  @override
  Future<void> delete(String collection, String id) async {}

  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async {}

  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {}

  @override
  Future<void> removeAdmin(String uid) async {}
}

class _FakeCustomRepo extends SeedRepository {
  final List<CustomCategory> cats;
  final List<CategoryEntry> entriesList;
  final List<CustomPage> pagesList;

  _FakeCustomRepo({
    this.cats = const [],
    this.entriesList = const [],
    this.pagesList = const [],
  }) : super(SeedData(const {}));

  @override
  Stream<List<CustomCategory>> categories() => Stream.value(cats);

  @override
  Stream<List<CategoryEntry>> entries() => Stream.value(entriesList);

  @override
  Stream<List<CustomPage>> pages() => Stream.value(pagesList);

  @override
  Stream<FeatureSettings> features() => Stream.value(const FeatureSettings(
        sections: {
          Sections.customSections: true,
          Sections.customPages: true,
        },
        homeOrder: [HomeBlocks.directory],
      ));
}

class _FixedLocale extends LocaleNotifier {
  final Locale _locale;
  _FixedLocale(this._locale);
  @override
  Locale build() => _locale;
}

Future<void> _pumpRoute(
  WidgetTester tester, {
  required String path,
  required _FakeCustomRepo repo,
  required DateTime now,
  required Size size,
  required Locale locale,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(repo),
    nowProvider.overrideWith((ref) => Stream.value(now)),
    localeProvider.overrideWith(() => _FixedLocale(locale)),
    dailyVersesProvider.overrideWith((ref) async => const []),
  ]);
  addTearDown(container.dispose);

  final router = container.read(routerProvider);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(locale),
        routerConfig: router,
      ),
    ),
  );
  await tester.pumpAndSettle();
  router.go(locale.languageCode == 'en' ? '$path?lang=en' : path);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull, reason: 'Unexpected error at $path ${size.width}px ${locale.languageCode}');
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  final start = _cairo(2026, 12, 5, 10, 0);
  final end = _cairo(2026, 12, 10, 20, 0);
  final before = _cairo(2026, 12, 5, 9, 59);
  final inside = _cairo(2026, 12, 7, 12, 0);
  final after = _cairo(2026, 12, 10, 20, 1);

  const schedCat = CustomCategory(
    id: 'cat-sched',
    slug: 'sched-sec',
    nameAr: 'قسم موسمي',
    nameEn: 'Seasonal Section',
    showInNav: true,
  );
  const alwaysCat = CustomCategory(
    id: 'cat-always',
    slug: 'always-sec',
    nameAr: 'قسم دائم',
    nameEn: 'Always Section',
    showInNav: true,
  );
  final schedEntry = CategoryEntry(
    id: 'e-sched',
    categoryId: 'cat-sched',
    titleAr: 'فعالية مؤقتة',
    titleEn: 'Timed Event',
    startsAt: start,
    endsAt: end,
  );
  const alwaysEntry = CategoryEntry(
    id: 'e-always',
    categoryId: 'cat-always',
    titleAr: 'فعالية دائمة',
    titleEn: 'Always Event',
  );
  final schedPage = CustomPage(
    id: 'p-sched',
    slug: 'sched-page',
    titleAr: 'صفحة مجدولة',
    titleEn: 'Scheduled Page',
    placement: PagePlacements.section,
    categoryId: 'cat-sched',
    featured: true,
    startsAt: start,
    endsAt: end,
    blocks: const [PageBlock(type: BlockTypes.paragraph, textAr: 'محتوى مجدول', textEn: 'Scheduled body')],
  );
  final schedNavPage = CustomPage(
    id: 'p-nav-sched',
    slug: 'nav-sched',
    titleAr: 'رابط مجدول',
    titleEn: 'Scheduled Nav',
    placement: PagePlacements.nav,
    startsAt: start,
    endsAt: end,
  );
  const alwaysPage = CustomPage(
    id: 'p-always',
    slug: 'always-page',
    titleAr: 'صفحة دائمة',
    titleEn: 'Always Page',
    placement: PagePlacements.nav,
    featured: true,
  );

  final repo = _FakeCustomRepo(
    cats: [schedCat, alwaysCat],
    entriesList: [schedEntry, alwaysEntry],
    pagesList: [schedPage, schedNavPage, alwaysPage],
  );

  group('CustomPageView schedule gating across 320/400/1400 px RTL & LTR (#164)', () {
    for (final width in [320.0, 400.0, 1400.0]) {
      for (final locale in const [Locale('ar'), Locale('en')]) {
        testWidgets('hides before/after schedule (indexable: false) and shows inside (${width}px ${locale.languageCode})',
            (tester) async {
          final metas = <DocumentHeadSpec>[];
          debugOnRouteMeta = metas.add;
          addTearDown(() => debugOnRouteMeta = null);

          // 1. Before startsAt
          await _pumpRoute(
            tester,
            path: '/page/sched-page',
            repo: repo,
            now: before,
            size: Size(width, 900),
            locale: locale,
          );
          expect(find.byKey(const Key('pageUnavailable')), findsOneWidget);
          expect(find.byKey(const Key('pageNotFound')), findsNothing);
          expect(metas.last.noIndex, isTrue);

          // 2. Inside [startsAt, endsAt]
          metas.clear();
          await _pumpRoute(
            tester,
            path: '/page/sched-page',
            repo: repo,
            now: inside,
            size: Size(width, 900),
            locale: locale,
          );
          expect(find.byKey(const Key('page-sched-page')), findsOneWidget);
          expect(find.text(locale.languageCode == 'ar' ? 'صفحة مجدولة' : 'Scheduled Page'), findsWidgets);
          expect(metas.last.noIndex, isFalse);
          expect(metas.last.canonicalUrl, endsWith('/page/sched-page'));

          // 3. After endsAt
          metas.clear();
          await _pumpRoute(
            tester,
            path: '/page/sched-page',
            repo: repo,
            now: after,
            size: Size(width, 900),
            locale: locale,
          );
          expect(find.byKey(const Key('pageUnavailable')), findsOneWidget);
          expect(metas.last.noIndex, isTrue);
        });
      }
    }
  });

  group('CategoryPage schedule gating across 320/400/1400 px RTL & LTR (#164)', () {
    for (final width in [320.0, 400.0, 1400.0]) {
      for (final locale in const [Locale('ar'), Locale('en')]) {
        testWidgets('hides unscheduled/expired entry and section page (${width}px ${locale.languageCode})',
            (tester) async {
          await _pumpRoute(
            tester,
            path: '/section/sched-sec',
            repo: repo,
            now: before,
            size: Size(width, 900),
            locale: locale,
          );
          expect(find.byKey(const Key('entry-e-sched')), findsNothing);
          expect(find.byKey(const Key('sectionPage-sched-page')), findsNothing);
          expect(find.byType(EmptyState), findsOneWidget);

          await _pumpRoute(
            tester,
            path: '/section/sched-sec',
            repo: repo,
            now: inside,
            size: Size(width, 900),
            locale: locale,
          );
          expect(find.byKey(const Key('entry-e-sched')), findsOneWidget);
          expect(find.byKey(const Key('sectionPage-sched-page')), findsOneWidget);
        });
      }
    }
  });

  group('HomePage _FeaturedPages & directory schedule gating across 320/400/1400 px RTL & LTR (#164)', () {
    for (final width in [320.0, 400.0, 1400.0]) {
      for (final locale in const [Locale('ar'), Locale('en')]) {
        testWidgets('hides unscheduled featured page & empty category (${width}px ${locale.languageCode})',
            (tester) async {
          await _pumpRoute(
            tester,
            path: '/',
            repo: repo,
            now: after,
            size: Size(width, 2400),
            locale: locale,
          );
          expect(find.byKey(const Key('featuredPage-sched-page')), findsNothing);
          expect(find.byKey(const Key('featuredPage-always-page')), findsOneWidget);
          expect(find.byKey(const ValueKey('dir-cat-sched-sec')), findsNothing);
          expect(find.byKey(const ValueKey('dir-cat-always-sec')), findsOneWidget);

          await _pumpRoute(
            tester,
            path: '/',
            repo: repo,
            now: inside,
            size: Size(width, 2400),
            locale: locale,
          );
          expect(find.byKey(const Key('featuredPage-sched-page')), findsOneWidget);
          expect(find.byKey(const ValueKey('dir-cat-sched-sec')), findsOneWidget);
        });
      }
    }
  });

  group('AppShell customNavItems, parentRouteOf & zero 30s tick churn (#164)', () {
    test('parentRouteOf respects schedule bounds on section-placed custom pages', () {
      expect(
        parentRouteOf('/page/sched-page', FeatureSettings.defaults, [schedPage], [schedCat], before),
        '/',
      );
      expect(
        parentRouteOf('/page/sched-page', FeatureSettings.defaults, [schedPage], [schedCat], inside),
        '/section/sched-sec',
      );
      expect(
        parentRouteOf('/page/sched-page', FeatureSettings.defaults, [schedPage], [schedCat], after),
        '/',
      );
    });

    testWidgets('AppShell hides unscheduled nav/category items and skips 30s tick rebuilds', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final nowCtrl = StreamController<DateTime>.broadcast();
      addTearDown(nowCtrl.close);

      var shellBuilds = 0;
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          ShellRoute(
            builder: (context, state, child) {
              return Consumer(builder: (context, ref, _) {
                final nav = customNavItems(ref);
                shellBuilds++;
                return AppShell(
                  location: state.uri.toString(),
                  child: Column(children: [
                    Text('cats=${nav.categories.map((c) => c.path).join(',')}'),
                    Text('pages=${nav.pages.map((p) => p.path).join(',')}'),
                    Expanded(child: child),
                  ]),
                );
              });
            },
            routes: [
              GoRoute(path: '/', builder: (_, _) => const SizedBox.shrink()),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(repo),
            nowProvider.overrideWith((ref) => nowCtrl.stream),
            dailyVersesProvider.overrideWith((ref) async => const []),
          ],
          child: MaterialApp.router(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tickStart = _cairo(2026, 12, 5, 9, 50);
      nowCtrl.add(tickStart);
      await tester.pumpAndSettle();
      expect(find.text('cats=/section/always-sec'), findsOneWidget);
      expect(find.text('pages=/page/always-page'), findsOneWidget);

      final buildsBeforeTick = shellBuilds;
      nowCtrl.add(tickStart.add(const Duration(seconds: 30)));
      await tester.pump();
      nowCtrl.add(tickStart.add(const Duration(seconds: 60)));
      await tester.pump();
      expect(shellBuilds, buildsBeforeTick, reason: 'AppShell must not rebuild on 30s ticks');

      nowCtrl.add(start);
      await tester.pumpAndSettle();
      expect(find.text('cats=/section/sched-sec,/section/always-sec'), findsOneWidget);
      expect(find.text('pages=/page/nav-sched,/page/always-page'), findsOneWidget);
    });
  });

  group('Admin CollectionListScreen scheduled & expired pills across 320/400/1400 px RTL & LTR (#164)', () {
    final futureStart = DateTime.now().toUtc().add(const Duration(days: 10));
    final futureEnd = DateTime.now().toUtc().add(const Duration(days: 20));
    final pastStart = DateTime.now().toUtc().subtract(const Duration(days: 20));
    final pastEnd = DateTime.now().toUtc().subtract(const Duration(days: 10));

    final adminBackend = _FakeAdminBackend({
      'categories': [
        const AdminDoc('cat-1', {'slug': 'sec-1', 'nameAr': 'قسم 1', 'nameEn': 'Section 1', 'visible': true}),
      ],
      'entries': [
        AdminDoc('e-fut', {
          'categoryId': 'cat-1',
          'titleAr': 'عنصر مجدول',
          'titleEn': 'Future Entry',
          'visible': true,
          'startsAt': futureStart,
          'endsAt': futureEnd,
        }),
        AdminDoc('e-exp', {
          'categoryId': 'cat-1',
          'titleAr': 'عنصر منتهي',
          'titleEn': 'Expired Entry',
          'visible': true,
          'startsAt': pastStart,
          'endsAt': pastEnd,
        }),
      ],
      'pages': [
        AdminDoc('p-fut', {
          'slug': 'future-page',
          'titleAr': 'صفحة مجدولة',
          'titleEn': 'Future Page',
          'placement': PagePlacements.section,
          'categoryId': 'cat-1',
          'visible': true,
          'startsAt': futureStart,
          'endsAt': futureEnd,
        }),
        AdminDoc('p-exp', {
          'slug': 'expired-page',
          'titleAr': 'صفحة منتهية',
          'titleEn': 'Expired Page',
          'placement': PagePlacements.link,
          'visible': true,
          'startsAt': pastStart,
          'endsAt': pastEnd,
        }),
      ],
    });

    for (final width in [320.0, 400.0, 1400.0]) {
      for (final locale in const [Locale('ar'), Locale('en')]) {
        testWidgets('pages and categories lists show scheduled & expired pills (${width}px ${locale.languageCode})',
            (tester) async {
          registerAdminStrings();
          tester.view.physicalSize = Size(width, 1600);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          final schedLabel = locale.languageCode == 'ar' ? 'مجدول' : 'Scheduled';
          final expLabel = locale.languageCode == 'ar' ? 'منتهي' : 'Expired';

          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                locale: locale,
                supportedLocales: const [Locale('ar'), Locale('en')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                theme: buildTheme(locale),
                home: CollectionListScreen(repo: adminBackend, def: collectionById('pages')!),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.descendant(of: find.byKey(const ValueKey('p-fut')), matching: find.text(schedLabel)),
              findsOneWidget);
          expect(find.descendant(of: find.byKey(const ValueKey('p-exp')), matching: find.text(expLabel)),
              findsOneWidget);

          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                locale: locale,
                supportedLocales: const [Locale('ar'), Locale('en')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                theme: buildTheme(locale),
                home: CollectionListScreen(repo: adminBackend, def: collectionById('categories')!),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.descendant(of: find.byKey(const ValueKey('entry-e-fut')), matching: find.text(schedLabel)),
              findsOneWidget);
          expect(find.descendant(of: find.byKey(const ValueKey('entry-e-exp')), matching: find.text(expLabel)),
              findsOneWidget);
          expect(
              find.descendant(of: find.byKey(const Key('sectionPageRow-p-fut')), matching: find.text(schedLabel)),
              findsOneWidget);
        });
      }
    }
  });

  group('Admin CollectionListScreen boundary-aware schedule refresh (#164)', () {
    testWidgets('pages row drops Scheduled tag at startsAt, shows Expired at endsAt, and leaves no timer after dispose',
        (tester) async {
      registerAdminStrings();
      var fakeNow = _cairo(2026, 12, 5, 12, 0, 0);
      final backend = _FakeAdminBackend({
        'pages': [
          AdminDoc('p-win', {
            'slug': 'timed-page',
            'titleAr': 'صفحة موقتة',
            'titleEn': 'Timed Page',
            'placement': PagePlacements.link,
            'visible': true,
            'startsAt': _cairo(2026, 12, 5, 12, 0, 5).toUtc(),
            'endsAt': _cairo(2026, 12, 5, 12, 0, 20).toUtc(),
          }),
        ],
      });

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: CollectionListScreen(
              repo: backend,
              def: collectionById('pages')!,
              now: () => fakeNow,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.descendant(of: find.byKey(const ValueKey('p-win')), matching: find.text('مجدول')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('p-win')), matching: find.text('منتهي')), findsNothing);

      // Advance past startsAt (+5s) + 1s timer margin without any external rebuild.
      fakeNow = _cairo(2026, 12, 5, 12, 0, 6);
      await tester.pump(const Duration(seconds: 6));

      expect(find.descendant(of: find.byKey(const ValueKey('p-win')), matching: find.text('مجدول')), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('p-win')), matching: find.text('منتهي')), findsNothing);

      // Advance past endsAt (+20s from start = +15s from 12:00:06).
      fakeNow = _cairo(2026, 12, 5, 12, 0, 21);
      await tester.pump(const Duration(seconds: 15));

      expect(find.descendant(of: find.byKey(const ValueKey('p-win')), matching: find.text('مجدول')), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('p-win')), matching: find.text('منتهي')), findsOneWidget);

      // Disposing must cancel any timer without pending-timer assertions.
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'categories screen refreshes entry Scheduled tag and empty-category warning at startsAt and clamps >24h timers',
        (tester) async {
      registerAdminStrings();
      var fakeNow = _cairo(2026, 12, 5, 12, 0, 0);
      final backend = _FakeAdminBackend({
        'categories': [
          const AdminDoc('cat-1', {'slug': 'sec-1', 'nameAr': 'قسم مجدول', 'visible': true}),
        ],
        'entries': [
          AdminDoc('e-win', {
            'categoryId': 'cat-1',
            'titleAr': 'عنصر موقت',
            'visible': true,
            'startsAt': _cairo(2026, 12, 5, 12, 0, 5).toUtc(),
            'endsAt': _cairo(2026, 12, 15, 12, 0, 0).toUtc(), // > 24h away
          }),
        ],
        'pages': const [],
      });

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: CollectionListScreen(
              repo: backend,
              def: collectionById('categories')!,
              now: () => fakeNow,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.descendant(of: find.byKey(const ValueKey('entry-e-win')), matching: find.text('مجدول')),
          findsOneWidget);
      expect(find.descendant(of: find.byKey(const ValueKey('cat-1')), matching: find.text('فارغ، غير ظاهر للزوار')),
          findsOneWidget);

      // Advance past startsAt -> Scheduled pill and empty-category warning both disappear.
      fakeNow = _cairo(2026, 12, 5, 12, 0, 6);
      await tester.pump(const Duration(seconds: 6));

      expect(
          find.descendant(of: find.byKey(const ValueKey('entry-e-win')), matching: find.text('مجدول')), findsNothing);
      expect(find.descendant(of: find.byKey(const ValueKey('cat-1')), matching: find.text('فارغ، غير ظاهر للزوار')),
          findsNothing);

      // Advance 24h to exercise capped long-duration rescheduling; still active, not expired.
      fakeNow = fakeNow.add(const Duration(hours: 24));
      await tester.pump(const Duration(hours: 24));
      expect(
          find.descendant(of: find.byKey(const ValueKey('entry-e-win')), matching: find.text('منتهي')), findsNothing);

      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });

    testWidgets('reschedules timer when stream data updates to an earlier startsAt', (tester) async {
      registerAdminStrings();
      var fakeNow = _cairo(2026, 12, 5, 12, 0, 0);
      final pagesCtrl = StreamController<List<AdminDoc>>.broadcast();
      addTearDown(pagesCtrl.close);
      final backend = _StreamOverrideAdminBackend({'pages': pagesCtrl.stream});

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: CollectionListScreen(
              repo: backend,
              def: collectionById('pages')!,
              now: () => fakeNow,
            ),
          ),
        ),
      );

      pagesCtrl.add([
        AdminDoc('p-dyn', {
          'slug': 'dyn-page',
          'titleAr': 'صفحة متغيرة',
          'visible': true,
          'startsAt': _cairo(2026, 12, 5, 12, 0, 30).toUtc(),
        }),
      ]);
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const ValueKey('p-dyn')), matching: find.text('مجدول')), findsOneWidget);

      // Move startsAt earlier to +4s; rescheduled timer should fire at +5s.
      pagesCtrl.add([
        AdminDoc('p-dyn', {
          'slug': 'dyn-page',
          'titleAr': 'صفحة متغيرة',
          'visible': true,
          'startsAt': _cairo(2026, 12, 5, 12, 0, 4).toUtc(),
        }),
      ]);
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const ValueKey('p-dyn')), matching: find.text('مجدول')), findsOneWidget);

      fakeNow = _cairo(2026, 12, 5, 12, 0, 5);
      await tester.pump(const Duration(seconds: 5));
      expect(find.descendant(of: find.byKey(const ValueKey('p-dyn')), matching: find.text('مجدول')), findsNothing);

      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });

    test('nearestAdminScheduleBoundaryUtc picks nearest future boundary by collection', () {
      final nowUtc = DateTime.utc(2026, 12, 5, 10, 0, 0);
      expect(
        nearestAdminScheduleBoundaryUtc(
          'priests',
          [AdminDoc('p1', {'startsAt': nowUtc.add(const Duration(seconds: 5))})],
          nowUtc,
        ),
        isNull,
      );
      expect(
        nearestAdminScheduleBoundaryUtc(
          'pages',
          [
            AdminDoc('past', {'startsAt': nowUtc, 'endsAt': nowUtc.subtract(const Duration(seconds: 1))}),
            AdminDoc('next', {'startsAt': nowUtc.add(const Duration(seconds: 30))}),
            AdminDoc('endNow', {'endsAt': nowUtc}),
          ],
          nowUtc,
        ),
        nowUtc,
      );
      expect(
        nearestAdminScheduleBoundaryUtc(
          'alerts',
          [
            AdminDoc('a1', {
              'startsAt': nowUtc.add(const Duration(seconds: 2)),
              'endsAt': nowUtc.add(const Duration(seconds: 20)),
            }),
          ],
          nowUtc,
        ),
        nowUtc.add(const Duration(seconds: 2)),
      );
    });
  });
}

class _StreamOverrideAdminBackend extends _FakeAdminBackend {
  final Map<String, Stream<List<AdminDoc>>> streams;
  _StreamOverrideAdminBackend(this.streams) : super(const {});

  @override
  Stream<List<AdminDoc>> watch(String collection) => streams[collection] ?? Stream.value(const []);
}
