import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/category_trash_manifest_store.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admin_test_helpers.dart';

class _CappedAdminBackend extends TestAdminBackend {
  bool failBatchWrite = false;
  final List<String> getActiveOnceCalls = [];

  _CappedAdminBackend({super.initialCollections, super.initialDocs});

  @override
  Stream<List<AdminDoc>> watchActive(String collection, {int limit = 200}) {
    return super.watch(collection).map((docs) {
      final active = [
        for (final d in docs)
          if (d.data['deletedAt'] == null) d,
      ];
      return active.length <= limit ? active : active.sublist(0, limit);
    });
  }

  @override
  Stream<List<AdminDoc>> watchDeleted(String collection, {int limit = 50}) {
    return super.watch(collection).map((docs) {
      final deleted = [
        for (final d in docs)
          if (d.data['deletedAt'] != null) d,
      ];
      return deleted.length <= limit ? deleted : deleted.sublist(0, limit);
    });
  }

  @override
  Future<List<AdminDoc>> getActiveOnce(String collection) async {
    getActiveOnceCalls.add(collection);
    final docs = collections[collection] ?? const <AdminDoc>[];
    return [
      for (final d in docs)
        if (d.data['deletedAt'] == null) d,
    ];
  }

  @override
  Future<void> batchWrite({
    Map<(String, String), Map<String, dynamic>> updates = const {},
    List<(String, String)> deletes = const [],
    bool existingOnly = false,
  }) async {
    if (failBatchWrite) throw StateError('simulated batch failure');
    await super.batchWrite(updates: updates, deletes: deletes, existingOnly: existingOnly);
  }
}

void main() {
  setUpAll(registerAdminStrings);

  final pagesDef = collectionById('pages')!;
  final categoriesDef = collectionById('categories')!;
  final alertsDef = collectionById('alerts')!;

  testWidgets(
    '_openEditorBody reads uncapped docs when >= 200 for takenSlugs/existingDocs/linkTargets/previewPageSlugs and gates canReorder',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final manyPages = [
        for (var i = 1; i <= 205; i++)
          AdminDoc('p-$i', {
            'slug': 'slug-$i',
            'titleAr': 'صفحة $i',
            'visible': true,
            'placement': PagePlacements.link,
            'order': i,
          }),
      ];
      final repo = _CappedAdminBackend(initialCollections: {'pages': manyPages});

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            CollectionListScreen(repo: repo, def: pagesDef),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // When active docs >= _activePageSize (200), reordering must be disabled.
      expect(find.byType(ReorderableListView), findsNothing);
      expect(find.textContaining('Drag to reorder'), findsNothing);

      // Opening new page editor must include uncapped slug-205, existingDocs(205), linkTargets, and previewPageSlugs.
      await tester.tap(find.byKey(Key('admin-add-${pagesDef.id}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('addPage-blank')));
      await tester.pumpAndSettle();

      final editor = tester.widget<DocEditor>(find.byType(DocEditor));
      expect(editor.takenSlugs, contains('slug-205'));
      expect(editor.existingDocs, hasLength(205));
      expect(editor.previewPageSlugs, contains('slug-205'));
      expect(editor.linkTargets.any((t) => t.$1 == '/page/slug-205'), isTrue);
    },
  );

  testWidgets('_openEditorBody populates existingDocs when editing entries from Categories screen', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final repo = _CappedAdminBackend(
      initialCollections: {
        'categories': const [
          AdminDoc('c1', {'nameAr': 'قسم', 'slug': 'sec-1', 'visible': true, 'order': 1}),
        ],
        'entries': const [
          AdminDoc('e1', {'categoryId': 'c1', 'titleAr': 'عنصر ١', 'visible': true, 'order': 1}),
          AdminDoc('e2', {'categoryId': 'c1', 'titleAr': 'عنصر ٢', 'visible': true, 'order': 2}),
        ],
      },
    );

    await tester.pumpWidget(
      ProviderScope(
        child: adminTestApp(
          CollectionListScreen(repo: repo, def: categoriesDef),
          locale: const Locale('en'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const ValueKey('entry-e1')));
    await tester.tap(find.byKey(const ValueKey('entry-e1')));
    await tester.pumpAndSettle();

    final editor = tester.widget<DocEditor>(find.byType(DocEditor));
    expect(editor.def?.name, 'entries');
    expect(editor.existingDocs.map((d) => d.id), containsAll(['e1', 'e2']));
  });

  testWidgets('_restoreFromTrash checks slug collisions beyond the 200-doc active watch cap', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final docs = [
      for (var i = 1; i <= 205; i++)
        AdminDoc('p-$i', {
          'slug': 'slug-$i',
          'titleAr': 'صفحة $i',
          'visible': true,
          'placement': PagePlacements.link,
          'order': i,
        }),
      AdminDoc('p-trash', {
        'slug': 'slug-205',
        'titleAr': 'محذوفة',
        'visible': false,
        'placement': PagePlacements.link,
        'deletedAt': DateTime.utc(2026, 12, 20),
      }),
    ];
    final repo = _CappedAdminBackend(initialCollections: {'pages': docs});

    await tester.pumpWidget(
      ProviderScope(
        child: adminTestApp(
          CollectionListScreen(repo: repo, def: pagesDef, now: () => DateTime.utc(2026, 12, 25)),
          locale: const Locale('en'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('filter-deleted')));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const ValueKey('restore-pages-p-trash')));
    await tester.tap(find.byKey(const ValueKey('restore-pages-p-trash')));
    await tester.pumpAndSettle();

    expect(find.text(adminStrings['restoreSlugCollisionTitle']![1]), findsOneWidget);
  });

  testWidgets(
    'categories screen gates canReorder on !canLoadMoreCategories and hides disabled built-in route open button',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final cappedRepo = _CappedAdminBackend(
        initialCollections: {
          'categories': const [
            AdminDoc('c1', {'nameAr': 'قسم ١', 'slug': 'sec-1', 'visible': true, 'order': 1}),
            AdminDoc('c2', {'nameAr': 'قسم ٢', 'slug': 'sec-2', 'visible': true, 'order': 2}),
          ],
          'entries': [
            for (var i = 1; i <= 200; i++)
              AdminDoc('e-$i', {'categoryId': 'c1', 'titleAr': 'عنصر $i', 'visible': true, 'order': i}),
          ],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            CollectionListScreen(repo: cappedRepo, def: categoriesDef),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ReorderableListView), findsNothing);

      final builtInRepo = _CappedAdminBackend(
        initialDocs: const {
          'settings/features': {
            'sections': {'meetings': false, 'activities': true},
          },
        },
        initialCollections: {
          'categories': const [
            AdminDoc('c1', {'nameAr': 'قسم ١', 'slug': 'sec-1', 'visible': true, 'order': 1}),
          ],
          'pages': const [
            AdminDoc('p-m', {
              'slug': 'm-page',
              'titleAr': 'صفحة اجتماعات',
              'placement': PagePlacements.section,
              'categoryId': BuiltInSections.meetings,
              'visible': true,
              'order': 1,
            }),
            AdminDoc('p-a', {
              'slug': 'a-page',
              'titleAr': 'صفحة أنشطة',
              'placement': PagePlacements.section,
              'categoryId': BuiltInSections.activities,
              'visible': true,
              'order': 2,
            }),
          ],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: adminTestApp(
            CollectionListScreen(repo: builtInRepo, def: categoriesDef),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.byKey(const ValueKey('builtin_meetings')), 300, scrollable: scrollable);
      expect(find.byKey(const ValueKey('openItem-builtin_meetings')), findsNothing);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('builtin_activities')), 300, scrollable: scrollable);
      expect(find.byKey(const ValueKey('openItem-builtin_activities')), findsOneWidget);
    },
  );

  testWidgets('_softDeleteCategories does not persist manifest or leak pending recovery on batch failure', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final repo = _CappedAdminBackend(
      initialCollections: {
        'categories': const [
          AdminDoc('c1', {'nameAr': 'قسم اختبار', 'slug': 'test-sec', 'visible': true, 'order': 1}),
        ],
        'entries': const [
          AdminDoc('e1', {'categoryId': 'c1', 'titleAr': 'عنصر ١', 'visible': true, 'order': 1}),
        ],
      },
    )..failBatchWrite = true;

    await tester.pumpWidget(
      ProviderScope(
        child: adminTestApp(
          CollectionListScreen(repo: repo, def: categoriesDef, now: () => DateTime.utc(2026, 12, 20)),
          locale: const Locale('en'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('delete-c1')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byKey(const Key('deleteCategoryDialog')), matching: find.byType(FilledButton)),
    );
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(CategoryTrashManifestStore.storageKey), isNull);
    expect(prefs.getString(CategoryTrashManifestStore.keyForCategory('c_fail')), isNull);
  });

  testWidgets('_trashedTile and lazy purge respect injected now clock and Trash chip shows 50+ when capped', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final clockNow = DateTime.utc(2026, 1, 20);
    final singleRepo = _CappedAdminBackend(
      initialCollections: {
        'alerts': [
          AdminDoc('a-old', {
            'titleAr': 'تنبيه مجدول بالمحذوفات',
            'active': false,
            'deletedAt': DateTime.utc(2026, 1, 1),
          }),
        ],
      },
    );

    await tester.pumpWidget(
      ProviderScope(
        child: adminTestApp(
          CollectionListScreen(repo: singleRepo, def: alertsDef, now: () => clockNow),
          locale: const Locale('en'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('filter-deleted')));
    await tester.pumpAndSettle();

    // 19 days after 2026-01-01 leaves 11 day(s), and item must NOT be lazy-purged against wall clock.
    expect(find.textContaining('11 day(s) left'), findsOneWidget);
    expect(singleRepo.batchCalls, isEmpty);

    // 55 trashed items hits _deletedPageSize (50) cap -> Trash count shows "50+".
    final cappedRepo = _CappedAdminBackend(
      initialCollections: {
        'alerts': [
          for (var i = 1; i <= 55; i++)
            AdminDoc('a-$i', {
              'titleAr': 'محذوف $i',
              'active': false,
              'deletedAt': DateTime.utc(2026, 1, 19),
            }),
        ],
      },
    );

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        child: adminTestApp(
          CollectionListScreen(repo: cappedRepo, def: alertsDef, now: () => clockNow),
          locale: const Locale('en'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('filter-deleted')));
    await tester.pumpAndSettle();

    expect(find.text(adminStrings['filter_deleted_count']![1].replaceAll('{n}', '50+')), findsOneWidget);
  });

  testWidgets('holds per-category action lock throughout initial and retried child recovery', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1280, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final deletedAt = DateTime.now().toUtc().subtract(const Duration(hours: 2));
    final initialStarted = Completer<void>();
    final initialGate = Completer<void>();
    final retryStarted = Completer<void>();
    final retryGate = Completer<void>();
    var failChildEntries = true;
    final repo = _RecoveryGateBackend(
      initialCollections: {
        'categories': [
          AdminDoc('c1', {
            'nameAr': 'قسم محذوف',
            'slug': 'sec-1',
            'visible': false,
            'order': 10,
            'deletedAt': deletedAt,
          }),
        ],
        'entries': [
          AdminDoc('e1', {
            'categoryId': 'c1',
            'titleAr': 'عنصر ١',
            'visible': false,
            'order': 10,
          }),
        ],
        'pages': [
          AdminDoc('p1', {
            'titleAr': 'صفحة ١',
            'slug': 'p-1',
            'placement': PagePlacements.link,
            'visible': true,
            'order': 10,
          }),
        ],
      },
      onBatchEntries: () async {
        if (failChildEntries) {
          if (!initialStarted.isCompleted) initialStarted.complete();
          await initialGate.future;
          throw StateError('entries recovery offline');
        }
        if (!retryStarted.isCompleted) retryStarted.complete();
        await retryGate.future;
      },
    );
    addTearDown(repo.dispose);
    await CategoryTrashManifestStore().save(
      'c1',
      hiddenEntryIds: const ['e1'],
      unlinkedPageIds: const ['p1'],
      deletedAt: deletedAt,
    );

    await tester.pumpWidget(
      ProviderScope(
        child: adminTestApp(
          CollectionListScreen(repo: repo, def: categoriesDef),
          locale: const Locale('en'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Open Trash and tap Restore; wait until parent is restored & child recovery is held in flight.
    await tester.tap(find.byKey(const ValueKey('filter-deleted')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('restore-categories-c1')));
    for (var i = 0; i < 20 && !initialStarted.isCompleted; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(initialStarted.isCompleted, isTrue);

    // Switching to active while initial child recovery is still in flight MUST keep delete disabled!
    await tester.tap(find.byKey(const ValueKey('filter-all')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextButton>(find.byKey(const ValueKey('delete-c1'))).onPressed,
      isNull,
    );

    initialGate.complete();
    await tester.pumpAndSettle();

    // After failed initial child recovery, c1 shows Retry recovery and delete re-enables.
    final retryBtn = find.byKey(const ValueKey('retryCategoryRestore-c1'));
    await tester.ensureVisible(retryBtn);
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextButton>(find.byKey(const ValueKey('delete-c1'))).onPressed,
      isNotNull,
    );

    // Trigger retry recovery and hold it in flight: delete & retry buttons MUST be disabled!
    failChildEntries = false;
    await tester.tap(retryBtn);
    for (var i = 0; i < 20 && !retryStarted.isCompleted; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    expect(retryStarted.isCompleted, isTrue);
    await tester.pump();

    final delBtn = tester.widget<TextButton>(find.byKey(const ValueKey('delete-c1')));
    expect(delBtn.onPressed, isNull);
    expect(tester.widget<TextButton>(retryBtn).onPressed, isNull);

    retryGate.complete();
    await tester.pumpAndSettle();

    final delBtnAfter = tester.widget<TextButton>(find.byKey(const ValueKey('delete-c1')));
    expect(delBtnAfter.onPressed, isNotNull);
    expect(retryBtn, findsNothing);
  });
}

class _RecoveryGateBackend extends _CappedAdminBackend {
  final Future<void> Function() onBatchEntries;
  final Map<String, StreamController<List<AdminDoc>>> _liveControllers = {};

  _RecoveryGateBackend({
    required this.onBatchEntries,
    super.initialCollections,
  });

  List<AdminDoc> _snapshot(String collection) => List<AdminDoc>.of(collections[collection] ?? const <AdminDoc>[]);

  void _emit(String collection) {
    final c = _liveControllers[collection];
    if (c != null && !c.isClosed) {
      c.add(_snapshot(collection));
    }
  }

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    final controller = _liveControllers.putIfAbsent(collection, () => StreamController<List<AdminDoc>>.broadcast());
    return Stream<List<AdminDoc>>.multi((sink) {
      sink.add(_snapshot(collection));
      final sub = controller.stream.listen(sink.add, onError: sink.addError);
      sink.onCancel = sub.cancel;
    });
  }

  @override
  Stream<List<AdminDoc>> watchActive(String collection, {int limit = 200}) {
    return watch(collection).map((docs) {
      final active = [
        for (final d in docs)
          if (d.data['deletedAt'] == null) d,
      ];
      return active.length <= limit ? active : active.sublist(0, limit);
    });
  }

  @override
  Stream<List<AdminDoc>> watchDeleted(String collection, {int limit = 50}) {
    return watch(collection).map((docs) {
      final deleted = [
        for (final d in docs)
          if (d.data['deletedAt'] != null) d,
      ];
      return deleted.length <= limit ? deleted : deleted.sublist(0, limit);
    });
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    await super.update(collection, id, data);
    _emit(collection);
  }

  @override
  Future<void> batchWrite({
    Map<(String, String), Map<String, dynamic>> updates = const {},
    List<(String, String)> deletes = const [],
    bool existingOnly = false,
  }) async {
    if (updates.keys.any((k) => k.$1 == 'entries')) {
      await onBatchEntries();
    }
    await super.batchWrite(updates: updates, deletes: deletes, existingOnly: existingOnly);
    final affected = {
      for (final k in updates.keys) k.$1,
      for (final d in deletes) d.$1,
    };
    for (final col in affected) {
      _emit(col);
    }
  }

  void dispose() {
    for (final c in _liveControllers.values) {
      c.close();
    }
  }
}
