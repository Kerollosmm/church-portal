import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/assistant_conversation.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/contact_categories.dart';
import 'package:church_portal/domain/custom_content.dart';
import 'package:church_portal/domain/features.dart';
import 'package:church_portal/domain/models.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_draft_store.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_schedule_boundaries.dart';
import 'package:church_portal/ui/admin/admin_validation_feedback.dart';
import 'package:church_portal/ui/admin/confirm_named.dart';
import 'package:church_portal/ui/admin/contact_admin.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/features_editor.dart';
import 'package:church_portal/ui/admin/responsive_layout.dart';
import 'package:church_portal/ui/admin/save_diff.dart';
import 'package:church_portal/ui/admin/unsaved_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _MemDraftStorage implements DraftKeyValueStorage {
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

class _DelayedRevertBackend extends TestAdminBackend {
  final Completer<void> revertGate = Completer<void>();
  final AdminRevision storedRevision;

  _DelayedRevertBackend(this.storedRevision, {super.initialCollections, super.initialDocs});

  @override
  Future<AdminRevision?> getRevision(String collection, String docId) async =>
      collection == storedRevision.collection && docId == storedRevision.docId ? storedRevision : null;

  @override
  Future<RevertResult> revertWithRevision({
    required AdminRevision revision,
    required List<Map<String, dynamic>> docWriteChunks,
    required Map<String, dynamic> currentDocData,
    required DateTime? expectedDocUpdatedAt,
    required DateTime? expectedRevSavedAt,
    required AdminRevision? Function(Map<String, dynamic> preRevertDoc, AdminRevision currentRev) buildSwappedRevision,
    RevertExtraPlan? extraPlan,
  }) async {
    await revertGate.future;
    return super.revertWithRevision(
      revision: revision,
      docWriteChunks: docWriteChunks,
      currentDocData: currentDocData,
      expectedDocUpdatedAt: expectedDocUpdatedAt,
      expectedRevSavedAt: expectedRevSavedAt,
      buildSwappedRevision: buildSwappedRevision,
      extraPlan: extraPlan,
    );
  }
}

void main() {
  setUpAll(CairoTime.ensureInitialized);

  testWidgets('FeaturesEditor._applyRestoredDraft preserves non-serialized fields and pageReset schedules draft save',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final store = AdminDraftStore(storage: _MemDraftStorage());
    const preset = SeasonPreset(seasonId: 's1', seasonKey: 'holy_week', options: [PresetOption.weddingOff]);
    final initial = FeatureSettings.defaults.copyWith(
      heroTitleAr: 'عنوان أصلي',
      weddingBookingOff: true,
    ).withSeasonPreset(preset);
    store.saveFormDraft(
      uid: 'u-feat',
      formId: 'features_editor',
      values: {'heroTitleAr': 'عنوان مسترد'},
    );

    tester.view.physicalSize = const Size(1200, 9000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final editorKey = GlobalKey<FeaturesEditorState>();
    await tester.pumpWidget(adminTestApp(
      FeaturesEditor(
        key: editorKey,
        initial: initial,
        draftStore: store,
        draftUid: 'u-feat',
        onSave: (_) async {},
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
    await tester.pumpAndSettle();

    final collected = editorKey.currentState!.collect();
    expect(collected.heroTitleAr, 'عنوان مسترد');
    expect(collected.seasonPreset?.seasonId, 's1');
    expect(collected.weddingBookingOff, isTrue);

    await tester.tap(find.byKey(const ValueKey('features-tab-pages')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-about')));
    await tester.pumpAndSettle();
    final aboutTitle = find.byKey(const ValueKey('features-page-about-titleAr'));
    await tester.ensureVisible(aboutTitle);
    await tester.enterText(aboutTitle, 'عنوان مخصص');
    await tester.pump(const Duration(milliseconds: 1600));
    expect(store.loadFormDraft(uid: 'u-feat', formId: 'features_editor')?.values['pageHeaders'], isNotNull);

    final resetBtn = find.byKey(const ValueKey('pageReset-about'));
    await tester.ensureVisible(resetBtn);
    await tester.tap(resetBtn);
    await tester.pump(const Duration(milliseconds: 1600));
    final savedAfterReset = store.loadFormDraft(uid: 'u-feat', formId: 'features_editor');
    expect((savedAfterReset?.values['pageHeaders'] as Map?)?['about'], isNull);
  });

  testWidgets(
      'DocEditor disables draft banner while reverting, suppresses collapsed required badge until submit, and notifies onClean on revert',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final t1 = DateTime.utc(2027, 4, 1, 9);
    final def = collectionById('pages')!;
    final store = AdminDraftStore(storage: _MemDraftStorage());
    store.saveDraft(
      uid: 'u-doc',
      collection: 'pages',
      docId: 'p1',
      values: {'titleAr': 'عنوان مسودة', 'slug': 'p1'},
    );
    final rev = AdminRevision(
      collection: 'pages',
      docId: 'p1',
      docPath: 'pages/p1',
      previous: const {'titleAr': 'عنوان قديم', 'blocks': <Map<String, dynamic>>[]},
      savedBy: 'admin@church.org',
      savedAt: t1,
      ownerOnly: false,
    );
    final pageData = {
      'titleAr': 'عنوان حالي',
      'slug': 'p1',
      'blocks': [
        {'type': BlockTypes.paragraph, 'textAr': ''},
      ],
      'updatedAt': t1,
    };
    final repo = _DelayedRevertBackend(
      rev,
      initialCollections: {'pages': [AdminDoc('p1', Map<String, dynamic>.from(pageData))]},
      initialDocs: {'pages/p1': Map<String, dynamic>.from(pageData)},
    );

    var cleanCalls = 0;
    await tester.pumpWidget(adminTestApp(
      DocEditor(
        title: def.labelAr,
        fields: def.fields,
        def: def,
        docId: 'p1',
        repo: repo,
        draftStore: store,
        draftUid: 'u-doc',
        data: Map<String, dynamic>.from(pageData),
        popOnSave: false,
        onClean: () => cleanCalls++,
        onSave: (_) async {},
      ),
    ));
    await tester.pumpAndSettle();

    // Collapsed block with missing required bodyAr must NOT show red error badge before submit!
    expect(find.byType(AdminPanelErrorBadge), findsNothing);

    // Start reverting -> while reverting, draft banner restore/discard buttons MUST be disabled!
    await tester.tap(find.byKey(const Key('editor-revert-last-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-ok')));
    await tester.pump();
    await tester.pump();

    final restoreBtn = tester.widget<FilledButton>(find.byKey(const ValueKey('draft-restore-btn')));
    final discardBtn = tester.widget<TextButton>(find.byKey(const ValueKey('draft-discard-btn')));
    expect(restoreBtn.onPressed, isNull);
    expect(discardBtn.onPressed, isNull);

    repo.revertGate.complete();
    await tester.pumpAndSettle();
    expect(cleanCalls, greaterThanOrEqualTo(1));
  });

  testWidgets('confirmSaveDiff excludes duplicate child semantics inside diff rows', (tester) async {
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(adminTestApp(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => confirmSaveDiff(
              context,
              const SaveDiffSummary(
                rows: [SaveDiffRow(label: 'Title', oldValue: 'A', newValue: 'B')],
              ),
            ),
            child: const Text('open'),
          ),
        ),
        locale: const Locale('en'),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('save-diff-list')),
          matching: find.byWidgetPredicate((w) => w is ExcludeSemantics && w.excluding),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
      await tester.pumpAndSettle();
    } finally {
      handle.dispose();
    }
  });

  test('regular liturgy expiry, scheduled status, and boundary check parse dates and trim seasonKey', () {
    final nowCairo = CairoTime.at(2026, 5, 10, 9);
    expect(
      isExpiredAdminDoc('liturgies', {'date': '', 'seasonKey': '   ', 'validUntil': DateTime.utc(2026, 5, 1)}, nowCairo),
      isTrue,
    );
    expect(
      isScheduledAdminDoc('liturgies', {'date': 'not-a-date', 'seasonKey': '   ', 'validFrom': DateTime.utc(2026, 6, 1)}, nowCairo),
      isTrue,
    );

    final boundary = computeNearestAdminScheduleBoundaryUtc(
      AdminScheduleBoundaryInput(
        collectionName: 'liturgies',
        docs: [AdminDoc('l1', {'date': 'not-a-date', 'seasonKey': '  ', 'validFrom': DateTime.utc(2026, 6, 1)})],
        nowUtc: DateTime.utc(2026, 5, 1),
      ),
    );
    expect(boundary, isNotNull);
  });

  test('assistant follow-up topic matcher handles -es and -ies English plurals', () {
    final ranked = rankAssistantFollowUps(
      candidates: const [
        'What are the parish phone numbers?',
        'What are the church activities?',
      ],
      askedQuestions: const [],
      lastQuestion: 'Any fun activity on Friday?',
    );
    expect(ranked.first, 'What are the church activities?');

    final liturgyRanked = rankAssistantFollowUps(
      candidates: const [
        'What are the parish phone numbers?',
        'When do liturgies start?',
      ],
      askedQuestions: const [],
      lastQuestion: 'What time is morning liturgy?',
    );
    expect(liturgyRanked.first, 'When do liturgies start?');

    final massRanked = rankAssistantFollowUps(
      candidates: const [
        'What are the parish phone numbers?',
        'When are the masses?',
      ],
      askedQuestions: const [],
      lastQuestion: 'What time is Friday mass?',
    );
    expect(massRanked.first, 'When are the masses?');
  });

  testWidgets('adminPinnedTabBarHeader becomes scrollable when 360px scales with large textScale', (tester) async {
    tester.view.physicalSize = const Size(420, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final tabController = TabController(length: 3, vsync: const TestVSync());
    addTearDown(tabController.dispose);

    await tester.pumpWidget(adminTestApp(
      MediaQuery(
        data: const MediaQueryData(size: Size(420, 600), textScaler: TextScaler.linear(1.25)),
        child: CustomScrollView(
          slivers: [
            Builder(
              builder: (context) => adminPinnedTabBarHeader(
                context,
                controller: tabController,
                tabs: const [
                  AdminTabSpec(ValueKey('t1'), 'Tab One'),
                  AdminTabSpec(ValueKey('t2'), 'Tab Two'),
                  AdminTabSpec(ValueKey('t3'), 'Tab Three'),
                ],
                backgroundColor: Colors.white,
                labelColor: Colors.black,
                unselectedLabelColor: Colors.grey,
                indicatorColor: Colors.blue,
              ),
            ),
          ],
        ),
      ),
      locale: const Locale('en'),
    ));
    await tester.pumpAndSettle();
    expect(tester.widget<TabBar>(find.byType(TabBar)).isScrollable, isTrue);
  });

  testWidgets('ContactCategoriesScreen disables draft banner and controls while saving', (tester) async {
    final first = ContactSettings.defaults.categories.first;
    final repo = _DelayedContactSaveBackend(
      initialDocs: {
        'settings/contact': ContactSettings.defaults.toMap(),
      },
    );
    final store = AdminDraftStore(storage: _MemDraftStorage());
    store.saveFormDraft(
      uid: 'u-contact-lock',
      formId: 'contact_admin',
      values: {
        'categories': [
          for (final c in ContactSettings.defaults.categories) c.toMap(),
        ],
        'retiredSubtypes': const <String>[],
      },
    );

    await tester.pumpWidget(adminTestApp(
      ContactCategoriesScreen(repo: repo, draftStore: store, draftUid: 'u-contact-lock'),
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
    await tester.enterText(
      find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key as ValueKey<String>).value.startsWith('catLabelAr-${first.slot}-'),
      ),
      'استفسار محدث',
    );
    await tester.pump();

    await tester.tap(find.descendant(of: find.byType(UnsavedBar), matching: find.byType(FilledButton)));
    await tester.pump();

    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('draft-restore-btn'))).onPressed, isNull);
    expect(tester.widget<TextButton>(find.byKey(const ValueKey('draft-discard-btn'))).onPressed, isNull);
    expect(
      (tester.widget(find.byKey(const Key('addContactCat'))) as ButtonStyleButton).onPressed,
      isNull,
    );

    repo.saveGate.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
    expect(
      (tester.widget(find.byKey(const Key('addContactCat'))) as ButtonStyleButton).onPressed,
      isNotNull,
    );
  });
}

class _DelayedContactSaveBackend extends TestAdminBackend {
  final Completer<void> saveGate = Completer<void>();

  _DelayedContactSaveBackend({super.initialDocs});

  @override
  Future<void> saveDocsFresh(
    List<String> paths,
    Map<String, Map<String, dynamic>> Function(Map<String, Map<String, dynamic>?> current) plan,
  ) async {
    await saveGate.future;
    return super.saveDocsFresh(paths, plan);
  }
}
