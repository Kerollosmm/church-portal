import 'dart:async';

import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/ui/admin/admin_access.dart';
import 'package:church_portal/ui/admin/admin_draft_store.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _TestDraftStorage implements DraftKeyValueStorage {
  final Map<String, String> data = {};
  int clearAllCalls = 0;

  @override
  String? getItem(String key) => data[key];

  @override
  void setItem(String key, String value) => data[key] = value;

  @override
  void removeItem(String key) => data.remove(key);

  @override
  List<String> keys() => data.keys.toList();

  void seed(String uid, String col, String? id, Map<String, dynamic> values) {
    final store = AdminDraftStore(storage: this);
    store.saveDraft(uid: uid, collection: col, docId: id, values: values);
  }
}

Future<void> _testRestoreDiscardBannerResponsive(WidgetTester tester) async {
  addTearDown(tester.view.reset);
  final def = collectionById('priests')!;

  for (final (width, locale) in [
    (320.0, const Locale('ar')),
    (400.0, const Locale('en')),
    (1400.0, const Locale('ar')),
  ]) {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1.0;

    final storage = _TestDraftStorage()..seed('u1', 'priests', 'p1', {'name': 'أبونا المسودة'});
    final store = AdminDraftStore(storage: storage);

    await tester.pumpWidget(KeyedSubtree(
      key: ValueKey('$width-${locale.languageCode}'),
      child: adminTestApp(
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2.0)),
            child: DocEditor(
              title: 'Priest',
              help: '',
              fields: def.fields,
              def: def,
              docId: 'p1',
              data: const {'name': 'أبونا الأصلي', 'status': 'serving'},
              draftUid: 'u1',
              draftStore: store,
              onSave: (_) async {},
              popOnSave: false,
            ),
          ),
        ),
        locale: locale,
      ),
    ));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
    await tester.pumpAndSettle();
    final field = tester.widget<EditableText>(
      find.descendant(of: find.byKey(const Key('field-name')), matching: find.byType(EditableText)),
    );
    expect(field.controller.text, 'أبونا المسودة');
    expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
  }
}

Future<void> _testDebounceFlushAndDiscardClears(WidgetTester tester) async {
  final storage = _TestDraftStorage();
  final store = AdminDraftStore(storage: storage);
  final def = collectionById('priests')!;

  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'Priest',
      help: '',
      fields: def.fields,
      def: def,
      docId: 'p2',
      data: const {'name': 'الأصل', 'status': 'serving'},
      draftUid: 'u1',
      draftStore: store,
      onSave: (_) async {},
      popOnSave: false,
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const Key('field-name')), 'Draft Edit');
  await tester.pump(const Duration(milliseconds: 200));
  // Flush synchronously via beforeunload hook before 1500ms debounce expires.
  debugTriggerBeforeUnload();
  expect(store.loadDraft(uid: 'u1', collection: 'priests', docId: 'p2')?.values['name'], 'Draft Edit');

  // Reopen with same draft and tap Discard.
  await tester.pumpWidget(KeyedSubtree(
    key: const ValueKey('reopen'),
    child: adminTestApp(
      DocEditor(
        title: 'Priest',
        help: '',
        fields: def.fields,
        def: def,
        docId: 'p2',
        data: const {'name': 'الأصل', 'status': 'serving'},
        draftUid: 'u1',
        draftStore: store,
        onSave: (_) async {},
        popOnSave: false,
      ),
      locale: const Locale('en'),
    ),
  ));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('draft-discard-btn')));
  await tester.pumpAndSettle();
  expect(store.loadDraft(uid: 'u1', collection: 'priests', docId: 'p2'), isNull);
}

Future<void> _testRevocationWipesAllDrafts(WidgetTester tester) async {
  final storage = _TestDraftStorage();
  final prevStore = AdminDraftStore.instance;
  AdminDraftStore.instance = AdminDraftStore(storage: storage);
  addTearDown(() => AdminDraftStore.instance = prevStore);

  AdminDraftStore.instance.saveDraft(uid: 'u-rev', collection: 'alerts', docId: 'a1', values: const {'titleAr': 'draft'});
  expect(storage.data, isNotEmpty);

  final repo = TestAdminBackend();
  final ctrl = StreamController<AdminAccess>.broadcast();
  addTearDown(ctrl.close);

  await tester.pumpWidget(ProviderScope(
    child: adminTestApp(
      AdminCheckGate(
        repo: repo,
        uid: 'u-rev',
        email: 'servant@church.org',
        accessChanges: ctrl.stream,
        rememberMe: false,
        onSignOut: () {},
      ),
      locale: const Locale('en'),
    ),
  ));
  ctrl.add(const AdminAccess(role: 'editor', status: AdminAccountStatus.active));
  await tester.pumpAndSettle();

  ctrl.add(const AdminAccess(role: 'editor', status: AdminAccountStatus.stopped));
  await tester.pumpAndSettle();
  expect(storage.data, isEmpty);
}

Future<void> _testPopOnSaveConfirmedDiscardClearsDraft(WidgetTester tester) async {
  final storage = _TestDraftStorage();
  final store = AdminDraftStore(storage: storage);
  final def = collectionById('priests')!;

  await tester.pumpWidget(adminTestApp(
    Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          key: const ValueKey('open-editor'),
          onPressed: () => pushAdminRoute<void>(
            context,
            builder: (_) => DocEditor(
              title: 'Priest',
              help: '',
              fields: def.fields,
              def: def,
              docId: 'p-pop',
              data: const {'name': 'الأصل', 'status': 'serving'},
              draftUid: 'u1',
              draftStore: store,
              onSave: (_) async {},
            ),
          ),
          child: const Text('Open'),
        ),
      ),
    ),
    locale: const Locale('en'),
  ));
  await tester.tap(find.byKey(const ValueKey('open-editor')));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const Key('field-name')), 'Temp Edit');
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));
  expect(store.loadDraft(uid: 'u1', collection: 'priests', docId: 'p-pop')?.values['name'], 'Temp Edit');

  await tester.pageBack();
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('discard-confirm')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('discard-confirm')));
  await tester.pumpAndSettle();

  expect(store.loadDraft(uid: 'u1', collection: 'priests', docId: 'p-pop'), isNull);
}

Future<void> _testBoolMutationSchedulesDraftSave(WidgetTester tester) async {
  final storage = _TestDraftStorage();
  final store = AdminDraftStore(storage: storage);
  final def = collectionById('alerts')!;

  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'Alert',
      help: '',
      fields: def.fields,
      def: def,
      docId: 'a-bool',
      data: const {'titleAr': 'خبر', 'active': true},
      draftUid: 'u1',
      draftStore: store,
      onSave: (_) async {},
      popOnSave: false,
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  final toggle = find.byKey(const Key('field-active'));
  await tester.ensureVisible(toggle);
  await tester.tap(toggle);
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));

  expect(store.loadDraft(uid: 'u1', collection: 'alerts', docId: 'a-bool')?.values['active'], isFalse);
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  testWidgets('Restore/Discard banner wraps at 320/400/1400 px RTL/LTR 200% scale', _testRestoreDiscardBannerResponsive);
  testWidgets('beforeunload flushes draft before debounce and Discard removes it', _testDebounceFlushAndDiscardClears);
  testWidgets('live AdminCheckGate revocation wipes all drafts synchronously', _testRevocationWipesAllDrafts);
  testWidgets('confirmed route discard clears autosaved draft on popOnSave editor', _testPopOnSaveConfirmedDiscardClearsDraft);
  testWidgets('boolean toggle schedules debounced draft save without unload event', _testBoolMutationSchedulesDraftSave);
}
