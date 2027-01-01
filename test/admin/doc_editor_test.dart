import 'dart:convert';

import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/ui/admin/admin_draft_store.dart';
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
    testWidgets(
      'draft restore preserves cover image on pending upload, clears on null delete, keeps raw time, and wires auto-slug',
      _testDraftRestoreCoverTimeAndAutoSlug,
    );
    testWidgets(
      'alerts.link blocks saving non-public relative paths and saves once fixed',
      _testAlertLinkRejectsUnknownRoute,
    );
    testWidgets(
      'pages.blocks button/link url shows inline error for non-public relative paths before save',
      _testPageBlockUrlInlineRejectsUnknownRoute,
    );
    testWidgets(
      'normalizes bare hostnames on top-level and row-level URL fields, Arabic decimals, and BiDi/dash phones on save',
      _testDocEditorNormalizesUrlsDecimalsAndPhonesOnSave,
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
  await triggerDocEditorSave(tester);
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
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(saved, isNull);
  await tester.enterText(find.byKey(const ValueKey('field-order')), '30');
  await triggerDocEditorSave(tester);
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
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(saved, isNull, reason: 'new row has a required number');
  final numberFields = find.byKey(const ValueKey('field-number'));
  expect(numberFields, findsNWidgets(2));
  await tester.enterText(find.byKey(const ValueKey('field-labelAr')).last, 'أبونا');
  await tester.enterText(numberFields.last, '01012345678');
  await triggerDocEditorSave(tester);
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
  expect(find.text('رابط الصورة غير صالح — صحّح الرابط أو احذف الصورة.'), findsOneWidget);

  await triggerDocEditorSave(tester);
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
  await triggerDocEditorSave(tester);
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
  await triggerDocEditorSave(tester);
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
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(saved, isNull);
  expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);

  // Uploading a replacement — without removing the old image first —
  // clears the error and unblocks the save (PR #86 review).
  await tester.tap(find.byKey(const Key('imageUploadBtn')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('imagePreviewPending')), findsOneWidget);
  expect(find.text('رابط الصورة غير صالح — صحّح الرابط أو احذف الصورة.'), findsNothing);
  expect(find.byKey(const Key('editor-error-summary')), findsNothing);

  await triggerDocEditorSave(tester);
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
    ('برابط فقط', 'تُفتح الصفحة عبر رابطها فقط، ولا تظهر في القوائم.'),
    ('في القائمة', 'تظهر في قائمة الموقع.'),
    ('داخل قسم', 'تظهر داخل قسم تختاره.'),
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
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(saved, isNull);
  expect(find.text('No changes to save'), findsOneWidget);
  await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'جديد');
  await triggerDocEditorSave(tester);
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

  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();

  expect(saved, isNotNull);
  expect(saved!['eventDate'], CairoTime.at(2026, 4, 15, 0).toUtc());
  expect(saved!['startsAt'], CairoTime.at(2026, 4, 15, 19 * 60 + 30).toUtc());
  expect(saved!['ordinationDate'], '1998-03-21');
}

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

Future<void> _pumpDraftEditor(
  WidgetTester tester, {
  required Key key,
  required CollectionDef def,
  required AdminDraftStore store,
  String? docId,
  Map<String, dynamic>? data,
  required Future<void> Function(Map<String, dynamic>) onSave,
}) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      key: key,
      title: docId == null ? 'New' : 'Edit',
      fields: def.fields,
      def: def,
      docId: docId,
      draftUid: 'u1',
      draftStore: store,
      data: data,
      popOnSave: false,
      onSave: onSave,
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();
}

Future<void> _testDraftRestoreCoverTimeAndAutoSlug(WidgetTester tester) async {
  final store = AdminDraftStore(storage: _MemoryDraftStorage());
  await _verifyDraftPendingAndDeleteCover(tester, store);
  await _verifyDraftRawTimeAndAutoSlug(tester, store);
}

Future<void> _verifyDraftPendingAndDeleteCover(WidgetTester tester, AdminDraftStore store) async {
  final alertsDef = collectionById('alerts')!;
  const savedCover = {'source': 'url', 'url': 'https://example.org/cover.jpg', 'alt': 'old'};

  store.saveDraft(
    uid: 'u1',
    collection: 'alerts',
    docId: 'a1',
    values: const {
      'titleAr': 'عنوان محدث',
      'image': {'source': 'inline', 'pending': true, 'alt': 'new'},
    },
  );
  Map<String, dynamic>? savedPending;
  await _pumpDraftEditor(
    tester,
    key: const ValueKey('ed-pending'),
    def: alertsDef,
    store: store,
    docId: 'a1',
    data: const {'titleAr': 'أصل', 'bodyAr': 'نص', 'image': savedCover, 'visible': true},
    onSave: (d) async => savedPending = d,
  );
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(savedPending, {'titleAr': 'عنوان محدث'});

  store.saveDraft(
    uid: 'u1',
    collection: 'alerts',
    docId: 'a2',
    values: const {'titleAr': 'حذف الصورة', 'image': null},
  );
  Map<String, dynamic>? savedDelete;
  await _pumpDraftEditor(
    tester,
    key: const ValueKey('ed-delete'),
    def: alertsDef,
    store: store,
    docId: 'a2',
    data: const {'titleAr': 'أصل', 'bodyAr': 'نص', 'image': savedCover, 'visible': true},
    onSave: (d) async => savedDelete = d,
  );
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(savedDelete, {'titleAr': 'حذف الصورة', 'image': null});
}

Future<void> _verifyDraftRawTimeAndAutoSlug(WidgetTester tester, AdminDraftStore store) async {
  final litDef = collectionById('liturgies')!;
  store.saveDraft(
    uid: 'u1',
    collection: 'liturgies',
    docId: 'l1',
    values: const {'nameAr': 'قداس معدل', 'start': '8:00'},
  );
  Map<String, dynamic>? savedLit;
  await _pumpDraftEditor(
    tester,
    key: const ValueKey('ed-lit'),
    def: litDef,
    store: store,
    docId: 'l1',
    data: const {'type': 'mass', 'nameAr': 'قداس', 'weekday': 7, 'start': '8:00', 'visible': true},
    onSave: (d) async => savedLit = d,
  );
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(savedLit, {'nameAr': 'قداس معدل'});

  final pageDef = collectionById('pages')!;
  store.saveDraft(
    uid: 'u1',
    collection: 'pages',
    docId: 'new',
    values: const {'titleAr': 'Parish News', 'slug': 'parish-news'},
  );
  Map<String, dynamic>? savedPage;
  await _pumpDraftEditor(
    tester,
    key: const ValueKey('ed-page-new'),
    def: pageDef,
    store: store,
    onSave: (d) async => savedPage = d,
  );
  await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'Church Events');
  await tester.pumpAndSettle();
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(savedPage?['slug'], 'church-events');
}

Future<void> _testAlertLinkRejectsUnknownRoute(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  Map<String, dynamic>? saved;
  final def = collectionById('alerts')!;
  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Add alert',
    fields: def.fields,
    def: def,
    popOnSave: false,
    onSave: (d) async => saved = d,
  )));

  await tester.enterText(find.byKey(const ValueKey('field-titleAr')), 'تنويه مهم');
  await tester.enterText(find.byKey(const ValueKey('field-bodyAr')), 'نص التنويه');
  await tester.tap(find.byKey(const ValueKey('group-advanced')));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const ValueKey('field-link')), '/unknown-route');
  await tester.pumpAndSettle();
  expect(find.text('Invalid link — choose a valid site page or enter an https:// URL'), findsOneWidget);

  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(saved, isNull);

  await tester.enterText(find.byKey(const ValueKey('field-link')), '/news');
  await tester.pumpAndSettle();
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(saved?['link'], '/news');
}

Future<void> _testPageBlockUrlInlineRejectsUnknownRoute(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  Map<String, dynamic>? saved;
  final def = collectionById('pages')!;
  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Edit page',
    fields: def.fields,
    def: def,
    data: {
      'titleAr': 'صفحة اختبار',
      'slug': 'test-page',
      'blocks': [
        const PageBlock(
          type: BlockTypes.button,
          textAr: 'اضغط هنا',
          url: '/news',
        ).encode(),
      ],
    },
    popOnSave: false,
    onSave: (d) async => saved = d,
  )));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const ValueKey('field-url')), '/unknown-route');
  await tester.pumpAndSettle();
  expect(find.text('Invalid link — choose a valid site page or enter an https:// URL'), findsOneWidget);
  expect(saved, isNull);

  await tester.enterText(find.byKey(const ValueKey('field-url')), '/mass-schedule');
  await tester.pumpAndSettle();
  expect(find.text('Invalid link — choose a valid site page or enter an https:// URL'), findsNothing);
}

Future<void> _testDocEditorNormalizesUrlsDecimalsAndPhonesOnSave(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  const fields = <FieldDef>[
    FieldDef('lat', 'خط العرض', 'Latitude', FieldType.decimal, min: -90, max: 90),
    FieldDef('phone', 'الهاتف', 'Phone', FieldType.phone),
    FieldDef('website', 'الموقع', 'Website', FieldType.url),
    FieldDef(
      'items',
      'الروابط',
      'Items',
      FieldType.objectList,
      subFields: [
        FieldDef('attachmentUrl', 'ملف PDF', 'PDF link', FieldType.url, httpsOnly: true),
      ],
    ),
  ];

  Map<String, dynamic>? saved;
  await tester.pumpWidget(adminTestApp(DocEditor(
    title: 'Normalize test',
    fields: fields,
    data: const {
      'items': [
        {'attachmentUrl': ''},
      ],
    },
    popOnSave: false,
    onSave: (d) async => saved = d,
  )));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const ValueKey('field-lat')), '٣١٫٢٦٠١٣٨');
  await tester.enterText(find.byKey(const ValueKey('field-phone')), '\u2066+20 100\u2013123\u20144567\u2069');
  await tester.enterText(find.byKey(const ValueKey('field-website')), 'facebook.com/church');
  await tester.enterText(find.byKey(const ValueKey('field-attachmentUrl')), 'drive.google.com/file/d/abc');
  await tester.pumpAndSettle();

  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();

  expect(saved?['lat'], 31.260138);
  expect(saved?['phone'], '+201001234567');
  expect(saved?['website'], 'https://facebook.com/church');
  expect(saved?['items'], [
    {'attachmentUrl': 'https://drive.google.com/file/d/abc'},
  ]);
}
