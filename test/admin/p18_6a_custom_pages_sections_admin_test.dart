import 'dart:async';
import 'dart:typed_data';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/category_trash_manifest_store.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/page_preview.dart';
import 'package:church_portal/ui/admin/pending_delete.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admin_test_helpers.dart';

// Minimal valid 1x1 transparent PNG for pending hero preview tests.
final _png1x1 = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, //
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

CollectionDef _col(String name) => adminCollections.firstWhere((c) => c.name == name);

void main() {
  setUpAll(registerAdminStrings);

  group('P18-6a: 098aa856 — page block validators & DocEditor guard', () {
    test('validatePageBlocks rejects incomplete button, link, paragraph, donation and accepts valid ones', () {
      final results = {
        'btnEmpty': validatePageBlocks([const PageBlock(type: BlockTypes.button, textAr: 'زر').encode()]),
        'btnBadUrl': validatePageBlocks([const PageBlock(type: BlockTypes.button, url: 'not a url').encode()]),
        'btnValidPath': validatePageBlocks([const PageBlock(type: BlockTypes.button, url: '/about').encode()]),
        'linkEmpty': validatePageBlocks([const PageBlock(type: BlockTypes.link, textAr: 'رابط').encode()]),
        'linkValidHttps':
            validatePageBlocks([const PageBlock(type: BlockTypes.link, url: 'https://example.org').encode()]),
        'paraEmpty': validatePageBlocks([const PageBlock(type: BlockTypes.paragraph).encode()]),
        'paraEnOnly': validatePageBlocks([const PageBlock(type: BlockTypes.paragraph, textEn: 'Hello').encode()]),
        'donateEmpty': validatePageBlocks([const PageBlock(type: BlockTypes.donation).encode()]),
        'donateValid': validatePageBlocks([const PageBlock(type: BlockTypes.donation, instapay: 'church@ip').encode()]),
      };
      expect(results, {
        'btnEmpty': 'required',
        'btnBadUrl': 'invalidPublicUrl',
        'btnValidPath': null,
        'linkEmpty': 'required',
        'linkValidHttps': null,
        'paraEmpty': 'blockParagraphRequired',
        'paraEnOnly': null,
        'donateEmpty': 'blockDonationRequired',
        'donateValid': null,
      });
    });

    testWidgets('DocEditor blocks save when paragraph or button block is incomplete', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      final pagesDef = _col('pages');
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'Edit page',
          fields: pagesDef.fields,
          def: pagesDef,
          popOnSave: false,
          data: {
            'slug': 'incomplete-blocks',
            'titleAr': 'صفحة تجريبية',
            'blocks': [
              const PageBlock(type: BlockTypes.paragraph).toMap(),
              const PageBlock(type: BlockTypes.button, textAr: 'زر بدون رابط').toMap(),
            ],
          },
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect({
        'saved': saved,
        'hasSummary': find.byKey(const Key('editor-error-summary')).evaluate().isNotEmpty,
        'paraError': find.text(adminStrings['blockParagraphRequired']![0]).evaluate().isNotEmpty,
      }, {
        'saved': null,
        'hasSummary': true,
        'paraError': true,
      });
    });
  });

  group('P18-6a: 1d348a32 B & C — add-block count & Arabic copy', () {
    testWidgets('blocks add button shows localized count and detailsErrorSummaryLabel uses فقرة', (tester) async {
      final pagesDef = _col('pages');
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'Edit page',
          fields: pagesDef.fields,
          def: pagesDef,
          popOnSave: false,
          data: const {'slug': 'count-test', 'titleAr': 'صفحة'},
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final initialFound = find.text('إضافة فقرة (0/20)').evaluate().isNotEmpty;
      await tester.ensureVisible(find.text('إضافة فقرة (0/20)'));
      await tester.tap(find.text('إضافة فقرة (0/20)'));
      await tester.pumpAndSettle();

      expect({
        'initial': initialFound,
        'afterAdd': find.text('إضافة فقرة (1/20)').evaluate().isNotEmpty,
        'noJargon': !adminStrings['detailsErrorSummaryLabel']![0].contains('بلوك'),
        'usesFaqra': adminStrings['detailsErrorSummaryLabel']![0].contains('فقرة'),
      }, {
        'initial': true,
        'afterAdd': true,
        'noJargon': true,
        'usesFaqra': true,
      });
    });
  });

  group('P18-6a: f980746e — page block & list item removal Undo', () {
    testWidgets('removing a page block shows Undo SnackBar that restores it at original index', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final pagesDef = _col('pages');
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'Edit page',
          fields: pagesDef.fields,
          def: pagesDef,
          popOnSave: false,
          data: {
            'slug': 'undo-block',
            'titleAr': 'صفحة',
            'blocks': [
              const PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة أولى محفوظة').toMap(),
              const PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة ثانية').toMap(),
            ],
          },
          onSave: (_) async {},
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('فقرة أولى محفوظة').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Remove').first);
      await tester.tap(find.text('Remove').first);
      await tester.pumpAndSettle();

      final removedState = {
        'snackShown': find.text('Block removed').evaluate().isNotEmpty,
        'countAfterRemove': find.text('Add block (1/20)').evaluate().isNotEmpty,
      };
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect({
        ...removedState,
        'countAfterUndo': find.text('Add block (2/20)').evaluate().isNotEmpty,
        'textRestored': find.textContaining('فقرة أولى محفوظة').evaluate().isNotEmpty,
      }, {
        'snackShown': true,
        'countAfterRemove': true,
        'countAfterUndo': true,
        'textRestored': true,
      });
    });

    testWidgets('removing a list block item shows Undo SnackBar that restores the item', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final pagesDef = _col('pages');
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'Edit page',
          fields: pagesDef.fields,
          def: pagesDef,
          popOnSave: false,
          data: {
            'slug': 'undo-list-item',
            'titleAr': 'صفحة',
            'blocks': [
              PageBlock.list(items: const [(ar: 'عنصر أول', en: ''), (ar: 'عنصر ثاني', en: '')]).toMap(),
            ],
          },
          onSave: (_) async {},
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('عنصر أول').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('listItemRemove-0-0')));
      await tester.tap(find.byKey(const Key('listItemRemove-0-0')));
      await tester.pumpAndSettle();

      final snackShown = find.text('Item removed').evaluate().isNotEmpty;
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      expect({
        'snackShown': snackShown,
        'restoredText': tester.widget<TextField>(find.byKey(const Key('listItemAr-0-0'))).controller?.text,
      }, {
        'snackShown': true,
        'restoredText': 'عنصر أول',
      });
    });
  });

  group('P18-6a: 168a03dd — filter trashed categories from section dropdown', () {
    testWidgets('new page section dropdown excludes soft-deleted categories', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'categories': [
          const AdminDoc('c-live', {'nameAr': 'قسم نشط', 'slug': 'live-sec', 'visible': true, 'order': 0}),
          AdminDoc('c-trash', {
            'nameAr': 'قسم محذوف',
            'slug': 'trashed-sec',
            'visible': false,
            'deletedAt': DateTime.utc(2026, 12, 10),
            'order': 1,
          }),
        ],
        'pages': const [],
        'entries': const [],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('pages'), repo: repo),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Open new page editor -> blank page.
      await tester.tap(find.byKey(const ValueKey('admin-add-pages')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addPage-blank')));
      await tester.pumpAndSettle();

      // Switch placement to 'section' to show the categoryId dropdown.
      final placement = find.byKey(const ValueKey('field-placement'));
      await tester.ensureVisible(placement);
      await tester.tap(placement);
      await tester.pumpAndSettle();
      await tester.tap(find.text(adminStrings['opt_placement_section']![0]).last);
      await tester.pumpAndSettle();

      final catField = find.byKey(const ValueKey('field-categoryId'));
      await tester.ensureVisible(catField);
      await tester.tap(catField);
      await tester.pumpAndSettle();

      expect({
        'hasLive': find.text('قسم نشط').evaluate().isNotEmpty,
        'hasTrashed': find.textContaining('قسم محذوف').evaluate().isNotEmpty,
      }, {
        'hasLive': true,
        'hasTrashed': false,
      });
    });
  });

  group('P18-6a: 26b1e15c — inline reorder for section entries & section pages', () {
    testWidgets('entries and section pages expose >=48dp move buttons, call reorder, and hide during search',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'categories': const [
          AdminDoc('c1', {'nameAr': 'الرحلات', 'slug': 'trips', 'visible': true, 'order': 0}),
        ],
        'entries': const [
          AdminDoc('e1', {'titleAr': 'رحلة ١', 'categoryId': 'c1', 'visible': true, 'order': 0}),
          AdminDoc('e2', {'titleAr': 'رحلة ٢', 'categoryId': 'c1', 'visible': true, 'order': 1}),
        ],
        'pages': const [
          AdminDoc('p1', {
            'titleAr': 'صفحة ١',
            'slug': 'p1',
            'placement': 'section',
            'categoryId': 'c1',
            'visible': true,
            'order': 0,
          }),
          AdminDoc('p2', {
            'titleAr': 'صفحة ٢',
            'slug': 'p2',
            'placement': 'section',
            'categoryId': 'c1',
            'visible': true,
            'order': 1,
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('categories'), repo: repo),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final entryUp0 = tester.widget<IconButton>(find.byKey(const ValueKey('moveEntryUp-e1')));
      final entryDown0Size = tester.getSize(find.byKey(const ValueKey('moveEntryDown-e1')));
      final pageUp0 = tester.widget<IconButton>(find.byKey(const ValueKey('moveSectionPageUp-p1')));

      await tester.tap(find.byKey(const ValueKey('moveEntryDown-e1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('moveSectionPageDown-p1')));
      await tester.pumpAndSettle();

      // Search hides inline reorder controls.
      await tester.enterText(find.byType(TextField).first, 'رحلة');
      await tester.pumpAndSettle();

      expect({
        'topEntryUpDisabled': entryUp0.onPressed == null,
        'topPageUpDisabled': pageUp0.onPressed == null,
        'touchTarget48': entryDown0Size.width >= 48 && entryDown0Size.height >= 48,
        'reorderedCollections': [for (final c in repo.reorderCalls) '${c.collection}:${c.ids.join(",")}'],
        'hiddenInSearch': find.byKey(const ValueKey('moveEntryDown-e1')).evaluate().isEmpty,
      }, {
        'topEntryUpDisabled': true,
        'topPageUpDisabled': true,
        'touchTarget48': true,
        'reorderedCollections': ['entries:e2,e1', 'pages:p2,p1'],
        'hiddenInSearch': true,
      });
    });
  });

  group('P18-6a: 8942ec3b — category delete 10s Undo cascade rollback', () {
    testWidgets('deleting a custom category supports 10s Undo restoring category, entries, and section pages',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'categories': [
          AdminDoc('c1', {'nameAr': 'قسم الرحلات', 'slug': 'trips', 'visible': true, 'order': 0}),
        ],
        'entries': [
          AdminDoc('e1', {'titleAr': 'رحلة دير', 'categoryId': 'c1', 'visible': true, 'order': 0}),
        ],
        'pages': [
          AdminDoc('p1', {
            'titleAr': 'تعليمات الرحلة',
            'slug': 'trip-guide',
            'placement': 'section',
            'categoryId': 'c1',
            'visible': true,
            'order': 0,
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('categories'), repo: repo),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('delete-c1')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: find.byKey(const Key('deleteCategoryDialog')), matching: find.byType(FilledButton)),
      );
      await tester.pumpAndSettle();

      final afterDelete = {
        'catDeleted': isSoftDeleted(repo.collections['categories']!.first.data),
        'noExtraFirestoreFields':
            !repo.collections['categories']!.first.data.containsKey(CategoryTrashManifestFields.hiddenEntryIds) &&
                !repo.collections['categories']!.first.data.containsKey(CategoryTrashManifestFields.unlinkedPageIds),
        'entryHidden': repo.collections['entries']!.first.data['visible'] == false,
        'pageDetached': repo.collections['pages']!.first.data['placement'] == PagePlacements.link,
        'undoVisible': find.text('Undo').evaluate().isNotEmpty,
      };

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();

      final manifestAfterUndo = await CategoryTrashManifestStore().load('c1');
      expect({
        ...afterDelete,
        'catRestored': !isSoftDeleted(repo.collections['categories']!.first.data) &&
            repo.collections['categories']!.first.data['visible'] == true,
        'manifestCleared': manifestAfterUndo.hiddenEntryIds == null && manifestAfterUndo.unlinkedPageIds == null,
        'entryRestored': repo.collections['entries']!.first.data['visible'] == true,
        'pageReattached': repo.collections['pages']!.first.data['placement'] == PagePlacements.section &&
            repo.collections['pages']!.first.data['categoryId'] == 'c1',
      }, {
        'catDeleted': true,
        'noExtraFirestoreFields': true,
        'entryHidden': true,
        'pageDetached': true,
        'undoVisible': true,
        'catRestored': true,
        'manifestCleared': true,
        'entryRestored': true,
        'pageReattached': true,
      });
    });

    testWidgets('single delete -> simulated reload -> Trash restore re-attaches pages, unhides only cascade entries, clears local manifest, and shows EN/AR counts',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      for (final locale in const [Locale('en'), Locale('ar')]) {
        SharedPreferences.setMockInitialValues({});
        final repo = TestAdminBackend(initialCollections: {
          'categories': [
            AdminDoc('c1', {'nameAr': 'قسم الرحلات', 'slug': 'trips', 'visible': true, 'order': 0}),
          ],
          'entries': [
            AdminDoc('e-vis', {'titleAr': 'رحلة دير', 'categoryId': 'c1', 'visible': true, 'order': 0}),
            AdminDoc('e-pre', {'titleAr': 'رحلة مخفية', 'categoryId': 'c1', 'visible': false, 'order': 1}),
          ],
          'pages': [
            AdminDoc('p-stay', {
              'titleAr': 'تعليمات الرحلة',
              'slug': 'trip-guide',
              'placement': PagePlacements.section,
              'categoryId': 'c1',
              'visible': true,
              'order': 0,
            }),
            AdminDoc('p-moved', {
              'titleAr': 'صفحة ستنقل',
              'slug': 'moved-page',
              'placement': PagePlacements.section,
              'categoryId': 'c1',
              'visible': true,
              'order': 1,
            }),
            AdminDoc('p-trashed', {
              'titleAr': 'صفحة ستحذف',
              'slug': 'trashed-page',
              'placement': PagePlacements.section,
              'categoryId': 'c1',
              'visible': true,
              'order': 2,
            }),
          ],
        });

        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(key: ValueKey('before-reload-${locale.languageCode}'), def: _col('categories'), repo: repo),
          locale: locale,
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('delete-c1')));
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: find.byKey(const Key('deleteCategoryDialog')), matching: find.byType(FilledButton)),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 12));
        await tester.pumpAndSettle();

        // Verify Firestore doc stays schema-clean while local manifest is persisted.
        final trashedCat = repo.collections['categories']!.first;
        expect(trashedCat.data.containsKey(CategoryTrashManifestFields.hiddenEntryIds), isFalse);
        expect(trashedCat.data.containsKey(CategoryTrashManifestFields.unlinkedPageIds), isFalse);
        final persistedManifest = await CategoryTrashManifestStore().load('c1');
        expect(persistedManifest.hiddenEntryIds, {'e-vis'});
        expect(persistedManifest.unlinkedPageIds, {'p-stay', 'p-moved', 'p-trashed'});

        // Simulate edits happening while section is in Trash:
        // p-moved is manually attached to another section; p-trashed is soft-deleted.
        await repo.update('pages', 'p-moved', {'placement': PagePlacements.section, 'categoryId': 'c-other'});
        await repo.update('pages', 'p-trashed', {'deletedAt': DateTime.now().toUtc()});

        // Simulate full browser reload by mounting a fresh CollectionListScreen with empty in-memory maps.
        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(key: ValueKey('after-reload-${locale.languageCode}'), def: _col('categories'), repo: repo),
          locale: locale,
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('filter-deleted')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('restore-categories-c1')));
        await tester.pumpAndSettle();

        final catAfter = repo.collections['categories']!.first.data;
        final manifestAfterRestore = await CategoryTrashManifestStore().load('c1');
        final entries = repo.collections['entries']!;
        final pages = repo.collections['pages']!;
        final pStay = pages.firstWhere((p) => p.id == 'p-stay').data;
        final pMoved = pages.firstWhere((p) => p.id == 'p-moved').data;
        final pTrashed = pages.firstWhere((p) => p.id == 'p-trashed').data;

        final expectedSnack = locale.languageCode == 'ar'
            ? 'تمت استعادة القسم وإظهار 1 عنصر وإعادة ربط 1 صفحة'
            : 'Restored section, showed 1 item(s), and re-attached 1 page(s)';

        expect({
          'catRestored': !isSoftDeleted(catAfter) && catAfter['visible'] == true,
          'manifestCleared':
              manifestAfterRestore.hiddenEntryIds == null && manifestAfterRestore.unlinkedPageIds == null,
          'eVisShown': entries.firstWhere((e) => e.id == 'e-vis').data['visible'],
          'ePreStillHidden': entries.firstWhere((e) => e.id == 'e-pre').data['visible'],
          'pStayReattached': pStay['placement'] == PagePlacements.section && pStay['categoryId'] == 'c1',
          'pMovedUntouched': pMoved['placement'] == PagePlacements.section && pMoved['categoryId'] == 'c-other',
          'pTrashedUntouched': isSoftDeleted(pTrashed) && pTrashed['placement'] == PagePlacements.link,
          'snackShown': find.text(expectedSnack).evaluate().isNotEmpty,
        }, {
          'catRestored': true,
          'manifestCleared': true,
          'eVisShown': true,
          'ePreStillHidden': false,
          'pStayReattached': true,
          'pMovedUntouched': true,
          'pTrashedUntouched': true,
          'snackShown': true,
        });
      }
    });

    testWidgets('bulk category delete -> reload -> Trash restore recovers each section manifest independently',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'categories': [
          AdminDoc('c1', {'nameAr': 'قسم ١', 'slug': 'sec-1', 'visible': true, 'order': 0}),
          AdminDoc('c2', {'nameAr': 'قسم ٢', 'slug': 'sec-2', 'visible': true, 'order': 1}),
        ],
        'entries': [
          AdminDoc('e1', {'titleAr': 'عنصر ١', 'categoryId': 'c1', 'visible': true, 'order': 0}),
          AdminDoc('e2', {'titleAr': 'عنصر ٢', 'categoryId': 'c2', 'visible': true, 'order': 0}),
        ],
        'pages': [
          AdminDoc('p1', {
            'titleAr': 'صفحة ١',
            'slug': 'page-1',
            'placement': PagePlacements.section,
            'categoryId': 'c1',
            'visible': true,
            'order': 0,
          }),
          AdminDoc('p2', {
            'titleAr': 'صفحة ٢',
            'slug': 'page-2',
            'placement': PagePlacements.section,
            'categoryId': 'c2',
            'visible': true,
            'order': 0,
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(key: const ValueKey('bulk-before-reload'), def: _col('categories'), repo: repo),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('admin-selectMode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('select-c1')));
      await tester.tap(find.byKey(const ValueKey('select-c2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bulk-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 12));
      await tester.pumpAndSettle();

      // Reload screen and restore c2 only.
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(key: const ValueKey('bulk-after-reload'), def: _col('categories'), repo: repo),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('restore-categories-c2')));
      await tester.pumpAndSettle();

      final c1 = repo.collections['categories']!.firstWhere((c) => c.id == 'c1').data;
      final c2 = repo.collections['categories']!.firstWhere((c) => c.id == 'c2').data;
      final e1 = repo.collections['entries']!.firstWhere((e) => e.id == 'e1').data;
      final e2 = repo.collections['entries']!.firstWhere((e) => e.id == 'e2').data;
      final p1 = repo.collections['pages']!.firstWhere((p) => p.id == 'p1').data;
      final p2 = repo.collections['pages']!.firstWhere((p) => p.id == 'p2').data;

      expect({
        'c1StillTrashed': isSoftDeleted(c1),
        'c2Restored': !isSoftDeleted(c2) && c2['visible'] == true,
        'e1StillHidden': e1['visible'] == false,
        'e2Shown': e2['visible'] == true,
        'p1StillDetached': p1['placement'] == PagePlacements.link && p1['categoryId'] == '',
        'p2Reattached': p2['placement'] == PagePlacements.section && p2['categoryId'] == 'c2',
      }, {
        'c1StillTrashed': true,
        'c2Restored': true,
        'e1StillHidden': true,
        'e2Shown': true,
        'p1StillDetached': true,
        'p2Reattached': true,
      });
    });

    testWidgets('legacy trashed category without manifest falls back gracefully and leaves detached pages untouched',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deletedAt = DateTime.now().toUtc().subtract(const Duration(days: 2));
      final repo = TestAdminBackend(initialCollections: {
        'categories': [
          AdminDoc('c-legacy', {
            'nameAr': 'قسم قديم',
            'slug': 'legacy-sec',
            'visible': false,
            'deletedAt': deletedAt,
            'updatedAt': deletedAt,
          }),
        ],
        'entries': [
          AdminDoc('e-near', {'titleAr': 'عنصر قديم', 'categoryId': 'c-legacy', 'visible': false, 'updatedAt': deletedAt}),
          AdminDoc('e-older', {
            'titleAr': 'عنصر مخفي مسبقًا',
            'categoryId': 'c-legacy',
            'visible': false,
            'updatedAt': deletedAt.subtract(const Duration(hours: 2)),
          }),
        ],
        'pages': [
          AdminDoc('p-link', {
            'titleAr': 'صفحة رابط',
            'slug': 'link-page',
            'placement': PagePlacements.link,
            'categoryId': '',
            'visible': true,
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('categories'), repo: repo),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('restore-categories-c-legacy')));
      await tester.pumpAndSettle();

      final entries = repo.collections['entries']!;
      final page = repo.collections['pages']!.first.data;
      expect({
        'catRestored': !isSoftDeleted(repo.collections['categories']!.first.data),
        'eNearRestored': entries.firstWhere((e) => e.id == 'e-near').data['visible'],
        'eOlderHidden': entries.firstWhere((e) => e.id == 'e-older').data['visible'],
        'pageNotHijacked': page['placement'] == PagePlacements.link && page['categoryId'] == '',
        'legacyNoticeShown': find.textContaining('not re-attached automatically').evaluate().isNotEmpty,
      }, {
        'catRestored': true,
        'eNearRestored': true,
        'eOlderHidden': false,
        'pageNotHijacked': true,
        'legacyNoticeShown': true,
      });
    });
  });

  group('P18-6a: 65fc7233 — PagePreviewScreen live parity', () {
    testWidgets('filters invisible link blocks, shows schedule/hidden-block badges, and frames pending hero',
        (tester) async {
      final now = DateTime.utc(2026, 12, 16, 12);
      final page = CustomPage(
        id: 'p-preview',
        slug: 'preview-test',
        titleAr: 'صفحة المعاينة',
        titleEn: 'Preview page',
        visible: true,
        startsAt: now.add(const Duration(days: 2)),
        blocks: const [
          PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة ظاهرة'),
          PageBlock(type: BlockTypes.button, textAr: 'زر مخفي', url: '/church-activities'),
          PageBlock(type: BlockTypes.link, textAr: 'رابط لصفحة غير موجودة', url: '/page/missing-slug'),
        ],
      );

      await tester.pumpWidget(adminTestApp(
        PagePreviewScreen(
          page: page,
          pendingHeroBytes: _png1x1,
          pendingHeroAlt: 'غلاف',
          features: const FeatureSettings(sections: {Sections.activities: false}),
          pageSlugs: const {'existing-page'},
          categorySlugs: const {'existing-cat'},
          now: () => now,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect({
        'scheduledBadge': find.byKey(const Key('preview-scheduled-badge')).evaluate().isNotEmpty,
        'hiddenBlocksBadge': find.byKey(const Key('preview-hidden-blocks-badge')).evaluate().isNotEmpty,
        'framedHero': find.byKey(const Key('pagePreviewPendingHeroFrame')).evaluate().isNotEmpty,
        'visibleParaShown': find.text('فقرة ظاهرة').evaluate().isNotEmpty,
        'disabledBtnHidden': find.text('زر مخفي').evaluate().isEmpty,
        'missingLinkHidden': find.text('رابط لصفحة غير موجودة').evaluate().isEmpty,
      }, {
        'scheduledBadge': true,
        'hiddenBlocksBadge': true,
        'framedHero': true,
        'visibleParaShown': true,
        'disabledBtnHidden': true,
        'missingLinkHidden': true,
      });
    });

    testWidgets('shows expired badge when endsAt is in the past', (tester) async {
      final now = DateTime.utc(2026, 12, 16, 12);
      final page = CustomPage(
        id: 'p-exp',
        slug: 'expired-test',
        titleAr: 'صفحة منتهية',
        visible: true,
        endsAt: now.subtract(const Duration(hours: 2)),
        blocks: const [PageBlock(type: BlockTypes.paragraph, textAr: 'نص')],
      );

      await tester.pumpWidget(adminTestApp(
        PagePreviewScreen(page: page, now: () => now),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect({
        'expiredBadge': find.byKey(const Key('preview-expired-badge')).evaluate().isNotEmpty,
        'scheduledBadge': find.byKey(const Key('preview-scheduled-badge')).evaluate().isNotEmpty,
      }, {
        'expiredBadge': true,
        'scheduledBadge': false,
      });
    });

    testWidgets('expiry boundary matches isWithinSchedule (inclusive at exact endsAt, expired after)', (tester) async {
      final endsAt = DateTime.utc(2026, 12, 16, 12, 0, 0);
      final page = CustomPage(
        id: 'p-boundary',
        slug: 'boundary-test',
        titleAr: 'صفحة حد الانتهاء',
        visible: true,
        endsAt: endsAt,
        blocks: const [PageBlock(type: BlockTypes.paragraph, textAr: 'نص')],
      );

      // At exact endsAt: isWithinSchedule is true, so preview must NOT show expired.
      await tester.pumpWidget(adminTestApp(
        PagePreviewScreen(key: const ValueKey('at-boundary'), page: page, now: () => endsAt),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();
      final atBoundaryExpired = find.byKey(const Key('preview-expired-badge')).evaluate().isNotEmpty;

      // 1 second after endsAt: isWithinSchedule is false, so preview shows expired.
      await tester.pumpWidget(adminTestApp(
        PagePreviewScreen(
          key: const ValueKey('after-boundary'),
          page: page,
          now: () => endsAt.add(const Duration(seconds: 1)),
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();
      final afterBoundaryExpired = find.byKey(const Key('preview-expired-badge')).evaluate().isNotEmpty;

      expect({
        'isWithinAtBoundary': isWithinSchedule(page.startsAt, page.endsAt, endsAt),
        'atBoundaryExpired': atBoundaryExpired,
        'afterBoundaryExpired': afterBoundaryExpired,
      }, {
        'isWithinAtBoundary': true,
        'atBoundaryExpired': false,
        'afterBoundaryExpired': true,
      });
    });

    testWidgets('CollectionListScreen filters previewPageSlugs and previewCategorySlugs by schedule and non-empty',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 12, 16, 12);
      final repo = TestAdminBackend(initialCollections: {
        'pages': [
          AdminDoc('p-host', {
            'slug': 'host-page',
            'titleAr': 'صفحة رئيسية للمعاينة',
            'visible': true,
            'order': 0,
            'blocks': [
              const PageBlock(type: BlockTypes.link, textAr: 'رابط حي', url: '/page/live-page').encode(),
              const PageBlock(type: BlockTypes.link, textAr: 'رابط مجدول', url: '/page/future-page').encode(),
              const PageBlock(type: BlockTypes.link, textAr: 'رابط منتهي', url: '/page/expired-page').encode(),
              const PageBlock(type: BlockTypes.link, textAr: 'قسم فارغ', url: '/section/empty-cat').encode(),
              const PageBlock(type: BlockTypes.link, textAr: 'قسم بعنصر', url: '/section/cat-entry').encode(),
              const PageBlock(type: BlockTypes.link, textAr: 'قسم بصفحة', url: '/section/cat-page').encode(),
            ],
          }),
          AdminDoc('p-live', {
            'slug': 'live-page',
            'titleAr': 'صفحة نشطة',
            'visible': true,
            'startsAt': now.subtract(const Duration(hours: 1)),
            'endsAt': now.add(const Duration(hours: 1)),
            'order': 1,
          }),
          AdminDoc('p-future', {
            'slug': 'future-page',
            'titleAr': 'صفحة مجدولة',
            'visible': true,
            'startsAt': now.add(const Duration(hours: 2)),
            'order': 2,
          }),
          AdminDoc('p-expired', {
            'slug': 'expired-page',
            'titleAr': 'صفحة منتهية',
            'visible': true,
            'endsAt': now.subtract(const Duration(minutes: 1)),
            'order': 3,
          }),
          AdminDoc('p-sec-live', {
            'slug': 'sec-live-page',
            'titleAr': 'صفحة داخل قسم',
            'placement': PagePlacements.section,
            'categoryId': 'c-page',
            'visible': true,
            'order': 4,
          }),
        ],
        'categories': const [
          AdminDoc('c-empty', {'slug': 'empty-cat', 'nameAr': 'قسم فارغ', 'visible': true, 'order': 0}),
          AdminDoc('c-entry', {'slug': 'cat-entry', 'nameAr': 'قسم بعنصر', 'visible': true, 'order': 1}),
          AdminDoc('c-page', {'slug': 'cat-page', 'nameAr': 'قسم بصفحة', 'visible': true, 'order': 2}),
        ],
        'entries': [
          AdminDoc('e-live', {
            'titleAr': 'عنصر نشط',
            'categoryId': 'c-entry',
            'visible': true,
            'startsAt': now.subtract(const Duration(hours: 1)),
            'endsAt': now.add(const Duration(hours: 1)),
            'order': 0,
          }),
          AdminDoc('e-expired', {
            'titleAr': 'عنصر منتهي',
            'categoryId': 'c-empty',
            'visible': true,
            'endsAt': now.subtract(const Duration(hours: 1)),
            'order': 0,
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('pages'), repo: repo, now: () => now),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('صفحة رئيسية للمعاينة'));
      await tester.pumpAndSettle();

      final editor = tester.widget<DocEditor>(find.byType(DocEditor));
      expect(editor.previewPageSlugs, containsAll(['host-page', 'live-page', 'sec-live-page']));
      expect(editor.previewPageSlugs, isNot(contains('future-page')));
      expect(editor.previewPageSlugs, isNot(contains('expired-page')));
      expect(editor.previewCategorySlugs, {'cat-entry', 'cat-page'});
      expect(editor.previewCategorySlugs, isNot(contains('empty-cat')));
    });

    testWidgets('CollectionListScreen leaves previewCategorySlugs null when reading entries fails', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 12, 16, 12);
      final repo = _FailGetActiveOnceBackend(
        failCollections: const {'entries'},
        initialCollections: {
          'pages': [
            AdminDoc('p-host', {
              'slug': 'host-page',
              'titleAr': 'صفحة رئيسية للمعاينة',
              'visible': true,
              'order': 0,
              'blocks': [
                const PageBlock(type: BlockTypes.link, textAr: 'قسم بعنصر', url: '/section/cat-entry').encode(),
              ],
            }),
            AdminDoc('p-live', {
              'slug': 'live-page',
              'titleAr': 'صفحة نشطة',
              'visible': true,
              'order': 1,
            }),
          ],
          'categories': const [
            AdminDoc('c-entry', {'slug': 'cat-entry', 'nameAr': 'قسم بعنصر', 'visible': true, 'order': 0}),
          ],
          'entries': [
            AdminDoc('e-live', {
              'titleAr': 'عنصر نشط',
              'categoryId': 'c-entry',
              'visible': true,
              'order': 0,
            }),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('pages'), repo: repo, now: () => now),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('صفحة رئيسية للمعاينة'));
      await tester.pumpAndSettle();

      final editor = tester.widget<DocEditor>(find.byType(DocEditor));
      expect(editor.previewPageSlugs, containsAll(['host-page', 'live-page']));
      expect(editor.previewCategorySlugs, isNull);

      await tester.tap(find.byKey(const Key('editor-preview-top')));
      await tester.pumpAndSettle();

      expect(find.byType(PagePreviewScreen), findsOneWidget);
      expect(find.text('قسم بعنصر'), findsOneWidget);
    });

    testWidgets('CollectionListScreen leaves both preview slug sets null when reading pages fails', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 12, 16, 12);
      final repo = _FailGetActiveOnceBackend(
        failCollections: const {'pages'},
        initialCollections: {
          'pages': [
            AdminDoc('p-host', {
              'slug': 'host-page',
              'titleAr': 'صفحة رئيسية للمعاينة',
              'visible': true,
              'order': 0,
            }),
          ],
          'categories': const [
            AdminDoc('c-entry', {'slug': 'cat-entry', 'nameAr': 'قسم بعنصر', 'visible': true, 'order': 0}),
          ],
          'entries': const [
            AdminDoc('e-live', {'titleAr': 'عنصر نشط', 'categoryId': 'c-entry', 'visible': true, 'order': 0}),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('pages'), repo: repo, now: () => now),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('صفحة رئيسية للمعاينة'));
      await tester.pumpAndSettle();

      final editor = tester.widget<DocEditor>(find.byType(DocEditor));
      expect(editor.previewPageSlugs, isNull);
      expect(editor.previewCategorySlugs, isNull);
    });

    testWidgets(
        'DocEditor._openPagePreview applies staged PresetOption.hideMeetings, honors editor clock, and explains paused meetings block',
        (tester) async {
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 4, 8, 12);
      final stagedPreset = SeasonPreset(
        seasonId: 'holy_week_2026',
        seasonKey: 'holy_week',
        startsAt: now.subtract(const Duration(days: 1)),
        endsAt: now.add(const Duration(days: 3)),
        options: const [PresetOption.hideMeetings],
        isStaged: true,
      );
      final rawFeatures = const FeatureSettings().withSeasonPreset(stagedPreset);
      final pageDef = _col('pages');
      final initialData = <String, dynamic>{
        'slug': 'holy-week-guide',
        'titleAr': 'دليل أسبوع الآلام',
        'visible': true,
        'startsAt': now.add(const Duration(days: 1)),
        'blocks': [
          const PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة ظاهرة للمصلين').encode(),
          const PageBlock(type: BlockTypes.button, textAr: 'اجتماع الشباب', url: '/church-education').encode(),
        ],
      };

      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'تعديل صفحة',
          fields: pageDef.fields,
          def: pageDef,
          docId: 'p-hw',
          data: initialData,
          features: rawFeatures,
          now: () => now,
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('editor-preview-top')));
      await tester.pumpAndSettle();

      expect(find.byType(PagePreviewScreen), findsOneWidget);
      expect(find.byKey(const Key('preview-scheduled-badge')), findsOneWidget);
      expect(find.byKey(const Key('preview-hidden-blocks-badge')), findsOneWidget);
      expect(find.byKey(const Key('preview-hidden-blocks-panel')), findsNothing);
      expect(find.text('فقرة ظاهرة للمصلين'), findsOneWidget);
      expect(find.text('اجتماع الشباب'), findsNothing);

      await tester.tap(find.byKey(const Key('preview-hidden-blocks-badge')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('preview-hidden-blocks-panel')), findsOneWidget);
      expect(find.textContaining('2. زر — اجتماع الشباب'), findsOneWidget);
      expect(find.text('قسم الاجتماعات متوقف مؤقتًا بسبب الموسم الحالي'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PagePreviewScreen shows preview-custom-pages-off-badge only when Sections.customPages is off',
        (tester) async {
      const page = CustomPage(
        id: 'p-off',
        slug: 'custom-off-test',
        titleAr: 'صفحة اختبار',
        visible: true,
        blocks: [PageBlock(type: BlockTypes.paragraph, textAr: 'نص')],
      );

      await tester.pumpWidget(adminTestApp(
        const PagePreviewScreen(
          key: ValueKey('pages-off'),
          page: page,
          features: FeatureSettings(sections: {Sections.customPages: false}),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('preview-custom-pages-off-badge')), findsOneWidget);
      expect(find.text('الصفحات المخصصة متوقفة في الإعدادات'), findsOneWidget);

      await tester.pumpWidget(adminTestApp(
        const PagePreviewScreen(
          key: ValueKey('pages-on'),
          page: page,
          features: FeatureSettings(sections: {Sections.customPages: true}),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('preview-custom-pages-off-badge')), findsNothing);
    });

    testWidgets(
        'PagePreviewScreen expands hidden blocks with Western numerals, empty-caption fallback, and Arabic reasons at 390px and 1366px RTL',
        (tester) async {
      const allHiddenPage = CustomPage(
        id: 'p-all-hidden',
        slug: 'all-hidden',
        titleAr: 'صفحة فقرات مخفية',
        visible: true,
        blocks: [
          PageBlock(type: BlockTypes.image, url: 'https://example.org/banner.jpg'),
          PageBlock(type: BlockTypes.button, textAr: 'زر الأنشطة', url: '/church-activities'),
          PageBlock(type: BlockTypes.link, textAr: 'صفحة محذوفة', url: '/page/gone-page'),
          PageBlock(type: BlockTypes.link, textAr: 'قسم فارغ', url: '/section/empty-sec'),
        ],
      );
      const features = FeatureSettings(
        sections: {
          Sections.media: false,
          Sections.activities: false,
        },
      );

      for (final size in const [Size(390, 844), Size(1366, 900)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(adminTestApp(
          PagePreviewScreen(
            key: ValueKey('hidden-panel-${size.width.toInt()}'),
            page: allHiddenPage,
            features: features,
            pageSlugs: const {'other-page'},
            categorySlugs: const {'other-sec'},
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('preview-custom-pages-off-badge')), findsNothing);
        expect(find.byKey(const Key('preview-empty-content')), findsOneWidget);
        expect(find.byKey(const Key('preview-hidden-blocks-badge')), findsOneWidget);
        expect(find.byKey(const Key('preview-hidden-blocks-panel')), findsNothing);
        expect(find.text('زر الأنشطة'), findsNothing);

        await tester.tap(find.byKey(const Key('preview-hidden-blocks-badge')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('preview-hidden-blocks-panel')), findsOneWidget);
        expect(find.byKey(const Key('preview-empty-content')), findsOneWidget);
        expect(find.text('1. صورة (رابط)'), findsOneWidget);
        expect(find.text('الصور متوقفة من إعدادات الموقع'), findsOneWidget);
        expect(find.text('2. زر — زر الأنشطة'), findsOneWidget);
        expect(find.text('القسم الذي يشير إليه الرابط متوقف من إعدادات الموقع'), findsOneWidget);
        expect(find.text('3. رابط نصي — صفحة محذوفة'), findsOneWidget);
        expect(find.text('الصفحة المشار إليها غير موجودة أو مخفية أو خارج موعد عرضها'), findsOneWidget);
        expect(find.text('4. رابط نصي — قسم فارغ'), findsOneWidget);
        expect(find.text('القسم المشار إليه غير موجود أو مخفي أو بدون محتوى ظاهر'), findsOneWidget);
        expect(tester.takeException(), isNull, reason: 'No overflow at ${size.width}x${size.height}');

        // Collapse again.
        await tester.tap(find.byKey(const Key('preview-hidden-blocks-badge')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('preview-hidden-blocks-panel')), findsNothing);
      }
    });
  });

  group('P18-6a review hardening — cascade rollback, selective restore, undo capacity & paragraph save', () {
    testWidgets('multi-chunk (>400) category delete rolls back committed chunk when later chunk fails', (tester) async {
      final repo = _FailOnSecondBatchBackend(initialCollections: {
        'categories': [AdminDoc('c1', {'nameAr': 'قسم كبير', 'slug': 'big', 'visible': true})],
        'entries': [
          for (var i = 0; i < 405; i++)
            AdminDoc('e$i', {'titleAr': 'عنصر $i', 'categoryId': 'c1', 'visible': true}),
        ],
      });
      final messengerKey = GlobalKey<ScaffoldMessengerState>();
      final undo = SoftDeleteUndo(isMounted: () => true, onChanged: () {});
      addTearDown(undo.dispose);

      await tester.pumpWidget(adminTestApp(
        ScaffoldMessenger(key: messengerKey, child: const Scaffold(body: SizedBox.shrink())),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      final extraUpdates = {for (var i = 0; i < 405; i++) ('entries', 'e$i'): {'visible': false}};
      final rollback = {
        ('categories', 'c1'): {'deletedAt': null, 'visible': true},
        for (var i = 0; i < 405; i++) ('entries', 'e$i'): {'visible': true},
      };
      await undo.deleteBatch(
        repo: repo,
        collection: 'categories',
        items: const [(doc: AdminDoc('c1', {'nameAr': 'قسم كبير', 'visible': true}), title: 'قسم كبير')],
        messenger: messengerKey.currentState!,
        failedMsg: 'Failed: {e}',
        undoLabel: 'Undo',
        undoAllLabel: 'Undo all',
        extraUpdates: extraUpdates,
        rollbackById: {'c1': rollback},
        docPatch: (_, now) => {'deletedAt': now, 'visible': false},
      );
      await tester.pumpAndSettle();

      final allEntriesVisible = repo.collections['entries']!.every((e) => e.data['visible'] == true);
      final catActive = !isSoftDeleted(repo.collections['categories']!.first.data);
      expect({'allEntriesVisible': allEntriesVisible, 'catActive': catActive, 'pending': undo.hasPending},
          {'allEntriesVisible': true, 'catActive': true, 'pending': false});
    });

    testWidgets('hidden category Undo keeps visible:false and trash restore keeps pre-hidden entries hidden',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(initialCollections: {
        'categories': [AdminDoc('c-hid', {'nameAr': 'قسم مخفي', 'slug': 'hid', 'visible': false, 'order': 0})],
        'entries': [
          AdminDoc('e-vis', {'titleAr': 'عنصر ظاهر', 'categoryId': 'c-hid', 'visible': true, 'order': 0}),
          AdminDoc('e-pre', {'titleAr': 'عنصر مخفي مسبقًا', 'categoryId': 'c-hid', 'visible': false, 'order': 1}),
        ],
        'pages': [],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('categories'), repo: repo),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      // 1) Delete hidden category and tap Undo -> category stays visible:false.
      await tester.tap(find.byKey(const ValueKey('delete-c-hid')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: find.byKey(const Key('deleteCategoryDialog')), matching: find.byType(FilledButton)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      final catAfterUndo = repo.collections['categories']!.first.data['visible'];

      // 2) Delete again, let Undo expire, restore from Trash -> only e-vis restored, e-pre stays hidden.
      await tester.tap(find.byKey(const ValueKey('delete-c-hid')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: find.byKey(const Key('deleteCategoryDialog')), matching: find.byType(FilledButton)),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 12));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('restore-categories-c-hid')));
      await tester.pumpAndSettle();

      final entries = repo.collections['entries']!;
      expect({
        'catAfterUndoVisible': catAfterUndo,
        'eVisRestored': entries.firstWhere((e) => e.id == 'e-vis').data['visible'],
        'ePreStillHidden': entries.firstWhere((e) => e.id == 'e-pre').data['visible'],
      }, {
        'catAfterUndoVisible': false,
        'eVisRestored': true,
        'ePreStillHidden': false,
      });
    });

    testWidgets('category trash restore stays retryable when entry recovery fails', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final deletedAt = DateTime.now().toUtc().subtract(const Duration(days: 1));
      final repo = TestAdminBackend(initialCollections: {
        'categories': [
          AdminDoc('c1', {
            'nameAr': 'قسم',
            'slug': 'sec',
            'visible': false,
            'deletedAt': deletedAt,
            'updatedAt': deletedAt,
          }),
        ],
        'entries': [
          AdminDoc('e1', {'titleAr': 'عنصر', 'categoryId': 'c1', 'visible': false, 'updatedAt': deletedAt}),
        ],
        'pages': const [],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('categories'), repo: repo),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();

      repo.failUpdate = true;
      await tester.tap(find.byKey(const ValueKey('restore-categories-c1')));
      await tester.pumpAndSettle();
      final stillInTrash = isSoftDeleted(repo.collections['categories']!.first.data) &&
          find.byKey(const ValueKey('restore-categories-c1')).evaluate().isNotEmpty;

      repo.failUpdate = false;
      await tester.tap(find.byKey(const ValueKey('restore-categories-c1')));
      await tester.pumpAndSettle();

      expect({
        'stillInTrashAfterFailure': stillInTrash,
        'catRestoredOnRetry': !isSoftDeleted(repo.collections['categories']!.first.data),
        'entryRestoredOnRetry': repo.collections['entries']!.first.data['visible'] == true,
      }, {
        'stillInTrashAfterFailure': true,
        'catRestoredOnRetry': true,
        'entryRestoredOnRetry': true,
      });
    });

    testWidgets('DocEditor saves complete paragraph and image blocks without requiring blocks.url', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      final pagesDef = _col('pages');
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'Edit page',
          fields: pagesDef.fields,
          def: pagesDef,
          docExists: false,
          popOnSave: false,
          data: {
            'slug': 'valid-para-img',
            'titleAr': 'صفحة صالحة',
            'blocks': [
              const PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة نصية كاملة').toMap(),
              const PageBlock(type: BlockTypes.image, url: 'https://example.org/pic.jpg', textAr: 'صورة').toMap(),
            ],
          },
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'صفحة صالحة محدثة');
      await tester.pumpAndSettle();
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect({
        'savedNonNull': saved != null,
        'docValid': saved != null && validateDocument(pagesDef, saved!) == null,
      }, {
        'savedNonNull': true,
        'docValid': true,
      });
    });

    testWidgets('adding a replacement block at 20-block capacity expires pending Undo and caps count at 20',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final pagesDef = _col('pages');
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'Edit page',
          fields: pagesDef.fields,
          def: pagesDef,
          popOnSave: false,
          data: {
            'slug': 'cap-blocks',
            'titleAr': 'صفحة ممتلئة',
            'blocks': [
              for (var i = 0; i < pageMaxBlocks; i++)
                PageBlock(type: BlockTypes.paragraph, textAr: 'فقرة $i').toMap(),
            ],
          },
          onSave: (_) async {},
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.textContaining('فقرة 0').first);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Remove').first);
      await tester.tap(find.text('Remove').first);
      await tester.pumpAndSettle();
      final undoShown = find.text('Undo').evaluate().isNotEmpty;

      final addBtn = find.text('Add block (19/20)');
      await tester.ensureVisible(addBtn);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();

      expect({
        'undoShownBeforeAdd': undoShown,
        'undoDismissedAfterAdd': find.text('Undo').evaluate().isEmpty,
        'cappedAt20': find.text('Add block (20/20)').evaluate().isNotEmpty,
      }, {
        'undoShownBeforeAdd': true,
        'undoDismissedAfterAdd': true,
        'cappedAt20': true,
      });
    });
  });

  group('allowMediaPath — DocEditor media URLs', () {
    testWidgets('DocEditor saves churchInfoDoc edits when heroImageUrl is /media/... with FieldGroup.hero collapsed',
        (tester) async {
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: churchInfoDoc.labelAr,
          fields: churchInfoDoc.fields,
          popOnSave: false,
          data: const {
            'nameAr': 'كنيسة تجريبية',
            'nameEn': 'Test Church',
            'addressAr': 'العصافرة',
            'heroImageUrl': '/media/hero/banner.webp',
          },
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-addressAr')), 'العصافرة قبلي');
      await tester.pumpAndSettle();
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect({
        'savedAddress': saved?['addressAr'],
        'hasErrorSummary': find.byKey(const Key('editor-error-summary')).evaluate().isNotEmpty,
      }, {
        'savedAddress': 'العصافرة قبلي',
        'hasErrorSummary': false,
      });
    });

    testWidgets('DocEditor normalizes first-party heroImageUrl on save and shows media URL hint', (tester) async {
      tester.view.physicalSize = const Size(1366, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: churchInfoDoc.labelAr,
          fields: churchInfoDoc.fields,
          popOnSave: false,
          data: const {
            'nameAr': 'كنيسة تجريبية',
            'nameEn': 'Test Church',
            'addressAr': 'العصافرة',
            'heroImageUrl': '',
          },
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final heroHeader = find.text(adminStrings['groupHero']![0]);
      await tester.ensureVisible(heroHeader);
      await tester.tap(heroHeader);
      await tester.pumpAndSettle();

      final heroFieldFinder = find.byKey(const ValueKey('field-heroImageUrl'));
      final field = tester.widget<TextField>(
        find.descendant(of: heroFieldFinder, matching: find.byType(TextField)),
      );
      await tester.enterText(heroFieldFinder, 'https://maximos-domadios-church.web.app/media/hero/banner.webp');
      await tester.pumpAndSettle();
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect({
        'hintText': field.decoration?.hintText,
        'savedHero': saved?['heroImageUrl'],
      }, {
        'hintText': '/media/… · https://…',
        'savedHero': '/media/hero/banner.webp',
      });
    });

    for (final width in [390.0, 1366.0]) {
      testWidgets('DocEditor saves custom page with /media image block in Arabic RTL at ${width.toInt()}px',
          (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Map<String, dynamic>? saved;
        final pagesDef = _col('pages');
        await tester.pumpWidget(adminTestApp(
          DocEditor(
            title: 'تعديل الصفحة',
            fields: pagesDef.fields,
            def: pagesDef,
            popOnSave: false,
            data: {
              'slug': 'media-image-page',
              'titleAr': 'صفحة بصورة داخلية',
              'blocks': [
                const PageBlock(
                  type: BlockTypes.image,
                  url: '/media/pages/old.webp',
                  textAr: 'صورة الكنيسة',
                ).toMap(),
              ],
            },
            onSave: (d) async => saved = d,
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        final imgUrlField = find.byKey(const ValueKey('field-imageUrl'));
        await tester.ensureVisible(imgUrlField);
        await tester.enterText(imgUrlField, '/media/pages/photo.webp');
        await tester.pumpAndSettle();
        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        final blocks = saved?['blocks'] as List?;
        final decoded = blocks != null && blocks.isNotEmpty ? PageBlock.fromStored(blocks.first) : null;
        expect({
          'exception': tester.takeException(),
          'hasErrorSummary': find.byKey(const Key('editor-error-summary')).evaluate().isNotEmpty,
          'savedUrl': decoded?.url,
        }, {
          'exception': null,
          'hasErrorSummary': false,
          'savedUrl': '/media/pages/photo.webp',
        });
      });
    }
    testWidgets(
      'failed child recovery stays reachable via persistent Retry button after reload and succeeds on retry',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deletedAt = DateTime.utc(2026, 12, 20, 12, 0, 0);
        await CategoryTrashManifestStore(now: () => deletedAt).save(
          'c1',
          hiddenEntryIds: const ['e1'],
          unlinkedPageIds: const ['p1'],
          deletedAt: deletedAt,
        );

        final repo = _FailPageSaveDocsFreshOnceBackend(initialCollections: {
          'categories': [
            AdminDoc('c1', {
              'nameAr': 'قسم الرحلات',
              'slug': 'trips',
              'visible': false,
              'order': 0,
              'deletedAt': deletedAt,
            }),
          ],
          'entries': [
            AdminDoc('e1', {'titleAr': 'رحلة ١', 'categoryId': 'c1', 'visible': false, 'order': 0}),
          ],
          'pages': [
            AdminDoc('p1', {
              'titleAr': 'صفحة ١',
              'slug': 'p1',
              'placement': PagePlacements.link,
              'categoryId': '',
              'visible': true,
              'order': 0,
            }),
          ],
        });

        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(key: const ValueKey('retry-first'), def: _col('categories'), repo: repo),
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('filter-deleted')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('restore-categories-c1')));
        await tester.pumpAndSettle();

        // Parent restored & entry restored, page transaction failed -> Retry action shown & manifest retained.
        expect(isSoftDeleted(repo.collections['categories']!.first.data), isFalse);
        expect(repo.collections['entries']!.first.data['visible'], isTrue);
        expect(repo.collections['pages']!.first.data['placement'], PagePlacements.link);
        expect(find.text('Retry'), findsOneWidget);

        // Simulate full reload: active category card still exposes the persistent Retry recovery button.
        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(key: const ValueKey('retry-after-reload'), def: _col('categories'), repo: repo),
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();

        final retryBtn = find.byKey(const ValueKey('retryCategoryRestore-c1'));
        expect(retryBtn, findsOneWidget);
        await tester.tap(retryBtn);
        await tester.pumpAndSettle();

        expect(repo.collections['pages']!.first.data['placement'], PagePlacements.section);
        expect(repo.collections['pages']!.first.data['categoryId'], 'c1');
        expect(find.byKey(const ValueKey('retryCategoryRestore-c1')), findsNothing);
        final afterRetry = await CategoryTrashManifestStore(now: () => deletedAt).load('c1');
        expect(afterRetry.hiddenEntryIds, isNull);
        expect(afterRetry.unlinkedPageIds, isNull);
      },
    );

    testWidgets(
      'stale local manifest from an earlier deletion is ignored on restore and falls back to timestamp heuristic',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final firstDeleteAt = DateTime.utc(2026, 12, 20, 10, 0, 0);
        final secondDeleteAt = DateTime.utc(2026, 12, 20, 12, 0, 0);
        // Browser A still holds an old manifest from the first deletion listing e-manual.
        await CategoryTrashManifestStore(now: () => firstDeleteAt).save(
          'c1',
          hiddenEntryIds: const ['e-manual'],
          unlinkedPageIds: const ['p-old'],
          deletedAt: firstDeleteAt,
        );

        final repo = TestAdminBackend(initialCollections: {
          'categories': [
            AdminDoc(
              'c1',
              {
                'nameAr': 'قسم الرحلات',
                'slug': 'trips',
                'visible': false,
                'order': 0,
                'deletedAt': secondDeleteAt,
                'updatedAt': secondDeleteAt,
              },
            ),
          ],
          'entries': [
            // Manually hidden 10 minutes before the second deletion -> must stay hidden!
            AdminDoc(
              'e-manual',
              {
                'titleAr': 'مخفي يدويًا',
                'categoryId': 'c1',
                'visible': false,
                'order': 0,
                'updatedAt': secondDeleteAt.subtract(const Duration(minutes: 10)),
              },
            ),
            // Hidden by Browser B's second deletion -> restored via ±5s fallback!
            AdminDoc(
              'e-second',
              {
                'titleAr': 'مخفي بالحذف الثاني',
                'categoryId': 'c1',
                'visible': false,
                'order': 1,
                'updatedAt': secondDeleteAt,
              },
            ),
          ],
          'pages': [
            AdminDoc('p-old', {
              'titleAr': 'صفحة قديمة',
              'slug': 'p-old',
              'placement': PagePlacements.link,
              'categoryId': '',
              'visible': true,
              'order': 0,
            }),
          ],
        });

        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(def: _col('categories'), repo: repo),
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('filter-deleted')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('restore-categories-c1')));
        await tester.pumpAndSettle();

        final entriesById = {for (final e in repo.collections['entries']!) e.id: e.data};
        expect(entriesById['e-manual']!['visible'], isFalse);
        expect(entriesById['e-second']!['visible'], isTrue);
        expect(repo.collections['pages']!.first.data['placement'], PagePlacements.link);
      },
    );

    testWidgets(
      'page reassigned concurrently during parent category restore is not overwritten by atomic saveDocsFresh',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final deletedAt = DateTime.utc(2026, 12, 20, 12, 0, 0);
        await CategoryTrashManifestStore(now: () => deletedAt).save(
          'c1',
          hiddenEntryIds: const [],
          unlinkedPageIds: const ['p-raced'],
          deletedAt: deletedAt,
        );

        final repo = _ReassignPageDuringParentRestoreBackend(initialCollections: {
          'categories': [
            AdminDoc('c1', {
              'nameAr': 'قسم الرحلات',
              'slug': 'trips',
              'visible': false,
              'order': 0,
              'deletedAt': deletedAt,
            }),
          ],
          'entries': const [],
          'pages': [
            AdminDoc('p-raced', {
              'titleAr': 'صفحة متنافسة',
              'slug': 'p-raced',
              'placement': PagePlacements.link,
              'categoryId': '',
              'visible': true,
              'order': 0,
            }),
          ],
        });

        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(def: _col('categories'), repo: repo),
          locale: const Locale('en'),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('filter-deleted')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('restore-categories-c1')));
        await tester.pumpAndSettle();

        // Concurrent reassignment to c-other during parent restore must win.
        expect(repo.collections['pages']!.first.data['placement'], PagePlacements.section);
        expect(repo.collections['pages']!.first.data['categoryId'], 'c-other');
      },
    );
  });

  group('Gate admin Open on site on schedule, non-empty section, and feature toggles', () {
    test('itemPublicPathFor gates pages on schedule and customPages toggle, and categories on non-empty and customSections toggle', () {
      final now = DateTime.utc(2026, 12, 30, 12, 0);
      final pagesDef = _col('pages');
      final catsDef = _col('categories');
      final meetingsDef = _col('meetings');
      final facilitiesDef = _col('facilities');
      const allOn = FeatureSettings();
      const pagesOff = FeatureSettings(sections: {Sections.customPages: false});
      const sectionsOff = FeatureSettings(sections: {Sections.customSections: false});

      final results = {
        'pageFuture': itemPublicPathFor(
          pagesDef,
          'p-future',
          {'slug': 'future-page', 'visible': true, 'startsAt': now.add(const Duration(hours: 2))},
          english: false,
          features: allOn,
          nowUtc: now,
        ),
        'pageExpired': itemPublicPathFor(
          pagesDef,
          'p-expired',
          {'slug': 'expired-page', 'visible': true, 'endsAt': now.subtract(const Duration(minutes: 1))},
          english: false,
          features: allOn,
          nowUtc: now,
        ),
        'pageActiveAr': itemPublicPathFor(
          pagesDef,
          'p-active',
          {
            'slug': 'active-page',
            'visible': true,
            'startsAt': now.subtract(const Duration(hours: 1)),
            'endsAt': now.add(const Duration(hours: 1)),
          },
          english: false,
          features: allOn,
          nowUtc: now,
        ),
        'pageActiveEn': itemPublicPathFor(
          pagesDef,
          'p-active',
          {
            'slug': 'active-page',
            'visible': true,
            'startsAt': now.subtract(const Duration(hours: 1)),
            'endsAt': now.add(const Duration(hours: 1)),
          },
          english: true,
          features: allOn,
          nowUtc: now,
        ),
        'pageToggleOff': itemPublicPathFor(
          pagesDef,
          'p-active',
          {'slug': 'active-page', 'visible': true},
          english: false,
          features: pagesOff,
          nowUtc: now,
        ),
        'catEmpty': itemPublicPathFor(
          catsDef,
          'c-empty',
          {'slug': 'empty-sec', 'visible': true},
          english: false,
          features: allOn,
          isEmptyCategory: true,
          nowUtc: now,
        ),
        'catNonEmptyAr': itemPublicPathFor(
          catsDef,
          'c-live',
          {'slug': 'live-sec', 'visible': true},
          english: false,
          features: allOn,
          isEmptyCategory: false,
          nowUtc: now,
        ),
        'catNonEmptyEn': itemPublicPathFor(
          catsDef,
          'c-live',
          {'slug': 'live-sec', 'visible': true},
          english: true,
          features: allOn,
          isEmptyCategory: false,
          nowUtc: now,
        ),
        'catToggleOff': itemPublicPathFor(
          catsDef,
          'c-live',
          {'slug': 'live-sec', 'visible': true},
          english: false,
          features: sectionsOff,
          isEmptyCategory: false,
          nowUtc: now,
        ),
        'builtInMeeting': itemPublicPathFor(
          meetingsDef,
          'm1',
          const {'detailsEnabled': true},
          english: true,
          features: pagesOff,
          isEmptyCategory: true,
          nowUtc: now,
        ),
        'builtInFacility': itemPublicPathFor(
          facilitiesDef,
          'f1',
          const {'detailsEnabled': true, 'descAr': 'وصف'},
          english: false,
          features: sectionsOff,
          nowUtc: now,
        ),
      };

      expect(results, {
        'pageFuture': null,
        'pageExpired': null,
        'pageActiveAr': '/page/active-page',
        'pageActiveEn': '/page/active-page?lang=en',
        'pageToggleOff': null,
        'catEmpty': null,
        'catNonEmptyAr': '/section/live-sec',
        'catNonEmptyEn': '/section/live-sec?lang=en',
        'catToggleOff': null,
        'builtInMeeting': '/church-education/m1?lang=en',
        'builtInFacility': '/public-services/f1',
      });
    });

    testWidgets('pages list hides Open on site for scheduled/expired pages while keeping in-editor Preview accessible',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 12, 30, 12, 0);
      final repo = TestAdminBackend(initialCollections: {
        'pages': [
          AdminDoc('p-active', {
            'titleAr': 'صفحة نشطة',
            'slug': 'active-page',
            'visible': true,
            'startsAt': now.subtract(const Duration(hours: 1)),
            'endsAt': now.add(const Duration(hours: 1)),
            'order': 0,
          }),
          AdminDoc('p-future', {
            'titleAr': 'صفحة مجدولة',
            'slug': 'future-page',
            'visible': true,
            'startsAt': now.add(const Duration(days: 2)),
            'blocks': [const PageBlock(type: BlockTypes.paragraph, textAr: 'محتوى مجدول').encode()],
            'order': 1,
          }),
          AdminDoc('p-expired', {
            'titleAr': 'صفحة منتهية',
            'slug': 'expired-page',
            'visible': true,
            'endsAt': now.subtract(const Duration(hours: 2)),
            'order': 2,
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('pages'), repo: repo, now: () => now),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect({
        'activeHasOpen': find.byKey(const ValueKey('openItem-p-active')).evaluate().isNotEmpty,
        'futureHasOpen': find.byKey(const ValueKey('openItem-p-future')).evaluate().isNotEmpty,
        'expiredHasOpen': find.byKey(const ValueKey('openItem-p-expired')).evaluate().isNotEmpty,
      }, {
        'activeHasOpen': true,
        'futureHasOpen': false,
        'expiredHasOpen': false,
      });

      // Tapping the future-scheduled page still opens DocEditor and exposes in-editor Preview.
      await tester.tap(find.text('صفحة مجدولة'));
      await tester.pumpAndSettle();

      final previewBtn = find.text(adminStrings['previewPage']![1]);
      expect(previewBtn, findsAtLeastNWidgets(1));
      await tester.ensureVisible(previewBtn.first);
      await tester.tap(previewBtn.first);
      await tester.pumpAndSettle();

      expect(find.byType(PagePreviewScreen), findsOneWidget);
      expect(find.byKey(const Key('preview-scheduled-badge')), findsOneWidget);
    });

    testWidgets('pages list hides Open on site when customPages section toggle is disabled', (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 12, 30, 12, 0);
      final repo = TestAdminBackend(
        initialCollections: {
          'pages': [
            AdminDoc('p-live', {
              'titleAr': 'صفحة متاحة',
              'slug': 'live-page',
              'visible': true,
              'order': 0,
            }),
          ],
        },
        initialDocs: {
          'settings/features': {
            'sections': {Sections.customPages: false},
          },
        },
      );

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('pages'), repo: repo, now: () => now),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('openItem-p-live')), findsNothing);
    });

    testWidgets('categories list hides Open on site for empty sections and when customSections toggle is disabled',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 12, 30, 12, 0);
      final repo = TestAdminBackend(initialCollections: {
        'categories': const [
          AdminDoc('c-nonempty', {'nameAr': 'قسم به عناصر', 'slug': 'has-items', 'visible': true, 'order': 0}),
          AdminDoc('c-empty', {'nameAr': 'قسم فارغ', 'slug': 'empty-sec', 'visible': true, 'order': 1}),
        ],
        'entries': const [
          AdminDoc('e1', {'titleAr': 'عنصر ظاهر', 'categoryId': 'c-nonempty', 'visible': true, 'order': 0}),
        ],
        'pages': const [],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('categories'), repo: repo, now: () => now),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect({
        'nonEmptyHasOpen': find.byKey(const ValueKey('openItem-c-nonempty')).evaluate().isNotEmpty,
        'emptyHasOpen': find.byKey(const ValueKey('openItem-c-empty')).evaluate().isNotEmpty,
      }, {
        'nonEmptyHasOpen': true,
        'emptyHasOpen': false,
      });

      // Now disable Sections.customSections -> even the non-empty section hides Open on site.
      final repoDisabled = TestAdminBackend(
        initialCollections: repo.collections,
        initialDocs: {
          'settings/features': {
            'sections': {Sections.customSections: false},
          },
        },
      );

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(
          key: const ValueKey('cats-disabled'),
          def: _col('categories'),
          repo: repoDisabled,
          now: () => now,
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('openItem-c-nonempty')), findsNothing);
      expect(find.byKey(const ValueKey('openItem-c-empty')), findsNothing);
    });

    testWidgets(
        'categories list does not hide Open on site when entries snapshot is truncated, and hides empty sections after loading all items',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 12, 30, 12, 0);
      // 200 entries fill the initial _activeLimit for c-first; c-late's only live
      // entry is the 201st doc and falls outside the initial snapshot.
      final entries = [
        for (var i = 0; i < 200; i++)
          AdminDoc('e-$i', {'titleAr': 'عنصر $i', 'categoryId': 'c-first', 'visible': true, 'order': i}),
        const AdminDoc('e-200', {'titleAr': 'عنصر متأخر', 'categoryId': 'c-late', 'visible': true, 'order': 200}),
      ];
      final repo = TestAdminBackend(initialCollections: {
        'categories': const [
          AdminDoc('c-first', {'nameAr': 'قسم أول', 'slug': 'first-sec', 'visible': true, 'order': 0}),
          AdminDoc('c-late', {'nameAr': 'قسم لاحق', 'slug': 'late-sec', 'visible': true, 'order': 1}),
          AdminDoc('c-empty', {'nameAr': 'قسم فارغ', 'slug': 'empty-sec', 'visible': true, 'order': 2}),
        ],
        'entries': entries,
        'pages': const [],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('categories'), repo: repo, now: () => now),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      // While entries are truncated at 200, c-late must NOT lose Open on site.
      expect(find.byKey(const ValueKey('openItem-c-late'), skipOffstage: false), findsOneWidget);
      expect(find.byKey(const Key('collection-load-more'), skipOffstage: false), findsOneWidget);

      // Load more -> _activeLimit becomes 400, so all 201 entries are loaded.
      final loadMore = find.byKey(const Key('collection-load-more'));
      await tester.dragUntilVisible(loadMore, find.byType(CustomScrollView).first, const Offset(0, -1200));
      await tester.tap(loadMore);
      await tester.pumpAndSettle();

      // Now child snapshots are complete: c-late keeps Open on site, c-empty hides it.
      expect(find.byKey(const ValueKey('openItem-c-late'), skipOffstage: false), findsOneWidget);
      expect(find.byKey(const ValueKey('openItem-c-empty'), skipOffstage: false), findsNothing);
    });

    testWidgets(
        'categories list does not hide Open on site when pages snapshot is truncated and customPages is enabled, but still hides empty categories when customPages is disabled',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 12, 30, 12, 0);
      final pages = [
        for (var i = 0; i < 200; i++)
          AdminDoc('p-$i', {
            'titleAr': 'صفحة $i',
            'slug': 'page-$i',
            'placement': PagePlacements.section,
            'categoryId': 'c-first',
            'visible': true,
            'order': i,
          }),
        const AdminDoc('p-200', {
          'titleAr': 'صفحة لاحقة',
          'slug': 'late-page',
          'placement': PagePlacements.section,
          'categoryId': 'c-late',
          'visible': true,
          'order': 200,
        }),
      ];
      final repo = TestAdminBackend(initialCollections: {
        'categories': const [
          AdminDoc('c-first', {'nameAr': 'قسم أول', 'slug': 'first-sec', 'visible': true, 'order': 0}),
          AdminDoc('c-late', {'nameAr': 'قسم لاحق', 'slug': 'late-sec', 'visible': true, 'order': 1}),
          AdminDoc('c-empty', {'nameAr': 'قسم فارغ', 'slug': 'empty-sec', 'visible': true, 'order': 2}),
        ],
        'entries': const [],
        'pages': pages,
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: _col('categories'), repo: repo, now: () => now),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      // Pages snapshot is truncated at 200 while customPages is enabled -> keep Open on site for c-late.
      expect(find.byKey(const ValueKey('openItem-c-late'), skipOffstage: false), findsOneWidget);

      // With customPages disabled, pages cannot populate a category and entries (0 < 200)
      // are complete, so c-empty is definitively empty and hides Open on site.
      final repoPagesOff = TestAdminBackend(
        initialCollections: repo.collections,
        initialDocs: {
          'settings/features': {
            'sections': {Sections.customPages: false},
          },
        },
      );
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(
          key: const ValueKey('cats-pages-off-truncated'),
          def: _col('categories'),
          repo: repoPagesOff,
          now: () => now,
        ),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('openItem-c-empty'), skipOffstage: false), findsNothing);
    });

    testWidgets(
      'CollectionListScreen passes linkTargetStatuses and preview slugs to entries editor and reuses _lastDocs',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2026, 12, 16, 12);
        var entriesReads = 0;
        final repo = _CountingGetActiveOnceBackend(
          onRead: (col) {
            if (col == 'entries') entriesReads++;
          },
          initialCollections: {
            'pages': [
              AdminDoc('p-live', {'slug': 'live-page', 'titleAr': 'صفحة نشطة', 'visible': true, 'order': 0}),
              AdminDoc('p-hidden', {'slug': 'hidden-page', 'titleAr': 'صفحة مخفية', 'visible': false, 'order': 1}),
              AdminDoc('p-sched', {
                'slug': 'sched-page',
                'titleAr': 'صفحة مجدولة',
                'visible': true,
                'startsAt': now.add(const Duration(hours: 2)),
                'order': 2,
              }),
              AdminDoc('p-exp', {
                'slug': 'exp-page',
                'titleAr': 'صفحة منتهية',
                'visible': true,
                'endsAt': now.subtract(const Duration(minutes: 10)),
                'order': 3,
              }),
            ],
            'categories': const [
              AdminDoc('c-live', {'slug': 'live-cat', 'nameAr': 'قسم نشط', 'visible': true, 'order': 0}),
              AdminDoc('c-empty', {'slug': 'empty-cat', 'nameAr': 'قسم فارغ', 'visible': true, 'order': 1}),
            ],
            'entries': [
              AdminDoc('e1', {
                'titleAr': 'عنصر للاختبار',
                'categoryId': 'c-live',
                'visible': true,
                'order': 0,
              }),
            ],
          },
          initialDocs: {
            'settings/features': {
              'sections': {Sections.schedule: false},
            },
          },
        );

        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(def: _col('entries'), repo: repo, now: () => now),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        entriesReads = 0;
        await tester.tap(find.text('عنصر للاختبار'));
        await tester.pumpAndSettle();

        // Uncapped entries screen reuses _lastDocs without extra getActiveOnce('entries').
        expect(entriesReads, 0);

        final editor = tester.widget<DocEditor>(find.byType(DocEditor));
        expect(editor.previewPageSlugs, {'live-page'});
        expect(editor.previewCategorySlugs, {'live-cat'});
        expect(editor.linkTargetStatuses['/page/live-page'], LinkTargetStatus.live);
        expect(editor.linkTargetStatuses['/page/hidden-page'], LinkTargetStatus.hidden);
        expect(editor.linkTargetStatuses['/page/sched-page'], LinkTargetStatus.scheduled);
        expect(editor.linkTargetStatuses['/page/exp-page'], LinkTargetStatus.expired);
        expect(editor.linkTargetStatuses['/section/live-cat'], LinkTargetStatus.live);
        expect(editor.linkTargetStatuses['/section/empty-cat'], LinkTargetStatus.emptySection);
        expect(editor.linkTargetStatuses['/mass-schedule'], LinkTargetStatus.disabledRoute);
        // Clean titles without raw (مخفي) concatenation in linkTargets.
        expect(
          editor.linkTargets.firstWhere((t) => t.$1 == '/page/hidden-page').$2,
          'صفحة مخفية',
        );
      },
    );

    testWidgets(
      'DocEditor._pickLink shows Arabic status badges while keeping unavailable targets selectable',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Map<String, dynamic>? saved;
        await tester.pumpWidget(adminTestApp(
          DocEditor(
            title: 'تعديل عنصر',
            def: _col('entries'),
            fields: _col('entries').fields,
            data: const {
              'titleAr': 'عنصر تجريبي',
              'categoryId': 'c1',
              'visible': true,
              'externalUrl': '',
            },
            dynamicChoices: const {
              'categories': [('c1', 'قسم 1')],
            },
            linkTargets: const [
              ('/page/live-p', 'صفحة نشطة'),
              ('/page/hidden-p', 'صفحة مخفية'),
              ('/page/sched-p', 'صفحة مجدولة'),
              ('/page/exp-p', 'صفحة منتهية'),
              ('/section/empty-c', 'قسم فارغ'),
              ('/mass-schedule', 'مواعيد القداسات'),
            ],
            linkTargetStatuses: const {
              '/page/live-p': LinkTargetStatus.live,
              '/page/hidden-p': LinkTargetStatus.hidden,
              '/page/sched-p': LinkTargetStatus.scheduled,
              '/page/exp-p': LinkTargetStatus.expired,
              '/section/empty-c': LinkTargetStatus.emptySection,
              '/mass-schedule': LinkTargetStatus.disabledRoute,
            },
            previewPageSlugs: const {'live-p'},
            previewCategorySlugs: const {},
            onSave: (d) async {
              saved = d;
            },
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // Expand Advanced group where externalUrl lives.
        await tester.ensureVisible(find.byKey(const ValueKey('group-advanced')));
        await tester.tap(find.byKey(const ValueKey('group-advanced')));
        await tester.pumpAndSettle();

        // Open link picker.
        await tester.ensureVisible(find.byKey(const ValueKey('linkPick-externalUrl')));
        await tester.tap(find.byKey(const ValueKey('linkPick-externalUrl')));
        await tester.pumpAndSettle();

        // Live target has no status badge; unavailable targets show everyday-Arabic badges.
        expect(find.byKey(const ValueKey('linkTargetStatus-/page/live-p')), findsNothing);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('linkTargetStatus-/page/hidden-p')),
            matching: find.text('مخفي'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('linkTargetStatus-/page/sched-p')),
            matching: find.text('مجدول'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('linkTargetStatus-/page/exp-p')),
            matching: find.text('منتهي'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('linkTargetStatus-/section/empty-c')),
            matching: find.text('قسم فارغ'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('linkTargetStatus-/mass-schedule')),
            matching: find.text('معطّل'),
          ),
          findsOneWidget,
        );

        // Selecting an unavailable target populates externalUrl and shows non-blocking inline warning.
        await tester.tap(find.byKey(const ValueKey('linkTarget-/page/sched-p')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('linkWarn-externalUrl')), findsOneWidget);
        expect(find.textContaining('مجدولة'), findsOneWidget);

        // External https:// URL clears the warning.
        await tester.enterText(find.byKey(const ValueKey('field-externalUrl')), 'https://example.com/info');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('linkWarn-externalUrl')), findsNothing);

        // BiDi marks, trailing slash, and query string still normalize and warn on unavailable target.
        await tester.enterText(
          find.byKey(const ValueKey('field-externalUrl')),
          '\u200E/page/hidden-p/?ref=1\u200F',
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('linkWarn-externalUrl')), findsOneWidget);
        expect(find.textContaining('مخفي'), findsOneWidget);

        // Warning is non-blocking: saving succeeds.
        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();
        expect(saved, isNotNull);
        expect(saved!['externalUrl'], '/page/hidden-p/?ref=1');
      },
    );

    testWidgets(
      'DocEditor shows non-blocking inline URL warning for pages.blocks button/link without blocking save',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Map<String, dynamic>? saved;
        await tester.pumpWidget(adminTestApp(
          DocEditor(
            title: 'تعديل صفحة',
            def: _col('pages'),
            fields: _col('pages').fields,
            data: {
              'titleAr': 'صفحة اختبار',
              'slug': 'test-page',
              'visible': true,
              'blocks': [
                const PageBlock(
                  type: BlockTypes.button,
                  textAr: 'اعرف المزيد',
                  url: '/section/empty-c',
                ).encode(),
              ],
            },
            linkTargets: const [
              ('/section/empty-c', 'قسم فارغ'),
              ('/page/live-p', 'صفحة نشطة'),
            ],
            linkTargetStatuses: const {
              '/section/empty-c': LinkTargetStatus.emptySection,
              '/page/live-p': LinkTargetStatus.live,
            },
            previewPageSlugs: const {'live-p'},
            previewCategorySlugs: const {},
            onSave: (d) async {
              saved = d;
            },
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        // First block row (row 0) is expanded by default; empty-section URL shows inline warning.
        expect(find.byKey(const ValueKey('linkWarn-url')), findsOneWidget);
        expect(find.textContaining('فارغ'), findsOneWidget);

        // Missing page URL shows missing-page inline warning.
        await tester.enterText(find.byKey(const ValueKey('field-url')), '/page/does-not-exist');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('linkWarn-url')), findsOneWidget);
        expect(find.textContaining('لا توجد صفحة منشورة'), findsOneWidget);

        // Live internal URL clears the warning.
        await tester.enterText(find.byKey(const ValueKey('field-url')), '/page/live-p');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('linkWarn-url')), findsNothing);

        // Switch to a missing/draft page target (dirty form) and verify save is not blocked.
        await tester.enterText(find.byKey(const ValueKey('field-url')), '/page/does-not-exist');
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('linkWarn-url')), findsOneWidget);

        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();
        expect(saved, isNotNull);
      },
    );

    testWidgets(
      'CollectionListScreen uses effectiveAt preset and excludes parent-blocked custom pages',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final now = DateTime.utc(2027, 4, 15, 12);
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
          initialCollections: {
            'pages': const [
              AdminDoc('p-meet', {
                'slug': 'meetings-guide',
                'titleAr': 'دليل الاجتماعات',
                'placement': PagePlacements.section,
                'categoryId': BuiltInSections.meetings,
                'visible': true,
                'order': 0,
              }),
              AdminDoc('p-cat-off', {
                'slug': 'cat-hidden-page',
                'titleAr': 'صفحة قسم مخفي',
                'placement': PagePlacements.section,
                'categoryId': 'c-hidden',
                'visible': true,
                'order': 1,
              }),
              AdminDoc('p-live', {
                'slug': 'live-page',
                'titleAr': 'صفحة نشطة',
                'visible': true,
                'order': 2,
              }),
            ],
            'categories': const [
              AdminDoc('c-live', {'slug': 'live-cat', 'nameAr': 'قسم نشط', 'visible': true, 'order': 0}),
              AdminDoc('c-hidden', {'slug': 'hidden-cat', 'nameAr': 'قسم مخفي', 'visible': false, 'order': 1}),
            ],
            'entries': const [
              AdminDoc('e1', {
                'titleAr': 'عنصر للمراجعة',
                'categoryId': 'c-live',
                'visible': true,
                'order': 0,
              }),
            ],
          },
          initialDocs: {
            'settings/features': {
              'sections': {
                Sections.meetings: true,
                Sections.customPages: true,
                Sections.customSections: true,
              },
              'seasonPreset': presetMap,
            },
          },
        );

        await tester.pumpWidget(adminTestApp(
          CollectionListScreen(def: _col('entries'), repo: repo, now: () => now),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();

        await tester.tap(find.text('عنصر للمراجعة'));
        await tester.pumpAndSettle();

        final editor = tester.widget<DocEditor>(find.byType(DocEditor));
        expect(editor.previewPageSlugs, {'live-page'});
        expect(editor.linkTargetStatuses['/page/meetings-guide'], LinkTargetStatus.disabledRoute);
        expect(editor.linkTargetStatuses['/page/cat-hidden-page'], LinkTargetStatus.hidden);
        expect(editor.linkTargetStatuses['/page/live-page'], LinkTargetStatus.live);
      },
    );

    testWidgets(
      'DocEditor resolves link warnings with _effectiveFeatures across unrelated stream edits and preset boundaries',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        var now = DateTime.utc(2027, 4, 15, 12, 0, 0);
        final preset = SeasonPreset(
          seasonId: 'hw',
          seasonKey: 'holy_week',
          appliedAt: DateTime.utc(2027, 4, 10),
          startsAt: DateTime.utc(2027, 4, 14),
          endsAt: DateTime.utc(2027, 4, 15, 12, 0, 1),
          options: const [PresetOption.hideMeetings],
          isStaged: true,
        );
        final features = FeatureSettings(
          sections: const {Sections.meetings: true, Sections.customPages: true},
          seasonPreset: preset,
        );
        final rawFeaturesDoc = {
          ...features.toMap(),
          'seasonPreset': preset.toMap(),
        };
        final featuresCtrl = StreamController<AdminDoc?>.broadcast();
        addTearDown(featuresCtrl.close);
        final repo = SilentOverviewBackend(
          initialDocs: {
            'settings/features': rawFeaturesDoc,
          },
          onWatchDoc: (path) => path == 'settings/features' ? featuresCtrl.stream : Stream.value(null),
        );

        await tester.pumpWidget(adminTestApp(
          DocEditor(
            title: 'تعديل عنصر',
            def: _col('entries'),
            fields: _col('entries').fields,
            data: const {
              'titleAr': 'عنصر',
              'categoryId': 'c1',
              'visible': true,
              'externalUrl': '/page/meetings-guide',
            },
            dynamicChoices: const {
              'categories': [('c1', 'قسم 1')],
            },
            features: features,
            repo: repo,
            now: () => now,
            linkTargets: const [
              ('/page/meetings-guide', 'دليل الاجتماعات'),
              ('/church-education', 'التربية الكنسية والاجتماعات'),
            ],
            linkTargetStatuses: const {
              '/page/meetings-guide': LinkTargetStatus.disabledRoute,
              '/church-education': LinkTargetStatus.disabledRoute,
            },
            previewPageSlugs: const {},
            linkPreviewSource: const CustomLinkPreviewSource(
              pages: [
                CustomPage(
                  id: 'p-meet',
                  slug: 'meetings-guide',
                  titleAr: 'دليل الاجتماعات',
                  placement: PagePlacements.section,
                  categoryId: BuiltInSections.meetings,
                  visible: true,
                ),
              ],
            ),
            onSave: (_) async {},
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('group-advanced')));
        await tester.pumpAndSettle();

        // Active staged preset marks parent-blocked /page/meetings-guide as disabledRoute.
        expect(find.byKey(const ValueKey('linkWarn-externalUrl')), findsOneWidget);
        expect(find.text(adminStrings['linkWarnDisabledRoute']![0]), findsOneWidget);

        // Unrelated settings/features write keeps disabledRoute warning rather than flipping to hidden.
        featuresCtrl.add(AdminDoc('features', {
          ...rawFeaturesDoc,
          'bannerAr': 'نص غير مرتبط',
        }));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('linkWarn-externalUrl')), findsOneWidget);
        expect(find.text(adminStrings['linkWarnDisabledRoute']![0]), findsOneWidget);

        // Crossing preset endsAt fires the boundary timer and clears the warning via _effectiveFeatures.
        now = DateTime.utc(2027, 4, 15, 12, 0, 2);
        await tester.pump(const Duration(seconds: 2));
        expect(find.byKey(const ValueKey('linkWarn-externalUrl')), findsNothing);

        // Even without explicit linkTargetStatuses, inline link check uses _effectiveFeatures.
        await tester.pumpWidget(adminTestApp(
          DocEditor(
            key: const ValueKey('docEditor-unlisted'),
            title: 'عنصر جديد',
            def: _col('entries'),
            fields: _col('entries').fields,
            data: const {
              'titleAr': 'عنصر',
              'categoryId': 'c1',
              'visible': true,
              'externalUrl': '/church-education',
            },
            dynamicChoices: const {
              'categories': [('c1', 'قسم 1')],
            },
            features: features,
            now: () => DateTime.utc(2027, 4, 15, 12, 0, 0),
            onSave: (_) async {},
          ),
          locale: const Locale('ar'),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('group-advanced')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('linkWarn-externalUrl')), findsOneWidget);
        expect(find.text(adminStrings['linkWarnDisabledRoute']![0]), findsOneWidget);
      },
    );
  });
}

class _FailOnSecondBatchBackend extends TestAdminBackend {
  _FailOnSecondBatchBackend({super.initialCollections});
  int _batchCalls = 0;

  @override
  Future<void> batchWrite({
    Map<(String, String), Map<String, dynamic>> updates = const {},
    List<(String, String)> deletes = const [],
    bool existingOnly = false,
  }) async {
    if (++_batchCalls == 2) throw StateError('chunk 2 failed');
    return super.batchWrite(updates: updates, deletes: deletes, existingOnly: existingOnly);
  }
}

class _FailPageSaveDocsFreshOnceBackend extends TestAdminBackend {
  _FailPageSaveDocsFreshOnceBackend({super.initialCollections});
  bool _failedOnce = false;

  @override
  Future<void> saveDocsFresh(
    List<String> paths,
    Map<String, Map<String, dynamic>> Function(Map<String, Map<String, dynamic>?> current) plan,
  ) async {
    if (!_failedOnce && paths.any((p) => p.startsWith('pages/'))) {
      _failedOnce = true;
      throw StateError('page transaction failed');
    }
    return super.saveDocsFresh(paths, plan);
  }
}

class _ReassignPageDuringParentRestoreBackend extends TestAdminBackend {
  _ReassignPageDuringParentRestoreBackend({super.initialCollections});

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    await super.update(collection, id, data);
    if (collection == 'categories' && id == 'c1' && data['deletedAt'] == null) {
      // Simulate another admin assigning p-raced to c-other while parent restore commits.
      collections['pages']!.first.data['placement'] = PagePlacements.section;
      collections['pages']!.first.data['categoryId'] = 'c-other';
    }
  }
}

class _FailGetActiveOnceBackend extends TestAdminBackend {
  _FailGetActiveOnceBackend({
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

class _CountingGetActiveOnceBackend extends TestAdminBackend {
  _CountingGetActiveOnceBackend({
    super.initialCollections,
    super.initialDocs,
    required this.onRead,
  });

  final void Function(String collection) onRead;

  @override
  Future<List<AdminDoc>> getActiveOnce(String collection) async {
    onRead(collection);
    return super.getActiveOnce(collection);
  }
}
