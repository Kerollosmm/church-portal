import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/daily_verse.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/appearance_editor.dart';
import 'package:church_portal/ui/admin/banner_editor.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('FeaturesEditor widget', () {
    testWidgets('switching a section off and saving writes the flag', (tester) async {
      // Tall enough for the theme chips below the sections card (it grew with
      // the ADR-052 sub-switch), clear of the floating Save button.
      tester.view.physicalSize = const Size(1200, 6000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      FeatureSettings? saved;
      await tester.pumpWidget(adminTestApp(Scaffold(
        body: FeaturesEditor(initial: FeatureSettings.defaults, onSave: (f) async => saved = f),
      )));
      final meetingsSwitch = find.descendant(
          of: find.byKey(const ValueKey('section-meetings')), matching: find.byType(Switch));
      await tester.tap(meetingsSwitch);
      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('features-heroTitleEn')), 'Christmas times are out');
      await tester.pump();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!.enabled(Sections.meetings), isFalse);
      expect(saved!.enabled(Sections.schedule), isTrue);
      expect(saved!.heroTitleEn, 'Christmas times are out');
    });

    testWidgets('rejects an invalid banner link', (tester) async {
      tester.view.physicalSize = const Size(1200, 5000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      FeatureSettings? saved;
      await tester.pumpWidget(adminTestApp(Scaffold(
        body: BannerEditor(initial: FeatureSettings.defaults, onSave: (f) async => saved = f),
      )));
      await tester.enterText(find.byKey(const ValueKey('features-bannerLink')), 'not a link');
      await tester.pump();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      expect(saved, isNull);
    });
  });

  group('PR #12: page headers & footer (FR-G-04) in FeaturesEditor', () {
    Future<void> tall(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1200, 9000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Finder page(String p, String k) => find.byKey(ValueKey('features-page-$p-$k'));

    testWidgets('edits a page header, resets another and keeps the rest', (tester) async {
      await tall(tester);
      FeatureSettings? saved;
      final initial = FeatureSettings.defaults.copyWith(pageHeaders: {
        'ask': const PageCustom(titleEn: 'Ask us', introAr: 'مقدمة'),
        'about': const PageCustom(subtitleAr: 'تاريخنا'),
      });
      await tester.pumpWidget(adminTestApp(Scaffold(body: FeaturesEditor(initial: initial, onSave: (f) async => saved = f))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('features-tab-pages')));
      await tester.pumpAndSettle();
      for (final p in CustomizablePages.all) {
        expect(find.byKey(ValueKey('page-$p')), findsOneWidget, reason: p);
      }
      expect(find.byKey(const ValueKey('pageCustomized-ask')), findsOneWidget);
      expect(find.byKey(const ValueKey('pageCustomized-about')), findsOneWidget);
      expect(find.byKey(const ValueKey('pageCustomized-education')), findsNothing);
      expect(find.text('Customized'), findsNWidgets(2));
      // Collapsed rows keep their fields mounted.
      expect(page('education', 'titleEn'), findsNothing);
      expect(page('education', 'titleEn').hitTestable(), findsNothing);
      await tester.tap(find.byKey(const ValueKey('page-education')));
      await tester.pumpAndSettle();
      await tester.enterText(page('education', 'titleEn'), 'Our education');
      await tester.enterText(page('education', 'introAr'), 'اجتماعات الكنيسة');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pageCustomized-education')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('page-ask')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('pageReset-ask')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pageCustomized-ask')), findsNothing);
      expect(find.byKey(const ValueKey('pageReset-ask')), findsNothing, reason: 'nothing left to reset');
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(saved!.pageHeaders.keys, ['about', 'education']);
      expect(saved!.pageHeader('education'), const PageCustom(titleEn: 'Our education', introAr: 'اجتماعات الكنيسة'));
      expect(saved!.pageHeader('about'), const PageCustom(subtitleAr: 'تاريخنا'));
      expect(saved!.toMap()['pageHeaders'], {
        'about': const PageCustom(subtitleAr: 'تاريخنا').toMap(),
        'education': const PageCustom(titleEn: 'Our education', introAr: 'اجتماعات الكنيسة').toMap(),
      });
    });

    testWidgets('page header lengths match the rules; an error opens its collapsed page', (tester) async {
      await tall(tester);
      FeatureSettings? saved;
      final initial = FeatureSettings.defaults.copyWith(pageHeaders: {'contact': PageCustom(introEn: 'x' * 1501)});
      await tester.pumpWidget(adminTestApp(Scaffold(body: FeaturesEditor(initial: initial, onSave: (f) async => saved = f))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      expect(page('contact', 'introEn').hitTestable(), findsNothing);
      await tester.tap(find.byKey(const ValueKey('features-heroMotion')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      expect(saved, isNull);
      expect(page('contact', 'introEn').hitTestable(), findsOneWidget);
      expect(find.text('Too long'), findsOneWidget);
      await tester.enterText(page('contact', 'introEn'), 'x' * 1500);
      await tester.enterText(page('contact', 'titleAr'), 'ع' * 201);
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      expect(saved, isNull);
      await tester.enterText(page('contact', 'titleAr'), 'ع' * 200);
      await tester.enterText(page('contact', 'subtitleEn'), 's' * 300);
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(saved!.pageHeader('contact').introEn.length, 1500);
    });

    testWidgets('footer switches and notes round-trip', (tester) async {
      await tall(tester);
      FeatureSettings? saved;
      final initial = FeatureSettings.defaults.copyWith(footer: const FooterConfig(showSocials: false, noteEn: 'Old'));
      await tester.pumpWidget(adminTestApp(Scaffold(body: FeaturesEditor(initial: initial, onSave: (f) async => saved = f))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('features-tab-pages')));
      await tester.pumpAndSettle();
      Switch sw(String k) => tester.widget<Switch>(
          find.descendant(of: find.byKey(ValueKey('footer-$k')), matching: find.byType(Switch)));
      expect([sw('showPhones').value, sw('showSocials').value, sw('showQuickLinks').value], [true, false, true]);
      await tester.tap(find.byKey(const ValueKey('footer-showPhones')));
      await tester.tap(find.byKey(const ValueKey('footer-showSocials')));
      await tester.enterText(find.byKey(const ValueKey('footer-noteAr')), 'جميع الخدمات مجانية');
      await tester.enterText(find.byKey(const ValueKey('footer-noteEn')), 'x' * 501);
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      expect(saved, isNull, reason: 'note over 500 chars');
      await tester.enterText(find.byKey(const ValueKey('footer-noteEn')), '  All services are free  ');
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(saved!.footer.toMap(), {
        'showPhones': false,
        'showSocials': true,
        'showQuickLinks': true,
        'noteAr': 'جميع الخدمات مجانية',
        'noteEn': 'All services are free',
      });
    });

    test('the page headers are saved in their own write, only when they changed', () {
      const ask = PageCustom(titleEn: 'Ask us');
      final next = FeatureSettings.defaults.copyWith(pageHeaders: {'ask': ask}, theme: 'navy');
      final stored = {...FeatureSettings.defaults.toMap(), 'pageHeaders': {'ask': ask.toMap()}};
      final writes = featuresSaveWrites(next, stored);
      expect(writes, hasLength(1));
      expect(writes.single.keys, isNot(contains('pageHeaders')));
      expect(writes.single['theme'], 'navy');
      expect(writes.single['footer'], const FooterConfig().toMap());
      // Changed, missing in the stored doc, or no doc yet: a second write.
      final changed = featuresSaveWrites(FeatureSettings.defaults, stored);
      expect(changed.last, {'pageHeaders': <String, dynamic>{}});
      expect(featuresSaveWrites(next, FeatureSettings.defaults.toMap()..remove('pageHeaders')).last, {
        'pageHeaders': {'ask': ask.toMap()}
      });
      expect(featuresSaveWrites(next, null), hasLength(2));
      // Blank stored entries read as "not customised".
      final blank = {...stored, 'pageHeaders': {'ask': ask.toMap(), 'about': PageCustom.empty.toMap()}};
      expect(featuresSaveWrites(next, blank), hasLength(1));
    });

    testWidgets('collect() round-trips every stored page header and the footer unchanged', (tester) async {
      await tall(tester);
      final initial = FeatureSettings.defaults.copyWith(
        pageHeaders: {
          for (final p in CustomizablePages.all)
            p: PageCustom(titleAr: 'ع $p', titleEn: 'T $p', subtitleAr: 'س', subtitleEn: 'S', introAr: 'م', introEn: 'I'),
        },
        footer: const FooterConfig(showPhones: false, showQuickLinks: false, noteAr: 'م', noteEn: 'N'),
      );
      await tester.pumpWidget(adminTestApp(Scaffold(body: FeaturesEditor(initial: initial, onSave: (f) async {}))));
      await tester.pumpAndSettle();
      final state = tester.state<FeaturesEditorState>(find.byType(FeaturesEditor));
      expect(sameValue(state.collect().toMap(), initial.toMap()), isTrue);
      expect(state.dirty, isFalse);
    });
  });

  group('PR #10: selected chip contrast & narrow 200% reflow', () {
    testWidgets('selected theme ChoiceChip and weekday FilterChip use a white label', (tester) async {
      tester.view.physicalSize = const Size(1200, 5000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(adminTestApp(Scaffold(
        body: AppearanceEditor(initial: FeatureSettings.defaults, onSave: (f) async {}),
      )));
      final chip = tester.widget<ChoiceChip>(find.byKey(const ValueKey('theme-goldenHour')));
      expect(chip.selected, isTrue);
      expect(chip.labelStyle?.color, Colors.white);
      expect(contrastRatio(Colors.white, AppColors.burgundy), greaterThanOrEqualTo(4.5));

      final def = CollectionDef('days_test', 'أيام', 'Days', [
        FieldDef('days', 'الأيام', 'Days', FieldType.weekdays),
      ], ['days']);
      await tester.pumpWidget(adminTestApp(DocEditor(
        title: 'Days',
        fields: def.fields,
        def: def,
        data: const {'days': [5]},
        popOnSave: false,
        onSave: (d) async {},
      )));
      await tester.pumpAndSettle();
      final friday = tester.widget<FilterChip>(find.widgetWithText(FilterChip, 'Friday'));
      expect(friday.selected, isTrue);
      expect(friday.labelStyle?.color, Colors.white);
      expect(friday.checkmarkColor, Colors.white);
    });

    testWidgets('FeaturesEditor at 320 px x 200% text: no overflow, move buttons still tappable', (tester) async {
      tester.view.physicalSize = const Size(320, 4000);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      FeatureSettings? saved;
      await tester.pumpWidget(adminTestApp(Scaffold(
        body: FeaturesEditor(initial: FeatureSettings.defaults, onSave: (f) async => saved = f),
      )));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final down = find.byKey(const ValueKey('home-banner-down'));
      await tester.scrollUntilVisible(down, 300, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('home-banner-up')), findsOneWidget);
      await tester.tap(down);
      await tester.pump();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(saved!.homeOrder.indexOf('banner'), 1);
      // PR #12: an open page-header row and the footer card reflow too.
      final pagesTab = find.byKey(const ValueKey('features-tab-pages'));
      await tester.ensureVisible(pagesTab);
      await tester.tap(pagesTab);
      await tester.pumpAndSettle();
      final pageRow = find.byKey(const ValueKey('page-education'));
      await tester.scrollUntilVisible(pageRow, 300, scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(pageRow);
      await tester.pumpAndSettle();
      await tester.tap(pageRow);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('features-page-education-titleAr')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('footer-noteEn')), 300,
          scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('DocEditor image field at 320 px x 200% text: no overflow', (tester) async {
      tester.view.physicalSize = const Size(320, 6000);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final def = collectionById('priests')!;
      await tester.pumpWidget(adminTestApp(DocEditor(
        title: 'Priest',
        fields: def.fields,
        def: def,
        popOnSave: false,
        onSave: (d) async {},
      )));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final media = find.byKey(const ValueKey('group-media'));
      await tester.scrollUntilVisible(media, 300, scrollable: find.byType(Scrollable).first);
      await tester.tap(media);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('imageUploadBtn')), findsOneWidget);
    });
  });

  group('BannerScreen & BannerEditor live visibility parity', () {
    testWidgets('BannerScreen picker excludes scheduled/expired pages and empty custom categories', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 12, 16, 12);
      final repo = TestAdminBackend(
        initialDocs: const {
          'settings/features': {'bannerEnabled': true, 'bannerAr': 'إعلان'},
        },
        initialCollections: {
          'pages': [
            AdminDoc('p-live', {
              'slug': 'live-page',
              'titleAr': 'صفحة نشطة',
              'titleEn': 'Live Page',
              'visible': true,
              'startsAt': now.subtract(const Duration(hours: 1)),
              'endsAt': now.add(const Duration(hours: 1)),
            }),
            AdminDoc('p-future', {
              'slug': 'future-page',
              'titleAr': 'صفحة مجدولة',
              'titleEn': 'Future Page',
              'visible': true,
              'startsAt': now.add(const Duration(hours: 2)),
            }),
            AdminDoc('p-expired', {
              'slug': 'expired-page',
              'titleAr': 'صفحة منتهية',
              'titleEn': 'Expired Page',
              'visible': true,
              'endsAt': now.subtract(const Duration(minutes: 1)),
            }),
            const AdminDoc('p-hidden', {
              'slug': 'hidden-page',
              'titleAr': 'صفحة مخفية',
              'titleEn': 'Hidden Page',
              'visible': false,
            }),
            const AdminDoc('p-sec-live', {
              'slug': 'sec-live-page',
              'titleAr': 'صفحة قسم',
              'titleEn': 'Section Page',
              'placement': PagePlacements.section,
              'categoryId': 'c-with-page',
              'visible': true,
            }),
          ],
          'categories': const [
            AdminDoc('c-empty', {'slug': 'empty-cat', 'nameAr': 'قسم فارغ', 'nameEn': 'Empty Cat', 'visible': true}),
            AdminDoc('c-exp-only', {
              'slug': 'expired-only-cat',
              'nameAr': 'قسم بعنصر منتهي',
              'nameEn': 'Expired Entry Cat',
              'visible': true,
            }),
            AdminDoc('c-with-entry', {
              'slug': 'cat-with-entry',
              'nameAr': 'قسم بعنصر نشط',
              'nameEn': 'Cat With Entry',
              'visible': true,
            }),
            AdminDoc('c-with-page', {
              'slug': 'cat-with-page',
              'nameAr': 'قسم بصفحة نشطة',
              'nameEn': 'Cat With Page',
              'visible': true,
            }),
          ],
          'entries': [
            AdminDoc('e-live', {
              'titleAr': 'عنصر نشط',
              'categoryId': 'c-with-entry',
              'visible': true,
              'startsAt': now.subtract(const Duration(hours: 1)),
              'endsAt': now.add(const Duration(hours: 1)),
            }),
            AdminDoc('e-expired', {
              'titleAr': 'عنصر منتهي',
              'categoryId': 'c-exp-only',
              'visible': true,
              'endsAt': now.subtract(const Duration(hours: 1)),
            }),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: BannerScreen(repo: repo, now: () => now)),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('linkPick-bannerLink')));
      await tester.pumpAndSettle();

      expect({
        'livePage': find.byKey(const ValueKey('linkTarget-/page/live-page')).evaluate().isNotEmpty,
        'futurePage': find.byKey(const ValueKey('linkTarget-/page/future-page')).evaluate().isNotEmpty,
        'expiredPage': find.byKey(const ValueKey('linkTarget-/page/expired-page')).evaluate().isNotEmpty,
        'hiddenPage': find.byKey(const ValueKey('linkTarget-/page/hidden-page')).evaluate().isNotEmpty,
        'emptyCat': find.byKey(const ValueKey('linkTarget-/section/empty-cat')).evaluate().isNotEmpty,
        'expiredOnlyCat': find.byKey(const ValueKey('linkTarget-/section/expired-only-cat')).evaluate().isNotEmpty,
        'catWithEntry': find.byKey(const ValueKey('linkTarget-/section/cat-with-entry')).evaluate().isNotEmpty,
        'catWithPage': find.byKey(const ValueKey('linkTarget-/section/cat-with-page')).evaluate().isNotEmpty,
      }, {
        'livePage': true,
        'futurePage': false,
        'expiredPage': false,
        'hiddenPage': false,
        'emptyCat': false,
        'expiredOnlyCat': false,
        'catWithEntry': true,
        'catWithPage': true,
      });
    });

    testWidgets('BannerScreen warns on hidden/expired page or empty section link while keeping saved link editable',
        (tester) async {
      registerAdminStrings();
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 12, 16, 12);
      final repo = TestAdminBackend(
        initialDocs: const {
          'settings/features': {
            'bannerEnabled': true,
            'bannerAr': 'إعلان هام',
            'bannerLink': '/page/expired-page',
          },
        },
        initialCollections: {
          'pages': [
            AdminDoc('p-live', {'slug': 'live-page', 'titleAr': 'صفحة نشطة', 'visible': true}),
            AdminDoc('p-expired', {
              'slug': 'expired-page',
              'titleAr': 'صفحة منتهية',
              'visible': true,
              'endsAt': now.subtract(const Duration(hours: 1)),
            }),
            const AdminDoc('p-hidden', {'slug': 'hidden-page', 'titleAr': 'صفحة مخفية', 'visible': false}),
          ],
          'categories': const [
            AdminDoc('c-empty', {'slug': 'empty-sec', 'nameAr': 'قسم فارغ', 'visible': true}),
            AdminDoc('c-live', {'slug': 'live-sec', 'nameAr': 'قسم نشط', 'visible': true}),
          ],
          'entries': const [
            AdminDoc('e-live', {'titleAr': 'عنصر', 'categoryId': 'c-live', 'visible': true}),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: BannerScreen(repo: repo, now: () => now)),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      // Saved expired page link remains intact in the field and triggers inline warning.
      final linkField = find.byKey(const ValueKey('features-bannerLink'));
      expect(tester.widget<TextFormField>(linkField).controller?.text, '/page/expired-page');
      expect(find.byKey(const ValueKey('banner-link-unavailable-target')), findsOneWidget);
      expect(find.text(adminStrings['bannerLinkUnavailablePage']![1]), findsOneWidget);

      // Hidden page link also triggers the page unavailable warning.
      await tester.enterText(linkField, '/page/hidden-page');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('banner-link-unavailable-target')), findsOneWidget);
      expect(find.text(adminStrings['bannerLinkUnavailablePage']![1]), findsOneWidget);

      // Empty custom section triggers the section unavailable warning.
      await tester.enterText(linkField, '/section/empty-sec');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('banner-link-unavailable-target')), findsOneWidget);
      expect(find.text(adminStrings['bannerLinkUnavailableSection']![1]), findsOneWidget);

      // Live custom page and non-empty custom section clear the warning.
      await tester.enterText(linkField, '/page/live-page');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('banner-link-unavailable-target')), findsNothing);

      await tester.enterText(linkField, '/section/live-sec');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('banner-link-unavailable-target')), findsNothing);
    });

    testWidgets('BannerScreen avoids false-positive section warning when reading entries fails', (tester) async {
      registerAdminStrings();
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 12, 16, 12);
      final repo = _FailGetActiveOnceBackend(
        failCollections: const {'entries'},
        initialDocs: const {
          'settings/features': {
            'bannerEnabled': true,
            'bannerAr': 'إعلان هام',
            'bannerLink': '/section/live-sec',
          },
        },
        initialCollections: {
          'pages': [
            AdminDoc('p-expired', {
              'slug': 'expired-page',
              'titleAr': 'صفحة منتهية',
              'visible': true,
              'endsAt': now.subtract(const Duration(hours: 1)),
            }),
          ],
          'categories': const [
            AdminDoc('c-live', {'slug': 'live-sec', 'nameAr': 'قسم نشط', 'visible': true}),
          ],
          'entries': const [
            AdminDoc('e-live', {'titleAr': 'عنصر', 'categoryId': 'c-live', 'visible': true}),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: BannerScreen(repo: repo, now: () => now)),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      // Entries read failed -> category availability is unknown, so no false-positive warning.
      expect(find.byKey(const ValueKey('banner-link-unavailable-target')), findsNothing);

      // Pages read still succeeded -> expired page link still warns.
      final linkField = find.byKey(const ValueKey('features-bannerLink'));
      await tester.enterText(linkField, '/page/expired-page');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('banner-link-unavailable-target')), findsOneWidget);
      expect(find.text(adminStrings['bannerLinkUnavailablePage']![1]), findsOneWidget);
    });

    testWidgets(
      'BannerEditor normalizes bare host/BiDi bannerLink, rejects >500 normalized URL, warns on hidden/empty WA targets, and uses l10n learnMore',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 3000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        FeatureSettings? saved;
        await tester.pumpWidget(adminTestApp(
          locale: const Locale('ar'),
          Scaffold(
            body: BannerEditor(
              initial: FeatureSettings.defaults.copyWith(
                bannerEnabled: true,
                bannerAr: 'إعلان',
                bannerEn: 'Announcement',
                bannerLink: '/news',
              ),
              pageSlugs: const {'live-page'},
              categorySlugs: const {'live-sec'},
              onSave: (f) async => saved = f,
            ),
          ),
        ));
        await tester.pumpAndSettle();

        // Arabic/English preview "Learn more" comes from localized strings even under opposite app locale.
        expect(
          find.descendant(of: find.byKey(const ValueKey('banner-mobile-preview')), matching: find.text('اعرف المزيد')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('banner-preview-lang-en')));
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: find.byKey(const ValueKey('banner-mobile-preview')), matching: find.text('Learn more')),
          findsOneWidget,
        );

        // Overlong bare-host URL (497 raw -> 505 normalized > 500) must fail validation and block Save.
        final linkField = find.byKey(const ValueKey('features-bannerLink'));
        final overlongBare = 'example.com/${'a' * 485}';
        expect(overlongBare.length, 497);
        await tester.enterText(linkField, overlongBare);
        await tester.pump();
        await tester.tap(find.byKey(const Key('features-save')));
        await tester.pumpAndSettle();
        expect(saved, isNull);

        // BiDi-wrapped hidden custom page triggers both inline unavailable warning and WhatsApp pre-share warning.
        await tester.enterText(linkField, '\u200E/page/hidden-page\u200F');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('banner-link-unavailable-target')), findsOneWidget);
        await tester.tap(find.byKey(const Key('banner-copy-whatsapp')));
        await tester.pumpAndSettle();
        expect(find.text(adminStrings['bannerWaWarnDisabledRoute']![0]), findsOneWidget);
        await tester.tap(find.byKey(const Key('wa-sheet-close-btn')));
        await tester.pumpAndSettle();

        // Bare host with BiDi marks normalizes cleanly on save.
        await tester.enterText(linkField, '\u200Eexample.com/events\u200F');
        await tester.pump();
        await tester.tap(find.byKey(const Key('features-save')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();
        expect(saved?.bannerLink, 'https://example.com/events');
      },
    );

    testWidgets(
      'BannerEditor mobile preview gates learnMore on resolved link validity and URL validity',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 2000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(adminTestApp(
          locale: const Locale('en'),
          Scaffold(
            body: BannerEditor(
              initial: FeatureSettings.defaults.copyWith(
                bannerEnabled: true,
                bannerAr: 'إعلان',
                bannerEn: 'Announcement',
                sections: const {Sections.schedule: false},
              ),
              pageSlugs: const {'live-page'},
              categorySlugs: const {'live-sec'},
              onSave: (_) async {},
            ),
          ),
        ));
        await tester.pumpAndSettle();

        final linkField = find.byKey(const ValueKey('features-bannerLink'));
        final previewLearnMore = find.descendant(
          of: find.byKey(const ValueKey('banner-mobile-preview')),
          matching: find.text('Learn more'),
        );
        final results = <String, bool>{};
        for (final entry in const {
          'disabledBuiltIn': '/mass-schedule',
          'unavailablePage': '/page/missing-page',
          'unavailableSection': '/section/missing-sec',
          'malformedUrl': 'javascript:alert(1)',
          'validInternal': '/news',
          'validExternal': 'https://example.com/events',
        }.entries) {
          await tester.enterText(linkField, entry.value);
          await tester.pump();
          results[entry.key] = previewLearnMore.evaluate().isNotEmpty;
        }
        expect(results, const {
          'disabledBuiltIn': false,
          'unavailablePage': false,
          'unavailableSection': false,
          'malformedUrl': false,
          'validInternal': true,
          'validExternal': true,
        });
      },
    );

    testWidgets(
      'BannerEditor link picker omits disabled built-in, custom-page, and custom-section routes',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(adminTestApp(
          locale: const Locale('en'),
          Scaffold(
            body: BannerEditor(
              initial: FeatureSettings.defaults.copyWith(
                bannerEnabled: true,
                bannerAr: 'إعلان',
                sections: const {
                  Sections.schedule: false,
                  Sections.customPages: false,
                  Sections.customSections: false,
                },
              ),
              targets: linkTargets(
                pages: const [(slug: 'live-page', titleAr: 'صفحة', titleEn: 'Page')],
                categories: const [(slug: 'live-sec', titleAr: 'قسم', titleEn: 'Section')],
              ),
              onSave: (_) async {},
            ),
          ),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('linkPick-bannerLink')));
        await tester.pumpAndSettle();
        expect({
          'home': find.byKey(const ValueKey('linkTarget-/')).evaluate().isNotEmpty,
          'about': find.byKey(const ValueKey('linkTarget-/about')).evaluate().isNotEmpty,
          'disabledSchedule': find.byKey(const ValueKey('linkTarget-/mass-schedule')).evaluate().isNotEmpty,
          'disabledPage': find.byKey(const ValueKey('linkTarget-/page/live-page')).evaluate().isNotEmpty,
          'disabledSection': find.byKey(const ValueKey('linkTarget-/section/live-sec')).evaluate().isNotEmpty,
        }, const {
          'home': true,
          'about': true,
          'disabledSchedule': false,
          'disabledPage': false,
          'disabledSection': false,
        });
      },
    );

    testWidgets(
      'BannerScreen excludes section-page-only categories when Sections.customPages is off',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2026, 12, 16, 12);
        final repo = TestAdminBackend(
          initialDocs: const {
            'settings/features': {
              'bannerEnabled': true,
              'bannerAr': 'إعلان هام',
              'bannerEn': 'Important',
              'bannerLink': '/section/page-only-cat',
              'sections': {'customPages': false},
            },
          },
          initialCollections: const {
            'pages': [
              AdminDoc('p-sec', {
                'slug': 'sec-page',
                'titleAr': 'صفحة قسم',
                'visible': true,
                'placement': 'section',
                'categoryId': 'c-page-only',
              }),
            ],
            'categories': [
              AdminDoc('c-page-only', {'slug': 'page-only-cat', 'nameAr': 'قسم بصفحة فقط', 'visible': true}),
              AdminDoc('c-with-entry', {'slug': 'entry-cat', 'nameAr': 'قسم بعنصر', 'visible': true}),
            ],
            'entries': [
              AdminDoc('e-live', {'titleAr': 'عنصر نشط', 'categoryId': 'c-with-entry', 'visible': true}),
            ],
          },
        );

        await tester.pumpWidget(adminTestApp(
          Scaffold(body: BannerScreen(repo: repo, now: () => now)),
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();

        final unavailableForPageOnly =
            find.byKey(const ValueKey('banner-link-unavailable-target')).evaluate().isNotEmpty;
        final previewLearnMoreForPageOnly = find
            .descendant(of: find.byKey(const ValueKey('banner-mobile-preview')), matching: find.text('Learn more'))
            .evaluate()
            .isNotEmpty;

        await tester.tap(find.byKey(const ValueKey('linkPick-bannerLink')));
        await tester.pumpAndSettle();
        final pageOnlyInPicker = find.byKey(const ValueKey('linkTarget-/section/page-only-cat')).evaluate().isNotEmpty;
        final entryCatInPicker = find.byKey(const ValueKey('linkTarget-/section/entry-cat')).evaluate().isNotEmpty;
        await tester.tap(find.byKey(const ValueKey('linkTarget-/section/entry-cat')));
        await tester.pumpAndSettle();

        expect({
          'unavailableForPageOnly': unavailableForPageOnly,
          'previewLearnMoreForPageOnly': previewLearnMoreForPageOnly,
          'pageOnlyInPicker': pageOnlyInPicker,
          'entryCatInPicker': entryCatInPicker,
          'unavailableForEntryCat': find.byKey(const ValueKey('banner-link-unavailable-target')).evaluate().isNotEmpty,
          'previewLearnMoreForEntryCat': find
              .descendant(of: find.byKey(const ValueKey('banner-mobile-preview')), matching: find.text('Learn more'))
              .evaluate()
              .isNotEmpty,
        }, const {
          'unavailableForPageOnly': true,
          'previewLearnMoreForPageOnly': false,
          'pageOnlyInPicker': false,
          'entryCatInPicker': true,
          'unavailableForEntryCat': false,
          'previewLearnMoreForEntryCat': true,
        });
      },
    );

    testWidgets(
      'FeaturesEditor normalizes bare host/BiDi heroImageUrl, preserves media/ path, and rejects >500 normalized URL',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 9000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        String? savedHero;
        await tester.pumpWidget(adminTestApp(
          FeaturesEditor(
            initial: FeatureSettings.defaults,
            initialHeroImageUrl: '',
            onSave: (_) async {},
            onSaveHeroImage: (url) async => savedHero = url,
          ),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
        await tester.pumpAndSettle();

        final heroField = find.byKey(const ValueKey('features-heroImageUrl'));
        final overlongBare = 'example.com/${'a' * 485}';
        expect(overlongBare.length, 497);
        await tester.ensureVisible(heroField);
        await tester.enterText(heroField, overlongBare);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('features-save')));
        await tester.pumpAndSettle();
        expect(savedHero, isNull);

        await tester.ensureVisible(heroField);
        await tester.enterText(heroField, '\u200Eexample.com/hero.jpg\u200F');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('features-save')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();
        expect(savedHero, 'https://example.com/hero.jpg');

        await tester.ensureVisible(heroField);
        await tester.enterText(heroField, '\u200Emedia/hero-1\u200F');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('features-save')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();
        expect(savedHero, '/media/hero-1');
      },
    );
  });

  group('Daily Verse guard & suppressed toggle notices', () {
    void tall(WidgetTester tester) {
      tester.view.physicalSize = const Size(1200, 9000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    Switch switchIn(WidgetTester tester, String keyId) => tester.widget<Switch>(
          find.descendant(of: find.byKey(ValueKey(keyId)), matching: find.byType(Switch)),
        );

    testWidgets('disabled Daily Verse with empty fixed text allows saving other tabs and re-enabling restores validation',
        (tester) async {
      tall(tester);
      final saves = <FeatureSettings>[];
      await tester.pumpWidget(adminTestApp(Scaffold(
        body: FeaturesEditor(initial: FeatureSettings.defaults, onSave: (f) async => saves.add(f)),
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('dailyVerse-mode-fixed')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      expect(saves, isEmpty);

      await tester.tap(find.byKey(const ValueKey('features-dailyVerse-enabled')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dailyVerse-mode-fixed')), findsNothing);
      expect(find.byKey(const ValueKey('features-verseTextAr')), findsNothing);
      expect(find.byKey(const ValueKey('features-dailyVerse-disabledHint')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('features-tab-pages')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('footer-noteAr')), 'خدمة مجانية');
      await tester.pump();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(saves, hasLength(1));
      expect(saves.single.enabled(Sections.dailyVerse), isFalse);
      expect(saves.single.footer.noteAr, 'خدمة مجانية');
      expect(find.byKey(const ValueKey('footer-noteAr')).hitTestable(), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      ScaffoldMessenger.of(tester.element(find.byType(FeaturesEditor))).clearSnackBars();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('features-dailyVerse-enabled')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dailyVerse-mode-fixed')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('features-verseTextAr')), findsOneWidget);
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      expect(saves, hasLength(1));
      expect(find.text('Required'), findsOneWidget);
    });

    testWidgets('disabled Daily Verse preserves saved fixed verse even after an over-long hidden draft', (tester) async {
      tall(tester);
      FeatureSettings? saved;
      const savedVerse = DailyVerseConfig(mode: DailyVerseConfig.fixed, textAr: 'الرب نوري', refAr: 'مزمور 27: 1');
      final initial = FeatureSettings.defaults.copyWith(dailyVerse: savedVerse);
      await tester.pumpWidget(adminTestApp(Scaffold(
        body: FeaturesEditor(initial: initial, onSave: (f) async => saved = f),
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('features-verseTextAr')), 'أ' * 600);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('features-dailyVerse-enabled')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!.enabled(Sections.dailyVerse), isFalse);
      expect(saved!.dailyVerse, savedVerse);
    });

    testWidgets('footer switches show parent-section notices when contactInfo or socials are off and stay interactive',
        (tester) async {
      tall(tester);
      await tester.pumpWidget(adminTestApp(Scaffold(
        body: FeaturesEditor(initial: FeatureSettings.defaults, onSave: (_) async {}),
      )));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('section-contactInfo')));
      await tester.tap(find.byKey(const ValueKey('section-socials')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('features-tab-pages')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('footer-showPhones-sectionOff')), findsOneWidget);
      expect(find.byKey(const ValueKey('footer-showSocials-sectionOff')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('footer-showPhones')));
      await tester.tap(find.byKey(const ValueKey('footer-showSocials')));
      await tester.pumpAndSettle();
      expect([switchIn(tester, 'footer-showPhones').value, switchIn(tester, 'footer-showSocials').value], [false, false]);

      await tester.tap(find.byKey(const ValueKey('features-tab-sections')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('section-contactInfo')));
      await tester.tap(find.byKey(const ValueKey('section-socials')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('features-tab-pages')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('footer-showPhones-sectionOff')), findsNothing);
      expect(find.byKey(const ValueKey('footer-showSocials-sectionOff')), findsNothing);
    });

    testWidgets('heroShowAddress shows live override notice when heroSubtitleAr is non-empty and clears immediately',
        (tester) async {
      tall(tester);
      await tester.pumpWidget(adminTestApp(Scaffold(
        body: FeaturesEditor(initial: FeatureSettings.defaults, onSave: (_) async {}),
      )));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('features-heroShowAddress-overridden')), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('features-heroSubtitleAr')), 'أهلاً بكم في كنيستنا');
      await tester.pump();
      expect(find.byKey(const ValueKey('features-heroShowAddress-overridden')), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('features-heroSubtitleAr')), '');
      await tester.pump();
      expect(find.byKey(const ValueKey('features-heroShowAddress-overridden')), findsNothing);
    });

    testWidgets('narrow 390px RTL at 200% text scale renders all new notices without overflow', (tester) async {
      tester.view.physicalSize = const Size(390, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final initial = FeatureSettings.defaults.copyWith(
        sections: {
          ...FeatureSettings.defaults.sections,
          Sections.dailyVerse: false,
          Sections.contactInfo: false,
          Sections.socials: false,
        },
        heroSubtitleAr: 'ترحيب خاص بالموسم',
      );
      await tester.pumpWidget(adminTestApp(
        MediaQuery(
          data: const MediaQueryData(size: Size(390, 2400), textScaler: TextScaler.linear(2.0)),
          child: Scaffold(body: FeaturesEditor(initial: initial, onSave: (_) async {})),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final heroTab = find.byKey(const ValueKey('features-tab-hero'));
      await tester.ensureVisible(heroTab);
      await tester.tap(heroTab);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('features-heroShowAddress-overridden')), findsOneWidget);
      expect(find.byKey(const ValueKey('features-dailyVerse-disabledHint')), findsOneWidget);

      final pagesTab = find.byKey(const ValueKey('features-tab-pages'));
      await tester.ensureVisible(pagesTab);
      await tester.tap(pagesTab);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('footer-showPhones-sectionOff')), findsOneWidget);
      expect(find.byKey(const ValueKey('footer-showSocials-sectionOff')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'BannerScreen and BannerEditor respect active staged seasonPreset and parent-blocked custom pages',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final nowUtc = DateTime.utc(2027, 4, 15, 12);
        final presetMap = SeasonPreset(
          seasonId: 'hw',
          seasonKey: 'holy_week',
          appliedAt: DateTime.utc(2027, 4, 10),
          startsAt: DateTime.utc(2027, 4, 14),
          endsAt: DateTime.utc(2027, 4, 20),
          options: const [PresetOption.hideMeetings],
          isStaged: true,
        ).toMap();
        final repo = TestAdminBackend(
          initialDocs: {
            'settings/features': {
              'bannerEnabled': true,
              'bannerAr': 'إعلان',
              'bannerEn': 'Announcement',
              'bannerLink': '/news',
              'sections': {
                Sections.meetings: true,
                Sections.customPages: true,
                Sections.customSections: true,
              },
              'seasonPreset': presetMap,
            },
          },
          initialCollections: {
            'pages': [
              const AdminDoc('p-meet', {
                'slug': 'meetings-guide',
                'titleAr': 'دليل الاجتماعات',
                'titleEn': 'Meetings Guide',
                'placement': PagePlacements.section,
                'categoryId': BuiltInSections.meetings,
                'visible': true,
                'order': 0,
              }),
              const AdminDoc('p-open', {
                'slug': 'open-guide',
                'titleAr': 'دليل مفتوح',
                'titleEn': 'Open Guide',
                'placement': PagePlacements.link,
                'visible': true,
                'order': 1,
              }),
            ],
            'categories': const [],
            'entries': const [],
          },
        );

        await tester.pumpWidget(adminTestApp(
          locale: const Locale('en'),
          Scaffold(body: BannerScreen(repo: repo, now: () => nowUtc)),
        ));
        await tester.pumpAndSettle();

        // Picker includes standalone open page but omits parent-blocked page and preset-disabled route.
        await tester.tap(find.byKey(const ValueKey('linkPick-bannerLink')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('linkTarget-/page/open-guide')), findsOneWidget);
        expect(find.byKey(const ValueKey('linkTarget-/page/meetings-guide')), findsNothing);
        expect(find.byKey(const ValueKey('linkTarget-/church-education')), findsNothing);
        Navigator.of(tester.element(find.byKey(const ValueKey('linkTarget-/page/open-guide')))).pop();
        await tester.pumpAndSettle();

        // Manually typing parent-blocked page triggers unavailable warning, hides preview CTA, and blocks Save.
        final linkField = find.byKey(const ValueKey('features-bannerLink'));
        final previewLearnMore = find.descendant(
          of: find.byKey(const ValueKey('banner-mobile-preview')),
          matching: find.text('Learn more'),
        );
        await tester.enterText(linkField, '/page/meetings-guide');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('banner-link-unavailable-target')), findsOneWidget);
        expect(previewLearnMore, findsNothing);

        // Typing preset-disabled built-in route (/church-education) shows disabled-route warning,
        // hides preview CTA, and surfaces bannerWaWarnDisabledRoute on WhatsApp share sheet.
        await tester.enterText(linkField, '/church-education');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('banner-link-disabled-route')), findsOneWidget);
        expect(previewLearnMore, findsNothing);
        await tester.tap(find.byKey(const Key('banner-copy-whatsapp')));
        await tester.pumpAndSettle();
        expect(find.text(adminStrings['bannerWaWarnDisabledRoute']![1]), findsOneWidget);
        await tester.tap(find.byKey(const Key('wa-sheet-close-btn')));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'BannerScreen refreshes target snapshot at hideMeetings preset boundary during ordinary typing',
      (tester) async {
        registerAdminStrings();
        tester.view.physicalSize = const Size(1200, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        var nowUtc = DateTime.utc(2027, 4, 15, 12, 0, 0);
        final presetMap = SeasonPreset(
          seasonId: 'hw',
          seasonKey: 'holy_week',
          appliedAt: DateTime.utc(2027, 4, 10),
          startsAt: DateTime.utc(2027, 4, 14),
          endsAt: DateTime.utc(2027, 4, 15, 12, 0, 1),
          options: const [PresetOption.hideMeetings],
          isStaged: true,
        ).toMap();
        final repo = TestAdminBackend(
          initialDocs: {
            'settings/features': {
              'bannerEnabled': true,
              'bannerAr': 'إعلان',
              'bannerEn': 'Announcement',
              'bannerLink': '/news',
              'sections': {
                Sections.meetings: true,
                Sections.customPages: true,
                Sections.customSections: true,
              },
              'seasonPreset': presetMap,
            },
          },
          initialCollections: {
            'pages': const [
              AdminDoc('p-meet', {
                'slug': 'meetings-guide',
                'titleAr': 'دليل الاجتماعات',
                'titleEn': 'Meetings Guide',
                'placement': PagePlacements.section,
                'categoryId': BuiltInSections.meetings,
                'visible': true,
                'order': 0,
              }),
            ],
            'categories': const [],
            'entries': const [],
          },
        );

        await tester.pumpWidget(adminTestApp(
          locale: const Locale('en'),
          Scaffold(body: BannerScreen(repo: repo, now: () => nowUtc)),
        ));
        await tester.pumpAndSettle();

        // Advance past hideMeetings expiry and immediately type without a shell refresh.
        nowUtc = DateTime.utc(2027, 4, 15, 12, 0, 2);
        await tester.enterText(find.byKey(const ValueKey('features-bannerLink')), '/page/meetings-guide');
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('banner-link-unavailable-target')), findsNothing);
        expect(find.byKey(const ValueKey('banner-link-disabled-route')), findsNothing);
        final previewLearnMore = find.descendant(
          of: find.byKey(const ValueKey('banner-mobile-preview')),
          matching: find.text('Learn more'),
        );
        expect(previewLearnMore, findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('linkPick-bannerLink')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('linkTarget-/page/meetings-guide')), findsOneWidget);
        expect(find.byKey(const ValueKey('linkTarget-/church-education')), findsOneWidget);
        Navigator.of(tester.element(find.byKey(const ValueKey('linkTarget-/page/meetings-guide')))).pop();
        await tester.pumpAndSettle();
      },
    );
  });
}

class _FailGetActiveOnceBackend extends TestAdminBackend {
  _FailGetActiveOnceBackend({
    super.initialDocs,
    super.initialCollections,
    required this.failCollections,
  });

  final Set<String> failCollections;

  @override
  Future<List<AdminDoc>> getActiveOnce(String collection) async {
    if (failCollections.contains(collection)) {
      throw StateError('$collection read failed');
    }
    return super.getActiveOnce(collection);
  }
}
