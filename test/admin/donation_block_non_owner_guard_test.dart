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

void _setViewport(WidgetTester tester, [Size size = const Size(1280, 900)]) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _pumpAdmin(WidgetTester tester, Widget child, {Locale locale = const Locale('en')}) async {
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      child: adminTestApp(child, locale: locale),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _pumpPageEditor(
  WidgetTester tester, {
  required bool isOwner,
  required Locale locale,
  Size size = const Size(390, 900),
}) async {
  _setViewport(tester, size);
  await _pumpAdmin(
    tester,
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
  );
}

Future<void> _expandAdvancedGroup(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const ValueKey('group-advanced')));
  await tester.tap(find.byKey(const ValueKey('group-advanced')));
  await tester.pumpAndSettle();
}

Future<void> _testNonOwnerDocEditorLocks(WidgetTester tester) async {
  for (final locale in const [Locale('ar'), Locale('en')]) {
    await _pumpPageEditor(tester, isOwner: false, locale: locale);
    final langIdx = locale.languageCode == 'ar' ? 0 : 1;
    await _expandAdvancedGroup(tester);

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
}

Future<void> _testOwnerDocEditorControls(WidgetTester tester) async {
  await _pumpPageEditor(tester, isOwner: true, locale: const Locale('en'), size: const Size(1280, 900));
  await _expandAdvancedGroup(tester);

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
}

Future<void> _testPagesListVisibilityAndDelete(WidgetTester tester) async {
  _setViewport(tester);
  final repo = TestAdminBackend(
    initialCollections: {
      'pages': [
        AdminDoc('p-don', _multiBlockDonationPageData()),
        AdminDoc('p-normal', _normalPageData()),
      ],
    },
  );

  await _pumpAdmin(tester, CollectionListScreen(repo: repo, def: _pagesDef, isOwner: false));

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
  await _pumpAdmin(tester, CollectionListScreen(repo: repo, def: _pagesDef, isOwner: true));

  expect(
    (
      ownerVisEnabled: tester.widget<IconButton>(find.byKey(const ValueKey('visibility-p-don'))).onPressed != null,
      ownerDelEnabled: tester.widget<TextButton>(find.byKey(const ValueKey('delete-p-don'))).onPressed != null,
    ),
    (ownerVisEnabled: true, ownerDelEnabled: true),
  );
}

Future<void> _testSectionPagesVisibilityAndDelete(WidgetTester tester) async {
  _setViewport(tester);
  final repo = TestAdminBackend(
    initialCollections: {
      'categories': [
        AdminDoc('c1', const {'slug': 'services', 'nameAr': 'الخدمات', 'nameEn': 'Services', 'visible': true}),
      ],
      'entries': const [],
      'pages': [
        AdminDoc(
          'p-sec-don',
          _multiBlockDonationPageData(slug: 'sec-donate', placement: PagePlacements.section, categoryId: 'c1'),
        ),
        AdminDoc(
          'p-sec-ok',
          _normalPageData(slug: 'sec-guide', placement: PagePlacements.section, categoryId: 'c1'),
        ),
      ],
    },
  );

  await _pumpAdmin(
    tester,
    CollectionListScreen(repo: repo, def: _categoriesDef, isOwner: false),
    locale: const Locale('ar'),
  );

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
}

Future<({bool sawDropNotice, List<String> blockTypes})> _duplicateDonationPage(
  WidgetTester tester, {
  required bool isOwner,
}) async {
  final repo = TestAdminBackend(
    initialCollections: {
      'pages': [AdminDoc('p-don', _multiBlockDonationPageData())],
    },
  );
  await _pumpAdmin(tester, CollectionListScreen(repo: repo, def: _pagesDef, isOwner: isOwner));
  await tester.tap(find.byKey(const ValueKey('duplicate-p-don')));
  await tester.pumpAndSettle();

  final sawDropNotice = find.text(adminStrings['duplicateDroppedDonationBlocks']![1]).evaluate().isNotEmpty;
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();

  final blocksRaw = repo.savedDocs
      .where((d) => d.collection == 'pages' && d.data.containsKey('blocks'))
      .last
      .data['blocks'] as List;
  final blocks = blocksRaw.map(PageBlock.fromStored).nonNulls.toList();
  return (sawDropNotice: sawDropNotice, blockTypes: [for (final b in blocks) b.type]);
}

Future<void> _testDuplicateDonationPage(WidgetTester tester) async {
  _setViewport(tester);
  final nonOwner = await _duplicateDonationPage(tester, isOwner: false);
  final owner = await _duplicateDonationPage(tester, isOwner: true);

  expect(
    {
      'nonOwnerSawNotice': nonOwner.sawDropNotice,
      'nonOwnerBlockTypes': nonOwner.blockTypes,
      'ownerSawDropNotice': owner.sawDropNotice,
      'ownerBlockTypes': owner.blockTypes,
    },
    {
      'nonOwnerSawNotice': true,
      'nonOwnerBlockTypes': [BlockTypes.paragraph],
      'ownerSawDropNotice': false,
      'ownerBlockTypes': [BlockTypes.paragraph, BlockTypes.donation],
    },
  );
}

Future<void> _testTrashedDonationPageActions(WidgetTester tester) async {
  _setViewport(tester);
  final deletedAt = DateTime.utc(2026, 12, 20);
  final repo = TestAdminBackend(
    initialCollections: {
      'pages': [
        AdminDoc('p-don-trash', {..._multiBlockDonationPageData(), 'deletedAt': deletedAt}),
        AdminDoc('p-norm-trash', {..._normalPageData(), 'deletedAt': deletedAt}),
      ],
    },
  );

  await _pumpAdmin(tester, CollectionListScreen(repo: repo, def: _pagesDef, isOwner: false));
  await tester.tap(find.byKey(const ValueKey('filter-deleted')));
  await tester.pumpAndSettle();

  final donRestore = tester.widget<TextButton>(find.byKey(const ValueKey('restore-pages-p-don-trash')));
  final donPurge = tester.widget<TextButton>(find.byKey(const ValueKey('permDelete-pages-p-don-trash')));
  final normRestore = tester.widget<TextButton>(find.byKey(const ValueKey('restore-pages-p-norm-trash')));
  final normPurge = tester.widget<TextButton>(find.byKey(const ValueKey('permDelete-pages-p-norm-trash')));

  expect(
    (
      donRestoreDisabled: donRestore.onPressed == null,
      donPurgeDisabled: donPurge.onPressed == null,
      normRestoreEnabled: normRestore.onPressed != null,
      normPurgeEnabled: normPurge.onPressed != null,
    ),
    (
      donRestoreDisabled: true,
      donPurgeDisabled: true,
      normRestoreEnabled: true,
      normPurgeEnabled: true,
    ),
  );

  await _pumpAdmin(tester, CollectionListScreen(repo: repo, def: _pagesDef, isOwner: true));
  await tester.tap(find.byKey(const ValueKey('filter-deleted')));
  await tester.pumpAndSettle();

  expect(
    (
      ownerRestoreEnabled: tester.widget<TextButton>(find.byKey(const ValueKey('restore-pages-p-don-trash'))).onPressed != null,
      ownerPurgeEnabled: tester.widget<TextButton>(find.byKey(const ValueKey('permDelete-pages-p-don-trash'))).onPressed != null,
    ),
    (ownerRestoreEnabled: true, ownerPurgeEnabled: true),
  );
}

void main() {
  setUpAll(registerAdminStrings);

  group('Non-owner DocEditor guards on donation-block pages', () {
    testWidgets(
      'locks blocks, slug, and visible for non-owners in Arabic (RTL) and English (LTR) without overflow',
      _testNonOwnerDocEditorLocks,
    );
    testWidgets(
      'owner retains full editing, block deletion, slug, and visible controls on donation-block pages',
      _testOwnerDocEditorControls,
    );
  });

  group('Non-owner CollectionListScreen guards on donation-block pages', () {
    testWidgets(
      'disables Hide/Show and Delete with owner-only tooltip on donation pages in pages list for non-owners only',
      _testPagesListVisibilityAndDelete,
    );
    testWidgets(
      'disables Hide/Show and Delete for non-owners on section pages with donation blocks',
      _testSectionPagesVisibilityAndDelete,
    );
    testWidgets(
      'Duplicate strips donation blocks and informs non-owner while preserving them for owner',
      _testDuplicateDonationPage,
    );
    testWidgets(
      'disables Restore and Permanent Delete in Trash for non-owners on donation-block pages',
      _testTrashedDonationPageActions,
    );
  });
}
