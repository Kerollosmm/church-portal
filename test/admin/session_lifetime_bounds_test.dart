import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/error_reporting.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_access.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/session_policy.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

// ignore_for_file: subtype_of_sealed_class

class _FakeIdTokenResult implements IdTokenResult {
  @override
  final DateTime? authTime;
  @override
  final DateTime? issuedAtTime;

  _FakeIdTokenResult({required this.authTime, required this.issuedAtTime});

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUser implements User {
  @override
  final String uid;
  @override
  String? get email => 'owner@church.org';
  IdTokenResult? tokenResult;
  Object? tokenError;
  final List<bool> tokenResultRefreshCalls = [];

  _FakeUser({required this.uid, required this.tokenResult});

  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) async {
    tokenResultRefreshCalls.add(forceRefresh);
    if (tokenError != null) throw tokenError!;
    return tokenResult!;
  }

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async => 'fake-token';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailingSignOutAuth implements FirebaseAuth {
  final StreamController<User?> _controller = StreamController<User?>.broadcast();
  User? _currentUser;
  int signOutCalls = 0;
  Object? signOutError;

  _FailingSignOutAuth(this._currentUser);

  @override
  User? get currentUser => _currentUser;

  @override
  Stream<User?> authStateChanges() => _controller.stream;

  void emitUser(User? user) {
    _currentUser = user;
    _controller.add(user);
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
    if (signOutError != null) throw signOutError!;
    emitUser(null);
  }

  Future<void> dispose() => _controller.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RaceAuth implements FirebaseAuth {
  final StreamController<User?> _controller = StreamController<User?>.broadcast();
  User? _currentUser;
  final User _nextUser;

  _RaceAuth(this._nextUser);

  @override
  User? get currentUser => _currentUser;

  @override
  Stream<User?> authStateChanges() => _controller.stream;

  @override
  Future<void> setPersistence(Persistence persistence) async {}

  @override
  Future<UserCredential> signInWithEmailAndPassword({required String email, required String password}) async {
    _currentUser = _nextUser;
    _controller.add(_nextUser);
    return _FakeUserCredential();
  }

  Future<void> dispose() => _controller.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeUserCredential implements UserCredential {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DelayedTokenUser implements User {
  @override
  final String uid;
  @override
  String? get email => 'owner@church.org';
  final List<Completer<IdTokenResult>> pending = [];

  _DelayedTokenUser({required this.uid});

  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) {
    final c = Completer<IdTokenResult>();
    pending.add(c);
    return c.future;
  }

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async => 'fake-token';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSnapshotMetadata implements SnapshotMetadata {
  @override
  bool get isFromCache => false;

  @override
  bool get hasPendingWrites => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmptyDocSnapshot implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  bool get exists => true;

  @override
  SnapshotMetadata get metadata => _FakeSnapshotMetadata();

  @override
  Map<String, dynamic>? data() => {'role': 'owner', 'active': true};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDocRef implements DocumentReference<Map<String, dynamic>> {
  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      Stream.value(_EmptyDocSnapshot());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmptyQuerySnapshot implements QuerySnapshot<Map<String, dynamic>> {
  @override
  List<QueryDocumentSnapshot<Map<String, dynamic>>> get docs => const [];

  @override
  SnapshotMetadata get metadata => _FakeSnapshotMetadata();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _EmptyCollectionRef implements CollectionReference<Map<String, dynamic>> {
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
      Stream.value(_EmptyQuerySnapshot());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFirestore implements FirebaseFirestore {
  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => _FakeDocRef();

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => _EmptyCollectionRef();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

RememberMeStorage _memoryRememberStorage(Map<String, String> local, Map<String, String> session) =>
    RememberMeStorage(
      readLocal: (k) => local[k],
      writeLocal: (k, v) => local[k] = v,
      removeLocal: local.remove,
      readSession: (k) => session[k],
      writeSession: (k, v) => session[k] = v,
      removeSession: session.remove,
    );

void _testClockSkewSafeAge() {
  final auth = DateTime.utc(2026, 12, 25, 10, 0);
  final issued = DateTime.utc(2026, 12, 25, 10, 5);
  final loadedLocalAhead = auth.add(const Duration(hours: 24));
  final loadedLocalBehind = auth.subtract(const Duration(hours: 24));

  final ageAhead = computeSessionAge(
    authTime: auth,
    issuedAtTime: issued,
    stopwatchElapsed: const Duration(minutes: 2),
    tokenLoadedLocalWall: loadedLocalAhead,
    localWallNow: loadedLocalAhead.add(const Duration(minutes: 1)),
  );
  final ageBehind = computeSessionAge(
    authTime: auth,
    issuedAtTime: issued,
    stopwatchElapsed: const Duration(minutes: 2),
    tokenLoadedLocalWall: loadedLocalBehind,
    localWallNow: loadedLocalBehind.subtract(const Duration(minutes: 10)),
  );
  expect([ageAhead, ageBehind], [const Duration(minutes: 7), const Duration(minutes: 7)]);
}

void _testPolicyConstantsAndModes() {
  expect(kSharedIdleLimit, const Duration(minutes: 30));
  expect(kSharedAbsoluteCeiling, const Duration(hours: 8));
  expect(kPersonalAbsoluteCeiling, const Duration(days: 14));
  const shared = SessionPolicy.shared();
  const personal = SessionPolicy.personal();
  expect([shared.idleLimit, shared.absoluteCeiling], [kSharedIdleLimit, kSharedAbsoluteCeiling]);
  expect([personal.idleLimit, personal.absoluteCeiling], [null, kPersonalAbsoluteCeiling]);
}

void _testCrossTabRememberIsolation() {
  final local = <String, String>{};
  final tabASession = <String, String>{};
  final tabBSession = <String, String>{};
  final tabA = _memoryRememberStorage(local, tabASession);
  final tabB = _memoryRememberStorage(local, tabBSession);

  tabA.recordSignIn(uid: 'u1', authTimeMs: 1000, rememberMe: false);
  expect(tabA.resolveForSession(uid: 'u1', authTimeMs: 1000), isFalse);

  tabB.recordSignIn(uid: 'u1', authTimeMs: 1000, rememberMe: true);
  // Tab A stays shared-PC because its per-tab marker is set.
  expect(tabA.resolveForSession(uid: 'u1', authTimeMs: 1000), isFalse);
  // Fresh restart (empty sessionStorage) preserves personal opt-in for same (uid, authTimeMs).
  final restarted = _memoryRememberStorage(local, <String, String>{});
  expect(restarted.resolveForSession(uid: 'u1', authTimeMs: 1000), isTrue);
  expect(restarted.resolveForSession(uid: 'u1', authTimeMs: 2000), isFalse);
}

Future<void> _testSafePersistenceOrder() async {
  final sharedAttempts = <Persistence>[];
  final sharedErrors = <String>[];
  final sharedResult = await setSafeAuthPersistence(
    (p) async {
      sharedAttempts.add(p);
      if (p == Persistence.SESSION) throw StateError('session blocked');
    },
    rememberMe: false,
    onError: (_, _, source) => sharedErrors.add(source),
  );
  expect([sharedResult, sharedAttempts, sharedErrors], [Persistence.NONE, [Persistence.SESSION, Persistence.NONE], ['set_persistence_session']]);

  final personalAttempts = <Persistence>[];
  final personalResult = await setSafeAuthPersistence(
    (p) async {
      personalAttempts.add(p);
      if (p == Persistence.LOCAL) throw StateError('local blocked');
    },
    rememberMe: true,
  );
  expect([personalResult, personalAttempts], [Persistence.SESSION, [Persistence.LOCAL, Persistence.SESSION]]);
}

void _testSafePersistenceTimeouts() {
  fakeAsync((async) {
    // Shared PC: first candidate (SESSION) hangs -> times out after 5s and falls back to NONE (never LOCAL).
    final sharedAttempts = <Persistence>[];
    final sharedErrors = <(String, Object)>[];
    Persistence? sharedResult;
    setSafeAuthPersistence(
      (p) {
        sharedAttempts.add(p);
        if (p == Persistence.SESSION) return Completer<void>().future;
        return Future.value();
      },
      rememberMe: false,
      onError: (e, _, source) => sharedErrors.add((source, e)),
    ).then((v) => sharedResult = v);

    async.elapse(const Duration(seconds: 4));
    expect(sharedResult, isNull);
    async.elapse(const Duration(seconds: 1));
    expect(sharedResult, Persistence.NONE);
    expect(sharedAttempts, [Persistence.SESSION, Persistence.NONE]);
    expect(sharedAttempts, isNot(contains(Persistence.LOCAL)));
    expect(sharedErrors.single.$1, 'set_persistence_session');
    expect(sharedErrors.single.$2, isA<TimeoutException>());

    // Personal device: LOCAL hangs -> falls back to SESSION.
    final personalAttempts = <Persistence>[];
    Persistence? personalResult;
    setSafeAuthPersistence(
      (p) {
        personalAttempts.add(p);
        if (p == Persistence.LOCAL) return Completer<void>().future;
        return Future.value();
      },
      rememberMe: true,
    ).then((v) => personalResult = v);
    async.elapse(const Duration(seconds: 5));
    expect(personalResult, Persistence.SESSION);
    expect(personalAttempts, [Persistence.LOCAL, Persistence.SESSION]);

    // All candidates hang -> rejects with TimeoutException after 2 * timeout.
    final allAttempts = <Persistence>[];
    Object? allErr;
    setSafeAuthPersistence(
      (p) {
        allAttempts.add(p);
        return Completer<void>().future;
      },
      rememberMe: false,
      timeout: const Duration(seconds: 3),
    ).then((_) {}, onError: (Object e) {
      allErr = e;
    });
    async.elapse(const Duration(seconds: 5));
    expect(allErr, isNull);
    async.elapse(const Duration(seconds: 1));
    expect(allErr, isA<TimeoutException>());
    expect(allAttempts, [Persistence.SESSION, Persistence.NONE]);
  });
}

Future<void> _testDirtySleepSkipsConfirmDialog(WidgetTester tester) async {
  var fakeNow = DateTime.utc(2026, 12, 25, 10, 0);
  final events = <String>[];
  AdminSignOutReason? reason;
  final unsaved = UnsavedGuardRegistry()..register('doc-dirty');

  await tester.pumpWidget(adminTestApp(
    Scaffold(
      body: AdminSessionGuard(
        enabled: true,
        policy: const SessionPolicy.shared(),
        unsaved: unsaved,
        now: () => fakeNow,
        onBeforeForceSignOut: () => events.add('wipe'),
        onSignOut: () => events.add('legacy'),
        onSignOutWithReason: (r) {
          reason = r;
          events.add('signout');
        },
        child: const Text('Dirty Editor'),
      ),
    ),
    locale: const Locale('en'),
  ));

  fakeNow = fakeNow.add(const Duration(minutes: 31));
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('discard-keep')), findsNothing);
  expect([reason, events], [AdminSignOutReason.idleExpired, ['wipe', 'signout']]);
}

Future<void> _testCeilingsAndChunkedTimers(WidgetTester tester) async {
  var fakeNow = DateTime.utc(2026, 12, 25, 10, 0);
  AdminSignOutReason? sharedReason;
  final unsaved = UnsavedGuardRegistry();

  await tester.pumpWidget(adminTestApp(
    Scaffold(
      body: AdminSessionGuard(
        enabled: true,
        policy: const SessionPolicy.shared(),
        unsaved: unsaved,
        now: () => fakeNow,
        onSignOut: () {},
        onSignOutWithReason: (r) => sharedReason = r,
        child: const Text('Shared'),
      ),
    ),
  ));

  // Keep session active in 20-minute steps for 7h40m -> still allowed.
  for (var step = 0; step < 23; step++) {
    fakeNow = fakeNow.add(const Duration(minutes: 20));
    await tester.tap(find.text('Shared'));
    await tester.pump(const Duration(minutes: 1));
  }
  expect(sharedReason, isNull);

  // Crossing 8h forces ceilingExpired even while active.
  fakeNow = fakeNow.add(const Duration(minutes: 25));
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpAndSettle();
  expect(sharedReason, AdminSignOutReason.ceilingExpired);

  // Personal 14d ceiling ignores idle > 30m and expires at 14d.
  var personalNow = DateTime.utc(2026, 12, 25, 10, 0);
  AdminSignOutReason? personalReason;
  await tester.pumpWidget(KeyedSubtree(
    key: const ValueKey('personal-guard'),
    child: adminTestApp(
      Scaffold(
        body: AdminSessionGuard(
          enabled: true,
          policy: const SessionPolicy.personal(),
          unsaved: unsaved,
          now: () => personalNow,
          onSignOut: () {},
          onSignOutWithReason: (r) => personalReason = r,
          child: const Text('Personal'),
        ),
      ),
    ),
  ));

  personalNow = personalNow.add(const Duration(days: 13));
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pump(const Duration(hours: 1));
  expect(personalReason, isNull);

  personalNow = personalNow.add(const Duration(days: 1, minutes: 1));
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  await tester.pumpAndSettle();
  expect(personalReason, AdminSignOutReason.ceilingExpired);
}

Future<void> _testLoginReasonNoticeAndWrap(WidgetTester tester) async {
  addTearDown(tester.view.reset);
  for (final (width, locale, reason, key) in [
    (320.0, const Locale('ar'), AdminSignOutReason.idleExpired, 'signOutReasonIdle'),
    (400.0, const Locale('en'), AdminSignOutReason.ceilingExpired, 'signOutReasonCeiling'),
    (1400.0, const Locale('ar'), AdminSignOutReason.signOutFailed, 'signOutFailedBody'),
  ]) {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1.0;

    await tester.pumpWidget(adminTestApp(
      Scaffold(
        body: AdminLoginForm(
          onSignIn: (_, _, {rememberMe = false}) async {},
          onResetPassword: (_) async => true,
          signOutReason: reason,
        ),
      ),
      locale: locale,
    ));
    await tester.pumpAndSettle();

    final idx = locale.languageCode == 'ar' ? 0 : 1;
    expect(tester.takeException(), isNull);
    expect(find.text(adminStrings[key]![idx]), findsOneWidget);
  }
}

Future<void> _testFailedSignOutLocksUi(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final captures = <(Object, StackTrace?, Map<String, String>)>[];
  final prevSink = ErrorReporting.debugSink;
  ErrorReporting.debugSink = (e, st, tags) => captures.add((e, st, tags));
  addTearDown(() => ErrorReporting.debugSink = prevSink);

  var wiped = 0;
  registerBeforeForceSignOut(() => wiped++);
  addTearDown(() => registerBeforeForceSignOut(null));

  final now = DateTime.utc(2026, 12, 25, 10, 0);
  final user = _FakeUser(
    uid: 'u-lock',
    tokenResult: _FakeIdTokenResult(authTime: now, issuedAtTime: now),
  );
  final auth = _FailingSignOutAuth(user)..signOutError = StateError('offline');
  addTearDown(auth.dispose);
  final repo = AdminRepository(_FakeFirestore(), auth);

  await tester.pumpWidget(ProviderScope(
    overrides: [adminRepositoryProvider.overrideWithValue(repo)],
    child: adminTestApp(const AdminPage(), locale: const Locale('en')),
  ));
  await tester.pumpAndSettle();
  expect(find.byType(AdminDashboard), findsOneWidget);

  // Trigger sign-out from sidebar nav (scroll down lazily built ListView).
  final signOutTile = find.byKey(const ValueKey('nav-signOut'));
  final sidebarScroll = find.descendant(
    of: find.byKey(const PageStorageKey<String>('admin-sidebar-scroll')),
    matching: find.byType(Scrollable),
  );
  await tester.scrollUntilVisible(signOutTile, 300, scrollable: sidebarScroll);
  await tester.tap(signOutTile);
  await tester.pumpAndSettle();

  expect(find.byType(AdminDashboard), findsNothing);
  expect(find.text(adminStrings['signOutFailedTitle']![1]), findsOneWidget);
  expect([wiped, auth.signOutCalls, captures.single.$3['source']], [1, 1, 'sign_out']);

  // Retry succeeds and unlocks to AdminLoginForm.
  auth.signOutError = null;
  await tester.tap(find.text(adminStrings['retrySignOut']![1]));
  await tester.pumpAndSettle();
  expect(find.byType(AdminLoginForm), findsOneWidget);
}

Future<void> _testSubmittedRememberMeBeatsLateHydration(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final now = DateTime.utc(2026, 12, 25, 10, 0);
  final user = _DelayedTokenUser(uid: 'u-race');
  final auth = _RaceAuth(user);
  addTearDown(auth.dispose);
  final repo = AdminRepository(_FakeFirestore(), auth);

  await tester.pumpWidget(ProviderScope(
    overrides: [adminRepositoryProvider.overrideWithValue(repo)],
    child: adminTestApp(const AdminPage(), locale: const Locale('en')),
  ));
  await tester.pump();
  auth._controller.add(null);
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const ValueKey('login-email')), 'owner@church.org');
  await tester.enterText(find.byKey(const ValueKey('login-password')), 'secret123');
  await tester.tap(find.byKey(const ValueKey('login-submit')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));

  // Complete both hydration and sign-in token reads out of order.
  final token = _FakeIdTokenResult(authTime: now, issuedAtTime: now);
  for (final c in user.pending) {
    if (!c.isCompleted) c.complete(token);
  }
  await tester.pumpAndSettle();

  final dash = tester.widget<AdminDashboard>(find.byType(AdminDashboard));
  expect(dash.rememberMe, isFalse);
}

Future<void> _tapSidebarSignOut(WidgetTester tester) async {
  final signOutTile = find.byKey(const ValueKey('nav-signOut'));
  final sidebarScroll = find.descendant(
    of: find.byKey(const PageStorageKey<String>('admin-sidebar-scroll')),
    matching: find.byType(Scrollable),
  );
  await tester.scrollUntilVisible(signOutTile, 300, scrollable: sidebarScroll);
  await tester.tap(signOutTile);
  await tester.pumpAndSettle();
}

Future<void> _testPendingSignOutSurvivesReentry(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final now = DateTime.utc(2026, 12, 25, 10, 0);
  final user = _FakeUser(
    uid: 'u-reentry',
    tokenResult: _FakeIdTokenResult(authTime: now, issuedAtTime: now),
  );
  final auth = _FailingSignOutAuth(user)..signOutError = StateError('offline');
  addTearDown(auth.dispose);
  final repo = AdminRepository(_FakeFirestore(), auth);

  await tester.pumpWidget(ProviderScope(
    overrides: [adminRepositoryProvider.overrideWithValue(repo)],
    child: adminTestApp(const AdminPage(), locale: const Locale('en')),
  ));
  await tester.pumpAndSettle();
  expect(user.tokenResultRefreshCalls, [true]);

  await _tapSidebarSignOut(tester);
  expect(find.byType(AdminDashboard), findsNothing);
  expect(auth.signOutCalls, 1);

  // Simulate navigating away from /admin and reopening it with a new state.
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(ProviderScope(
    overrides: [adminRepositoryProvider.overrideWithValue(repo)],
    child: adminTestApp(const AdminPage(), locale: const Locale('en')),
  ));
  await tester.pumpAndSettle();

  expect(find.byType(AdminDashboard), findsNothing);
  expect(find.text(adminStrings['signOutFailedTitle']![1]), findsOneWidget);
  expect(auth.signOutCalls, 2);

  // When auth ends remotely, the failure lock clears without tapping Retry.
  auth.emitUser(null);
  await tester.pumpAndSettle();
  expect(find.byType(AdminLoginForm), findsOneWidget);
}

Future<void> _testSessionMetaFailureFailsClosed(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final now = DateTime.utc(2026, 12, 25, 10, 0);
  final user = _FakeUser(
    uid: 'u-meta-fail',
    tokenResult: _FakeIdTokenResult(authTime: null, issuedAtTime: now),
  );
  final auth = _FailingSignOutAuth(user);
  addTearDown(auth.dispose);
  final repo = AdminRepository(_FakeFirestore(), auth);

  await tester.pumpWidget(ProviderScope(
    overrides: [adminRepositoryProvider.overrideWithValue(repo)],
    child: adminTestApp(const AdminPage(), locale: const Locale('en')),
  ));
  await tester.pumpAndSettle();

  expect(find.byType(AdminDashboard), findsNothing);
  expect(find.byKey(const ValueKey('session-meta-retry-btn')), findsOneWidget);

  // Retry after metadata becomes valid unlocks the dashboard.
  user.tokenResult = _FakeIdTokenResult(authTime: now, issuedAtTime: now);
  await tester.tap(find.byKey(const ValueKey('session-meta-retry-btn')));
  await tester.pumpAndSettle();
  expect(find.byType(AdminDashboard), findsOneWidget);
}

Future<void> _submitLogin(WidgetTester tester, {required bool rememberMe}) async {
  await tester.enterText(find.byKey(const ValueKey('login-email')), 'owner@church.org');
  await tester.enterText(find.byKey(const ValueKey('login-password')), 'secret123');
  if (rememberMe) {
    await tester.tap(find.byKey(const ValueKey('login-remember-me')));
    await tester.pump();
  }
  await tester.tap(find.byKey(const ValueKey('login-submit')));
  await tester.pumpAndSettle();
}

Future<void> _testPostLoginRetryPreservesPersonalRememberMe(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final now = DateTime.utc(2026, 12, 25, 10, 0);
  final authTimeMs = now.millisecondsSinceEpoch;
  final local = <String, String>{};
  final session = <String, String>{};
  final user = _FakeUser(uid: 'u-retry-personal', tokenResult: null)..tokenError = StateError('transient');
  final auth = _RaceAuth(user);
  addTearDown(auth.dispose);
  final repo = AdminRepository(_FakeFirestore(), auth);

  await tester.pumpWidget(ProviderScope(
    overrides: [adminRepositoryProvider.overrideWithValue(repo)],
    child: adminTestApp(
      AdminPage(rememberMeStorage: _memoryRememberStorage(local, session)),
      locale: const Locale('en'),
    ),
  ));
  await tester.pump();
  auth._controller.add(null);
  await tester.pumpAndSettle();

  await _submitLogin(tester, rememberMe: true);
  expect(find.byKey(const ValueKey('session-meta-retry-btn')), findsOneWidget);

  user
    ..tokenError = null
    ..tokenResult = _FakeIdTokenResult(authTime: now, issuedAtTime: now);
  await tester.tap(find.byKey(const ValueKey('session-meta-retry-btn')));
  await tester.pumpAndSettle();

  final dash = tester.widget<AdminDashboard>(find.byType(AdminDashboard));
  final guard = tester.widget<AdminSessionGuard>(find.byType(AdminSessionGuard));
  expect(
    [
      local[rememberMeStorageKey(user.uid, authTimeMs)],
      session.containsKey(kSharedTabSessionKey),
      dash.rememberMe,
      guard.policy.idleLimit,
      guard.policy.absoluteCeiling,
    ],
    ['1', false, true, null, kPersonalAbsoluteCeiling],
  );
}

Future<void> _testPostLoginRetryPreservesSharedRememberMe(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final now = DateTime.utc(2026, 12, 25, 10, 0);
  final authTimeMs = now.millisecondsSinceEpoch;
  final key = rememberMeStorageKey('u-retry-shared', authTimeMs);
  final local = <String, String>{key: '1'};
  final session = <String, String>{};
  final user = _FakeUser(uid: 'u-retry-shared', tokenResult: null)..tokenError = StateError('transient');
  final auth = _RaceAuth(user);
  addTearDown(auth.dispose);
  final repo = AdminRepository(_FakeFirestore(), auth);

  await tester.pumpWidget(ProviderScope(
    overrides: [adminRepositoryProvider.overrideWithValue(repo)],
    child: adminTestApp(
      AdminPage(rememberMeStorage: _memoryRememberStorage(local, session)),
      locale: const Locale('en'),
    ),
  ));
  await tester.pump();
  auth._controller.add(null);
  await tester.pumpAndSettle();

  await _submitLogin(tester, rememberMe: false);
  expect(find.byKey(const ValueKey('session-meta-retry-btn')), findsOneWidget);

  user
    ..tokenError = null
    ..tokenResult = _FakeIdTokenResult(authTime: now, issuedAtTime: now);
  await tester.tap(find.byKey(const ValueKey('session-meta-retry-btn')));
  await tester.pumpAndSettle();

  final dash = tester.widget<AdminDashboard>(find.byType(AdminDashboard));
  final guard = tester.widget<AdminSessionGuard>(find.byType(AdminSessionGuard));
  expect(
    [
      session[kSharedTabSessionKey],
      local.containsKey(key),
      dash.rememberMe,
      guard.policy.idleLimit,
      guard.policy.absoluteCeiling,
    ],
    ['1', false, false, kSharedIdleLimit, kSharedAbsoluteCeiling],
  );
}

Future<void> _testReloadHydrationRetryStaysReadOnly(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final now = DateTime.utc(2026, 12, 25, 10, 0);
  final local = <String, String>{};
  final session = <String, String>{};
  final user = _FakeUser(
    uid: 'u-reload-retry',
    tokenResult: _FakeIdTokenResult(authTime: null, issuedAtTime: now),
  );
  final auth = _FailingSignOutAuth(user);
  addTearDown(auth.dispose);
  final repo = AdminRepository(_FakeFirestore(), auth);

  await tester.pumpWidget(ProviderScope(
    overrides: [adminRepositoryProvider.overrideWithValue(repo)],
    child: adminTestApp(
      AdminPage(rememberMeStorage: _memoryRememberStorage(local, session)),
      locale: const Locale('en'),
    ),
  ));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('session-meta-retry-btn')), findsOneWidget);

  user.tokenResult = _FakeIdTokenResult(authTime: now, issuedAtTime: now);
  await tester.tap(find.byKey(const ValueKey('session-meta-retry-btn')));
  await tester.pumpAndSettle();

  final dash = tester.widget<AdminDashboard>(find.byType(AdminDashboard));
  final guard = tester.widget<AdminSessionGuard>(find.byType(AdminSessionGuard));
  expect(
    [
      local.isEmpty,
      session.isEmpty,
      dash.rememberMe,
      guard.policy.idleLimit,
      guard.policy.absoluteCeiling,
    ],
    [true, true, false, kSharedIdleLimit, kSharedAbsoluteCeiling],
  );
}

class _BuildTimeSignOutParent extends StatefulWidget {
  final SessionAgeAnchor anchor;
  const _BuildTimeSignOutParent({required this.anchor});

  @override
  State<_BuildTimeSignOutParent> createState() => _BuildTimeSignOutParentState();
}

class _BuildTimeSignOutParentState extends State<_BuildTimeSignOutParent> {
  AdminSignOutReason? reason;

  @override
  Widget build(BuildContext context) {
    if (reason != null) {
      return Text('signed-out:${reason!.name}');
    }
    return AdminSessionGuard(
      enabled: true,
      policy: const SessionPolicy.shared(),
      unsaved: UnsavedGuardRegistry(),
      sessionAgeAnchor: widget.anchor,
      onSignOut: () {},
      onSignOutWithReason: (r) => setState(() => reason = r),
      child: const Text('Dashboard'),
    );
  }
}

Future<void> _testBuildTimeCeilingSignOutDefersPostFrame(WidgetTester tester) async {
  final authTime = DateTime.utc(2026, 12, 25, 0, 0);
  final expiredAnchor = SessionAgeAnchor(
    authTime: authTime,
    issuedAtTime: authTime.add(const Duration(hours: 9)),
  );
  await tester.pumpWidget(adminTestApp(
    Scaffold(body: _BuildTimeSignOutParent(anchor: expiredAnchor)),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  expect(tester.takeException(), isNull);
  expect(find.text('signed-out:ceilingExpired'), findsOneWidget);
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  setUp(debugResetPendingSignOutState);

  group('Session age, policies, storage & persistence', () {
    test('clock-skew-safe age ignores drifted local PC clocks', _testClockSkewSafeAge);
    test('shared and personal policy constants match PR-23.5 spec', _testPolicyConstantsAndModes);
    test('cross-tab rememberMe isolation preserves personal opt-in across restart', _testCrossTabRememberIsolation);
    test('setSafeAuthPersistence follows SESSION->NONE and LOCAL->SESSION order', _testSafePersistenceOrder);
    test('setSafeAuthPersistence bounds each candidate and fails cleanly when all time out', _testSafePersistenceTimeouts);
  });

  group('AdminSessionGuard & fail-closed sign-out', () {
    testWidgets('dirty sleep past idle skips confirmDiscardChanges and wipes drafts', _testDirtySleepSkipsConfirmDialog);
    testWidgets('enforces 8h shared ceiling and 14d personal ceiling', _testCeilingsAndChunkedTimers);
    testWidgets('AdminLoginForm renders signOutReason notices cleanly', _testLoginReasonNoticeAndWrap);
    testWidgets('failed repo.signOut locks UI with retry instead of remounting dashboard', _testFailedSignOutLocksUi);
    testWidgets('submitted rememberMe=false beats late token hydration', _testSubmittedRememberMeBeatsLateHydration);
    testWidgets('pending failed sign-out survives /admin re-entry and clears on null auth', _testPendingSignOutSurvivesReentry);
    testWidgets('missing or failed session metadata fails closed until retry succeeds', _testSessionMetaFailureFailsClosed);
    testWidgets('post-login retry preserves rememberMe=true personal policy and storage', _testPostLoginRetryPreservesPersonalRememberMe);
    testWidgets('post-login retry preserves rememberMe=false shared tab isolation and clears stale marker', _testPostLoginRetryPreservesSharedRememberMe);
    testWidgets('pre-authenticated reload retry stays read-only without fabricating rememberMe', _testReloadHydrationRetryStaysReadOnly);
    testWidgets('build-time expired ceiling defers sign-out until after the frame', _testBuildTimeCeilingSignOutDefersPostFrame);
  });
}
