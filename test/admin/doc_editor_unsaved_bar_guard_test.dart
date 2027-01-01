import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/unsaved_bar.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  group('DocEditor create-bar visibility and unsaved-guard state', () {
    testWidgets(
      'blank pushed form shows neutral create bar, validates on Save, and closes without discard dialog when clean',
      _testBlankPushedFormCleanLifecycle,
    );
    testWidgets(
      'blank pushed form switches to unsaved copy + guard on edit and reverts cleanly',
      _testBlankPushedFormEditAndRevert,
    );
    testWidgets(
      'prefilled/duplicated pushed draft shows unsaved-draft copy and guards Back, browser Back, and Cancel',
      _testPrefilledDraftGuardsAllExits,
    );
    testWidgets(
      'floating undo SnackBar uses 80 px bottom margin on unedited blank pushed form and prefilled draft',
      _testUndoSnackBarMarginClearsBottomBar,
    );
    testWidgets(
      'embedded clean DocEditor (popOnSave: false) keeps UnsavedBar hidden until edited',
      _testEmbeddedCleanKeepsBarHidden,
    );
    testWidgets(
      'UnsavedBar renders with zero overflow at 320 px and 200% scale across all three copy states in AR and EN',
      _testUnsavedBarAllCopyStatesNarrowReflow,
    );
    testWidgets(
      'partial first-save failure on prefilled document keeps Save/Cancel bar visible, guards exit, and retries uncommitted blocks',
      _testPartialFirstSaveKeepsBottomBarAndRetriesBlocks,
    );
  });
}

Future<void> _pushEditor(
  WidgetTester tester, {
  required Widget Function() buildEditor,
  Locale locale = const Locale('ar'),
}) async {
  await tester.pumpWidget(KeyedSubtree(
    key: UniqueKey(),
    child: adminTestApp(
      Builder(
        builder: (context) => ElevatedButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => buildEditor())),
          child: const Text('Open'),
        ),
      ),
      locale: locale,
    ),
  ));
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

Future<void> _testBlankPushedFormCleanLifecycle(WidgetTester tester) async {
  final def = collectionById('priests')!;
  var saveCalls = 0;
  Widget buildBlank() => DocEditor(
        title: 'إضافة كاهن',
        fields: def.fields,
        def: def,
        popOnSave: true,
        onSave: (_) async => saveCalls++,
      );

  await _pushEditor(tester, buildEditor: buildBlank, locale: const Locale('ar'));
  expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);
  expect(find.text(adminStrings['newItemBarText']![0]), findsOneWidget);
  expect(find.text(adminStrings['unsavedBarText']![0]), findsNothing);

  // Tapping Save directly runs validation without requiring prior edits.
  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();
  expect(saveCalls, 0);
  expect(find.byType(DocEditor), findsOneWidget);

  // Cancel closes immediately with no discard dialog while untouched.
  await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('discard-keep')), findsNothing);
  expect(find.byType(DocEditor), findsNothing);

  // Reopen in English and verify Back also closes without discard dialog.
  await _pushEditor(tester, buildEditor: buildBlank, locale: const Locale('en'));
  expect(find.text(adminStrings['newItemBarText']![1]), findsOneWidget);
  tester.state<NavigatorState>(find.byType(Navigator)).maybePop();
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('discard-keep')), findsNothing);
  expect(find.byType(DocEditor), findsNothing);
}

Future<void> _testBlankPushedFormEditAndRevert(WidgetTester tester) async {
  final def = collectionById('priests')!;
  await _pushEditor(
    tester,
    locale: const Locale('en'),
    buildEditor: () => DocEditor(
      title: 'Add Priest',
      fields: def.fields,
      def: def,
      popOnSave: true,
      onSave: (_) async {},
    ),
  );
  expect(find.text(adminStrings['newItemBarText']![1]), findsOneWidget);

  // Edit switches copy to unsavedBarText and activates discard confirmation.
  await tester.enterText(find.byKey(const Key('field-name')), 'Fr. Mark');
  await tester.pump();
  expect(find.text(adminStrings['unsavedBarText']![1]), findsOneWidget);

  await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('discard-keep')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('discard-keep')));
  await tester.pumpAndSettle();

  // Reverting back to initial returns to clean create-bar state with no guard.
  await tester.enterText(find.byKey(const Key('field-name')), '');
  await tester.pump();
  expect(find.text(adminStrings['newItemBarText']![1]), findsOneWidget);

  await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('discard-keep')), findsNothing);
  expect(find.byType(DocEditor), findsNothing);
}

Future<void> _testPrefilledDraftGuardsAllExits(WidgetTester tester) async {
  final def = collectionById('priests')!;
  await _pushEditor(
    tester,
    locale: const Locale('ar'),
    buildEditor: () => DocEditor(
      title: 'نسخة من كاهن',
      fields: def.fields,
      def: def,
      popOnSave: true,
      newDefaults: const {'name': 'أبونا مكسيموس (نسخة)'},
      onSave: (_) async {},
    ),
  );
  expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);
  expect(find.text(adminStrings['unsavedDraftBarText']![0]), findsOneWidget);

  // 1. In-app Back prompts discard before any edit.
  tester.state<NavigatorState>(find.byType(Navigator)).maybePop();
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('discard-keep')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('discard-keep')));
  await tester.pumpAndSettle();

  // 2. Browser Back (popstate) prompts discard before any edit.
  final popFuture = debugSimulatePopState();
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('discard-keep')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('discard-keep')));
  await tester.pumpAndSettle();
  expect(await popFuture, isFalse);

  // 3. Editing switches to unsavedBarText; reverting returns to unsavedDraftBarText.
  await tester.enterText(find.byKey(const Key('field-name')), 'أبونا مكسيموس المعدل');
  await tester.pump();
  expect(find.text(adminStrings['unsavedBarText']![0]), findsOneWidget);
  await tester.enterText(find.byKey(const Key('field-name')), 'أبونا مكسيموس (نسخة)');
  await tester.pump();
  expect(find.text(adminStrings['unsavedDraftBarText']![0]), findsOneWidget);

  // 4. Cancel prompts discard and confirming closes the editor.
  await tester.tap(find.byKey(const ValueKey('unsaved-bar-cancel')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('discard-confirm')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('discard-confirm')));
  await tester.pumpAndSettle();
  expect(find.byType(DocEditor), findsNothing);
}

Future<void> _testUndoSnackBarMarginClearsBottomBar(WidgetTester tester) async {
  tester.view.physicalSize = const Size(900, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final fields = [
    FieldDef('title', 'العنوان', 'Title', FieldType.text),
    FieldDef(
      'blocks',
      'العناصر',
      'Blocks',
      FieldType.objectList,
      subFields: [FieldDef('label', 'الاسم', 'Label', FieldType.text)],
    ),
  ];

  for (final defaults in const [<String, Object?>{}, <String, Object?>{'title': 'Draft copy'}]) {
    await _pushEditor(
      tester,
      locale: const Locale('en'),
      buildEditor: () => DocEditor(
        title: 'Item',
        fields: fields,
        popOnSave: true,
        newDefaults: defaults,
        onSave: (_) async {},
      ),
    );
    // Add a block then remove it so _dirty returns to false while showBottomBar is true.
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    await tester.tap(find.text(adminStrings['remove']![1]));
    await tester.pump();

    final state = tester.state<DocEditorState>(find.byType(DocEditor));
    expect(state.dirty, isFalse);
    expect(state.showBottomBar, isTrue);
    final snack = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snack.behavior, SnackBarBehavior.floating);
    expect(snack.margin, const EdgeInsets.fromLTRB(16, 0, 16, 80));
  }
}

Future<void> _testEmbeddedCleanKeepsBarHidden(WidgetTester tester) async {
  final def = collectionById('priests')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'Priest',
      fields: def.fields,
      def: def,
      popOnSave: false,
      onSave: (_) async {},
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);

  await tester.enterText(find.byKey(const Key('field-name')), 'Fr. John');
  await tester.pump();
  expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);
  expect(find.text(adminStrings['unsavedBarText']![1]), findsOneWidget);
}

Future<void> _testUnsavedBarAllCopyStatesNarrowReflow(WidgetTester tester) async {
  tester.view.physicalSize = const Size(320, 800);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = 2.0;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  const keys = ['unsavedBarText', 'unsavedDraftBarText', 'newItemBarText'];
  for (final locale in const [Locale('ar'), Locale('en')]) {
    final idx = locale.languageCode == 'ar' ? 0 : 1;
    for (final key in keys) {
      final label = adminStrings[key]![idx];
      await tester.pumpWidget(adminTestApp(
        Scaffold(
          bottomNavigationBar: UnsavedBar(
            dirty: true,
            message: label,
            onSave: () {},
            onCancel: () {},
          ),
        ),
        locale: locale,
      ));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'Overflow for $key ($locale)');
      expect(find.text(label), findsOneWidget);
    }
  }
}

Future<void> _testPartialFirstSaveKeepsBottomBarAndRetriesBlocks(WidgetTester tester) async {
  final fields = [
    FieldDef('title', 'العنوان', 'Title', FieldType.text),
    FieldDef(
      'blocks',
      'الفقرات',
      'Blocks',
      FieldType.objectList,
      subFields: [FieldDef('label', 'الاسم', 'Label', FieldType.text)],
    ),
  ];

  // 1. Pushed prefilled/duplicated form (popOnSave: true): base commits, blocks chunk throws.
  var failBlocks = true;
  final committedChunks = <Map<String, dynamic>>[];
  await _pushEditor(
    tester,
    locale: const Locale('en'),
    buildEditor: () => DocEditor(
      title: 'Copy of Page',
      fields: fields,
      popOnSave: true,
      newDefaults: const {
        'title': 'Copy of Page',
        'blocks': [
          {'label': 'Block 1'},
        ],
      },
      onSave: (_) async {},
      onSaveWithId: (chunk) async {
        if (failBlocks && chunk.containsKey('blocks')) {
          throw StateError('blocks chunk failed');
        }
        committedChunks.add(Map<String, dynamic>.from(chunk));
        return 'new-doc-1';
      },
    ),
  );

  expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);
  expect(find.text(adminStrings['unsavedDraftBarText']![1]), findsOneWidget);

  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();

  // Chunk 0 succeeded, chunk 1 failed; bottom bar & discard guard must remain active.
  expect(committedChunks, hasLength(1));
  expect(committedChunks.single.containsKey('blocks'), isFalse);
  final pushedState = tester.state<DocEditorState>(find.byType(DocEditor));
  expect(pushedState.dirty, isFalse);
  expect(pushedState.hasUnsavedWork, isTrue);
  expect(pushedState.showBottomBar, isTrue);
  expect(find.byKey(const ValueKey('unsaved-bar-save')), findsOneWidget);
  expect(find.byKey(const ValueKey('unsaved-bar-cancel')), findsOneWidget);
  expect(find.text(adminStrings['unsavedDraftBarText']![1]), findsOneWidget);

  // Attempting to leave still prompts discard confirmation.
  tester.state<NavigatorState>(find.byType(Navigator)).maybePop();
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('discard-keep')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('discard-keep')));
  await tester.pumpAndSettle();

  // Retry Save without editing: must send the failed blocks chunk and pop when complete.
  failBlocks = false;
  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();

  expect(committedChunks, hasLength(2));
  expect(committedChunks.last['blocks'], [
    {'label': 'Block 1'},
  ]);
  expect(find.byType(DocEditor), findsNothing);

  // 2. Embedded prefilled form (popOnSave: false): bar stays visible until retry completes, then hides.
  failBlocks = true;
  final embeddedChunks = <Map<String, dynamic>>[];
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'Embedded Draft',
      fields: fields,
      popOnSave: false,
      newDefaults: const {
        'title': 'Embedded Draft',
        'blocks': [
          {'label': 'Block A'},
        ],
      },
      onSave: (chunk) async {
        if (failBlocks && chunk.containsKey('blocks')) {
          throw StateError('embedded blocks failed');
        }
        embeddedChunks.add(Map<String, dynamic>.from(chunk));
      },
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();

  final embeddedState = tester.state<DocEditorState>(find.byType(DocEditor));
  expect(embeddedChunks, hasLength(1));
  expect(embeddedState.hasUnsavedWork, isTrue);
  expect(embeddedState.showBottomBar, isTrue);
  expect(find.byKey(const ValueKey('unsaved-bar')), findsOneWidget);
  expect(find.byKey(const ValueKey('unsaved-bar-save')), findsOneWidget);
  expect(find.byKey(const ValueKey('unsaved-bar-cancel')), findsOneWidget);

  failBlocks = false;
  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();

  expect(embeddedChunks, hasLength(2));
  expect(embeddedChunks.last['blocks'], [
    {'label': 'Block A'},
  ]);
  expect(embeddedState.hasUnsavedWork, isFalse);
  expect(embeddedState.showBottomBar, isFalse);
  expect(find.byKey(const ValueKey('unsaved-bar')), findsNothing);
}

