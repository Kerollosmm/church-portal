import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('liturgy overlap warning live updates', () {
    testWidgets(
      'updates live when start or end is edited or cleared after form is dirty, and stays non-blocking on save',
      _testStartEndLiveUpdatesAndSave,
    );
    testWidgets(
      'updates live when one-off date is edited or cleared after form is dirty',
      _testDateLiveUpdates,
    );
    testWidgets(
      'updates live when validFrom or validUntil is edited or cleared after form is dirty',
      _testValidityWindowLiveUpdates,
    );
    testWidgets(
      'handles field subsets omitting optional schedule fields without throwing',
      _testOptionalScheduleControllersSubset,
    );
  });
}

Future<void> _testStartEndLiveUpdatesAndSave(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final def = collectionById('liturgies')!;
  final siblings = [
    AdminDoc('l1', {
      'type': 'mass',
      'nameAr': 'القداس الأول',
      'nameEn': 'First Mass',
      'weekday': 7,
      'start': '07:00',
      'end': '09:00',
      'visible': true,
    }),
  ];

  Map<String, dynamic>? saved;
  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Liturgy',
    fields: def.fields,
    def: def,
    existingDocs: siblings,
    docId: 'l2',
    data: {
      'type': 'mass',
      'nameAr': 'القداس الثاني',
      'weekday': 7,
      'start': '10:00',
      'end': '12:00',
      'visible': true,
    },
    popOnSave: false,
    onSave: (d) async => saved = d,
  )));
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('liturgy-overlap-warning')), findsNothing);

  // Dirty the form via nameAr first so _markDirty stops calling setState.
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'القداس الثاني المعدل');
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsNothing);

  // Edit start into overlapping range [07:00, 09:00).
  await tester.enterText(find.byKey(const ValueKey('field-start')), '08:00');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsOneWidget);
  expect(find.textContaining('First Mass'), findsOneWidget);

  // Move start to adjacent non-overlapping boundary 09:00.
  await tester.enterText(find.byKey(const ValueKey('field-start')), '09:00');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsNothing);

  // Move start before sibling and test end transitions.
  await tester.enterText(find.byKey(const ValueKey('field-start')), '06:00');
  await tester.enterText(find.byKey(const ValueKey('field-end')), '06:30');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsNothing);

  await tester.enterText(find.byKey(const ValueKey('field-end')), '07:30');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsOneWidget);

  // Clear end: default duration (start + 120m => 08:00) still overlaps 07:00-09:00.
  await tester.enterText(find.byKey(const ValueKey('field-end')), '');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsOneWidget);

  // Shift start earlier so default +120m end (06:30) no longer overlaps.
  await tester.enterText(find.byKey(const ValueKey('field-start')), '04:30');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsNothing);

  // Re-introduce overlap and verify save remains non-blocking.
  await tester.enterText(find.byKey(const ValueKey('field-start')), '08:00');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsOneWidget);

  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(saved, isNotNull);
  expect(saved!['start'], '08:00');
}

Future<void> _testDateLiveUpdates(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final def = collectionById('liturgies')!;
  final siblings = [
    AdminDoc('l1', {
      'type': 'mass',
      'nameAr': 'قداس العيد',
      'nameEn': 'Feast Mass',
      'date': CairoTime.at(2027, 7, 4, 0).toUtc(), // Sunday
      'start': '07:00',
      'end': '09:00',
      'visible': true,
    }),
  ];

  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Liturgy',
    fields: def.fields,
    def: def,
    existingDocs: siblings,
    docId: 'l2',
    data: {
      'type': 'mass',
      'nameAr': 'قداس خاص',
      'weekday': 7,
      'date': CairoTime.at(2027, 7, 11, 0).toUtc(), // Next Sunday
      'start': '07:30',
      'end': '09:30',
      'visible': true,
    },
    popOnSave: false,
    onSave: (_) async {},
  )));
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('liturgy-overlap-warning')), findsNothing);

  // Dirty form first via nameAr.
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'قداس خاص ٢');
  await tester.pumpAndSettle();

  // Match sibling's one-off date -> overlap appears live.
  await tester.enterText(find.byKey(const ValueKey('field-date')), '2027-07-04');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsOneWidget);
  expect(find.textContaining('Feast Mass'), findsOneWidget);

  // Move to a different Sunday -> overlap clears live.
  await tester.enterText(find.byKey(const ValueKey('field-date')), '2027-07-18');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsNothing);

  // Clear date -> falls back to weekly Sunday (weekday: 7), overlapping 2027-07-04.
  await tester.enterText(find.byKey(const ValueKey('field-date')), '');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsOneWidget);
}

Future<void> _testValidityWindowLiveUpdates(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final def = collectionById('liturgies')!;
  final siblings = [
    AdminDoc('l1', {
      'type': 'mass',
      'nameAr': 'قداس يونيو',
      'nameEn': 'June Mass',
      'weekday': 7,
      'start': '07:00',
      'end': '09:00',
      'validFrom': CairoTime.at(2027, 6, 1, 0).toUtc(),
      'validUntil': CairoTime.at(2027, 6, 30, 0).toUtc(),
      'visible': true,
    }),
  ];

  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Liturgy',
    fields: def.fields,
    def: def,
    existingDocs: siblings,
    docId: 'l2',
    data: {
      'type': 'mass',
      'nameAr': 'قداس يوليو',
      'weekday': 7,
      'start': '08:00',
      'end': '10:00',
      'validFrom': CairoTime.at(2027, 7, 1, 0).toUtc(),
      'validUntil': CairoTime.at(2027, 7, 31, 0).toUtc(),
      'visible': true,
    },
    popOnSave: false,
    onSave: (_) async {},
  )));
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('liturgy-overlap-warning')), findsNothing);

  // Dirty form first via nameAr.
  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'قداس الصيف');
  await tester.pumpAndSettle();

  // Extend validFrom into June -> overlap appears live.
  await tester.enterText(find.byKey(const ValueKey('field-validFrom')), '2027-06-15');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsOneWidget);
  expect(find.textContaining('June Mass'), findsOneWidget);

  // Restore validFrom to July -> overlap clears live.
  await tester.enterText(find.byKey(const ValueKey('field-validFrom')), '2027-07-01');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsNothing);

  // Clear validFrom -> open-ended start overlaps June.
  await tester.enterText(find.byKey(const ValueKey('field-validFrom')), '');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsOneWidget);

  // Restrict validUntil before June -> overlap clears live.
  await tester.enterText(find.byKey(const ValueKey('field-validUntil')), '2027-05-31');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsNothing);

  // Clear validUntil -> open-ended window overlaps June again.
  await tester.enterText(find.byKey(const ValueKey('field-validUntil')), '');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsOneWidget);
}

Future<void> _testOptionalScheduleControllersSubset(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final def = collectionById('liturgies')!;
  final subsetFields = def.fields
      .where((f) => const {'type', 'nameAr', 'weekday', 'start'}.contains(f.key))
      .toList();
  final siblings = [
    AdminDoc('l1', {
      'type': 'mass',
      'nameAr': 'قداس الصباح',
      'nameEn': 'Morning Mass',
      'weekday': 7,
      'start': '07:00',
      'end': '09:00',
      'visible': true,
    }),
  ];

  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Liturgy Subset',
    fields: subsetFields,
    def: def,
    existingDocs: siblings,
    docId: 'l2',
    data: {
      'type': 'mass',
      'nameAr': 'قداس آخر',
      'weekday': 7,
      'start': '10:00',
      'visible': true,
    },
    popOnSave: false,
    onSave: (_) async {},
  )));
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('liturgy-overlap-warning')), findsNothing);

  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'قداس آخر ٢');
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const ValueKey('field-start')), '08:00');
  await tester.pump();
  expect(find.byKey(const Key('liturgy-overlap-warning')), findsOneWidget);
}
