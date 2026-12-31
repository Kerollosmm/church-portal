import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/pending_delete.dart';
import 'package:church_portal/ui/admin/season_behavior_panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

final _start = DateTime.utc(2027, 3, 1, 4);
final _end = DateTime.utc(2027, 4, 20, 22);
final _during = DateTime.utc(2027, 3, 15, 12);

/// In-memory backend that also mirrors `update('settings', 'features', ...)`
/// and `saveDoc` writes into `docs` and emits live `watchDoc` updates so
/// atomic batch delete, Undo rollback, and orphan-recovery banners can be
/// verified end-to-end.
class _LiveSeasonBackend extends TestAdminBackend {
  final Map<String, StreamController<AdminDoc?>> _docStreams = {};
  final Set<String> errorDocPaths;
  Completer<void>? saveDocsFreshGate;
  VoidCallback? beforeSaveDocsFresh;

  _LiveSeasonBackend({
    super.initialCollections,
    super.initialDocs,
    Set<String> errorDocPaths = const {},
    this.saveDocsFreshGate,
    this.beforeSaveDocsFresh,
  }) : errorDocPaths = Set<String>.from(errorDocPaths);

  void _emitCurrent(String path, StreamController<AdminDoc?> c) => Future<void>.microtask(() {
        if (c.isClosed) return;
        final d = docs[path];
        if (d != null) {
          c.add(AdminDoc(path.split('/').last, Map<String, dynamic>.from(d)));
        } else if (docs.containsKey(path)) {
          c.add(null);
        } else {
          final col = _collectionDoc(path);
          c.add(col == null ? null : AdminDoc(col.id, Map<String, dynamic>.from(col.data)));
        }
      });

  @override
  Stream<AdminDoc?> watchDoc(String path) {
    if (errorDocPaths.contains(path)) return Stream<AdminDoc?>.error(Exception('transient-network-error'));
    late final StreamController<AdminDoc?> c;
    c = _docStreams.putIfAbsent(
      path,
      () => StreamController<AdminDoc?>.broadcast(onListen: () => _emitCurrent(path, c)),
    );
    if (c.hasListener) _emitCurrent(path, c);
    return c.stream;
  }

  AdminDoc? _collectionDoc(String path) {
    final slash = path.indexOf('/');
    if (slash <= 0 || slash == path.length - 1) return null;
    final list = collections[path.substring(0, slash)];
    final id = path.substring(slash + 1);
    if (list == null) return null;
    for (final d in list) {
      if (d.id == id) return d;
    }
    return null;
  }

  void _emit(String path, Map<String, dynamic>? data) {
    final c = _docStreams[path];
    if (c == null || c.isClosed) return;
    c.add(data == null ? null : AdminDoc(path.split('/').last, Map<String, dynamic>.from(data)));
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    await super.update(collection, id, data);
    final path = '$collection/$id';
    if (docs.containsKey(path)) {
      docs[path] = {...docs[path]!, ...data};
      _emit(path, docs[path]);
    }
  }

  @override
  Future<void> saveDoc(String path, Map<String, dynamic> data) async {
    final base = docs[path] ?? _collectionDoc(path)?.data;
    final merged = {...?base, ...data};
    await super.saveDoc(path, merged);
    if (docs.containsKey(path) || _collectionDoc(path) == null) {
      docs[path] = merged;
    }
    _emit(path, merged);
  }

  @override
  Future<void> saveDocsFresh(
    List<String> paths,
    Map<String, Map<String, dynamic>> Function(Map<String, Map<String, dynamic>?> current) plan,
  ) async {
    if (saveDocsFreshGate != null) await saveDocsFreshGate!.future;
    beforeSaveDocsFresh?.call();
    return super.saveDocsFresh(paths, plan);
  }

  @override
  Future<void> delete(String collection, String id) async {
    await super.delete(collection, id);
    final path = '$collection/$id';
    docs.remove(path);
    _emit(path, null);
  }

  Future<void> close() async {
    for (final c in _docStreams.values) {
      await c.close();
    }
  }
}

Map<String, dynamic> _stagedPresetMap({String seasonId = 'lent27'}) => SeasonPreset(
      seasonId: seasonId,
      seasonKey: 'great_lent',
      appliedAt: DateTime.utc(2027, 2, 20),
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.hideMeetings, PresetOption.weddingOff, PresetOption.theme],
      previous: const {PresetPrev.seasonActive: false},
      isStaged: true,
    ).toMap();

Map<String, dynamic> _legacyPresetMap({String seasonId = 'lent27'}) => SeasonPreset(
      seasonId: seasonId,
      seasonKey: 'great_lent',
      appliedAt: DateTime.utc(2027, 2, 20),
      startsAt: _start,
      endsAt: _end,
      options: const [PresetOption.hideMeetings, PresetOption.weddingOff, PresetOption.heroMotionOff, PresetOption.theme],
      previous: const {
        PresetPrev.seasonActive: false,
        PresetPrev.meetings: true,
        PresetPrev.weddingBookingOff: false,
        PresetPrev.heroMotion: true,
        PresetPrev.theme: 'goldenHour',
      },
      isStaged: false,
    ).toMap();

AdminDoc _seasonDoc(String id, String nameAr, {DateTime? deletedAt}) => AdminDoc(id, {
      'key': 'great_lent',
      'nameAr': nameAr,
      'nameEn': id,
      'active': true,
      'startsAt': _start,
      'endsAt': _end,
      'deletedAt': ?deletedAt,
    });

Future<void> _pumpSeasonsList(WidgetTester tester, _LiveSeasonBackend repo) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(repo.close);
  await tester.pumpWidget(adminTestApp(
    CollectionListScreen(repo: repo, def: collectionById('seasons')!, now: () => _during),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();
}

Future<void> _deleteLentAndConfirm(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('delete-lent27')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('confirm-ok')));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  _registerDeleteAndUndoTests();
  _registerUndoGuardTests();
  _registerDeleteRaceAndResetTests();
  _registerTrashAndPurgeTests();
  _registerWorkspaceAndRecoveryTests();
  _registerDocEditorStreamErrorTest();
}

void _registerDeleteAndUndoTests() {
  testWidgets('single season delete clears staged preset atomically and Undo restores both', (tester) async {
    final repo = _LiveSeasonBackend(
      initialCollections: {'seasons': [_seasonDoc('lent27', 'الصوم الكبير')]},
      initialDocs: {'settings/features': {'seasonPreset': _stagedPresetMap()}},
    );
    await _pumpSeasonsList(tester, repo);

    await tester.tap(find.byKey(const ValueKey('delete-lent27')));
    await tester.pumpAndSettle();
    expect(find.textContaining('سيمسح أيضًا إعدادات الموقع العامة'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    expect(
      (
        repo.docs['settings/features']?['seasonPreset'],
        repo.collections['seasons']!.first.data['deletedAt'] != null,
      ),
      (null, true),
    );

    await tester.tap(find.text('تراجع'));
    await tester.pumpAndSettle();

    final restored = FeatureSettings.fromMap(repo.docs['settings/features']);
    expect(
      (restored.seasonPreset?.seasonId, repo.collections['seasons']!.first.data['deletedAt']),
      ('lent27', null),
    );
  });

  testWidgets('single season delete restores legacy switches and Undo puts legacy state back', (tester) async {
    final repo = _LiveSeasonBackend(
      initialCollections: {'seasons': [_seasonDoc('lent27', 'الصوم الكبير')]},
      initialDocs: {
        'settings/features': {
          'sections': {'meetings': false},
          'heroMotion': false,
          'weddingBookingOff': true,
          'theme': ThemePresets.fasting,
          'seasonPreset': _legacyPresetMap(),
        },
      },
    );
    await _pumpSeasonsList(tester, repo);

    await tester.tap(find.byKey(const ValueKey('delete-lent27')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    final cleared = FeatureSettings.fromMap(repo.docs['settings/features']);
    expect(
      (cleared.seasonPreset, cleared.enabled(Sections.meetings), cleared.heroMotion, cleared.weddingBookingOff, cleared.theme),
      (null, true, true, false, 'goldenHour'),
    );

    await tester.tap(find.text('تراجع'));
    await tester.pumpAndSettle();

    final undone = FeatureSettings.fromMap(repo.docs['settings/features']);
    expect(
      (undone.seasonPreset?.seasonId, undone.enabled(Sections.meetings), undone.heroMotion, undone.weddingBookingOff, undone.theme),
      ('lent27', false, false, true, ThemePresets.fasting),
    );
  });

  testWidgets('bulk season delete warns, clears owning season preset atomically, and Undo All restores', (tester) async {
    final repo = _LiveSeasonBackend(
      initialCollections: {
        'seasons': [_seasonDoc('lent27', 'الصوم الكبير'), _seasonDoc('kiahk27', 'شهر كيهك')],
      },
      initialDocs: {'settings/features': {'seasonPreset': _stagedPresetMap()}},
    );
    await _pumpSeasonsList(tester, repo);

    await tester.tap(find.byKey(const Key('admin-selectMode')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('select-lent27')));
    await tester.tap(find.byKey(const ValueKey('select-kiahk27')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('bulk-delete')));
    await tester.pumpAndSettle();

    expect(find.textContaining('أحد المواسم المحددة يملك تجهيزًا'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    expect(
      (
        repo.docs['settings/features']?['seasonPreset'],
        repo.collections['seasons']!.every((d) => d.data['deletedAt'] != null),
      ),
      (null, true),
    );

    await tester.tap(find.text('تراجع عن الكل'));
    await tester.pumpAndSettle();

    final undone = FeatureSettings.fromMap(repo.docs['settings/features']);
    expect(
      (undone.seasonPreset?.seasonId, repo.collections['seasons']!.every((d) => d.data['deletedAt'] == null)),
      ('lent27', true),
    );
  });
}

void _registerUndoGuardTests() {
  testWidgets('Undo restores deleted season without overwriting a newer preset applied during Undo window', (tester) async {
    final repo = _LiveSeasonBackend(
      initialCollections: {'seasons': [_seasonDoc('lent27', 'الصوم الكبير')]},
      initialDocs: {'settings/features': {'seasonPreset': _stagedPresetMap()}},
    );
    await _pumpSeasonsList(tester, repo);
    await _deleteLentAndConfirm(tester);

    await repo.saveDoc('settings/features', {'seasonPreset': _stagedPresetMap(seasonId: 'hw27')});
    await tester.tap(find.text('تراجع'));
    await tester.pumpAndSettle();

    final after = FeatureSettings.fromMap(repo.docs['settings/features']);
    expect(
      (repo.collections['seasons']!.first.data['deletedAt'], after.seasonPreset?.seasonId),
      (null, 'hw27'),
    );
  });

  testWidgets('Undo preserves newer feature switch edits made after legacy preset delete', (tester) async {
    final repo = _LiveSeasonBackend(
      initialCollections: {'seasons': [_seasonDoc('lent27', 'الصوم الكبير')]},
      initialDocs: {
        'settings/features': {
          'sections': {'meetings': false},
          'heroMotion': false,
          'weddingBookingOff': true,
          'theme': ThemePresets.fasting,
          'seasonPreset': _legacyPresetMap(),
        },
      },
    );
    await _pumpSeasonsList(tester, repo);
    await _deleteLentAndConfirm(tester);

    await repo.saveDoc('settings/features', {'weddingBookingOff': true});
    await tester.tap(find.text('تراجع'));
    await tester.pumpAndSettle();

    final after = FeatureSettings.fromMap(repo.docs['settings/features']);
    expect(
      (repo.collections['seasons']!.first.data['deletedAt'], after.seasonPreset, after.weddingBookingOff),
      (null, null, true),
    );
  });
}

void _registerDeleteRaceAndResetTests() {
  testWidgets('season delete transaction does not overwrite preset B applied concurrently before commit', (tester) async {
    late final _LiveSeasonBackend repo;
    var switched = false;
    repo = _LiveSeasonBackend(
      initialCollections: {'seasons': [_seasonDoc('lent27', 'الصوم الكبير')]},
      initialDocs: {'settings/features': {'seasonPreset': _stagedPresetMap()}},
      beforeSaveDocsFresh: () {
        if (switched) return;
        switched = true;
        repo.docs['settings/features'] = {'seasonPreset': _stagedPresetMap(seasonId: 'hw27')};
      },
    );
    await _pumpSeasonsList(tester, repo);
    await _deleteLentAndConfirm(tester);

    final afterDelete = FeatureSettings.fromMap(repo.docs['settings/features']);
    expect(
      (repo.collections['seasons']!.first.data['deletedAt'] != null, afterDelete.seasonPreset?.seasonId),
      (true, 'hw27'),
    );

    await tester.tap(find.text('تراجع'));
    await tester.pumpAndSettle();

    final afterUndo = FeatureSettings.fromMap(repo.docs['settings/features']);
    expect(
      (repo.collections['seasons']!.first.data['deletedAt'], afterUndo.seasonPreset?.seasonId),
      (null, 'hw27'),
    );
  });

  testWidgets('orphan-clear busy flag resets when repo changes while cleanup is in-flight', (tester) async {
    final gate = Completer<void>();
    final repo1 = _LiveSeasonBackend(
      initialCollections: {'seasons': const []},
      initialDocs: {'settings/features': {'seasonPreset': _stagedPresetMap()}},
      saveDocsFreshGate: gate,
    );
    final repo2 = _LiveSeasonBackend(
      initialCollections: {'seasons': const []},
      initialDocs: {'settings/features': {'seasonPreset': _stagedPresetMap(seasonId: 'old27')}},
    );
    addTearDown(repo2.close);
    await _pumpSeasonsList(tester, repo1);

    await tester.tap(find.byKey(const Key('clear-orphaned-season-preset')));
    await tester.pump();

    await tester.pumpWidget(adminTestApp(
      CollectionListScreen(repo: repo2, def: collectionById('seasons')!, now: () => _during),
      locale: const Locale('ar'),
    ));
    gate.complete();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('clear-orphaned-season-preset')));
    await tester.pumpAndSettle();

    expect(
      (
        repo2.docs['settings/features']?['seasonPreset'],
        find.byKey(const Key('orphaned-season-preset-banner')).evaluate().isEmpty,
      ),
      (null, true),
    );
  });
}

void _registerTrashAndPurgeTests() {
  testWidgets('permanent Trash delete warns and clears orphaned seasonPreset before deleting doc', (tester) async {
    final repo = _LiveSeasonBackend(
      initialCollections: {
        'seasons': [_seasonDoc('lent27', 'الصوم الكبير', deletedAt: DateTime.utc(2027, 3, 10))],
      },
      initialDocs: {'settings/features': {'seasonPreset': _stagedPresetMap()}},
    );
    await _pumpSeasonsList(tester, repo);

    await tester.tap(find.byKey(const ValueKey('filter-deleted')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('permDelete-seasons-lent27')));
    await tester.pumpAndSettle();

    expect(find.textContaining('هذا الموسم المحذوف ما زال يملك تجهيزًا'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pumpAndSettle();

    final effective = FeatureSettings.fromMap(repo.docs['settings/features']).effectiveAt(_during);
    expect(
      (repo.deletedIds.contains('seasons/lent27'), effective.seasonPreset, effective.enabled(Sections.meetings), effective.weddingBookingOff),
      (true, null, true, false),
    );
  });

  test('purgeExpiredSoftDeletes clears seasonPreset before hard-deleting expired trashed season', () async {
    final expiredAt = DateTime.utc(2027, 1, 1);
    final doc = _seasonDoc('lent27', 'الصوم الكبير', deletedAt: expiredAt);
    final repo = _LiveSeasonBackend(
      initialCollections: {'seasons': [doc]},
      initialDocs: {'settings/features': {'seasonPreset': _stagedPresetMap()}},
    );
    addTearDown(repo.close);

    await purgeExpiredSoftDeletes(
      repo,
      collectionById('seasons')!,
      [doc],
      clock: () => DateTime.utc(2027, 3, 15),
    );

    final after = FeatureSettings.fromMap(repo.docs['settings/features']).effectiveAt(_during);
    expect(
      (repo.deletedIds.contains('seasons/lent27'), after.seasonPreset, after.enabled(Sections.meetings)),
      (true, null, true),
    );
  });
}

void _registerWorkspaceAndRecoveryTests() {
  test('commitSeasonWorkspaceSave replaces missing or soft-deleted orphan without recreating old doc', () async {
    final replacement = Season(
      id: 'hw27',
      key: 'holy_week',
      nameAr: 'أسبوع الآلام',
      nameEn: 'Holy Week',
      startsAt: DateTime.utc(2027, 4, 25, 4),
      endsAt: DateTime.utc(2027, 5, 1, 22),
      active: true,
      replacesRegular: false,
    );
    const req = PresetRequest(options: {PresetOption.hideMeetings, PresetOption.weddingOff, PresetOption.theme});

    // Case 1: Missing owner (pre-fix Trash purge) with staged preset.
    final repoMissing = _LiveSeasonBackend(
      initialDocs: {'settings/features': {'seasonPreset': _stagedPresetMap()}},
    );
    addTearDown(repoMissing.close);
    final resMissing = await commitSeasonWorkspaceSave(
      repoMissing,
      replacement,
      req,
      seasonPayload: const {'nameAr': 'أسبوع الآلام', 'active': true},
      now: _during,
    );
    expect(
      (
        resMissing.blockedByOtherPreset,
        FeatureSettings.fromMap(repoMissing.docs['settings/features']).seasonPreset?.seasonId,
        repoMissing.savedPaths.contains('seasons/lent27'),
      ),
      (false, 'hw27', false),
    );

    // Case 2: Soft-deleted owner with legacy preset.
    final repoDeleted = _LiveSeasonBackend(
      initialCollections: {'seasons': [_seasonDoc('lent27', 'الصوم الكبير', deletedAt: DateTime.utc(2027, 3, 10))]},
      initialDocs: {
        'settings/features': {
          'sections': {'meetings': false},
          'heroMotion': false,
          'weddingBookingOff': true,
          'theme': ThemePresets.fasting,
          'seasonPreset': _legacyPresetMap(),
        },
      },
    );
    addTearDown(repoDeleted.close);
    final resDeleted = await commitSeasonWorkspaceSave(
      repoDeleted,
      replacement,
      req,
      seasonPayload: const {'nameAr': 'أسبوع الآلام', 'active': true},
      now: _during,
    );
    final fDeleted = FeatureSettings.fromMap(repoDeleted.docs['settings/features']);
    expect(
      (
        resDeleted.blockedByOtherPreset,
        fDeleted.seasonPreset?.seasonId,
        fDeleted.heroMotion,
        fDeleted.weddingBookingOff,
        repoDeleted.savedPaths.contains('seasons/lent27'),
      ),
      (false, 'hw27', true, false, false),
    );
  });

  test('clearOrphanedSeasonPreset clears only missing/soft-deleted owners and ignores live seasons', () async {
    final liveRepo = _LiveSeasonBackend(
      initialCollections: {'seasons': [_seasonDoc('lent27', 'الصوم الكبير')]},
      initialDocs: {'settings/features': {'seasonPreset': _stagedPresetMap()}},
    );
    addTearDown(liveRepo.close);
    expect(await clearOrphanedSeasonPreset(liveRepo, 'lent27'), isFalse);
    expect(liveRepo.savedPaths, isEmpty);

    final orphanRepo = _LiveSeasonBackend(
      initialDocs: {'settings/features': {'seasonPreset': _stagedPresetMap()}},
    );
    addTearDown(orphanRepo.close);
    expect(await clearOrphanedSeasonPreset(orphanRepo, 'lent27'), isTrue);
    expect(
      (orphanRepo.docs['settings/features']?['seasonPreset'], orphanRepo.savedPaths.contains('seasons/lent27')),
      (null, false),
    );
  });

  testWidgets('1-tap orphan recovery banner clears orphaned preset in /admin Seasons', (tester) async {
    final repo = _LiveSeasonBackend(
      initialCollections: {'seasons': const []},
      initialDocs: {'settings/features': {'seasonPreset': _stagedPresetMap()}},
    );
    await _pumpSeasonsList(tester, repo);

    expect(find.byKey(const Key('orphaned-season-preset-banner')), findsOneWidget);
    await tester.tap(find.byKey(const Key('clear-orphaned-season-preset')));
    await tester.pumpAndSettle();

    expect(repo.docs['settings/features']?['seasonPreset'], isNull);
    expect(find.byKey(const Key('orphaned-season-preset-banner')), findsNothing);
  });

  testWidgets('SeasonBehaviorPanel shows 1-tap orphan recovery banner when otherPresetOrphaned is true', (tester) async {
    var tapped = false;
    final pdfCtrl = TextEditingController();
    final liveCtrl = TextEditingController();
    addTearDown(pdfCtrl.dispose);
    addTearDown(liveCtrl.dispose);

    await tester.pumpWidget(adminTestApp(
      Scaffold(
        body: SingleChildScrollView(
          child: SeasonBehaviorPanel(
            config: SeasonBehaviorConfig(
              seasonKey: 'holy_week',
              seasonId: 'hw27',
              active: true,
              options: const {},
              features: FeatureSettings.fromMap({'seasonPreset': _stagedPresetMap()}),
              now: _during,
              linkedServiceCount: 1,
              pdfUrlController: pdfCtrl,
              liveUrlController: liveCtrl,
              otherPresetOrphaned: true,
            ),
            onToggle: (_, _) {},
            onClearOrphanedPreset: () => tapped = true,
          ),
        ),
      ),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('orphaned-season-preset-banner')), findsOneWidget);
    expect(find.byKey(const Key('ws-other-preset-warn')), findsNothing);
    await tester.tap(find.byKey(const Key('clear-orphaned-season-preset')));
    await tester.pumpAndSettle();
    expect(tapped, isTrue);
  });
}

void _registerDocEditorStreamErrorTest() {
  testWidgets('DocEditor guards owner watchDoc errors and lets admin retry into orphan recovery', (tester) async {
    final repo = _LiveSeasonBackend(
      initialDocs: {'settings/features': {'seasonPreset': _stagedPresetMap()}},
      errorDocPaths: const {'seasons/lent27'},
    );
    addTearDown(repo.close);
    final def = collectionById('seasons')!;
    final hw = _seasonDoc('hw27', 'أسبوع الآلام');

    await tester.pumpWidget(adminTestApp(
      DocEditor(
        title: 'أسبوع الآلام',
        fields: def.fields,
        def: def,
        docId: hw.id,
        data: hw.data,
        repo: repo,
        now: () => _during,
        onSave: (_) async {},
      ),
      locale: const Locale('ar'),
    ));
    await tester.pumpAndSettle();

    expect(
      (
        find.byKey(const Key('orphaned-season-preset-banner')).evaluate().isEmpty,
        find.byKey(const Key('ws-other-preset-warn')).evaluate().isNotEmpty,
        find.byKey(const Key('retry-other-preset-owner')).evaluate().isNotEmpty,
      ),
      (true, true, true),
    );

    repo.errorDocPaths.remove('seasons/lent27');
    final retryBtn = find.byKey(const Key('retry-other-preset-owner'));
    await tester.ensureVisible(retryBtn);
    await tester.pumpAndSettle();
    await tester.tap(retryBtn);
    await tester.pumpAndSettle();

    expect(
      (
        find.byKey(const Key('orphaned-season-preset-banner')).evaluate().isNotEmpty,
        find.byKey(const Key('ws-other-preset-warn')).evaluate().isEmpty,
      ),
      (true, true),
    );
  });
}
