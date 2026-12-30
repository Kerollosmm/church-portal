import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/ui/admin/category_trash_manifest_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('CategoryTrashManifest helpers', () {
    test('categoryTrashManifestEntry deduplicates, skips empties, stamps savedAtMs, and caps at maxIds', () {
      final overLimit = [for (var i = 0; i < CategoryTrashManifestFields.maxIds + 25; i++) 'e$i'];
      final savedAt = DateTime.utc(2026, 12, 20, 12, 0, 0);
      final entry = categoryTrashManifestEntry(
        hiddenEntryIds: ['', 'e0', ...overLimit],
        unlinkedPageIds: const ['p1', 'p1', '', 'p2'],
        savedAt: savedAt,
      );

      final hidden = entry[CategoryTrashManifestFields.hiddenEntryIds] as List<String>;
      final unlinked = entry[CategoryTrashManifestFields.unlinkedPageIds] as List<String>;
      expect(hidden.length, CategoryTrashManifestFields.maxIds);
      expect(hidden.first, 'e0');
      expect(hidden.toSet().length, CategoryTrashManifestFields.maxIds);
      expect(unlinked, ['p1', 'p2']);
      expect(entry[CategoryTrashManifestFields.savedAtMs], savedAt.millisecondsSinceEpoch);
    });

    test('parseCategoryTrashManifest distinguishes absent/null (legacy) from explicit empty list', () {
      final legacy = parseCategoryTrashManifest(const {'slug': 'trips', 'nameAr': 'الرحلات'});
      expect(legacy.hiddenEntryIds, isNull);
      expect(legacy.unlinkedPageIds, isNull);

      final empty = parseCategoryTrashManifest(
        categoryTrashManifestEntry(hiddenEntryIds: const [], unlinkedPageIds: const []),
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

  group('CategoryTrashManifestStore', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('persists across store instances (simulated reload) and removes cleanly', () async {
      var now = DateTime.utc(2026, 12, 20, 12, 0, 0);
      final store1 = CategoryTrashManifestStore(now: () => now);
      await store1.saveAll({
        'c1': (hiddenEntryIds: const ['e1', 'e2'], unlinkedPageIds: const ['p1']),
        'c2': (hiddenEntryIds: const [], unlinkedPageIds: const []),
      });

      // Fresh instance simulates a full browser reload.
      final store2 = CategoryTrashManifestStore(now: () => now);
      final m1 = await store2.load('c1');
      final m2 = await store2.load('c2');
      final missing = await store2.load('c-missing');

      expect(m1.hiddenEntryIds, {'e1', 'e2'});
      expect(m1.unlinkedPageIds, {'p1'});
      expect(m2.hiddenEntryIds, isEmpty);
      expect(m2.unlinkedPageIds, isEmpty);
      expect(missing.hiddenEntryIds, isNull);
      expect(missing.unlinkedPageIds, isNull);

      await store2.remove('c1');
      final afterRemove = await store2.load('c1');
      expect(afterRemove.hiddenEntryIds, isNull);
      expect(afterRemove.unlinkedPageIds, isNull);
      expect((await store2.load('c2')).hiddenEntryIds, isEmpty);

      await store2.remove('c2');
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString(CategoryTrashManifestStore.storageKey), isNull);
    });

    test('prunes entries older than retention window', () async {
      var now = DateTime.utc(2026, 11, 1, 12, 0, 0);
      final store = CategoryTrashManifestStore(now: () => now);
      await store.save('c-old', hiddenEntryIds: const ['e1'], unlinkedPageIds: const ['p1']);

      now = now.add(const Duration(days: 31));
      final loaded = await store.load('c-old');
      expect(loaded.hiddenEntryIds, isNull);
      expect(loaded.unlinkedPageIds, isNull);
    });

    test('degrades gracefully when SharedPreferences throws or holds corrupt JSON', () async {
      SharedPreferences.setMockInitialValues({CategoryTrashManifestStore.storageKey: '{not valid json'});
      final corruptStore = CategoryTrashManifestStore();
      final corruptLoaded = await corruptStore.load('c1');
      expect(corruptLoaded.hiddenEntryIds, isNull);
      expect(corruptLoaded.unlinkedPageIds, isNull);

      final failingStore = CategoryTrashManifestStore(
        loadPrefs: () => Future.error(StateError('storage unavailable')),
      );
      await failingStore.save('c1', hiddenEntryIds: const ['e1'], unlinkedPageIds: const ['p1']);
      final failedLoad = await failingStore.load('c1');
      expect(failedLoad.hiddenEntryIds, isNull);
      expect(failedLoad.unlinkedPageIds, isNull);
      await failingStore.remove('c1');
    });
  });
}
