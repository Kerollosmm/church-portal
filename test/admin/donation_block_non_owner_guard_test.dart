import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/state_switch.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

CollectionDef get _pagesDef => collectionById('pages')!;
CollectionDef get _categoriesDef => collectionById('categories')!;

Map<String, dynamic> _multiBlockDonationPageData({
  String slug = 'building-support',
  String titleAr = 'دعم المبنى الجديد',
  String placement = PagePlacements.link,
  String categoryId = '',
}) =>
    {
      'slug': slug,
      'titleAr': titleAr,
      'titleEn': 'New building support',
      'visible': true,
      'placement': placement,
      'categoryId': categoryId,
      'order': 1,
      'blocks': [
        const PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة تعريفية عن المشروع').encode(),
        const PageBlock(
          type: BlockTypes.donation,
          textAr: 'تبرعات مبنى الخدمات',
          account: '1234567890',
          instapay: 'church@instapay',
        ).encode(),
      ],
    };

Map<String, dynamic> _normalPageData({
  String slug = 'parish-guide',
  String titleAr = 'دليل الكنيسة',
  String placement = PagePlacements.link,
  String categoryId = '',
}) =>
    {
      'slug': slug,
      'titleAr': titleAr,
      'visible': true,
      'placement': placement,
      'categoryId': categoryId,
      'order': 2,
      'blocks': [
        const PageBlock(type: BlockTypes.paragraph, textAr: 'معلومات عامة').encode(),
      ],
    };

Future<void> _pumpPageEditor(
  WidgetTester tester, {
  required bool isOwner,
  required Locale locale,
  Size size = const Size(390, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      child: adminTestApp(
        DocEditor(
          title: 'Edit Page',
          fields: _pagesDef.fields,
          def: _pagesDef,
          docId: 'p-don',
          data: _multiBlockDonationPageData(),
          isOwner: isOwner,
          englishEnabled: true,
          onSave: (_) async {},
        ),
        locale: locale,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(registerAdminStrings);

  group('Non-owner DocEditor guards on donation-block pages', () {
    testWidgets('locks blocks, slug, and visible for non-owners in Arabic (RTL) and English (LTR) without overflow',
        (tester) async {
      for (final locale in const [Locale('ar'), Locale('en')]) {
        await _pumpPageEditor(tester, isOwner: false, locale: locale);
        final langIdx = locale.languageCode == 'ar' ? 0 : 1;

        // Expand advanced section to inspect slug field.
        await tester.ensureVisible(find.byKey(const ValueKey('group-advanced')));
        await tester.tap(find.byKey(const ValueKey('group-advanced')));
        await tester.pumpAndSettle();

        final visibleSwitch = tester.widget<AdminStateSwitch>(find.byKey(const ValueKey('field-visible')));
        final slugField = tester.widget<TextFormField>(find.byKey(const ValueKey('field-slug')));
        final addBlockBtn = tester.widget<OutlinedButton>(
          find.ancestor(of: find.byIcon(Icons.add), matching: find.byType(OutlinedButton)).first,
        );
        final previewBtn = find.byKey(const Key('editor-preview-top'));

        expect(
          (
            exception: tester.takeException(),
            hasBanner: find.byKey(const Key('donation-block-owner-lock-banner')).evaluate().length,
            hasBannerText: find.text(adminStrings['donationPageOwnerLockBanner']![langIdx]).evaluate().length,
            deleteIcons: find.byIcon(Icons.delete_outline).evaluate().length,
            visibleLocked: visibleSwitch.onChanged == null,
            slugDisabled: slugField.enabled == false,
            addDisabled: addBlockBtn.onPressed == null,
            hasPreview: previewBtn.evaluate().length,
          ),
          (
            exception: null,
            hasBanner: 1,
            hasBannerText: 1,
            deleteIcons: 0,
            visibleLocked: true,
            slugDisabled: true,
            addDisabled: true,
            hasPreview: 1,
          ),
          reason: 'locale=${locale.languageCode}',
        );

        // Collapse donation block & expand paragraph block: collapsed donation block still has no delete icon.
        final expandBtn = find.byIcon(Icons.expand_more).first;
        await tester.ensureVisible(expandBtn);
        await tester.tap(expandBtn);
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.delete_outline), findsNothing);
      }
    });

    testWidgets('owner retains full editing, block deletion, slug, and visible controls on donation-block pages',
        (tester) async {
      await _pumpPageEditor(tester, isOwner: true, locale: const Locale('en'), size: const Size(1280, 900));

      await tester.ensureVisible(find.byKey(const ValueKey('group-advanced')));
      await tester.tap(find.byKey(const ValueKey('group-advanced')));
      await tester.pumpAndSettle();

      final visibleSwitch = tester.widget<AdminStateSwitch>(find.byKey(const ValueKey('field-visible')));
      final slugField = tester.widget<TextFormField>(find.byKey(const ValueKey('field-slug')));
      final addBlockBtn = tester.widget<OutlinedButton>(
        find.ancestor(of: find.byIcon(Icons.add), matching: find.byType(OutlinedButton)).first,
      );

      expect(
        (
          hasBanner: find.byKey(const Key('donation-block-owner-lock-banner')).evaluate().length,
          deleteIcons: find.byIcon(Icons.delete_outline).evaluate().length,
          visibleEnabled: visibleSwitch.onChanged != null,
          slugEnabled: slugField.enabled == true,
          addEnabled: addBlockBtn.onPressed != null,
        ),
        (
          hasBanner: 0,
          deleteIcons: 2, // 1 collapsed paragraph delete + 1 expanded donation remove
          visibleEnabled: true,
          slugEnabled: true,
          addEnabled: true,
        ),
      );
    });
  });

  group('Non-owner CollectionListScreen guards on donation-block pages', () {
    testWidgets('disables Hide/Show and Delete with owner-only tooltip on donation pages in pages list for non-owners only',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(
        initialCollections: {
          'pages': [
            AdminDoc('p-don', _multiBlockDonationPageData()),
            AdminDoc('p-normal', _normalPageData()),
          ],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: adminTestApp(
            CollectionListScreen(repo: repo, def: _pagesDef, isOwner: false),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final donVis = tester.widget<IconButton>(find.byKey(const ValueKey('visibility-p-don')));
      final donDel = tester.widget<TextButton>(find.byKey(const ValueKey('delete-p-don')));
      final donDelTooltip = tester.widget<Tooltip>(
        find.ancestor(of: find.byKey(const ValueKey('delete-p-don')), matching: find.byType(Tooltip)).first,
      );
      final normVis = tester.widget<IconButton>(find.byKey(const ValueKey('visibility-p-normal')));
      final normDel = tester.widget<TextButton>(find.byKey(const ValueKey('delete-p-normal')));

      expect(
        (
          donVisDisabled: donVis.onPressed == null,
          donVisTooltip: donVis.tooltip,
          donDelDisabled: donDel.onPressed == null,
          donDelTooltip: donDelTooltip.message,
          normVisEnabled: normVis.onPressed != null,
          normDelEnabled: normDel.onPressed != null,
        ),
        (
          donVisDisabled: true,
          donVisTooltip: adminStrings['donationPageOwnerOnlyTooltip']![1],
          donDelDisabled: true,
          donDelTooltip: adminStrings['donationPageOwnerOnlyTooltip']![1],
          normVisEnabled: true,
          normDelEnabled: true,
        ),
      );

      // Owner keeps Hide/Show and Delete enabled on donation pages.
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: adminTestApp(
            CollectionListScreen(repo: repo, def: _pagesDef, isOwner: true),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        (
          ownerVisEnabled: tester.widget<IconButton>(find.byKey(const ValueKey('visibility-p-don'))).onPressed != null,
          ownerDelEnabled: tester.widget<TextButton>(find.byKey(const ValueKey('delete-p-don'))).onPressed != null,
        ),
        (ownerVisEnabled: true, ownerDelEnabled: true),
      );
    });

    testWidgets('disables Hide/Show and Delete for non-owners on section pages with donation blocks', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(
        initialCollections: {
          'categories': [
            AdminDoc('c1', const {'slug': 'services', 'nameAr': 'الخدمات', 'nameEn': 'Services', 'visible': true}),
          ],
          'entries': const [],
          'pages': [
            AdminDoc(
              'p-sec-don',
              _multiBlockDonationPageData(
                slug: 'sec-donate',
                placement: PagePlacements.section,
                categoryId: 'c1',
              ),
            ),
            AdminDoc(
              'p-sec-ok',
              _normalPageData(
                slug: 'sec-guide',
                placement: PagePlacements.section,
                categoryId: 'c1',
              ),
            ),
          ],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: adminTestApp(
            CollectionListScreen(repo: repo, def: _categoriesDef, isOwner: false),
            locale: const Locale('ar'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final donVis = tester.widget<IconButton>(find.byKey(const ValueKey('visibilitySectionPage-p-sec-don')));
      final donDel = tester.widget<TextButton>(find.byKey(const ValueKey('deleteSectionPage-p-sec-don')));
      final okVis = tester.widget<IconButton>(find.byKey(const ValueKey('visibilitySectionPage-p-sec-ok')));
      final okDel = tester.widget<TextButton>(find.byKey(const ValueKey('deleteSectionPage-p-sec-ok')));

      expect(
        (
          donVisDisabled: donVis.onPressed == null,
          donVisTooltip: donVis.tooltip,
          donDelDisabled: donDel.onPressed == null,
          okVisEnabled: okVis.onPressed != null,
          okDelEnabled: okDel.onPressed != null,
        ),
        (
          donVisDisabled: true,
          donVisTooltip: adminStrings['donationPageOwnerOnlyTooltip']![0],
          donDelDisabled: true,
          okVisEnabled: true,
          okDelEnabled: true,
        ),
      );
    });

    testWidgets('Duplicate strips donation blocks and informs non-owner while preserving them for owner', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final nonOwnerRepo = TestAdminBackend(
        initialCollections: {
          'pages': [AdminDoc('p-don', _multiBlockDonationPageData())],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: adminTestApp(
            CollectionListScreen(repo: nonOwnerRepo, def: _pagesDef, isOwner: false),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('duplicate-p-don')));
      await tester.pumpAndSettle();

      final hasNotice = find.text(adminStrings['duplicateDroppedDonationBlocks']![1]).evaluate().isNotEmpty;
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      final nonOwnerBlocksRaw = nonOwnerRepo.savedDocs
          .where((d) => d.collection == 'pages' && d.data.containsKey('blocks'))
          .last
          .data['blocks'] as List;
      final nonOwnerBlocks = nonOwnerBlocksRaw.map(PageBlock.fromStored).nonNulls.toList();

      // Owner duplicate keeps the donation block intact.
      final ownerRepo = TestAdminBackend(
        initialCollections: {
          'pages': [AdminDoc('p-don', _multiBlockDonationPageData())],
        },
      );
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: adminTestApp(
            CollectionListScreen(repo: ownerRepo, def: _pagesDef, isOwner: true),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('duplicate-p-don')));
      await tester.pumpAndSettle();

      final ownerSawDropNotice = find.text(adminStrings['duplicateDroppedDonationBlocks']![1]).evaluate().isNotEmpty;
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      final ownerBlocksRaw = ownerRepo.savedDocs
          .where((d) => d.collection == 'pages' && d.data.containsKey('blocks'))
          .last
          .data['blocks'] as List;
      final ownerBlocks = ownerBlocksRaw.map(PageBlock.fromStored).nonNulls.toList();

      expect(
        {
          'nonOwnerSawNotice': hasNotice,
          'nonOwnerBlockTypes': [for (final b in nonOwnerBlocks) b.type],
          'ownerSawDropNotice': ownerSawDropNotice,
          'ownerBlockTypes': [for (final b in ownerBlocks) b.type],
        },
        {
          'nonOwnerSawNotice': true,
          'nonOwnerBlockTypes': [BlockTypes.paragraph],
          'ownerSawDropNotice': false,
          'ownerBlockTypes': [BlockTypes.paragraph, BlockTypes.donation],
        },
      );
    });
  });
}
