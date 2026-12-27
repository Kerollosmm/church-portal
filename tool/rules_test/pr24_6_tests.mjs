// PR-24.6 consolidated firestore.rules hardening tests.
// Imported by rules.test.mjs so `npm test` runs them in the same emulator session.
import { describe, test } from 'node:test';

import { assertFails, assertSucceeds } from '@firebase/rules-unit-testing';
import {
  Timestamp, collection, deleteDoc, deleteField, doc, serverTimestamp, setDoc, updateDoc, writeBatch,
} from 'firebase/firestore';

const S = '\u001f';
const SUB = '\u001e';

const encCat = ({ kind, on, anon = false, order = 10, labelAr = 'حجز قاعة', labelEn = 'Hall', subtypes = [] }) =>
  [kind, on ? '1' : '0', anon ? '1' : '0', String(order), labelAr, labelEn, subtypes.join(SUB)].join(S);

const omitKey = (obj, key) => Object.fromEntries(Object.entries(obj).filter(([k]) => k !== key));

const bookingBase = {
  category: 'c2',
  kind: 'booking',
  name: 'Mina',
  phone: '01012345678',
  email: '',
  message: 'نريد حجز القاعة',
  bookingType: 'wedding',
  preferredDate: '2027-02-14',
};

const sendMsg = (fs, msg) => {
  const batch = writeBatch(fs);
  const ref = doc(collection(fs, 'contact_messages'));
  batch.set(ref, { lang: 'ar', status: 'new', createdAt: serverTimestamp(), ...msg });
  batch.set(doc(fs, 'meta', 'contact_rate'), { lastAt: serverTimestamp(), lastMsgId: ref.id });
  return batch.commit();
};

const baseMedia = (actor, extra = {}) => ({
  dataBase64: 'AAAA',
  contentType: 'image/png',
  w: 10,
  h: 10,
  bytes: 3,
  createdAt: serverTimestamp(),
  createdBy: `${actor}@x.test`,
  ...extra,
});

function registerContactPolicyTests({ getEnv, db, contactBatch }) {
  const resetRate = () => resetRateOf(getEnv);
  const setFeatures = (data) => setDocOf(getEnv, 'settings', 'features', data);
  const setContact = (data) => setDocOf(getEnv, 'settings', 'contact', data);

  test('Task 1: settings/features.sections.contactForm == false blocks all contact submissions', async () => {
    const pub = db(null);
    await setFeatures({ sections: { contactForm: false } });
    await assertFails(contactBatch(pub).commit());
    await assertFails(sendMsg(pub, { category: 'c1', kind: 'general', name: 'Mina', phone: '01012345678', email: '', message: 'Hello there' }));
    await assertFails(sendMsg(pub, bookingBase));
    await assertFails(sendMsg(pub, { category: 'c3', kind: 'complaint', anonymous: true, message: 'شكوى بدون اسم' }));

    await setFeatures({ sections: { contactForm: true } });
    await assertSucceeds(sendMsg(pub, bookingBase));
    await resetRate();
    await assertSucceeds(contactBatch(pub).commit());
  });

  test('Task 1: hidden legacy condolence slot allows condolence only and rejects wedding/untyped/other subtypes', async () => {
    const pub = db(null);
    await setContact({
      categories: {
        c2: encCat({ kind: 'booking', on: false, subtypes: ['wedding|فرح|Wedding', 'condolence|عزاء|Condolence'] }),
        c5: encCat({ kind: 'booking', on: false, labelAr: 'حجز أخرى', subtypes: ['other|أخرى|Other'] }),
      },
    });
    await assertSucceeds(sendMsg(pub, { ...bookingBase, bookingType: 'condolence', preferredTime: '18:00', deceasedName: 'المرحوم فؤاد جرجس' }));
    await resetRate();
    await assertFails(sendMsg(pub, bookingBase));
    await assertFails(sendMsg(pub, omitKey(bookingBase, 'bookingType')));
    await assertFails(sendMsg(pub, { ...bookingBase, category: 'c5', bookingType: 'condolence' }));
    await assertFails(sendMsg(pub, { ...bookingBase, category: 'c5', bookingType: 'other' }));
  });

  test('Task 1: active subtype presence in slot 7 and retiredSubtypes exclusion', async () => {
    const pub = db(null);
    await setContact({
      categories: {
        c2: encCat({ kind: 'booking', on: true, subtypes: ['wedding|فرح|Wedding', 'condolence|عزاء|Condolence', 'legacy_ret|قديم|Old'] }),
        c6: encCat({ kind: 'booking', on: true, labelAr: 'حجز بلا أنواع', subtypes: [] }),
      },
      retiredSubtypes: ['legacy_ret'],
    });
    await assertSucceeds(sendMsg(pub, { ...bookingBase, bookingType: 'wedding' }));
    await resetRate();
    await assertSucceeds(sendMsg(pub, omitKey(bookingBase, 'bookingType')));
    await resetRate();

    for (const bad of [
      { ...bookingBase, bookingType: 'wed' },
      { ...bookingBase, bookingType: 'unknown_type' },
      { ...bookingBase, bookingType: 'legacy_ret' },
      { ...bookingBase, category: 'c6', bookingType: 'wedding' },
    ]) {
      await assertFails(sendMsg(pub, bad), JSON.stringify(bad));
    }
  });
}

const resetRateOf = (getEnv) => getEnv().withSecurityRulesDisabled(async (ctx) => deleteDoc(doc(ctx.firestore(), 'meta', 'contact_rate')));
const setDocOf = (getEnv, col, id, data) => getEnv().withSecurityRulesDisabled(async (ctx) => setDoc(doc(ctx.firestore(), col, id), data));

function registerContactWeddingAndBudgetTests({ getEnv, db }) {
  const resetRate = () => resetRateOf(getEnv);
  const setFeatures = (data) => setDocOf(getEnv, 'settings', 'features', data);
  const setContact = (data) => setDocOf(getEnv, 'settings', 'contact', data);

  test('Task 1: effective weddingBookingOff (top-level + staged/legacy seasonPreset window)', async () => {
    const pub = db(null);
    const past = Timestamp.fromMillis(Date.now() - 86400_000 * 3);
    const futureStart = Timestamp.fromMillis(Date.now() + 86400_000);
    const futureEnd = Timestamp.fromMillis(Date.now() + 86400_000 * 5);
    const recentEnd = Timestamp.fromMillis(Date.now() - 60_000);
    const preset = (id, startsAt, endsAt, staged) => ({
      seasonId: id, seasonKey: 'great_lent', startsAt, endsAt,
      options: ['weddingOff'], previous: { weddingBookingOff: false },
      ...(staged ? { staged: {} } : {}),
    });

    await setFeatures({ weddingBookingOff: true });
    await assertFails(sendMsg(pub, bookingBase));
    await assertSucceeds(sendMsg(pub, { ...bookingBase, bookingType: 'condolence' }));
    await resetRate();

    await setFeatures({ weddingBookingOff: false, seasonPreset: preset('lent-1', past, futureEnd, true) });
    await assertFails(sendMsg(pub, bookingBase));
    await assertSucceeds(sendMsg(pub, { ...bookingBase, bookingType: 'condolence' }));
    await resetRate();

    await setFeatures({ weddingBookingOff: false, seasonPreset: preset('lent-future', futureStart, futureEnd, true) });
    await assertSucceeds(sendMsg(pub, bookingBase));
    await resetRate();

    await setFeatures({ weddingBookingOff: false, seasonPreset: preset('lent-expired', past, recentEnd, true) });
    await assertSucceeds(sendMsg(pub, bookingBase));
    await resetRate();

    await setFeatures({ weddingBookingOff: true, seasonPreset: preset('legacy-active', past, futureEnd, false) });
    await assertFails(sendMsg(pub, bookingBase));

    await setFeatures({ weddingBookingOff: true, seasonPreset: preset('legacy-expired', past, recentEnd, false) });
    await assertSucceeds(sendMsg(pub, bookingBase));
  });

  test('Task 1: worst-case contact_messages batch (12 categories, 64 retiredSubtypes, staged preset) stays within 7 accesses and 1,000 expressions', async () => {
    const pub = db(null);
    const categories = Object.fromEntries(
      Array.from({ length: 12 }, (_, i) => [
        `c${i + 1}`,
        encCat({
          kind: 'booking', on: true, order: i * 10, labelAr: 'ح'.repeat(80), labelEn: 'H'.repeat(80),
          subtypes: i === 1
            ? ['wedding|فرح|Wedding', 'condolence|عزاء|Condolence', ...Array.from({ length: 6 }, (_, j) => `sub_${j}|${'ن'.repeat(60)}|${'E'.repeat(60)}`)]
            : Array.from({ length: 8 }, (_, j) => `type${j}|${'ع'.repeat(60)}|${'e'.repeat(60)}`),
        }),
      ]),
    );
    await setContact({ categories, retiredSubtypes: Array.from({ length: 64 }, (_, i) => `retired_subtype_${i}`) });
    await setFeatures({
      sections: { contactForm: true },
      weddingBookingOff: false,
      seasonPreset: {
        seasonId: 'lent-worst', seasonKey: 'great_lent',
        startsAt: Timestamp.fromMillis(Date.now() + 86400_000),
        endsAt: Timestamp.fromMillis(Date.now() + 86400_000 * 10),
        options: ['weddingOff', 'live'], previous: { weddingBookingOff: false },
        staged: { liveUrl: 'https://youtube.com/watch?v=abc123' },
      },
    });
    const maxMsg = { ...bookingBase, name: 'ن'.repeat(80), message: 'م'.repeat(1000), preferredTime: '23:59' };
    await assertSucceeds(sendMsg(pub, { ...maxMsg, bookingType: 'wedding' }));
    await resetRate();
    await assertSucceeds(sendMsg(pub, { ...maxMsg, bookingType: 'condolence', deceasedName: 'ع'.repeat(80) }));
  });
}

function registerDonationAndMediaTests({ getEnv, db, OWNER, EDITOR }) {
  test('Task 2: non-reserved donation-block page locks all fields from editors except reorder metadata', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    await getEnv().withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'pages', 'custom-support'), {
        slug: 'custom-support',
        titleAr: 'دعم',
        blocks: ['paragraph\u001fسطر ١\nسطر ٢\u001f\u001f\u001f\u001f\u001f', 'donation\u001fعنوان\u001f\u001f\u001f12345\u001f\u001f'],
        visible: true,
        order: 2,
        deletedAt: null,
        updatedAt: serverTimestamp(),
        updatedBy: `${OWNER}@x.test`,
      });
    });
    await assertFails(updateDoc(doc(ed, 'pages', 'custom-support'), { titleAr: 'دعم محدث' }));
    await assertFails(updateDoc(doc(ed, 'pages', 'custom-support'), { startsAt: Timestamp.fromDate(new Date('2026-12-01T00:00:00Z')) }));
    await assertFails(updateDoc(doc(ed, 'pages', 'custom-support'), { endsAt: Timestamp.fromDate(new Date('2026-12-10T00:00:00Z')) }));
    await assertSucceeds(updateDoc(doc(ed, 'pages', 'custom-support'), {
      order: 20, updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test`,
    }));
    await assertFails(updateDoc(doc(ed, 'pages', 'custom-support'), { deletedAt: Timestamp.now() }));
    await assertFails(updateDoc(doc(ed, 'pages', 'custom-support'), { visible: false }));
    await assertFails(updateDoc(doc(ed, 'pages', 'custom-support'), { slug: 'moved' }));
    await assertFails(updateDoc(doc(ed, 'pages', 'custom-support'), { blocks: [] }));
    await assertFails(updateDoc(doc(ed, 'pages', 'custom-support'), { blocks: null }));
    await assertFails(deleteDoc(doc(ed, 'pages', 'custom-support')));
    await assertSucceeds(updateDoc(doc(own, 'pages', 'custom-support'), { blocks: [] }));
    await assertSucceeds(deleteDoc(doc(own, 'pages', 'custom-support')));
  });

  test('Task 3: asymmetric media rules protect pages/donations, bytes, and legacy refs: null docs', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    await assertFails(setDoc(doc(ed, 'media', 'm-pd-ed'), baseMedia(EDITOR, { refs: ['pages/donations'] })));
    await assertSucceeds(setDoc(doc(ed, 'media', 'm-pdi-ed'), baseMedia(EDITOR, { refs: ['pages/donations-info'] })));
    await assertFails(updateDoc(doc(ed, 'media', 'm-pdi-ed'), { refs: ['pages/donations-info', 'pages/donations'] }));
    await assertFails(updateDoc(doc(ed, 'media', 'm-pdi-ed'), { dataBase64: 'BBBB' }));
    await assertSucceeds(setDoc(doc(own, 'media', 'm-pd-own'), baseMedia(OWNER, { refs: ['pages/donations'] })));
    await assertFails(updateDoc(doc(ed, 'media', 'm-pd-own'), { refs: [] }));
    await assertFails(deleteDoc(doc(ed, 'media', 'm-pd-own')));
    await assertSucceeds(updateDoc(doc(own, 'media', 'm-pd-own'), { refs: ['pages/donations', 'saints/s1'] }));
    await assertSucceeds(deleteDoc(doc(own, 'media', 'm-pd-own')));

    await assertFails(setDoc(doc(own, 'media', 'm-null-create'), baseMedia(OWNER, { refs: null })));
    await assertFails(updateDoc(doc(own, 'media', 'm-pdi-ed'), { refs: null }));
    await assertFails(updateDoc(doc(own, 'media', 'm-pdi-ed'), { refs: deleteField() }));

    await getEnv().withSecurityRulesDisabled(async (ctx) => {
      const legacy = {
        dataBase64: 'AAAA', contentType: 'image/png', w: 10, h: 10, bytes: 3,
        createdAt: Timestamp.now(), createdBy: `${OWNER}@x.test`,
      };
      await setDoc(doc(ctx.firestore(), 'media', 'm-legacy-null'), { ...legacy, refs: null });
      await setDoc(doc(ctx.firestore(), 'media', 'm-legacy-absent'), legacy);
    });
    await assertFails(deleteDoc(doc(ed, 'media', 'm-legacy-null')));
    await assertFails(deleteDoc(doc(ed, 'media', 'm-legacy-absent')));
    await assertFails(updateDoc(doc(ed, 'media', 'm-legacy-null'), { dataBase64: 'CCCC' }));
    await assertSucceeds(updateDoc(doc(own, 'media', 'm-legacy-null'), { dataBase64: 'CCCC' }));
    await assertSucceeds(updateDoc(doc(ed, 'media', 'm-legacy-absent'), { refs: ['saints/s1'] }));
    await assertSucceeds(deleteDoc(doc(ed, 'media', 'm-legacy-absent')));
    await assertSucceeds(deleteDoc(doc(own, 'media', 'm-legacy-null')));
  });
}

function registerInjectionAndDateTests({ getEnv, db, EDITOR }) {
  test('Task 4: validNotifyRow blocks U+001F in bodyAr/bodyEn while preserving newlines', async () => {
    const notifRef = doc(db(EDITOR), 'settings', 'notifications');
    const row = (bodyAr, bodyEn) =>
      ['r1', '2026-11-10T10:00:00Z', 'all', 'عنوان', 'Title', bodyAr, bodyEn, '/', 'lit-1'].join(S);
    await assertSucceeds(setDoc(notifRef, { schedule: [row('سطر ١\nسطر ٢', 'Line 1\nLine 2')] }));
    await assertFails(setDoc(notifRef, { schedule: [row(`حقن${S}نص`, 'Clean')] }));
    await assertFails(setDoc(notifRef, { schedule: [row('نظيف', `Inject${S}text`)] }));
  });

  test('Task 4: ownPriest photoUrl allows empty, /media/..., and https://... (<= 500) and rejects unsafe schemes', async () => {
    const ed = db(EDITOR);
    const priest = (photoUrl) => ({ name: 'أبونا مينا', status: 'serving', photoUrl });
    for (const ok of ['', null, '/media/priests/p1.webp', 'https://example.org/p1.jpg']) {
      await assertSucceeds(setDoc(doc(ed, 'priests', 'p-ok'), priest(ok)), String(ok));
    }
    for (const bad of [
      'javascript:alert(1)',
      'data:image/png;base64,AAAA',
      'http://example.org/p1.jpg',
      '/media/../secret.webp',
      `https://example.org/${'a'.repeat(490)}.jpg`,
    ]) {
      await assertFails(setDoc(doc(ed, 'priests', 'p-bad'), priest(bad)), bad);
    }

    // Legacy priest with http:// photoUrl still permits unrelated edits, rejects modifying photoUrl to unsafe URL
    await getEnv().withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'priests', 'p-legacy'), priest('http://example.org/p.jpg'));
    });
    await assertSucceeds(updateDoc(doc(ed, 'priests', 'p-legacy'), { name: 'أبونا مينا المحدث', status: 'departed', bioAr: 'سيرة' }));
    await assertFails(updateDoc(doc(ed, 'priests', 'p-legacy'), { photoUrl: 'http://example.org/p2.jpg' }));
    await assertFails(updateDoc(doc(ed, 'priests', 'p-legacy'), { photoUrl: 'javascript:alert(1)' }));
    await assertSucceeds(updateDoc(doc(ed, 'priests', 'p-legacy'), { photoUrl: 'https://example.org/p2.jpg' }));
  });

  test('Task 4: validDateOrder enforces startsAt < endsAt on entries, pages, and alerts', async () => {
    const ed = db(EDITOR);
    const t1 = Timestamp.fromDate(new Date('2026-12-01T10:00:00Z'));
    const t2 = Timestamp.fromDate(new Date('2026-12-02T10:00:00Z'));
    const t3 = Timestamp.fromDate(new Date('2026-12-03T10:00:00Z'));
    const targets = [
      ['entries', 'do-e', (extra) => ({ categoryId: 'cat-1', titleAr: 'عنصر', ...extra })],
      ['pages', 'do-p', (extra, slug) => ({ slug, titleAr: 'صفحة', ...extra })],
      ['alerts', 'do-a', (extra) => ({ titleAr: 'تنويه', ...extra })],
    ];
    for (const [col, prefix, make] of targets) {
      await assertSucceeds(setDoc(doc(ed, col, `${prefix}1`), make({ startsAt: t1, endsAt: t2 }, `${prefix}1`)));
      await assertFails(setDoc(doc(ed, col, `${prefix}-eq`), make({ startsAt: t1, endsAt: t1 }, `${prefix}-eq`)));
      await assertFails(setDoc(doc(ed, col, `${prefix}-rev`), make({ startsAt: t2, endsAt: t1 }, `${prefix}-rev`)));
      await assertSucceeds(setDoc(doc(ed, col, `${prefix}-open`), make({ startsAt: t2, endsAt: null }, `${prefix}-open`)));
      await assertFails(updateDoc(doc(ed, col, `${prefix}1`), { startsAt: t2 }));
      await assertFails(updateDoc(doc(ed, col, `${prefix}1`), { endsAt: t1 }));
      await assertSucceeds(updateDoc(doc(ed, col, `${prefix}1`), { endsAt: t3 }));
      await getEnv().withSecurityRulesDisabled(async (ctx) => {
        await setDoc(doc(ctx.firestore(), col, `${prefix}-legacy`), make({ startsAt: t2, endsAt: t1 }, `${prefix}-legacy`));
      });
      await assertSucceeds(updateDoc(doc(ed, col, `${prefix}-legacy`), { titleAr: 'عنوان محدث' }));
    }
  });
}

export function registerPr246Tests(ctx) {
  describe('PR-24.6: consolidated firestore.rules hardening batch', () => {
    registerContactPolicyTests(ctx);
    registerContactWeddingAndBudgetTests(ctx);
    registerDonationAndMediaTests(ctx);
    registerInjectionAndDateTests(ctx);
  });
}
