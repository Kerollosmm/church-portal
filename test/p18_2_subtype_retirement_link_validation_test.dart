import 'dart:convert';
import 'dart:io';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_strings.dart' show adminStrings;
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/pages/custom_page.dart';
import 'package:church_portal/ui/pages/home_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'admin/admin_test_helpers.dart';

SeedData _loadSeed() =>
    SeedData(jsonDecode(File('assets/seed/seed.json').readAsStringSync()) as Map<String, dynamic>);

Widget _wrapApp(Widget child, {Locale locale = const Locale('ar')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: child,
    );

void main() {
  group('P18-2: Contact booking subtype retirement (domain)', () {
    test('newSubtypeKey skips both active and retired keys', () {
      expect(newSubtypeKey(const ['wedding', 'condolence']), 'type1');
      expect(newSubtypeKey(const ['wedding'], retired: const ['type1']), 'type2');
      expect(newSubtypeKey(const ['type1', 'type3'], retired: const ['type2']), 'type4');
    });

    test('ContactSettings parses, serializes, and preserves retiredSubtypes across withoutWedding', () {
      final raw = {
        'categories': {
          'c2': ContactSettings.defaults.bySlot('c2')!.encode(),
        },
        'retiredSubtypes': ['type2', 'type1', 'Bad Key', 42],
      };
      final parsed = ContactSettings.fromMap(raw);
      expect(parsed.retiredSubtypes, {'type1', 'type2'});

      final withoutWedding = parsed.withoutWedding();
      expect(withoutWedding.retiredSubtypes, {'type1', 'type2'});
      expect(withoutWedding.bySlot('c2')!.subtypes.map((s) => s.key), ['condolence']);

      final serialized = parsed.toMap();
      expect(serialized['retiredSubtypes'], ['type1', 'type2']);
      expect(ContactSettings.defaults.toMap().containsKey('retiredSubtypes'), isFalse);
    });
  });

  group('P18-2: ContactCategoriesScreen subtype retirement', () {
    testWidgets('deleting and re-adding a booking subtype never recycles typeN and persists retiredSubtypes',
        (tester) async {
      final initial = ContactSettings(
        const [
          ContactCategory(
            slot: 'c2',
            labelAr: 'حجز قاعة',
            labelEn: 'Hall booking',
            kind: ContactKinds.booking,
            order: 10,
            subtypes: [
              ContactSubtype('wedding', 'فرح', 'Wedding'),
              ContactSubtype('type1', 'مؤتمر', 'Conference'),
            ],
          ),
        ],
        retiredSubtypes: const {'legacy_sub'},
      );
      final repo = TestAdminBackend(initialDocs: {'settings/contact': initial.toMap()});
      await tester.pumpWidget(_wrapApp(ContactCategoriesScreen(repo: repo)));
      await tester.pumpAndSettle();

      // Remove the type1 subtype row (confirming the retirement dialog).
      final removeSubBtn = find.descendant(
        of: find.byKey(const ValueKey('sub-c2-type1')),
        matching: find.byType(IconButton),
      );
      await tester.ensureVisible(removeSubBtn);
      await tester.pumpAndSettle();
      await tester.tap(removeSubBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      // Add a new subtype row -> must receive type2 (never recycle type1).
      final addSubBtn = find.byKey(const ValueKey('addSub-c2'));
      await tester.ensureVisible(addSubBtn);
      await tester.tap(addSubBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('sub-c2-type1')), findsNothing);
      expect(find.byKey(const ValueKey('sub-c2-type2')), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('subAr-c2-type2-1')), 'خطوبة');
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();

      final saved = ContactSettings.fromMap(repo.docs['settings/contact']);
      expect(saved.bySlot('c2')!.subtypes.map((s) => s.key), ['wedding', 'type2']);
      expect(saved.retiredSubtypes, {'legacy_sub', 'type1'});
    });

    testWidgets('discarding edits restores previously saved retiredSubtypes', (tester) async {
      final initial = ContactSettings(
        const [
          ContactCategory(
            slot: 'c2',
            labelAr: 'حجز قاعة',
            kind: ContactKinds.booking,
            order: 10,
            subtypes: [ContactSubtype('type2', 'خطوبة', '')],
          ),
        ],
        retiredSubtypes: const {'type1'},
      );
      final repo = TestAdminBackend(initialDocs: {'settings/contact': initial.toMap()});
      await tester.pumpWidget(_wrapApp(ContactCategoriesScreen(repo: repo)));
      await tester.pumpAndSettle();

      // Remove type2 (confirming dialog), then cancel edits.
      final removeBtn = find.descendant(
        of: find.byKey(const ValueKey('sub-c2-type2')),
        matching: find.byType(IconButton),
      );
      await tester.ensureVisible(removeBtn);
      await tester.tap(removeBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();

      // Discarding restores the removed type2 row.
      expect(find.byKey(const ValueKey('sub-c2-type2')), findsOneWidget);

      // Adding a subtype after discard must still skip persisted type1 and active type2 -> type3.
      final addSubBtn = find.byKey(const ValueKey('addSub-c2'));
      await tester.ensureVisible(addSubBtn);
      await tester.tap(addSubBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sub-c2-type3')), findsOneWidget);
    });

    testWidgets('blocks destructive edits that would exceed 64 retiredSubtypes without truncation', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final sixtyThreeRetired = {for (var i = 1; i <= 63; i++) 'old_$i'};
      final initial = ContactSettings(
        const [
          ContactCategory(
            slot: 'c1',
            labelAr: 'استفسار عام',
            kind: ContactKinds.general,
            order: 10,
          ),
          ContactCategory(
            slot: 'c2',
            labelAr: 'حجز قاعة',
            kind: ContactKinds.booking,
            order: 20,
            subtypes: [
              ContactSubtype('sub_a', 'خطوبة', ''),
              ContactSubtype('sub_b', 'أكليل', ''),
            ],
          ),
        ],
        retiredSubtypes: sixtyThreeRetired,
      );
      final repo = TestAdminBackend(initialDocs: {'settings/contact': initial.toMap()});
      await tester.pumpWidget(_wrapApp(ContactCategoriesScreen(repo: repo)));
      await tester.pumpAndSettle();

      // Removing booking category c2 would retire 2 new subtypes (63 + 2 = 65 > 64):
      // blocked before confirmation dialog, c2 stays intact, localized SnackBar shown.
      final removeCatBtn = find.byKey(const ValueKey('removeCat-c2'));
      await tester.ensureVisible(removeCatBtn);
      await tester.tap(removeCatBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('contactCat-c2')), findsOneWidget);
      expect(find.byKey(const ValueKey('sub-c2-sub_a')), findsOneWidget);
      expect(find.byKey(const ValueKey('sub-c2-sub_b')), findsOneWidget);
      expect(
        find.text(adminStrings['retiredSubtypesLimitReached']![0].replaceAll('{max}', '64')),
        findsOneWidget,
      );

      // Removing 1 subtype (63 + 1 = 64) succeeds after confirmation, then removing the 2nd (64 + 1 = 65) is blocked.
      final removeSubA = find.descendant(
        of: find.byKey(const ValueKey('sub-c2-sub_a')),
        matching: find.byType(IconButton),
      );
      await tester.ensureVisible(removeSubA);
      await tester.tap(removeSubA);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sub-c2-sub_a')), findsNothing);

      final removeSubB = find.descendant(
        of: find.byKey(const ValueKey('sub-c2-sub_b')),
        matching: find.byType(IconButton),
      );
      await tester.ensureVisible(removeSubB);
      await tester.tap(removeSubB);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('sub-c2-sub_b')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();
      final saved = ContactSettings.fromMap(repo.docs['settings/contact']);
      expect(saved.retiredSubtypes, {...sixtyThreeRetired, 'sub_a'});
    });
  });

  group('P18-2: canonicalRoute, resolvePublicLink & isPageBlockVisible', () {
    test('canonicalRoute normalizes valid routes/aliases and rejects dead or admin paths', () {
      expect(canonicalRoute('/'), '/');
      expect(canonicalRoute('/mass-schedule/'), '/mass-schedule');
      expect(canonicalRoute('/activities'), '/church-activities');
      expect(canonicalRoute('/activities/?day=1#top', preserveQuery: true), '/church-activities?day=1#top');
      expect(canonicalRoute('/priests'), '/about');
      expect(canonicalRoute('/notices'), '/notifications');
      expect(canonicalRoute('/donations?lang=en', preserveQuery: true), '/donations?lang=en');
      expect(canonicalRoute('/readings/2026-12-15'), '/readings/2026-12-15');
      expect(canonicalRoute('/church-education/m1/'), '/church-education/m1');
      expect(canonicalRoute('/about/priests/p1'), '/about/priests/p1');
      expect(canonicalRoute('/donations'), '/donations');
      expect(canonicalRoute('/page/youth-guide'), '/page/youth-guide');
      expect(canonicalRoute('/section/youth-trips/'), '/section/youth-trips');

      for (final bad in const [
        '',
        'https://example.org',
        '//evil.example',
        '/clinics',
        '/clinics/c1',
        '/admin',
        '/admin/settings',
        '/unknown',
        '/page',
        '/page/',
        '/page/Bad_Slug',
        '/page/a/b',
        '/section',
        '/section/',
        '/section/a/b',
        '/readings/not-a-date',
        '/mass-schedule/extra',
        '/about/../admin',
      ]) {
        expect(canonicalRoute(bad), isNull, reason: 'should reject $bad');
      }
    });

    test('resolvePublicLink and isPageBlockVisible suppress disabled, dead, and missing custom targets', () {
      const fActivitiesOff = FeatureSettings(sections: {Sections.activities: false});
      const fPushOff = FeatureSettings(pushSettings: PushSettings(enabled: false));
      const fPagesOff = FeatureSettings(sections: {Sections.customPages: false});
      const pages = [CustomPage(id: 'p1', slug: 'youth-guide', titleAr: 'دليل الشباب')];
      const cats = [CustomCategory(id: 'c1', slug: 'youth', nameAr: 'الشباب')];

      expect(resolvePublicLink('/activities', features: fActivitiesOff), isNull);
      expect(resolvePublicLink('/notices', features: fPushOff), isNull);
      expect(resolvePublicLink('/page/youth-guide', features: fPagesOff, pages: pages), isNull);
      expect(resolvePublicLink('/page/youth-guide', features: FeatureSettings.defaults, pages: const []), isNull);
      expect(resolvePublicLink('/donations?lang=en', features: FeatureSettings.defaults, pages: const []),
          '/donations?lang=en');
      expect(resolvePublicLink('/clinics', features: FeatureSettings.defaults), isNull);
      expect(resolvePublicLink('/admin', features: FeatureSettings.defaults), isNull);
      expect(resolvePublicLink('/section/youth/', features: FeatureSettings.defaults, categories: cats),
          '/section/youth');
      expect(resolvePublicLink('https://example.org/x', features: fActivitiesOff), 'https://example.org/x');

      expect(
        isPageBlockVisible(const PageBlock(type: BlockTypes.button, url: '/clinics'),
            features: FeatureSettings.defaults),
        isFalse,
      );
      expect(
        isPageBlockVisible(const PageBlock(type: BlockTypes.link, url: '/admin'), features: FeatureSettings.defaults),
        isFalse,
      );
      expect(
        isPageBlockVisible(const PageBlock(type: BlockTypes.button, url: '/activities'), features: fActivitiesOff),
        isFalse,
      );
      expect(
        isPageBlockVisible(
          const PageBlock(type: BlockTypes.button, url: '/donations'),
          features: FeatureSettings.defaults,
          pages: pages,
        ),
        isTrue,
      );
    });
  });

  group('P18-2: HomePage banner & CustomPageView widget validation', () {
    Future<void> pumpHomeBanner(
      WidgetTester tester, {
      required FeatureSettings features,
      List<CustomPage> pages = const [],
      Locale locale = const Locale('ar'),
    }) async {
      tester.view.physicalSize = const Size(1000, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(path: '/', builder: (_, _) => const HomePage()),
          GoRoute(
            path: '/church-activities',
            builder: (_, _) => const Scaffold(body: Text('ActivitiesDest')),
          ),
          GoRoute(
            path: '/page/:slug',
            builder: (_, _) => const Scaffold(body: Text('PageDest')),
          ),
        ],
      );
      final seed = _loadSeed();
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(seed)),
            featuresProvider.overrideWithValue(features),
            rawPagesProvider.overrideWith((_) => Stream.value(pages)),
            connectivityProvider.overrideWith((_) => Stream.value(false)),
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
      await tester.pump(const Duration(milliseconds: 50));
    }

    testWidgets('HomePage banner suppresses dead (/clinics) and disabled-alias (/activities) links', (tester) async {
      final bannerFinder = find.byKey(const ValueKey('home-banner'));
      final bannerCta = find.descendant(of: bannerFinder, matching: find.text('اعرف المزيد'));

      await pumpHomeBanner(
        tester,
        features: const FeatureSettings(
          bannerEnabled: true,
          bannerAr: 'تنويه مهم',
          bannerLink: '/clinics',
        ),
      );
      expect(find.text('تنويه مهم'), findsOneWidget);
      expect(bannerCta, findsNothing);

      await pumpHomeBanner(
        tester,
        features: const FeatureSettings(
          sections: {Sections.activities: false},
          bannerEnabled: true,
          bannerAr: 'تنويه الأنشطة',
          bannerLink: '/activities',
        ),
      );
      expect(find.text('تنويه الأنشطة'), findsOneWidget);
      expect(bannerCta, findsNothing);
    });

    testWidgets('HomePage banner resolves /page/youth-guide when page exists and hides when missing',
        (tester) async {
      final bannerFinder = find.byKey(const ValueKey('home-banner'));
      final bannerCta = find.descendant(of: bannerFinder, matching: find.text('اعرف المزيد'));

      // Missing page -> CTA suppressed.
      await pumpHomeBanner(
        tester,
        features: const FeatureSettings(
          bannerEnabled: true,
          bannerAr: 'دليل الشباب',
          bannerLink: '/page/youth-guide',
        ),
        pages: const [],
      );
      expect(find.text('دليل الشباب'), findsOneWidget);
      expect(bannerCta, findsNothing);

      // Existing public page -> CTA shown and navigates to /page/youth-guide.
      await pumpHomeBanner(
        tester,
        features: const FeatureSettings(
          bannerEnabled: true,
          bannerAr: 'دليل الشباب',
          bannerLink: '/page/youth-guide',
        ),
        pages: const [CustomPage(id: 'p1', slug: 'youth-guide', titleAr: 'دليل الشباب')],
      );
      expect(bannerCta, findsOneWidget);
      await tester.ensureVisible(bannerCta);
      await tester.tap(bannerCta);
      await tester.pumpAndSettle();
      expect(find.text('PageDest'), findsOneWidget);
    });

    testWidgets('CustomPageView suppresses /clinics and /admin blocks and canonicalizes alias tap', (tester) async {
      String? tappedUrl;
      const page = CustomPage(
        id: 'p-test',
        slug: 'links-p18-2',
        titleAr: 'صفحة تجريبية',
        titleEn: 'Test page',
        blocks: [
          PageBlock(type: BlockTypes.button, textEn: 'Dead Clinics', url: '/clinics'),
          PageBlock(type: BlockTypes.link, textEn: 'Admin Link', url: '/admin'),
          PageBlock(type: BlockTypes.button, textEn: 'Activities Alias', url: '/activities'),
        ],
      );
      final seed = _loadSeed();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositoryProvider.overrideWithValue(SeedRepository(seed)),
            featuresProvider.overrideWithValue(FeatureSettings.defaults),
            rawPagesProvider.overrideWith((_) => Stream.value(const [page])),
            connectivityProvider.overrideWith((_) => Stream.value(false)),
          ],
          child: _wrapApp(
            const Scaffold(body: CustomPageView(slug: 'links-p18-2')),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Dead Clinics'), findsNothing);
      expect(find.text('Admin Link'), findsNothing);
      expect(find.text('Activities Alias'), findsOneWidget);

      // Verify PageBlockView canonicalizes alias URL on tap.
      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: PageBlockView(
              block: const PageBlock(type: BlockTypes.button, textEn: 'Go Activities', url: '/activities/?x=1'),
              onLinkTap: (u) => tappedUrl = u,
            ),
          ),
          locale: const Locale('en'),
        ),
      );
      await tester.tap(find.text('Go Activities'));
      expect(tappedUrl, '/church-activities?x=1');
    });
  });
}
