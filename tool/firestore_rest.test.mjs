import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import {
  _resetL1TokenCacheForTesting,
  batchGetDocs,
  escapeFieldPath,
  getCachedAccessToken,
  listCollection,
  listCollectionPage,
  queryCollection,
  toFirestoreValue,
} from './firestore_rest.js';

function makeServiceAccount(email) {
  const { privateKey } = crypto.generateKeyPairSync('rsa', {
    modulusLength: 2048,
    privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
    publicKeyEncoding: { type: 'spki', format: 'pem' },
  });
  return {
    client_email: email,
    private_key: privateKey,
    project_id: 'demo-project',
  };
}

test('listCollectionPage defaults pageSize to 300', async () => {
  const urls = [];
  const mockFetch = async (url) => {
    urls.push(String(url));
    return new Response(JSON.stringify({ documents: [] }), { status: 200 });
  };
  await listCollectionPage('proj', 'tok', 'liturgies', undefined, null, mockFetch);
  assert.equal(urls.length, 1);
  assert.match(urls[0], /[?&]pageSize=300(?:&|$)/);
});

test('listCollection paginates nextPageToken and respects maxPages and subrequestBudget', async () => {
  let pageCalls = 0;
  const mockFetch = async (url) => {
    pageCalls++;
    const u = new URL(String(url));
    const pt = u.searchParams.get('pageToken');
    if (!pt) {
      return new Response(
        JSON.stringify({
          documents: [{ name: 'projects/p/databases/(default)/documents/entries/d1', fields: { titleAr: { stringValue: '١' } } }],
          nextPageToken: 'page-2',
        }),
        { status: 200 },
      );
    }
    if (pt === 'page-2') {
      return new Response(
        JSON.stringify({
          documents: [{ name: 'projects/p/databases/(default)/documents/entries/d2', fields: { titleAr: { stringValue: '٢' } } }],
          nextPageToken: 'page-3',
        }),
        { status: 200 },
      );
    }
    return new Response(
      JSON.stringify({
        documents: [{ name: 'projects/p/databases/(default)/documents/entries/d3', fields: { titleAr: { stringValue: '٣' } } }],
      }),
      { status: 200 },
    );
  };

  // Full 3-page pagination
  const allDocs = await listCollection('proj', 'tok', 'entries', mockFetch, ['titleAr']);
  assert.equal(pageCalls, 3);
  assert.deepEqual(allDocs.map((d) => d.id), ['d1', 'd2', 'd3']);

  // Capped by maxPages: throws instead of returning partial snapshot
  pageCalls = 0;
  await assert.rejects(
    () => listCollection('proj', 'tok', 'entries', mockFetch, null, { maxPages: 2 }),
    /maxPages/i,
  );
  assert.equal(pageCalls, 2);

  // Capped by shared subrequestBudget mid-pagination: throws leaving ledger at max
  pageCalls = 0;
  const budget = { count: 43, max: 45 };
  await assert.rejects(
    () => listCollection('proj', 'tok', 'entries', mockFetch, null, { subrequestBudget: budget }),
    /budget/i,
  );
  assert.equal(pageCalls, 2);
  assert.equal(budget.count, 45);

  // Already exhausted budget makes zero fetches and rejects
  pageCalls = 0;
  await assert.rejects(
    () => listCollection('proj', 'tok', 'entries', mockFetch, null, { subrequestBudget: budget }),
    /budget/i,
  );
  assert.equal(pageCalls, 0);
});

test('batchGetDocs and queryCollection parse NDJSON and nested JSON objects with braces/quotes in strings', async () => {
  const ndjsonBatchBody = [
    JSON.stringify({
      found: {
        name: 'projects/p/databases/(default)/documents/settings/features',
        fields: {
          nested: { mapValue: { fields: { jsonHint: { stringValue: 'val with {"braces"} and "quotes"' } } } },
        },
        updateTime: '2026-12-01T00:00:00Z',
      },
      readTime: '2026-12-01T00:00:01Z',
    }),
    JSON.stringify({
      missing: 'projects/p/databases/(default)/documents/settings/missingDoc',
      readTime: '2026-12-01T00:00:01Z',
    }),
  ].join('\n');

  const batchMap = await batchGetDocs(
    'p',
    'tok',
    ['settings/features', 'settings/missingDoc'],
    async () => new Response(ndjsonBatchBody, { status: 200 }),
  );
  assert.equal(batchMap.size, 2);
  assert.equal(batchMap.get('settings/missingDoc').data, null);
  assert.equal(
    batchMap.get('settings/features').data.nested.jsonHint,
    'val with {"braces"} and "quotes"',
  );

  const ndjsonQueryBody = [
    JSON.stringify({
      document: {
        name: 'projects/p/databases/(default)/documents/alerts/a1',
        fields: {
          meta: { mapValue: { fields: { note: { stringValue: 'brace } inside' } } } },
        },
        updateTime: '2026-12-01T00:00:00Z',
      },
      readTime: '2026-12-01T00:00:01Z',
    }),
    JSON.stringify({ readTime: '2026-12-01T00:00:01Z' }),
  ].join('\n');

  const queried = await queryCollection(
    'p',
    'tok',
    { from: [{ collectionId: 'alerts' }] },
    async () => new Response(ndjsonQueryBody, { status: 200 }),
  );
  assert.equal(queried.length, 1);
  assert.equal(queried[0].id, 'a1');
  assert.equal(queried[0].data.meta.note, 'brace } inside');
});

test('toFirestoreValue rejects non-finite numbers and preserves valid integers/doubles', () => {
  assert.throws(() => toFirestoreValue(Number.NaN), /finite/i);
  assert.throws(() => toFirestoreValue(Number.POSITIVE_INFINITY), /finite/i);
  assert.throws(() => toFirestoreValue(Number.NEGATIVE_INFINITY), /finite/i);
  assert.deepEqual(toFirestoreValue(42), { integerValue: '42' });
  assert.deepEqual(toFirestoreValue(3.5), { doubleValue: 3.5 });
});

test('escapeFieldPath escapes backslashes and backticks inside non-identifier segments', () => {
  assert.equal(escapeFieldPath('normal_key.sub1'), 'normal_key.sub1');
  assert.equal(escapeFieldPath('with`tick.a\\b'), '`with\\`tick`.`a\\\\b`');
  assert.equal(escapeFieldPath('space name.x`\\y'), '`space name`.`x\\`\\\\y`');
});

test('getCachedAccessToken keys L1 memory cache by service-account email', async () => {
  _resetL1TokenCacheForTesting();
  try {
    const saA = makeServiceAccount('sa-a@demo-project.iam.gserviceaccount.com');
    const saB = makeServiceAccount('sa-b@demo-project.iam.gserviceaccount.com');
    let mints = 0;
    const mockFetch = async (_url, init) => {
      mints++;
      const assertion = new URLSearchParams(init.body).get('assertion');
      const payload = JSON.parse(Buffer.from(assertion.split('.')[1], 'base64url').toString('utf8'));
      return new Response(JSON.stringify({ access_token: `tok-${payload.iss}` }), { status: 200 });
    };

    const nowMs = 1_700_000_000_000;
    const tokA1 = await getCachedAccessToken(saA, null, mockFetch, nowMs);
    const tokA2 = await getCachedAccessToken(saA, null, mockFetch, nowMs + 10_000);
    const tokB = await getCachedAccessToken(saB, null, mockFetch, nowMs + 20_000);

    assert.equal(tokA1, `tok-${saA.client_email}`);
    assert.equal(tokA2, tokA1);
    assert.equal(tokB, `tok-${saB.client_email}`);
    assert.notEqual(tokB, tokA1);
    assert.equal(mints, 2);
  } finally {
    _resetL1TokenCacheForTesting();
  }
});
