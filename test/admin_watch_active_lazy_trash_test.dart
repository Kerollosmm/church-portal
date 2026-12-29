// ignore_for_file: subtype_of_sealed_class

import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/banner_editor.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/notifications_admin.dart';
import 'package:church_portal/ui/admin/schedule_date_preview.dart';
import 'package:church_portal/ui/admin/season_preset_admin.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin/admin_test_helpers.dart';

// ---------------------------------------------------------------------------
// Recording Firestore doubles for AdminRepository.watchBounded unit test
// ---------------------------------------------------------------------------

class _FakeDocSnap implements QueryDocumentSnapshot<Map<String, dynamic>> {
  @override
  final String id;
  final Map<String, dynamic> _data;
  _FakeDocSnap(this.id, this._data);

  @override
  Map<String, dynamic> data() => Map<String, dynamic>.from(_data);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeQuerySnap implements QuerySnapshot<Map<String, dynamic>> {
  @override
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  _FakeQuerySnap(this.docs);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _QueryLog {
  final String collection;
  final List<String> wheres = [];
  final List<String> orderBys = [];
  int? limit;
  _QueryLog(this.collection);
}

class _RecordingQuery implements Query<Map<String, dynamic>> {
  final _QueryLog log;
  final List<_FakeDocSnap> docs;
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
    log.wheres.add('$field:isNull=$isNull');
    return this;
  }

  @override
  Query<Map<String, dynamic>> orderBy(Object field, {bool descending = false}) {
    log.orderBys.add('$field:${descending ? "desc" : "asc"}');
    return this;
  }

  @override
  Query<Map<String, dynamic>> limit(int limit) {
    log.limit = limit;
    return this;
  }

  @override
  Future<QuerySnapshot<Map<String, dynamic>>> get([GetOptions? options]) async {
    final slice = log.limit != null && docs.length > log.limit! ? docs.sublist(0, log.limit!) : docs;
    return _FakeQuerySnap(slice);
  }

  @override
  Stream<QuerySnapshot<Map<String, dynamic>>> snapshots({
    bool includeMetadataChanges = false,
    ListenSource source = ListenSource.defaultSource,
  }) {
    final slice = log.limit != null && docs.length > log.limit! ? docs.sublist(0, log.limit!) : docs;
    return Stream.value(_FakeQuerySnap(slice));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingCollectionRef extends _RecordingQuery implements CollectionReference<Map<String, dynamic>> {
  _RecordingCollectionRef(super.log, super.docs);
}

class _RecordingFirestore implements FirebaseFirestore {
  final List<_QueryLog> queries = [];
  final Map<String, List<_FakeDocSnap>> docsByCol = {};

  @override
  CollectionReference<Map<String, dynamic>> collection(String path) {
    final log = _QueryLog(path);
    queries.add(log);
    return _RecordingCollectionRef(log, docsByCol[path] ?? const []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DummyAuth implements FirebaseAuth {
  @override
  User? get currentUser => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// ---------------------------------------------------------------------------
// Spy AdminBackend tracking watch / watchActive / watchDeleted / watchBounded /
// getCollectionOnce / watchDoc calls.
// ---------------------------------------------------------------------------

class _SpyAdminBackend extends TestAdminBackend {
  final List<String> bareWatchCalls = [];
  final List<String> watchActiveCalls = [];
  final List<(String, int?)> watchActiveRequests = [];
  final List<String> getActiveOnceCalls = [];
  final List<(String, int)> watchDeletedCalls = [];
  final List<(String, int)> watchBoundedCalls = [];
  final List<String> getCollectionOnceCalls = [];
  final List<String> watchDocCalls = [];
  final Map<String, int> activeDeletedListeners = {};
  final Map<String, Stream<AdminDoc?>> docStreamOverrides;

  final Map<String, AdminRevision> revisions;

  _SpyAdminBackend({
    super.initialCollections,
    super.initialDocs,
    this.revisions = const {},
    this.docStreamOverrides = const {},
  });

  @override
  Future<AdminRevision?> getRevision(String collection, String docId) async =>
      revisions['${collection}__$docId'];

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    bareWatchCalls.add(collection);
    return super.watch(collection);
  }

  @override
  Stream<List<AdminDoc>> watchActive(String collection, {int limit = 200}) {
    watchActiveCalls.add(collection);
    watchActiveRequests.add((collection, limit));
    return super.watch(collection).map((docs) {
      final active = [
        for (final d in docs)
          if (d.data['deletedAt'] == null) d,
      ];
      return active.length <= limit ? active : active.sublist(0, limit);
    });
  }

  @override
  Stream<List<AdminDoc>> watchActiveAll(String collection) {
    watchActiveCalls.add(collection);
    watchActiveRequests.add((collection, null));
    return super.watch(collection).map((docs) => [
          for (final d in docs)
            if (d.data['deletedAt'] == null) d,
        ]);
  }

  @override
  Future<List<AdminDoc>> getActiveOnce(String collection) {
    getActiveOnceCalls.add(collection);
    return watchActiveAll(collection).first;
  }

  @override
  Stream<List<AdminDoc>> watchBounded(String collection, {int limit = 200}) {
    watchBoundedCalls.add((collection, limit));
    return super.watch(collection).map((docs) => docs.length <= limit ? docs : docs.sublist(0, limit));
  }

  @override
  Stream<List<AdminDoc>> watchDeleted(String collection, {int limit = 50}) {
    watchDeletedCalls.add((collection, limit));
    late final StreamController<List<AdminDoc>> ctrl;
    StreamSubscription<List<AdminDoc>>? sub;
    ctrl = StreamController<List<AdminDoc>>(
      onListen: () {
        activeDeletedListeners[collection] = (activeDeletedListeners[collection] ?? 0) + 1;
        sub = super.watch(collection).listen(
          (docs) {
            final deleted = [
              for (final d in docs)
                if (d.data['deletedAt'] != null) d,
            ];
            ctrl.add(deleted.length <= limit ? deleted : deleted.sublist(0, limit));
          },
          onError: ctrl.addError,
        );
      },
      onCancel: () {
        activeDeletedListeners[collection] = (activeDeletedListeners[collection] ?? 1) - 1;
        return sub?.cancel();
      },
    );
    return ctrl.stream;
  }

  @override
  Future<List<AdminDoc>> getCollectionOnce(String collection) {
    getCollectionOnceCalls.add(collection);
    return super.getCollectionOnce(collection);
  }

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    watchDocCalls.add(path);
    return docStreamOverrides[path] ?? super.watchDoc(path);
  }
}

void main() {
  group('AdminRepository.watchBounded', () {
    test('applies .limit(limit) with zero where/deletedAt filters and returns docs omitting deletedAt', () async {
      final fs = _RecordingFirestore();
      fs.docsByCol['admins'] = [
        _FakeDocSnap('u1', {'email': 'owner@church.org', 'role': 'owner'}),
        _FakeDocSnap('u2', {'email': 'ed@church.org', 'role': 'editor'}),
        _FakeDocSnap('u3', {'email': 'ed2@church.org', 'role': 'editor'}),
      ];
      final repo = AdminRepository(fs, _DummyAuth());
      final docs = await repo.watchBounded('admins', limit: 2).first;

      expect(fs.queries, hasLength(1));
      expect(fs.queries.single.collection, 'admins');
      expect(fs.queries.single.limit, 2);
      expect(fs.queries.single.wheres, isEmpty);
      expect(fs.queries.single.orderBys, isEmpty);
      expect(docs.map((d) => d.id), ['u1', 'u2']);
    });

    test('getActiveOnce and watchActiveAll filter deletedAt == null with no limit cap', () async {
      final fs = _RecordingFirestore();
      fs.docsByCol['liturgies'] = [
        for (var i = 0; i < 205; i++) _FakeDocSnap('l$i', {'nameAr': 'قداس $i', 'deletedAt': null}),
      ];
      final repo = AdminRepository(fs, _DummyAuth());

      final once = await repo.getActiveOnce('liturgies');
      final streamed = await repo.watchActiveAll('liturgies').first;

      expect(fs.queries, hasLength(2));
      for (final q in fs.queries) {
        expect(q.collection, 'liturgies');
        expect(q.wheres, ['deletedAt:isNull=true']);
        expect(q.limit, isNull);
      }
      expect(once, hasLength(205));
      expect(streamed, hasLength(205));
    });
  });

  group('CollectionListScreen watchActive + lazy Trash + _features.programOptions', () {
    testWidgets('subscribes via watchActive on mount with 0 watchDeleted until Trash tapped, and cancels on exit',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime.now().toUtc();
      final repo = _SpyAdminBackend(initialCollections: {
        'liturgies': [
          AdminDoc('l-active', {
            'type': 'mass',
            'nameAr': 'قداس نشط',
            'weekday': 7,
            'start': '07:00',
            'visible': true,
          }),
          AdminDoc('l-trashed', {
            'type': 'mass',
            'nameAr': 'قداس محذوف',
            'weekday': 5,
            'start': '08:00',
            'visible': false,
            'deletedAt': now.subtract(const Duration(days: 2)),
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('liturgies')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Mount uses watchActive only; Trash chip is always visible; 0 watchDeleted calls.
      expect(repo.bareWatchCalls, isEmpty);
      expect(repo.watchActiveCalls, ['liturgies']);
      expect(repo.watchDeletedCalls, isEmpty);
      expect(find.byKey(const ValueKey('filter-deleted')), findsOneWidget);
      expect(find.text('قداس نشط'), findsOneWidget);
      expect(find.text('قداس محذوف'), findsNothing);

      // Tap Trash chip -> lazily subscribes to watchDeleted('liturgies', limit: 50)
      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();

      expect(repo.watchDeletedCalls, [('liturgies', 50)]);
      expect(repo.activeDeletedListeners['liturgies'], 1);
      expect(find.byKey(const ValueKey('trash-liturgies-l-trashed')), findsOneWidget);
      expect(find.text('قداس محذوف'), findsOneWidget);

      // Switch back to All -> cancels deleted stream subscription
      await tester.tap(find.byKey(const ValueKey('filter-all')));
      await tester.pumpAndSettle();

      expect(repo.activeDeletedListeners['liturgies'], 0);
      expect(find.text('قداس نشط'), findsOneWidget);
      expect(find.text('قداس محذوف'), findsNothing);
    });

    testWidgets('_openEditorBody reuses _features.programOptions without scanning settings, and falls back to 1-doc watchDoc for soft-deleted currentCatId',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _SpyAdminBackend(
        initialDocs: {
          'settings/features': {
            'venues': ['rooftop\u001fالسطح المميز\u001fCustom Rooftop'],
            'audiences': ['seniors\u001fكبار السن\u001fSeniors'],
          },
          'categories/cat-deleted': {
            'nameAr': 'قسم محذوف قديم',
            'nameEn': 'Old Deleted Section',
            'slug': 'old-sec',
            'visible': false,
            'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 3)),
          },
        },
        initialCollections: {
          'seasons': [
            AdminDoc('s1', {
              'key': 'holy_week',
              'nameAr': 'أسبوع الآلام',
              'active': true,
            }),
          ],
          'liturgies': const [],
          'entries': [
            AdminDoc('e1', {
              'titleAr': 'عنصر مرتبط بقسم محذوف',
              'categoryId': 'cat-deleted',
              'visible': true,
            }),
          ],
          'categories': [
            AdminDoc('cat-live', {'nameAr': 'قسم نشط', 'slug': 'live-sec', 'visible': true}),
            AdminDoc('cat-deleted', {
              'nameAr': 'قسم محذوف قديم',
              'nameEn': 'Old Deleted Section',
              'slug': 'old-sec',
              'visible': false,
              'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 3)),
            }),
          ],
        },
      );

      // 1) Open seasons editor (needsProgram = true): must NOT read 'settings' collection.
      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(repo: repo, def: collectionById('seasons')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('أسبوع الآلام'));
      await tester.pumpAndSettle();

      expect(repo.bareWatchCalls, isEmpty);
      expect(repo.watchActiveCalls, isNot(contains('settings')));
      expect(repo.watchDocCalls, contains('settings/features'));
      final editor = tester.widget<DocEditor>(find.byType(DocEditor));
      expect(editor.dynamicChoices['venues']?.map((e) => e.$2), contains('السطح المميز'));
      expect(editor.dynamicChoices['audiences']?.map((e) => e.$2), contains('كبار السن'));

      // Pop the seasons editor before switching to entries screen to test 1-doc watchDoc fallback.
      Navigator.of(tester.element(find.byType(DocEditor))).pop();
      await tester.pumpAndSettle();

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(key: const ValueKey('entries-list'), repo: repo, def: collectionById('entries')!),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('عنصر مرتبط بقسم محذوف'));
      await tester.pumpAndSettle();

      expect(repo.bareWatchCalls, isEmpty);
      expect(repo.watchDocCalls, contains('categories/cat-deleted'));
      final entryEditor = tester.widget<DocEditor>(find.byType(DocEditor));
      expect(entryEditor.dynamicChoices['categories']?.map((e) => e.$1), contains('cat-deleted'));
    });
  });

  group('Admin screens migrated to watchActive / watchBounded', () {
    testWidgets('SeasonPresetScreen uses watchActive for seasons and liturgies', (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime.utc(2026, 4, 10, 10, 0);
      final repo = _SpyAdminBackend(
        initialDocs: {'settings/features': {}},
        initialCollections: {
          'seasons': [
            AdminDoc('s-live', {
              'key': 'holy_week',
              'titleAr': 'أسبوع الآلام',
              'active': true,
              'startsAt': now.subtract(const Duration(days: 1)),
              'endsAt': now.add(const Duration(days: 5)),
            }),
            AdminDoc('s-del', {
              'key': 'lent',
              'titleAr': 'موسم محذوف',
              'active': false,
              'deletedAt': now.subtract(const Duration(days: 2)),
            }),
          ],
          'liturgies': [
            AdminDoc('l1', {
              'type': 'mass',
              'nameAr': 'قداس البصخة',
              'weekday': 5,
              'start': '08:00',
              'end': '11:00',
              'seasonKey': 'holy_week',
              'visible': true,
            }),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: SeasonPresetScreen(repo: repo, now: () => now)),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(repo.bareWatchCalls, isEmpty);
      expect(repo.watchActiveCalls, contains('seasons'));

      // Open the season dropdown and verify only the active season appears (soft-deleted excluded).
      await tester.tap(find.byKey(const Key('presetSeason')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('presetSeasonItem-s-live')), findsWidgets);
      expect(find.byKey(const ValueKey('presetSeasonItem-s-del')), findsNothing);

      // Picking a season triggers _loadLiturgies via watchActive('liturgies').
      await tester.tap(find.byKey(const ValueKey('presetSeasonItem-s-live')).last);
      await tester.pump(const Duration(milliseconds: 100));
      expect(repo.bareWatchCalls, isEmpty);
      expect(repo.watchActiveCalls, contains('liturgies'));
      // Advance past the 8s liturgy listener stop timer so no pending timers remain.
      await tester.pump(const Duration(seconds: 9));
    });

    testWidgets('BannerScreen loads pages and categories via watchActive', (tester) async {
      final repo = _SpyAdminBackend(
        initialDocs: {'settings/features': {}},
        initialCollections: {
          'pages': [
            AdminDoc('p-live', {'slug': 'live-page', 'titleAr': 'صفحة نشطة', 'visible': true}),
            AdminDoc('p-del', {
              'slug': 'del-page',
              'titleAr': 'صفحة محذوفة',
              'visible': false,
              'deletedAt': DateTime.now().toUtc(),
            }),
          ],
          'categories': [
            AdminDoc('c-live', {'slug': 'live-cat', 'nameAr': 'قسم نشط', 'visible': true}),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: BannerScreen(repo: repo)),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(repo.bareWatchCalls, isEmpty);
      expect(repo.watchActiveCalls, containsAll(['pages', 'categories']));
    });

    testWidgets('showScheduleDatePreview loads liturgies and seasons via watchActive and excludes soft-deleted',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _SpyAdminBackend(
        initialDocs: {'settings/features': {}},
        initialCollections: {
          'liturgies': [
            AdminDoc('l-live', {
              'type': 'mass',
              'nameAr': 'قداس نشط للمعاينة',
              'weekday': 7,
              'start': '07:00',
              'visible': true,
            }),
            AdminDoc('l-del', {
              'type': 'mass',
              'nameAr': 'قداس محذوف للمعاينة',
              'weekday': 7,
              'start': '09:00',
              'visible': true,
              'deletedAt': DateTime.now().toUtc(),
            }),
          ],
          'seasons': [
            AdminDoc('s-live', {'key': 'lent', 'nameAr': 'الصوم الكبير', 'active': true}),
          ],
        },
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showScheduleDatePreview(ctx, repo: repo),
              child: const Text('open-preview'),
            ),
          ),
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('open-preview'));
      await tester.pumpAndSettle();

      expect(repo.bareWatchCalls, isEmpty);
      expect(repo.watchActiveCalls, containsAll(['liturgies', 'seasons']));
      expect(find.byType(ScheduleDatePreviewSheet), findsOneWidget);
      expect(find.text('قداس محذوف للمعاينة'), findsNothing);
    });

    testWidgets('AdminDashboard seasonSettings wires AdminLiturgiesScope with watchActive', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _SpyAdminBackend(
        initialDocs: {'settings/features': {}},
        initialCollections: {
          'liturgies': [
            AdminDoc('l-live', {'type': 'mass', 'nameAr': 'قداس نشط', 'weekday': 7, 'start': '07:00', 'visible': true}),
            AdminDoc('l-del', {
              'type': 'mass',
              'nameAr': 'قداس محذوف',
              'weekday': 7,
              'start': '09:00',
              'visible': true,
              'deletedAt': DateTime.now().toUtc(),
            }),
          ],
        },
      );

      await tester.pumpWidget(ProviderScope(
        child: adminTestApp(
          AdminDashboard(
            repo: repo,
            uid: 'u1',
            email: 'owner@church.org',
            role: AdminRoles.owner,
            onSignOut: () {},
            initial: 'seasonSettings',
          ),
          locale: const Locale('ar'),
        ),
      ));
      await tester.pumpAndSettle();

      final scope = tester.widget<AdminLiturgiesScope>(find.byType(AdminLiturgiesScope));
      final loaded = await scope.loadLiturgies();

      expect(repo.bareWatchCalls.where((c) => c != 'contact_messages'), isEmpty);
      expect(repo.watchActiveCalls, contains('liturgies'));
      expect(loaded.map((d) => d.id), ['l-live']);
    });

    testWidgets('NotificationsAdmin link picker uses watchActive and excludes soft-deleted docs', (tester) async {
      tester.view.physicalSize = const Size(1000, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _SpyAdminBackend(
        initialDocs: {
          'settings/features': {
            'pushSettings': {'enabled': true},
          },
        },
        initialCollections: {
          'pages': [
            AdminDoc('p-live', {'slug': 'live-p', 'titleAr': 'صفحة إشعار نشطة', 'visible': true}),
            AdminDoc('p-del', {
              'slug': 'del-p',
              'titleAr': 'صفحة إشعار محذوفة',
              'visible': false,
              'deletedAt': DateTime.now().toUtc(),
            }),
          ],
          'categories': const [],
          'liturgies': const [],
          'meetings': const [],
          'seasons': const [],
        },
      );

      await tester.pumpWidget(adminTestApp(
        Scaffold(body: NotificationsAdminSection(repo: repo, role: AdminRoles.owner)),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Open the new notification draft sheet and tap the link picker button.
      final addBtn = find.byKey(const ValueKey('addScheduledPush'));
      await tester.ensureVisible(addBtn);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();

      final pickBtn = find.byKey(const ValueKey('pick-link'));
      await tester.ensureVisible(pickBtn);
      await tester.tap(pickBtn);
      await tester.pumpAndSettle();

      expect(repo.bareWatchCalls, isEmpty);
      expect(repo.getCollectionOnceCalls, isEmpty);
      expect(repo.watchActiveCalls, containsAll(['pages', 'categories', 'liturgies', 'meetings', 'seasons']));
      expect(find.text('صفحة إشعار نشطة'), findsWidgets);
      expect(find.text('صفحة إشعار محذوفة'), findsNothing);
    });

    testWidgets('DocEditor revision revert uses watchActive for slug and liturgy checks', (tester) async {
      tester.view.physicalSize = const Size(1000, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final pagesDef = collectionById('pages')!;
      final rev = AdminRevision(
        collection: 'pages',
        docId: 'p-1',
        docPath: 'pages/p-1',
        previous: const {'slug': 'old-slug'},
        savedAt: DateTime.utc(2026, 11, 20, 8, 0),
        savedBy: 'admin@church.org',
      );
      final repo = _SpyAdminBackend(
        initialCollections: {
          'pages': [
            AdminDoc('p-1', {
              'titleAr': 'صفحة جديدة',
              'slug': 'new-slug',
              'placement': 'link',
              'showInNav': false,
              'visible': true,
              'sample': false,
              'order': 10,
              'deletedAt': null,
              'updatedAt': DateTime.utc(2026, 11, 20, 8, 0),
            }),
          ],
        },
        revisions: {'pages__p-1': rev},
      );

      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'تعديل صفحة',
          def: pagesDef,
          fields: pagesDef.fields,
          data: repo.collections['pages']!.first.data,
          docId: 'p-1',
          repo: repo,
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('editor-revert-last-save')));
      await tester.tap(find.byKey(const Key('editor-revert-last-save')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-ok')));
      await tester.pumpAndSettle();

      expect(repo.bareWatchCalls, isEmpty);
      expect(repo.watchActiveCalls, contains('pages'));
    });

    testWidgets('AdminsScreen calls watchBounded("admins") and renders docs omitting deletedAt', (tester) async {
      final repo = _SpyAdminBackend(initialCollections: {
        'admins': [
          AdminDoc('owner-1', {'email': 'owner@church.org', 'role': AdminRoles.owner}),
          AdminDoc('editor-1', {'email': 'editor@church.org', 'role': AdminRoles.editor}),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        AdminsScreen(repo: repo, selfUid: 'owner-1'),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(repo.bareWatchCalls, isEmpty);
      expect(repo.watchActiveCalls, isEmpty);
      expect(repo.watchBoundedCalls, [('admins', 200)]);
      expect(find.textContaining('owner@church.org'), findsOneWidget);
      expect(find.textContaining('editor@church.org'), findsOneWidget);
    });

    testWidgets('AdminsScreen exposes Load more when hitting 200-doc cap and reveals 201st admin', (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _SpyAdminBackend(initialCollections: {
        'admins': [
          for (var i = 0; i < 201; i++)
            AdminDoc('a-$i', {
              'email': 'admin${i.toString().padLeft(3, '0')}@church.org',
              'role': i == 0 ? AdminRoles.owner : AdminRoles.editor,
            }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        AdminsScreen(repo: repo, selfUid: 'a-0'),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(repo.watchBoundedCalls, [('admins', 200)]);
      final loadMore = find.byKey(const Key('admins-load-more'));
      await tester.scrollUntilVisible(loadMore, 2000, maxScrolls: 100, scrollable: find.byType(Scrollable).first);
      expect(loadMore, findsOneWidget);

      await tester.tap(loadMore);
      await tester.pumpAndSettle();

      expect(repo.watchBoundedCalls, [('admins', 200), ('admins', 400)]);
      expect(find.byKey(const Key('admins-load-more')), findsNothing);
    });

    testWidgets('CollectionListScreen exposes Load more for >200 active docs and >50 Trash docs', (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final now = DateTime.now().toUtc();
      final repo = _SpyAdminBackend(initialCollections: {
        'alerts': [
          for (var i = 0; i < 201; i++)
            AdminDoc('a-$i', {
              'titleAr': 'تنبيه ${i.toString().padLeft(3, '0')}',
              'visible': true,
              'order': i,
              'deletedAt': null,
            }),
          for (var i = 0; i < 51; i++)
            AdminDoc('d-$i', {
              'titleAr': 'محذوف ${i.toString().padLeft(3, '0')}',
              'visible': false,
              'order': i,
              'deletedAt': now.subtract(Duration(minutes: i)),
            }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: collectionById('alerts')!, repo: repo, isOwner: true),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Active list hits 200 cap -> Load more increases limit to 400.
      expect(repo.watchActiveRequests, [('alerts', 200)]);
      final activeLoadMore = find.byKey(const Key('collection-load-more'));
      await tester.scrollUntilVisible(
        activeLoadMore,
        2000,
        maxScrolls: 100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(activeLoadMore, findsOneWidget);
      await tester.tap(activeLoadMore);
      await tester.pumpAndSettle();
      expect(repo.watchActiveRequests, [('alerts', 200), ('alerts', 400)]);

      // Trash view hits 50 cap -> Load more increases limit to 100.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('filter-deleted')),
        -2000,
        maxScrolls: 100,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();

      expect(repo.watchDeletedCalls, [('alerts', 50)]);
      final trashLoadMore = find.byKey(const Key('trash-load-more'));
      await tester.scrollUntilVisible(
        trashLoadMore,
        2000,
        maxScrolls: 100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(trashLoadMore, findsOneWidget);
      await tester.tap(trashLoadMore);
      await tester.pumpAndSettle();
      expect(repo.watchDeletedCalls, [('alerts', 50), ('alerts', 100)]);
    });

    testWidgets('CollectionListScreen waits for initial settings/features before opening liturgy editor',
        (tester) async {
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final featuresCtrl = StreamController<AdminDoc?>.broadcast();
      addTearDown(featuresCtrl.close);
      final repo = _SpyAdminBackend(
        initialCollections: {
          'liturgies': [
            AdminDoc('l-1', {
              'type': 'mass',
              'nameAr': 'قداس متأخر',
              'weekday': 7,
              'start': '07:00',
              'visible': true,
              'deletedAt': null,
            }),
          ],
          'seasons': const [],
        },
        docStreamOverrides: {'settings/features': featuresCtrl.stream},
      );

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: collectionById('liturgies')!, repo: repo, isOwner: true),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Open editor before settings/features has emitted.
      await tester.tap(find.text('قداس متأخر'));
      await tester.pump();

      // Editor should not be open yet while waiting for settings/features.
      expect(find.byType(DocEditor), findsNothing);

      // Emit custom venue in settings/features -> editor opens with that custom venue.
      featuresCtrl.add(AdminDoc('features', {
        'venues': ['custom_chapel\u001fكنيسة مخصصة متأخرة\u001fDelayed Chapel'],
      }));
      await tester.pumpAndSettle();

      expect(find.byType(DocEditor), findsOneWidget);
      final editor = tester.widget<DocEditor>(find.byType(DocEditor));
      expect(
        editor.dynamicChoices['venues']?.any((c) => c.$1 == 'custom_chapel' && c.$2 == 'كنيسة مخصصة متأخرة'),
        isTrue,
      );
    });

    testWidgets('CollectionListScreen uses watchBounded for donations so legacy docs without deletedAt appear',
        (tester) async {
      final repo = _SpyAdminBackend(initialCollections: {
        'donations': [
          // Legacy donation doc omitting the `deletedAt` key entirely.
          AdminDoc('d-legacy', {
            'titleAr': 'تبرعات الكنيسة',
            'visible': true,
          }),
          // Soft-deleted donation doc must remain hidden from the active list.
          AdminDoc('d-deleted', {
            'titleAr': 'تبرع محذوف',
            'visible': true,
            'deletedAt': DateTime.utc(2026, 5, 1),
          }),
        ],
      });

      await tester.pumpWidget(adminTestApp(
        CollectionListScreen(def: collectionById('donations')!, repo: repo, isOwner: true),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      expect(repo.watchBoundedCalls, [('donations', 200)]);
      expect(repo.watchActiveCalls, isNot(contains('donations')));
      expect(find.text('تبرعات الكنيسة'), findsOneWidget);
      expect(find.text('تبرع محذوف'), findsNothing);
    });
  });
}
