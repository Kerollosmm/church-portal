import test from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

const require = createRequire(import.meta.url);
const { COLLECTIONS, VISIBLE_COLLECTIONS, missingPatch, planBackfill, chunk } = require('./backfill_visibility.js');

test('covers the 10 visible collections, seasons, pages and donations', () => {
  assert.equal(VISIBLE_COLLECTIONS.length, 10);
  assert.equal(COLLECTIONS.length, 13);
  assert.ok(COLLECTIONS.includes('seasons'));
  assert.ok(COLLECTIONS.includes('pages'));
  assert.ok(COLLECTIONS.includes('donations'));
  assert.ok(!VISIBLE_COLLECTIONS.includes('donations'));
  assert.ok(!COLLECTIONS.includes('clinics'));
});

test('adds only the absent keys', () => {
  assert.deepEqual(missingPatch('liturgies', { nameAr: 'x' }), { deletedAt: null, visible: true });
  assert.deepEqual(missingPatch('pages', { visible: true }), { deletedAt: null });
  assert.deepEqual(missingPatch('seasons', { key: 'fast' }), { deletedAt: null, active: true });
  assert.equal(missingPatch('seasons', { active: true, deletedAt: null }), null);
  // seasons use `active`, never `visible`
  assert.equal('visible' in missingPatch('seasons', {}), false);
});

test('never overwrites visible:false, active:false or an existing deletedAt', () => {
  const ts = { seconds: 1 };
  assert.equal(missingPatch('priests', { visible: false, deletedAt: null }), null);
  assert.equal(missingPatch('meetings', { visible: true, deletedAt: ts }), null);
  assert.deepEqual(missingPatch('meetings', { visible: false }), { deletedAt: null });
  assert.deepEqual(missingPatch('alerts', { deletedAt: ts }), { visible: true });
  assert.equal(missingPatch('seasons', { active: false, deletedAt: ts }), null);
});

test('contact_messages backfill adds only deletedAt: null when absent', () => {
  const ts = { seconds: 1 };
  assert.deepEqual(missingPatch('contact_messages', { status: 'new' }), { deletedAt: null });
  assert.equal(missingPatch('contact_messages', { status: 'new', deletedAt: null }), null);
  assert.equal(missingPatch('contact_messages', { status: 'handled', deletedAt: ts }), null);
  const planned = planBackfill(
    { contact_messages: [{ id: 'm1', data: { status: 'new' } }, { id: 'm2', data: { status: 'handled', deletedAt: null } }] },
    ['contact_messages'],
  );
  assert.deepEqual(planned.counts.contact_messages, { total: 2, missing: 1 });
  assert.equal(planned.writes.length, 1);
  assert.deepEqual(planned.writes[0].patch, { deletedAt: null });
});

test('donations backfill adds only deletedAt: null and never visible: true', () => {
  const ts = { seconds: 1 };
  assert.deepEqual(missingPatch('donations', { bankName: 'NBE' }), { deletedAt: null });
  assert.equal('visible' in missingPatch('donations', { bankName: 'NBE' }), false);
  assert.equal(missingPatch('donations', { bankName: 'NBE', deletedAt: null }), null);
  assert.equal(missingPatch('donations', { visible: false, deletedAt: null }), null);
  assert.equal(missingPatch('donations', { deletedAt: ts }), null);
  const planned = planBackfill(
    { donations: [{ id: 'd1', data: { bankName: 'NBE' } }, { id: 'd2', data: { deletedAt: null } }] },
    ['donations'],
  );
  assert.deepEqual(planned.counts.donations, { total: 2, missing: 1 });
  assert.equal(planned.writes.length, 1);
  assert.deepEqual(planned.writes[0].patch, { deletedAt: null });
});

test('plan counts per collection and is idempotent once applied', () => {
  const docs = {
    liturgies: [{ id: 'a', data: {} }, { id: 'b', data: { visible: false, deletedAt: null } }],
    seasons: [{ id: 's', data: { active: false } }],
  };
  const first = planBackfill(docs);
  assert.deepEqual(first.counts.liturgies, { total: 2, missing: 1 });
  assert.deepEqual(first.counts.seasons, { total: 1, missing: 1 });
  assert.deepEqual(first.counts.pages, { total: 0, missing: 0 });
  assert.equal(first.writes.length, 2);
  // apply the patches, then plan again: nothing left
  for (const { col, id, patch } of first.writes) {
    const doc = docs[col].find((d) => d.id === id);
    Object.assign(doc.data, patch);
  }
  assert.equal(docs.seasons[0].data.active, false, 'existing active:false kept');
  assert.equal(docs.liturgies[1].data.visible, false, 'existing visible:false kept');
  assert.equal(planBackfill(docs).writes.length, 0);
});

test('chunks writes under the 500-op batch limit', () => {
  const writes = Array.from({ length: 901 }, (_, i) => ({ col: 'liturgies', id: `${i}`, patch: {} }));
  assert.deepEqual(chunk(writes).map((c) => c.length), [400, 400, 101]);
});

const { isConflict, refreshWrites, commitPart } = require('./backfill_visibility.js');

test('planBackfill carries each snapshot updateTime on the write', () => {
  const t = { seconds: 99 };
  const planned = planBackfill({
    liturgies: [{ id: 'a', data: {}, updateTime: t }],
  });
  assert.equal(planned.writes.length, 1);
  assert.equal(planned.writes[0].updateTime, t);
});

test('isConflict detects failed-precondition and ignores other errors', () => {
  assert.equal(isConflict({ code: 'failed-precondition' }), true);
  assert.equal(isConflict({ code: 9 }), true);
  assert.equal(isConflict({ message: 'FAILED_PRECONDITION: the stored updateTime does not match the required precondition' }), true);
  assert.equal(isConflict({ code: 'permission-denied' }), false);
  assert.equal(isConflict(new Error('network')), false);
});

function fakeDb(docs) {
  // docs: { 'col/id': { data, updateTime, exists } }
  const updates = [];
  return {
    updates,
    collection(col) {
      return {
        doc(id) {
          const key = `${col}/${id}`;
          return {
            get: async () => {
              const d = docs[key];
              if (!d || d.exists === false) return { exists: false };
              return { exists: true, data: () => ({ ...d.data }), updateTime: d.updateTime };
            },
            _key: key,
          };
        },
      };
    },
    batch() {
      const ops = [];
      return {
        update(ref, patch, opts) {
          ops.push({ key: ref._key, patch, opts });
        },
        commit: async () => {
          for (const op of ops) updates.push(op);
        },
      };
    },
  };
}

test('refreshWrites drops a doc the admin hid or deleted, and recomputes a still-missing patch', async () => {
  const stale = [
    { col: 'liturgies', id: 'hidden', patch: { visible: true, deletedAt: null }, updateTime: 't0' },
    { col: 'liturgies', id: 'gone', patch: { visible: true, deletedAt: null }, updateTime: 't0' },
    { col: 'liturgies', id: 'partial', patch: { visible: true, deletedAt: null }, updateTime: 't0' },
  ];
  const db = fakeDb({
    'liturgies/hidden': { data: { visible: false, deletedAt: { seconds: 1 } }, updateTime: 't1' },
    'liturgies/partial': { data: { visible: false }, updateTime: 't2' },
  });
  const next = await refreshWrites(db, stale);
  assert.deepEqual(next, [
    { col: 'liturgies', id: 'partial', patch: { deletedAt: null }, updateTime: 't2' },
  ]);
});

test('commitPart preconditions on lastUpdateTime and never resubmits a stale patch after a conflict', async () => {
  const docs = {
    'liturgies/a': { data: { visible: false, deletedAt: { seconds: 1 } }, updateTime: 't1' },
  };
  let commits = 0;
  const db = {
    collection(col) {
      return {
        doc(id) {
          return {
            _key: `${col}/${id}`,
            get: async () => {
              const d = docs[`${col}/${id}`];
              return { exists: true, data: () => ({ ...d.data }), updateTime: d.updateTime };
            },
          };
        },
      };
    },
    batch() {
      const ops = [];
      return {
        update(ref, patch, opts) { ops.push({ key: ref._key, patch, opts }); },
        commit: async () => {
          commits++;
          if (commits === 1) {
            const err = new Error('FAILED_PRECONDITION');
            err.code = 'failed-precondition';
            throw err;
          }
          db.applied = ops;
        },
      };
    },
  };
  const written = await commitPart(db, [
    { col: 'liturgies', id: 'a', patch: { visible: true, deletedAt: null }, updateTime: 't0' },
  ]);
  assert.equal(commits, 1, 'second commit skipped because the refreshed doc needs no patch');
  assert.equal(written, 0);
  assert.equal(db.applied, undefined);
});

test('commitPart retries a still-missing key with the fresh updateTime', async () => {
  const docs = {
    'pages/p': { data: { visible: true }, updateTime: 't1' },
  };
  let commits = 0;
  const applied = [];
  const db = {
    collection(col) {
      return {
        doc(id) {
          return {
            _key: `${col}/${id}`,
            get: async () => {
              const d = docs[`${col}/${id}`];
              return { exists: true, data: () => ({ ...d.data }), updateTime: d.updateTime };
            },
          };
        },
      };
    },
    batch() {
      const ops = [];
      return {
        update(ref, patch, opts) { ops.push({ key: ref._key, patch, opts }); },
        commit: async () => {
          commits++;
          if (commits === 1) {
            const err = new Error('the stored updateTime does not match the required precondition');
            throw err;
          }
          applied.push(...ops);
        },
      };
    },
  };
  const written = await commitPart(db, [
    { col: 'pages', id: 'p', patch: { visible: true, deletedAt: null }, updateTime: 't0' },
  ]);
  assert.equal(written, 1);
  assert.equal(commits, 2);
  assert.deepEqual(applied, [
    { key: 'pages/p', patch: { deletedAt: null }, opts: { lastUpdateTime: 't1' } },
  ]);
});
