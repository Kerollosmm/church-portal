import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/advanced_owner_screen.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/pending_delete.dart';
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
  final List<String> deletedIds = [];
  final List<({String mediaId, List<String> refs})> setRefsCalls = [];
  final List<({int limit, String? startAfterId})> listPageCalls = [];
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
    deletedIds.add(mediaId);
    items.removeWhere((e) => e.id == mediaId);
    bytesById.remove(mediaId);
    refsById.remove(mediaId);
  }

  @override
  Future<void> addRef(String mediaId, String docPath) async {
    addRefCalls.add((mediaId: mediaId, docPath: docPath));
    final list = refsById[mediaId];
    // Mirrors FirestoreMediaRepository: legacy ref-less docs stay untracked.
    if (list != null && !list.contains(docPath) && list.length < MediaLimits.maxRefs) {
      list.add(docPath);
    }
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
  Future<void> setRefs(String mediaId, List<String> refs) async {
    final capped = refs.take(MediaLimits.maxRefs).toList();
    setRefsCalls.add((mediaId: mediaId, refs: capped));
    refsById[mediaId] = capped;
  }

  @override
  Future<MediaPage> listPage({int limit = 12, String? startAfterId}) async {
    listPageCalls.add((limit: limit, startAfterId: startAfterId));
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
            previewBytes: bytesById[item.id],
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
  final List<String> deletedDocs = [];
  final List<String> deletedRevisions = [];

  _SweepAdminBackend({
    required this.trackedMedia,
    Map<String, List<AdminDoc>>? initialCollections,
    Map<String, Map<String, dynamic>>? initialDocs,
  })  : collections = initialCollections ?? {},
        docs = initialDocs ?? {};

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
        await tester.ensureVisible(find.byKey(const Key('editor-save')));
        await tester.tap(find.byKey(const Key('editor-save')));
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

      await tester.ensureVisible(find.byKey(const Key('editor-save')));
      await tester.tap(find.byKey(const Key('editor-save')));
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
      await tester.ensureVisible(find.byKey(const Key('editor-save')));
      await tester.tap(find.byKey(const Key('editor-save')));
      await tester.pumpAndSettle();

      expect(media.uploads, isEmpty);
      expect(media.refsById['legacy-1'], isNull, reason: 'addRef must not seed refs on a legacy doc');

      await tester.ensureVisible(find.byKey(const Key('imageRemoveBtn')));
      await tester.tap(find.byKey(const Key('imageRemoveBtn')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('editor-save')));
      await tester.tap(find.byKey(const Key('editor-save')));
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

      await tester.ensureVisible(find.byKey(const Key('editor-save')));
      await tester.tap(find.byKey(const Key('editor-save')));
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
          await tester.drag(find.byType(ListView).first, const Offset(0, -500));
          await tester.pumpAndSettle();
          await tester.ensureVisible(target);
          await tester.pumpAndSettle();
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        // Scan photos
        await scrollAndTap(find.byKey(const ValueKey('adv-media-scan')));
        expect(tester.takeException(), isNull, reason: 'scan width=$width locale=$locale');

        // Verify listPage was called in pages of 20 (26 items -> 2 calls)
        expect(media.listPageCalls.length, 2);
        expect(media.listPageCalls.first.limit, 20);
        expect(find.byKey(const ValueKey('adv-orphan-m-orphan-0')), findsOneWidget);
        expect(find.byKey(const ValueKey('adv-orphan-m-trash')), findsNothing);
        expect(find.byKey(const ValueKey('adv-orphan-m-rev')), findsNothing);
        expect(find.byKey(const ValueKey('adv-orphan-m-recent')), findsNothing);
        // 22 orphans * 10,000 B = 220 KB
        expect(find.textContaining('220'), findsWidgets);

        // Delete orphans via confirmNamedAction
        await scrollAndTap(find.byKey(const ValueKey('adv-media-delete')));
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.textContaining('22'), findsWidgets);
        await tester.tap(find.byKey(const ValueKey('confirm-ok')));
        await tester.pumpAndSettle();

        expect(media.deletedIds.length, 22);
        expect(media.deletedIds, everyElement(startsWith('m-orphan-')));
        expect(media.bytesById.keys, containsAll(['m-live-legacy', 'm-trash', 'm-rev', 'm-recent']));

        // Backfill legacy refs
        await scrollAndTap(find.byKey(const ValueKey('adv-media-backfill')));
        expect(media.setRefsCalls.map((e) => e.mediaId), contains('m-live-legacy'));
        expect(media.refsById['m-live-legacy'], ['saints/s1']);
      }
    });
  });
}
