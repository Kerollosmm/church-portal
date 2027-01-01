import 'admin/admin_test_helpers.dart' show triggerDocEditorSave;
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/advanced_owner_screen.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/media_picker_dialog.dart';
import 'package:church_portal/ui/admin/media_sweep_card.dart';
import 'package:church_portal/ui/admin/pending_delete.dart';
import 'package:church_portal/ui/widgets/item_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _TrackedMediaRepo implements MediaRepository {
  final List<MediaListItem> items;
  final Map<String, Uint8List> bytesById = {};
  final Map<String, List<String>?> refsById = {};
  final List<String> uploads = [];
  final List<({String mediaId, String docPath})> addRefCalls = [];
  final List<({String mediaId, String docPath})> releaseCalls = [];
  final List<({List<String> mediaIds, String docPath})> releaseBatchCalls = [];
  final List<String> deletedIds = [];
  final List<({List<String> mediaIds, bool hasSnapshot})> deleteBatchCalls = [];
  final List<({String mediaId, List<String> refs})> setRefsCalls = [];
  final List<({int limit, String? startAfterId, bool decodePreviews})> listPageCalls = [];
  final List<String> loadCalls = [];

  _TrackedMediaRepo({List<MediaListItem> initialItems = const []}) : items = List.of(initialItems) {
    for (final item in items) {
      bytesById[item.id] = item.previewBytes ?? _tinyPng;
      refsById[item.id] = item.refs == null ? null : List<String>.from(item.refs!);
    }
  }

  @override
  String get source => MediaSource.inline;

  @override
  Future<Uint8List?> load(String mediaId) async {
    loadCalls.add(mediaId);
    return bytesById[mediaId];
  }

  @override
  Future<MediaImage> upload(EncodedImage img, {String alt = '', String? initialRef}) async {
    final id = 'up-${uploads.length + 1}';
    uploads.add(id);
    bytesById[id] = img.bytes;
    refsById[id] = [if (initialRef != null && initialRef.isNotEmpty) initialRef];
    return MediaImage.inline(id, alt: alt, w: img.w, h: img.h);
  }

  @override
  Future<void> delete(String mediaId) async {
    if (refsById[mediaId]?.isNotEmpty == true) {
      throw MediaReferencedException(mediaId);
    }
    deletedIds.add(mediaId);
    items.removeWhere((e) => e.id == mediaId);
    bytesById.remove(mediaId);
    refsById.remove(mediaId);
  }

  @override
  Future<({Set<String> deleted, Set<String> skippedReferenced})> deleteUnreferencedBatch(
    Iterable<String> mediaIds, {
    Map<String, List<String>>? committedRefsSnapshot,
  }) async {
    final ids = mediaIds.toList();
    deleteBatchCalls.add((mediaIds: ids, hasSnapshot: committedRefsSnapshot != null));
    final deleted = <String>{};
    final skipped = <String>{};
    for (final mediaId in ids) {
      if (committedRefsSnapshot?[mediaId]?.isNotEmpty == true) {
        skipped.add(mediaId);
        continue;
      }
      try {
        await delete(mediaId);
        deleted.add(mediaId);
      } on MediaReferencedException {
        skipped.add(mediaId);
      }
    }
    return (deleted: deleted, skippedReferenced: skipped);
  }

  @override
  Future<bool> canAddRef(String mediaId, String? docPath) async {
    final list = refsById[mediaId];
    if (list == null) return true;
    if (docPath != null && docPath.isNotEmpty && list.contains(docPath)) return true;
    return list.length < MediaLimits.maxRefs;
  }

  @override
  Future<void> addRef(String mediaId, String docPath) async {
    addRefCalls.add((mediaId: mediaId, docPath: docPath));
    final list = refsById[mediaId];
    // Mirrors FirestoreMediaRepository: legacy ref-less docs stay untracked.
    if (list == null || list.contains(docPath)) return;
    if (list.length >= MediaLimits.maxRefs) {
      throw MediaRefLimitException(mediaId);
    }
    list.add(docPath);
  }

  @override
  Future<int?> removeRef(String mediaId, String docPath) async {
    final list = refsById[mediaId];
    if (list == null) return null;
    list.remove(docPath);
    return list.length;
  }

  @override
  Future<bool> releaseDocMediaRef(String mediaId, String docPath) async {
    releaseCalls.add((mediaId: mediaId, docPath: docPath));
    final list = refsById[mediaId];
    if (list == null) return false; // legacy doc with no refs field
    list.remove(docPath);
    if (list.isEmpty) {
      await delete(mediaId);
      return true;
    }
    return false;
  }

  @override
  Future<Set<String>> releaseDocMediaRefs(Iterable<String> mediaIds, String docPath) async {
    final ids = mediaIds.toList();
    releaseBatchCalls.add((mediaIds: ids, docPath: docPath));
    final deleted = <String>{};
    for (final mediaId in ids) {
      if (await releaseDocMediaRef(mediaId, docPath)) {
        deleted.add(mediaId);
      }
    }
    return deleted;
  }

  @override
  Future<void> setRefs(String mediaId, List<String> refs) async {
    final deduped = refs.where((r) => r.isNotEmpty).toSet().toList();
    if (deduped.length > MediaLimits.maxRefs) {
      throw MediaRefLimitException(mediaId);
    }
    setRefsCalls.add((mediaId: mediaId, refs: deduped));
    refsById[mediaId] = deduped;
  }

  @override
  Future<MediaPage> listPage({int limit = 12, String? startAfterId, bool decodePreviews = true}) async {
    listPageCalls.add((limit: limit, startAfterId: startAfterId, decodePreviews: decodePreviews));
    final startIdx = startAfterId == null ? 0 : (items.indexWhere((e) => e.id == startAfterId) + 1);
    final slice = startIdx >= items.length ? const <MediaListItem>[] : items.skip(startIdx).take(limit).toList();
    final hasMore = startIdx + slice.length < items.length;
    return (
      items: [
        for (final item in slice)
          MediaListItem(
            id: item.id,
            w: item.w,
            h: item.h,
            bytes: item.bytes,
            createdAt: item.createdAt,
            createdBy: item.createdBy,
            refs: refsById[item.id] == null ? null : List<String>.from(refsById[item.id]!),
            previewBytes: decodePreviews ? bytesById[item.id] : null,
          ),
      ],
      nextCursor: hasMore && slice.isNotEmpty ? slice.last.id : null,
      hasMore: hasMore,
    );
  }
}

class _SweepAdminBackend extends AdminBackend {
  final _TrackedMediaRepo trackedMedia;
  final Map<String, List<AdminDoc>> collections;
  final Map<String, Map<String, dynamic>> docs;
  final Set<String> failCollections;
  final List<String> deletedDocs = [];
  final List<String> deletedRevisions = [];

  _SweepAdminBackend({
    required this.trackedMedia,
    Map<String, List<AdminDoc>>? initialCollections,
    Map<String, Map<String, dynamic>>? initialDocs,
    Set<String>? failCollections,
  })  : collections = initialCollections ?? {},
        docs = initialDocs ?? {},
        failCollections = failCollections ?? {};

  @override
  Future<List<AdminDoc>> getCollectionOnce(String collection) async {
    if (failCollections.contains(collection)) {
      throw StateError('failed-$collection');
    }
    return collections[collection] ?? const [];
  }

  @override
  String get actor => 'owner@church.org';

  @override
  MediaRepository get media => trackedMedia;

  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(collections[collection] ?? const []);

  @override
  Stream<AdminDoc?> watchDoc(String path) => Stream.value(
        docs[path] == null ? null : AdminDoc(path.split('/').last, docs[path]!),
      );

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async => id ?? 'new-1';

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    docs[path] = {...?docs[path], ...data};
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {}

  @override
  Future<void> delete(String collection, String id) async {
    deletedDocs.add('$collection/$id');
    collections[collection]?.removeWhere((d) => d.id == id);
  }

  @override
  Future<void> deleteRevision(String collection, String id) async {
    deletedRevisions.add(revisionDocId(collection, id));
    collections[adminRevisionsCollection]?.removeWhere((d) => d.id == revisionDocId(collection, id));
  }

  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async {}

  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {}

  @override
  Future<void> removeAdmin(String uid) async {}
}

Widget _app(Widget child, {Locale locale = const Locale('ar')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: Scaffold(body: child),
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);
  setUp(() => MediaCache.instance.clear());

  group('#165 MediaPickerDialog & DocEditor reuse', () {
    final saintsDef = collectionById('saints')!;

    testWidgets('cover & gallery library picker paginates at 12, hydrates MediaCache, saves addRef without upload',
        (tester) async {
      for (final (locale, width) in [
        (const Locale('ar'), 320.0),
        (const Locale('en'), 400.0),
        (const Locale('ar'), 1400.0),
      ]) {
        MediaCache.instance.clear();
        tester.view.physicalSize = Size(width, 960);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final items = [
          for (var i = 0; i < 15; i++)
            MediaListItem(
              id: 'lib-$i',
              w: 800,
              h: 600,
              bytes: 12000 + i * 100,
              createdAt: DateTime.utc(2026, 11, 20 - i),
              refs: i == 0 ? ['meetings/m1'] : const [],
              previewBytes: _tinyPng,
            ),
        ];
        final media = _TrackedMediaRepo(initialItems: items);
        final savedPayloads = <Map<String, dynamic>>[];

        await tester.pumpWidget(_app(
          DocEditor(
            key: UniqueKey(),
            title: 'Edit Saint',
            fields: saintsDef.fields,
            def: saintsDef,
            data: const {'nameAr': 'مارمينا'},
            docId: 's-1',
            popOnSave: false,
            media: media,
            onSave: (d) async => savedPayloads.add(d),
          ),
          locale: locale,
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'width=$width locale=$locale');

        // Tap cover "Choose existing" / «من المكتبة»
        await tester.ensureVisible(find.byKey(const Key('imageLibraryBtn')));
        await tester.tap(find.byKey(const Key('imageLibraryBtn')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'picker width=$width locale=$locale');
        expect(media.listPageCalls.first.limit, 12);
        expect(find.byKey(const ValueKey('mediaPickerItem-lib-0')), findsOneWidget);
        expect(find.byKey(const ValueKey('mediaPickerItem-lib-12')), findsNothing);
        expect(MediaCache.instance.contains('lib-0'), isTrue);

        // Tap "Load more" / «تحميل المزيد»
        await tester.ensureVisible(find.byKey(const Key('mediaPickerLoadMore')));
        await tester.tap(find.byKey(const Key('mediaPickerLoadMore')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('mediaPickerItem-lib-14')), findsOneWidget);
        expect(find.byKey(const Key('mediaPickerLoadMore')), findsNothing);

        // Select lib-14 for cover
        await tester.ensureVisible(find.byKey(const ValueKey('mediaPickerItem-lib-14')));
        await tester.tap(find.byKey(const ValueKey('mediaPickerItem-lib-14')));
        await tester.pumpAndSettle();

        // Also select lib-0 for gallery
        await tester.ensureVisible(find.byKey(const Key('group-media')));
        await tester.tap(find.byKey(const Key('group-media')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('galleryLibraryBtn')));
        await tester.tap(find.byKey(const Key('galleryLibraryBtn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('mediaPickerItem-lib-0')));
        await tester.pumpAndSettle();

        // Save document -> addRef called for both, zero duplicate uploads
        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();

        expect(media.uploads, isEmpty);
        expect(
          media.addRefCalls,
          containsAll([
            (mediaId: 'lib-14', docPath: 'saints/s-1'),
            (mediaId: 'lib-0', docPath: 'saints/s-1'),
          ]),
        );
        expect(savedPayloads.first['image'], {'source': 'inline', 'mediaId': 'lib-14', 'w': 800, 'h': 600});
      }
    });

    testWidgets('removing a shared photo from Doc A calls releaseDocMediaRef and keeps media alive for Doc B',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final media = _TrackedMediaRepo(initialItems: [
        MediaListItem(
          id: 'shared-1',
          w: 800,
          h: 600,
          bytes: 5000,
          refs: const ['saints/doc-a', 'meetings/doc-b'],
          previewBytes: _tinyPng,
        ),
        MediaListItem(
          id: 'legacy-1',
          w: 800,
          h: 600,
          bytes: 5000,
          refs: null, // legacy doc with no refs
          previewBytes: _tinyPng,
        ),
      ]);

      await tester.pumpWidget(_app(
        DocEditor(
          title: 'Edit Doc A',
          fields: saintsDef.fields,
          def: saintsDef,
          docId: 'doc-a',
          data: const {
            'nameAr': 'القديس أ',
            'image': {'source': 'inline', 'mediaId': 'shared-1'},
            'gallery': [
              {'source': 'inline', 'mediaId': 'legacy-1'},
            ],
          },
          popOnSave: false,
          media: media,
          onSave: (_) async {},
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('imageRemoveBtn')));
      await tester.tap(find.byKey(const Key('imageRemoveBtn')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('group-media')));
      await tester.tap(find.byKey(const Key('group-media')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('galleryRemove-0')));
      await tester.tap(find.byKey(const ValueKey('galleryRemove-0')));
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(
        media.releaseCalls,
        containsAll([
          (mediaId: 'shared-1', docPath: 'saints/doc-a'),
          (mediaId: 'legacy-1', docPath: 'saints/doc-a'),
        ]),
      );
      expect(media.deletedIds, isEmpty);
      expect(media.refsById['shared-1'], ['meetings/doc-b']);
      expect(media.refsById.containsKey('legacy-1'), isTrue);
    });

    test('permanentDeleteFromTrash never deletes shared media or legacy media without refs', () async {
      final media = _TrackedMediaRepo(initialItems: [
        MediaListItem(id: 'shared-1', refs: const ['saints/a', 'saints/b']),
        MediaListItem(id: 'legacy-1', refs: null),
        MediaListItem(id: 'solo-1', refs: const ['saints/a']),
      ]);
      final repo = _SweepAdminBackend(trackedMedia: media);
      final undo = SoftDeleteUndo(isMounted: () => false, onChanged: () {});

      await undo.permanentDeleteFromTrash(
        repo: repo,
        collection: 'saints',
        id: 'a',
        docData: const {
          'image': {'source': 'inline', 'mediaId': 'shared-1'},
          'gallery': [
            {'source': 'inline', 'mediaId': 'legacy-1'},
            {'source': 'inline', 'mediaId': 'solo-1'},
          ],
        },
      );

      expect(media.deletedIds, ['solo-1']);
      expect(media.refsById['shared-1'], ['saints/b']);
      expect(media.refsById.containsKey('legacy-1'), isTrue);
    });

    testWidgets('reusing a legacy ref-less photo keeps it untracked so removing it later never deletes it',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // legacy-1 is still shown by some other doc that is not listed anywhere.
      final media = _TrackedMediaRepo(initialItems: [
        MediaListItem(id: 'legacy-1', w: 800, h: 600, bytes: 5000, refs: null, previewBytes: _tinyPng),
      ]);

      await tester.pumpWidget(_app(
        DocEditor(
          title: 'Edit Doc B',
          fields: saintsDef.fields,
          def: saintsDef,
          docId: 'doc-b',
          data: const {'nameAr': 'القديس ب'},
          popOnSave: false,
          media: media,
          onSave: (_) async {},
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('imageLibraryBtn')));
      await tester.tap(find.byKey(const Key('imageLibraryBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mediaPickerItem-legacy-1')));
      await tester.pumpAndSettle();
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(media.uploads, isEmpty);
      expect(media.refsById['legacy-1'], isNull, reason: 'addRef must not seed refs on a legacy doc');

      await tester.ensureVisible(find.byKey(const Key('imageRemoveBtn')));
      await tester.tap(find.byKey(const Key('imageRemoveBtn')));
      await tester.pumpAndSettle();
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(media.releaseCalls, contains((mediaId: 'legacy-1', docPath: 'saints/doc-b')));
      expect(media.deletedIds, isEmpty);
      expect(media.bytesById.containsKey('legacy-1'), isTrue);
    });

    testWidgets('creating a new document with a reused library photo attaches addRef to the new docId',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final media = _TrackedMediaRepo(initialItems: [
        MediaListItem(
          id: 'lib-new',
          w: 800,
          h: 600,
          bytes: 8000,
          createdAt: DateTime.utc(2026, 11, 20),
          refs: const ['meetings/m1'],
          previewBytes: _tinyPng,
        ),
      ]);

      await tester.pumpWidget(_app(
        DocEditor(
          title: 'New Saint',
          fields: saintsDef.fields,
          def: saintsDef,
          popOnSave: false,
          media: media,
          onSave: (_) async {},
          onSaveWithId: (_) async => 'created-42',
        ),
      ));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'القديس الجديد');
      await tester.ensureVisible(find.byKey(const Key('imageLibraryBtn')));
      await tester.tap(find.byKey(const Key('imageLibraryBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mediaPickerItem-lib-new')));
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(media.uploads, isEmpty);
      expect(media.addRefCalls, [(mediaId: 'lib-new', docPath: 'saints/created-42')]);
    });
  });

  group('#165 AdvancedOwnerScreen Owner Orphan Sweep', () {
    testWidgets('Scan shows orphan count & KB, protects <15m/trash/revision photos, Confirm deletes only orphans, Backfill repairs legacy refs',
        (tester) async {
      final now = DateTime.utc(2026, 11, 29, 12, 0);
      final items = <MediaListItem>[
        // Live doc cover (legacy refs == null -> candidate for backfill)
        MediaListItem(
          id: 'm-live-legacy',
          w: 800,
          h: 600,
          bytes: 15000,
          createdAt: now.subtract(const Duration(days: 30)),
          refs: null,
          previewBytes: _tinyPng,
        ),
        // Soft-deleted trash doc photo (must NOT be deleted!)
        MediaListItem(
          id: 'm-trash',
          w: 800,
          h: 600,
          bytes: 18000,
          createdAt: now.subtract(const Duration(days: 10)),
          refs: const ['pages/trashed-p'],
          previewBytes: _tinyPng,
        ),
        // Revision-referenced photo (must NOT be deleted!)
        MediaListItem(
          id: 'm-rev',
          w: 800,
          h: 600,
          bytes: 12000,
          createdAt: now.subtract(const Duration(days: 5)),
          refs: const [],
          previewBytes: _tinyPng,
        ),
        // Recent unreferenced upload (< 15 min -> protected!)
        MediaListItem(
          id: 'm-recent',
          w: 800,
          h: 600,
          bytes: 20000,
          createdAt: now.subtract(const Duration(minutes: 10)),
          refs: const [],
          previewBytes: _tinyPng,
        ),
        // 22 true orphans (> 15 min old -> deleted in chunks of 20)
        for (var i = 0; i < 22; i++)
          MediaListItem(
            id: 'm-orphan-$i',
            w: 640,
            h: 480,
            bytes: 10000,
            createdAt: now.subtract(Duration(hours: 2 + i)),
            refs: const [],
            previewBytes: _tinyPng,
          ),
      ];

      for (final (locale, width) in [
        (const Locale('ar'), 320.0),
        (const Locale('en'), 400.0),
        (const Locale('ar'), 1400.0),
      ]) {
        MediaCache.instance.clear();
        tester.view.physicalSize = Size(width, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final media = _TrackedMediaRepo(initialItems: items);
        final repo = _SweepAdminBackend(
          trackedMedia: media,
          initialDocs: {
            'settings/features': {'errorReporting': true},
          },
          initialCollections: {
            'saints': [
              AdminDoc('s1', {
                'nameAr': 'مارمينا',
                'image': {'source': 'inline', 'mediaId': 'm-live-legacy'},
              }),
            ],
            'pages': [
              AdminDoc('trashed-p', {
                'titleAr': 'محذوفة',
                'deletedAt': now.subtract(const Duration(days: 2)),
                'image': {'source': 'inline', 'mediaId': 'm-trash'},
              }),
            ],
            adminRevisionsCollection: [
              AdminDoc('alerts__a1', {
                'collection': 'alerts',
                'docId': 'a1',
                'docPath': 'alerts/a1',
                'previous': {
                  'image': {'source': 'inline', 'mediaId': 'm-rev'},
                },
              }),
            ],
          },
        );

        await tester.pumpWidget(_app(
          AdvancedOwnerScreen(
            repo: repo,
            appCheckActive: true,
            onSendTestError: () async => true,
            clock: () => now,
          ),
          locale: locale,
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'adv width=$width locale=$locale');

        Future<void> scrollAndTap(Finder target) async {
          for (var i = 0; i < 8; i++) {
            final box = tester.renderObject<RenderBox>(target);
            final topLeft = box.localToGlobal(Offset.zero);
            final bottom = topLeft.dy + box.size.height;
            if (topLeft.dy >= 80 && bottom <= 1320) break;
            final dy = topLeft.dy < 80 ? 350.0 : -350.0;
            await tester.drag(find.byType(ListView).first, Offset(0, dy));
            await tester.pumpAndSettle();
          }
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        // Scan photos
        await scrollAndTap(find.byKey(const ValueKey('adv-media-scan')));
        expect(tester.takeException(), isNull, reason: 'scan width=$width locale=$locale');

        // Verify listPage was called in pages of 20 (26 items -> 2 calls) with decodePreviews: false
        expect(media.listPageCalls.length, 2);
        expect(media.listPageCalls.first.limit, 20);
        expect(media.listPageCalls.every((c) => c.decodePreviews == false), isTrue);
        expect(MediaCache.instance.contains('m-live-legacy'), isFalse);
        expect(find.byKey(const ValueKey('adv-orphan-m-orphan-0')), findsOneWidget);
        expect(find.byKey(const ValueKey('adv-orphan-m-trash')), findsNothing);
        expect(find.byKey(const ValueKey('adv-orphan-m-rev')), findsNothing);
        expect(find.byKey(const ValueKey('adv-orphan-m-recent')), findsNothing);
        // 22 orphans * 10,000 B = 220 KB
        expect(find.textContaining('220'), findsWidgets);

        // Fail-closed default: 0 selected, delete button disabled until owner selects items.
        expect(
          tester.widget<FilledButton>(find.byKey(const ValueKey('adv-media-delete'))).onPressed,
          isNull,
        );

        // Select all scanned orphans, then delete via confirmNamedAction.
        await scrollAndTap(find.byKey(const ValueKey('adv-media-select-all')));
        await scrollAndTap(find.byKey(const ValueKey('adv-media-delete')));
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.textContaining('22'), findsWidgets);
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();

        expect(media.listPageCalls.length, 2, reason: 'delete must reuse audited media list without re-paginating');
        expect(media.deleteBatchCalls.length, 2);
        expect(media.deleteBatchCalls.every((c) => c.hasSnapshot), isTrue);
        expect(media.deletedIds.length, 22);
        expect(media.deletedIds, everyElement(startsWith('m-orphan-')));
        expect(media.bytesById.keys, containsAll(['m-live-legacy', 'm-trash', 'm-rev', 'm-recent']));

        // Backfill legacy refs (reuses audited metadata without re-paginating)
        await scrollAndTap(find.byKey(const ValueKey('adv-media-backfill')));
        expect(media.listPageCalls.length, 2, reason: 'backfill must reuse audited media list without re-paginating');
        expect(media.setRefsCalls.map((e) => e.mediaId), contains('m-live-legacy'));
        expect(media.refsById['m-live-legacy'], ['saints/s1']);
      }
    });

    testWidgets('sweep delete skips photos referenced after scan & backfill rescans live docs before writing',
        (tester) async {
      final now = DateTime.utc(2026, 11, 29, 12, 0);
      final items = <MediaListItem>[
        MediaListItem(
          id: 'm-live-legacy',
          w: 800,
          h: 600,
          bytes: 15000,
          createdAt: now.subtract(const Duration(days: 30)),
          refs: null,
          previewBytes: _tinyPng,
        ),
        MediaListItem(
          id: 'm-raced-orphan',
          w: 800,
          h: 600,
          bytes: 10000,
          createdAt: now.subtract(const Duration(days: 2)),
          refs: const [],
          previewBytes: _tinyPng,
        ),
        MediaListItem(
          id: 'm-true-orphan',
          w: 800,
          h: 600,
          bytes: 10000,
          createdAt: now.subtract(const Duration(days: 2)),
          refs: const [],
          previewBytes: _tinyPng,
        ),
      ];
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final media = _TrackedMediaRepo(initialItems: items);
      final repo = _SweepAdminBackend(
        trackedMedia: media,
        initialDocs: {
          'settings/features': {'errorReporting': true},
        },
        initialCollections: {
          'saints': [
            AdminDoc('s1', {
              'nameAr': 'مارمينا',
              'image': {'source': 'inline', 'mediaId': 'm-live-legacy'},
            }),
          ],
          'meetings': <AdminDoc>[],
        },
      );

      await tester.pumpWidget(_app(
        AdvancedOwnerScreen(
          repo: repo,
          appCheckActive: true,
          onSendTestError: () async => true,
          clock: () => now,
        ),
      ));
      await tester.pumpAndSettle();

      Future<void> scrollAndTap(Finder target) async {
        await tester.drag(find.byType(ListView).first, const Offset(0, -500));
        await tester.pumpAndSettle();
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await scrollAndTap(find.byKey(const ValueKey('adv-media-scan')));
      expect(find.byKey(const ValueKey('adv-orphan-m-raced-orphan')), findsOneWidget);
      expect(find.byKey(const ValueKey('adv-orphan-m-true-orphan')), findsOneWidget);

      // Select both scanned orphans before concurrent reference is added.
      await scrollAndTap(find.byKey(const ValueKey('adv-media-select-all')));

      // Concurrent editor saves a meeting reusing both m-raced-orphan and m-live-legacy AFTER scan!
      repo.collections['meetings']!.add(AdminDoc('m-new', {
        'nameAr': 'اجتماع جديد',
        'image': {'source': 'inline', 'mediaId': 'm-raced-orphan'},
        'gallery': [
          {'source': 'inline', 'mediaId': 'm-live-legacy'},
        ],
      }));

      await scrollAndTap(find.byKey(const ValueKey('adv-media-delete')));
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      // Only m-true-orphan is deleted; m-raced-orphan is preserved!
      expect(media.deletedIds, ['m-true-orphan']);
      expect(media.bytesById.containsKey('m-raced-orphan'), isTrue);

      await scrollAndTap(find.byKey(const ValueKey('adv-media-backfill')));
      expect(media.refsById['m-live-legacy'], containsAll(['saints/s1', 'meetings/m-new']));
    });

    testWidgets('Owner sweep protects donations inline media, backfills donations/<id>, and fails closed when donations read fails',
        (tester) async {
      final now = DateTime.utc(2026, 11, 29, 12, 0);
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final media = _TrackedMediaRepo(initialItems: [
        MediaListItem(
          id: 'm-don-cover',
          w: 800,
          h: 600,
          bytes: 14000,
          createdAt: now.subtract(const Duration(days: 10)),
          refs: null,
          previewBytes: _tinyPng,
        ),
        MediaListItem(
          id: 'm-orphan-ok',
          w: 640,
          h: 480,
          bytes: 10000,
          createdAt: now.subtract(const Duration(days: 10)),
          refs: const [],
          previewBytes: _tinyPng,
        ),
      ]);
      final repo = _SweepAdminBackend(
        trackedMedia: media,
        initialCollections: {
          'donations': [
            AdminDoc('d1', {
              'titleAr': 'تبرع',
              'image': {'source': 'inline', 'mediaId': 'm-don-cover'},
            }),
          ],
        },
      );

      await tester.pumpWidget(_app(SingleChildScrollView(child: MediaSweepCard(repo: repo, clock: () => now))));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('adv-orphan-m-don-cover')), findsNothing);
      expect(find.byKey(const ValueKey('adv-orphan-m-orphan-ok')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('adv-media-backfill')));
      await tester.pumpAndSettle();
      expect(media.refsById['m-don-cover'], ['donations/d1']);

      // Subsequent scan failure on donations must clear stale results and disable delete.
      repo.failCollections.add('donations');
      await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
      await tester.pumpAndSettle();

      final deleteBtn = tester.widget<FilledButton>(find.byKey(const ValueKey('adv-media-delete')));
      expect(deleteBtn.onPressed, isNull);
      expect(find.byKey(const ValueKey('adv-orphan-m-orphan-ok')), findsNothing);
      expect(find.byKey(const ValueKey('adv-media-backfill')), findsNothing);
    });

    testWidgets('MediaSweepCard opt-in selection, Select all/Clear, partial deletion, preview dialog, and reset',
        (tester) async {
      final now = DateTime.utc(2026, 11, 29, 12, 0);
      final uploadedA = DateTime.utc(2026, 11, 10, 9, 0);
      final uploadedB = DateTime.utc(2026, 11, 15, 14, 0);

      for (final (locale, width) in [
        (const Locale('ar'), 320.0),
        (const Locale('en'), 400.0),
        (const Locale('ar'), 1400.0),
      ]) {
        MediaCache.instance.clear();
        tester.view.physicalSize = Size(width, 1400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final media = _TrackedMediaRepo(initialItems: [
          MediaListItem(
            id: 'm-draft-keep',
            w: 1200,
            h: 900,
            bytes: 30000,
            createdAt: uploadedA,
            refs: const [],
            previewBytes: _tinyPng,
          ),
          MediaListItem(
            id: 'm-old-del',
            w: 800,
            h: 600,
            bytes: 15000,
            createdAt: uploadedB,
            refs: const [],
            previewBytes: _tinyPng,
          ),
          MediaListItem(
            id: 'm-nometa-del',
            w: null,
            h: null,
            bytes: 5000,
            createdAt: null,
            refs: const [],
            previewBytes: _tinyPng,
          ),
        ]);
        final repo = _SweepAdminBackend(trackedMedia: media);

        await tester.pumpWidget(_app(
          SingleChildScrollView(child: MediaSweepCard(repo: repo, clock: () => now)),
          locale: locale,
        ));
        await tester.pumpAndSettle();

        // 1. Scan: all 3 orphans appear unselected; delete button stays disabled.
        await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'scan width=$width locale=$locale');

        expect(tester.widget<FilledButton>(find.byKey(const ValueKey('adv-media-delete'))).onPressed, isNull);
        expect(tester.widget<Checkbox>(find.byKey(const ValueKey('adv-orphan-check-m-draft-keep'))).value, isFalse);
        expect(tester.widget<Checkbox>(find.byKey(const ValueKey('adv-orphan-check-m-old-del'))).value, isFalse);
        expect(tester.widget<Checkbox>(find.byKey(const ValueKey('adv-orphan-check-m-nometa-del'))).value, isFalse);

        // Tile metadata displays dimensions and upload date when present.
        expect(find.textContaining('1200×900'), findsOneWidget);
        expect(find.textContaining('2026-11-10'), findsOneWidget);

        // 2. Select all selects all 3; Clear selection deselects all 3 and disables delete.
        await tester.tap(find.byKey(const ValueKey('adv-media-select-all')));
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(find.byKey(const ValueKey('adv-media-delete'))).onPressed, isNotNull);
        expect(tester.widget<Checkbox>(find.byKey(const ValueKey('adv-orphan-check-m-draft-keep'))).value, isTrue);
        expect(tester.widget<Checkbox>(find.byKey(const ValueKey('adv-orphan-check-m-old-del'))).value, isTrue);
        expect(tester.widget<Checkbox>(find.byKey(const ValueKey('adv-orphan-check-m-nometa-del'))).value, isTrue);

        await tester.tap(find.byKey(const ValueKey('adv-media-select-all')));
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(find.byKey(const ValueKey('adv-media-delete'))).onPressed, isNull);
        expect(tester.widget<Checkbox>(find.byKey(const ValueKey('adv-orphan-check-m-draft-keep'))).value, isFalse);

        // 3. Open preview dialog by tapping thumbnail; verify uncropped BoxFit.contain,
        //    InteractiveViewer, metadata, and synchronized Select/Keep toggle.
        await tester.ensureVisible(find.byKey(const ValueKey('adv-orphan-preview-m-old-del')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('adv-orphan-preview-m-old-del')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'preview width=$width locale=$locale');

        expect(find.byKey(const ValueKey('adv-orphan-preview-dialog')), findsOneWidget);
        expect(find.byKey(const ValueKey('adv-orphan-preview-viewer')), findsOneWidget);
        final previewImage = tester.widget<MediaImageView>(
          find.descendant(
            of: find.byKey(const ValueKey('adv-orphan-preview-viewer')),
            matching: find.byType(MediaImageView),
          ),
        );
        expect(previewImage.fit, BoxFit.contain);
        expect(find.descendant(of: find.byKey(const ValueKey('adv-orphan-preview-dialog')), matching: find.textContaining('800')), findsWidgets);
        expect(find.descendant(of: find.byKey(const ValueKey('adv-orphan-preview-dialog')), matching: find.textContaining('600')), findsWidgets);
        expect(find.descendant(of: find.byKey(const ValueKey('adv-orphan-preview-dialog')), matching: find.textContaining('2026-11-15')), findsOneWidget);

        // Toggle selection inside dialog -> tile checkbox synchronizes immediately.
        await tester.tap(find.byKey(const ValueKey('adv-orphan-preview-toggle')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('adv-orphan-preview-close')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('adv-orphan-preview-dialog')), findsNothing);
        expect(tester.widget<Checkbox>(find.byKey(const ValueKey('adv-orphan-check-m-old-del'))).value, isTrue);

        // Also select m-nometa-del via tile checkbox directly (leaving m-draft-keep unselected).
        await tester.ensureVisible(find.byKey(const ValueKey('adv-orphan-check-m-nometa-del')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('adv-orphan-check-m-nometa-del')));
        await tester.pumpAndSettle();
        expect(tester.widget<Checkbox>(find.byKey(const ValueKey('adv-orphan-check-m-nometa-del'))).value, isTrue);

        // 4. Confirm partial deletion: 2 items, 20 KB (15 KB + 5 KB).
        await tester.ensureVisible(find.byKey(const ValueKey('adv-media-delete')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('adv-media-delete')));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('2')), findsWidgets);
        expect(find.descendant(of: find.byType(AlertDialog), matching: find.textContaining('20')), findsWidgets);

        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();

        // Only the 2 selected items are deleted; m-draft-keep remains visible and unselected.
        expect(media.deletedIds, unorderedEquals(['m-old-del', 'm-nometa-del']));
        expect(media.bytesById.containsKey('m-draft-keep'), isTrue);
        expect(find.byKey(const ValueKey('adv-orphan-m-draft-keep')), findsOneWidget);
        expect(find.byKey(const ValueKey('adv-orphan-m-old-del')), findsNothing);
        expect(find.byKey(const ValueKey('adv-orphan-m-nometa-del')), findsNothing);
        expect(tester.widget<FilledButton>(find.byKey(const ValueKey('adv-media-delete'))).onPressed, isNull);

        // 5. Selecting m-draft-keep then re-scanning or switching repo clears selection.
        await tester.tap(find.byKey(const ValueKey('adv-orphan-check-m-draft-keep')));
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(find.byKey(const ValueKey('adv-media-delete'))).onPressed, isNotNull);

        await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
        await tester.pumpAndSettle();
        expect(tester.widget<FilledButton>(find.byKey(const ValueKey('adv-media-delete'))).onPressed, isNull);
        expect(tester.widget<Checkbox>(find.byKey(const ValueKey('adv-orphan-check-m-draft-keep'))).value, isFalse);

        // Repo change resets scan and selection cleanly.
        final repo2 = _SweepAdminBackend(trackedMedia: _TrackedMediaRepo(initialItems: const []));
        await tester.pumpWidget(_app(
          SingleChildScrollView(child: MediaSweepCard(repo: repo2, clock: () => now)),
          locale: locale,
        ));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('adv-orphan-m-draft-keep')), findsNothing);
        expect(tester.widget<FilledButton>(find.byKey(const ValueKey('adv-media-delete'))).onPressed, isNull);
      }
    });

    testWidgets('rapid preview taps open only one dialog, keep selection toggle active, and use adminStrings zoom tooltips',
        (tester) async {
      MediaCache.instance.clear();
      tester.view.physicalSize = const Size(1200, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 11, 29, 12, 0);
      final media = _TrackedMediaRepo(initialItems: [
        MediaListItem(
          id: 'm-rapid',
          w: 800,
          h: 600,
          bytes: 12000,
          createdAt: now.subtract(const Duration(days: 5)),
          refs: const [],
          previewBytes: _tinyPng,
        ),
      ]);
      final repo = _SweepAdminBackend(trackedMedia: media);

      await tester.pumpWidget(_app(
        SingleChildScrollView(child: MediaSweepCard(repo: repo, clock: () => now)),
        locale: const Locale('en'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
      await tester.pumpAndSettle();

      // Trigger two preview openings before pumping the next frame.
      final previewFinder = find.byKey(const ValueKey('adv-orphan-preview-m-rapid'));
      await tester.tap(previewFinder);
      await tester.tap(previewFinder, warnIfMissed: false);
      await tester.pumpAndSettle();

      // Only one preview dialog must be mounted.
      expect(find.byKey(const ValueKey('adv-orphan-preview-dialog')), findsOneWidget);

      // Zoom buttons use adminStrings tooltips.
      expect(
        tester.widget<IconButton>(find.byKey(const ValueKey('adv-orphan-preview-zoom-out'))).tooltip,
        adminStrings['adv_sweepPreviewZoomOut']![1],
      );
      expect(
        tester.widget<IconButton>(find.byKey(const ValueKey('adv-orphan-preview-zoom-reset'))).tooltip,
        adminStrings['adv_sweepPreviewZoomReset']![1],
      );
      expect(
        tester.widget<IconButton>(find.byKey(const ValueKey('adv-orphan-preview-zoom-in'))).tooltip,
        adminStrings['adv_sweepPreviewZoomIn']![1],
      );

      // Selection callback remains enabled while preview is open.
      await tester.tap(find.byKey(const ValueKey('adv-orphan-preview-toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('adv-orphan-preview-close')));
      await tester.pumpAndSettle();

      // Closing removes the single dialog cleanly (no stale lower dialog underneath).
      expect(find.byKey(const ValueKey('adv-orphan-preview-dialog')), findsNothing);
      expect(tester.widget<Checkbox>(find.byKey(const ValueKey('adv-orphan-check-m-rapid'))).value, isTrue);

      // Opening a preview again after closing works and reflects the updated selection state.
      await tester.tap(previewFinder);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('adv-orphan-preview-dialog')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('adv-orphan-preview-dialog')),
          matching: find.text(adminStrings['adv_sweepPreviewSelectedBadge']![1]),
        ),
        findsOneWidget,
      );
    });
  });

  group('#165 CodeRabbit safety & memory fixes', () {
    final saintsDef = collectionById('saints')!;
    final enc = EncodedImage(_tinyPng, 'image/webp', 800, 600);

    testWidgets('MediaPickerDialog hides recent unsettled uploads, blocks 20-ref items, and drops previewBytes',
        (tester) async {
      final now = DateTime.utc(2026, 11, 29, 12, 0);
      final media = _TrackedMediaRepo(initialItems: [
        MediaListItem(
          id: 'recent-unsettled',
          w: 800,
          h: 600,
          bytes: 5000,
          createdAt: now.subtract(const Duration(minutes: 2)),
          refs: const [],
          previewBytes: _tinyPng,
        ),
        MediaListItem(
          id: 'recent-settled',
          w: 800,
          h: 600,
          bytes: 5000,
          createdAt: now.subtract(const Duration(minutes: 2)),
          refs: const ['meetings/m1'],
          previewBytes: _tinyPng,
        ),
        MediaListItem(
          id: 'at-limit',
          w: 800,
          h: 600,
          bytes: 5000,
          createdAt: now.subtract(const Duration(days: 1)),
          refs: [for (var i = 0; i < 20; i++) 'meetings/m-$i'],
          previewBytes: _tinyPng,
        ),
      ]);

      MediaListItem? picked;
      await tester.pumpWidget(_app(
        Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () async {
              picked = await showMediaPickerDialog(
                ctx,
                media: media,
                currentDocPath: 'saints/s1',
                clock: () => now,
              );
            },
            child: const Text('Open'),
          ),
        ),
      ));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Unsettled recent upload is hidden; settled & limit-reached items are shown.
      expect(find.byKey(const ValueKey('mediaPickerItem-recent-unsettled')), findsNothing);
      expect(find.byKey(const ValueKey('mediaPickerItem-recent-settled')), findsOneWidget);
      expect(find.byKey(const ValueKey('mediaPickerItem-at-limit')), findsOneWidget);

      // Tapping at-limit item keeps dialog open and shows error message.
      await tester.tap(find.byKey(const ValueKey('mediaPickerItem-at-limit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mediaPickerDialog')), findsOneWidget);
      expect(find.text(adminStrings['mediaRefLimitReached']![0]), findsOneWidget);
      expect(picked, isNull);

      // Tapping settled item returns item with previewBytes dropped (MediaCache hydrated).
      await tester.tap(find.byKey(const ValueKey('mediaPickerItem-recent-settled')));
      await tester.pumpAndSettle();
      expect(picked, isNotNull);
      expect(picked!.id, 'recent-settled');
      expect(picked!.previewBytes, isNull);
      expect(MediaCache.instance.contains('recent-settled'), isTrue);
    });

    testWidgets('DocEditor rejects 21st ref before saving content and rolls back pre-attached refs on failure',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final media = _TrackedMediaRepo(initialItems: [
        MediaListItem(
          id: 'nearly-full',
          w: 800,
          h: 600,
          bytes: 5000,
          createdAt: DateTime.utc(2026, 11, 1),
          refs: [for (var i = 0; i < 19; i++) 'meetings/m-$i'],
          previewBytes: _tinyPng,
        ),
      ]);

      var saveCalls = 0;
      await tester.pumpWidget(_app(
        DocEditor(
          title: 'Edit Saint',
          fields: saintsDef.fields,
          def: saintsDef,
          docId: 's-20',
          data: const {'nameAr': 'القديس'},
          popOnSave: false,
          media: media,
          onSave: (_) async => saveCalls++,
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('imageLibraryBtn')));
      await tester.tap(find.byKey(const Key('imageLibraryBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mediaPickerItem-nearly-full')));
      await tester.pumpAndSettle();

      // Another admin claims the 20th slot before this editor clicks Save.
      media.refsById['nearly-full']!.add('alerts/a-20');

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(saveCalls, 0, reason: 'must reject 21st reuse before writing document content');
      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
      expect(media.refsById['nearly-full']!.length, 20);
      expect(media.refsById['nearly-full'], isNot(contains('saints/s-20')));
    });

    testWidgets('new doc attaches cover ref immediately after chunk 0 even if gallery chunk fails',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final media = _TrackedMediaRepo();
      await tester.pumpWidget(_app(
        DocEditor(
          title: 'New Saint',
          fields: saintsDef.fields,
          def: saintsDef,
          popOnSave: false,
          media: media,
          pickImage: () async => _tinyPng,
          prepareImage: (_) async => enc,
          onSave: (_) async {},
          onSaveWithId: (chunk) async {
            if (chunk.containsKey('gallery')) throw StateError('gallery-failed');
            return 'new-99';
          },
        ),
      ));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'القديس');
      await tester.ensureVisible(find.byKey(const Key('imageUploadBtn')));
      await tester.tap(find.byKey(const Key('imageUploadBtn')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('group-media')));
      await tester.tap(find.byKey(const Key('group-media')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('galleryUploadBtn')));
      await tester.tap(find.byKey(const Key('galleryUploadBtn')));
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      // Cover up-1 committed in chunk 0 -> must already have ref ['saints/new-99']!
      expect(media.refsById['up-1'], ['saints/new-99']);
      expect(media.bytesById.containsKey('up-1'), isTrue);
      // Uncommitted gallery upload up-2 was rolled back!
      expect(media.deletedIds, ['up-2']);
    });

    testWidgets('existing doc rollback on save failure releases pre-attached ref without deleting shared media',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final media = _TrackedMediaRepo(initialItems: [
        MediaListItem(
          id: 'shared-lib',
          w: 800,
          h: 600,
          bytes: 5000,
          createdAt: DateTime.utc(2026, 11, 1),
          refs: const ['meetings/m1'],
          previewBytes: _tinyPng,
        ),
      ]);

      await tester.pumpWidget(_app(
        DocEditor(
          title: 'Edit Saint',
          fields: saintsDef.fields,
          def: saintsDef,
          docId: 's-fail',
          data: const {'nameAr': 'القديس'},
          popOnSave: false,
          media: media,
          onSave: (_) async => throw StateError('write-failed'),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('imageLibraryBtn')));
      await tester.tap(find.byKey(const Key('imageLibraryBtn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('mediaPickerItem-shared-lib')));
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      // Pre-attached ref was rolled back, leaving only meetings/m1 and keeping media alive.
      expect(media.refsById['shared-lib'], ['meetings/m1']);
      expect(media.deletedIds, isEmpty);
      expect(media.bytesById.containsKey('shared-lib'), isTrue);
    });
  });
}
