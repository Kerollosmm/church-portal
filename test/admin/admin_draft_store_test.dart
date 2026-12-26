import 'dart:convert';

import 'package:church_portal/domain/custom_content.dart' show BlockTypes, PageBlock;
import 'package:church_portal/ui/admin/admin_draft_store.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryDraftStorage implements DraftKeyValueStorage {
  final Map<String, String> data = {};
  bool throwQuota = false;

  @override
  String? getItem(String key) => data[key];

  @override
  void setItem(String key, String value) {
    if (throwQuota) throw StateError('QuotaExceededError');
    data[key] = value;
  }

  @override
  void removeItem(String key) => data.remove(key);

  @override
  List<String> keys() => data.keys.toList();
}

void _testAllowListEligibility() {
  const allowed = [
    'alerts',
    'seasons',
    'liturgies',
    'meetings',
    'facilities',
    'activities',
    'priests',
    'saints',
    'milestones',
    'categories',
    'entries',
    'pages',
  ];
  for (final col in allowed) {
    expect(
      isDraftEligible(collection: col, docId: 'doc-1', values: const {'titleAr': 'خبر'}),
      isTrue,
      reason: 'Expected $col to be eligible',
    );
  }
  const blocked = [
    'donations',
    'admins',
    'contact_messages',
    'settings/contact',
    'settings/notifications',
    'settings/features',
    'settings/church',
    'settings/assistant',
  ];
  for (final col in blocked) {
    expect(
      isDraftEligible(collection: col, docId: 'doc-1', values: const {'titleAr': 'x'}),
      isFalse,
      reason: 'Expected $col to be excluded',
    );
  }
}

void _testDonationPagesExcluded() {
  expect(isDraftEligible(collection: 'pages', docId: 'donations', values: const {'slug': 'other'}), isFalse);
  expect(isDraftEligible(collection: 'pages', docId: 'p1', values: const {'slug': 'donations'}), isFalse);
  expect(
    isDraftEligible(
      collection: 'pages',
      docId: 'p1',
      values: const {
        'slug': 'support',
        'blocks': [
          {'type': BlockTypes.paragraph, 'textAr': 'hi'},
          {'type': BlockTypes.donation, 'titleAr': 'give'},
        ],
      },
    ),
    isFalse,
  );
  final encodedDonation = PageBlock.donation((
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
  expect(
    isDraftEligible(
      collection: 'pages',
      docId: 'p2',
      values: {
        'slug': 'support',
        'blocks': [encodedDonation],
      },
    ),
    isFalse,
  );
}

void _testRoundTripStripAndDateTime() {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => DateTime.utc(2026, 12, 25, 10, 0));
  final stamp = DateTime.utc(2026, 12, 28, 14, 30);

  final saved = store.saveDraft(
    uid: 'u1',
    collection: 'alerts',
    docId: 'a1',
    values: {
      'titleAr': 'تنبيه هام',
      'startsAt': stamp,
      'image': {'source': 'inline', 'pending': true, 'alt': 'cover'},
      '_pendingBytes': 'should-strip',
      'nested': [
        {'when': stamp, 'pending': true},
      ],
    },
  );
  expect(saved, isTrue);

  final loaded = store.loadDraft(uid: 'u1', collection: 'alerts', docId: 'a1');
  expect(loaded, isNotNull);
  expect(loaded!.values['titleAr'], 'تنبيه هام');
  expect(loaded.values['startsAt'], stamp);
  expect(loaded.values['image'], isNull);
  expect(loaded.values.containsKey('image'), isFalse);
  expect(loaded.values['nested'], [null]);
  expect(loaded.values.containsKey('_pendingBytes'), isFalse);
}

void _testPendingReplacementVsIntentionalDelete() {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => DateTime.utc(2026, 12, 25, 10, 0));
  const baseline = <String, dynamic>{
    'titleAr': 'قديم',
    'image': {'source': 'inline', 'mediaId': 'm1', 'alt': 'saved'},
  };

  store.saveDraft(
    uid: 'u1',
    collection: 'alerts',
    docId: 'a-pending',
    values: const {
      'titleAr': 'معدل',
      'image': {'source': 'inline', 'pending': true, 'alt': 'new'},
    },
  );
  final pendingDraft = store.loadDraft(uid: 'u1', collection: 'alerts', docId: 'a-pending')!;
  expect(pendingDraft.values.containsKey('image'), isFalse);
  expect({...baseline, ...pendingDraft.values}['image'], baseline['image']);

  store.saveDraft(
    uid: 'u1',
    collection: 'alerts',
    docId: 'a-delete',
    values: const {
      'titleAr': 'معدل',
      'image': null,
    },
  );
  final deleteDraft = store.loadDraft(uid: 'u1', collection: 'alerts', docId: 'a-delete')!;
  expect(deleteDraft.values.containsKey('image'), isTrue);
  expect({...baseline, ...deleteDraft.values}['image'], isNull);
}

void _testDynamicDonationPurge() {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => DateTime.utc(2026, 12, 25, 10, 0));

  expect(store.saveDraft(uid: 'u1', collection: 'pages', docId: 'p9', values: const {'slug': 'about'}), isTrue);
  expect(store.loadDraft(uid: 'u1', collection: 'pages', docId: 'p9'), isNotNull);

  // Transitioning slug to 'donations' purges the existing draft immediately.
  expect(store.saveDraft(uid: 'u1', collection: 'pages', docId: 'p9', values: const {'slug': 'donations'}), isFalse);
  expect(store.loadDraft(uid: 'u1', collection: 'pages', docId: 'p9'), isNull);

  // Same when adding a donation block.
  expect(store.saveDraft(uid: 'u1', collection: 'pages', docId: 'p10', values: const {'slug': 'help'}), isTrue);
  expect(
    store.saveDraft(
      uid: 'u1',
      collection: 'pages',
      docId: 'p10',
      values: const {
        'slug': 'help',
        'blocks': [
          {'type': BlockTypes.donation},
        ],
      },
    ),
    isFalse,
  );
  expect(store.loadDraft(uid: 'u1', collection: 'pages', docId: 'p10'), isNull);
}

void _testTtlCapCorruptAndQuota() {
  var now = DateTime.utc(2026, 12, 25, 10, 0);
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => now);

  // 45-min TTL expiry purges immediately.
  expect(store.saveDraft(uid: 'u1', collection: 'alerts', docId: 'a2', values: const {'titleAr': 'old'}), isTrue);
  now = now.add(const Duration(minutes: 46));
  expect(store.loadDraft(uid: 'u1', collection: 'alerts', docId: 'a2'), isNull);
  expect(storage.data.containsKey(draftStorageKey('u1', 'alerts', 'a2')), isFalse);

  // Oversized payload (> 128 KB UTF-8) refused and drops prior draft.
  expect(store.saveDraft(uid: 'u1', collection: 'alerts', docId: 'a3', values: const {'titleAr': 'small'}), isTrue);
  final huge = 'ا' * 80000; // 2 bytes/char UTF-8 => > 160 KB
  expect(store.saveDraft(uid: 'u1', collection: 'alerts', docId: 'a3', values: {'bodyAr': huge}), isFalse);
  expect(store.loadDraft(uid: 'u1', collection: 'alerts', docId: 'a3'), isNull);

  // Corrupt JSON recovered and purged silently.
  storage.data[draftStorageKey('u1', 'alerts', 'a4')] = '{bad json';
  expect(store.loadDraft(uid: 'u1', collection: 'alerts', docId: 'a4'), isNull);
  expect(storage.data.containsKey(draftStorageKey('u1', 'alerts', 'a4')), isFalse);

  // QuotaExceededError swallowed silently.
  storage.throwQuota = true;
  expect(store.saveDraft(uid: 'u1', collection: 'alerts', docId: 'a5', values: const {'titleAr': 'x'}), isFalse);
}

void _testClearAllDraftsPrefixOnly() {
  final storage = _MemoryDraftStorage();
  storage.data['unrelated_key'] = jsonEncode({'keep': true});
  final store = AdminDraftStore(storage: storage);
  store.saveDraft(uid: 'u1', collection: 'alerts', docId: 'a1', values: const {'titleAr': '1'});
  store.saveDraft(uid: 'u2', collection: 'priests', docId: 'p1', values: const {'name': '2'});

  store.clearAllDrafts();
  expect(storage.data.keys.toList(), ['unrelated_key']);
}

void main() {
  group('AdminDraftStore allow-list & dynamic purge', () {
    test('strictly allows 11 content collections + pages and excludes sensitive/settings', _testAllowListEligibility);
    test('excludes donation pages by id, slug, or donation block', _testDonationPagesExcluded);
    test('purges existing page draft when transitioned to donation page', _testDynamicDonationPurge);
  });

  group('AdminDraftStore encoding, TTL, cap & resilience', () {
    test('round-trips DateTime ISO and strips pending image markers', _testRoundTripStripAndDateTime);
    test('omits pending replacement map key while preserving intentional null delete', _testPendingReplacementVsIntentionalDelete);
    test('enforces 45m TTL, 128 KB UTF-8 cap, corrupt JSON recovery, and QuotaExceededError', _testTtlCapCorruptAndQuota);
    test('clearAllDrafts removes only admin_draft_v1:* keys', _testClearAllDraftsPrefixOnly);
  });
}
