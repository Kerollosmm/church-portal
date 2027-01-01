import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/admin_serialization.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/revisions.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void _setViewport(WidgetTester tester, {Size size = const Size(1200, 2200)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

class _RevisionBackend extends TestAdminBackend {
  final Map<String, AdminRevision> revisions;
  Completer<void>? revertGate;

  _RevisionBackend({
    super.initialDocs,
    Map<String, AdminRevision>? revisions,
  }) : revisions = revisions == null ? {} : Map<String, AdminRevision>.of(revisions);

  @override
  Future<AdminRevision?> getRevision(String collection, String docId) async =>
      revisions['$collection/$docId'];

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
    final gate = revertGate;
    if (gate != null && !gate.isCompleted) await gate.future;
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

const _faqFields = [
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

Map<String, dynamic> _donationsData() => {
      'titleAr': 'تبرعات الكنيسة',
      'titleEn': 'Church Donations',
      'slug': 'church-donations',
      'visible': true,
      'order': 10,
      'methods': [
        {'type': 'instapay', 'labelAr': 'إنستاباي الكنيسة', 'instapay': 'church@instapay'},
        {'type': 'wallet', 'labelAr': 'محفظة الكنيسة', 'wallet': '01012345678'},
      ],
    };

Finder _iconButtonByTooltip(String tooltip) =>
    find.byWidgetPredicate((w) => w is IconButton && w.tooltip == tooltip);

void _expectObjectRowButtonsLocked(WidgetTester tester, {required bool locked}) {
  final moveUps = tester.widgetList<IconButton>(_iconButtonByTooltip('Move up'));
  final moveDowns = tester.widgetList<IconButton>(_iconButtonByTooltip('Move down'));
  final removes = tester.widgetList<IconButton>(_iconButtonByTooltip('Remove'));
  final textRemoves = tester.widgetList<TextButton>(find.widgetWithText(TextButton, 'Remove'));
  if (locked) {
    expect(moveUps.every((b) => b.onPressed == null), isTrue);
    expect(moveDowns.every((b) => b.onPressed == null), isTrue);
    expect(removes.every((b) => b.onPressed == null), isTrue);
    expect(textRemoves.every((b) => b.onPressed == null), isTrue);
  } else {
    expect(removes.any((b) => b.onPressed != null) || textRemoves.any((b) => b.onPressed != null), isTrue);
  }
}

Future<void> _testVenueRemovalSerializedDuringAsyncLookup(WidgetTester tester) async {
  _setViewport(tester);
  final firstLookup = Completer<List<AdminDoc>>();
  var loaderCalls = 0;
  final usedDocs = [
    AdminDoc('lit-1', {'venue': 'main_church', 'nameAr': 'قداس', 'visible': true}),
  ];
  await tester.pumpWidget(adminTestApp(
    AdminLiturgiesScope(
      loadLiturgies: () {
        loaderCalls++;
        return loaderCalls == 1 ? firstLookup.future : Future.value(usedDocs);
      },
      child: DocEditor(
        title: 'Season Settings',
        fields: seasonSettingsDoc.fields,
        data: const {
          'venues': [
            {'key': 'main_church', 'labelAr': 'الكنيسة الكبرى', 'labelEn': 'Main church'},
            {'key': 'chapel', 'labelAr': 'كنيسة صغيرة', 'labelEn': 'Chapel'},
          ],
          'audiences': [
            {'key': 'all', 'labelAr': 'الجميع', 'labelEn': 'All'},
          ],
        },
        popOnSave: false,
        onSave: (_) async {},
      ),
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  final firstRemove = find.widgetWithText(TextButton, 'Remove').first;
  await tester.tap(firstRemove);
  await tester.pump();
  await tester.tap(firstRemove, warnIfMissed: false);
  await tester.pump();

  expect(loaderCalls, 1);
  _expectObjectRowButtonsLocked(tester, locked: true);
  final addBtn = tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Add row').first);
  expect(addBtn.onPressed, isNull);

  firstLookup.complete(usedDocs);
  await tester.pumpAndSettle();

  expect(find.byKey(const Key('programOptionInUseDialog')), findsOneWidget);
  _expectObjectRowButtonsLocked(tester, locked: true);

  await tester.tap(find.byKey(const Key('programOptionInUse-cancel')));
  await tester.pumpAndSettle();
  _expectObjectRowButtonsLocked(tester, locked: false);
  expect(find.byKey(const Key('programOptionInUseDialog')), findsNothing);
}

Future<void> _testDonationMethodDoubleTapAndBusyUndoSuppression(WidgetTester tester) async {
  _setViewport(tester);
  final editorKey = GlobalKey<DocEditorState>();
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      key: editorKey,
      title: 'Donations',
      fields: donationsCollectionDef.fields,
      def: donationsCollectionDef,
      isOwner: true,
      data: _donationsData(),
      popOnSave: false,
      onSave: (_) async {},
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  final removeIcon = _iconButtonByTooltip('Remove').first;
  await tester.ensureVisible(removeIcon);
  await tester.pumpAndSettle();
  await tester.tap(removeIcon);
  await tester.tap(removeIcon, warnIfMissed: false);
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('confirm-remove-method-dialog')), findsOneWidget);
  expect(find.byType(CircularProgressIndicator), findsNothing);
  _expectObjectRowButtonsLocked(tester, locked: true);
  final addMethodBtn = tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Add transfer method'));
  expect(addMethodBtn.onPressed, isNull);

  await tester.tap(find.byKey(const ValueKey('confirm-remove-method-ok')));
  await tester.pumpAndSettle();
  expect((editorKey.currentState!.collect()['methods'] as List).length, 1);
  expect(find.byType(SnackBarAction), findsOneWidget);

  // Open a second removal dialog on the remaining expanded method while Undo snackbar is active -> Undo must no-op.
  final nextRemoveBtn = find.widgetWithText(TextButton, 'Remove').first;
  await tester.ensureVisible(nextRemoveBtn);
  await tester.tap(nextRemoveBtn);
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('confirm-remove-method-dialog')), findsOneWidget);
  tester.widget<SnackBarAction>(find.byType(SnackBarAction)).onPressed();
  await tester.pump();
  expect((editorKey.currentState!.collect()['methods'] as List).length, 1);

  await tester.tap(find.byKey(const ValueKey('confirm-remove-method-cancel')));
  await tester.pump(const Duration(seconds: 7));
  await tester.pumpAndSettle();
  expect((editorKey.currentState!.collect()['methods'] as List).length, 1);
  expect(tester.takeException(), isNull);
}

Future<void> _testControlsDisabledDuringInFlightSave(WidgetTester tester) async {
  _setViewport(tester);
  final saveGate = Completer<void>();
  final editorKey = GlobalKey<DocEditorState>();
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      key: editorKey,
      title: 'Assistant FAQs',
      fields: _faqFields,
      data: const {
        'faqs': [
          {'q': 'Mass time?', 'a': '8:00 AM'},
          {'q': 'Location?', 'a': 'Street 45'},
        ],
      },
      popOnSave: false,
      onSave: (_) => saveGate.future,
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const Key('faq-q-0')), 'Updated mass time?');
  await tester.pumpAndSettle();
  await triggerDocEditorSave(tester);
  await tester.pump();

  expect(tester.widget<OutlinedButton>(find.byKey(const Key('faq-add-row'))).onPressed, isNull);
  expect(tester.widget<IconButton>(find.byKey(const Key('faq-remove-0'))).onPressed, isNull);

  saveGate.complete();
  await tester.pumpAndSettle();
  expect(tester.widget<OutlinedButton>(find.byKey(const Key('faq-add-row'))).onPressed, isNotNull);
  expect(tester.widget<IconButton>(find.byKey(const Key('faq-remove-0'))).onPressed, isNotNull);
}

Future<void> _testUndoFlushedBeforeRevertAndCancel(WidgetTester tester) async {
  _setViewport(tester);
  final repo = _RevisionBackend(
    initialDocs: {
      'settings/assistant': {
        'faqs': [
          {'q': 'Mass time?', 'a': '8:00 AM'},
          {'q': 'Location?', 'a': 'Street 45'},
        ],
        'updatedAt': DateTime.utc(2026, 11, 2),
      },
    },
    revisions: {
      'settings/assistant': AdminRevision(
        docPath: 'settings/assistant',
        collection: 'settings',
        docId: 'assistant',
        previous: const {
          'faqs': [
            {'q': 'Old question?', 'a': 'Old answer'},
          ],
        },
        removedKeys: const [],
        savedAt: DateTime.utc(2026, 11, 1, 10),
        savedBy: 'admin@church.org',
      ),
    },
  );
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'Assistant FAQs',
      fields: _faqFields,
      repo: repo,
      revisionPath: 'settings/assistant',
      data: repo.docs['settings/assistant'],
      popOnSave: false,
      onSave: (_) async {},
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  // Remove FAQ -> Undo snackbar visible -> Revert flushes and hides snackbar before dialog.
  await tester.tap(find.byKey(const Key('faq-remove-1')));
  await tester.pumpAndSettle();
  expect(find.text('Question removed'), findsOneWidget);

  await tester.tap(find.byKey(const Key('editor-revert-last-save')));
  await tester.pumpAndSettle();
  expect(find.byType(AlertDialog), findsOneWidget);
  expect(find.text('Question removed'), findsNothing);
  expect(tester.widget<OutlinedButton>(find.byKey(const Key('faq-add-row'))).onPressed, isNull);
  expect(tester.widget<IconButton>(find.byKey(const Key('faq-remove-0'))).onPressed, isNull);
  await tester.tap(find.byKey(const ValueKey('confirm-cancel')));
  await tester.pumpAndSettle();
  expect(tester.widget<OutlinedButton>(find.byKey(const Key('faq-add-row'))).onPressed, isNotNull);
  expect(tester.widget<IconButton>(find.byKey(const Key('faq-remove-0'))).onPressed, isNotNull);

  // Remove remaining FAQ -> Undo snackbar visible -> Cancel flushes and hides snackbar before discard dialog.
  await tester.tap(find.byKey(const Key('faq-remove-0')));
  await tester.pumpAndSettle();
  expect(find.text('Question removed'), findsOneWidget);

  await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
  await tester.pumpAndSettle();
  expect(find.byType(AlertDialog), findsOneWidget);
  expect(find.text('Question removed'), findsNothing);
  await tester.tap(find.text('Keep editing'));
  await tester.pump(const Duration(seconds: 7));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _testUndoFlushedBeforeRestoreSeasonPreset(WidgetTester tester) async {
  _setViewport(tester, size: const Size(1200, 2600));
  final start = DateTime.utc(2027, 4, 25, 4);
  final end = DateTime.utc(2027, 5, 1, 22);
  final preset = SeasonPreset(
    seasonId: 'hw27',
    seasonKey: 'holy_week',
    startsAt: start,
    endsAt: end,
    options: const [PresetOption.hideMeetings, PresetOption.replaceRegular],
    previous: const {PresetPrev.seasonActive: false, PresetPrev.replacesRegular: false},
    isStaged: false,
  );
  final season = {
    'key': 'holy_week',
    'nameAr': 'أسبوع الآلام',
    'nameEn': 'Holy Week',
    'startsAt': start,
    'endsAt': end,
    'active': true,
    'replacesRegular': true,
    'updatedAt': DateTime.utc(2027, 4, 19, 8),
  };
  final liturgies = [
    AdminDoc('lit-1', {
      'seasonKey': 'holy_week',
      'nameAr': 'قداس أحد الشعانين',
      'date': DateTime.utc(2027, 4, 25),
      'start': '07:00',
      'end': '10:00',
      'type': 'mass',
      'visible': true,
      'order': 10,
    }),
  ];
  final repo = TestAdminBackend(
    initialCollections: {'seasons': [AdminDoc('hw27', season)], 'liturgies': liturgies},
    initialDocs: {'settings/features': {'seasonPreset': preset.toMap()}, 'seasons/hw27': season},
  );
  final def = collectionById('seasons')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: def.labelEn,
      fields: def.fields,
      def: def,
      repo: repo,
      docId: 'hw27',
      linkedServices: liturgies,
      now: () => DateTime.utc(2027, 4, 20, 10),
      data: season,
      popOnSave: false,
      onSave: (_) async {},
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.byKey(const Key('sp-del-0')));
  await tester.tap(find.byKey(const Key('sp-del-0')));
  await tester.pumpAndSettle();
  expect(find.text('Prayer removed from schedule'), findsOneWidget);

  await tester.ensureVisible(find.byKey(const Key('ws-restore-preset')));
  await tester.tap(find.byKey(const Key('ws-restore-preset')));
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('ws-restore-preset-dialog')), findsOneWidget);
  expect(find.text('Prayer removed from schedule'), findsNothing);

  await tester.tap(find.byKey(const Key('ws-restore-preset-cancel')));
  await tester.pump(const Duration(seconds: 7));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

void main() {
  setUpAll(CairoTime.ensureInitialized);
  testWidgets(
    'venue removal serializes async AdminLiturgiesScope lookup and locks row controls',
    _testVenueRemovalSerializedDuringAsyncLookup,
  );
  testWidgets(
    'donation method double-tap opens 1 dialog, locks controls, and suppresses Undo while busy',
    _testDonationMethodDoubleTapAndBusyUndoSuppression,
  );
  testWidgets(
    'FAQ add and remove controls stay disabled during in-flight save',
    _testControlsDisabledDuringInFlightSave,
  );
  testWidgets(
    'revert and cancel flush and hide pending removal-undo snackbar before opening dialogs',
    _testUndoFlushedBeforeRevertAndCancel,
  );
  testWidgets(
    'restore season preset flushes and hides pending removal-undo snackbar before opening dialog',
    _testUndoFlushedBeforeRestoreSeasonPreset,
  );
}
