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

    testWidgets('owner sees nav-donations, 3 starter templates on + Add, and saves with 0 admin_revisions writes',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(
        initialCollections: {
          'donations': [
            AdminDoc('d1', {
              'titleAr': 'تبرعات عامة للكنيسة',
              'visible': true,
              'order': 1,
              'methods': ['bank\u001fبنك مصر\u001f\u001f12345\u001f\u001f\u001f'],
            }),
          ],
        },
      );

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
      expect(find.byKey(const ValueKey('nav-donations')), findsOneWidget);
      expect(find.text('تبرعات عامة للكنيسة'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.add).first);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('addDonation-blank')), findsOneWidget);
      expect(find.byKey(const Key('addDonation-tmpl-0')), findsOneWidget);
      expect(find.byKey(const Key('addDonation-tmpl-1')), findsOneWidget);
      expect(find.byKey(const Key('addDonation-tmpl-2')), findsOneWidget);

      await tester.tap(find.byKey(const Key('addDonation-tmpl-0')));
      await tester.pumpAndSettle();

      final saveBtn = find.byKey(const Key('editor-save'));
      await tester.ensureVisible(saveBtn);
      await tester.pump();
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      expect(await repo.getCollectionOnce(adminRevisionsCollection), isEmpty);
      final saved = repo.savedDocs.where((d) => d.collection == 'donations').toList();
      expect(saved.length, 1);
      expect(saved.single.data['titleAr'], 'تبرعات عامة للكنيسة');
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
      final saveBtn = find.byKey(const Key('editor-save'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();
      expect(find.textContaining('valid Egyptian mobile number'), findsOneWidget);

      // Expand row 1 (bank with bad IBAN) -> row 0 collapses with error banner; Save shows IBAN error
      final expandIcon = find.byIcon(Icons.expand_more).first;
      await tester.ensureVisible(expandIcon);
      await tester.tap(expandIcon);
      await tester.pumpAndSettle();
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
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

      final saveBtn = find.byKey(const Key('editor-save'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      final savedMethods = (savedPayload?['methods'] as List?)?.cast<String>() ?? const <String>[];
      final m0 = savedMethods.isNotEmpty ? DonationMethod.fromStored(savedMethods[0]) : null;
      final m1 = savedMethods.length > 1 ? DonationMethod.fromStored(savedMethods[1]) : null;
      expect(
        (count: savedMethods.length, bankVal: m0?.value, bankIban: m0?.iban, walletVal: m1?.value),
        (count: 2, bankVal: '12345678', bankIban: 'EG380019000500000000263180002', walletVal: '01001234567'),
      );
    });
  });
}
