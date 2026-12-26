import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_access.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admin_test_helpers.dart';

// ignore_for_file: subtype_of_sealed_class

class _RetryIdTokenResult implements IdTokenResult {
  final DateTime now = DateTime.now().toUtc();
  @override
  DateTime? get authTime => now;
  @override
  DateTime? get issuedAtTime => now;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RetryFakeUser implements User {
  final List<bool> tokenRefreshCalls = [];

  @override
  String get uid => 'u-admin';

  @override
  String? get email => 'admin@church.org';

  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) async => _RetryIdTokenResult();

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    tokenRefreshCalls.add(forceRefresh);
    return forceRefresh ? 'tok-fresh' : 'tok-cached';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RetryFakeAuth implements FirebaseAuth {
  User? user;
  final List<String> events;
  final StreamController<User?> controller = StreamController<User?>.broadcast();
  void Function()? onBeforeSignOut;

  _RetryFakeAuth({this.user, required this.events});

  @override
  User? get currentUser => user;

  @override
  Stream<User?> authStateChanges() => controller.stream;

  @override
  Future<void> signOut() async {
    onBeforeSignOut?.call();
    events.add('auth.signOut');
    user = null;
    controller.add(null);
  }

  Future<void> dispose() => controller.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RetryFakeSnapshotMetadata implements SnapshotMetadata {
  @override
  bool get isFromCache => false;

  @override
  bool get hasPendingWrites => false;
}

class _RetryFakeDocSnapshot implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;

  _RetryFakeDocSnapshot(this.id, this._data);

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() => _data == null ? null : Map<String, dynamic>.from(_data);

  @override
  SnapshotMetadata get metadata => _RetryFakeSnapshotMetadata();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RetryFakeQuerySnapshot implements QuerySnapshot<Map<String, dynamic>> {
  @override
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get docs => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RetryFakeFirestore implements FirebaseFirestore {
  final List<String> events = [];
  Future<DocumentSnapshot<Map<String, dynamic>>> Function(String path)? onGet;
  Stream<DocumentSnapshot<Map<String, dynamic>>> Function(String path)? onDocSnapshots;
  int activeCollectionListeners = 0;
  int activeDocListeners = 0;

  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) =>
      _RetryFakeDocRef(this, documentPath);

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) =>
      _RetryFakeCollectionRef(this, collectionPath);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RetryFakeDocRef implements DocumentReference<Map<String, dynamic>> {
  final _RetryFakeFirestore db;
  @override
  final String path;
  @override
  final String id;

  _RetryFakeDocRef(this.db, this.path) : id = path.split('/').last;

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    if (db.onGet != null) return db.onGet!(path);
    return _RetryFakeDocSnapshot(id, const {'role': 'owner', 'active': true});
  }

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    final base = db.onDocSnapshots?.call(path) ??
        Stream.value(_RetryFakeDocSnapshot(id, const {'role': 'owner', 'active': true}));
    late final StreamController<DocumentSnapshot<Map<String, dynamic>>> ctrl;
    StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? sub;
    ctrl = StreamController<DocumentSnapshot<Map<String, dynamic>>>(
      onListen: () {
        db.activeDocListeners++;
        sub = base.listen(ctrl.add, onError: ctrl.addError, onDone: ctrl.close);
      },
      onCancel: () async {
        db.activeDocListeners--;
        db.events.add('cancel:$path');
        await sub?.cancel();
      },
    );
    return ctrl.stream;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RetryFakeCollectionRef implements CollectionReference<Map<String, dynamic>> {
  final _RetryFakeFirestore db;
  @override
  final String path;

  _RetryFakeCollectionRef(this.db, this.path);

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
  Query<Map<String, dynamic>> orderBy(Object field, {bool descending = false}) => this;

  @override
  Query<Map<String, dynamic>> limit(int limit) => this;

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    late final StreamController<QuerySnapshot<Map<String, dynamic>>> ctrl;
    ctrl = StreamController<QuerySnapshot<Map<String, dynamic>>>(
      onListen: () {
        db.activeCollectionListeners++;
        ctrl.add(_RetryFakeQuerySnapshot());
      },
      onCancel: () {
        db.activeCollectionListeners--;
        db.events.add('cancel:$path');
      },
    );
    return ctrl.stream;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pumpAdminPage(WidgetTester tester, AdminRepository repo) async {
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [adminRepositoryProvider.overrideWithValue(repo)],
      child: adminTestApp(const AdminPage(), locale: const Locale('en')),
    ),
  );
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('isAdminAuthError and token refresh', () {
    test('classifies permission-denied and unauthenticated as auth errors only', () {
      final results = {
        'denied': isAdminAuthError(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied')),
        'unauth': isAdminAuthError(FirebaseException(plugin: 'cloud_firestore', code: 'unauthenticated')),
        'unavailable': isAdminAuthError(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable')),
        'other': isAdminAuthError(StateError('blip')),
      };
      expect(results, {'denied': true, 'unauth': true, 'unavailable': false, 'other': false});
    });

    test('adminAccess force-refreshes ID token after permission-denied retry', () {
      fakeAsync((async) {
        final db = _RetryFakeFirestore();
        final user = _RetryFakeUser();
        final auth = _RetryFakeAuth(user: user, events: db.events);
        final repo = AdminRepository(db, auth);
        var gets = 0;
        db.onGet = (_) async {
          gets++;
          if (gets == 1) {
            throw FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied');
          }
          return _RetryFakeDocSnapshot('u-admin', const {'role': 'owner', 'active': true});
        };

        AdminAccess? access;
        repo.adminAccess('u-admin').then((v) => access = v);
        async.elapse(const Duration(milliseconds: 500));

        expect(user.tokenRefreshCalls, [false, true]);
        expect(access?.isAllowed, isTrue);
      });
    });

    test('adminAccess(forceRefreshToken: true) refreshes token on first attempt', () {
      fakeAsync((async) {
        final db = _RetryFakeFirestore();
        final user = _RetryFakeUser();
        final auth = _RetryFakeAuth(user: user, events: db.events);
        final repo = AdminRepository(db, auth);

        AdminAccess? access;
        repo.adminAccess('u-admin', forceRefreshToken: true).then((v) => access = v);
        async.flushMicrotasks();

        expect(user.tokenRefreshCalls, [true]);
        expect(access?.role, AdminRoles.owner);
      });
    });

    test('accessChanges force-refreshes ID token on permission-denied retry and forceRefreshToken', () {
      fakeAsync((async) {
        final db = _RetryFakeFirestore();
        final user = _RetryFakeUser();
        final auth = _RetryFakeAuth(user: user, events: db.events);
        final repo = AdminRepository(db, auth);
        var opens = 0;
        db.onDocSnapshots = (_) {
          opens++;
          if (opens == 1) {
            return Stream<DocumentSnapshot<Map<String, dynamic>>>.error(
              FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
            );
          }
          return Stream.value(_RetryFakeDocSnapshot('u-admin', const {'role': 'owner', 'active': true}));
        };

        final emitted = <AdminAccess>[];
        final sub1 = repo.accessChanges('u-admin').listen(emitted.add);
        async.elapse(const Duration(milliseconds: 500));
        expect(user.tokenRefreshCalls, [false, true]);
        expect(emitted.single.isAllowed, isTrue);
        sub1.cancel();

        user.tokenRefreshCalls.clear();
        emitted.clear();
        final sub2 = repo.accessChanges('u-admin', forceRefreshToken: true).listen(emitted.add);
        async.flushMicrotasks();
        expect(user.tokenRefreshCalls, [true]);
        expect(emitted.single.role, AdminRoles.owner);
        sub2.cancel();
      });
    });
  });

  group('AdminCheckGate Retry and stale-access recovery', () {
    testWidgets('Retry creates a fresh single-subscription accessChanges stream and recovers', (tester) async {
      final repo = TestAdminBackend();
      var streamOpens = 0;
      var retryStreamOpens = 0;
      final secondCtrl = StreamController<AdminAccess>();
      addTearDown(secondCtrl.close);

      Stream<AdminAccess> openInitialStream() {
        streamOpens++;
        return Stream<AdminAccess>.error(
          FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
        );
      }

      Stream<AdminAccess> openRetryStream() {
        retryStreamOpens++;
        return secondCtrl.stream;
      }

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            AdminCheckGate(
              repo: repo,
              uid: 'u-retry',
              email: 'admin@church.org',
              watchAccess: openInitialStream,
              retryWatchAccess: openRetryStream,
              rememberMe: true,
              onSignOut: () {},
            ),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Could not verify permissions'), findsOneWidget);
      expect(find.byType(AdminDashboard), findsNothing);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      secondCtrl.add(const AdminAccess(role: 'owner', status: AdminAccountStatus.active));
      await tester.pumpAndSettle();

      expect(streamOpens, 1);
      expect(retryStreamOpens, 1);
      expect(find.byType(AdminDashboard), findsOneWidget);
    });

    testWidgets('permission-denied after live active drops stale access and Retry recovers', (tester) async {
      final repo = TestAdminBackend();
      final ctrl1 = StreamController<AdminAccess>.broadcast();
      final ctrl2 = StreamController<AdminAccess>.broadcast();
      addTearDown(ctrl1.close);
      addTearDown(ctrl2.close);
      var opens = 0;

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            AdminCheckGate(
              repo: repo,
              uid: 'u-drop',
              email: 'admin@church.org',
              watchAccess: () => (++opens == 1 ? ctrl1 : ctrl2).stream,
              rememberMe: true,
              onSignOut: () {},
            ),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pump();

      ctrl1.add(const AdminAccess(role: 'editor', status: AdminAccountStatus.active));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsOneWidget);

      // Transient non-auth error retains active dashboard.
      ctrl1.addError(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsOneWidget);

      // Auth/permission error drops stale active access and shows error screen.
      ctrl1.addError(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsNothing);
      expect(find.textContaining('Could not verify permissions'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      ctrl2.add(const AdminAccess(role: 'editor', status: AdminAccountStatus.active));
      await tester.pumpAndSettle();
      expect(opens, 2);
      expect(find.byType(AdminDashboard), findsOneWidget);
    });
  });

  group('AdminPage end-to-end Retry and sign-out listener teardown', () {
    testWidgets('AdminPage Retry refreshes token and re-subscribes to admins/{uid} cleanly with 0 .get() calls',
        (tester) async {
      final db = _RetryFakeFirestore();
      final user = _RetryFakeUser();
      final auth = _RetryFakeAuth(user: user, events: db.events);
      addTearDown(auth.dispose);

      var getCalls = 0;
      db.onGet = (_) async {
        getCalls++;
        return _RetryFakeDocSnapshot('u-admin', const {'role': 'owner', 'active': true});
      };

      var adminSnapOpens = 0;
      db.onDocSnapshots = (path) {
        if (path != 'admins/u-admin') {
          return Stream.value(_RetryFakeDocSnapshot(path.split('/').last, const <String, dynamic>{}));
        }
        adminSnapOpens++;
        if (adminSnapOpens <= 3) {
          return Stream<DocumentSnapshot<Map<String, dynamic>>>.error(
            FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
          );
        }
        return Stream.value(_RetryFakeDocSnapshot('u-admin', const {'role': 'owner', 'active': true}));
      };

      await _pumpAdminPage(tester, AdminRepository(db, auth));
      // Let fail-closed session metadata hydration mount AdminCheckGate before backoff timers.
      await tester.pump();
      // Exhaust accessChanges internal 2x retry backoff (400ms + 800ms).
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();

      expect(getCalls, 0);
      expect(adminSnapOpens, 3);
      expect(find.textContaining('Could not verify permissions'), findsOneWidget);
      expect(user.tokenRefreshCalls, [false, true, true]);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();

      expect(getCalls, 0);
      expect(adminSnapOpens, 4);
      expect(user.tokenRefreshCalls, [false, true, true, true]);
      expect(find.byType(AdminDashboard), findsOneWidget);
    });

    testWidgets('AdminPage sign-out unmounts dashboard listeners before calling auth.signOut', (tester) async {
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final db = _RetryFakeFirestore();
      final user = _RetryFakeUser();
      final auth = _RetryFakeAuth(user: user, events: db.events);
      addTearDown(auth.dispose);

      var docListenersAtSignOut = -1;
      var colListenersAtSignOut = -1;
      auth.onBeforeSignOut = () {
        docListenersAtSignOut = db.activeDocListeners;
        colListenersAtSignOut = db.activeCollectionListeners;
      };

      await _pumpAdminPage(tester, AdminRepository(db, auth));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsOneWidget);
      expect(db.activeDocListeners + db.activeCollectionListeners, greaterThan(0));

      await tester.tap(find.byKey(const ValueKey('nav-signOut')));
      await tester.pumpAndSettle();

      expect(docListenersAtSignOut, 0);
      expect(colListenersAtSignOut, 0);
      expect(find.byType(AdminLoginForm), findsOneWidget);
    });
  });
}
