import 'admin/admin_test_helpers.dart' show triggerDocEditorSave;
import 'dart:async';
import 'dart:typed_data';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/ui/admin/admin_access.dart';
import 'package:church_portal/ui/admin/admin_env_guard.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/advanced_owner_screen.dart';
import 'package:church_portal/ui/admin/assistant_admin.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/state_switch.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

final _tinyPng = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, //
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

Widget _app(Widget child, {Locale locale = const Locale('ar')}) => MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(locale),
      home: Scaffold(body: child),
    );

class _FakeMedia implements MediaRepository {
  int _seq = 0;
  final Map<String, Uint8List> docs = {};
  final Map<String, List<String>> refs = {};
  final List<String> deleted = [];
  final List<(String id, String docPath)> released = [];

  @override
  Future<MediaImage> upload(EncodedImage img, {String alt = '', String? initialRef}) async {
    final id = 'm${_seq++}';
    docs[id] = img.bytes;
    if (initialRef != null && initialRef.isNotEmpty) {
      refs[id] = [initialRef];
    }
    return MediaImage.inline(id, alt: alt, w: img.w, h: img.h);
  }

  @override
  Future<Uint8List?> load(String id) async => docs[id];

  @override
  Future<void> delete(String id) async {
    deleted.add(id);
    docs.remove(id);
    refs.remove(id);
  }

  @override
  Future<({Set<String> deleted, Set<String> skippedReferenced})> deleteUnreferencedBatch(
    Iterable<String> mediaIds, {
    Map<String, List<String>>? committedRefsSnapshot,
  }) async {
    final removed = <String>{};
    for (final id in mediaIds) {
      await delete(id);
      removed.add(id);
    }
    return (deleted: removed, skippedReferenced: <String>{});
  }

  @override
  Future<void> addRef(String id, String docPath) async {
    refs.putIfAbsent(id, () => []).add(docPath);
  }

  @override
  Future<bool> canAddRef(String id, String? docPath) async => true;

  @override
  Future<bool> releaseDocMediaRef(String id, String docPath) async {
    released.add((id, docPath));
    return false;
  }

  @override
  Future<Set<String>> releaseDocMediaRefs(Iterable<String> mediaIds, String docPath) async {
    final removed = <String>{};
    for (final id in mediaIds) {
      if (await releaseDocMediaRef(id, docPath)) removed.add(id);
    }
    return removed;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirestore implements FirebaseFirestore {
  final Map<String, Map<String, dynamic>> store = {};
  final List<String> trace = [];
  bool hangReadOnlyTx = false;
  int txCount = 0;
  int _tick = 0;
  Future<DocumentSnapshot<Map<String, dynamic>>> Function(String path, GetOptions? options)? onDocGet;
  final Map<String, StreamController<DocumentSnapshot<Map<String, dynamic>>>> _docStreams = {};

  DateTime nextServerTime() => DateTime.utc(2026, 11, 20, 10, 0, ++_tick);

  void applyFields(String path, Map<String, dynamic> data, SetOptions? options, DateTime serverTime) {
    final existing = store[path];
    final result = options == null ? <String, dynamic>{} : <String, dynamic>{...?existing};
    final keysToWrite = options?.mergeFields != null
        ? options!.mergeFields!.map((fp) => fp.components.single).toSet()
        : data.keys.toSet();
    for (final k in keysToWrite) {
      if (!data.containsKey(k)) continue;
      final v = data[k];
      if (v == FieldValue.delete()) {
        result.remove(k);
      } else {
        result[k] = v == FieldValue.serverTimestamp() ? Timestamp.fromDate(serverTime) : v;
      }
    }
    store[path] = result;
  }

  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) => _FakeDocRef(this, documentPath);

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) =>
      _FakeCollectionRef(this, collectionPath);

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    final attempt = ++txCount;
    // Write transaction commits first; the subsequent read-only _getServerDoc
    // transaction hangs forever when hangReadOnlyTx is true.
    if (hangReadOnlyTx && attempt >= 2) {
      return Completer<T>().future;
    }
    final tx = _FakeTransaction(this);
    final result = await transactionHandler(tx);
    tx.commit();
    return result;
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> watchRawDoc(String path) {
    final ctrl = _docStreams.putIfAbsent(
      path,
      () => StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast(),
    );
    scheduleMicrotask(() {
      if (!ctrl.isClosed) {
        final raw = store[path];
        ctrl.add(_FakeDocSnapshot(path.split('/').last, raw == null ? null : Map<String, dynamic>.from(raw)));
      }
    });
    return ctrl.stream;
  }

  void dispose() {
    for (final c in _docStreams.values) {
      c.close();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeCollectionRef implements CollectionReference<Map<String, dynamic>> {
  final _FakeFirestore db;
  @override
  final String path;
  _FakeCollectionRef(this.db, this.path);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) {
    final id = path ?? 'auto-${++db._tick}';
    return _FakeDocRef(db, '${this.path}/$id', id: id);
  }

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
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      Stream.value(_FakeQuerySnapshot());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeQuerySnapshot implements QuerySnapshot<Map<String, dynamic>> {
  @override
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get docs => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeDocRef implements DocumentReference<Map<String, dynamic>> {
  final _FakeFirestore db;
  @override
  final String path;
  @override
  final String id;

  _FakeDocRef(this.db, this.path, {String? id}) : id = id ?? path.split('/').last;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    db.trace.add('get:${options?.source.name ?? 'default'}:$path');
    if (db.onDocGet != null) {
      return db.onDocGet!(path, options);
    }
    final raw = db.store[path];
    return _FakeDocSnapshot(id, raw == null ? null : Map<String, dynamic>.from(raw));
  }

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    db.applyFields(path, data, options, db.nextServerTime());
  }

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      db.watchRawDoc(path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeDocSnapshot implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;

  _FakeDocSnapshot(this.id, this._data);

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() => _data == null ? null : Map<String, dynamic>.from(_data);

  @override
  SnapshotMetadata get metadata => _FakeSnapshotMetadata();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSnapshotMetadata implements SnapshotMetadata {
  @override
  bool get isFromCache => false;
  @override
  bool get hasPendingWrites => false;
}

class _FakeTransaction implements Transaction {
  final _FakeFirestore db;
  final List<({String path, Map<String, dynamic> data, SetOptions? options})> _writes = [];

  _FakeTransaction(this.db);

  @override
  Future<DocumentSnapshot<T>> get<T>(DocumentReference<T> documentReference) async {
    final raw = db.store[documentReference.path];
    return _FakeDocSnapshot(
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
    ));
    return this;
  }

  void commit() {
    final serverTime = db.nextServerTime();
    for (final w in _writes) {
      db.applyFields(w.path, w.data, w.options, serverTime);
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeIdTokenResult implements IdTokenResult {
  final DateTime now = DateTime.now().toUtc();
  @override
  DateTime? get authTime => now;
  @override
  DateTime? get issuedAtTime => now;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUser implements User {
  final List<String>? trace;
  _FakeUser({this.trace});

  @override
  String get uid => 'u-admin';

  @override
  String? get email => 'admin@church.org';

  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) async => _FakeIdTokenResult();

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    trace?.add('getIdToken');
    return 'tok-123';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuth implements FirebaseAuth {
  User? user;
  final StreamController<User?> controller = StreamController<User?>.broadcast();

  _FakeAuth({this.user});

  @override
  User? get currentUser => user;

  @override
  Stream<User?> authStateChanges() => controller.stream;

  @override
  Future<void> signOut() async {
    user = null;
    controller.add(null);
  }

  void dispose() => controller.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NotificationsRepo extends AdminBackend {
  final Map<String, Map<String, dynamic>> docs;
  final _controllers = <String, StreamController<AdminDoc?>>{};

  _NotificationsRepo(this.docs);

  @override
  String get actor => 'admin@church.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(const []);

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    final c = _controllers.putIfAbsent(path, () => StreamController<AdminDoc?>.broadcast());
    scheduleMicrotask(() {
      if (!c.isClosed) {
        final d = docs[path];
        c.add(d == null ? null : AdminDoc(path.split('/').last, Map<String, dynamic>.from(d)));
      }
    });
    return c.stream;
  }

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async => id ?? 'id';

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    docs[path] = {...?docs[path], ...data};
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
    for (final c in _controllers.values) {
      c.close();
    }
  }
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  setUp(registerAdminStrings);

  group('Item 1: DocEditor skips _deleteMedia on StaleDocumentException', () {
    testWidgets('preserves uploaded media on StaleDocumentException while still deleting on other errors', (tester) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final def = collectionById('saints')!;
      final enc = EncodedImage(_tinyPng, 'image/webp', 800, 600);
      final mediaStale = _FakeMedia();

      await tester.pumpWidget(_app(DocEditor(
        title: 'تعديل قديس',
        fields: def.fields,
        def: def,
        docId: 's1',
        data: const {'nameAr': 'القديس', 'visible': true},
        popOnSave: false,
        media: mediaStale,
        pickImage: () async => _tinyPng,
        prepareImage: (_) async => enc,
        onSave: (_) async {},
        onSaveFresh: (_, _) async => throw const StaleDocumentException('saints/s1'),
      )));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('imageUploadBtn')));
      await tester.pumpAndSettle();
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(mediaStale.docs.containsKey('m0'), isTrue);
      expect(mediaStale.deleted, isEmpty);
      expect(mediaStale.released, isEmpty);

      // Non-stale failure still rolls back the uploaded media doc.
      final mediaOther = _FakeMedia();
      await tester.pumpWidget(_app(DocEditor(
        key: const ValueKey('other-err'),
        title: 'تعديل قديس',
        fields: def.fields,
        def: def,
        docId: 's1',
        data: const {'nameAr': 'القديس', 'visible': true},
        popOnSave: false,
        media: mediaOther,
        pickImage: () async => _tinyPng,
        prepareImage: (_) async => enc,
        onSave: (_) async {},
        onSaveFresh: (_, _) async => throw StateError('permission-denied'),
      )));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('imageUploadBtn')));
      await tester.pumpAndSettle();
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(mediaOther.released, [('m0', 'saints/s1')]);
    });
  });

  group('Item 2: _getServerDoc 15s timeout & post-commit timeout treated as saved', () {
    test('saveFresh times out _getServerDoc after 15s and resolves as saved', () {
      fakeAsync((async) {
        final db = _FakeFirestore()..hangReadOnlyTx = true;
        final t0 = DateTime.utc(2026, 11, 1, 8, 0);
        db.store['saints/s1'] = {
          'nameAr': 'قديم',
          'visible': true,
          'updatedAt': Timestamp.fromDate(t0),
        };
        final repo = AdminRepository(db, _FakeAuth(user: _FakeUser()));

        DateTime? result = t0;
        var done = false;
        Object? error;
        repo
            .saveFresh('saints', 's1', {'nameAr': 'جديد'}, expectedUpdatedAt: t0)
            .then((v) {
              result = v;
              done = true;
            }, onError: (Object e) {
              error = e;
              done = true;
            });

        async.elapse(const Duration(seconds: 14));
        expect(done, isFalse);

        async.elapse(const Duration(seconds: 2));
        expect(done, isTrue);
        expect(error, isNull);
        expect(result, isNull);
        expect(db.store['saints/s1']!['nameAr'], 'جديد');
      });
    });

    testWidgets('DocEditor clears _saving and shows saved snackbar when post-commit read times out', (tester) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final db = _FakeFirestore()..hangReadOnlyTx = true;
      addTearDown(db.dispose);
      final t0 = DateTime.utc(2026, 11, 1, 8, 0);
      db.store['saints/s1'] = {
        'nameAr': 'القديس',
        'visible': true,
        'updatedAt': Timestamp.fromDate(t0),
      };
      final repo = AdminRepository(db, _FakeAuth(user: _FakeUser()));
      final def = collectionById('saints')!;

      await tester.pumpWidget(_app(DocEditor(
        title: 'تعديل قديس',
        fields: def.fields,
        def: def,
        docId: 's1',
        data: {'nameAr': 'القديس', 'visible': true, 'updatedAt': t0},
        popOnSave: false,
        onSave: (_) async {},
        onSaveFresh: (data, expected) => repo.saveFresh('saints', 's1', data, expectedUpdatedAt: expected),
      )));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'القديس المحدّث');
      await tester.pump();
      await triggerDocEditorSave(tester);
      await tester.pump();

      expect(find.text('جارٍ الحفظ…'), findsWidgets);

      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();

      expect(find.text('جارٍ الحفظ…'), findsNothing);
      expect(find.text(adminStrings['saved']![0]), findsOneWidget);
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
      expect(db.store['saints/s1']!['nameAr'], 'القديس المحدّث');
    });

    testWidgets('multi-chunk DocEditor save succeeds when chunk 0 post-commit read times out', (tester) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final db = _FakeFirestore()..hangReadOnlyTx = true;
      addTearDown(db.dispose);
      final t0 = DateTime.utc(2026, 11, 1, 8, 0);
      db.store['pages/p1'] = {
        'titleAr': 'صفحة قديمة',
        'slug': 'p1',
        'blocks': ['paragraph\u001fفقرة أولى'],
        'visible': true,
        'updatedAt': Timestamp.fromDate(t0),
      };
      final repo = AdminRepository(db, _FakeAuth(user: _FakeUser()));
      final def = collectionById('pages')!;

      await tester.pumpWidget(_app(DocEditor(
        title: 'تعديل صفحة',
        fields: def.fields,
        def: def,
        docId: 'p1',
        data: {
          'titleAr': 'صفحة قديمة',
          'slug': 'p1',
          'blocks': ['paragraph\u001fفقرة أولى'],
          'visible': true,
          'updatedAt': t0,
        },
        popOnSave: false,
        onSave: (data) => repo.save('pages', 'p1', data),
        onSaveWithId: (data) => repo.save('pages', 'p1', data),
        onSaveFresh: (data, expected) => repo.saveFresh('pages', 'p1', data, expectedUpdatedAt: expected),
      )));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'صفحة محدثة');
      await tester.enterText(find.widgetWithText(TextField, 'فقرة أولى'), 'فقرة محدثة');
      await tester.pump();

      await triggerDocEditorSave(tester);
      await tester.pump();
      expect(find.text('جارٍ الحفظ…'), findsWidgets);

      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();

      expect(find.text('جارٍ الحفظ…'), findsNothing);
      expect(find.byKey(const Key('editor-save-error')), findsNothing);
      expect(find.text(adminStrings['saved']![0]), findsOneWidget);
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
      expect(db.store['pages/p1']!['titleAr'], 'صفحة محدثة');
      expect((db.store['pages/p1']!['blocks'] as List).first, startsWith('paragraph\u001fفقرة محدثة'));
    });
  });

  group('Item 3: adminAccess awaits getIdToken first & retries 2x before failing', () {
    test('awaits getIdToken before server get and succeeds after 2 transient failures', () {
      fakeAsync((async) {
        final db = _FakeFirestore();
        final user = _FakeUser(trace: db.trace);
        final auth = _FakeAuth(user: user);
        final repo = AdminRepository(db, auth);
        var attempts = 0;
        db.onDocGet = (path, options) async {
          attempts++;
          if (attempts < 3) {
            throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
          }
          return _FakeDocSnapshot('u-admin', {'role': 'owner', 'active': true});
        };

        AdminAccess? access;
        Object? err;
        repo.adminAccess('u-admin').then((v) {
          access = v;
        }).catchError((Object e) {
          err = e;
        });

        async.flushMicrotasks();
        expect(db.trace.take(2).toList(), ['getIdToken', 'get:server:admins/u-admin']);
        expect(access, isNull);

        async.elapse(const Duration(milliseconds: 400));
        expect(attempts, 2);
        expect(access, isNull);

        async.elapse(const Duration(milliseconds: 800));
        expect(attempts, 3);
        expect(err, isNull);
        expect(access?.isAllowed, isTrue);
        expect(access?.role, 'owner');
      });
    });

    test('stops after 2 retries (3 attempts total) and propagates error', () {
      fakeAsync((async) {
        final db = _FakeFirestore();
        final auth = _FakeAuth(user: _FakeUser(trace: db.trace));
        final repo = AdminRepository(db, auth);
        var attempts = 0;
        db.onDocGet = (_, _) async {
          attempts++;
          throw FirebaseException(plugin: 'cloud_firestore', code: 'unavailable');
        };

        Object? err;
        repo.adminAccess('u-admin').then((_) {}).catchError((Object e) {
          err = e;
        });

        async.elapse(const Duration(seconds: 2));
        expect(attempts, 3);
        expect(err, isA<FirebaseException>());
      });
    });
  });

  group('Item 4: AdminPage StreamBuilder initialData & transient null guard', () {
    testWidgets('uses initialData currentUser and ignores transient null while currentUser is non-null', (tester) async {
      final db = _FakeFirestore();
      db.store['admins/u-admin'] = {'role': 'owner', 'active': true};
      final auth = _FakeAuth(user: _FakeUser());
      addTearDown(db.dispose);
      addTearDown(auth.dispose);
      final repo = AdminRepository(db, auth);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            adminRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const AdminPage(),
          ),
        ),
      );

      // Even before authStateChanges() emits, no login form flashes and AdminCheckGate
      // waits fail-closed until session metadata hydration completes (PR-23.5).
      expect(find.byType(AdminLoginForm), findsNothing);
      expect(find.byType(AdminCheckGate), findsNothing);

      await tester.pumpAndSettle();
      expect(find.byType(AdminCheckGate), findsOneWidget);
      expect(find.byType(AdminDashboard), findsOneWidget);
      expect(find.byType(AdminLoginForm), findsNothing);

      // Transient null emission while currentUser is still non-null must NOT flash AdminLoginForm.
      auth.controller.add(null);
      await tester.pumpAndSettle();
      expect(find.byType(AdminLoginForm), findsNothing);
      expect(find.byType(AdminDashboard), findsOneWidget);

      // Real sign-out clears currentUser and emits null -> shows AdminLoginForm.
      await auth.signOut();
      await tester.pumpAndSettle();
      expect(find.byType(AdminLoginForm), findsOneWidget);
    });
  });

  group('Item 5: DocEditor clears dirty banner when values are reverted', () {
    testWidgets('reverting edited text or switch hides UnsavedBar', (tester) async {
      tester.view.physicalSize = const Size(1200, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final def = collectionById('saints')!;
      await tester.pumpWidget(_app(DocEditor(
        title: 'تعديل قديس',
        fields: def.fields,
        def: def,
        docId: 's1',
        data: const {'nameAr': 'أبونا', 'visible': true},
        onSave: (_) async {},
      )));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);

      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'أبونا المعدل');
      await tester.pump();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);

      // Revert text -> banner disappears.
      await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'أبونا');
      await tester.pump();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);

      // Toggle switch off then back on -> banner appears then disappears.
      await tester.tap(find.byKey(const ValueKey('field-visible')));
      await tester.pump();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('field-visible')));
      await tester.pump();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
    });
  });

  group('Item 6: NotificationsAdminSection avoids false dirty on expand / same dropdown', () {
    testWidgets('expanding reminder template section and re-selecting same dropdown value stay clean', (tester) async {
      tester.view.physicalSize = const Size(1000, 4000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final repo = _NotificationsRepo({
        'settings/features': {
          'push': true,
          'pushTypes': ['announcements', 'reminders'],
          'reminderLeads': [0, 15, 60],
          'reminderDefaultLead': 60,
          'reminderSources': 'lit,mtg,day',
          'notifyTypes': <String>[],
        },
        'settings/notifications': {'schedule': <String>[]},
      });
      addTearDown(repo.dispose);

      await tester.pumpWidget(_app(NotificationsAdminSection(repo: repo), locale: const Locale('en')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);

      // Expand customize-reminders section -> mounts template TextFields without marking dirty.
      await tester.tap(find.byKey(const ValueKey('customize-reminders')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);

      // Focus a TextField inside the expanded section without modifying text.
      final tplField = find
          .descendant(
            of: find.byKey(const ValueKey('customize-reminders')),
            matching: find.byType(TextField),
          )
          .first;
      await tester.tap(tplField);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);

      // Open default lead dropdown and re-select the already-saved value (60).
      await tester.tap(find.byKey(const ValueKey('default-lead-0,15,60')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 hour before').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);

      // Selecting a different value (15) marks dirty; reverting back to 60 clears it.
      await tester.tap(find.byKey(const ValueKey('default-lead-0,15,60')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15 minutes before').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('default-lead-0,15,60')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 hour before').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
    });
  });

  group('Item 7: AdminStateSwitch forces LTR only on Switch', () {
    testWidgets('Switch is LTR (knob right = ON) while written badge stays RTL in Arabic', (tester) async {
      await tester.pumpWidget(_app(
        AdminStateSwitch(
          value: true,
          onLabel: 'مفعّل',
          offLabel: 'مقفول',
          title: const Text('تفعيل'),
          onChanged: (_) {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(find.text('مفعّل'), findsOneWidget);
      expect(find.text('مقفول'), findsNothing);

      final switchCtx = tester.element(find.byType(Switch));
      final badgeCtx = tester.element(find.byKey(const ValueKey('state-badge')));
      expect(Directionality.of(switchCtx), TextDirection.ltr);
      expect(Directionality.of(badgeCtx), TextDirection.rtl);
    });
  });

  group('PR-24.4 freshness checks outside DocEditor', () {
    testWidgets('AdvancedOwnerScreen calls saveDocFresh with expectedUpdatedAt and shows staleDocError', (tester) async {
      final t0 = DateTime.utc(2026, 12, 26, 8);
      final repo = _FreshSettingsRepo({
        'settings/features': {'errorReporting': true, 'pushVapidKey': '', 'updatedAt': t0},
      });
      await tester.pumpWidget(_app(AdvancedOwnerScreen(repo: repo), locale: const Locale('en')));
      await tester.pumpAndSettle();

      await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('features-errorReporting')),
        matching: find.byType(Switch),
      ));
      await tester.pumpAndSettle();
      expect(repo.freshCalls.single.path, 'settings/features');
      expect(repo.freshCalls.single.expectedUpdatedAt, t0);
      expect(repo.freshCalls.single.allowCreate, isFalse);

      repo.nextError = const StaleDocumentException('settings/features');
      await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('features-errorReporting')),
        matching: find.byType(Switch),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('Someone else changed this item'), findsOneWidget);
    });

    testWidgets('AdvancedOwnerScreen offers reload/discard recovery after stale VAPID save', (tester) async {
      AdminEnvGuard.debugOverride = true;
      addTearDown(() => AdminEnvGuard.debugOverride = null);
      tester.view.physicalSize = const Size(900, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final t0 = DateTime.utc(2026, 12, 26, 8);
      final t1 = DateTime.utc(2026, 12, 26, 9);
      const validKeyA = 'BEl62iUYgUivxIkv69yViEuiBIa-Ib9-SkvMeAtA3LFgDzkrxZJjSgSnfckjBJuBkr3qBUYIHBQFLXYp5Nksh8U';
      const validKeyB = 'BFh62iUYgUivxIkv69yViEuiBIa-Ib9-SkvMeAtA3LFgDzkrxZJjSgSnfckjBJuBkr3qBUYIHBQFLXYp5Nksh8U';
      final ctrl = StreamController<AdminDoc?>.broadcast();
      addTearDown(ctrl.close);
      final repo = _FreshSettingsRepo(
        {'settings/features': {'errorReporting': true, 'pushVapidKey': validKeyA, 'updatedAt': t0}},
        streamOverride: ctrl.stream,
      );
      await tester.pumpWidget(_app(AdvancedOwnerScreen(repo: repo), locale: const Locale('en')));
      ctrl.add(AdminDoc('features', {'errorReporting': true, 'pushVapidKey': validKeyA, 'updatedAt': t0}));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('vapid')), validKeyB);
      await tester.pump();
      // Another admin updates settings/features while the draft is dirty.
      ctrl.add(AdminDoc('features', {'errorReporting': true, 'pushVapidKey': validKeyA, 'updatedAt': t1}));
      await tester.pump();
      repo.nextError = const StaleDocumentException('settings/features');
      await tester.ensureVisible(find.byKey(const ValueKey('adv-save-vapid')));
      await tester.tap(find.byKey(const ValueKey('adv-save-vapid')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('adv-reload-vapid')), findsOneWidget);

      // Cancel keeps draft and old baseline.
      await tester.ensureVisible(find.byKey(const ValueKey('adv-reload-vapid')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('adv-reload-vapid')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-keep')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(const ValueKey('vapid'))).controller?.text, validKeyB);

      // Discard adopts newer stream snapshot (t1) and clears stale recovery button.
      await tester.ensureVisible(find.byKey(const ValueKey('adv-reload-vapid')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('adv-reload-vapid')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('discard-confirm')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('adv-reload-vapid')), findsNothing);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('vapid'))).controller?.text, validKeyA);

      // Subsequent save uses adopted t1 timestamp.
      repo.nextError = null;
      repo.freshCalls.clear();
      await tester.enterText(find.byKey(const ValueKey('vapid')), validKeyB);
      await tester.ensureVisible(find.byKey(const ValueKey('adv-save-vapid')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('adv-save-vapid')));
      await tester.pumpAndSettle();
      expect(repo.freshCalls.single.expectedUpdatedAt, t1);
    });

    testWidgets('AssistantSwitches calls saveDocFresh with allowCreate when missing and merges sibling sections', (tester) async {
      final t0 = DateTime.utc(2026, 12, 26, 8);
      final repo = _FreshSettingsRepo({
        'settings/church': {'assistantEnabled': false, 'updatedAt': t0},
      });
      await tester.pumpWidget(_app(Scaffold(body: AssistantSwitches(repo: repo))));
      await tester.pumpAndSettle();

      await tester.tap(find.descendant(
        of: find.byKey(const Key('assistantSectionSwitch')),
        matching: find.byType(Switch),
      ));
      await tester.pumpAndSettle();
      expect(repo.freshCalls.single.path, 'settings/features');
      expect(repo.freshCalls.single.allowCreate, isTrue);
      expect(repo.freshCalls.single.expectedUpdatedAt, isNull);

      final t1 = DateTime.utc(2026, 12, 26, 9);
      repo.freshCalls.clear();
      repo.docs['settings/features'] = {
        'sections': {'events': false, 'assistant': true},
        'updatedAt': t1,
      };
      await tester.pumpWidget(_app(Scaffold(
        body: AssistantSwitches(key: const ValueKey('existing-features'), repo: repo),
      )));
      await tester.pumpAndSettle();

      await tester.tap(find.descendant(
        of: find.byKey(const Key('assistantSectionSwitch')),
        matching: find.byType(Switch),
      ));
      await tester.pumpAndSettle();
      expect(repo.freshCalls.single.path, 'settings/features');
      expect(repo.freshCalls.single.allowCreate, isFalse);
      expect(repo.freshCalls.single.expectedUpdatedAt, t1);
      expect(repo.freshCalls.single.data['sections'], {'events': false, 'assistant': false});
      expect(repo.freshCalls.single.data.containsKey('sections.assistant'), isFalse);

      await tester.tap(find.descendant(
        of: find.byKey(const Key('assistantEnabledSwitch')),
        matching: find.byType(Switch),
      ));
      await tester.pumpAndSettle();
      expect(repo.freshCalls.last.path, 'settings/church');
      expect(repo.freshCalls.last.expectedUpdatedAt, t0);
    });
  });
}

class _FreshSettingsRepo extends AdminBackend {
  final Map<String, Map<String, dynamic>> docs;
  final List<({String path, Map<String, dynamic> data, DateTime? expectedUpdatedAt, bool allowCreate})> freshCalls = [];
  final Stream<AdminDoc?>? streamOverride;
  Object? nextError;

  _FreshSettingsRepo(this.docs, {this.streamOverride});

  @override
  String get actor => 'admin@church.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) => Stream.value(const []);

  @override
  Stream<AdminDoc?> watchDoc(String path) =>
      streamOverride ?? Stream.value(docs.containsKey(path) ? AdminDoc(path.split('/').last, docs[path]!) : null);

  @override
  Future<DateTime?> saveDocFresh(
    String path,
    Map<String, dynamic> data, {
    required DateTime? expectedUpdatedAt,
    bool allowCreate = false,
  }) async {
    freshCalls.add((
      path: path,
      data: Map<String, dynamic>.from(data),
      expectedUpdatedAt: expectedUpdatedAt,
      allowCreate: allowCreate,
    ));
    if (nextError != null) throw nextError!;
    final nextAt = DateTime.utc(2026, 12, 26, 12);
    docs[path] = {...?docs[path], ...data, 'updatedAt': nextAt};
    return nextAt;
  }

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async => id ?? 'new';
  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {}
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
}
