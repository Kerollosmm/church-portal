// Unit tests for 30-day trash purge in push_daily.js & firestore_rest.js (#146, Node 22+).
// Runs via: node --test tool/push_daily.test.mjs

import { describe, test } from 'node:test';
import assert from 'node:assert/strict';

import {
  batchGetDocs,
  deleteDocument,
  queryExpiredSoftDeletes,
  toFirestoreFields,
} from './firestore_rest.js';
import {
  TRASH_COLLECTIONS,
  TRASH_QUERY_CONCURRENCY,
  extractInlineMediaIds,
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
      if (init?.method === 'PATCH') {
        const rel = url.split('/documents/')[1].split('?')[0];
        const body = JSON.parse(init.body);
        patchedDocs.push({ rel, body });
        return new Response(JSON.stringify({ name: rel, fields: body.fields, updateTime: '2026-11-28T16:00:01Z' }), { status: 200 });
      }
      if (init?.method === 'DELETE') {
        const rel = url.split('/documents/')[1].split('?')[0];
        deletedPaths.push(rel);
        return new Response('{}', { status: 200 });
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
    assert.equal(res.capped, false);
    assert.deepEqual(deletedPaths, [
      'contact_messages/msg-old',
      'saints/s-old',
      'media/med-1',
    ]);
    assert.equal(patchedDocs.length, 1);
    assert.equal(patchedDocs[0].rel, 'media/med-2');
    assert.deepEqual(patchedDocs[0].body.fields.refs.arrayValue.values, [{ stringValue: 'meetings/m-live' }]);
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
      if (init?.method === 'PATCH') {
        const rel = url.split('/documents/')[1].split('?')[0];
        const body = JSON.parse(init.body);
        patchedDocs.push({ rel, body });
        return new Response(JSON.stringify({ name: rel, fields: body.fields, updateTime: '2026-11-28T16:00:01Z' }), { status: 200 });
      }
      if (init?.method === 'DELETE') {
        deletedPaths.push(url.split('/documents/')[1].split('?')[0]);
        return new Response('{}', { status: 200 });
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
    assert.deepEqual(patchedDocs[0].body.fields.refs.arrayValue.values, []);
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
      if (init?.method === 'DELETE') {
        const rel = url.split('/documents/')[1].split('?')[0];
        if (rel === 'media/med-raced') {
          return new Response('{"error":{"code":400,"status":"FAILED_PRECONDITION"}}', { status: 400 });
        }
        deletedPaths.push(rel);
        return new Response('{}', { status: 200 });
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
      if (init?.method === 'DELETE') {
        deletedPaths.push(url.split('/documents/')[1]);
        return new Response('{}', { status: 200 });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    // 13 queries + 3 deletes = 16 maxSubrequests
    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok', maxSubrequests: 16 },
    );
    assert.equal(res.subrequests, 16);
    assert.equal(res.purgedCount, 3);
    assert.equal(res.capped, true);
    assert.equal(deletedPaths.length, 3);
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
      if (init?.method === 'DELETE') {
        deletedPaths.push(url.split('/documents/')[1].split('?')[0]);
        return new Response('{}', { status: 200 });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    // 13 queries + 3 remaining = 16 maxSubrequests.
    // Even though 1 + 2 = 3 would fit naive media deletes, ref-safe cleanup
    // needs admin_revisions + batchGet + media writes/deletes (> 3 remaining),
    // so saints/s-media must NOT be deleted while alerts/a-nomedia still purges.
    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok', maxSubrequests: 16 },
    );
    assert.equal(res.capped, true);
    assert.equal(res.purgedCount, 1);
    assert.equal(res.mediaDeletedCount, 0);
    assert.deepEqual(deletedPaths, ['alerts/a-nomedia']);
  });

  test('skips a doc restored after the query (updateTime precondition) and keeps its media', async () => {
    const deleteUrls = [];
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
      if (init?.method === 'DELETE') {
        deleteUrls.push(url);
        return new Response('{"error":{"code":400,"status":"FAILED_PRECONDITION"}}', { status: 400 });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok' },
    );
    assert.equal(deleteUrls.length, 1);
    assert.ok(deleteUrls[0].includes('saints/restored?currentDocument.updateTime=2026-10-28T16%3A00%3A00.000000Z'));
    assert.equal(res.purgedCount, 0);
    assert.equal(res.skippedConflicts, 1);
    assert.equal(res.mediaDeletedCount, 0);
  });

  test('dryRun queries without issuing DELETE requests', async () => {
    let deletes = 0;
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
      if (init?.method === 'DELETE') {
        deletes++;
        return new Response('{}', { status: 200 });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok', dryRun: true },
    );
    assert.equal(deletes, 0);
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
    const counts = { queries: 0, gets: 0, batchGets: 0, patches: 0, deletes: 0, total: 0 };
    const fetchImpl = async (url, init = {}) => {
      counts.total++;
      const method = (init.method || 'GET').toUpperCase();
      if (url.endsWith(':runQuery')) counts.queries++;
      else if (url.endsWith(':batchGet')) counts.batchGets++;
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
      assert.deepEqual(counts, { queries: 0, gets: 0, batchGets: 0, patches: 0, deletes: 0, total: 0 });
      assert.equal(budget.count, 0);
    }

    const { counts: activeCounts, fetchImpl: activeFetch } = makeCounterFetch(
      async () => new Response(JSON.stringify({ documents: [] }), { status: 200 }),
    );
    const activeBudget = { count: 2, max: 35 };
    const activeRes = await runDailySeasons('p', 'tok', features, {}, [], activeFetch, activeNow, activeBudget);
    assert.equal(activeRes.skippedReason, undefined);
    assert.deepEqual(activeCounts, { queries: 0, gets: 1, batchGets: 0, patches: 0, deletes: 0, total: 1 });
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
    assert.deepEqual(counts, { queries: 13, gets: 0, batchGets: 0, patches: 0, deletes: 0, total: 13 });
  });

  test('purgeExpiredTrash conflict on parent delete issues 13 queries, 1 revisions GET, 1 DELETE', async () => {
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
      if (init?.method === 'DELETE') {
        return new Response('{"error":{"code":400,"status":"FAILED_PRECONDITION"}}', { status: 400 });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    });

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl, now, mintToken: async () => 'tok' },
    );
    assert.equal(res.skippedConflicts, 1);
    assert.equal(res.subrequests, 15);
    assert.deepEqual(counts, { queries: 13, gets: 1, batchGets: 0, patches: 0, deletes: 1, total: 15 });
  });

  test('purgeExpiredTrash subrequest cap issues 13 queries and 3 deletes', async () => {
    const expiredContacts = Array.from({ length: 10 }, (_, i) =>
      docEntry(`contact_messages/m${i}`, { deletedAt: new Date(expired31d) }),
    );
    const { counts, fetchImpl } = makeCounterFetch(async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const col = JSON.parse(init.body).structuredQuery.from[0].collectionId;
        return makeRunQueryResponse(col, { contact_messages: expiredContacts });
      }
      if (init?.method === 'DELETE') return new Response('{}', { status: 200 });
      throw new Error(`Unexpected fetch: ${url}`);
    });

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl, now, mintToken: async () => 'tok', maxSubrequests: 16 },
    );
    assert.equal(res.capped, true);
    assert.equal(res.subrequests, 16);
    assert.deepEqual(counts, { queries: 13, gets: 0, batchGets: 0, patches: 0, deletes: 3, total: 16 });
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

  function makePatchOkResponse(url, init) {
    const rel = url.split('/documents/')[1].split('?')[0];
    const body = JSON.parse(init.body);
    return new Response(
      JSON.stringify({ name: rel, fields: body.fields, updateTime: '2026-11-28T16:00:01Z' }),
      { status: 200 },
    );
  }

  function handleMediaRefNonQuery(url, init, method) {
    if (method === 'GET' && url.includes('/documents/admin_revisions')) {
      return new Response(JSON.stringify({ documents: [] }), { status: 200 });
    }
    if (url.endsWith(':batchGet')) return makeMediaBatchGetResponse(JSON.parse(init.body));
    if (method === 'PATCH') return makePatchOkResponse(url, init);
    if (method === 'DELETE') return new Response('{}', { status: 200 });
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

  test('purgeExpiredTrash media ref-counting issues 13 queries, 1 GET, 1 batchGet, 1 PATCH, 2 DELETEs', async () => {
    const { counts, fetchImpl } = makeCounterFetch(makeMediaRefCountHandler());

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl, now, mintToken: async () => 'tok' },
    );
    assert.equal(res.purgedCount, 1);
    assert.equal(res.mediaDeletedCount, 1);
    assert.equal(res.mediaRefsUpdatedCount, 1);
    assert.equal(res.subrequests, 18);
    assert.deepEqual(counts, { queries: 13, gets: 1, batchGets: 1, patches: 1, deletes: 2, total: 18 });
  });
});

describe('purgeExpiredTrash field masks and bounded parallel queries', () => {
  const now = new Date('2026-11-28T16:00:00.000Z');
  const expired31d = '2026-10-28T15:59:59.000Z';
  const sa = { project_id: 'test-proj', client_email: 'x@test.iam.gserviceaccount.com', private_key: 'k' };

  test('sends expected select.fields and mask.fieldPaths while keeping legacy ref-less media untouched', async () => {
    const selectByCol = new Map();
    const batchGetBodies = [];
    const deletedPaths = [];
    const patchedPaths = [];

    const mockFetch = async (url, init) => {
      if (url.endsWith(':runQuery')) {
        const sq = JSON.parse(init.body).structuredQuery;
        const col = sq.from[0].collectionId;
        selectByCol.set(col, sq.select?.fields);
        if (col === 'saints') {
          return new Response(
            JSON.stringify([
              {
                document: {
                  name: 'projects/test-proj/databases/(default)/documents/saints/s-old',
                  updateTime: '2026-10-28T16:00:00.000000Z',
                  fields: toFirestoreFields({
                    deletedAt: new Date(expired31d),
                    image: { source: 'inline', mediaId: 'med-legacy' },
                    gallery: [{ source: 'inline', mediaId: 'med-orphan' }],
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
                  updateTime: '2026-10-28T16:00:00.000000Z',
                  fields: toFirestoreFields({ deletedAt: new Date(expired31d) }),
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
        batchGetBodies.push(body);
        const docs = body.documents.map((name) => {
          if (name.endsWith('/media/med-legacy')) {
            // Firestore omits `fields` when a masked field does not exist on a legacy document.
            return {
              found: {
                name,
                updateTime: '2026-11-01T00:00:00Z',
              },
            };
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
        });
        return new Response(JSON.stringify(docs), { status: 200 });
      }
      if (init?.method === 'PATCH') {
        patchedPaths.push(url.split('/documents/')[1].split('?')[0]);
        return new Response('{}', { status: 200 });
      }
      if (init?.method === 'DELETE') {
        deletedPaths.push(url.split('/documents/')[1].split('?')[0]);
        return new Response('{}', { status: 200 });
      }
      throw new Error(`Unexpected fetch: ${url}`);
    };

    const res = await purgeExpiredTrash(
      { FIREBASE_SERVICE_ACCOUNT: sa },
      { fetchImpl: mockFetch, now, mintToken: async () => 'tok' },
    );

    assert.deepEqual(selectByCol.get('contact_messages'), [{ fieldPath: 'deletedAt' }]);
    for (const col of TRASH_COLLECTIONS) {
      if (col === 'contact_messages') continue;
      assert.deepEqual(
        selectByCol.get(col),
        [{ fieldPath: 'deletedAt' }, { fieldPath: 'image' }, { fieldPath: 'gallery' }],
        `unexpected select projection for ${col}`,
      );
    }

    assert.equal(batchGetBodies.length, 1);
    assert.deepEqual(batchGetBodies[0].mask, { fieldPaths: ['refs'] });
    assert.equal(res.purgedCount, 2);
    assert.equal(res.mediaDeletedCount, 1);
    assert.deepEqual(patchedPaths, []);
    assert.deepEqual(deletedPaths, ['alerts/a-nomedia', 'saints/s-old', 'media/med-orphan']);
  });

  test('queries TRASH_COLLECTIONS in bounded parallel batches of up to 6 and caps maxSubrequests accurately', async () => {
    async function runWithBudget(maxSubrequests) {
      const queriedCols = [];
      let inFlight = 0;
      let maxInFlight = 0;

      const mockFetch = async (url, init) => {
        if (!url.endsWith(':runQuery')) throw new Error(`Unexpected fetch: ${url}`);
        const col = JSON.parse(init.body).structuredQuery.from[0].collectionId;
        queriedCols.push(col);
        inFlight++;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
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

    const full = await runWithBudget(35);
    assert.deepEqual(full.queriedCols, TRASH_COLLECTIONS);
    assert.equal(full.maxInFlight, TRASH_QUERY_CONCURRENCY);
    assert.equal(full.res.subrequests, 13);
    assert.equal(full.res.capped, false);

    const exact13 = await runWithBudget(13);
    assert.deepEqual(exact13.queriedCols, TRASH_COLLECTIONS);
    assert.equal(exact13.res.subrequests, 13);
    assert.equal(exact13.res.capped, false);

    const cap12 = await runWithBudget(12);
    assert.deepEqual(cap12.queriedCols, TRASH_COLLECTIONS.slice(0, 12));
    assert.equal(cap12.maxInFlight, TRASH_QUERY_CONCURRENCY);
    assert.equal(cap12.res.subrequests, 12);
    assert.equal(cap12.res.capped, true);

    const cap8 = await runWithBudget(8);
    assert.deepEqual(cap8.queriedCols, TRASH_COLLECTIONS.slice(0, 8));
    assert.equal(cap8.maxInFlight, TRASH_QUERY_CONCURRENCY);
    assert.equal(cap8.res.subrequests, 8);
    assert.equal(cap8.res.capped, true);

    const cap4 = await runWithBudget(4);
    assert.deepEqual(cap4.queriedCols, TRASH_COLLECTIONS.slice(0, 4));
    assert.equal(cap4.maxInFlight, 4);
    assert.equal(cap4.res.subrequests, 4);
    assert.equal(cap4.res.capped, true);

    const cap0 = await runWithBudget(0);
    assert.deepEqual(cap0.queriedCols, []);
    assert.equal(cap0.maxInFlight, 0);
    assert.equal(cap0.res.subrequests, 0);
    assert.equal(cap0.res.capped, true);
  });

  test('benchmark: refs field mask reduces batchGet payload bytes and JSON.parse time', async () => {
    const mediaIds = Array.from({ length: 10 }, (_, i) => `med-${i}`);
    const docPaths = mediaIds.map((mid) => `media/${mid}`);
    // Matches MediaLimits.maxBase64Chars (950,000 chars) in lib/domain/media.dart.
    const largeBase64 = 'A'.repeat(950_000);

    const unmaskedJson = JSON.stringify(
      docPaths.map((p) => ({
        found: {
          name: `projects/test-proj/databases/(default)/documents/${p}`,
          updateTime: '2026-11-01T00:00:00Z',
          fields: toFirestoreFields({
            contentType: 'image/webp',
            dataBase64: largeBase64,
            refs: ['saints/s-old'],
          }),
        },
      })),
    );
    const maskedJson = JSON.stringify(
      docPaths.map((p) => ({
        found: {
          name: `projects/test-proj/databases/(default)/documents/${p}`,
          updateTime: '2026-11-01T00:00:00Z',
          fields: toFirestoreFields({ refs: ['saints/s-old'] }),
        },
      })),
    );

    const unmaskedBytes = Buffer.byteLength(unmaskedJson, 'utf8');
    const maskedBytes = Buffer.byteLength(maskedJson, 'utf8');
    assert.ok(
      maskedBytes * 1000 < unmaskedBytes,
      `expected >1000x payload reduction (unmasked=${unmaskedBytes}B, masked=${maskedBytes}B)`,
    );

    const mockFetch = async (_url, init) => {
      const body = JSON.parse(init.body);
      const isRefsMasked =
        Array.isArray(body.mask?.fieldPaths) &&
        body.mask.fieldPaths.length === 1 &&
        body.mask.fieldPaths[0] === 'refs';
      return new Response(isRefsMasked ? maskedJson : unmaskedJson, { status: 200 });
    };

    const iterations = 3;
    let unmaskedResult;
    const t0 = performance.now();
    for (let i = 0; i < iterations; i++) {
      unmaskedResult = await batchGetDocs('test-proj', 'tok', docPaths, mockFetch);
    }
    const unmaskedMs = (performance.now() - t0) / iterations;

    let maskedResult;
    const t1 = performance.now();
    for (let i = 0; i < iterations; i++) {
      maskedResult = await batchGetDocs('test-proj', 'tok', docPaths, mockFetch, ['refs']);
    }
    const maskedMs = (performance.now() - t1) / iterations;

    for (const p of docPaths) {
      assert.deepEqual(maskedResult.get(p).data.refs, unmaskedResult.get(p).data.refs);
      assert.equal(maskedResult.get(p).updateTime, unmaskedResult.get(p).updateTime);
      assert.equal('dataBase64' in maskedResult.get(p).data, false);
    }
    assert.ok(
      maskedMs < unmaskedMs,
      `expected masked batchGet (${maskedMs.toFixed(2)}ms) to be faster than unmasked (${unmaskedMs.toFixed(2)}ms)`,
    );
  });
});
