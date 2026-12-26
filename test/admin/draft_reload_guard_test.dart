import 'dart:async';

import 'package:church_portal/data/admin_repository.dart';
import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart' show BlockTypes, PageBlock;
import 'package:church_portal/ui/admin/admin_draft_store.dart';
import 'package:church_portal/ui/admin/admin_page.dart';
import 'package:church_portal/ui/admin/admin_schema.dart';
import 'package:church_portal/ui/admin/admin_strings.dart';
import 'package:church_portal/ui/admin/doc_editor.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'admin_test_helpers.dart';

class _MemStorage implements DraftKeyValueStorage {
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

class _FakeUser extends Fake implements User {
  @override
  String get uid => 'u-reload';
  @override
  String? get email => 'admin@church.org';

  @override
  Future<IdTokenResult> getIdTokenResult([bool forceRefresh = false]) async => _FakeToken();
}

class _FakeToken extends Fake implements IdTokenResult {
  @override
  DateTime? get authTime => DateTime.utc(2026, 12, 25, 10, 0);
  @override
  DateTime? get issuedAtTime => DateTime.utc(2026, 12, 25, 10, 1);
}

class _FakeAuth extends Fake implements FirebaseAuth {
  final ctrl = StreamController<User?>.broadcast();
  final _user = _FakeUser();

  @override
  User? get currentUser => _user;

  @override
  Stream<User?> authStateChanges() => ctrl.stream;
}

class _FakeDb extends Fake implements FirebaseFirestore {}

class _ReloadAdminRepo extends AdminRepository {
  _ReloadAdminRepo(super.db, super.auth);
}

Future<void> _testInitialRepoSyncPreservesDraft(WidgetTester tester) async {
  final storage = _MemStorage();
  final prevStore = AdminDraftStore.instance;
  AdminDraftStore.instance = AdminDraftStore(storage: storage);
  addTearDown(() => AdminDraftStore.instance = prevStore);

  AdminDraftStore.instance.saveDraft(
    uid: 'u-reload',
    collection: 'alerts',
    docId: 'a1',
    values: const {'titleAr': 'saved before reload'},
  );
  expect(AdminDraftStore.instance.loadDraft(uid: 'u-reload', collection: 'alerts', docId: 'a1'), isNotNull);

  final auth = _FakeAuth();
  addTearDown(auth.ctrl.close);
  final repo = _ReloadAdminRepo(_FakeDb(), auth);

  await tester.pumpWidget(ProviderScope(
    overrides: [adminRepositoryProvider.overrideWithValue(repo)],
    child: adminTestApp(const AdminPage(), locale: const Locale('en')),
  ));
  auth.ctrl.add(auth.currentUser);
  await tester.pump();

  final retained = AdminDraftStore.instance.loadDraft(uid: 'u-reload', collection: 'alerts', docId: 'a1');
  expect(retained?.values['titleAr'], 'saved before reload');
}

Future<void> _testIneligibleCurrentPagePurgesStaleDraft(WidgetTester tester) async {
  final storage = _MemStorage();
  final store = AdminDraftStore(storage: storage);
  store.saveDraft(
    uid: 'u1',
    collection: 'pages',
    docId: 'p-now-donation',
    values: const {'slug': 'support', 'titleAr': 'stale regular draft'},
  );
  expect(store.loadDraft(uid: 'u1', collection: 'pages', docId: 'p-now-donation'), isNotNull);

  final donationBlock = PageBlock.donation((
    bank: 'CIB',
    account: '123456',
    iban: 'EG1234567890',
    instapay: 'church@instapay',
    wallet: '01000000000',
    notesAr: '',
    notesEn: '',
    warningAr: '',
    warningEn: '',
  )).encode();

  final def = collectionById('pages')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: def.id,
      help: '',
      fields: def.fields,
      def: def,
      docId: 'p-now-donation',
      data: {
        'slug': 'support',
        'titleAr': 'Donation Page',
        'blocks': [donationBlock],
      },
      draftUid: 'u1',
      draftStore: store,
      onSave: (_) async {},
      popOnSave: false,
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
  expect(store.loadDraft(uid: 'u1', collection: 'pages', docId: 'p-now-donation'), isNull);
}

Future<void> _testRemoteRefreshToDonationPurgesPendingDraft(WidgetTester tester) async {
  final storage = _MemStorage();
  final store = AdminDraftStore(storage: storage);
  store.saveDraft(
    uid: 'u1',
    collection: 'pages',
    docId: 'p-remote',
    values: const {'slug': 'support', 'titleAr': 'stale regular draft'},
  );
  final remoteCtrl = StreamController<AdminDoc?>.broadcast();
  addTearDown(remoteCtrl.close);

  final donationBlock = PageBlock.donation((
    bank: 'CIB',
    account: '123456',
    iban: 'EG1234567890',
    instapay: 'church@instapay',
    wallet: '01000000000',
    notesAr: '',
    notesEn: '',
    warningAr: '',
    warningEn: '',
  )).encode();

  final def = collectionById('pages')!;
  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: def.id,
      help: '',
      fields: def.fields,
      def: def,
      docId: 'p-remote',
      data: const {'slug': 'support', 'titleAr': 'Regular Page'},
      watchDoc: () => remoteCtrl.stream,
      draftUid: 'u1',
      draftStore: store,
      onSave: (_) async {},
      popOnSave: false,
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('draft-restore-banner')), findsOneWidget);

  remoteCtrl.add(AdminDoc('p-remote', {
    'slug': 'support',
    'titleAr': 'Donation Page',
    'blocks': [donationBlock],
    'updatedAt': DateTime.utc(2026, 12, 25, 12, 0),
  }));
  await tester.pumpAndSettle();

  expect(find.byKey(const ValueKey('draft-restore-banner')), findsNothing);
  expect(store.loadDraft(uid: 'u1', collection: 'pages', docId: 'p-remote'), isNull);
}

Future<void> _testPartialChunkedNewDocRekeysDraft(WidgetTester tester) async {
  final storage = _MemStorage();
  final store = AdminDraftStore(storage: storage);
  final def = collectionById('pages')!;
  var calls = 0;
  final paragraphBlock = const PageBlock(type: BlockTypes.paragraph, textAr: 'محتوى').encode();

  await tester.pumpWidget(adminTestApp(
    DocEditor(
      title: def.id,
      help: '',
      fields: def.fields,
      def: def,
      newDefaults: {
        'slug': 'fresh-page',
        'titleAr': 'صفحة جديدة',
        'blocks': [paragraphBlock],
      },
      draftUid: 'u1',
      draftStore: store,
      onSave: (_) async {},
      onSaveWithId: (_) async {
        calls++;
        if (calls == 1) return 'created-42';
        throw StateError('second chunk failed');
      },
      popOnSave: false,
    ),
    locale: const Locale('en'),
  ));
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(const Key('field-titleAr')), 'عنوان محدث');
  await tester.pump(kDraftDebounce + const Duration(milliseconds: 50));
  expect(store.loadDraft(uid: 'u1', collection: 'pages', docId: null), isNotNull);

  await tester.tap(find.byKey(const ValueKey('unsaved-bar-save')));
  await tester.pumpAndSettle();

  expect(calls, 2);
  expect(store.loadDraft(uid: 'u1', collection: 'pages', docId: null), isNull);
  expect(store.loadDraft(uid: 'u1', collection: 'pages', docId: 'created-42')?.values['titleAr'], 'عنوان محدث');
}

void main() {
  setUpAll(() {
    CairoTime.ensureInitialized();
    registerAdminStrings();
  });

  testWidgets('initial _syncRepo preserves drafts saved before page reload', _testInitialRepoSyncPreservesDraft);
  testWidgets('reopening page converted to donation purges stale draft', _testIneligibleCurrentPagePurgesStaleDraft);
  testWidgets('remote refresh converting page to donation purges pending draft', _testRemoteRefreshToDonationPurgesPendingDraft);
  testWidgets('partial chunked new doc save re-keys draft to created doc id', _testPartialChunkedNewDocRekeysDraft);
}
