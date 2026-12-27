// Firestore security-rules tests. Run inside the emulator:
//   cd tool/rules_test && npm ci && npm test
// (needs Java 11+ for the Firestore emulator).
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { after, before, beforeEach, describe, test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import {
  Timestamp, deleteDoc, deleteField, doc, getDoc, getDocs, collection, increment, limit, orderBy, query, serverTimestamp, setDoc, updateDoc, where,
  writeBatch,
} from 'firebase/firestore';

const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const seed = JSON.parse(readFileSync(join(root, 'assets', 'seed', 'seed.json'), 'utf8'));
const DATE_FIELDS = new Set(['startsAt', 'endsAt', 'date', 'createdAt']);

function convert(obj) {
  if (Array.isArray(obj)) return obj.map(convert);
  if (obj && typeof obj === 'object') {
    return Object.fromEntries(Object.entries(obj).map(([k, v]) =>
      [k, DATE_FIELDS.has(k) && typeof v === 'string' && v ? Timestamp.fromDate(new Date(v)) : convert(v)]));
  }
  return obj;
}

let env;
const OWNER = 'owner-uid';
const EDITOR = 'editor-uid';
const STRANGER = 'stranger-uid';

const nowAuthTime = () => Math.floor(Date.now() / 1000);
const db = (uid, token = {}) => (uid
  ? env.authenticatedContext(uid, { email: `${uid}@x.test`, auth_time: nowAuthTime(), ...token })
  : env.unauthenticatedContext()).firestore();

const message = () => ({
  name: 'Mina', phone: '01012345678', email: '', message: 'Hello there', lang: 'ar', status: 'new',
  createdAt: serverTimestamp(),
});

/** A contact message batched with the throttle doc, as the app writes it. */
function contactBatch(fs, { rate, msg } = {}) {
  const batch = writeBatch(fs);
  const msgRef = doc(collection(fs, 'contact_messages'));
  batch.set(msgRef, msg ?? message());
  batch.set(doc(fs, 'meta', 'contact_rate'), rate ?? { lastAt: serverTimestamp(), lastMsgId: msgRef.id });
  return batch;
}

const buildAdminRev = (uid, col, docId, previous = { nameAr: 'قديم' }, overrides = {}) => ({
  collection: col,
  docId,
  docPath: `${col}/${docId}`,
  previous,
  removedKeys: [],
  ownerOnly: false,
  savedAt: serverTimestamp(),
  savedBy: `${uid}@x.test`,
  ...overrides,
});

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-church-portal',
    firestore: { rules: readFileSync(join(root, 'firestore.rules'), 'utf8') },
  });
});

after(async () => env && env.cleanup());

const sampleFacility = {
  type: 'nursery', nameAr: 'الحضانة', nameEn: 'Nursery',
  descAr: '', descEn: '', phone: '', hoursAr: '', hoursEn: '', sample: true,
};
const sampleClinic = {
  specialty: 'dental', specialtyAr: 'الأسنان', specialtyEn: 'Dental',
  doctorName: 'طبيب الأسنان — يُعلن لاحقًا', degreeAr: '', degreeEn: '',
  days: [1, 3, 6], start: '16:00', end: '20:00', bookingPhone: '', whatsapp: '', active: true, sample: true,
};

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const f = ctx.firestore();
    await setDoc(doc(f, 'admins', OWNER), { email: 'owner@x.test', role: 'owner' });
    await setDoc(doc(f, 'admins', EDITOR), { email: 'editor@x.test', role: 'editor' });
    await setDoc(doc(f, 'settings', 'church'), convert(seed.settings.church));
    await setDoc(doc(f, 'facilities', 'f1'), { ...convert(sampleFacility), visible: true, deletedAt: null });
    await setDoc(doc(f, 'facilities', 'legacy'), {
      ...convert(sampleFacility), visible: true, deletedAt: null, legacyField: 'x',
    });
    await setDoc(doc(f, 'contact_messages', 'm1'), {
      name: 'Mina', phone: '01012345678', email: '', message: 'Hello there', lang: 'ar', status: 'new',
      createdAt: Timestamp.now(),
    });
  });
});

const FULL_CHURCH_FIELDS = {
  nameAr: 'كنيسة القديسين مكسيموس ودوماديوس',
  nameEn: 'St. Maximos & St. Domadios Church',
  addressAr: 'نهاية شارع ٤٥، العصافرة قبلي',
  addressEn: 'End of Street 45, El-Asafra Qebly',
  transportAr: 'مواصلات العصافرة',
  transportEn: 'Asafra transit',
  lat: 31.26,
  lng: 30.01,
  coordinatesApproximate: false,
  mapsUrl: 'https://www.google.com/maps/search/?api=1&query=test',
  mapsQuery: 'church',
  phones: [{ labelAr: 'تليفون الكنيسة', labelEn: 'Church landline', number: '01000000000', isMobile: false }],
  whatsapp: '01000000000',
  whatsappChannel: 'https://whatsapp.com/channel/test',
  facebook: 'https://facebook.com/test',
  youtube: 'https://youtube.com/@test',
  instagram: 'https://instagram.com/test',
  verseAr: 'آية',
  verseEn: 'Verse',
  verseRef: 'Jn 3:16',
  verseRefAr: 'يو ٣:١٦',
  heroImageUrl: '',
  historyAr: 'تاريخ',
  historyEn: 'History',
  bishopAr: 'الأنبا',
  bishopEn: 'Bishop',
  altars: [{ nameAr: 'المذبح', nameEn: 'Main altar', kind: 'main' }],
  assistantEnabled: true,
  sample: false,
};

describe('public', () => {
  test('reads content and settings, never writes', async () => {
    const pub = db(null);
    await assertSucceeds(getDoc(doc(pub, 'settings', 'church')));
    await assertSucceeds(getDoc(doc(pub, 'settings', 'features')));
    await assertSucceeds(getDocs(query(collection(pub, 'facilities'),
      where('visible', '==', true), where('deletedAt', '==', null))));
    await assertFails(setDoc(doc(pub, 'settings', 'features'), { theme: 'navy' }));
    await assertFails(updateDoc(doc(pub, 'facilities', 'f1'), { visible: false }));
    await assertFails(deleteDoc(doc(pub, 'facilities', 'f1')));
  });

  test('signed-in non-admin cannot write content', async () => {
    await assertFails(updateDoc(doc(db(STRANGER), 'facilities', 'f1'), { visible: false }));
    await assertFails(setDoc(doc(db(STRANGER), 'settings', 'features'), { theme: 'navy' }));
  });

  test('contact messages: public create with throttle, no reads', async () => {
    const pub = db(null);
    await assertSucceeds(contactBatch(pub).commit());
    await assertFails(getDoc(doc(pub, 'contact_messages', 'm1')));
    await assertFails(getDocs(collection(pub, 'contact_messages')));
  });
});

describe('admin content', () => {
  test('every seed document passes validation', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    for (const [col, docs] of Object.entries(seed)) {
      for (const [id, data] of Object.entries(docs)) {
        // settings only accepts its known ids, so those are written in place.
        const target = col === 'settings' ? id : `seedcheck-${id}`;
        const writer = (col === 'settings' && id === 'features') ? own : ed;
        try {
          await assertSucceeds(setDoc(doc(writer, col, target), convert(data)));
        } catch (e) {
          throw new Error(`${col}/${id} rejected: ${e.message}`);
        }
      }
    }
  });

  test('clinics collection is denied for public and admins', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'clinics', 'c1'), convert(sampleClinic));
    });
    const pub = db(null);
    const ed = db(EDITOR);
    await assertFails(getDocs(collection(pub, 'clinics')));
    await assertFails(getDoc(doc(pub, 'clinics', 'c1')));
    await assertFails(getDocs(collection(ed, 'clinics')));
    await assertFails(getDoc(doc(ed, 'clinics', 'c1')));
    await assertFails(setDoc(doc(ed, 'clinics', 'new1'), convert(sampleClinic)));
    await assertFails(updateDoc(doc(ed, 'clinics', 'c1'), { visible: false }));
    await assertFails(deleteDoc(doc(ed, 'clinics', 'c1')));
  });

  test('create, hide, reorder and delete a facility', async () => {
    const ed = db(EDITOR);
    const ref = doc(ed, 'facilities', 'new1');
    await assertSucceeds(setDoc(ref, {
      type: 'nursery', nameAr: 'الحضانة', nameEn: 'Nursery', phone: '01012345678', sample: false,
      visible: true, order: 10, updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test`,
    }));
    await assertSucceeds(updateDoc(ref, { visible: false, updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` }));
    await assertSucceeds(updateDoc(ref, { order: 20 }));
    await assertSucceeds(deleteDoc(ref));
  });

  test('soft delete with deletedAt: Timestamp allowed, undo with null allowed, bad type and non-admin denied', async () => {
    const ed = db(EDITOR);
    const pub = db(null);
    const stranger = db(STRANGER);
    const ref = doc(ed, 'facilities', 'f1');

    // 1. Soft-delete by setting deletedAt to a valid Timestamp succeeds
    await assertSucceeds(updateDoc(ref, { deletedAt: serverTimestamp() }));

    // 2. Undo soft-delete by clearing deletedAt to null succeeds
    await assertSucceeds(updateDoc(ref, { deletedAt: null }));

    // 3. Bad type for deletedAt (e.g. string or number) fails
    await assertFails(updateDoc(ref, { deletedAt: '2026-11-14' }));
    await assertFails(updateDoc(ref, { deletedAt: 12345678 }));

    // 4. Non-admin / visitor cannot write or clear deletedAt
    await assertFails(updateDoc(doc(pub, 'facilities', 'f1'), { deletedAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(stranger, 'facilities', 'f1'), { deletedAt: serverTimestamp() }));

    // 5. Worst-case whole-doc rules budget check: whole document update with deletedAt
    const fullFacility = convert(sampleFacility);
    await assertSucceeds(setDoc(ref, { ...fullFacility, deletedAt: serverTimestamp() }));
    await assertSucceeds(setDoc(ref, { ...fullFacility, deletedAt: null }));
  });

  test('owner can soft-delete, restore, and hard-delete a priest', async () => {
    const own = db(OWNER);
    const ref = doc(own, 'priests', 'p-owner-del');
    const stamp = { updatedAt: serverTimestamp(), updatedBy: `${OWNER}@x.test` };

    await assertSucceeds(setDoc(ref, { ...convert(seed.priests.bemwa), ...stamp }));
    await assertSucceeds(updateDoc(ref, { deletedAt: Timestamp.now(), ...stamp }));
    await assertSucceeds(updateDoc(ref, { deletedAt: null, ...stamp }));
    await assertSucceeds(deleteDoc(ref));
  });

  test('rejects unknown keys, bad types and bad times', async () => {
    const ed = db(EDITOR);
    await assertFails(updateDoc(doc(ed, 'facilities', 'f1'), { hacked: true }));
    await assertFails(updateDoc(doc(ed, 'facilities', 'f1'), { visible: 'no' }));
    await assertFails(updateDoc(doc(ed, 'facilities', 'f1'), { order: '1' }));
    await assertFails(setDoc(doc(ed, 'liturgies', 'l-bad'), { nameAr: 'قداس', start: '25:00' }));
    await assertFails(updateDoc(doc(ed, 'facilities', 'f1'), { nameAr: '' }));
    await assertFails(setDoc(doc(ed, 'priests', 'p'), { name: 'x', status: 'retired' }));
    await assertFails(setDoc(doc(ed, 'unknowncol', 'x'), { a: 1 }));
    await assertFails(setDoc(doc(ed, 'meetings', 'm-bad-wd'), { stage: 'youth', nameAr: 'اجتماع', weekday: 'Monday' }));
    await assertFails(setDoc(doc(ed, 'meetings', 'm-bad-wd2'), { stage: 'youth', nameAr: 'اجتماع', weekday: 99 }));
    await assertSucceeds(setDoc(doc(ed, 'meetings', 'm-ok-wd'), { stage: 'youth', nameAr: 'اجتماع', weekday: 1 }));
  });

  test('edit stamps must be now and by the signed-in admin', async () => {
    const ed = db(EDITOR);
    await assertFails(updateDoc(doc(ed, 'facilities', 'f1'), { visible: false, updatedBy: 'owner@x.test' }));
    await assertFails(updateDoc(doc(ed, 'facilities', 'f1'), { visible: false, updatedAt: Timestamp.fromDate(new Date('2020-01-01')) }));
    await assertSucceeds(updateDoc(doc(ed, 'facilities', 'f1'), { visible: false, updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` }));
    // A later edit that leaves the stamp untouched is fine too.
    await assertSucceeds(updateDoc(doc(ed, 'facilities', 'f1'), { order: 5 }));
  });

  test('legacy fields do not block an edit', async () => {
    await assertSucceeds(updateDoc(doc(db(EDITOR), 'facilities', 'legacy'), { visible: false }));
  });

  test('church info: valid edit passes, bad coordinates fail', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(updateDoc(doc(ed, 'settings', 'church'), {
      bishopAr: 'نيافة الأنبا بافلي', instagram: 'https://www.instagram.com/x', updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }));
    await assertFails(updateDoc(doc(ed, 'settings', 'church'), { lat: 200 }));
    await assertFails(updateDoc(doc(ed, 'settings', 'church'), { nameAr: '' }));
    await assertFails(setDoc(doc(ed, 'settings', 'other'), { a: 1 }));
    await assertFails(deleteDoc(doc(ed, 'settings', 'church')));
  });
});

describe('feature toggles', () => {
  const valid = {
    sections: { clinics: false, schedule: true },
    homeOrder: ['map', 'banner', 'alerts', 'nextMass', 'quickContacts', 'milestones', 'directory'],
    homeHidden: ['milestones'],
    heroTitleAr: 'أهلًا', heroTitleEn: '', heroSubtitleAr: '', heroSubtitleEn: '',
    bannerEnabled: true, bannerAr: 'إعلان', bannerEn: 'Notice', bannerLink: '/mass-schedule', theme: 'navy',
  };

  test('admins save valid settings', async () => {
    await assertSucceeds(setDoc(doc(db(EDITOR), 'settings', 'features'), { ...valid, updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` }));
    await assertSucceeds(setDoc(doc(db(EDITOR), 'settings', 'features'), { ...valid, bannerLink: 'https://www.facebook.com/x?y=1' }));
    await assertSucceeds(setDoc(doc(db(EDITOR), 'settings', 'features'), { ...valid, bannerLink: '' }));
    await assertSucceeds(setDoc(doc(db(OWNER), 'settings', 'features'), valid));
  });

  test('rejects invalid shapes', async () => {
    const ed = db(EDITOR);
    const ref = doc(ed, 'settings', 'features');
    await assertFails(setDoc(ref, { ...valid, theme: 'neon' }));
    await assertFails(setDoc(ref, { ...valid, sections: { clinics: 'off' } }));
    await assertFails(setDoc(ref, { ...valid, sections: { unknownSection: true } }));
    await assertFails(setDoc(ref, { ...valid, homeOrder: ['hero'] }));
    await assertFails(setDoc(ref, { ...valid, extra: 1 }));
    await assertFails(setDoc(ref, { ...valid, bannerAr: 'x'.repeat(501) }));
    await assertFails(setDoc(ref, { ...valid, bannerLink: 'not a link' }));
    await assertFails(setDoc(ref, { ...valid, bannerLink: 'javascript:alert(1)' }));
    await assertFails(setDoc(ref, { ...valid, bannerLink: '//evil.example' }));
  });

  test('uppercase scheme bannerLink is accepted (same as alert links)', async () => {
    await assertSucceeds(setDoc(doc(db(EDITOR), 'settings', 'features'), { ...valid, bannerLink: 'HTTPS://example.org/post' }));
  });

  test('an untouched legacy key does not block a merge update', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'settings', 'features'), { ...valid, legacyField: 'x' });
    });
    await assertSucceeds(setDoc(doc(db(EDITOR), 'settings', 'features'),
      { theme: 'green', updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` }, { merge: true }));
    await assertFails(setDoc(doc(db(EDITOR), 'settings', 'features'), { extra: 1 }, { merge: true }));
  });
});

describe('optional images', () => {
  const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` });
  const priest = { name: 'أبونا', status: 'serving', visible: true, order: 10 };

  test('content docs accept an optional url / inline image, or none', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'priests', 'p1'), priest));
    await assertSucceeds(setDoc(doc(ed, 'priests', 'p2'), {
      ...priest, image: { source: 'url', url: 'https://img.example.org/p.jpg', alt: 'Fr. X', w: 800, h: 600 },
    }));
    await assertSucceeds(updateDoc(doc(ed, 'priests', 'p2'), { image: { source: 'inline', mediaId: 'Ab_12-x', w: 800, h: 600 }, ...stamp() }));
    await assertSucceeds(updateDoc(doc(ed, 'priests', 'p2'), { image: null })); // removed
    for (const col of ['saints', 'milestones', 'activities', 'alerts']) {
      const base = col === 'saints' ? { nameAr: 'x' } : { titleAr: 'x' };
      await assertSucceeds(setDoc(doc(ed, col, 'img'), { ...base, image: { source: 'inline', mediaId: 'm1' } }));
    }
    await assertSucceeds(setDoc(doc(ed, 'seasons', 'img'), { key: 'pascha', nameAr: 'القيامة', image: { source: 'url', url: 'https://x.org/a.webp' } }));
  });

  test('rejects malformed image maps and images on other collections', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'priests', 'p1'), priest));
    const bad = [
      'https://x.org/a.jpg',
      { source: 'ftp', url: 'https://x.org/a.jpg' },
      { source: 'url', url: 'http://x.org/a.jpg' },
      { source: 'url', url: 'https://x.org/a b.jpg' },
      { source: 'url', url: 'https://localhost/a.jpg' },
      { source: 'url', url: 'https://x.org/' + 'a'.repeat(500) },
      { source: 'inline' },
      { source: 'inline', mediaId: 'a/b' },
      { source: 'inline', mediaId: 'm1', extra: 1 },
      { source: 'inline', mediaId: 'm1', w: 0 },
      { source: 'inline', mediaId: 'm1', alt: 'x'.repeat(301) },
    ];
    for (const image of bad) {
      await assertFails(updateDoc(doc(ed, 'priests', 'p1'), { image }));
    }
    // Liturgies never take an image (meetings and facilities do since PR #11).
    await assertFails(setDoc(doc(ed, 'liturgies', 'l1'), { nameAr: 'x', start: '07:00', image: { source: 'inline', mediaId: 'm1' } }));
    await assertSucceeds(updateDoc(doc(ed, 'facilities', 'f1'), { image: { source: 'inline', mediaId: 'm1' } }));
  });

  test('media: public read, admin-only validated writes', async () => {
    const ed = db(EDITOR);
    const media = (extra = {}) => ({
      dataBase64: 'AAAA', contentType: 'image/webp', w: 800, h: 600, bytes: 3,
      createdAt: serverTimestamp(), createdBy: `${EDITOR}@x.test`, ...extra,
    });
    await assertSucceeds(setDoc(doc(ed, 'media', 'm1'), media({ refs: ['saints/s1'] })));
    await assertSucceeds(getDoc(doc(db(null), 'media', 'm1')));
    await assertFails(setDoc(doc(db(null), 'media', 'm2'), media()));
    await assertFails(setDoc(doc(db(STRANGER), 'media', 'm2'), media({ createdBy: `${STRANGER}@x.test` })));
    await assertFails(setDoc(doc(ed, 'media', 'm2'), media({ contentType: 'image/gif' })));
    await assertFails(setDoc(doc(ed, 'media', 'm2'), media({ contentType: 'text/html' })));
    await assertFails(setDoc(doc(ed, 'media', 'm2'), media({ dataBase64: 'A'.repeat(950001) })));
    await assertFails(setDoc(doc(ed, 'media', 'm2'), media({ dataBase64: '' })));
    await assertFails(setDoc(doc(ed, 'media', 'm2'), media({ bytes: 700001 })));
    await assertFails(setDoc(doc(ed, 'media', 'm2'), media({ createdBy: 'owner@x.test' })));
    await assertFails(setDoc(doc(ed, 'media', 'm2'), media({ createdAt: Timestamp.fromDate(new Date('2020-01-01')) })));
    await assertFails(setDoc(doc(ed, 'media', 'm2'), media({ url: 'https://x.org' })));
    const { dataBase64, ...noData } = media();
    await assertFails(setDoc(doc(ed, 'media', 'm2'), noData));
    await assertSucceeds(setDoc(doc(ed, 'media', 'big'), media({ dataBase64: 'A'.repeat(950000) })));
    await assertFails(deleteDoc(doc(db(null), 'media', 'm1')));
    await assertSucceeds(deleteDoc(doc(ed, 'media', 'm1')));
  });

  test('media refs tracking (#165): create, refs-only update, descending list, and invalid refs rejection', async () => {
    const ed = db(EDITOR);
    const anon = db(null);
    const stranger = db(STRANGER);
    const media = (extra = {}) => ({
      dataBase64: 'AAAA', contentType: 'image/webp', w: 800, h: 600, bytes: 3,
      createdAt: serverTimestamp(), createdBy: `${EDITOR}@x.test`, ...extra,
    });

    // Create with valid initial refs and ordered list query (createdAt desc, limit 12)
    await assertSucceeds(setDoc(doc(ed, 'media', 'r1'), media({ refs: ['meetings/youth-1'] })));
    await assertSucceeds(setDoc(doc(ed, 'media', 'r2'), media({ refs: [] })));
    await assertSucceeds(getDocs(query(collection(ed, 'media'), orderBy('createdAt', 'desc'), limit(12))));
    await assertFails(getDocs(query(collection(anon, 'media'), orderBy('createdAt', 'desc'), limit(12))));
    await assertFails(getDocs(query(collection(stranger, 'media'), orderBy('createdAt', 'desc'), limit(12))));

    // Refs-only update succeeds for admin (up to 20 refs)
    await assertSucceeds(updateDoc(doc(ed, 'media', 'r1'), {
      refs: ['meetings/youth-1', 'pages/easter'],
    }));
    const twentyRefs = Array.from({ length: 20 }, (_, i) => `meetings/m-${i}`);
    await assertSucceeds(updateDoc(doc(ed, 'media', 'r1'), { refs: twentyRefs }));

    // Rejected: > 20 refs, non-string ref, invalid ref format, null refs on refs-only update
    const twentyOneRefs = Array.from({ length: 21 }, (_, i) => `meetings/m-${i}`);
    await assertFails(updateDoc(doc(ed, 'media', 'r1'), { refs: twentyOneRefs }));
    await assertFails(updateDoc(doc(ed, 'media', 'r1'), { refs: [123] }));
    await assertFails(updateDoc(doc(ed, 'media', 'r1'), { refs: ['no-slash'] }));
    await assertFails(updateDoc(doc(ed, 'media', 'r1'), { refs: null }));
    await assertFails(setDoc(doc(ed, 'media', 'r-bad'), media({ refs: [42] })));
    await assertFails(setDoc(doc(ed, 'media', 'r-bad2'), media({ refs: twentyOneRefs })));

    // Anonymous and non-admin cannot update or delete media
    await assertFails(updateDoc(doc(anon, 'media', 'r1'), { refs: ['meetings/x'] }));
    await assertFails(updateDoc(doc(stranger, 'media', 'r1'), { refs: ['meetings/x'] }));
    await assertFails(deleteDoc(doc(anon, 'media', 'r1')));
    await assertFails(deleteDoc(doc(stranger, 'media', 'r1')));

    // Mutating createdBy or createdAt alongside refs is rejected
    await assertFails(updateDoc(doc(ed, 'media', 'r1'), {
      refs: ['meetings/x'],
      createdBy: 'owner@x.test',
    }));
    await assertFails(updateDoc(doc(ed, 'media', 'r1'), {
      refs: ['meetings/x'],
      createdAt: Timestamp.fromDate(new Date('2020-01-01')),
    }));
  });

  test('the images switch is a valid section key', async () => {
    await assertSucceeds(setDoc(doc(db(EDITOR), 'settings', 'features'), { sections: { media: false } }));
  });
});

describe('contact inbox', () => {
  test('admins read, mark handled and delete', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(getDocs(collection(ed, 'contact_messages')));
    await assertSucceeds(updateDoc(doc(ed, 'contact_messages', 'm1'), { status: 'handled', updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` }));
    await assertFails(updateDoc(doc(ed, 'contact_messages', 'm1'), { message: 'edited' }));
    await assertFails(updateDoc(doc(ed, 'contact_messages', 'm1'), { status: 'spam' }));
    await assertSucceeds(deleteDoc(doc(ed, 'contact_messages', 'm1')));
  });

  test('non-admins cannot read or change messages', async () => {
    await assertFails(getDoc(doc(db(STRANGER), 'contact_messages', 'm1')));
    await assertFails(updateDoc(doc(db(STRANGER), 'contact_messages', 'm1'), { status: 'handled' }));
  });
});

describe('admins', () => {
  test('owner manages other admins', async () => {
    const own = db(OWNER);
    await assertSucceeds(getDocs(collection(own, 'admins')));
    await assertSucceeds(setDoc(doc(own, 'admins', 'new-uid'), { email: 'n@x.test', role: 'editor' }));
    await assertSucceeds(setDoc(doc(own, 'admins', EDITOR), { email: 'editor@x.test', role: 'owner' }));
    await assertFails(setDoc(doc(own, 'admins', 'bad'), { email: 'n@x.test', role: 'god' }));
    await assertSucceeds(deleteDoc(doc(own, 'admins', 'new-uid')));
  });

  test('admins rule accepts stamped updatedAt and updatedBy fields', async () => {
    const own = db(OWNER);
    await assertSucceeds(setDoc(doc(own, 'admins', 'stamped-uid'), {
      email: 'stamped@x.test', role: 'editor', updatedAt: serverTimestamp(), updatedBy: `${OWNER}@x.test`,
    }));
    let snap;
    await env.withSecurityRulesDisabled(async (ctx) => { snap = await getDoc(doc(ctx.firestore(), 'admins', 'stamped-uid')); });
    if (snap.get('updatedBy') !== `${OWNER}@x.test` || !snap.get('updatedAt')) throw new Error('admin doc not stamped');
  });

  test('owner cannot change or remove themselves', async () => {
    const own = db(OWNER);
    await assertFails(setDoc(doc(own, 'admins', OWNER), { email: 'owner@x.test', role: 'editor' }));
    await assertFails(deleteDoc(doc(own, 'admins', OWNER)));
  });

  test('editors read only their own admin doc and manage nobody', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(getDoc(doc(ed, 'admins', EDITOR)));
    await assertFails(getDoc(doc(ed, 'admins', OWNER)));
    await assertFails(getDocs(collection(ed, 'admins')));
    await assertFails(setDoc(doc(ed, 'admins', 'x'), { email: 'x@x.test', role: 'editor' }));
    await assertFails(setDoc(doc(ed, 'admins', EDITOR), { email: 'editor@x.test', role: 'owner' }));
  });
});

describe('P1-12: admin active / expiresAt access control', () => {
  const futureTs = () => Timestamp.fromMillis(Date.now() + 86_400_000);
  const pastTs = () => Timestamp.fromMillis(Date.now() - 86_400_000);
  const setAdmin = (uid, data) => env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'admins', uid), data);
  });

  test('stopped editor (active: false) reads own admin doc, cannot write content or read contact_messages', async () => {
    await setAdmin(EDITOR, { email: 'editor@x.test', role: 'editor', active: false });
    const ed = db(EDITOR);
    await assertSucceeds(getDoc(doc(ed, 'admins', EDITOR)));
    await assertFails(updateDoc(doc(ed, 'facilities', 'f1'), { visible: false }));
    await assertFails(setDoc(doc(ed, 'facilities', 'new1'), {
      type: 'nursery', nameAr: 'الحضانة',
    }));
    await assertFails(deleteDoc(doc(ed, 'facilities', 'f1')));
    await assertFails(getDoc(doc(ed, 'contact_messages', 'm1')));
    await assertFails(getDocs(collection(ed, 'contact_messages')));
    await assertFails(updateDoc(doc(ed, 'contact_messages', 'm1'), { status: 'handled' }));
  });

  test('expired editor (expiresAt in the past) reads own admin doc, cannot write content or read contact_messages', async () => {
    await setAdmin(EDITOR, { email: 'editor@x.test', role: 'editor', active: true, expiresAt: pastTs() });
    const ed = db(EDITOR);
    await assertSucceeds(getDoc(doc(ed, 'admins', EDITOR)));
    await assertFails(updateDoc(doc(ed, 'facilities', 'f1'), { visible: false }));
    await assertFails(getDoc(doc(ed, 'contact_messages', 'm1')));
    await assertFails(getDocs(collection(ed, 'contact_messages')));
  });

  test('active editor with future expiresAt or expiresAt: null can write content and read contact_messages', async () => {
    await setAdmin(EDITOR, { email: 'editor@x.test', role: 'editor', active: true, expiresAt: futureTs() });
    const ed = db(EDITOR);
    await assertSucceeds(updateDoc(doc(ed, 'facilities', 'f1'), { visible: false }));
    await assertSucceeds(getDoc(doc(ed, 'contact_messages', 'm1')));
    await assertSucceeds(getDocs(collection(ed, 'contact_messages')));

    await setAdmin(EDITOR, { email: 'editor@x.test', role: 'editor', active: true, expiresAt: null });
    await assertSucceeds(updateDoc(doc(ed, 'facilities', 'f1'), { visible: true }));
    await assertSucceeds(getDocs(collection(ed, 'contact_messages')));
  });

  test('re-enabling (active: true, expiresAt: null) restores editor access', async () => {
    await setAdmin(EDITOR, { email: 'editor@x.test', role: 'editor', active: false, expiresAt: pastTs() });
    const ed = db(EDITOR);
    const own = db(OWNER);
    await assertFails(updateDoc(doc(ed, 'facilities', 'f1'), { visible: false }));

    await assertSucceeds(updateDoc(doc(own, 'admins', EDITOR), {
      active: true, expiresAt: null, updatedAt: serverTimestamp(), updatedBy: `${OWNER}@x.test`,
    }));
    await assertSucceeds(updateDoc(doc(ed, 'facilities', 'f1'), { visible: false }));
    await assertSucceeds(getDocs(collection(ed, 'contact_messages')));
  });

  test('stopped or expired owner cannot write settings/features or manage other admins', async () => {
    const own = db(OWNER);

    await setAdmin(OWNER, { email: 'owner@x.test', role: 'owner', active: false });
    await assertSucceeds(getDoc(doc(own, 'admins', OWNER)));
    await assertFails(getDocs(collection(own, 'admins')));
    await assertFails(setDoc(doc(own, 'settings', 'features'), { theme: 'navy' }));
    await assertFails(setDoc(doc(own, 'admins', 'new-uid'), { email: 'n@x.test', role: 'editor' }));
    await assertFails(updateDoc(doc(own, 'admins', EDITOR), { active: false }));
    await assertFails(deleteDoc(doc(own, 'admins', EDITOR)));

    await setAdmin(OWNER, { email: 'owner@x.test', role: 'owner', active: true, expiresAt: pastTs() });
    await assertSucceeds(getDoc(doc(own, 'admins', OWNER)));
    await assertFails(getDocs(collection(own, 'admins')));
    await assertFails(setDoc(doc(own, 'settings', 'features'), { theme: 'navy' }));
    await assertFails(setDoc(doc(own, 'admins', 'new-uid'), { email: 'n@x.test', role: 'editor' }));
    await assertFails(updateDoc(doc(own, 'admins', EDITOR), { active: false }));
    await assertFails(deleteDoc(doc(own, 'admins', EDITOR)));
  });

  test('editor cannot change active or expiresAt on any admin doc', async () => {
    const ed = db(EDITOR);
    await assertFails(updateDoc(doc(ed, 'admins', EDITOR), { active: false }));
    await assertFails(updateDoc(doc(ed, 'admins', EDITOR), { expiresAt: futureTs() }));
    await assertFails(setDoc(doc(ed, 'admins', EDITOR), { email: 'editor@x.test', role: 'editor', active: false }));
    await assertFails(updateDoc(doc(ed, 'admins', OWNER), { active: false }));
    await assertFails(setDoc(doc(ed, 'admins', 'other-uid'), {
      email: 'other@x.test', role: 'editor', active: true, expiresAt: null,
    }));
  });

  test('owner cannot set active: false or expiresAt on their own admins/OWNER doc', async () => {
    const own = db(OWNER);
    await assertFails(updateDoc(doc(own, 'admins', OWNER), { active: false }));
    await assertFails(updateDoc(doc(own, 'admins', OWNER), { active: true }));
    await assertFails(updateDoc(doc(own, 'admins', OWNER), { expiresAt: futureTs() }));
    await assertFails(updateDoc(doc(own, 'admins', OWNER), { expiresAt: null }));
    await assertFails(setDoc(doc(own, 'admins', OWNER), {
      email: 'owner@x.test', role: 'owner', active: false, expiresAt: pastTs(),
    }));
  });

  test('owner can set/update active and expiresAt on other admin docs; invalid types fail', async () => {
    const own = db(OWNER);
    const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${OWNER}@x.test` });

    // Create with active + timestamp expiresAt
    await assertSucceeds(setDoc(doc(own, 'admins', 'temp-ed'), {
      email: 'temp@x.test', role: 'editor', active: true, expiresAt: futureTs(), ...stamp(),
    }));
    // Update to paused (active: false) and clear expiresAt to null
    await assertSucceeds(updateDoc(doc(own, 'admins', 'temp-ed'), {
      active: false, expiresAt: null, ...stamp(),
    }));
    // Update existing editor doc with future expiresAt
    await assertSucceeds(updateDoc(doc(own, 'admins', EDITOR), {
      active: true, expiresAt: futureTs(), ...stamp(),
    }));

    // Invalid types fail
    await assertFails(setDoc(doc(own, 'admins', 'bad1'), {
      email: 'b1@x.test', role: 'editor', active: 'yes',
    }));
    await assertFails(setDoc(doc(own, 'admins', 'bad2'), {
      email: 'b2@x.test', role: 'editor', active: null,
    }));
    await assertFails(setDoc(doc(own, 'admins', 'bad3'), {
      email: 'b3@x.test', role: 'editor', expiresAt: '2030-01-01',
    }));
    await assertFails(updateDoc(doc(own, 'admins', EDITOR), { expiresAt: 123456789 }));
  });

  test('owners cannot have a non-null expiresAt; clearing legacy expiresAt or promoting with null is allowed', async () => {
    const own = db(OWNER);
    const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${OWNER}@x.test` });

    // Creating another owner with a non-null expiresAt is denied
    await assertFails(setDoc(doc(own, 'admins', 'other-owner'), {
      email: 'o2@x.test', role: 'owner', active: true, expiresAt: futureTs(), ...stamp(),
    }));
    // Creating another owner without expiresAt or with expiresAt: null is allowed
    await assertSucceeds(setDoc(doc(own, 'admins', 'other-owner'), {
      email: 'o2@x.test', role: 'owner', active: true, expiresAt: null, ...stamp(),
    }));
    // Updating another owner to set a non-null expiresAt is denied
    await assertFails(updateDoc(doc(own, 'admins', 'other-owner'), {
      expiresAt: futureTs(), ...stamp(),
    }));

    // Clearing a legacy expiresAt on an existing owner (expiresAt: null) is allowed
    await setAdmin('legacy-owner', {
      email: 'legacy@x.test', role: 'owner', active: true, expiresAt: futureTs(),
    });
    await assertSucceeds(updateDoc(doc(own, 'admins', 'legacy-owner'), {
      expiresAt: null, ...stamp(),
    }));

    // Promoting an editor who has expiresAt to owner without clearing expiresAt is denied
    await setAdmin('exp-editor', {
      email: 'exped@x.test', role: 'editor', active: true, expiresAt: futureTs(),
    });
    await assertFails(updateDoc(doc(own, 'admins', 'exp-editor'), {
      role: 'owner', ...stamp(),
    }));
    // Promoting that editor to owner while clearing expiresAt to null is allowed
    await assertSucceeds(updateDoc(doc(own, 'admins', 'exp-editor'), {
      role: 'owner', expiresAt: null, ...stamp(),
    }));
  });

  test('worst-case whole-document rules budget: active editor with future expiresAt saves full settings/features and saints', async () => {
    await setAdmin(EDITOR, { email: 'editor@x.test', role: 'editor', active: true, expiresAt: futureTs() });
    const ed = db(EDITOR);
    const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` });
    const featRef = doc(ed, 'settings', 'features');

    // 1. Full seeded settings/features create (contains owner-only errorReporting)
    await assertSucceeds(setDoc(doc(db(OWNER), 'settings', 'features'), {
      ...convert(seed.settings.features),
      updatedAt: serverTimestamp(),
      updatedBy: `${OWNER}@x.test`,
    }));

    // 2. Full legacy/toggle/today/live/dailyVerse/imageStyles/footer save
    await assertSucceeds(setDoc(featRef, {
      ...convert(seed.settings.features),
      heroTitleAr: 'أهلًا بكم',
      heroTitleEn: 'Welcome',
      heroSubtitleAr: 'كنيسة القديسين',
      heroSubtitleEn: 'Saints Church',
      bannerEnabled: true,
      bannerAr: 'إعلان',
      bannerEn: 'Notice',
      bannerLink: '/mass-schedule',
      heroMotion: true,
      heroSeasonTint: true,
      heroShowAddress: false,
      aboutMilestones: true,
      copticStrip: 'all',
      dayStartMode: 'fixed',
      dayStartsAt: '05:00',
      topEvent: true,
      commemoration: true,
      topEventServices: true,
      liveEnabled: true,
      liveUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      liveLabelAr: 'بث مباشر للقداس',
      liveLabelEn: 'Live Liturgy',
      liveEndsAt: futureTs(),
      liveBadgeHideOnHome: false,
      weddingBookingOff: false,
      dailyVerse: { mode: 'daily', textAr: 'الرب نوري', refAr: 'مز ٢٧: ١', textEn: 'The Lord is my light', refEn: 'Ps 27:1' },
      imageStyles: { priests: 'avatar', saints: 'card', activities: 'banner' },
      ...stamp(),
    }));

    // 3. Full App & Push save (ADR-057/059, PR-23.3) merged onto that stored full settings/features doc:
    //    first as EDITOR (without owner-only install* / push / pushVapidKey),
    //    then as OWNER with all owner-only install/push keys included.
    const editorPushFields = {
      pushTypes: ['announcements', 'verse_daily', 'katameros_daily', 'seasons', 'feasts', 'reminders'],
      reminderLeads: [0, 15, 60, 1440],
      reminderDefaultLead: 60,
      notifyTypes: [
        ['verse_daily', '07:00', '', 'آية اليوم', 'Verse of the Day', '{verse}', '{verse}'].join('\u001f'),
        ['seasons', '07:00', '3', 'المواسم', 'Seasons', '{season}', '{season}'].join('\u001f'),
      ],
      reminderSources: 'lit,mtg,day',
    };
    const ownerInstallPush = {
      ...editorPushFields,
      installPrompt: true,
      installTitleAr: 'تطبيق الكنيسة',
      installTitleEn: 'Church App',
      installBodyAr: 'تابع القداسات والمواسم',
      installBodyEn: 'Follow liturgies and seasons',
      installApkVersion: '1.2.0',
      installApkBuild: 45,
      installApkSizeMb: 18.5,
      installApkSize32Mb: 17.2,
      installReshowDays: 30,
      installRemindDays: 3,
      push: true,
    };
    await assertSucceeds(setDoc(featRef, { ...editorPushFields, ...stamp() }, { merge: true }));
    await assertFails(setDoc(featRef, { ...ownerInstallPush, ...stamp() }, { merge: true }));
    await assertSucceeds(setDoc(doc(db(OWNER), 'settings', 'features'), {
      ...ownerInstallPush,
      installAndroidUrl: 'https://example.org/app.apk',
      installAndroidUrl32: '/app/older.apk',
      pushVapidKey: 'B'.repeat(88),
      updatedAt: serverTimestamp(),
      updatedBy: `${OWNER}@x.test`,
    }, { merge: true }));

    // Full saints document save (max lengths + split gallery & extraFields updates)
    const img = (i) => ({ source: 'inline', mediaId: `m${i}`, alt: 'a'.repeat(300), w: 800, h: 600 });
    const field = (i) => ({ titleAr: 'ع'.repeat(150), titleEn: 't'.repeat(150), valueAr: 'ق'.repeat(2000), valueEn: `${i}`.repeat(2000).slice(0, 2000) });
    const fullSaintScalars = {
      nameAr: 'الأنبا موسى الأسود',
      nameEn: 'St. Moses the Black',
      bioAr: 'س'.repeat(5000),
      bioEn: 'b'.repeat(5000),
      feastCopticAr: '٢٤ بؤونة',
      feastCopticEn: '24 Paona',
      feastGregorianAr: '١ يوليو',
      feastGregorian: '1 July',
      detailsEnabled: true,
      showDetailImages: true,
      showContacts: true,
      showSocials: true,
      detailsAr: 'ت'.repeat(10000),
      detailsEn: 'd'.repeat(10000),
      image: { source: 'url', url: 'https://img.example.org/cover.jpg', alt: 'cover', w: 800, h: 600 },
      contactPhone: '01012345678',
      whatsapp: '01012345678',
      whatsappUrl: 'https://whatsapp.com/channel/x',
      facebookUrl: 'https://facebook.com/x',
      youtubeUrl: 'https://youtube.com/@x',
      instagramUrl: 'https://instagram.com/x',
      externalUrl: 'https://forms.example.org/register',
      externalLabelAr: 'ن'.repeat(80),
      externalLabelEn: 'Register',
      contactNoteAr: 'م'.repeat(500),
      contactNoteEn: 'Call us',
      visible: true,
      sample: false,
      order: 1,
      gallery: [],
      extraFields: [],
      ...stamp(),
    };
    const saintRef = doc(ed, 'saints', 'worst-case-saint');
    await assertSucceeds(setDoc(saintRef, fullSaintScalars));
    await assertSucceeds(updateDoc(saintRef, { gallery: Array.from({ length: 8 }, (_, i) => img(i)), ...stamp() }));
    await assertSucceeds(updateDoc(saintRef, { extraFields: Array.from({ length: 15 }, (_, i) => field(i)), ...stamp() }));
  });
});

describe('SEC-01: contact throttle cannot be pinged on its own', () => {
  test('standalone writes to meta/contact_rate are rejected', async () => {
    const pub = db(null);
    const rate = doc(pub, 'meta', 'contact_rate');
    await assertFails(setDoc(rate, { lastAt: serverTimestamp() }));
    await assertFails(setDoc(rate, { lastAt: serverTimestamp(), lastMsgId: 'NoSuchMessage1234567' }));
    // An existing message cannot be reused as the proof.
    await assertFails(setDoc(rate, { lastAt: serverTimestamp(), lastMsgId: 'm1' }));
    await assertFails(setDoc(rate, { lastAt: serverTimestamp(), lastMsgId: 'm1m1m1m1m1m1' }));
    await assertFails(setDoc(rate, { lastAt: serverTimestamp(), lastMsgId: 'x', extra: 1 }));
  });

  test('a message alone, or naming another message, is rejected', async () => {
    const pub = db(null);
    await assertFails(setDoc(doc(collection(pub, 'contact_messages')), message()));
    await assertFails(contactBatch(pub, { rate: { lastAt: serverTimestamp() } }).commit());
    await assertFails(contactBatch(pub, { rate: { lastAt: serverTimestamp(), lastMsgId: 'SomeOtherMessageId00' } }).commit());
    await assertFails(contactBatch(pub, {
      rate: { lastAt: Timestamp.fromDate(new Date('2020-01-01')), lastMsgId: 'x'.repeat(20) },
    }).commit());
    // lastMsgId must look like a document id (10-64 chars).
    const batch = writeBatch(pub);
    batch.set(doc(pub, 'contact_messages', 'short'), message());
    batch.set(doc(pub, 'meta', 'contact_rate'), { lastAt: serverTimestamp(), lastMsgId: 'short' });
    await assertFails(batch.commit());
  });

  test('a second submission within 10 s is throttled', async () => {
    const pub = db(null);
    await assertSucceeds(contactBatch(pub).commit());
    await assertFails(contactBatch(pub).commit());
  });

  test('a submission 5 s after the last one is still throttled', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'meta', 'contact_rate'), {
        lastAt: Timestamp.fromMillis(Date.now() - 5000), lastMsgId: 'OldMessageId00000000',
      });
    });
    await assertFails(contactBatch(db(null)).commit());
  });

  test('a standalone rate write cannot replay an existing message', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const f = ctx.firestore();
      await setDoc(doc(f, 'contact_messages', 'ExistingMsg0000001'), { ...message(), createdAt: Timestamp.now() });
      await setDoc(doc(f, 'meta', 'contact_rate'), {
        lastAt: Timestamp.fromMillis(Date.now() - 11000), lastMsgId: 'OldMessageId00000000',
      });
    });
    await assertFails(setDoc(doc(db(null), 'meta', 'contact_rate'), {
      lastAt: serverTimestamp(), lastMsgId: 'ExistingMsg0000001',
    }));
  });

  test('the throttle opens again after 10 s', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'meta', 'contact_rate'), {
        lastAt: Timestamp.fromMillis(Date.now() - 11000), lastMsgId: 'OldMessageId00000000',
      });
    });
    await assertSucceeds(contactBatch(db(null)).commit());
  });

  test('contact_messages create allows deletedAt: null and rejects non-null deletedAt', async () => {
    const pub = db(null);
    await assertSucceeds(contactBatch(pub, { msg: { ...message(), deletedAt: null } }).commit());
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'meta', 'contact_rate'), {
        lastAt: Timestamp.fromMillis(Date.now() - 11000), lastMsgId: 'OldMessageId00000001',
      });
    });
    await assertFails(contactBatch(pub, { msg: { ...message(), deletedAt: Timestamp.now() } }).commit());
  });
});

describe('SEC-02: media can be fetched by id but not listed publicly', () => {
  test('public get, admin-only list', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'media', 'm1'), {
        dataBase64: 'AAAA', contentType: 'image/webp', createdAt: Timestamp.now(), createdBy: 'x',
      });
    });
    await assertSucceeds(getDoc(doc(db(null), 'media', 'm1')));
    await assertFails(getDocs(collection(db(null), 'media')));
    await assertFails(getDocs(collection(db(STRANGER), 'media')));
    await assertSucceeds(getDocs(collection(db(EDITOR), 'media')));
  });
});

describe('SEC-03: admin docs carry valid edit stamps', () => {
  test('owner writes must stamp now and as themselves', async () => {
    const own = db(OWNER);
    await assertSucceeds(setDoc(doc(own, 'admins', 'a1'), {
      email: 'a1@x.test', role: 'editor', updatedAt: serverTimestamp(), updatedBy: `${OWNER}@x.test`,
    }));
    await assertFails(setDoc(doc(own, 'admins', 'a2'), {
      email: 'a2@x.test', role: 'editor', updatedAt: serverTimestamp(), updatedBy: 'someone@else.test',
    }));
    await assertFails(setDoc(doc(own, 'admins', 'a3'), {
      email: 'a3@x.test', role: 'editor', updatedAt: Timestamp.fromDate(new Date('2020-01-01')),
    }));
    await assertFails(setDoc(doc(own, 'admins', 'a4'), { email: 'a4@x.test', role: 'editor', updatedBy: 42 }));
  });
});

describe('SEC-04: season flag, coordinates flag and safe links', () => {
  const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` });

  test('Season.replacesRegular is an optional bool', async () => {
    const ed = db(EDITOR);
    const season = { key: 'revival_moses', nameAr: 'نهضة', active: true };
    await assertSucceeds(setDoc(doc(ed, 'seasons', 's1'), season)); // absent = replaces
    await assertSucceeds(setDoc(doc(ed, 'seasons', 's2'), { ...season, replacesRegular: false }));
    await assertSucceeds(updateDoc(doc(ed, 'seasons', 's2'), { replacesRegular: true, ...stamp() }));
    await assertFails(updateDoc(doc(ed, 'seasons', 's2'), { replacesRegular: 'no' }));
    await assertFails(setDoc(doc(ed, 'seasons', 's3'), { ...season, replacesRegular: 1 }));
  });

  test('Season.announceUpcoming (bool) and Season.announceFrom (Timestamp) (#142)', async () => {
    const ed = db(EDITOR);
    const season = { key: 'nativity', nameAr: 'عيد الميلاد', active: true };
    const ts = Timestamp.fromDate(new Date('2027-01-01T10:00:00Z'));

    await assertSucceeds(setDoc(doc(ed, 'seasons', 'sa1'), { ...season, announceUpcoming: false }));
    await assertSucceeds(setDoc(doc(ed, 'seasons', 'sa2'), { ...season, announceUpcoming: true, announceFrom: ts }));
    await assertSucceeds(updateDoc(doc(ed, 'seasons', 'sa2'), { announceFrom: null, ...stamp() }));
    await assertSucceeds(updateDoc(doc(ed, 'seasons', 'sa1'), { announceUpcoming: true, announceFrom: ts, ...stamp() }));

    await assertFails(setDoc(doc(ed, 'seasons', 'sa_bad_bool1'), { ...season, announceUpcoming: 'yes' }));
    await assertFails(setDoc(doc(ed, 'seasons', 'sa_bad_bool2'), { ...season, announceUpcoming: null }));
    await assertFails(updateDoc(doc(ed, 'seasons', 'sa1'), { announceUpcoming: 1, ...stamp() }));
    await assertFails(setDoc(doc(ed, 'seasons', 'sa_bad_ts1'), { ...season, announceFrom: '2027-01-01' }));
    await assertFails(updateDoc(doc(ed, 'seasons', 'sa2'), { announceFrom: 12345, ...stamp() }));
  });

  test('settings/church: coordinatesApproximate is a bool and social links are http(s)', async () => {
    const ed = db(EDITOR);
    const ref = doc(ed, 'settings', 'church');
    await assertSucceeds(updateDoc(ref, { coordinatesApproximate: true }));
    await assertFails(updateDoc(ref, { coordinatesApproximate: 'yes' }));
    await assertSucceeds(updateDoc(ref, { facebook: '' }));
    for (const k of ['facebook', 'youtube', 'instagram', 'whatsappChannel', 'mapsUrl', 'heroImageUrl']) {
      await assertSucceeds(updateDoc(ref, { [k]: 'https://example.org/page' }));
      await assertSucceeds(updateDoc(ref, { [k]: 'HTTPS://Example.org/Page' })); // scheme case-insensitive
      await assertFails(updateDoc(ref, { [k]: 'javascript:alert(1)' }), k);
      await assertFails(updateDoc(ref, { [k]: 'example-custom-scheme://marker' }), k);
      await assertFails(updateDoc(ref, { [k]: '/relative' }), k);
    }
    // Worst-case full-document write covering all 31 allowed keys + expiring admin + stampOk fallback
    await env.withSecurityRulesDisabled((ctx) =>
      setDoc(doc(ctx.firestore(), 'admins', EDITOR), {
        email: `${EDITOR}@x.test`,
        role: 'editor',
        active: true,
        expiresAt: Timestamp.fromDate(new Date(Date.now() + 3600 * 1000)),
      }),
    );
    const fullChurchFields = FULL_CHURCH_FIELDS;
    await assertSucceeds(
      setDoc(ref, {
        ...fullChurchFields,
        updatedAt: serverTimestamp(),
        updatedBy: `${EDITOR}@x.test`,
      }),
    );
    // Worst-case updateDoc hitting stampOk's resource.data.get(...) fallback and expiresAt check
    await assertSucceeds(updateDoc(ref, fullChurchFields));
    await env.withSecurityRulesDisabled((ctx) =>
      setDoc(doc(ctx.firestore(), 'admins', EDITOR), {
        email: `${EDITOR}@x.test`,
        role: 'editor',
        active: true,
        expiresAt: null,
      }),
    );
  });

  test('alert links: http(s) URL or in-app path only', async () => {
    const ed = db(EDITOR);
    const alert = { titleAr: 'تنويه', active: true };
    await assertSucceeds(setDoc(doc(ed, 'alerts', 'a1'), { ...alert, link: '/mass-schedule' }));
    await assertSucceeds(setDoc(doc(ed, 'alerts', 'a2'), { ...alert, link: 'https://www.facebook.com/x' }));
    await assertSucceeds(setDoc(doc(ed, 'alerts', 'a3'), { ...alert, link: '' }));
    await assertSucceeds(setDoc(doc(ed, 'alerts', 'a4'), { ...alert, link: 'Http://example.org/x' }));
    for (const link of ['javascript:alert(1)', 'data:text/html,x', '//evil.example', 'not a link']) {
      await assertFails(setDoc(doc(ed, 'alerts', 'bad'), { ...alert, link }), link);
    }
  });

  test('activity and meeting links: http(s) URLs only', async () => {
    const ed = db(EDITOR);
    const activity = { titleAr: 'نشاط', category: 'choir' };
    await assertSucceeds(setDoc(doc(ed, 'activities', 'a1'), { ...activity, link: 'https://www.youtube.com/@x' }));
    await assertFails(setDoc(doc(ed, 'activities', 'a2'), { ...activity, link: 'javascript:alert(1)' }));
    await assertFails(setDoc(doc(ed, 'activities', 'a3'), { ...activity, link: '/clinics' }));
    const meeting = { stage: 'youth', nameAr: 'اجتماع' };
    await assertSucceeds(setDoc(doc(ed, 'meetings', 'm1'), {
      ...meeting, facebookUrl: 'https://www.facebook.com/MaximousYouth', whatsappUrl: 'https://chat.whatsapp.com/abc',
    }));
    await assertFails(setDoc(doc(ed, 'meetings', 'm2'), { ...meeting, facebookUrl: 'javascript:alert(1)' }));
    await assertFails(setDoc(doc(ed, 'meetings', 'm3'), { ...meeting, whatsappUrl: 'vbscript:x' }));
  });
});

// ---------------------------------------------------------------------------
// PR #11: optional item detail pages (6 collections) + page headers & footer.
describe('PR #11: item detail pages', () => {
  const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` });
  const base = {
    meetings: { stage: 'youth', nameAr: 'اجتماع', facebookUrl: 'https://facebook.com/m', whatsappUrl: 'https://chat.whatsapp.com/m' },
    activities: { titleAr: 'كورال', contactPhone: '01012345678', link: 'https://fb.example.org/choir' },
    facilities: { nameAr: 'الحضانة', phone: '0123' },
    priests: { name: 'أبونا', status: 'serving' },
    milestones: { titleAr: 'زيارة' },
    saints: { nameAr: 'الأنبا موسى' },
  };
  const COLS = Object.keys(base);
  const img = (i) => ({ source: 'inline', mediaId: `m${i}`, alt: 'a'.repeat(300), w: 800, h: 600 });
  const field = (i) => ({ titleAr: 'ع'.repeat(150), titleEn: 't'.repeat(150), valueAr: 'ق'.repeat(2000), valueEn: `${i}`.repeat(2000).slice(0, 2000) });
  const row = (r) => ({ titleAr: '', titleEn: '', valueAr: '', valueEn: '', ...r });
  const common = {
    detailsEnabled: true, showDetailImages: false, showContacts: true, showSocials: false,
    detailsAr: 'ت'.repeat(10000), detailsEn: 'd'.repeat(10000),
    gallery: Array.from({ length: 8 }, (_, i) => img(i)),
    extraFields: Array.from({ length: 15 }, (_, i) => field(i)),
    whatsapp: '01012345678', whatsappUrl: 'https://whatsapp.com/channel/x', facebookUrl: 'https://facebook.com/x',
    youtubeUrl: 'https://youtube.com/@x', instagramUrl: 'https://instagram.com/x',
    externalLabelAr: 'ن'.repeat(80), externalLabelEn: 'Register', contactNoteAr: 'م'.repeat(500), contactNoteEn: 'Call us',
  };
  // Collection-specific keys: the phone / link fields a collection lacks.
  const extra = (col) => ({
    ...(col === 'facilities' ? {} : { contactPhone: '01012345678' }),
    ...(col === 'activities' ? {} : { externalUrl: 'https://forms.example.org/register' }),
    image: { source: 'url', url: 'https://img.example.org/cover.jpg', alt: 'cover' },
  });

  // Firestore evaluates at most 1,000 expressions per request. These are the
  // heaviest writes the admin form makes: a create carrying every field, then
  // the full gallery and the full extraFields list (each in its own update).
  test('worst case (max lengths, 8 photos, 15 fields) passes on all 6 collections', async () => {
    const ed = db(EDITOR);
    const { gallery, extraFields, ...scalars } = common;
    for (const col of COLS) {
      try {
        const ref = doc(ed, col, 'full');
        await assertSucceeds(setDoc(ref, {
          ...base[col], ...scalars, ...extra(col), gallery: [], extraFields: [], visible: true, sample: true, order: 1, ...stamp(),
        }));
        await assertSucceeds(updateDoc(ref, { gallery, ...stamp() }));
        await assertSucceeds(updateDoc(ref, { extraFields, ...stamp() }));
        // A list saved together with the detail text / toggles.
        await assertSucceeds(updateDoc(ref, { gallery: gallery.slice(1), detailsEnabled: false, detailsAr: 'ت'.repeat(10000), ...stamp() }));
        await assertSucceeds(updateDoc(ref, { extraFields: extraFields.slice(1), showContacts: false, contactNoteEn: 'x'.repeat(500), ...stamp() }));
        // ...and ordinary edits of that worst-case doc.
        await assertSucceeds(updateDoc(ref, { detailsEn: 'short', youtubeUrl: 'https://youtube.com/@y', ...stamp() }));
        await assertSucceeds(updateDoc(ref, { visible: false, order: 2, ...stamp() }));
      } catch (e) {
        throw new Error(`${col}: ${e.message}`);
      }
    }
  });

  test('every detail field is optional; cleared values are accepted', async () => {
    const ed = db(EDITOR);
    for (const col of COLS) {
      await assertSucceeds(setDoc(doc(ed, col, 'plain'), base[col]));
      // The admin form writes '' for cleared text and null for a removed image / list.
      await assertSucceeds(updateDoc(doc(ed, col, 'plain'), {
        detailsAr: '', detailsEn: '', gallery: null, extraFields: null, image: null, whatsappUrl: '', youtubeUrl: '',
        instagramUrl: '', facebookUrl: '', externalLabelAr: '', externalLabelEn: '', contactNoteAr: '', contactNoteEn: '',
        whatsapp: '', ...(col === 'activities' ? {} : { externalUrl: '' }),
        ...(col === 'facilities' ? {} : { contactPhone: '' }),
      }));
      await assertSucceeds(updateDoc(doc(ed, col, 'plain'), { gallery: [], extraFields: [] }));
      // Shared keys a collection already had keep accepting null (legacy docs).
      if (col === 'meetings') await assertSucceeds(updateDoc(doc(ed, col, 'plain'), { facebookUrl: null, whatsappUrl: null }));
      if (col === 'activities') await assertSucceeds(updateDoc(doc(ed, col, 'plain'), { contactPhone: null }));
    }
  });

  test('stored lists are re-validated only when they change (expression budget)', async () => {
    // A legacy / out-of-band list is not re-checked by an unrelated edit, but
    // replacing it must be valid.
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'saints', 'old'), { ...base.saints, gallery: [{ source: 'url', url: 'http://x.org/a.jpg' }] });
    });
    const ed = db(EDITOR);
    await assertSucceeds(updateDoc(doc(ed, 'saints', 'old'), { nameEn: 'St Moses', ...stamp() }));
    await assertFails(updateDoc(doc(ed, 'saints', 'old'), { gallery: [{ source: 'url', url: 'http://x.org/b.jpg' }] }));
    await assertSucceeds(updateDoc(doc(ed, 'saints', 'old'), { gallery: [img(1)] }));
  });

  test('cover image: meetings and facilities now accept image + gallery', async () => {
    const ed = db(EDITOR);
    for (const col of ['meetings', 'facilities']) {
      await assertSucceeds(setDoc(doc(ed, col, 'i'), {
        ...base[col], image: { source: 'inline', mediaId: 'cover1' }, gallery: [{ source: 'url', url: 'https://x.org/a.jpg' }],
      }));
      await assertFails(updateDoc(doc(ed, col, 'i'), { image: { source: 'url', url: 'http://x.org/a.jpg' } }));
    }
  });

  test('gallery: list of valid images, at most 8', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'saints', 's'), base.saints));
    const bad = [
      'not a list',
      { a: 1 },
      Array.from({ length: 9 }, (_, i) => img(i)),
      [{ source: 'url', url: 'http://x.org/a.jpg' }],
      [{ source: 'url', url: 'javascript:alert(1)' }],
      [img(0), { source: 'inline', mediaId: 'bad id!' }],
      [img(0), img(1), img(2), img(3), img(4), img(5), img(6), { source: 'inline', mediaId: 'a/b' }],
      [{ source: 'inline', mediaId: 'm1', extra: 1 }],
      ['https://x.org/a.jpg'],
    ];
    for (const gallery of bad) {
      await assertFails(updateDoc(doc(ed, 'saints', 's'), { gallery }), JSON.stringify(gallery).slice(0, 80));
    }
    await assertSucceeds(updateDoc(doc(ed, 'saints', 's'), { gallery: [img(0), { source: 'storage', url: 'https://x.org/b.png' }] }));
  });

  test('extraFields: up to 15 titled rows with known keys and bounded text', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'meetings', 'm'), base.meetings));
    const ok = row({ titleAr: 'المكان', valueAr: 'القاعة' });
    const bad = [
      'x',
      [ok, 'row'],
      Array.from({ length: 16 }, () => ok),
      [row({ valueAr: 'بدون عنوان' })],
      [row({ titleAr: '   ', titleEn: '\n', valueAr: 'x' })],
      [{ titleAr: 'المكان', valueAr: 'القاعة' }], // the form always writes all four keys
      [row({ titleAr: ' x', valueAr: 'x' })], // titles are trimmed by the form
      [{ ...ok, valueEn: 'x'.repeat(2001) }],
      [{ ...ok, titleEn: 'x'.repeat(151) }],
      [{ ...ok, valueAr: ['x'] }],
      [...Array.from({ length: 14 }, () => ok), { ...ok, valueAr: 'x'.repeat(2001) }],
    ];
    for (const extraFields of bad) {
      await assertFails(updateDoc(doc(ed, 'meetings', 'm'), { extraFields }), JSON.stringify(extraFields).slice(0, 80));
    }
    await assertSucceeds(updateDoc(doc(ed, 'meetings', 'm'), { extraFields: [ok, row({ titleEn: 'Age' })] }));
    await assertSucceeds(updateDoc(doc(ed, 'meetings', 'm'), { extraFields: Array.from({ length: 15 }, (_, i) => field(i)) }));
  });

  test('links are http(s) only; toggles are bools; text is bounded', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'priests', 'p'), base.priests));
    const ref = doc(ed, 'priests', 'p');
    for (const k of ['youtubeUrl', 'instagramUrl', 'externalUrl', 'facebookUrl', 'whatsappUrl']) {
      await assertFails(updateDoc(ref, { [k]: 'javascript:alert(1)' }), k);
      await assertFails(updateDoc(ref, { [k]: 'not a link' }), k);
      await assertFails(updateDoc(ref, { [k]: `https://x.org/${'a'.repeat(500)}` }), k);
      await assertSucceeds(updateDoc(ref, { [k]: 'HTTPS://x.org/page' }));
    }
    for (const k of ['detailsEnabled', 'showDetailImages', 'showContacts', 'showSocials']) {
      await assertFails(updateDoc(ref, { [k]: 'yes' }), k);
      await assertFails(updateDoc(ref, { [k]: null }), k);
    }
    const tooLong = {
      detailsAr: 10001, detailsEn: 10001, whatsapp: 21, contactPhone: 21, externalLabelAr: 81, externalLabelEn: 81,
      contactNoteAr: 501, contactNoteEn: 501,
    };
    for (const [k, n] of Object.entries(tooLong)) {
      await assertFails(updateDoc(ref, { [k]: 'x'.repeat(n) }), k);
    }
    await assertFails(updateDoc(ref, { detailsAr: 5 }));
    await assertFails(updateDoc(ref, { youtubeUrl: 7 }));
    await assertFails(updateDoc(ref, { contactNoteAr: ['x'] }));
  });

  // Codex P2 / CodeRabbit (PR #11): the joined-string validators must not turn a number
  // (or a bool / list) into text, accept the text 'null' for a null field, or
  // take numbers as strings.
  test('text fields reject non-strings; weekday, year and image w/h reject strings', async () => {
    const ed = db(EDITOR);
    for (const col of COLS) await assertSucceeds(setDoc(doc(ed, col, 't'), base[col]));
    const bad = {
      meetings: [{ nameEn: 5 }, { hallAr: true }, { notes: ['x'] }, { start: 700 }, { facebookUrl: 1 }, { weekday: '5' },
        { weekday: 'null' }, { contactPhone: 123 }, { contactPhone: true }, { whatsappUrl: 'null' }, { facebookUrl: 'null' },
        { externalUrl: 'null' }, { whatsapp: 123 }],
      activities: [{ contactPhone: 123 }, { titleEn: 5 }, { descAr: 1 }, { link: 2 }, { category: false }],
      facilities: [{ phone: 123 }, { nameEn: 5 }, { hoursAr: 9 }, { type: 1 }],
      priests: [{ nameEn: 5 }, { bioAr: 1 }, { ordinationDate: 1990 }, { rank: 'null' }, { status: 'null' }, { status: 5 },
        { rank: '' }, { externalUrl: 'null' }],
      milestones: [{ titleEn: 5 }, { year: '2000' }, { year: 'null' }, { icon: 3 }, { contactPhone: 123 }],
      saints: [{ nameEn: 5 }, { feastGregorian: 7 }, { bioEn: {} }],
    };
    for (const [col, list] of Object.entries(bad)) {
      for (const patch of list) {
        await assertFails(updateDoc(doc(ed, col, 't'), patch), `${col} ${JSON.stringify(patch)}`);
        await assertFails(setDoc(doc(ed, col, 'n'), { ...base[col], ...patch }), `create ${col} ${JSON.stringify(patch)}`);
      }
    }
    for (const w of [{ w: '800' }, { h: '600' }, { w: 'null' }]) {
      await assertFails(updateDoc(doc(ed, 'saints', 't'), { image: { source: 'inline', mediaId: 'm1', ...w } }), JSON.stringify(w));
    }
    // The same fields with the right types (or null / absent) still pass.
    await assertSucceeds(updateDoc(doc(ed, 'meetings', 't'), { nameEn: 'Youth', weekday: 5, start: '19:00', notes: null }));
    await assertSucceeds(updateDoc(doc(ed, 'meetings', 't'), { weekday: null, hallAr: null }));
    await assertSucceeds(updateDoc(doc(ed, 'activities', 't'), { contactPhone: '0123', titleEn: null }));
    await assertSucceeds(updateDoc(doc(ed, 'facilities', 't'), { phone: '0123', hoursAr: '' }));
    await assertSucceeds(updateDoc(doc(ed, 'priests', 't'), { rank: 'hegumen', status: null, ordinationDate: '1990-01-01' }));
    await assertSucceeds(updateDoc(doc(ed, 'milestones', 't'), { year: 2000, icon: null }));
    await assertSucceeds(updateDoc(doc(ed, 'milestones', 't'), { year: null }));
    await assertSucceeds(updateDoc(doc(ed, 'saints', 't'), { image: { source: 'inline', mediaId: 'm1', w: 800, h: null } }));
  });

  test('no duplicate inputs: facilities have no contactPhone, activities no externalUrl', async () => {
    const ed = db(EDITOR);
    await assertFails(setDoc(doc(ed, 'facilities', 'x'), { ...base.facilities, contactPhone: '0123' }));
    await assertFails(setDoc(doc(ed, 'activities', 'x'), { ...base.activities, externalUrl: 'https://x.org' }));
    await assertFails(setDoc(doc(ed, 'activities', 'x'), { ...base.activities, link: 'javascript:alert(1)' }));
  });

  test('liturgies, seasons and alerts take no detail fields', async () => {
    const ed = db(EDITOR);
    const docs = {
      liturgies: { nameAr: 'قداس', start: '07:00', weekday: 7 },
      seasons: { key: 'pascha', nameAr: 'القيامة' },
      alerts: { titleAr: 'تنويه' },
    };
    for (const [col, d] of Object.entries(docs)) {
      await assertSucceeds(setDoc(doc(ed, col, 'ok'), d));
      for (const k of ['detailsEnabled', 'gallery', 'extraFields', 'youtubeUrl']) {
        const v = k === 'detailsEnabled' ? true : k === 'youtubeUrl' ? 'https://youtube.com/x' : [];
        await assertFails(setDoc(doc(ed, col, 'bad'), { ...d, [k]: v }), `${col}.${k}`);
      }
    }
  });

  test('a content doc may carry up to 80 keys (legacy + detail fields)', async () => {
    const legacy = Object.fromEntries(Array.from({ length: 40 }, (_, i) => [`legacy${i}`, 'x']));
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'priests', 'wide'), { ...base.priests, ...legacy });
    });
    const ed = db(EDITOR);
    // 2 + 40 legacy + 20 detail keys + image + stamps < 80.
    await assertSucceeds(updateDoc(doc(ed, 'priests', 'wide'), { ...common, gallery: [], extraFields: [], ...extra('priests'), ...stamp() }));
    const more = Object.fromEntries(Array.from({ length: 30 }, (_, i) => [`more${i}`, 'x']));
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'priests', 'wider'), { ...base.priests, ...legacy, ...more });
    });
    await assertFails(updateDoc(doc(ed, 'priests', 'wider'), { ...common, gallery: [], extraFields: [], ...extra('priests') }));
  });
});

// PR #12: the admin editors' real write sequence. DocEditor saves an item in
// up to three writes (splitSavePayload): everything else first (a create
// carries every field, the empty lists included), then the gallery, then the
// extraFields; AdminRepository merges updates with mergeFields (written map
// fields are replaced, not deep-merged).
describe('PR #12: admin editor save paths', () => {
  const by = `${EDITOR}@x.test`;
  const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: by });
  const merge = (ref, data) => { const d = { ...data, ...stamp() }; return setDoc(ref, d, { mergeFields: Object.keys(d) }); };
  const own = {
    meetings: { stage: 'youth', nameAr: 'اجتماع', nameEn: 'Youth', weekday: 5, start: '19:00', end: '21:00', hallAr: 'ق', hallEn: 'h', notes: 'n' },
    activities: { category: 'choir', titleAr: 'كورال', titleEn: 'Choir', descAr: 'و'.repeat(2000), descEn: 'd', scheduleAr: 's', scheduleEn: 's', ageRange: '8-12' },
    facilities: { type: 'nursery', nameAr: 'الحضانة', nameEn: 'Nursery', descAr: 'و'.repeat(2000), descEn: 'd', hoursAr: 'h', hoursEn: 'h' },
    priests: { name: 'أبونا', nameEn: 'Fr', rank: 'priest', ordinationDate: '2001-03', hegumenDate: '', status: 'serving', departedDate: '', bioAr: 'ن'.repeat(5000), bioEn: 'b' },
    milestones: { titleAr: 'زيارة', titleEn: 'Visit', descAr: 'و'.repeat(2000), descEn: 'd', year: 1990, icon: 'pope' },
    saints: { nameAr: 'الأنبا موسى', nameEn: 'St Moses', bioAr: 'س'.repeat(5000), bioEn: 'b', feastCopticAr: 'f', feastCopticEn: 'f', feastGregorianAr: 'g', feastGregorian: 'g' },
  };
  // Every detail key the admin schema writes for a new item (DocEditor.collect).
  const detail = (col) => ({
    detailsEnabled: true, detailsAr: 'ت'.repeat(10000), detailsEn: 'd'.repeat(10000),
    image: { source: 'inline', mediaId: 'cover1', alt: 'a'.repeat(300), w: 800, h: 600 }, showDetailImages: true,
    showContacts: true, showSocials: true,
    [col === 'facilities' ? 'phone' : 'contactPhone']: '01012345678',
    whatsapp: '01012345678', whatsappUrl: 'https://chat.whatsapp.com/x', facebookUrl: 'https://facebook.com/x',
    youtubeUrl: 'https://youtube.com/@x', instagramUrl: 'https://instagram.com/x',
    [col === 'activities' ? 'link' : 'externalUrl']: 'https://forms.example.org/register',
    externalLabelAr: 'ن'.repeat(80), externalLabelEn: 'e'.repeat(80), contactNoteAr: 'م'.repeat(500), contactNoteEn: 'n'.repeat(500),
    order: 10, visible: true, ...(['milestones', 'saints'].includes(col) ? {} : { sample: true }),
  });
  const gallery = Array.from({ length: 8 }, (_, i) => ({ source: 'inline', mediaId: `g${i}`, alt: 'a'.repeat(300), w: 800, h: 600 }));
  const extraFields = Array.from({ length: 15 }, () => ({ titleAr: 'ع'.repeat(150), titleEn: 't'.repeat(150), valueAr: 'ق'.repeat(2000), valueEn: 'v'.repeat(2000) }));

  test('new item at maximum size: create, then the gallery, then the extra fields (all 6 collections)', async () => {
    const ed = db(EDITOR);
    for (const col of Object.keys(own)) {
      try {
        const ref = doc(ed, col, 'new');
        await assertSucceeds(setDoc(ref, { ...own[col], ...detail(col), gallery: [], extraFields: [], ...stamp() }));
        await assertSucceeds(merge(ref, { gallery }));
        await assertSucceeds(merge(ref, { extraFields }));
      } catch (e) {
        throw new Error(`${col}: ${e.message}`);
      }
    }
  });

  test('editing every field at once still fits when the lists go in their own writes', async () => {
    const ed = db(EDITOR);
    for (const col of Object.keys(own)) {
      try {
        const ref = doc(ed, col, 'edit');
        await env.withSecurityRulesDisabled(async (ctx) => {
          await setDoc(doc(ctx.firestore(), col, 'edit'), { ...own[col], ...detail(col), gallery, extraFields });
        });
        // Base write: every scalar changed, the cover image replaced (a map
        // field: mergeFields replaces it, so the old mediaId does not linger).
        // Free-text fields (names, descriptions, labels, notes): last char edited.
        const text = /(Ar|En|^name|^notes|^doctorName|^ageRange|^feastGregorian)$/;
        const changed = Object.fromEntries(Object.entries({ ...own[col], ...detail(col) }).map(([k, v]) =>
          [k, typeof v === 'string' && text.test(k) ? `${v.slice(0, -1)}x` : v]));
        await assertSucceeds(merge(ref, { ...changed, detailsEnabled: false, showContacts: false, image: { source: 'url', url: 'https://img.example.org/new.jpg' } }));
        let after;
        await env.withSecurityRulesDisabled(async (ctx) => { after = (await getDoc(doc(ctx.firestore(), col, 'edit'))).data(); });
        if ('mediaId' in after.image) throw new Error('image map was deep-merged');
        await assertSucceeds(merge(ref, { gallery: [...gallery].reverse() }));
        await assertSucceeds(merge(ref, { extraFields: extraFields.slice(1) }));
      } catch (e) {
        throw new Error(`${col}: ${e.message}`);
      }
    }
  });

  // FeaturesScreen saves FeatureSettings.toMap(): every key, all 8 pages.
  test('features editor: whole-document save at maximum size, then a reset page disappears', async () => {
    const header = { titleAr: 'ع'.repeat(200), titleEn: 't'.repeat(200), subtitleAr: 'س'.repeat(300), subtitleEn: 's'.repeat(300), introAr: 'م'.repeat(1500), introEn: 'i'.repeat(1500) };
    const pages = ['about', 'schedule', 'education', 'activities', 'clinics', 'services', 'contact', 'ask'];
    const sections = Object.fromEntries(['schedule', 'meetings', 'clinics', 'services', 'history', 'milestones', 'saints', 'priests',
      'departedPriests', 'activities', 'alerts', 'contactInfo', 'socials', 'contactForm', 'assistant', 'media', 'dailyVerse'].map((k) => [k, true]));
    const full = {
      sections, homeOrder: ['banner', 'alerts', 'nextMass', 'quickContacts', 'milestones', 'directory', 'map'], homeHidden: ['map'],
      heroTitleAr: 'ع'.repeat(200), heroTitleEn: 'T', heroSubtitleAr: 'س'.repeat(300), heroSubtitleEn: 'S', bannerEnabled: true,
      bannerAr: 'ب'.repeat(500), bannerEn: 'B', bannerLink: '/mass-schedule', theme: 'navy',
      pageHeaders: Object.fromEntries(pages.map((p) => [p, header])),
      footer: { showPhones: false, showSocials: true, showQuickLinks: false, noteAr: 'م'.repeat(500), noteEn: 'n'.repeat(500) },
      dailyVerse: { mode: 'fixed', textAr: 'ع'.repeat(500), refAr: 'ي'.repeat(60) },
    };
    const ref = doc(db(EDITOR), 'settings', 'features');
    // featuresSaveWrites: everything else first, then pageHeaders on its own
    // (the whole document plus 8 changed pages in one write exceeds the budget).
    const { pageHeaders, ...base } = full;
    await assertFails(merge(ref, full));
    // First save (no document yet), and the first save over the seeded doc.
    await assertSucceeds(merge(ref, base));
    await assertSucceeds(merge(ref, { pageHeaders }));
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'settings', 'features'), { ...convert(seed.settings.features), legacyField: 'x' });
    });
    await assertSucceeds(merge(ref, base));
    await assertSucceeds(merge(ref, { pageHeaders }));
    const { ask, ...rest } = pageHeaders;
    await assertSucceeds(merge(ref, { ...base, theme: 'green' }));
    await assertSucceeds(merge(ref, { pageHeaders: rest }));
    let stored;
    await env.withSecurityRulesDisabled(async (ctx) => { stored = (await getDoc(doc(ctx.firestore(), 'settings', 'features'))).data(); });
    if ('ask' in stored.pageHeaders) throw new Error('reset page header was kept (deep merge)');
    if (stored.legacyField !== 'x') throw new Error('untouched legacy key was dropped');
  });

  test('why the editor splits: both full lists in one write exceed the expression budget', async () => {
    const ref = doc(db(EDITOR), 'saints', 'both');
    await assertSucceeds(setDoc(ref, { ...own.saints, gallery: [], extraFields: [] }));
    await assertFails(merge(ref, { gallery, extraFields }));
  });
});

describe('PR #11: page headers & footer (settings/features)', () => {
  const footer = { showPhones: true, showSocials: false, showQuickLinks: true, noteAr: 'م'.repeat(500), noteEn: 'Note' };
  const header = { titleAr: 'ع'.repeat(200), titleEn: 'T', subtitleAr: 'س'.repeat(300), subtitleEn: '', introAr: 'م'.repeat(1500), introEn: 'Intro' };
  const pages = ['about', 'schedule', 'education', 'activities', 'clinics', 'services', 'contact', 'ask'];
  const all = Object.fromEntries(pages.map((p) => [p, header]));
  const empty = { titleAr: '', titleEn: '', subtitleAr: '', subtitleEn: '', introAr: '', introEn: '' };

  test('admins save page headers and footer (worst case: all 8 pages, max lengths)', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { theme: 'navy', pageHeaders: {}, footer: { showPhones: true, showSocials: true, showQuickLinks: true, noteAr: '', noteEn: '' } }));
    await assertSucceeds(setDoc(ref, { sections: { media: true }, pageHeaders: all, footer, updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` }));
    await assertSucceeds(setDoc(ref, { pageHeaders: { clinics: { ...empty, titleAr: 'عياداتنا' } }, footer: {} }));
    // Editing one page (whole-document save, as the admin form does) and removing another.
    await assertSucceeds(setDoc(ref, { pageHeaders: all, footer }));
    await assertSucceeds(setDoc(ref, { pageHeaders: { ...all, about: { ...header, titleEn: 'About us' } }, footer }));
    const { ask, ...withoutAsk } = all;
    await assertSucceeds(setDoc(ref, { pageHeaders: withoutAsk, footer }));
  });

  test('rejects invalid footer shapes', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    const bad = [
      'x', [], { ...footer, extra: true }, { showPhones: 'yes' }, { showSocials: null }, { showQuickLinks: 1 },
      { noteAr: 'x'.repeat(501) }, { noteEn: 5 },
    ];
    for (const f of bad) {
      await assertFails(setDoc(ref, { footer: f }), JSON.stringify(f).slice(0, 60));
    }
  });

  test('rejects invalid pageHeaders shapes', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    const bad = [
      'x', ['about'], { home: header }, { about: 'x' }, { about: { ...header, link: 'https://x.org' } },
      { about: { ...empty, titleEn: 'x'.repeat(201) } }, { schedule: { ...empty, subtitleAr: 'x'.repeat(301) } },
      { ask: { ...empty, introEn: 'x'.repeat(1501) } }, { contact: { ...empty, titleAr: ['x'] } },
      { about: { titleAr: 'partial' } }, { ...all, ask: { ...empty, introAr: 'x'.repeat(1501) } },
    ];
    for (const h of bad) {
      await assertFails(setDoc(ref, { pageHeaders: h }), JSON.stringify(h).slice(0, 60));
    }
  });

  test('legacy keys still merge; the seed features doc (with the new maps) is valid', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'settings', 'features'), { ...convert(seed.settings.features), legacyField: 'x' });
    });
    const ref = doc(db(EDITOR), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { footer: { ...footer, showPhones: false }, ...{ updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` } }, { merge: true }));
    await assertSucceeds(setDoc(ref, { pageHeaders: { about: { ...empty, titleEn: 'About us' } } }, { merge: true }));
    await assertFails(setDoc(ref, { pageHeaders: { bogus: {} } }, { merge: true }));
    const f = seed.settings.features;
    if (!('pageHeaders' in f) || !('footer' in f)) throw new Error('seed settings/features lacks pageHeaders/footer');
  });
});

describe('ADR-022: hero motion & video switch (settings/features.heroMotion)', () => {
  test('admins switch hero motion off and on; only a bool is accepted', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', heroMotion: false }));
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', heroMotion: true }));
    for (const v of ['off', 0, null, { on: true }]) {
      await assertFails(setDoc(ref, { heroMotion: v }), JSON.stringify(v));
    }
  });

  test('visitors cannot change it', async () => {
    await assertFails(setDoc(doc(db(null), 'settings', 'features'), { heroMotion: false }));
  });
});

describe('ADR-050: liturgies.replacesDay and settings/features.heroSeasonTint', () => {
  test('a liturgy may carry replacesDay as a bool only', async () => {
    const ed = db(EDITOR);
    const base = { type: 'mass', nameAr: 'قداس العيد', date: Timestamp.fromDate(new Date('2027-08-22T00:00:00Z')),
      start: '10:00', end: '12:30', seasonKey: 'marian' };
    await assertSucceeds(setDoc(doc(ed, 'liturgies', 'feast'), { ...base, replacesDay: true }));
    await assertSucceeds(setDoc(doc(ed, 'liturgies', 'feast2'), base)); // absent = false
    await assertSucceeds(updateDoc(doc(ed, 'liturgies', 'feast'), { replacesDay: false }));
    for (const v of ['yes', 1, null, { on: true }]) {
      await assertFails(setDoc(doc(ed, 'liturgies', 'feast3'), { ...base, replacesDay: v }), JSON.stringify(v));
    }
    await assertFails(setDoc(doc(db(null), 'liturgies', 'feast4'), { ...base, replacesDay: true }));
  });

  test('heroSeasonTint is a bool; visitors cannot change it', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { theme: 'marian', heroSeasonTint: false }));
    await assertSucceeds(setDoc(ref, { theme: 'marian', heroSeasonTint: true }));
    for (const v of ['off', 0, null, { on: true }]) {
      await assertFails(setDoc(ref, { heroSeasonTint: v }), JSON.stringify(v));
    }
    await assertFails(setDoc(doc(db(null), 'settings', 'features'), { heroSeasonTint: false }));
  });
});

describe('Hero address ribbon switch (settings/features.heroShowAddress)', () => {
  test('admins switch the address ribbon on and off; only a bool is accepted', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', heroShowAddress: true }));
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', heroShowAddress: false }));
    for (const v of ['on', 1, null, { on: true }]) {
      await assertFails(setDoc(ref, { heroShowAddress: v }), JSON.stringify(v));
    }
  });

  test('visitors cannot change it', async () => {
    await assertFails(setDoc(doc(db(null), 'settings', 'features'), { heroShowAddress: true }));
  });
});

describe('ADR-052: milestones on the About page (settings/features.aboutMilestones)', () => {
  test('admins switch it off and on; only a bool is accepted', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', aboutMilestones: false }));
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', aboutMilestones: true }));
    for (const v of ['off', 0, null, { on: false }]) {
      await assertFails(setDoc(ref, { aboutMilestones: v }), JSON.stringify(v));
    }
  });

  test('an untouched stored value does not block other edits', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', aboutMilestones: false }));
    await assertSucceeds(setDoc(ref, { theme: 'goldenHour', aboutMilestones: false }));
  });

  test('visitors cannot change it', async () => {
    await assertFails(setDoc(doc(db(null), 'settings', 'features'), { aboutMilestones: false }));
  });
});

describe('ADR-034: error reporting switch (settings/features.errorReporting)', () => {
  test('owners switch error reports on and off; only a bool is accepted; editors are denied', async () => {
    const ref = doc(db(OWNER), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', errorReporting: false }));
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', errorReporting: true }));
    await assertSucceeds(updateDoc(ref, { errorReporting: false }));
    for (const v of ['off', 0, null, { on: true }, [true]]) {
      await assertFails(setDoc(ref, { errorReporting: v }), JSON.stringify(v));
    }
    await assertFails(setDoc(doc(db(EDITOR), 'settings', 'features'), { errorReporting: true }));
    await assertFails(updateDoc(doc(db(EDITOR), 'settings', 'features'), { errorReporting: true }));
  });

  test('visitors cannot change it', async () => {
    await assertFails(setDoc(doc(db(null), 'settings', 'features'), { errorReporting: false }));
    await assertFails(updateDoc(doc(db(null), 'settings', 'features'), { errorReporting: false }));
  });
});

describe('Verse of the day (settings/features.dailyVerse + sections.dailyVerse)', () => {
  test('admins switch it via its section, pick daily / fixed, and enter a fixed verse', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', sections: { dailyVerse: false }, dailyVerse: { mode: 'daily', textAr: '', refAr: '' } }));
    await assertSucceeds(setDoc(ref, { dailyVerse: { mode: 'fixed', textAr: 'ع'.repeat(500), refAr: 'ي'.repeat(60) } }));
    await assertSucceeds(setDoc(ref, { dailyVerse: {} }), 'missing keys = defaults');
    await assertSucceeds(setDoc(ref, { theme: 'navy' }), 'doc without dailyVerse still saves');
  });

  test('rejects bad shapes, modes, types and lengths', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    const ok = { mode: 'daily', textAr: '', refAr: '' };
    for (const v of [
      'daily', null, { ...ok, mode: 'weekly' }, { ...ok, enabled: true }, { ...ok, textAr: 5 }, { ...ok, refAr: null },
      { ...ok, textAr: 'x'.repeat(501) }, { ...ok, refAr: 'x'.repeat(61) }, { ...ok, textFr: 'hi' },
      { ...ok, textAr: 'a\u001fb' },
    ]) {
      await assertFails(setDoc(ref, { dailyVerse: v }), JSON.stringify(v).slice(0, 80));
    }
    await assertFails(setDoc(ref, { sections: { dailyVerse: 'on' } }));
  });

  test('visitors cannot change it', async () => {
    await assertFails(setDoc(doc(db(null), 'settings', 'features'), { dailyVerse: { mode: 'fixed' } }));
  });
});

describe('ADR-025: occasion themes (settings/features.theme + occasions)', () => {
  const ref = () => doc(db(EDITOR), 'settings', 'features');
  // primary|onPrimary|onPrimaryAccent|background|surface|surfaceAlt|ink|muted|goldText|script
  const fullCustom = '#C9C1B6|#15110F|#6E1C1C|#0D0B0A|#1B1816|#27221F|#EEE7DD|#BDB2A5|#D6B98C|#E88B7E';

  test('every preset is accepted; legacy burgundy still saves; unknown keys are not', async () => {
    for (const t of ['goldenHour', 'holyWeek', 'resurrection', 'nativity', 'epiphany', 'fasting', 'marian', 'navy',
      'green', 'brown', 'purple', 'burgundy']) {
      await assertSucceeds(setDoc(ref(), { theme: t }), t);
    }
    for (const t of ['neon', '', 5, null]) await assertFails(setDoc(ref(), { theme: t }), String(t));
  });

  test('automatic switching, Easter, schedule slots and colour edits', async () => {
    await assertSucceeds(setDoc(ref(), {
      theme: 'goldenHour',
      occasions: {
        auto: true, easter: true, resurrectionDays: 50,
        schedule: Object.fromEntries(Array.from({ length: 12 }, (_, i) =>
          [`r${i + 1}`, 'nativity|2026-12-25|2027-01-08'])),
      },
    }));
    await assertSucceeds(setDoc(ref(), {
      themeColors: Object.fromEntries(['goldenHour', 'holyWeek', 'resurrection', 'nativity', 'epiphany', 'fasting',
        'marian', 'navy', 'green', 'brown', 'purple'].map((k) => [k, fullCustom])),
    }), 'every preset edited in one write');
    await assertSucceeds(setDoc(ref(), { themeColors: { goldenHour: '#123456|||||||||', marian: '|||||||||' } }));
    await assertSucceeds(setDoc(ref(), { occasions: {} }), 'missing keys = defaults');
    await assertSucceeds(setDoc(ref(), { occasions: { auto: false, schedule: { r1: 'holyWeek|2027-04-25|2027-04-25' } } }));
    await assertSucceeds(setDoc(ref(), { theme: 'navy' }), 'doc without occasions still saves');
  });

  test('rejects bad switches, ranges, slots, presets and colours', async () => {
    const range = 'holyWeek|2027-04-25|2027-05-01';
    for (const o of [
      'auto', { auto: 'yes' }, { easter: 1 }, { resurrectionDays: 0 }, { resurrectionDays: 51 }, { resurrectionDays: 7.5 },
      { extra: true }, { schedule: [] }, { schedule: { r13: range } }, { schedule: { r1: 'neon|2027-04-25|2027-05-01' } },
      { schedule: { r1: 'holyWeek|2027-5-1|2027-05-01' } }, { schedule: { r1: 'holyWeek|2027-04-25|2027-04-24' } },
      { schedule: { r1: `${range}|x` } }, { schedule: { r1: 'holyWeek|2027-04-25' } },
      { schedule: { r1: 'holyWeek|2027-13-01|2027-05-01' } },
      { schedule: { r1: { theme: 'holyWeek', start: '2027-04-25', end: '2027-05-01' } } },
      { schedule: { r1: 20270501 } }, { custom: {} },
    ]) {
      await assertFails(setDoc(ref(), { occasions: o }), JSON.stringify(o).slice(0, 90));
    }
    for (const c of [
      [], { neon: '|||||||||' }, { holyWeek: 'red|||||||||' }, { holyWeek: '#12345|||||||||' },
      { holyWeek: '#1234567|||||||||' }, { holyWeek: '#123456||||||||' }, { holyWeek: '#123456||||||||||' },
      { holyWeek: { primary: '#123456' } }, { holyWeek: 5 },
    ]) {
      await assertFails(setDoc(ref(), { themeColors: c }), JSON.stringify(c).slice(0, 90));
    }
  });

  test('visitors cannot change it', async () => {
    await assertFails(setDoc(doc(db(null), 'settings', 'features'), { occasions: { auto: true } }));
    await assertFails(setDoc(doc(db(null), 'settings', 'features'), { themeColors: {} }));
  });
});

describe('ADR-026: hero video library (settings/features.heroVideos)', () => {
  const ref = () => doc(db(EDITOR), 'settings', 'features');
  const item = (id) => ({ name: 'غيوم', url: `https://www.youtube.com/watch?v=${id}` });

  test('admins add links, pick the active one, attach one per theme; nothing else is required', async () => {
    await assertSucceeds(setDoc(ref(), {
      heroVideos: {
        items: Object.fromEntries(Array.from({ length: 12 }, (_, i) => [`v${i + 1}`, item(`abcdefghij${String.fromCharCode(65 + i)}`)])),
        active: 'v2',
        byTheme: { holyWeek: 'v3', resurrection: 'v1' },
      },
    }));
    await assertSucceeds(setDoc(ref(), { heroVideos: { items: { v1: { name: 'x', url: 'https://youtu.be/dQw4w9WgXcQ' } }, active: '' } }));
    await assertSucceeds(setDoc(ref(), { heroVideos: { items: { v1: { name: 'ن'.repeat(80), url: 'https://youtu.be/a_b-c_d-e_f' } } } }));
    await assertSucceeds(setDoc(ref(), { heroVideos: {} }));
    await assertSucceeds(setDoc(ref(), { theme: 'navy' }), 'doc without heroVideos still saves');
  });

  test('only youtube.com / youtu.be video ids; known slots, themes and shapes', async () => {
    for (const v of [
      [], { items: [] }, { items: { v13: item('dQw4w9WgXcQ') } }, { items: { v1: { ...item('dQw4w9WgXcQ'), extra: 1 } } },
      { items: { v1: { name: '', url: 'https://youtu.be/dQw4w9WgXcQ' } } },
      { items: { v1: { name: 'x'.repeat(81), url: 'https://youtu.be/dQw4w9WgXcQ' } } },
      { items: { v1: { name: 'x', url: 'https://vimeo.com/123456789' } } },
      { items: { v1: { name: 'x', url: 'http://youtu.be/dQw4w9WgXcQ' } } },
      { items: { v1: { name: 'x', url: 'https://youtu.be/dQw4w9WgXc' } } },
      { items: { v1: { name: 'x', url: 'https://youtu.be/dQw4w9WgXcQ?t=5' } } },
      { items: { v1: { name: 'x', url: 'https://www.youtube.com.evil.com/watch?v=dQw4w9WgXcQ' } } },
      { items: { v1: { name: 'x', url: 'https://evil.com/?u=https://youtu.be/dQw4w9WgXcQ' } } },
      { items: { v1: { name: 'x', url: 'javascript:alert(1)' } } },
      { items: { v1: { name: 'a\u001fb', url: 'https://youtu.be/dQw4w9WgXcQ' } } },
      { items: { v1: { name: 'x', url: 5 } } },
      { active: 'v13' }, { active: 1 }, { byTheme: { neon: 'v1' } }, { byTheme: { holyWeek: 'v99' } }, { other: 1 },
    ]) {
      await assertFails(setDoc(ref(), { heroVideos: v }), JSON.stringify(v).slice(0, 90));
    }
  });

  test('visitors cannot change it', async () => {
    await assertFails(setDoc(doc(db(null), 'settings', 'features'), { heroVideos: { active: '' } }));
  });
});

describe('ADR-023: image display style (imageStyle / settings/features.imageStyles)', () => {
  const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` });
  const priest = { name: 'أبونا', status: 'serving', visible: true, order: 10 };

  test('items accept avatar / card / banner, or no style (section default)', async () => {
    const ed = db(EDITOR);
    for (const v of ['avatar', 'card', 'banner']) {
      await assertSucceeds(setDoc(doc(ed, 'priests', `s-${v}`), { ...priest, imageStyle: v }));
    }
    await assertSucceeds(updateDoc(doc(ed, 'priests', 's-card'), { imageStyle: 'avatar', ...stamp() }));
    await assertSucceeds(updateDoc(doc(ed, 'priests', 's-card'), { imageStyle: null, ...stamp() })); // back to default
    await assertSucceeds(setDoc(doc(ed, 'saints', 'st'), { nameAr: 'x', imageStyle: 'card' }));
    await assertSucceeds(setDoc(doc(ed, 'milestones', 'ms'), { titleAr: 'x', imageStyle: 'banner' }));
    await assertSucceeds(setDoc(doc(ed, 'activities', 'ac'), { titleAr: 'x', imageStyle: 'card' }));
    await assertSucceeds(setDoc(doc(ed, 'alerts', 'al'), { titleAr: 'x', imageStyle: 'banner' }));
    await assertSucceeds(setDoc(doc(ed, 'seasons', 'se'), { key: 'pascha', nameAr: 'القيامة', imageStyle: 'card' }));
  });

  test('rejects unknown styles, non-strings and the field on collections without images', async () => {
    const ed = db(EDITOR);
    for (const v of ['circle', 'AVATAR', '', 1, true, { s: 'card' }]) {
      await assertFails(setDoc(doc(ed, 'priests', 'bad'), { ...priest, imageStyle: v }), JSON.stringify(v));
    }
    await assertFails(setDoc(doc(ed, 'liturgies', 'l1'),
      { type: 'liturgy', nameAr: 'قداس', weekday: 7, start: '07:00', end: '09:00', imageStyle: 'card' }));
  });

  test('admins set per-section defaults; only known sections and styles', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', imageStyles: { priests: 'avatar', saints: 'card', activities: 'banner' } }));
    await assertSucceeds(setDoc(ref, { imageStyles: {}, ...stamp() }, { merge: true }));
    for (const v of [{ priests: 'round' }, { liturgies: 'card' }, { priests: 1 }, 'card', ['card']]) {
      await assertFails(setDoc(ref, { imageStyles: v }, { merge: true }), JSON.stringify(v));
    }
  });

  test('visitors cannot change them', async () => {
    await assertFails(setDoc(doc(db(null), 'settings', 'features'), { imageStyles: { priests: 'card' } }));
    await assertFails(updateDoc(doc(db(null), 'priests', 'x'), { imageStyle: 'card' }));
  });
});

describe('ADR-027: custom categories, their items and custom pages', () => {
  const cat = (extra = {}) => ({
    slug: 'youth-trips', nameAr: 'رحلات الشباب', nameEn: 'Youth trips', introAr: 'مقدمة', introEn: '', icon: 'people',
    showInNav: true, visible: true, order: 10, ...extra,
  });
  const entry = (extra = {}) => ({
    categoryId: 'k1', titleAr: 'رحلة الإسكندرية', titleEn: '', descAr: 'وصف', descEn: '', contactPhone: '01012345678',
    externalUrl: '/page/donate', externalLabelAr: 'سجّل', externalLabelEn: '', visible: true, order: 10, sample: false, ...extra,
  });
  // A block is one string: the 7 fields joined by U+001F (PageBlock.encode).
  const block = (extra = {}) => {
    const b = { type: 'paragraph', textAr: 'نص', textEn: '', url: '', account: '', instapay: '', wallet: '', ...extra };
    return [b.type, b.textAr, b.textEn, b.url, b.account, b.instapay, b.wallet].join('\u001f');
  };
  const page = (extra = {}) => ({
    slug: 'new-building-donations', titleAr: 'التبرع لمبنى الخدمات', titleEn: 'Donations', subtitleAr: '', subtitleEn: '',
    showInNav: false, visible: true, order: 10, ...extra,
  });

  test('everyone reads; admins create, edit, hide and delete', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'categories', 'k1'), cat({ deletedAt: null })));
    await assertSucceeds(setDoc(doc(ed, 'entries', 'e1'), entry({
      deletedAt: null, image: { source: 'url', url: 'https://example.org/a.jpg', alt: '' },
    })));
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p1'), page({
      deletedAt: null, image: { source: 'url', url: 'https://example.org/hero.jpg' },
    })));
    const pub = db(null);
    await assertSucceeds(getDocs(query(collection(pub, 'categories'), where('visible', '==', true), where('deletedAt', '==', null))));
    await assertSucceeds(getDocs(query(collection(pub, 'entries'), where('visible', '==', true), where('deletedAt', '==', null))));
    await assertSucceeds(getDocs(query(collection(pub, 'pages'), where('visible', '==', true), where('deletedAt', '==', null))));

    await assertSucceeds(updateDoc(doc(ed, 'categories', 'k1'), { nameAr: 'رحلات', visible: false, imageStyle: 'banner' }));
    await assertSucceeds(updateDoc(doc(ed, 'entries', 'e1'), { visible: false }));
    await assertSucceeds(updateDoc(doc(ed, 'entries', 'e1'), { categoryId: 'other-cat' }));
    await assertFails(getDoc(doc(pub, 'categories', 'k1')));
    await assertFails(getDoc(doc(pub, 'entries', 'e1')));
    await assertSucceeds(getDocs(collection(ed, 'categories')));
    await assertSucceeds(getDocs(collection(ed, 'entries')));

    await assertFails(setDoc(doc(pub, 'categories', 'k2'), cat()));
    await assertFails(setDoc(doc(db(STRANGER), 'pages', 'p2'), page()));
    await assertFails(deleteDoc(doc(pub, 'entries', 'e1')));
    await assertSucceeds(deleteDoc(doc(ed, 'categories', 'k1')));
    await assertSucceeds(deleteDoc(doc(ed, 'pages', 'p1')));
  });

  test('#143: new docs carry explicit visible + deletedAt: null, and the public filtered query lists them', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'categories', 'k1'), cat({ deletedAt: null })));
    await assertSucceeds(setDoc(doc(ed, 'entries', 'e1'), entry({ deletedAt: null })));
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p1'), page({ deletedAt: null })));
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p2'), page({ slug: 'hidden-one', visible: false, deletedAt: null })));
    const pub = db(null);
    for (const col of ['categories', 'entries', 'pages']) {
      const snap = await assertSucceeds(getDocs(query(collection(pub, col),
        where('visible', '==', true), where('deletedAt', '==', null))));
      assert.equal(snap.size, 1, `${col}: one visible, non-deleted doc`);
    }
  });

  test('categories: slug, name, icon and sizes are validated', async () => {
    const ed = db(EDITOR);
    for (const bad of [
      { slug: 'Youth' }, { slug: 'a b' }, { slug: '-x' }, { slug: 'x--y' }, { slug: 'a'.repeat(61) }, { slug: 5 },
      { nameAr: '' }, { nameAr: '   ' }, { nameAr: 'x'.repeat(121) }, { introAr: 'x'.repeat(1501) }, { icon: 'rocket' },
      { showInNav: 'yes' }, { imageStyle: 'huge' }, { extra: 1 }, { nameEn: null },
    ]) {
      await assertFails(setDoc(doc(ed, 'categories', 'kx'), cat(bad)), JSON.stringify(bad).slice(0, 60));
    }
    const noSlug = cat();
    delete noSlug.slug;
    await assertFails(setDoc(doc(ed, 'categories', 'kx'), noSlug));
  });

  test('categories: DocEditor + AdminRepository exact create payload, variants, admin roles, edit and soft-delete', async () => {
    const editorCreatePayload = (uid, overrides = {}) => ({
      nameAr: 'رحلات الشباب',
      introAr: '',
      icon: 'star',
      showInNav: true,
      visible: true,
      slug: 'rhlat-alshbab',
      nameEn: '',
      introEn: '',
      order: null,
      updatedAt: serverTimestamp(),
      updatedBy: `${uid}@x.test`,
      ...overrides,
    });

    // 1. Exact new-category create payload from DocEditor.save() + AdminRepository.save()
    //    (auto-generated doc id, imageStyle stripped on !_persisted, order: null).
    const ed = db(EDITOR);
    const createdRef = doc(collection(ed, 'categories'));
    await assertSucceeds(setDoc(createdRef, editorCreatePayload(EDITOR)));

    // 2. Variants: englishEnabled: false (empty '' or omitted optional keys), imageStyle: null / valid values,
    //    integer order (including bounds), multiline intros (up to 1500 chars), showInNav/visible: false.
    await assertSucceeds(setDoc(doc(collection(ed, 'categories')), editorCreatePayload(EDITOR, {
      slug: 'cat-img-null', imageStyle: null, order: 10, showInNav: false, visible: false,
    })));
    await assertSucceeds(setDoc(doc(collection(ed, 'categories')), editorCreatePayload(EDITOR, {
      slug: 'cat-multiline',
      introAr: 'السطر الأول\nالسطر الثاني\n' + 'أ'.repeat(1470),
      introEn: 'Line 1\nLine 2\n' + 'e'.repeat(1480),
      nameAr: 'أ'.repeat(120),
      nameEn: 'e'.repeat(120),
      imageStyle: 'card',
      order: -100000,
    })));
    await assertSucceeds(setDoc(doc(collection(ed, 'categories')), {
      nameAr: 'قسم مختصر',
      slug: 's'.repeat(60),
      visible: true,
      order: 100000,
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }));

    // All 12 CategoryIcons are accepted.
    for (const icon of ['star', 'church', 'people', 'heart', 'book', 'music', 'medical', 'school', 'event', 'volunteer', 'donate', 'info']) {
      await assertSucceeds(setDoc(doc(ed, 'categories', `icon-${icon}`), editorCreatePayload(EDITOR, {
        slug: `cat-${icon}`, icon,
      })), icon);
    }

    // Invalid order bounds/types and mismatched updatedBy fail.
    await assertFails(setDoc(doc(ed, 'categories', 'bad-order-hi'), editorCreatePayload(EDITOR, { order: 100001 })));
    await assertFails(setDoc(doc(ed, 'categories', 'bad-order-str'), editorCreatePayload(EDITOR, { order: '10' })));
    await assertFails(setDoc(doc(ed, 'categories', 'bad-stamp'), editorCreatePayload(EDITOR, { updatedBy: 'wrong@x.test' })));

    // 3. Editor vs Owner with explicit active: true / missing active, and token without email (uid fallback).
    const own = db(OWNER);
    await assertSucceeds(setDoc(doc(collection(own, 'categories')), editorCreatePayload(OWNER, { slug: 'owner-missing-active' })));

    await env.withSecurityRulesDisabled(async (ctx) => {
      const f = ctx.firestore();
      await setDoc(doc(f, 'admins', EDITOR), { email: 'editor@x.test', role: 'editor', active: true, expiresAt: null });
      await setDoc(doc(f, 'admins', OWNER), { email: 'owner@x.test', role: 'owner', active: true });
      await setDoc(doc(f, 'admins', 'uid-only-admin'), { email: 'uid-only@x.test', role: 'editor', active: true });
    });
    await assertSucceeds(setDoc(doc(collection(ed, 'categories')), editorCreatePayload(EDITOR, { slug: 'editor-active-true' })));
    await assertSucceeds(setDoc(doc(collection(own, 'categories')), editorCreatePayload(OWNER, { slug: 'owner-active-true' })));

    const noEmailDb = env.authenticatedContext('uid-only-admin', { auth_time: nowAuthTime() }).firestore();
    await assertSucceeds(setDoc(doc(collection(noEmailDb, 'categories')), {
      ...editorCreatePayload('uid-only-admin'),
      slug: 'uid-only-cat',
      updatedBy: 'uid-only-admin',
    }));

    // 4. Edit follow-up via mergeFields (as AdminRepository._merge sends), soft-delete, restore, and hard delete.
    await assertSucceeds(setDoc(createdRef, {
      introAr: 'سطر 1\nسطر 2',
      imageStyle: 'banner',
      order: 20,
      showInNav: false,
      visible: false,
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }, { mergeFields: ['introAr', 'imageStyle', 'order', 'showInNav', 'visible', 'updatedAt', 'updatedBy'] }));
    await assertSucceeds(setDoc(createdRef, {
      deletedAt: serverTimestamp(),
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }, { mergeFields: ['deletedAt', 'updatedAt', 'updatedBy'] }));
    await assertSucceeds(setDoc(createdRef, {
      deletedAt: null,
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }, { mergeFields: ['deletedAt', 'updatedAt', 'updatedBy'] }));
    await assertSucceeds(deleteDoc(createdRef));
  });

  test('items: category id, title, phone, link and sizes are validated', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'entries', 'ok1'), entry({ externalUrl: 'https://example.org/x?y=1' })));
    await assertSucceeds(setDoc(doc(ed, 'entries', 'ok2'), entry({ externalUrl: '', contactPhone: '' })));
    for (const bad of [
      { categoryId: '' }, { categoryId: 'a/b' }, { categoryId: 3 }, { titleAr: '' }, { titleAr: 'x'.repeat(301) },
      { descAr: 'x'.repeat(2001) }, { contactPhone: 'call me' }, { externalUrl: 'javascript:alert(1)' },
      { externalUrl: '//evil.com' }, { externalUrl: 'https://' + 'a'.repeat(500) + '.com' }, { externalLabelAr: 'x'.repeat(81) },
      { stage: 'youth' },
    ]) {
      await assertFails(setDoc(doc(ed, 'entries', 'bad'), entry(bad)), JSON.stringify(bad).slice(0, 60));
    }
  });

  test('pages: 20 blocks of every type fit in one write; header and blocks are validated', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    const types = ['heading', 'paragraph', 'image', 'button', 'link'];
    const full = Array.from({ length: 20 }, (_, i) => block({
      type: types[i % 5],
      textAr: 'ن'.repeat(4000),
      textEn: 'e'.repeat(4000),
      url: types[i % 5] === 'image' ? 'https://example.org/' + 'p'.repeat(470) : (i % 2 ? '/page/x' : 'https://example.org/give'),
    }));
    // Header and blocks in one create (the admin saves blocks on their own write).
    await assertSucceeds(setDoc(doc(ed, 'pages', 'big'), page({ blocks: full })));
    await assertSucceeds(updateDoc(doc(ed, 'pages', 'big'), { blocks: [...full] }));
    await assertFails(updateDoc(doc(ed, 'pages', 'big'), { blocks: [block({ type: 'donation', account: 'CIB 100', instapay: 'church@instapay', wallet: '01012345678' })] }));
    await assertSucceeds(updateDoc(doc(own, 'pages', 'big'), { blocks: [block({ type: 'donation', account: 'CIB 100', instapay: 'church@instapay', wallet: '01012345678' })] }));
    await assertFails(setDoc(doc(ed, 'pages', 'donations-slug'), page({ slug: 'donations' })));
    await assertFails(updateDoc(doc(ed, 'pages', 'big'), { showInNav: true }));
    await assertSucceeds(updateDoc(doc(ed, 'pages', 'big'), { order: 10, updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` }));
    await assertSucceeds(updateDoc(doc(own, 'pages', 'big'), { showInNav: true }));
    await assertFails(updateDoc(doc(ed, 'pages', 'big'), { blocks: [] }));
    await assertSucceeds(updateDoc(doc(own, 'pages', 'big'), { blocks: [] }));
    for (const bad of [
      { slug: 'Bad Slug' }, { titleAr: '' }, { titleAr: 'x'.repeat(201) }, { subtitleAr: 'x'.repeat(301) }, { showInNav: 1 },
      { blocks: Array.from({ length: 21 }, () => block()) },
      { blocks: [block({ type: 'video' })] },
      { blocks: [{ type: 'paragraph', textAr: 'x' }] },
      { blocks: ['paragraph\u001fx'] },
      { blocks: [block() + '\u001fextra'] },
      { blocks: [block({ textAr: 'x'.repeat(4001) })] },
      { blocks: [block({ type: 'image', url: 'http://example.org/a.jpg' })] },
      { blocks: [block({ type: 'image', url: '/local.jpg' })] },
      { blocks: [block({ type: 'button', url: 'javascript:alert(1)' })] },
      { blocks: [block({ type: 'link', url: 'https://example.org/a b' })] },
      { blocks: [block({ type: 'donation', wallet: '0'.repeat(31) })] },
      { blocks: [5] },
      { other: 1 },
    ]) {
      await assertFails(setDoc(doc(ed, 'pages', 'bad'), page(bad)), JSON.stringify(bad).slice(0, 80));
    }
    await assertFails(updateDoc(doc(ed, 'pages', 'big'), { slug: 'UPPER' }));
    await assertFails(updateDoc(doc(ed, 'pages', 'big'), { blocks: [block({ type: 'nope' })] }));
  });

  test('P18-10: 20 worst-case U+001E-packed structured donation blocks stay under 1,000-expression budget (owner only)', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    const packedAccount = `${'A'.repeat(120)}\u001e${'B'.repeat(80)}\u001e${'I'.repeat(38)}`;
    const packedTextAr = `${'ن'.repeat(3499)}\u001e${'ت'.repeat(500)}`;
    const packedTextEn = `${'n'.repeat(3499)}\u001e${'w'.repeat(500)}`;
    const twentyDonations = Array.from({ length: 20 }, () => block({
      type: 'donation',
      textAr: packedTextAr,
      textEn: packedTextEn,
      account: packedAccount,
      instapay: 'p'.repeat(80),
      wallet: 'W'.repeat(30),
    }));
    assert.equal(packedAccount.length, 240);
    assert.equal(packedTextAr.length, 4000);
    assert.equal(twentyDonations.length, 20);
    await assertFails(setDoc(doc(ed, 'pages', 'p18-10-worst'), page({
      slug: 'p18-10-donations-worst',
      blocks: twentyDonations,
    })));
    await assertSucceeds(setDoc(doc(own, 'pages', 'p18-10-worst'), page({
      slug: 'p18-10-donations-worst',
      blocks: twentyDonations,
    })));
    await assertSucceeds(updateDoc(doc(own, 'pages', 'p18-10-worst'), {
      blocks: [block({
        type: 'donation',
        account: 'ACCOUNT-PLACEHOLDER\u001eSample Bank\u001eXX00-PLACEHOLDER',
        instapay: 'example@instapay.test',
        wallet: 'WALLET-PLACEHOLDER',
        textAr: 'ملاحظات\u001eتنبيه رسمي',
        textEn: 'Notes\u001eOfficial warning',
      })],
    }));
    await assertSucceeds(updateDoc(doc(own, 'pages', 'p18-10-worst'), {
      blocks: [block({
        type: 'donation',
        textAr: 'ن'.repeat(4000),
        textEn: 'n'.repeat(4000),
      })],
    }));
    for (const bad of [
      { blocks: [block({ type: 'donation', account: `${'A'.repeat(121)}\u001e${'B'.repeat(80)}\u001e${'I'.repeat(38)}` })] },
      { blocks: [block({ type: 'donation', instapay: 'p'.repeat(81) })] },
      { blocks: [block({ type: 'donation', wallet: 'W'.repeat(31) })] },
      { blocks: [block({ type: 'donation', textAr: `${'ن'.repeat(3500)}\u001e${'ت'.repeat(500)}` })] },
      { blocks: [block({ type: 'donation', textAr: `${'ن'.repeat(4000)}\u001eت` })] },
      { blocks: [block({ type: 'donation', textEn: `${'n'.repeat(4000)}\u001ew` })] },
    ]) {
      await assertFails(setDoc(doc(own, 'pages', 'p18-10-bad'), page(bad)));
    }
  });

  test('#164: entries and pages allow optional Timestamp startsAt/endsAt and stay under 1,000 expressions with 20 complex blocks', async () => {
    const ed = db(EDITOR);
    const start = Timestamp.fromDate(new Date('2026-12-01T08:00:00Z'));
    const end = Timestamp.fromDate(new Date('2026-12-10T20:00:00Z'));
    const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` });

    // Entries: valid timestamps + null + updates + invalid types rejected
    await assertSucceeds(setDoc(doc(ed, 'entries', 'e-sched'), entry({ startsAt: start, endsAt: end, ...stamp() })));
    await assertSucceeds(updateDoc(doc(ed, 'entries', 'e-sched'), { startsAt: null, endsAt: null, ...stamp() }));
    for (const bad of ['2026-12-01', 123, true, { a: 1 }]) {
      await assertFails(setDoc(doc(ed, 'entries', 'e-bad-start'), entry({ startsAt: bad })));
      await assertFails(updateDoc(doc(ed, 'entries', 'e-sched'), { endsAt: bad }));
    }

    // Pages: valid timestamps + null + worst-case 20 mixed legacy blocks with startsAt/endsAt in one write,
    // plus splitSavePayload 2-chunk create/update with 20 full AR+EN details blocks + startsAt/endsAt.
    const types = ['heading', 'paragraph', 'image', 'button', 'link'];
    const twentyLegacy = Array.from({ length: 20 }, (_, i) => block({
      type: types[i % 5],
      textAr: 'ن'.repeat(4000),
      textEn: 'e'.repeat(4000),
      url: types[i % 5] === 'image' ? 'https://example.org/' + 'p'.repeat(470) : (i % 2 ? '/page/x' : 'https://example.org/give'),
    }));
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-worst-legacy-sched'), page({
      slug: 'worst-legacy-sched',
      placement: 'section',
      categoryId: 'cat-1',
      featured: true,
      startsAt: start,
      endsAt: end,
      blocks: twentyLegacy,
      ...stamp(),
    })));

    const detailsBlock = ['details', `${'ع'.repeat(200)}\u001e${'ت'.repeat(3500)}`, `${'S'.repeat(200)}\u001e${'B'.repeat(3500)}`, '', '', '', ''].join('\u001f');
    const worstDetails = Array.from({ length: 20 }, () => detailsBlock);
    const detailsRef = doc(ed, 'pages', 'p-worst-details-sched');
    // DocEditor splitSavePayload: chunk 1 = base fields + startsAt/endsAt, chunk 2 = blocks
    await assertSucceeds(setDoc(detailsRef, page({
      slug: 'worst-details-sched',
      placement: 'section',
      categoryId: 'cat-1',
      featured: true,
      startsAt: start,
      endsAt: end,
      ...stamp(),
    })));
    await assertSucceeds(updateDoc(detailsRef, { blocks: worstDetails }));
    await assertSucceeds(updateDoc(detailsRef, {
      startsAt: Timestamp.fromDate(new Date('2026-12-02T08:00:00Z')),
      endsAt: null,
      ...stamp(),
    }));
    for (const bad of ['2026-12-01', 123, true, { a: 1 }]) {
      await assertFails(setDoc(doc(ed, 'pages', 'p-bad-start'), page({ startsAt: bad })));
      await assertFails(updateDoc(detailsRef, { endsAt: bad }));
    }
  });

  test('P1-18: pages placement, categoryId, featured validation and worst-case 20-blocks budget', async () => {
    const ed = db(EDITOR);
    const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` });

    // Valid placements and featured flags on create
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-link'), page({ placement: 'link', categoryId: '', featured: false })));
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-nav'), page({ slug: 'nav-page', placement: 'nav', showInNav: true, featured: true })));
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-sec'), page({
      slug: 'sec-page', placement: 'section', categoryId: 'youth_1-cat', featured: true,
    })));

    // Backward compatibility: legacy doc without placement/categoryId/featured, then partial updates
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-legacy'), page({ slug: 'legacy-page' })));
    await assertSucceeds(updateDoc(doc(ed, 'pages', 'p-legacy'), {
      placement: 'section', categoryId: 'k1', showInNav: false, featured: true, ...stamp(),
    }));
    await assertSucceeds(updateDoc(doc(ed, 'pages', 'p-legacy'), {
      placement: 'nav', categoryId: '', showInNav: true, featured: false, ...stamp(),
    }));
    await assertSucceeds(updateDoc(doc(ed, 'pages', 'p-legacy'), {
      blocks: [block({ textAr: 'تحديث' })], ...stamp(),
    }));

    // Worst-case 20-blocks create and update with placement, categoryId, featured, and stamps
    const types = ['heading', 'paragraph', 'image', 'button', 'link'];
    const full = Array.from({ length: 20 }, (_, i) => block({
      type: types[i % 5],
      textAr: 'ن'.repeat(4000),
      textEn: 'e'.repeat(4000),
      url: types[i % 5] === 'image' ? 'https://example.org/' + 'p'.repeat(470) : (i % 2 ? '/page/x' : 'https://example.org/give'),
    }));
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-big-sec'), page({
      slug: 'big-sec', placement: 'section', categoryId: 'cat-1', featured: true, blocks: full, ...stamp(),
    })));
    await assertSucceeds(updateDoc(doc(ed, 'pages', 'p-big-sec'), { blocks: full, ...stamp() }));

    // Reject invalid placement, categoryId, and featured on create
    for (const bad of [
      { placement: 'home' },
      { placement: '' },
      { placement: null },
      { placement: 1 },
      { placement: 'section' },
      { placement: 'section', categoryId: '' },
      { placement: 'section', categoryId: 'a/b' },
      { placement: 'section', categoryId: null },
      { placement: 'section', categoryId: 'a'.repeat(129) },
      { placement: 'link', categoryId: 'a/b' },
      { categoryId: 'a b' },
      { categoryId: 123 },
      { featured: 1 },
      { featured: 'true' },
      { featured: null },
    ]) {
      await assertFails(setDoc(doc(ed, 'pages', 'p-bad'), page(bad)), JSON.stringify(bad));
    }

    // Reject invalid updates against stored state
    await assertFails(updateDoc(doc(ed, 'pages', 'p-link'), { placement: 'section' })); // missing categoryId
    await assertFails(updateDoc(doc(ed, 'pages', 'p-sec'), { categoryId: '' })); // clearing categoryId while section
    await assertFails(updateDoc(doc(ed, 'pages', 'p-link'), { placement: 'home' }));
    await assertFails(updateDoc(doc(ed, 'pages', 'p-link'), { featured: 1 }));
  });

  test('owner creates blank and donation-template custom pages, including categoryId: null with placement: link', async () => {
    const own = db(OWNER);
    const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${OWNER}@x.test` });

    // 1. Blank custom page (placement: 'link', categoryId: '', featured: false)
    await assertSucceeds(setDoc(doc(own, 'pages', 'p-blank'), {
      slug: 'blank-guide',
      titleAr: 'دليل الزائر',
      titleEn: '',
      subtitleAr: '',
      subtitleEn: '',
      placement: 'link',
      categoryId: '',
      showInNav: false,
      featured: false,
      visible: true,
      deletedAt: null,
      order: 10,
      ...stamp(),
    }));

    // 2. categoryId: null (emitted by DocEditor nullableChoice) with placement: 'link' succeeds;
    //    categoryId: null with placement: 'section' remains rejected.
    await assertSucceeds(setDoc(doc(own, 'pages', 'p-null-cat'), {
      slug: 'null-cat-link',
      titleAr: 'صفحة عامة',
      titleEn: '',
      subtitleAr: '',
      subtitleEn: '',
      placement: 'link',
      categoryId: null,
      showInNav: false,
      featured: false,
      visible: true,
      order: 20,
      ...stamp(),
    }));
    await assertFails(updateDoc(doc(own, 'pages', 'p-null-cat'), { placement: 'section', ...stamp() }));

    // 3. Donation-template page: DocEditor splitSavePayload sends base write (with categoryId: null)
    //    followed by a separate blocks chunk write via mergeFields.
    const donationRef = doc(own, 'pages', 'p-donation');
    await assertSucceeds(setDoc(donationRef, {
      slug: 'new-building-donations',
      titleAr: 'التبرعات والمساهمات',
      titleEn: 'Donations & contributions',
      subtitleAr: '',
      subtitleEn: '',
      placement: 'link',
      categoryId: null,
      showInNav: false,
      featured: false,
      visible: true,
      order: 0,
      ...stamp(),
    }));
    await assertSucceeds(setDoc(donationRef, {
      blocks: [
        block({
          type: 'paragraph',
          textAr: 'بيانات المساهمة والتبرع (للعرض فقط — لا يتم أي دفع عبر الموقع).',
          textEn: 'Donation and contribution details (display only — no payment is processed on this site).',
        }),
        block({ type: 'donation' }),
      ],
      ...stamp(),
    }, { mergeFields: ['blocks', 'updatedAt', 'updatedBy'] }));

    // 4. Phase 4 PR2: linking custom pages to built-in sections (builtin_activities, builtin_meetings)
    //    succeeds on create/update and public read, while placement: 'section' with '' or null fails.
    await assertSucceeds(setDoc(doc(own, 'pages', 'p-builtin-act'), {
      slug: 'choir-details',
      titleAr: 'تفاصيل الكورال',
      titleEn: 'Choir details',
      subtitleAr: '',
      subtitleEn: '',
      placement: 'section',
      categoryId: 'builtin_activities',
      showInNav: false,
      featured: false,
      visible: true,
      deletedAt: null,
      order: 10,
      ...stamp(),
    }));
    await assertSucceeds(updateDoc(doc(own, 'pages', 'p-builtin-act'), {
      categoryId: 'builtin_meetings',
      ...stamp(),
    }));
    await assertSucceeds(getDoc(doc(db(null), 'pages', 'p-builtin-act')));
    await assertFails(updateDoc(doc(own, 'pages', 'p-builtin-act'), { categoryId: '', ...stamp() }));
    await assertFails(updateDoc(doc(own, 'pages', 'p-builtin-act'), { categoryId: null, ...stamp() }));
  });

  test('pages: list blocks allow valid bullet/numbered/bilingual/20x200x20 worst-case and reject malformed ones', async () => {
    const ed = db(EDITOR);
    const listBlock = (extra = {}) => block({
      type: 'list',
      textAr: 'تجربة ١',
      textEn: '',
      url: '',
      account: 'bullet',
      instapay: '',
      wallet: '',
      ...extra,
    });

    // Allow: single-item bullet list with empty textEn and account: '' or 'bullet'
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-list-min'), page({
      slug: 'list-min',
      blocks: [
        listBlock({ account: '' }),
        listBlock({ account: 'bullet' }),
      ],
    })));

    // Allow: numbered list with multiple bilingual items and partial English
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-list-num'), page({
      slug: 'list-num',
      blocks: [
        listBlock({
          account: 'numbered',
          textAr: 'تجربة ١\u001eتجربة ٢\u001eتجربة ٣',
          textEn: 'Item 1\u001e\u001eItem 3',
        }),
      ],
    })));

    // Allow: boundary single block (20 AR items x 200 'أ' + 20 EN items x 200 'e')
    const maxAr = Array.from({ length: 20 }, () => 'أ'.repeat(200)).join('\u001e');
    const maxEn = Array.from({ length: 20 }, () => 'e'.repeat(200)).join('\u001e');
    const fullListBlock = listBlock({ textAr: maxAr, textEn: maxEn, account: 'numbered' });
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-list-max-one'), page({
      slug: 'list-max-one',
      blocks: [fullListBlock],
    })));

    // Allow: worst-case 20-block budget test (20 full list blocks in one write)
    const twentyFullListBlocks = Array.from({ length: 20 }, () => fullListBlock);
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-list-max-20'), page({
      slug: 'list-max-20',
      blocks: twentyFullListBlocks,
    })));
    await assertSucceeds(updateDoc(doc(ed, 'pages', 'p-list-max-20'), {
      blocks: twentyFullListBlocks,
    }));

    // Deny cases
    const twentyOneAr = Array.from({ length: 21 }, (_, i) => `تجربة ${i + 1}`).join('\u001e');
    const twentyOneEn = Array.from({ length: 21 }, (_, i) => `Item ${i + 1}`).join('\u001e');
    for (const [label, badBlock] of [
      ['0 items', 'list\u001f\u001f\u001f\u001fbullet\u001f\u001f'],
      ['whitespace-only first item', 'list\u001f   \u001f\u001f\u001fbullet\u001f\u001f'],
      ['whitespace-only second item', listBlock({ textAr: 'أ\u001e   ' })],
      ['21 AR items', listBlock({ textAr: twentyOneAr })],
      ['21 EN items', listBlock({ textAr: 'تجربة', textEn: twentyOneEn })],
      ['AR item > 200 chars', listBlock({ textAr: 'أ'.repeat(201) })],
      ['EN item > 200 chars', listBlock({ textAr: 'تجربة', textEn: 'e'.repeat(201) })],
      ['invalid style in account', listBlock({ account: 'roman' })],
      ['non-empty url', listBlock({ url: 'https://example.org' })],
      ['non-empty instapay', listBlock({ instapay: 'church@instapay' })],
      ['non-empty wallet', listBlock({ wallet: '01012345678' })],
      ['6 slots (too few)', 'list\u001fتجربة\u001f\u001f\u001fbullet\u001f'],
      ['8 slots (too many)', `${listBlock()}\u001fextra`],
      ['unknown type callout', block({ type: 'callout', textAr: 'تجربة' })],
      ['unknown type video', block({ type: 'video', textAr: 'تجربة' })],
    ]) {
      await assertFails(
        setDoc(doc(ed, 'pages', 'p-list-bad'), page({ slug: 'list-bad', blocks: [badBlock] })),
        label,
      );
    }
  });

  test('pages: details blocks allow valid AR/bilingual/intermediate/20x(200+3500)x2 worst-case and reject malformed ones', async () => {
    const ed = db(EDITOR);
    const detailsBlock = ({
      summaryAr = 'تجربة عنوان',
      bodyAr = 'تجربة تفاصيل',
      textAr = `${summaryAr}\u001e${bodyAr}`,
      textEn = '',
      url = '',
      account = '',
      instapay = '',
      wallet = '',
    } = {}) => block({
      type: 'details',
      textAr,
      textEn,
      url,
      account,
      instapay,
      wallet,
    });

    // Allow: minimal AR-only (textEn: '') + multiline bodyAr (newlines) + partial EN variants
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-details-min'), page({
      slug: 'details-min',
      blocks: [
        detailsBlock({ textEn: '' }),
        detailsBlock({ summaryAr: 'تفاصيل متعددة السطور', bodyAr: 'السطر الأول\nالسطر الثاني\nالسطر الثالث' }),
        detailsBlock({ textEn: 'Summary only\u001e' }),
        detailsBlock({ textEn: '\u001eBody only' }),
      ],
    })));

    // Allow: intermediate lengths (600, 1250, 2500 chars) proving zero RE2 500-char chunking gaps
    for (const len of [600, 1250, 2500]) {
      await assertSucceeds(setDoc(doc(ed, 'pages', `p-details-len-${len}`), page({
        slug: `details-len-${len}`,
        blocks: [
          detailsBlock({
            summaryAr: 'س'.repeat(100),
            bodyAr: 'ب'.repeat(len),
            textEn: `${'S'.repeat(100)}\u001e${'B'.repeat(len)}`,
          }),
        ],
      })));
    }

    // Allow: exact boundary single block (200 AR summary + 3500 AR body + 200 EN summary + 3500 EN body)
    const fullDetailsBlock = detailsBlock({
      summaryAr: 'أ'.repeat(200),
      bodyAr: 'ب'.repeat(3500),
      textEn: `${'S'.repeat(200)}\u001e${'E'.repeat(3500)}`,
    });
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-details-max-one'), page({
      slug: 'details-max-one',
      blocks: [fullDetailsBlock],
    })));

    // Allow: worst-case 20-block budget test (20 full AR+EN details blocks in one setDoc AND updateDoc)
    const twentyFullDetailsBlocks = Array.from({ length: 20 }, () => fullDetailsBlock);
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-details-max-20'), page({
      slug: 'details-max-20',
      blocks: twentyFullDetailsBlocks,
    })));
    await assertSucceeds(updateDoc(doc(ed, 'pages', 'p-details-max-20'), {
      blocks: twentyFullDetailsBlocks,
    }));

    // Verify 20 legacy blocks still pass under the 1,000-expression budget with the extra details branch
    const legacyTypes = ['heading', 'paragraph', 'image', 'button', 'link'];
    const twentyLegacyBlocks = Array.from({ length: 20 }, (_, i) => block({
      type: legacyTypes[i % 5],
      textAr: 'ن'.repeat(4000),
      textEn: 'e'.repeat(4000),
      url: legacyTypes[i % 5] === 'image' ? 'https://example.org/' + 'p'.repeat(470) : 'https://example.org/give',
    }));
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-legacy-after-details'), page({
      slug: 'legacy-after-details',
      blocks: twentyLegacyBlocks,
    })));

    // Deny cases
    for (const [label, badBlock] of [
      ['empty summaryAr', detailsBlock({ textAr: '\u001eتفاصيل' })],
      ['whitespace-only summaryAr', detailsBlock({ textAr: '   \u001eتفاصيل' })],
      ['empty bodyAr', detailsBlock({ textAr: 'عنوان\u001e' })],
      ['whitespace-only bodyAr', detailsBlock({ textAr: 'عنوان\u001e   ' })],
      ['missing \\u001e in textAr', detailsBlock({ textAr: 'عنوان بدون فاصل' })],
      ['extra \\u001e in textAr', detailsBlock({ textAr: 'عنوان\u001eجزء ١\u001eجزء ٢' })],
      ['extra \\u001e in textEn', detailsBlock({ textEn: 'Summary\u001ePart 1\u001ePart 2' })],
      ['non-empty textEn missing \\u001e', detailsBlock({ textEn: 'SummaryOnlyEn' })],
      ['summaryAr > 200 chars', detailsBlock({ summaryAr: 'أ'.repeat(201) })],
      ['summaryEn > 200 chars', detailsBlock({ textEn: `${'S'.repeat(201)}\u001eBody` })],
      ['bodyAr > 3500 chars', detailsBlock({ bodyAr: 'ب'.repeat(3501) })],
      ['bodyEn > 3500 chars', detailsBlock({ textEn: `Summary\u001e${'E'.repeat(3501)}` })],
      ['non-empty url', detailsBlock({ url: 'https://example.org' })],
      ['non-empty account', detailsBlock({ account: 'bullet' })],
      ['non-empty instapay', detailsBlock({ instapay: 'church@instapay' })],
      ['non-empty wallet', detailsBlock({ wallet: '01012345678' })],
      ['6 slots (too few)', 'details\u001fعنوان\u001eتفاصيل\u001f\u001f\u001f\u001f'],
      ['8 slots (too many)', `${detailsBlock()}\u001fextra`],
    ]) {
      await assertFails(
        setDoc(doc(ed, 'pages', 'p-details-bad'), page({ slug: 'details-bad', blocks: [badBlock] })),
        label,
      );
    }
  });

  test('the two custom-content section switches are known keys', async () => {
    await assertSucceeds(setDoc(doc(db(EDITOR), 'settings', 'features'), { sections: { customSections: false, customPages: true } }));
  });

  test('alerts link to a custom page, a section, a route or an external URL', async () => {
    const ed = db(EDITOR);
    for (const link of ['/page/new-building-donations', '/section/youth-trips', '/mass-schedule', 'https://example.org/x', '']) {
      await assertSucceeds(setDoc(doc(ed, 'alerts', `a-${link.length}`), { titleAr: 'تنويه', link, active: true }), link);
    }
    await assertFails(setDoc(doc(ed, 'alerts', 'a-bad'), { titleAr: 'تنويه', link: 'javascript:alert(1)' }));
  });
});

describe('ADR-028: contact categories, bookings and anonymous messages', () => {
  const send = (fs, msg) => {
    const batch = writeBatch(fs);
    const ref = doc(collection(fs, 'contact_messages'));
    batch.set(ref, { lang: 'ar', status: 'new', createdAt: serverTimestamp(), ...msg });
    batch.set(doc(fs, 'meta', 'contact_rate'), { lastAt: serverTimestamp(), lastMsgId: ref.id });
    return batch.commit();
  };
  const general = { category: 'c1', kind: 'general', name: 'Mina', phone: '01012345678', email: '', message: 'Hello there' };
  const booking = {
    category: 'c2', kind: 'booking', name: 'Mina', phone: '01012345678', email: '', message: 'نريد حجز القاعة',
    bookingType: 'wedding', preferredDate: '2027-02-14',
  };
  const anon = { category: 'c3', kind: 'complaint', anonymous: true, message: 'شكوى بدون اسم' };
  const reset = () => env.withSecurityRulesDisabled(async (ctx) => deleteDoc(doc(ctx.firestore(), 'meta', 'contact_rate')));
  // One string per slot (ContactCategory.encode): kind␟on␟anon␟order␟labelAr␟labelEn␟subtypes(␞-joined).
  const enc = (c) => [c.kind, c.on ? '1' : '0', c.anon ? '1' : '0', String(c.order), c.labelAr, c.labelEn,
    c.subtypes.join('\u001e')].join('\u001f');
  const raw = {
    c1: { labelAr: 'استفسار', labelEn: 'Inquiry', kind: 'general', on: true, anon: false, order: 10, subtypes: [] },
    c2: { labelAr: 'حجز قاعة', labelEn: '', kind: 'booking', on: true, anon: false, order: 20, subtypes: ['wedding|فرح|Wedding', 'condolence|عزاء|'] },
    c3: { labelAr: 'شكوى', labelEn: '', kind: 'complaint', on: true, anon: true, order: 30, subtypes: [] },
    c4: { labelAr: 'اقتراح', labelEn: '', kind: 'suggestion', on: false, anon: true, order: 40, subtypes: [] },
  };
  const cats = Object.fromEntries(Object.entries(raw).map(([k, v]) => [k, enc(v)]));

  test('code defaults (no settings/contact): general, booking and anonymous complaint go through', async () => {
    const pub = db(null);
    await assertSucceeds(send(pub, general));
    await reset();
    await assertSucceeds(send(pub, booking));
    await reset();
    await assertSucceeds(send(pub, { ...booking, preferredDate: '2028-02-29' }), 'leap day');
    await reset();
    await assertSucceeds(send(pub, anon));
    await reset();
    await assertSucceeds(send(pub, { ...anon, category: 'c4', kind: 'suggestion' }));
    await reset();
    // The legacy shape (no category) still works.
    await assertSucceeds(send(pub, { name: 'Mina', phone: '01012345678', email: '', message: 'Hello there' }));
  });

  test('anonymous messages never carry identity fields and only for anonymous-capable categories', async () => {
    const pub = db(null);
    for (const bad of [
      { ...anon, name: 'Mina' }, { ...anon, phone: '01012345678' }, { ...anon, email: '' }, { ...anon, phone: '' },
      { ...anon, category: 'c1', kind: 'general' }, { ...anon, category: 'c2', kind: 'booking' },
      { ...anon, kind: 'suggestion' }, { ...anon, anonymous: 'yes' }, { ...anon, preferredDate: '2027-01-01' },
      { message: 'no category', anonymous: true },
    ]) {
      await assertFails(send(pub, bad), JSON.stringify(bad).slice(0, 80));
    }
  });

  test('category values, bookings and sizes are validated', async () => {
    const pub = db(null);
    for (const bad of [
      { ...general, category: 'c13' }, { ...general, category: 'c9' }, { ...general, kind: 'booking' },
      { ...general, category: 1 }, { ...general, kind: undefined }, { ...general, preferredDate: '2027-01-01' },
      { ...booking, phone: '' }, { ...booking, phone: undefined, email: 'a@b.co' }, { ...booking, preferredDate: '14/02/2027' },
      { ...booking, preferredDate: undefined }, { ...booking, bookingType: 'Wedding Party' },
      { ...booking, preferredDate: '2027-02-31' }, { ...booking, preferredDate: '2027-04-31' },
      { ...booking, preferredDate: '2027-02-29' }, { ...booking, preferredDate: '1999-12-01' },
      { ...general, message: 'x'.repeat(1001) }, { ...general, name: 'x' }, { ...general, extra: 1 },
      { kind: 'general', name: 'Mina', phone: '01012345678', message: 'Hello there' },
    ]) {
      const m = Object.fromEntries(Object.entries(bad).filter(([, v]) => v !== undefined));
      await assertFails(send(pub, m), JSON.stringify(m).slice(0, 80));
    }
  });

  test('stored categories replace the defaults: switched-off and missing slots are refused', async () => {
    await assertSucceeds(setDoc(doc(db(OWNER), 'settings', 'contact'), { categories: cats }));
    const pub = db(null);
    await assertSucceeds(send(pub, booking));
    await reset();
    await assertFails(send(pub, { ...anon, category: 'c4', kind: 'suggestion' }), 'c4 is switched off');
    await assertFails(send(pub, { ...general, category: 'c5' }), 'c5 does not exist');
    await assertSucceeds(send(pub, anon));
  });

  test('admins edit settings/contact; shapes are validated; 12 full categories fit in one write', async () => {
    const ref = doc(db(OWNER), 'settings', 'contact');
    const many = Object.fromEntries(Array.from({ length: 12 }, (_, i) => [`c${i + 1}`, enc({
      labelAr: 'ن'.repeat(80), labelEn: 'e'.repeat(80), kind: 'booking', on: true, anon: false, order: i,
      subtypes: Array.from({ length: 8 }, (_, j) => `type${j}|${'ع'.repeat(60)}|${'e'.repeat(60)}`),
    })]));
    await assertSucceeds(setDoc(ref, { categories: many }));
    await assertSucceeds(setDoc(ref, { categories: cats }));
    for (const bad of [
      {}, { 'Bad-Id': cats.c1 }, { c_1: cats.c1 }, { ['c' + 'x'.repeat(16)]: cats.c1 },
      Object.fromEntries(Array.from({ length: 13 }, (_, i) => [`c${i + 1}`, cats.c1])),
      { c1: enc({ ...raw.c1, kind: 'spam' }) }, { c1: enc({ ...raw.c1, anon: true }) },
      { c1: enc({ ...raw.c1, labelAr: '' }) }, { c1: enc({ ...raw.c1, labelAr: ' ' }) }, { c1: enc({ ...raw.c1, labelAr: 'x'.repeat(81) }) },
      { c1: raw.c1 }, { c1: cats.c1 + '\u001fextra' }, { c1: enc({ ...raw.c1, order: 'x' }) },
      { c2: enc({ ...raw.c2, subtypes: ['Wedding|فرح|Wedding'] }) }, { c2: enc({ ...raw.c2, subtypes: ['wedding||Wedding'] }) },
      { c2: enc({ ...raw.c2, subtypes: ['wedding| |Wedding'] }) },
      { c2: enc({ ...raw.c2, subtypes: ['wedding|' + 'x'.repeat(61) + '|'] }) },
      { c2: enc({ ...raw.c2, subtypes: Array.from({ length: 9 }, (_, j) => `t${j}|x|`) }) },
    ]) {
      await assertFails(setDoc(ref, { categories: bad }), JSON.stringify(bad).slice(0, 80));
    }
    await assertFails(setDoc(ref, { categories: cats, other: 1 }));
    await assertFails(setDoc(doc(db(null), 'settings', 'contact'), { categories: cats }));
    await assertSucceeds(getDoc(doc(db(null), 'settings', 'contact')));
  });

  test('admins set booking status and internal notes only', async () => {
    const ed = db(EDITOR);
    const stamp = { updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` };
    for (const status of ['contacted', 'confirmed', 'declined', 'handled', 'new']) {
      await assertSucceeds(updateDoc(doc(ed, 'contact_messages', 'm1'), { status, ...stamp }), status);
    }
    await assertSucceeds(updateDoc(doc(ed, 'contact_messages', 'm1'), { adminNotes: 'اتصلنا به', ...stamp }));
    await assertFails(updateDoc(doc(ed, 'contact_messages', 'm1'), { adminNotes: 'x'.repeat(2001) }));
    await assertFails(updateDoc(doc(ed, 'contact_messages', 'm1'), { adminNotes: 5 }));
    await assertFails(updateDoc(doc(ed, 'contact_messages', 'm1'), { status: 'archived' }));
    await assertFails(updateDoc(doc(ed, 'contact_messages', 'm1'), { category: 'c2' }));
    await assertFails(updateDoc(doc(db(STRANGER), 'contact_messages', 'm1'), { adminNotes: 'x' }));
  });

  test('admins soft-delete, restore (deletedAt: null), and hard-delete contact_messages; visitors denied', async () => {
    const ed = db(EDITOR);
    const pub = db(null);
    const stranger = db(STRANGER);
    const ref = doc(ed, 'contact_messages', 'm1');
    const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` });

    // Soft-delete with Timestamp and restore with null (10-second Undo)
    await assertSucceeds(updateDoc(ref, { deletedAt: Timestamp.now(), ...stamp() }));
    await assertSucceeds(updateDoc(ref, { deletedAt: null, ...stamp() }));

    // Bad deletedAt type or modifying immutable message fields fails
    await assertFails(updateDoc(ref, { deletedAt: '2026-11-15', ...stamp() }));
    await assertFails(updateDoc(ref, { deletedAt: Timestamp.now(), message: 'tampered', ...stamp() }));

    // Public visitors and non-admins cannot read, soft-delete, restore, or hard-delete
    await assertFails(getDoc(doc(pub, 'contact_messages', 'm1')));
    await assertFails(updateDoc(doc(pub, 'contact_messages', 'm1'), { deletedAt: Timestamp.now() }));
    await assertFails(deleteDoc(doc(pub, 'contact_messages', 'm1')));
    await assertFails(updateDoc(doc(stranger, 'contact_messages', 'm1'), { deletedAt: Timestamp.now() }));
    await assertFails(deleteDoc(doc(stranger, 'contact_messages', 'm1')));

    // Admin hard-delete succeeds
    await assertSucceeds(deleteDoc(ref));
  });

  test('ADR-177: bookings accept optional preferredTime (HH:MM) and condolence accepts optional deceasedName (2..80)', async () => {
    const pub = db(null);
    const condolence = { ...booking, bookingType: 'condolence' };
    const validCases = [
      { ...booking, preferredTime: '00:00' },
      { ...booking, preferredTime: '09:30' },
      { ...booking, preferredTime: '23:59' },
      { ...condolence, preferredTime: '18:00', deceasedName: 'أب' },
      { ...condolence, deceasedName: 'المرحوم فؤاد جرجس' },
      // Worst-case max-size condolence booking payload (verifies expression budget)
      {
        ...condolence, name: 'ن'.repeat(80), message: 'م'.repeat(1000),
        preferredTime: '23:59', deceasedName: 'ع'.repeat(80),
      },
      // Backwards compatibility (two-phase rollout before PR-13.4b): condolence without new fields
      condolence,
    ];
    for (const msg of validCases) {
      await assertSucceeds(send(pub, msg));
      await reset();
    }
    // Booking without bookingType still accepts preferredTime
    const untypedBooking = { ...booking, preferredTime: '14:00' };
    delete untypedBooking.bookingType;
    await assertSucceeds(send(pub, untypedBooking));
  });

  test('ADR-177: rejects malformed preferredTime/deceasedName and rejects deceasedName on non-condolence bookings', async () => {
    const pub = db(null);
    const condolence = { ...booking, bookingType: 'condolence' };
    const untypedBooking = { ...booking, deceasedName: 'المرحوم فؤاد جرجس' };
    delete untypedBooking.bookingType;
    const invalidCases = [
      { ...booking, preferredTime: '' },
      { ...booking, preferredTime: '9:30' },
      { ...booking, preferredTime: '24:00' },
      { ...booking, preferredTime: '12:60' },
      { ...booking, preferredTime: '14:00:00' },
      { ...booking, preferredTime: '2:00 PM' },
      { ...booking, preferredTime: 1400 },
      { ...booking, preferredTime: null },
      { ...condolence, deceasedName: '' },
      { ...condolence, deceasedName: 'أ' },
      { ...condolence, deceasedName: '   ' },
      { ...condolence, deceasedName: 'ن'.repeat(81) },
      { ...condolence, deceasedName: 123 },
      { ...condolence, deceasedName: null },
      { ...booking, deceasedName: 'المرحوم فؤاد جرجس' },
      untypedBooking,
    ];
    for (const bad of invalidCases) {
      await assertFails(send(pub, bad));
    }
  });

  test('ADR-177: rejects preferredTime and deceasedName on general, complaint, anonymous, and legacy messages', async () => {
    const pub = db(null);
    const complaint = { category: 'c3', kind: 'complaint', name: 'Mina', phone: '01012345678', email: '', message: 'شكوى مع اسم' };
    const legacy = { name: 'Mina', phone: '01012345678', email: '', message: 'Hello there' };
    const invalidCases = [
      { ...general, preferredTime: '14:00' },
      { ...general, deceasedName: 'المرحوم فؤاد جرجس' },
      { ...complaint, preferredTime: '14:00' },
      { ...complaint, deceasedName: 'المرحوم فؤاد جرجس' },
      { ...anon, preferredTime: '14:00' },
      { ...anon, deceasedName: 'المرحوم فؤاد جرجس' },
      { ...legacy, preferredTime: '14:00' },
      { ...legacy, deceasedName: 'المرحوم فؤاد جرجس' },
    ];
    for (const bad of invalidCases) {
      await assertFails(send(pub, bad));
    }
  });

  test('ADR-177: admins cannot modify preferredTime or deceasedName on update', async () => {
    const ed = db(EDITOR);
    const stamp = { updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` };
    await assertFails(updateDoc(doc(ed, 'contact_messages', 'm1'), { preferredTime: '15:00', ...stamp }));
    await assertFails(updateDoc(doc(ed, 'contact_messages', 'm1'), { deceasedName: 'تعديل الاسم', ...stamp }));
  });
});

describe('PR #19: stable contact category ids (never re-label old messages)', () => {
  const enc = (c) => [c.kind, c.on ? '1' : '0', c.anon ? '1' : '0', String(c.order), c.labelAr, c.labelEn,
    (c.subtypes || []).join('\u001e')].join('\u001f');
  const send = (fs, msg) => {
    const batch = writeBatch(fs);
    const ref = doc(collection(fs, 'contact_messages'));
    batch.set(ref, { lang: 'ar', status: 'new', createdAt: serverTimestamp(), ...msg });
    batch.set(doc(fs, 'meta', 'contact_rate'), { lastAt: serverTimestamp(), lastMsgId: ref.id });
    return batch.commit();
  };
  const reset = () => env.withSecurityRulesDisabled(async (ctx) => deleteDoc(doc(ctx.firestore(), 'meta', 'contact_rate')));
  const general = (category) => ({ category, kind: 'general', name: 'Mina', phone: '01012345678', email: '', message: 'Hello there' });
  const c1 = enc({ kind: 'general', on: true, anon: false, order: 10, labelAr: 'استفسار', labelEn: '' });
  const visit = enc({ kind: 'general', on: true, anon: false, order: 20, labelAr: 'زيارة منزلية', labelEn: 'Home visit' });
  const prayer = enc({ kind: 'general', on: true, anon: false, order: 30, labelAr: 'طلب صلاة', labelEn: 'Prayer request' });

  test('random ids save and receive messages; a deleted id is refused, its replacement has a new id', async () => {
    const ref = doc(db(OWNER), 'settings', 'contact');
    await assertSucceeds(setDoc(ref, { categories: { c1, ck3j9x2ab7q: visit } }));
    const pub = db(null);
    await assertSucceeds(send(pub, general('ck3j9x2ab7q')));
    await reset();
    // The admin deletes "Home visit" and adds "Prayer request": a fresh id.
    await assertSucceeds(setDoc(ref, { categories: { c1, cz81mq0w4re: prayer } }));
    await assertFails(send(pub, general('ck3j9x2ab7q')), 'the deleted category is gone');
    await assertSucceeds(send(pub, general('cz81mq0w4re')));
    await reset();
    await assertFails(send(pub, general('C1')), 'malformed id');
    await assertFails(send(pub, general('c' + 'a'.repeat(16))), 'too long');
  });

  test('12 full categories with random ids fit in one write; an edit validates only what changed', async () => {
    const ref = doc(db(OWNER), 'settings', 'contact');
    const full = (i) => enc({
      labelAr: 'ن'.repeat(80), labelEn: 'e'.repeat(80), kind: 'booking', on: true, anon: false, order: i,
      subtypes: Array.from({ length: 8 }, (_, j) => `type${j}|${'ع'.repeat(60)}|${'e'.repeat(60)}`),
    });
    const ids = Array.from({ length: 12 }, (_, i) => `c${(1e9 + i * 7919).toString(36)}x${i}`);
    const many = Object.fromEntries(ids.map((id, i) => [id, full(i)]));
    await assertSucceeds(setDoc(ref, { categories: many }));
    await assertSucceeds(setDoc(ref, { categories: { ...many, [ids[3]]: visit } }));
    await assertFails(setDoc(ref, { categories: { ...many, [ids[3]]: 'nonsense' } }));
    await assertFails(setDoc(ref, { categories: { ...many, cextra13: visit } }), '13 categories');
  });
});

describe('ADR-029: assistant settings (settings/assistant)', () => {
  const full = {
    model: 'gemini-3.1-flash-lite',
    instructions: 'i'.repeat(4000),
    topics: 't'.repeat(2000),
    refusalAr: 'ع'.repeat(500), refusalEn: 'r'.repeat(500),
    welcomeAr: 'أ'.repeat(500), welcomeEn: 'w'.repeat(500),
    suggestionsAr: 'س'.repeat(300), suggestionsEn: 's'.repeat(300),
    faithReplyAr: 'م'.repeat(300), faithReplyEn: 'm'.repeat(300), mentionUnconfirmed: true, showSuggestions: true,
    sourceDomains: 'st-takla.org, example.org', perDay: 100,
    maxChars: 1000, perMinute: 20, perSession: 200,
  };

  test('everyone reads; admins save every field at its maximum, blanks and nulls (= defaults)', async () => {
    const ref = doc(db(OWNER), 'settings', 'assistant');
    await assertSucceeds(setDoc(ref, full));
    await assertSucceeds(getDoc(doc(db(null), 'settings', 'assistant')));
    await assertSucceeds(setDoc(ref, { model: '', instructions: '', topics: '', maxChars: null, perMinute: null, perSession: null }));
    await assertSucceeds(setDoc(ref, { model: 'gemini-3.5-flash-lite', updatedAt: serverTimestamp(), updatedBy: `${OWNER}@x.test` }, { merge: true }));
    await assertSucceeds(updateDoc(ref, { maxChars: 50, perMinute: 1, perSession: 1 }));
  });

  test('model ids, lengths, number ranges and unknown keys are validated', async () => {
    const ref = doc(db(OWNER), 'settings', 'assistant');
    for (const bad of [
      { model: 'gpt-4o' }, { model: 'Gemini-3' }, { model: 'gemini 3' }, { model: 'gemini-' }, { model: 'gemma-3-27b' },
      { model: 'gemini-' + 'a'.repeat(60) }, { model: 3 }, { model: null },
      { instructions: 'x'.repeat(4001) }, { topics: 'x'.repeat(2001) }, { refusalAr: 'x'.repeat(501) },
      { welcomeEn: 'x'.repeat(501) }, { suggestionsEn: 'x'.repeat(301) }, { refusalEn: 5 },
      { faithReplyAr: 'x'.repeat(301) }, { faithReplyEn: 7 }, { mentionUnconfirmed: 'yes' }, { showSuggestions: 1 },
      { sourceDomains: 'St-Takla.org' }, { sourceDomains: 'a.org/<script>' }, { sourceDomains: 'a'.repeat(301) },
      { perDay: 0 }, { perDay: 101 }, { perDay: '3' },
      { maxChars: 49 }, { maxChars: 1001 }, { maxChars: 300.5 }, { perMinute: 0 }, { perMinute: 21 },
      { perSession: 201 }, { perSession: '5' }, { enabled: true }, { updatedBy: 'someone@else.test' },
    ]) {
      await assertFails(setDoc(ref, bad), JSON.stringify(bad).slice(0, 80));
    }
  });

  test('the admin switches: sections.assistant (field-path update) and church assistantEnabled', async () => {
    await env.withSecurityRulesDisabled(async (ctx) =>
      setDoc(doc(ctx.firestore(), 'settings', 'features'), convert(seed.settings.features)));
    const ed = db(EDITOR);
    const stamp = { updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` };
    await assertSucceeds(updateDoc(doc(ed, 'settings', 'features'), { 'sections.assistant': false, ...stamp }));
    await assertSucceeds(updateDoc(doc(ed, 'settings', 'features'), { 'sections.assistant': true, ...stamp }));
    await assertFails(updateDoc(doc(ed, 'settings', 'features'), { 'sections.assistant': 'yes', ...stamp }));
    await assertSucceeds(setDoc(doc(ed, 'settings', 'church'), { assistantEnabled: true, ...stamp }, { merge: true }));
    await assertFails(updateDoc(doc(db(null), 'settings', 'features'), { 'sections.assistant': false }));
  });

  test('visitors and non-admins cannot change it; it can never be deleted', async () => {
    await assertFails(setDoc(doc(db(null), 'settings', 'assistant'), { model: 'gemini-3.1-flash-lite' }));
    await assertFails(setDoc(doc(db(STRANGER), 'settings', 'assistant'), { model: 'gemini-3.1-flash-lite' }));
    await assertSucceeds(setDoc(doc(db(OWNER), 'settings', 'assistant'), { model: '' }));
    await assertFails(deleteDoc(doc(db(OWNER), 'settings', 'assistant')));
  });
});

describe('ADR-039 / ADR-040: today layer in settings/features (strip, day start, top event, live, events)', () => {
  const S = '\u001f';
  const ev = (o = {}) => {
    const v = { date: '2026-11-04', endDate: '', start: '19:00', end: '21:00', titleAr: 'الليلة الرابعة من نهضة الشفعاء',
      titleEn: 'Fourth night', speakerAr: '', speakerEn: '', topicAr: '', topicEn: '', noteAr: '', noteEn: '', link: '', ...o };
    return ['date', 'endDate', 'start', 'end', 'titleAr', 'titleEn', 'speakerAr', 'speakerEn', 'topicAr', 'topicEn',
      'noteAr', 'noteEn', 'link'].map((k) => v[k]).join(S);
  };

  test('admins set the strip, day start and top-event switches; wrong values are rejected', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', copticStrip: 'home', dayStartMode: 'sunset', dayStartsAt: '18:30',
      topEvent: false, commemoration: true }));
    await assertSucceeds(updateDoc(ref, { dayStartMode: 'fixed', dayStartsAt: '' }));
    for (const bad of [{ copticStrip: 'top' }, { dayStartMode: 'noon' }, { dayStartsAt: '24:00' }, { dayStartsAt: 18 },
      { topEvent: 'yes' }, { commemoration: 1 }]) {
      await assertFails(updateDoc(ref, bad), JSON.stringify(bad));
    }
  });

  test('live banner: bool switch, http(s) link, short labels, optional switch-off time', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', liveEnabled: true, liveUrl: 'https://www.youtube.com/live/abc',
      liveLabelAr: 'بث مباشر الآن من الكنيسة', liveLabelEn: '', liveEndsAt: Timestamp.fromDate(new Date('2026-11-04T20:00:00Z')) }));
    await assertSucceeds(updateDoc(ref, { liveEnabled: false, liveEndsAt: null, liveUrl: '' }));
    // ADR-044: hide the top-bar badge on Home while the banner shows (bool, default on).
    await assertSucceeds(updateDoc(ref, { liveBadgeHideOnHome: false }));
    await assertSucceeds(updateDoc(ref, { liveBadgeHideOnHome: true, liveEnabled: true }));
    for (const bad of [{ liveEnabled: 'on' }, { liveUrl: 'javascript:alert(1)' }, { liveUrl: 'ftp://x.y/z' },
      { liveLabelAr: 'x'.repeat(121) }, { liveEndsAt: '2026-11-04' }, { liveBadgeHideOnHome: 'yes' },
      { liveBadgeHideOnHome: 1 }]) {
      await assertFails(updateDoc(ref, bad), JSON.stringify(bad).slice(0, 60));
    }
  });

  test('church events: up to 20 encoded strings, each validated', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', dayEvents: [ev(), ev({ date: '2026-11-05', start: '', end: '',
      titleAr: 'بصخة ليلة الخميس', link: '/mass-schedule', speakerAr: 'نيافة الأنبا', endDate: '2026-11-06' })] }));
    await assertSucceeds(updateDoc(ref, { dayEvents: Array.from({ length: 20 }, () => ev({ link: 'https://fb.com/x' })) }));
    await assertSucceeds(updateDoc(ref, { dayEvents: [] }));
    // Same-day and later end dates; 20 events with end dates stay within the expression budget.
    await assertSucceeds(updateDoc(ref, { dayEvents: [ev({ endDate: '2026-11-04' }), ev({ date: '2026-12-31', endDate: '2027-01-01' })] }));
    await assertSucceeds(updateDoc(ref, { dayEvents: Array.from({ length: 20 }, () => ev({ endDate: '2026-11-30', link: 'https://fb.com/x' })) }));
    // The whole «اليوم والبث المباشر» form as the editor saves it (splitSavePayload, ADR-044):
    // every other Today key in one write (the badge switch included), then 20 events with end dates.
    const todayKeys = { copticStrip: 'home', dayStartMode: 'sunset', dayStartsAt: '18:30', topEvent: false,
      commemoration: false, liveEnabled: true, liveUrl: 'https://www.youtube.com/live/abc', liveLabelAr: 'x'.repeat(120),
      liveLabelEn: 'y'.repeat(120), liveEndsAt: Timestamp.fromDate(new Date('2026-11-04T20:00:00Z')), liveBadgeHideOnHome: false };
    const fullEvents = Array.from({ length: 20 }, () => ev({ endDate: '2026-12-30', link: 'https://fb.com/y' }));
    // Stamped like AdminRepository.saveDoc (updatedAt = request time, updatedBy = the admin's email): the production shape.
    const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` });
    await assertSucceeds(updateDoc(ref, { ...todayKeys, ...stamp() }));
    await assertSucceeds(updateDoc(ref, { dayEvents: fullEvents, ...stamp() }));
    // Why the editor splits: 20 events plus another changed Today key in one write exceed the 1,000 expressions.
    await assertFails(updateDoc(ref, { liveEnabled: false, ...stamp(),
      dayEvents: fullEvents.map((e) => e.replace('2026-12-30', '2026-12-29')) }));
    for (const bad of [
      [ev({ titleAr: '' })], [ev({ date: '4-11-2026' })], [ev({ start: '7pm' })], [ev({ link: 'javascript:x' })],
      [ev({ noteAr: 'x'.repeat(501) })], [ev() + S + 'extra'], [5], Array.from({ length: 21 }, () => ev()),
      [ev({ date: '2026-13-01' })], [ev({ date: '2026-00-10' })], [ev({ date: '2026-11-32' })], [ev({ endDate: '2026-11-00' })],
    ]) {
      await assertFails(updateDoc(ref, { dayEvents: bad }), JSON.stringify(bad).slice(0, 60));
    }
  });

  test('visitors cannot change any of it', async () => {
    await assertFails(updateDoc(doc(db(null), 'settings', 'features'), { liveEnabled: true }));
    await assertFails(setDoc(doc(db(null), 'settings', 'features'), { dayEvents: [ev()] }));
  });
});

// ---------------------------------------------------------------------------
// ADR-041: programme details on liturgies, meetings and seasons; venue /
// audience lists in settings/features.
describe('ADR-041: programme details (speaker, topic, choir, venue, audience, Drive PDF link)', () => {
  const S = '\u001f';
  const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` });
  const full = {
    speakerAr: 'م'.repeat(200), speakerEn: 's'.repeat(200), topicAr: 'ع'.repeat(300), topicEn: 't'.repeat(300),
    choirAr: 'ك'.repeat(200), choirEn: 'c'.repeat(200), venue: 'lower_hall-2', audience: 'youth',
    attachmentUrl: 'https://drive.google.com/file/d/1AbC_dEf/view?usp=sharing', attachmentLabelAr: 'ك'.repeat(80),
    attachmentLabelEn: 'Booklet',
  };
  const base = {
    liturgies: { type: 'other', nameAr: 'بصخة ليلة الثلاثاء', start: '19:00', weekday: 1, seasonKey: 'holy_week' },
    meetings: { stage: 'youth', nameAr: 'اجتماع الشباب' },
    seasons: { key: 'holy_week', nameAr: 'أسبوع الآلام', replacesRegular: true },
  };

  test('every programme key on the three collections, worst case lengths', async () => {
    const ed = db(EDITOR);
    for (const [col, b] of Object.entries(base)) {
      await assertSucceeds(setDoc(doc(ed, col, 'p'), { ...b, ...full, ...stamp() }), col);
      await assertSucceeds(updateDoc(doc(ed, col, 'p'), { venue: null, audience: '', attachmentUrl: '', speakerAr: 'أبونا', ...stamp() }), col);
      await assertSucceeds(updateDoc(doc(ed, col, 'p'), { topicAr: 'التوبة' }), col);
    }
  });

  test('a meeting with a full detail page also takes the programme fields (expression budget)', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'meetings', 'big'), {
      ...base.meetings, ...full, weekday: 5, start: '19:00', end: '21:00', hallAr: 'ق'.repeat(300), notes: 'ن'.repeat(300),
      detailsEnabled: true, detailsAr: 'ت'.repeat(10000), detailsEn: 'd'.repeat(10000), whatsapp: '01012345678',
      facebookUrl: 'https://facebook.com/x', whatsappUrl: 'https://chat.whatsapp.com/x', contactPhone: '01012345678',
      externalUrl: 'https://forms.example.org/r', image: { source: 'url', url: 'https://img.example.org/c.jpg', alt: 'c' },
      visible: true, sample: false, order: 1, ...stamp(),
    }));
  });

  test('bad values are rejected', async () => {
    const ed = db(EDITOR);
    for (const [col, b] of Object.entries(base)) {
      await assertSucceeds(setDoc(doc(ed, col, 'q'), b));
      for (const bad of [
        { attachmentUrl: 'http://drive.google.com/x' }, { attachmentUrl: 'javascript:alert(1)' },
        { attachmentUrl: 'https://drive google.com/x' }, { venue: 'Lower Hall' }, { audience: 'x'.repeat(31) },
        { speakerAr: 'م'.repeat(201) }, { topicEn: 't'.repeat(301) }, { choirAr: 5 }, { attachmentLabelAr: 'x'.repeat(81) },
        { speakerAr: `a${S}b` }, { venue: true },
        { attachmentUrl: 'https://drive.google.com/file/d/a\tb' }, { attachmentUrl: 'https://drive.google.com/x\ny' },
        { attachmentUrl: 'https://drive.google.com/' + 'x'.repeat(476) },
      ]) {
        await assertFails(updateDoc(doc(ed, col, 'q'), bad), `${col} ${JSON.stringify(bad).slice(0, 60)}`);
      }
    }
  });

  test('a 500-character Drive link (the form maximum) is accepted', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'seasons', 'long'), { ...base.seasons, ...stamp() }));
    const url = 'https://drive.google.com/' + 'x'.repeat(475);
    await assertSucceeds(updateDoc(doc(ed, 'seasons', 'long'), { attachmentUrl: url, ...stamp() }));
  });

  test('visitors cannot write programme details', async () => {
    await assertFails(setDoc(doc(db(null), 'liturgies', 'v'), { ...base.liturgies, speakerAr: 'x' }));
  });

  test('venues / audiences: up to 12 encoded rows each', async () => {
    const ref = doc(db(OWNER), 'settings', 'features');
    const row = (k, ar = 'القاعة', en = '') => [k, ar, en].join(S);
    await assertSucceeds(setDoc(ref, { theme: 'burgundy', venues: [row('main', 'الكنيسة الكبرى', 'Main church'), row('lower')],
      audiences: [row('general', 'عام', 'Everyone')] }));
    await assertSucceeds(updateDoc(ref, { venues: Array.from({ length: 12 }, (_, i) => row(`v${i}`, 'ق'.repeat(80), 'e'.repeat(80))) }));
    await assertSucceeds(updateDoc(ref, { venues: [], audiences: null }));
    for (const bad of [
      [row('Main')], [row('main', '')], [row('main') + S + 'x'], ['main'], [5], [row('a'.repeat(31))],
      [row('main', 'ق'.repeat(81))], Array.from({ length: 13 }, (_, i) => row(`v${i}`)), 'main',
    ]) {
      await assertFails(updateDoc(ref, { venues: bad }), JSON.stringify(bad).slice(0, 60));
      await assertFails(updateDoc(ref, { audiences: bad }), JSON.stringify(bad).slice(0, 60));
    }
    await assertFails(updateDoc(doc(db(null), 'settings', 'features'), { venues: [row('x')] }));
  });
});

describe('ADR-042: season preset, season verses, wedding switch, assistant season limit', () => {
  const S = '\u001f';
  const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` });
  const end = Timestamp.fromDate(new Date('2027-05-01T22:00:00Z'));
  const preset = {
    seasonId: 'hw', seasonKey: 'holy_week', appliedAt: Timestamp.fromDate(new Date('2027-04-20T10:00:00Z')), endsAt: end,
    options: ['replaceRegular', 'hideMeetings', 'hideClinics', 'heroMotionOff', 'weddingOff', 'live', 'pdf'],
    previous: {
      seasonActive: false, replacesRegular: false, meetings: true, clinics: true, heroMotion: true, weddingBookingOff: false,
      liveUrl: 'https://youtube.com/' + 'x'.repeat(480), liveEndsAt: null, attachmentUrl: 'https://drive.google.com/' + 'x'.repeat(575),
      attachmentLabelAr: 'ك'.repeat(80), attachmentLabelEn: 'b'.repeat(80),
    },
  };

  test('apply and restore as ONE batch of settings/features + the season', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'seasons', 'hw'), { key: 'holy_week', nameAr: 'أسبوع الآلام', endsAt: end, active: false }));
    const apply = writeBatch(ed);
    apply.set(doc(ed, 'settings', 'features'), {
      sections: { meetings: false, clinics: false, schedule: true }, heroMotion: false, weddingBookingOff: true,
      liveUrl: 'https://youtube.com/live/abc', liveEndsAt: end, seasonPreset: preset, ...stamp(),
    }, { merge: true });
    apply.set(doc(ed, 'seasons', 'hw'), {
      active: true, replacesRegular: true, attachmentUrl: 'https://drive.google.com/file/d/x/view',
      attachmentLabelAr: 'كتيب البصخة', attachmentLabelEn: '', ...stamp(),
    }, { merge: true });
    await assertSucceeds(apply.commit());
    const restore = writeBatch(ed);
    restore.set(doc(ed, 'settings', 'features'), {
      seasonPreset: null, sections: { meetings: true, clinics: true, schedule: true }, heroMotion: true,
      weddingBookingOff: false, liveUrl: '', liveEndsAt: null, ...stamp(),
    }, { merge: true });
    restore.set(doc(ed, 'seasons', 'hw'), { active: false, replacesRegular: false, attachmentUrl: '', ...stamp() }, { merge: true });
    await assertSucceeds(restore.commit());
  });

  test('a bad preset is refused', async () => {
    const ref = doc(db(EDITOR), 'settings', 'features');
    await assertSucceeds(setDoc(ref, { theme: 'burgundy' }));
    for (const bad of [
      { ...preset, seasonId: 'a/b' }, { ...preset, seasonKey: 'lent' }, { ...preset, options: ['nuke'] },
      { ...preset, options: [...preset.options, 'live'] }, { ...preset, endsAt: '2027-05-01' }, { ...preset, extra: 1 },
      { ...preset, previous: { ...preset.previous, meetings: 'yes' } }, { ...preset, previous: { ...preset.previous, evil: 1 } },
      { ...preset, previous: { ...preset.previous, liveUrl: 'x'.repeat(501) } },
      { ...preset, previous: { ...preset.previous, attachmentLabelAr: 'x'.repeat(81) } },
      { ...preset, previous: { ...preset.previous, liveEndsAt: 'tomorrow' } }, 'hw',
    ]) {
      await assertFails(updateDoc(ref, { seasonPreset: bad }), JSON.stringify(bad).slice(0, 80));
    }
    for (const bad of ['yes', 1]) await assertFails(updateDoc(ref, { weddingBookingOff: bad }));
    await assertFails(updateDoc(doc(db(null), 'settings', 'features'), { seasonPreset: null }));
    await assertFails(updateDoc(doc(db(null), 'settings', 'features'), { weddingBookingOff: true }));
  });

  test('season verses: up to 40 encoded rows of a known season', async () => {
    const ref = doc(db(OWNER), 'settings', 'features');
    const row = (k, t = 'هوذا حمل الله', r = 'يو 1: 29') => [k, t, r].join(S);
    await assertSucceeds(setDoc(ref, { seasonVerses: [row('holy_week'), row('pascha', 'المسيح قام', '')] }));
    await assertSucceeds(updateDoc(ref, { seasonVerses: Array.from({ length: 40 }, () => row('summer', 'آ'.repeat(500), 'ر'.repeat(60))) }));
    await assertSucceeds(updateDoc(ref, { seasonVerses: [] }));
    await assertSucceeds(updateDoc(ref, { seasonVerses: null }));
    for (const bad of [
      [row('lent')], [row('holy_week', '')], [row('holy_week', 'آ'.repeat(501))], [row('holy_week', 'x', 'ر'.repeat(61))],
      [row('holy_week') + S + 'x'], ['holy_week'], [5], Array.from({ length: 41 }, () => row('summer')), 'x',
    ]) {
      await assertFails(updateDoc(ref, { seasonVerses: bad }), JSON.stringify(bad).slice(0, 60));
    }
  });

  test('assistant perDaySeason 1..100', async () => {
    const ref = doc(db(OWNER), 'settings', 'assistant');
    await assertSucceeds(setDoc(ref, { perDay: 3, perDaySeason: 6 }));
    await assertSucceeds(updateDoc(ref, { perDaySeason: 100 }));
    await assertSucceeds(updateDoc(ref, { perDaySeason: null }));
    for (const bad of [0, 101, '6', 6.5]) await assertFails(updateDoc(ref, { perDaySeason: bad }), String(bad));
  });
});

describe('ADR-043: season-following theme, season theme map, preset theme item, new season keys', () => {
  const ref = () => doc(db(EDITOR), 'settings', 'features');
  const start = Timestamp.fromDate(new Date('2027-04-24T00:00:00+02:00'));
  const end = Timestamp.fromDate(new Date('2027-05-02T00:00:00+02:00'));
  const preset = {
    seasonId: 'hw', seasonKey: 'holy_week', appliedAt: start, startsAt: start, endsAt: end,
    options: ['replaceRegular', 'hideMeetings', 'hideClinics', 'heroMotionOff', 'weddingOff', 'live', 'pdf', 'theme'],
    previous: { seasonActive: false, heroMotion: true, theme: 'burgundy' },
  };

  test('followSeason and the season theme map are accepted', async () => {
    await assertSucceeds(setDoc(ref(), {
      theme: 'goldenHour',
      occasions: {
        auto: false, easter: true, resurrectionDays: 7, schedule: {}, followSeason: true,
        seasonThemes: { holy_week: 'holyWeek', pascha: 'none', fast: 'fasting', marian: 'marian', epiphany: 'epiphany',
          nativity: 'nativity', revival_maximus: 'brown', revival_moses: 'none', summer: 'none' },
      },
    }));
    await assertSucceeds(updateDoc(ref(), { occasions: { followSeason: false, seasonThemes: {} } }));
  });

  test('twelve new slots and a full season theme map fit one write (expression budget)', async () => {
    await assertSucceeds(setDoc(ref(), {
      theme: 'goldenHour',
      occasions: {
        auto: true, easter: true, resurrectionDays: 50, followSeason: true,
        schedule: Object.fromEntries(Array.from({ length: 12 }, (_, i) => [`r${i + 1}`, 'nativity|2026-12-25|2027-01-08'])),
        seasonThemes: { holy_week: 'holyWeek', pascha: 'resurrection', fast: 'fasting', marian: 'marian',
          epiphany: 'epiphany', nativity: 'nativity', revival_maximus: 'brown', revival_moses: 'none', summer: 'none' },
      },
    }));
  });

  test('bad switches and maps are refused', async () => {
    for (const o of [
      { followSeason: 'yes' }, { seasonThemes: [] }, { seasonThemes: { lent: 'fasting' } },
      { seasonThemes: { holy_week: 'violet' } }, { seasonThemes: { holy_week: 5 } }, { seasonThemes: 'holyWeek' },
      { seasonThemes: { holy_week: '' } }, { seasonThemes: { holy_week: 'holyWeek,none', pascha: 'none' } },
      { seasonThemes: { holy_week: 'holyWeek,' } }, { schedule: { r1: '' } },
      { schedule: { r1: 'holyWeek|2027-04-25|2027-05-01,holyWeek|2027-04-25|2027-05-01' } },
    ]) {
      await assertFails(setDoc(ref(), { occasions: o }), JSON.stringify(o).slice(0, 80));
    }
  });

  test('the preset may set the theme (8 options, previous theme, season start)', async () => {
    await assertSucceeds(setDoc(ref(), { theme: 'holyWeek', seasonPreset: preset }));
    await assertSucceeds(updateDoc(ref(), { theme: 'burgundy', seasonPreset: null }), 'restore');
    for (const bad of [
      { ...preset, options: [...preset.options, 'theme'] },
      { ...preset, options: ['theme', 'theme'] },
      { ...preset, previous: { ...preset.previous, theme: 'neon' } },
      { ...preset, previous: { ...preset.previous, theme: 5 } },
      { ...preset, startsAt: '2027-04-24' },
    ]) {
      await assertFails(updateDoc(ref(), { seasonPreset: bad }), JSON.stringify(bad).slice(0, 80));
    }
  });

  test('new season keys: epiphany, marian, fast (seasons, services, verses, preset)', async () => {
    const ed = db(EDITOR);
    for (const k of ['epiphany', 'marian', 'fast']) {
      await assertSucceeds(setDoc(doc(ed, 'seasons', k), { key: k, nameAr: 'موسم', active: true }), k);
      await assertSucceeds(setDoc(doc(db(OWNER), 'settings', 'features'), { seasonVerses: [[k, 'آية', ''].join('\u001f')] }), `${k} verse`);
      await assertSucceeds(setDoc(ref(), { seasonPreset: { ...preset, seasonKey: k } }, { merge: true }), `${k} preset`);
    }
    await assertFails(setDoc(doc(ed, 'seasons', 'lent'), { key: 'lent', nameAr: 'موسم', active: true }));
  });
});

// ---------------------------------------------------------------------------
// ADR-045: top-event fallback switch and a church event's own PDF button
// (three optional trailing fields of the encoded event string).
describe('ADR-045: topEventServices switch, day-event attachment', () => {
  const S = '\u001f';
  const base = ['2026-11-05', '', '18:30', '21:30', 'الليلة الرابعة', '', 'أبونا', '', 'الرجاء', '', '', '', ''];
  const ev = (url = 'https://drive.google.com/file/d/x/view', ar = 'تحميل برنامج النهضة (PDF)', en = '') =>
    [...base, url, ar, en].join(S);
  const ref = () => doc(db(EDITOR), 'settings', 'features');
  const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` });

  test('topEventServices is an optional bool', async () => {
    await assertSucceeds(setDoc(ref(), { theme: 'burgundy', topEventServices: false }));
    await assertSucceeds(updateDoc(ref(), { topEventServices: true, topEvent: true, commemoration: false }));
    for (const bad of [{ topEventServices: 'yes' }, { topEventServices: 1 }]) {
      await assertFails(updateDoc(ref(), bad), JSON.stringify(bad));
    }
  });

  test('events with an https PDF and labels; the 13-field form stays valid', async () => {
    await assertSucceeds(setDoc(ref(), { theme: 'burgundy', dayEvents: [ev(), base.join(S), ev('', '', '')] }));
    // 20 events carrying a PDF and both labels fit one write (expression budget), stamped like the editor.
    await assertSucceeds(updateDoc(ref(), { dayEvents: Array.from({ length: 20 }, () => ev(undefined, 'x'.repeat(80), 'y'.repeat(80))),
      ...stamp() }));
    // Every field at its maximum (about 4,000 characters, a 499-character PDF link) fits the row cap (CodeRabbit on PR #38).
    const full = ['2026-11-05', '2026-11-06', '18:30', '21:30', ...Array(6).fill('x'.repeat(300)), 'n'.repeat(500), 'n'.repeat(500),
      'https://fb.com/' + 'p'.repeat(485), 'https://' + 'h'.repeat(100) + '.' + 'c'.repeat(100) + '/' + 'p'.repeat(289), 'a'.repeat(80), 'b'.repeat(80)].join(S);
    await assertSucceeds(updateDoc(ref(), { dayEvents: [full], ...stamp() }));
    for (const bad of [
      [ev('http://drive.google.com/x')], [ev('javascript:alert(1)')], [ev('/mass-schedule')], [ev(undefined, 'x'.repeat(81))],
      [ev() + S + 'extra'], [[...base, 'https://drive.google.com/x'].join(S)],
      // Whitespace inside the PDF link (the app would drop it) and a link longer than the editor's 500 characters.
      [ev('https://drive.google.com/a\tb')], [ev('https://drive.google.com/a\nb')], [ev('https://drive.google.com/' + 'p'.repeat(480))],
    ]) {
      await assertFails(updateDoc(ref(), { dayEvents: bad }), JSON.stringify(bad).slice(0, 80));
    }
  });
});

describe('ADR-047: English text for the fixed verse and the season verses', () => {
  const S = '\u001f';
  const ref = () => doc(db(EDITOR), 'settings', 'features');

  test('fixed verse: optional textEn / refEn, same limits as Arabic; old shape still valid', async () => {
    await assertSucceeds(setDoc(ref(), { dailyVerse: { mode: 'fixed', textAr: 'ع', refAr: 'يو 3: 16', textEn: 'For God so loved', refEn: 'John 3:16' } }));
    await assertSucceeds(setDoc(ref(), { dailyVerse: { mode: 'fixed', textAr: 'ع'.repeat(500), refAr: 'ي'.repeat(60),
      textEn: 'e'.repeat(500), refEn: 'r'.repeat(60) } }));
    await assertSucceeds(setDoc(ref(), { dailyVerse: { mode: 'fixed', textAr: 'ع', refAr: '' } }), 'no English keys');
    const ok = { mode: 'fixed', textAr: 'ع', refAr: '' };
    for (const v of [
      { ...ok, textEn: 'e'.repeat(501) }, { ...ok, refEn: 'r'.repeat(61) }, { ...ok, textEn: 5 }, { ...ok, refEn: null },
      { ...ok, textEn: 'a\u001fb' },
    ]) {
      await assertFails(setDoc(ref(), { dailyVerse: v }), JSON.stringify(v).slice(0, 80));
    }
  });

  test('season verses: rows with or without the ␟textEn␟refEn tail; 40 full rows fit', async () => {
    const ownerRef = () => doc(db(OWNER), 'settings', 'features');
    const row = (k, en = 'Behold, the Lamb of God', er = 'John 1:29') => [k, 'هوذا حمل الله', 'يو 1: 29', en, er].join(S);
    await assertSucceeds(setDoc(ownerRef(), { seasonVerses: [row('holy_week'), ['pascha', 'المسيح قام', ''].join(S), row('pascha', '', '')] }));
    await assertSucceeds(updateDoc(ownerRef(), { seasonVerses: Array.from({ length: 40 },
      () => ['summer', 'آ'.repeat(500), 'ر'.repeat(60), 'e'.repeat(500), 'r'.repeat(60)].join(S)) }));
    for (const bad of [
      [row('holy_week', 'e'.repeat(501))], [row('holy_week', 'x', 'r'.repeat(61))], [row('holy_week') + S + 'x'],
      [['holy_week', 'آية', '', 'only English text'].join(S)],
    ]) {
      await assertFails(updateDoc(ownerRef(), { seasonVerses: bad }), JSON.stringify(bad).slice(0, 60));
    }
  });
});

// ---------------------------------------------------------------------------
// ADR-051: new season keys (apostles, nayrouz, kiahk, great_lent), a season's
// feast-night replace dates, and the assistant's exceptional-season list.
describe('ADR-051: season keys, replaceDates, exceptional seasons', () => {
  const NEW = ['apostles', 'nayrouz', 'kiahk', 'great_lent'];
  const features = () => doc(db(EDITOR), 'settings', 'features');
  const start = Timestamp.fromDate(new Date('2027-06-21T00:00:00+03:00'));
  const end = Timestamp.fromDate(new Date('2027-07-11T23:59:00+03:00'));
  const preset = (k) => ({
    seasonId: 'ap', seasonKey: k, appliedAt: start, startsAt: start, endsAt: end,
    options: ['weddingOff', 'live'], previous: { seasonActive: false, weddingBookingOff: false, liveUrl: '', liveEndsAt: null },
  });

  test('the new keys on seasons, services, verses, theme map and preset; fast still works', async () => {
    const ed = db(EDITOR);
    for (const k of [...NEW, 'fast']) {
      await assertSucceeds(setDoc(doc(ed, 'seasons', k), { key: k, nameAr: 'موسم', active: true }), k);
      await assertSucceeds(setDoc(doc(ed, 'liturgies', `l-${k}`), { type: 'mass', nameAr: 'قداس', start: '07:00', weekday: 7, seasonKey: k }), `${k} liturgy`);
      await assertSucceeds(setDoc(doc(db(OWNER), 'settings', 'features'), { seasonVerses: [[k, 'آية', ''].join('\u001f')] }), `${k} verse`);
      await assertSucceeds(setDoc(features(), { seasonPreset: preset(k) }, { merge: true }), `${k} preset`);
    }
    for (const bad of ['cross', 'lent', 'Apostles', 'great-lent']) {
      await assertFails(setDoc(doc(ed, 'seasons', 'x'), { key: bad, nameAr: 'موسم' }), bad);
      await assertFails(setDoc(doc(ed, 'liturgies', 'x'), { type: 'mass', nameAr: 'قداس', start: '07:00', seasonKey: bad }), bad);
    }
  });

  test('a full 13-key season theme map plus 12 schedule slots fit one write (expression budget)', async () => {
    await assertSucceeds(setDoc(features(), {
      theme: 'goldenHour',
      occasions: {
        auto: true, easter: true, resurrectionDays: 50, followSeason: true,
        schedule: Object.fromEntries(Array.from({ length: 12 }, (_, i) => [`r${i + 1}`, 'nativity|2026-12-25|2027-01-08'])),
        seasonThemes: { holy_week: 'holyWeek', pascha: 'resurrection', fast: 'fasting', marian: 'marian',
          epiphany: 'epiphany', nativity: 'nativity', revival_maximus: 'brown', revival_moses: 'none', summer: 'none',
          apostles: 'fasting', nayrouz: 'resurrection', kiahk: 'marian', great_lent: 'fasting' },
      },
    }));
    await assertFails(setDoc(features(), { occasions: { seasonThemes: { cross: 'resurrection' } } }));
    await assertFails(setDoc(features(), { occasions: { seasonThemes: { kiahk: 'violet' } } }));
  });

  test('replaceDates: up to 10 distinct YYYY-MM-DD strings', async () => {
    const ref = doc(db(EDITOR), 'seasons', 'ap');
    await assertSucceeds(setDoc(ref, { key: 'apostles', nameAr: 'صوم الرسل', replacesRegular: false, replaceDates: ['2027-07-12'] }));
    await assertSucceeds(updateDoc(ref, { replaceDates: Array.from({ length: 10 }, (_, i) => `2027-07-${String(i + 10)}`) }));
    await assertSucceeds(updateDoc(ref, { replaceDates: ['2028-02-29', '2000-02-29', '2027-01-31', '2027-12-31', '2027-06-30', '2027-02-28'] }));
    await assertSucceeds(updateDoc(ref, { replaceDates: [] }));
    await assertSucceeds(updateDoc(ref, { replaceDates: null }));
    for (const bad of [
      '2027-07-12', ['2027-7-12'], ['12/07/2027'], ['2027-07-12', '2027-07-12'], ['2027-13-01'], [20270712],
      ['2027-07-12,2027-07-13'], Array.from({ length: 11 }, (_, i) => `2027-08-${String(i + 10)}`), [''],
      // Impossible calendar dates (CodeRabbit on PR #44).
      ['2027-02-31'], ['2027-02-29'], ['2027-04-31'], ['2027-11-31'], ['2100-02-28'], ['2027-07-12', '2027-06-31'],
    ]) {
      await assertFails(updateDoc(ref, { replaceDates: bad }), JSON.stringify(bad).slice(0, 60));
    }
  });

  test('replaceDates with a full programme and image still fits (expression budget)', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'seasons', 'big'), {
      key: 'great_lent', nameAr: 'ص'.repeat(300), nameEn: 'n'.repeat(300), startsAt: start, endsAt: end, active: true,
      replacesRegular: false, replaceDates: Array.from({ length: 10 }, (_, i) => `2027-04-${String(i + 10)}`),
      speakerAr: 'م'.repeat(200), speakerEn: 's'.repeat(200), topicAr: 'و'.repeat(300), topicEn: 't'.repeat(300),
      choirAr: 'ك'.repeat(200), choirEn: 'c'.repeat(200), venue: 'main', audience: 'general',
      attachmentUrl: 'https://drive.google.com/' + 'x'.repeat(470), attachmentLabelAr: 'ك'.repeat(80), attachmentLabelEn: 'b'.repeat(80),
      image: { source: 'url', url: 'https://img.example.org/a.jpg', alt: 'a'.repeat(200), w: 1600, h: 900 },
      imageStyle: 'banner',
    }));
  });

  test('assistant exceptionalSeasons: a list of known season keys (empty = none)', async () => {
    const ref = doc(db(OWNER), 'settings', 'assistant');
    await assertSucceeds(setDoc(ref, { perDay: 3, perDaySeason: 6,
      exceptionalSeasons: ['holy_week', 'pascha', 'nativity', 'revival_maximus', 'revival_moses', 'great_lent', 'kiahk', 'marian'] }));
    await assertSucceeds(updateDoc(ref, { exceptionalSeasons: [] }));
    await assertSucceeds(updateDoc(ref, { exceptionalSeasons: ['holy_week', 'pascha', 'nativity', 'epiphany', 'marian', 'fast',
      'revival_maximus', 'revival_moses', 'summer', 'apostles', 'nayrouz', 'kiahk', 'great_lent'] }));
    await assertSucceeds(updateDoc(ref, { exceptionalSeasons: null }));
    for (const bad of ['holy_week', ['lent'], [5], Array.from({ length: 15 }, () => 'fast')]) {
      await assertFails(updateDoc(ref, { exceptionalSeasons: bad }), JSON.stringify(bad));
    }
    await assertFails(setDoc(doc(db(STRANGER), 'settings', 'assistant'), { exceptionalSeasons: [] }));
  });
});

describe('P2-18R: owner-only writes for settings (contact, assistant, venues, audiences, seasonVerses)', () => {
  const S = '\u001f';
  const venueRow = (k, ar = 'القاعة', en = 'Hall') => [k, ar, en].join(S);
  const verseRow = (k = 'summer', ar = 'الرب نوري', r = 'مز ٢٧: ١', en = 'The Lord is my light', er = 'Ps 27:1') =>
    [k, ar, r, en, er].join(S);
  const validCategories = { c1: ['general', '1', '0', '10', 'استفسار عام', 'General inquiry', ''].join(S) };

  test('active non-owner editor cannot create or update settings/contact or settings/assistant', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    const stamp = (uid) => ({ updatedAt: serverTimestamp(), updatedBy: `${uid}@x.test` });

    await assertFails(setDoc(doc(ed, 'settings', 'contact'), { categories: validCategories }));
    await assertFails(setDoc(doc(ed, 'settings', 'assistant'), { model: 'gemini-3.1-flash-lite' }));

    await assertSucceeds(setDoc(doc(own, 'settings', 'contact'), { categories: validCategories, ...stamp(OWNER) }));
    await assertSucceeds(setDoc(doc(own, 'settings', 'assistant'), { model: '', ...stamp(OWNER) }));

    await assertFails(updateDoc(doc(ed, 'settings', 'contact'), { categories: validCategories, ...stamp(EDITOR) }));
    await assertFails(updateDoc(doc(ed, 'settings', 'assistant'), { maxChars: 500, ...stamp(EDITOR) }));
  });

  test('active non-owner editor cannot change venues, audiences, or seasonVerses on settings/features', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    const stamp = (uid) => ({ updatedAt: serverTimestamp(), updatedBy: `${uid}@x.test` });

    // Create attempts by editor
    await assertFails(setDoc(doc(ed, 'settings', 'features'), { venues: [venueRow('main')] }));
    await assertFails(setDoc(doc(ed, 'settings', 'features'), { audiences: [venueRow('youth')] }));
    await assertFails(setDoc(doc(ed, 'settings', 'features'), { seasonVerses: [verseRow()] }));

    // Seed stored settings/features with owner-only fields already populated
    await assertSucceeds(setDoc(doc(own, 'settings', 'features'), {
      ...convert(seed.settings.features),
      venues: [venueRow('main')],
      audiences: [venueRow('general')],
      seasonVerses: [verseRow()],
      ...stamp(OWNER),
    }));

    // Update attempts by editor changing any of the three keys are denied
    await assertFails(updateDoc(doc(ed, 'settings', 'features'), { venues: [], ...stamp(EDITOR) }));
    await assertFails(updateDoc(doc(ed, 'settings', 'features'), { audiences: [], ...stamp(EDITOR) }));
    await assertFails(updateDoc(doc(ed, 'settings', 'features'), { seasonVerses: [], ...stamp(EDITOR) }));
    await assertFails(setDoc(doc(ed, 'settings', 'features'), {
      venues: [venueRow('other')], liveEnabled: true, ...stamp(EDITOR),
    }, { merge: true }));
  });

  test('active non-owner editor can still save Today, live stream, and section switches when owner-only keys are untouched', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    const stamp = (uid) => ({ updatedAt: serverTimestamp(), updatedBy: `${uid}@x.test` });

    await assertSucceeds(setDoc(doc(own, 'settings', 'features'), {
      ...convert(seed.settings.features),
      venues: [venueRow('main')],
      audiences: [venueRow('general')],
      seasonVerses: [verseRow()],
      ...stamp(OWNER),
    }));

    // Today & live stream update
    await assertSucceeds(updateDoc(doc(ed, 'settings', 'features'), {
      copticStrip: 'home',
      dayStartMode: 'fixed',
      dayStartsAt: '05:30',
      topEvent: true,
      commemoration: true,
      topEventServices: true,
      liveEnabled: true,
      liveUrl: 'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
      liveLabelAr: 'بث مباشر',
      liveLabelEn: 'Live',
      ...stamp(EDITOR),
    }));

    // Section switches update
    await assertSucceeds(updateDoc(doc(ed, 'settings', 'features'), {
      'sections.assistant': false,
      'sections.contactForm': true,
      ...stamp(EDITOR),
    }));
  });

  test('owner writes settings/contact, settings/assistant, and worst-case venues/audiences/seasonVerses under budget', async () => {
    const own = db(OWNER);
    const stamp = () => ({ updatedAt: serverTimestamp(), updatedBy: `${OWNER}@x.test` });

    await assertSucceeds(setDoc(doc(own, 'settings', 'contact'), { categories: validCategories, ...stamp() }));
    await assertSucceeds(setDoc(doc(own, 'settings', 'assistant'), {
      model: 'gemini-3.1-flash-lite', maxChars: 1000, perMinute: 20, perDay: 99, perDaySeason: 100, perSession: 200,
      ...stamp(),
    }));

    // Worst-case whole-doc save with 12 max-length venues, 12 max-length audiences, and 40 max-length seasonVerses
    await assertSucceeds(setDoc(doc(own, 'settings', 'features'), {
      ...convert(seed.settings.features),
      venues: Array.from({ length: 12 }, (_, i) => venueRow(`v${i}`, 'ق'.repeat(80), 'e'.repeat(80))),
      audiences: Array.from({ length: 12 }, (_, i) => venueRow(`a${i}`, 'ج'.repeat(80), 'g'.repeat(80))),
      seasonVerses: Array.from({ length: 40 }, () => verseRow('summer', 'آ'.repeat(500), 'ر'.repeat(60), 'e'.repeat(500), 'r'.repeat(60))),
      ...stamp(),
    }));
  });

  test('anonymous reads of settings/contact, settings/assistant, and settings/features still succeed', async () => {
    const own = db(OWNER);
    await assertSucceeds(setDoc(doc(own, 'settings', 'contact'), { categories: validCategories }));
    await assertSucceeds(setDoc(doc(own, 'settings', 'assistant'), { model: '' }));
    await assertSucceeds(setDoc(doc(own, 'settings', 'features'), convert(seed.settings.features)));

    const pub = db(null);
    await assertSucceeds(getDoc(doc(pub, 'settings', 'contact')));
    await assertSucceeds(getDoc(doc(pub, 'settings', 'assistant')));
    await assertSucceeds(getDoc(doc(pub, 'settings', 'features')));
  });
});

describe('P2-27b: englishEnabled owner-only switch on settings/features', () => {
  test('owner can toggle englishEnabled; editor cannot create or change it, and non-bool is rejected', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    const refOwn = doc(own, 'settings', 'features');
    const refEd = doc(ed, 'settings', 'features');
    const stamp = (uid) => ({ updatedAt: serverTimestamp(), updatedBy: `${uid}@x.test` });

    // Non-owner editor cannot create with englishEnabled set
    await assertFails(setDoc(refEd, { ...convert(seed.settings.features), englishEnabled: false }));

    // Owner creates with englishEnabled: false and toggles back to true
    await assertSucceeds(setDoc(refOwn, { ...convert(seed.settings.features), englishEnabled: false, ...stamp(OWNER) }));
    await assertSucceeds(updateDoc(refOwn, { englishEnabled: true, ...stamp(OWNER) }));
    await assertSucceeds(updateDoc(refOwn, { englishEnabled: false, ...stamp(OWNER) }));

    // Non-bool rejected even for owner
    for (const bad of ['no', 0, null, []]) {
      await assertFails(updateDoc(refOwn, { englishEnabled: bad, ...stamp(OWNER) }));
    }

    // Non-owner editor cannot change englishEnabled (alone or bundled with other valid keys)
    await assertFails(updateDoc(refEd, { englishEnabled: true, ...stamp(EDITOR) }));
    await assertFails(setDoc(refEd, { englishEnabled: true, liveEnabled: true, ...stamp(EDITOR) }, { merge: true }));

    // Non-owner editor can still save other settings when englishEnabled is omitted from mergeFields
    await assertSucceeds(setDoc(refEd, { liveEnabled: true, ...stamp(EDITOR) }, {
      mergeFields: ['liveEnabled', 'updatedAt', 'updatedBy'],
    }));
  });

  test('owner toggles englishEnabled on a full existing FeaturesScreen document; editor denied', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    const refOwn = doc(own, 'settings', 'features');
    const refEd = doc(ed, 'settings', 'features');
    const stamp = (uid) => ({ updatedAt: serverTimestamp(), updatedBy: `${uid}@x.test` });

    // Seed a full existing settings/features document (seed + extra fields)
    const fullExisting = {
      ...convert(seed.settings.features),
      heroMotion: true,
      heroSeasonTint: true,
      heroShowAddress: false,
      aboutMilestones: true,
      occasions: { auto: false, easter: true, resurrectionDays: 7, schedule: {}, followSeason: true },
      themeColors: {},
      installPrompt: false,
      push: false,
      englishEnabled: true,
    };
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'settings', 'features'), fullExisting);
    });

    // Payload matching FeaturesScreen / featuresSaveWrites base write
    const basePayload = (englishEnabled, uid) => ({
      sections: fullExisting.sections,
      homeOrder: fullExisting.homeOrder,
      homeHidden: fullExisting.homeHidden,
      heroTitleAr: fullExisting.heroTitleAr,
      heroTitleEn: fullExisting.heroTitleEn,
      heroSubtitleAr: fullExisting.heroSubtitleAr,
      heroSubtitleEn: fullExisting.heroSubtitleEn,
      bannerEnabled: fullExisting.bannerEnabled,
      bannerAr: fullExisting.bannerAr,
      bannerEn: fullExisting.bannerEn,
      bannerLink: fullExisting.bannerLink,
      theme: fullExisting.theme,
      footer: fullExisting.footer,
      heroMotion: true,
      heroSeasonTint: true,
      heroShowAddress: false,
      aboutMilestones: true,
      errorReporting: true,
      englishEnabled,
      ...stamp(uid),
    });

    const offPayload = basePayload(false, OWNER);
    await assertSucceeds(setDoc(refOwn, offPayload, { mergeFields: Object.keys(offPayload) }));

    const onPayload = basePayload(true, OWNER);
    await assertSucceeds(setDoc(refOwn, onPayload, { mergeFields: Object.keys(onPayload) }));

    // Editor cannot toggle englishEnabled even with the full FeaturesScreen payload
    const edOffPayload = basePayload(false, EDITOR);
    await assertFails(setDoc(refEd, edOffPayload, { mergeFields: Object.keys(edOffPayload) }));
  });
});

describe('install banner and push settings (ADR-057)', () => {
  const featuresRef = (uid = EDITOR) => doc(db(uid), 'settings', 'features');
  const validEditorInstallAndPush = {
    installPrompt: true,
    installTitleAr: 'تطبيق الكنيسة على هاتفك',
    installTitleEn: 'Church app on your phone',
    installBodyAr: 'تابع القداسات والصلوات والمواسم وتلقّ التنبيهات بسهولة من هاتفك.',
    installBodyEn: 'Follow liturgies, prayers and seasons with easy updates on your phone.',
    installApkVersion: '1.1.0',
    installApkBuild: 42,
    installApkSizeMb: 18.4,
    installApkSize32Mb: 17.9,
    installReshowDays: 30,
    installRemindDays: 3,
    push: true,
    pushTypes: ['announcements', 'verse_daily', 'katameros_daily', 'seasons', 'feasts', 'reminders'],
    reminderLeads: [0, 15, 60, 1440],
    reminderDefaultLead: 60,
  };
  const validInstallAndPush = {
    ...validEditorInstallAndPush,
    installAndroidUrl: 'https://example.com/app.apk',
    installAndroidUrl32: '/app/android/older.apk',
    pushVapidKey: 'BKAGkFj27-exampleVapidKey890123456789012345678901234567890123456789012345678901234567890',
  };

  test('owner can save full valid install and push settings; editor can save non-owner push fields only', async () => {
    const editorPushOnly = {
      pushTypes: ['announcements', 'verse_daily', 'katameros_daily', 'seasons', 'feasts', 'reminders'],
      reminderLeads: [0, 15, 60, 1440],
      reminderDefaultLead: 60,
    };
    await assertSucceeds(setDoc(featuresRef(OWNER), validInstallAndPush, { merge: true }));
    await assertSucceeds(setDoc(featuresRef(EDITOR), editorPushOnly, { merge: true }));
    await assertFails(setDoc(featuresRef(EDITOR), { ...validEditorInstallAndPush, installApkBuild: 99 }, { merge: true }));
  });

  test('stranger cannot write install or push settings', async () => {
    await assertFails(setDoc(doc(db(STRANGER), 'settings', 'features'), validInstallAndPush, { merge: true }));
  });

  test('rejects invalid install fields', async () => {
    const ownerBadCases = [
      { installAndroidUrl: 'javascript:alert(1)' },
      { installAndroidUrl32: '//evil.com/phish' },
      { installApkVersion: '1.x' },
      { installApkVersion: '1.2.3.' + '4'.repeat(15) }, // 21 chars (> 20 cap)
      { installApkBuild: -1 },
      { installApkBuild: 1000000 },
      { installApkSizeMb: 500 },
      { installApkSize32Mb: -1 },
      { installReshowDays: 400 },
      { installRemindDays: 0 },
      { installRemindDays: 61 },
    ];
    for (const bad of ownerBadCases) {
      await assertFails(setDoc(featuresRef(OWNER), bad, { merge: true }), JSON.stringify(bad));
    }
    await assertSucceeds(setDoc(featuresRef(OWNER), { installApkVersion: '1.2.3.' + '4'.repeat(14) }, { merge: true })); // exactly 20 chars
  });

  test('rejects invalid push fields', async () => {
    const ownerBadCases = [
      { pushVapidKey: 'with spaces in the middle 8901234567890123456789012345678901234567890123456789012345678901234567890' },
      { pushVapidKey: 'too-short' },
    ];
    for (const bad of ownerBadCases) {
      await assertFails(setDoc(featuresRef(OWNER), bad, { merge: true }), JSON.stringify(bad));
    }
    const badCases = [
      { pushTypes: ['announcements', 'occasions'] }, // retired occasions type
      { pushTypes: ['announcements', 'announcements'] }, // duplicate type
      { pushTypes: ['announcements', 'unknown_type'] },
      { reminderLeads: [7] }, // not in allowed set
      { reminderLeads: [0, 15, 60, 120, 180] }, // more than 4 items
      { reminderLeads: [15, 15] }, // duplicate lead
      { reminderDefaultLead: 99 }, // not in reminderLeads
    ];
    for (const bad of badCases) {
      await assertFails(setDoc(featuresRef(), bad, { merge: true }), JSON.stringify(bad));
    }
  });

  test('pageHeaders allows notifications page override and handles all 9 pages at max lengths', async () => {
    const pageHeader = () => ({
      titleAr: 'ت'.repeat(200),
      titleEn: 't'.repeat(200),
      subtitleAr: 'س'.repeat(300),
      subtitleEn: 's'.repeat(300),
      introAr: 'م'.repeat(1500),
      introEn: 'i'.repeat(1500),
    });

    const allNineHeaders = {
      about: pageHeader(),
      schedule: pageHeader(),
      education: pageHeader(),
      activities: pageHeader(),
      clinics: pageHeader(),
      services: pageHeader(),
      contact: pageHeader(),
      ask: pageHeader(),
      notifications: pageHeader(),
    };

    // Incremental update of notifications only
    await assertSucceeds(setDoc(featuresRef(), {
      pageHeaders: { notifications: pageHeader() },
    }, { merge: true }));

    // Unrelated update (e.g. heroMotion) still succeeds
    await assertSucceeds(setDoc(featuresRef(), {
      heroMotion: false,
    }, { merge: true }));
  });

  test('fresh create of settings/features with all 9 page headers at max lengths (expression cap)', async () => {
    const pageHeader = () => ({
      titleAr: 'ت'.repeat(200), titleEn: 't'.repeat(200),
      subtitleAr: 'س'.repeat(300), subtitleEn: 's'.repeat(300),
      introAr: 'م'.repeat(1500), introEn: 'i'.repeat(1500),
    });
    const keys = ['about', 'schedule', 'education', 'activities', 'clinics', 'services', 'contact', 'ask', 'notifications'];
    // No earlier write in this test: the document does not exist yet (create).
    await assertSucceeds(setDoc(featuresRef(), {
      pageHeaders: Object.fromEntries(keys.map((k) => [k, pageHeader()])),
      heroMotion: true,
    }));
  });

  test('whole-document saves: worst-case page headers next to stored ADR-057 fields, and the App screen save next to stored headers', async () => {
    const pageHeader = (t = 't') => ({
      titleAr: 'ت'.repeat(200), titleEn: t.repeat(200),
      subtitleAr: 'س'.repeat(300), subtitleEn: 's'.repeat(300),
      introAr: 'م'.repeat(1500), introEn: 'i'.repeat(1500),
    });
    const keys = ['about', 'schedule', 'education', 'activities', 'clinics', 'services', 'contact', 'ask', 'notifications'];
    const headers = (t) => Object.fromEntries(keys.map((k) => [k, pageHeader(t)]));
    const stamp = (uid = EDITOR) => ({ updatedAt: serverTimestamp(), updatedBy: `${uid}@x.test` });
    // Owner seeds full ADR-057 fields at once.
    await assertSucceeds(setDoc(featuresRef(OWNER), { ...validInstallAndPush, ...stamp(OWNER) }));
    // Page-headers screen on that document: all 9 headers rewritten at max
    // length, the ADR-057 fields unchanged (they cost nothing then).
    await assertSucceeds(setDoc(featuresRef(), { pageHeaders: headers('a'), ...stamp() }, { merge: true }));
    await assertSucceeds(setDoc(featuresRef(), { pageHeaders: headers('b'), ...stamp() }, { merge: true }));
    // Editor cannot change install* or push; Owner App & notifications save succeeds with worst-case headers stored and unchanged.
    await assertFails(setDoc(featuresRef(), { ...validEditorInstallAndPush, installApkBuild: 43, reminderDefaultLead: 15, ...stamp() }, { merge: true }));
    await assertSucceeds(setDoc(featuresRef(OWNER), { ...validEditorInstallAndPush, installApkBuild: 43, reminderDefaultLead: 15, ...stamp(OWNER) }, { merge: true }));
  });

  test('reminderDefaultLead may be cleared to null; unknown keys still rejected next to ADR-057 keys', async () => {
    const editorPushOnly = {
      pushTypes: ['announcements', 'verse_daily', 'katameros_daily', 'seasons', 'feasts', 'reminders'],
      reminderLeads: [0, 15, 60, 1440],
      reminderDefaultLead: 60,
    };
    await assertSucceeds(setDoc(featuresRef(), editorPushOnly, { merge: true }));
    await assertSucceeds(setDoc(featuresRef(), { reminderDefaultLead: null }, { merge: true }));
    await assertFails(setDoc(featuresRef(OWNER), { installPrompt: true, bogusKey: 1 }, { merge: true }));
    await assertFails(setDoc(featuresRef(), { pushTypes: 'announcements' }, { merge: true }));
    await assertFails(setDoc(featuresRef(), { reminderLeads: null }, { merge: true }));
  });
});

// ---------------------------------------------------------------------------
// ADR-059: Notifications manager, Cloudflare Worker FCM sender & DayEvent IDs
// ---------------------------------------------------------------------------

describe('ADR-059: settings/notifications (notification manager & FCM sender)', () => {
  const notifRef = (uid = EDITOR) => doc(db(uid), 'settings', 'notifications');
  const validRow = (id = 'r1', eventKey = 'lit-123') =>
    [id, '2026-11-10T10:00:00Z', 'all', 'عظة الأحد', 'Sunday Sermon', 'تفاصيل العظة', 'Sermon details', '/', eventKey].join('\u001f');

  test('anonymous read denied; admin read allowed', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'settings', 'notifications'), { schedule: [] });
    });
    await assertFails(getDoc(doc(db(null), 'settings', 'notifications')));
    await assertFails(getDoc(doc(db(STRANGER), 'settings', 'notifications')));
    await assertSucceeds(getDoc(notifRef(EDITOR)));
    await assertSucceeds(getDoc(notifRef(OWNER)));
  });

  test('admin create/update schedule allowed with valid eventKeys (lit-, meeting-, day-, season-, or empty)', async () => {
    const rows = [
      validRow('r1', 'lit-123'),
      validRow('r2', 'meeting-youth'),
      validRow('r3', 'day-hash10char'),
      validRow('r4', 'season-coptic-new-year'),
      validRow('r5', ''),
    ];
    await assertSucceeds(setDoc(notifRef(EDITOR), { schedule: rows }));
    await assertSucceeds(updateDoc(notifRef(EDITOR), { schedule: [validRow('r1', 'lit-456')] }));
    await assertSucceeds(updateDoc(notifRef(EDITOR), { schedule: [] }));
  });

  test('client writes to server-only fields denied', async () => {
    await assertFails(setDoc(notifRef(EDITOR), { status: { r1: { state: 'ok' } } }, { merge: true }));
    await assertFails(setDoc(notifRef(EDITOR), { reminderPlan: ['p1'] }, { merge: true }));
    await assertFails(setDoc(notifRef(EDITOR), { remindersSent: ['s1'] }, { merge: true }));
    await assertFails(setDoc(notifRef(EDITOR), { health: { cronStatus: 'healthy' } }, { merge: true }));
    await assertFails(setDoc(notifRef(OWNER), { status: { r1: { state: 'ok' } } }, { merge: true }));
  });

  test('sentLog: clearing allowed for owner only, appending denied for all', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'settings', 'notifications'), {
        schedule: [],
        sentLog: ['log1\u001f2026-11-08T10:00:00Z\u001fall\u001fTitle\u001fTitle\u001f/\u001fok\u001fok'],
      });
    });
    // Non-owner (editor) cannot clear sentLog
    await assertFails(updateDoc(notifRef(EDITOR), { sentLog: [] }));
    // Owner can clear sentLog to empty list
    await assertSucceeds(updateDoc(notifRef(OWNER), { sentLog: [] }));
    // Neither owner nor editor can append or write non-empty sentLog
    await assertFails(updateDoc(notifRef(OWNER), { sentLog: ['item1'] }));
    await assertFails(updateDoc(notifRef(EDITOR), { sentLog: ['item1'] }));
  });

  test('schedule row limit: max 20 rows, 21 rows rejected', async () => {
    const twenty = Array.from({ length: 20 }, (_, i) => validRow(`r${i}`, 'lit-1'));
    await assertSucceeds(setDoc(notifRef(EDITOR), { schedule: twenty }));
    const twentyOne = Array.from({ length: 21 }, (_, i) => validRow(`r${i}`, 'lit-1'));
    await assertFails(setDoc(notifRef(EDITOR), { schedule: twentyOne }));
  });

  test('invalid links and targets rejected in schedule rows', async () => {
    const rowWithLink = (link) =>
      ['r1', '2026-11-10T10:00:00Z', 'all', 'Title', 'Title', 'Body', 'Body', link, 'lit-1'].join('\u001f');
    const badTarget = ['r1', '2026-11-10T10:00:00Z', 'ios', 'Title', 'Title', 'Body', 'Body', '/', 'lit-1'].join('\u001f');
    const badKey = ['r1', '2026-11-10T10:00:00Z', 'all', 'Title', 'Title', 'Body', 'Body', '/', 'unknown-123'].join('\u001f');
    await assertFails(setDoc(notifRef(EDITOR), { schedule: [rowWithLink('https://evil.com')] }));
    await assertFails(setDoc(notifRef(EDITOR), { schedule: [rowWithLink('//example.org')] }));
    await assertFails(setDoc(notifRef(EDITOR), { schedule: [rowWithLink('/\\example.org/canary')] }));
    await assertFails(setDoc(notifRef(EDITOR), { schedule: [rowWithLink('/foo\\bar')] }));
    await assertFails(setDoc(notifRef(EDITOR), { schedule: [badTarget] }));
    await assertFails(setDoc(notifRef(EDITOR), { schedule: [badKey] }));
    await assertSucceeds(setDoc(notifRef(EDITOR), { schedule: [rowWithLink('/mass-schedule'), rowWithLink('/church-education/id?ref=1#hash')] }));
  });
});

describe('PR #55: writes exactly as the admin notifications screen makes them', () => {
  const notifRef = (uid = EDITOR) => doc(db(uid), 'settings', 'notifications');
  const featRef = (uid = EDITOR) => doc(db(uid), 'settings', 'features');
  const S = '\u001f';
  const stamp = (uid = EDITOR) => ({ updatedAt: serverTimestamp(), updatedBy: `${uid}@x.test` });
  // ScheduledNotification.toRow(): id, whole-second UTC, targets, ar/en texts, link, eventKey.
  const adminRow = (id, at = '2026-11-10T07:00:00Z') =>
    [id, at, 'all', 'نهضة السيدة العذراء الليلة', '', 'تبدأ الساعة ٧ مساءً\nبالكنيسة الكبيرة', '', '/church-education/youth', 'meeting-youth'].join(S);

  test('first save creates settings/notifications (doc absent) with the admin stamp', async () => {
    await assertSucceeds(setDoc(notifRef(), { schedule: [adminRow('ab12cd34')], ...stamp() }, { merge: true }));
  });

  test('editing the schedule next to sender-owned status/sentLog/health succeeds', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'settings', 'notifications'), {
        schedule: [adminRow('ab12cd34')],
        status: { ab12cd34: { state: 'ok' } },
        sentLog: [['ab12cd34', '2026-11-10T07:07:00.000Z', 'ok', 'x', 'cron'].join(S)],
        health: { lastRunAt: '2026-11-10T07:07:00.000Z' },
      });
    });
    await assertSucceeds(setDoc(notifRef(), { schedule: [adminRow('ab12cd34'), adminRow('ef56gh78')], ...stamp() }, { merge: true }));
    await assertSucceeds(setDoc(notifRef(), { schedule: [adminRow('ef56gh78')], ...stamp() }, { merge: true }));
  });

  test('a send time with milliseconds (old client format) or an empty Arabic body is rejected', async () => {
    await assertFails(setDoc(notifRef(), { schedule: [adminRow('ab12cd34', '2026-11-10T07:00:00.000Z')] }, { merge: true }));
    const noBody = ['ab12cd34', '2026-11-10T07:00:00Z', 'all', 'عنوان', '', '', '', '/', ''].join(S);
    await assertFails(setDoc(notifRef(), { schedule: [noBody] }, { merge: true }));
  });

  test('settings save from the notifications tab (all keys, one seasons template) succeeds', async () => {
    const editorNotifSettings = {
      pushTypes: ['announcements', 'seasons', 'reminders'],
      reminderLeads: [0, 15, 60, 1440],
      reminderDefaultLead: 60,
      reminderSources: 'lit,mtg',
      notifyTypes: [['seasons', '08:30', '2', 'موسم كنسي: {season}', 'Church Season: {season}', 'يبدأ {season} بعد {days} أيام', 'Season of {season} begins in {days} days'].join(S)],
    };
    await assertSucceeds(setDoc(featRef(), {
      ...editorNotifSettings,
      ...stamp(),
    }, { merge: true }));
    await assertFails(setDoc(featRef(), {
      push: false,
      ...editorNotifSettings,
      ...stamp(),
    }, { merge: true }));
    await assertSucceeds(setDoc(doc(db(OWNER), 'settings', 'features'), {
      push: false,
      pushVapidKey: '',
      ...editorNotifSettings,
      updatedAt: serverTimestamp(),
      updatedBy: `${OWNER}@x.test`,
    }, { merge: true }));
    // Every type customised at once (6 rows), each at max lengths.
    const types = ['announcements', 'verse_daily', 'katameros_daily', 'seasons', 'feasts', 'reminders'];
    await assertSucceeds(setDoc(featRef(), {
      notifyTypes: types.map((t) => [t, t === 'announcements' || t === 'reminders' ? '' : '07:00', t === 'seasons' ? '7' : '', 'ع'.repeat(120), 'e'.repeat(120), 'ن'.repeat(300), 'b'.repeat(300)].join(S)),
      ...stamp(),
    }, { merge: true }));
  });
});

describe('ADR-059: settings/features notifyTypes & reminderSources', () => {
  const featRef = (uid = EDITOR) => doc(db(uid), 'settings', 'features');
  const S = '\u001f';
  const validInstallAndPush = {
    installPrompt: true,
    installTitleAr: 'تطبيق الكنيسة على هاتفك',
    installTitleEn: 'Church app on your phone',
    installBodyAr: 'تابع القداسات والصلوات والمواسم وتلقّ التنبيهات بسهولة من هاتفك.',
    installBodyEn: 'Follow liturgies, prayers and seasons with easy updates on your phone.',
    installAndroidUrl: 'https://example.com/app.apk',
    installAndroidUrl32: '/app/android/older.apk',
    installApkVersion: '1.1.0',
    installApkBuild: 42,
    installApkSizeMb: 18.4,
    installApkSize32Mb: 17.9,
    installReshowDays: 30,
    installRemindDays: 3,
    push: true,
    pushVapidKey: 'BKAGkFj27-exampleVapidKey890123456789012345678901234567890123456789012345678901234567890',
    pushTypes: ['announcements', 'verse_daily', 'katameros_daily', 'seasons', 'feasts', 'reminders'],
    reminderLeads: [0, 15, 60, 1440],
    reminderDefaultLead: 60,
  };

  test('valid notifyTypes and reminderSources are accepted', async () => {
    const validNotifyTypes = [
      ['verse_daily', '07:00', '', 'آية اليوم', 'Verse of the Day', '{verse}', '{verse}'].join(S),
      ['katameros_daily', '06:30', '', 'قراءات اليوم', 'Daily Katameros', '{reading}', '{reading}'].join(S),
      ['seasons', '07:00', '3', 'المواسم الكنسية', 'Church Seasons', '{season}', '{season}'].join(S),
      ['feasts', '07:30', '', 'أعياد ومناسبات', 'Feasts & Occasions', '{feast}', '{feast}'].join(S),
      ['announcements', '20:00', '', 'تنبيه هام', 'Announcement', '{event}', '{event}'].join(S),
      ['reminders', '', '', 'تذكير بموعد', 'Reminder', '{event}', '{event}'].join(S),
    ];

    await assertSucceeds(setDoc(featRef(), {
      notifyTypes: validNotifyTypes,
      reminderSources: 'lit,mtg,day',
    }, { merge: true }));

    await assertSucceeds(setDoc(featRef(), { reminderSources: '' }, { merge: true }));
    await assertSucceeds(setDoc(featRef(), { reminderSources: 'lit' }, { merge: true }));
    await assertSucceeds(setDoc(featRef(), { reminderSources: 'lit,mtg' }, { merge: true }));
    await assertSucceeds(setDoc(featRef(), { notifyTypes: [] }, { merge: true }));
  });

  test('invalid notifyTypes and reminderSources are rejected', async () => {
    // Bad type id
    await assertFails(setDoc(featRef(), {
      notifyTypes: [['bad_type', '07:00', '', 'Title', 'Title', 'Body', 'Body'].join(S)],
    }, { merge: true }));

    // Bad time
    await assertFails(setDoc(featRef(), {
      notifyTypes: [['verse_daily', '25:00', '', 'Title', 'Title', 'Body', 'Body'].join(S)],
    }, { merge: true }));

    // Bad daysBefore (> 14)
    await assertFails(setDoc(featRef(), {
      notifyTypes: [['seasons', '07:00', '15', 'Title', 'Title', 'Body', 'Body'].join(S)],
    }, { merge: true }));

    // More than 6 rows
    const sevenRows = Array.from({ length: 7 }, () =>
      ['verse_daily', '07:00', '', 'Title', 'Title', 'Body', 'Body'].join(S)
    );
    await assertFails(setDoc(featRef(), { notifyTypes: sevenRows }, { merge: true }));

    // Invalid reminderSources
    await assertFails(setDoc(featRef(), { reminderSources: 'invalid' }, { merge: true }));
    await assertFails(setDoc(featRef(), { reminderSources: 'lit,lit' }, { merge: true }));
    await assertFails(setDoc(featRef(), { reminderSources: 'lit,mtg,day,extra' }, { merge: true }));
  });

  test('expression budget: whole-doc save with notifyTypes, reminderSources, install and push fields', async () => {
    const stamp = (uid = OWNER) => ({ updatedAt: serverTimestamp(), updatedBy: `${uid}@x.test` });
    const fullPayload = {
      ...validInstallAndPush,
      notifyTypes: [
        ['verse_daily', '07:00', '', 'آية اليوم', 'Verse of the Day', '{verse}', '{verse}'].join(S),
        ['seasons', '07:00', '3', 'المواسم', 'Seasons', '{season}', '{season}'].join(S),
      ],
      reminderSources: 'lit,mtg,day',
      ...stamp(OWNER),
    };
    await assertSucceeds(setDoc(featRef(OWNER), fullPayload, { merge: true }));
    const {
      installPrompt, installTitleAr, installTitleEn, installBodyAr, installBodyEn,
      installAndroidUrl, installAndroidUrl32, installApkVersion, installApkBuild,
      installApkSizeMb, installApkSize32Mb, installReshowDays, installRemindDays,
      push, pushVapidKey,
      ...editorPayload
    } = fullPayload;
    await assertSucceeds(setDoc(featRef(EDITOR), { ...editorPayload, ...stamp(EDITOR) }, { merge: true }));
    await assertFails(setDoc(featRef(EDITOR), { ...editorPayload, installPrompt: false, ...stamp(EDITOR) }, { merge: true }));
    await assertFails(setDoc(featRef(EDITOR), { ...editorPayload, push: false, ...stamp(EDITOR) }, { merge: true }));
  });
});

describe('ADR-059: validDayEvent 17th field (DayEvent.id)', () => {
  const featRef = (uid = EDITOR) => doc(db(uid), 'settings', 'features');
  const S = '\u001f';

  // Base 13 fields (ADR-039 / ADR-040)
  const base13 = [
    '2026-11-04', '', '19:00', '21:00', 'عنوان اليوم', 'Title En',
    'متكلم', 'Speaker', 'موضوع', 'Topic', 'ملاحظة', 'Note', '/',
  ];

  test('13 fields (legacy without pdf/labels/id) is accepted', async () => {
    await assertSucceeds(setDoc(featRef(), {
      dayEvents: [base13.join(S)],
    }, { merge: true }));
  });

  test('16 fields (with pdf and labels, without id) is accepted', async () => {
    const ev16 = [...base13, 'https://example.com/guide.pdf', 'labelAr', 'labelEn'];
    await assertSucceeds(setDoc(featRef(), {
      dayEvents: [ev16.join(S)],
    }, { merge: true }));
  });

  test('17 fields with 8-char random ID or 10-char SHA-1 hex ID is accepted', async () => {
    const ev17Random = [...base13, 'https://example.com/guide.pdf', 'labelAr', 'labelEn', 'a1b2c3d4'];
    const ev17Sha1 = [...base13, 'https://example.com/guide.pdf', 'labelAr', 'labelEn', '1234567890'];
    const ev17EmptyId = [...base13, 'https://example.com/guide.pdf', 'labelAr', 'labelEn', ''];

    await assertSucceeds(setDoc(featRef(), {
      dayEvents: [ev17Random.join(S), ev17Sha1.join(S), ev17EmptyId.join(S)],
    }, { merge: true }));
  });

  test('invalid 17th field is rejected', async () => {
    // Uppercase rejected
    const badUpper = [...base13, '', '', '', 'ABCDEFGH'];
    await assertFails(setDoc(featRef(), { dayEvents: [badUpper.join(S)] }, { merge: true }));

    // 7 characters rejected (< 8)
    const badShort = [...base13, '', '', '', 'abcdefg'];
    await assertFails(setDoc(featRef(), { dayEvents: [badShort.join(S)] }, { merge: true }));

    // 11 characters rejected (> 10)
    const badLong = [...base13, '', '', '', 'abcdefghijk'];
    await assertFails(setDoc(featRef(), { dayEvents: [badLong.join(S)] }, { merge: true }));

    // Non-alphanumeric rejected
    const badSymbols = [...base13, '', '', '', 'abc-defg'];
    await assertFails(setDoc(featRef(), { dayEvents: [badSymbols.join(S)] }, { merge: true }));
  });
});

describe('ADR-060: Web push rules (push_queue, meta/push_rate, meta/push_topics, meta/push_plan)', () => {
  const getUtcDay = (d = new Date()) =>
    d.getUTCFullYear() * 10000 + (d.getUTCMonth() + 1) * 100 + d.getUTCDate();

  const tokenRateIdFor = (dayInt, token) =>
    `${dayInt}_${createHash('sha256').update(token).digest('hex')}`;

  const resetRate = () =>
    env.withSecurityRulesDisabled(async (ctx) =>
      deleteDoc(doc(ctx.firestore(), 'meta', 'push_rate'))
    );

  const seedRate = (data) =>
    env.withSecurityRulesDisabled(async (ctx) =>
      setDoc(doc(ctx.firestore(), 'meta', 'push_rate'), data)
    );

  const seedTokenRate = (dayInt, token, data) =>
    env.withSecurityRulesDisabled(async (ctx) =>
      setDoc(doc(ctx.firestore(), 'push_rate_tokens', tokenRateIdFor(dayInt, token)), data)
    );

  const resetTokenRate = (dayInt, token) =>
    env.withSecurityRulesDisabled(async (ctx) =>
      deleteDoc(doc(ctx.firestore(), 'push_rate_tokens', tokenRateIdFor(dayInt, token)))
    );

  const seedMeta = (metaDoc, data) =>
    env.withSecurityRulesDisabled(async (ctx) =>
      setDoc(doc(ctx.firestore(), 'meta', metaDoc), data)
    );

  let queueSeq = 0;
  function pushBatch(fs, { queueData, rateData, tokenRateData, tokenRateDocId, skipTokenRate = false, queueId } = {}) {
    queueSeq++;
    const qid = queueId ?? `queueDoc${String(queueSeq).padStart(4, '0')}${Date.now()}`;
    const batch = writeBatch(fs);
    const qRef = doc(fs, 'push_queue', qid);
    const defaultQueue = {
      token: `tok_${String(queueSeq).padStart(4, '0')}_` + 'A'.repeat(111),
      want: ['web_announcements_ar', 'web_seasons_ar'],
      createdAt: serverTimestamp(),
    };
    const finalQueue = queueData ?? defaultQueue;
    const dayInt = rateData?.day ?? getUtcDay();
    const rate = {
      lastAt: serverTimestamp(),
      lastId: qid,
      day: dayInt,
      count: 1,
      ...rateData,
    };
    // Ensure lastId matches qid unless explicitly overridden for failure tests
    if (!rateData?.lastId) {
      rate.lastId = qid;
    }
    batch.set(qRef, finalQueue);
    batch.set(doc(fs, 'meta', 'push_rate'), rate, { merge: true });
    if (!skipTokenRate) {
      const trId = tokenRateDocId ?? tokenRateIdFor(dayInt, String(finalQueue.token ?? ''));
      const tokenRate = {
        lastAt: serverTimestamp(),
        lastId: qid,
        day: dayInt,
        count: increment(1),
        ...tokenRateData,
      };
      if (!tokenRateData?.lastId) {
        tokenRate.lastId = qid;
      }
      batch.set(doc(fs, 'push_rate_tokens', trId), tokenRate, { merge: true });
    }
    return { batch, qRef };
  }

  test('direct client create/read/update/delete on push_queue, meta/push_rate, and push_rate_tokens is denied for all callers', async () => {
    await resetRate();
    const today = getUtcDay();
    const validToken = 'token_' + 'b'.repeat(120);
    await resetTokenRate(today, validToken);

    for (const caller of [db(null), db(STRANGER), db(EDITOR), db(OWNER)]) {
      // Full atomic batch (previously allowed for unauthenticated clients) is now denied
      const { batch } = pushBatch(caller, {
        queueData: {
          token: validToken,
          want: ['web_announcements_ar', 'web_seasons_ar'],
          rem: 'web_rem_lit-sun1_60_ar',
          drop: 'web_rem_season-pascha_1440_ar',
          createdAt: serverTimestamp(),
        },
      });
      await assertFails(batch.commit());

      // Standalone creates are denied
      await assertFails(setDoc(doc(caller, 'push_queue', 'alone1234567890'), {
        token: validToken,
        want: ['web_announcements_ar'],
        createdAt: serverTimestamp(),
      }));
      await assertFails(setDoc(doc(caller, 'meta', 'push_rate'), {
        lastAt: serverTimestamp(),
        lastId: 'alone1234567890',
        day: today,
        count: 1,
      }));
      await assertFails(setDoc(doc(caller, 'push_rate_tokens', tokenRateIdFor(today, validToken)), {
        lastAt: serverTimestamp(),
        lastId: 'alone1234567890',
        day: today,
        count: 1,
      }));

      // Reads, updates, and deletes are denied
      await assertFails(getDoc(doc(caller, 'push_queue', 'anyDoc')));
      await assertFails(getDocs(collection(caller, 'push_queue')));
      await assertFails(updateDoc(doc(caller, 'push_queue', 'anyDoc'), { token: 'new' }));
      await assertFails(deleteDoc(doc(caller, 'push_queue', 'anyDoc')));

      await assertFails(getDoc(doc(caller, 'meta', 'push_rate')));
      await assertFails(deleteDoc(doc(caller, 'meta', 'push_rate')));

      await assertFails(getDoc(doc(caller, 'push_rate_tokens', tokenRateIdFor(today, validToken))));
      await assertFails(deleteDoc(doc(caller, 'push_rate_tokens', tokenRateIdFor(today, validToken))));
    }
  });

  test('regression: synthetic token rotation batch write is denied with permission-denied', async () => {
    await resetRate();
    const pub = db(null);
    const today = getUtcDay();
    const pastDate = new Date(Date.now() - 5000);
    const syntheticTokenA = 'inert_synthetic_token_A_' + '0'.repeat(76);
    const syntheticTokenB = 'inert_synthetic_token_B_' + '0'.repeat(76);

    await resetTokenRate(today, syntheticTokenA);
    await resetTokenRate(today, syntheticTokenB);

    await seedRate({
      lastAt: Timestamp.fromDate(pastDate),
      lastId: 'prevGlobal123456',
      day: today,
      count: 20,
    });
    await seedTokenRate(today, syntheticTokenA, {
      lastAt: Timestamp.fromDate(pastDate),
      lastId: 'prevSpam12345678',
      day: today,
      count: 20,
    });

    const { batch: bA } = pushBatch(pub, {
      queueData: {
        token: syntheticTokenA,
        want: ['web_announcements_ar'],
        createdAt: serverTimestamp(),
      },
      rateData: { count: increment(1) },
    });
    await assertFails(bA.commit());

    // Previously succeeded by rotating to a fresh fabricated token; now denied
    const { batch: bB } = pushBatch(pub, {
      queueData: {
        token: syntheticTokenB,
        want: ['web_announcements_ar'],
        createdAt: serverTimestamp(),
      },
      rateData: { count: increment(1) },
    });
    await assertFails(bB.commit());

    // Verify meta/push_rate was not incremented
    await env.withSecurityRulesDisabled(async (ctx) => {
      const snap = await getDoc(doc(ctx.firestore(), 'meta', 'push_rate'));
      assert.equal(snap.data().count, 20);
    });
  });

  test('admin can read meta/push_topics & meta/push_plan; visitors cannot; admin writes denied', async () => {
    await seedMeta('push_topics', { topics: { 'web_rem_lit-1_60_ar': true } });
    await seedMeta('push_plan', { reminderPlan: [] });

    // Admin read allowed
    await assertSucceeds(getDoc(doc(db(EDITOR), 'meta', 'push_topics')));
    await assertSucceeds(getDoc(doc(db(OWNER), 'meta', 'push_plan')));

    // Visitor read denied
    await assertFails(getDoc(doc(db(null), 'meta', 'push_topics')));
    await assertFails(getDoc(doc(db(null), 'meta', 'push_plan')));

    // Admin write denied
    await assertFails(setDoc(doc(db(EDITOR), 'meta', 'push_topics'), { topics: {} }));
    await assertFails(setDoc(doc(db(OWNER), 'meta', 'push_plan'), { reminderPlan: [] }));
    await assertFails(deleteDoc(doc(db(OWNER), 'meta', 'push_topics')));
  });

  test('explicit read-denial: both visitors AND admins denied get on meta/push_rate and meta/contact_rate', async () => {
    // Unauthenticated visitor
    await assertFails(getDoc(doc(db(null), 'meta', 'push_rate')));
    await assertFails(getDoc(doc(db(null), 'meta', 'contact_rate')));

    // Editor admin
    await assertFails(getDoc(doc(db(EDITOR), 'meta', 'push_rate')));
    await assertFails(getDoc(doc(db(EDITOR), 'meta', 'contact_rate')));

    // Owner admin
    await assertFails(getDoc(doc(db(OWNER), 'meta', 'push_rate')));
    await assertFails(getDoc(doc(db(OWNER), 'meta', 'contact_rate')));
  });
});

describe('admin_revisions (#160)', () => {
  const revPayload = (uid, overrides = {}) => buildAdminRev(
    uid,
    'liturgies',
    'sun-1',
    { start: '07:00', nameAr: 'القداس الأول' },
    { removedKeys: ['notes'], ...overrides },
  );

  test('anonymous and signed-in non-admin cannot read or write admin_revisions', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'admin_revisions', 'liturgies__sun-1'), {
        collection: 'liturgies',
        docId: 'sun-1',
        docPath: 'liturgies/sun-1',
        previous: { start: '07:00' },
        ownerOnly: false,
        savedAt: Timestamp.now(),
        savedBy: `${EDITOR}@x.test`,
      });
    });

    for (const ctxUid of [null, STRANGER]) {
      const f = db(ctxUid);
      await assertFails(getDoc(doc(f, 'admin_revisions', 'liturgies__sun-1')));
      await assertFails(getDocs(collection(f, 'admin_revisions')));
      await assertFails(setDoc(doc(f, 'admin_revisions', 'liturgies__sun-2'), {
        collection: 'liturgies',
        docId: 'sun-2',
        docPath: 'liturgies/sun-2',
        previous: { start: '07:00' },
        savedAt: serverTimestamp(),
        savedBy: ctxUid ? `${ctxUid}@x.test` : '',
      }));
      await assertFails(deleteDoc(doc(f, 'admin_revisions', 'liturgies__sun-1')));
    }
  });

  test('editor can create, read, update, and delete non-owner revisions', async () => {
    const ed = db(EDITOR);
    const ref = doc(ed, 'admin_revisions', 'liturgies__sun-1');
    await assertSucceeds(setDoc(ref, revPayload(EDITOR)));
    await assertSucceeds(getDoc(ref));
    await assertFails(getDocs(collection(ed, 'admin_revisions')));
    await assertSucceeds(getDocs(query(collection(ed, 'admin_revisions'), where('collection', '!=', 'donations'))));
    await assertSucceeds(setDoc(ref, revPayload(EDITOR, { previous: { start: '08:00' }, removedKeys: [] })));
    await assertSucceeds(deleteDoc(ref));
  });

  test('rejects mismatched revId/docPath, bad stamps/savedBy, extra keys, and >80 bounds', async () => {
    const ed = db(EDITOR);
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'wrong__id'), revPayload(EDITOR)));
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'liturgies__sun-1'), revPayload(EDITOR, {
      docPath: 'liturgies/other',
    })));
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'liturgies__sun-1'), revPayload(EDITOR, {
      savedBy: 'spoof@x.test',
    })));
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'liturgies__sun-1'), revPayload(EDITOR, {
      savedAt: Timestamp.now(),
    })));
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'liturgies__sun-1'), revPayload(EDITOR, {
      extra: true,
    })));
    const bigPrev = Object.fromEntries(Array.from({ length: 81 }, (_, i) => [`k${i}`, i]));
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'liturgies__sun-1'), revPayload(EDITOR, {
      previous: bigPrev,
    })));
    const bigRemoved = Array.from({ length: 81 }, (_, i) => `k${i}`);
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'liturgies__sun-1'), revPayload(EDITOR, {
      removedKeys: bigRemoved,
    })));
  });

  test('ownerOnly revisions can be read by admins but only written/overwritten/deleted by owners', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    const contactRef = doc(ed, 'admin_revisions', 'settings__contact');
    const ownerContactRef = doc(own, 'admin_revisions', 'settings__contact');

    // Editor cannot create ownerOnly revision
    await assertFails(setDoc(contactRef, revPayload(EDITOR, {
      collection: 'settings',
      docId: 'contact',
      docPath: 'settings/contact',
      previous: { titleAr: 'قديم' },
      removedKeys: [],
      ownerOnly: true,
    })));

    // Owner creates ownerOnly revision
    await assertSucceeds(setDoc(ownerContactRef, revPayload(OWNER, {
      collection: 'settings',
      docId: 'contact',
      docPath: 'settings/contact',
      previous: { titleAr: 'قديم' },
      removedKeys: [],
      ownerOnly: true,
    })));

    // Editor can read (so UI knows to hide revert) but cannot overwrite (even setting ownerOnly: false) or delete
    await assertSucceeds(getDoc(contactRef));
    await assertFails(setDoc(contactRef, revPayload(EDITOR, {
      collection: 'settings',
      docId: 'contact',
      docPath: 'settings/contact',
      previous: { titleAr: 'تخريب' },
      removedKeys: [],
      ownerOnly: false,
    })));
    await assertFails(deleteDoc(contactRef));

    // Owner can update and delete ownerOnly revision
    await assertSucceeds(setDoc(ownerContactRef, revPayload(OWNER, {
      collection: 'settings',
      docId: 'contact',
      docPath: 'settings/contact',
      previous: { titleAr: 'أقدم' },
      removedKeys: [],
      ownerOnly: true,
    })));
    await assertSucceeds(deleteDoc(ownerContactRef));
  });

  test('derives owner authorization from target path and protected settings/features keys even if ownerOnly is omitted or false', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);

    // Editor cannot spoof ownerOnly: false on settings/assistant, settings/contact, or admins/*
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'settings__assistant'), revPayload(EDITOR, {
      collection: 'settings',
      docId: 'assistant',
      docPath: 'settings/assistant',
      previous: { perDay: 3 },
      removedKeys: [],
      ownerOnly: false,
    })));
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'settings__contact'), revPayload(EDITOR, {
      collection: 'settings',
      docId: 'contact',
      docPath: 'settings/contact',
      previous: { titleAr: 'قديم' },
      removedKeys: [],
      ownerOnly: false,
    })));
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'admins__u1'), revPayload(EDITOR, {
      collection: 'admins',
      docId: 'u1',
      docPath: 'admins/u1',
      previous: { role: 'editor' },
      removedKeys: [],
      ownerOnly: false,
    })));

    // Editor cannot spoof ownerOnly: false when previous or removedKeys touches protected settings/features keys
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'settings__features'), revPayload(EDITOR, {
      collection: 'settings',
      docId: 'features',
      docPath: 'settings/features',
      previous: { englishEnabled: true },
      removedKeys: [],
      ownerOnly: false,
    })));
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'settings__features'), revPayload(EDITOR, {
      collection: 'settings',
      docId: 'features',
      docPath: 'settings/features',
      previous: { theme: 'navy' },
      removedKeys: ['errorReporting'],
      ownerOnly: false,
    })));

    // Even if an unmarked protected revision already exists, editor cannot update or delete it
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'admin_revisions', 'settings__assistant'), {
        collection: 'settings',
        docId: 'assistant',
        docPath: 'settings/assistant',
        previous: { perDay: 3 },
        ownerOnly: false,
        savedAt: Timestamp.now(),
        savedBy: `${OWNER}@x.test`,
      });
    });
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'settings__assistant'), revPayload(EDITOR, {
      collection: 'settings',
      docId: 'assistant',
      docPath: 'settings/assistant',
      previous: { perDay: 1 },
      removedKeys: [],
      ownerOnly: false,
    })));
    await assertFails(deleteDoc(doc(ed, 'admin_revisions', 'settings__assistant')));
    await assertSucceeds(deleteDoc(doc(own, 'admin_revisions', 'settings__assistant')));

    // Editor CAN create/update/latch pendingPreRevert/delete non-owner settings/features revisions
    const featRef = doc(ed, 'admin_revisions', 'settings__features');
    await assertSucceeds(setDoc(featRef, revPayload(EDITOR, {
      collection: 'settings',
      docId: 'features',
      docPath: 'settings/features',
      previous: { theme: 'goldenHour' },
      removedKeys: ['bannerAr'],
      ownerOnly: false,
    })));
    await assertSucceeds(updateDoc(featRef, {
      pendingPreRevert: { theme: 'navy', bannerAr: 'جديد' },
    }));
    // Latch cannot be overwritten a second time without a full savedAt == request.time write
    await assertFails(updateDoc(featRef, {
      pendingPreRevert: { theme: 'green' },
    }));
    // Latch cannot smuggle owner-only keys
    await assertFails(updateDoc(featRef, {
      pendingPreRevert: { englishEnabled: false },
    }));
    await assertSucceeds(deleteDoc(featRef));
  });

  test('reverting added optional keys via deleteField() succeeds on pages and settings/features', async () => {
    const ed = db(EDITOR);
    const pageRef = doc(ed, 'pages', 'p-rev-1');
    await assertSucceeds(setDoc(pageRef, {
      slug: 'p-rev-1',
      titleAr: 'صفحة',
      titleEn: 'Page',
      subtitleAr: 'فرعي',
      placement: 'link',
      showInNav: false,
      visible: true,
      order: 0,
      deletedAt: null,
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }));
    await assertSucceeds(updateDoc(pageRef, {
      titleEn: deleteField(),
      subtitleAr: deleteField(),
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }));

    const featRef = doc(ed, 'settings', 'features');
    await assertSucceeds(setDoc(featRef, {
      heroTitleAr: 'مرحبا',
      bannerLink: 'https://example.com',
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }));
    await assertSucceeds(updateDoc(featRef, {
      heroTitleAr: deleteField(),
      bannerLink: deleteField(),
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }));
  });
});

describe('#163: validFrom / validUntil on liturgies and meetings', () => {
  test('accepts Timestamp or null validFrom/validUntil on liturgies and meetings, rejects invalid types', async () => {
    const ed = db(EDITOR);
    const vf = Timestamp.fromDate(new Date('2026-11-15T00:00:00Z'));
    const vu = Timestamp.fromDate(new Date('2026-12-15T00:00:00Z'));

    await assertSucceeds(setDoc(doc(ed, 'liturgies', 'lit-win'), {
      type: 'mass',
      nameAr: 'قداس',
      weekday: 5,
      start: '07:00',
      validFrom: vf,
      validUntil: vu,
    }));
    await assertSucceeds(updateDoc(doc(ed, 'liturgies', 'lit-win'), {
      validFrom: null,
      validUntil: null,
    }));

    for (const bad of ['2026-11-15', 123, true, { a: 1 }]) {
      await assertFails(updateDoc(doc(ed, 'liturgies', 'lit-win'), { validFrom: bad }));
      await assertFails(updateDoc(doc(ed, 'liturgies', 'lit-win'), { validUntil: bad }));
    }

    await assertSucceeds(setDoc(doc(ed, 'meetings', 'mtg-win'), {
      stage: 'youth',
      nameAr: 'اجتماع',
      weekday: 5,
      start: '19:00',
      validFrom: vf,
      validUntil: vu,
    }));
    await assertSucceeds(updateDoc(doc(ed, 'meetings', 'mtg-win'), {
      validFrom: null,
      validUntil: null,
    }));

    for (const bad of ['2026-11-15', 123, true, { a: 1 }]) {
      await assertFails(updateDoc(doc(ed, 'meetings', 'mtg-win'), { validFrom: bad }));
      await assertFails(updateDoc(doc(ed, 'meetings', 'mtg-win'), { validUntil: bad }));
    }
  });

  test('worst-case whole-doc meetings create/update (splitSavePayload chunks) + validFrom/validUntil stays under 1,000 expressions', async () => {
    const ed = db(EDITOR);
    const vf = Timestamp.fromDate(new Date('2026-11-15T00:00:00Z'));
    const vu = Timestamp.fromDate(new Date('2026-12-15T00:00:00Z'));
    const gallery = Array.from({ length: 8 }, (_, i) => ({
      source: 'url',
      url: `https://img.example.org/p${i}.jpg`,
      alt: `Photo ${i}`,
    }));
    const extraFields = Array.from({ length: 15 }, (_, i) => ({
      titleAr: `حقل ${i}`,
      titleEn: `Field ${i}`,
      valueAr: 'ق'.repeat(50),
      valueEn: 'v'.repeat(50),
    }));
    const worstBase = {
      stage: 'youth',
      nameAr: 'ا'.repeat(300),
      nameEn: 'M'.repeat(300),
      weekday: 5,
      start: '19:00',
      end: '21:00',
      hallAr: 'ق'.repeat(300),
      hallEn: 'H'.repeat(300),
      notes: 'م'.repeat(300),
      validFrom: vf,
      validUntil: vu,
      image: { source: 'url', url: 'https://img.example.org/cover.jpg', alt: 'cover', w: 800, h: 600 },
      imageStyle: 'card',
      detailsEnabled: true,
      showDetailImages: true,
      showContacts: true,
      showSocials: true,
      detailsAr: 'ت'.repeat(10000),
      detailsEn: 'd'.repeat(10000),
      extraFields: [],
      gallery: [],
      contactPhone: '01012345678',
      whatsapp: '01012345678',
      whatsappUrl: 'https://chat.whatsapp.com/abc',
      facebookUrl: 'https://facebook.com/abc',
      youtubeUrl: 'https://youtube.com/watch?v=123',
      instagramUrl: 'https://instagram.com/abc',
      externalUrl: 'https://example.org/register',
      externalLabelAr: 'تسجيل',
      externalLabelEn: 'Register',
      contactNoteAr: 'ملاحظة',
      contactNoteEn: 'Note',
      speakerAr: 'أبونا',
      speakerEn: 'Fr.',
      topicAr: 'موضوع',
      topicEn: 'Topic',
      choirAr: 'كورال',
      choirEn: 'Choir',
      venue: 'main',
      audience: 'youth',
      attachmentUrl: 'https://drive.google.com/file/d/1AbC/view',
      attachmentLabelAr: 'كتيب',
      attachmentLabelEn: 'Booklet',
      visible: true,
      sample: false,
      order: 1,
      deletedAt: null,
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    };
    const ref = doc(ed, 'meetings', 'worst-case-163');
    // 1. Base create chunk (all scalar/program/detail/contact/validity fields)
    await assertSucceeds(setDoc(ref, worstBase));
    // 2. Gallery & extraFields chunks (as splitSavePayload writes them)
    await assertSucceeds(updateDoc(ref, { gallery }));
    await assertSucceeds(updateDoc(ref, { extraFields }));
    // 3. Updating validFrom/validUntil on the full document stays cheap
    await assertSucceeds(updateDoc(ref, {
      validFrom: Timestamp.fromDate(new Date('2026-11-16T00:00:00Z')),
      validUntil: Timestamp.fromDate(new Date('2026-12-20T00:00:00Z')),
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }));
  });

  test('meetings create fast path (validMeetingCreate) is as strict as the update path', async () => {
    const ed = db(EDITOR);
    const ok = { stage: 'youth', nameAr: 'اجتماع', weekday: 5, start: '19:00' };
    await assertSucceeds(setDoc(doc(ed, 'meetings', 'mc-ok'), ok));
    const bad = [
      { ...ok, unknownKey: 1 },
      { ...ok, nameAr: '' },
      { ...ok, weekday: 8 },
      { ...ok, weekday: '5' },
      { ...ok, start: '25:00' },
      { ...ok, notes: 'n'.repeat(301) },
      { ...ok, validFrom: '2026-11-15' },
      { ...ok, validUntil: 123 },
      { ...ok, visible: 'yes' },
      { ...ok, order: 1.5 },
      { ...ok, imageStyle: 'huge' },
      { ...ok, image: { source: 'url', url: 'javascript:alert(1)' } },
      { ...ok, contactPhone: '1'.repeat(21) },
      { ...ok, externalUrl: 'javascript:alert(1)' },
      { ...ok, detailsEnabled: 'yes' },
      { ...ok, attachmentUrl: 'http://insecure.example.org/a.pdf' },
      { ...ok, updatedAt: Timestamp.fromDate(new Date('2020-01-01T00:00:00Z')) },
      { ...ok, updatedBy: 'someone-else@x.test' },
    ];
    for (const [i, d] of bad.entries()) {
      await assertFails(setDoc(doc(ed, 'meetings', `mc-bad-${i}`), d));
    }
    // Strangers still cannot create meetings.
    await assertFails(setDoc(doc(db(STRANGER), 'meetings', 'mc-stranger'), ok));
  });

  test('meetingKeys() stays in lockstep with the validMeeting allow-list', () => {
    const rules = readFileSync(join(root, 'firestore.rules'), 'utf8');
    const list = (name) => {
      const m = rules.match(new RegExp(`function ${name}\\(\\)\\s*\\{\\s*return\\s*\\[([\\s\\S]*?)\\];`));
      assert.ok(m, `function ${name}() not found`);
      return m[1].split(',').map((x) => x.trim().replace(/^'|'$/g, '')).filter(Boolean);
    };
    const own = rules.match(/function validMeeting\(d, changed\)\s*\{\s*return changed\.hasOnly\(\[([^\]]*)\]\.concat\(meta\(\)\)\.concat\(detailKeys\(\)\)\.concat\(programKeys\(\)\)\)/);
    assert.ok(own, 'validMeeting allow-list not found');
    const ownKeys = own[1].split(',').map((x) => x.trim().replace(/^'|'$/g, '')).filter(Boolean);
    const update = new Set([...ownKeys, ...list('meta'), ...list('detailKeys'), ...list('programKeys')]);
    const create = new Set(list('meetingKeys'));
    assert.deepEqual([...create].sort(), [...update].sort());
  });
});

describe('#143 PR 1b: public read gating on visible/active and deletedAt', () => {
  const gatedCollections = [
    'liturgies', 'priests', 'alerts', 'facilities', 'categories', 'entries',
    'pages', 'meetings', 'activities', 'milestones', 'saints', 'seasons',
  ];

  async function seedReadMatrix() {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const f = ctx.firestore();
      for (const col of gatedCollections) {
        if (col === 'seasons') {
          await setDoc(doc(f, col, 'ok'), { key: 'holy_week', nameAr: 'أسبوع الآلام', active: true, deletedAt: null });
          // visible: true with active: false ensures seasons never falls through to visible-based rules.
          await setDoc(doc(f, col, 'hidden'), { key: 'pascha', nameAr: 'مخفي', active: false, visible: true, deletedAt: null });
          await setDoc(doc(f, col, 'deleted'), { key: 'nativity', nameAr: 'محذوف', active: true, deletedAt: Timestamp.now() });
          await setDoc(doc(f, col, 'no-del'), { key: 'epiphany', nameAr: 'بدون حذف', active: true });
        } else {
          await setDoc(doc(f, col, 'ok'), { titleAr: 'متاح', visible: true, deletedAt: null });
          await setDoc(doc(f, col, 'hidden'), { titleAr: 'مخفي', visible: false, deletedAt: null });
          await setDoc(doc(f, col, 'deleted'), { titleAr: 'محذوف', visible: true, deletedAt: Timestamp.now() });
          await setDoc(doc(f, col, 'no-del'), { titleAr: 'بدون حذف', visible: true });
        }
      }
      await setDoc(doc(f, 'alerts', 'draft-ok'), {
        titleAr: 'تنبيه مسودة', active: false, visible: true, deletedAt: null,
      });
    });
  }

  test('pub and non-admin fail get and unfiltered list on hidden/deleted/missing-deletedAt, succeed on publicContentQuery', async () => {
    await seedReadMatrix();
    const pub = db(null);
    const stranger = db(STRANGER);

    for (const col of gatedCollections) {
      const flag = col === 'seasons' ? 'active' : 'visible';
      await assertSucceeds(getDoc(doc(pub, col, 'ok')), `${col}/ok pub get`);
      for (const client of [pub, stranger]) {
        for (const badId of ['hidden', 'deleted', 'no-del']) {
          await assertFails(getDoc(doc(client, col, badId)), `${col}/${badId} get`);
        }
        await assertFails(getDocs(collection(client, col)), `${col} bare list`);
      }

      const snap = await assertSucceeds(
        getDocs(query(collection(pub, col), where(flag, '==', true), where('deletedAt', '==', null))),
        `${col} filtered pub list`,
      );
      const ids = snap.docs.map((d) => d.id).sort();
      const expected = col === 'alerts'
        ? ['draft-ok', 'ok']
        : col === 'facilities'
          ? ['f1', 'legacy', 'ok']
          : ['ok'];
      assert.deepEqual(ids, expected, `${col} filtered ids`);
    }

    // Regression guard: alerts with active: false, visible: true, deletedAt: null stays publicly readable.
    await assertSucceeds(getDoc(doc(pub, 'alerts', 'draft-ok')));
  });

  test('isAdmin (editor and owner) reads hidden, deleted, and bare collection lists across all gated collections', async () => {
    await seedReadMatrix();
    for (const client of [db(EDITOR), db(OWNER)]) {
      for (const col of gatedCollections) {
        for (const id of ['ok', 'hidden', 'deleted', 'no-del']) {
          await assertSucceeds(getDoc(doc(client, col, id)), `${col}/${id} admin get`);
        }
        const snap = await assertSucceeds(getDocs(collection(client, col)), `${col} admin bare list`);
        const expectedMin = col === 'alerts' ? 5 : 4;
        assert.ok(snap.size >= expectedMin, `${col} admin sees all docs`);
      }
    }
  });
});

// Phase 10 PR-0: jonah_fast (14th season key) & optional replaceWeekdays (ISO 1..7 unique list).
describe('Phase 10 PR-0: jonah_fast & replaceWeekdays', () => {
  const start = Timestamp.fromDate(new Date('Mon 2027-02-22 00:00:00+02:00'));
  const end = Timestamp.fromDate(new Date('Wed 2027-02-24 23:59:59+02:00'));
  const all14Keys = [
    'holy_week', 'pascha', 'nativity', 'epiphany', 'marian', 'fast', 'revival_maximus', 'revival_moses',
    'summer', 'apostles', 'nayrouz', 'kiahk', 'great_lent', 'jonah_fast',
  ];

  test('accepts jonah_fast on seasons, liturgies, seasonPreset, seasonVerses, 14-key seasonThemes, and 14-key assistant.exceptionalSeasons', async () => {
    const ed = db(EDITOR);
    const ow = db(OWNER);
    await assertSucceeds(setDoc(doc(ed, 'seasons', 'jonah'), {
      key: 'jonah_fast', nameAr: 'صوم يونان', active: true, replacesRegular: false, replaceWeekdays: [1, 2, 3],
    }));
    await assertSucceeds(setDoc(doc(ed, 'liturgies', 'l-jonah'), {
      type: 'mass', nameAr: 'قداس صوم يونان', start: '09:00', weekday: 1, seasonKey: 'jonah_fast',
    }));
    await assertSucceeds(setDoc(doc(ed, 'settings', 'features'), {
      seasonPreset: {
        seasonId: 'jonah', seasonKey: 'jonah_fast', appliedAt: start, startsAt: start, endsAt: end,
        options: ['weddingOff'], previous: { seasonActive: false, weddingBookingOff: false },
      },
    }, { merge: true }));
    await assertSucceeds(setDoc(doc(ow, 'settings', 'features'), {
      seasonVerses: [['jonah_fast', 'آية صوم يونان', 'يونان ٢: ١'].join('\u001f')],
    }, { merge: true }));
    await assertSucceeds(setDoc(doc(ed, 'settings', 'features'), {
      occasions: {
        auto: true, easter: true, resurrectionDays: 50, followSeason: true,
        schedule: Object.fromEntries(Array.from({ length: 12 }, (_, i) => [`r${i + 1}`, 'nativity|2026-12-25|2027-01-08'])),
        seasonThemes: Object.fromEntries(all14Keys.map((k) => [k, k === 'jonah_fast' ? 'fasting' : 'none'])),
      },
    }, { merge: true }));
    await assertSucceeds(setDoc(doc(ow, 'settings', 'assistant'), {
      perDay: 3, perDaySeason: 6, exceptionalSeasons: all14Keys,
    }));
  });

  test('full 14-key seasonThemes + 12 schedule slots fit one fresh setDoc (expression budget)', async () => {
    await assertSucceeds(setDoc(doc(db(EDITOR), 'settings', 'features'), {
      theme: 'goldenHour',
      occasions: {
        auto: true, easter: true, resurrectionDays: 50, followSeason: true,
        schedule: Object.fromEntries(Array.from({ length: 12 }, (_, i) => [`r${i + 1}`, 'nativity|2026-12-25|2027-01-08'])),
        seasonThemes: Object.fromEntries(all14Keys.map((k) => [k, k === 'jonah_fast' ? 'fasting' : 'none'])),
      },
    }));
  });

  test('accepts valid replaceWeekdays variants and worst-case full seasons/{id} write', async () => {
    const ed = db(EDITOR);
    const ref = doc(ed, 'seasons', 'lent');
    await assertSucceeds(setDoc(ref, {
      key: 'great_lent', nameAr: 'الصوم الكبير', active: true, replacesRegular: false, replaceWeekdays: [1, 2, 3, 4, 5],
    }));
    await assertSucceeds(updateDoc(ref, { replaceWeekdays: [1, 2, 3, 4, 5, 6, 7] }));
    await assertSucceeds(updateDoc(ref, { replaceWeekdays: [] }));
    await assertSucceeds(updateDoc(ref, { replaceWeekdays: null }));
    await assertSucceeds(setDoc(doc(ed, 'seasons', 'omitted'), {
      key: 'jonah_fast', nameAr: 'صوم يونان', active: true, replacesRegular: false,
    }));
    await assertSucceeds(setDoc(doc(ed, 'seasons', 'worst-case'), {
      key: 'great_lent', nameAr: 'ص'.repeat(300), nameEn: 'n'.repeat(300),
      startsAt: start, endsAt: end, active: true, replacesRegular: false,
      replaceWeekdays: [1, 2, 3, 4, 5, 6, 7],
      replaceDates: Array.from({ length: 10 }, (_, i) => `2027-04-${String(i + 10)}`),
      announceUpcoming: true, announceFrom: start,
      speakerAr: 'م'.repeat(200), speakerEn: 's'.repeat(200), topicAr: 'و'.repeat(300), topicEn: 't'.repeat(300),
      choirAr: 'ك'.repeat(200), choirEn: 'c'.repeat(200), venue: 'main', audience: 'general',
      attachmentUrl: 'https://drive.google.com/' + 'x'.repeat(470), attachmentLabelAr: 'ك'.repeat(80), attachmentLabelEn: 'b'.repeat(80),
      image: { source: 'url', url: 'https://img.example.org/a.jpg', alt: 'a'.repeat(200), w: 1600, h: 900 },
      imageStyle: 'banner',
    }));
  });

  test('rejects invalid replaceWeekdays, non-admin writes, unknown key invalid_fast, and >14 assistant keys', async () => {
    const ed = db(EDITOR);
    const ref = doc(ed, 'seasons', 'rw-bad');
    await assertSucceeds(setDoc(ref, { key: 'great_lent', nameAr: 'الصوم الكبير', active: true, replacesRegular: false }));
    for (const bad of [
      [0], [8], [1, 1], [1, 2, 3, 4, 5, 6, 7, 1], [1, 2, 3, 4, 5, 6, 7, 8], ['1'], [1.5], '1', [true],
    ]) {
      await assertFails(updateDoc(ref, { replaceWeekdays: bad }), JSON.stringify(bad));
    }
    for (const client of [db(null), db(STRANGER)]) {
      await assertFails(setDoc(doc(client, 'seasons', 'unauth-rw'), {
        key: 'jonah_fast', nameAr: 'صوم يونان', active: true, replacesRegular: false, replaceWeekdays: [1, 2, 3],
      }));
    }
    await assertFails(setDoc(doc(ed, 'seasons', 'bad-key'), {
      key: 'invalid_fast', nameAr: 'موسم', active: true, replacesRegular: false,
    }));
    await assertFails(setDoc(doc(db(OWNER), 'settings', 'assistant'), {
      exceptionalSeasons: [...all14Keys, 'fast'],
    }));
  });
});

// ---------------------------------------------------------------------------
// Phase 10 PR-2a: optional `staged` live-stream target inside seasonPreset.
// Lets a preset carry the live URL / end time before it is applied, without
// touching the live settings/features fields until the season starts.
describe('Phase 10 PR-2a: seasonPreset.staged live target', () => {
  const ref = () => doc(db(EDITOR), 'settings', 'features');
  const stamp = (uid = EDITOR) => ({ updatedAt: serverTimestamp(), updatedBy: `${uid}@x.test` });
  const startsAt = Timestamp.fromDate(new Date('2027-04-20T00:00:00Z'));
  const liveEndsAt = Timestamp.fromDate(new Date('2027-04-20T20:00:00Z'));
  const liveUrl = 'https://youtube.com/live/abc';
  // A legacy preset: no `staged`, and the older hideClinics option spelling.
  const legacyPreset = {
    seasonId: 'hw', seasonKey: 'holy_week', appliedAt: startsAt, startsAt, endsAt: liveEndsAt,
    options: ['replaceRegular', 'hideMeetings', 'hideClinics'],
    previous: { seasonActive: false, meetings: true, clinics: true },
  };

  test('accepts a staged live URL and end time, up to 500 URL characters', async () => {
    await assertSucceeds(setDoc(ref(), {
      theme: 'holyWeek', seasonPreset: { ...legacyPreset, staged: { liveUrl, liveEndsAt } },
    }));
    // 500 characters is the longest accepted URL (501 is refused below).
    await assertSucceeds(updateDoc(ref(), {
      seasonPreset: { ...legacyPreset, staged: { liveUrl: 'https://youtube.com/' + 'x'.repeat(480), liveEndsAt } },
    }));
  });

  test('accepts empty, null, and omitted staged so legacy presets keep working', async () => {
    await assertSucceeds(setDoc(ref(), {
      seasonPreset: { ...legacyPreset, staged: { liveUrl: '', liveEndsAt: null } },
    }));
    await assertSucceeds(updateDoc(ref(), { seasonPreset: { ...legacyPreset, staged: {} } }));
    await assertSucceeds(updateDoc(ref(), { seasonPreset: { ...legacyPreset, staged: null } }));
    await assertSucceeds(updateDoc(ref(), { seasonPreset: legacyPreset }), 'legacy preset without staged');
  });

  test('worst-case whole-doc settings/features save with a staged preset stays under 1,000 expressions', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'admins', EDITOR), {
        email: 'editor@x.test', role: 'editor', active: true,
        expiresAt: Timestamp.fromDate(new Date(Date.now() + 86_400_000)),
      });
    });
    const owner = db(OWNER);
    await assertSucceeds(setDoc(doc(owner, 'settings', 'features'), {
      ...convert(seed.settings.features), ...stamp(OWNER),
    }));
    const fullPreset = {
      ...legacyPreset,
      options: ['replaceRegular', 'hideMeetings', 'hideClinics', 'heroMotionOff', 'weddingOff', 'live', 'pdf', 'theme'],
      previous: {
        seasonActive: false, replacesRegular: false, meetings: true, clinics: true, heroMotion: true,
        weddingBookingOff: false, liveUrl: 'https://youtube.com/' + 'x'.repeat(480), liveEndsAt: null,
        attachmentUrl: 'https://drive.google.com/' + 'x'.repeat(575),
        attachmentLabelAr: 'ك'.repeat(80), attachmentLabelEn: 'b'.repeat(80), theme: 'burgundy',
      },
      staged: { liveUrl: 'https://youtube.com/' + 'x'.repeat(480), liveEndsAt },
    };
    await assertSucceeds(setDoc(ref(), {
      sections: { ...seed.settings.features.sections, meetings: false, clinics: false },
      heroMotion: false, weddingBookingOff: true, theme: 'holyWeek',
      liveUrl, liveEndsAt,
      seasonPreset: fullPreset,
      ...stamp(),
    }, { merge: true }));
  });

  test('rejects staged that is not a map', async () => {
    await assertSucceeds(setDoc(ref(), { theme: 'burgundy' }));
    for (const staged of ['bad', 123, []]) {
      await assertFails(updateDoc(ref(), { seasonPreset: { ...legacyPreset, staged } }), JSON.stringify(staged));
    }
  });

  test('rejects unknown staged keys and a liveEndsAt that is not a timestamp', async () => {
    await assertSucceeds(setDoc(ref(), { theme: 'burgundy' }));
    for (const staged of [
      { foo: true },
      { liveUrl, liveEndsAt: '2027-04-20T20:00:00Z' },
      { liveUrl, liveEndsAt: 12345 },
    ]) {
      await assertFails(updateDoc(ref(), { seasonPreset: { ...legacyPreset, staged } }), JSON.stringify(staged).slice(0, 80));
    }
  });

  test('rejects unsafe, spaced, control-character, and oversized staged live URLs', async () => {
    await assertSucceeds(setDoc(ref(), { theme: 'burgundy' }));
    for (const bad of [
      'javascript:alert(1)',
      'https://localhost?x=a.b',
      'https://localhost#a.b',
      'https://user:pass@localhost/x.y',
      'https://youtube.com/live/a b',
      'https://youtube.com/live/a\u001fb',
      'https://youtube.com/' + 'x'.repeat(481),
      123,
    ]) {
      await assertFails(updateDoc(ref(), { seasonPreset: { ...legacyPreset, staged: { liveUrl: bad, liveEndsAt } } }),
        JSON.stringify(bad).slice(0, 80));
    }
  });
});

describe('ADR-166: readings/{date} public single-doc get, no list, no client writes', () => {
  const sampleReading = {
    date: '2026-11-12',
    coptic: '3/3/1743',
    titleAr: 'تذكار رئيس الملائكة ميخائيل',
    titleEn: 'Commemoration of Archangel Michael',
    feastAr: 'تذكار رئيس الملائكة ميخائيل',
    feastEn: 'Commemoration of Archangel Michael',
    synaxariumAr: ['تذكار رئيس الملائكة ميخائيل'],
    synaxariumEn: ['Commemoration of Archangel Michael'],
    sections: [],
  };

  test('unauthenticated clients can get readings/<date> and cannot list or write', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'readings', '2026-11-12'), sampleReading);
    });
    const pub = db(null);
    const snap = await assertSucceeds(getDoc(doc(pub, 'readings', '2026-11-12')));
    assert.equal(snap.data().date, '2026-11-12');
    await assertFails(getDocs(collection(pub, 'readings')));
    await assertFails(setDoc(doc(pub, 'readings', '2026-11-13'), sampleReading));
    await assertFails(updateDoc(doc(pub, 'readings', '2026-11-12'), { titleEn: 'Tampered' }));
    await assertFails(deleteDoc(doc(pub, 'readings', '2026-11-12')));
  });

  test('authenticated clients and admins cannot list or write readings', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'readings', '2026-11-12'), sampleReading);
    });
    for (const uid of [STRANGER, EDITOR, OWNER]) {
      const client = db(uid);
      const snap = await assertSucceeds(getDoc(doc(client, 'readings', '2026-11-12')));
      assert.equal(snap.data().date, '2026-11-12');
      await assertFails(getDocs(collection(client, 'readings')));
      await assertFails(setDoc(doc(client, 'readings', '2026-11-14'), sampleReading));
      await assertFails(updateDoc(doc(client, 'readings', '2026-11-12'), { titleAr: 'x' }));
      await assertFails(deleteDoc(doc(client, 'readings', '2026-11-12')));
    }
  });
});

describe('ADR-174: validLiturgy, validSeason, and validSeasonPreset write hardening & expression budget', () => {
  const tStart = Timestamp.fromDate(new Date('2027-04-25T00:00:00Z'));
  const tEnd = Timestamp.fromDate(new Date('2027-05-01T18:00:00Z'));

  test('validLiturgy rejects empty start, start == end, missing weekday/date, and both weekday+date; allows midnight-crossing and legacy metadata edits', async () => {
    const ed = db(EDITOR);
    // Valid weekday mass & midnight-crossing vigil.
    await assertSucceeds(setDoc(doc(ed, 'liturgies', 'ok-mass'), { nameAr: 'قداس', start: '07:00', end: '09:00', weekday: 7 }));
    await assertSucceeds(setDoc(doc(ed, 'liturgies', 'ok-vigil'), { nameAr: 'تسبحة', start: '23:00', end: '01:00', date: tStart }));

    // Reject empty start, equal start/end, missing day, and both weekday + date.
    await assertFails(setDoc(doc(ed, 'liturgies', 'bad-empty-start'), { nameAr: 'قداس', start: '', weekday: 7 }));
    await assertFails(setDoc(doc(ed, 'liturgies', 'bad-same-end'), { nameAr: 'قداس', start: '07:00', end: '07:00', weekday: 7 }));
    await assertFails(setDoc(doc(ed, 'liturgies', 'bad-no-day'), { nameAr: 'قداس', start: '07:00' }));
    await assertFails(setDoc(doc(ed, 'liturgies', 'bad-both-days'), { nameAr: 'قداس', start: '07:00', weekday: 7, date: tStart }));

    // Legacy doc with both weekday and date: unrelated metadata edit succeeds, day edit fails unless clearing one.
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'liturgies', 'legacy-both'), {
        nameAr: 'قداس قديم', start: '07:00', end: '09:00', weekday: 7, date: tStart, visible: true,
      });
    });
    await assertSucceeds(updateDoc(doc(ed, 'liturgies', 'legacy-both'), { visible: false }));
    await assertFails(updateDoc(doc(ed, 'liturgies', 'legacy-both'), { weekday: 6 }));
    await assertSucceeds(updateDoc(doc(ed, 'liturgies', 'legacy-both'), { date: null }));
    const legacySnap = await assertSucceeds(getDoc(doc(ed, 'liturgies', 'legacy-both')));
    assert.equal(legacySnap.data().date, null);
  });

  test('validSeason and validSeasonPreset reject inverted or equal startsAt/endsAt timestamps', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'seasons', 'ok-s'), { key: 'holy_week', nameAr: 'أسبوع الآلام', startsAt: tStart, endsAt: tEnd }));
    const seasonSnap = await assertSucceeds(getDoc(doc(ed, 'seasons', 'ok-s')));
    assert.equal(seasonSnap.data().key, 'holy_week');
    await assertSucceeds(setDoc(doc(ed, 'seasons', 'open-s'), { key: 'holy_week', nameAr: 'مفتوح', startsAt: tStart, endsAt: null }));
    await assertFails(setDoc(doc(ed, 'seasons', 'eq-s'), { key: 'holy_week', nameAr: 'مساوي', startsAt: tStart, endsAt: tStart }));
    await assertFails(setDoc(doc(ed, 'seasons', 'inv-s'), { key: 'holy_week', nameAr: 'معكوس', startsAt: tEnd, endsAt: tStart }));

    const basePreset = {
      seasonId: 'hw', seasonKey: 'holy_week', appliedAt: tStart,
      options: ['theme'], previous: { theme: 'goldenHour' },
    };
    await assertSucceeds(setDoc(doc(ed, 'settings', 'features'), {
      seasonPreset: { ...basePreset, startsAt: tStart, endsAt: tEnd },
    }, { merge: true }));
    await assertFails(setDoc(doc(ed, 'settings', 'features'), {
      seasonPreset: { ...basePreset, startsAt: tStart, endsAt: tStart },
    }, { merge: true }));
    await assertFails(setDoc(doc(ed, 'settings', 'features'), {
      seasonPreset: { ...basePreset, startsAt: tEnd, endsAt: tStart },
    }, { merge: true }));
  });

  test('worst-case full-document liturgy create stays under 1,000 expressions', async () => {
    const ed = db(EDITOR);
    await assertSucceeds(setDoc(doc(ed, 'liturgies', 'worst-case-liturgy'), {
      type: 'mass',
      nameAr: 'ق'.repeat(300),
      nameEn: 'm'.repeat(300),
      weekday: 5,
      date: null,
      start: '07:00',
      end: '09:30',
      placeAr: 'ك'.repeat(300),
      placeEn: 'p'.repeat(300),
      audienceAr: 'ش'.repeat(300),
      audienceEn: 'a'.repeat(300),
      seasonKey: 'holy_week',
      replacesDay: true,
      validFrom: tStart,
      validUntil: tEnd,
      speakerAr: 'م'.repeat(200),
      speakerEn: 's'.repeat(200),
      topicAr: 'و'.repeat(300),
      topicEn: 't'.repeat(300),
      choirAr: 'ك'.repeat(200),
      choirEn: 'c'.repeat(200),
      venue: 'main',
      audience: 'general',
      attachmentUrl: 'https://drive.google.com/' + 'x'.repeat(470),
      attachmentLabelAr: 'ك'.repeat(80),
      attachmentLabelEn: 'b'.repeat(80),
      visible: true,
      sample: false,
      order: 10,
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }));
    const liturgySnap = await assertSucceeds(getDoc(doc(ed, 'liturgies', 'worst-case-liturgy')));
    assert.equal(liturgySnap.data().weekday, 5);
  });
});

describe('ADR-198: key-level editor access on settings/assistant', () => {
  const stamp = (uid) => ({ updatedAt: serverTimestamp(), updatedBy: `${uid}@x.test` });
  const editorTextFields = {
    instructions: 'أجب بلطف واختصار.',
    topics: 'مواعيد القداسات\nالاجتماعات',
    refusalAr: 'نعتذر، هذا السؤال خارج نطاق الكنيسة.',
    refusalEn: 'Sorry, this question is outside church scope.',
    welcomeAr: 'أهلاً بك في مساعد الكنيسة.',
    welcomeEn: 'Welcome to the church assistant.',
    suggestionsAr: 'ما مواعيد القداسات؟',
    suggestionsEn: 'What are the mass times?',
    showSuggestions: true,
    faithReplyAr: 'يمكنك مراجعة المصادر الكنسية.',
    faithReplyEn: 'Please check church sources.',
    mentionUnconfirmed: false,
  };
  const ownerFields = {
    model: 'gemini-3.1-flash-lite',
    sourceDomains: 'st-takla.org',
    maxChars: 500,
    perMinute: 4,
    perDay: 3,
    perDaySeason: 6,
    exceptionalSeasons: ['holy_week', 'pascha'],
    perSession: 20,
  };
  const assistantRev = (uid, overrides = {}) =>
    buildAdminRev(uid, 'settings', 'assistant', { welcomeAr: 'ترحيب قديم' }, overrides);

  test('editor can create and update text/prompt/suggestion keys while owner-only keys stay untouched', async () => {
    const edRef = doc(db(EDITOR), 'settings', 'assistant');
    const ownRef = doc(db(OWNER), 'settings', 'assistant');

    await assertSucceeds(setDoc(edRef, { ...editorTextFields, ...stamp(EDITOR) }));
    const created = await assertSucceeds(getDoc(edRef));
    assert.equal(created.data().welcomeAr, editorTextFields.welcomeAr);
    assert.equal(created.data().showSuggestions, true);

    await assertSucceeds(setDoc(ownRef, { ...ownerFields, ...editorTextFields, ...stamp(OWNER) }));
    await assertSucceeds(updateDoc(edRef, { welcomeAr: 'ترحيب محدّث', mentionUnconfirmed: true, ...stamp(EDITOR) }));
    await assertSucceeds(setDoc(edRef, { instructions: 'تعليمات جديدة', ...stamp(EDITOR) }, { merge: true }));
    await assertSucceeds(setDoc(edRef, {
      ...ownerFields, ...editorTextFields, welcomeEn: 'Updated welcome', ...stamp(EDITOR),
    }));

    const after = await assertSucceeds(getDoc(edRef));
    assert.equal(after.data().welcomeEn, 'Updated welcome');
    assert.equal(after.data().model, ownerFields.model);
    assert.equal(after.data().perDay, ownerFields.perDay);
  });

  test('editor cannot create, modify, add, or delete any owner-only assistant key', async () => {
    const edRef = doc(db(EDITOR), 'settings', 'assistant');
    const ownRef = doc(db(OWNER), 'settings', 'assistant');
    const ownerCreateCases = [
      { model: 'gemini-3.1-flash-lite' }, { model: '' },
      { sourceDomains: 'st-takla.org' }, { sourceDomains: '' },
      { maxChars: 500 }, { maxChars: null },
      { perMinute: 4 }, { perDay: 3 }, { perDaySeason: 6 },
      { exceptionalSeasons: ['holy_week'] }, { exceptionalSeasons: [] },
      { perSession: 20 },
    ];
    for (const payload of ownerCreateCases) {
      await assertFails(setDoc(edRef, { ...payload, ...stamp(EDITOR) }), JSON.stringify(payload));
    }

    await assertSucceeds(setDoc(edRef, { welcomeAr: 'أهلاً', ...stamp(EDITOR) }));
    await assertFails(updateDoc(edRef, { perDay: 5, ...stamp(EDITOR) }));

    await assertSucceeds(setDoc(ownRef, { ...ownerFields, ...editorTextFields, ...stamp(OWNER) }));
    const ownerUpdateCases = [
      { model: 'gemini-3.5-flash-lite' }, { sourceDomains: 'example.org' },
      { maxChars: 600 }, { perMinute: 5 }, { perDay: 4 }, { perDaySeason: 8 },
      { exceptionalSeasons: ['nativity'] }, { perSession: 30 },
      { welcomeAr: 'تعديل', model: '' }, { model: deleteField() },
    ];
    for (const payload of ownerUpdateCases) {
      await assertFails(updateDoc(edRef, { ...payload, ...stamp(EDITOR) }), JSON.stringify(payload));
    }
    await assertFails(setDoc(edRef, { ...editorTextFields, ...stamp(EDITOR) }));
  });

  test('editor writes still validate fields/keys; inactive/expired admins and deletes stay denied', async () => {
    const edRef = doc(db(EDITOR), 'settings', 'assistant');
    const badPayloads = [
      { quota: 10 }, { allowedDomains: 'st-takla.org' },
      { instructions: 'x'.repeat(4001) }, { showSuggestions: 'yes' },
      { mentionUnconfirmed: 1 }, { welcomeAr: 'أهلاً', updatedBy: 'spoof@x.test' },
    ];
    for (const bad of badPayloads) {
      await assertFails(setDoc(edRef, bad), JSON.stringify(bad).slice(0, 60));
    }

    await env.withSecurityRulesDisabled(async (ctx) => {
      const f = ctx.firestore();
      await setDoc(doc(f, 'admins', 'inactive-ed'), { email: 'inactive-ed@x.test', role: 'editor', active: false });
      await setDoc(doc(f, 'admins', 'expired-ed'), {
        email: 'expired-ed@x.test', role: 'editor', expiresAt: Timestamp.fromMillis(Date.now() - 60_000),
      });
    });
    await assertFails(setDoc(doc(db('inactive-ed'), 'settings', 'assistant'), { welcomeAr: 'لا' }));
    await assertFails(setDoc(doc(db('expired-ed'), 'settings', 'assistant'), { welcomeAr: 'لا' }));
    await assertFails(setDoc(doc(db(STRANGER), 'settings', 'assistant'), { welcomeAr: 'لا' }));
    await assertFails(setDoc(doc(db(null), 'settings', 'assistant'), { welcomeAr: 'لا' }));
    await assertSucceeds(setDoc(edRef, { welcomeAr: 'نعم', ...stamp(EDITOR) }));
    await assertFails(deleteDoc(edRef));
    await assertFails(deleteDoc(doc(db(OWNER), 'settings', 'assistant')));
  });

  test('owner worst-case full-document assistant write stays under 1,000 expressions', async () => {
    const ownRef = doc(db(OWNER), 'settings', 'assistant');
    const allSeasons = [
      'holy_week', 'pascha', 'nativity', 'epiphany', 'marian', 'fast', 'revival_maximus',
      'revival_moses', 'summer', 'apostles', 'nayrouz', 'kiahk', 'great_lent', 'jonah_fast',
    ];
    const threeLinesAr = `${'س'.repeat(98)}\n${'س'.repeat(98)}\n${'س'.repeat(98)}`;
    const threeLinesEn = `${'q'.repeat(98)}\n${'q'.repeat(98)}\n${'q'.repeat(98)}`;
    await assertSucceeds(setDoc(ownRef, {
      model: 'gemini-3.1-flash-lite',
      instructions: 'ت'.repeat(4000),
      topics: 'م'.repeat(2000),
      refusalAr: 'ع'.repeat(500), refusalEn: 'r'.repeat(500),
      welcomeAr: 'أ'.repeat(500), welcomeEn: 'w'.repeat(500),
      suggestionsAr: threeLinesAr, suggestionsEn: threeLinesEn,
      showSuggestions: true,
      faithReplyAr: 'د'.repeat(300), faithReplyEn: 'f'.repeat(300),
      sourceDomains: 'st-takla.org, copticchurch.net, sub.example.org',
      mentionUnconfirmed: true,
      maxChars: 1000, perMinute: 20, perDay: 99, perDaySeason: 100,
      exceptionalSeasons: allSeasons,
      perSession: 200,
      ...stamp(OWNER),
    }));
    const snap = await assertSucceeds(getDoc(ownRef));
    assert.equal(snap.data().exceptionalSeasons.length, 14);
    assert.equal(snap.data().maxChars, 1000);
    assert.equal(snap.data().perDay, 99);
    assert.equal(snap.data().perDaySeason, 100);
  });

  test('admin_revisions/settings__assistant allows editor-key revisions and blocks owner-key revisions', async () => {
    const edRevRef = doc(db(EDITOR), 'admin_revisions', 'settings__assistant');
    const ownRevRef = doc(db(OWNER), 'admin_revisions', 'settings__assistant');

    await assertSucceeds(setDoc(edRevRef, assistantRev(EDITOR)));
    await assertSucceeds(updateDoc(edRevRef, { pendingPreRevert: { welcomeAr: 'ترحيب حالي' } }));
    await assertSucceeds(deleteDoc(edRevRef));

    const blocked = [
      assistantRev(EDITOR, { previous: { model: 'gemini-3.1-flash-lite' } }),
      assistantRev(EDITOR, { previous: { welcomeAr: 'أ' }, removedKeys: ['sourceDomains'] }),
      assistantRev(EDITOR, { previous: { welcomeAr: 'أ' }, pendingPreRevert: { exceptionalSeasons: [] } }),
    ];
    for (const payload of blocked) {
      await assertFails(setDoc(edRevRef, payload), JSON.stringify(payload.previous));
    }

    await assertSucceeds(setDoc(ownRevRef, assistantRev(OWNER, { previous: { perDay: 3 }, ownerOnly: true })));
    await assertFails(setDoc(edRevRef, assistantRev(EDITOR)));
    await assertFails(deleteDoc(edRevRef));
    await assertSucceeds(deleteDoc(ownRevRef));
  });
});

describe('P18-2 (ADR-211): booking subtype retirement & public internal link validation', () => {
  const encCat = (c) => [
    c.kind,
    c.on ? '1' : '0',
    c.anon ? '1' : '0',
    String(c.order),
    c.labelAr,
    c.labelEn,
    (c.subtypes || []).join('\u001e'),
  ].join('\u001f');

  const encBlock = (b = {}) => [
    b.type ?? 'button',
    b.textAr ?? 'اقرأ المزيد',
    b.textEn ?? 'Learn more',
    b.url ?? '/mass-schedule',
    b.account ?? '',
    b.instapay ?? '',
    b.wallet ?? '',
  ].join('\u001f');

  const stamp = (uid) => ({ updatedAt: serverTimestamp(), updatedBy: `${uid}@x.test` });

  test('settings/contact: worst-case 12 categories + 64 retiredSubtypes fits 1,000-expr budget and enforces grow-only rules', async () => {
    const ref = doc(db(OWNER), 'settings', 'contact');
    const twelveCats = Object.fromEntries(Array.from({ length: 12 }, (_, i) => [`c${i + 1}`, encCat({
      labelAr: 'ن'.repeat(80),
      labelEn: 'e'.repeat(80),
      kind: 'booking',
      on: true,
      anon: false,
      order: (i + 1) * 10,
      subtypes: Array.from({ length: 8 }, (_, j) => `type${j + 1}|${'ع'.repeat(60)}|${'e'.repeat(60)}`),
    })]));
    const sixtyFourRetired = Array.from({ length: 64 }, (_, i) => `retired_${i + 1}`);

    // Initial worst-case create with 12 full categories + 64 retiredSubtypes.
    await assertSucceeds(setDoc(ref, {
      categories: twelveCats,
      retiredSubtypes: sixtyFourRetired,
      ...stamp(OWNER),
    }));
    const worstSnap = await assertSucceeds(getDoc(ref));
    assert.equal(worstSnap.data().retiredSubtypes.length, 64);

    // Reset to a smaller retired list in admin-disabled setup to test monotonic growth.
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'settings', 'contact'), {
        categories: { c1: twelveCats.c1 },
        retiredSubtypes: ['type1', 'wedding'],
      });
    });

    // Growing retiredSubtypes succeeds.
    await assertSucceeds(setDoc(ref, {
      categories: { c1: twelveCats.c1 },
      retiredSubtypes: ['type1', 'wedding', 'type2'],
      ...stamp(OWNER),
    }));
    const grownSnap = await assertSucceeds(getDoc(ref));
    assert.deepEqual(grownSnap.data().retiredSubtypes, ['type1', 'wedding', 'type2']);

    // Shrinking or omitting previously retired keys fails.
    await assertFails(setDoc(ref, { categories: { c1: twelveCats.c1 }, retiredSubtypes: ['type1'] }));
    await assertFails(setDoc(ref, { categories: { c1: twelveCats.c1 } }));

    // Invalid shapes, duplicates, bad keys, >64 entries, and non-list values fail.
    for (const badRetired of [
      null,
      'type1',
      { type1: true },
      ['type1', 'wedding', 'type2', 'type2'],
      ['type1', 'wedding', 'type2', 'BadKey'],
      ['type1', 'wedding', 'type2', ''],
      ['type1', 'wedding', 'type2', 'a'.repeat(31)],
      ['type1', 'wedding', 'type2', 'bad\u001fkey'],
      ['type1', 'wedding', 'type2', ...Array.from({ length: 62 }, (_, i) => `k${i}`)],
    ]) {
      await assertFails(
        setDoc(ref, { categories: { c1: twelveCats.c1 }, retiredSubtypes: badRetired }),
        `bad retiredSubtypes: ${JSON.stringify(badRetired)?.slice(0, 60)}`,
      );
    }
  });

  test('bannerLink, alert.link, and pages.blocks accept recognized public routes and reject dead/admin/unknown paths', async () => {
    const ed = db(EDITOR);
    const featRef = doc(ed, 'settings', 'features');
    const alertRef = doc(ed, 'alerts', 'p18-2-link');
    const pageRef = doc(ed, 'pages', 'p18-2-links');

    const validLinks = [
      '',
      '/',
      '/mass-schedule',
      '/mass-schedule/?day=1#top',
      '/activities',
      '/priests',
      '/notices',
      '/donations',
      '/readings/2026-12-15',
      '/church-education/m1',
      '/about/priests/p1',
      '/page/donations',
      '/section/youth-trips/',
      'https://example.org/post?a=1',
    ];
    for (const link of validLinks) {
      await assertSucceeds(setDoc(featRef, { bannerLink: link, ...stamp(EDITOR) }, { merge: true }), `banner ${link}`);
      await assertSucceeds(setDoc(alertRef, { titleAr: 'تنويه', link, ...stamp(EDITOR) }), `alert ${link}`);
      await assertSucceeds(setDoc(pageRef, {
        slug: 'p18-2-links',
        titleAr: 'صفحة روابط',
        blocks: [encBlock({ type: 'button', url: link })],
        ...stamp(EDITOR),
      }), `block ${link}`);
    }

    const rejectedLinks = [
      '/clinics',
      '/clinics/c1',
      '/admin',
      '/admin/settings',
      '/unknown-route',
      '/page',
      '/page/',
      '/page/Bad_Slug',
      '/page/a/b',
      '/section',
      '/section/',
      '/section/a/b',
      '/readings/not-a-date',
      '//evil.example',
      'javascript:alert(1)',
    ];
    for (const link of rejectedLinks) {
      await assertFails(setDoc(featRef, { bannerLink: link }, { merge: true }), `reject banner ${link}`);
      await assertFails(setDoc(alertRef, { titleAr: 'تنويه', link }), `reject alert ${link}`);
      await assertFails(setDoc(pageRef, {
        slug: 'p18-2-links',
        titleAr: 'صفحة روابط',
        blocks: [encBlock({ type: 'link', url: link })],
      }), `reject block ${link}`);
    }

    // Worst-case 20-block page with tightened public internal link regex still fits 1,000-expr budget.
    const twentyBlocks = Array.from({ length: 20 }, (_, i) => encBlock({
      type: i % 2 === 0 ? 'button' : 'link',
      textAr: 'ن'.repeat(4000),
      textEn: 'e'.repeat(4000),
      url: i % 2 === 0 ? '/page/donations?lang=en' : '/church-education/m1',
    }));
    await assertSucceeds(setDoc(pageRef, {
      slug: 'p18-2-links',
      titleAr: 'صفحة روابط',
      blocks: twentyBlocks,
      ...stamp(EDITOR),
    }));
    const pageSnap = await assertSucceeds(getDoc(pageRef));
    assert.equal(pageSnap.data().blocks.length, 20);
  });

  test('validAlert allows unrelated updates when legacy link is unchanged, but rejects changing link to invalid path', async () => {
    const ed = db(EDITOR);
    const legacyRef = doc(ed, 'alerts', 'p18-2-legacy-link');
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'alerts', 'p18-2-legacy-link'), {
        titleAr: 'تنويه قديم',
        active: true,
        link: '/unknown',
      });
    });

    // Hiding or editing title without changing legacy link succeeds.
    await assertSucceeds(updateDoc(legacyRef, { active: false, ...stamp(EDITOR) }));
    const updatedSnap = await assertSucceeds(getDoc(legacyRef));
    assert.equal(updatedSnap.data().active, false);
    assert.equal(updatedSnap.data().link, '/unknown');

    // Changing link to an invalid path fails; creating a new alert with /unknown also fails.
    await assertFails(updateDoc(legacyRef, { link: '/clinics', ...stamp(EDITOR) }));
    await assertFails(setDoc(doc(ed, 'alerts', 'p18-2-new-unknown'), {
      titleAr: 'تنويه جديد',
      link: '/unknown',
      ...stamp(EDITOR),
    }));

    // Updating link to a valid canonical path succeeds, and changing it back to /unknown fails.
    await assertSucceeds(updateDoc(legacyRef, { link: '/mass-schedule', ...stamp(EDITOR) }));
    const fixedSnap = await assertSucceeds(getDoc(legacyRef));
    assert.equal(fixedSnap.data().link, '/mass-schedule');
    await assertFails(updateDoc(legacyRef, { link: '/unknown', ...stamp(EDITOR) }));
  });
});

describe('P18-5a (ADR-216): strict settings/assistant validation', () => {
  const stamp = (uid) => ({ updatedAt: serverTimestamp(), updatedBy: `${uid}@x.test` });

  test('rejects retired Gemini 1.x / 2.x models and allows empty or non-retired models', async () => {
    const ownRef = doc(db(OWNER), 'settings', 'assistant');
    const retired = [
      'gemini-1.5-flash', 'gemini-1.5-pro', 'gemini-2.0-flash',
      'gemini-2.5-flash', 'gemini-1-pro', 'gemini-2-flash',
    ];
    for (const model of retired) {
      await assertFails(setDoc(ownRef, { model, ...stamp(OWNER) }), model);
    }

    const allowed = ['', 'gemini-3.1-flash-lite', 'gemini-3.5-flash-lite', 'gemini-10-flash'];
    for (const model of allowed) {
      await assertSucceeds(setDoc(ownRef, { model, ...stamp(OWNER) }), model);
    }

    // Updating an existing valid doc to a retired model is also rejected.
    await assertFails(updateDoc(ownRef, { model: 'gemini-2.0-flash', ...stamp(OWNER) }));
    const snap = await assertSucceeds(getDoc(ownRef));
    assert.equal(snap.data().model, 'gemini-10-flash');
  });

  test('rejects dotless or malformed sourceDomains and allows valid dotted hostnames', async () => {
    const ownRef = doc(db(OWNER), 'settings', 'assistant');
    const invalid = [
      'sttakla', 'st-takla.org, foo', '-bad.org', 'bad-.org', 'a..b.org',
      ',', '.', 'St-Takla.org', 'st-takla.org/path', 'st-takla.org,', ',st-takla.org',
      'st-takla.org,,example.org',
    ];
    for (const sourceDomains of invalid) {
      await assertFails(setDoc(ownRef, { sourceDomains, ...stamp(OWNER) }), sourceDomains);
    }

    const valid = [
      '', 'st-takla.org', 'st-takla.org, copticchurch.net',
      'st-takla.org,copticchurch.net', 'st-takla.org copticchurch.net', 'sub.example.org',
    ];
    for (const sourceDomains of valid) {
      await assertSucceeds(setDoc(ownRef, { sourceDomains, ...stamp(OWNER) }), sourceDomains);
    }
    const snap = await assertSucceeds(getDoc(ownRef));
    assert.equal(snap.data().sourceDomains, 'sub.example.org');
  });

  test('rejects perDaySeason <= perDay (including default perDay = 3) and allows valid pairs', async () => {
    const ownRef = doc(db(OWNER), 'settings', 'assistant');
    const invalidPairs = [
      { perDay: 5, perDaySeason: 5 },
      { perDay: 10, perDaySeason: 6 },
      { perDay: 100, perDaySeason: 100 },
      { perDay: null, perDaySeason: 3 },
      { perDaySeason: 3 },
    ];
    for (const pair of invalidPairs) {
      await assertFails(setDoc(ownRef, { ...pair, ...stamp(OWNER) }), JSON.stringify(pair));
    }

    const validPairs = [
      { perDay: 3, perDaySeason: 6 },
      { perDay: 99, perDaySeason: 100 },
      { perDay: 10, perDaySeason: null },
      { perDay: null, perDaySeason: 4 },
      { perDaySeason: 4 },
    ];
    for (const pair of validPairs) {
      await assertSucceeds(setDoc(ownRef, { ...pair, ...stamp(OWNER) }), JSON.stringify(pair));
    }

    // Raising perDay to >= existing perDaySeason is rejected on update.
    await assertSucceeds(setDoc(ownRef, { perDay: 3, perDaySeason: 6, ...stamp(OWNER) }));
    await assertFails(updateDoc(ownRef, { perDay: 6, ...stamp(OWNER) }));
    await assertFails(updateDoc(ownRef, { perDay: 10, ...stamp(OWNER) }));
    await assertSucceeds(updateDoc(ownRef, { perDay: 5, ...stamp(OWNER) }));
    await assertSucceeds(updateDoc(ownRef, { perDay: 10, perDaySeason: null, ...stamp(OWNER) }));
    const snap = await assertSucceeds(getDoc(ownRef));
    assert.equal(snap.data().perDay, 10);
    assert.equal(snap.data().perDaySeason, null);
  });

  test('rejects more than 3 non-empty suggestion lines in suggestionsAr and suggestionsEn', async () => {
    const edRef = doc(db(EDITOR), 'settings', 'assistant');
    const validSuggestions = [
      '',
      '   \n  \r\n\t ',
      'ما مواعيد القداسات؟',
      'سؤال ١\nسؤال ٢',
      'سؤال ١\nسؤال ٢\nسؤال ٣',
      '\n  سؤال ١  \n\n  سؤال ٢ \r\n\r\n سؤال ٣ \n\n',
    ];
    for (const s of validSuggestions) {
      await assertSucceeds(setDoc(edRef, { suggestionsAr: s, suggestionsEn: s, ...stamp(EDITOR) }), JSON.stringify(s));
    }

    const invalidSuggestions = [
      'سؤال ١\nسؤال ٢\nسؤال ٣\nسؤال ٤',
      'Q1\n\nQ2\n\nQ3\n\nQ4',
      '  \nQ1\r\nQ2\r\nQ3\r\nQ4\n',
    ];
    for (const s of invalidSuggestions) {
      await assertFails(setDoc(edRef, { suggestionsAr: s, ...stamp(EDITOR) }), `ar:${JSON.stringify(s)}`);
      await assertFails(setDoc(edRef, { suggestionsEn: s, ...stamp(EDITOR) }), `en:${JSON.stringify(s)}`);
    }
    const snap = await assertSucceeds(getDoc(edRef));
    assert.equal(snap.data().suggestionsAr, validSuggestions.at(-1));
    assert.equal(snap.data().suggestionsEn, validSuggestions.at(-1));
  });

  test('preserves legacy-doc compatibility for editors while blocking invalid writes by owners', async () => {
    const edRef = doc(db(EDITOR), 'settings', 'assistant');
    const ownRef = doc(db(OWNER), 'settings', 'assistant');

    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'settings', 'assistant'), {
        model: 'gemini-2.0-flash',
        sourceDomains: 'sttakla',
        perDay: 10,
        perDaySeason: 6,
        suggestionsAr: 'س1\nس2\nس3\nس4',
        welcomeAr: 'ترحيب قديم',
      });
    });

    // Editor updating copy key on legacy doc succeeds without touching invalid legacy keys.
    await assertSucceeds(updateDoc(edRef, { welcomeAr: 'ترحيب جديد', ...stamp(EDITOR) }));
    const after = await assertSucceeds(getDoc(edRef));
    assert.equal(after.data().welcomeAr, 'ترحيب جديد');
    assert.equal(after.data().model, 'gemini-2.0-flash');

    // Owner attempting to write invalid values is still rejected.
    await assertFails(updateDoc(ownRef, { model: 'gemini-2.5-flash', ...stamp(OWNER) }));
    await assertFails(updateDoc(ownRef, { sourceDomains: 'badtoken', ...stamp(OWNER) }));
    await assertFails(updateDoc(ownRef, { perDay: 10, perDaySeason: 8, ...stamp(OWNER) }));
    await assertFails(updateDoc(edRef, { suggestionsAr: 'س1\nس2\nس3\nس4\nس5', ...stamp(EDITOR) }));
  });
});

describe('donations/{id} (owner-only management, public published reads)', () => {
  const pastTs = () => Timestamp.fromMillis(Date.now() - 86_400_000);
  const setAdmin = (uid, data) => env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'admins', uid), data);
  });

  const method = ({
    type = 'bank',
    labelAr = 'حساب الكنيسة',
    labelEn = 'Church Account',
    value = 'ACC-PLACEHOLDER',
    iban = 'EG00000000000000000000000000',
    notesAr = 'ملاحظة',
    notesEn = 'Note',
  } = {}) => [type, labelAr, labelEn, value, iban, notesAr, notesEn].join('\u001f');

  const donation = (overrides = {}) => ({
    titleAr: 'تبرعات عامة للكنيسة',
    titleEn: 'General Church Donations',
    descAr: 'وصف الفئة',
    descEn: 'Category description',
    warningAr: 'تحذير رسمي',
    warningEn: 'Official warning',
    methods: [method()],
    visible: true,
    order: 1,
    deletedAt: null,
    updatedAt: serverTimestamp(),
    updatedBy: `${OWNER}@x.test`,
    ...overrides,
  });

  test('public and editor can read only published donations; hidden, deleted, unfiltered list, and all writes by non-owner fail', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const f = ctx.firestore();
      await setDoc(doc(f, 'donations', 'pub'), donation({ titleAr: 'عام' }));
      await setDoc(doc(f, 'donations', 'hid'), donation({ titleAr: 'مخفي', visible: false }));
      await setDoc(doc(f, 'donations', 'del'), donation({ titleAr: 'محذوف', deletedAt: Timestamp.now() }));
    });

    const anon = db(null);
    const nonAdmin = db('someone-else');
    const ed = db(EDITOR);
    const own = db(OWNER);

    // Published reads succeed for public, non-admin, editor, owner
    for (const reader of [anon, nonAdmin, ed, own]) {
      await assertSucceeds(getDoc(doc(reader, 'donations', 'pub')));
      await assertSucceeds(
        getDocs(query(collection(reader, 'donations'), where('visible', '==', true), where('deletedAt', '==', null))),
      );
    }

    // Hidden, deleted, unfiltered reads, and all writes fail for public, non-admin, and regular editor
    for (const actor of [anon, nonAdmin, ed]) {
      await assertFails(getDoc(doc(actor, 'donations', 'hid')));
      await assertFails(getDoc(doc(actor, 'donations', 'del')));
      await assertFails(getDocs(collection(actor, 'donations')));
      await assertFails(setDoc(doc(actor, 'donations', 'new-cat'), donation({ updatedBy: 'x@x.test' })));
      await assertFails(updateDoc(doc(actor, 'donations', 'pub'), { titleAr: 'تعديل' }));
      await assertFails(deleteDoc(doc(actor, 'donations', 'pub')));
    }

    // Regular editor cannot read, list unfiltered, write, or delete admin_revisions for donations
    await assertSucceeds(
      setDoc(doc(own, 'admin_revisions', 'donations__pub'), {
        collection: 'donations',
        docId: 'pub',
        docPath: 'donations/pub',
        previous: { titleAr: 'سري' },
        removedKeys: [],
        ownerOnly: true,
        savedAt: serverTimestamp(),
        savedBy: `${OWNER}@x.test`,
      }),
    );
    await assertFails(getDoc(doc(ed, 'admin_revisions', 'donations__pub')));
    await assertFails(getDocs(collection(ed, 'admin_revisions')));
    await assertFails(deleteDoc(doc(ed, 'admin_revisions', 'donations__pub')));
    await assertFails(
      setDoc(doc(ed, 'admin_revisions', 'donations__pub'), {
        collection: 'donations',
        docId: 'pub',
        docPath: 'donations/pub',
        previous: { titleAr: 'قديم' },
        savedAt: serverTimestamp(),
        savedBy: `${EDITOR}@x.test`,
      }),
    );

    // Existing pages doc with slug == 'donations' cannot be modified, renamed, or deleted by editor
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'pages', 'donations'), {
        slug: 'donations',
        titleAr: 'التبرعات',
        visible: true,
        order: 1,
        deletedAt: null,
        updatedAt: serverTimestamp(),
        updatedBy: `${OWNER}@x.test`,
      });
    });
    await assertFails(updateDoc(doc(ed, 'pages', 'donations'), { visible: false }));
    await assertFails(updateDoc(doc(ed, 'pages', 'donations'), { blocks: [] }));
    await assertFails(updateDoc(doc(ed, 'pages', 'donations'), { slug: 'moved' }));
    await assertFails(deleteDoc(doc(ed, 'pages', 'donations')));
    await assertSucceeds(updateDoc(doc(own, 'pages', 'donations'), { visible: false }));
    await assertSucceeds(deleteDoc(doc(own, 'pages', 'donations')));

    // Non-reserved page containing a donation block locks all fields from editors except
    // reorder metadata (order, updatedAt, updatedBy).
    await env.withSecurityRulesDisabled(async (ctx) => {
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
      order: 20,
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }));
    await assertFails(updateDoc(doc(ed, 'pages', 'custom-support'), { deletedAt: Timestamp.now() }));
    await assertFails(updateDoc(doc(ed, 'pages', 'custom-support'), { visible: false }));
    await assertFails(updateDoc(doc(ed, 'pages', 'custom-support'), { slug: 'moved' }));
    await assertFails(updateDoc(doc(ed, 'pages', 'custom-support'), { blocks: [] }));
    await assertFails(updateDoc(doc(ed, 'pages', 'custom-support'), { blocks: null }));
    await assertFails(deleteDoc(doc(ed, 'pages', 'custom-support')));
    await assertSucceeds(updateDoc(doc(own, 'pages', 'custom-support'), { blocks: [] }));
    await assertSucceeds(deleteDoc(doc(own, 'pages', 'custom-support')));

    // Editor can list filtered admin_revisions excluding donations, but cannot write pages__donations revision
    await assertSucceeds(
      setDoc(doc(ed, 'admin_revisions', 'alerts__a1'), {
        collection: 'alerts',
        docId: 'a1',
        docPath: 'alerts/a1',
        previous: { titleAr: 'قديم' },
        savedAt: serverTimestamp(),
        savedBy: `${EDITOR}@x.test`,
      }),
    );
    await assertSucceeds(
      getDocs(query(collection(ed, 'admin_revisions'), where('collection', '!=', 'donations'))),
    );
    await assertFails(
      setDoc(doc(ed, 'admin_revisions', 'pages__donations'), {
        collection: 'pages',
        docId: 'donations',
        docPath: 'pages/donations',
        previous: { titleAr: 'التبرعات' },
        savedAt: serverTimestamp(),
        savedBy: `${EDITOR}@x.test`,
      }),
    );

    // Stopped or expired owner cannot read hidden docs or write donations
    await setAdmin(OWNER, { email: `${OWNER}@x.test`, role: 'owner', active: false });
    await assertFails(getDoc(doc(own, 'donations', 'hid')));
    await assertFails(setDoc(doc(own, 'donations', 'stopped'), donation()));

    await setAdmin(OWNER, { email: `${OWNER}@x.test`, role: 'owner', active: true, expiresAt: pastTs() });
    await assertFails(getDoc(doc(own, 'donations', 'hid')));
    await assertFails(updateDoc(doc(own, 'donations', 'pub'), { titleAr: 'منتهي' }));
  });

  test('owner can list all, read hidden/deleted, and write worst-case 12-method doc under 1,000 expressions; invalid payloads fail', async () => {
    const own = db(OWNER);

    const maxMethod = method({
      type: 'bank',
      labelAr: 'أ'.repeat(120),
      labelEn: 'a'.repeat(120),
      value: '1'.repeat(160),
      iban: 'E'.repeat(40),
      notesAr: 'ن'.repeat(500),
      notesEn: 'n'.repeat(500),
    });
    const worstCase = donation({
      titleAr: 'ع'.repeat(200),
      titleEn: 'T'.repeat(200),
      descAr: 'و'.repeat(1000),
      descEn: 'D'.repeat(1000),
      warningAr: 'ت'.repeat(500),
      warningEn: 'W'.repeat(500),
      image: { source: 'inline', mediaId: 'don-img-1', alt: 'صورة', w: 800, h: 600 },
      methods: Array.from({ length: 12 }, () => maxMethod),
    });

    await assertSucceeds(setDoc(doc(own, 'donations', 'worst'), worstCase));
    await assertSucceeds(updateDoc(doc(own, 'donations', 'worst'), { visible: false }));
    await assertSucceeds(
      setDoc(
        doc(own, 'donations', 'null-opts'),
        donation({
          titleEn: null,
          descAr: null,
          descEn: null,
          warningAr: null,
          warningEn: null,
        }),
      ),
    );
    await assertFails(setDoc(doc(own, 'donations', 'bad-num'), donation({ descAr: 123 })));
    await assertSucceeds(deleteDoc(doc(own, 'donations', 'null-opts')));
    await assertSucceeds(getDoc(doc(own, 'donations', 'worst')));
    await assertSucceeds(getDocs(collection(own, 'donations')));
    await assertSucceeds(deleteDoc(doc(own, 'donations', 'worst')));

    // Invalid payloads rejected
    for (const bad of [
      { titleAr: '' },
      { titleAr: '   ' },
      { titleAr: 'أ'.repeat(201) },
      { descAr: 'و'.repeat(1001) },
      { warningEn: 'W'.repeat(501) },
      { methods: Array.from({ length: 13 }, () => method()) },
      { methods: [method({ type: 'crypto' })] },
      { methods: [method({ value: '   ' })] },
      { methods: [method({ value: '1'.repeat(161) })] },
      { methods: [method({ iban: 'E'.repeat(41) })] },
      { methods: ['x'.repeat(4001)] },
      { image: { source: 'url', url: 'http://insecure.example/a.jpg' } },
      { unknownKey: 'nope' },
    ]) {
      await assertFails(setDoc(doc(own, 'donations', 'bad'), donation(bad)), JSON.stringify(bad).slice(0, 80));
    }
  });

  test('media/{mediaId}: donation-referenced media is owner-only for create, update, and delete', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    const baseMedia = (actor, refs) => ({
      dataBase64: 'AAAA',
      contentType: 'image/png',
      w: 10,
      h: 10,
      bytes: 3,
      createdAt: serverTimestamp(),
      createdBy: `${actor}@x.test`,
      refs,
    });

    // Editor can manage normal media, but cannot create/update/delete media referencing donations/*
    await assertSucceeds(setDoc(doc(ed, 'media', 'm-normal'), baseMedia(EDITOR, ['saints/s1'])));
    await assertFails(setDoc(doc(ed, 'media', 'm-don-ed'), baseMedia(EDITOR, ['donations/pub'])));
    await assertFails(updateDoc(doc(ed, 'media', 'm-normal'), { refs: ['saints/s1', 'donations/pub'] }));
    await assertSucceeds(deleteDoc(doc(ed, 'media', 'm-normal')));

    // Owner creates donation-referenced media; editor cannot tamper with bytes/refs or delete it
    await assertSucceeds(setDoc(doc(own, 'media', 'm-don'), baseMedia(OWNER, ['donations/pub'])));
    await assertFails(updateDoc(doc(ed, 'media', 'm-don'), { dataBase64: 'BBBB' }));
    await assertFails(updateDoc(doc(ed, 'media', 'm-don'), { refs: [] }));
    await assertFails(deleteDoc(doc(ed, 'media', 'm-don')));

    // Owner can update refs and delete donation-referenced media
    await assertSucceeds(updateDoc(doc(own, 'media', 'm-don'), { refs: ['donations/pub', 'saints/s1'] }));
    await assertSucceeds(deleteDoc(doc(own, 'media', 'm-don')));
  });
});

describe('site-relative /media/... image paths', () => {
  const validPath = '/media/milestones/pope-visit-9703.webp';
  const badPaths = [
    '/media/../secret.webp',
    '/media/a/../secret.webp',
    '/media//bad.webp',
    '/media/',
    '/media/.hidden',
    '/media/a..b.webp',
    '/media/%2e%2e/secret.webp',
    '/media/with space.webp',
    '/images/foo.jpg',
    '//evil.example/media/x.webp',
    'http://example.org/a.jpg',
  ];
  const block = (overrides = {}) => [
    overrides.type ?? 'image',
    overrides.textAr ?? 'وصف الصورة',
    overrides.textEn ?? 'Image caption',
    overrides.url ?? validPath,
    overrides.account ?? '',
    overrides.instapay ?? '',
    overrides.wallet ?? '',
  ].join('\u001f');
  const page = (overrides = {}) => ({
    slug: 'media-test',
    titleAr: 'صفحة صور',
    titleEn: 'Media Page',
    subtitleAr: '',
    subtitleEn: '',
    showInNav: false,
    visible: true,
    deletedAt: null,
    blocks: [block()],
    ...overrides,
  });

  test('image and gallery accept safe /media/... paths for url and storage and reject unsafe paths', async () => {
    const ed = db(EDITOR);
    const ref = doc(ed, 'milestones', 'm-media');
    await assertSucceeds(setDoc(ref, {
      titleAr: 'حدث',
      visible: true,
      deletedAt: null,
      image: { source: 'url', url: validPath, alt: 'وصف' },
    }));
    await assertSucceeds(updateDoc(ref, {
      image: { source: 'storage', url: validPath, alt: '' },
    }));
    await assertSucceeds(updateDoc(ref, {
      image: { source: 'url', url: '/media/banner.webp?v=2#top', w: 800, h: 400 },
    }));
    const max500 = `/media/${'a'.repeat(488)}.webp`; // 7 + 488 + 5 = 500
    assert.equal(max500.length, 500);
    await assertSucceeds(updateDoc(ref, {
      image: { source: 'url', url: max500 },
      gallery: Array.from({ length: 8 }, (_, i) => ({
        source: i % 2 === 0 ? 'url' : 'storage',
        url: `/media/milestones/item-${i}.webp`,
        alt: 'a'.repeat(300),
        w: 800,
        h: 600,
      })),
    }));

    const over500 = `/media/${'a'.repeat(494)}`; // 501 chars
    assert.equal(over500.length, 501);
    for (const src of ['url', 'storage']) {
      for (const bad of [...badPaths, over500]) {
        await assertFails(updateDoc(ref, { image: { source: src, url: bad } }), `image ${src}: ${bad.slice(0, 40)}`);
        await assertFails(updateDoc(ref, { gallery: [{ source: src, url: bad }] }), `gallery ${src}: ${bad.slice(0, 40)}`);
      }
    }
  });

  test('pages.blocks image accepts safe /media/... paths for editor and owner and rejects unsafe/non-image paths', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-media-ed'), page({
      slug: 'media-ed',
      blocks: [block({ url: validPath }), block({ url: '/media/hero/banner.webp?v=1' })],
    })));
    await assertSucceeds(setDoc(doc(own, 'pages', 'p-media-own'), page({
      slug: 'media-own',
      blocks: [block({ url: validPath }), block({ type: 'donation', url: '', account: 'CIB 100' })],
    })));

    const max500 = `/media/${'b'.repeat(488)}.webp`;
    assert.equal(max500.length, 500);

    // Worst-case 20 image blocks with max AR/EN text and max 500-char /media/... URLs (editor & owner)
    const twentyImages = Array.from({ length: 20 }, () => block({
      type: 'image',
      textAr: 'ن'.repeat(4000),
      textEn: 'e'.repeat(4000),
      url: max500,
    }));
    await assertSucceeds(setDoc(doc(ed, 'pages', 'p-20-img-ed'), page({ slug: 'twenty-img-ed', blocks: twentyImages })));
    await assertSucceeds(setDoc(doc(own, 'pages', 'p-20-img-own'), page({ slug: 'twenty-img-own', blocks: twentyImages })));

    for (const [label, actor] of [['editor', ed], ['owner', own]]) {
      for (const bad of badPaths) {
        await assertFails(
          setDoc(doc(actor, 'pages', `p-bad-${label}`), page({ slug: 'bad-img', blocks: [block({ url: bad })] })),
          `${label} image block: ${bad.slice(0, 40)}`,
        );
      }
      for (const type of label === 'owner' ? ['heading', 'paragraph', 'button', 'link', 'donation'] : ['heading', 'paragraph', 'button', 'link']) {
        await assertFails(
          setDoc(doc(actor, 'pages', `p-nonimg-${label}`), page({ slug: 'nonimg', blocks: [block({ type, url: validPath })] })),
          `${label} ${type} must reject /media/...`,
        );
      }
    }
  });

  test('settings/church.heroImageUrl accepts safe /media/... paths while non-image URLs stay http(s)-only', async () => {
    const ed = db(EDITOR);
    const ref = doc(ed, 'settings', 'church');
    await assertSucceeds(updateDoc(ref, { heroImageUrl: '/media/hero/banner.webp' }));
    await assertSucceeds(updateDoc(ref, { heroImageUrl: '/media/hero/banner.webp?v=2#top' }));
    const max500 = `/media/${'h'.repeat(488)}.webp`;
    assert.equal(max500.length, 500);
    await assertSucceeds(updateDoc(ref, { heroImageUrl: max500 }));

    for (const bad of [
      '/media/../bad.webp',
      '/media//bad.webp',
      '/images/bad.jpg',
      '//evil.example/media/x.webp',
      `/media/${'h'.repeat(489)}.webp`,
    ]) {
      await assertFails(updateDoc(ref, { heroImageUrl: bad }), `heroImageUrl: ${bad.slice(0, 40)}`);
    }

    for (const k of ['mapsUrl', 'whatsappChannel', 'facebook', 'youtube', 'instagram']) {
      await assertFails(updateDoc(ref, { [k]: '/media/hero/banner.webp' }), `${k} must reject /media/...`);
    }

    // Worst-case full-document save with heroImageUrl set to a /media/... path
    await assertSucceeds(setDoc(ref, {
      ...FULL_CHURCH_FIELDS,
      heroImageUrl: '/media/hero/banner.webp',
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }));
  });
});

describe('Sections.appRelease switch (settings/features.sections.appRelease)', () => {
  const futureTs = () => Timestamp.fromMillis(Date.now() + 86_400_000);
  const setAdmin = (uid, data) => env.withSecurityRulesDisabled(async (ctx) => {
    await setDoc(doc(ctx.firestore(), 'admins', uid), data);
  });

  test('active admins can toggle sections.appRelease true/false (setDoc and field-path updateDoc)', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
    const stamp = (who) => ({ updatedAt: serverTimestamp(), updatedBy: `${who}@x.test` });

    await assertSucceeds(setDoc(doc(ed, 'settings', 'features'), { sections: { appRelease: false }, ...stamp(EDITOR) }));
    await assertSucceeds(setDoc(doc(ed, 'settings', 'features'), { sections: { appRelease: true }, ...stamp(EDITOR) }));
    await assertSucceeds(setDoc(doc(own, 'settings', 'features'), { sections: { appRelease: false }, ...stamp(OWNER) }));

    await env.withSecurityRulesDisabled(async (ctx) =>
      setDoc(doc(ctx.firestore(), 'settings', 'features'), convert(seed.settings.features)));
    await assertSucceeds(updateDoc(doc(ed, 'settings', 'features'), { 'sections.appRelease': false, ...stamp(EDITOR) }));
    await assertSucceeds(updateDoc(doc(ed, 'settings', 'features'), { 'sections.appRelease': true, ...stamp(EDITOR) }));
  });

  test('rejects non-bool values, unknown keys alongside appRelease, and non-admin writes', async () => {
    const ed = db(EDITOR);
    const ref = doc(ed, 'settings', 'features');
    const stamp = { updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` };

    await env.withSecurityRulesDisabled(async (ctx) =>
      setDoc(doc(ctx.firestore(), 'settings', 'features'), convert(seed.settings.features)));

    for (const bad of ['on', 1, null]) {
      await assertFails(setDoc(ref, { sections: { appRelease: bad }, ...stamp }));
      await assertFails(updateDoc(ref, { 'sections.appRelease': bad, ...stamp }));
    }
    await assertFails(setDoc(ref, { sections: { appRelease: true, unknownSection: true }, ...stamp }));
    await assertFails(updateDoc(doc(db(null), 'settings', 'features'), { 'sections.appRelease': false }));
    await assertFails(setDoc(doc(db(null), 'settings', 'features'), { sections: { appRelease: false } }));
    await assertFails(updateDoc(doc(db(STRANGER), 'settings', 'features'), { 'sections.appRelease': false }));
    await assertFails(setDoc(doc(db(STRANGER), 'settings', 'features'), { sections: { appRelease: false } }));
  });

  test('worst-case whole-document settings/features save budget with all 20 sectionKeys() incl. appRelease', async () => {
    await setAdmin(EDITOR, { email: 'editor@x.test', role: 'editor', active: true, expiresAt: futureTs() });
    const ed = db(EDITOR);
    const ref = doc(ed, 'settings', 'features');
    const stamp = { updatedAt: serverTimestamp(), updatedBy: `${EDITOR}@x.test` };

    const allSections = Object.fromEntries([
      'schedule', 'meetings', 'clinics', 'services', 'history', 'milestones', 'saints', 'priests',
      'departedPriests', 'activities', 'alerts', 'contactInfo', 'socials', 'contactForm', 'assistant', 'media',
      'dailyVerse', 'customSections', 'customPages', 'appRelease',
    ].map((k) => [k, k !== 'appRelease']));

    const base = {
      sections: allSections,
      homeOrder: ['banner', 'alerts', 'nextMass', 'quickContacts', 'milestones', 'directory', 'map'],
      homeHidden: ['map'],
      heroTitleAr: 'ع'.repeat(200),
      heroTitleEn: 'T'.repeat(200),
      heroSubtitleAr: 'س'.repeat(300),
      heroSubtitleEn: 'S'.repeat(300),
      bannerEnabled: true,
      bannerAr: 'ب'.repeat(500),
      bannerEn: 'B'.repeat(500),
      bannerLink: '/mass-schedule',
      theme: 'navy',
      footer: { showPhones: false, showSocials: true, showQuickLinks: false, noteAr: 'م'.repeat(500), noteEn: 'n'.repeat(500) },
      dailyVerse: { mode: 'fixed', textAr: 'ع'.repeat(500), refAr: 'ي'.repeat(60) },
    };

    await assertSucceeds(setDoc(ref, { ...base, ...stamp }, { merge: true }));
    await env.withSecurityRulesDisabled(async (ctx) =>
      setDoc(doc(ctx.firestore(), 'settings', 'features'), { ...convert(seed.settings.features), legacyField: 'x' }));
    await assertSucceeds(setDoc(ref, { ...base, sections: { ...allSections, appRelease: true }, ...stamp }, { merge: true }));
  });
});

describe('PR-23.3: sessionFresh, URL parity, validChurch, validMediaRefs, admin_revisions, owner-gated install*/push', () => {
  const S = '\u001f';
  const rev = (uid, col, docId, overrides = {}) =>
    buildAdminRev(uid, col, docId, { nameAr: 'قديم' }, overrides);

  test('Task 1: sessionFresh() enforces 14-day auth_time ceiling inside isAdmin() without affecting public contact writes', async () => {
    const nowSec = Math.floor(Date.now() / 1000);
    // Fresh auth_time allowed
    await assertSucceeds(updateDoc(doc(db(EDITOR, { auth_time: nowSec }), 'facilities', 'f1'), { visible: false }));
    // 13d23h ago allowed
    const almostExpired = nowSec - (13 * 86400 + 23 * 3600);
    await assertSucceeds(updateDoc(doc(db(EDITOR, { auth_time: almostExpired }), 'facilities', 'f1'), { visible: true }));
    // 14d + 60s ago denied
    const expired = nowSec - (14 * 86400 + 60);
    await assertFails(updateDoc(doc(db(EDITOR, { auth_time: expired }), 'facilities', 'f1'), { visible: false }));
    // Missing auth_time denied for admin
    const noAuthTime = env.authenticatedContext(EDITOR, { email: `${EDITOR}@x.test` }).firestore();
    await assertFails(updateDoc(doc(noAuthTime, 'facilities', 'f1'), { visible: false }));
    // Non-int / zero auth_time denied
    await assertFails(updateDoc(doc(db(EDITOR, { auth_time: 0 }), 'facilities', 'f1'), { visible: false }));
    await assertFails(updateDoc(doc(db(EDITOR, { auth_time: String(nowSec) }), 'facilities', 'f1'), { visible: false }));
    // Public / signed-in contact flow remains unaffected (signedIn() does not call sessionFresh())
    await assertSucceeds(contactBatch(db(null)).commit());
  });

  test('Task 2: /news route allowed and whitespace/backslash rejected in public URL validators; dayEvents.attachmentUrl 500-char cap', async () => {
    const ed = db(EDITOR);
    const encBlock = (type, url) => [type, 'عنوان', 'Title', url, '', '', ''].join(S);

    // /news accepted in alerts.link, bannerLink, and pages.blocks (editor and owner)
    await assertSucceeds(setDoc(doc(ed, 'alerts', 'news-alert'), { titleAr: 'أخبار', active: true, link: '/news' }));
    await assertSucceeds(setDoc(doc(ed, 'settings', 'features'), { bannerLink: '/news?page=1' }, { merge: true }));
    await assertSucceeds(setDoc(doc(ed, 'pages', 'news-link'), {
      slug: 'news-link', titleAr: 'صفحة', showInNav: false,
      blocks: [encBlock('button', '/news'), encBlock('link', '/news/')],
    }));
    await assertSucceeds(setDoc(doc(db(OWNER), 'pages', 'news-link-own'), {
      slug: 'news-link-own', titleAr: 'صفحة', showInNav: false,
      blocks: [encBlock('button', '/news')],
    }));

    // Whitespace (\t, \n) and backslash (\\) rejected in optPublicUrlOrPath, validPageBlock, validOwnerPageBlock
    for (const bad of ['/news\\evil', '/news\t1', '/news\n1', 'https://example.org\\phish', 'https://example.org/a\tb', 'https://example.org/a\nb']) {
      await assertFails(setDoc(doc(ed, 'alerts', 'bad-url'), { titleAr: 'أخبار', active: true, link: bad }), JSON.stringify(bad));
      await assertFails(setDoc(doc(ed, 'settings', 'features'), { bannerLink: bad }, { merge: true }), JSON.stringify(bad));
      await assertFails(setDoc(doc(ed, 'pages', 'bad-ed'), {
        slug: 'bad-ed', titleAr: 'صفحة', showInNav: false, blocks: [encBlock('button', bad)],
      }), JSON.stringify(bad));
      await assertFails(setDoc(doc(db(OWNER), 'pages', 'bad-own'), {
        slug: 'bad-own', titleAr: 'صفحة', showInNav: false, blocks: [encBlock('button', bad)],
      }), JSON.stringify(bad));
    }

    // dayEvents.attachmentUrl: 500-char short-host+long-path allowed; 501-char denied; 20 worst-case events fit < 1,000 exprs
    const base13 = ['2026-11-05', '2026-11-06', '18:30', '21:30', 'ع', 'e', 'م', 's', 'ض', 't', 'ن', 'n', 'https://fb.com/x'];
    const url500 = 'https://a.co/' + 'p'.repeat(487);
    const url501 = 'https://a.co/' + 'p'.repeat(488);
    assert.equal(url500.length, 500);
    assert.equal(url501.length, 501);
    const ev500 = [...base13, url500, 'x'.repeat(80), 'y'.repeat(80)].join(S);
    const ev501 = [...base13, url501, 'x'.repeat(80), 'y'.repeat(80)].join(S);
    await assertSucceeds(setDoc(doc(ed, 'settings', 'features'), { dayEvents: [ev500] }, { merge: true }));
    await assertFails(setDoc(doc(ed, 'settings', 'features'), { dayEvents: [ev501] }, { merge: true }));
    await assertSucceeds(setDoc(doc(ed, 'settings', 'features'), {
      dayEvents: Array.from({ length: 20 }, () => ev500),
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }, { merge: true }));
  });

  test('Task 3: validChurch validates phones/altars element shapes (cap 10 each), keeps legacy phones[].label editable, and fits split-save & 4+4 budgets', async () => {
    const ref = doc(db(EDITOR), 'settings', 'church');

    // Malformed phones denied
    for (const badPhones of [
      ['01000000000'],
      [{ label: 'Legacy', number: '01000000000' }],
      [{ labelAr: '', labelEn: '', number: '01000000000', isMobile: false }],
      [{ labelAr: ' ', labelEn: '', number: '01000000000', isMobile: false }],
      [{ labelAr: 'أ'.repeat(81), labelEn: '', number: '01000000000', isMobile: false }],
      [{ labelAr: 'تليفون', labelEn: 'x'.repeat(81), number: '01000000000', isMobile: false }],
      [{ labelAr: 'تليفون', labelEn: '', number: 'abc', isMobile: false }],
      [{ labelAr: 'تليفون', labelEn: '', number: '01000000000', isMobile: 'yes' }],
      [{ labelAr: 'تليفون', labelEn: '', number: '01000000000', extra: true }],
    ]) {
      await assertFails(updateDoc(ref, { phones: badPhones }), JSON.stringify(badPhones));
    }

    // Malformed altars denied
    for (const badAltars of [
      ['المذبح'],
      [{ nameAr: '', nameEn: '', kind: 'main' }],
      [{ nameAr: 'م'.repeat(121), nameEn: '', kind: 'main' }],
      [{ nameAr: 'المذبح', nameEn: 'x'.repeat(121), kind: 'main' }],
      [{ nameAr: 'المذبح', nameEn: '', kind: 'unknown' }],
      [{ nameAr: 'المذبح', nameEn: '', kind: 'main', extra: 1 }],
    ]) {
      await assertFails(updateDoc(ref, { altars: badAltars }), JSON.stringify(badAltars));
    }

    const mkPhones = (n) => Array.from({ length: n }, (_, i) => ({
      labelAr: 'ت'.repeat(80),
      labelEn: 'P'.repeat(80),
      number: `+2010${String(i).padStart(8, '0')}`,
      isMobile: i % 2 === 0,
    }));
    const mkAltars = (n) => Array.from({ length: n }, (_, i) => ({
      nameAr: 'م'.repeat(120),
      nameEn: 'A'.repeat(120),
      kind: ['main', 'second', 'annex'][i % 3],
    }));

    // Length 11 denied for both phones and altars
    await assertFails(updateDoc(ref, { phones: mkPhones(11) }));
    await assertFails(updateDoc(ref, { altars: mkAltars(11) }));

    // Legacy phones[].label untouched on unrelated edit remains allowed
    await env.withSecurityRulesDisabled(async (ctx) => {
      await updateDoc(doc(ctx.firestore(), 'settings', 'church'), {
        phones: [{ label: 'تليفون قديم', number: '035368888' }],
      });
    });
    await assertSucceeds(updateDoc(ref, { verseAr: 'آية جديدة' }));

    // Full doc + 10 max-length phones (altars untouched), then separate update of 10 max-length altars
    const { altars: _omitAltars, ...fullWithoutAltars } = FULL_CHURCH_FIELDS;
    await assertSucceeds(setDoc(ref, {
      ...fullWithoutAltars,
      phones: mkPhones(10),
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }, { merge: true }));
    await assertSucceeds(updateDoc(ref, {
      altars: mkAltars(10),
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }));

    // Simultaneous 4 phones + 4 altars at max lengths on full doc fits under 1,000 expressions
    await assertSucceeds(setDoc(ref, {
      ...FULL_CHURCH_FIELDS,
      phones: mkPhones(4),
      altars: mkAltars(4),
      updatedAt: serverTimestamp(),
      updatedBy: `${EDITOR}@x.test`,
    }));
  });

  test('Task 4: validMediaRefs enforces uniqueness and 11-collection allow-list', async () => {
    const own = db(OWNER);
    const ref = doc(own, 'media', 'm-refs');
    await assertSucceeds(setDoc(ref, {
      dataBase64: 'AAAA', contentType: 'image/webp', w: 100, h: 100, bytes: 3,
      createdAt: serverTimestamp(), createdBy: `${OWNER}@x.test`, refs: [],
    }));
    const all11 = [
      'alerts/a1', 'seasons/s1', 'meetings/m1', 'activities/ac1', 'facilities/f1',
      'priests/p1', 'milestones/ms1', 'saints/st1', 'entries/e1', 'pages/pg1', 'donations/d1',
    ];
    await assertSucceeds(updateDoc(ref, { refs: all11 }));
    // Duplicates rejected
    await assertFails(updateDoc(ref, { refs: ['meetings/m1', 'meetings/m1'] }));
    // Forbidden / unknown prefixes rejected
    await assertFails(updateDoc(ref, { refs: ['admin_revisions/meetings__m1'] }));
    await assertFails(updateDoc(ref, { refs: ['settings/church'] }));
    await assertFails(updateDoc(ref, { refs: ['unknown/x'] }));
    await assertFails(updateDoc(ref, { refs: ['meetings/a.b'] }));
  });

  test('Task 5: admin_revisions enforces collection/settings allow-list and donation-page owner checks without breaking list', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);

    // Invalid collection and invalid settings docId rejected even for owner
    await assertFails(setDoc(doc(own, 'admin_revisions', 'unknown__x'), rev(OWNER, 'unknown', 'x')));
    await assertFails(setDoc(doc(own, 'admin_revisions', 'settings__bogus'), rev(OWNER, 'settings', 'bogus')));
    await assertSucceeds(setDoc(doc(own, 'admin_revisions', 'settings__notifications'), rev(OWNER, 'settings', 'notifications', { previous: { schedule: [] } })));

    // Auto-ID page with slug == 'donations' or donation block blocks editor revision writes
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'pages', 'auto-don-slug'), {
        slug: 'donations', titleAr: 'تبرعات', showInNav: false, visible: true, deletedAt: null,
      });
      await setDoc(doc(ctx.firestore(), 'pages', 'auto-don-block'), {
        slug: 'support', titleAr: 'دعم', showInNav: false, visible: true, deletedAt: null,
        blocks: [['donation', 'ع', 'e', '', '123', '', ''].join(S)],
      });
      await setDoc(doc(ctx.firestore(), 'pages', 'normal-page'), {
        slug: 'normal', titleAr: 'عادية', showInNav: false, visible: true, deletedAt: null,
        blocks: [['paragraph', 'نص', 'text', '', '', '', ''].join(S)],
      });
    });

    // Live doc is donation page -> editor denied, owner allowed
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'pages__auto-don-slug'), rev(EDITOR, 'pages', 'auto-don-slug')));
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'pages__auto-don-block'), rev(EDITOR, 'pages', 'auto-don-block')));
    await assertSucceeds(setDoc(doc(own, 'admin_revisions', 'pages__auto-don-slug'), rev(OWNER, 'pages', 'auto-don-slug', { ownerOnly: true })));
    await assertSucceeds(setDoc(doc(own, 'admin_revisions', 'pages__auto-don-block'), rev(OWNER, 'pages', 'auto-don-block', { ownerOnly: true })));

    // Forged / deleted page revision carrying slug == 'donations' or donation block in previous/pendingPreRevert -> editor denied
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'pages__ghost-1'), rev(EDITOR, 'pages', 'ghost-1', {
      previous: { slug: 'donations' },
    })));
    await assertFails(setDoc(doc(ed, 'admin_revisions', 'pages__ghost-2'), rev(EDITOR, 'pages', 'ghost-2', {
      previous: { blocks: [['donation', 'ع', 'e', '', '123', '', ''].join(S)] },
    })));
    await assertSucceeds(setDoc(doc(ed, 'admin_revisions', 'pages__normal-page'), rev(EDITOR, 'pages', 'normal-page', {
      previous: { titleAr: 'قديم' },
    })));
    await assertFails(updateDoc(doc(ed, 'admin_revisions', 'pages__normal-page'), {
      pendingPreRevert: { blocks: [['donation', 'ع', 'e', '', '123', '', ''].join(S)] },
    }));

    // allow list remains get()-free for editor excluding donations
    await assertSucceeds(getDocs(query(collection(ed, 'admin_revisions'), where('collection', '!=', 'donations'))));
  });

  test('Task 6: all 13 install* keys and push are owner-only in settings/features and admin_revisions; assistantEnabled removed from features ownerOnly list', async () => {
    const edFeat = doc(db(EDITOR), 'settings', 'features');
    const ownFeat = doc(db(OWNER), 'settings', 'features');
    const edRev = doc(db(EDITOR), 'admin_revisions', 'settings__features');

    const installSamples = {
      installPrompt: false,
      installTitleAr: 'عنوان',
      installTitleEn: 'Title',
      installBodyAr: 'نص',
      installBodyEn: 'Body',
      installAndroidUrl: 'https://example.org/a.apk',
      installAndroidUrl32: '/app/old.apk',
      installApkVersion: '1.2.3',
      installApkBuild: 10,
      installApkSizeMb: 12.5,
      installApkSize32Mb: 10.2,
      installReshowDays: 14,
      installRemindDays: 5,
      push: false,
    };

    for (const [k, v] of Object.entries(installSamples)) {
      await assertFails(setDoc(edFeat, { [k]: v }, { merge: true }), `editor features ${k}`);
      await assertFails(setDoc(edRev, rev(EDITOR, 'settings', 'features', { previous: { [k]: v } })), `editor rev ${k}`);
      await assertSucceeds(setDoc(ownFeat, { [k]: v }, { merge: true }), `owner features ${k}`);
    }

    // assistantEnabled is no longer in settings/features ownerOnlyFeaturesKeys()
    await assertSucceeds(setDoc(edRev, rev(EDITOR, 'settings', 'features', { previous: { assistantEnabled: false } })));
  });
});

describe('PR-24.6: consolidated firestore.rules hardening batch', () => {
  const S = '\u001f';
  const SUB = '\u001e';
  const resetRate = () => env.withSecurityRulesDisabled(async (ctx) => deleteDoc(doc(ctx.firestore(), 'meta', 'contact_rate')));
  const setFeatures = (data) => env.withSecurityRulesDisabled(async (ctx) => setDoc(doc(ctx.firestore(), 'settings', 'features'), data));
  const setContact = (data) => env.withSecurityRulesDisabled(async (ctx) => setDoc(doc(ctx.firestore(), 'settings', 'contact'), data));
  const encCat = ({ kind, on, anon = false, order = 10, labelAr = 'حجز قاعة', labelEn = 'Hall', subtypes = [] }) =>
    [kind, on ? '1' : '0', anon ? '1' : '0', String(order), labelAr, labelEn, subtypes.join(SUB)].join(S);
  const sendMsg = (fs, msg) => {
    const batch = writeBatch(fs);
    const ref = doc(collection(fs, 'contact_messages'));
    batch.set(ref, { lang: 'ar', status: 'new', createdAt: serverTimestamp(), ...msg });
    batch.set(doc(fs, 'meta', 'contact_rate'), { lastAt: serverTimestamp(), lastMsgId: ref.id });
    return batch.commit();
  };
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
    const { bookingType: _omit, ...untyped } = bookingBase;
    await assertFails(sendMsg(pub, untyped));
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
    // Valid active subtype and omitted subtype on active slot succeed
    await assertSucceeds(sendMsg(pub, { ...bookingBase, bookingType: 'wedding' }));
    await resetRate();
    const { bookingType: _omit, ...untyped } = bookingBase;
    await assertSucceeds(sendMsg(pub, untyped));
    await resetRate();

    // Unknown, partial prefix, empty-slot-7, and retired subtypes fail
    for (const bad of [
      { ...bookingBase, bookingType: 'wed' },
      { ...bookingBase, bookingType: 'unknown_type' },
      { ...bookingBase, bookingType: 'legacy_ret' },
      { ...bookingBase, category: 'c6', bookingType: 'wedding' },
    ]) {
      await assertFails(sendMsg(pub, bad), JSON.stringify(bad));
    }
  });

  test('Task 1: effective weddingBookingOff (top-level + staged/legacy seasonPreset window)', async () => {
    const pub = db(null);
    const past = Timestamp.fromMillis(Date.now() - 86400_000 * 3);
    const futureStart = Timestamp.fromMillis(Date.now() + 86400_000);
    const futureEnd = Timestamp.fromMillis(Date.now() + 86400_000 * 5);
    const recentEnd = Timestamp.fromMillis(Date.now() - 60_000);

    // Top-level weddingBookingOff blocks wedding, allows condolence
    await setFeatures({ weddingBookingOff: true });
    await assertFails(sendMsg(pub, bookingBase));
    await assertSucceeds(sendMsg(pub, { ...bookingBase, bookingType: 'condolence' }));
    await resetRate();

    // Staged preset inside active window blocks wedding even with top-level false
    await setFeatures({
      weddingBookingOff: false,
      seasonPreset: {
        seasonId: 'lent-1',
        seasonKey: 'great_lent',
        startsAt: past,
        endsAt: futureEnd,
        options: ['weddingOff'],
        previous: { weddingBookingOff: false },
        staged: {},
      },
    });
    await assertFails(sendMsg(pub, bookingBase));
    await assertSucceeds(sendMsg(pub, { ...bookingBase, bookingType: 'condolence' }));
    await resetRate();

    // Staged preset before start or after end allows wedding
    await setFeatures({
      weddingBookingOff: false,
      seasonPreset: {
        seasonId: 'lent-future',
        seasonKey: 'great_lent',
        startsAt: futureStart,
        endsAt: futureEnd,
        options: ['weddingOff'],
        previous: { weddingBookingOff: false },
        staged: {},
      },
    });
    await assertSucceeds(sendMsg(pub, bookingBase));
    await resetRate();

    await setFeatures({
      weddingBookingOff: false,
      seasonPreset: {
        seasonId: 'lent-expired',
        seasonKey: 'great_lent',
        startsAt: past,
        endsAt: recentEnd,
        options: ['weddingOff'],
        previous: { weddingBookingOff: false },
        staged: {},
      },
    });
    await assertSucceeds(sendMsg(pub, bookingBase));
    await resetRate();

    // Legacy preset (no staged map): active keeps top-level true; expired restores previous false
    await setFeatures({
      weddingBookingOff: true,
      seasonPreset: {
        seasonId: 'legacy-active',
        seasonKey: 'great_lent',
        startsAt: past,
        endsAt: futureEnd,
        options: ['weddingOff'],
        previous: { weddingBookingOff: false },
      },
    });
    await assertFails(sendMsg(pub, bookingBase));

    await setFeatures({
      weddingBookingOff: true,
      seasonPreset: {
        seasonId: 'legacy-expired',
        seasonKey: 'great_lent',
        startsAt: past,
        endsAt: recentEnd,
        options: ['weddingOff'],
        previous: { weddingBookingOff: false },
      },
    });
    await assertSucceeds(sendMsg(pub, bookingBase));
  });

  test('Task 1: worst-case contact_messages batch (12 categories, 64 retiredSubtypes, staged preset) stays within 7 accesses and 1,000 expressions', async () => {
    const pub = db(null);
    const categories = Object.fromEntries(
      Array.from({ length: 12 }, (_, i) => [
        `c${i + 1}`,
        encCat({
          kind: 'booking',
          on: true,
          order: i * 10,
          labelAr: 'ح'.repeat(80),
          labelEn: 'H'.repeat(80),
          subtypes: i === 1
            ? ['wedding|فرح|Wedding', 'condolence|عزاء|Condolence', ...Array.from({ length: 6 }, (_, j) => `sub_${j}|${'ن'.repeat(60)}|${'E'.repeat(60)}`)]
            : Array.from({ length: 8 }, (_, j) => `type${j}|${'ع'.repeat(60)}|${'e'.repeat(60)}`),
        }),
      ]),
    );
    const retiredSubtypes = Array.from({ length: 64 }, (_, i) => `retired_subtype_${i}`);
    await setContact({ categories, retiredSubtypes });
    await setFeatures({
      sections: { contactForm: true },
      weddingBookingOff: false,
      seasonPreset: {
        seasonId: 'lent-worst',
        seasonKey: 'great_lent',
        startsAt: Timestamp.fromMillis(Date.now() + 86400_000),
        endsAt: Timestamp.fromMillis(Date.now() + 86400_000 * 10),
        options: ['weddingOff', 'live'],
        previous: { weddingBookingOff: false },
        staged: { liveUrl: 'https://youtube.com/watch?v=abc123' },
      },
    });
    await assertSucceeds(sendMsg(pub, {
      ...bookingBase,
      name: 'ن'.repeat(80),
      message: 'م'.repeat(1000),
      preferredTime: '23:59',
      bookingType: 'wedding',
    }));
    await resetRate();
    await assertSucceeds(sendMsg(pub, {
      ...bookingBase,
      name: 'ن'.repeat(80),
      message: 'م'.repeat(1000),
      preferredTime: '23:59',
      bookingType: 'condolence',
      deceasedName: 'ع'.repeat(80),
    }));
  });

  test('Task 3: asymmetric media rules protect pages/donations, bytes, and legacy refs: null docs', async () => {
    const ed = db(EDITOR);
    const own = db(OWNER);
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

    // pages/donations is owner-only; pages/donations-info remains editor-accessible
    await assertFails(setDoc(doc(ed, 'media', 'm-pd-ed'), baseMedia(EDITOR, { refs: ['pages/donations'] })));
    await assertSucceeds(setDoc(doc(ed, 'media', 'm-pdi-ed'), baseMedia(EDITOR, { refs: ['pages/donations-info'] })));
    await assertFails(updateDoc(doc(ed, 'media', 'm-pdi-ed'), { refs: ['pages/donations-info', 'pages/donations'] }));
    await assertFails(updateDoc(doc(ed, 'media', 'm-pdi-ed'), { dataBase64: 'BBBB' }));
    await assertSucceeds(setDoc(doc(own, 'media', 'm-pd-own'), baseMedia(OWNER, { refs: ['pages/donations'] })));
    await assertFails(updateDoc(doc(ed, 'media', 'm-pd-own'), { refs: [] }));
    await assertFails(deleteDoc(doc(ed, 'media', 'm-pd-own')));
    await assertSucceeds(updateDoc(doc(own, 'media', 'm-pd-own'), { refs: ['pages/donations', 'saints/s1'] }));
    await assertSucceeds(deleteDoc(doc(own, 'media', 'm-pd-own')));

    // Creating or mutating refs to null or deleting refs fails even for owner
    await assertFails(setDoc(doc(own, 'media', 'm-null-create'), baseMedia(OWNER, { refs: null })));
    await assertFails(updateDoc(doc(own, 'media', 'm-pdi-ed'), { refs: null }));
    await assertFails(updateDoc(doc(own, 'media', 'm-pdi-ed'), { refs: deleteField() }));

    // Legacy refs: null and ref-less docs: editor cannot delete; owner can update bytes without mutating refs
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'media', 'm-legacy-null'), {
        dataBase64: 'AAAA',
        contentType: 'image/png',
        w: 10,
        h: 10,
        bytes: 3,
        createdAt: Timestamp.now(),
        createdBy: `${OWNER}@x.test`,
        refs: null,
      });
      await setDoc(doc(ctx.firestore(), 'media', 'm-legacy-absent'), {
        dataBase64: 'AAAA',
        contentType: 'image/png',
        w: 10,
        h: 10,
        bytes: 3,
        createdAt: Timestamp.now(),
        createdBy: `${OWNER}@x.test`,
      });
    });
    await assertFails(deleteDoc(doc(ed, 'media', 'm-legacy-null')));
    await assertFails(deleteDoc(doc(ed, 'media', 'm-legacy-absent')));
    await assertFails(updateDoc(doc(ed, 'media', 'm-legacy-null'), { dataBase64: 'CCCC' }));
    await assertSucceeds(updateDoc(doc(own, 'media', 'm-legacy-null'), { dataBase64: 'CCCC' }));
    // Editor may still attach valid refs via refs-only update on a legacy non-donation doc
    await assertSucceeds(updateDoc(doc(ed, 'media', 'm-legacy-absent'), { refs: ['saints/s1'] }));
    await assertSucceeds(deleteDoc(doc(ed, 'media', 'm-legacy-absent')));
    await assertSucceeds(deleteDoc(doc(own, 'media', 'm-legacy-null')));
  });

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
  });

  test('Task 4: validDateOrder enforces startsAt < endsAt on entries, pages, and alerts', async () => {
    const ed = db(EDITOR);
    const t1 = Timestamp.fromDate(new Date('2026-12-01T10:00:00Z'));
    const t2 = Timestamp.fromDate(new Date('2026-12-02T10:00:00Z'));
    const t3 = Timestamp.fromDate(new Date('2026-12-03T10:00:00Z'));
    const entryDoc = (extra) => ({ categoryId: 'cat-1', titleAr: 'عنصر', ...extra });
    const pageDoc = (extra) => ({ slug: 'date-order', titleAr: 'صفحة', ...extra });
    const alertDoc = (extra) => ({ titleAr: 'تنويه', ...extra });

    // Create checks
    await assertSucceeds(setDoc(doc(ed, 'entries', 'do-e1'), entryDoc({ startsAt: t1, endsAt: t2 })));
    await assertFails(setDoc(doc(ed, 'entries', 'do-e-eq'), entryDoc({ startsAt: t1, endsAt: t1 })));
    await assertFails(setDoc(doc(ed, 'entries', 'do-e-rev'), entryDoc({ startsAt: t2, endsAt: t1 })));
    await assertSucceeds(setDoc(doc(ed, 'entries', 'do-e-open'), entryDoc({ startsAt: t2, endsAt: null })));

    await assertSucceeds(setDoc(doc(ed, 'pages', 'do-p1'), pageDoc({ startsAt: t1, endsAt: t2 })));
    await assertFails(setDoc(doc(ed, 'pages', 'do-p-eq'), pageDoc({ slug: 'do-p-eq', startsAt: t1, endsAt: t1 })));
    await assertFails(setDoc(doc(ed, 'pages', 'do-p-rev'), pageDoc({ slug: 'do-p-rev', startsAt: t2, endsAt: t1 })));

    await assertSucceeds(setDoc(doc(ed, 'alerts', 'do-a1'), alertDoc({ startsAt: t1, endsAt: t2 })));
    await assertFails(setDoc(doc(ed, 'alerts', 'do-a-eq'), alertDoc({ startsAt: t1, endsAt: t1 })));
    await assertFails(setDoc(doc(ed, 'alerts', 'do-a-rev'), alertDoc({ startsAt: t2, endsAt: t1 })));

    // Single-field updates moving startsAt >= endsAt or endsAt <= startsAt fail; valid moves succeed
    await assertFails(updateDoc(doc(ed, 'entries', 'do-e1'), { startsAt: t2 }));
    await assertFails(updateDoc(doc(ed, 'entries', 'do-e1'), { endsAt: t1 }));
    await assertSucceeds(updateDoc(doc(ed, 'entries', 'do-e1'), { endsAt: t3 }));

    await assertFails(updateDoc(doc(ed, 'pages', 'do-p1'), { startsAt: t3 }));
    await assertFails(updateDoc(doc(ed, 'pages', 'do-p1'), { endsAt: t1 }));
    await assertSucceeds(updateDoc(doc(ed, 'pages', 'do-p1'), { endsAt: t3 }));

    await assertFails(updateDoc(doc(ed, 'alerts', 'do-a1'), { startsAt: t3 }));
    await assertFails(updateDoc(doc(ed, 'alerts', 'do-a1'), { endsAt: t1 }));
    await assertSucceeds(updateDoc(doc(ed, 'alerts', 'do-a1'), { endsAt: t3 }));

    // Unrelated edits on legacy inverted docs remain allowed (changed-key gating)
    await env.withSecurityRulesDisabled(async (ctx) => {
      await setDoc(doc(ctx.firestore(), 'entries', 'do-e-legacy'), entryDoc({ startsAt: t2, endsAt: t1 }));
      await setDoc(doc(ctx.firestore(), 'pages', 'do-p-legacy'), pageDoc({ slug: 'do-p-legacy', startsAt: t2, endsAt: t1 }));
      await setDoc(doc(ctx.firestore(), 'alerts', 'do-a-legacy'), alertDoc({ startsAt: t2, endsAt: t1 }));
    });
    await assertSucceeds(updateDoc(doc(ed, 'entries', 'do-e-legacy'), { titleAr: 'عنوان محدث' }));
    await assertSucceeds(updateDoc(doc(ed, 'pages', 'do-p-legacy'), { titleAr: 'صفحة محدثة' }));
    await assertSucceeds(updateDoc(doc(ed, 'alerts', 'do-a-legacy'), { titleAr: 'تنويه محدث' }));
  });
});

