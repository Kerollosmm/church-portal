import 'dart:convert';

import 'package:church_portal/domain/cairo_time.dart';
import 'package:church_portal/domain/custom_content.dart' show BlockTypes, PageBlock;
import 'package:church_portal/domain/season_preset.dart';
import 'package:church_portal/domain/season_schedule_templates.dart';
import 'package:church_portal/ui/admin/admin_draft_store.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryDraftStorage implements DraftKeyValueStorage {
  final Map<String, String> data = {};
  bool throwQuota = false;
  bool throwRemove = false;

  @override
  String? getItem(String key) => data[key];

  @override
  void setItem(String key, String value) {
    if (throwQuota) throw StateError('QuotaExceededError');
    data[key] = value;
  }

  @override
  void removeItem(String key) {
    if (throwRemove) throw StateError('SecurityError');
    data.remove(key);
  }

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
  store.saveDraft(
    uid: 'u1',
    collection: 'seasons',
    docId: 's1',
    values: const {'nameAr': 'أسبوع الآلام'},
    workspace: const {'liveUrl': 'https://youtube.com/live/abc'},
  );

  store.clearAllDrafts();
  expect(storage.data.keys.toList(), ['unrelated_key']);
}

void _testWorkspaceRoundTripWithDates() {
  CairoTime.ensureInitialized();
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => DateTime.utc(2026, 12, 25, 10, 0));
  final date1 = CairoTime.at(2027, 4, 25);
  final date2 = CairoTime.at(2027, 4, 26);

  final rows = [
    SeasonPrayerDraft(
      uid: 'doc_lit1',
      docId: 'lit1',
      type: 'mass',
      nameAr: 'قداس أحد الشعانين',
      date: date1,
      start: '07:00',
      end: '11:00',
      placeAr: 'الكنيسة الكبرى',
      speakerAr: 'أبونا مكسيموس',
      topicAr: 'دخول السيد المسيح أورشليم',
      order: 10,
      visible: true,
      sample: true,
    ),
    SeasonPrayerDraft(
      uid: 'add_2',
      type: 'vespers',
      nameAr: 'البصخة المسائية',
      date: date2,
      start: '18:00',
      end: '21:00',
      placeAr: 'الدور الأرضي',
      speakerAr: 'أبونا دوماديوس',
      topicAr: 'تأملات البصخة',
      order: 20,
      visible: false,
    ),
    const SeasonPrayerDraft(
      uid: 'wk_3',
      type: 'praise',
      nameAr: 'تسبحة كيهك',
      weekday: 6,
      start: '20:00',
      end: '23:30',
      order: 30,
      visible: true,
    ),
  ];

  final saved = store.saveDraft(
    uid: 'u1',
    collection: 'seasons',
    docId: 'holy-week-2027',
    values: const {'key': 'holy_week', 'nameAr': 'أسبوع الآلام 2027'},
    workspace: {
      'programDrafts': [for (final r in rows) r.toDraftMap()],
      'options': [PresetOption.replaceRegular, PresetOption.hideMeetings, PresetOption.theme],
      'customized': [PresetOption.hideMeetings, PresetOption.theme],
      'programManualEdit': true,
      'liveUrl': 'https://youtube.com/live/pascha2027',
    },
  );
  expect(saved, isTrue);

  final loaded = store.loadDraft(uid: 'u1', collection: 'seasons', docId: 'holy-week-2027');
  expect(loaded, isNotNull);
  expect(loaded!.values['nameAr'], 'أسبوع الآلام 2027');
  final ws = loaded.workspace;
  expect(ws, isNotNull);
  expect(ws!['options'], [PresetOption.replaceRegular, PresetOption.hideMeetings, PresetOption.theme]);
  expect(ws['customized'], [PresetOption.hideMeetings, PresetOption.theme]);
  expect(ws['programManualEdit'], isTrue);
  expect(ws['liveUrl'], 'https://youtube.com/live/pascha2027');

  final rawDrafts = ws['programDrafts'] as List;
  final restored = [for (final m in rawDrafts) SeasonPrayerDraft.fromDraftMap(m as Map<String, dynamic>)];
  expect(restored.length, 3);
  expect(restored[0].uid, 'doc_lit1');
  expect(restored[0].docId, 'lit1');
  expect(restored[0].date?.isUtc, isTrue);
  expect(restored[0].date?.isAtSameMomentAs(date1), isTrue);
  expect(restored[0].speakerAr, 'أبونا مكسيموس');
  expect(restored[0].topicAr, 'دخول السيد المسيح أورشليم');
  expect(restored[0].order, 10);
  expect(restored[0].visible, isTrue);
  expect(restored[0].sample, isTrue);
  expect(restored[0].sameContentAs(rows[0]), isTrue);

  expect(restored[1].uid, 'add_2');
  expect(restored[1].docId, isNull);
  expect(restored[1].date?.isUtc, isTrue);
  expect(restored[1].date?.isAtSameMomentAs(date2), isTrue);
  expect(restored[1].visible, isFalse);
  expect(restored[1].sameContentAs(rows[1]), isTrue);

  expect(restored[2].date, isNull);
  expect(restored[2].weekday, 6);
  expect(restored[2].sameContentAs(rows[2]), isTrue);
}

void _testLegacyWithoutWorkspaceAndCorruptWorkspace() {
  final now = DateTime.utc(2026, 12, 25, 10, 0);
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => now);

  // Legacy admin_draft_v1:* payload with no 'workspace' key decodes cleanly.
  final legacyKey = draftStorageKey('u1', 'seasons', 's-legacy');
  storage.data[legacyKey] = jsonEncode({
    'uid': 'u1',
    'collection': 'seasons',
    'docId': 's-legacy',
    'savedAtMs': now.millisecondsSinceEpoch,
    'values': {'nameAr': 'موسم قديم'},
  });
  final legacy = store.loadDraft(uid: 'u1', collection: 'seasons', docId: 's-legacy');
  expect(legacy, isNotNull);
  expect(legacy!.values['nameAr'], 'موسم قديم');
  expect(legacy.workspace, isNull);

  // Corrupt non-Map workspace field invalidates and purges the entry.
  final corruptKey = draftStorageKey('u1', 'seasons', 's-corrupt');
  storage.data[corruptKey] = jsonEncode({
    'uid': 'u1',
    'collection': 'seasons',
    'docId': 's-corrupt',
    'savedAtMs': now.millisecondsSinceEpoch,
    'values': {'nameAr': 'موسم'},
    'workspace': 'not-a-map',
  });
  expect(store.loadDraft(uid: 'u1', collection: 'seasons', docId: 's-corrupt'), isNull);
  expect(storage.data.containsKey(corruptKey), isFalse);
}

void _testWorkspaceEnforces128KbCapAnd45mTtl() {
  var now = DateTime.utc(2026, 12, 25, 10, 0);
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => now);

  expect(
    store.saveDraft(
      uid: 'u1',
      collection: 'seasons',
      docId: 's-cap',
      values: const {'nameAr': 'صوم الميلاد'},
      workspace: const {'liveUrl': 'https://youtube.com/live/ok'},
    ),
    isTrue,
  );
  // Combined values + workspace > 128 KB UTF-8 must be refused and purge prior draft.
  final huge = 'ب' * 70000; // ~140 KB UTF-8
  expect(
    store.saveDraft(
      uid: 'u1',
      collection: 'seasons',
      docId: 's-cap',
      values: const {'nameAr': 'صوم الميلاد'},
      workspace: {'liveUrl': huge},
    ),
    isFalse,
  );
  expect(store.loadDraft(uid: 'u1', collection: 'seasons', docId: 's-cap'), isNull);

  // 45-minute TTL purges workspace-bearing draft on read.
  expect(
    store.saveDraft(
      uid: 'u1',
      collection: 'seasons',
      docId: 's-ttl',
      values: const {'nameAr': 'كيهك'},
      workspace: const {'programManualEdit': true},
    ),
    isTrue,
  );
  now = now.add(const Duration(minutes: 46));
  expect(store.loadDraft(uid: 'u1', collection: 'seasons', docId: 's-ttl'), isNull);
  expect(storage.data.containsKey(draftStorageKey('u1', 'seasons', 's-ttl')), isFalse);
}

void _testFromDraftMapHandlesInvalidAndMissingNumericFields() {
  final invalidStrings = SeasonPrayerDraft.fromDraftMap(const {
    'uid': 'row_1',
    'nameAr': 'صلاة عشية',
    'order': '10',
    'weekday': '6',
  });
  expect(invalidStrings.uid, 'row_1');
  expect(invalidStrings.nameAr, 'صلاة عشية');
  expect(invalidStrings.order, 0);
  expect(invalidStrings.weekday, isNull);

  final nonFinite = SeasonPrayerDraft.fromDraftMap(const {
    'uid': 'row_2',
    'order': double.nan,
    'weekday': double.infinity,
  });
  expect(nonFinite.order, 0);
  expect(nonFinite.weekday, isNull);

  final missingNumeric = SeasonPrayerDraft.fromDraftMap(const {
    'uid': 'row_3',
    'nameAr': 'قداس',
  });
  expect(missingNumeric.order, 0);
  expect(missingNumeric.weekday, isNull);
}

void _testStandaloneFormAllowListAndFieldFiltering() {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => DateTime.utc(2026, 12, 25, 10, 0));

  expect(
    kDraftAllowedForms,
    unorderedEquals(const {
      'notifications_composer',
      'banner_editor',
      'features_editor',
      'appearance_editor',
      'contact_admin',
    }),
  );

  // Disallowed forms are rejected and never written.
  for (final badForm in const [
    'donations',
    'admins',
    'contact_messages',
    'settings/church',
    'notifications_settings',
    'unknown_form',
  ]) {
    expect(isFormDraftAllowed(badForm), isFalse, reason: 'Expected $badForm to be rejected');
    expect(
      store.saveFormDraft(uid: 'u1', formId: badForm, values: const {'titleAr': 'secret'}),
      isFalse,
    );
    expect(storage.data.containsKey(formDraftStorageKey('u1', badForm)), isFalse);
  }

  // pushVapidKey-only payload is rejected and writes nothing.
  expect(
    store.saveFormDraft(
      uid: 'u1',
      formId: 'notifications_composer',
      values: const {'pushVapidKey': 'BEl62iUYgUivxIkv69yViEuiBIa-Ib9-SkvMeAtA3LFg'},
    ),
    isFalse,
  );
  expect(storage.data, isEmpty);

  // Mixed payload strips pushVapidKey and non-allow-listed keys before writing.
  final day = DateTime.utc(2026, 12, 30);
  expect(
    store.saveFormDraft(
      uid: 'u1',
      formId: 'notifications_composer',
      values: {
        'id': 'n1',
        'titleAr': 'إعلان قداس',
        'bodyAr': 'الساعة 8 صباحًا',
        'day': day,
        'minutes': 480,
        'targets': 'all',
        'pushVapidKey': 'SECRET_VAPID_KEY',
        'donations': 'SECRET_IBAN',
        'admins': ['owner@church.org'],
      },
    ),
    isTrue,
  );

  final key = formDraftStorageKey('u1', 'notifications_composer');
  expect(key, 'admin_draft_v1:u1:form:notifications_composer');
  expect(key.startsWith(kDraftPrefix), isTrue);
  final rawStored = storage.data[key]!;
  expect(rawStored, isNot(contains('pushVapidKey')));
  expect(rawStored, isNot(contains('SECRET_VAPID_KEY')));
  expect(rawStored, isNot(contains('donations')));
  expect(rawStored, isNot(contains('admins')));

  final loaded = store.loadFormDraft(uid: 'u1', formId: 'notifications_composer');
  expect(loaded, isNotNull);
  expect(loaded!.values['titleAr'], 'إعلان قداس');
  expect(loaded.values['day'], day);
  expect(loaded.values['minutes'], 480);
  expect(loaded.values.containsKey('pushVapidKey'), isFalse);

  // features_editor strictly excludes heroImageUrl (settings/church) and secrets.
  expect(
    store.saveFormDraft(
      uid: 'u1',
      formId: 'features_editor',
      values: const {
        'heroTitleAr': 'عنوان الكنيسة',
        'heroImageUrl': '/media/church-hero.webp',
        'pushVapidKey': 'NOPE',
        'errorReporting': false,
      },
    ),
    isTrue,
  );
  final featRaw = storage.data[formDraftStorageKey('u1', 'features_editor')]!;
  expect(featRaw, contains('heroTitleAr'));
  expect(featRaw, isNot(contains('heroImageUrl')));
  expect(featRaw, isNot(contains('pushVapidKey')));
  expect(featRaw, isNot(contains('errorReporting')));

  // Tampered sessionStorage payload with injected pushVapidKey is filtered on load.
  storage.data[key] = jsonEncode({
    'uid': 'u1',
    'collection': kDraftFormCollection,
    'docId': 'notifications_composer',
    'savedAtMs': DateTime.utc(2026, 12, 25, 10, 0).millisecondsSinceEpoch,
    'values': {
      'titleAr': 'آمن',
      'pushVapidKey': 'TAMPERED_SECRET',
    },
  });
  final reLoaded = store.loadFormDraft(uid: 'u1', formId: 'notifications_composer');
  expect(reLoaded, isNotNull);
  expect(reLoaded!.values, {'titleAr': 'آمن'});
}

void _testStandaloneFormsClearAllAndBounds() {
  final storage = _MemoryDraftStorage();
  var now = DateTime.utc(2026, 12, 25, 10, 0);
  final store = AdminDraftStore(storage: storage, now: () => now);

  storage.data['unrelated_app_key'] = 'keep';
  expect(
    store.saveDraft(uid: 'u1', collection: 'alerts', docId: 'a1', values: const {'titleAr': 'تنبيه'}),
    isTrue,
  );
  expect(
    store.saveFormDraft(uid: 'u1', formId: 'notifications_composer', values: const {'titleAr': 'إعلان'}),
    isTrue,
  );
  expect(
    store.saveFormDraft(uid: 'u1', formId: 'banner_editor', values: const {'bannerAr': 'شريط'}),
    isTrue,
  );
  expect(
    store.saveFormDraft(uid: 'u1', formId: 'features_editor', values: const {'heroTitleAr': 'رئيسية'}),
    isTrue,
  );
  expect(
    store.saveFormDraft(uid: 'u1', formId: 'appearance_editor', values: const {'heroSeasonTint': false}),
    isTrue,
  );
  expect(
    store.saveFormDraft(
      uid: 'u1',
      formId: 'contact_admin',
      values: const {'categories': {'c1': 'general\u001f1\u001f0\u001f10\u001fعام\u001fGeneral\u001f'}},
    ),
    isTrue,
  );
  expect(storage.data.length, 7);

  // clearAllDrafts wipes every DocEditor and standalone form draft synchronously.
  store.clearAllDrafts();
  expect(storage.data.keys.toList(), ['unrelated_app_key']);

  // 128 KB UTF-8 cap enforced on standalone form drafts.
  final huge = 'أ' * (kDraftMaxBytes ~/ 2 + 1000);
  expect(
    store.saveFormDraft(uid: 'u1', formId: 'banner_editor', values: {'bannerAr': huge}),
    isFalse,
  );
  expect(storage.data.containsKey(formDraftStorageKey('u1', 'banner_editor')), isFalse);

  // 45-minute TTL enforced on standalone form drafts.
  expect(
    store.saveFormDraft(uid: 'u1', formId: 'banner_editor', values: const {'bannerAr': 'مؤقت'}),
    isTrue,
  );
  now = now.add(const Duration(minutes: 46));
  expect(store.loadFormDraft(uid: 'u1', formId: 'banner_editor'), isNull);
  expect(storage.data.containsKey(formDraftStorageKey('u1', 'banner_editor')), isFalse);
}

void _testQuotaEvictsStaleDrafts() {
  final storage = _MemoryDraftStorage();
  final store = AdminDraftStore(storage: storage, now: () => DateTime.utc(2026, 12, 25, 10, 0));

  // Pre-populate standard doc draft, Season Workspace draft, and standalone form draft.
  final docKey = draftStorageKey('u1', 'alerts', 'a-stale');
  final seasonKey = draftStorageKey('u1', 'seasons', 's-stale');
  final formKey = formDraftStorageKey('u1', 'banner_editor');

  expect(
    store.saveDraft(uid: 'u1', collection: 'alerts', docId: 'a-stale', values: const {'titleAr': 'نسخة قديمة'}),
    isTrue,
  );
  expect(
    store.saveDraft(
      uid: 'u1',
      collection: 'seasons',
      docId: 's-stale',
      values: const {'nameAr': 'أسبوع الآلام'},
      workspace: const {'liveUrl': 'https://youtube.com/live/old'},
    ),
    isTrue,
  );
  expect(
    store.saveFormDraft(uid: 'u1', formId: 'banner_editor', values: const {'bannerAr': 'شريط قديم'}),
    isTrue,
  );
  expect(storage.data.keys, containsAll([docKey, seasonKey, formKey]));

  // QuotaExceededError on overwrite evicts the stale draft and returns false.
  storage.throwQuota = true;
  expect(
    store.saveDraft(uid: 'u1', collection: 'alerts', docId: 'a-stale', values: const {'titleAr': 'نسخة جديدة'}),
    isFalse,
  );
  expect(storage.data.containsKey(docKey), isFalse);
  expect(store.loadDraft(uid: 'u1', collection: 'alerts', docId: 'a-stale'), isNull);

  expect(
    store.saveDraft(
      uid: 'u1',
      collection: 'seasons',
      docId: 's-stale',
      values: const {'nameAr': 'أسبوع الآلام المعدّل'},
      workspace: const {'liveUrl': 'https://youtube.com/live/new'},
    ),
    isFalse,
  );
  expect(storage.data.containsKey(seasonKey), isFalse);
  expect(store.loadDraft(uid: 'u1', collection: 'seasons', docId: 's-stale'), isNull);

  expect(
    store.saveFormDraft(uid: 'u1', formId: 'banner_editor', values: const {'bannerAr': 'شريط جديد'}),
    isFalse,
  );
  expect(storage.data.containsKey(formKey), isFalse);
  expect(store.loadFormDraft(uid: 'u1', formId: 'banner_editor'), isNull);

  // Strict disabled storage where both setItem and removeItem throw never throws uncaught.
  storage.throwRemove = true;
  expect(
    store.saveDraft(uid: 'u1', collection: 'alerts', docId: 'a-disabled', values: const {'titleAr': 'x'}),
    isFalse,
  );
  expect(
    store.saveFormDraft(uid: 'u1', formId: 'banner_editor', values: const {'bannerAr': 'x'}),
    isFalse,
  );
}

void _testBackwardClockSkewTolerance() {
  final storage = _MemoryDraftStorage();
  final savedAt = DateTime.utc(2026, 12, 25, 10, 0);
  var now = savedAt;
  final store = AdminDraftStore(storage: storage, now: () => now);

  final docKey = draftStorageKey('u1', 'alerts', 'a-skew');
  final formKey = formDraftStorageKey('u1', 'banner_editor');

  expect(
    store.saveDraft(uid: 'u1', collection: 'alerts', docId: 'a-skew', values: const {'titleAr': 'تنبيه حديث'}),
    isTrue,
  );
  expect(
    store.saveFormDraft(uid: 'u1', formId: 'banner_editor', values: const {'bannerAr': 'شريط حديث'}),
    isTrue,
  );

  // Backward skew of 4 minutes (within 5-minute tolerance) preserves both drafts.
  now = savedAt.subtract(const Duration(minutes: 4));
  expect(store.loadDraft(uid: 'u1', collection: 'alerts', docId: 'a-skew')?.values['titleAr'], 'تنبيه حديث');
  expect(store.loadFormDraft(uid: 'u1', formId: 'banner_editor')?.values['bannerAr'], 'شريط حديث');

  // Exact 5-minute backward boundary is still accepted.
  now = savedAt.subtract(kDraftMaxClockSkew);
  expect(store.loadDraft(uid: 'u1', collection: 'alerts', docId: 'a-skew'), isNotNull);
  expect(store.loadFormDraft(uid: 'u1', formId: 'banner_editor'), isNotNull);

  // Far-future timestamp (-6 minutes beyond skew tolerance) is rejected and purged.
  now = savedAt.subtract(const Duration(minutes: 6));
  expect(store.loadDraft(uid: 'u1', collection: 'alerts', docId: 'a-skew'), isNull);
  expect(storage.data.containsKey(docKey), isFalse);
  expect(store.loadFormDraft(uid: 'u1', formId: 'banner_editor'), isNull);
  expect(storage.data.containsKey(formKey), isFalse);

  // Expired (+46 minutes) is still rejected and purged on both paths.
  now = savedAt;
  expect(
    store.saveDraft(uid: 'u1', collection: 'alerts', docId: 'a-skew', values: const {'titleAr': 'منتهي'}),
    isTrue,
  );
  expect(
    store.saveFormDraft(uid: 'u1', formId: 'banner_editor', values: const {'bannerAr': 'منتهي'}),
    isTrue,
  );
  now = savedAt.add(const Duration(minutes: 46));
  expect(store.loadDraft(uid: 'u1', collection: 'alerts', docId: 'a-skew'), isNull);
  expect(storage.data.containsKey(docKey), isFalse);
  expect(store.loadFormDraft(uid: 'u1', formId: 'banner_editor'), isNull);
  expect(storage.data.containsKey(formKey), isFalse);
}

void main() {
  group('AdminDraftStore allow-list & dynamic purge', () {
    test('strictly allows 11 content collections + pages and excludes sensitive/settings', _testAllowListEligibility);
    test('excludes donation pages by id, slug, or donation block', _testDonationPagesExcluded);
    test('purges existing page draft when transitioned to donation page', _testDynamicDonationPurge);
  });

  group('AdminDraftStore standalone form drafts (Gate 3 allow-list)', () {
    test('allows the 5 standalone forms, rejects disallowed forms, and strips pushVapidKey/heroImageUrl', _testStandaloneFormAllowListAndFieldFiltering);
    test('clearAllDrafts purges all standalone form drafts synchronously and enforces 128 KB cap + 45m TTL', _testStandaloneFormsClearAllAndBounds);
  });

  group('AdminDraftStore encoding, TTL, cap & resilience', () {
    test('round-trips DateTime ISO and strips pending image markers', _testRoundTripStripAndDateTime);
    test('omits pending replacement map key while preserving intentional null delete', _testPendingReplacementVsIntentionalDelete);
    test('enforces 45m TTL, 128 KB UTF-8 cap, corrupt JSON recovery, and QuotaExceededError', _testTtlCapCorruptAndQuota);
    test('evicts pre-existing stale drafts on QuotaExceededError for saveDraft, Season Workspace, and saveFormDraft', _testQuotaEvictsStaleDrafts);
    test('tolerates bounded backward clock skew up to 5m and purges far-future (-6m) or expired (+46m) drafts', _testBackwardClockSkewTolerance);
    test('clearAllDrafts removes only admin_draft_v1:* keys', _testClearAllDraftsPrefixOnly);
  });

  group('AdminDraftStore Season Workspace payload', () {
    test('round-trips SeasonPrayerDraft rows with DateTime dates, options, customized, and liveUrl', _testWorkspaceRoundTripWithDates);
    test('loads legacy entries without workspace as null and purges corrupt workspace', _testLegacyWithoutWorkspaceAndCorruptWorkspace);
    test('enforces combined 128 KB UTF-8 cap and 45m TTL across values + workspace', _testWorkspaceEnforces128KbCapAnd45mTtl);
    test('SeasonPrayerDraft.fromDraftMap handles invalid and missing numeric fields safely', _testFromDraftMapHandlesInvalidAndMissingNumericFields);
  });
}
