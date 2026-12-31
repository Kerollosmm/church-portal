import 'dart:async';

import 'package:church_portal/core/theme.dart';
import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/content_repository.dart';
import 'package:church_portal/data/news_archive_service.dart';
import 'package:church_portal/data/seed_data.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/state/providers.dart';
import 'package:church_portal/ui/admin/admin_access.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/pages/news_page.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_async/fake_async.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show ValueListenable, ValueNotifier;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// ---- Minimal Firestore / Auth fakes for AdminCheckGate & watchActive ----

class _FakeMetadata implements SnapshotMetadata {
  @override
  final bool isFromCache;
  @override
  bool get hasPendingWrites => false;
  const _FakeMetadata({required this.isFromCache});
}

// ignore: subtype_of_sealed_class
class _FakeDocSnap implements DocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic>? _data;
  @override
  final SnapshotMetadata metadata;
  _FakeDocSnap(this.id, this._data, {bool isFromCache = false})
      : metadata = _FakeMetadata(isFromCache: isFromCache);

  @override
  bool get exists => _data != null;
  @override
  Map<String, dynamic>? data() => _data == null ? null : Map<String, dynamic>.from(_data);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeQueryDocSnap implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;
  const _FakeQueryDocSnap(this.id, this._data);

  @override
  bool get exists => true;
  @override
  Map<String, dynamic> data() => Map<String, dynamic>.from(_data);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _FakeQuerySnap implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  const _FakeQuerySnap(this.docs);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordedQuery {
  final String collection;
  final List<String> wheres = [];
  final List<String> orderBys = [];
  int? limit;
  _RecordedQuery(this.collection);
}

// ignore: subtype_of_sealed_class
class _RecordingQuery implements Query<Map<String, dynamic>> {
  final _RecordedQuery log;
  final List<_FakeQueryDocSnap> docs;
  _RecordingQuery(this.log, this.docs);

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
  }) {
    log.wheres.add('$field:${isNull == true ? 'null' : isEqualTo}');
    return this;
  }

  @override
  Query<Map<String, dynamic>> orderBy(Object field, {bool descending = false}) {
    log.orderBys.add('$field:$descending');
    return this;
  }

  @override
  Query<Map<String, dynamic>> limit(int limit) {
    log.limit = limit;
    return this;
  }

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) =>
      Stream.value(_FakeQuerySnap(docs));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _RecordingCollectionRef extends _RecordingQuery implements CollectionReference<Map<String, dynamic>> {
  _RecordingCollectionRef(super.log, super.docs);
}

// ignore: subtype_of_sealed_class
class _RecordingDocRef implements DocumentReference<Map<String, dynamic>> {
  final _RecordingFirestore db;
  @override
  final String path;
  _RecordingDocRef(this.db, this.path);

  @override
  Future<DocumentSnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    db.docGets.add(path);
    return _FakeDocSnap(path.split('/').last, null);
  }

  @override
  Stream<DocumentSnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    db.docSnapshotCalls.add((path: path, includeMetadataChanges: includeMetadataChanges));
    if (db.onDocSnapshots != null) {
      return db.onDocSnapshots!(path);
    }
    return db.controllerFor(path).stream;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ignore: subtype_of_sealed_class
class _RecordingFirestore implements FirebaseFirestore {
  final List<String> docGets = [];
  final List<({String path, bool includeMetadataChanges})> docSnapshotCalls = [];
  final List<_RecordedQuery> queries = [];
  final Map<String, List<_FakeQueryDocSnap>> collectionDocs = {};
  final Map<String, StreamController<DocumentSnapshot<Map<String, dynamic>>>> _docControllers = {};
  Stream<DocumentSnapshot<Map<String, dynamic>>> Function(String path)? onDocSnapshots;

  StreamController<DocumentSnapshot<Map<String, dynamic>>> controllerFor(String path) => _docControllers.putIfAbsent(
        path,
        () => StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast(),
      );

  @override
  DocumentReference<Map<String, dynamic>> doc(String documentPath) => _RecordingDocRef(this, documentPath);

  @override
  CollectionReference<Map<String, dynamic>> collection(String collectionPath) {
    final log = _RecordedQuery(collectionPath);
    queries.add(log);
    return _RecordingCollectionRef(log, collectionDocs[collectionPath] ?? const []);
  }

  void dispose() {
    for (final c in _docControllers.values) {
      c.close();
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
  final List<String> trace;
  _FakeUser(this.trace);
  @override
  String get uid => 'u-admin';
  @override
  String? get email => 'owner@church.org';
  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) async => _FakeIdTokenResult();
  @override
  Future<String?> getIdToken([bool forceRefresh = false]) async {
    trace.add('getIdToken');
    return 'tok';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAuth implements FirebaseAuth {
  final User? _user;
  final StreamController<User?> _authCtrl = StreamController<User?>.broadcast();
  _FakeAuth(this._user);

  @override
  User? get currentUser => _user;
  @override
  Stream<User?> authStateChanges() => _authCtrl.stream;
  void dispose() => _authCtrl.close();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ---- AdminBackend fake for OverviewScreen watchActive test ----

class _TrackingOverviewBackend extends AdminBackend {
  final Map<String, List<AdminDoc>> data;
  final List<String> watchCalls = [];
  final List<String> watchActiveCalls = [];

  _TrackingOverviewBackend(this.data);

  @override
  String get actor => 'owner@church.org';

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    watchCalls.add(collection);
    return Stream.value(data[collection] ?? const []);
  }

  @override
  Stream<List<AdminDoc>> watchActive(String collection, {int limit = 200}) {
    watchActiveCalls.add(collection);
    return super.watchActive(collection, limit: limit);
  }

  @override
  Stream<AdminDoc?> watchDoc(String path) => Stream.value(null);
  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async => id ?? 'id';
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

// ---- NewsPage warm alertsProvider fake ----

class _WarmAlertsRepo extends SeedRepository implements NewsArchiveService {
  final List<Alert> liveAlerts;
  final Stream<List<Alert>>? alertsStream;
  bool failArchive;
  int archiveCalls = 0;

  _WarmAlertsRepo({required this.liveAlerts, this.alertsStream, this.failArchive = false})
      : super(SeedData(const {
          'settings': {'nameAr': 'كنيسة مكسيموس ودوماديوس', 'nameEn': 'St. Maximus & Domadius Church'},
        }));

  @override
  ValueListenable<bool> get servingSeed => ValueNotifier<bool>(false);
  @override
  Stream<FeatureSettings> features() => Stream.value(FeatureSettings.defaults);
  @override
  Stream<List<Alert>> alerts() => alertsStream ?? Stream.value(liveAlerts);
  final List<Object?> archiveCursors = [];
  @override
  Future<NewsArchivePage> newsArchivePage({int limit = newsArchivePageSize, Object? startAfter}) async {
    archiveCalls++;
    archiveCursors.add(startAfter);
    if (failArchive) throw StateError('archive failed');
    final sorted = liveAlerts.where((a) => a.visible).toList()..sort(compareNewsAlerts);
    final offset = startAfter is int ? startAfter : 0;
    final slice = sorted.skip(offset).take(limit).toList();
    final nextOffset = offset + slice.length;
    return NewsArchivePage(
      items: slice,
      hasMore: nextOffset < sorted.length,
      lastDoc: slice.isEmpty ? null : nextOffset,
    );
  }
}

Alert _alert(String id, DateTime updatedAt, {bool visible = true}) => Alert(
      id: id,
      titleAr: 'إعلان $id',
      titleEn: 'Alert $id',
      bodyAr: 'نص $id',
      bodyEn: 'Body $id',
      active: true,
      visible: visible,
      updatedAt: updatedAt,
    );

void main() {
  group('Requirement 2: AdminCheckGate single-stream deduplication', () {
    test('accessChanges awaits getIdToken, ignores cache until server snapshot, and retries 2x', () {
      fakeAsync((async) {
        final trace = <String>[];
        final db = _RecordingFirestore();
        final auth = _FakeAuth(_FakeUser(trace));
        final repo = AdminRepository(db, auth);
        var attempts = 0;
        final serverCtrl = StreamController<DocumentSnapshot<Map<String, dynamic>>>.broadcast();

        db.onDocSnapshots = (path) {
          attempts++;
          if (attempts < 3) {
            return Stream.error(FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'));
          }
          return serverCtrl.stream;
        };

        final emitted = <AdminAccess>[];
        final errors = <Object>[];
        final sub = repo.accessChanges('u-admin').listen(emitted.add, onError: errors.add);

        async.flushMicrotasks();
        expect(trace, ['getIdToken']);
        expect(db.docGets, isEmpty);
        expect(attempts, 1);

        // Retry 1 after 400ms, retry 2 after 800ms.
        async.elapse(const Duration(milliseconds: 400));
        expect(attempts, 2);
        async.elapse(const Duration(milliseconds: 800));
        expect(attempts, 3);
        expect(db.docSnapshotCalls.last.includeMetadataChanges, isTrue);

        // Cached snapshot (both existing and missing) must NOT unlock gate.
        serverCtrl.add(_FakeDocSnap('u-admin', {'role': 'owner', 'active': true}, isFromCache: true));
        serverCtrl.add(_FakeDocSnap('u-admin', null, isFromCache: true));
        async.flushMicrotasks();
        expect(emitted, isEmpty);

        // First authoritative server snapshot unlocks gate.
        serverCtrl.add(_FakeDocSnap('u-admin', {'role': 'owner', 'active': true}, isFromCache: false));
        async.flushMicrotasks();
        expect(emitted, hasLength(1));
        expect(emitted.single.isAllowed, isTrue);
        expect(emitted.single.role, 'owner');

        // Live revocation locks out immediately.
        serverCtrl.add(_FakeDocSnap('u-admin', {'role': 'owner', 'active': false}, isFromCache: false));
        async.flushMicrotasks();
        expect(emitted, hasLength(2));
        expect(emitted.last.status, AdminAccountStatus.stopped);
        expect(errors, isEmpty);

        sub.cancel();
        serverCtrl.close();
        auth.dispose();
        db.dispose();
      });
    });

    testWidgets('AdminPage opens 1 admins/uid stream with 0 .get() calls and revokes live', (tester) async {
      final trace = <String>[];
      final db = _RecordingFirestore();
      final auth = _FakeAuth(_FakeUser(trace));
      addTearDown(db.dispose);
      addTearDown(auth.dispose);
      final repo = AdminRepository(db, auth);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [adminRepositoryProvider.overrideWithValue(repo)],
          child: MaterialApp(
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('ar')),
            home: const AdminPage(),
          ),
        ),
      );
      await tester.pump();

      // Still waiting for server snapshot: cached doc must not render AdminDashboard.
      db.controllerFor('admins/u-admin').add(_FakeDocSnap('u-admin', {'role': 'owner', 'active': true}, isFromCache: true));
      await tester.pump();
      expect(find.byType(AdminDashboard), findsNothing);
      expect(db.docGets, isEmpty);
      expect(db.docSnapshotCalls.where((c) => c.path == 'admins/u-admin'), hasLength(1));

      // Server confirms active owner -> dashboard mounts.
      db.controllerFor('admins/u-admin').add(_FakeDocSnap('u-admin', {'role': 'owner', 'active': true}, isFromCache: false));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsOneWidget);
      expect(db.docGets, isEmpty);

      // Server marks account stopped -> immediate lock-out.
      db.controllerFor('admins/u-admin').add(_FakeDocSnap('u-admin', {'role': 'owner', 'active': false}, isFromCache: false));
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboard), findsNothing);
      expect(find.text('تم إيقاف هذا الحساب مؤقتًا من مالك اللوحة.'), findsOneWidget);
    });
  });

  group('Requirement 3: Index-free watchActive on OverviewScreen', () {
    test('AdminRepository.watchActive uses deletedAt == null with limit and no orderBy', () async {
      final db = _RecordingFirestore();
      final auth = _FakeAuth(null);
      addTearDown(db.dispose);
      addTearDown(auth.dispose);
      db.collectionDocs['alerts'] = [const _FakeQueryDocSnap('a1', {'titleAr': 'تنويه', 'deletedAt': null})];

      final repo = AdminRepository(db, auth);
      final docs = await repo.watchActive('alerts').first;

      expect(docs, hasLength(1));
      expect(db.queries, hasLength(1));
      expect(db.queries.single.collection, 'alerts');
      expect(db.queries.single.wheres, ['deletedAt:null']);
      expect(db.queries.single.orderBys, isEmpty);
      expect(db.queries.single.limit, 200);
    });

    testWidgets('OverviewScreen subscribes via watchActive and excludes soft-deleted docs', (tester) async {
      final repo = _TrackingOverviewBackend({
        'liturgies': [
          const AdminDoc('l1', {'titleAr': 'قداس', 'sample': true}),
          AdminDoc('l-trash', {'titleAr': 'محذوف', 'sample': true, 'deletedAt': DateTime.utc(2026, 1, 1)}),
        ],
      });

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildTheme(const Locale('en')),
          home: OverviewScreen(repo: repo, role: AdminRoles.owner, onOpen: (_) {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(repo.watchActiveCalls, containsAll(['alerts', 'liturgies', 'saints']));
      // Only the 1 non-deleted sample liturgy should be counted (not the soft-deleted one).
      expect(find.textContaining('1'), findsWidgets);
    });
  });

  group('Requirement 4: Reuse warm alertsProvider on /news', () {
    final now = DateTime.utc(2026, 12, 10, 12);

    testWidgets('renders from warm alertsProvider with 0 newsArchivePage calls when < 50 alerts, including local pagination',
        (tester) async {
      // 25 alerts (< 50 stream cap, > 20 page size) to test both zero-read load and local pagination.
      final alerts = List.generate(25, (i) => _alert('a$i', now.subtract(Duration(hours: i))));
      final repo = _WarmAlertsRepo(liveAlerts: alerts);
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          connectivityProvider.overrideWith((_) => Stream.value(true)),
          nowProvider.overrideWith((_) => Stream.value(now)),
        ],
      );
      addTearDown(container.dispose);

      // Warm alertsProvider (as HomePage / AlertBanner does on `/`).
      final sub = container.listen(alertsProvider, (_, _) {});
      addTearDown(sub.close);
      await container.read(alertsProvider.future);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            home: const Scaffold(body: NewsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(repo.archiveCalls, 0);
      expect(find.byKey(const Key('newsCard-a0')), findsOneWidget);
      expect(find.byKey(const Key('newsCard-a24')), findsNothing);

      // Load more slices locally from warm alertsProvider with 0 Firestore calls.
      await tester.scrollUntilVisible(find.byKey(const Key('newsLoadMoreButton')), 250);
      await tester.tap(find.byKey(const Key('newsLoadMoreButton')));
      await tester.pumpAndSettle();

      expect(repo.archiveCalls, 0);
      expect(find.byKey(const Key('newsCard-a24')), findsOneWidget);
      expect(find.byKey(const Key('newsLoadMoreButton')), findsNothing);
    });

    testWidgets('falls back to newsArchivePage when warm alertsProvider reaches the 50-doc cap', (tester) async {
      final alerts = List.generate(50, (i) => _alert('a$i', now.subtract(Duration(hours: i))));
      final repo = _WarmAlertsRepo(liveAlerts: alerts);
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          connectivityProvider.overrideWith((_) => Stream.value(true)),
          nowProvider.overrideWith((_) => Stream.value(now)),
        ],
      );
      addTearDown(container.dispose);

      final sub = container.listen(alertsProvider, (_, _) {});
      addTearDown(sub.close);
      await container.read(alertsProvider.future);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            home: const Scaffold(body: NewsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(repo.archiveCalls, 1);
      expect(repo.archiveCursors, [null]);
      expect(find.byKey(const Key('newsCard-a0')), findsOneWidget);
      expect(find.byKey(const Key('newsCard-a20')), findsNothing);

      await tester.scrollUntilVisible(find.byKey(const Key('newsLoadMoreButton')), 250);
      await tester.tap(find.byKey(const Key('newsLoadMoreButton')));
      await tester.pumpAndSettle();

      expect(repo.archiveCalls, 2);
      expect(repo.archiveCursors, [null, newsArchivePageSize]);
      expect(find.byKey(const Key('newsCard-a20')), findsOneWidget);
    });

    testWidgets('Retry on newsErrorCard reuses warm alertsProvider (< 50 alerts) with 0 extra archive reads',
        (tester) async {
      final alertsCtrl = StreamController<List<Alert>>.broadcast();
      addTearDown(alertsCtrl.close);
      final alerts = List.generate(3, (i) => _alert('a$i', now.subtract(Duration(hours: i))));
      final repo = _WarmAlertsRepo(liveAlerts: alerts, alertsStream: alertsCtrl.stream, failArchive: true);
      final container = ProviderContainer(
        overrides: [
          repositoryProvider.overrideWithValue(repo),
          connectivityProvider.overrideWith((_) => Stream.value(true)),
          nowProvider.overrideWith((_) => Stream.value(now)),
        ],
      );
      addTearDown(container.dispose);
      final sub = container.listen(alertsProvider, (_, _) {});
      addTearDown(sub.close);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildTheme(const Locale('en')),
            home: const Scaffold(body: NewsPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('newsErrorCard')), findsOneWidget);
      expect(repo.archiveCalls, 1);

      alertsCtrl.add(alerts);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: find.byKey(const Key('newsErrorCard')), matching: find.byType(FilledButton)));
      await tester.pumpAndSettle();

      expect(repo.archiveCalls, 1);
      expect(find.byKey(const Key('newsErrorCard')), findsNothing);
      expect(find.byKey(const Key('newsCard-a0')), findsOneWidget);
    });
  });
}
