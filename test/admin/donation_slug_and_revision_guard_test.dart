import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/collection_list.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/state_switch.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _RevisionRecordingBackend extends TestAdminBackend {
  final List<({String path, List<Map<String, dynamic>> chunks, AdminRevision? revision})> batchSaveCalls = [];
  final List<AdminRevision> revisionCalls = [];

  _RevisionRecordingBackend({super.initialCollections});

  @override
  Future<SaveFreshResult> saveFreshWithRevision(
    String path,
    List<Map<String, dynamic>> chunks, {
    required DateTime? expectedUpdatedAt,
    bool allowCreate = false,
    AdminRevision? revision,
  }) async {
    batchSaveCalls.add((path: path, chunks: chunks, revision: revision));
    if (revision != null) revisionCalls.add(revision);
    final updatedAt = DateTime.utc(2026, 12, 20, 12);
    return (updatedAt: updatedAt, savedRevision: revision);
  }

  @override
  Future<AdminRevision?> saveRevision(
    AdminRevision revision, {
    DateTime? expectedDocUpdatedAt,
  }) async {
    revisionCalls.add(revision);
    return revision;
  }
}

Map<String, dynamic> _donationBlockPageData({
  String slug = 'building-support',
  int order = 1,
}) =>
    {
      'slug': slug,
      'titleAr': 'دعم المبنى',
      'titleEn': 'Building support',
      'visible': true,
      'placement': PagePlacements.link,
      'categoryId': '',
      'order': order,
      'updatedAt': DateTime.utc(2026, 12, 20, 10),
      'blocks': [
        const PageBlock(
          type: BlockTypes.donation,
          textAr: 'تبرعات مبنى الخدمات',
          account: '1234567890',
        ).encode(),
      ],
    };

Map<String, dynamic> _donationsSlugOnlyPageData({int order = 1}) => {
      'slug': 'donations',
      'titleAr': 'التبرعات والعشور',
      'titleEn': 'Donations & Tithes',
      'visible': true,
      'placement': PagePlacements.link,
      'categoryId': '',
      'order': order,
      'blocks': [
        const PageBlock(type: BlockTypes.paragraph, textAr: 'بيانات التبرع').encode(),
      ],
    };

void main() {
  setUpAll(registerAdminStrings);

  final pagesDef = collectionById('pages')!;

  testWidgets(
    'non-owner order update on donation-block page saves order without writing ownerOnly admin_revisions snapshot',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final initialData = _donationBlockPageData();
      final repo = _RevisionRecordingBackend(
        initialCollections: {
          'pages': [AdminDoc('p-don', Map<String, dynamic>.from(initialData))],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            DocEditor(
              title: 'Edit Page',
              fields: pagesDef.fields,
              def: pagesDef,
              docId: 'p-don',
              data: initialData,
              isOwner: false,
              englishEnabled: true,
              repo: repo,
              popOnSave: false,
              onSave: (_) async {},
              onSaveFreshBatch: (chunks, expectedUpdatedAt, revision) => repo.saveFreshWithRevision(
                'pages/p-don',
                chunks,
                expectedUpdatedAt: expectedUpdatedAt,
                revision: revision,
              ),
            ),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('group-advanced')));
      await tester.tap(find.byKey(const ValueKey('group-advanced')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('field-order')), '7');
      await tester.pumpAndSettle();

      await triggerDocEditorSave(tester);
      await tester.pumpAndSettle();
      final confirmOk = find.byKey(const ValueKey('confirm-ok'));
      if (confirmOk.evaluate().isNotEmpty) {
        await tester.tap(confirmOk);
        await tester.pumpAndSettle();
      }

      expect(repo.batchSaveCalls, hasLength(1));
      expect(repo.batchSaveCalls.single.path, 'pages/p-don');
      expect(repo.batchSaveCalls.single.chunks, [
        {'order': 7},
      ]);
      expect(repo.batchSaveCalls.single.revision, isNull);
      expect(repo.revisionCalls, isEmpty);
    },
  );

  testWidgets(
    'non-owner locks ALL fields (including order) in DocEditor and locks row actions in CollectionListScreen for slug == donations',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final slugOnlyData = _donationsSlugOnlyPageData();
      var saveCalls = 0;

      await tester.pumpWidget(
        ProviderScope(
          child: adminTestApp(
            DocEditor(
              title: 'Edit Donations Page',
              fields: pagesDef.fields,
              def: pagesDef,
              docId: 'p-don-slug',
              data: slugOnlyData,
              isOwner: false,
              englishEnabled: true,
              popOnSave: false,
              onSave: (_) async => saveCalls++,
            ),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('donation-block-owner-lock-banner')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const ValueKey('group-advanced')));
      await tester.tap(find.byKey(const ValueKey('group-advanced')));
      await tester.pumpAndSettle();

      expect(tester.widget<AdminStateSwitch>(find.byKey(const ValueKey('field-visible'))).onChanged, isNull);
      expect(tester.widget<TextFormField>(find.byKey(const ValueKey('field-slug'))).enabled, isFalse);

      // Even the order field must be read-only for slug == 'donations'.
      final orderTextField = tester.widget<TextField>(
        find.descendant(of: find.byKey(const ValueKey('field-order')), matching: find.byType(TextField)),
      );
      expect(orderTextField.readOnly, isTrue);
      await tester.enterText(find.byKey(const ValueKey('field-order')), '9');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('unsaved-bar-save')), findsNothing);
      expect(saveCalls, 0);

      // CollectionListScreen locks visibility, delete, reorder, and Trash restore/purge for slug == 'donations'.
      final deletedAt = DateTime.utc(2026, 12, 20);
      final listRepo = TestAdminBackend(
        initialCollections: {
          'pages': [
            AdminDoc('p-don-slug', _donationsSlugOnlyPageData(order: 1)),
            AdminDoc('p-other', {
              'slug': 'parish-guide',
              'titleAr': 'دليل الكنيسة',
              'visible': true,
              'placement': PagePlacements.link,
              'categoryId': '',
              'order': 2,
              'blocks': [const PageBlock(type: BlockTypes.paragraph, textAr: 'عام').encode()],
            }),
            AdminDoc('p-don-slug-trash', {..._donationsSlugOnlyPageData(order: 3), 'deletedAt': deletedAt}),
          ],
        },
      );

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          child: adminTestApp(
            CollectionListScreen(repo: listRepo, def: pagesDef, isOwner: false),
            locale: const Locale('en'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.widget<IconButton>(find.byKey(const ValueKey('visibility-p-don-slug'))).onPressed, isNull);
      expect(tester.widget<TextButton>(find.byKey(const ValueKey('delete-p-don-slug'))).onPressed, isNull);
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('moveUp-p-don-slug'))).onPressed, isNull);
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('moveDown-p-don-slug'))).onPressed, isNull);
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('moveUp-p-other'))).onPressed, isNull);

      await tester.tap(find.byKey(const ValueKey('filter-deleted')));
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextButton>(find.byKey(const ValueKey('restore-pages-p-don-slug-trash'))).onPressed,
        isNull,
      );
      expect(
        tester.widget<TextButton>(find.byKey(const ValueKey('permDelete-pages-p-don-slug-trash'))).onPressed,
        isNull,
      );
    },
  );
}
