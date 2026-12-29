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

class _TokenIdTokenResult implements IdTokenResult {
  final DateTime now = DateTime.now().toUtc();
  @override
  DateTime? get authTime => now;
  @override
  DateTime? get issuedAtTime => now;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TokenFakeUser implements User {
  final List<bool> tokenCalls = [];
  bool failForceRefresh = false;

  @override
  String get uid => 'u-admin';

  @override
  String? get email => 'admin@church.org';

  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) async => _TokenIdTokenResult();

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    tokenCalls.add(forceRefresh);
    if (forceRefresh && failForceRefresh) {
      throw FirebaseAuthException(code: 'network-request-failed', message: 'offline');
    }
    return forceRefresh ? 'tok-fresh' : 'tok-cached';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TokenFakeAuth implements FirebaseAuth {
  User? user;
  final StreamController<User?> controller = StreamController<User?>.broadcast();

  _TokenFakeAuth(this.user);

  @override
  User? get currentUser => user;

  @override
  Stream<User?> authStateChanges() => controller.stream;

  @override
  Future<void> signOut() async {
    user = null;
    controller.add(null);
  }

  Future<void> dispose() => controller.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TokenFakeMeta implements SnapshotMetadata {
  @override
  bool get isFromCache => false;

  @override
  bool get hasPendingWrites => false;
}

class _TokenFakeDocSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;

  _TokenFakeDocSnap(this.id, this._data);

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() => _data == null ? null : Map<String, dynamic>.from(_data);

  @override
  SnapshotMetadata get metadata => _TokenFakeMeta();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TokenFakeQuerySnap implements QuerySnapshot<Map<String, dynamic>> {
  @override
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get docs => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TokenFakeFirestore implements FirebaseFirestore {
  Stream<DocumentSnapshot<Map<String, dynamic>>> Function(String path)? onDocSnapshots;

  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) =>
      _TokenFakeDocRef(this, documentPath);

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) =>
      _TokenFakeCollectionRef();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TokenFakeDocRef implements DocumentReference<Map<String, dynamic>> {
  final _TokenFakeFirestore db;
  @override
  final String path;
  @override
  final String id;

  _TokenFakeDocRef(this.db, this.path) : id = path.split('/').last;

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      db.onDocSnapshots?.call(path) ??
      Stream.value(_TokenFakeDocSnap(id, const {'role': 'owner', 'active': true}));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TokenFakeCollectionRef implements CollectionReference<Map<String, dynamic>> {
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
  }) =>
      Stream.value(_TokenFakeQuerySnap());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('AdminTokenRefresher', () {
    test('refreshes proactively on periodic interval and reschedules after each refresh', () {
      fakeAsync((async) {
        var now = DateTime.utc(2026, 12, 18, 10, 0);
        var refreshes = 0;
        final refresher = AdminTokenRefresher(
          refreshToken: () async => refreshes++,
          now: () => now,
        )..start();

        async.elapse(const Duration(minutes: 44));
        expect(refreshes, 0);

        now = now.add(const Duration(minutes: 45));
        async.elapse(const Duration(minutes: 1));
        expect(refreshes, 1);

        now = now.add(const Duration(minutes: 45));
        async.elapse(const Duration(minutes: 45));
        expect(refreshes, 2);

        refresher.dispose();
        async.elapse(const Duration(hours: 2));
        expect(refreshes, 2);
      });
    });

    test('throttles rapid onResume calls and refreshes once minResumeInterval elapses', () {
      fakeAsync((async) {
        var now = DateTime.utc(2026, 12, 18, 10, 0);
        var refreshes = 0;
        final refresher = AdminTokenRefresher(
          refreshToken: () async => refreshes++,
          now: () => now,
        )..start();

        // Rapid tab switches within 5-minute cooldown do not trigger refresh.
        now = now.add(const Duration(minutes: 2));
        refresher.onResume();
        now = now.add(const Duration(minutes: 2));
        refresher.onResume();
        async.flushMicrotasks();
        expect(refreshes, 0);

        // Once 5 minutes have passed, resume triggers a single silent refresh.
        now = now.add(const Duration(minutes: 2));
        refresher.onResume();
        async.flushMicrotasks();
        expect(refreshes, 1);

        // Immediate follow-up tab switch is throttled again.
        now = now.add(const Duration(seconds: 30));
        refresher.onResume();
        async.flushMicrotasks();
        expect(refreshes, 1);

        refresher.dispose();
      });
    });

    test('deduplicates concurrent onResume calls while a refresh is in flight', () {
      fakeAsync((async) {
        var now = DateTime.utc(2026, 12, 18, 10, 0);
        var refreshes = 0;
        final completer = Completer<void>();
        final refresher = AdminTokenRefresher(
          refreshToken: () {
            refreshes++;
            return completer.future;
          },
          now: () => now,
        )..start();

        now = now.add(const Duration(minutes: 10));
        refresher.onResume();
        refresher.onResume();
        async.flushMicrotasks();
        expect(refreshes, 1);

        completer.complete();
        async.flushMicrotasks();
        refresher.dispose();
      });
    });

    test('swallows offline/network errors cleanly, applies errorCooldown, and recovers later', () {
      fakeAsync((async) {
        var now = DateTime.utc(2026, 12, 18, 10, 0);
        var fail = true;
        var attempts = 0;
        final refresher = AdminTokenRefresher(
          refreshToken: () async {
            attempts++;
            if (fail) throw StateError('offline');
          },
          now: () => now,
        )..start();

        now = now.add(const Duration(minutes: 10));
        refresher.onResume();
        async.flushMicrotasks();
        expect(attempts, 1);

        // Within 60s error cooldown, another resume is skipped.
        now = now.add(const Duration(seconds: 30));
        refresher.onResume();
        async.flushMicrotasks();
        expect(attempts, 1);

        // After error cooldown expires, retry runs and recovers.
        fail = false;
        now = now.add(const Duration(seconds: 40));
        refresher.onResume();
        async.flushMicrotasks();
        expect(attempts, 2);

        refresher.dispose();
        expect(async.pendingTimers, isEmpty);
      });
    });

    test('retries periodic failures with exponential backoff capped at 300s and resets to 45m on recovery', () {
      fakeAsync((async) {
        var now = DateTime.utc(2026, 12, 18, 10, 0);
        var fail = true;
        var attempts = 0;
        final refresher = AdminTokenRefresher(
          refreshToken: () async {
            attempts++;
            if (fail) throw StateError('offline');
          },
          now: () => now,
        )..start();

        void advance(Duration d) {
          now = now.add(d);
          async.elapse(d);
        }

        // First periodic refresh fails at 45m -> retries at 60s, 120s, 240s, 300s (cap).
        advance(const Duration(minutes: 45));
        expect(attempts, 1);

        advance(const Duration(seconds: 59));
        expect(attempts, 1);
        advance(const Duration(seconds: 1));
        expect(attempts, 2);

        advance(const Duration(seconds: 119));
        expect(attempts, 2);
        advance(const Duration(seconds: 1));
        expect(attempts, 3);

        advance(const Duration(seconds: 239));
        expect(attempts, 3);
        advance(const Duration(seconds: 1));
        expect(attempts, 4);

        advance(const Duration(seconds: 299));
        expect(attempts, 4);
        advance(const Duration(seconds: 1));
        expect(attempts, 5);

        // Next retry stays capped at 300s and succeeds -> returns to 45m interval.
        fail = false;
        advance(const Duration(seconds: 300));
        expect(attempts, 6);

        advance(const Duration(minutes: 44));
        expect(attempts, 6);
        advance(const Duration(minutes: 1));
        expect(attempts, 7);

        // A later failure starts backoff again from 60s (counter was reset).
        fail = true;
        advance(const Duration(minutes: 45));
        expect(attempts, 8);
        advance(const Duration(seconds: 60));
        expect(attempts, 9);

        refresher.dispose();
        expect(async.pendingTimers, isEmpty);
      });
    });

    test('schedules backoff retry on resume-triggered failure and cancels all timers on dispose', () {
      fakeAsync((async) {
        var now = DateTime.utc(2026, 12, 18, 10, 0);
        var attempts = 0;
        final pending = Completer<void>();
        final refresher = AdminTokenRefresher(
          refreshToken: () {
            attempts++;
            if (attempts == 1) return Future<void>.error(StateError('offline'));
            return pending.future;
          },
          now: () => now,
        )..start();

        now = now.add(const Duration(minutes: 10));
        refresher.onResume();
        async.flushMicrotasks();
        expect(attempts, 1);

        // Scheduled 60s retry fires automatically without another onResume.
        now = now.add(const Duration(seconds: 60));
        async.elapse(const Duration(seconds: 60));
        expect(attempts, 2);

        // Disposing while in-flight cancels timers and leaves none after completion.
        refresher.dispose();
        pending.completeError(StateError('late'));
        async.flushMicrotasks();
        expect(async.pendingTimers, isEmpty);
      });
    });
  });

  group('accessChanges post-snapshot auth recovery', () {
    test('silently refreshes token and re-subscribes once on post-snapshot permission-denied', () {
      fakeAsync((async) {
        final db = _TokenFakeFirestore();
        final user = _TokenFakeUser();
        final auth = _TokenFakeAuth(user);
        final repo = AdminRepository(db, auth);
        final ctrl1 = StreamController<DocumentSnapshot<Map<String, dynamic>>>();
        final ctrl2 = StreamController<DocumentSnapshot<Map<String, dynamic>>>();
        var opens = 0;
        db.onDocSnapshots = (_) => (++opens == 1 ? ctrl1 : ctrl2).stream;

        final emitted = <AdminAccess>[];
        final errors = <Object>[];
        final sub = repo.accessChanges('u-admin').listen(emitted.add, onError: errors.add);
        async.flushMicrotasks();

        ctrl1.add(_TokenFakeDocSnap('u-admin', const {'role': 'owner', 'active': true}));
        async.flushMicrotasks();
        expect(emitted.length, 1);
        expect(user.tokenCalls, [false]);

        // Stale token triggers post-snapshot permission-denied -> silent force-refresh & recovery.
        ctrl1.addError(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'));
        async.flushMicrotasks();
        ctrl2.add(_TokenFakeDocSnap('u-admin', const {'role': 'owner', 'active': true}));
        async.flushMicrotasks();

        expect(opens, 2);
        expect(user.tokenCalls, [false, true]);
        expect(errors, isEmpty);
        expect(emitted.length, 2);

        sub.cancel();
        ctrl1.close();
        ctrl2.close();
        auth.dispose();
      });
    });

    test('propagates permission-denied if post-snapshot retry also fails', () {
      fakeAsync((async) {
        final db = _TokenFakeFirestore();
        final user = _TokenFakeUser();
        final auth = _TokenFakeAuth(user);
        final repo = AdminRepository(db, auth);
        final ctrl1 = StreamController<DocumentSnapshot<Map<String, dynamic>>>();
        final ctrl2 = StreamController<DocumentSnapshot<Map<String, dynamic>>>();
        var opens = 0;
        db.onDocSnapshots = (_) => (++opens == 1 ? ctrl1 : ctrl2).stream;

        final errors = <Object>[];
        final sub = repo.accessChanges('u-admin').listen((_) {}, onError: errors.add);
        async.flushMicrotasks();

        ctrl1.add(_TokenFakeDocSnap('u-admin', const {'role': 'owner', 'active': true}));
        async.flushMicrotasks();

        ctrl1.addError(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'));
        async.flushMicrotasks();
        ctrl2.addError(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'));
        async.flushMicrotasks();

        expect(opens, 2);
        expect(user.tokenCalls, [false, true]);
        expect(errors.length, 1);

        sub.cancel();
        ctrl1.close();
        ctrl2.close();
        auth.dispose();
      });
    });

    test('propagates original permission-denied when forced token refresh fails with network error', () {
      fakeAsync((async) {
        final db = _TokenFakeFirestore();
        final user = _TokenFakeUser();
        final auth = _TokenFakeAuth(user);
        final repo = AdminRepository(db, auth);
        final ctrl = StreamController<DocumentSnapshot<Map<String, dynamic>>>();
        var opens = 0;
        db.onDocSnapshots = (_) {
          opens++;
          return ctrl.stream;
        };

        final errors = <Object>[];
        final sub = repo.accessChanges('u-admin').listen((_) {}, onError: errors.add);
        async.flushMicrotasks();

        ctrl.add(_TokenFakeDocSnap('u-admin', const {'role': 'owner', 'active': true}));
        async.flushMicrotasks();

        user.failForceRefresh = true;
        ctrl.addError(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'));
        async.flushMicrotasks();

        expect(opens, 1);
        expect(user.tokenCalls, [false, true]);
        expect(errors.length, 1);
        expect(isAdminAuthError(errors.single), isTrue);
        expect((errors.single as FirebaseException).code, 'permission-denied');

        sub.cancel();
        ctrl.close();
        auth.dispose();
      });
    });
  });

  group('AdminPage lifecycle silent token refresh', () {
    testWidgets('refreshes silently on app resume after cooldown, survives offline errors, and stops on sign-out',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var now = DateTime.utc(2026, 12, 18, 12, 0);
      final db = _TokenFakeFirestore();
      final user = _TokenFakeUser();
      final auth = _TokenFakeAuth(user);
      addTearDown(auth.dispose);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [adminRepositoryProvider.overrideWithValue(AdminRepository(db, auth))],
          child: adminTestApp(AdminPage(now: () => now), locale: const Locale('en')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsOneWidget);
      expect(user.tokenCalls, [false]);

      // Rapid resume within cooldown does not force-refresh.
      now = now.add(const Duration(minutes: 2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(user.tokenCalls, [false]);

      // Resume after cooldown triggers silent force-refresh.
      now = now.add(const Duration(minutes: 5));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(user.tokenCalls, [false, true]);
      expect(find.byType(AdminDashboard), findsOneWidget);

      // Offline refresh failure does not crash or drop AdminDashboard.
      user.failForceRefresh = true;
      now = now.add(const Duration(minutes: 6));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(user.tokenCalls, [false, true, true]);
      expect(find.byType(AdminDashboard), findsOneWidget);

      // Sign-out stops the refresher; later resume does not refresh token.
      await tester.tap(find.byKey(const ValueKey('nav-signOut')));
      await tester.pumpAndSettle();
      expect(find.byType(AdminLoginForm), findsOneWidget);

      now = now.add(const Duration(minutes: 10));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(user.tokenCalls, [false, true, true]);
    });

    testWidgets(
      'shows recoverable Retry screen when post-snapshot forced refresh fails offline and keeps credentials intact',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 2400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final db = _TokenFakeFirestore();
        final user = _TokenFakeUser();
        final auth = _TokenFakeAuth(user);
        final ctrl1 = StreamController<DocumentSnapshot<Map<String, dynamic>>>();
        final ctrl2 = StreamController<DocumentSnapshot<Map<String, dynamic>>>();
        addTearDown(() async {
          await ctrl1.close();
          await ctrl2.close();
          await auth.dispose();
        });
        var adminOpens = 0;
        db.onDocSnapshots = (path) {
          if (path != 'admins/u-admin') {
            return Stream.value(_TokenFakeDocSnap(path.split('/').last, const <String, dynamic>{}));
          }
          return (++adminOpens == 1 ? ctrl1 : ctrl2).stream;
        };

        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [adminRepositoryProvider.overrideWithValue(AdminRepository(db, auth))],
            child: adminTestApp(const AdminPage(), locale: const Locale('en')),
          ),
        );
        ctrl1.add(_TokenFakeDocSnap('u-admin', const {'role': 'owner', 'active': true}));
        await tester.pumpAndSettle();
        expect(find.byType(AdminDashboard), findsOneWidget);

        // Post-snapshot permission-denied while offline fails forced refresh -> shows Retry, keeps user signed in.
        user.failForceRefresh = true;
        ctrl1.addError(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'));
        await tester.pumpAndSettle();
        expect(find.byType(AdminDashboard), findsNothing);
        expect(find.text('Retry'), findsOneWidget);
        expect(auth.currentUser, same(user));

        // Back online: Retry force-refreshes token and restores live access observation.
        user.failForceRefresh = false;
        await tester.tap(find.text('Retry'));
        await tester.pump();
        ctrl2.add(_TokenFakeDocSnap('u-admin', const {'role': 'owner', 'active': true}));
        await tester.pumpAndSettle();
        expect(adminOpens, 2);
        expect(find.byType(AdminDashboard), findsOneWidget);
      },
    );
  });
}
