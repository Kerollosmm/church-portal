// ignore_for_file: subtype_of_sealed_class

import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeUser extends Fake implements User {
  @override
  final String uid;
  @override
  final String? email;

  _FakeUser({required this.uid, this.email});
}

class _FakeAuth extends Fake implements FirebaseAuth {
  final StreamController<User?> authController = StreamController<User?>.broadcast();
  User? user;
  String? lastSignInEmail;
  String? lastSignInPassword;
  String? lastResetEmail;
  Object? resetError;

  @override
  User? get currentUser => user;

  @override
  Stream<User?> authStateChanges() => authController.stream;

  @override
  Future<UserCredential> signInWithEmailAndPassword({required String email, required String password}) async {
    lastSignInEmail = email;
    lastSignInPassword = password;
    return _FakeUserCredential();
  }

  @override
  Future<void> sendPasswordResetEmail({required String email, ActionCodeSettings? actionCodeSettings}) async {
    lastResetEmail = email;
    final err = resetError;
    if (err != null) throw err;
  }
}

class _FakeUserCredential extends Fake implements UserCredential {}

class _FakeDocSnapshot extends Fake implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  @override
  final bool exists;
  final Map<String, dynamic>? _data;

  _FakeDocSnapshot(this.id, this._data) : exists = _data != null;

  @override
  Map<String, dynamic>? data() => _data;
}

class _RecordedBatch {
  final List<String> updates = [];
  final List<String> sets = [];
  final List<String> deletes = [];
  bool committed = false;
}

class _FakeWriteBatch extends Fake implements WriteBatch {
  final _RecordedBatch record;
  _FakeWriteBatch(this.record);

  @override
  void update<T>(DocumentReference<T> document, T data) {
    record.updates.add(document.path);
  }

  @override
  void set<T>(DocumentReference<T> document, T data, [SetOptions? options]) {
    record.sets.add(document.path);
  }

  @override
  void delete(DocumentReference<Object?> document) {
    record.deletes.add(document.path);
  }

  @override
  Future<void> commit() async {
    record.committed = true;
  }
}

class _FakeDocRef extends Fake implements DocumentReference<Map<String, dynamic>> {
  @override
  final String path;
  final _FakeFirestore _db;

  _FakeDocRef(this._db, this.path);

  @override
  String get id => path.split('/').last;

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      _db.docStreams.putIfAbsent(path, () => StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast()).stream;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async =>
      _FakeDocSnapshot(id, _db.existingDocs[path]);
}

class _FakeCollectionRef extends Fake implements CollectionReference<Map<String, dynamic>> {
  final _FakeFirestore _db;
  final String name;
  _FakeCollectionRef(this._db, this.name);

  @override
  DocumentReference<Map<String, dynamic>> doc([String? path]) => _FakeDocRef(_db, '$name/${path ?? 'auto'}');
}

class _FakeFirestore extends Fake implements FirebaseFirestore {
  final Map<String, StreamController<DocumentSnapshot<Map<String, dynamic>>>> docStreams = {};
  final Map<String, Map<String, dynamic>> existingDocs = {};
  final List<_RecordedBatch> batches = [];

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => _FakeDocRef(this, path);

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) => _FakeCollectionRef(this, collectionPath);

  @override
  WriteBatch batch() {
    final rec = _RecordedBatch();
    batches.add(rec);
    return _FakeWriteBatch(rec);
  }
}

class _RecordingBackend extends Fake implements AdminBackend {
  final List<({Map<(String, String), Map<String, dynamic>> updates, List<(String, String)> deletes})> calls = [];

  @override
  Future<void> batchWrite({
    Map<(String, String), Map<String, dynamic>> updates = const {},
    List<(String, String)> deletes = const [],
    bool existingOnly = false,
  }) async {
    calls.add((updates: Map.of(updates), deletes: List.of(deletes)));
  }
}

void _testAuthActorAndReset() {
  test('signIn trims email, authChanges streams users, actor falls back email -> uid -> empty', () async {
    final auth = _FakeAuth();
    final repo = AdminRepository(_FakeFirestore(), auth);
    addTearDown(auth.authController.close);

    expect(repo.actor, '');
    auth.user = _FakeUser(uid: 'uid-1', email: null);
    expect(repo.actor, 'uid-1');
    auth.user = _FakeUser(uid: 'uid-1', email: 'admin@church.org');
    expect(repo.actor, 'admin@church.org');

    await repo.signIn('  admin@church.org  ', 'pw');
    expect(auth.lastSignInEmail, 'admin@church.org');
    expect(auth.lastSignInPassword, 'pw');

    final seen = <User?>[];
    final sub = repo.authChanges().listen(seen.add);
    auth.authController.add(auth.user);
    await pumpEventQueue();
    await sub.cancel();
    expect(seen.single?.uid, 'uid-1');
  });

  test('sendPasswordReset trims email, masks user-not-found, rejects other auth errors, rethrows non-auth', () async {
    final auth = _FakeAuth();
    final repo = AdminRepository(_FakeFirestore(), auth);

    expect(await repo.sendPasswordReset('  user@church.org  '), isTrue);
    expect(auth.lastResetEmail, 'user@church.org');

    auth.resetError = FirebaseAuthException(code: 'user-not-found');
    expect(await repo.sendPasswordReset('missing@church.org'), isTrue);

    auth.resetError = FirebaseAuthException(code: 'too-many-requests');
    expect(await repo.sendPasswordReset('slow@church.org'), isFalse);

    auth.resetError = StateError('boom');
    await expectLater(repo.sendPasswordReset('boom@church.org'), throwsA(isA<StateError>()));
  });
}

void _testWatchDoc() {
  test('watchDoc normalizes Timestamp fields and emits null for missing docs', () async {
    final db = _FakeFirestore();
    final repo = AdminRepository(db, _FakeAuth());
    final stamp = DateTime.utc(2026, 12, 25, 8, 30);

    final events = <AdminDoc?>[];
    final sub = repo.watchDoc('alerts/a1').listen(events.add);
    final ctrl = db.docStreams['alerts/a1']!;
    ctrl.add(_FakeDocSnapshot('a1', {'titleAr': 'خبر', 'updatedAt': Timestamp.fromDate(stamp)}));
    ctrl.add(_FakeDocSnapshot('a1', null));
    await pumpEventQueue();
    await sub.cancel();
    await ctrl.close();

    expect(events, hasLength(2));
    expect(events[0]?.id, 'a1');
    expect(events[0]?.data['updatedAt'], stamp);
    expect(events[1], isNull);
  });
}

void _testBatchFlush() {
  test('batchWriteChunked handles empty, exact-400, mixed updates+deletes, and deletes-only > 400', () async {
    final backend = _RecordingBackend();
    await batchWriteChunked(backend);
    expect(backend.calls, isEmpty);

    final exact400 = [for (var i = 0; i < 400; i++) ('alerts', 'd$i')];
    await batchWriteChunked(backend, deletes: exact400);
    expect(backend.calls, hasLength(1));
    expect(backend.calls.single.deletes, hasLength(400));

    backend.calls.clear();
    final updates = {for (var i = 0; i < 250; i++) ('alerts', 'u$i'): {'titleAr': 't$i'}};
    final deletes = [for (var i = 0; i < 200; i++) ('alerts', 'x$i')];
    await batchWriteChunked(backend, updates: updates, deletes: deletes);
    expect(backend.calls, hasLength(2));
    expect(backend.calls[0].updates.length + backend.calls[0].deletes.length, 400);
    expect(backend.calls[1].deletes, hasLength(50));

    backend.calls.clear();
    final del405 = [for (var i = 0; i < 405; i++) ('alerts', 'z$i')];
    await batchWriteChunked(backend, deletes: del405);
    expect(backend.calls.map((c) => c.deletes.length).toList(), [400, 5]);
  });

  test('AdminRepository.batchWrite flushes empty early, exact-400, mixed, and deletes-only > 400', () async {
    final db = _FakeFirestore();
    final repo = AdminRepository(db, _FakeAuth());
    List<_RecordedBatch> committed() => db.batches.where((b) => b.committed).toList();

    await repo.batchWrite();
    expect(committed(), isEmpty);

    final exact400 = [for (var i = 0; i < 400; i++) ('alerts', 'd$i')];
    await repo.batchWrite(deletes: exact400);
    expect(committed(), hasLength(1));
    expect(committed().single.deletes, hasLength(400));

    db.batches.clear();
    final mixedUpdates = {for (var i = 0; i < 300; i++) ('alerts', 'u$i'): {'titleAr': 'x'}};
    final mixedDeletes = [for (var i = 0; i < 150; i++) ('alerts', 'r$i')];
    await repo.batchWrite(updates: mixedUpdates, deletes: mixedDeletes, existingOnly: true);
    expect(committed(), hasLength(2));
    expect(committed()[0].updates, hasLength(300));
    expect(committed()[0].deletes, hasLength(100));
    expect(committed()[1].deletes, hasLength(50));

    db.batches.clear();
    final del402 = [for (var i = 0; i < 402; i++) ('alerts', 'z$i')];
    await repo.batchWrite(deletes: del402);
    expect(committed().map((b) => b.deletes.length).toList(), [400, 2]);
  });
}

void main() {
  group('AdminRepository auth & actor', _testAuthActorAndReset);
  group('AdminRepository watchDoc', _testWatchDoc);
  group('batchWrite / batchWriteChunked flush', _testBatchFlush);
}
