import 'dart:async';
import 'dart:typed_data';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/data/media_repository.dart';
import 'package:church_portal/domain/bidi.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/media.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admin_test_helpers.dart';

final _tinyPng = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, //
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, //
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, //
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00, //
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49, //
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

CollectionDef _col(String name) => adminCollections.firstWhere((c) => c.name == name);

void _setViewport(WidgetTester tester, {Size size = const Size(1200, 1800)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  setUpAll(registerAdminStrings);

  group('DocEditor removal undo snackbars', () {
    testWidgets('cover image removal restores stored URL, pending upload bytes, and dirty state on Undo',
        _testCoverImageRemoveUndo);
    testWidgets('cover image replacement via upload, URL, or library invalidates pending Undo',
        _testCoverReplaceInvalidatesUndo);
    testWidgets('starting Save flushes pending cover-removal Undo before snapshot and persistence',
        _testSaveFlushesPendingUndo);
    testWidgets('gallery photo removal restores entry at original index with alt text and disposes on expiry',
        _testGalleryPhotoRemoveUndo);
    testWidgets('AI FAQ row removal restores row at original index, syncs error summary, and disposes on expiry',
        _testFaqRowRemoveUndo);
    testWidgets('seasonal prayer row deletion restores exact SeasonPrayerDraft list and dirty state on Undo',
        _testSeasonPrayerRowRemoveUndo);
  });

  group('AdminsScreen clear-expiry confirmation', () {
    testWidgets('admin-clear-expiry confirms with email or ID fallback; cancel writes nothing, confirm clears expiry',
        _testAdminClearExpiryConfirm);
  });

  group('CollectionList category trash restore notice', () {
    testWidgets('category restore shows detached-pages notice with session count (AR & EN)',
        _testCategoryRestoreWithDetachedCount);
    testWidgets('category restore from fresh session still warns about detached section pages (AR & EN)',
        _testCategoryRestoreFreshSessionNotice);
  });
}

Future<void> _testCoverImageRemoveUndo(WidgetTester tester) async {
  _setViewport(tester);
  final editorKey = GlobalKey<DocEditorState>();
  const fields = [
    FieldDef('title', 'العنوان', 'Title', FieldType.text),
    FieldDef('image', 'صورة الغلاف', 'Cover image', FieldType.image),
  ];
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      key: editorKey,
      title: 'Cover Undo',
      fields: fields,
      data: const {
        'title': 'Event',
        'image': {'source': 'url', 'url': 'https://example.org/cover.jpg'},
      },
      media: TestMediaRepo(),
      pickImage: () async => Uint8List.fromList([1, 2, 3, 4]),
      prepareImage: (_) async => EncodedImage(_tinyPng, 'image/png', 1, 1),
      popOnSave: false,
      onSave: (_) async {},
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();
  expect(editorKey.currentState!.dirty, isFalse);

  // 1) Remove stored URL cover image -> Undo restores URL and clears dirty flag.
  await tester.tap(find.byKey(const Key('imageRemoveBtn')));
  await tester.pumpAndSettle();
  expect(find.text('Image removed'), findsOneWidget);
  expect(find.byKey(const Key('imageRemoveBtn')), findsNothing);
  expect(editorKey.currentState!.dirty, isTrue);

  await tester.tap(find.text('Undo'));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('imageRemoveBtn')), findsOneWidget);
  expect(find.text(ltrIsolate('https://example.org/cover.jpg')), findsOneWidget);
  expect(editorKey.currentState!.dirty, isFalse);

  // 2) Stage pending upload bytes -> remove -> Undo restores pending bytes preview & dirty state.
  await tester.tap(find.byKey(const Key('imageUploadBtn')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('imagePreviewPending')), findsOneWidget);
  expect(editorKey.currentState!.dirty, isTrue);

  await tester.tap(find.byKey(const Key('imageRemoveBtn')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('imagePreviewPending')), findsNothing);
  expect(find.text('Image removed'), findsOneWidget);

  await tester.tap(find.text('Undo'));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('imagePreviewPending')), findsOneWidget);
  expect(editorKey.currentState!.dirty, isTrue);
}

class _LibraryMediaRepo extends TestMediaRepo {
  @override
  Future<MediaPage> listPage({int limit = 12, String? startAfterId, bool decodePreviews = true}) async => (
        items: [MediaListItem(id: 'lib-1', w: 1, h: 1, bytes: _tinyPng.length, previewBytes: _tinyPng)],
        nextCursor: null,
        hasMore: false,
      );
}

Future<void> _testCoverReplaceInvalidatesUndo(WidgetTester tester) async {
  _setViewport(tester);
  const fields = [
    FieldDef('title', 'العنوان', 'Title', FieldType.text),
    FieldDef('image', 'صورة الغلاف', 'Cover image', FieldType.image),
  ];
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'Cover Replace',
      fields: fields,
      data: const {
        'title': 'Event',
        'image': {'source': 'url', 'url': 'https://example.org/a.jpg'},
      },
      media: _LibraryMediaRepo(),
      pickImage: () async => Uint8List.fromList([1, 2, 3, 4]),
      prepareImage: (_) async => EncodedImage(_tinyPng, 'image/png', 1, 1),
      popOnSave: false,
      onSave: (_) async {},
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  // 1) Remove A, replace via device upload B -> Undo snackbar is dismissed and B remains.
  await tester.tap(find.byKey(const Key('imageRemoveBtn')));
  await tester.pumpAndSettle();
  expect(find.text('Image removed'), findsOneWidget);
  await tester.tap(find.byKey(const Key('imageUploadBtn')));
  await tester.pumpAndSettle();
  expect(find.text('Image removed'), findsNothing);
  expect(find.byKey(const Key('imagePreviewPending')), findsOneWidget);

  // 2) Remove B, replace via URL C -> Undo snackbar is dismissed and C remains.
  await tester.tap(find.byKey(const Key('imageRemoveBtn')));
  await tester.pumpAndSettle();
  expect(find.text('Image removed'), findsOneWidget);
  await tester.tap(find.byKey(const Key('imageUrlBtn')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('imageUrlInput')), 'https://example.org/c.jpg');
  await tester.tap(find.byKey(const Key('imageUrlOk')));
  await tester.pumpAndSettle();
  expect(find.text('Image removed'), findsNothing);
  expect(find.text(ltrIsolate('https://example.org/c.jpg')), findsOneWidget);

  // 3) Remove C, replace via media library -> Undo snackbar is dismissed and uploaded image status remains.
  await tester.tap(find.byKey(const Key('imageRemoveBtn')));
  await tester.pumpAndSettle();
  expect(find.text('Image removed'), findsOneWidget);
  await tester.tap(find.byKey(const Key('imageLibraryBtn')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('mediaPickerItem-lib-1')));
  await tester.pumpAndSettle();
  expect(find.text('Image removed'), findsNothing);
  expect(find.text('Uploaded image • ${ltrIsolate('1×1')}'), findsOneWidget);
  expect(find.text('media/lib-1'), findsNothing);
}

Future<void> _testSaveFlushesPendingUndo(WidgetTester tester) async {
  _setViewport(tester);
  final editorKey = GlobalKey<DocEditorState>();
  final saveCompleter = Completer<void>();
  Map<String, dynamic>? savedPayload;
  const fields = [
    FieldDef('title', 'العنوان', 'Title', FieldType.text),
    FieldDef('image', 'صورة الغلاف', 'Cover image', FieldType.image),
  ];
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      key: editorKey,
      title: 'Cover Save Flush',
      fields: fields,
      data: const {
        'title': 'Event',
        'image': {'source': 'url', 'url': 'https://example.org/cover.jpg'},
      },
      media: TestMediaRepo(),
      popOnSave: false,
      onSave: (data) {
        savedPayload = data;
        return saveCompleter.future;
      },
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const Key('imageRemoveBtn')));
  await tester.pumpAndSettle();
  expect(find.text('Image removed'), findsOneWidget);

  final saveFuture = editorKey.currentState!.save();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  expect(find.text('Image removed'), findsNothing);
  expect(find.text('Undo'), findsNothing);

  saveCompleter.complete();
  expect(await saveFuture, isTrue);
  await tester.pumpAndSettle();
  expect(savedPayload?['image'], isNull);
  expect(editorKey.currentState!.dirty, isFalse);
  expect(find.byKey(const Key('imageRemoveBtn')), findsNothing);
}

Future<void> _testGalleryPhotoRemoveUndo(WidgetTester tester) async {
  _setViewport(tester);
  final editorKey = GlobalKey<DocEditorState>();
  const fields = [
    FieldDef('title', 'العنوان', 'Title', FieldType.text),
    FieldDef('gallery', 'المعرض', 'Gallery', FieldType.imageList, maxRows: 5),
  ];
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      key: editorKey,
      title: 'Gallery Undo',
      fields: fields,
      data: const {
        'title': 'Album',
        'gallery': [
          {'source': 'url', 'url': 'https://example.org/1.jpg', 'alt': 'First photo'},
          {'source': 'url', 'url': 'https://example.org/2.jpg', 'alt': 'Second photo'},
        ],
      },
      media: TestMediaRepo(),
      popOnSave: false,
      onSave: (_) async {},
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();
  expect(editorKey.currentState!.dirty, isFalse);

  // Edit alt text on first photo, remove index 0, then Undo -> restored at index 0 with typed text.
  await tester.enterText(find.byKey(const ValueKey('galleryAlt-0')), 'Edited first alt');
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('galleryRemove-0')));
  await tester.pumpAndSettle();
  expect(find.text('Photo removed from gallery'), findsOneWidget);
  expect(find.byKey(const ValueKey('galleryAlt-1')), findsNothing);

  await tester.tap(find.text('Undo'));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('galleryAlt-1')), findsOneWidget);
  final restoredAlt = tester.widget<TextField>(find.byKey(const ValueKey('galleryAlt-0'))).controller!.text;
  expect(restoredAlt, 'Edited first alt');
  expect(editorKey.currentState!.dirty, isTrue);

  // Remove again and let 6-second snackbar expire -> deferred controller disposes cleanly without error.
  await tester.tap(find.byKey(const ValueKey('galleryRemove-0')));
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 7));
  await tester.pumpAndSettle();
  expect(find.text('Photo removed from gallery'), findsNothing);
  expect(tester.takeException(), isNull);
}

Future<void> _testFaqRowRemoveUndo(WidgetTester tester) async {
  _setViewport(tester);
  final editorKey = GlobalKey<DocEditorState>();
  const fields = [
    FieldDef(
      'faqs',
      'الأسئلة الشائعة',
      'Frequently asked questions',
      FieldType.objectList,
      maxRows: 15,
      group: FieldGroup.assistantFaqs,
      rowRequireAnyOf: ['q', 'a'],
      subFields: [
        FieldDef('q', 'السؤال', 'Question', FieldType.text, required: true),
        FieldDef('a', 'الإجابة', 'Answer', FieldType.text, required: true),
      ],
    ),
  ];
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      key: editorKey,
      title: 'Assistant FAQs',
      fields: fields,
      data: const {
        'faqs': [
          {'q': 'Mass time?', 'a': '8:00 AM'},
          {'q': '', 'a': 'Missing question'},
        ],
      },
      popOnSave: false,
      onSave: (_) async {},
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  // Trigger validation error on row 1 (missing question).
  await triggerDocEditorSave(tester);
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);

  // Remove invalid row 1 -> error summary clears and Undo snackbar appears.
  await tester.tap(find.byKey(const Key('faq-remove-1')));
  await tester.pumpAndSettle();
  expect(find.text('Question removed'), findsOneWidget);
  expect(find.byKey(const Key('editor-error-summary')), findsNothing);
  expect(find.byKey(const Key('faq-q-1')), findsNothing);

  // Tap Undo -> row 1 restored at original index with its answer text and dirty state.
  await tester.tap(find.text('Undo'));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('faq-q-1')), findsOneWidget);
  final restoredA = tester
      .widget<EditableText>(find.descendant(of: find.byKey(const Key('faq-a-1')), matching: find.byType(EditableText)))
      .controller
      .text;
  expect(restoredA, 'Missing question');
  expect(editorKey.currentState!.dirty, isFalse);

  // Remove row 0 and let snackbar expire -> deferred _Row disposes cleanly.
  await tester.tap(find.byKey(const Key('faq-remove-0')));
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 7));
  await tester.pumpAndSettle();
  expect(find.text('Question removed'), findsNothing);
  expect(tester.takeException(), isNull);
}

Future<void> _testSeasonPrayerRowRemoveUndo(WidgetTester tester) async {
  _setViewport(tester, size: const Size(1200, 2600));
  final editorKey = GlobalKey<DocEditorState>();
  final linkedLiturgies = [
    AdminDoc('lit-1', {
      'seasonKey': 'holy_week',
      'nameAr': 'قداس أحد الشعانين',
      'date': DateTime.utc(2026, 4, 5),
      'start': '07:00',
      'end': '10:00',
      'type': 'mass',
      'visible': true,
      'order': 10,
    }),
    AdminDoc('lit-2', {
      'seasonKey': 'holy_week',
      'nameAr': 'بصخة مسائية',
      'date': DateTime.utc(2026, 4, 6),
      'start': '18:00',
      'end': '20:30',
      'type': 'vespers',
      'visible': true,
      'order': 20,
    }),
  ];
  final repo = TestAdminBackend(initialCollections: {'liturgies': linkedLiturgies});
  final def = _col('seasons');
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      key: editorKey,
      title: 'Season Workspace',
      fields: def.fields,
      def: def,
      repo: repo,
      docId: 's-1',
      linkedServices: linkedLiturgies,
      data: {
        'key': 'holy_week',
        'nameAr': 'أسبوع الآلام',
        'nameEn': 'Holy Week',
        'startsAt': DateTime.utc(2026, 4, 5),
        'endsAt': DateTime.utc(2026, 4, 12),
        'active': true,
      },
      popOnSave: false,
      onSave: (_) async {},
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();
  expect(editorKey.currentState!.dirty, isFalse);
  expect(find.byKey(const Key('sp-row-doc_lit-1')), findsOneWidget);
  expect(find.byKey(const Key('sp-row-doc_lit-2')), findsOneWidget);

  // Delete row 0 -> removed immediately, Undo snackbar appears, editor becomes dirty.
  await tester.ensureVisible(find.byKey(const Key('sp-del-0')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('sp-del-0')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('sp-row-doc_lit-1')), findsNothing);
  expect(find.text('Prayer removed from schedule'), findsOneWidget);
  expect(editorKey.currentState!.dirty, isTrue);

  // Tap Undo -> row 0 restored with exact text and clean dirty state.
  await tester.tap(find.text('Undo'));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('sp-row-doc_lit-1')), findsOneWidget);
  expect(find.byKey(const Key('sp-row-doc_lit-2')), findsOneWidget);
  expect(editorKey.currentState!.dirty, isFalse);
}

Future<void> _testAdminClearExpiryConfirm(WidgetTester tester) async {
  _setViewport(tester);
  final ctrl = StreamController<List<AdminDoc>>.broadcast();
  addTearDown(ctrl.close);
  final futureDate = DateTime.utc(2099, 5, 20, 20, 59, 59);
  final repo = ReactiveAdminBackend(
    controller: ctrl,
    initialCollections: {
      'admins': [
        AdminDoc('own-1', {'email': 'owner@church.org', 'role': 'owner', 'active': true}),
        AdminDoc('ed-email', {'email': 'temp@church.org', 'role': 'editor', 'active': true, 'expiresAt': futureDate}),
        AdminDoc('ed-no-email', {'email': '', 'role': 'editor', 'active': true, 'expiresAt': futureDate}),
      ],
    },
  );
  await tester.pumpWidget(adminTestApp(
    AdminsScreen(repo: repo, selfUid: 'own-1'),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  // 1) Tap clear-expiry on ed-email -> dialog names email & explains permanent access; Cancel writes nothing.
  await tester.tap(find.byKey(const ValueKey('admin-clear-expiry-ed-email')));
  await tester.pumpAndSettle();
  expect(find.textContaining('temp@church.org'), findsWidgets);
  expect(find.textContaining('remain permanent'), findsOneWidget);
  await tester.tap(find.text('Cancel'));
  await tester.pumpAndSettle();
  expect(repo.updates, isEmpty);
  expect(find.byKey(const ValueKey('admin-clear-expiry-ed-email')), findsOneWidget);

  // 2) Tap again and confirm -> calls setAdminStatus(clearExpiresAt: true).
  await tester.tap(find.byKey(const ValueKey('admin-clear-expiry-ed-email')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('confirm-ok')));
  await tester.pumpAndSettle();
  expect(repo.updates.length, 1);
  expect(repo.updates.single.id, 'ed-email');
  expect(repo.updates.single.data.containsKey('expiresAt'), isTrue);
  expect(repo.updates.single.data['expiresAt'], isNull);

  // 3) Fallback to admin ID when email is blank.
  await tester.tap(find.byKey(const ValueKey('admin-clear-expiry-ed-no-email')));
  await tester.pumpAndSettle();
  expect(find.textContaining('ed-no-email'), findsWidgets);
  await tester.tap(find.text('Cancel'));
  await tester.pumpAndSettle();
  expect(repo.updates.length, 1);
}

Future<void> _testCategoryRestoreWithDetachedCount(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  _setViewport(tester);
  for (final isAr in [false, true]) {
    final repo = TestAdminBackend(initialCollections: {
      'categories': [
        AdminDoc('c-det', {'nameAr': 'قسم الخدمة', 'nameEn': 'Ministry', 'slug': 'ministry', 'visible': true}),
      ],
      'entries': [
        AdminDoc('e-1', {'titleAr': 'عنصر 1', 'categoryId': 'c-det', 'visible': true}),
      ],
      'pages': [
        AdminDoc('p-1', {
          'titleAr': 'صفحة 1',
          'slug': 'p1',
          'placement': PagePlacements.section,
          'categoryId': 'c-det',
          'visible': true,
        }),
        AdminDoc('p-2', {
          'titleAr': 'صفحة 2',
          'slug': 'p2',
          'placement': PagePlacements.section,
          'categoryId': 'c-det',
          'visible': true,
        }),
      ],
    });
    await tester.pumpWidget(adminTestApp(
      CollectionListScreen(key: ValueKey('cat-det-$isAr'), def: _col('categories'), repo: repo),
      locale: Locale(isAr ? 'ar' : 'en'),
    ));
    await tester.pumpAndSettle();

    // Soft-delete category -> detaches 2 section pages and hides 1 entry.
    await tester.tap(find.byKey(const ValueKey('delete-c-det')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byKey(const Key('deleteCategoryDialog')), matching: find.byType(FilledButton)),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();

    // Restore from Trash -> snackbar reports 1 restored item AND 2 re-attached section pages.
    await tester.tap(find.byKey(const ValueKey('filter-deleted')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('restore-categories-c-det')));
    await tester.pumpAndSettle();

    final expected = isAr
        ? 'تمت استعادة القسم وإظهار 1 عنصر وإعادة ربط 2 صفحة'
        : 'Restored section, showed 1 item(s), and re-attached 2 page(s)';
    expect(find.text(expected), findsOneWidget);
    for (final pid in ['p-1', 'p-2']) {
      final p = repo.collections['pages']!.firstWhere((d) => d.id == pid).data;
      expect(p['placement'], PagePlacements.section);
      expect(p['categoryId'], 'c-det');
    }
  }
}

Future<void> _testCategoryRestoreFreshSessionNotice(WidgetTester tester) async {
  _setViewport(tester);
  final deletedAt = DateTime.now().toUtc().subtract(const Duration(days: 1));
  for (final isAr in [false, true]) {
    final repo = TestAdminBackend(initialCollections: {
      'categories': [
        AdminDoc('c-old', {
          'nameAr': 'قسم قديم',
          'nameEn': 'Old section',
          'slug': 'old-sec',
          'visible': false,
          'deletedAt': deletedAt,
          'updatedAt': deletedAt,
        }),
      ],
      'entries': const [],
      'pages': const [],
    });
    await tester.pumpWidget(adminTestApp(
      CollectionListScreen(key: ValueKey('cat-fresh-$isAr'), def: _col('categories'), repo: repo),
      locale: Locale(isAr ? 'ar' : 'en'),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('filter-deleted')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('restore-categories-c-old')));
    await tester.pumpAndSettle();

    final expected = isAr
        ? 'تمت استعادة القسم. أي صفحات قسم فُصلت عند الحذف لا يُعاد ربطها تلقائيًا ويمكنك إعادة ربطها يدويًا إذا لزم الأمر.'
        : 'Section restored. Any section pages detached during deletion are not re-attached automatically and can be re-attached manually if needed.';
    expect(find.text(expected), findsOneWidget);
  }
}
