import 'package:church_portal/core/media_url.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/admin_validators.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  final pagesDef = collectionById('pages')!;
  final blocksField = pagesDef.fields.firstWhere((f) => f.key == 'blocks');

  group('Image block URL schema & validators (unit)', () {
    test('pages.blocks splits url (button/link) and imageUrl (image) while encoding 7-slot U+001F', () {
      final urlField = blocksField.subFields.firstWhere((f) => f.key == 'url');
      final imageUrlField = blocksField.subFields.firstWhere((f) => f.key == 'imageUrl');

      expect(urlField.allowPath, isTrue);
      expect(urlField.linkPicker, isTrue);
      expect(urlField.showWhen?.key, 'type');
      expect(urlField.showWhen?.value, [BlockTypes.button, BlockTypes.link]);
      expect(urlField.effectiveStorageKey, 'url');

      expect(imageUrlField.allowPath, isFalse);
      expect(imageUrlField.allowMediaPath, isTrue);
      expect(imageUrlField.linkPicker, isFalse);
      expect(imageUrlField.required, isTrue);
      expect(imageUrlField.showWhen?.key, 'type');
      expect(imageUrlField.showWhen?.value, [BlockTypes.image]);
      expect(imageUrlField.effectiveStorageKey, 'url');
      expect(imageUrlField.hintAr, contains('https://'));
      expect(imageUrlField.hintEn, contains('https://'));

      final encoded = encodeRowFields(blocksField, {
        'type': BlockTypes.image,
        'textAr': 'صورة الكنيسة',
        'textEn': 'Church photo',
        'url': 'https://example.com/church.jpg',
        'account': '',
        'instapay': '',
        'wallet': '',
      });
      final parts = encoded.split(PageBlock.separator);
      expect(parts, hasLength(PageBlock.fieldOrder.length));
      expect(
        encoded,
        const PageBlock(
          type: BlockTypes.image,
          textAr: 'صورة الكنيسة',
          textEn: 'Church photo',
          url: 'https://example.com/church.jpg',
        ).encode(),
      );
    });

    test('validateImageBlockUrl and validatePageBlocks enforce isValidImageUrl', () {
      const valid = [
        'https://example.com/photo.jpg',
        'https://cdn.example.org/a/b.webp?v=1#top',
        '  https://example.com/pic.png  ',
      ];
      for (final u in valid) {
        expect(validateImageBlockUrl(u), isNull, reason: u);
        expect(
          validatePageBlocks([PageBlock(type: BlockTypes.image, url: u.trim()).encode()]),
          isNull,
          reason: u,
        );
      }

      final invalid = [
        '',
        '   ',
        '/mass-schedule',
        'http://example.com/a.jpg',
        'https://localhost/a.jpg',
        'https://example.com/a b.jpg',
        'https://example.com/${'a' * 500}.jpg',
      ];
      for (final u in invalid) {
        expect(validateImageBlockUrl(u), 'blockImageUrl', reason: u);
        expect(
          validatePageBlocks([PageBlock(type: BlockTypes.image, url: u).encode()]),
          'blockImageUrl',
          reason: u,
        );
      }
    });
  });

  group('DocEditor image block URL & hidden sub-fields (widget)', () {
    const sampleLinks = [
      ('/mass-schedule', 'مواعيد القداسات'),
      ('/contact', 'تواصل معنا'),
    ];

    testWidgets('image block hides linkPicker and shows https://… placeholder & hints; button/link keep linkPicker',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'Edit page',
          fields: pagesDef.fields,
          def: pagesDef,
          popOnSave: false,
          linkTargets: sampleLinks,
          data: {
            'slug': 'img-ui-test',
            'titleAr': 'صفحة اختبار',
            'blocks': [
              const PageBlock(
                type: BlockTypes.image,
                textAr: 'تعليق',
                url: 'https://example.com/a.jpg',
              ).encode(),
            ],
          },
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Image block is expanded by default (row 0).
      expect(find.byKey(const ValueKey('linkPick-url')), findsNothing);
      expect(find.byKey(const ValueKey('linkPick-imageUrl')), findsNothing);

      final imageUrlField = tester.widget<TextField>(
        find.descendant(
          of: find.byWidgetPredicate(
            (w) => w is TextFormField && w.controller?.text == 'https://example.com/a.jpg',
          ),
          matching: find.byType(TextField),
        ),
      );
      expect(imageUrlField.decoration?.hintText, '/media/… · https://…');
      expect(imageUrlField.decoration?.helperText, contains('https://'));

      // Switch to button: linkPick-url and path placeholder must appear.
      final typeDropdown = find.byType(DropdownButtonFormField<String>).first;
      await tester.ensureVisible(typeDropdown);
      await tester.tap(typeDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('زر').last);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('linkPick-url')), findsOneWidget);

      // Switch to link: linkPick-url remains present.
      await tester.ensureVisible(typeDropdown);
      await tester.tap(typeDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('رابط نصي').last);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('linkPick-url')), findsOneWidget);
    });

    testWidgets('invalid image URLs (blank, /path, http://) show inline error and editor-error-summary',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'Edit page',
          fields: pagesDef.fields,
          def: pagesDef,
          popOnSave: false,
          linkTargets: sampleLinks,
          data: {
            'slug': 'img-validation-test',
            'titleAr': 'صفحة صور',
            'blocks': [
              const PageBlock(type: BlockTypes.image, textAr: 'صورة', url: '').encode(),
            ],
          },
          onSave: (d) async => saved = d,
        ),
      ));
      await tester.pumpAndSettle();

      final urlInput = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '/media/… · https://…',
      );
      expect(urlInput, findsOneWidget);

      // 1) Blank image URL
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(saved, isNull);
      expect(find.byKey(const Key('editor-error-summary')), findsOneWidget);
      expect(find.byKey(const ValueKey('error-summary-blocks-0-imageUrl')), findsOneWidget);

      // 2) Relative path /mass-schedule
      await tester.enterText(urlInput, '/mass-schedule');
      await tester.pumpAndSettle();
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(saved, isNull);
      expect(find.byKey(const ValueKey('error-summary-blocks-0-imageUrl')), findsOneWidget);

      // 3) Non-HTTPS http://example.com/a.jpg
      await tester.enterText(urlInput, 'http://example.com/a.jpg');
      await tester.pumpAndSettle();
      expect(find.text(adminStrings['blockImageUrl']![1]), findsOneWidget);
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(saved, isNull);
      expect(find.byKey(const ValueKey('error-summary-blocks-0-imageUrl')), findsOneWidget);

      // 4) Valid HTTPS URL unblocks save
      await tester.enterText(urlInput, 'https://example.com/a.jpg');
      await tester.pumpAndSettle();
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(
        saved!['blocks'],
        [const PageBlock(type: BlockTypes.image, textAr: 'صورة', url: 'https://example.com/a.jpg').encode()],
      );
    });

    testWidgets('tapping imageUrl error in editor-error-summary expands collapsed image block and focuses URL input',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'Edit page',
          fields: pagesDef.fields,
          def: pagesDef,
          popOnSave: false,
          data: {
            'slug': 'collapsed-img-focus',
            'titleAr': 'صفحة',
            'blocks': [
              const PageBlock(type: BlockTypes.paragraph, textAr: 'مقدمة').encode(),
              const PageBlock(type: BlockTypes.image, textAr: 'صورة', url: 'http://example.com/bad.jpg').encode(),
            ],
          },
          onSave: (d) async => saved = d,
        ),
      ));
      await tester.pumpAndSettle();

      // Row 0 (paragraph) is expanded; row 1 (image) starts collapsed so media/https input is not built.
      final urlInput = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '/media/… · https://…',
      );
      expect(urlInput, findsNothing);

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(saved, isNull);
      final errEntry = find.byKey(const ValueKey('error-summary-blocks-1-imageUrl'));
      expect(errEntry, findsOneWidget);

      await tester.ensureVisible(errEntry);
      await tester.tap(errEntry);
      await tester.pumpAndSettle();

      // Block 1 is now expanded and its imageUrl TextField has focus.
      expect(urlInput, findsOneWidget);
      final tf = tester.widget<TextField>(urlInput);
      expect(tf.focusNode?.hasFocus, isTrue);
    });

    testWidgets(
        'switching from button/image with invalid URL to paragraph/heading/donation clears hidden url slot and preserves visible textEn when englishEnabled is false',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'Edit page',
          fields: pagesDef.fields,
          def: pagesDef,
          popOnSave: false,
          englishEnabled: false,
          linkTargets: sampleLinks,
          data: {
            'slug': 'switch-block-type',
            'titleAr': 'صفحة تبديل',
            'blocks': [
              const PageBlock(
                type: BlockTypes.button,
                textAr: 'زر',
                textEn: 'Keep English',
                url: 'not a valid url',
              ).encode(),
            ],
          },
          onSave: (d) async => saved = d,
        ),
      ));
      await tester.pumpAndSettle();

      // Switch button (with invalid URL) -> paragraph.
      final typeDropdown = find.byType(DropdownButtonFormField<String>).first;
      await tester.ensureVisible(typeDropdown);
      await tester.tap(typeDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Paragraph').last);
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      final blocks = (saved!['blocks'] as List).cast<String>();
      expect(blocks, hasLength(1));
      final decoded = PageBlock.fromStored(blocks.first)!;
      expect(decoded.type, BlockTypes.paragraph);
      expect(decoded.textAr, 'زر');
      expect(decoded.textEn, 'Keep English');
      expect(decoded.url, '');
      expect(blocks.first.split(PageBlock.separator), hasLength(PageBlock.fieldOrder.length));

      // Switch to image, enter invalid URL, then switch to donation -> hidden url must be cleared.
      saved = null;
      await tester.ensureVisible(typeDropdown);
      await tester.tap(typeDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Image (link)').last);
      await tester.pumpAndSettle();

      final imageUrlInput = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '/media/… · https://…',
      );
      await tester.enterText(imageUrlInput, 'http://bad.example/pic.jpg');
      await tester.pumpAndSettle();

      await tester.ensureVisible(typeDropdown);
      await tester.tap(typeDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Donation info').last);
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      final donationEncoded = (saved!['blocks'] as List).cast<String>().single;
      final donationDecoded = PageBlock.fromStored(donationEncoded)!;
      expect(donationDecoded.type, BlockTypes.donation);
      expect(donationDecoded.url, '');
      expect(donationDecoded.textEn, 'Keep English');
      expect(donationEncoded.split(PageBlock.separator), hasLength(PageBlock.fieldOrder.length));
    });

    testWidgets('existing stored 7-slot U+001F image block loads, edits, and re-saves with identical 7-slot encoding',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final stored = const PageBlock(
        type: BlockTypes.image,
        textAr: 'صورة قديمة',
        textEn: 'Old photo',
        url: 'https://example.com/old.jpg',
      ).encode();

      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'Edit page',
          fields: pagesDef.fields,
          def: pagesDef,
          popOnSave: false,
          data: {
            'slug': 'existing-img-roundtrip',
            'titleAr': 'صفحة قائمة',
            'blocks': [stored],
          },
          onSave: (d) async => saved = d,
        ),
      ));
      await tester.pumpAndSettle();

      final urlInput = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.hintText == '/media/… · https://…',
      );
      expect(tester.widget<TextField>(urlInput).controller?.text, 'https://example.com/old.jpg');

      await tester.enterText(urlInput, 'https://example.com/new.jpg');
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      final resaved = (saved!['blocks'] as List).cast<String>().single;
      expect(
        resaved,
        const PageBlock(
          type: BlockTypes.image,
          textAr: 'صورة قديمة',
          textEn: 'Old photo',
          url: 'https://example.com/new.jpg',
        ).encode(),
      );
    });

    testWidgets(
        'switching list/details/donation with packed textEn to paragraph or donation in Arabic-only mode masks textEn and never writes it into Arabic fields',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'Edit page',
          fields: pagesDef.fields,
          def: pagesDef,
          popOnSave: false,
          englishEnabled: false,
          data: {
            'slug': 'arabic-only-packed-switch',
            'titleAr': 'صفحة عربية فقط',
            'blocks': [
              PageBlock.list(items: const [
                (ar: 'بند أول', en: 'Secret List Item 1'),
                (ar: 'بند ثانٍ', en: 'Secret List Item 2'),
              ]).encode(),
              PageBlock.details(
                summaryAr: 'ملخص عربي',
                bodyAr: 'تفاصيل عربية',
                summaryEn: 'Secret Details Summary',
                bodyEn: 'Secret Details Body',
              ).encode(),
              PageBlock.donation((
                bank: 'NBE',
                account: '123456',
                iban: '',
                instapay: '',
                wallet: '',
                notesAr: 'ملاحظات عربية',
                notesEn: 'Secret Donation Notes',
                warningAr: 'تنبيه عربي',
                warningEn: 'Secret Donation Warning',
              )).encode(),
            ],
          },
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Expand block 0 (list) — DocEditor auto-expands donation blocks when present.
      await tester.tap(find.textContaining('بند أول').first);
      await tester.pumpAndSettle();

      // Switch block 0: list -> paragraph.
      final typeDropdown = find.byType(DropdownButtonFormField<String>).first;
      await tester.ensureVisible(typeDropdown);
      await tester.tap(typeDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('فقرة').last);
      await tester.pumpAndSettle();

      // Packed English text must not surface anywhere in visible fields.
      expect(find.textContaining('Secret List Item'), findsNothing);
      expect(find.textContaining(PageBlock.listSeparator), findsNothing);

      // Trying to save with empty Arabic text must be blocked (hidden textEn must not satisfy paragraph validation).
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(saved, isNull);

      // Enter Arabic text for block 0.
      final textArField0 = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'النص (عربي)',
      );
      expect(textArField0, findsOneWidget);
      expect(tester.widget<TextField>(textArField0).controller?.text, isEmpty);
      await tester.enterText(textArField0, 'فقرة عربية جديدة');
      await tester.pumpAndSettle();

      // Expand block 1 (details) and switch details -> paragraph.
      await tester.tap(find.textContaining('ملخص عربي').first);
      await tester.pumpAndSettle();
      final typeDropdown1 = find.byType(DropdownButtonFormField<String>).first;
      await tester.ensureVisible(typeDropdown1);
      await tester.tap(typeDropdown1);
      await tester.pumpAndSettle();
      await tester.tap(find.text('فقرة').last);
      await tester.pumpAndSettle();

      expect(find.textContaining('Secret Details'), findsNothing);
      final textArField1 = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'النص (عربي)',
      );
      expect(tester.widget<TextField>(textArField1).controller?.text, isEmpty);
      await tester.enterText(textArField1, 'نص بديل للتفاصيل');
      await tester.pumpAndSettle();

      // Expand block 2 (donation) and switch donation -> paragraph.
      await tester.tap(find.textContaining('ملاحظات عربية').first);
      await tester.pumpAndSettle();
      final typeDropdown2 = find.byType(DropdownButtonFormField<String>).first;
      await tester.ensureVisible(typeDropdown2);
      await tester.tap(typeDropdown2);
      await tester.pumpAndSettle();
      await tester.tap(find.text('فقرة').last);
      await tester.pumpAndSettle();

      expect(find.textContaining('Secret Donation'), findsNothing);
      expect(find.textContaining(PageBlock.listSeparator), findsNothing);

      // Collapse block 2 with empty textAr to verify collapsed snippet does not surface hidden English.
      final textArField2 = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'النص (عربي)',
      );
      await tester.enterText(textArField2, '');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('طي الفقرة'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Secret Donation'), findsNothing);

      // Re-expand block 2, enter Arabic text, and save.
      await tester.tap(find.byTooltip('توسيع الفقرة').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byWidgetPredicate((w) => w is TextField && w.decoration?.labelText == 'النص (عربي)'),
        'نص عربي بعد التبرع',
      );
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      final blocks = [
        for (final raw in (saved!['blocks'] as List).cast<String>()) PageBlock.fromStored(raw)!,
      ];
      expect(blocks, hasLength(3));
      for (final b in blocks) {
        expect(b.type, BlockTypes.paragraph);
        expect(b.textEn, isEmpty);
        expect(b.textAr, isNot(contains(PageBlock.listSeparator)));
        expect(b.textAr, isNot(contains('Secret')));
      }
      expect(blocks[0].textAr, 'فقرة عربية جديدة');
      expect(blocks[1].textAr, 'نص بديل للتفاصيل');
      expect(blocks[2].textAr, 'نص عربي بعد التبرع');
    });

    testWidgets('switching list block with packed textEn to donation in Arabic-only mode does not leak packed textEn',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? saved;
      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'Edit page',
          fields: pagesDef.fields,
          def: pagesDef,
          popOnSave: false,
          englishEnabled: false,
          data: {
            'slug': 'list-to-donation-ar',
            'titleAr': 'صفحة قائمة لتبرع',
            'blocks': [
              PageBlock.list(items: const [
                (ar: 'عنصر ١', en: 'Hidden En 1'),
                (ar: 'عنصر ٢', en: 'Hidden En 2'),
              ]).encode(),
            ],
          },
          onSave: (d) async => saved = d,
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final typeDropdown = find.byType(DropdownButtonFormField<String>).first;
      await tester.ensureVisible(typeDropdown);
      await tester.tap(typeDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('بيانات تبرع').last);
      await tester.pumpAndSettle();

      expect(find.textContaining('Hidden En'), findsNothing);
      final instapayField = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'عنوان/رقم إنستاباي',
      );
      await tester.enterText(instapayField, 'church@instapay');
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      final decoded = PageBlock.fromStored((saved!['blocks'] as List).cast<String>().single)!;
      expect(decoded.type, BlockTypes.donation);
      expect(decoded.instapay, 'church@instapay');
      expect(decoded.textEn, isEmpty);
      expect(decoded.textAr, isEmpty);
    });

    testWidgets(
        'imageUrl inline 60x44 thumbnail preview renders for valid URLs, updates live, hides on invalid values, degrades on load error, and fits 390px Arabic RTL',
        (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'تعديل صفحة',
          fields: pagesDef.fields,
          def: pagesDef,
          popOnSave: false,
          englishEnabled: false,
          data: {
            'slug': 'rtl-preview-test',
            'titleAr': 'صفحة معاينة',
            'blocks': [
              const PageBlock(
                type: BlockTypes.image,
                textAr: 'صورة الكنيسة',
                url: '/media/parish-photo.webp',
              ).encode(),
            ],
          },
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      final previewFinder = find.byKey(const ValueKey('mediaPreview-imageUrl'));
      final fieldFinder = find.byKey(const ValueKey('field-imageUrl'));
      expect(previewFinder, findsOneWidget);
      expect(fieldFinder, findsOneWidget);
      final previewImageFinder = find.descendant(of: previewFinder, matching: find.byType(Image));
      final previewBoxFinder = find.descendant(of: previewFinder, matching: find.byType(DecoratedBox));
      expect(tester.getSize(previewBoxFinder), const Size(60, 44));

      // In Arabic RTL, the TextFormField is at the start (right) and the preview is at the end (left).
      final previewRect = tester.getRect(previewFinder);
      final fieldRect = tester.getRect(fieldFinder);
      expect(previewRect.right, lessThanOrEqualTo(fieldRect.left));
      expect(tester.takeException(), isNull);

      // Image.network resolves the relative /media/... path and degrades cleanly to Icons.image_outlined on HTTP error.
      final imageWidget = tester.widget<Image>(previewImageFinder);
      expect((imageWidget.image as NetworkImage).url, resolveMediaUrl('/media/parish-photo.webp'));
      expect(
        find.descendant(of: previewFinder, matching: find.byIcon(Icons.image_outlined)),
        findsOneWidget,
      );

      // Invalid values hide the preview without issuing a network request.
      await tester.ensureVisible(fieldFinder);
      await tester.enterText(fieldFinder, '');
      await tester.pumpAndSettle();
      expect(previewFinder, findsNothing);

      await tester.enterText(fieldFinder, '/about');
      await tester.pumpAndSettle();
      expect(previewFinder, findsNothing);

      await tester.enterText(fieldFinder, 'http://example.com/insecure.jpg');
      await tester.pumpAndSettle();
      expect(previewFinder, findsNothing);

      // Transitioning from invalid to a valid https:// URL shows the preview live and keeps focus on the input.
      await tester.tap(fieldFinder);
      await tester.pump();
      await tester.enterText(fieldFinder, 'https://example.com/updated.jpg');
      await tester.pumpAndSettle();

      expect(previewFinder, findsOneWidget);
      expect(tester.getSize(previewBoxFinder), const Size(60, 44));
      final updatedImage = tester.widget<Image>(previewImageFinder);
      expect((updatedImage.image as NetworkImage).url, 'https://example.com/updated.jpg');
      expect(
        find.descendant(of: previewFinder, matching: find.byIcon(Icons.image_outlined)),
        findsOneWidget,
      );
      final textField = tester.widget<TextField>(
        find.descendant(of: fieldFinder, matching: find.byType(TextField)),
      );
      expect(textField.focusNode?.hasFocus, isTrue);

      // Full site-origin media URL normalizes before validation and re-resolves cleanly.
      await tester.enterText(fieldFinder, 'https://maximos-domadios-church.web.app/media/altar.webp');
      await tester.pumpAndSettle();
      expect(previewFinder, findsOneWidget);
      final normalizedImage = tester.widget<Image>(previewImageFinder);
      expect((normalizedImage.image as NetworkImage).url, resolveMediaUrl('/media/altar.webp'));
      expect(tester.takeException(), isNull);
    });

    testWidgets('church.heroImageUrl renders inline thumbnail preview while non-media URL fields do not',
        (tester) async {
      tester.view.physicalSize = const Size(390, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(adminTestApp(
        DocEditor(
          title: 'بيانات الكنيسة',
          fields: [
            churchInfoDoc.fields.firstWhere((f) => f.key == 'facebook'),
            churchInfoDoc.fields.firstWhere((f) => f.key == 'heroImageUrl'),
          ],
          popOnSave: false,
          englishEnabled: false,
          data: const {
            'facebook': 'https://facebook.com/church',
            'heroImageUrl': '/media/hero.webp',
          },
          onSave: (_) async {},
        ),
        locale: const Locale('ar'),
      ));
      await tester.pumpAndSettle();

      // Expand the hero group if collapsed so heroImageUrl is mounted.
      final heroGroupHeader = find.text(adminStrings['groupHero']![0]);
      if (heroGroupHeader.evaluate().isNotEmpty) {
        await tester.ensureVisible(heroGroupHeader);
        await tester.tap(heroGroupHeader);
        await tester.pumpAndSettle();
      }

      final heroPreview = find.byKey(const ValueKey('mediaPreview-heroImageUrl'));
      expect(heroPreview, findsOneWidget);
      expect(
        tester.getSize(find.descendant(of: heroPreview, matching: find.byType(DecoratedBox))),
        const Size(60, 44),
      );
      expect(find.byKey(const ValueKey('mediaPreview-facebook')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
