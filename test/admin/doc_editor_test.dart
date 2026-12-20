import 'dart:convert';

import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'admin_test_helpers.dart';

void main() {
  setUpAll(CairoTime.ensureInitialized);

  group('DocEditor widget', () {
    testWidgets('blocks save on invalid input, then saves typed + parsed values', _testInvalidBlocksThenSaves);
    testWidgets('edits an object list (church phones)', _testEditsObjectList);
    testWidgets('invalid cover link blocks the save, then removing the image saves', _testInvalidCoverRemoveSaves);
    testWidgets('an invalid cover link can be fixed from the URL dialog, then saves', _testInvalidCoverUrlDialogSaves);
    testWidgets(
      'an invalid cover link can be replaced by uploading a new image, then saves',
      _testInvalidCoverUploadReplacesSaves,
    );
    testWidgets('placement options show a one-line hint under each choice', _testPlacementHints);
    testWidgets(
      'accepts Arabic numerals, d/M/yyyy, and WhatsApp bidi marks on date, dateTime, and looseDate fields',
      _testArabicFlexibleDateFieldsSaveCanonicalValues,
    );
  });

  group('DocEditor edits', () {
    testWidgets('saving an existing doc writes only the edited field', _testExistingDocWritesOnlyEditedField);
  });
}

Future<void> _testInvalidBlocksThenSaves(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  Map<String, dynamic>? saved;
  final def = collectionById('facilities')!;
  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Add service',
    fields: def.fields,
    def: def,
    popOnSave: false,
    onSave: (d) async => saved = d,
  )));
  await tester.tap(find.byKey(const Key('editor-save')));
  await tester.pumpAndSettle();
  expect(saved, isNull);
  expect(find.text('Required'), findsWidgets);

  await tester.enterText(find.byKey(const ValueKey('field-nameAr')), 'الحضانة');
  // Primary phone sits at the top in the open basic section (P2-24);
  // order sits inside the collapsible "Advanced options" card.
  await tester.enterText(find.byKey(const ValueKey('field-phone')), '010 1234 5678');
  await tester.tap(find.byKey(const ValueKey('group-advanced')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('field-order')), 'abc'); // invalid
  await tester.tap(find.byKey(const Key('editor-save')));
  await tester.pumpAndSettle();
  expect(saved, isNull);
  await tester.enterText(find.byKey(const ValueKey('field-order')), '30');
  await tester.tap(find.byKey(const Key('editor-save')));
  await tester.pumpAndSettle();
  expect(saved, isNotNull);
  // New doc: every field, except an unset image style (ADR-023: missing =
  // section default, so a new doc does not write it).
  expect(saved!.keys, containsAll(def.fields.map((f) => f.key).where((k) => k != 'imageStyle')));
  expect(saved!.containsKey('imageStyle'), isFalse);
  expect(
    [saved!['nameAr'], saved!['phone'], saved!['order'], saved!['visible'], saved!['sample']],
    ['الحضانة', '01012345678', 30, true, false],
  );
  expect(find.text('Saved'), findsOneWidget);
}

Future<void> _testEditsObjectList(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 6000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  Map<String, dynamic>? saved;
  final phones = FieldDef('phones', 'أرقام', 'Phones', FieldType.objectList,
      subFields: churchInfoDoc.fields.firstWhere((f) => f.key == 'phones').subFields);
  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Church',
    fields: [phones],
    data: const {
      'phones': [
        {'labelAr': 'الكنيسة', 'labelEn': 'Church', 'number': '035368888', 'isMobile': false},
      ],
    },
    popOnSave: false,
    onSave: (d) async => saved = d,
  )));
  await tester.tap(find.text('Add row'));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('editor-save')));
  await tester.pumpAndSettle();
  expect(saved, isNull, reason: 'new row has a required number');
  final numberFields = find.byKey(const ValueKey('field-number'));
  expect(numberFields, findsNWidgets(2));
  await tester.enterText(find.byKey(const ValueKey('field-labelAr')).last, 'أبونا');
  await tester.enterText(numberFields.last, '01012345678');
  await tester.tap(find.byKey(const Key('editor-save')));
  await tester.pumpAndSettle();
  expect(saved!['phones'], hasLength(2));
  expect((saved!['phones'] as List).last['number'], '01012345678');
  expect(saved!.keys, ['phones']); // existing doc: only what changed
}

Future<void> _testInvalidCoverRemoveSaves(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  Map<String, dynamic>? saved;
  final def = collectionById('pages')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'صفحة تجربة',
      fields: def.fields,
      def: def,
      data: const {
        'titleAr': 'صفحة تجربة',
        'slug': 'tajriba',
        'image': {'source': 'url', 'url': 'http://example.org/cover.jpg'},
      },
      docId: 'p1',
      popOnSave: false,
      onSave: (d) async => saved = d,
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  // The bad link is shown as an error in the field, not dropped silently.
  expect(find.text('لينك الصورة مش صالح — صلّح اللينك أو امسح الصورة.'), findsOneWidget);

  await tester.tap(find.byKey(const Key('editor-save')));
  await tester.pumpAndSettle();
  expect(saved, isNull, reason: 'an invalid cover link must block the save');
  expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);

  // Tapping the error scrolls to the image field (both fixes are there).
  await tester.tap(find.byKey(const ValueKey('error-summary-image')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('imageUrlBtn')), findsOneWidget);
  expect(find.byKey(const Key('imageRemoveBtn')), findsOneWidget);

  // «امسح الصورة» unblocks the save, and the image is gone.
  await tester.tap(find.byKey(const Key('imageRemoveBtn')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('editor-save')));
  await tester.pumpAndSettle();
  expect(saved, isNotNull);
  expect(saved!['image'], isNull);
}

Future<void> _testInvalidCoverUrlDialogSaves(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  Map<String, dynamic>? saved;
  final def = collectionById('pages')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'صفحة تجربة',
      fields: def.fields,
      def: def,
      data: const {
        'titleAr': 'صفحة تجربة',
        'slug': 'tajriba',
        'image': {'source': 'url', 'url': 'http://example.org/cover.jpg'},
      },
      docId: 'p1',
      popOnSave: false,
      onSave: (d) async => saved = d,
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const Key('imageUrlBtn')));
  await tester.pumpAndSettle();
  // The bad link is offered back for editing.
  expect(find.byKey(const Key('imageUrlInput')), findsOneWidget);
  await tester.enterText(find.byKey(const Key('imageUrlInput')), 'https://example.org/cover.jpg');
  await tester.tap(find.byKey(const Key('imageUrlOk')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('editor-save')));
  await tester.pumpAndSettle();
  expect(saved, isNotNull);
  expect((saved!['image'] as Map)['url'], 'https://example.org/cover.jpg');
}

Future<void> _testInvalidCoverUploadReplacesSaves(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  Map<String, dynamic>? saved;
  final def = collectionById('pages')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'صفحة تجربة',
      fields: def.fields,
      def: def,
      data: const {
        'titleAr': 'صفحة تجربة',
        'slug': 'tajriba',
        'image': {'source': 'url', 'url': 'http://example.org/cover.jpg'},
      },
      docId: 'p1',
      popOnSave: false,
      media: TestMediaRepo(),
      pickImage: () async => Uint8List.fromList([1, 2, 3, 4]),
      // A real 1x1 PNG: the pending preview decodes these bytes.
      prepareImage: (_) async => EncodedImage(
            base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='),
            'image/png',
            1,
            1,
          ),
      onSave: (d) async => saved = d,
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  // The bad link blocks the save first.
  await tester.tap(find.byKey(const Key('editor-save')));
  await tester.pumpAndSettle();
  expect(saved, isNull);
  expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);

  // Uploading a replacement — without removing the old image first —
  // clears the error and unblocks the save (PR #86 review).
  await tester.tap(find.byKey(const Key('imageUploadBtn')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('imagePreviewPending')), findsOneWidget);
  expect(find.text('لينك الصورة مش صالح — صلّح اللينك أو امسح الصورة.'), findsNothing);
  expect(find.byKey(const Key('editor-error-summary')), findsNothing);

  await tester.tap(find.byKey(const Key('editor-save')));
  await tester.pumpAndSettle();
  expect(saved, isNotNull);
  expect((saved!['image'] as Map)['mediaId'], 'm1');
}

Future<void> _testPlacementHints(WidgetTester tester) async {
  tester.view.physicalSize = const Size(390, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final def = collectionById('pages')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'صفحة تجربة',
      fields: def.fields,
      def: def,
      data: const {'titleAr': 'صفحة تجربة', 'slug': 'tajriba'},
      popOnSave: false,
      onSave: (d) async {},
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('field-placement')));
  await tester.pumpAndSettle();
  for (final (label, hint) in const [
    ('لينك بس', 'الصفحة ليها لينك، ومش ظاهرة في القوايم.'),
    ('في القايمة', 'تظهر في قايمة الموقع.'),
    ('جوه قسم', 'تظهر جوه قسم تختاره.'),
  ]) {
    expect(find.text(label), findsWidgets);
    expect(find.text(hint), findsOneWidget);
  }
}

Future<void> _testExistingDocWritesOnlyEditedField(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  Map<String, dynamic>? saved;
  final def = collectionById('milestones')!;
  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Edit',
    fields: def.fields,
    def: def,
    data: const {'titleAr': 'قديم', 'year': 1980, 'visible': false, 'order': 1},
    docId: 'm1',
    popOnSave: false,
    onSave: (d) async => saved = d,
  )));
  await tester.tap(find.byKey(const Key('editor-save')));
  await tester.pumpAndSettle();
  expect(saved, isNull);
  expect(find.text('No changes to save'), findsOneWidget);
  await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'جديد');
  await tester.tap(find.byKey(const Key('editor-save')));
  await tester.pumpAndSettle();
  expect(saved, {'titleAr': 'جديد'}); // visible:false is not written back
}

Future<void> _testArabicFlexibleDateFieldsSaveCanonicalValues(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  Map<String, dynamic>? saved;
  const fields = [
    FieldDef('eventDate', 'التاريخ', 'Date', FieldType.date, required: true),
    FieldDef('startsAt', 'وقت البداية', 'Starts at', FieldType.dateTime, required: true),
    FieldDef('ordinationDate', 'تاريخ الرسامة', 'Ordination date', FieldType.looseDate, required: true),
  ];
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'Dates',
      fields: fields,
      popOnSave: false,
      onSave: (d) async => saved = d,
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const ValueKey('field-eventDate')), '\u200F١٥/٠٤/٢٠٢٦');
  await tester.enterText(find.byKey(const ValueKey('field-startsAt')), '\u200E١٥/٠٤/٢٠٢٦ ١٩:٣٠');
  await tester.enterText(find.byKey(const ValueKey('field-ordinationDate')), '\u200F١٩٩٨-٠٣-٢١\u200E');
  await tester.pumpAndSettle();

  // Flexible dateTime input renders the friendly 12-hour reading helper.
  expect(find.textContaining('7:30 PM'), findsOneWidget);

  await tester.tap(find.byKey(const Key('editor-save')));
  await tester.pumpAndSettle();

  expect(saved, isNotNull);
  expect(saved!['eventDate'], CairoTime.at(2026, 4, 15, 0).toUtc());
  expect(saved!['startsAt'], CairoTime.at(2026, 4, 15, 19 * 60 + 30).toUtc());
  expect(saved!['ordinationDate'], '1998-03-21');
}
