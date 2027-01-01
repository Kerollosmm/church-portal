import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/firestore_timeout.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart' show adminStrings, registerAdminStrings;
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_doc_shell.dart';
import 'package:church_portal/ui/admin/media_sweep_card.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _shortTimeout = Duration(milliseconds: 50);

final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

/// Configurable fake [FirebaseFirestore] whose individual operations can
/// return never-completing futures (`Completer.future`) to exercise bounded
/// timeouts deterministically.
class _HangingFirestore implements FirebaseFirestore {
  bool hangDocGet = false;
  bool hangDocSet = false;
  bool hangDocUpdate = false;
  bool hangDocDelete = false;
  bool hangQueryGet = false;
  bool hangBatchCommit = false;
  bool hangTransaction = false;

  /// When set, `runTransaction` completes normally for the first
  /// [hangTransactionAfter] calls, then hangs on subsequent calls.
  int? hangTransactionAfter;
  int _txCount = 0;

  /// In-memory document store used when a call does not hang.
  final Map<String, Map<String, dynamic>> docs = {};
  final List<String> queryReadOrder = [];
  final List<Duration> transactionTimeouts = [];
  Completer<void>? docSetCompleter;
  int _seq = 0;

  bool _shouldHangTransaction() {
    final after = hangTransactionAfter;
    if (after != null) {
      return (++_txCount) > after;
    }
    return hangTransaction;
  }

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) =>
      _HangingColRef(this, collectionPath);

  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) =>
      _HangingDocRef(this, documentPath);

  @override
  WriteBatch batch() => _HangingBatch(this);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) {
    transactionTimeouts.add(timeout);
    if (_shouldHangTransaction()) return Completer<T>().future;
    return transactionHandler(_HangingTransaction(this));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _HangingDocSnap<T> implements DocumentSnapshot<T> {
  @override
  final String id;
  final T? _data;

  _HangingDocSnap(this.id, this._data);

  @override
  bool get exists => _data != null;

  @override
  T? data() => _data;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _HangingQuerySnap implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;

  _HangingQuerySnap(this.docs);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _HangingQuery implements Query<Map<String, dynamic>> {
  final _HangingFirestore db;
  final String path;

  const _HangingQuery(this.db, this.path);

  @override
  Query<Map<String, dynamic>> orderBy(Object field, {bool descending = false}) => this;

  @override
  Query<Map<String, dynamic>> limit(int limit) => this;

  @override
  Query<Map<String, dynamic>> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) =>
      this;

  @override
  Query<Map<String, dynamic>> startAfterDocument(DocumentSnapshot<Object?> documentSnapshot) => this;

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) {
    db.queryReadOrder.add(path);
    if (db.hangQueryGet) return Completer<QuerySnapshot<Map<String, dynamic>>>().future;
    return Future.value(_HangingQuerySnap(const []));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _HangingColRef extends _HangingQuery implements CollectionReference<Map<String, dynamic>> {
  const _HangingColRef(super.db, super.path);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? docPath]) {
    final id = docPath ?? 'auto-${++db._seq}';
    return _HangingDocRef(db, '$path/$id', id: id);
  }
}

// ignore: subtype_of_sealed_class
class _HangingDocRef implements DocumentReference<Map<String, dynamic>> {
  final _HangingFirestore db;
  @override
  final String path;
  @override
  final String id;

  _HangingDocRef(this.db, this.path, {String? id}) : id = id ?? path.split('/').last;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) {
    if (db.hangDocGet) return Completer<DocumentSnapshot<Map<String, dynamic>>>().future;
    final data = db.docs[path];
    return Future.value(_HangingDocSnap(id, data == null ? null : Map<String, dynamic>.from(data)));
  }

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) {
    final controlled = db.docSetCompleter;
    if (controlled != null) {
      return controlled.future.then((_) {
        db.docs[path] = Map<String, dynamic>.from(data);
      });
    }
    if (db.hangDocSet) return Completer<void>().future;
    db.docs[path] = Map<String, dynamic>.from(data);
    return Future.value();
  }

  @override
  Future<void> update(Map<Object, Object?> data) {
    if (db.hangDocUpdate) return Completer<void>().future;
    return Future.value();
  }

  @override
  Future<void> delete() {
    if (db.hangDocDelete) return Completer<void>().future;
    db.docs.remove(path);
    return Future.value();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HangingBatch implements WriteBatch {
  final _HangingFirestore db;
  _HangingBatch(this.db);

  @override
  void set<T>(DocumentReference<T> document, T data, [SetOptions? options]) {}

  @override
  void update<T>(DocumentReference<T> document, T data) {}

  @override
  void delete(DocumentReference<Object?> document) {}

  @override
  Future<void> commit() {
    if (db.hangBatchCommit) return Completer<void>().future;
    return Future.value();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HangingTransaction implements Transaction {
  final _HangingFirestore db;
  _HangingTransaction(this.db);

  @override
  Future<DocumentSnapshot<T>> get<T>(DocumentReference<T> documentReference) async {
    final path = documentReference.path;
    final id = path.split('/').last;
    final data = db.docs[path];
    return _HangingDocSnap<T>(
      id,
      data == null ? null : Map<String, dynamic>.from(data) as T,
    );
  }

  @override
  Transaction set<T>(DocumentReference<T> documentReference, T data, [SetOptions? options]) => this;

  @override
  Transaction update(DocumentReference<Object?> documentReference, Map<Object, Object?> data) => this;

  @override
  Transaction delete(DocumentReference<Object?> documentReference) => this;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuth implements FirebaseAuth {
  @override
  User? get currentUser => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TimeoutWidgetBackend extends AdminBackend {
  @override
  final MediaRepository? media;
  final Map<String, Map<String, dynamic>> docs;
  final Map<String, List<AdminDoc>> collections;
  final Map<String, AdminRevision> revisions;
  bool failCollectionRead = false;
  bool failRevert = false;
  Future<List<AdminDoc>> Function(String collection)? onGetCollectionOnce;

  _TimeoutWidgetBackend({
    this.media,
    Map<String, Map<String, dynamic>>? docs,
    Map<String, List<AdminDoc>>? collections,
    Map<String, AdminRevision>? revisions,
  })  : docs = docs ?? {},
        collections = collections ?? {},
        revisions = revisions ?? {};

  @override
  String get actor => 'admin@test';

  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(collections[collection] ?? const []);

  @override
  Future<List<AdminDoc>> getCollectionOnce(String collection) async {
    if (onGetCollectionOnce != null) return onGetCollectionOnce!(collection);
    if (failCollectionRead) throw TimeoutException('collection scan timed out');
    return collections[collection] ?? const [];
  }

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final data = docs[path];
    return Stream.value(data == null ? null : AdminDoc(path.split('/').last, data));
  }

  @override
  Future<AdminRevision?> getRevision(String collection, String docId) async =>
      revisions['$collection/$docId'];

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
    if (failRevert) throw TimeoutException('revert timed out');
    return super.revertWithRevision(
      revision: revision,
      docWriteChunks: docWriteChunks,
      currentDocData: currentDocData,
      expectedDocUpdatedAt: expectedDocUpdatedAt,
      expectedRevSavedAt: expectedRevSavedAt,
      buildSwappedRevision: buildSwappedRevision,
      extraPlan: extraPlan,
    );
  }

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async =>
      throw TimeoutException('save timed out');

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async =>
      throw TimeoutException('saveDoc timed out');

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async =>
      throw TimeoutException('update timed out');

  @override
  Future<void> delete(String collection, String id) async =>
      throw TimeoutException('delete timed out');

  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async =>
      throw TimeoutException('reorder timed out');

  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async =>
      throw TimeoutException('setAdmin timed out');

  @override
  Future<void> removeAdmin(String uid) async =>
      throw TimeoutException('removeAdmin timed out');
}

class _TimeoutSweepMediaRepo implements MediaRepository {
  final List<MediaListItem> items;
  bool failListPage = false;
  bool failDeleteBatch = false;
  bool failSetRefs = false;
  final List<String> deletedIds = [];
  final List<List<String>> deletedBatches = [];
  final List<String> releasedIds = [];

  _TimeoutSweepMediaRepo({this.items = const []});

  @override
  String get source => MediaSource.inline;

  @override
  Future<Uint8List?> load(String mediaId) async => _tinyPng;

  @override
  Future<MediaImage> upload(EncodedImage img, {String alt = '', String? initialRef}) async =>
      MediaImage.inline('up-timeout-1', alt: alt, w: img.w, h: img.h);

  @override
  Future<void> delete(String mediaId) async {
    deletedIds.add(mediaId);
  }

  @override
  Future<({Set<String> deleted, Set<String> skippedReferenced})> deleteUnreferencedBatch(
    Iterable<String> mediaIds, {
    Map<String, List<String>>? committedRefsSnapshot,
  }) async {
    if (failDeleteBatch) throw TimeoutException('delete batch timed out');
    final ids = mediaIds.toList();
    deletedBatches.add(ids);
    return (deleted: ids.toSet(), skippedReferenced: <String>{});
  }

  @override
  Future<bool> canAddRef(String mediaId, String? docPath) async => true;

  @override
  Future<void> addRef(String mediaId, String docPath) async {}

  @override
  Future<int?> removeRef(String mediaId, String docPath) async => 0;

  @override
  Future<bool> releaseDocMediaRef(String mediaId, String docPath) async {
    releasedIds.add(mediaId);
    return true;
  }

  @override
  Future<Set<String>> releaseDocMediaRefs(Iterable<String> mediaIds, String docPath) async {
    releasedIds.addAll(mediaIds);
    return mediaIds.toSet();
  }

  @override
  Future<void> setRefs(String mediaId, List<String> refs) async {
    if (failSetRefs) throw TimeoutException('setRefs timed out');
  }

  @override
  Future<MediaPage> listPage({
    int limit = 12,
    String? startAfterId,
    bool decodePreviews = true,
  }) async {
    if (failListPage) throw TimeoutException('listPage timed out');
    return (items: items, nextCursor: null, hasMore: false);
  }
}

class _StubFeaturesEditor extends StatefulWidget {
  final bool canRevert;
  final bool reverting;
  final VoidCallback? onRevert;

  const _StubFeaturesEditor({
    super.key,
    required this.canRevert,
    required this.reverting,
    required this.onRevert,
  });

  @override
  State<_StubFeaturesEditor> createState() => _StubFeaturesEditorState();
}

class _StubFeaturesEditorState extends State<_StubFeaturesEditor> implements FeaturesDomainEditorState {
  @override
  bool get dirty => false;

  @override
  bool get saving => false;

  @override
  FeatureSettings collect() => const FeatureSettings();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: OutlinedButton(
          key: const Key('stub-features-revert'),
          onPressed: widget.reverting || !widget.canRevert ? null : widget.onRevert,
          child: Text(widget.reverting ? 'reverting' : 'revert'),
        ),
      ),
    );
  }
}

void main() {
  setUp(registerAdminStrings);

  group('Shared Firestore timeout helpers', () {
    test('defaultFirestoreOperationTimeout is 15 seconds', () {
      expect(defaultFirestoreOperationTimeout, const Duration(seconds: 15));
    });

    test('withFirestoreReadTimeout and withFirestoreWriteTimeout enforce injected duration', () async {
      expect(
        await withFirestoreReadTimeout(Future.value(42), timeout: _shortTimeout),
        42,
      );
      expect(
        await withFirestoreWriteTimeout(Future.value('ok'), timeout: _shortTimeout),
        'ok',
      );
      await expectLater(
        withFirestoreReadTimeout(Completer<void>().future, timeout: _shortTimeout),
        throwsA(isA<TimeoutException>()),
      );
      await expectLater(
        withFirestoreWriteTimeout(Completer<void>().future, timeout: _shortTimeout),
        throwsA(isA<TimeoutException>()),
      );
    });
  });

  group('AdminRepository bounded timeouts', () {
    AdminRepository makeRepo(_HangingFirestore db) => AdminRepository(
          db,
          _FakeAuth(),
          readTimeout: _shortTimeout,
          writeTimeout: _shortTimeout,
        );

    final sampleRevision = AdminRevision(
      collection: 'alerts',
      docId: 'a1',
      docPath: 'alerts/a1',
      previous: const {'titleAr': 'قديم'},
      removedKeys: const [],
      savedAt: DateTime.utc(2026, 1, 1),
      savedBy: 'admin@test',
    );

    test('getCollectionOnce throws TimeoutException when query hangs', () async {
      final db = _HangingFirestore()..hangQueryGet = true;
      await expectLater(makeRepo(db).getCollectionOnce('alerts'), throwsA(isA<TimeoutException>()));
    });

    test('save (new doc, existence check, new named doc, existing merge) throws TimeoutException', () async {
      final dbCreate = _HangingFirestore()..hangDocSet = true;
      await expectLater(
        makeRepo(dbCreate).save('alerts', null, {'titleAr': 'تنويه'}),
        throwsA(isA<TimeoutException>()),
      );

      final dbCheck = _HangingFirestore()..hangDocGet = true;
      await expectLater(
        makeRepo(dbCheck).save('alerts', 'a1', {'titleAr': 'تنويه'}),
        throwsA(isA<TimeoutException>()),
      );

      final dbNamedNew = _HangingFirestore()..hangDocSet = true;
      await expectLater(
        makeRepo(dbNamedNew).save('alerts', 'a1', {'titleAr': 'تنويه'}),
        throwsA(isA<TimeoutException>()),
      );

      final dbNamedExisting = _HangingFirestore()
        ..docs['alerts/a1'] = {'titleAr': 'قديم'}
        ..hangDocSet = true;
      await expectLater(
        makeRepo(dbNamedExisting).save('alerts', 'a1', {'titleAr': 'جديد'}),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('saveDoc, saveFresh, saveDocFresh, and saveFreshWithRevision throw TimeoutException', () async {
      final dbSet = _HangingFirestore()..hangDocSet = true;
      await expectLater(
        makeRepo(dbSet).saveDoc('settings/church', {'nameAr': 'كنيسة'}),
        throwsA(isA<TimeoutException>()),
      );

      final dbTx = _HangingFirestore()..hangTransaction = true;
      final repo = makeRepo(dbTx);
      await expectLater(
        repo.saveFresh('alerts', 'a1', {'titleAr': 'جديد'}, expectedUpdatedAt: null),
        throwsA(isA<TimeoutException>()),
      );
      await expectLater(
        repo.saveDocFresh('settings/features', {'heroMotion': false}, expectedUpdatedAt: null, allowCreate: true),
        throwsA(isA<TimeoutException>()),
      );
      await expectLater(
        repo.saveFreshWithRevision('alerts/a1', [{'titleAr': 'جديد'}], expectedUpdatedAt: null),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('getRevision, saveRevision (direct & transactional), deleteRevision, and revertWithRevision throw TimeoutException', () async {
      final dbGet = _HangingFirestore()..hangDocGet = true;
      await expectLater(makeRepo(dbGet).getRevision('alerts', 'a1'), throwsA(isA<TimeoutException>()));

      final dbSet = _HangingFirestore()..hangDocSet = true;
      await expectLater(makeRepo(dbSet).saveRevision(sampleRevision), throwsA(isA<TimeoutException>()));

      final dbTx = _HangingFirestore()..hangTransaction = true;
      final txRepo = makeRepo(dbTx);
      await expectLater(
        txRepo.saveRevision(sampleRevision, expectedDocUpdatedAt: DateTime.utc(2026, 1, 1)),
        throwsA(isA<TimeoutException>()),
      );
      await expectLater(
        txRepo.revertWithRevision(
          revision: sampleRevision,
          docWriteChunks: const [{'titleAr': 'قديم'}],
          currentDocData: const {'titleAr': 'جديد'},
          expectedDocUpdatedAt: DateTime.utc(2026, 1, 1),
          expectedRevSavedAt: DateTime.utc(2026, 1, 1),
          buildSwappedRevision: (_, _) => null,
        ),
        throwsA(isA<TimeoutException>()),
      );

      final dbDel = _HangingFirestore()..hangDocDelete = true;
      await expectLater(makeRepo(dbDel).deleteRevision('alerts', 'a1'), throwsA(isA<TimeoutException>()));
    });

    test('saveDocs, saveDocsFresh, update, updateFresh, delete, batchWrite, reorder, setAdmin, removeAdmin throw TimeoutException', () async {
      final dbBatch = _HangingFirestore()..hangBatchCommit = true;
      final batchRepo = makeRepo(dbBatch);
      await expectLater(
        batchRepo.saveDocs({'settings/features': {'heroMotion': false}}),
        throwsA(isA<TimeoutException>()),
      );
      await expectLater(
        batchRepo.batchWrite(
          updates: {('alerts', 'a1'): {'visible': false}},
          existingOnly: true,
        ),
        throwsA(isA<TimeoutException>()),
      );
      await expectLater(
        batchRepo.reorder('alerts', ['a1', 'a2']),
        throwsA(isA<TimeoutException>()),
      );

      final dbBatchGet = _HangingFirestore()..hangDocGet = true;
      await expectLater(
        makeRepo(dbBatchGet).batchWrite(
          updates: {('alerts', 'a1'): {'titleAr': 'تنويه'}},
        ),
        throwsA(isA<TimeoutException>()),
      );

      final dbTx = _HangingFirestore()..hangTransaction = true;
      final txRepo = makeRepo(dbTx);
      await expectLater(
        txRepo.saveDocsFresh(['settings/features'], (_) => {'settings/features': {'heroMotion': false}}),
        throwsA(isA<TimeoutException>()),
      );
      await expectLater(
        txRepo.updateFresh('alerts', 'a1', {'visible': false}, expectedUpdatedAt: null),
        throwsA(isA<TimeoutException>()),
      );

      final dbUpdate = _HangingFirestore()..hangDocUpdate = true;
      await expectLater(
        makeRepo(dbUpdate).update('alerts', 'a1', {'visible': false}),
        throwsA(isA<TimeoutException>()),
      );

      final dbDelete = _HangingFirestore()..hangDocDelete = true;
      final delRepo = makeRepo(dbDelete);
      await expectLater(delRepo.delete('alerts', 'a1'), throwsA(isA<TimeoutException>()));
      await expectLater(delRepo.removeAdmin('u1'), throwsA(isA<TimeoutException>()));

      final dbSet = _HangingFirestore()..hangDocSet = true;
      await expectLater(
        makeRepo(dbSet).setAdmin('u1', email: 'a@b.c', role: AdminRoles.editor),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('AdminRepository forwards configured timeouts to its MediaRepository', () async {
      final db = _HangingFirestore()..hangDocSet = true;
      final repo = makeRepo(db);
      final img = EncodedImage(Uint8List.fromList([1, 2, 3, 4]), 'image/webp', 10, 10);
      await expectLater(repo.media.upload(img), throwsA(isA<TimeoutException>()));
    });
  });

  group('FirestoreMediaRepository bounded timeouts', () {
    FirestoreMediaRepository makeMedia(_HangingFirestore db) => FirestoreMediaRepository(
          db,
          () => 'admin@test',
          readTimeout: _shortTimeout,
          writeTimeout: _shortTimeout,
        );

    test('upload throws TimeoutException when set hangs', () async {
      final db = _HangingFirestore()..hangDocSet = true;
      final img = EncodedImage(Uint8List.fromList([1, 2, 3, 4]), 'image/webp', 10, 10);
      await expectLater(makeMedia(db).upload(img), throwsA(isA<TimeoutException>()));
    });

    test('delete throws TimeoutException on pre-check tx, scan, and delete tx', () async {
      final dbPreTx = _HangingFirestore()..hangTransaction = true;
      await expectLater(makeMedia(dbPreTx).delete('m1'), throwsA(isA<TimeoutException>()));

      final dbScan = _HangingFirestore()
        ..docs['media/m1'] = {'refs': <String>[]}
        ..hangQueryGet = true;
      await expectLater(makeMedia(dbScan).delete('m1'), throwsA(isA<TimeoutException>()));

      final dbDelTx = _HangingFirestore()
        ..docs['media/m1'] = {'refs': <String>[]}
        ..hangTransactionAfter = 1;
      await expectLater(makeMedia(dbDelTx).delete('m1'), throwsA(isA<TimeoutException>()));
    });

    test('deleteUnreferencedBatch throws TimeoutException on scan and per-item tx', () async {
      final dbScan = _HangingFirestore()..hangQueryGet = true;
      await expectLater(
        makeMedia(dbScan).deleteUnreferencedBatch(['m1']),
        throwsA(isA<TimeoutException>()),
      );

      final dbTx = _HangingFirestore()..hangTransaction = true;
      await expectLater(
        makeMedia(dbTx).deleteUnreferencedBatch(['m1'], committedRefsSnapshot: const {}),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('canAddRef, addRef, removeRef, and setRefs throw TimeoutException when tx hangs', () async {
      final db = _HangingFirestore()..hangTransaction = true;
      final media = makeMedia(db);
      await expectLater(media.canAddRef('m1', 'alerts/a1'), throwsA(isA<TimeoutException>()));
      await expectLater(media.addRef('m1', 'alerts/a1'), throwsA(isA<TimeoutException>()));
      await expectLater(media.removeRef('m1', 'alerts/a1'), throwsA(isA<TimeoutException>()));
      await expectLater(media.setRefs('m1', const ['alerts/a1']), throwsA(isA<TimeoutException>()));
    });

    test('releaseDocMediaRefs throws TimeoutException on detach tx, scan, and delete tx', () async {
      final dbDetach = _HangingFirestore()..hangTransaction = true;
      await expectLater(
        makeMedia(dbDetach).releaseDocMediaRefs(['m1'], 'alerts/a1'),
        throwsA(isA<TimeoutException>()),
      );

      final dbScan = _HangingFirestore()
        ..docs['media/m1'] = {'refs': ['alerts/a1']}
        ..hangQueryGet = true;
      await expectLater(
        makeMedia(dbScan).releaseDocMediaRefs(['m1'], 'alerts/a1'),
        throwsA(isA<TimeoutException>()),
      );

      final dbDelTx = _HangingFirestore()
        ..docs['media/m1'] = {'refs': ['alerts/a1']}
        ..hangTransactionAfter = 1;
      await expectLater(
        makeMedia(dbDelTx).releaseDocMediaRefs(['m1'], 'alerts/a1'),
        throwsA(isA<TimeoutException>()),
      );
    });

    test('listPage throws TimeoutException on cursor fetch and page query', () async {
      final dbCursor = _HangingFirestore()..hangDocGet = true;
      await expectLater(
        makeMedia(dbCursor).listPage(startAfterId: 'm0'),
        throwsA(isA<TimeoutException>()),
      );

      final dbQuery = _HangingFirestore()..hangQueryGet = true;
      await expectLater(
        makeMedia(dbQuery).listPage(),
        throwsA(isA<TimeoutException>()),
      );
    });
  });

  group('Admin UI busy-flag cleanup & Arabic timeout copy', () {
    test('formatAdminError maps TimeoutException without leaking raw details', () {
      final ar = formatAdminError(TimeoutException('RAW_INTERNAL_DETAIL'));
      final en = formatAdminError(TimeoutException('RAW_INTERNAL_DETAIL'), isAr: false);
      expect(ar, adminStrings['adminTimeoutError']![0]);
      expect(en, adminStrings['adminTimeoutError']![1]);
      expect(ar, isNot(contains('[timeout]')));
      expect(en, isNot(contains('[timeout]')));
      expect(ar, isNot(contains('RAW_INTERNAL_DETAIL')));
      expect(en, isNot(contains('RAW_INTERNAL_DETAIL')));
      expect(ar, isNot(contains('تعذّر الحفظ')));
    });

    testWidgets('DocEditor clears _saving and retains uploaded media on TimeoutException', (tester) async {
      final mediaRepo = _TimeoutSweepMediaRepo();
      final editorKey = GlobalKey<DocEditorState>();

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          theme: buildTheme(const Locale('ar')),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: DocEditor(
            key: editorKey,
            title: 'عنصر جديد',
            fields: const [
              FieldDef('titleAr', 'العنوان', 'Title', FieldType.text, required: true),
              FieldDef('image', 'صورة', 'Image', FieldType.image),
            ],
            media: mediaRepo,
            pickImage: () async => _tinyPng,
            prepareImage: (bytes) async => EncodedImage(bytes, 'image/png', 1, 1),
            onSave: (_) async => throw TimeoutException('RAW_SAVE_TIMEOUT'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'عنصر بصورة أثناء ضعف النت');
      await tester.pump();

      final uploadBtn = find.byKey(const Key('imageUploadBtn'));
      await tester.ensureVisible(uploadBtn);
      await tester.tap(uploadBtn);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();

      expect(editorKey.currentState!.saving, isFalse);
      expect(mediaRepo.deletedIds, isEmpty);
      expect(mediaRepo.releasedIds, isEmpty);
      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
      expect(find.textContaining(adminStrings['adminTimeoutError']![0]), findsWidgets);
      expect(find.textContaining('RAW_SAVE_TIMEOUT'), findsNothing);
    });

    testWidgets('FeaturesDocShell clears _reverting and shows Arabic timeout SnackBar on TimeoutException',
        (tester) async {
      final rev = AdminRevision(
        collection: 'settings',
        docId: 'features',
        docPath: 'settings/features',
        previous: const {'heroMotion': true},
        removedKeys: const [],
        savedAt: DateTime.utc(2026, 1, 1),
        savedBy: 'admin@test',
      );
      final backend = _TimeoutWidgetBackend(
        docs: {
          'settings/features': {
            'heroMotion': false,
            'updatedAt': DateTime.utc(2026, 1, 2),
          },
        },
        revisions: {'settings/features': rev},
      )..failRevert = true;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          theme: buildTheme(const Locale('ar')),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: FeaturesDocShell<_StubFeaturesEditorState>(
            repo: backend,
            allowedKeys: const {'heroMotion'},
            builder: (
              context, {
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
                _StubFeaturesEditor(
              key: editorKey,
              canRevert: canRevert,
              reverting: reverting,
              onRevert: onRevert,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('stub-features-revert')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      final btn = tester.widget<OutlinedButton>(find.byKey(const Key('stub-features-revert')));
      expect(btn.onPressed, isNotNull);
      expect(find.textContaining(adminStrings['adminTimeoutError']![0]), findsOneWidget);
    });

    testWidgets('MediaSweepCard clears _busy and shows Arabic timeout copy on scan, delete, and backfill timeouts',
        (tester) async {
      final oldDate = DateTime.utc(2026, 1, 1);
      final mediaRepo = _TimeoutSweepMediaRepo(
        items: [
          MediaListItem(id: 'orphan-1', w: 10, h: 10, bytes: 100, createdAt: oldDate, refs: const []),
          MediaListItem(id: 'legacy-1', w: 10, h: 10, bytes: 100, createdAt: oldDate, refs: null),
        ],
      )..failListPage = true;
      final backend = _TimeoutWidgetBackend(
        media: mediaRepo,
        collections: {
          'priests': [
            AdminDoc('p1', {
              'image': MediaImage.inline('legacy-1').toMap(),
            }),
          ],
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          theme: buildTheme(const Locale('ar')),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: SingleChildScrollView(
              child: MediaSweepCard(
                repo: backend,
                clock: () => DateTime.utc(2026, 1, 2),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Scan timeout clears _busy and displays Arabic timeout copy.
      await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<OutlinedButton>(find.byKey(const ValueKey('adv-media-scan'))).onPressed,
        isNotNull,
      );
      expect(find.textContaining(adminStrings['adminTimeoutError']![0]), findsOneWidget);

      // 2. Scan succeeds so Delete Orphans & Backfill buttons become available.
      mediaRepo.failListPage = false;
      mediaRepo.failDeleteBatch = true;
      mediaRepo.failSetRefs = true;
      await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
      await tester.pumpAndSettle();

      // 3. Delete Orphans timeout clears _busy and displays Arabic timeout copy.
      await tester.tap(find.byKey(const ValueKey('adv-media-select-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('adv-media-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<OutlinedButton>(find.byKey(const ValueKey('adv-media-scan'))).onPressed,
        isNotNull,
      );
      expect(find.textContaining(adminStrings['adminTimeoutError']![0]), findsOneWidget);

      // 4. Backfill Refs timeout clears _busy and displays Arabic timeout copy.
      await tester.tap(find.byKey(const ValueKey('adv-media-backfill')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<OutlinedButton>(find.byKey(const ValueKey('adv-media-scan'))).onPressed,
        isNotNull,
      );
      expect(find.textContaining(adminStrings['adminTimeoutError']![0]), findsOneWidget);
    });

    testWidgets('MediaSweepCard reads admin_revisions strictly after content collections during re-audit',
        (tester) async {
      final oldDate = DateTime.utc(2026, 1, 1);
      final mediaRepo = _TimeoutSweepMediaRepo(
        items: [
          MediaListItem(id: 'legacy-moved', w: 10, h: 10, bytes: 100, createdAt: oldDate, refs: null),
        ],
      );
      final readLog = <String>[];
      var isReaudit = false;
      var movedToRevision = false;
      final backend = _TimeoutWidgetBackend(media: mediaRepo);
      backend.onGetCollectionOnce = (collection) async {
        readLog.add(collection);
        if (!isReaudit) {
          // Initial scan: legacy-moved appears orphaned.
          return const [];
        }
        // Re-audit: simulate another admin saving a doc that moves legacy-moved
        // out of `priests` and into `admin_revisions` while content reads run.
        if (collection == 'priests') {
          await Future<void>.delayed(const Duration(milliseconds: 15));
          movedToRevision = true;
          return const [];
        }
        if (collection == adminRevisionsCollection) {
          // Must only be queried AFTER all content collections (including priests) finished.
          expect(movedToRevision, isTrue);
          return [
            AdminDoc('priests__p1', {
              'collection': 'priests',
              'docId': 'p1',
              'previous': {'image': MediaImage.inline('legacy-moved').toMap()},
            }),
          ];
        }
        return const [];
      };

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('ar'),
          theme: buildTheme(const Locale('ar')),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: SingleChildScrollView(
              child: MediaSweepCard(
                repo: backend,
                clock: () => DateTime.utc(2026, 1, 2),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Initial scan sees legacy-moved as orphan.
      await tester.tap(find.byKey(const ValueKey('adv-media-scan')));
      await tester.pumpAndSettle();
      expect(readLog.last, adminRevisionsCollection);

      // 2. Delete Orphans triggers re-audit; revisions read happens after priests,
      //    observes legacy-moved in admin_revisions, and skips deleting it.
      readLog.clear();
      isReaudit = true;
      await tester.tap(find.byKey(const ValueKey('adv-media-select-all')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('adv-media-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(readLog.last, adminRevisionsCollection);
      expect(mediaRepo.deletedBatches, isEmpty);
    });
  });

  group('Pending write preservation, native tx deadlines, and revision scan order', () {
    test('withFirestoreWriteTimeout retains pendingOperation and operationId and suppresses late errors', () async {
      final okCompleter = Completer<String>();
      late FirestoreWriteTimeoutException caught;
      try {
        await withFirestoreWriteTimeout<String>(
          okCompleter.future,
          timeout: _shortTimeout,
          operationId: 'doc-42',
          operationLabel: 'save(alerts)',
        );
        fail('Expected FirestoreWriteTimeoutException');
      } on FirestoreWriteTimeoutException catch (e) {
        caught = e;
      }
      expect(caught, isA<TimeoutException>());
      expect(caught.operationId, 'doc-42');
      expect(caught.operationLabel, 'save(alerts)');
      expect(caught.continuesInBackground, isTrue);
      expect(caught.message, contains('background'));

      // Underlying operation completes late and can be reconciled via pendingOperation.
      okCompleter.complete('committed');
      expect(await caught.pendingOperation, 'committed');

      // A late failure on an unawaited pendingOperation must not leak an unhandled error.
      final errCompleter = Completer<void>();
      await expectLater(
        withFirestoreWriteTimeout<void>(errCompleter.future, timeout: _shortTimeout, operationId: 'doc-err'),
        throwsA(isA<FirestoreWriteTimeoutException>()),
      );
      errCompleter.completeError(StateError('late backend failure'));
      await Future<void>.delayed(Duration.zero);
    });

    test('AdminRepository.save(id: null) preserves pre-allocated doc ID on timeout for idempotent retry', () async {
      final db = _HangingFirestore();
      final completer = Completer<void>();
      db.docSetCompleter = completer;
      final repo = AdminRepository(
        db,
        _FakeAuth(),
        readTimeout: _shortTimeout,
        writeTimeout: _shortTimeout,
      );

      late FirestoreWriteTimeoutException caught;
      try {
        await repo.save('alerts', null, {'title': 'First'});
        fail('Expected FirestoreWriteTimeoutException');
      } on FirestoreWriteTimeoutException catch (e) {
        caught = e;
      }
      final stableId = caught.operationId;
      expect(stableId, isNotNull);
      expect(stableId, isNotEmpty);

      // Original write finishes late in the background.
      completer.complete();
      await caught.pendingOperation;
      expect(db.docs.keys, ['alerts/$stableId']);

      // Retry using the preserved stableId updates the same document instead of creating a duplicate.
      db.docSetCompleter = null;
      final retriedId = await repo.save('alerts', stableId, {'title': 'Updated'});
      expect(retriedId, stableId);
      expect(db.docs.keys, ['alerts/$stableId']);
    });

    test('AdminRepository and FirestoreMediaRepository pass native timeout to runTransaction', () async {
      final now = DateTime.utc(2026, 6, 1);
      final db = _HangingFirestore()
        ..docs['alerts/a1'] = {'title': 'old', 'updatedAt': Timestamp.fromDate(now)}
        ..docs['media/m1'] = {'refs': <String>[]};
      final repo = AdminRepository(
        db,
        _FakeAuth(),
        readTimeout: const Duration(milliseconds: 75),
        writeTimeout: const Duration(milliseconds: 125),
      );
      await repo.saveRevision(
        AdminRevision(
          collection: 'alerts',
          docId: 'a1',
          docPath: 'alerts/a1',
          previous: const {'title': 'old'},
          removedKeys: const [],
          savedAt: now,
          savedBy: 'admin@test',
        ),
        expectedDocUpdatedAt: now,
      );
      // saveRevision with expectedDocUpdatedAt runs a write transaction (125ms)
      // followed by a server-read transaction (75ms).
      expect(db.transactionTimeouts, [
        const Duration(milliseconds: 125),
        const Duration(milliseconds: 75),
      ]);

      db.transactionTimeouts.clear();
      await repo.media.canAddRef('m1', 'alerts/a1');
      await repo.media.addRef('m1', 'alerts/a1');
      expect(db.transactionTimeouts, [
        const Duration(milliseconds: 75),
        const Duration(milliseconds: 125),
      ]);
    });

    test('FirestoreMediaRepository scans admin_revisions strictly after content collections', () async {
      final db = _HangingFirestore()..docs['media/m1'] = {'refs': <String>[]};
      final media = FirestoreMediaRepository(
        db,
        () => 'admin@test',
        readTimeout: _shortTimeout,
        writeTimeout: _shortTimeout,
      );
      await media.deleteUnreferencedBatch(['m1']);
      expect(db.queryReadOrder, isNotEmpty);
      expect(db.queryReadOrder.last, 'admin_revisions');
    });
  });
}
