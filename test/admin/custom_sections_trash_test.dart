import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _CappedTrashBackend extends TestAdminBackend {
  _CappedTrashBackend({super.initialCollections});

  @override
  Stream<List<AdminDoc>> watchActive(String collection, {int limit = 200}) {
    return super.watch(collection).map((docs) {
      final active = [
        for (final d in docs)
          if (d.data['deletedAt'] == null) d,
      ];
      return active.length <= limit ? active : active.sublist(0, limit);
    });
  }

  @override
  Stream<List<AdminDoc>> watchDeleted(String collection, {int limit = 50}) {
    return super.watch(collection).map((docs) {
      final deleted = [
        for (final d in docs)
          if (d.data['deletedAt'] != null) d,
      ];
      return deleted.length <= limit ? deleted : deleted.sublist(0, limit);
    });
  }
}

void main() {
  setUpAll(registerAdminStrings);

  final categoriesDef = collectionById('categories')!;
  final pagesDef = collectionById('pages')!;
  final now = DateTime.utc(2026, 12, 25, 12);

  testWidgets(
    'Custom Sections Trash shows three-way Arabic RTL badges, excludes nav pages, and matches toolbar count',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = _CappedTrashBackend(
        initialCollections: {
          'categories': [
            const AdminDoc('c-active', {'nameAr': 'قسم نشط', 'slug': 'sec-active', 'visible': true, 'order': 1}),
            AdminDoc('c-del', {
              'nameAr': 'قسم محذوف',
              'slug': 'sec-del',
              'visible': false,
              'deletedAt': DateTime.utc(2026, 12, 24),
            }),
          ],
          'entries': [
            AdminDoc('e-del', {
              'categoryId': 'c-active',
              'titleAr': 'عنصر محذوف',
              'visible': false,
              'deletedAt': DateTime.utc(2026, 12, 23),
            }),
          ],
          'pages': [
            AdminDoc('p-sec', {
              'slug': 'p-sec',
              'titleAr': 'صفحة قسم محذوفة',
              'placement': PagePlacements.section,
              'categoryId': 'c-active',
              'visible': false,
              'deletedAt': DateTime.utc(2026, 12, 22),
            }),
            AdminDoc('p-link', {
              'slug': 'p-link',
              'titleAr': 'صفحة رابط محذوفة',
              'placement': PagePlacements.link,
              'visible': false,
              'deletedAt': DateTime.utc(2026, 12, 21),
            }),
            AdminDoc('p-nav', {
              'slug': 'p-nav',
              'titleAr': 'صفحة قائمة رئيسية محذوفة',
              'placement': PagePlacements.nav,
              'visible': false,
              'deletedAt': DateTime.utc(2026, 12, 20),
            }),
            AdminDoc('p-legacy-nav', {
              'slug': 'p-legacy-nav',
              'titleAr': 'صفحة قائمة قديمة محذوفة',
              'showInNav': true,
              'visible': false,
              'deletedAt': DateTime.utc(2026, 12, 19),
            }),
          ],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            CollectionListScreen(repo: repo, def: categoriesDef, now: () => now),
            locale: const Locale('ar'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();

      final catTile = find.byKey(const ValueKey('trash-categories-c-del'));
      final entryTile = find.byKey(const ValueKey('trash-entries-e-del'));
      final sectionPageTile = find.byKey(const ValueKey('trash-pages-p-sec'));
      final linkPageTile = find.byKey(const ValueKey('trash-pages-p-link'));

      expect(catTile, findsOneWidget);
      expect(entryTile, findsOneWidget);
      expect(sectionPageTile, findsOneWidget);
      expect(linkPageTile, findsOneWidget);

      // Standalone navigation pages (explicit and legacy showInNav) must be excluded.
      expect(find.byKey(const ValueKey('trash-pages-p-nav')), findsNothing);
      expect(find.byKey(const ValueKey('trash-pages-p-legacy-nav')), findsNothing);

      // Three-way Arabic RTL badges.
      expect(find.descendant(of: catTile, matching: find.text('قسم')), findsOneWidget);
      expect(find.descendant(of: catTile, matching: find.text('صفحة')), findsNothing);
      expect(find.descendant(of: catTile, matching: find.text('عنصر قسم')), findsNothing);

      expect(find.descendant(of: entryTile, matching: find.text('عنصر قسم')), findsOneWidget);
      expect(find.descendant(of: entryTile, matching: find.text('صفحة')), findsNothing);

      expect(find.descendant(of: sectionPageTile, matching: find.text('صفحة')), findsOneWidget);
      expect(find.descendant(of: sectionPageTile, matching: find.text('عنصر قسم')), findsNothing);

      expect(find.descendant(of: linkPageTile, matching: find.text('صفحة')), findsOneWidget);
      expect(find.descendant(of: linkPageTile, matching: find.text('عنصر قسم')), findsNothing);

      // Toolbar Trash counter and showing counter reflect only the 4 eligible rows.
      expect(find.text('المحذوفات مؤخرًا (4)'), findsOneWidget);
      expect(find.textContaining('4 من 4'), findsOneWidget);
    },
  );

  testWidgets(
    'Standalone nav page remains visible and restorable in Custom Pages Trash',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = _CappedTrashBackend(
        initialCollections: {
          'pages': [
            AdminDoc('p-nav', {
              'slug': 'p-nav',
              'titleAr': 'صفحة قائمة رئيسية',
              'placement': PagePlacements.nav,
              'visible': false,
              'deletedAt': DateTime.utc(2026, 12, 20),
            }),
          ],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            CollectionListScreen(repo: repo, def: pagesDef, now: () => now),
            locale: const Locale('ar'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('trash-pages-p-nav')), findsOneWidget);
      expect(find.text('المحذوفات مؤخرًا (1)'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const ValueKey('restore-pages-p-nav')));
      await tester.tap(find.byKey(const ValueKey('restore-pages-p-nav')));
      await tester.pumpAndSettle();

      expect(
        repo.updates.any((u) => u.collection == 'pages' && u.id == 'p-nav' && u.data.containsKey('deletedAt')),
        isTrue,
      );
    },
  );

  testWidgets(
    'Restoring and permanently deleting trashed section/link pages from Custom Sections Trash still works',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = _CappedTrashBackend(
        initialCollections: {
          'categories': const [
            AdminDoc('c1', {'nameAr': 'قسم', 'slug': 'sec-1', 'visible': true, 'order': 1}),
          ],
          'pages': [
            AdminDoc('p-sec', {
              'slug': 'p-sec',
              'titleAr': 'صفحة قسم للاستعادة',
              'placement': PagePlacements.section,
              'categoryId': 'c1',
              'visible': false,
              'deletedAt': DateTime.utc(2026, 12, 22),
            }),
            AdminDoc('p-link', {
              'slug': 'p-link',
              'titleAr': 'صفحة رابط للحذف النهائي',
              'placement': PagePlacements.link,
              'visible': false,
              'deletedAt': DateTime.utc(2026, 12, 21),
            }),
          ],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            CollectionListScreen(repo: repo, def: categoriesDef, now: () => now),
            locale: const Locale('ar'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();

      // Restore section page.
      await tester.ensureVisible(find.byKey(const ValueKey('restore-pages-p-sec')));
      await tester.tap(find.byKey(const ValueKey('restore-pages-p-sec')));
      await tester.pumpAndSettle();
      expect(
        repo.updates.any((u) => u.collection == 'pages' && u.id == 'p-sec' && u.data.containsKey('deletedAt')),
        isTrue,
      );

      // Permanently delete link page.
      await confirmDeleteTap(tester, find.byKey(const ValueKey('permDelete-pages-p-link')));
      await tester.pumpAndSettle();
      expect(repo.deletedIds, contains('pages/p-link'));
    },
  );

  testWidgets(
    'Custom Sections Trash keeps load-more active when filtered nav pages fill raw limit and supports search',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final trashedPages = [
        for (var i = 1; i <= 50; i++)
          AdminDoc('p-nav-$i', {
            'slug': 'nav-$i',
            'titleAr': 'صفحة قائمة $i',
            'placement': PagePlacements.nav,
            'visible': false,
            'deletedAt': DateTime.utc(2026, 12, 24).subtract(Duration(minutes: i)),
          }),
        AdminDoc('p-sec-51', {
          'slug': 'sec-51',
          'titleAr': 'صفحة قسم مخفية خلف القائمة',
          'placement': PagePlacements.section,
          'visible': false,
          'deletedAt': DateTime.utc(2026, 12, 20),
        }),
      ];

      final repo = _CappedTrashBackend(
        initialCollections: {
          'categories': const [],
          'entries': const [],
          'pages': trashedPages,
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            CollectionListScreen(repo: repo, def: categoriesDef, now: () => now),
            locale: const Locale('ar'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();

      // First page of 50 deleted pages is all nav pages, so 0 shown, but load-more must remain available.
      expect(find.text(adminStrings['noTrashedItems']![0]), findsOneWidget);
      expect(find.byKey(const Key('trash-load-more')), findsOneWidget);

      await tester.tap(find.byKey(const Key('trash-load-more')));
      await tester.pumpAndSettle();

      final secTile = find.byKey(const ValueKey('trash-pages-p-sec-51'));
      expect(secTile, findsOneWidget);
      expect(find.descendant(of: secTile, matching: find.text('صفحة')), findsOneWidget);
      expect(find.text('المحذوفات مؤخرًا (1)'), findsOneWidget);

      // Search filtering works on the loaded section page.
      await tester.enterText(find.byKey(const Key('admin-search')), 'مخفية');
      await tester.pumpAndSettle();
      expect(secTile, findsOneWidget);

      await tester.enterText(find.byKey(const Key('admin-search')), 'غير-موجود');
      await tester.pumpAndSettle();
      expect(secTile, findsNothing);
    },
  );
}
