import 'dart:async';
import 'dart:typed_data';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/ui/admin/admin_env_guard.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/media_sweep_card.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _GatedBackend extends TestAdminBackend {
  @override
  final MediaRepository? media;
  Completer<void>? writeGate;
  Completer<void>? readGate;
  Completer<void>? batchGate;
  Completer<void>? deleteGate;
  int saveDocsFreshCalls = 0;
  int getActiveOnceCalls = 0;

  _GatedBackend({
    this.media,
    super.initialCollections,
    super.initialDocs,
  });

  Future<void> _wait(Completer<void>? gate) async {
    if (gate != null && !gate.isCompleted) await gate.future;
  }

  @override
  Future<void> saveDocsFresh(
    List<String> paths,
    Map<String, Map<String, dynamic>> Function(Map<String, Map<String, dynamic>?> current) build,
  ) async {
    saveDocsFreshCalls++;
    await _wait(writeGate);
    await super.saveDocsFresh(paths, build);
  }

  @override
  Future<List<AdminDoc>> getActiveOnce(String collection) async {
    getActiveOnceCalls++;
    await _wait(readGate);
    return super.getActiveOnce(collection);
  }

  @override
  Future<void> batchWrite({
    Map<(String, String), Map<String, dynamic>> updates = const {},
    List<(String, String)> deletes = const [],
    bool existingOnly = false,
  }) async {
    await _wait(batchGate);
    await super.batchWrite(updates: updates, deletes: deletes, existingOnly: existingOnly);
  }

  @override
  Future<void> delete(String collection, String id) async {
    await _wait(deleteGate);
    await super.delete(collection, id);
  }
}

class _GatedSweepMediaRepo implements MediaRepository {
  final List<MediaListItem> items;
  Completer<void>? deleteBatchGate;
  int deleteBatchCalls = 0;
  final List<String> deletedIds = [];

  _GatedSweepMediaRepo(this.items);

  @override
  String get source => MediaSource.inline;

  @override
  Future<Uint8List?> load(String mediaId) async => null;

  @override
  Future<MediaImage> upload(EncodedImage img, {String alt = '', String? initialRef}) async =>
      MediaImage.inline('up', alt: alt, w: img.w, h: img.h);

  @override
  Future<void> delete(String mediaId) async {
    deletedIds.add(mediaId);
    items.removeWhere((e) => e.id == mediaId);
  }

  @override
  Future<({Set<String> deleted, Set<String> skippedReferenced})> deleteUnreferencedBatch(
    Iterable<String> mediaIds, {
    Map<String, List<String>>? committedRefsSnapshot,
  }) async {
    deleteBatchCalls++;
    final gate = deleteBatchGate;
    if (gate != null && !gate.isCompleted) await gate.future;
    final deleted = <String>{};
    for (final id in mediaIds) {
      await delete(id);
      deleted.add(id);
    }
    return (deleted: deleted, skippedReferenced: <String>{});
  }

  @override
  Future<bool> canAddRef(String mediaId, String? docPath) async => true;

  @override
  Future<void> addRef(String mediaId, String docPath) async {}

  @override
  Future<int?> removeRef(String mediaId, String docPath) async => 0;

  @override
  Future<bool> releaseDocMediaRef(String mediaId, String docPath) async => false;

  @override
  Future<Set<String>> releaseDocMediaRefs(Iterable<String> mediaIds, String docPath) async => {};

  @override
  Future<void> setRefs(String mediaId, List<String> refs) async {}

  @override
  Future<MediaPage> listPage({
    int limit = 20,
    String? startAfterId,
    bool decodePreviews = true,
  }) async =>
      (items: List.of(items), nextCursor: null, hasMore: false);
}

void _setDesktopViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Map<String, dynamic> _contactSettingsDoc() => const ContactSettings([
      ContactCategory(
        slot: 'c1',
        labelAr: 'حجز قاعة',
        labelEn: 'Hall Booking',
        kind: ContactKinds.booking,
        order: 10,
        on: true,
        subtypes: [
          ContactSubtype('type1', 'اجتماع خاص', 'Special Meeting'),
        ],
      ),
      ContactCategory(
        slot: 'c2',
        labelAr: 'استفسار عام',
        labelEn: 'General',
        kind: ContactKinds.general,
        order: 20,
        on: true,
      ),
    ]).toMap();

Future<void> _pumpCollectionScreen(
  WidgetTester tester,
  _GatedBackend repo,
  CollectionDef def,
) async {
  await tester.pumpWidget(adminTestApp(
    Scaffold(body: CollectionListScreen(repo: repo, def: def)),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  setUp(() => AdminEnvGuard.debugOverride = true);
  tearDown(() => AdminEnvGuard.debugOverride = null);

  group('1. CollectionListScreen delete & trash locks', () {
    testWidgets('single item delete double-tap opens 1 dialog, disables button, and dispatches 1 delete', (tester) async {
      _setDesktopViewport(tester);
      final def = collectionById('alerts')!;
      final repo = _GatedBackend(initialCollections: {
        'alerts': [
          AdminDoc('a1', {'titleAr': 'تنويه 1', 'titleEn': 'Alert 1', 'visible': true}),
          AdminDoc('a2', {'titleAr': 'تنويه 2', 'titleEn': 'Alert 2', 'visible': true}),
        ],
      });
      await _pumpCollectionScreen(tester, repo, def);

      final delBtn = find.byKey(const ValueKey('delete-a1'));
      await tester.tap(delBtn);
      await tester.tap(delBtn, warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.widget<TextButton>(delBtn).onPressed, isNull);
      expect(tester.widget<TextButton>(find.byKey(const ValueKey('delete-a2'))).onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.batchCalls, isEmpty);
      expect(tester.widget<TextButton>(delBtn).onPressed, isNotNull);

      await tester.tap(delBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.updates.length, 1);
      expect(repo.updates.single.collection, 'alerts');
      expect(repo.updates.single.id, 'a1');
    });

    testWidgets('bulk delete double-tap opens 1 dialog and dispatches 1 delete batch', (tester) async {
      _setDesktopViewport(tester);
      final def = collectionById('alerts')!;
      final repo = _GatedBackend(initialCollections: {
        'alerts': [
          AdminDoc('a1', {'titleAr': 'تنويه 1', 'titleEn': 'Alert 1', 'visible': true}),
          AdminDoc('a2', {'titleAr': 'تنويه 2', 'titleEn': 'Alert 2', 'visible': true}),
        ],
      });
      await _pumpCollectionScreen(tester, repo, def);

      await tester.tap(find.byKey(const Key('admin-selectMode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('bulk-selected-count')));
      await tester.pumpAndSettle();

      final bulkDel = find.byKey(const Key('bulk-delete'));
      await tester.tap(bulkDel);
      await tester.tap(bulkDel, warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.widget<OutlinedButton>(bulkDel).onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.batchCalls.length, 1);
    });

    testWidgets('bulk category delete holds lock across _softDeleteCategories and single category delete guards double-tap',
        (tester) async {
      _setDesktopViewport(tester);
      final def = collectionById('categories')!;
      final repo = _GatedBackend(initialCollections: {
        'categories': [
          AdminDoc('c1', {'name': 'قسم 1', 'nameEn': 'Cat 1', 'slug': 'cat-1', 'visible': true}),
          AdminDoc('c2', {'name': 'قسم 2', 'nameEn': 'Cat 2', 'slug': 'cat-2', 'visible': true}),
        ],
        'entries': const [],
        'pages': const [],
      });
      await _pumpCollectionScreen(tester, repo, def);

      // Single category delete double-tap -> 1 dialog.
      final singleDel = find.byKey(const ValueKey('delete-c1'));
      await tester.tap(singleDel);
      await tester.tap(singleDel, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('deleteCategoryDialog')), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Bulk category delete holds exclusive lock across pre-dialog reads, dialog, and _softDeleteCategories.
      await tester.tap(find.byKey(const Key('admin-selectMode')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cat 1'));
      await tester.pumpAndSettle();

      final readGate = Completer<void>();
      repo.readGate = readGate;
      final beforeReads = repo.getActiveOnceCalls;
      final bulkDel = find.byKey(const Key('bulk-delete'));
      await tester.tap(bulkDel);
      await tester.tap(bulkDel, warnIfMissed: false);
      await tester.pump();

      // While pre-dialog reads are in flight, bulk delete is disabled and re-entry is blocked.
      expect(tester.widget<OutlinedButton>(bulkDel).onPressed, isNull);
      expect(repo.getActiveOnceCalls - beforeReads, 2); // 1x entries + 1x pages

      readGate.complete();
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.widget<OutlinedButton>(bulkDel).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.batchCalls.length, 1);
      expect(tester.widget<TextButton>(find.byKey(const ValueKey('delete-c2'))).onPressed, isNotNull);
    });

    testWidgets('permanent delete double-tap opens 1 dialog and cannot stack with trash restore dialog', (tester) async {
      _setDesktopViewport(tester);
      final def = collectionById('pages')!;
      final deletedAt = DateTime.now().toUtc().subtract(const Duration(days: 2));
      final repo = _GatedBackend(initialCollections: {
        'pages': [
          AdminDoc('p-live', {'titleAr': 'حية', 'titleEn': 'Live', 'slug': 'same-slug', 'visible': true}),
          AdminDoc('p-del', {
            'titleAr': 'محذوفة',
            'titleEn': 'Trashed',
            'slug': 'same-slug',
            'visible': false,
            'deletedAt': deletedAt,
          }),
        ],
      });
      await _pumpCollectionScreen(tester, repo, def);

      await tester.tap(find.byKey(const Key('filter-deleted')));
      await tester.pumpAndSettle();

      final permBtn = find.byKey(const ValueKey('permDelete-pages-p-del'));
      final restoreBtn = find.byKey(const ValueKey('restore-pages-p-del'));
      await tester.tap(permBtn);
      await tester.tap(permBtn, warnIfMissed: false);
      await tester.tap(restoreBtn, warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.widget<TextButton>(permBtn).onPressed, isNull);
      expect(tester.widget<TextButton>(restoreBtn).onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.deletedIds, isEmpty);

      // Restore slug-collision dialog also locks out permDelete while open.
      await tester.tap(restoreBtn);
      await tester.tap(permBtn, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.widget<TextButton>(permBtn).onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();

      // Confirming permanent delete issues exactly 1 delete.
      await tester.tap(permBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.deletedIds, ['pages/p-del']);
    });
  });

  group('2. ContactCategoriesScreen save & dialog locks', () {
    testWidgets('double-tap remove/cancel opens 1 dialog and active save locks all mutation controls', (tester) async {
      _setDesktopViewport(tester);
      final repo = _GatedBackend(initialDocs: {
        'settings/contact': _contactSettingsDoc(),
      });
      await tester.pumpWidget(adminTestApp(
        ContactCategoriesScreen(repo: repo),
      ));
      await tester.pumpAndSettle();

      // Double-tap subtype remove -> 1 dialog, no spinner.
      final removeSub = find.byKey(const ValueKey('removeSub-c1-type1'));
      await tester.tap(removeSub);
      await tester.tap(removeSub, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.widget<IconButton>(removeSub).onPressed, isNull);
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('addContactCat'))).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();

      // Double-tap category remove -> 1 dialog.
      final removeCat = find.byKey(const ValueKey('removeCat-c2'));
      await tester.tap(removeCat);
      await tester.tap(removeCat, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();

      // Dirty the form so UnsavedBar appears, then double-tap Cancel -> 1 dialog.
      await tester.tap(find.byKey(const ValueKey('addSub-c1')));
      await tester.pumpAndSettle();
      // Fill new subtype label so save validation succeeds later.
      final emptySubFields = find.byType(TextFormField);
      await tester.enterText(emptySubFields.at(4), 'اجتماع جديد');
      await tester.pumpAndSettle();

      final cancelBtn = find.byKey(const ValueKey('unsaved-bar-cancel'));
      await tester.tap(cancelBtn);
      await tester.tap(cancelBtn, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();

      // Gate save and verify all mutation & cancel controls lock while save is in flight.
      final saveGate = Completer<void>();
      repo.writeGate = saveGate;
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pump();

      expect(repo.saveDocsFreshCalls, 1);
      expect(tester.widget<TextButton>(cancelBtn).onPressed, isNull);
      expect(tester.widget<IconButton>(removeSub).onPressed, isNull);
      expect(tester.widget<TextButton>(removeCat).onPressed, isNull);
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('addContactCat'))).onPressed, isNull);
      expect(tester.widget<TextButton>(find.byKey(const ValueKey('addSub-c1'))).onPressed, isNull);

      saveGate.complete();
      await tester.pumpAndSettle();
      expect(repo.saveDocsFreshCalls, 1);
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('addContactCat'))).onPressed, isNotNull);
    });
  });

  group('3. MediaSweepCard dialog & write locks', () {
    testWidgets('Delete disables Scan/Delete/Backfill during dialog with no premature spinner and dispatches 1 loop',
        (tester) async {
      _setDesktopViewport(tester);
      final oldTime = DateTime.utc(2026, 1, 1);
      final now = DateTime.utc(2026, 6, 1);
      final mediaRepo = _GatedSweepMediaRepo([
        MediaListItem(id: 'orphan-1', w: 100, h: 100, bytes: 2048, createdAt: oldTime, refs: const []),
        MediaListItem(id: 'legacy-1', w: 100, h: 100, bytes: 2048, createdAt: oldTime, refs: null),
      ]);
      final repo = _GatedBackend(
        media: mediaRepo,
        initialCollections: {
          'pages': [
            AdminDoc('p1', {
              'titleAr': 'صفحة',
              'image': {'source': 'inline', 'mediaId': 'legacy-1', 'w': 100, 'h': 100},
            }),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: SingleChildScrollView(child: MediaSweepCard(repo: repo, clock: () => now))),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
      await tester.pumpAndSettle();

      final scanBtn = find.byKey(const ValueKey('adv-media-scan'));
      final delBtn = find.byKey(const ValueKey('adv-media-delete'));
      final backfillBtn = find.byKey(const ValueKey('adv-media-backfill'));
      expect(backfillBtn, findsOneWidget);
      expect(tester.widget<FilledButton>(delBtn).onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('adv-media-select-all')));
      await tester.pumpAndSettle();

      // Double-tap Delete -> 1 dialog, all 3 buttons disabled, NO delete spinner yet.
      await tester.tap(delBtn);
      await tester.tap(delBtn, warnIfMissed: false);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.widget<OutlinedButton>(scanBtn).onPressed, isNull);
      expect(tester.widget<FilledButton>(delBtn).onPressed, isNull);
      expect(tester.widget<OutlinedButton>(backfillBtn).onPressed, isNull);

      // Cancel releases lock without calling deleteUnreferencedBatch.
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(mediaRepo.deleteBatchCalls, 0);
      expect(tester.widget<OutlinedButton>(scanBtn).onPressed, isNotNull);
      expect(tester.widget<FilledButton>(delBtn).onPressed, isNotNull);

      // Confirm with gated delete -> shows spinner only after confirm, dispatches 1 batch.
      final delGate = Completer<void>();
      mediaRepo.deleteBatchGate = delGate;
      await tester.tap(delBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(mediaRepo.deleteBatchCalls, 1);
      expect(tester.widget<OutlinedButton>(scanBtn).onPressed, isNull);
      expect(tester.widget<FilledButton>(delBtn).onPressed, isNull);

      delGate.complete();
      await tester.pumpAndSettle();
      expect(mediaRepo.deleteBatchCalls, 1);
      expect(mediaRepo.deletedIds, ['orphan-1']);
      expect(tester.widget<OutlinedButton>(scanBtn).onPressed, isNotNull);
    });
  });

  group('4. Dirty pushed DocEditor & UnsavedGuard pop-discard lock', () {
    testWidgets('rapid double-tap on Cancel and Back opens at most 1 discard dialog and releases on Keep Editing',
        (tester) async {
      _setDesktopViewport(tester);
      final def = collectionById('alerts')!;
      final repo = _GatedBackend();

      await tester.pumpWidget(adminTestApp(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                key: const Key('open-editor'),
                onPressed: () => pushAdminRoute(
                  context,
                  builder: (_) => DocEditor(
                    title: 'Edit Announcement',
                    fields: def.fields,
                    data: const {'titleAr': 'قديم', 'titleEn': 'Old', 'visible': true},
                    popOnSave: true,
                    onSave: (data) async => repo.save(def.name, 'a1', data),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('open-editor')));
      await tester.pumpAndSettle();

      // Make DocEditor dirty.
      await tester.enterText(find.byType(TextFormField).first, 'عنوان معدل');
      await tester.pumpAndSettle();

      // Rapid double-tap on Cancel -> at most 1 discard dialog.
      final cancelBtn = find.byKey(const ValueKey('unsaved-bar-cancel'));
      await tester.tap(cancelBtn);
      await tester.tap(cancelBtn, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      // Keep Editing cleanly releases the lock.
      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(DocEditor), findsOneWidget);

      // Rapid double-tap on Back -> at most 1 discard dialog.
      final backBtn = find.byType(BackButton);
      await tester.tap(backBtn);
      await tester.tap(backBtn, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      // Keep Editing releases lock again; second Back then Discard pops route.
      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);

      await tester.tap(backBtn);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsNothing);
    });
  });
}
