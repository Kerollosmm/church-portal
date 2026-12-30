import 'dart:convert';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

const _saveErrorKey = Key('editor-save-error');
const _overlapKey = Key('liturgy-overlap-warning');
final _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('DocEditor banner sync', () {
    testWidgets('liturgy overlap banner updates on dirty time and date-to-date edits', _testLiturgyOverlapDirtyEdits);
    testWidgets('dateList edit clears save-error banner after validation failure', _testDateListClearsSaveError);
    testWidgets('choice and choices edits clear save-error banner including revert to initial', _testChoiceAndChoicesClearSaveError);
    testWidgets('image edits clear save-error banner while cancelled dialog keeps it', _testImageEditsClearSaveError);
    testWidgets('imageList add, reorder, and remove clear save-error banner', _testGalleryEditsClearSaveError);
    testWidgets('objectList add, subfield, reorder, and remove clear save-error banner', _testObjectListEditsClearSaveError);
  });
}

void _setupTallViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 4200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _triggerFailingSave(WidgetTester tester) async {
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsOneWidget);
}

Future<void> _testLiturgyOverlapDirtyEdits(WidgetTester tester) async {
  _setupTallViewport(tester);
  final def = collectionById('liturgies')!;
  final sibling = AdminDoc('l1', {
    'type': 'mass',
    'nameAr': 'القداس الأول',
    'nameEn': 'First Mass',
    'date': CairoTime.at(2027, 7, 4, 0).toUtc(),
    'start': '07:00',
    'end': '09:00',
    'visible': true,
  });

  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Liturgy',
    fields: def.fields,
    def: def,
    existingDocs: [sibling],
    docId: 'l2',
    data: {
      'type': 'mass',
      'nameAr': 'القداس الثاني',
      'weekday': 7,
      'date': CairoTime.at(2027, 7, 11, 0).toUtc(),
      'start': '10:00',
      'end': '12:00',
      'visible': true,
    },
    popOnSave: false,
    onSave: (_) async {},
  )));
  await tester.pumpAndSettle();
  expect(find.byKey(_overlapKey), findsNothing);

  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'القداس الثاني المعدل');
  await tester.pump();
  await tester.enterText(find.byKey(const ValueKey('field-date')), '2027-07-04');
  await tester.pump();
  expect(find.byKey(_overlapKey), findsNothing);

  await tester.enterText(find.byKey(const ValueKey('field-start')), '08:00');
  await tester.pump();
  expect(find.byKey(_overlapKey), findsOneWidget);

  await tester.enterText(find.byKey(const ValueKey('field-date')), '2027-07-18');
  await tester.pump();
  expect(find.byKey(_overlapKey), findsNothing);

  await tester.enterText(find.byKey(const ValueKey('field-date')), '2027-07-04');
  await tester.pump();
  expect(find.byKey(_overlapKey), findsOneWidget);

  await tester.enterText(find.byKey(const ValueKey('field-start')), '06:00');
  await tester.enterText(find.byKey(const ValueKey('field-end')), '06:45');
  await tester.pump();
  expect(find.byKey(_overlapKey), findsNothing);
}

Future<void> _testDateListClearsSaveError(WidgetTester tester) async {
  _setupTallViewport(tester);
  final def = collectionById('seasons')!;
  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Season',
    fields: def.fields,
    def: def,
    data: {
      'key': 'revival_moses',
      'nameAr': 'نهضة الأنبا موسى',
      'startsAt': CairoTime.at(2027, 6, 22, 0).toUtc(),
      'endsAt': CairoTime.at(2027, 7, 1, 23 * 60 + 59).toUtc(),
      'active': true,
      'replacesRegular': false,
      'replaceDates': ['2027-07-05'],
    },
    popOnSave: false,
    onSave: (_) async {},
  )));
  await tester.pumpAndSettle();

  await _triggerFailingSave(tester);

  final deleteIcon = find.descendant(
    of: find.byKey(const ValueKey('date-replaceDates-2027-07-05')),
    matching: find.byTooltip('Delete'),
  );
  await tester.tap(deleteIcon);
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsNothing);
}

Future<void> _testChoiceAndChoicesClearSaveError(WidgetTester tester) async {
  _setupTallViewport(tester);
  const fields = [
    FieldDef('category', 'الفئة', 'Category', FieldType.choice, dynamicOptions: 'cats'),
    FieldDef('kind', 'النوع', 'Kind', FieldType.choice, options: ['a', 'b']),
    FieldDef('tags', 'الوسوم', 'Tags', FieldType.choices, options: ['one', 'two']),
  ];
  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Choice Sync',
    fields: fields,
    dynamicChoices: const {'cats': [('c1', 'Cat 1'), ('c2', 'Cat 2')]},
    data: const {'category': 'c1', 'kind': 'a', 'tags': ['one']},
    popOnSave: false,
    onSave: (_) async => throw Exception('save failed'),
  )));
  await tester.pumpAndSettle();

  // Dynamic choice change -> fail save -> revert back to initial value (_computeDirty == false).
  await _selectDropdownOption(tester, 'field-category', 'Cat 2');
  await _triggerFailingSave(tester);
  await _selectDropdownOption(tester, 'field-category', 'Cat 1');
  expect(find.byKey(_saveErrorKey), findsNothing);

  // Static choice change -> fail save -> revert back to initial value (_computeDirty == false).
  await _selectDropdownOption(tester, 'field-kind', 'b');
  await _triggerFailingSave(tester);
  await _selectDropdownOption(tester, 'field-kind', 'a');
  expect(find.byKey(_saveErrorKey), findsNothing);

  // Choices chip toggle -> fail save -> revert back to initial value (_computeDirty == false).
  await tester.tap(find.byKey(const ValueKey('choice-tags-two')));
  await tester.pumpAndSettle();
  await _triggerFailingSave(tester);
  await tester.tap(find.byKey(const ValueKey('choice-tags-two')));
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsNothing);
}

Future<void> _selectDropdownOption(WidgetTester tester, String fieldKey, String optionText) async {
  await tester.tap(find.byKey(ValueKey(fieldKey)));
  await tester.pumpAndSettle();
  await tester.tap(find.text(optionText).last);
  await tester.pumpAndSettle();
}

Future<void> _testImageEditsClearSaveError(WidgetTester tester) async {
  _setupTallViewport(tester);
  const fields = [
    FieldDef('title', 'عنوان', 'Title', FieldType.text),
    FieldDef('image', 'صورة', 'Image', FieldType.image),
  ];
  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Image Sync',
    fields: fields,
    data: const {
      'title': 'Initial',
      'image': {'source': 'url', 'url': 'https://example.org/a.jpg'},
    },
    media: TestMediaRepo(),
    pickImage: () async => Uint8List.fromList([1, 2, 3, 4]),
    prepareImage: (_) async => EncodedImage(_tinyPng, 'image/png', 1, 1),
    popOnSave: false,
    onSave: (_) async => throw Exception('save failed'),
  )));
  await tester.pumpAndSettle();

  // Dirty form so onSave runs and fails.
  await tester.enterText(find.byKey(const ValueKey('field-title')), 'Edited');
  await tester.pump();

  // Cancelled URL dialog must NOT clear save error.
  await _triggerFailingSave(tester);
  await tester.tap(find.byKey(const Key('imageUrlBtn')));
  await tester.pumpAndSettle();
  await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Cancel')));
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsOneWidget);

  // Confirming URL dialog clears save error.
  await tester.tap(find.byKey(const Key('imageUrlBtn')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('imageUrlInput')), 'https://example.org/b.jpg');
  await tester.tap(find.byKey(const Key('imageUrlOk')));
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsNothing);

  // Device upload clears save error.
  await _triggerFailingSave(tester);
  await tester.tap(find.byKey(const Key('imageUploadBtn')));
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsNothing);

  // Remove image clears save error.
  await _triggerFailingSave(tester);
  await tester.tap(find.byKey(const Key('imageRemoveBtn')));
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsNothing);
}

Future<void> _testGalleryEditsClearSaveError(WidgetTester tester) async {
  _setupTallViewport(tester);
  const fields = [
    FieldDef('title', 'عنوان', 'Title', FieldType.text),
    FieldDef('gallery', 'المعرض', 'Gallery', FieldType.imageList),
  ];
  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Gallery Sync',
    fields: fields,
    data: const {
      'title': 'Initial',
      'gallery': [
        {'source': 'url', 'url': 'https://example.org/1.jpg'},
      ],
    },
    media: TestMediaRepo(),
    popOnSave: false,
    onSave: (_) async => throw Exception('save failed'),
  )));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const ValueKey('field-title')), 'Edited');
  await tester.pump();

  // Add gallery URL clears save error.
  await _triggerFailingSave(tester);
  await tester.tap(find.byKey(const Key('galleryUrlBtn')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('imageUrlInput')), 'https://example.org/2.jpg');
  await tester.tap(find.byKey(const Key('imageUrlOk')));
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsNothing);

  // Reorder gallery item clears save error.
  await _triggerFailingSave(tester);
  await tester.tap(find.byKey(const ValueKey('galleryDown-0')));
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsNothing);

  // Remove gallery item clears save error.
  await _triggerFailingSave(tester);
  await tester.tap(find.byKey(const ValueKey('galleryRemove-0')));
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsNothing);
}

Future<void> _testObjectListEditsClearSaveError(WidgetTester tester) async {
  _setupTallViewport(tester);
  const fields = [
    FieldDef('title', 'عنوان', 'Title', FieldType.text),
    FieldDef('items', 'عناصر', 'Items', FieldType.objectList, subFields: [
      FieldDef('label', 'تسمية', 'Label', FieldType.text),
      FieldDef('flag', 'مفعّل', 'Active', FieldType.boolean),
      FieldDef('mode', 'الوضع', 'Mode', FieldType.choice, options: ['x', 'y']),
    ]),
  ];
  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'ObjectList Sync',
    fields: fields,
    data: const {
      'title': 'Initial',
      'items': [
        {'label': 'One', 'flag': false, 'mode': 'x'},
      ],
    },
    popOnSave: false,
    onSave: (_) async => throw Exception('save failed'),
  )));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const ValueKey('field-title')), 'Edited');
  await tester.pump();

  // Subfield boolean toggle clears save error.
  await _triggerFailingSave(tester);
  await tester.tap(find.text('Active').first);
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsNothing);

  // Subfield choice change clears save error.
  await _triggerFailingSave(tester);
  await tester.tap(find.byType(DropdownButtonFormField<String>).first);
  await tester.pumpAndSettle();
  await tester.tap(find.text('y').last);
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsNothing);

  // Add row clears save error.
  await _triggerFailingSave(tester);
  await tester.tap(find.text('Add row'));
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsNothing);

  // Reorder row clears save error.
  await _triggerFailingSave(tester);
  await tester.tap(find.byTooltip('Move down').first);
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsNothing);

  // Remove row clears save error.
  await _triggerFailingSave(tester);
  await tester.tap(find.text('Remove').last);
  await tester.pumpAndSettle();
  expect(find.byKey(_saveErrorKey), findsNothing);
}
