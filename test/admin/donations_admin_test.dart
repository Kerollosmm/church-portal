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
          addFab: find.byType(FloatingActionButton).evaluate().length,
        ),
        (nav: 1, addFab: 1),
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
          addFabAfterSave: find.byType(FloatingActionButton).evaluate().length,
        ),
        (revisionsEmpty: true, savedCount: 1, savedTitle: 'التبرعات والعشور', addFabAfterSave: 0),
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
            addFab: find.byType(FloatingActionButton).evaluate().length,
            addIcon: find.byIcon(Icons.add).evaluate().length,
          ),
          (existingTitle: 1, addFab: 0, addIcon: 0),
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

  Future<void> close() => _ctrl.close();
}
