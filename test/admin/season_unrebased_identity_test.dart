import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/season_schedule_templates.dart';
import 'package:church_portal/ui/admin/admin_draft_store.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _MemoryDraftStorage implements DraftKeyValueStorage {
  final Map<String, String> data = {};
  @override
  String? getItem(String key) => data[key];
  @override
  void setItem(String key, String value) => data[key] = value;
  @override
  void removeItem(String key) => data.remove(key);
  @override
  List<String> keys() => data.keys.toList();
}

final _start = DateTime.utc(2027, 4, 25, 4);
final _end = DateTime.utc(2027, 5, 1, 22);
final _now = DateTime.utc(2027, 4, 20, 10);

CollectionDef _seasonsDef() => collectionById('seasons')!;

class _RecordingSeasonBackend extends TestAdminBackend {
  final List<Map<String, Map<String, dynamic>>> atomicBatches = [];

  _RecordingSeasonBackend({super.initialCollections});

  @override
  Future<void> saveDocs(Map<String, Map<String, dynamic>> writes) async {
    atomicBatches.add({for (final e in writes.entries) e.key: Map<String, dynamic>.from(e.value)});
    await super.saveDocs(writes);
  }
}

List<AdminDoc> _fiveHolyWeekLiturgies({int year = 2027, int startDay = 25}) => [
      for (var i = 0; i < 5; i++)
        AdminDoc('l${i + 1}', {
          'type': 'praise',
          'nameAr': 'بصخة ${i + 1}',
          'seasonKey': 'holy_week',
          'date': CairoTime.at(year, 4, startDay + i),
          'start': '18:00',
          'end': '20:00',
          'placeAr': 'الكنيسة',
          'order': (i + 1) * 10,
          'visible': true,
        }),
    ];

Map<String, dynamic> _duplicatedSeasonData({DateTime? startsAt, DateTime? endsAt, String nameAr = 'أسبوع الآلام نسخة'}) => {
      'key': 'holy_week',
      'nameAr': nameAr,
      'startsAt': startsAt ?? _start,
      'endsAt': endsAt ?? _end,
      'active': false,
      'replacesRegular': true,
    };

Future<void> _tapKey(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<GlobalKey<DocEditorState>> _pumpNewSeasonEditor(
  WidgetTester tester, {
  required _RecordingSeasonBackend repo,
  required Map<String, dynamic> duplicateData,
  required List<AdminDoc> linkedServices,
  AdminDraftStore? draftStore,
}) async {
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final key = GlobalKey<DocEditorState>();
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      key: key,
      title: _seasonsDef().labelAr,
      fields: _seasonsDef().fields,
      def: _seasonsDef(),
      repo: repo,
      docId: null,
      data: null,
      newDefaults: duplicateData,
      linkedServices: linkedServices,
      draftUid: draftStore == null ? null : 'u1',
      draftStore: draftStore,
      now: () => _now,
      popOnSave: false,
      onSave: (m) => repo.update('seasons', 'fallback', m),
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();
  return key;
}

Map<String, Map<String, dynamic>> _liturgyWrites(Map<String, Map<String, dynamic>> batch) => {
      for (final e in batch.entries)
        if (e.key.startsWith('liturgies/')) e.key: e.value,
    };

Future<void> _testDuplicateSeasonEditOnePrayer(WidgetTester tester) async {
  final liturgies = _fiveHolyWeekLiturgies();
  final repo = _RecordingSeasonBackend(initialCollections: {'liturgies': liturgies});
  await _pumpNewSeasonEditor(tester, repo: repo, duplicateData: _duplicatedSeasonData(), linkedServices: liturgies);

  await tester.enterText(find.byKey(const ValueKey('sp-start-doc_l2')), '19:30');
  await tester.pumpAndSettle();
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(1));
  final writes = _liturgyWrites(repo.atomicBatches.single);
  expect((writes.keys.single, writes['liturgies/l2']?['start']), ('liturgies/l2', '19:30'));
}

Future<void> _testDuplicateSeasonAddOnePrayer(WidgetTester tester) async {
  final liturgies = _fiveHolyWeekLiturgies();
  final repo = _RecordingSeasonBackend(initialCollections: {'liturgies': liturgies});
  await _pumpNewSeasonEditor(tester, repo: repo, duplicateData: _duplicatedSeasonData(), linkedServices: liturgies);

  await _tapKey(tester, const Key('sp-add-btn'));
  final addedNameField = find.byWidgetPredicate(
    (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('sp-name-add_'),
  );
  await tester.ensureVisible(addedNameField);
  await tester.enterText(addedNameField, 'قداس إضافي');
  await tester.pumpAndSettle();
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(1));
  final writes = _liturgyWrites(repo.atomicBatches.single);
  final existingTouched = writes.keys.where((k) => liturgies.any((l) => 'liturgies/${l.id}' == k)).length;
  expect((writes.length, existingTouched, writes.values.single['nameAr']), (1, 0, 'قداس إضافي'));
}

Future<void> _testMetadataFirstSaveThenEditPrayer(WidgetTester tester) async {
  final liturgies = _fiveHolyWeekLiturgies();
  final repo = _RecordingSeasonBackend(initialCollections: {'liturgies': liturgies});
  final key = await _pumpNewSeasonEditor(
    tester,
    repo: repo,
    duplicateData: _duplicatedSeasonData(nameAr: 'أسبوع الآلام متداخل'),
    linkedServices: liturgies,
  );

  // First save persists only season metadata (0 liturgy writes).
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'أسبوع الآلام متداخل محدث');
  await tester.pumpAndSettle();
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  expect((repo.atomicBatches.length, _liturgyWrites(repo.atomicBatches.single).length, key.currentState!.dirty), (1, 0, false));

  // Second save in the same session updates only l3 in place (0 clones).
  await tester.ensureVisible(find.byKey(const ValueKey('sp-start-doc_l3')));
  await tester.enterText(find.byKey(const ValueKey('sp-start-doc_l3')), '17:30');
  await tester.pumpAndSettle();
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));
  final secondWrites = _liturgyWrites(repo.atomicBatches.last);
  expect((repo.atomicBatches.length, secondWrites.keys.single, secondWrites['liturgies/l3']?['start']), (2, 'liturgies/l3', '17:30'));
}

Future<void> _testShiftedWindowRebasedSave(WidgetTester tester) async {
  final oldYearLiturgies = _fiveHolyWeekLiturgies(year: 2026, startDay: 6);
  final repo = _RecordingSeasonBackend(initialCollections: {'liturgies': oldYearLiturgies});
  await _pumpNewSeasonEditor(
    tester,
    repo: repo,
    duplicateData: _duplicatedSeasonData(startsAt: _start, endsAt: _end, nameAr: 'أسبوع الآلام 2027'),
    linkedServices: oldYearLiturgies,
  );

  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(1));
  final writes = _liturgyWrites(repo.atomicBatches.single);
  final oldIdsTouched = writes.keys.where((k) => oldYearLiturgies.any((l) => 'liturgies/${l.id}' == k)).length;
  final allRebasedTo2027 = writes.values.every((m) => CairoTime.calendarDate(m['date'] as DateTime).year == 2027);
  expect((writes.length, oldIdsTouched, allRebasedTo2027), (5, 0, true));
}

List<SeasonPrayerDraft> _legacyDetachedRows(List<AdminDoc> liturgies) =>
    detachSeasonDrafts([for (final d in liturgies) SeasonPrayerDraft.fromDoc(d.id, d.data)]);

Future<void> _testRestoreLegacyUneditedDraftLeavesLiturgiesUnchanged(WidgetTester tester) async {
  final liturgies = _fiveHolyWeekLiturgies();
  final repo = _RecordingSeasonBackend(initialCollections: {'liturgies': liturgies});
  final store = AdminDraftStore(storage: _MemoryDraftStorage(), now: () => _now)
    ..saveDraft(
      uid: 'u1',
      collection: 'seasons',
      docId: null,
      values: _duplicatedSeasonData(nameAr: 'أسبوع الآلام من مسودة قديمة'),
      workspace: {
        'programDrafts': [for (final d in _legacyDetachedRows(liturgies)) d.toDraftMap()],
        'programManualEdit': false,
      },
    );
  await _pumpNewSeasonEditor(tester, repo: repo, duplicateData: _duplicatedSeasonData(), linkedServices: liturgies, draftStore: store);

  await _tapKey(tester, const ValueKey('draft-restore-btn'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  expect(repo.atomicBatches, hasLength(1));
  final batch = repo.atomicBatches.single;
  final seasonWrite = batch.entries.singleWhere((e) => e.key.startsWith('seasons/')).value;
  expect((_liturgyWrites(batch).length, seasonWrite['nameAr']), (0, 'أسبوع الآلام من مسودة قديمة'));
}

Future<void> _testRestoreLegacyEditedDraftReconcilesIdentities(WidgetTester tester) async {
  final liturgies = _fiveHolyWeekLiturgies();
  final repo = _RecordingSeasonBackend(initialCollections: {'liturgies': liturgies});
  final detached = _legacyDetachedRows(liturgies);
  detached[1] = detached[1].withPatch(const SeasonPrayerPatch(start: '19:30'));
  detached.add(SeasonPrayerDraft(uid: 'add_1', nameAr: 'قداس مسودة', date: CairoTime.at(2027, 4, 30), start: '20:00', order: 60));
  final store = AdminDraftStore(storage: _MemoryDraftStorage(), now: () => _now)
    ..saveDraft(
      uid: 'u1',
      collection: 'seasons',
      docId: null,
      values: _duplicatedSeasonData(),
      workspace: {
        'programDrafts': [for (final d in detached) d.toDraftMap()],
        'programManualEdit': true,
      },
    );
  await _pumpNewSeasonEditor(tester, repo: repo, duplicateData: _duplicatedSeasonData(), linkedServices: liturgies, draftStore: store);

  await _tapKey(tester, const ValueKey('draft-restore-btn'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  final writes = _liturgyWrites(repo.atomicBatches.single);
  final softDeletes = writes.values.where((m) => m['deletedAt'] != null).length;
  final created = writes.entries.singleWhere((e) => e.key != 'liturgies/l2').value;
  expect((writes.length, softDeletes, writes['liturgies/l2']?['start'], created['nameAr']), (2, 0, '19:30', 'قداس مسودة'));
}

Future<void> _testRestoreShiftedWindowDraftKeepsOldLiturgiesUntouched(WidgetTester tester) async {
  final liturgies = _fiveHolyWeekLiturgies(year: 2027, startDay: 25);
  final repo = _RecordingSeasonBackend(initialCollections: {'liturgies': liturgies});
  final start2028 = DateTime.utc(2028, 4, 15, 4);
  final end2028 = DateTime.utc(2028, 4, 21, 22);
  final rebased = rebaseSeasonDraftsToWindow(
    [for (final d in liturgies) SeasonPrayerDraft.fromDoc(d.id, d.data)],
    SeasonDateWindow(startsAt: start2028, endsAt: end2028, fallbackAnchor: _now),
  ).items;
  final store = AdminDraftStore(storage: _MemoryDraftStorage(), now: () => _now)
    ..saveDraft(
      uid: 'u1',
      collection: 'seasons',
      docId: null,
      values: _duplicatedSeasonData(startsAt: start2028, endsAt: end2028, nameAr: 'أسبوع الآلام 2028'),
      workspace: {
        'programDrafts': [for (final d in rebased) d.toDraftMap()],
        'programManualEdit': true,
      },
    );
  await _pumpNewSeasonEditor(tester, repo: repo, duplicateData: _duplicatedSeasonData(), linkedServices: liturgies, draftStore: store);

  await _tapKey(tester, const ValueKey('draft-restore-btn'));
  await _tapKey(tester, const ValueKey('unsaved-bar-save'));

  final writes = _liturgyWrites(repo.atomicBatches.single);
  final oldIdsTouched = writes.keys.where((k) => liturgies.any((l) => 'liturgies/${l.id}' == k)).length;
  final all2028 = writes.values.every((m) => CairoTime.calendarDate(m['date'] as DateTime).year == 2028);
  expect((writes.length, oldIdsTouched, all2028), (5, 0, true));
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('Unrebased new seasons preserve existing liturgy identities', () {
    testWidgets('duplicating season with 5 prayers and editing 1 updates only that liturgy with 0 creates', _testDuplicateSeasonEditOnePrayer);
    testWidgets('duplicating season with 5 prayers and adding 1 creates only the new liturgy', _testDuplicateSeasonAddOnePrayer);
    testWidgets('metadata-first save on overlapping new season then editing 1 prayer updates in place with 0 clones', _testMetadataFirstSaveThenEditPrayer);
    testWidgets('shifted future window new season creates detached rebased prayers without mutating old year liturgies', _testShiftedWindowRebasedSave);
    testWidgets('restoring pre-change detached unedited draft leaves existing liturgies unchanged', _testRestoreLegacyUneditedDraftLeavesLiturgiesUnchanged);
    testWidgets('restoring pre-change detached edited draft reconciles identities without soft-deleting or cloning', _testRestoreLegacyEditedDraftReconcilesIdentities);
    testWidgets('restoring shifted-window draft onto unrebased baseline creates new-year prayers without soft-deleting old ones', _testRestoreShiftedWindowDraftKeepsOldLiturgiesUntouched);
  });
}
