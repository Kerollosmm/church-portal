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

    testWidgets('owner sees nav-donations, 1 unified starter template on + Add, and saves with 0 admin_revisions writes',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final repo = TestAdminBackend(
        initialCollections: {
          'donations': [
            AdminDoc('d1', {
              'titleAr': 'التبرعات والعشور',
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
      expect(
        (
          nav: find.byKey(const ValueKey('nav-donations')).evaluate().length,
          existingTitle: find.text('التبرعات والعشور').evaluate().length,
        ),
        (nav: 1, existingTitle: 1),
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

      final saveBtn = find.byKey(const Key('editor-save'));
      await tester.ensureVisible(saveBtn);
      await tester.pump();
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      final saved = repo.savedDocs.where((d) => d.collection == 'donations').toList();
      expect(
        (
          revisionsEmpty: (await repo.getCollectionOnce(adminRevisionsCollection)).isEmpty,
          savedCount: saved.length,
          savedTitle: saved.single.data['titleAr'],
        ),
        (revisionsEmpty: true, savedCount: 1, savedTitle: 'التبرعات والعشور'),
      );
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
  });
}
