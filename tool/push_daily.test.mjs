// Unit tests for 30-day trash purge in push_daily.js & firestore_rest.js (#146, Node 22+).
// Runs via: node --test tool/push_daily.test.mjs

import { describe, test } from 'node:test';
import assert from 'node:assert/strict';

import {
  GRPC_STATUS_FAILED_PRECONDITION,
  GRPC_STATUS_NOT_FOUND,
  GRPC_STATUS_OK,
  batchGetDocs,
  batchWriteDocs,
  buildDeleteWrite,
  buildPatchWrite,
  deleteDocument,
  queryExpiredSoftDeletes,
  toFirestoreFields,
} from './firestore_rest.js';
import {
  TRASH_COLLECTIONS,
  TRASH_QUERY_CONCURRENCY,
  extractInlineMediaIds,
  getCairoNow,
  purgeExpiredTrash,
  runDailySeasons,
} from './push_daily.js';

describe('firestore_rest trash helpers', () => {
  test('queryExpiredSoftDeletes builds LESS_THAN_OR_EQUAL query on deletedAt', async () => {
    let captured;
    const mockFetch = async (url, init) => {
      captured = { url, body: JSON.parse(init.body) };
      return new Response(JSON.stringify([{ readTime: '2026-11-28T00:00:00Z' }]), { status: 200 });
    };

    const res = await queryExpiredSoftDeletes('proj', 'tok', 'contact_messages', '2026-10-29T00:00:00.000Z', 15, mockFetch);
    assert.deepEqual(res, []);
    assert.ok(captured.url.endsWith('/projects/proj/databases/(default)/documents:runQuery'));
    assert.deepEqual(captured.body.structuredQuery, {
      from: [{ collectionId: 'contact_messages' }],
      where: {
        fieldFilter: {
          field: { fieldPath: 'deletedAt' },
          op: 'LESS_THAN_OR_EQUAL',
          value: { timestampValue: '2026-10-29T00:00:00.000Z' },
        },
      },
      orderBy: [{ field: { fieldPath: 'deletedAt' }, direction: 'ASCENDING' }],
      limit: 15,
    });
  });

  test('queryExpiredSoftDeletes includes select projection only when selectFields is non-empty', async () => {
    const bodies = [];
    const mockFetch = async (_url, init) => {
      bodies.push(JSON.parse(init.body));
      return new Response(JSON.stringify([{ readTime: '2026-11-28T00:00:00Z' }]), { status: 200 });
    };

    await queryExpiredSoftDeletes('proj', 'tok', 'saints', '2026-10-29T00:00:00.000Z', 10, mockFetch, [
      'deletedAt',
      'image',
      'gallery',
    ]);
    assert.deepEqual(bodies[0].structuredQuery.select, {
      fields: [{ fieldPath: 'deletedAt' }, { fieldPath: 'image' }, { fieldPath: 'gallery' }],
    });

    await queryExpiredSoftDeletes('proj', 'tok', 'saints', '2026-10-29T00:00:00.000Z', 10, mockFetch, []);
    assert.equal('select' in bodies[1].structuredQuery, false);
  });

  test('batchGetDocs omits mask by default and sends mask.fieldPaths when provided', async () => {
    const bodies = [];
    const mockFetch = async (_url, init) => {
      bodies.push(JSON.parse(init.body));
      return new Response(
        JSON.stringify([
          {
            found: {
              name: 'projects/proj/databases/(default)/documents/media/m1',
              updateTime: '2026-11-01T00:00:00Z',
              fields: toFirestoreFields({ refs: ['saints/s1'] }),
            },
          },
        ]),
        { status: 200 },
      );
    };

    await batchGetDocs('proj', 'tok', ['media/m1'], mockFetch);
    assert.equal('mask' in bodies[0], false);

    const maskedRes = await batchGetDocs('proj', 'tok', ['media/m1'], mockFetch, ['refs']);
    assert.deepEqual(bodies[1].mask, { fieldPaths: ['refs'] });
    assert.deepEqual(maskedRes.get('media/m1'), {
      data: { refs: ['saints/s1'] },
      updateTime: '2026-11-01T00:00:00Z',
    });

    await batchGetDocs('proj', 'tok', ['media/m1'], mockFetch, []);
    assert.equal('mask' in bodies[2], false);
  });

  test('deleteDocument treats 404 as idempotent and deletes 200', async () => {
    const mock404 = async () => new Response('not found', { status: 404 });
    const r404 = await deleteDocument('proj', 'tok', 'saints/missing', mock404);
    assert.deepEqual(r404, { deleted: false, status: 404 });

    const mock200 = async () => new Response('{}', { status: 200 });
    const r200 = await deleteDocument('proj', 'tok', 'saints/s1', mock200);
    assert.deepEqual(r200, { deleted: true, status: 200 });
  });

  test('buildDeleteWrite and buildPatchWrite construct expected Firestore Write payloads', () => {
    assert.deepEqual(buildDeleteWrite('proj', 'saints/s1'), {
      delete: 'projects/proj/databases/(default)/documents/saints/s1',
    });
    assert.deepEqual(buildDeleteWrite('proj', 'saints/s1', '2026-11-01T00:00:00Z'), {
      delete: 'projects/proj/databases/(default)/documents/saints/s1',
      currentDocument: { updateTime: '2026-11-01T00:00:00Z' },
    });
    assert.deepEqual(
      buildPatchWrite('proj', 'media/m1', { refs: ['a/1'] }, ['refs'], '2026-11-01T00:00:00Z'),
      {
        update: {
          name: 'projects/proj/databases/(default)/documents/media/m1',
          fields: toFirestoreFields({ refs: ['a/1'] }),
        },
        updateMask: { fieldPaths: ['refs'] },
        currentDocument: { updateTime: '2026-11-01T00:00:00Z' },
      },
    );
  });

  test('batchWriteDocs returns mixed status[] entries and throws on HTTP errors', async () => {
    let captured;
    const writes = [
      buildDeleteWrite('proj', 'saints/ok', '2026-11-01T00:00:00Z'),
      buildDeleteWrite('proj', 'saints/conflict', '2026-11-01T00:00:00Z'),
      buildDeleteWrite('proj', 'saints/missing'),
    ];
    const mockFetch = async (url, init) => {
      captured = { url, method: init.method, auth: init.headers.Authorization, body: JSON.parse(init.body) };
      return new Response(
        JSON.stringify({
          writeResults: [{}, {}, {}],
          status: [
            { code: GRPC_STATUS_OK },
            { code: GRPC_STATUS_FAILED_PRECONDITION, message: 'updateTime mismatch' },
            { code: GRPC_STATUS_NOT_FOUND, message: 'not found' },
          ],
        }),
        { status: 200 },
      );
    };

    const res = await batchWriteDocs('proj', 'tok', writes, mockFetch);
    assert.ok(captured.url.endsWith('/projects/proj/databases/(default)/documents:batchWrite'));
    assert.equal(captured.method, 'POST');
    assert.equal(captured.auth, 'Bearer tok');
    assert.deepEqual(captured.body, { writes });
    assert.equal(res.writeResults.length, 3);
    assert.equal(res.status[0].code, GRPC_STATUS_OK);
    assert.equal(res.status[1].code, GRPC_STATUS_FAILED_PRECONDITION);
    assert.equal(res.status[2].code, GRPC_STATUS_NOT_FOUND);

    const mockErr = async () => new Response('permission denied', { status: 403 });
    await assert.rejects(() => batchWriteDocs('proj', 'tok', writes, mockErr), /Firestore batchWrite failed \(403\)/);
  });
});

describe('extractInlineMediaIds', () => {
  test('extracts deduplicated inline mediaIds from image and gallery and skips URLs', () => {
    const ids = extractInlineMediaIds({
      image: { source: 'inline', mediaId: 'm_cover' },
      gallery: [
        { source: 'url', url: 'https://example.com/a.jpg' },
        { source: 'inline', mediaId: 'm_g1' },
        { source: 'inline', mediaId: 'm_cover' },
        { source: 'inline', mediaId: '../bad' },
      ],
    });
    assert.deepEqual(ids, ['m_cover', 'm_g1']);
  });
});

describe('purgeExpiredTrash', () => {
  const now = new Date('2026-11-28T16:00:00.000Z');
  const expired31d = '2026-10-28T15:59:59.000Z';
  const expiredExact30d = '2026-10-29T16:00:00.000Z';
  const fresh29d = '2026-10-30T16:00:00.000Z';
  const sa = { project_id: 'test-proj', client_email: 'x@test.iam.gserviceaccount.com', private_key: 'k' };

  function parseBatchWrite(init, { deletedPaths = [], patchedDocs = [], statusForWrite = null } = {}) {
    const body = JSON.parse(init.body);
    const status = body.writes.map((w) => {
      const s = statusForWrite ? statusForWrite(w) : { code: GRPC_STATUS_OK };
      const code = s?.code ?? GRPC_STATUS_OK;
      if (code === GRPC_STATUS_OK) {
        if (w.delete) deletedPaths.push(w.delete.split('/documents/')[1]);
        else if (w.update) patchedDocs.push({ rel: w.update.name.split('/documents/')[1], write: w });
      }
      return s;
    });
    return new Response(
      JSON.stringify({ writeResults: body.writes.map(() => ({})), status }),
      { status: 200 },
    );
  }

  test('covers all 12 content/page collections + contact_messages, purges >30d and skips <30d', async () => {
    assert.equal(TRASH_COLLECTIONS.length, 13);
    assert.ok(TRASH_COLLECTIONS.includes('contact_messages'));
    assert.ok(TRASH_COLLECTIONS.includes('pages'));
    assert.ok(TRASH_COLLECTIONS.includes('categories'));
    assert.ok(TRASH_COLLECTIONS.includes('entries'));

    const queriedCols = [];
    const deletedPaths = [];
    const patchedDocs = [];
    const mockFetch = async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const sq = JSON.parse(init.body).structuredQuery;
        const col = sq.from[0].collectionId;
        queriedCols.push(col);
        const docsByCol = {
          contact_messages: [
            {
              document: {
                name: 'projects/test-proj/databases/(default)/documents/contact_messages/msg-old',
                fields: toFirestoreFields({ deletedAt: new Date(expired31d), image: { source: 'inline', mediaId: 'msg-img' } }),
              },
            },
            {
              document: {
                name: 'projects/test-proj/databases/(default)/documents/contact_messages/msg-fresh',
                fields: toFirestoreFields({ deletedAt: new Date(fresh29d) }),
              },
            },
          ],
          saints: [
            {
              document: {
                name: 'projects/test-proj/databases/(default)/documents/saints/s-old',
                fields: toFirestoreFields({
                  deletedAt: new Date(expiredExact30d),
                  image: { source: 'inline', mediaId: 'med-1' },
                  gallery: [{ source: 'inline', mediaId: 'med-2' }],
                }),
              },
            },
          ],
          pages: [
            {
              document: {
                name: 'projects/test-proj/databases/(default)/documents/pages/p-null',
                fields: toFirestoreFields({ deletedAt: null }),
              },
            },
          ],
        };
        const items = docsByCol[col] || [{ readTime: now.toISOString() }];
        return new Response(JSON.stringify(items), { status: 200 });
      }
      if (init?.method === 'GET' && url.includes('/documents/admin_revisions')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.endsWith(':batchGet')) {
        const body = JSON.parse(init.body);
        const docs = body.documents.map((name) => {
          if (name.endsWith('/media/med-1')) {
            return {
              found: {
                name,
                updateTime: '2026-11-01T00:00:00Z',
                fields: toFirestoreFields({ refs: ['saints/s-old'] }),
              },
            };
          }
          if (name.endsWith('/media/med-2')) {
            return {
              found: {
                name,
                updateTime: '2026-11-01T00:00:00Z',
                fields: toFirestoreFields({ refs: ['saints/s-old', 'meetings/m-live'] }),
              },
            };
          }
          return { missing: name };
        });
        return new Response(JSON.stringify(docs), { status: 200 });
      }
      if (url.endsWith(':batchWrite')) {
        return parseBatchWrite(init, { deletedPaths, patchedDocs });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok' },
    );

    assert.deepEqual(queriedCols, TRASH_COLLECTIONS);
    assert.equal(res.status, 'ok');
    assert.equal(res.purgedCount, 2);
    assert.equal(res.mediaDeletedCount, 1);
    assert.equal(res.mediaRefsUpdatedCount, 1);
    assert.equal(res.capped, false);
    assert.deepEqual(deletedPaths, [
      'contact_messages/msg-old',
      'saints/s-old',
      'media/med-1',
    ]);
    assert.equal(patchedDocs.length, 1);
    assert.equal(patchedDocs[0].rel, 'media/med-2');
    assert.deepEqual(patchedDocs[0].write.update.fields.refs.arrayValue.values, [{ stringValue: 'meetings/m-live' }]);
  });

  test('never deletes legacy ref-less media or media kept by another admin_revision snapshot', async () => {
    const deletedPaths = [];
    const patchedDocs = [];
    const mockFetch = async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const col = JSON.parse(init.body).structuredQuery.from[0].collectionId;
        if (col === 'saints') {
          return new Response(
            JSON.stringify([
              {
                document: {
                  name: 'projects/test-proj/databases/(default)/documents/saints/s-old',
                  updateTime: '2026-10-28T16:00:00.000000Z',
                  fields: toFirestoreFields({
                    deletedAt: new Date(expiredExact30d),
                    image: { source: 'inline', mediaId: 'med-legacy' },
                    gallery: [
                      { source: 'inline', mediaId: 'med-rev-held' },
                      { source: 'inline', mediaId: 'med-orphan' },
                    ],
                  }),
                },
              },
            ]),
            { status: 200 },
          );
        }
        return new Response(JSON.stringify([{ readTime: now.toISOString() }]), { status: 200 });
      }
      if (init?.method === 'GET' && url.includes('/documents/admin_revisions')) {
        return new Response(
          JSON.stringify({
            documents: [
              {
                name: 'projects/test-proj/databases/(default)/documents/admin_revisions/saints__s-old',
                fields: toFirestoreFields({
                  collection: 'saints',
                  docId: 's-old',
                  previous: { image: { source: 'inline', mediaId: 'med-own-rev' } },
                }),
              },
              {
                name: 'projects/test-proj/databases/(default)/documents/admin_revisions/alerts__a1',
                fields: toFirestoreFields({
                  collection: 'alerts',
                  docId: 'a1',
                  previous: { image: { source: 'inline', mediaId: 'med-rev-held' } },
                }),
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (url.endsWith(':batchGet')) {
        const body = JSON.parse(init.body);
        const docs = body.documents.map((name) => {
          if (name.endsWith('/media/med-legacy')) {
            return {
              found: {
                name,
                updateTime: '2026-11-01T00:00:00Z',
                fields: toFirestoreFields({ contentType: 'image/webp' }),
              },
            };
          }
          if (name.endsWith('/media/med-rev-held')) {
            return {
              found: {
                name,
                updateTime: '2026-11-01T00:00:00Z',
                fields: toFirestoreFields({ refs: ['saints/s-old'] }),
              },
            };
          }
          if (name.endsWith('/media/med-orphan') || name.endsWith('/media/med-own-rev')) {
            return {
              found: {
                name,
                updateTime: '2026-11-01T00:00:00Z',
                fields: toFirestoreFields({ refs: ['saints/s-old'] }),
              },
            };
          }
          return { missing: name };
        });
        return new Response(JSON.stringify(docs), { status: 200 });
      }
      if (url.endsWith(':batchWrite')) {
        return parseBatchWrite(init, { deletedPaths, patchedDocs });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok' },
    );

    assert.equal(res.purgedCount, 1);
    assert.equal(res.mediaDeletedCount, 2); // med-orphan + med-own-rev
    assert.deepEqual(deletedPaths, [
      'saints/s-old',
      'admin_revisions/saints__s-old',
      'media/med-orphan',
      'media/med-own-rev',
    ]);
    assert.equal(patchedDocs.length, 1);
    assert.equal(patchedDocs[0].rel, 'media/med-rev-held');
    assert.deepEqual(patchedDocs[0].write.update.fields.refs.arrayValue.values, []);
  });

  test('respects updateTime conflict on media delete without counting as deleted', async () => {
    const deletedPaths = [];
    const mockFetch = async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const col = JSON.parse(init.body).structuredQuery.from[0].collectionId;
        if (col === 'saints') {
          return new Response(
            JSON.stringify([
              {
                document: {
                  name: 'projects/test-proj/databases/(default)/documents/saints/s-old',
                  updateTime: '2026-10-28T16:00:00.000000Z',
                  fields: toFirestoreFields({
                    deletedAt: new Date(expiredExact30d),
                    image: { source: 'inline', mediaId: 'med-raced' },
                  }),
                },
              },
            ]),
            { status: 200 },
          );
        }
        return new Response(JSON.stringify([{ readTime: now.toISOString() }]), { status: 200 });
      }
      if (init?.method === 'GET' && url.includes('/documents/admin_revisions')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.endsWith(':batchGet')) {
        return new Response(
          JSON.stringify([
            {
              found: {
                name: 'projects/test-proj/databases/(default)/documents/media/med-raced',
                updateTime: '2026-11-01T00:00:00Z',
                fields: toFirestoreFields({ refs: ['saints/s-old'] }),
              },
            },
          ]),
          { status: 200 },
        );
      }
      if (url.endsWith(':batchWrite')) {
        return parseBatchWrite(init, {
          deletedPaths,
          statusForWrite: (w) =>
            w.delete?.endsWith('/media/med-raced')
              ? { code: GRPC_STATUS_FAILED_PRECONDITION, message: 'FAILED_PRECONDITION' }
              : { code: GRPC_STATUS_OK },
        });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok' },
    );

    assert.equal(res.purgedCount, 1);
    assert.equal(res.mediaDeletedCount, 0);
    assert.equal(res.skippedConflicts, 1);
    assert.deepEqual(deletedPaths, ['saints/s-old']);
  });

  test('respects maxSubrequests cap without exceeding budget', async () => {
    const deletedPaths = [];
    const mockFetch = async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const sq = JSON.parse(init.body).structuredQuery;
        const col = sq.from[0].collectionId;
        if (col === 'contact_messages') {
          const docs = [];
          for (let i = 0; i < 10; i++) {
            docs.push({
              document: {
                name: `projects/test-proj/databases/(default)/documents/contact_messages/m${i}`,
                fields: toFirestoreFields({ deletedAt: new Date(expired31d) }),
              },
            });
          }
          return new Response(JSON.stringify(docs), { status: 200 });
        }
        return new Response(JSON.stringify([{ readTime: now.toISOString() }]), { status: 200 });
      }
      if (url.endsWith(':batchWrite')) {
        return parseBatchWrite(init, { deletedPaths });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    // With batchWrite, all 10 media-free contacts purge in 1 batchWrite (14 total).
    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok', maxSubrequests: 16 },
    );
    assert.equal(res.subrequests, 14);
    assert.equal(res.purgedCount, 10);
    assert.equal(res.capped, false);
    assert.equal(deletedPaths.length, 10);

    // When budget is exhausted right after discovery (13), no writes are issued.
    const cappedRes = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok', maxSubrequests: 13 },
    );
    assert.equal(cappedRes.subrequests, 13);
    assert.equal(cappedRes.purgedCount, 0);
    assert.equal(cappedRes.capped, true);
  });

  test('does not delete parent doc when remaining budget cannot cover all its inline media', async () => {
    const deletedPaths = [];
    const mockFetch = async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const col = JSON.parse(init.body).structuredQuery.from[0].collectionId;
        if (col === 'saints') {
          return new Response(
            JSON.stringify([
              {
                document: {
                  name: 'projects/test-proj/databases/(default)/documents/saints/s-media',
                  updateTime: '2026-10-28T16:00:00.000000Z',
                  fields: toFirestoreFields({
                    deletedAt: new Date(expired31d),
                    image: { source: 'inline', mediaId: 'med-a' },
                    gallery: [{ source: 'inline', mediaId: 'med-b' }],
                  }),
                },
              },
            ]),
            { status: 200 },
          );
        }
        if (col === 'alerts') {
          return new Response(
            JSON.stringify([
              {
                document: {
                  name: 'projects/test-proj/databases/(default)/documents/alerts/a-nomedia',
                  updateTime: '2026-10-29T16:00:00.000000Z',
                  fields: toFirestoreFields({ deletedAt: new Date(expiredExact30d) }),
                },
              },
            ]),
            { status: 200 },
          );
        }
        return new Response(JSON.stringify([{ readTime: now.toISOString() }]), { status: 200 });
      }
      if (url.endsWith(':batchWrite')) {
        return parseBatchWrite(init, { deletedPaths });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    // 13 queries + 3 remaining = 16 maxSubrequests.
    // Media-bearing candidates need 4 subrequests (admin_revisions + parent batchWrite
    // + media batchGet + cleanup batchWrite), so saints/s-media must NOT be deleted
    // while alerts/a-nomedia still purges in 1 batchWrite.
    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok', maxSubrequests: 16 },
    );
    assert.equal(res.capped, true);
    assert.equal(res.purgedCount, 1);
    assert.equal(res.mediaDeletedCount, 0);
    assert.equal(res.subrequests, 14);
    assert.deepEqual(deletedPaths, ['alerts/a-nomedia']);
  });

  test('skips a doc restored after the query (updateTime precondition) and keeps its media', async () => {
    const batchWrites = [];
    const mockFetch = async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const col = JSON.parse(init.body).structuredQuery.from[0].collectionId;
        if (col === 'saints') {
          return new Response(
            JSON.stringify([
              {
                document: {
                  name: 'projects/test-proj/databases/(default)/documents/saints/restored',
                  updateTime: '2026-10-28T16:00:00.000000Z',
                  fields: toFirestoreFields({ deletedAt: new Date(expired31d), image: { source: 'inline', mediaId: 'keep-me' } }),
                },
              },
            ]),
            { status: 200 },
          );
        }
        return new Response(JSON.stringify([{ readTime: now.toISOString() }]), { status: 200 });
      }
      if (init?.method === 'GET' && url.includes('/documents/admin_revisions')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.endsWith(':batchWrite')) {
        batchWrites.push(JSON.parse(init.body).writes);
        return parseBatchWrite(init, {
          statusForWrite: () => ({ code: GRPC_STATUS_FAILED_PRECONDITION, message: 'FAILED_PRECONDITION' }),
        });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok' },
    );
    assert.equal(batchWrites.length, 1);
    assert.deepEqual(batchWrites[0], [
      {
        delete: 'projects/test-proj/databases/(default)/documents/saints/restored',
        currentDocument: { updateTime: '2026-10-28T16:00:00.000000Z' },
      },
    ]);
    assert.equal(res.purgedCount, 0);
    assert.equal(res.skippedConflicts, 1);
    assert.equal(res.mediaDeletedCount, 0);
  });

  test('purges two 8-image gallery candidates completely in 17 subrequests (capped: false)', async () => {
    const deletedPaths = [];
    const gallery1 = Array.from({ length: 8 }, (_, i) => ({ source: 'inline', mediaId: `g1-img-${i}` }));
    const gallery2 = Array.from({ length: 8 }, (_, i) => ({ source: 'inline', mediaId: `g2-img-${i}` }));
    const mockFetch = async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const col = JSON.parse(init.body).structuredQuery.from[0].collectionId;
        if (col === 'saints') {
          return new Response(
            JSON.stringify([
              {
                document: {
                  name: 'projects/test-proj/databases/(default)/documents/saints/gal-1',
                  updateTime: '2026-10-28T16:00:00.000000Z',
                  fields: toFirestoreFields({ deletedAt: new Date(expired31d), gallery: gallery1 }),
                },
              },
            ]),
            { status: 200 },
          );
        }
        if (col === 'alerts') {
          return new Response(
            JSON.stringify([
              {
                document: {
                  name: 'projects/test-proj/databases/(default)/documents/alerts/gal-2',
                  updateTime: '2026-10-28T16:00:00.000000Z',
                  fields: toFirestoreFields({ deletedAt: new Date(expiredExact30d), gallery: gallery2 }),
                },
              },
            ]),
            { status: 200 },
          );
        }
        return new Response(JSON.stringify([{ readTime: now.toISOString() }]), { status: 200 });
      }
      if (init?.method === 'GET' && url.includes('/documents/admin_revisions')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.endsWith(':batchGet')) {
        const body = JSON.parse(init.body);
        const docs = body.documents.map((name) => {
          const owner = name.includes('/g1-img-') ? 'saints/gal-1' : 'alerts/gal-2';
          return {
            found: {
              name,
              updateTime: '2026-11-01T00:00:00Z',
              fields: toFirestoreFields({ refs: [owner] }),
            },
          };
        });
        return new Response(JSON.stringify(docs), { status: 200 });
      }
      if (url.endsWith(':batchWrite')) {
        return parseBatchWrite(init, { deletedPaths });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok' },
    );
    assert.equal(res.purgedCount, 2);
    assert.equal(res.mediaDeletedCount, 16);
    assert.equal(res.mediaRefsUpdatedCount, 0);
    assert.equal(res.capped, false);
    assert.equal(res.subrequests, 17); // 13 discovery + 1 revisions + 1 parent batchWrite + 1 batchGet + 1 cleanup batchWrite
    assert.equal(deletedPaths.length, 18);
  });

  test('deletes shared media doc referenced by two purged candidates in one write instead of patch-then-delete', async () => {
    const batchWriteCalls = [];
    const deletedPaths = [];
    const patchedDocs = [];
    const mockFetch = async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const col = JSON.parse(init.body).structuredQuery.from[0].collectionId;
        if (col === 'saints') {
          return new Response(
            JSON.stringify([
              {
                document: {
                  name: 'projects/test-proj/databases/(default)/documents/saints/s1',
                  updateTime: '2026-10-28T16:00:00.000000Z',
                  fields: toFirestoreFields({
                    deletedAt: new Date(expired31d),
                    image: { source: 'inline', mediaId: 'med-shared' },
                    gallery: [{ source: 'inline', mediaId: 'med-kept' }],
                  }),
                },
              },
            ]),
            { status: 200 },
          );
        }
        if (col === 'alerts') {
          return new Response(
            JSON.stringify([
              {
                document: {
                  name: 'projects/test-proj/databases/(default)/documents/alerts/a1',
                  updateTime: '2026-10-28T16:00:00.000000Z',
                  fields: toFirestoreFields({
                    deletedAt: new Date(expiredExact30d),
                    image: { source: 'inline', mediaId: 'med-shared' },
                  }),
                },
              },
            ]),
            { status: 200 },
          );
        }
        return new Response(JSON.stringify([{ readTime: now.toISOString() }]), { status: 200 });
      }
      if (init?.method === 'GET' && url.includes('/documents/admin_revisions')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.endsWith(':batchGet')) {
        const body = JSON.parse(init.body);
        assert.equal(body.documents.length, 2); // deduplicated across both parents
        const docs = body.documents.map((name) => {
          if (name.endsWith('/media/med-shared')) {
            return {
              found: {
                name,
                updateTime: '2026-11-01T00:00:00Z',
                fields: toFirestoreFields({ refs: ['saints/s1', 'alerts/a1'] }),
              },
            };
          }
          return {
            found: {
              name,
              updateTime: '2026-11-01T00:00:00Z',
              fields: toFirestoreFields({ refs: ['saints/s1', 'meetings/m-live'] }),
            },
          };
        });
        return new Response(JSON.stringify(docs), { status: 200 });
      }
      if (url.endsWith(':batchWrite')) {
        batchWriteCalls.push(JSON.parse(init.body).writes);
        return parseBatchWrite(init, { deletedPaths, patchedDocs });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok' },
    );
    assert.equal(res.purgedCount, 2);
    assert.equal(res.mediaDeletedCount, 1);
    assert.equal(res.mediaRefsUpdatedCount, 1);
    assert.equal(batchWriteCalls.length, 2);
    // Cleanup batch contains exactly 1 delete for med-shared and 1 update for med-kept
    const cleanupWrites = batchWriteCalls[1];
    assert.equal(cleanupWrites.length, 2);
    assert.ok(deletedPaths.includes('media/med-shared'));
    assert.equal(patchedDocs.length, 1);
    assert.equal(patchedDocs[0].rel, 'media/med-kept');
    assert.deepEqual(patchedDocs[0].write.update.fields.refs.arrayValue.values, [{ stringValue: 'meetings/m-live' }]);
  });

  test('isolates per-document parent conflict so sibling parent still purges and cleans up its media', async () => {
    const deletedPaths = [];
    const batchGetDocsRequested = [];
    const mockFetch = async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const col = JSON.parse(init.body).structuredQuery.from[0].collectionId;
        if (col === 'saints') {
          return new Response(
            JSON.stringify([
              {
                document: {
                  name: 'projects/test-proj/databases/(default)/documents/saints/restored',
                  updateTime: '2026-10-28T16:00:00.000000Z',
                  fields: toFirestoreFields({
                    deletedAt: new Date(expired31d),
                    image: { source: 'inline', mediaId: 'med-keep' },
                  }),
                },
              },
              {
                document: {
                  name: 'projects/test-proj/databases/(default)/documents/saints/purged',
                  updateTime: '2026-10-28T16:00:00.000000Z',
                  fields: toFirestoreFields({
                    deletedAt: new Date(expiredExact30d),
                    image: { source: 'inline', mediaId: 'med-del' },
                  }),
                },
              },
            ]),
            { status: 200 },
          );
        }
        return new Response(JSON.stringify([{ readTime: now.toISOString() }]), { status: 200 });
      }
      if (init?.method === 'GET' && url.includes('/documents/admin_revisions')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.endsWith(':batchGet')) {
        const body = JSON.parse(init.body);
        batchGetDocsRequested.push(...body.documents);
        return new Response(
          JSON.stringify(
            body.documents.map((name) => ({
              found: {
                name,
                updateTime: '2026-11-01T00:00:00Z',
                fields: toFirestoreFields({ refs: ['saints/purged'] }),
              },
            })),
          ),
          { status: 200 },
        );
      }
      if (url.endsWith(':batchWrite')) {
        return parseBatchWrite(init, {
          deletedPaths,
          statusForWrite: (w) =>
            w.delete?.endsWith('/saints/restored')
              ? { code: GRPC_STATUS_FAILED_PRECONDITION, message: 'FAILED_PRECONDITION' }
              : { code: GRPC_STATUS_OK },
        });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok' },
    );
    assert.equal(res.purgedCount, 1);
    assert.equal(res.skippedConflicts, 1);
    assert.equal(res.mediaDeletedCount, 1);
    assert.deepEqual(batchGetDocsRequested, ['projects/test-proj/databases/(default)/documents/media/med-del']);
    assert.deepEqual(deletedPaths, ['saints/purged', 'media/med-del']);
  });

  test('dryRun queries without issuing batchWrite or DELETE requests', async () => {
    let writes = 0;
    const mockFetch = async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const sq = JSON.parse(init.body).structuredQuery;
        const col = sq.from[0].collectionId;
        if (col === 'alerts') {
          return new Response(
            JSON.stringify([
              {
                document: {
                  name: 'projects/test-proj/databases/(default)/documents/alerts/a1',
                  fields: toFirestoreFields({ deletedAt: new Date(expired31d) }),
                },
              },
            ]),
            { status: 200 },
          );
        }
        return new Response(JSON.stringify([{ readTime: now.toISOString() }]), { status: 200 });
      }
      if (init?.method === 'DELETE' || url.endsWith(':batchWrite')) {
        writes++;
        return new Response('{}', { status: 200 });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok', dryRun: true },
    );
    assert.equal(writes, 0);
    assert.equal(res.dryRun, true);
    assert.equal(res.purgedCount, 1);
  });
});

describe('runDailySeasons announceUpcoming & announceFrom (#142)', () => {
  const features = {
    push: true,
    pushTypes: ['seasons'],
    notifyTypes: [
      ['seasons', '07:00', '3', 'موسم {season}', 'Season {season}', 'بعد {days} أيام', 'In {days} days'].join('\x1f'),
    ],
  };

  function makeFetch(seasonsList) {
    return async () =>
      new Response(
        JSON.stringify({
          documents: seasonsList.map((s) => ({
            name: `projects/p/databases/(default)/documents/seasons/${s.id}`,
            fields: toFirestoreFields(s.data),
          })),
        }),
        { status: 200 },
      );
  }

  test('skips pre-season alert when announceUpcoming is false or now < announceFrom, fires once announceFrom passes and on startsAt', async () => {
    // 2027-01-03 08:00 Cairo (UTC+2) = 06:00Z -> 3 days before 2027-01-06
    const threeDaysBefore = new Date('2027-01-03T06:00:00.000Z');
    const startsAt = new Date('2027-01-06T00:00:00.000Z'); // 02:00 Cairo on 2027-01-06

    const seasons = [
      {
        id: 'draft-off',
        data: { key: 'nativity', nameAr: 'مسودة', nameEn: 'Draft', active: true, announceUpcoming: false, startsAt },
      },
      {
        id: 'gated-future',
        data: {
          key: 'nativity',
          nameAr: 'مؤجل',
          nameEn: 'Gated',
          active: true,
          announceUpcoming: true,
          announceFrom: new Date('2027-01-04T06:00:00.000Z'),
          startsAt,
        },
      },
      {
        id: 'ready-now',
        data: {
          key: 'nativity',
          nameAr: 'جاهز',
          nameEn: 'Ready',
          active: true,
          announceUpcoming: true,
          announceFrom: new Date('2027-01-03T06:00:00.000Z'),
          startsAt,
        },
      },
      {
        id: 'legacy-missing',
        data: { key: 'nativity', nameAr: 'قديم', nameEn: 'Legacy', active: true, startsAt },
      },
    ];

    const resBefore = await runDailySeasons('p', 'tok', features, {}, [], makeFetch(seasons), threeDaysBefore);
    assert.deepEqual(
      resBefore.alerts.map((a) => a.seasonId),
      ['ready-now', 'legacy-missing'],
    );

    // On startsAt day (2027-01-06 08:00 Cairo = 06:00Z), daysRemaining === 0 fires even for draft-off because active season goes live.
    const startDay = new Date('2027-01-06T06:00:00.000Z');
    const resStart = await runDailySeasons('p', 'tok', features, {}, [], makeFetch([seasons[0]]), startDay);
    assert.equal(resStart.alerts.length, 1);
    assert.equal(resStart.alerts[0].seasonId, 'draft-off');
    assert.equal(resStart.alerts[0].daysRemaining, 0);
  });

  test('ADR-141 owner test: active future season with announceUpcoming false has zero pre-season effect', async () => {
    // 3 days before startsAt: no alert (announceUpcoming gate), exactly as before ADR-141.
    const threeDaysBefore = new Date('2027-01-03T06:00:00.000Z');
    const startsAt = new Date('2027-01-06T00:00:00.000Z');
    const seasonFetch = makeFetch([
      {
        id: 'future-draft',
        data: { key: 'nativity', nameAr: 'مسودة', nameEn: 'Draft', active: true, announceUpcoming: false, startsAt },
      },
    ]);
    const res = await runDailySeasons('p', 'tok', features, {}, [], seasonFetch, threeDaysBefore);
    assert.deepEqual(res.alerts, []);
  });

  test('runDailySeasons increments subrequestBudget and short-circuits when cap reached', async () => {
    const now = new Date('2027-01-03T06:00:00.000Z');
    let fetchCalls = 0;
    const countingFetch = async () => {
      fetchCalls++;
      return new Response(JSON.stringify({ documents: [] }), { status: 200 });
    };

    const budgetOk = { count: 4, max: 35 };
    const resOk = await runDailySeasons('p', 'tok', features, {}, [], countingFetch, now, budgetOk);
    assert.equal(resOk.skippedReason, undefined);
    assert.equal(fetchCalls, 1);
    assert.equal(budgetOk.count, 5);

    const budgetCapped = { count: 35, max: 35 };
    const resCap = await runDailySeasons(
      'p',
      'tok',
      features,
      { lastSeasonDate: '2027-01-02' },
      [],
      countingFetch,
      now,
      budgetCapped,
    );
    assert.deepEqual(resCap, {
      alerts: [],
      lastSeasonDate: '2027-01-02',
      skippedReason: 'subrequest_cap',
    });
    assert.equal(fetchCalls, 1);
    assert.equal(budgetCapped.count, 35);
  });

  test('runDailySeasons retries partial season alerts with topicsSent and skips complete or legacy partial entries', async () => {
    const now = new Date('2027-01-06T06:00:00.000Z');
    const startsAt = new Date('2027-01-06T00:00:00.000Z');
    const seasonFetch = makeFetch([
      { id: 'nativity', data: { key: 'nativity', nameAr: 'الميلاد', nameEn: 'Nativity', active: true, startsAt } },
    ]);

    const partialWithTopicsLog = [
      `season:nativity:2027-01-06:0\x1f2027-01-06T06:00:00Z\x1fpartial\x1fالميلاد\x1fcron\x1fapp_seasons_ar,app_seasons_en,web_seasons_ar`,
    ];
    const resPartial = await runDailySeasons('p', 'tok', features, {}, partialWithTopicsLog, seasonFetch, now);
    assert.equal(resPartial.alerts.length, 1);

    const legacyPartialLog = [`season:nativity:2027-01-06:0\x1f2027-01-06T06:00:00Z\x1fpartial\x1fالميلاد\x1fcron`];
    const resLegacy = await runDailySeasons('p', 'tok', features, {}, legacyPartialLog, seasonFetch, now);
    assert.equal(resLegacy.alerts.length, 0);

    const completeLog = [
      `season:nativity:2027-01-06:0\x1f2027-01-06T06:00:00Z\x1fcomplete\x1fالميلاد\x1fcron\x1fapp_seasons_ar,app_seasons_en,web_seasons_ar,web_seasons_en\x1f1`,
    ];
    const resComplete = await runDailySeasons('p', 'tok', features, {}, completeLog, seasonFetch, now);
    assert.equal(resComplete.alerts.length, 0);

    // Cairo date rollover: yesterday's partial (daysRemaining = 3) is not retried today (daysRemaining = 0)
    const yesterdayPartial = [
      `season:nativity:2027-01-06:3\x1f2027-01-03T06:00:00Z\x1fpartial\x1fالميلاد\x1fcron\x1fapp_seasons_ar\x1f1`,
    ];
    const resRollover = await runDailySeasons('p', 'tok', features, {}, yesterdayPartial, seasonFetch, now);
    assert.equal(resRollover.alerts.length, 1);
    assert.equal(resRollover.alerts[0].logKey, 'season:nativity:2027-01-06:0');
    assert.deepEqual(resRollover.alerts[0].topicsSent, []);
  });
});

describe('PR 8.2c: fakeFetch request-count parity', () => {
  const now = new Date('2026-11-28T16:00:00.000Z');
  const expired31d = '2026-10-28T15:59:59.000Z';
  const sa = { project_id: 'test-proj', client_email: 'x@test.iam.gserviceaccount.com', private_key: 'k' };

  function makeCounterFetch(handler) {
    const counts = { queries: 0, gets: 0, batchGets: 0, batchWrites: 0, patches: 0, deletes: 0, total: 0 };
    const fetchImpl = async (url, init = {}) => {
      counts.total++;
      const method = (init.method || 'GET').toUpperCase();
      if (url.endsWith(':runQuery')) counts.queries++;
      else if (url.endsWith(':batchGet')) counts.batchGets++;
      else if (url.endsWith(':batchWrite')) counts.batchWrites++;
      else if (method === 'GET') counts.gets++;
      else if (method === 'PATCH') counts.patches++;
      else if (method === 'DELETE') counts.deletes++;
      return handler(url, init);
    };
    return { counts, fetchImpl };
  }

  test('runDailySeasons issues 0 requests when gated and 1 GET when active', async () => {
    const activeNow = new Date('2027-01-03T06:00:00.000Z'); // 08:00 Cairo
    const features = {
      push: true,
      pushTypes: ['seasons'],
      notifyTypes: [['seasons', '07:00', '3'].join('\x1f')],
    };

    const gatedCases = [
      [{ push: false, pushTypes: ['seasons'] }, {}, activeNow, 'push_disabled'],
      [{ push: true, pushTypes: [] }, {}, activeNow, 'seasons_type_disabled'],
      [features, {}, new Date('2027-01-03T04:30:00.000Z'), 'before_scheduled_time'],
      [features, {}, new Date('2027-01-03T20:30:00.000Z'), 'quiet_hours'],
      [features, { lastSeasonDate: '2027-01-03' }, activeNow, 'already_run_today'],
    ];

    for (const [f, h, t, expectedReason] of gatedCases) {
      const { counts, fetchImpl } = makeCounterFetch(async () => new Response('{}', { status: 200 }));
      const budget = { count: 0, max: 35 };
      const res = await runDailySeasons('p', 'tok', f, h, [], fetchImpl, t, budget);
      assert.equal(res.skippedReason, expectedReason);
      assert.deepEqual(counts, { queries: 0, gets: 0, batchGets: 0, batchWrites: 0, patches: 0, deletes: 0, total: 0 });
      assert.equal(budget.count, 0);
    }

    const { counts: activeCounts, fetchImpl: activeFetch } = makeCounterFetch(
      async () => new Response(JSON.stringify({ documents: [] }), { status: 200 }),
    );
    const activeBudget = { count: 2, max: 35 };
    const activeRes = await runDailySeasons('p', 'tok', features, {}, [], activeFetch, activeNow, activeBudget);
    assert.equal(activeRes.skippedReason, undefined);
    assert.deepEqual(activeCounts, { queries: 0, gets: 1, batchGets: 0, batchWrites: 0, patches: 0, deletes: 0, total: 1 });
    assert.equal(activeBudget.count, 3);
  });

  function makeRunQueryResponse(col, docsByCol) {
    const items = docsByCol[col] || [{ readTime: now.toISOString() }];
    return new Response(JSON.stringify(items), { status: 200 });
  }

  function docEntry(path, fields, updateTime) {
    return {
      document: {
        name: `projects/test-proj/databases/(default)/documents/${path}`,
        ...(updateTime ? { updateTime } : {}),
        fields: toFirestoreFields(fields),
      },
    };
  }

  test('purgeExpiredTrash dryRun issues 13 queries and 0 writes', async () => {
    const { counts, fetchImpl } = makeCounterFetch(async (_url, init) => {
      const col = JSON.parse(init.body).structuredQuery.from[0].collectionId;
      return makeRunQueryResponse(col, {
        alerts: [docEntry('alerts/a1', { deletedAt: new Date(expired31d) })],
      });
    });

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl, now, mintToken: async () => 'tok', dryRun: true },
    );
    assert.equal(res.subrequests, 13);
    assert.deepEqual(counts, { queries: 13, gets: 0, batchGets: 0, batchWrites: 0, patches: 0, deletes: 0, total: 13 });
  });

  test('purgeExpiredTrash conflict on parent delete issues 13 queries, 1 revisions GET, 1 batchWrite', async () => {
    const { counts, fetchImpl } = makeCounterFetch(async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const col = JSON.parse(init.body).structuredQuery.from[0].collectionId;
        return makeRunQueryResponse(col, {
          saints: [
            docEntry(
              'saints/s-restored',
              { deletedAt: new Date(expired31d), image: { source: 'inline', mediaId: 'm1' } },
              '2026-10-28T16:00:00.000000Z',
            ),
          ],
        });
      }
      if (init?.method === 'GET' && url.includes('/documents/admin_revisions')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.endsWith(':batchWrite')) {
        const body = JSON.parse(init.body);
        return new Response(
          JSON.stringify({
            writeResults: body.writes.map(() => ({})),
            status: body.writes.map(() => ({ code: GRPC_STATUS_FAILED_PRECONDITION, message: 'FAILED_PRECONDITION' })),
          }),
          { status: 200 },
        );
      }
      throw new Error(`Unexpected fetch: ${url}`);
    });

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl, now, mintToken: async () => 'tok' },
    );
    assert.equal(res.skippedConflicts, 1);
    assert.equal(res.subrequests, 15);
    assert.deepEqual(counts, { queries: 13, gets: 1, batchGets: 0, batchWrites: 1, patches: 0, deletes: 0, total: 15 });
  });

  test('purgeExpiredTrash batches 10 expired contacts into 1 batchWrite (14 total subrequests)', async () => {
    const expiredContacts = Array.from({ length: 10 }, (_, i) =>
      docEntry(`contact_messages/m${i}`, { deletedAt: new Date(expired31d) }),
    );
    const { counts, fetchImpl } = makeCounterFetch(async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const col = JSON.parse(init.body).structuredQuery.from[0].collectionId;
        return makeRunQueryResponse(col, { contact_messages: expiredContacts });
      }
      if (url.endsWith(':batchWrite')) {
        const body = JSON.parse(init.body);
        return new Response(
          JSON.stringify({
            writeResults: body.writes.map(() => ({})),
            status: body.writes.map(() => ({ code: GRPC_STATUS_OK })),
          }),
          { status: 200 },
        );
      }
      throw new Error(`Unexpected fetch: ${url}`);
    });

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl, now, mintToken: async () => 'tok', maxSubrequests: 16 },
    );
    assert.equal(res.capped, false);
    assert.equal(res.purgedCount, 10);
    assert.equal(res.subrequests, 14);
    assert.deepEqual(counts, { queries: 13, gets: 0, batchGets: 0, batchWrites: 1, patches: 0, deletes: 0, total: 14 });
  });

  function makeMediaBatchGetResponse(body) {
    const docs = body.documents.map((name) => ({
      found: {
        name,
        updateTime: '2026-11-01T00:00:00Z',
        fields: toFirestoreFields({
          refs: name.endsWith('/media/med-1') ? ['saints/s-old'] : ['saints/s-old', 'meetings/m-live'],
        }),
      },
    }));
    return new Response(JSON.stringify(docs), { status: 200 });
  }

  function makeBatchWriteOkResponse(init) {
    const body = JSON.parse(init.body);
    return new Response(
      JSON.stringify({
        writeResults: body.writes.map(() => ({})),
        status: body.writes.map(() => ({ code: GRPC_STATUS_OK })),
      }),
      { status: 200 },
    );
  }

  function handleMediaRefNonQuery(url, init, method) {
    if (method === 'GET' && url.includes('/documents/admin_revisions')) {
      return new Response(JSON.stringify({ documents: [] }), { status: 200 });
    }
    if (url.endsWith(':batchGet')) return makeMediaBatchGetResponse(JSON.parse(init.body));
    if (url.endsWith(':batchWrite')) return makeBatchWriteOkResponse(init);
    throw new Error(`Unexpected fetch: ${url}`);
  }

  function makeMediaRefCountHandler() {
    const saintsEntry = docEntry('saints/s-old', {
      deletedAt: new Date(expired31d),
      image: { source: 'inline', mediaId: 'med-1' },
      gallery: [{ source: 'inline', mediaId: 'med-2' }],
    });
    return async (url, init) => {
      const method = (init?.method || 'GET').toUpperCase();
      if (url.endsWith(':runQuery')) {
        return makeRunQueryResponse(JSON.parse(init.body).structuredQuery.from[0].collectionId, {
          saints: [saintsEntry],
        });
      }
      return handleMediaRefNonQuery(url, init, method);
    };
  }

  test('purgeExpiredTrash media ref-counting issues 13 queries, 1 GET, 1 batchGet, 2 batchWrites', async () => {
    const { counts, fetchImpl } = makeCounterFetch(makeMediaRefCountHandler());

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl, now, mintToken: async () => 'tok' },
    );
    assert.equal(res.purgedCount, 1);
    assert.equal(res.mediaDeletedCount, 1);
    assert.equal(res.mediaRefsUpdatedCount, 1);
    assert.equal(res.subrequests, 17);
    assert.deepEqual(counts, { queries: 13, gets: 1, batchGets: 1, batchWrites: 2, patches: 0, deletes: 0, total: 17 });
  });
});

describe('purgeExpiredTrash field masks and bounded parallel queries', () => {
  const now = new Date('2026-11-28T16:00:00.000Z');
  const expired31d = '2026-10-28T15:59:59.000Z';
  const sa = { project_id: 'test-proj', client_email: 'x@test.iam.gserviceaccount.com', private_key: 'k' };

  function makeFoundEntry(path, fields) {
    const found = {
      name: `projects/test-proj/databases/(default)/documents/${path}`,
      updateTime: '2026-11-01T00:00:00Z',
    };
    if (fields) found.fields = toFirestoreFields(fields);
    return { found };
  }

  function makeExpiredQueryDoc(path, fields) {
    return {
      document: {
        name: `projects/test-proj/databases/(default)/documents/${path}`,
        updateTime: '2026-10-28T16:00:00.000000Z',
        fields: toFirestoreFields(fields),
      },
    };
  }

  function resolveMaskTestMedia(name) {
    if (name.endsWith('/media/med-legacy')) {
      // Firestore omits `fields` when a masked field does not exist on a legacy document.
      return { found: { name, updateTime: '2026-11-01T00:00:00Z' } };
    }
    if (name.endsWith('/media/med-orphan')) {
      return {
        found: {
          name,
          updateTime: '2026-11-01T00:00:00Z',
          fields: toFirestoreFields({ refs: ['saints/s-old'] }),
        },
      };
    }
    return { missing: name };
  }

  function createMaskInspectionFetch(records) {
    const expiredDocsByCol = {
      saints: [
        makeExpiredQueryDoc('saints/s-old', {
          deletedAt: new Date(expired31d),
          image: { source: 'inline', mediaId: 'med-legacy' },
          gallery: [{ source: 'inline', mediaId: 'med-orphan' }],
        }),
      ],
      alerts: [makeExpiredQueryDoc('alerts/a-nomedia', { deletedAt: new Date(expired31d) })],
    };

    return async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const sq = JSON.parse(init.body).structuredQuery;
        const col = sq.from[0].collectionId;
        records.selectByCol.set(col, sq.select?.fields);
        const rows = expiredDocsByCol[col] || [{ readTime: now.toISOString() }];
        return new Response(JSON.stringify(rows), { status: 200 });
      }
      if (url.endsWith(':batchGet')) {
        const body = JSON.parse(init.body);
        records.batchGetBodies.push(body);
        return new Response(JSON.stringify(body.documents.map(resolveMaskTestMedia)), { status: 200 });
      }
      if (init?.method === 'GET' && url.includes('/documents/admin_revisions')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (url.endsWith(':batchWrite')) {
        const body = JSON.parse(init.body);
        for (const w of body.writes) {
          if (w.delete) records.deletedPaths.push(w.delete.split('/documents/')[1]);
          else if (w.update) records.patchedPaths.push(w.update.name.split('/documents/')[1]);
        }
        return new Response(
          JSON.stringify({
            writeResults: body.writes.map(() => ({})),
            status: body.writes.map(() => ({ code: GRPC_STATUS_OK })),
          }),
          { status: 200 },
        );
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };
  }

  async function runTrashWithBudget(maxSubrequests) {
    const queriedCols = [];
    let inFlight = 0;
    let maxInFlight = 0;

    const mockFetch = async (url, init) => {
      if (!url.endsWith(':runQuery')) throw new Error(`Unexpected fetch: ${url}`);
      queriedCols.push(JSON.parse(init.body).structuredQuery.from[0].collectionId);
      inFlight++;
      maxInFlight = Math.max(maxInFlight, inFlight);
      await new Promise((resolve) => setTimeout(resolve, 5));
      inFlight--;
      return new Response(JSON.stringify([{ readTime: now.toISOString() }]), { status: 200 });
    };

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok', maxSubrequests },
    );
    return { res, queriedCols, maxInFlight };
  }

  async function measureBatchGetAvgMs(docPaths, mockFetch, maskFieldPaths, iterations) {
    let result;
    const start = performance.now();
    for (let i = 0; i < iterations; i++) {
      result = await batchGetDocs('test-proj', 'tok', docPaths, mockFetch, maskFieldPaths);
    }
    return { result, avgMs: (performance.now() - start) / iterations };
  }

  test('sends expected select.fields and mask.fieldPaths while keeping legacy ref-less media untouched', async () => {
    const records = {
      selectByCol: new Map(),
      batchGetBodies: [],
      deletedPaths: [],
      patchedPaths: [],
    };

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: createMaskInspectionFetch(records), now, mintToken: async () => 'tok' },
    );

    assert.deepEqual(records.selectByCol.get('contact_messages'), [{ fieldPath: 'deletedAt' }]);
    const contentCollections = TRASH_COLLECTIONS.filter((col) => col !== 'contact_messages');
    for (const col of contentCollections) {
      assert.deepEqual(
        records.selectByCol.get(col),
        [{ fieldPath: 'deletedAt' }, { fieldPath: 'image' }, { fieldPath: 'gallery' }],
        `unexpected select projection for ${col}`,
      );
    }

    assert.equal(records.batchGetBodies.length, 1);
    assert.deepEqual(records.batchGetBodies[0].mask, { fieldPaths: ['refs'] });
    assert.equal(res.purgedCount, 2);
    assert.equal(res.mediaDeletedCount, 1);
    assert.deepEqual(records.patchedPaths, []);
    assert.deepEqual(records.deletedPaths, ['alerts/a-nomedia', 'saints/s-old', 'media/med-orphan']);
  });

  test('queries TRASH_COLLECTIONS in bounded parallel batches of up to 6 and caps maxSubrequests accurately', async () => {
    const cases = [
      { budget: 35, expectedCount: TRASH_COLLECTIONS.length, expectedMaxInFlight: TRASH_QUERY_CONCURRENCY, capped: false },
      { budget: 13, expectedCount: TRASH_COLLECTIONS.length, expectedMaxInFlight: TRASH_QUERY_CONCURRENCY, capped: false },
      { budget: 12, expectedCount: 12, expectedMaxInFlight: TRASH_QUERY_CONCURRENCY, capped: true },
      { budget: 8, expectedCount: 8, expectedMaxInFlight: TRASH_QUERY_CONCURRENCY, capped: true },
      { budget: 4, expectedCount: 4, expectedMaxInFlight: 4, capped: true },
      { budget: 0, expectedCount: 0, expectedMaxInFlight: 0, capped: true },
    ];

    for (const { budget, expectedCount, expectedMaxInFlight, capped } of cases) {
      const { res, queriedCols, maxInFlight } = await runTrashWithBudget(budget);
      assert.deepEqual(queriedCols, TRASH_COLLECTIONS.slice(0, expectedCount));
      assert.equal(maxInFlight, expectedMaxInFlight);
      assert.equal(res.subrequests, expectedCount);
      assert.equal(res.capped, capped);
    }
  });

  test('benchmark: refs field mask reduces batchGet payload bytes and JSON.parse time', async () => {
    const docPaths = Array.from({ length: 10 }, (_, i) => `media/med-${i}`);
    // Matches MediaLimits.maxBase64Chars (950,000 chars) in lib/domain/media.dart.
    const largeBase64 = 'A'.repeat(950_000);

    const unmaskedJson = JSON.stringify(
      docPaths.map((p) => makeFoundEntry(p, { contentType: 'image/webp', dataBase64: largeBase64, refs: ['saints/s-old'] })),
    );
    const maskedJson = JSON.stringify(
      docPaths.map((p) => makeFoundEntry(p, { refs: ['saints/s-old'] })),
    );

    const unmaskedBytes = Buffer.byteLength(unmaskedJson, 'utf8');
    const maskedBytes = Buffer.byteLength(maskedJson, 'utf8');
    assert.ok(
      maskedBytes * 1000 < unmaskedBytes,
      `expected >1000x payload reduction (unmasked=${unmaskedBytes}B, masked=${maskedBytes}B)`,
    );

    const mockFetch = async (_url, init) => {
      const fieldPaths = JSON.parse(init.body).mask?.fieldPaths;
      const isRefsMasked = Array.isArray(fieldPaths) && fieldPaths.length === 1 && fieldPaths[0] === 'refs';
      return new Response(isRefsMasked ? maskedJson : unmaskedJson, { status: 200 });
    };

    const unmasked = await measureBatchGetAvgMs(docPaths, mockFetch, null, 3);
    const masked = await measureBatchGetAvgMs(docPaths, mockFetch, ['refs'], 3);

    for (const p of docPaths) {
      assert.deepEqual(masked.result.get(p).data.refs, unmasked.result.get(p).data.refs);
      assert.equal(masked.result.get(p).updateTime, unmasked.result.get(p).updateTime);
      assert.equal('dataBase64' in masked.result.get(p).data, false);
    }
    assert.ok(
      masked.avgMs < unmasked.avgMs,
      `expected masked batchGet (${masked.avgMs.toFixed(2)}ms) to be faster than unmasked (${unmasked.avgMs.toFixed(2)}ms)`,
    );
  });
});

describe('getCairoNow singleton formatters', () => {
  test('reuses hoisted Intl.DateTimeFormat instances across repeated calls and formats EET/EEST accurately', () => {
    const cases = [
      { label: 'winter EET morning', iso: '2026-12-12T08:03:00.000Z', expected: { dateIso: '2026-12-12', hhmm: '10:03' } },
      { label: 'winter EET day rollover', iso: '2027-01-06T22:15:00.000Z', expected: { dateIso: '2027-01-07', hhmm: '00:15' } },
      { label: 'summer EEST morning', iso: '2026-07-15T06:30:00.000Z', expected: { dateIso: '2026-07-15', hhmm: '09:30' } },
      { label: 'summer EEST day rollover', iso: '2026-07-15T21:05:00.000Z', expected: { dateIso: '2026-07-16', hhmm: '00:05' } },
    ];

    let dtfCalls = 0;
    const OrigDTF = globalThis.Intl.DateTimeFormat;
    globalThis.Intl.DateTimeFormat = function (...args) {
      dtfCalls++;
      return new OrigDTF(...args);
    };
    try {
      for (const { label, iso, expected } of cases) {
        assert.deepEqual(getCairoNow(new Date(iso)), expected, label);
      }
      // Repeat calls to confirm zero allocations on warm paths
      for (let i = 0; i < 10; i++) {
        getCairoNow(new Date('2026-12-12T08:03:00.000Z'));
      }
    } finally {
      globalThis.Intl.DateTimeFormat = OrigDTF;
    }
    assert.equal(dtfCalls, 0, 'expected 0 Intl.DateTimeFormat allocations after module load');
  });
});
