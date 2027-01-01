import 'dart:async';
import 'dart:typed_data';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/media_sweep_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

final Uint8List _tinyPng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
  0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB0, 0x00, 0x00, 0x00,
  0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

class _GatedCollectionBackend extends TestAdminBackend {
  Completer<void>? activeOnceGate;
  Completer<void>? batchGate;
  Completer<void>? deleteGate;
  Object? activeOnceError;
  Object? batchError;
  int getActiveOnceCalls = 0;

  _GatedCollectionBackend({super.initialCollections});

  @override
  Future<List<AdminDoc>> getActiveOnce(String collection) async {
    getActiveOnceCalls++;
    final gate = activeOnceGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    if (activeOnceError != null) throw activeOnceError!;
    return super.getActiveOnce(collection);
  }

  @override
  Future<void> batchWrite({
    Map<(String, String), Map<String, dynamic>> updates = const {},
    List<(String, String)> deletes = const [],
    bool existingOnly = false,
  }) async {
    final gate = batchGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    if (batchError != null) throw batchError!;
    await super.batchWrite(updates: updates, deletes: deletes, existingOnly: existingOnly);
  }

  @override
  Future<void> delete(String collection, String id) async {
    final gate = deleteGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    await super.delete(collection, id);
  }
}

class _GatedSweepMediaRepo extends TestMediaRepo {
  final List<MediaListItem> items;
  Completer<void>? deleteGate;
  Object? deleteError;
  int listPageCalls = 0;
  int deleteBatchCalls = 0;
  int setRefsCalls = 0;

  _GatedSweepMediaRepo(this.items);

  @override
  Future<Uint8List?> load(String id) async => _tinyPng;

  @override
  Future<MediaPage> listPage({
    int limit = 20,
    String? startAfterId,
    bool decodePreviews = true,
  }) async {
    listPageCalls++;
    return (items: List<MediaListItem>.of(items), nextCursor: null, hasMore: false);
  }

  @override
  Future<({Set<String> deleted, Set<String> skippedReferenced})> deleteUnreferencedBatch(
    Iterable<String> mediaIds, {
    Map<String, List<String>>? committedRefsSnapshot,
  }) async {
    deleteBatchCalls++;
    final gate = deleteGate;
    if (gate != null && !gate.isCompleted) {
      await gate.future;
    }
    if (deleteError != null) throw deleteError!;
    final idSet = mediaIds.toSet();
    items.removeWhere((item) => idSet.contains(item.id));
    return (deleted: idSet, skippedReferenced: const <String>{});
  }

  @override
  Future<void> setRefs(String id, List<String> refs) async {
    setRefsCalls++;
  }
}

class _GatedSweepBackend extends TestAdminBackend {
  final _GatedSweepMediaRepo _mediaRepo;
  _GatedSweepBackend(this._mediaRepo, {super.initialCollections});

  @override
  MediaRepository? get media => _mediaRepo;
}

void _setDesktopViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _selectBulkRows(WidgetTester tester, List<String> ids) async {
  await tester.tap(find.byKey(const Key('admin-selectMode')));
  await tester.pumpAndSettle();
  for (final id in ids) {
    await tester.tap(find.byKey(ValueKey('select-$id')));
    await tester.pump();
  }
}

void _expectBulkBarBusy(WidgetTester tester, {required bool busy}) {
  final delBtn = tester.widget<OutlinedButton>(find.byKey(const Key('bulk-delete')));
  final cancelBtn = tester.widget<TextButton>(find.byKey(const Key('bulk-cancel')));
  final selectAll = tester.widget<Checkbox>(find.byKey(const Key('bulk-select-all')));
  expect(delBtn.onPressed, busy ? isNull : isNotNull);
  expect(cancelBtn.onPressed, busy ? isNull : isNotNull);
  expect(selectAll.onChanged, busy ? isNull : isNotNull);
}

void _registerCollectionTests() {
  final saintsDef = collectionById('saints')!;
  final categoriesDef = collectionById('categories')!;

  testWidgets('row delete rapid double-tap opens 1 dialog, runs 1 batch, cancel resets lock', (tester) async {
    _setDesktopViewport(tester);
    final repo = _GatedCollectionBackend(initialCollections: {
      'saints': [AdminDoc('s1', {'nameAr': 'مارمرقس', 'nameEn': 'St. Mark', 'visible': true, 'order': 1})],
    });
    await tester.pumpWidget(adminTestApp(Scaffold(body: CollectionListScreen(repo: repo, def: saintsDef))));
    await tester.pumpAndSettle();

    final delBtn = find.byKey(const ValueKey('delete-s1'));
    await tester.tap(delBtn);
    await tester.tap(delBtn, warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
    await tester.pumpAndSettle();
    expect(repo.updates, isEmpty);

    await tester.tap(delBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(repo.updates.length, 1);
  });

  testWidgets('category delete rapid double-tap during async pre-fetch opens 1 dialog and runs 1 batch', (tester) async {
    _setDesktopViewport(tester);
    final preFetchGate = Completer<void>();
    final repo = _GatedCollectionBackend(initialCollections: {
      'categories': [AdminDoc('c1', {'titleAr': 'الأنشطة', 'titleEn': 'Activities', 'slug': 'act', 'visible': true, 'order': 1})],
      'entries': [AdminDoc('e1', {'categoryId': 'c1', 'titleAr': 'نشاط', 'visible': true})],
      'pages': const [],
    })
      ..activeOnceGate = preFetchGate;
    await tester.pumpWidget(adminTestApp(Scaffold(body: CollectionListScreen(repo: repo, def: categoriesDef))));
    await tester.pumpAndSettle();

    final delBtn = find.byKey(const ValueKey('delete-c1'));
    await tester.tap(delBtn);
    await tester.pump();
    await tester.tap(delBtn, warnIfMissed: false);
    await tester.pump();
    expect(repo.getActiveOnceCalls, 2);

    preFetchGate.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('deleteCategoryDialog')), findsOneWidget);

    await tester.tap(find.byType(FilledButton).last);
    await tester.pumpAndSettle();
    expect(repo.batchCalls.length, 1);
  });

  testWidgets('trash permanent delete rapid double-tap opens 1 dialog and deletes once', (tester) async {
    _setDesktopViewport(tester);
    final repo = _GatedCollectionBackend(initialCollections: {
      'saints': [
        AdminDoc('s-del', {
          'nameAr': 'عنصر محذوف',
          'nameEn': 'Trashed Saint',
          'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 1)),
          'order': 1,
        }),
      ],
    });
    await tester.pumpWidget(adminTestApp(Scaffold(body: CollectionListScreen(repo: repo, def: saintsDef))));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('filter-deleted')));
    await tester.pumpAndSettle();

    final permBtn = find.byKey(const ValueKey('permDelete-saints-s-del'));
    await tester.tap(permBtn);
    await tester.tap(permBtn, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(repo.deletedIds, ['saints/s-del']);
  });

  testWidgets('_bulkDelete holds _bulkBusy across confirm dialog and deleteBatch and resets on cancel/completion',
      (tester) async {
    _setDesktopViewport(tester);
    final repo = _GatedCollectionBackend(initialCollections: {
      'saints': [
        AdminDoc('s1', {'nameAr': 'قديس 1', 'nameEn': 'Saint 1', 'visible': true, 'order': 1}),
        AdminDoc('s2', {'nameAr': 'قديس 2', 'nameEn': 'Saint 2', 'visible': true, 'order': 2}),
      ],
    });
    await tester.pumpWidget(adminTestApp(Scaffold(body: CollectionListScreen(repo: repo, def: saintsDef))));
    await tester.pumpAndSettle();

    await _selectBulkRows(tester, ['s1', 's2']);
    final bulkDel = find.byKey(const Key('bulk-delete'));
    await tester.tap(bulkDel);
    await tester.tap(bulkDel, warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    _expectBulkBarBusy(tester, busy: true);

    await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
    await tester.pumpAndSettle();
    _expectBulkBarBusy(tester, busy: false);
    expect(repo.batchCalls, isEmpty);

    await tester.tap(bulkDel);
    await tester.pumpAndSettle();
    _expectBulkBarBusy(tester, busy: true);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(repo.batchCalls.length, 1);
    expect(find.byKey(const Key('bulk-selection-bar')), findsNothing);
  });

  testWidgets('_bulkDeleteCategories holds _bulkBusy through pre-fetch, dialog, and soft-delete; resets on error/cancel',
      (tester) async {
    _setDesktopViewport(tester);
    final repo = _GatedCollectionBackend(initialCollections: {
      'categories': [
        AdminDoc('c1', {'titleAr': 'قسم 1', 'titleEn': 'Cat 1', 'slug': 'cat-1', 'visible': true, 'order': 1}),
      ],
      'entries': const [],
      'pages': const [],
    })
      ..activeOnceError = StateError('prefetch failed');
    await tester.pumpWidget(adminTestApp(Scaffold(body: CollectionListScreen(repo: repo, def: categoriesDef))));
    await tester.pumpAndSettle();

    await _selectBulkRows(tester, ['c1']);
    final bulkDel = find.byKey(const Key('bulk-delete'));
    await tester.tap(bulkDel);
    await tester.pumpAndSettle();
    _expectBulkBarBusy(tester, busy: false);

    final preFetchGate = Completer<void>();
    repo
      ..activeOnceError = null
      ..activeOnceGate = preFetchGate
      ..getActiveOnceCalls = 0;
    await tester.tap(bulkDel);
    await tester.pump();
    await tester.tap(bulkDel, warnIfMissed: false);
    await tester.pump();
    _expectBulkBarBusy(tester, busy: true);
    expect(repo.getActiveOnceCalls, 2);

    preFetchGate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    _expectBulkBarBusy(tester, busy: true);

    await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
    await tester.pumpAndSettle();
    _expectBulkBarBusy(tester, busy: false);
    expect(repo.batchCalls, isEmpty);

    await tester.tap(bulkDel);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(repo.batchCalls.length, 1);
    expect(find.byKey(const Key('bulk-selection-bar')), findsNothing);
  });
}

void _registerMediaSweepTests() {
  testWidgets('MediaSweepCard blocks double-tap, scan, and backfill while confirmNamedAction is open', (tester) async {
    _setDesktopViewport(tester);
    final now = DateTime.utc(2026, 12, 29, 12);
    final media = _GatedSweepMediaRepo([
      MediaListItem(
        id: 'm-ref-legacy',
        w: 640,
        h: 480,
        bytes: 8000,
        createdAt: now.subtract(const Duration(days: 5)),
        refs: null,
        previewBytes: _tinyPng,
      ),
      MediaListItem(
        id: 'm-orphan',
        w: 640,
        h: 480,
        bytes: 12000,
        createdAt: now.subtract(const Duration(days: 5)),
        refs: const [],
        previewBytes: _tinyPng,
      ),
    ]);
    final repo = _GatedSweepBackend(
      media,
      initialCollections: {
        'saints': [
          AdminDoc('s1', {
            'nameAr': 'قديس',
            'image': {'source': 'inline', 'mediaId': 'm-ref-legacy'},
          }),
        ],
      },
    );

    await tester.pumpWidget(adminTestApp(Scaffold(body: SingleChildScrollView(child: MediaSweepCard(repo: repo, clock: () => now)))));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
    await tester.pumpAndSettle();
    final scansAfterInitial = media.listPageCalls;

    final delBtn = find.byKey(const ValueKey('adv-media-delete'));
    expect(tester.widget<FilledButton>(delBtn).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('adv-media-select-all')));
    await tester.pumpAndSettle();

    await tester.tap(delBtn);
    await tester.tap(delBtn, warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.widget<OutlinedButton>(find.byKey(const ValueKey('adv-media-scan'))).onPressed, isNull);
    expect(tester.widget<OutlinedButton>(find.byKey(const ValueKey('adv-media-backfill'))).onPressed, isNull);
    expect(tester.widget<FilledButton>(delBtn).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
    await tester.pumpAndSettle();
    expect(media.deleteBatchCalls, 0);
    expect(media.listPageCalls, scansAfterInitial);
    expect(tester.widget<OutlinedButton>(find.byKey(const ValueKey('adv-media-scan'))).onPressed, isNotNull);

    // Error during delete releases the guard cleanly so actions re-enable.
    media.deleteError = StateError('r2 timeout');
    await tester.tap(delBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(media.deleteBatchCalls, 1);
    expect(tester.widget<OutlinedButton>(find.byKey(const ValueKey('adv-media-scan'))).onPressed, isNotNull);
    expect(tester.widget<FilledButton>(delBtn).onPressed, isNotNull);

    media.deleteError = null;
    final gate = Completer<void>();
    media.deleteGate = gate;
    await tester.tap(delBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pump();
    expect(media.deleteBatchCalls, 2);

    gate.complete();
    await tester.pumpAndSettle();
    expect(media.deleteBatchCalls, 2);
    expect(tester.widget<OutlinedButton>(find.byKey(const ValueKey('adv-media-scan'))).onPressed, isNotNull);
  });
}

void _registerContactAdminTests() {
  Map<String, dynamic> contactSettingsData() => ContactSettings(const [
        ContactCategory(
          slot: 'c1',
          labelAr: 'حجز قاعة',
          labelEn: 'Hall Booking',
          kind: ContactKinds.booking,
          order: 10,
          subtypes: [
            ContactSubtype('wedding', 'فرح', 'Wedding'),
            ContactSubtype('custom_event', 'مناسبة أخرى', 'Other Event'),
          ],
        ),
        ContactCategory(
          slot: 'c2',
          labelAr: 'استفسار عام',
          labelEn: 'General Inquiry',
          kind: ContactKinds.general,
          order: 20,
        ),
        ContactCategory(
          slot: 'c3',
          labelAr: 'مقترح',
          labelEn: 'Suggestion',
          kind: ContactKinds.suggestion,
          order: 30,
        ),
      ]).toMap();

  testWidgets('ContactCategoriesScreen double-tapping remove subtype or category opens 1 dialog and removes once',
      (tester) async {
    _setDesktopViewport(tester);
    final repo = TestAdminBackend(initialDocs: {'settings/contact': contactSettingsData()});
    await tester.pumpWidget(adminTestApp(ContactCategoriesScreen(repo: repo)));
    await tester.pumpAndSettle();

    final removeSub = find.byKey(const ValueKey('removeSub-c1-custom_event'));
    await tester.ensureVisible(removeSub);
    await tester.tap(removeSub);
    await tester.tap(removeSub, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sub-c1-custom_event')), findsOneWidget);

    await tester.tap(removeSub);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sub-c1-custom_event')), findsNothing);

    final removeCat = find.byKey(const ValueKey('removeCat-c3'));
    await tester.scrollUntilVisible(removeCat, 300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(removeCat);
    await tester.tap(removeCat, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('contactCat-c3')), findsNothing);
  });
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  group('CollectionListScreen AdminActionGuard destructive dialogs', _registerCollectionTests);
  group('MediaSweepCard AdminActionGuard destructive dialogs', _registerMediaSweepTests);
  group('ContactCategoriesScreen AdminActionGuard destructive dialogs', _registerContactAdminTests);
}
