import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/bidi.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/appearance_editor.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_doc_shell.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/pending_delete.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeMediaRepo implements MediaRepository {
  final Set<String> storedIds = {'m-old', 'm-cur'};
  final Map<String, List<String>> refs = {};
  final List<String> deletedIds = [];
  int _seq = 0;

  @override
  String get source => MediaSource.inline;

  @override
  Future<Uint8List?> load(String mediaId) async => null;

  @override
  Future<MediaImage> upload(EncodedImage img, {String alt = '', String? initialRef}) async {
    final id = 'm-up-${++_seq}';
    storedIds.add(id);
    refs[id] = [if (initialRef != null && initialRef.isNotEmpty) initialRef];
    return MediaImage(source: MediaSource.inline, mediaId: id, alt: alt, w: img.w, h: img.h);
  }

  @override
  Future<void> delete(String mediaId) async {
    if (refs[mediaId]?.isNotEmpty == true) {
      throw MediaReferencedException(mediaId);
    }
    deletedIds.add(mediaId);
    storedIds.remove(mediaId);
    refs.remove(mediaId);
  }

  @override
  Future<({Set<String> deleted, Set<String> skippedReferenced})> deleteUnreferencedBatch(
    Iterable<String> mediaIds, {
    Map<String, List<String>>? committedRefsSnapshot,
  }) async {
    final removed = <String>{};
    final skipped = <String>{};
    for (final mediaId in mediaIds) {
      if (committedRefsSnapshot?[mediaId]?.isNotEmpty == true || refs[mediaId]?.isNotEmpty == true) {
        skipped.add(mediaId);
        continue;
      }
      await delete(mediaId);
      removed.add(mediaId);
    }
    return (deleted: removed, skippedReferenced: skipped);
  }

  @override
  Future<bool> canAddRef(String mediaId, String? docPath) async {
    final list = refs[mediaId];
    if (list == null) return true;
    if (docPath != null && docPath.isNotEmpty && list.contains(docPath)) return true;
    return list.length < MediaLimits.maxRefs;
  }

  @override
  Future<void> addRef(String mediaId, String docPath) async {
    final list = refs[mediaId];
    if (list == null || list.contains(docPath)) return;
    if (list.length >= MediaLimits.maxRefs) throw MediaRefLimitException(mediaId);
    list.add(docPath);
  }

  @override
  Future<int?> removeRef(String mediaId, String docPath) async {
    final list = refs[mediaId];
    if (list == null) return null;
    list.remove(docPath);
    return list.length;
  }

  @override
  Future<bool> releaseDocMediaRef(String mediaId, String docPath) async {
    final list = refs[mediaId];
    if (list == null) return false;
    list.remove(docPath);
    if (list.isEmpty) {
      await delete(mediaId);
      return true;
    }
    return false;
  }

  @override
  Future<Set<String>> releaseDocMediaRefs(Iterable<String> mediaIds, String docPath) async {
    final removed = <String>{};
    for (final mediaId in mediaIds) {
      if (await releaseDocMediaRef(mediaId, docPath)) removed.add(mediaId);
    }
    return removed;
  }

  @override
  Future<void> setRefs(String mediaId, List<String> newRefs) async {
    refs[mediaId] = List<String>.from(newRefs);
  }

  @override
  Future<MediaPage> listPage({int limit = 12, String? startAfterId, bool decodePreviews = true}) async =>
      const (items: <MediaListItem>[], nextCursor: null, hasMore: false);
}

class _RevisionAdminBackend extends AdminBackend {
  final Map<String, List<AdminDoc>> collections = {};
  final Map<String, Map<String, dynamic>> docs = {};
  final Map<String, AdminRevision> revisions = {};
  final Map<String, StreamController<AdminDoc?>> _docStreams = {};
  final Map<String, StreamController<List<AdminDoc>>> _colStreams = {};
  final List<String> deletedDocs = [];
  final List<String> deletedRevisions = [];
  final _FakeMediaRepo fakeMedia;
  bool isOwnerActor = true;
  String actorEmail = 'admin@church.org';
  int _seq = 0;
  Future<void> Function()? beforeRevertCommit;

  _RevisionAdminBackend({
    Map<String, List<AdminDoc>>? initialCollections,
    Map<String, Map<String, dynamic>>? initialDocs,
    Map<String, AdminRevision>? initialRevisions,
    _FakeMediaRepo? mediaRepo,
  }) : fakeMedia = mediaRepo ?? _FakeMediaRepo() {
    if (initialCollections != null) {
      for (final e in initialCollections.entries) {
        collections[e.key] = [for (final d in e.value) AdminDoc(d.id, Map<String, dynamic>.from(d.data))];
        for (final d in e.value) {
          docs['${e.key}/${d.id}'] = Map<String, dynamic>.from(d.data);
        }
      }
    }
    if (initialDocs != null) {
      for (final e in initialDocs.entries) {
        docs[e.key] = Map<String, dynamic>.from(e.value);
      }
    }
    if (initialRevisions != null) {
      revisions.addAll(initialRevisions);
    }
  }

  @override
  MediaRepository get media => fakeMedia;

  @override
  String get actor => actorEmail;

  DateTime _nextStamp() => DateTime.utc(2026, 11, 28, 12, 0, ++_seq);

  void _emitDoc(String path) {
    final c = _docStreams[path];
    if (c == null || c.isClosed) return;
    final d = docs[path];
    c.add(d == null ? null : AdminDoc(path.split('/').last, Map<String, dynamic>.from(d)));
  }

  void _emitCol(String col) {
    final c = _colStreams[col];
    if (c == null || c.isClosed) return;
    c.add([for (final d in collections[col] ?? const <AdminDoc>[]) AdminDoc(d.id, Map<String, dynamic>.from(d.data))]);
  }

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    final c = _colStreams.putIfAbsent(collection, () => StreamController<List<AdminDoc>>.broadcast());
    scheduleMicrotask(() => _emitCol(collection));
    return c.stream;
  }

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final c = _docStreams.putIfAbsent(path, () => StreamController<AdminDoc?>.broadcast());
    scheduleMicrotask(() => _emitDoc(path));
    return c.stream;
  }

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async {
    final docId = (id == null || id.isEmpty) ? 'new-${++_seq}' : id;
    final path = '$collection/$docId';
    final next = applyRevisionWriteChunk(docs[path] ?? const <String, dynamic>{}, data)
      ..['updatedAt'] = _nextStamp()
      ..['updatedBy'] = actor;
    docs[path] = next;
    final list = collections.putIfAbsent(collection, () => []);
    final idx = list.indexWhere((d) => d.id == docId);
    if (idx >= 0) {
      list[idx] = AdminDoc(docId, Map<String, dynamic>.from(next));
    } else {
      list.add(AdminDoc(docId, Map<String, dynamic>.from(next)));
    }
    _emitDoc(path);
    _emitCol(collection);
    return docId;
  }

  @override
  Future<DateTime?> saveFresh(
    String collection,
    String id,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
  }) async {
    final path = '$collection/$id';
    final cur = docs[path];
    if (isStaleDoc(cur, expectedExists: true, expectedUpdatedAt: expectedUpdatedAt)) {
      throw StaleDocumentException(path);
    }
    await save(collection, id, data);
    return docs[path]?['updatedAt'] as DateTime?;
  }

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    final next = applyRevisionWriteChunk(docs[path] ?? const <String, dynamic>{}, data)
      ..['updatedAt'] = _nextStamp()
      ..['updatedBy'] = actor;
    docs[path] = next;
    _emitDoc(path);
  }

  @override
  Future<DateTime?> saveDocFresh(
    String path,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
    bool allowCreate = false,
  }) async {
    final cur = docs[path];
    if (cur == null && allowCreate && expectedUpdatedAt == null) {
      await saveDoc(path, data);
      return docs[path]?['updatedAt'] as DateTime?;
    }
    if (isStaleDoc(cur, expectedExists: true, expectedUpdatedAt: expectedUpdatedAt)) {
      throw StaleDocumentException(path);
    }
    await saveDoc(path, data);
    return docs[path]?['updatedAt'] as DateTime?;
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    await save(collection, id, data);
  }

  @override
  Future<void> delete(String collection, String id) async {
    deletedDocs.add('$collection/$id');
    docs.remove('$collection/$id');
    collections[collection]?.removeWhere((d) => d.id == id);
    _emitDoc('$collection/$id');
    _emitCol(collection);
  }

  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async {}

  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {}

  @override
  Future<void> removeAdmin(String uid) async {}

  @override
  Future<AdminRevision?> getRevision(String collection, String docId) async =>
      revisions[revisionDocId(collection, docId)];

  @override
  Future<AdminRevision?> saveRevision(AdminRevision revision, {DateTime? expectedDocUpdatedAt}) async {
    if (revision.ownerOnly && !isOwnerActor) {
      throw StateError('permission-denied');
    }
    final existing = revisions[revision.id];
    if (existing != null && existing.ownerOnly && !isOwnerActor) {
      throw StateError('permission-denied');
    }
    if (expectedDocUpdatedAt != null) {
      final cur = docs[revision.docPath];
      final curUpdated = cur?['updatedAt'] is DateTime ? cur!['updatedAt'] as DateTime : null;
      if (!sameTimestamp(curUpdated, expectedDocUpdatedAt)) return null;
    }
    final saved = AdminRevision(
      collection: revision.collection,
      docId: revision.docId,
      docPath: revision.docPath,
      previous: deepCopyRevisionValue(revision.previous) as Map<String, dynamic>,
      removedKeys: List<String>.from(revision.removedKeys),
      ownerOnly: revision.ownerOnly,
      savedAt: _nextStamp(),
      savedBy: actor,
    );
    revisions[revision.id] = saved;
    return saved;
  }

  @override
  Future<void> deleteRevision(String collection, String docId) async {
    final revId = revisionDocId(collection, docId);
    final existing = revisions[revId];
    if (existing != null && existing.ownerOnly && !isOwnerActor) {
      throw StateError('permission-denied');
    }
    deletedRevisions.add(revId);
    revisions.remove(revId);
  }

  @override
  Future<RevertResult> revertWithRevision({
    required AdminRevision revision,
    required List<Map<String, dynamic>> docWriteChunks,
    required Map<String, dynamic> currentDocData,
    required DateTime? expectedDocUpdatedAt,
    required DateTime? expectedRevSavedAt,
    required AdminRevision? Function(Map<String, dynamic> preRevertDoc, AdminRevision currentRev) buildSwappedRevision,
    RevertExtraPlan? extraPlan,
  }) async {
    if (docWriteChunks.isEmpty) {
      throw StateError('revertWithRevision requires at least one write chunk');
    }
    if (revision.ownerOnly && !isOwnerActor) {
      throw StateError('permission-denied');
    }
    final curDoc = docs[revision.docPath];
    if (isStaleDoc(curDoc, expectedExists: true, expectedUpdatedAt: expectedDocUpdatedAt)) {
      throw StaleDocumentException(revision.docPath);
    }
    final curRev = revisions[revision.id];
    if (curRev == null || !sameTimestamp(curRev.savedAt, expectedRevSavedAt)) {
      throw StaleDocumentException('$adminRevisionsCollection/${revision.id}');
    }
    final preRevertDoc = Map<String, dynamic>.from(curDoc!);
    if (beforeRevertCommit != null) {
      await beforeRevertCommit!();
    }
    var projectedDoc = Map<String, dynamic>.from(preRevertDoc);
    for (final chunk in docWriteChunks) {
      projectedDoc = applyRevisionWriteChunk(projectedDoc, chunk);
    }
    Map<String, Map<String, dynamic>> extraWrites = const {};
    if (extraPlan != null) {
      final extraDocs = <String, Map<String, dynamic>?>{
        for (final path in extraPlan.readPaths)
          path: docs[path] == null ? null : Map<String, dynamic>.from(docs[path]!),
      };
      extraWrites = extraPlan.buildWrites(Map<String, dynamic>.from(projectedDoc), extraDocs);
    }
    for (final chunk in docWriteChunks) {
      if (revision.collection == 'settings') {
        await saveDoc(revision.docPath, chunk);
      } else {
        await save(revision.collection, revision.docId, chunk);
      }
    }
    for (final e in extraWrites.entries) {
      if (e.value.isNotEmpty) {
        await saveDoc(e.key, e.value);
      }
    }
    final swapped = buildSwappedRevision(preRevertDoc, curRev);
    AdminRevision? savedRev;
    if (swapped != null) {
      savedRev = await saveRevision(swapped);
    } else {
      await deleteRevision(revision.collection, revision.docId);
    }
    final latestDoc = docs[revision.docPath]!;
    return (
      docData: Map<String, dynamic>.from(latestDoc),
      updatedAt: latestDoc['updatedAt'] as DateTime?,
      swappedRevision: savedRev,
    );
  }
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('#160 Permanent delete revision cleanup', () {
    test('permanentDeleteFromTrash removes admin_revisions/{revId} and revision media', () async {
      final repo = _RevisionAdminBackend(
        initialCollections: {
          'liturgies': [
            AdminDoc('sun-1', {
              'nameAr': 'القداس',
              'image': {'source': 'inline', 'mediaId': 'm-cur'},
              'deletedAt': DateTime.utc(2026, 11, 20),
            }),
          ],
        },
        initialRevisions: {
          'liturgies__sun-1': AdminRevision(
            collection: 'liturgies',
            docId: 'sun-1',
            docPath: 'liturgies/sun-1',
            previous: const {
              'image': {'source': 'inline', 'mediaId': 'm-old'},
            },
            savedAt: DateTime.utc(2026, 11, 19),
            savedBy: 'admin@church.org',
          ),
        },
        mediaRepo: _FakeMediaRepo()
          ..refs.addAll({
            'm-cur': ['liturgies/sun-1'],
            'm-old': ['liturgies/sun-1'],
          }),
      );
      final undo = SoftDeleteUndo(isMounted: () => false, onChanged: () {});

      await undo.permanentDeleteFromTrash(
        repo: repo,
        collection: 'liturgies',
        id: 'sun-1',
        docData: repo.docs['liturgies/sun-1']!,
      );

      expect(repo.deletedDocs, ['liturgies/sun-1']);
      expect(repo.deletedRevisions, ['liturgies__sun-1']);
      expect(repo.revisions.containsKey('liturgies__sun-1'), isFalse);
      expect(repo.fakeMedia.deletedIds, containsAll(['m-cur', 'm-old']));
    });
  });

  Widget wrap(Widget child, {Locale locale = const Locale('ar')}) => MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: child,
      );

  group('#160 DocEditor & CollectionListScreen Revert Last Save', () {
    testWidgets('edit -> save -> reopen -> revert dialog -> confirm restores & swaps revision', (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _RevisionAdminBackend(
        initialCollections: {
          'liturgies': [
            AdminDoc('sun-1', {
              'type': 'mass',
              'nameAr': 'القداس الأول',
              'weekday': 7,
              'start': '07:00',
              'visible': true,
              'sample': false,
              'order': 10,
              'deletedAt': null,
              'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
              'updatedBy': 'editor1@church.org',
            }),
          ],
        },
      );
      final litDef = collectionById('liturgies')!;

      await tester.pumpWidget(wrap(CollectionListScreen(repo: repo, def: litDef)));
      await tester.pumpAndSettle();

      // Open existing liturgy item
      await tester.tap(find.text('القداس الأول'));
      await tester.pumpAndSettle();
      // Initially no revision exists
      expect(find.byKey(const Key('editor-revert-last-save')), findsNothing);

      // Edit nameAr and save
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'القداس المعدل');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();

      expect(repo.docs['liturgies/sun-1']!['nameAr'], 'القداس المعدل');
      final rev1 = repo.revisions['liturgies__sun-1'];
      expect(rev1, isNotNull);
      expect(rev1!.previous, {'nameAr': 'القداس الأول'});

      // Reopen the doc -> "رجّع آخر حفظ" is visible
      await tester.tap(find.text('القداس المعدل'));
      await tester.pumpAndSettle();
      final revertBtn = find.byKey(const Key('editor-revert-last-save'));
      expect(revertBtn, findsOneWidget);
      await tester.ensureVisible(revertBtn);
      await tester.tap(revertBtn);
      await tester.pumpAndSettle();

      // Confirmation dialog shows diff + metadata line
      final diffList = find.byKey(const ValueKey('save-diff-list'));
      expect(diffList, findsOneWidget);
      expect(find.byKey(const ValueKey('revert-meta-line')), findsOneWidget);
      expect(
        find.descendant(
          of: diffList,
          matching: find.text('${firstStrongIsolate('القداس المعدل')} ← ${firstStrongIsolate('القداس الأول')}'),
        ),
        findsOneWidget,
      );

      // Cancel does not revert
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.docs['liturgies/sun-1']!['nameAr'], 'القداس المعدل');

      // Confirm revert -> restores value & swaps revision
      await tester.tap(revertBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(repo.docs['liturgies/sun-1']!['nameAr'], 'القداس الأول');
      final rev2 = repo.revisions['liturgies__sun-1'];
      expect(rev2, isNotNull);
      expect(rev2!.previous, {'nameAr': 'القداس المعدل'});

      // Undo the revert with one click -> restores 'القداس المعدل'
      await tester.ensureVisible(find.byKey(const Key('editor-revert-last-save')));
      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();
      expect(
        find.text('${firstStrongIsolate('القداس الأول')} ← ${firstStrongIsolate('القداس المعدل')}'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.docs['liturgies/sun-1']!['nameAr'], 'القداس المعدل');
    });

    testWidgets('replacing inline cover image keeps revision media alive until overwritten by next save',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _RevisionAdminBackend(
        initialCollections: {
          'alerts': [
            AdminDoc('a-1', {
              'titleAr': 'تنبيه',
              'image': {'source': 'inline', 'mediaId': 'm-old'},
              'active': true,
              'visible': true,
              'sample': false,
              'order': 10,
              'deletedAt': null,
              'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
              'updatedBy': 'admin@church.org',
            }),
          ],
        },
        mediaRepo: _FakeMediaRepo()
          ..refs['m-old'] = ['alerts/a-1'],
      );
      final alertDef = collectionById('alerts')!;
      // Valid 1x1 transparent PNG bytes so Image.memory decodes cleanly.
      final dummyBytes = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      );

      Future<void> openEditorAndUploadImage(String titleText) async {
        await tester.pumpWidget(wrap(
          DocEditor(
            title: 'تعديل تنبيه',
            def: alertDef,
            fields: alertDef.fields,
            docId: 'a-1',
            data: repo.docs['alerts/a-1'],
            repo: repo,
            media: repo.media,
            popOnSave: false,
            pickImage: () async => dummyBytes,
            prepareImage: (b) async => EncodedImage(b, 'image/png', 100, 100),
            onSave: (data) async => repo.save('alerts', 'a-1', data),
            onSaveFresh: (data, expected) => repo.saveFresh('alerts', 'a-1', data, expectedUpdatedAt: expected),
          ),
        ));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const ValueKey('field-titleAr')), titleText);
        final uploadBtn = find.byKey(const Key('imageUploadBtn'));
        await tester.ensureVisible(uploadBtn);
        await tester.tap(uploadBtn);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const ValueKey('unsaved-bar-save')));
        await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
        await tester.pumpAndSettle();
      }

      // Save 1: replaces m-old -> m-up-1. m-old MUST stay alive for revert!
      await openEditorAndUploadImage('تنبيه ١');
      expect((repo.docs['alerts/a-1']!['image'] as Map)['mediaId'], 'm-up-1');
      expect(repo.fakeMedia.deletedIds, isEmpty);
      expect(repo.fakeMedia.storedIds.contains('m-old'), isTrue);

      // Revert -> restores m-old, keeps m-up-1 alive in swapped revision!
      await tester.ensureVisible(find.byKey(const Key('editor-revert-last-save')));
      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect((repo.docs['alerts/a-1']!['image'] as Map)['mediaId'], 'm-old');
      expect(repo.fakeMedia.deletedIds, isEmpty);

      // Save 2: replaces m-old -> m-up-2. Overwritten prior revision's m-up-1 is deleted; m-old stays alive!
      await openEditorAndUploadImage('تنبيه ٢');
      expect((repo.docs['alerts/a-1']!['image'] as Map)['mediaId'], 'm-up-2');
      expect(repo.fakeMedia.deletedIds, ['m-up-1']);
      expect(repo.fakeMedia.storedIds.contains('m-old'), isTrue);
    });

    testWidgets('pages revert blocks on taken slug and stale doc exception', (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final pagesDef = collectionById('pages')!;
      final repo = _RevisionAdminBackend(
        initialCollections: {
          'pages': [
            AdminDoc('p-1', {
              'titleAr': 'صفحة جديدة',
              'slug': 'new-slug',
              'placement': 'link',
              'showInNav': false,
              'visible': true,
              'sample': false,
              'order': 10,
              'deletedAt': null,
              'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
              'updatedBy': 'admin@church.org',
            }),
          ],
        },
        initialRevisions: {
          'pages__p-1': AdminRevision(
            collection: 'pages',
            docId: 'p-1',
            docPath: 'pages/p-1',
            previous: const {'slug': 'old-slug'},
            savedAt: DateTime.utc(2026, 11, 20, 8, 0),
            savedBy: 'admin@church.org',
          ),
        },
      );

      await tester.pumpWidget(wrap(
        DocEditor(
          title: 'تعديل صفحة',
          def: pagesDef,
          fields: pagesDef.fields,
          docId: 'p-1',
          data: repo.docs['pages/p-1'],
          repo: repo,
          takenSlugs: const {'old-slug'},
          popOnSave: false,
          onSave: (data) async => repo.save('pages', 'p-1', data),
          onSaveFresh: (data, expected) => repo.saveFresh('pages', 'p-1', data, expectedUpdatedAt: expected),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('editor-revert-last-save')));
      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      // Slug collision prevented revert
      expect(repo.docs['pages/p-1']!['slug'], 'new-slug');
      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);

      // Now test StaleDocumentException when doc is modified concurrently
      await tester.pumpWidget(wrap(
        DocEditor(
          title: 'تعديل صفحة',
          def: pagesDef,
          fields: pagesDef.fields,
          docId: 'p-1',
          data: repo.docs['pages/p-1'],
          repo: repo,
          takenSlugs: const {},
          popOnSave: false,
          onSave: (data) async => repo.save('pages', 'p-1', data),
          onSaveFresh: (data, expected) => repo.saveFresh('pages', 'p-1', data, expectedUpdatedAt: expected),
        ),
      ));
      await tester.pumpAndSettle();

      // Simulate another admin saving concurrently
      await repo.save('pages', 'p-1', {'titleAr': 'تعديل متزامن'});
      await tester.ensureVisible(find.byKey(const Key('editor-revert-last-save')));
      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(repo.docs['pages/p-1']!['slug'], 'new-slug');
      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
    });
  });

  group('#160 ChurchInfoScreen & FeaturesScreen Revert + Isolation + Responsive', () {
    testWidgets('FeaturesScreen saves & reverts via featuresSaveWrites and enforces ownerOnly/key isolation',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _RevisionAdminBackend(
        initialDocs: {
          'settings/features': {
            'theme': 'goldenHour',
            'copticStrip': 'all',
            'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
          },
        },
      );

      await tester.pumpWidget(wrap(AppearanceScreen(repo: repo, isOwner: true)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editor-revert-last-save')), findsNothing);

      // Change theme to navy and save
      await tester.scrollUntilVisible(find.byKey(const ValueKey('theme-navy')), 300,
          scrollable: find.byType(Scrollable).first);
      await tester.drag(find.byType(ListView).first, const Offset(0, -180));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('theme-navy')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(repo.docs['settings/features']!['theme'], 'navy');
      expect(repo.revisions['settings__features']?.previous, {'theme': 'goldenHour'});

      // Key isolation: todaySettingsDoc and FeaturesScreen must NOT see AppearanceScreen's 'theme' revision
      await tester.pumpWidget(wrap(ChurchInfoScreen(repo: repo, doc: todaySettingsDoc, isOwner: false)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editor-revert-last-save')), findsNothing);
      await tester.pumpWidget(wrap(FeaturesScreen(repo: repo, isOwner: true)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editor-revert-last-save')), findsNothing);

      // Reopen AppearanceScreen -> revert button visible -> confirm -> restores goldenHour
      await tester.pumpWidget(wrap(AppearanceScreen(repo: repo, isOwner: true)));
      await tester.pumpAndSettle();
      final revertBtn = find.byKey(const Key('editor-revert-last-save'));
      expect(revertBtn, findsOneWidget);
      await tester.tap(revertBtn);
      await tester.pumpAndSettle();
      expect(
        find.text('${firstStrongIsolate('كحلي')} ← ${firstStrongIsolate('الساعة الذهبية (الافتراضي)')}'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(repo.docs['settings/features']!['theme'], 'goldenHour');
      expect(repo.revisions['settings__features']?.previous, {'theme': 'navy'});

      // Owner-only revision hidden from non-owner editor
      repo.revisions['settings__features'] = AdminRevision(
        collection: 'settings',
        docId: 'features',
        docPath: 'settings/features',
        previous: const {'englishEnabled': false},
        ownerOnly: true,
        savedAt: DateTime.utc(2026, 11, 21, 9, 0),
        savedBy: 'owner@church.org',
      );
      await tester.pumpWidget(wrap(FeaturesScreen(key: const ValueKey('features-non-owner'), repo: repo, isOwner: false)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editor-revert-last-save')), findsNothing);
    });

    testWidgets('ChurchInfoScreen records revision on save and reverts cleanly', (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _RevisionAdminBackend(
        initialDocs: {
          'settings/church': {
            'nameAr': 'كنيسة قديمة',
            'nameEn': 'Old Church',
            'addressAr': 'شارع ٤٥',
            'sample': false,
            'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
          },
        },
      );

      await tester.pumpWidget(wrap(ChurchInfoScreen(repo: repo, doc: churchInfoDoc)));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'كنيسة جديدة');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(repo.docs['settings/church']!['nameAr'], 'كنيسة جديدة');
      expect(repo.revisions['settings__church']?.previous['nameAr'], 'كنيسة قديمة');

      final revertBtn = find.byKey(const Key('editor-revert-last-save'));
      expect(revertBtn, findsOneWidget);
      await tester.ensureVisible(revertBtn);
      await tester.tap(revertBtn);
      await tester.pumpAndSettle();
      expect(
        find.text('${firstStrongIsolate('كنيسة جديدة')} ← ${firstStrongIsolate('كنيسة قديمة')}'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(repo.docs['settings/church']!['nameAr'], 'كنيسة قديمة');
    });

    for (final width in [320.0, 400.0, 1400.0]) {
      for (final locale in [const Locale('ar'), const Locale('en')]) {
        testWidgets('DocEditor and FeaturesScreen render without overflow at ${width.toInt()}px (${locale.languageCode})',
            (tester) async {
          tester.view.physicalSize = Size(width, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final pagesDef = collectionById('pages')!;
          final repo = _RevisionAdminBackend(
            initialCollections: {
              'pages': [
                AdminDoc('p-1', {
                  'titleAr': 'عنوان طويل جدًا للصفحة التجريبية لاختبار الالتفاف',
                  'slug': 'p-1',
                  'placement': 'link',
                  'visible': true,
                  'sample': false,
                  'order': 10,
                  'deletedAt': null,
                  'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
                }),
              ],
            },
            initialDocs: {
              'settings/features': {
                'heroTitleAr': 'عنوان جديد',
                'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
              },
            },
            initialRevisions: {
              'pages__p-1': AdminRevision(
                collection: 'pages',
                docId: 'p-1',
                docPath: 'pages/p-1',
                previous: const {'titleAr': 'عنوان قديم'},
                savedAt: DateTime.utc(2026, 11, 20, 8, 0),
                savedBy: 'admin@church.org',
              ),
              'settings__features': AdminRevision(
                collection: 'settings',
                docId: 'features',
                docPath: 'settings/features',
                previous: const {'heroTitleAr': 'عنوان قديم'},
                savedAt: DateTime.utc(2026, 11, 20, 8, 0),
                savedBy: 'admin@church.org',
              ),
            },
          );

          await tester.pumpWidget(wrap(
            DocEditor(
              title: 'Edit Page',
              def: pagesDef,
              fields: pagesDef.fields,
              docId: 'p-1',
              data: repo.docs['pages/p-1'],
              repo: repo,
              onSave: (data) async => repo.save('pages', 'p-1', data),
            ),
            locale: locale,
          ));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('editor-revert-last-save')), findsOneWidget);
          expect(tester.takeException(), isNull);

          await tester.pumpWidget(wrap(FeaturesScreen(repo: repo, isOwner: true), locale: locale));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('editor-revert-last-save')), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('dirty DocEditor warns that unsaved form edits will be discarded when reverting', (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final litDef = collectionById('liturgies')!;
      final repo = _RevisionAdminBackend(
        initialCollections: {
          'liturgies': [
            AdminDoc('sun-1', {
              'type': 'mass',
              'nameAr': 'القداس الحالي',
              'weekday': 7,
              'start': '07:00',
              'visible': true,
              'sample': false,
              'order': 10,
              'deletedAt': null,
              'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
            }),
          ],
        },
        initialRevisions: {
          'liturgies__sun-1': AdminRevision(
            collection: 'liturgies',
            docId: 'sun-1',
            docPath: 'liturgies/sun-1',
            previous: const {'nameAr': 'القداس الأول'},
            savedAt: DateTime.utc(2026, 11, 20, 8, 0),
            savedBy: 'admin@church.org',
          ),
        },
      );

      await tester.pumpWidget(wrap(
        DocEditor(
          title: 'تعديل قداس',
          def: litDef,
          fields: litDef.fields,
          docId: 'sun-1',
          data: repo.docs['liturgies/sun-1'],
          repo: repo,
          popOnSave: false,
          onSave: (data) async => repo.save('liturgies', 'sun-1', data),
          onSaveFresh: (data, expected) => repo.saveFresh('liturgies', 'sun-1', data, expectedUpdatedAt: expected),
        ),
      ));
      await tester.pumpAndSettle();

      // Make an unsaved edit without saving
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'تعديل غير محفوظ');
      await tester.pump();

      await tester.ensureVisible(find.byKey(const Key('editor-revert-last-save')));
      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();

      expect(find.text(adminStrings['revertConfirmSummaryDiscardUnsaved']![0]), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(repo.docs['liturgies/sun-1']!['nameAr'], 'القداس الحالي');
    });

    test('#160 revert copy clearly states restoring previous saved version before {u} at {t}', () {
      for (final langIndex in [0, 1]) {
        final summary = adminStrings['revertConfirmSummary']![langIndex];
        final discardSummary = adminStrings['revertConfirmSummaryDiscardUnsaved']![langIndex];
        final meta = adminStrings['revertSavedMeta']![langIndex];

        expect(summary, isNotEmpty);
        expect(discardSummary, isNot(startsWith('سيتم تجاهل التعديلات غير المحفوظة')));
        expect(discardSummary, isNot(startsWith('Unsaved edits')));
        expect(meta, contains('{u}'));
        expect(meta, contains('{t}'));
        if (langIndex == 0) {
          expect(summary, contains('القيم السابقة للحقول التي تغيّرت'));
          expect(discardSummary, startsWith('سيتم استعادة القيم السابقة للحقول التي تغيّرت'));
          expect(meta, contains('القيم السابقة'));
          expect(meta, contains('قبل'));
        } else {
          expect(summary.toLowerCase(), contains('previous values of the fields changed'));
          expect(discardSummary.toLowerCase(), startsWith('the previous values of the fields changed'));
          expect(meta.toLowerCase(), contains('previous values'));
          expect(meta.toLowerCase(), contains('before'));
        }
      }
    });

    testWidgets('blocks season key revert when active linked services reference current key, while allowing name revert',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final seasonsDef = collectionById('seasons')!;
      final repo = _RevisionAdminBackend(
        initialCollections: {
          'seasons': [
            AdminDoc('s1', {
              'key': 'apostles',
              'nameAr': 'صوم الرسل',
              'active': true,
              'startsAt': DateTime.utc(2026, 6, 1),
              'endsAt': DateTime.utc(2026, 7, 12),
              'deletedAt': null,
              'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
            }),
          ],
          'liturgies': [
            AdminDoc('l1', {
              'type': 'mass',
              'nameAr': 'قداس الصوم',
              'seasonKey': 'apostles',
              'start': '07:00',
              'deletedAt': null,
            }),
          ],
        },
        initialRevisions: {
          'seasons__s1': AdminRevision(
            collection: 'seasons',
            docId: 's1',
            docPath: 'seasons/s1',
            previous: const {'key': 'fast'},
            savedAt: DateTime.utc(2026, 11, 20, 8, 0),
            savedBy: 'admin@church.org',
          ),
        },
      );

      await tester.pumpWidget(wrap(
        DocEditor(
          title: 'تعديل موسم',
          def: seasonsDef,
          fields: seasonsDef.fields,
          docId: 's1',
          data: repo.docs['seasons/s1'],
          repo: repo,
          linkedServices: repo.collections['liturgies']!,
          popOnSave: false,
          onSave: (data) async => repo.save('seasons', 's1', data),
          onSaveFresh: (data, expected) => repo.saveFresh('seasons', 's1', data, expectedUpdatedAt: expected),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('editor-revert-last-save')));
      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      // Key revert must be blocked so linked service l1 is not orphaned
      expect(repo.docs['seasons/s1']!['key'], 'apostles');
      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);

      // Ordinary season revert (nameAr only, key unchanged) still succeeds even with linked services
      repo.revisions['seasons__s1'] = AdminRevision(
        collection: 'seasons',
        docId: 's1',
        docPath: 'seasons/s1',
        previous: const {'nameAr': 'صوم قديم'},
        savedAt: DateTime.utc(2026, 11, 20, 8, 5),
        savedBy: 'admin@church.org',
      );
      await tester.pumpWidget(wrap(
        DocEditor(
          key: const ValueKey('season-name-revert'),
          title: 'تعديل موسم',
          def: seasonsDef,
          fields: seasonsDef.fields,
          docId: 's1',
          data: repo.docs['seasons/s1'],
          repo: repo,
          linkedServices: repo.collections['liturgies']!,
          popOnSave: false,
          onSave: (data) async => repo.save('seasons', 's1', data),
          onSaveFresh: (data, expected) => repo.saveFresh('seasons', 's1', data, expectedUpdatedAt: expected),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('editor-revert-last-save')));
      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(repo.docs['seasons/s1']!['nameAr'], 'صوم قديم');
    });

    testWidgets('ChurchInfoScreen keeps DocEditor mounted when stream emits mid-revert and shows no stale banner',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _RevisionAdminBackend(
        initialDocs: {
          'settings/church': {
            'nameAr': 'كنيسة جديدة',
            'nameEn': 'New Church',
            'addressAr': 'شارع ٤٥',
            'sample': false,
            'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
          },
        },
        initialRevisions: {
          'settings__church': AdminRevision(
            collection: 'settings',
            docId: 'church',
            docPath: 'settings/church',
            previous: const {'nameAr': 'كنيسة قديمة'},
            savedAt: DateTime.utc(2026, 11, 20, 8, 0),
            savedBy: 'admin@church.org',
          ),
        },
      );

      final revertStarted = Completer<void>();
      final revertGate = Completer<void>();
      repo.beforeRevertCommit = () async {
        revertStarted.complete();
        await revertGate.future;
      };

      await tester.pumpWidget(wrap(ChurchInfoScreen(repo: repo, doc: churchInfoDoc)));
      await tester.pumpAndSettle();

      final editorStateBefore = tester.state<DocEditorState>(find.byType(DocEditor));

      await tester.ensureVisible(find.byKey(const Key('editor-revert-last-save')));
      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pump();
      await revertStarted.future;

      // Simulate Firestore emitting the reverted snapshot while revertWithRevision is still awaiting
      await repo.saveDoc('settings/church', {'nameAr': 'كنيسة قديمة'});
      await tester.pump();

      // Editor MUST stay mounted and MUST NOT show the "updatedElsewhere" stale banner
      expect(identical(tester.state<DocEditorState>(find.byType(DocEditor)), editorStateBefore), isTrue);
      expect(find.byType(MaterialBanner), findsNothing);

      revertGate.complete();
      await tester.pumpAndSettle();

      expect(find.text(adminStrings['reverted']![0]), findsOneWidget);
      expect(find.byType(MaterialBanner), findsNothing);
    });

    testWidgets('DocEditor captures expectedDocUpdatedAt before confirmation so intervening remote save fails stale check',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final pagesDef = collectionById('pages')!;
      final repo = _RevisionAdminBackend(
        initialCollections: {
          'pages': [
            AdminDoc('p-1', {
              'titleAr': 'صفحة حالية',
              'slug': 'p-1',
              'placement': 'link',
              'showInNav': false,
              'visible': true,
              'sample': false,
              'order': 10,
              'deletedAt': null,
              'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
            }),
          ],
        },
        initialRevisions: {
          'pages__p-1': AdminRevision(
            collection: 'pages',
            docId: 'p-1',
            docPath: 'pages/p-1',
            previous: const {'titleAr': 'عنوان قديم'},
            savedAt: DateTime.utc(2026, 11, 20, 8, 0),
            savedBy: 'admin@church.org',
          ),
        },
      );

      await tester.pumpWidget(wrap(
        DocEditor(
          title: 'تعديل صفحة',
          def: pagesDef,
          fields: pagesDef.fields,
          docId: 'p-1',
          data: repo.docs['pages/p-1'],
          watchDoc: () => repo.watchDoc('pages/p-1'),
          repo: repo,
          popOnSave: false,
          onSave: (data) async => repo.save('pages', 'p-1', data),
          onSaveFresh: (data, expected) => repo.saveFresh('pages', 'p-1', data, expectedUpdatedAt: expected),
        ),
      ));
      await tester.pumpAndSettle();

      // Open revert confirmation dialog
      await tester.ensureVisible(find.byKey(const Key('editor-revert-last-save')));
      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();

      // While dialog is open, another admin saves (clean editor accepts remote snapshot & advances _loadedUpdatedAt)
      await repo.save('pages', 'p-1', {'titleAr': 'تعديل متزامن أثناء التأكيد'});
      await tester.pump();

      // Confirm revert -> MUST fail with StaleDocumentException rather than overwriting the intervening save
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(repo.docs['pages/p-1']!['titleAr'], 'تعديل متزامن أثناء التأكيد');
      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
    });

    testWidgets('FeaturesDocShell._handleRevert shows heroImageUrl diff and never leaks raw camelCase fallback keys',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _RevisionAdminBackend(
        initialDocs: {
          'settings/features': {
            'heroTitleAr': 'عنوان ثابت',
            'heroImageUrl': 'https://ex.co/new.jpg',
            'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
          },
        },
        initialRevisions: {
          'settings__features': AdminRevision(
            collection: 'settings',
            docId: 'features',
            docPath: 'settings/features',
            previous: const {
              'heroTitleAr': 'عنوان ثابت',
              'heroImageUrl': 'https://ex.co/old.jpg',
            },
            savedAt: DateTime.utc(2026, 11, 20, 8, 0),
            savedBy: 'admin@church.org',
          ),
        },
      );

      Widget buildShell(Key key, Set<String> allowedKeys) => Scaffold(
            body: FeaturesDocShell<State<StatefulWidget>>(
              key: key,
              repo: repo,
              allowedKeys: allowedKeys,
              isOwner: true,
              builder: (
                ctx, {
                required editorKey,
                required initial,
                required exists,
                required updatedAt,
                required updatedBy,
                required canRevert,
                required reverting,
                required onRevert,
                required onSave,
                required onClean,
              }) =>
                  canRevert
                      ? TextButton(
                          key: const Key('editor-revert-last-save'),
                          onPressed: onRevert,
                          child: const Text('Revert'),
                        )
                      : const SizedBox.shrink(),
            ),
          );

      await tester.pumpWidget(wrap(buildShell(const ValueKey('shell-hero'), const {'heroTitleAr', 'heroImageUrl'})));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();

      final diffList = find.byKey(const ValueKey('save-diff-list'));
      expect(diffList, findsOneWidget);
      expect(find.descendant(of: diffList, matching: find.text(adminStrings['heroImageUrl']![0])), findsOneWidget);
      expect(
        find.descendant(
          of: diffList,
          matching: find.text('${firstStrongIsolate('https://ex.co/new.jpg')} ← ${firstStrongIsolate('https://ex.co/old.jpg')}'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('heroImageUrl'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();

      // Unmapped fallback key in FeaturesDocShell must render localized generic label, never raw camelCase.
      repo.revisions['settings__features'] = AdminRevision(
        collection: 'settings',
        docId: 'features',
        docPath: 'settings/features',
        previous: const {'heroTitleAr': 'عنوان ثابت'},
        removedKeys: const ['legacyHiddenCamelKey'],
        savedAt: DateTime.utc(2026, 11, 20, 8, 5),
        savedBy: 'admin@church.org',
      );
      await tester.pumpWidget(
        wrap(buildShell(const ValueKey('shell-fallback'), const {'heroTitleAr', 'legacyHiddenCamelKey'})),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();

      expect(find.descendant(of: diffList, matching: find.text(adminStrings['heroTitleAr']![0])), findsOneWidget);
      expect(find.descendant(of: diffList, matching: find.text(adminStrings['confirmSaveOtherField']![0])), findsOneWidget);
      expect(find.textContaining('legacyHiddenCamelKey'), findsNothing);
    });

    testWidgets('DocEditor._handleRevert formats weekday/time/dynamic choices and hides raw camelCase fallback keys',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final litDef = collectionById('liturgies')!;
      final repo = _RevisionAdminBackend(
        initialCollections: {
          'liturgies': [
            AdminDoc('sun-1', {
              'type': 'mass',
              'nameAr': 'القداس الأول',
              'weekday': 5,
              'start': '18:00',
              'venue': 'chapel',
              'visible': true,
              'sample': false,
              'order': 10,
              'deletedAt': null,
              'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
            }),
          ],
        },
        initialRevisions: {
          'liturgies__sun-1': AdminRevision(
            collection: 'liturgies',
            docId: 'sun-1',
            docPath: 'liturgies/sun-1',
            previous: const {'weekday': 7, 'start': '07:00', 'venue': 'main'},
            savedAt: DateTime.utc(2026, 11, 20, 8, 0),
            savedBy: 'admin@church.org',
          ),
        },
      );

      await tester.pumpWidget(wrap(
        DocEditor(
          title: 'تعديل قداس',
          def: litDef,
          fields: litDef.fields,
          docId: 'sun-1',
          data: repo.docs['liturgies/sun-1'],
          repo: repo,
          dynamicChoices: const {
            'venues': [('main', 'الكنيسة الكبرى'), ('chapel', 'كنيسة الملاك')],
          },
          popOnSave: false,
          onSave: (data) async => repo.save('liturgies', 'sun-1', data),
          onSaveFresh: (data, expected) => repo.saveFresh('liturgies', 'sun-1', data, expectedUpdatedAt: expected),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('editor-revert-last-save')));
      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();

      final diffList = find.byKey(const ValueKey('save-diff-list'));
      expect(
        find.descendant(
          of: diffList,
          matching: find.text('${firstStrongIsolate('الجمعة')} ← ${firstStrongIsolate('الأحد')}'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: diffList,
          matching: find.text('${firstStrongIsolate('06:00 م')} ← ${firstStrongIsolate('07:00 ص')}'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: diffList,
          matching: find.text('${firstStrongIsolate('كنيسة الملاك')} ← ${firstStrongIsolate('الكنيسة الكبرى')}'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();

      // Unmapped fallback key in DocEditor must render localized confirmSaveOtherField, never raw camelCase.
      repo.revisions['liturgies__sun-1'] = AdminRevision(
        collection: 'liturgies',
        docId: 'sun-1',
        docPath: 'liturgies/sun-1',
        previous: const {'unknownInternalKey': 'v1'},
        savedAt: DateTime.utc(2026, 11, 20, 8, 5),
        savedBy: 'admin@church.org',
      );
      await tester.pumpWidget(wrap(
        DocEditor(
          key: const ValueKey('doc-fallback'),
          title: 'تعديل قداس',
          def: litDef,
          fields: litDef.fields,
          docId: 'sun-1',
          data: repo.docs['liturgies/sun-1'],
          repo: repo,
          popOnSave: false,
          onSave: (data) async => repo.save('liturgies', 'sun-1', data),
          onSaveFresh: (data, expected) => repo.saveFresh('liturgies', 'sun-1', data, expectedUpdatedAt: expected),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('editor-revert-last-save')));
      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();

      expect(find.descendant(of: diffList, matching: find.text(adminStrings['confirmSaveOtherField']![0])), findsOneWidget);
      expect(find.textContaining('unknownInternalKey'), findsNothing);
    });
  });
}
