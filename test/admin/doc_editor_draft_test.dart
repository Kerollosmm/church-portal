import 'dart:async';
import 'dart:convert';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/domain/season_schedule_templates.dart';
import 'package:church_portal/ui/admin/admin_access.dart';
import 'package:church_portal/ui/admin/admin_draft_store.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:church_portal/ui/admin/state_switch.dart';
import 'package:church_portal/ui/admin/unsaved_guard.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _TestDraftStorage implements DraftKeyValueStorage {
  final Map<String, String> data = {};
  final List<(String key, String value)> writes = [];
  int clearAllCalls = 0;

  @override
  String? getItem(String key) => data[key];

  @override
  void setItem(String key, String value) {
    data[key] = value;
    writes.add((key, value));
  }

  @override
  void removeItem(String key) => data.remove(key);

  @override
  List<String> keys() => data.keys.toList();
}

typedef _EditorCase = ({CollectionDef def, String docId, Map<String, dynamic> data});

Future<void> _pumpEditor(WidgetTester tester, AdminDraftStore store, _EditorCase cfg) {
  return tester.pumpWidget(adminTestApp(
    DocEditor(
      title: cfg.def.id,
      help: '',
      fields: cfg.def.fields,
      def: cfg.def,
      docId: cfg.docId,
      data: cfg.data,
      draftUid: 'u1',
      draftStore: store,
      onSave: (_) async {},
      popOnSave: false,
    ),
    locale: const Locale('en'),
  ));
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

    final storage = _TestDraftStorage();
    final store = AdminDraftStore(storage: storage)
      ..saveDraft(uid: 'u1', collection: 'priests', docId: 'p1', values: const {'name': 'أبونا المسودة'});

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

  await _pumpEditor(
    tester,
    store,
    (def: def, docId: 'p2', data: const {'name': 'الأصل', 'status': 'serving'}),
  );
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

  await _pumpEditor(
    tester,
    store,
    (def: def, docId: 'a-bool', data: const {'titleAr': 'خبر', 'active': true}),
  );
  await tester.pumpAndSettle();

  final toggle = find.byKey(const Key('field-active'));
  await tester.ensureVisible(toggle);
  await tester.tap(toggle);
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));

  expect(store.loadDraft(uid: 'u1', collection: 'alerts', docId: 'a-bool')?.values['active'], isFalse);
}

Future<void> _testUidSwitchDoesNotWriteUnderNewUid(WidgetTester tester) async {
  final storage = _TestDraftStorage();
  final store = AdminDraftStore(storage: storage);
  final prevUid = AdminDraftStore.activeUid;
  AdminDraftStore.activeUid = 'uid-a';
  addTearDown(() => AdminDraftStore.activeUid = prevUid);
  final def = collectionById('priests')!;

  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: def.id,
      help: '',
      fields: def.fields,
      def: def,
      docId: 'p-uid',
      data: const {'name': 'الأصل', 'status': 'serving'},
      draftStore: store,
      onSave: (_) async {},
      popOnSave: false,
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const Key('field-name')), 'User A Draft');
  // Simulate direct auth switch from uid-a -> uid-b before debounce fires.
  store.clearAllDrafts();
  AdminDraftStore.activeUid = 'uid-b';
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));

  expect(store.loadDraft(uid: 'uid-b', collection: 'priests', docId: 'p-uid'), isNull);
  expect(store.loadDraft(uid: 'uid-a', collection: 'priests', docId: 'p-uid'), isNull);
}

final _seasonStart = DateTime.utc(2027, 4, 25, 4);
final _seasonEnd = DateTime.utc(2027, 5, 1, 22);
final _seasonNow = DateTime.utc(2027, 4, 20, 10);

Map<String, dynamic> _baseSeasonData() => {
      'key': 'holy_week',
      'nameAr': 'أسبوع الآلام',
      'nameEn': 'Holy Week',
      'startsAt': _seasonStart,
      'endsAt': _seasonEnd,
      'active': true,
      'replacesRegular': true,
    };

List<AdminDoc> _baseSeasonLiturgies() => [
      AdminDoc('lit-1', {
        'type': 'mass',
        'nameAr': 'قداس أحد الشعانين',
        'date': CairoTime.at(2027, 4, 25),
        'start': '07:00',
        'end': '11:00',
        'placeAr': 'الكنيسة الكبرى',
        'speakerAr': 'أبونا الأصلي',
        'topicAr': 'موضوع أصلي',
        'seasonKey': 'holy_week',
        'order': 10,
        'visible': true,
      }),
    ];

Future<void> _pumpSeasonWorkspaceEditor(
  WidgetTester tester, {
  required AdminDraftStore store,
  required AdminBackend repo,
  required GlobalKey<DocEditorState> editorKey,
  String? docId = 'season-hw',
  Map<String, dynamic>? data,
  List<AdminDoc> linkedServices = const [],
  Locale locale = const Locale('ar'),
  Key? subtreeKey,
}) async {
  final def = collectionById('seasons')!;
  await tester.pumpWidget(KeyedSubtree(
    key: subtreeKey,
    child: adminTestApp(
      DocEditor(
        key: editorKey,
        title: 'المواسم',
        help: '',
        fields: def.fields,
        def: def,
        docId: docId,
        data: data,
        repo: repo,
        linkedServices: linkedServices,
        now: () => _seasonNow,
        draftUid: 'u1',
        draftStore: store,
        onSave: (_) async {},
        popOnSave: false,
      ),
      locale: locale,
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _testSeasonWorkspaceRoundTripAndBaseline(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final storage = _TestDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => _seasonNow);
  final repo = TestAdminBackend();
  final key1 = GlobalKey<DocEditorState>();

  await _pumpSeasonWorkspaceEditor(
    tester,
    store: store,
    repo: repo,
    editorKey: key1,
    data: _baseSeasonData(),
    linkedServices: _baseSeasonLiturgies(),
    subtreeKey: const ValueKey('ws-initial'),
  );
  expect(key1.currentState!.dirty, isFalse);

  // 1) Edit existing prayer row (name, speaker, topic, visibility) and add a new prayer row.
  await tester.enterText(find.byKey(const ValueKey('sp-name-doc_lit-1')), 'قداس أحد الشعانين المعدل');
  await tester.pump();
  await tester.enterText(find.byKey(const ValueKey('sp-speaker-doc_lit-1')), 'أبونا مكسيموس');
  await tester.pump();
  await tester.enterText(find.byKey(const ValueKey('sp-topic-doc_lit-1')), 'دخول أورشليم');
  await tester.pump();
  await tester.ensureVisible(find.byKey(const Key('sp-vis-doc_lit-1')));
  await tester.tap(find.byKey(const Key('sp-vis-doc_lit-1')));
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.byKey(const Key('sp-add-btn')));
  await tester.tap(find.byKey(const Key('sp-add-btn')));
  await tester.pumpAndSettle();

  // 2) Toggle behavior presets (hideMeetings + theme) and enter staged live URL.
  await tester.ensureVisible(find.byKey(const ValueKey('ws-opt-hideMeetings')));
  await tester.tap(find.byKey(const ValueKey('ws-opt-hideMeetings')));
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.byKey(const ValueKey('ws-opt-theme')));
  await tester.tap(find.byKey(const ValueKey('ws-opt-theme')));
  await tester.pumpAndSettle();

  await tester.ensureVisible(find.byKey(const ValueKey('ws-live-url')));
  await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://youtube.com/live/pascha');
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));

  // Verify draft in store contains full workspace payload.
  final saved = store.loadDraft(uid: 'u1', collection: 'seasons', docId: 'season-hw');
  expect(saved, isNotNull);
  expect(saved!.workspace, isNotNull);
  expect((saved.workspace!['programDrafts'] as List).length, 2);
  expect(saved.workspace!['programManualEdit'], isTrue);
  expect(saved.workspace!['liveUrl'], 'https://youtube.com/live/pascha');
  expect((saved.workspace!['options'] as List), containsAll([PresetOption.hideMeetings, PresetOption.theme]));

  // 3) Simulate browser reload by remounting editor with clean baseline data (Arabic RTL).
  final key2 = GlobalKey<DocEditorState>();
  await _pumpSeasonWorkspaceEditor(
    tester,
    store: store,
    repo: repo,
    editorKey: key2,
    data: _baseSeasonData(),
    linkedServices: _baseSeasonLiturgies(),
    locale: const Locale('ar'),
    subtreeKey: const ValueKey('ws-reloaded'),
  );
  expect(tester.takeException(), isNull);
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  expect(Directionality.of(tester.element(find.byKey(const ValueKey('draft-restore-banner')))), TextDirection.rtl);

  // 4) Tap Restore and verify full SeasonProgramPanel + SeasonBehaviorPanel hydration.
  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
  expect(key2.currentState!.dirty, isTrue);

  // Verify restored prayer row values and added row count.
  EditableText fieldText(Key key) => tester.widget<EditableText>(
        find.descendant(of: find.byKey(key), matching: find.byType(EditableText)),
      );
  expect(fieldText(const ValueKey('sp-name-doc_lit-1')).controller.text, 'قداس أحد الشعانين المعدل');
  expect(fieldText(const ValueKey('sp-speaker-doc_lit-1')).controller.text, 'أبونا مكسيموس');
  expect(fieldText(const ValueKey('sp-topic-doc_lit-1')).controller.text, 'دخول أورشليم');
  // Added second row exists (2 delete buttons).
  expect(find.byKey(const Key('sp-del-1')), findsOneWidget);
  // Restored behavior switches and staged live URL.
  expect(tester.widget<AdminStateSwitch>(find.byKey(const ValueKey('ws-opt-hideMeetings'))).value, isTrue);
  expect(tester.widget<AdminStateSwitch>(find.byKey(const ValueKey('ws-opt-theme'))).value, isTrue);
  expect(fieldText(const ValueKey('ws-live-url')).controller.text, 'https://youtube.com/live/pascha');

  // 5) Baseline preservation check: undo all workspace edits back to clean baseline -> dirty becomes false.
  await tester.ensureVisible(find.byKey(const Key('sp-del-1')));
  await tester.tap(find.byKey(const Key('sp-del-1')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const ValueKey('sp-name-doc_lit-1')), 'قداس أحد الشعانين');
  await tester.pump();
  await tester.enterText(find.byKey(const ValueKey('sp-speaker-doc_lit-1')), 'أبونا الأصلي');
  await tester.pump();
  await tester.enterText(find.byKey(const ValueKey('sp-topic-doc_lit-1')), 'موضوع أصلي');
  await tester.pump();
  await tester.ensureVisible(find.byKey(const Key('sp-vis-doc_lit-1')));
  await tester.tap(find.byKey(const Key('sp-vis-doc_lit-1')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('ws-opt-hideMeetings')));
  await tester.tap(find.byKey(const ValueKey('ws-opt-hideMeetings')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('ws-opt-theme')));
  await tester.tap(find.byKey(const ValueKey('ws-opt-theme')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('ws-live-url')));
  await tester.enterText(find.byKey(const ValueKey('ws-live-url')), '');
  await tester.pumpAndSettle();

  expect(key2.currentState!.dirty, isFalse);
}

Future<void> _testSeasonWorkspaceDiscardAndLegacyDraft(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 2200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final storage = _TestDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => _seasonNow);
  final repo = TestAdminBackend();

  // Save a workspace draft, reopen, and tap Discard.
  store.saveDraft(
    uid: 'u1',
    collection: 'seasons',
    docId: 'season-discard',
    values: _baseSeasonData(),
    workspace: {
      'programDrafts': [
        SeasonPrayerDraft(uid: 'add_1', nameAr: 'صلاة مؤقتة', date: CairoTime.at(2027, 4, 25)).toDraftMap(),
      ],
      'options': [PresetOption.replaceRegular, PresetOption.hideMeetings],
      'customized': [PresetOption.hideMeetings],
      'programManualEdit': true,
      'liveUrl': 'https://youtube.com/live/temp',
    },
  );
  final key1 = GlobalKey<DocEditorState>();
  await _pumpSeasonWorkspaceEditor(
    tester,
    store: store,
    repo: repo,
    editorKey: key1,
    docId: 'season-discard',
    data: _baseSeasonData(),
    subtreeKey: const ValueKey('ws-discard'),
  );
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('draft-discard-btn')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
  expect(store.loadDraft(uid: 'u1', collection: 'seasons', docId: 'season-discard'), isNull);
  expect(key1.currentState!.dirty, isFalse);

  // Legacy seasons draft without 'workspace' key restores form fields cleanly.
  final legacyKey = draftStorageKey('u1', 'seasons', 'season-legacy');
  storage.data[legacyKey] = jsonEncode({
    'uid': 'u1',
    'collection': 'seasons',
    'docId': 'season-legacy',
    'savedAtMs': _seasonNow.millisecondsSinceEpoch,
    'values': {'nameAr': 'أسبوع الآلام (مسودة قديمة)'},
  });
  final key2 = GlobalKey<DocEditorState>();
  await _pumpSeasonWorkspaceEditor(
    tester,
    store: store,
    repo: repo,
    editorKey: key2,
    docId: 'season-legacy',
    data: _baseSeasonData(),
    linkedServices: _baseSeasonLiturgies(),
    subtreeKey: const ValueKey('ws-legacy'),
  );
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  final nameField = tester.widget<EditableText>(
    find.descendant(of: find.byKey(const Key('field-nameAr')), matching: find.byType(EditableText)),
  );
  expect(nameField.controller.text, 'أسبوع الآلام (مسودة قديمة)');
  expect(key2.currentState!.dirty, isTrue);
}

Future<void> _testSeasonWorkspaceRekeyPreservesWorkspace(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 2600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final storage = _TestDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => _seasonNow);
  final repo = TestAdminBackend();
  final editorKey = GlobalKey<DocEditorState>();

  await _pumpSeasonWorkspaceEditor(
    tester,
    store: store,
    repo: repo,
    editorKey: editorKey,
    docId: null,
    data: null,
    subtreeKey: const ValueKey('ws-new-rekey'),
  );

  // Fill required new season fields + enable active so site-wide preset toggles & live URL are editable.
  await tester.ensureVisible(find.byKey(const ValueKey('field-key')));
  await tester.tap(find.byKey(const ValueKey('field-key')));
  await tester.pumpAndSettle();
  await tester.tap(find.textContaining('أسبوع الآلام').last);
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('field-nameAr')), 'نهضة العذراء 2027');
  await tester.enterText(find.byKey(const Key('field-startsAt')), '2027-08-21 00:00');
  await tester.enterText(find.byKey(const Key('field-endsAt')), '2027-08-22 23:59');
  await tester.ensureVisible(find.byKey(const Key('field-active')));
  await tester.tap(find.byKey(const Key('field-active')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const Key('sp-add-btn')));
  await tester.tap(find.byKey(const Key('sp-add-btn')));
  await tester.pumpAndSettle();
  // Give the added prayer row a non-empty name so season program validation passes.
  final addedNameField = find.byWidgetPredicate(
    (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('sp-name-add_'),
  );
  await tester.enterText(addedNameField, 'صلاة العشية');
  await tester.pump();
  await tester.ensureVisible(find.byKey(const ValueKey('ws-opt-hideMeetings')));
  await tester.tap(find.byKey(const ValueKey('ws-opt-hideMeetings')));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.byKey(const ValueKey('ws-live-url')));
  await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://youtube.com/live/marian');
  await tester.pump();
  debugTriggerBeforeUnload();

  expect(store.loadDraft(uid: 'u1', collection: 'seasons', docId: null)?.workspace?['liveUrl'], 'https://youtube.com/live/marian');
  storage.writes.clear();

  // Trigger save so _rekeyDraftToCreatedId runs for the newly allocated season ID.
  await editorKey.currentState!.save();
  await tester.pumpAndSettle();

  // Verify the re-key write targeted a concrete created doc ID (not 'new') and preserved both values and workspace
  // WITH committed prayer docIds (not null).
  final rekeyedWrite = storage.writes.where((w) => w.$1.startsWith('admin_draft_v1:u1:seasons:') && !w.$1.endsWith(':new')).toList();
  expect(rekeyedWrite, isNotEmpty);
  final rekeyedKey = rekeyedWrite.last.$1;
  final rekeyedRaw = rekeyedWrite.last.$2;
  final createdId = rekeyedKey.split(':').last;
  final decoded = jsonDecode(rekeyedRaw) as Map<String, dynamic>;
  expect((decoded['values'] as Map)['nameAr'], 'نهضة العذراء 2027');
  final ws = decoded['workspace'] as Map<String, dynamic>?;
  expect(ws, isNotNull);
  expect(ws!['liveUrl'], 'https://youtube.com/live/marian');
  final rekeyedRows = ws['programDrafts'] as List;
  expect(rekeyedRows.length, 1);
  final committedPrayerId = (rekeyedRows.first as Map)['docId'] as String?;
  expect(committedPrayerId, isNotNull);
  expect(committedPrayerId, isNotEmpty);
  expect(ws['options'] as List, isNot(contains(PresetOption.hideMeetings)));
  expect(ws['options'] as List, contains(PresetOption.theme));
  expect(ws['customized'] as List, contains(PresetOption.hideMeetings));

  // Simulate browser reload while post-commit media-ref attachment was still pending:
  // put the intermediate rekeyed entry back into storage and open DocEditor for the created season ID
  // with the committed liturgy row already present on the backend.
  storage.data[rekeyedKey] = rekeyedRaw;
  final committedSeasonData = Map<String, dynamic>.from(repo.docs['seasons/$createdId']!);
  final committedLiturgyData = Map<String, dynamic>.from(repo.docs['liturgies/$committedPrayerId']!);
  final committedLiturgyDoc = AdminDoc(committedPrayerId!, committedLiturgyData);
  repo.docSaves.clear();
  repo.savedPaths.clear();
  repo.batchCalls.clear();
  repo.deletedIds.clear();

  final recoveryKey = GlobalKey<DocEditorState>();
  await _pumpSeasonWorkspaceEditor(
    tester,
    store: store,
    repo: repo,
    editorKey: recoveryKey,
    docId: createdId,
    data: committedSeasonData,
    linkedServices: [committedLiturgyDoc],
    subtreeKey: const ValueKey('ws-rekey-recovery'),
  );
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);

  // Saving after restoring the intermediate rekeyed draft must NOT soft-delete or recreate the committed liturgy row.
  await recoveryKey.currentState!.save();
  await tester.pumpAndSettle();
  expect(repo.savedPaths.where((p) => p.startsWith('liturgies/')), isEmpty);
  expect(repo.deletedIds.where((p) => p.startsWith('liturgies/')), isEmpty);
  final allLiturgyUpdates = [
    for (final call in repo.batchCalls)
      for (final e in call.updates.entries)
        if (e.key.$1 == 'liturgies') e,
  ];
  expect(allLiturgyUpdates, isEmpty);
}

Future<void> _testSeasonWorkspaceRestoreHandlesInvalidNumericRowFields(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 2200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final storage = _TestDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => _seasonNow);
  final repo = TestAdminBackend();
  final key = draftStorageKey('u1', 'seasons', 'season-bad-num');
  storage.data[key] = jsonEncode({
    'uid': 'u1',
    'collection': 'seasons',
    'docId': 'season-bad-num',
    'savedAtMs': _seasonNow.millisecondsSinceEpoch,
    'values': {'nameAr': 'أسبوع الآلام'},
    'workspace': {
      'programDrafts': [
        {
          'uid': 'bad_1',
          'type': 'praise',
          'nameAr': 'تسبحة كيهك',
          'order': '10',
          'weekday': '6',
          'start': '20:00',
        },
      ],
      'options': [PresetOption.replaceRegular],
      'customized': <String>[],
      'programManualEdit': true,
      'liveUrl': '',
    },
  });

  final editorKey = GlobalKey<DocEditorState>();
  await _pumpSeasonWorkspaceEditor(
    tester,
    store: store,
    repo: repo,
    editorKey: editorKey,
    docId: 'season-bad-num',
    data: _baseSeasonData(),
    linkedServices: _baseSeasonLiturgies(),
    subtreeKey: const ValueKey('ws-bad-num'),
  );
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
  final restoredName = tester.widget<EditableText>(
    find.descendant(of: find.byKey(const ValueKey('sp-name-bad_1')), matching: find.byType(EditableText)),
  );
  expect(restoredName.controller.text, 'تسبحة كيهك');
}

Future<void> _testLegacyDraftKeyChangeDoesNotDeleteOldServices(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 2200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final storage = _TestDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => _seasonNow);
  final inactiveSeasonA = {
    ..._baseSeasonData(),
    'key': 'holy_week',
    'active': false,
  };
  final repo = TestAdminBackend(initialDocs: {'seasons/season-key-change': Map<String, dynamic>.from(inactiveSeasonA)});
  final legacyKey = draftStorageKey('u1', 'seasons', 'season-key-change');
  storage.data[legacyKey] = jsonEncode({
    'uid': 'u1',
    'collection': 'seasons',
    'docId': 'season-key-change',
    'savedAtMs': _seasonNow.millisecondsSinceEpoch,
    'values': {'key': 'kiahk', 'nameAr': 'شهر كيهك'},
  });

  final editorKey = GlobalKey<DocEditorState>();
  await _pumpSeasonWorkspaceEditor(
    tester,
    store: store,
    repo: repo,
    editorKey: editorKey,
    docId: 'season-key-change',
    data: inactiveSeasonA,
    linkedServices: _baseSeasonLiturgies(),
    subtreeKey: const ValueKey('ws-legacy-key-change'),
  );
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);

  // Save and choose Keep in the season key-change dialog.
  final saveFuture = editorKey.currentState!.save();
  await tester.pumpAndSettle();
  expect(find.byKey(const Key('seasonKeyChange-keep')), findsOneWidget);
  await tester.tap(find.byKey(const Key('seasonKeyChange-keep')));
  await tester.pumpAndSettle();
  await saveFuture;

  // Verify the season key update was persisted, while old key's linked service ('lit-1') was NOT soft-deleted or touched.
  expect(repo.docs['seasons/season-key-change']?['key'], 'kiahk');
  expect(repo.savedPaths.where((p) => p.startsWith('liturgies/')), isEmpty);
  expect(repo.deletedIds.where((p) => p.startsWith('liturgies/')), isEmpty);
  final liturgyUpdates = [
    for (final call in repo.batchCalls)
      for (final e in call.updates.entries)
        if (e.key.$1 == 'liturgies') e,
  ];
  expect(liturgyUpdates, isEmpty);
  final liturgyDeletes = [
    for (final call in repo.batchCalls)
      for (final d in call.deletes)
        if (d.$1 == 'liturgies') d,
  ];
  expect(liturgyDeletes, isEmpty);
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
  testWidgets('direct UID switch does not flush prior editor draft under new UID', _testUidSwitchDoesNotWriteUnderNewUid);
  testWidgets('Season Workspace draft round-trips prayers, presets, liveUrl and preserves clean baseline in Arabic RTL', _testSeasonWorkspaceRoundTripAndBaseline);
  testWidgets('Season Workspace discard clears draft and legacy draft without workspace restores cleanly', _testSeasonWorkspaceDiscardAndLegacyDraft);
  testWidgets('Season Workspace re-key on new season creation preserves both values and workspace', _testSeasonWorkspaceRekeyPreservesWorkspace);
  testWidgets('Season Workspace restore handles invalid numeric row fields without throwing', _testSeasonWorkspaceRestoreHandlesInvalidNumericRowFields);
  testWidgets('Legacy draft changing season key does not stage deletions of old key services', _testLegacyDraftKeyChangeDoesNotDeleteOldServices);
  testWidgets('Dirty DocEditor form prompts before restoring draft and preserves edits on cancel', _testDirtyFormRestoreCancelAndConfirm);
  testWidgets('Dirty Season Workspace prompts before restoring draft and applies on confirm', _testDirtySeasonWorkspaceRestoreCancelAndConfirm);
  testWidgets('In-flight save disables DocEditor restore banner and blocks restore', _testInFlightSaveBlocksDocEditorRestore);
}

Future<void> _testDirtyFormRestoreCancelAndConfirm(WidgetTester tester) async {
  final storage = _TestDraftStorage();
  final store = AdminDraftStore(storage: storage)
    ..saveDraft(uid: 'u1', collection: 'priests', docId: 'p-dirty', values: const {'name': 'أبونا المسودة'});
  final def = collectionById('priests')!;

  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: 'الكهنة',
      help: '',
      fields: def.fields,
      def: def,
      docId: 'p-dirty',
      data: const {'name': 'أبونا الأصلي', 'status': 'serving'},
      draftUid: 'u1',
      draftStore: store,
      onSave: (_) async {},
      popOnSave: false,
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const Key('field-name')), 'أبونا المعدّل');
  await tester.pump();

  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-confirm-dialog')), findsOneWidget);

  await tester.tap(find.byKey(const ValueKey('draft-restore-keep')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  expect(find.text('أبونا المعدّل'), findsOneWidget);
  expect(store.loadDraft(uid: 'u1', collection: 'priests', docId: 'p-dirty')?.values['name'], 'أبونا المسودة');

  await tester.tap(find.byKey(const ValueKey('draft-restore-btn')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('draft-restore-confirm')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
  expect(find.text('أبونا المسودة'), findsOneWidget);
}

Future<void> _testDirtySeasonWorkspaceRestoreCancelAndConfirm(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1200, 2200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final storage = _TestDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => _seasonNow)
    ..saveDraft(
      uid: 'u1',
      collection: 'seasons',
      docId: 'season-dirty-ws',
      values: const {'nameAr': 'أسبوع الآلام'},
      workspace: const {'liveUrl': 'https://live.example/draft'},
    );
  final repo = TestAdminBackend(initialDocs: {'seasons/season-dirty-ws': _baseSeasonData()});
  final editorKey = GlobalKey<DocEditorState>();

  await _pumpSeasonWorkspaceEditor(
    tester,
    store: store,
    repo: repo,
    editorKey: editorKey,
    docId: 'season-dirty-ws',
    data: _baseSeasonData(),
    linkedServices: _baseSeasonLiturgies(),
    subtreeKey: const ValueKey('ws-dirty-confirm'),
  );

  await tester.enterText(find.byKey(const ValueKey('ws-live-url')), 'https://live.example/new');
  await tester.pump();

  final restoreBtn = find.byKey(const ValueKey('draft-restore-btn'));
  await tester.ensureVisible(restoreBtn);
  await tester.tap(restoreBtn);
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-confirm-dialog')), findsOneWidget);

  await tester.tap(find.byKey(const ValueKey('draft-restore-keep')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);
  expect(find.text('https://live.example/new'), findsOneWidget);

  await tester.ensureVisible(restoreBtn);
  await tester.tap(restoreBtn);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('draft-restore-confirm')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
  expect(find.text('https://live.example/draft'), findsOneWidget);
}

Future<void> _testInFlightSaveBlocksDocEditorRestore(WidgetTester tester) async {
  final storage = _TestDraftStorage();
  final store = AdminDraftStore(storage: storage)
    ..saveDraft(uid: 'u1', collection: 'priests', docId: 'p-inflight', values: const {'name': 'أبونا المسودة'});
  final def = collectionById('priests')!;
  final saveGate = Completer<void>();
  final editorKey = GlobalKey<DocEditorState>();

  await tester.pumpWidget(adminTestApp(
    DocEditor(
      key: editorKey,
      title: 'الكهنة',
      help: '',
      fields: def.fields,
      def: def,
      docId: 'p-inflight',
      data: const {'name': 'أبونا الأصلي', 'status': 'serving'},
      draftUid: 'u1',
      draftStore: store,
      onSave: (_) => saveGate.future,
      popOnSave: false,
    ),
    locale: const Locale('ar'),
  ));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const Key('field-name')), 'أبونا قيد الحفظ');
  await tester.pump();

  final saveFuture = editorKey.currentState!.save();
  await tester.pump();

  final restoreBtn = tester.widget<FilledButton>(find.byKey(const ValueKey('draft-restore-btn')));
  expect(restoreBtn.onPressed, isNull);
  expect(find.byKey(const ValueKey('draft-restore-confirm-dialog')), findsNothing);

  saveGate.complete();
  await saveFuture;
  await tester.pumpAndSettle();
}
