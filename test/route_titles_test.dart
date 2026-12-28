import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:church_portal/app.dart';
import 'package:church_portal/core/document_lang.dart';
import 'package:church_portal/core/locale_storage.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/item_detail.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/router.dart';
import 'package:church_portal/state/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _siteAr = 'كنيسة مكسيموس ودوماديوس';
const _siteEn = 'St. Maximus & Domadius Church';

class _MemLangStore extends LanguageStore {
  String? code;
  _MemLangStore([this.code]);
  @override
  String? read() => code;
  @override
  void write(String value) => code = value;
}

SeedData _seedData() {
  final raw = jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>;
  return SeedData(raw);
}

class _TitleHarness {
  final ProviderContainer container;
  final List<DocumentHeadSpec> specs;
  const _TitleHarness(this.container, this.specs);
}

class _HarnessConfig {
  final String? savedLang;
  final bool assistantVisible;
  final FeatureSettings? features;
  final List<CustomCategory>? categories;
  final List<CustomPage>? pages;

  const _HarnessConfig({
    this.savedLang,
    this.assistantVisible = true,
    this.features,
    this.categories,
    this.pages,
  });
}

Future<_TitleHarness> _pumpPortal(WidgetTester tester, [_HarnessConfig cfg = const _HarnessConfig()]) async {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final specs = <DocumentHeadSpec>[];
  debugOnRouteMeta = specs.add;
  addTearDown(() {
    debugOnRouteMeta = null;
    resetDocumentHeadState();
  });

  final seed = _seedData();
  final container = ProviderContainer(overrides: [
    repositoryProvider.overrideWithValue(SeedRepository(seed)),
    nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 8, 12 * 60).toUtc())),
    connectivityProvider.overrideWithValue(const AsyncData(true)),
    languageStoreProvider.overrideWithValue(_MemLangStore(cfg.savedLang)),
    assistantVisibleProvider.overrideWithValue(cfg.assistantVisible),
    if (cfg.features != null) featuresProvider.overrideWithValue(cfg.features!),
    if (cfg.categories != null) rawCategoriesProvider.overrideWith((_) => Stream.value(cfg.categories!)),
    if (cfg.pages != null) rawPagesProvider.overrideWith((_) => Stream.value(cfg.pages!)),
  ]);
  addTearDown(container.dispose);

  await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const ChurchPortalApp()));
  await _drain(tester);
  return _TitleHarness(container, specs);
}

Future<void> _drain(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<DocumentHeadSpec> _visit(WidgetTester tester, _TitleHarness h, String location) async {
  h.container.read(routerProvider).go(location);
  await _drain(tester);
  return h.specs.last;
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  tearDown(resetDocumentHeadState);

  group('document_lang pure title helpers', () {
    test('formatDocumentTitle puts topic first and collapses blank or duplicate topics', () {
      expect(
        (
          formatDocumentTitle(topic: 'Mass times', siteName: _siteEn),
          formatDocumentTitle(topic: '  ', siteName: _siteEn),
          formatDocumentTitle(topic: _siteEn, siteName: _siteEn),
          formatDocumentTitle(topic: 'مواعيد القداسات', siteName: _siteAr),
        ),
        (
          'Mass times - $_siteEn',
          _siteEn,
          _siteEn,
          'مواعيد القداسات - $_siteAr',
        ),
      );
    });

    test('routeTitleKeyForPath maps static routes, normalizes URLs, and falls back on dynamic prefixes', () {
      final expected = {
        '/': 'home',
        '': 'home',
        '/about/': 'about',
        '/mass-schedule?day=5': 'massSchedule',
        '/church-education#stage': 'education',
        '/church-activities': 'activities',
        '/public-services': 'publicServices',
        '/contact': 'contact',
        '/search': 'search',
        '/notifications': 'notifications',
        '/ask': 'ask',
        '/admin': 'admin',
        '/readings/2026-11-08': 'readings',
        '/about/priests/p1': 'about',
        '/church-education/m1': 'education',
        '/section/youth': null,
      };
      for (final entry in expected.entries) {
        expect(routeTitleKeyForPath(entry.key), entry.value, reason: entry.key);
      }
    });

    test('routeHeadSpec preserves canonical/noindex rules alongside title', () {
      final indexable = routeHeadSpec(path: '/about', indexable: true, title: 'About - $_siteEn');
      final nonIndexable = routeHeadSpec(path: '/admin', indexable: false, title: 'Admin - $_siteEn');
      expect(
        (indexable.canonicalUrl, indexable.noIndex, indexable.title),
        ('$kCanonicalOrigin/about', false, 'About - $_siteEn'),
      );
      expect(
        (nonIndexable.canonicalUrl, nonIndexable.noIndex, nonIndexable.title),
        (null, true, 'Admin - $_siteEn'),
      );
    });

    test('activeDocumentTitleForLanguage matches active language and normalized path only', () {
      setDocumentLanguage('en');
      setDocumentRouteMeta(path: '/about', indexable: true, title: 'About - $_siteEn');
      expect(
        (
          activeDocumentTitleForLanguage('en', path: '/about/'),
          activeDocumentTitleForLanguage('ar', path: '/about'),
          activeDocumentTitleForLanguage('en', path: '/contact'),
        ),
        ('About - $_siteEn', null, null),
      );
    });
  });

  group('static route titles in Arabic and English', () {
    const allOpen = FeatureSettings(pushSettings: PushSettings(enabled: true));

    testWidgets('every static route sets a distinct localized Arabic title and preserves SEO rules', (tester) async {
      final h = await _pumpPortal(tester, const _HarnessConfig(features: allOpen));
      final cases = <(String, String, String?, bool)>[
        ('/', 'الرئيسية - $_siteAr', '$kCanonicalOrigin/', false),
        ('/about', 'عن الكنيسة - $_siteAr', '$kCanonicalOrigin/about', false),
        ('/mass-schedule', 'مواعيد القداسات - $_siteAr', '$kCanonicalOrigin/mass-schedule', false),
        ('/church-education', 'التربية الكنسية - $_siteAr', '$kCanonicalOrigin/church-education', false),
        ('/church-activities', 'الأنشطة - $_siteAr', '$kCanonicalOrigin/church-activities', false),
        ('/public-services', 'الخدمات العامة - $_siteAr', '$kCanonicalOrigin/public-services', false),
        ('/contact', 'تواصل معنا - $_siteAr', '$kCanonicalOrigin/contact', false),
        ('/search', 'بحث - $_siteAr', null, true),
        ('/notifications', 'الإشعارات - $_siteAr', null, true),
        ('/ask', 'اسأل الكنيسة - $_siteAr', '$kCanonicalOrigin/ask', false),
        ('/admin', 'لوحة التحكم - $_siteAr', null, true),
      ];
      final seen = <String>{};
      for (final c in cases) {
        final spec = await _visit(tester, h, c.$1);
        expect((spec.title, spec.canonicalUrl, spec.noIndex), (c.$2, c.$3, c.$4), reason: c.$1);
        seen.add(spec.title);
      }
      expect(seen.length, cases.length);
    });

    testWidgets('every static route sets a distinct localized English title when English is active', (tester) async {
      final h = await _pumpPortal(tester, const _HarnessConfig(savedLang: 'en', features: allOpen));
      final cases = <(String, String)>[
        ('/', 'Home - $_siteEn'),
        ('/about', 'About - $_siteEn'),
        ('/mass-schedule', 'Mass times - $_siteEn'),
        ('/church-education', 'Church education - $_siteEn'),
        ('/church-activities', 'Activities - $_siteEn'),
        ('/public-services', 'Public services - $_siteEn'),
        ('/contact', 'Contact us - $_siteEn'),
        ('/search', 'Search - $_siteEn'),
        ('/notifications', 'Notifications - $_siteEn'),
        ('/ask', 'Ask the church - $_siteEn'),
        ('/admin', 'Admin - $_siteEn'),
      ];
      for (final c in cases) {
        final spec = await _visit(tester, h, '${c.$1}?lang=en');
        expect(spec.title, c.$2, reason: c.$1);
      }
    });
  });

  group('dynamic, gated, and 404 route titles', () {
    testWidgets('readings, custom category, and custom page routes set loaded titles and unavailable fallbacks',
        (tester) async {
      final cat = const CustomCategory(id: 'c1', slug: 'youth', nameAr: 'خدمة الشباب', nameEn: 'Youth Ministry');
      final page = const CustomPage(
        id: 'p1',
        slug: 'donations',
        titleAr: 'التبرعات',
        titleEn: 'Donations',
        blocks: [PageBlock(type: BlockTypes.paragraph, textAr: 'تفاصيل', textEn: 'Details')],
      );
      final h = await _pumpPortal(tester, _HarnessConfig(savedLang: 'en', categories: [cat], pages: [page]));

      final readings = await _visit(tester, h, '/readings/2026-11-08?lang=en');
      expect((readings.title, readings.noIndex), ('Daily readings (8 Nov 2026) - $_siteEn', false));

      final badReadings = await _visit(tester, h, '/readings/2026-13-45?lang=en');
      expect((badReadings.title, badReadings.canonicalUrl, badReadings.noIndex),
          ('Daily readings - $_siteEn', null, true));

      final foundCat = await _visit(tester, h, '/section/youth?lang=en');
      expect((foundCat.title, foundCat.noIndex), ('Youth Ministry - $_siteEn', false));

      final missingCat = await _visit(tester, h, '/section/missing?lang=en');
      expect((missingCat.title, missingCat.noIndex), ('This page is not available - $_siteEn', true));

      final foundPage = await _visit(tester, h, '/page/donations?lang=en');
      expect((foundPage.title, foundPage.noIndex), ('Donations - $_siteEn', false));

      final missingPage = await _visit(tester, h, '/page/missing?lang=en');
      expect((missingPage.title, missingPage.noIndex), ('This page is not available - $_siteEn', true));
    });

    testWidgets('all DetailKind routes set item titles and unavailable/section-off fallbacks', (tester) async {
      final seed = _seedData();
      final h = await _pumpPortal(tester, const _HarnessConfig(savedLang: 'en'));
      final meeting = seed.list('meetings', Meeting.fromMap).first;
      final activity = seed.list('activities', Activity.fromMap).first;
      final facility = seed.list('facilities', Facility.fromMap).firstWhere((f) => detailItemHasContent(f));
      final priest = seed.list('priests', Priest.fromMap, sort: (a, b) => a.order.compareTo(b.order)).first;
      final saint = seed.saints.first;
      final milestone = seed.milestones.first;

      final detailCases = <(String, String)>[
        (detailPathFor(DetailKind.meeting, meeting.id), meeting.nameEn.isNotEmpty ? meeting.nameEn : meeting.nameAr),
        (detailPathFor(DetailKind.activity, activity.id),
            activity.titleEn.isNotEmpty ? activity.titleEn : activity.titleAr),
        (detailPathFor(DetailKind.facility, facility.id),
            facility.nameEn.isNotEmpty ? facility.nameEn : facility.nameAr),
        (detailPathFor(DetailKind.priest, priest.id), priest.nameEn.isNotEmpty ? priest.nameEn : priest.name),
        (detailPathFor(DetailKind.saint, saint.id), saint.nameEn.isNotEmpty ? saint.nameEn : saint.nameAr),
        (detailPathFor(DetailKind.milestone, milestone.id),
            milestone.titleEn.isNotEmpty ? milestone.titleEn : milestone.titleAr),
      ];

      for (final c in detailCases) {
        final spec = await _visit(tester, h, '${c.$1}?lang=en');
        expect((spec.title, spec.noIndex), ('${c.$2} - $_siteEn', false), reason: c.$1);
      }

      final missing = await _visit(tester, h, '/about/priests/no-such-id?lang=en');
      expect((missing.title, missing.canonicalUrl, missing.noIndex),
          ('This page is not available - $_siteEn', null, true));
    });

    testWidgets('disabled sections, unavailable assistant, and 404 emit localized non-indexable titles',
        (tester) async {
      final h = await _pumpPortal(
        tester,
        const _HarnessConfig(
          savedLang: 'en',
          assistantVisible: false,
          features: FeatureSettings(sections: {Sections.activities: false}),
        ),
      );

      final gated = await _visit(tester, h, '/church-activities?lang=en');
      expect((gated.title, gated.canonicalUrl, gated.noIndex),
          ('This section is not available right now - $_siteEn', null, true));

      final askOff = await _visit(tester, h, '/ask?lang=en');
      expect((askOff.title, askOff.canonicalUrl, askOff.noIndex),
          ('This section is not available right now - $_siteEn', null, true));

      final notFound = await _visit(tester, h, '/does-not-exist?lang=en');
      expect((notFound.title, notFound.canonicalUrl, notFound.noIndex),
          ('Page not found - $_siteEn', null, true));
    });
  });

  group('locale switches and ChurchPortalApp rebuild resilience', () {
    testWidgets('switching locale via ?lang=en and toggle updates title immediately', (tester) async {
      final h = await _pumpPortal(tester);
      final arSpec = await _visit(tester, h, '/mass-schedule');
      expect(arSpec.title, 'مواعيد القداسات - $_siteAr');

      final enSpec = await _visit(tester, h, '/mass-schedule?lang=en');
      expect(enSpec.title, 'Mass times - $_siteEn');

      h.container.read(localeProvider.notifier).toggle();
      await _drain(tester);
      expect(h.specs.last.title, 'مواعيد القداسات - $_siteAr');
    });

    testWidgets('rebuilding ChurchPortalApp on theme or contentReady changes keeps the active route title',
        (tester) async {
      final readyCtrl = StreamController<bool>.broadcast();
      final themeCtrl = StreamController<ActiveTheme>.broadcast();
      addTearDown(readyCtrl.close);
      addTearDown(themeCtrl.close);

      tester.view.physicalSize = const Size(1200, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final specs = <DocumentHeadSpec>[];
      debugOnRouteMeta = specs.add;
      addTearDown(() {
        debugOnRouteMeta = null;
        resetDocumentHeadState();
      });

      final readyProvider = StreamProvider<bool>((_) => readyCtrl.stream);
      final themeStreamProvider = StreamProvider<ActiveTheme>((_) => themeCtrl.stream);
      final occasions = const FeatureSettings().occasions;
      final defaultTheme = ActiveTheme(
        'default',
        ThemeSource.fallback,
        occasions.paletteFor('default'),
      );
      final paschaTheme = ActiveTheme(
        'pascha',
        ThemeSource.manual,
        occasions.paletteFor('pascha'),
      );
      final container = ProviderContainer(overrides: [
        repositoryProvider.overrideWithValue(SeedRepository(_seedData())),
        nowProvider.overrideWith((_) => Stream.value(CairoTime.at(2026, 11, 8, 12 * 60).toUtc())),
        connectivityProvider.overrideWithValue(const AsyncData(true)),
        languageStoreProvider.overrideWithValue(_MemLangStore('en')),
        contentReadyProvider.overrideWith((ref) => ref.watch(readyProvider).value ?? false),
        activeThemeProvider.overrideWith((ref) => ref.watch(themeStreamProvider).value ?? defaultTheme),
      ]);
      addTearDown(container.dispose);

      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const ChurchPortalApp()));
      await _drain(tester);
      container.read(routerProvider).go('/mass-schedule?lang=en');
      await _drain(tester);

      readyCtrl.add(true);
      themeCtrl.add(paschaTheme);
      await _drain(tester);

      final titleWidget = tester.widget<Title>(find.byType(Title));
      expect(titleWidget.title, 'Mass times - $_siteEn');
    });
  });
}
