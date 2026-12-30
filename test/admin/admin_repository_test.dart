// ignore_for_file: subtype_of_sealed_class

import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/ui/admin/admin_access.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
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
  bool hangSignIn = false;
  bool hangSignOut = false;
  bool hangReset = false;
  final List<String> signInCalls = [];
  int signOutCalls = 0;
  Future<UserCredential> Function(String email, String password)? onSignIn;

  @override
  User? get currentUser => user;

  @override
  Stream<User?> authStateChanges() => authController.stream;

  @override
  Future<UserCredential> signInWithEmailAndPassword({required String email, required String password}) {
    lastSignInEmail = email;
    lastSignInPassword = password;
    signInCalls.add(email);
    final custom = onSignIn;
    if (custom != null) return custom(email, password);
    if (hangSignIn) return Completer<UserCredential>().future;
    return Future.value(_FakeUserCredential());
  }

  @override
  Future<void> signOut() {
    signOutCalls++;
    if (hangSignOut) return Completer<void>().future;
    user = null;
    return Future.value();
  }

  @override
  Future<void> sendPasswordResetEmail({required String email, ActionCodeSettings? actionCodeSettings}) async {
    lastResetEmail = email;
    if (hangReset) return Completer<void>().future;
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
  final List<Map<String, dynamic>> updateData = [];
  final List<String> sets = [];
  final List<String> deletes = [];
  bool committed = false;
}

class _FakeWriteBatch extends Fake implements WriteBatch {
  final _RecordedBatch record;
  final int batchIndex;
  final int? failBatchIndex;
  _FakeWriteBatch(this.record, {required this.batchIndex, this.failBatchIndex});

  @override
  void update<T>(DocumentReference<T> document, T data) {
    record.updates.add(document.path);
    if (data is Map<String, dynamic>) record.updateData.add(Map<String, dynamic>.from(data));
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
    if (failBatchIndex == batchIndex) throw StateError('commit failed at batch $batchIndex');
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

class _FakeTransaction extends Fake implements Transaction {
  final _FakeFirestore _db;
  final List<void Function()> _pendingWrites = [];
  final void Function(String path)? onAfterRead;

  _FakeTransaction(this._db, {this.onAfterRead});

  @override
  Future<DocumentSnapshot<T>> get<T extends Object?>(DocumentReference<T> documentReference) async {
    final raw = _db.existingDocs[documentReference.path];
    final snap = _FakeDocSnapshot(documentReference.id, raw == null ? null : Map<String, dynamic>.from(raw));
    onAfterRead?.call(documentReference.path);
    return snap as DocumentSnapshot<T>;
  }

  @override
  Transaction set<T>(DocumentReference<T> documentReference, T data, [SetOptions? options]) {
    _pendingWrites.add(() {
      final map = Map<String, dynamic>.from(data as Map);
      final prev = _db.existingDocs[documentReference.path];
      _db.existingDocs[documentReference.path] = prev == null ? map : {...prev, ...map};
    });
    return this;
  }

  @override
  Transaction delete(DocumentReference<Object?> documentReference) {
    _pendingWrites.add(() => _db.existingDocs.remove(documentReference.path));
    return this;
  }

  void apply() {
    for (final w in _pendingWrites) {
      w();
    }
  }
}

class _FakeFirestore extends Fake implements FirebaseFirestore {
  final Map<String, StreamController<DocumentSnapshot<Map<String, dynamic>>>> docStreams = {};
  final Map<String, Map<String, dynamic>> existingDocs = {};
  final List<_RecordedBatch> batches = [];
  int? failBatchIndex;
  void Function(String path)? onTxRead;

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => _FakeDocRef(this, path);

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) => _FakeCollectionRef(this, collectionPath);

  @override
  WriteBatch batch() {
    final rec = _RecordedBatch();
    final idx = batches.length;
    batches.add(rec);
    return _FakeWriteBatch(rec, batchIndex: idx, failBatchIndex: failBatchIndex);
  }

  @override
  Future<T> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    final tx = _FakeTransaction(this, onAfterRead: onTxRead);
    final result = await transactionHandler(tx);
    tx.apply();
    return result;
  }
}

class _RecordingBackend extends Fake implements AdminBackend {
  final List<({Map<(String, String), Map<String, dynamic>> updates, List<(String, String)> deletes})> calls = [];
  int? failCallIndex;

  @override
  Future<void> batchWrite({
    Map<(String, String), Map<String, dynamic>> updates = const {},
    List<(String, String)> deletes = const [],
    bool existingOnly = false,
  }) async {
    final idx = calls.length;
    calls.add((updates: Map.of(updates), deletes: List.of(deletes)));
    if (failCallIndex == idx) throw StateError('chunk $idx failed');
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

  test('auth operations default to 15s timeout and fail cleanly on stalled network', () {
    fakeAsync((async) {
      final auth = _FakeAuth()
        ..hangSignIn = true
        ..hangSignOut = true
        ..hangReset = true;
      final repo = AdminRepository(_FakeFirestore(), auth);
      expect(repo.authTimeout, const Duration(seconds: 15));

      Object? signInErr;
      Object? signOutErr;
      Object? resetEmailErr;
      bool? resetResult;

      repo.signIn('admin@church.org', 'pw').then((_) {}, onError: (Object e) {
        signInErr = e;
      });
      repo.signOut().then((_) {}, onError: (Object e) {
        signOutErr = e;
      });
      repo.sendPasswordResetEmail('admin@church.org').then((_) {}, onError: (Object e) {
        resetEmailErr = e;
      });
      repo.sendPasswordReset('admin@church.org').then((v) => resetResult = v);

      async.elapse(const Duration(seconds: 14));
      expect([signInErr, signOutErr, resetEmailErr, resetResult], [null, null, null, null]);

      async.elapse(const Duration(seconds: 1));
      expect(signInErr, isA<TimeoutException>());
      expect(signOutErr, isA<TimeoutException>());
      expect(resetEmailErr, isA<TimeoutException>());
      expect(resetResult, isFalse);

      // Recovery after timeout must call Firebase cleanly once network recovers,
      // even though the timed-out request never settles.
      auth.hangSignIn = false;
      var recovered = false;
      repo.signIn('admin@church.org', 'pw').then((_) => recovered = true);
      async.flushMicrotasks();
      expect(auth.signInCalls, ['admin@church.org', 'admin@church.org']);
      expect(recovered, isTrue);
      auth.authController.close();
    });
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

  test('AdminRepository.reorder chunks > 500 items with global order indices and PartialBatchException', () async {
    final db = _FakeFirestore();
    final auth = _FakeAuth()..user = _FakeUser(uid: 'owner-1', email: 'owner@church.org');
    final repo = AdminRepository(db, auth);
    final ids = [for (var i = 0; i < 850; i++) 'p$i'];

    await repo.reorder('priests', ids, base: 1000);
    expect(db.batches.map((b) => b.updates.length).toList(), [400, 400, 50]);
    expect(db.batches.first.updateData.first['order'], 1010);
    expect(db.batches.first.updateData.last['order'], 5000);
    expect(db.batches[1].updateData.first['order'], 5010);
    expect(db.batches.last.updateData.last['order'], 9500);
    expect(db.batches.first.updateData.first['updatedBy'], 'owner@church.org');
    expect(db.batches.first.updateData.first.containsKey('updatedAt'), isTrue);

    db.batches.clear();
    db.failBatchIndex = 1;
    await expectLater(
      repo.reorder('priests', ids),
      throwsA(
        isA<PartialBatchException>()
            .having((e) => e.committed, 'committed', 400)
            .having((e) => e.total, 'total', 850),
      ),
    );
  });

  test('batchWriteChunked and AdminRepository.batchWrite report PartialBatchException after chunk 1', () async {
    final backend = _RecordingBackend()..failCallIndex = 1;
    final updates = {for (var i = 0; i < 450; i++) ('alerts', 'u$i'): {'visible': false}};
    await expectLater(
      batchWriteChunked(backend, updates: updates),
      throwsA(
        isA<PartialBatchException>()
            .having((e) => e.committed, 'committed', 400)
            .having((e) => e.total, 'total', 450),
      ),
    );

    final db = _FakeFirestore()..failBatchIndex = 1;
    final repo = AdminRepository(db, _FakeAuth());
    await expectLater(
      repo.batchWrite(updates: updates, existingOnly: true),
      throwsA(
        isA<PartialBatchException>()
            .having((e) => e.committed, 'committed', 400)
            .having((e) => e.total, 'total', 450),
      ),
    );
  });
}

void _testAdminGuards() {
  test('AdminRepository transactional owner guards block concurrent zero-owner lockout and duplicate add', () async {
    final db = _FakeFirestore();
    db.existingDocs['admins/o1'] = {'email': 'a@church.org', 'role': 'owner', 'active': false};
    db.existingDocs['admins/o2'] = {'email': 'b@church.org', 'role': 'owner', 'active': true};
    final auth = _FakeAuth()..user = _FakeUser(uid: 'o2', email: 'b@church.org');
    final repo = AdminRepository(db, auth);

    await expectLater(
      repo.addAdminGuarded('o2', email: 'dup@church.org', role: 'editor'),
      throwsA(isA<AdminUidExistsException>()),
    );
    await expectLater(
      repo.removeAdminGuarded('o2', knownOwnerUids: {'o1', 'o2'}),
      throwsA(isA<LastOwnerException>()),
    );
    await expectLater(
      repo.setAdminStatus('o2', active: false, knownOwnerUids: {'o1', 'o2'}),
      throwsA(isA<LastOwnerException>()),
    );
    await expectLater(
      repo.setAdminRole(const AdminDoc('o2', {'email': 'b@church.org', 'role': 'owner'}), 'editor', knownOwnerUids: {'o1', 'o2'}),
      throwsA(isA<LastOwnerException>()),
    );
    expect(db.existingDocs['admins/o2']?['role'], 'owner');
    expect(db.existingDocs['admins/o2']?['active'], isTrue);

    // Enabling o1 allows removing o2 cleanly.
    db.existingDocs['admins/o1'] = {'email': 'a@church.org', 'role': 'owner', 'active': true};
    await repo.removeAdminGuarded('o2', knownOwnerUids: {'o1', 'o2'});
    expect(db.existingDocs.containsKey('admins/o2'), isFalse);
  });
}

void _testTimedOutSignInCannotReplaceLaterSession() {
  test('timed-out sign-in cannot replace a subsequent account session', () {
    fakeAsync((async) {
      final auth = _FakeAuth();
      final completers = <String, Completer<UserCredential>>{};
      auth.onSignIn = (email, _) {
        final c = Completer<UserCredential>();
        completers[email] = c;
        return c.future.then((cred) {
          auth.user = _FakeUser(uid: email, email: email);
          return cred;
        });
      };
      final repo = AdminRepository(_FakeFirestore(), auth);

      Object? errA;
      repo.signIn('a@church.org', 'pwA').then((_) {}, onError: (Object e) {
        errA = e;
      });
      async.elapse(const Duration(seconds: 15));
      expect(errA, isA<TimeoutException>());
      expect(auth.signInCalls, ['a@church.org']);

      // Recovery attempt B starts immediately without waiting forever on hung A.
      var doneB = false;
      repo.signIn('b@church.org', 'pwB').then((_) => doneB = true);
      async.flushMicrotasks();
      expect(auth.signInCalls, ['a@church.org', 'b@church.org']);
      expect(doneB, isFalse);

      // Account B succeeds first and accepts the session.
      completers['b@church.org']!.complete(_FakeUserCredential());
      async.flushMicrotasks();
      expect(doneB, isTrue);
      expect(auth.currentUser?.email, 'b@church.org');

      // Account A's late stale response arrives later: stale session is rejected and cleaned up,
      // never leaving Account A authenticated.
      completers['a@church.org']!.complete(_FakeUserCredential());
      async.flushMicrotasks();
      expect(auth.signOutCalls, 1);
      expect(auth.currentUser?.email, isNot('a@church.org'));
      expect(auth.currentUser, isNull);
      auth.authController.close();
    });
  });
}

void _testTimedOutSignInCleansUpWithoutRetry() {
  test('timed-out sign-in cleans up stale session even without a retry', () {
    fakeAsync((async) {
      final auth = _FakeAuth();
      final pendingA = Completer<UserCredential>();
      auth.onSignIn = (email, _) => pendingA.future.then((cred) {
            auth.user = _FakeUser(uid: email, email: email);
            return cred;
          });
      final repo = AdminRepository(_FakeFirestore(), auth);

      Object? errA;
      repo.signIn('a@church.org', 'pwA').then((_) {}, onError: (Object e) {
        errA = e;
      });
      async.elapse(const Duration(seconds: 15));
      expect(errA, isA<TimeoutException>());

      pendingA.complete(_FakeUserCredential());
      async.flushMicrotasks();
      expect(auth.signOutCalls, 1);
      expect(auth.currentUser, isNull);
      auth.authController.close();
    });
  });
}

void _testQueuedTimedOutSignInDoesNotStartLater() {
  test('retries after hung sign-in call Firebase cleanly and do not stay blocked', () {
    fakeAsync((async) {
      final auth = _FakeAuth();
      final pendingA = Completer<UserCredential>();
      final pendingB = Completer<UserCredential>();
      auth.onSignIn = (email, _) {
        if (email == 'a@church.org') {
          return pendingA.future.then((cred) {
            auth.user = _FakeUser(uid: email, email: email);
            return cred;
          });
        }
        if (email == 'b@church.org') {
          return pendingB.future.then((cred) {
            auth.user = _FakeUser(uid: email, email: email);
            return cred;
          });
        }
        auth.user = _FakeUser(uid: email, email: email);
        return Future.value(_FakeUserCredential());
      };
      final repo = AdminRepository(_FakeFirestore(), auth);

      Object? errA;
      Object? errB;
      repo.signIn('a@church.org', 'pwA').then((_) {}, onError: (Object e) {
        errA = e;
      });
      async.elapse(const Duration(seconds: 15));
      expect(errA, isA<TimeoutException>());

      // Retry B is called while A is still pending; B calls Firebase too and times out on slow network.
      repo.signIn('b@church.org', 'pwB').then((_) {}, onError: (Object e) {
        errB = e;
      });
      async.flushMicrotasks();
      expect(auth.signInCalls, ['a@church.org', 'b@church.org']);
      async.elapse(const Duration(seconds: 15));
      expect(errB, isA<TimeoutException>());

      // Fresh sign-in C after B timed out succeeds even before pendingA/pendingB settle!
      var doneC = false;
      repo.signIn('c@church.org', 'pwC').then((_) => doneC = true);
      async.flushMicrotasks();
      expect(doneC, isTrue);
      expect(auth.currentUser?.email, 'c@church.org');

      // Stale A/B errors arriving later leave C's session untouched.
      pendingA.completeError(FirebaseAuthException(code: 'network-request-failed'));
      pendingB.completeError(FirebaseAuthException(code: 'network-request-failed'));
      async.flushMicrotasks();
      expect(auth.signOutCalls, 0);
      expect(auth.currentUser?.email, 'c@church.org');
      auth.authController.close();
    });
  });
}

void _testSignInSerialization() {
  _testTimedOutSignInCannotReplaceLaterSession();
  _testTimedOutSignInCleansUpWithoutRetry();
  _testQueuedTimedOutSignInDoesNotStartLater();
}

void main() {
  group('AdminRepository auth & actor', _testAuthActorAndReset);
  group('AdminRepository signIn serialization', _testSignInSerialization);
  group('AdminRepository watchDoc', _testWatchDoc);
  group('batchWrite / batchWriteChunked flush', _testBatchFlush);
  group('AdminRepository owner guards', _testAdminGuards);
}
