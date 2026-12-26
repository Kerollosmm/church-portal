import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ignore_for_file: subtype_of_sealed_class

const _allTaskKeys = [
  'task-live',
  'task-alerts',
  'task-banner',
  'task-schedules',
  'task-announcement',
  'task-inbox',
  'task-service',
  'task-priest',
  'task-donations',
];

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
  @override
  String get uid => 'u-wave4c';

  @override
  String? get email => 'owner@church.org';

  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) async => _FakeIdTokenResult();

  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async => 'tok';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuth implements FirebaseAuth {
  User? _user;
  final _ctrl = StreamController<User?>.broadcast();

  @override
  User? get currentUser => _user;

  @override
  Stream<User?> authStateChanges() => _ctrl.stream;

  @override
  Future<void> setPersistence(Persistence persistence) async {}

  @override
  Future<UserCredential> signInWithEmailAndPassword({required String email, required String password}) async {
    _user = _FakeUser();
    _ctrl.add(_user);
    return _FakeCredential();
  }

  void emitSignedOut() => _ctrl.add(null);

  Future<void> dispose() => _ctrl.close();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCredential implements UserCredential {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Meta implements SnapshotMetadata {
  @override
  bool get isFromCache => false;

  @override
  bool get hasPendingWrites => false;
}

class _DocSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;

  _DocSnap(this.id, this._data);

  @override
  bool get exists => _data != null;

  @override
  Map<String, dynamic>? data() => _data == null ? null : Map<String, dynamic>.from(_data);

  @override
  SnapshotMetadata get metadata => _Meta();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _QueryDocSnap implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;

  _QueryDocSnap(this.id, this._data);

  @override
  bool get exists => true;

  @override
  Map<String, dynamic> data() => Map<String, dynamic>.from(_data);

  @override
  SnapshotMetadata get metadata => _Meta();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _QuerySnap implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;

  _QuerySnap(this.docs);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

enum _StreamMode { slow, immediate, syncImmediate, initialError, emptyClose }

class _MountFakeFirestore implements FirebaseFirestore {
  _StreamMode mode;
  final List<String> docWatches = [];
  final List<String> colWatches = [];
  final Map<String, StreamController<DocumentSnapshot<Map<String, dynamic>>>> _docCtrls = {};
  final Map<String, StreamController<QuerySnapshot<Map<String, dynamic>>>> _colCtrls = {};

  _MountFakeFirestore(this.mode);

  @override
  DocumentReference<Map<String, dynamic>> doc(String path) => _DocRef(this, path);

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) => _ColRef(this, path);

  Stream<DocumentSnapshot<Map<String, dynamic>>> watchDocPath(String path) {
    docWatches.add(path);
    if (path == 'admins/u-wave4c') {
      return Stream.value(_DocSnap('u-wave4c', const {'role': 'owner', 'active': true}));
    }
    if (mode == _StreamMode.emptyClose) return const Stream.empty();
    if (mode == _StreamMode.initialError) {
      return Stream.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
    }
    final snap = _DocSnap('features', _featuresPayload());
    if (mode == _StreamMode.immediate) return Stream.value(snap);
    final ctrl = StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast(
      sync: mode == _StreamMode.syncImmediate,
    );
    _docCtrls[path] = ctrl;
    if (mode == _StreamMode.syncImmediate) {
      return Stream<DocumentSnapshot<Map<String, dynamic>>>.multi((sink) {
        sink.add(snap);
      }, isBroadcast: true);
    }
    return ctrl.stream;
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchCollectionPath(String path) {
    colWatches.add(path);
    if (mode == _StreamMode.emptyClose) return const Stream.empty();
    if (mode == _StreamMode.initialError) {
      return Stream.error(FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'));
    }
    final snap = _QuerySnap(_collectionDocs(path));
    if (mode == _StreamMode.immediate) return Stream.value(snap);
    if (mode == _StreamMode.syncImmediate) {
      return Stream<QuerySnapshot<Map<String, dynamic>>>.multi((sink) {
        sink.add(snap);
      }, isBroadcast: true);
    }
    final ctrl = StreamController<QuerySnapshot<Map<String, dynamic>>>.broadcast();
    _colCtrls[path] = ctrl;
    return ctrl.stream;
  }

  void emitAllSlowData() {
    final featuresCtrl = _docCtrls['settings/features'];
    if (featuresCtrl != null && !featuresCtrl.isClosed) {
      featuresCtrl.add(_DocSnap('features', _featuresPayload()));
    }
    for (final entry in _colCtrls.entries) {
      if (!entry.value.isClosed) {
        entry.value.add(_QuerySnap(_collectionDocs(entry.key)));
      }
    }
  }

  void dispose() {
    for (final c in _docCtrls.values) {
      c.close();
    }
    for (final c in _colCtrls.values) {
      c.close();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _featuresPayload() => {
      'liveEnabled': true,
      'liveUrl': 'https://youtube.com/live/church',
      'bannerEnabled': true,
      'bannerAr': 'قداس العيد غدًا',
      'bannerEn': 'Feast liturgy tomorrow',
    };

List<QueryDocumentSnapshot<Map<String, dynamic>>> _collectionDocs(String path) {
  if (path == 'alerts') {
    return [
      _QueryDocSnap('a1', {
        'titleAr': 'تنويه مهم',
        'visible': true,
        'active': true,
        'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 11, 14, 10, 0)),
        'updatedBy': 'owner@church.org',
      }),
    ];
  }
  if (path == 'contact_messages') {
    return [
      _QueryDocSnap('m1', {'status': 'new', 'message': 'سلام'}),
      _QueryDocSnap('m2', {'status': 'new', 'message': 'طلب صلاة'}),
    ];
  }
  return const [];
}

class _DocRef implements DocumentReference<Map<String, dynamic>> {
  final _MountFakeFirestore db;
  @override
  final String path;
  @override
  final String id;

  _DocRef(this.db, this.path) : id = path.split('/').last;

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      db.watchDocPath(path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ColRef implements CollectionReference<Map<String, dynamic>> {
  final _MountFakeFirestore db;
  @override
  final String path;

  _ColRef(this.db, this.path);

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
      db.watchCollectionPath(path);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _mountAndSignIn(
  WidgetTester tester,
  _MountFakeFirestore db,
  _FakeAuth auth,
  Locale locale,
) async {
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [adminRepositoryProvider.overrideWithValue(AdminRepository(db, auth))],
      child: MaterialApp(
        locale: locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: buildTheme(locale),
        home: const AdminPage(),
      ),
    ),
  );
  await tester.pump();
  auth.emitSignedOut();
  await tester.pump();
  await tester.pump();
  await tester.enterText(find.byKey(const ValueKey('login-email')), 'owner@church.org');
  await tester.enterText(find.byKey(const ValueKey('login-password')), 'secret123');
  await tester.tap(find.byKey(const ValueKey('login-submit')));
  await tester.pump();
  await tester.pump();
}

Future<void> _verifySlowStreamsFlow(WidgetTester tester, {required Size size, required Locale locale}) async {
  _setViewport(tester, size);
  final db = _MountFakeFirestore(_StreamMode.slow);
  final auth = _FakeAuth();
  addTearDown(db.dispose);
  addTearDown(auth.dispose);

  await _mountAndSignIn(tester, db, auth, locale);
  final beforeResolve = {
    'dashboard': find.byType(AdminDashboard).evaluate().length,
    'overview': find.byType(OverviewScreen).evaluate().length,
    'title': find.byKey(const Key('screen-title')).evaluate().length,
    'skeleton': find.byKey(const ValueKey('overview-loading-skeleton')).evaluate().length,
    'attentionLoading': find.byKey(const ValueKey('attention-loading')).evaluate().length,
    'err': tester.takeException(),
  };

  db.emitAllSlowData();
  await tester.pump();
  await tester.pump();

  final foundTasks = _allTaskKeys.where((k) => find.byKey(ValueKey(k)).evaluate().length == 1).length;
  final expectedCols = adminCollections.map((c) => c.name).toSet().length + 1;
  expect(
    {
      'before': beforeResolve,
      'skeletonGone': find.byKey(const ValueKey('overview-loading-skeleton')).evaluate().isEmpty,
      'tasks': foundTasks,
      'liveBadge': find.byKey(const ValueKey('task-live-badge')).evaluate().length,
      'alertsBadge': find.byKey(const ValueKey('task-alerts-badge')).evaluate().length,
      'bannerBadge': find.byKey(const ValueKey('task-banner-badge')).evaluate().length,
      'inboxBadge': find.byKey(const ValueKey('task-inbox-badge')).evaluate().length,
      'summaryCard': find.byKey(const ValueKey('sections-summary')).evaluate().length,
      'featuresWatches': db.docWatches.where((p) => p == 'settings/features').length,
      'colWatches': db.colWatches.length,
      'afterErr': tester.takeException(),
    },
    {
      'before': {'dashboard': 1, 'overview': 1, 'title': 1, 'skeleton': 1, 'attentionLoading': 1, 'err': null},
      'skeletonGone': true,
      'tasks': _allTaskKeys.length,
      'liveBadge': 1,
      'alertsBadge': 1,
      'bannerBadge': 1,
      'inboxBadge': 1,
      'summaryCard': 1,
      'featuresWatches': 1,
      'colWatches': expectedCols,
      'afterErr': null,
    },
  );
}

Future<void> _verifyImmediateDataFlow(WidgetTester tester, _StreamMode mode) async {
  _setViewport(tester, const Size(1366, 900));
  final db = _MountFakeFirestore(mode);
  final auth = _FakeAuth();
  addTearDown(db.dispose);
  addTearDown(auth.dispose);

  await _mountAndSignIn(tester, db, auth, const Locale('ar'));
  await tester.pump();

  final foundTasks = _allTaskKeys.where((k) => find.byKey(ValueKey(k)).evaluate().length == 1).length;
  expect(
    {
      'dashboard': find.byType(AdminDashboard).evaluate().length,
      'skeletonGone': find.byKey(const ValueKey('overview-loading-skeleton')).evaluate().isEmpty,
      'tasks': foundTasks,
      'liveBadge': find.byKey(const ValueKey('task-live-badge')).evaluate().length,
      'inboxBadge': find.byKey(const ValueKey('task-inbox-badge')).evaluate().length,
      'summaryCard': find.byKey(const ValueKey('sections-summary')).evaluate().length,
      'err': tester.takeException(),
    },
    {
      'dashboard': 1,
      'skeletonGone': true,
      'tasks': _allTaskKeys.length,
      'liveBadge': 1,
      'inboxBadge': 1,
      'summaryCard': 1,
      'err': null,
    },
  );
}

Future<void> _verifyInitialErrorAndRetry(WidgetTester tester, _StreamMode failMode) async {
  _setViewport(tester, const Size(390, 900));
  final db = _MountFakeFirestore(failMode);
  final auth = _FakeAuth();
  addTearDown(db.dispose);
  addTearDown(auth.dispose);

  await _mountAndSignIn(tester, db, auth, const Locale('ar'));
  await tester.pump();

  final retrySize = tester.getSize(find.byKey(const ValueKey('attention-retry')));
  final beforeRetry = {
    'skeletonGone': find.byKey(const ValueKey('overview-loading-skeleton')).evaluate().isEmpty,
    'errorCard': find.byKey(const ValueKey('attention-error')).evaluate().length,
    'retryMinTarget': retrySize.width >= 48 && retrySize.height >= 48,
    'noFalseEmpty': find.text('لا توجد تعديلات حديثة').evaluate().isEmpty,
  };

  db.mode = _StreamMode.immediate;
  await tester.tap(find.byKey(const ValueKey('attention-retry')));
  await tester.pump();
  await tester.pump();

  final foundTasks = _allTaskKeys.where((k) => find.byKey(ValueKey(k)).evaluate().length == 1).length;
  expect(
    {
      'beforeRetry': beforeRetry,
      'errorGone': find.byKey(const ValueKey('attention-error')).evaluate().isEmpty,
      'tasks': foundTasks,
      'summaryCard': find.byKey(const ValueKey('sections-summary')).evaluate().length,
      'err': tester.takeException(),
    },
    {
      'beforeRetry': {'skeletonGone': true, 'errorCard': 1, 'retryMinTarget': true, 'noFalseEmpty': true},
      'errorGone': true,
      'tasks': _allTaskKeys.length,
      'summaryCard': 1,
      'err': null,
    },
  );
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('login -> AdminPage -> Overview renders skeleton then 9 shortcuts with slow streams (390px AR RTL)',
      (t) => _verifySlowStreamsFlow(t, size: const Size(390, 900), locale: const Locale('ar')));

  testWidgets('login -> AdminPage -> Overview renders skeleton then 9 shortcuts with slow streams (1366px EN LTR)',
      (t) => _verifySlowStreamsFlow(t, size: const Size(1366, 900), locale: const Locale('en')));

  testWidgets('login -> AdminPage -> Overview paints cleanly on immediate stream data without reload',
      (t) => _verifyImmediateDataFlow(t, _StreamMode.immediate));

  testWidgets('login -> AdminPage -> Overview handles synchronous first-mount stream emissions without errors',
      (t) => _verifyImmediateDataFlow(t, _StreamMode.syncImmediate));

  testWidgets('login -> AdminPage -> Overview shows retryable error on initial read failure and recovers on Retry',
      (t) => _verifyInitialErrorAndRetry(t, _StreamMode.initialError));

  testWidgets('login -> AdminPage -> Overview surfaces retryable error when initial streams close without data',
      (t) => _verifyInitialErrorAndRetry(t, _StreamMode.emptyClose));
}
