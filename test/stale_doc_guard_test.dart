import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/ui/admin/admin_env_guard.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_stale_doc_banner.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/appearance_editor.dart';
import 'package:church_portal/ui/admin/banner_editor.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Minimal in-memory [FirebaseFirestore] implementing `runTransaction`, `doc`,
/// `get`, `set(..., SetOptions(mergeFields: ...))`, and `FieldValue.serverTimestamp()`.
class _InMemoryFirestore implements FirebaseFirestore {
  final Map<String, Map<String, dynamic>> store = {};
  final Map<String, Map<String, dynamic>?> staleCache = {};
  bool staleServerDocGet = false;
  final List<String> docGetPaths = [];
  final List<({String path, Source? source})> docGets = [];
  final List<String> txGetPaths = [];
  int _tick = 0;
  int txAttempts = 0;
  void Function(int txAttempt)? onBeforeTx;
  void Function(int txAttempt)? onAfterTxCommit;

  DateTime nextServerTime() => DateTime.utc(2026, 11, 20, 10, 0, ++_tick);

  Map<String, dynamic> _applyFields(
    Map<String, dynamic>? existing,
    Map<String, dynamic> incoming,
    SetOptions? options,
    DateTime serverTime,
  ) {
    final result = options == null ? <String, dynamic>{} : <String, dynamic>{...?existing};
    final keysToWrite = options?.mergeFields != null
        ? options!.mergeFields!.map((fp) => fp.components.single).toSet()
        : incoming.keys.toSet();
    for (final k in keysToWrite) {
      if (!incoming.containsKey(k)) continue;
      final v = incoming[k];
      if (v == FieldValue.delete()) {
        result.remove(k);
      } else {
        result[k] = v == FieldValue.serverTimestamp() ? Timestamp.fromDate(serverTime) : v;
      }
    }
    return result;
  }

  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) =>
      _MemDocRef(this, documentPath);

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) =>
      _MemCollectionRef(this, collectionPath);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    txAttempts++;
    onBeforeTx?.call(txAttempts);
    final tx = _MemTransaction(this);
    final result = await transactionHandler(tx);
    tx.commit();
    onAfterTxCommit?.call(txAttempts);
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _MemCollectionRef implements CollectionReference<Map<String, dynamic>> {
  final _InMemoryFirestore db;
  @override
  final String path;

  const _MemCollectionRef(this.db, this.path);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) {
    final id = path ?? 'auto-${++db._tick}';
    return _MemDocRef(db, '${this.path}/$id', id: id);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _MemDocRef implements DocumentReference<Map<String, dynamic>> {
  final _InMemoryFirestore db;
  @override
  final String path;
  @override
  final String id;

  _MemDocRef(this.db, this.path, {String? id}) : id = id ?? path.split('/').last;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    db.docGetPaths.add(path);
    db.docGets.add((path: path, source: options?.source));
    final useStale = (options?.source != Source.server || db.staleServerDocGet) && db.staleCache.containsKey(path);
    final data = useStale ? db.staleCache[path] : db.store[path];
    return _MemSnapshot(id, data == null ? null : Map<String, dynamic>.from(data));
  }

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    final serverTime = db.nextServerTime();
    db.store[path] = db._applyFields(db.store[path], data, options, serverTime);
  }

  @override
  Future<void> delete() async {
    db.store.remove(path);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _MemSnapshot implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;

  _MemSnapshot(this.id, this._data);

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() => _data == null ? null : Map<String, dynamic>.from(_data);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MemTransaction implements Transaction {
  final _InMemoryFirestore db;
  final List<({String path, Map<String, dynamic>? data, SetOptions? options, bool isDelete})> _writes = [];

  _MemTransaction(this.db);

  @override
  Future<DocumentSnapshot<T>> get<T>(DocumentReference<T> documentReference) async {
    db.txGetPaths.add(documentReference.path);
    final raw = db.store[documentReference.path];
    return _MemSnapshot(
      documentReference.id,
      raw == null ? null : Map<String, dynamic>.from(raw),
    ) as DocumentSnapshot<T>;
  }

  @override
  Transaction set<T>(DocumentReference<T> documentReference, T data, [SetOptions? options]) {
    _writes.add((
      path: documentReference.path,
      data: Map<String, dynamic>.from(data as Map),
      options: options,
      isDelete: false,
    ));
    return this;
  }

  @override
  Transaction delete(DocumentReference<Object?> documentReference) {
    _writes.add((
      path: documentReference.path,
      data: null,
      options: null,
      isDelete: true,
    ));
    return this;
  }

  void commit() {
    final serverTime = db.nextServerTime();
    for (final w in _writes) {
      if (w.isDelete) {
        db.store.remove(w.path);
      } else {
        db.store[w.path] = db._applyFields(db.store[w.path], w.data!, w.options, serverTime);
      }
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUser implements User {
  @override
  String get uid => 'u-admin';
  @override
  String? get email => 'admin1@church.org';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuth implements FirebaseAuth {
  @override
  User? get currentUser => _FakeUser();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Broadcast streaming [AdminBackend] simulating Firestore snapshots + stamped transactions.
class _LiveAdminBackend extends AdminBackend {
  final Map<String, List<AdminDoc>> collections = {};
  final Map<String, Map<String, dynamic>> docs = {};
  final List<({String path, Map<String, dynamic> data})> docSaves = [];
  final List<({String collection, String? id, Map<String, dynamic> data})> collectionSaves = [];
  final _docControllers = <String, StreamController<AdminDoc?>>{};
  final _colControllers = <String, StreamController<List<AdminDoc>>>{};
  final Map<String, AdminRevision> revisions = {};
  int _seq = 0;
  Completer<void>? saveGate;
  Completer<void>? revertGate;
  Completer<void>? readbackGate;
  bool timeoutReadback = false;
  bool emitSnapshotDuringSave = true;

  _LiveAdminBackend({
    Map<String, List<AdminDoc>>? initialCollections,
    Map<String, Map<String, dynamic>>? initialDocs,
  }) {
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
  }

  DateTime _nextTime() => DateTime.utc(2026, 11, 20, 12, 0, ++_seq);

  @override
  String get actor => 'admin1@church.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    final c = _colControllers.putIfAbsent(collection, () => StreamController<List<AdminDoc>>.broadcast());
    scheduleMicrotask(() {
      if (!c.isClosed) c.add(collections[collection] ?? const []);
    });
    return c.stream;
  }

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final c = _docControllers.putIfAbsent(path, () => StreamController<AdminDoc?>.broadcast());
    scheduleMicrotask(() {
      if (!c.isClosed) {
        final d = docs[path];
        c.add(d == null ? null : AdminDoc(path.split('/').last, Map<String, dynamic>.from(d)));
      }
    });
    return c.stream;
  }

  void emitRemoteDoc(String path, Map<String, dynamic>? data, {bool stamp = true}) {
    if (data == null) {
      docs.remove(path);
      _docControllers[path]?.add(null);
      return;
    }
    final next = Map<String, dynamic>.from(data);
    if (stamp && !next.containsKey('updatedAt')) {
      next['updatedAt'] = _nextTime();
      next['updatedBy'] = 'admin2@church.org';
    }
    docs[path] = next;
    _docControllers[path]?.add(AdminDoc(path.split('/').last, Map<String, dynamic>.from(next)));
  }

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async {
    collectionSaves.add((collection: collection, id: id, data: Map<String, dynamic>.from(data)));
    final newId = id ?? 'new-$_seq';
    final path = '$collection/$newId';
    final merged = {
      ...?docs[path],
      ...data,
      'updatedAt': _nextTime(),
      'updatedBy': actor,
    };
    docs[path] = merged;
    _docControllers[path]?.add(AdminDoc(newId, Map<String, dynamic>.from(merged)));
    return newId;
  }

  @override
  Future<DateTime?> saveFresh(
    String collection,
    String id,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
  }) async {
    final path = '$collection/$id';
    await saveDocsFresh([path], (current) {
      if (isStaleDoc(current[path], expectedExists: true, expectedUpdatedAt: expectedUpdatedAt)) {
        throw StaleDocumentException(path);
      }
      return {path: data};
    });
    final updated = docs[path]?['updatedAt'];
    return updated is DateTime ? updated : null;
  }

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    docSaves.add((path: path, data: Map<String, dynamic>.from(data)));
    final merged = {
      ...?docs[path],
      ...data,
      'updatedAt': _nextTime(),
      'updatedBy': actor,
    };
    docs[path] = merged;
    _docControllers[path]?.add(AdminDoc(path.split('/').last, Map<String, dynamic>.from(merged)));
  }

  @override
  Future<void> saveDocsFresh(
    List<String> paths,
    Map<String, Map<String, dynamic>> Function(Map<String, Map<String, dynamic>?> current) plan,
  ) async {
    final gate = saveGate;
    if (gate != null) {
      await gate.future;
    }
    final current = {
      for (final p in paths) p: docs[p] == null ? null : Map<String, dynamic>.from(docs[p]!),
    };
    await saveDocs(plan(current));
  }

  @override
  Future<SaveFreshResult> saveFreshWithRevision(
    String path,
    List<Map<String, dynamic>> chunks, {
    required DateTime? expectedUpdatedAt,
    bool allowCreate = false,
    AdminRevision? revision,
  }) async {
    if (chunks.isEmpty) {
      return (updatedAt: expectedUpdatedAt, savedRevision: null);
    }
    final preGate = saveGate;
    if (preGate != null) {
      await preGate.future;
    }
    final current = docs[path];
    final creating = current == null && allowCreate && expectedUpdatedAt == null;
    if (!creating && isStaleDoc(current, expectedExists: true, expectedUpdatedAt: expectedUpdatedAt)) {
      throw StaleDocumentException(path);
    }
    final nextTime = _nextTime();
    final merged = <String, dynamic>{...?current};
    for (final chunk in chunks) {
      docSaves.add((path: path, data: Map<String, dynamic>.from(chunk)));
      merged.addAll(chunk);
    }
    merged['updatedAt'] = nextTime;
    merged['updatedBy'] = actor;
    docs[path] = merged;
    if (emitSnapshotDuringSave) {
      _docControllers[path]?.add(AdminDoc(path.split('/').last, Map<String, dynamic>.from(merged)));
    }
    final gate = readbackGate;
    if (gate != null) {
      await gate.future;
    }
    if (timeoutReadback) {
      return (updatedAt: null, savedRevision: null);
    }
    return (updatedAt: nextTime, savedRevision: null);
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
    final gate = revertGate;
    if (gate != null) {
      await gate.future;
    }
    final path = revision.docPath;
    if (isStaleDoc(docs[path], expectedExists: true, expectedUpdatedAt: expectedDocUpdatedAt)) {
      throw StaleDocumentException(path);
    }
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
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {}
  @override
  Future<void> delete(String collection, String id) async {}
  @override
  Future<void> reorder(String collection, List<String> ids, {int base = 0}) async {}
  @override
  Future<void> setAdmin(String uid, {required String email, required String role}) async {}
  @override
  Future<void> removeAdmin(String uid) async {}

  void dispose() {
    for (final c in _docControllers.values) {
      c.close();
    }
    for (final c in _colControllers.values) {
      c.close();
    }
  }
}

Widget _app(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Scaffold(body: child),
    );

void main() {
  setUpAll(CairoTime.ensureInitialized);
  setUp(() {
    registerAdminStrings();
    AdminEnvGuard.debugOverride = true;
  });
  tearDown(() => AdminEnvGuard.debugOverride = null);

  group('AdminRepository updatedAt-guarded transactions', () {
    test('saveFresh succeeds when updatedAt matches, chains multi-chunk updatedAt, and rejects stale writes', () async {
      final db = _InMemoryFirestore();
      final t0 = DateTime.utc(2026, 11, 1, 8, 0);
      db.store['pages/p1'] = {
        'slug': 'about-youth',
        'titleAr': 'الشباب',
        'updatedAt': Timestamp.fromDate(t0),
        'updatedBy': 'seed@church.org',
      };
      final repo = AdminRepository(db, _FakeAuth());

      // Chunk 1 succeeds against t0 and returns t1.
      final t1 = await repo.saveFresh('pages', 'p1', {'titleAr': 'الشباب المحدّث'}, expectedUpdatedAt: t0);
      expect(t1, isNotNull);
      expect(t1!.isAfter(t0), isTrue);
      expect(db.store['pages/p1']!['titleAr'], 'الشباب المحدّث');
      expect(db.store['pages/p1']!['slug'], 'about-youth');

      // Chunk 2 succeeds against t1 (chaining multi-write saves).
      final t2 = await repo.saveFresh('pages', 'p1', {'blocks': ['p|x']}, expectedUpdatedAt: t1);
      expect(t2, isNotNull);
      expect(t2!.isAfter(t1), isTrue);

      // Admin B still holding stale t0 is rejected without overwriting t2.
      await expectLater(
        repo.saveFresh('pages', 'p1', {'titleAr': 'كتابة قديمة'}, expectedUpdatedAt: t0),
        throwsA(isA<StaleDocumentException>()),
      );
      expect(db.store['pages/p1']!['titleAr'], 'الشباب المحدّث');

      // Deleted doc is also rejected.
      db.store.remove('pages/p1');
      await expectLater(
        repo.saveFresh('pages', 'p1', {'titleAr': 'إعادة إنشاء'}, expectedUpdatedAt: t2),
        throwsA(isA<StaleDocumentException>()),
      );
      expect(db.store.containsKey('pages/p1'), isFalse);
    });

    test('formatAdminError maps StaleDocumentException to friendly localized message', () {
      const err = StaleDocumentException('liturgies/l1');
      expect(formatAdminError(err, isAr: true), adminStrings['staleDocError']![0]);
      expect(formatAdminError(err, isAr: false), adminStrings['staleDocError']![1]);
    });

    test('saveDocFresh and saveFresh throw StaleDocumentException if another writer commits before readback', () async {
      final db = _InMemoryFirestore();
      final t0 = DateTime.utc(2026, 11, 1, 8, 0);
      db.store['settings/features'] = {
        'theme': 'goldenHour',
        'heroTitleAr': 'عنوان',
        'updatedAt': Timestamp.fromDate(t0),
        'updatedBy': 'seed@church.org',
      };
      db.store['pages/p1'] = {
        'slug': 'about',
        'titleAr': 'قديم',
        'updatedAt': Timestamp.fromDate(t0),
        'updatedBy': 'seed@church.org',
      };
      final repo = AdminRepository(db, _FakeAuth());

      // Simulate another admin committing immediately after our transaction commits,
      // before the post-transaction readback.
      db.onAfterTxCommit = (attempt) {
        if (attempt == 1) {
          db.store['settings/features'] = {
            ...db.store['settings/features']!,
            'heroTitleAr': 'تعديل متزامن',
            'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 11, 1, 9, 0)),
            'updatedBy': 'other@church.org',
          };
        } else if (attempt == 3) {
          // attempt 2 is saveDocFresh's _getServerDoc readback transaction;
          // attempt 3 is saveFresh's write transaction.
          db.store['pages/p1'] = {
            ...db.store['pages/p1']!,
            'titleAr': 'صفحة متزامنة',
            'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 11, 1, 9, 5)),
            'updatedBy': 'other@church.org',
          };
        }
      };

      await expectLater(
        repo.saveDocFresh('settings/features', {'theme': 'navy'}, expectedUpdatedAt: t0),
        throwsA(isA<StaleDocumentException>()),
      );
      await expectLater(
        repo.saveFresh('pages', 'p1', {'slug': 'about-2'}, expectedUpdatedAt: t0),
        throwsA(isA<StaleDocumentException>()),
      );
    });

    test('revertWithRevision persists pendingPreRevert across failed multi-chunk revert and carries updatedAt without readback',
        () async {
      final db = _InMemoryFirestore();
      final t0 = DateTime.utc(2026, 11, 1, 8, 0);
      final s0 = DateTime.utc(2026, 11, 1, 8, 5);
      db.store['settings/features'] = {
        'theme': 'navy',
        'heroTitleEn': 'New',
        'pageHeaders': {
          'home': {'titleAr': 'جديد'},
        },
        'updatedAt': Timestamp.fromDate(t0),
        'updatedBy': 'admin1@church.org',
      };
      final initialRev = AdminRevision(
        collection: 'settings',
        docId: 'features',
        docPath: 'settings/features',
        previous: const {
          'theme': 'goldenHour',
          'pageHeaders': {
            'home': {'titleAr': 'قديم'},
          },
        },
        removedKeys: const ['heroTitleEn'],
        savedAt: s0,
        savedBy: 'admin1@church.org',
      );
      db.store['admin_revisions/settings__features'] = {
        'collection': 'settings',
        'docId': 'features',
        'docPath': 'settings/features',
        'previous': initialRev.previous,
        'removedKeys': initialRev.removedKeys,
        'savedAt': Timestamp.fromDate(s0),
        'savedBy': 'admin1@church.org',
      };
      final repo = AdminRepository(db, _FakeAuth());

      // Fail on the 2nd transaction (chunk 1) after chunk 0 has committed.
      db.onBeforeTx = (attempt) {
        if (attempt == 2) throw StateError('network-drop');
      };

      AdminRevision? buildSwap(Map<String, dynamic> preRevertDoc, AdminRevision currentRev) {
        final reverted = applyRevisionPatch(preRevertDoc, currentRev);
        return buildRevisionPayload(
          currentRev.collection,
          currentRev.docId,
          preRevertDoc,
          reverted,
          savedBy: repo.actor,
        );
      }

      await expectLater(
        repo.revertWithRevision(
          revision: initialRev,
          docWriteChunks: [
            {'theme': 'goldenHour', 'heroTitleEn': revisionDeleteField},
            {
              'pageHeaders': {
                'home': {'titleAr': 'قديم'},
              },
            },
          ],
          currentDocData: Map<String, dynamic>.from(db.store['settings/features']!),
          expectedDocUpdatedAt: t0,
          expectedRevSavedAt: s0,
          buildSwappedRevision: buildSwap,
        ),
        throwsA(isA<StateError>()),
      );

      // Verify NO post-commit doc readbacks happened between chunks!
      expect(db.docGetPaths, isEmpty);
      // Chunk 0 committed theme & removed heroTitleEn, and preserved updatedAt at t0.
      expect(db.store['settings/features']!['theme'], 'goldenHour');
      expect(db.store['settings/features']!.containsKey('heroTitleEn'), isFalse);
      expect((db.store['settings/features']!['updatedAt'] as Timestamp).toDate().toUtc(), t0);
      // pendingPreRevert was durably latched onto the revision doc.
      final latchedRev = await repo.getRevision('settings', 'features');
      expect(latchedRev, isNotNull);
      expect(latchedRev!.pendingPreRevert, {'theme': 'navy', 'heroTitleEn': 'New', 'pageHeaders': {'home': {'titleAr': 'جديد'}}});

      // Retry after reloading the doc and revision (simulating closing & reopening editor).
      db.onBeforeTx = null;
      db.docGetPaths.clear();
      final result = await repo.revertWithRevision(
        revision: latchedRev,
        docWriteChunks: [
          {
            'pageHeaders': {
              'home': {'titleAr': 'قديم'},
            },
          },
        ],
        currentDocData: Map<String, dynamic>.from(db.store['settings/features']!),
        expectedDocUpdatedAt: t0,
        expectedRevSavedAt: latchedRev.savedAt,
        buildSwappedRevision: buildSwap,
      );

      expect(result.docData['theme'], 'goldenHour');
      expect(result.docData['pageHeaders'], {
        'home': {'titleAr': 'قديم'},
      });
      // Swapped revision MUST contain the FULL pre-attempt-1 state (including theme & heroTitleEn from chunk 0)!
      expect(result.swappedRevision, isNotNull);
      expect(result.swappedRevision!.previous, {
        'theme': 'navy',
        'heroTitleEn': 'New',
        'pageHeaders': {
          'home': {'titleAr': 'جديد'},
        },
      });
      expect(result.swappedRevision!.removedKeys, isEmpty);
      expect(result.swappedRevision!.pendingPreRevert, isNull);
    });

    test('revertWithRevision rejects concurrent save occurring between chunks', () async {
      final db = _InMemoryFirestore();
      final t0 = DateTime.utc(2026, 11, 1, 8, 0);
      final s0 = DateTime.utc(2026, 11, 1, 8, 5);
      db.store['settings/features'] = {
        'theme': 'navy',
        'pageHeaders': {
          'home': {'titleAr': 'جديد'},
        },
        'updatedAt': Timestamp.fromDate(t0),
        'updatedBy': 'admin1@church.org',
      };
      final rev = AdminRevision(
        collection: 'settings',
        docId: 'features',
        docPath: 'settings/features',
        previous: const {
          'theme': 'goldenHour',
          'pageHeaders': {
            'home': {'titleAr': 'قديم'},
          },
        },
        savedAt: s0,
        savedBy: 'admin1@church.org',
      );
      db.store['admin_revisions/settings__features'] = {
        'collection': 'settings',
        'docId': 'features',
        'docPath': 'settings/features',
        'previous': rev.previous,
        'savedAt': Timestamp.fromDate(s0),
        'savedBy': 'admin1@church.org',
      };
      final repo = AdminRepository(db, _FakeAuth());

      // Another admin commits a concurrent edit right after chunk 0 commits.
      db.onAfterTxCommit = (attempt) {
        if (attempt == 1) {
          db.store['settings/features'] = {
            ...db.store['settings/features']!,
            'heroTitleAr': 'تعديل متزامن',
            'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 11, 1, 9, 0)),
            'updatedBy': 'other@church.org',
          };
        }
      };

      await expectLater(
        repo.revertWithRevision(
          revision: rev,
          docWriteChunks: [
            {'theme': 'goldenHour'},
            {
              'pageHeaders': {
                'home': {'titleAr': 'قديم'},
              },
            },
          ],
          currentDocData: Map<String, dynamic>.from(db.store['settings/features']!),
          expectedDocUpdatedAt: t0,
          expectedRevSavedAt: s0,
          buildSwappedRevision: (pre, r) => buildRevisionPayload('settings', 'features', pre, applyRevisionPatch(pre, r)),
        ),
        throwsA(isA<StaleDocumentException>()),
      );

      // No post-commit doc read-back happened between chunk 0 and chunk 1, and pageHeaders was NOT overwritten!
      expect(db.docGetPaths, isEmpty);
      expect(db.store['settings/features']!['pageHeaders'], {
        'home': {'titleAr': 'جديد'},
      });
      expect(db.store['settings/features']!['heroTitleAr'], 'تعديل متزامن');
    });

    test('saveFresh & saveDocFresh read back via transaction when get(Source.server) returns stale watch cache',
        () async {
      final db = _InMemoryFirestore()..staleServerDocGet = true;
      final t0 = DateTime.utc(2026, 11, 1, 8, 0);
      db.store['seasons/nativity-2027'] = {
        'key': 'nativity',
        'nameAr': 'عيد الميلاد المجيد',
        'startsAt': Timestamp.fromDate(DateTime.utc(2027, 1, 5, 22, 0)),
        'endsAt': Timestamp.fromDate(DateTime.utc(2027, 1, 7, 21, 59)),
        'active': false,
        'deletedAt': null,
        'updatedAt': Timestamp.fromDate(t0),
        'updatedBy': 'seed@church.org',
      };
      db.store['settings/features'] = {
        'theme': 'goldenHour',
        'updatedAt': Timestamp.fromDate(t0),
        'updatedBy': 'seed@church.org',
      };
      // Pre-populate active watch cache with pre-commit snapshots (returned even for Source.server on Web).
      db.staleCache['seasons/nativity-2027'] = Map<String, dynamic>.from(db.store['seasons/nativity-2027']!);
      db.staleCache['settings/features'] = Map<String, dynamic>.from(db.store['settings/features']!);
      final repo = AdminRepository(db, _FakeAuth());

      final t1 = await repo.saveFresh(
        'seasons',
        'nativity-2027',
        {'nameAr': 'عيد الميلاد المجيد - اختبار QA'},
        expectedUpdatedAt: t0,
      );
      expect(t1, isNotNull);
      expect(t1!.isAfter(t0), isTrue);
      expect(db.docGets, isEmpty);
      expect(db.txGetPaths, ['seasons/nativity-2027', 'seasons/nativity-2027']);

      db.txGetPaths.clear();
      final t2 = await repo.saveDocFresh('settings/features', {'theme': 'navy'}, expectedUpdatedAt: t0);
      expect(t2, isNotNull);
      expect(t2!.isAfter(t0), isTrue);
      expect(db.docGets, isEmpty);
      expect(db.txGetPaths, ['settings/features', 'settings/features']);
    });

    test('saveRevision reads back via transaction when get(Source.server) returns stale watch cache', () async {
      final db = _InMemoryFirestore()..staleServerDocGet = true;
      final t0 = DateTime.utc(2026, 11, 1, 8, 0);
      final s0 = DateTime.utc(2026, 11, 1, 8, 1);
      db.store['pages/p1'] = {
        'slug': 'about',
        'titleAr': 'جديد',
        'updatedAt': Timestamp.fromDate(t0),
        'updatedBy': 'admin1@church.org',
      };
      db.store['admin_revisions/pages__p1'] = {
        'collection': 'pages',
        'docId': 'p1',
        'docPath': 'pages/p1',
        'previous': const {'titleAr': 'قديم'},
        'savedAt': Timestamp.fromDate(s0),
        'savedBy': 'admin1@church.org',
      };
      // Stale local cache still has the old revision (or null savedAt from latency compensation).
      db.staleCache['admin_revisions/pages__p1'] = {
        'collection': 'pages',
        'docId': 'p1',
        'docPath': 'pages/p1',
        'previous': const {'titleAr': 'أقدم'},
        'savedAt': null,
        'savedBy': 'admin1@church.org',
      };
      final repo = AdminRepository(db, _FakeAuth());

      final rev1 = AdminRevision(
        collection: 'pages',
        docId: 'p1',
        docPath: 'pages/p1',
        previous: const {'titleAr': 'بعد التعديل'},
        savedBy: 'admin1@church.org',
      );
      final savedTx = await repo.saveRevision(rev1, expectedDocUpdatedAt: t0);
      expect(savedTx, isNotNull);
      expect(savedTx!.savedAt, isNotNull);
      expect(savedTx.previous, const {'titleAr': 'بعد التعديل'});
      expect(db.docGets, isEmpty);
      expect(db.txGetPaths, containsAllInOrder(['pages/p1', 'admin_revisions/pages__p1']));

      db.txGetPaths.clear();
      final rev2 = AdminRevision(
        collection: 'pages',
        docId: 'p1',
        docPath: 'pages/p1',
        previous: const {'titleAr': 'تعديل مباشر'},
        savedBy: 'admin1@church.org',
      );
      final savedDirect = await repo.saveRevision(rev2);
      expect(savedDirect, isNotNull);
      expect(savedDirect!.savedAt, isNotNull);
      expect(savedDirect.previous, const {'titleAr': 'تعديل مباشر'});
      expect(db.docGets, isEmpty);
      expect(db.txGetPaths, ['admin_revisions/pages__p1']);
    });

    test('revertWithRevision reads back doc and revision via transaction when get(Source.server) is stale',
        () async {
      final db = _InMemoryFirestore()..staleServerDocGet = true;
      final t0 = DateTime.utc(2026, 11, 1, 8, 0);
      final s0 = DateTime.utc(2026, 11, 1, 8, 5);
      db.store['pages/p1'] = {
        'titleAr': 'جديد',
        'updatedAt': Timestamp.fromDate(t0),
        'updatedBy': 'admin1@church.org',
      };
      final rev = AdminRevision(
        collection: 'pages',
        docId: 'p1',
        docPath: 'pages/p1',
        previous: const {'titleAr': 'قديم'},
        savedAt: s0,
        savedBy: 'admin1@church.org',
      );
      db.store['admin_revisions/pages__p1'] = {
        'collection': 'pages',
        'docId': 'p1',
        'docPath': 'pages/p1',
        'previous': rev.previous,
        'savedAt': Timestamp.fromDate(s0),
        'savedBy': 'admin1@church.org',
      };
      // Stale local cache holds pre-revert doc & pre-swap revision.
      db.staleCache['pages/p1'] = Map<String, dynamic>.from(db.store['pages/p1']!);
      db.staleCache['admin_revisions/pages__p1'] = Map<String, dynamic>.from(db.store['admin_revisions/pages__p1']!);
      final repo = AdminRepository(db, _FakeAuth());

      final result = await repo.revertWithRevision(
        revision: rev,
        docWriteChunks: [
          {'titleAr': 'قديم'},
        ],
        currentDocData: Map<String, dynamic>.from(db.store['pages/p1']!),
        expectedDocUpdatedAt: t0,
        expectedRevSavedAt: s0,
        buildSwappedRevision: (pre, r) => buildRevisionPayload(
          'pages',
          'p1',
          pre,
          applyRevisionPatch(pre, r),
          savedBy: repo.actor,
        ),
      );

      expect(result.docData['titleAr'], 'قديم');
      expect(result.updatedAt, isNotNull);
      expect(result.updatedAt!.isAfter(t0), isTrue);
      expect(result.swappedRevision, isNotNull);
      expect(result.swappedRevision!.previous, const {'titleAr': 'جديد'});
      expect(db.docGets, isEmpty);
      expect(db.txGetPaths, containsAllInOrder([
        'pages/p1',
        'admin_revisions/pages__p1',
        'pages/p1',
        'admin_revisions/pages__p1',
      ]));
    });

    test('revertWithRevision atomically reads and writes extraPlan docs and aborts both on stale doc', () async {
      final db = _InMemoryFirestore();
      final t0 = DateTime.utc(2026, 11, 1, 8, 0);
      final s0 = DateTime.utc(2026, 11, 1, 8, 5);
      db.store['seasons/hw'] = {
        'key': 'holy_week',
        'active': true,
        'updatedAt': Timestamp.fromDate(t0),
        'updatedBy': 'admin1@church.org',
      };
      db.store['settings/features'] = {
        'seasonPreset': {'seasonId': 'hw', 'seasonKey': 'holy_week', 'options': ['hideMeetings']},
        'updatedAt': Timestamp.fromDate(t0),
      };
      final rev = AdminRevision(
        collection: 'seasons',
        docId: 'hw',
        docPath: 'seasons/hw',
        previous: const {'active': false},
        savedAt: s0,
        savedBy: 'admin1@church.org',
      );
      db.store['admin_revisions/seasons__hw'] = {
        'collection': 'seasons',
        'docId': 'hw',
        'docPath': 'seasons/hw',
        'previous': rev.previous,
        'savedAt': Timestamp.fromDate(s0),
        'savedBy': 'admin1@church.org',
      };
      final repo = AdminRepository(db, _FakeAuth());

      // Stale precondition leaves both seasons/hw and settings/features untouched.
      await expectLater(
        repo.revertWithRevision(
          revision: rev,
          docWriteChunks: [const {'active': false}],
          currentDocData: Map<String, dynamic>.from(db.store['seasons/hw']!),
          expectedDocUpdatedAt: DateTime.utc(2026, 10, 31, 8, 0),
          expectedRevSavedAt: s0,
          buildSwappedRevision: (pre, r) => null,
          extraPlan: (
            readPaths: const ['settings/features'],
            buildWrites: (revertedDoc, extraDocs) => const {'settings/features': {'seasonPreset': null}},
          ),
        ),
        throwsA(isA<StaleDocumentException>()),
      );
      expect(db.store['seasons/hw']!['active'], isTrue);
      expect(db.store['settings/features']!['seasonPreset'], isNotNull);

      // Matching precondition commits both seasons/hw and settings/features in one tx.
      await repo.revertWithRevision(
        revision: rev,
        docWriteChunks: [const {'active': false}],
        currentDocData: Map<String, dynamic>.from(db.store['seasons/hw']!),
        expectedDocUpdatedAt: t0,
        expectedRevSavedAt: s0,
        buildSwappedRevision: (pre, r) => null,
        extraPlan: (
          readPaths: const ['settings/features'],
          buildWrites: (revertedDoc, extraDocs) {
            expect(revertedDoc['active'], isFalse);
            expect(extraDocs['settings/features']?['seasonPreset'], isNotNull);
            return const {'settings/features': {'seasonPreset': null}};
          },
        ),
      );
      expect(db.store['seasons/hw']!['active'], isFalse);
      expect(db.store['settings/features']!['seasonPreset'], isNull);
    });
  });

  group('Collection DocEditor concurrent-edit guard', () {
    testWidgets('watches existing doc, shows updatedElsewhere banner when dirty, reloads, and rejects stale save',
        (tester) async {
      final t0 = DateTime.utc(2026, 11, 10, 9, 0);
      final backend = _LiveAdminBackend(
        initialCollections: {
          'alerts': [
            AdminDoc('a1', {
              'titleAr': 'تنويه قديم',
              'bodyAr': 'نص قديم',
              'active': true,
              'priority': 10,
              'updatedAt': t0,
              'updatedBy': 'admin2@church.org',
            }),
          ],
        },
      );
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(
        CollectionListScreen(repo: backend, def: collectionById('alerts')!),
      ));
      await tester.pumpAndSettle();

      // Open existing doc in DocEditor.
      await tester.tap(find.text('تنويه قديم'));
      await tester.pumpAndSettle();
      expect(find.byType(DocEditor), findsOneWidget);
      expect(find.byType(MaterialBanner), findsNothing);

      // Make local edit -> dirty.
      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'تعديل المشرف الأول');
      await tester.pump();

      // Simulate another admin updating alerts/a1 remotely.
      final t1 = DateTime.utc(2026, 11, 10, 9, 5);
      backend.emitRemoteDoc('alerts/a1', {
        'titleAr': 'تعديل المشرف الثاني',
        'bodyAr': 'نص من المشرف الثاني',
        'active': true,
        'priority': 20,
        'updatedAt': t1,
        'updatedBy': 'admin2@church.org',
      }, stamp: false);
      await tester.pumpAndSettle();

      // Banner appears with Reload action.
      expect(find.byType(MaterialBanner), findsOneWidget);
      expect(find.text(adminStrings['updatedElsewhere']![1]), findsOneWidget);

      // Saving before reloading rejects with StaleDocumentException and does NOT overwrite.
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
      expect(find.textContaining(adminStrings['staleDocError']![1]), findsWidgets);
      expect(backend.docs['alerts/a1']!['titleAr'], 'تعديل المشرف الثاني');

      // Tapping Reload loads remote changes, clears banner, and lets subsequent edits save cleanly.
      await tester.tap(find.widgetWithText(TextButton, adminStrings['reload']![1]));
      await tester.pumpAndSettle();
      expect(find.byType(MaterialBanner), findsNothing);
      expect(
        find.descendant(of: find.byKey(const ValueKey('field-titleAr')), matching: find.text('تعديل المشرف الثاني')),
        findsOneWidget,
      );

      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'تعديل مدمج بعد التحميل');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();
      expect(backend.docs['alerts/a1']!['titleAr'], 'تعديل مدمج بعد التحميل');
    });

    testWidgets('new collection DocEditor does not watch or use saveFresh', (tester) async {
      final backend = _LiveAdminBackend(initialCollections: {'alerts': []});
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(
        CollectionListScreen(repo: backend, def: collectionById('alerts')!),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('admin-add-alerts')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'تنويه جديد');
      await tester.enterText(find.byKey(const ValueKey('field-bodyAr')), 'نص التنويه الجديد');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();

      expect(backend.collectionSaves, hasLength(1));
      expect(backend.collectionSaves.single.id, isNull);
      expect(backend.docSaves, isEmpty);
    });
  });

  group('ContactCategoriesScreen concurrent-edit guard', () {
    testWidgets('shows updatedElsewhere banner when dirty, reloads, and rejects stale save', (tester) async {
      final t0 = DateTime.utc(2026, 11, 10, 10, 0);
      final t1 = DateTime.utc(2026, 11, 10, 10, 5);
      final initialCats = ContactSettings(const [
        ContactCategory(slot: 'c1', labelAr: 'استفسار', labelEn: 'Inquiry', order: 10),
        ContactCategory(slot: 'c2', labelAr: 'اقتراح', labelEn: 'Suggestion', order: 20),
      ]);
      final remoteCats = ContactSettings(const [
        ContactCategory(slot: 'c1', labelAr: 'استفسار محدث', labelEn: 'Updated inquiry', order: 10),
        ContactCategory(slot: 'c2', labelAr: 'اقتراح', labelEn: 'Suggestion', order: 20),
      ]);
      final backend = _LiveAdminBackend(initialDocs: {
        'settings/contact': {...initialCats.toMap(), 'updatedAt': t0},
      });
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(ContactCategoriesScreen(repo: backend)));
      await tester.pumpAndSettle();
      expect(find.byType(MaterialBanner), findsNothing);

      // Edit c1 -> dirty.
      final c1Field = find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('catLabelAr-c1-'),
      );
      await tester.enterText(c1Field, 'تعديل محلي');
      await tester.pump();

      // Remote admin updates settings/contact.
      backend.emitRemoteDoc('settings/contact', {...remoteCats.toMap(), 'updatedAt': t1}, stamp: false);
      await tester.pumpAndSettle();

      expect(find.byType(MaterialBanner), findsOneWidget);
      expect(find.text(adminStrings['updatedElsewhere']![1]), findsOneWidget);

      // Saving while stale aborts via saveDocsFresh and keeps remote data intact.
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();
      expect(find.textContaining(adminStrings['staleDocError']![1]), findsOneWidget);
      expect(backend.docSaves, isEmpty);
      expect(ContactSettings.fromMap(backend.docs['settings/contact']).bySlot('c1')!.labelAr, 'استفسار محدث');

      // Reloading updates the form and clears the banner.
      await tester.tap(find.widgetWithText(TextButton, adminStrings['reload']![1]));
      await tester.pumpAndSettle();
      expect(find.byType(MaterialBanner), findsNothing);
      expect(find.text('استفسار محدث'), findsOneWidget);
    });
  });

  group('NotificationsAdminSection diff-writing & concurrent-edit guard', () {
    testWidgets('writes only changed push keys and guards against stale saves + shows updatedElsewhere banner',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final t0 = DateTime.utc(2026, 11, 10, 11, 0);
      final backend = _LiveAdminBackend(initialDocs: {
        'settings/features': {
          'push': false,
          'pushTypes': ['announcements', 'verse_daily', 'reminders'],
          'reminderLeads': [0, 15, 60],
          'reminderDefaultLead': 60,
          'reminderSources': 'lit,mtg,day',
          'notifyTypes': <String>[],
          'updatedAt': t0,
        },
        'settings/notifications': {'schedule': <String>[]},
      });
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(NotificationsAdminSection(repo: backend, role: 'owner')));
      await tester.pumpAndSettle();

      // Toggle only master push switch -> only 'push' is written.
      await tester.tap(find.byKey(const ValueKey('push-master-switch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('save-settings')));
      await tester.pumpAndSettle();

      expect(backend.docSaves, hasLength(1));
      expect(backend.docSaves.single.path, 'settings/features');
      expect(backend.docSaves.single.data, {'push': true});
      // Own save echo must NOT show updatedElsewhere banner.
      expect(find.byType(MaterialBanner), findsNothing);
      // Let the "Settings saved." SnackBar clear before tapping save-settings again.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Edit reminderSources -> dirty, then another admin changes settings/features remotely.
      await tester.tap(find.byKey(const ValueKey('src-day')));
      await tester.pumpAndSettle();
      final tRemote = DateTime.utc(2026, 11, 10, 11, 5);
      backend.emitRemoteDoc('settings/features', {
        ...backend.docs['settings/features']!,
        'push': false,
        'updatedAt': tRemote,
      }, stamp: false);
      await tester.pumpAndSettle();

      expect(find.byType(MaterialBanner), findsOneWidget);
      expect(find.text(adminStrings['updatedElsewhere']![1]), findsOneWidget);

      // Stale save is rejected without overwriting remote.
      await tester.tap(find.byKey(const ValueKey('save-settings')));
      await tester.pumpAndSettle();
      expect(backend.docSaves, hasLength(1));
      expect(find.textContaining(adminStrings['staleDocError']![1]), findsOneWidget);
      expect(backend.docs['settings/features']!['push'], isFalse);

      // Reload restores remote values and clears banner.
      await tester.tap(find.widgetWithText(TextButton, adminStrings['reload']![1]));
      await tester.pumpAndSettle();
      expect(find.byType(MaterialBanner), findsNothing);
    });

    testWidgets('includes reminderLeads when changing reminderDefaultLead on a doc without stored reminderLeads',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final backend = _LiveAdminBackend(initialDocs: {
        'settings/features': {'push': true, 'updatedAt': DateTime.utc(2026, 11, 10, 11, 0)},
        'settings/notifications': {'schedule': <String>[]},
      });
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(NotificationsAdminSection(repo: backend, role: 'owner')));
      await tester.pumpAndSettle();

      // Change only default lead from 60 to 15 via the dropdown.
      await tester.tap(find.byKey(const ValueKey('default-lead-0,15,60,1440')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15 minutes before').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('save-settings')));
      await tester.pumpAndSettle();

      expect(backend.docSaves, hasLength(1));
      expect(backend.docSaves.single.data, {
        'reminderDefaultLead': 15,
        'reminderLeads': [0, 15, 60, 1440],
      });
    });
  });

  group('Admin settings screens onClean & themeColors echo guard', () {
    Future<void> discardEdits(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();
    }

    Future<void> enterLowContrastPrimary(WidgetTester tester) async {
      await tester.ensureVisible(find.byKey(const ValueKey('occasions-colors')));
      await tester.tap(find.byKey(const ValueKey('occasions-colors')));
      await tester.pumpAndSettle();
      final primaryField = find.byKey(const ValueKey('occasions-hex-primary'));
      await tester.ensureVisible(primaryField);
      // Light grey (#EEEEEE) on light background fails contrast and is auto-darkened by withReadableCustom().
      await tester.enterText(primaryField, '#EEEEEE');
      await tester.pump();
    }

    testWidgets('FeaturesScreen: Cancel clears updatedElsewhere and loads remote features + heroImageUrl',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final t0 = DateTime.utc(2026, 11, 10, 12, 0);
      final t1 = DateTime.utc(2026, 11, 10, 12, 5);
      final backend = _LiveAdminBackend(initialDocs: {
        'settings/features': {'heroTitleAr': 'عنوان قديم', 'updatedAt': t0},
        'settings/church': {'heroImageUrl': 'https://example.com/old.jpg', 'updatedAt': t0},
      });
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(FeaturesScreen(repo: backend)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('features-heroTitleAr')), 'مسودة محلية');
      await tester.pump();

      backend.emitRemoteDoc('settings/features', {'heroTitleAr': 'عنوان من مشرف آخر', 'updatedAt': t1}, stamp: false);
      backend.emitRemoteDoc(
        'settings/church',
        {'heroImageUrl': 'https://example.com/remote.jpg', 'updatedAt': t1},
        stamp: false,
      );
      await tester.pumpAndSettle();

      expect(find.byType(MaterialBanner), findsOneWidget);
      expect(find.text(adminStrings['updatedElsewhere']![1]), findsOneWidget);

      await discardEdits(tester);

      expect(find.byType(MaterialBanner), findsNothing);
      await tester.tap(find.byKey(const ValueKey('features-tab-hero')));
      await tester.pumpAndSettle();
      final titleField = tester.widget<TextFormField>(find.byKey(const ValueKey('features-heroTitleAr')));
      final heroField = tester.widget<TextFormField>(find.byKey(const ValueKey('features-heroImageUrl')));
      expect(titleField.controller?.text, 'عنوان من مشرف آخر');
      expect(heroField.controller?.text, 'https://example.com/remote.jpg');
    });

    testWidgets('BannerScreen: Cancel clears updatedElsewhere and loads remote banner', (tester) async {
      final t0 = DateTime.utc(2026, 11, 10, 12, 0);
      final t1 = DateTime.utc(2026, 11, 10, 12, 5);
      final backend = _LiveAdminBackend(initialDocs: {
        'settings/features': {'bannerAr': 'إعلان قديم', 'updatedAt': t0},
      });
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(BannerScreen(repo: backend)));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'إعلان محلي');
      await tester.pump();

      backend.emitRemoteDoc('settings/features', {'bannerAr': 'إعلان من مشرف آخر', 'updatedAt': t1}, stamp: false);
      await tester.pumpAndSettle();
      expect(find.byType(MaterialBanner), findsOneWidget);

      await discardEdits(tester);

      expect(find.byType(MaterialBanner), findsNothing);
      final field = tester.widget<TextFormField>(find.byKey(const ValueKey('features-bannerAr')));
      expect(field.controller?.text, 'إعلان من مشرف آخر');
    });

    testWidgets('AppearanceScreen: Cancel clears updatedElsewhere and loads remote theme', (tester) async {
      final t0 = DateTime.utc(2026, 11, 10, 12, 0);
      final t1 = DateTime.utc(2026, 11, 10, 12, 5);
      final backend = _LiveAdminBackend(initialDocs: {
        'settings/features': {'theme': ThemePresets.goldenHour, 'updatedAt': t0},
      });
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(AppearanceScreen(repo: backend)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('theme-${ThemePresets.nativity}')));
      await tester.pump();

      backend.emitRemoteDoc('settings/features', {'theme': ThemePresets.resurrection, 'updatedAt': t1}, stamp: false);
      await tester.pumpAndSettle();
      expect(find.byType(MaterialBanner), findsOneWidget);

      await discardEdits(tester);

      expect(find.byType(MaterialBanner), findsNothing);
      final state = tester.state<AppearanceEditorState>(find.byType(AppearanceEditor));
      expect(state.collect().theme, ThemePresets.resurrection);
    });

    testWidgets('ChurchInfoScreen: Cancel clears updatedElsewhere and loads remote church doc', (tester) async {
      final t0 = DateTime.utc(2026, 11, 10, 12, 0);
      final t1 = DateTime.utc(2026, 11, 10, 12, 5);
      final backend = _LiveAdminBackend(initialDocs: {
        'settings/church': {
          'nameAr': 'اسم قديم',
          'nameEn': 'Old Name',
          'addressAr': 'العنوان',
          'addressEn': 'Address',
          'updatedAt': t0,
        },
        'settings/features': {'englishEnabled': true, 'updatedAt': t0},
      });
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(ChurchInfoScreen(repo: backend, doc: churchInfoDoc)));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'تعديل محلي');
      await tester.pump();

      backend.emitRemoteDoc('settings/church', {
        'nameAr': 'اسم من مشرف آخر',
        'nameEn': 'Remote Name',
        'addressAr': 'العنوان',
        'addressEn': 'Address',
        'updatedAt': t1,
      }, stamp: false);
      await tester.pumpAndSettle();
      expect(find.byType(MaterialBanner), findsOneWidget);

      await discardEdits(tester);

      expect(find.byType(MaterialBanner), findsNothing);
      final field = tester.widget<TextFormField>(find.byKey(const ValueKey('field-nameAr')));
      expect(field.controller?.text, 'اسم من مشرف آخر');
    });

    testWidgets('AppearanceScreen: saving auto-corrected colors with live snapshot during readback does not flash banner',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final t0 = DateTime.utc(2026, 11, 10, 12, 0);
      final gate = Completer<void>();
      final backend = _LiveAdminBackend(initialDocs: {
        'settings/features': {'theme': ThemePresets.goldenHour, 'updatedAt': t0},
      })
        ..readbackGate = gate;
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(AppearanceScreen(repo: backend)));
      await tester.pumpAndSettle();
      final stateBefore = tester.state<AppearanceEditorState>(find.byType(AppearanceEditor));

      await enterLowContrastPrimary(tester);
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      // Pump while _getServerDocs readback is still in flight after live snapshot arrived.
      await tester.pump();
      await tester.pump();

      expect(find.byType(MaterialBanner), findsNothing);

      gate.complete();
      await tester.pumpAndSettle();

      expect(find.byType(MaterialBanner), findsNothing);
      final stateAfter = tester.state<AppearanceEditorState>(find.byType(AppearanceEditor));
      expect(identical(stateBefore, stateAfter), isTrue);
      expect(stateAfter.dirty, isFalse);
      final stored = FeatureSettings.fromMap(backend.docs['settings/features']);
      expect(stateAfter.collect().occasions.colorsToMap(), stored.occasions.colorsToMap());
    });

    testWidgets('AppearanceScreen: saving auto-corrected colors on readback timeout does not stick banner or remount',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final t0 = DateTime.utc(2026, 11, 10, 12, 0);
      final backend = _LiveAdminBackend(initialDocs: {
        'settings/features': {'theme': ThemePresets.goldenHour, 'updatedAt': t0},
      })
        ..timeoutReadback = true
        ..emitSnapshotDuringSave = false;
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(AppearanceScreen(repo: backend)));
      await tester.pumpAndSettle();
      final stateBefore = tester.state<AppearanceEditorState>(find.byType(AppearanceEditor));

      await enterLowContrastPrimary(tester);
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      // Now the live snapshot with the server-assigned updatedAt arrives after readback timed out.
      backend.emitRemoteDoc('settings/features', backend.docs['settings/features'], stamp: false);
      await tester.pumpAndSettle();

      expect(find.byType(MaterialBanner), findsNothing);
      final stateAfter = tester.state<AppearanceEditorState>(find.byType(AppearanceEditor));
      expect(identical(stateBefore, stateAfter), isTrue);
      expect(stateAfter.dirty, isFalse);
    });

    testWidgets('AppearanceScreen: genuine concurrent edit while dirty still shows updatedElsewhere', (tester) async {
      final t0 = DateTime.utc(2026, 11, 10, 12, 0);
      final t1 = DateTime.utc(2026, 11, 10, 12, 5);
      final backend = _LiveAdminBackend(initialDocs: {
        'settings/features': {'theme': ThemePresets.goldenHour, 'updatedAt': t0},
      });
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(AppearanceScreen(repo: backend)));
      await tester.pumpAndSettle();

      // Local admin edits theme to nativity.
      await tester.tap(find.byKey(const ValueKey('theme-${ThemePresets.nativity}')));
      await tester.pump();

      // Another admin concurrently edits theme to resurrection.
      backend.emitRemoteDoc('settings/features', {'theme': ThemePresets.resurrection, 'updatedAt': t1}, stamp: false);
      await tester.pumpAndSettle();

      expect(find.byType(MaterialBanner), findsOneWidget);
      expect(find.text(adminStrings['updatedElsewhere']![1]), findsOneWidget);
    });
  });

  group('AdminStaleDocBanner lock parity across all admin surfaces', () {
    Finder reloadButton() => find.descendant(
          of: find.byType(AdminStaleDocBanner),
          matching: find.widgetWithText(TextButton, adminStrings['reload']![1]),
        );

    TextButton reloadWidget(WidgetTester tester) => tester.widget<TextButton>(reloadButton());

    testWidgets('AdminStaleDocBanner disables Reload when locked or onReload is null and localizes EN/AR',
        (tester) async {
      var reloads = 0;

      await tester.pumpWidget(_app(
        AdminStaleDocBanner(locked: true, onReload: () => reloads++),
      ));
      await tester.pumpAndSettle();

      expect(find.byType(MaterialBanner), findsOneWidget);
      expect(find.text(adminStrings['updatedElsewhere']![1]), findsOneWidget);
      expect(reloadWidget(tester).onPressed, isNull);
      await tester.tap(reloadButton());
      await tester.pump();
      expect(reloads, 0);

      await tester.pumpWidget(_app(
        const AdminStaleDocBanner(locked: false, onReload: null),
      ));
      await tester.pumpAndSettle();
      expect(reloadWidget(tester).onPressed, isNull);

      await tester.pumpWidget(_app(
        AdminStaleDocBanner(locked: false, onReload: () => reloads++),
      ));
      await tester.pumpAndSettle();
      expect(reloadWidget(tester).onPressed, isNotNull);
      await tester.tap(reloadButton());
      await tester.pump();
      expect(reloads, 1);

      await tester.pumpWidget(_app(
        AdminStaleDocBanner(locked: false, onReload: () => reloads++),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();
      expect(find.text(adminStrings['updatedElsewhere']![0]), findsOneWidget);
      expect(find.widgetWithText(TextButton, adminStrings['reload']![0]), findsOneWidget);
    });

    testWidgets('Standalone DocEditor disables Reload during dialog lock, in-flight save, and in-flight revert',
        (tester) async {
      final t0 = DateTime.utc(2026, 11, 10, 9, 0);
      final t1 = DateTime.utc(2026, 11, 10, 9, 5);
      final backend = _LiveAdminBackend(
        initialCollections: {
          'alerts': [
            AdminDoc('a1', {
              'titleAr': 'تنويه قديم',
              'bodyAr': 'نص قديم',
              'active': true,
              'priority': 10,
              'updatedAt': t0,
              'updatedBy': 'admin2@church.org',
            }),
          ],
        },
      );
      backend.revisions['alerts/a1'] = AdminRevision(
        collection: 'alerts',
        docId: 'a1',
        docPath: 'alerts/a1',
        previous: const {'titleAr': 'تنويه أقدم'},
        savedBy: 'admin1@church.org',
        savedAt: t0,
      );
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(
        CollectionListScreen(repo: backend, def: collectionById('alerts')!),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('تنويه قديم'));
      await tester.pumpAndSettle();
      final editorState = tester.state<DocEditorState>(find.byType(DocEditor));

      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'تعديل محلي');
      await tester.pump();

      backend.emitRemoteDoc('alerts/a1', {
        'titleAr': 'تعديل المشرف الثاني',
        'bodyAr': 'نص من المشرف الثاني',
        'active': true,
        'priority': 20,
        'updatedAt': t1,
        'updatedBy': 'admin2@church.org',
      }, stamp: false);
      await tester.pumpAndSettle();

      expect(find.byType(AdminStaleDocBanner), findsOneWidget);
      expect(reloadWidget(tester).onPressed, isNotNull);
      expect(editorState.isBusy, isFalse);

      // 1. AdminActionGuard confirmation dialog (revert diff) locks Reload even before saving/reverting starts.
      final revertBtn = find.byKey(const Key('editor-revert-last-save'));
      await tester.ensureVisible(revertBtn);
      await tester.tap(revertBtn);
      await tester.pumpAndSettle();
      expect(editorState.saving, isFalse);
      expect(editorState.reverting, isFalse);
      expect(editorState.isBusy, isTrue);
      expect(reloadWidget(tester).onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
      expect(editorState.isBusy, isFalse);
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 2. In-flight save locks Reload and keeps local edits + error feedback intact.
      final saveGate = Completer<void>();
      backend.saveGate = saveGate;
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pump();
      expect(editorState.saving, isTrue);
      expect(editorState.isBusy, isTrue);
      expect(reloadWidget(tester).onPressed, isNull);
      await tester.tap(reloadButton(), warnIfMissed: false);
      await tester.pump();
      expect(
        find.descendant(of: find.byKey(const ValueKey('field-titleAr')), matching: find.text('تعديل محلي')),
        findsOneWidget,
      );
      saveGate.complete();
      backend.saveGate = null;
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
      expect(editorState.isBusy, isFalse);
      expect(reloadWidget(tester).onPressed, isNotNull);

      // Let the error SnackBar clear so it does not obscure editor-revert-last-save.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // 3. In-flight revert locks Reload and re-enables once settled.
      final revertGate = Completer<void>();
      backend.revertGate = revertGate;
      await tester.ensureVisible(revertBtn);
      await tester.tap(revertBtn);
      await tester.pumpAndSettle();
      expect(editorState.isBusy, isTrue);
      expect(reloadWidget(tester).onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pump();
      expect(editorState.reverting, isTrue);
      expect(editorState.isBusy, isTrue);
      expect(reloadWidget(tester).onPressed, isNull);

      revertGate.complete();
      backend.revertGate = null;
      await tester.pumpAndSettle();
      expect(editorState.isBusy, isFalse);
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 4. Once unlocked, Reload works normally.
      await tester.ensureVisible(reloadButton());
      await tester.tap(reloadButton());
      await tester.pumpAndSettle();
      expect(find.byType(AdminStaleDocBanner), findsNothing);
      expect(
        find.descendant(of: find.byKey(const ValueKey('field-titleAr')), matching: find.text('تعديل المشرف الثاني')),
        findsOneWidget,
      );
    });

    testWidgets(
        'ChurchInfoScreen immediately disables Reload during DocEditor dialogs, in-flight save, and in-flight revert',
        (tester) async {
      final t0 = DateTime.utc(2026, 11, 10, 12, 0);
      final t1 = DateTime.utc(2026, 11, 10, 12, 5);
      final backend = _LiveAdminBackend(initialDocs: {
        'settings/church': {
          'nameAr': 'اسم قديم',
          'nameEn': 'Old Name',
          'addressAr': 'العنوان',
          'addressEn': 'Address',
          'updatedAt': t0,
        },
        'settings/features': {'englishEnabled': true, 'updatedAt': t0},
      });
      backend.revisions['settings/church'] = AdminRevision(
        collection: 'settings',
        docId: 'church',
        docPath: 'settings/church',
        previous: const {'nameAr': 'اسم أقدم'},
        savedBy: 'admin1@church.org',
        savedAt: t0,
      );
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(ChurchInfoScreen(repo: backend, doc: churchInfoDoc)));
      await tester.pumpAndSettle();
      final editorBefore = tester.state<DocEditorState>(find.byType(DocEditor));

      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'تعديل محلي');
      await tester.pump();

      backend.emitRemoteDoc('settings/church', {
        'nameAr': 'اسم من مشرف آخر',
        'nameEn': 'Remote Name',
        'addressAr': 'العنوان',
        'addressEn': 'Address',
        'updatedAt': t1,
      }, stamp: false);
      await tester.pumpAndSettle();

      expect(find.byType(AdminStaleDocBanner), findsOneWidget);
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 1. Opening Save confirmation dialog immediately disables Reload without a new stream event.
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pumpAndSettle();
      expect(reloadWidget(tester).onPressed, isNull);

      // 2. Confirming Save enters in-flight save; Reload stays disabled and DocEditor stays mounted.
      final saveGate = Completer<void>();
      backend.saveGate = saveGate;
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pump();
      expect(reloadWidget(tester).onPressed, isNull);
      await tester.tap(reloadButton(), warnIfMissed: false);
      await tester.pump();
      expect(identical(editorBefore, tester.state<DocEditorState>(find.byType(DocEditor))), isTrue);

      saveGate.complete();
      backend.saveGate = null;
      await tester.pumpAndSettle();
      expect(identical(editorBefore, tester.state<DocEditorState>(find.byType(DocEditor))), isTrue);
      expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 3. Revert confirmation dialog and in-flight revert immediately disable Reload.
      final revertGate = Completer<void>();
      backend.revertGate = revertGate;
      final revertBtn = find.byKey(const Key('editor-revert-last-save'));
      await tester.ensureVisible(revertBtn);
      await tester.tap(revertBtn);
      await tester.pumpAndSettle();
      expect(reloadWidget(tester).onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pump();
      expect(reloadWidget(tester).onPressed, isNull);

      revertGate.complete();
      backend.revertGate = null;
      await tester.pumpAndSettle();
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 4. Reload works once unlocked.
      await tester.ensureVisible(reloadButton());
      await tester.tap(reloadButton());
      await tester.pumpAndSettle();
      expect(find.byType(AdminStaleDocBanner), findsNothing);
      final field = tester.widget<TextFormField>(find.byKey(const ValueKey('field-nameAr')));
      expect(field.controller?.text, 'اسم من مشرف آخر');
    });

    testWidgets('FeaturesDocShell (BannerScreen) disables Reload during save dialog, in-flight save, and revert',
        (tester) async {
      final t0 = DateTime.utc(2026, 11, 10, 12, 0);
      final t1 = DateTime.utc(2026, 11, 10, 12, 5);
      final backend = _LiveAdminBackend(initialDocs: {
        'settings/features': {'bannerAr': 'إعلان قديم', 'updatedAt': t0},
      });
      backend.revisions['settings/features'] = AdminRevision(
        collection: 'settings',
        docId: 'features',
        docPath: 'settings/features',
        previous: const {'bannerAr': 'إعلان أقدم'},
        savedBy: 'admin1@church.org',
        savedAt: t0,
      );
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(BannerScreen(repo: backend)));
      await tester.pumpAndSettle();
      final editorBefore = tester.state<BannerEditorState>(find.byType(BannerEditor));

      await tester.enterText(find.byKey(const ValueKey('features-bannerAr')), 'إعلان محلي');
      await tester.pump();

      backend.emitRemoteDoc('settings/features', {'bannerAr': 'إعلان من مشرف آخر', 'updatedAt': t1}, stamp: false);
      await tester.pumpAndSettle();

      expect(find.byType(AdminStaleDocBanner), findsOneWidget);
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 1. Save confirmation dialog locks Reload.
      await tester.tap(find.byKey(const Key('features-save')));
      await tester.pumpAndSettle();
      expect(reloadWidget(tester).onPressed, isNull);

      // 2. In-flight save locks Reload and preserves editor instance.
      final saveGate = Completer<void>();
      backend.saveGate = saveGate;
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pump();
      expect(reloadWidget(tester).onPressed, isNull);
      await tester.tap(reloadButton(), warnIfMissed: false);
      await tester.pump();
      expect(identical(editorBefore, tester.state<BannerEditorState>(find.byType(BannerEditor))), isTrue);

      saveGate.complete();
      backend.saveGate = null;
      await tester.pumpAndSettle();
      expect(identical(editorBefore, tester.state<BannerEditorState>(find.byType(BannerEditor))), isTrue);
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 3. Revert confirmation dialog and in-flight revert lock Reload.
      final revertGate = Completer<void>();
      backend.revertGate = revertGate;
      final revertBtn = find.byKey(const Key('editor-revert-last-save'));
      await tester.ensureVisible(revertBtn);
      await tester.tap(revertBtn);
      await tester.pumpAndSettle();
      expect(reloadWidget(tester).onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pump();
      expect(reloadWidget(tester).onPressed, isNull);
      expect(identical(editorBefore, tester.state<BannerEditorState>(find.byType(BannerEditor))), isTrue);

      revertGate.complete();
      backend.revertGate = null;
      await tester.pumpAndSettle();
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 4. Reload works once unlocked.
      await tester.tap(reloadButton());
      await tester.pumpAndSettle();
      expect(find.byType(AdminStaleDocBanner), findsNothing);
      final field = tester.widget<TextFormField>(find.byKey(const ValueKey('features-bannerAr')));
      expect(field.controller?.text, 'إعلان من مشرف آخر');
    });

    testWidgets('NotificationsAdminSection disables Reload during in-flight save and AdminActionGuard dialog',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final t0 = DateTime.utc(2026, 11, 10, 11, 0);
      final t1 = DateTime.utc(2026, 11, 10, 11, 5);
      final backend = _LiveAdminBackend(initialDocs: {
        'settings/features': {
          'push': false,
          'pushTypes': ['announcements', 'verse_daily', 'reminders'],
          'reminderLeads': [0, 15, 60],
          'reminderDefaultLead': 60,
          'reminderSources': 'lit,mtg,day',
          'notifyTypes': <String>[],
          'updatedAt': t0,
        },
        'settings/notifications': {'schedule': <String>[]},
      });
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(NotificationsAdminSection(repo: backend, role: 'owner')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('src-day')));
      await tester.pumpAndSettle();

      backend.emitRemoteDoc('settings/features', {
        ...backend.docs['settings/features']!,
        'push': true,
        'updatedAt': t1,
      }, stamp: false);
      await tester.pumpAndSettle();

      expect(find.byType(AdminStaleDocBanner), findsOneWidget);
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 1. AdminActionGuard discard dialog locks Reload.
      await tester.tap(find.byKey(const ValueKey('discard-settings')));
      await tester.pumpAndSettle();
      expect(reloadWidget(tester).onPressed, isNull);
      await tester.tap(find.widgetWithText(FilledButton, adminStrings['keepEditing']![1]));
      await tester.pumpAndSettle();
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 2. In-flight save locks Reload and preserves dirty state.
      final saveGate = Completer<void>();
      backend.saveGate = saveGate;
      await tester.tap(find.byKey(const ValueKey('save-settings')));
      await tester.pump();
      expect(reloadWidget(tester).onPressed, isNull);
      await tester.tap(reloadButton(), warnIfMissed: false);
      await tester.pump();
      expect(find.byType(AdminStaleDocBanner), findsOneWidget);

      saveGate.complete();
      backend.saveGate = null;
      await tester.pumpAndSettle();
      expect(find.textContaining(adminStrings['staleDocError']![1]), findsOneWidget);
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 3. Reload works once unlocked.
      await tester.tap(reloadButton());
      await tester.pumpAndSettle();
      expect(find.byType(AdminStaleDocBanner), findsNothing);
    });

    testWidgets('ContactCategoriesScreen disables Reload during AdminActionGuard dialog and in-flight save',
        (tester) async {
      final t0 = DateTime.utc(2026, 11, 10, 10, 0);
      final t1 = DateTime.utc(2026, 11, 10, 10, 5);
      final initialCats = ContactSettings(const [
        ContactCategory(slot: 'c1', labelAr: 'استفسار', labelEn: 'Inquiry', order: 10),
        ContactCategory(slot: 'c2', labelAr: 'اقتراح', labelEn: 'Suggestion', order: 20),
      ]);
      final remoteCats = ContactSettings(const [
        ContactCategory(slot: 'c1', labelAr: 'استفسار محدث', labelEn: 'Updated inquiry', order: 10),
        ContactCategory(slot: 'c2', labelAr: 'اقتراح', labelEn: 'Suggestion', order: 20),
      ]);
      final backend = _LiveAdminBackend(initialDocs: {
        'settings/contact': {...initialCats.toMap(), 'updatedAt': t0},
      });
      addTearDown(backend.dispose);

      await tester.pumpWidget(_app(ContactCategoriesScreen(repo: backend)));
      await tester.pumpAndSettle();

      final c1Field = find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('catLabelAr-c1-'),
      );
      await tester.enterText(c1Field, 'تعديل محلي');
      await tester.pump();

      backend.emitRemoteDoc('settings/contact', {...remoteCats.toMap(), 'updatedAt': t1}, stamp: false);
      await tester.pumpAndSettle();

      expect(find.byType(AdminStaleDocBanner), findsOneWidget);
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 1. AdminActionGuard discard dialog locks Reload.
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
      await tester.pumpAndSettle();
      expect(reloadWidget(tester).onPressed, isNull);
      await tester.tap(find.widgetWithText(FilledButton, adminStrings['keepEditing']![1]));
      await tester.pumpAndSettle();
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 2. In-flight save locks Reload.
      final saveGate = Completer<void>();
      backend.saveGate = saveGate;
      await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
      await tester.pump();
      expect(reloadWidget(tester).onPressed, isNull);

      saveGate.complete();
      backend.saveGate = null;
      await tester.pumpAndSettle();
      expect(find.textContaining(adminStrings['staleDocError']![1]), findsOneWidget);
      expect(reloadWidget(tester).onPressed, isNotNull);

      // 3. Reload works once unlocked.
      await tester.tap(reloadButton());
      await tester.pumpAndSettle();
      expect(find.byType(AdminStaleDocBanner), findsNothing);
      expect(find.text('استفسار محدث'), findsOneWidget);
    });
  });
}
