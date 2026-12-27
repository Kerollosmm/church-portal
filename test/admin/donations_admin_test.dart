import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/donations.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_screens.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void main() {
  group('Owner-only Donations admin editor & editor isolation', () {
    test('donationsCollectionDef sits outside adminCollections and configures 12-method encodedRows', () {
      expect(adminCollections.any((c) => c.id == 'donations'), isFalse);
      expect(collectionById('donations'), same(donationsCollectionDef));
      expect(donationsCollectionDef.orderable, isTrue);
      expect(donationsCollectionDef.publicPath, '/donations');
      final methodsField = donationsCollectionDef.fields.firstWhere((f) => f.key == 'methods');
      expect(methodsField.type, FieldType.objectList);
      expect(methodsField.encodedRows, isTrue);
      expect(methodsField.maxRows, donationMaxMethods);
      expect(methodsField.subFields.map((s) => s.key).toList(), [
        'type',
        'labelAr',
        'labelEn',
        'value',
        'iban',
        'notesAr',
        'notesEn',
      ]);
    });

    testWidgets('owner creates the single donations doc via + Add, saves with 0 admin_revisions, and + Add hides once a doc exists',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _LiveDonationsBackend(initialCollections: {'donations': []});
      addTearDown(repo.close);

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            AdminDashboard(
              repo: repo,
              uid: 'u-owner',
              email: 'owner@church.org',
              role: AdminRoles.owner,
              onSignOut: () {},
              initial: 'donations',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('nav-donations')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        (
          nav: find.byKey(const ValueKey('nav-donations')).evaluate().length,
          addBtn: find.byKey(const ValueKey('admin-add-donations')).evaluate().length,
        ),
        (nav: 1, addBtn: 1),
      );

      await tester.tap(find.byIcon(Icons.add).first);
      await tester.pumpAndSettle();

      expect(
        (
          blank: find.byKey(const Key('addDonation-blank')).evaluate().length,
          tmpl0: find.byKey(const Key('addDonation-tmpl-0')).evaluate().length,
          tmpl1: find.byKey(const Key('addDonation-tmpl-1')).evaluate().length,
          tmpl2: find.byKey(const Key('addDonation-tmpl-2')).evaluate().length,
        ),
        (blank: 1, tmpl0: 1, tmpl1: 0, tmpl2: 0),
      );

      await tester.tap(find.byKey(const Key('addDonation-tmpl-0')));
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      final saved = repo.savedDocs.where((d) => d.collection == 'donations').toList();
      expect(
        (
          revisionsEmpty: (await repo.getCollectionOnce(adminRevisionsCollection)).isEmpty,
          savedCount: saved.length,
          savedTitle: saved.single.data['titleAr'],
          addBtnAfterSave: find.byKey(const ValueKey('admin-add-donations')).evaluate().length,
        ),
        (revisionsEmpty: true, savedCount: 1, savedTitle: 'التبرعات والعشور', addBtnAfterSave: 0),
      );
    });

    testWidgets('admin hides + Add when a donations document already exists (published or hidden)',
        (tester) async {
      for (final isVisible in [true, false]) {
        final repo = TestAdminBackend(
          initialCollections: {
            'donations': [
              AdminDoc('d1', {
                'titleAr': 'التبرعات والعشور',
                'visible': isVisible,
                'order': 1,
                'methods': ['bank\u001fبنك مصر\u001f\u001f12345\u001f\u001f\u001f'],
              }),
            ],
          },
        );

        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            child: adminTestApp(
              CollectionListScreen(
                repo: repo,
                def: donationsCollectionDef,
                isOwner: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          (
            existingTitle: find.text('التبرعات والعشور').evaluate().length,
            addBtn: find.byKey(const ValueKey('admin-add-donations')).evaluate().length,
            addIcon: find.byIcon(Icons.add).evaluate().length,
          ),
          (existingTitle: 1, addBtn: 0, addIcon: 0),
          reason: 'visible=$isVisible',
        );
      }
    });

    testWidgets('editor hides nav-donations, hides task-donations, never watches donations, and sees ownerOnly on direct link',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var watchedDonations = false;
      final trackingRepo = SilentOverviewBackend(
        onWatchCollection: (col) {
          if (col == 'donations') watchedDonations = true;
          return null;
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            AdminDashboard(
              repo: trackingRepo,
              uid: 'u-editor',
              email: 'editor@church.org',
              role: AdminRoles.editor,
              onSignOut: () {},
              initial: 'donations',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('nav-donations')), findsNothing);
      expect(find.byKey(const ValueKey('ownerOnly')), findsOneWidget);
      expect(watchedDonations, isFalse);

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            OverviewScreen(
              repo: trackingRepo,
              role: AdminRoles.editor,
              onOpen: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('task-donations')), findsNothing);
      expect(watchedDonations, isFalse);
    });

    testWidgets('pages chooser & DocEditor hide donation page template and BlockTypes.donation for editors',
        (tester) async {
      final repo = TestAdminBackend();
      final pagesDef = collectionById('pages')!;

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            CollectionListScreen(
              repo: repo,
              def: pagesDef,
              isOwner: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.add).first);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('addPage-blank')), findsOneWidget);
      expect(find.byKey(const Key('addPage-donation')), findsNothing);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Opening an existing page with a donation block as editor does not crash DropdownButtonFormField
      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            DocEditor(
              title: 'Edit Page',
              fields: pagesDef.fields,
              def: pagesDef,
              docId: 'p-don',
              data: const {
                'slug': 'custom-support',
                'titleAr': 'دعم',
                'blocks': ['donation\u001fعنوان\u001f\u001f\u001f12345\u001f\u001f'],
              },
              isOwner: false,
              englishEnabled: true,
              onSave: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Adding a new paragraph block as editor does not offer BlockTypes.donation ('بيانات تبرع')
      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            DocEditor(
              title: 'New Page',
              fields: pagesDef.fields,
              def: pagesDef,
              isOwner: false,
              englishEnabled: true,
              onSave: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      expect(find.text('بيانات تبرع'), findsNothing);
    });

    testWidgets('shows inline localized rowError on invalid mobile wallet and EG IBAN rows and blocks save',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var savedCount = 0;
      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            DocEditor(
              title: 'Edit Donation',
              fields: donationsCollectionDef.fields,
              def: donationsCollectionDef,
              docId: 'd-err',
              data: const {
                'titleAr': 'بناء الكنيسة',
                'visible': true,
                'order': 0,
                'methods': [
                  'vodafone_cash\u001fمحفظة\u001f\u001f0223456789\u001f\u001f\u001f',
                  'bank\u001fبنك مصر\u001f\u001f12345\u001fEG390019000500000000263180002\u001f\u001f',
                ],
              },
              isOwner: true,
              englishEnabled: true,
              onSave: (_) async => savedCount++,
            ),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Row 0 starts expanded; collapsed row 1 shows its inline error banner immediately
      expect(find.byKey(const Key('method-row-error-1')), findsOneWidget);

      // Tap Save while row 0 (bad mobile wallet) is expanded -> blocks save & shows inline error
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('valid Egyptian mobile number'), findsOneWidget);

      // Expand row 1 (bank with bad IBAN) -> row 0 collapses with error banner; Save shows IBAN error
      final expandIcon = find.byIcon(Icons.expand_more).first;
      await tester.ensureVisible(expandIcon);
      await tester.tap(expandIcon);
      await tester.pumpAndSettle();
      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      expect(
        (
          savedCount: savedCount,
          row0Banner: find.byKey(const Key('method-row-error-0')).evaluate().isNotEmpty,
          ibanErrShown: find.textContaining('29 characters starting with EG').evaluate().isNotEmpty,
        ),
        (savedCount: 0, row0Banner: true, ibanErrShown: true),
      );
    });

    testWidgets('normalizes Arabic-Indic digits on methods subfields to canonical ASCII on save',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Map<String, dynamic>? savedPayload;
      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            DocEditor(
              title: 'New Donation',
              fields: donationsCollectionDef.fields,
              def: donationsCollectionDef,
              isOwner: true,
              englishEnabled: true,
              onSave: (data) async => savedPayload = data,
            ),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextFormField, 'Category title (Arabic) *'), 'تبرعات عامة للكنيسة');
      // Add row 0 (bank) with Arabic-Indic account + Arabic-Indic spaced IBAN
      final addBtn = find.byIcon(Icons.add);
      await tester.ensureVisible(addBtn);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Account / wallet / InstaPay handle *'),
        '١٢٣٤٥٦٧٨',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'IBAN (optional)'),
        'eg٣٨ ٠٠١٩ ٠٠٠٥ ٠٠٠٠ ٠٠٠٠ ٢٦٣١ ٨٠٠٠ ٢',
      );

      // Add row 1 (vodafone_cash) with Arabic-Indic mobile digits
      await tester.ensureVisible(addBtn);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vodafone Cash').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Account / wallet / InstaPay handle *'),
        '٠١٠٠١٢٣٤٥٦٧',
      );

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();

      final savedMethods = (savedPayload?['methods'] as List?)?.cast<String>() ?? const <String>[];
      final m0 = savedMethods.isNotEmpty ? DonationMethod.fromStored(savedMethods[0]) : null;
      final m1 = savedMethods.length > 1 ? DonationMethod.fromStored(savedMethods[1]) : null;
      expect(
        (count: savedMethods.length, bankVal: m0?.value, bankIban: m0?.iban, walletVal: m1?.value),
        (count: 2, bankVal: '12345678', bankIban: 'EG380019000500000000263180002', walletVal: '01001234567'),
      );
    });

    testWidgets('save diff includes normalized methods for non-canonical stored digits and omits canonical ones',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      Future<Map<String, dynamic>?> editTitleAndSave(String storedValue) async {
        Map<String, dynamic>? payload;
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            child: adminTestApp(
              DocEditor(
                title: 'Edit Donation',
                fields: donationsCollectionDef.fields,
                def: donationsCollectionDef,
                docId: 'd-norm',
                data: {
                  'titleAr': 'تبرعات قديمة',
                  'visible': true,
                  'order': 1,
                  'methods': ['bank\u001fبنك مصر\u001f\u001f$storedValue\u001f\u001f\u001f'],
                },
                isOwner: true,
                englishEnabled: true,
                onSave: (data) async => payload = data,
              ),
              locale: const Locale('en'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextFormField, 'Category title (Arabic) *'), 'تبرعات جديدة');
        await triggerDocEditorSave(tester);
        await tester.pumpAndSettle();
        return payload;
      }

      final nonCanonicalPayload = await editTitleAndSave('١٢٣٤٥٦٧٨');
      final nonCanonicalMethods = (nonCanonicalPayload?['methods'] as List?)?.cast<String>() ?? const <String>[];
      final canonicalPayload = await editTitleAndSave('12345678');

      expect(
        (
          hasMethodsWhenArabicIndic: nonCanonicalPayload?.containsKey('methods'),
          normalizedValue: nonCanonicalMethods.isNotEmpty
              ? DonationMethod.fromStored(nonCanonicalMethods.single)?.value
              : null,
          hasMethodsWhenCanonical: canonicalPayload?.containsKey('methods'),
          titleSaved: canonicalPayload?['titleAr'],
        ),
        (
          hasMethodsWhenArabicIndic: true,
          normalizedValue: '12345678',
          hasMethodsWhenCanonical: false,
          titleSaved: 'تبرعات جديدة',
        ),
      );
    });
  });

  group('Donations method delete confirmation, Undo, and RTL BiDi labels', () {
    Future<void> pumpDonationsEditor(
      WidgetTester tester, {
      Locale locale = const Locale('ar'),
      List<String> methods = const [
        'bank\u001fبنك مصر\u001fBanque Misr\u001f+20 123-456\u001f\u001f\u001f',
      ],
    }) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: adminTestApp(
            DocEditor(
              title: 'Edit Donation',
              fields: donationsCollectionDef.fields,
              def: donationsCollectionDef,
              docId: 'd1',
              data: {
                'titleAr': 'تبرعات عامة للكنيسة',
                'visible': true,
                'order': 1,
                'methods': methods,
              },
              isOwner: true,
              englishEnabled: true,
              onSave: (_) async {},
            ),
            locale: locale,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('collapsed method delete requires collision-free confirmation, cancels safely, and supports Undo',
        (tester) async {
      await pumpDonationsEditor(tester);

      // Row 0 starts expanded; collapse it to test the collapsed card delete icon.
      final collapseBtn = find.byTooltip('طي وسيلة التحويل');
      await tester.ensureVisible(collapseBtn);
      await tester.tap(collapseBtn);
      await tester.pumpAndSettle();

      final deleteBtn = find.byIcon(Icons.delete_outline).first;
      await tester.ensureVisible(deleteBtn);
      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();

      expect(
        {
          'cancelKey': find.byKey(const ValueKey('confirm-remove-method-cancel')).evaluate().length,
          'okKey': find.byKey(const ValueKey('confirm-remove-method-ok')).evaluate().length,
          'legacyOk': find.byKey(const ValueKey('confirm-ok')).evaluate().length,
          'bidiBody': find.textContaining('بنك مصر · \u2066+20 123-456\u2069').evaluate().isNotEmpty,
        },
        {'cancelKey': 1, 'okKey': 1, 'legacyOk': 0, 'bidiBody': true},
      );

      await tester.tap(find.byKey(const ValueKey('confirm-remove-method-cancel')));
      await tester.pumpAndSettle();
      expect(find.text('· بنك مصر · \u2066+20 123-456\u2069'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.delete_outline).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('confirm-remove-method-ok')));
      await tester.pumpAndSettle();

      expect(
        {
          'rowGone': find.text('· بنك مصر · \u2066+20 123-456\u2069').evaluate().isEmpty,
          'snack': find.text('تم حذف وسيلة التحويل').evaluate().length,
          'undo': find.text('تراجع').evaluate().length,
        },
        {'rowGone': true, 'snack': 1, 'undo': 1},
      );

      await tester.tap(find.text('تراجع'));
      await tester.pumpAndSettle();
      expect(find.text('+20 123-456'), findsOneWidget);
    });

    testWidgets('expanded method delete also opens collision-free confirmation dialog', (tester) async {
      await pumpDonationsEditor(tester);

      // Row 0 starts expanded; tap its Remove button.
      final removeBtn = find.widgetWithText(TextButton, 'إزالة');
      await tester.ensureVisible(removeBtn);
      await tester.tap(removeBtn);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('confirm-remove-method-ok')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('confirm-remove-method-ok')));
      await tester.pumpAndSettle();
      expect(find.text('تم حذف وسيلة التحويل'), findsOneWidget);
    });

    testWidgets('Arabic RTL methods isolate LTR values and use method-specific labels instead of block/row labels',
        (tester) async {
      await pumpDonationsEditor(
        tester,
        methods: const [
          'bank\u001fبنك مصر\u001f\u001f12345-678\u001f\u001f\u001f',
          'instapay\u001f\u001f\u001fchurch@instapay\u001f\u001f\u001f',
        ],
      );

      // Row 0 starts expanded: verify expanded header badge and collapse tooltip.
      expect(
        {
          'collapseMethod': find.byTooltip('طي وسيلة التحويل').evaluate().length,
          'collapseBlock': find.byTooltip('طي الفقرة').evaluate().length,
          'paragraphLeak': find.text('فقرة').evaluate().length,
        },
        {'collapseMethod': 1, 'collapseBlock': 0, 'paragraphLeak': 0},
      );

      // Collapse row 0 so both method rows show collapsed snippets and expand tooltips.
      await tester.ensureVisible(find.byTooltip('طي وسيلة التحويل'));
      await tester.tap(find.byTooltip('طي وسيلة التحويل'));
      await tester.pumpAndSettle();

      expect(
        {
          'bankSnippet': find.text('· بنك مصر · \u206612345-678\u2069').evaluate().length,
          'handleSnippet': find.text('· \u2066church@instapay\u2069').evaluate().length,
          'expandMethod': find.byTooltip('توسيع وسيلة التحويل').evaluate().length,
          'expandBlock': find.byTooltip('توسيع الفقرة').evaluate().length,
          'addMethod': find.text('إضافة وسيلة تحويل').evaluate().length,
          'addRow': find.text('إضافة صف').evaluate().length,
        },
        {
          'bankSnippet': 1,
          'handleSnippet': 1,
          'expandMethod': 2,
          'expandBlock': 0,
          'addMethod': 1,
          'addRow': 0,
        },
      );
    });

    testWidgets('English LTR methods show localized transfer method labels', (tester) async {
      await pumpDonationsEditor(tester, locale: const Locale('en'));

      expect(
        {
          'collapseMethod': find.byTooltip('Collapse transfer method').evaluate().length,
          'addMethod': find.text('Add transfer method').evaluate().length,
          'addRow': find.text('Add row').evaluate().length,
        },
        {'collapseMethod': 1, 'addMethod': 1, 'addRow': 0},
      );

      await tester.ensureVisible(find.byTooltip('Collapse transfer method'));
      await tester.tap(find.byTooltip('Collapse transfer method'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Expand transfer method'), findsOneWidget);
    });
  });

  group('Donations trash restore guard & + Add sync', () {
    testWidgets('blocks restoring a trashed donations doc when another active doc exists (published or hidden)',
        (tester) async {
      for (final scenario in const [
        (
          visible: true,
          locale: Locale('en'),
          expectedMsg: 'Cannot restore this item because an active donations document already exists. Delete the current one first and try again.',
        ),
        (
          visible: false,
          locale: Locale('ar'),
          expectedMsg: 'لا يمكن استرجاع هذا المستند لأن هناك مستند تبرعات نشط بالفعل. احذف المستند الحالي أولًا ثم أعد المحاولة.',
        ),
      ]) {
        final repo = _LiveDonationsBackend(
          initialCollections: {
            'donations': [
              AdminDoc('d-active', {
                'titleAr': 'التبرعات الحالية',
                'visible': scenario.visible,
                'order': 1,
                'methods': ['bank\u001fبنك\u001f\u001f12345\u001f\u001f\u001f'],
              }),
              AdminDoc('d-trashed', {
                'titleAr': 'التبرعات المحذوفة',
                'visible': true,
                'order': 2,
                'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 1)),
                'methods': ['bank\u001fبنك\u001f\u001f67890\u001f\u001f\u001f'],
              }),
            ],
          },
        );
        addTearDown(repo.close);

        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            child: adminTestApp(
              CollectionListScreen(
                repo: repo,
                def: donationsCollectionDef,
                isOwner: true,
              ),
              locale: scenario.locale,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('filter-deleted')));
        await tester.pumpAndSettle();

        final restoreBtn = find.byKey(const ValueKey('restore-donations-d-trashed'));
        expect(restoreBtn, findsOneWidget);
        await tester.tap(restoreBtn);
        await tester.pumpAndSettle();

        expect(
          (
            updates: repo.updates.length,
            snack: find.text(scenario.expectedMsg).evaluate().length,
            stillTrashed: find.byKey(const ValueKey('restore-donations-d-trashed')).evaluate().length,
          ),
          (updates: 0, snack: 1, stillTrashed: 1),
          reason: 'visible=${scenario.visible} locale=${scenario.locale}',
        );
      }
    });

    testWidgets('allows restoring a trashed donations doc when no active doc exists and hides + Add',
        (tester) async {
      final repo = _LiveDonationsBackend(
        initialCollections: {
          'donations': [
            AdminDoc('d-trashed', {
              'titleAr': 'التبرعات المسترجعة',
              'visible': true,
              'order': 1,
              'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 1)),
              'methods': ['bank\u001fبنك\u001f\u001f12345\u001f\u001f\u001f'],
            }),
          ],
        },
      );
      addTearDown(repo.close);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: adminTestApp(
            CollectionListScreen(
              repo: repo,
              def: donationsCollectionDef,
              isOwner: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('admin-add-donations')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('restore-donations-d-trashed')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter-all')));
      await tester.pumpAndSettle();

      expect(
        (
          clearedDeletedAt: repo.updates.any((u) => u.id == 'd-trashed' && u.data['deletedAt'] == null),
          restoredVisible: find.text('التبرعات المسترجعة').evaluate().length,
          addBtn: find.byKey(const ValueKey('admin-add-donations')).evaluate().length,
        ),
        (clearedDeletedAt: true, restoredVisible: 1, addBtn: 0),
      );
    });

    testWidgets('syncs + Add visibility immediately on soft-delete and Undo without waiting for stream emit',
        (tester) async {
      // TestAdminBackend intentionally does not re-emit watch() on update(), proving _undo.onChanged syncs _hasDonationDoc.
      final repo = TestAdminBackend(
        initialCollections: {
          'donations': [
            AdminDoc('d1', {
              'titleAr': 'التبرعات والعشور',
              'visible': true,
              'order': 1,
              'methods': ['bank\u001fبنك\u001f\u001f12345\u001f\u001f\u001f'],
            }),
          ],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: adminTestApp(
            CollectionListScreen(
              repo: repo,
              def: donationsCollectionDef,
              isOwner: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('admin-add-donations')), findsNothing);

      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-d1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('admin-add-donations')), findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('admin-add-donations')), findsNothing);
    });

    testWidgets('blocks Undo of pending donation when another donation was restored during the 10s window',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = _LiveDonationsBackend(
        initialCollections: {
          'donations': [
            AdminDoc('d-active', {
              'titleAr': 'التبرعات القديمة',
              'visible': true,
              'order': 1,
              'methods': ['bank\u001fبنك\u001f\u001f12345\u001f\u001f\u001f'],
            }),
            AdminDoc('d-trashed', {
              'titleAr': 'التبرعات الجديدة',
              'visible': true,
              'order': 2,
              'deletedAt': DateTime.now().toUtc().subtract(const Duration(days: 1)),
              'methods': ['bank\u001fبنك\u001f\u001f67890\u001f\u001f\u001f'],
            }),
          ],
        },
      );
      addTearDown(repo.close);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: adminTestApp(
            CollectionListScreen(
              repo: repo,
              def: donationsCollectionDef,
              isOwner: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await confirmDeleteTap(tester, find.byKey(const ValueKey('delete-d-active')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();
      final restoreBtn = find.byKey(const ValueKey('restore-donations-d-trashed'));
      await tester.ensureVisible(restoreBtn);
      await tester.pump();
      await tester.tap(restoreBtn);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      // Advance past the deferred 2s "Restored" SnackBar so the conflict SnackBar displays.
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      final docs = {for (final d in repo.collections['donations']!) d.id: d};
      final activeStillTrashed = docs['d-active']!.data['deletedAt'] != null;
      final restoredStillActive = docs['d-trashed']!.data['deletedAt'] == null;
      final activeUndoWritten = repo.updates.any(
        (u) => u.id == 'd-active' && u.data.containsKey('deletedAt') && u.data['deletedAt'] == null,
      );
      expect(
        (
          activeUndoWritten: activeUndoWritten,
          activeStillTrashed: activeStillTrashed,
          restoredStillActive: restoredStillActive,
          conflictSnack: find
              .text(
                'Cannot restore this item because an active donations document already exists. Delete the current one first and try again.',
              )
              .evaluate()
              .length,
          addBtn: find.byKey(const ValueKey('admin-add-donations')).evaluate().length,
        ),
        (
          activeUndoWritten: false,
          activeStillTrashed: true,
          restoredStillActive: true,
          conflictSnack: 1,
          addBtn: 0,
        ),
      );
    });
  });
}

class _LiveDonationsBackend extends TestAdminBackend {
  final _ctrl = StreamController<List<AdminDoc>>.broadcast();

  _LiveDonationsBackend({super.initialCollections});

  @override
  Stream<List<AdminDoc>> watch(String collection) {
    if (collection != 'donations') return super.watch(collection);
    return () async* {
      yield List<AdminDoc>.from(collections['donations'] ?? const []);
      yield* _ctrl.stream;
    }();
  }

  @override
  Future<String> save(String collection, String? id, Map<String, dynamic> data) async {
    final savedId = await super.save(collection, id, data);
    if (collection == 'donations') {
      final list = collections.putIfAbsent('donations', () => []);
      list.removeWhere((d) => d.id == savedId);
      list.add(AdminDoc(savedId, Map<String, dynamic>.from(data)));
      if (!_ctrl.isClosed) _ctrl.add(List<AdminDoc>.from(list));
    }
    return savedId;
  }

  @override
  Future<void> update(String collection, String id, Map<String, dynamic> data) async {
    await super.update(collection, id, data);
    if (collection == 'donations' && !_ctrl.isClosed) {
      _ctrl.add(List<AdminDoc>.from(collections['donations'] ?? const []));
    }
  }

  Future<void> close() => _ctrl.close();
}
