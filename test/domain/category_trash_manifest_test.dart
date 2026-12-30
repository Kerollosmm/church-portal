import 'package:church_portal/domain/custom_content.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CategoryTrashManifest helpers', () {
    test('categoryTrashManifestPatch deduplicates, skips empties, and caps at maxIds', () {
      final overLimit = [for (var i = 0; i < CategoryTrashManifestFields.maxIds + 25; i++) 'e$i'];
      final patch = categoryTrashManifestPatch(
        hiddenEntryIds: ['', 'e0', ...overLimit],
        unlinkedPageIds: const ['p1', 'p1', '', 'p2'],
      );

      final hidden = patch[CategoryTrashManifestFields.hiddenEntryIds] as List<String>;
      final unlinked = patch[CategoryTrashManifestFields.unlinkedPageIds] as List<String>;
      expect(hidden.length, CategoryTrashManifestFields.maxIds);
      expect(hidden.first, 'e0');
      expect(hidden.toSet().length, CategoryTrashManifestFields.maxIds);
      expect(unlinked, ['p1', 'p2']);
    });

    test('parseCategoryTrashManifest distinguishes absent/null (legacy) from explicit empty list', () {
      final legacy = parseCategoryTrashManifest(const {'slug': 'trips', 'nameAr': 'الرحلات'});
      expect(legacy.hiddenEntryIds, isNull);
      expect(legacy.unlinkedPageIds, isNull);

      final cleared = parseCategoryTrashManifest(clearCategoryTrashManifestPatch());
      expect(cleared.hiddenEntryIds, isNull);
      expect(cleared.unlinkedPageIds, isNull);

      final empty = parseCategoryTrashManifest(
        categoryTrashManifestPatch(hiddenEntryIds: const [], unlinkedPageIds: const []),
      );
      expect(empty.hiddenEntryIds, isEmpty);
      expect(empty.unlinkedPageIds, isEmpty);

      final populated = parseCategoryTrashManifest({
        CategoryTrashManifestFields.hiddenEntryIds: ['e1', 'e2', '', 42],
        CategoryTrashManifestFields.unlinkedPageIds: ['p1'],
      });
      expect(populated.hiddenEntryIds, {'e1', 'e2'});
      expect(populated.unlinkedPageIds, {'p1'});
    });

    test('entryIdsToRestore uses exact manifest when present and ignores ±5s heuristic', () {
      final ts = DateTime.utc(2026, 12, 20, 12, 0, 0);
      final entries = [
        (id: 'e-cascade', data: <String, dynamic>{'categoryId': 'c1', 'visible': false}, updatedAt: ts),
        // Manually hidden 1s before delete — would be falsely matched by ±5s heuristic!
        (
          id: 'e-pre-hidden',
          data: <String, dynamic>{'categoryId': 'c1', 'visible': false},
          updatedAt: ts.subtract(const Duration(seconds: 1)),
        ),
        (
          id: 'e-soft-deleted',
          data: <String, dynamic>{'categoryId': 'c1', 'visible': false, 'deletedAt': ts},
          updatedAt: ts,
        ),
        (id: 'e-other-cat', data: <String, dynamic>{'categoryId': 'c2', 'visible': false}, updatedAt: ts),
        (id: 'e-already-visible', data: <String, dynamic>{'categoryId': 'c1', 'visible': true}, updatedAt: ts),
      ];

      expect(
        entryIdsToRestore(
          'c1',
          entries,
          recordedEntryIds: {'e-cascade', 'e-soft-deleted', 'e-other-cat', 'e-already-visible'},
          categoryUpdatedAt: ts,
        ),
        ['e-cascade'],
      );

      // Explicit empty manifest never falls back to ±5s heuristic.
      expect(
        entryIdsToRestore('c1', entries, recordedEntryIds: const {}, categoryUpdatedAt: ts),
        isEmpty,
      );
    });

    test('entryIdsToRestore falls back to ±5s updatedAt heuristic for legacy categories without manifest', () {
      final ts = DateTime.utc(2026, 12, 20, 12, 0, 0);
      final entries = [
        (
          id: 'e-near',
          data: <String, dynamic>{'categoryId': 'c1', 'visible': false},
          updatedAt: ts.add(const Duration(seconds: 3)),
        ),
        (
          id: 'e-old',
          data: <String, dynamic>{'categoryId': 'c1', 'visible': false},
          updatedAt: ts.subtract(const Duration(minutes: 10)),
        ),
      ];

      expect(
        entryIdsToRestore('c1', entries, recordedEntryIds: null, categoryUpdatedAt: ts),
        ['e-near'],
      );
    });

    test('pageIdsToRestore re-attaches only still-detached non-deleted pages', () {
      final pages = [
        (id: 'p-detached', data: <String, dynamic>{'placement': PagePlacements.link, 'categoryId': ''}),
        (id: 'p-default-link', data: <String, dynamic>{'categoryId': ''}),
        (id: 'p-moved-section', data: <String, dynamic>{'placement': PagePlacements.section, 'categoryId': 'c-other'}),
        (id: 'p-moved-nav', data: <String, dynamic>{'placement': PagePlacements.nav, 'categoryId': ''}),
        (id: 'p-link-with-cat', data: <String, dynamic>{'placement': PagePlacements.link, 'categoryId': 'c-other'}),
        (
          id: 'p-soft-deleted',
          data: <String, dynamic>{'placement': PagePlacements.link, 'categoryId': '', 'deletedAt': DateTime.utc(2026)},
        ),
        (id: 'p-unrecorded', data: <String, dynamic>{'placement': PagePlacements.link, 'categoryId': ''}),
      ];

      final result = pageIdsToRestore(
        pages,
        recordedPageIds: {
          'p-detached',
          'p-default-link',
          'p-moved-section',
          'p-moved-nav',
          'p-link-with-cat',
          'p-soft-deleted',
        },
      );

      expect(result, ['p-detached', 'p-default-link']);
      expect(pageIdsToRestore(pages, recordedPageIds: null), isEmpty);
    });
  });
}
