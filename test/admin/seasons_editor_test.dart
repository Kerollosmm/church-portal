import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('seasons editor validation, overlap warning, and key change', () {
    testWidgets(
      'shows overlap warning banner (non-blocking) and blocks duplicate active key / out-of-window replaceDates',
      _testSeasonOverlapAndValidation,
    );
    testWidgets(
      'changing an existing season key confirms affected service count and moves them in one batch',
      _testSeasonKeyChange,
    );
    testWidgets(
      'changing an existing season key rejects stale concurrent season updates without moving services',
      _testSeasonKeyChangeStaleRejected,
    );
  });
}

Future<void> _testSeasonOverlapAndValidation(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final def = collectionById('seasons')!;
  final siblings = [
    AdminDoc('ap', {
      'key': 'apostles',
      'nameAr': 'صوم الرسل',
      'nameEn': "Apostles' Fast",
      'startsAt': CairoTime.at(2027, 6, 21, 0).toUtc(),
      'endsAt': CairoTime.at(2027, 7, 11, 23 * 60 + 59).toUtc(),
      'active': true,
    }),
  ];

  await _verifySeasonOverlapSaves(tester, def, siblings);
  await _verifySeasonBlockedSave(
    tester,
    siblings,
    (
      key: const ValueKey('bad-replace'),
      data: {
        'key': 'revival_moses',
        'nameAr': 'نهضة الأنبا موسى',
        'startsAt': CairoTime.at(2027, 6, 22, 0).toUtc(),
        'endsAt': CairoTime.at(2027, 7, 1, 23 * 60 + 59).toUtc(),
        'active': true,
        'replacesRegular': false,
        'replaceDates': ['2027-07-05'],
      },
      expectedError: 'Schedule-replacement dates must fall within the season start and end dates.',
    ),
  );
  await _verifySeasonBlockedSave(
    tester,
    siblings,
    (
      key: const ValueKey('dup-key'),
      data: {
        'key': 'apostles',
        'nameAr': 'صوم الرسل ٢',
        'startsAt': CairoTime.at(2027, 7, 1, 0).toUtc(),
        'endsAt': CairoTime.at(2027, 7, 20, 23 * 60 + 59).toUtc(),
        'active': true,
      },
      expectedError: 'Another active season with the same key overlaps these dates. Turn one off or change the dates.',
    ),
  );
}

Future<void> _verifySeasonOverlapSaves(WidgetTester tester, CollectionDef def, List<AdminDoc> siblings) async {
  Map<String, dynamic>? saved;
  // Overlapping active window with different key: shows warning banner, still saves.
  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Season',
    fields: def.fields,
    def: def,
    existingDocs: siblings,
    linkedServices: [AdminDoc('rm1', {'type': 'mass', 'nameAr': 'قداس', 'seasonKey': 'revival_moses', 'date': CairoTime.at(2027, 7, 1, 0).toUtc(), 'start': '07:00'})],
    data: {
      'key': 'revival_moses',
      'nameAr': 'نهضة الأنبا موسى',
      'startsAt': CairoTime.at(2027, 6, 22, 0).toUtc(),
      'endsAt': CairoTime.at(2027, 7, 1, 23 * 60 + 59).toUtc(),
      'active': true,
      'replacesRegular': false,
      'replaceDates': ['2027-07-01'],
    },
    docId: 'rm',
    popOnSave: false,
    onSave: (d) async => saved = d,
  )));
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('season-overlap-warning')), findsOneWidget);
  expect(find.textContaining("Apostles' Fast"), findsOneWidget);

  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'نهضة الأنبا موسى ٢٠٢٧');
  await tester.pumpAndSettle();
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(saved, isNotNull);
}

Future<void> _verifySeasonBlockedSave(
  WidgetTester tester,
  List<AdminDoc> siblings,
  ({Key key, Map<String, dynamic> data, String expectedError}) spec,
) async {
  final def = collectionById('seasons')!;
  var saveCalls = 0;
  await tester.pumpWidget(adminTestApp(DocEditor(
    key: spec.key,
    title: 'Season',
    fields: def.fields,
    def: def,
    existingDocs: siblings,
    data: spec.data,
    popOnSave: false,
    onSave: (_) async => saveCalls++,
  )));
  await tester.pumpAndSettle();
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(saveCalls, 0);
  expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
  expect(find.text(spec.expectedError), findsOneWidget);
}

Future<void> _testSeasonKeyChange(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final repo = _seasonKeyChangeBackend();
  await tester.pumpWidget(adminTestApp(CollectionListScreen(repo: repo, def: collectionById('seasons')!)));
  await tester.pumpAndSettle();

  await tester.tap(find.text('صوم الرسل'));
  await tester.pumpAndSettle();

  // Change key from 'fast' to 'apostles'
  await tester.tap(find.byKey(const ValueKey('field-key')));
  await tester.pumpAndSettle();
  await tester.tap(find.textContaining('Apostles').last);
  await tester.pumpAndSettle();

  // Tap save -> confirm dialog lists 2 affected services; cancel writes nothing
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('seasonKeyChangeDialog')), findsOneWidget);
  expect(find.textContaining('2 service(s) currently reference'), findsOneWidget);

  await tester.tap(find.byKey(const Key('seasonKeyChange-cancel')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('seasonKeyChangeDialog')), findsNothing);
  expect([repo.batchCalls, repo.updates, repo.savedDocs, repo.savedPaths, repo.deletedIds], everyElement(isEmpty));

  // Save again and choose "Move services & save"
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('seasonKeyChange-move')));
  await tester.pumpAndSettle();

  expect(repo.batchCalls, isEmpty);
  expect(repo.docSaves, hasLength(4));
  final savedMap = {for (final e in repo.docSaves) e.$1: e.$2};
  expect(savedMap.keys.toSet(), {'settings/features', 'seasons/s1', 'liturgies/l1', 'liturgies/l2'});
  expect(savedMap['seasons/s1']!['key'], 'apostles');
  expect((savedMap['settings/features']!['seasonPreset'] as Map)['seasonKey'], 'apostles');
  expect(savedMap['liturgies/l1']!['seasonKey'], 'apostles');
  expect(savedMap['liturgies/l1']!.containsKey('nameAr'), isFalse);
  expect(savedMap['liturgies/l2']!['seasonKey'], 'apostles');
  expect(savedMap['liturgies/l2']!.containsKey('nameAr'), isFalse);
}

Future<void> _testSeasonKeyChangeStaleRejected(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final repo = _seasonKeyChangeBackend();
  repo.collections['seasons']!.single.data['updatedAt'] = DateTime.utc(2027, 1, 1, 10);
  await tester.pumpWidget(adminTestApp(CollectionListScreen(repo: repo, def: collectionById('seasons')!)));
  await tester.pumpAndSettle();

  await tester.tap(find.text('صوم الرسل'));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('field-key')));
  await tester.pumpAndSettle();
  await tester.tap(find.textContaining('Apostles').last);
  await tester.pumpAndSettle();

  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  // Simulate another admin modifying the season while the confirm dialog is open.
  repo.collections['seasons']!.single.data['updatedAt'] = DateTime.utc(2027, 1, 1, 11);

  await tester.tap(find.byKey(const Key('seasonKeyChange-move')));
  await tester.pumpAndSettle();

  expect(repo.docSaves, isEmpty);
  expect(repo.batchCalls, isEmpty);
  expect(find.byKey(const Key('editor-save-error')), findsOneWidget);
}

TestAdminBackend _seasonKeyChangeBackend() => TestAdminBackend(initialCollections: {
      'seasons': [
        AdminDoc('s1', {
          'key': 'fast',
          'nameAr': 'صوم الرسل',
          'nameEn': "Apostles' Fast",
          'active': true,
        }),
      ],
      'liturgies': [
        AdminDoc('l1', {'nameAr': 'قداس ١', 'seasonKey': 'fast', 'weekday': 1, 'start': '07:00'}),
        AdminDoc('l2', {'nameAr': 'قداس ٢', 'seasonKey': 'fast', 'weekday': 3, 'start': '08:00'}),
        AdminDoc('l3', {'nameAr': 'قداس ٣', 'seasonKey': 'pascha', 'weekday': 7, 'start': '08:00'}),
        AdminDoc('l4', {
          'nameAr': 'محذوف',
          'seasonKey': 'fast',
          'weekday': 5,
          'start': '08:00',
          'deletedAt': DateTime.utc(2026, 1, 1),
        }),
      ],
    });
