// Unit tests for cf_push_worker.js (Node 22+).
// Runs via: node --test tool/cf_push_worker.test.mjs

import { describe, test } from 'node:test';
import assert from 'node:assert/strict';

import worker, { buildSentryStoreRequest } from './cf_push_worker.js';

describe('buildSentryStoreRequest', () => {
  test('builds Sentry legacy store endpoint URL and X-Sentry-Auth header from DSN', () => {
    const req = buildSentryStoreRequest(
      'https://pubKey123@o456.ingest.us.sentry.io/789',
      new Error('boom'),
      'push_queue_drain',
    );

    assert.ok(req);
    assert.equal(req.url, 'https://o456.ingest.us.sentry.io/api/789/store/');
    assert.equal(req.method, 'POST');
    assert.equal(req.headers['Content-Type'], 'application/json');
    assert.ok(req.headers['X-Sentry-Auth'].includes('sentry_key=pubKey123'));
    assert.ok(req.headers['X-Sentry-Auth'].includes('sentry_version=7'));
    assert.equal(req.headers.Authorization, undefined);

    const payload = JSON.parse(req.body);
    assert.equal(payload.level, 'error');
    assert.equal(payload.tags.section, 'push_queue_drain');
    assert.equal(payload.message, 'boom');
  });

  test('returns null for empty or invalid DSNs', () => {
    assert.equal(buildSentryStoreRequest('', new Error('boom'), 'push_queue_drain'), null);
    assert.equal(buildSentryStoreRequest(null, new Error('boom'), 'push_queue_drain'), null);
    assert.equal(buildSentryStoreRequest('not-a-url', new Error('boom'), 'push_queue_drain'), null);
    assert.equal(
      buildSentryStoreRequest('https://o456.ingest.us.sentry.io/789', new Error('boom'), 'push_queue_drain'),
      null,
    );
    assert.equal(
      buildSentryStoreRequest('https://pubKey123@o456.ingest.us.sentry.io/', new Error('boom'), 'push_queue_drain'),
      null,
    );
  });

  test('scrubs Bearer tokens, PEM private keys, JWTs, and URL credentials from error message', () => {
    const err = new Error(
      'Failed Bearer ya29.super-secret-token https://user:pass123@example.com eyJabc123.eyJdef456.sig789 -----BEGIN PRIVATE KEY-----\nABC123SECRET',
    );
    const req = buildSentryStoreRequest('https://pubKey123@o456.ingest.us.sentry.io/789', err, 'push_queue_drain');

    assert.ok(req);
    const payload = JSON.parse(req.body);
    assert.equal(payload.message.includes('ya29.super-secret-token'), false);
    assert.equal(payload.message.includes('pass123'), false);
    assert.equal(payload.message.includes('eyJabc123.eyJdef456.sig789'), false);
    assert.equal(payload.message.includes('ABC123SECRET'), false);
    assert.ok(payload.message.includes('[REDACTED'));
  });
});

describe('cf_push_worker scheduled', () => {
  test('posts errors to /api/<projectId>/store/ when runner rejects (never raw DSN)', async () => {
    const origFetch = globalThis.fetch;
    const origConsoleError = console.error;
    const hadServiceAccount = Object.prototype.hasOwnProperty.call(process.env, 'FIREBASE_SERVICE_ACCOUNT');
    const origServiceAccount = process.env.FIREBASE_SERVICE_ACCOUNT;
    const fetchCalls = [];
    const pending = [];

    delete process.env.FIREBASE_SERVICE_ACCOUNT;
    globalThis.fetch = async (url, init) => {
      fetchCalls.push({ url, init });
      return new Response('{}', { status: 200 });
    };
    console.error = () => {};

    try {
      await worker.scheduled(
        { cron: '7,22,37,52 * * * *' },
        { SENTRY_DSN: 'https://pubKey123@o456.ingest.us.sentry.io/789' },
        { waitUntil: (p) => pending.push(p) },
      );
      await worker.scheduled(
        { cron: '3 2,8,14,20 * * *' },
        { SENTRY_DSN: 'https://pubKey123@o456.ingest.us.sentry.io/789' },
        { waitUntil: (p) => pending.push(p) },
      );
      await Promise.all(pending);
    } finally {
      globalThis.fetch = origFetch;
      console.error = origConsoleError;
      if (hadServiceAccount) {
        process.env.FIREBASE_SERVICE_ACCOUNT = origServiceAccount;
      } else {
        delete process.env.FIREBASE_SERVICE_ACCOUNT;
      }
    }

    assert.equal(fetchCalls.length, 2);
    assert.equal(fetchCalls[0].url, 'https://o456.ingest.us.sentry.io/api/789/store/');
    assert.notEqual(fetchCalls[0].url, 'https://pubKey123@o456.ingest.us.sentry.io/789');
    assert.ok(fetchCalls[0].init.headers['X-Sentry-Auth'].includes('sentry_key=pubKey123'));
    assert.equal(JSON.parse(fetchCalls[0].init.body).tags.section, 'push_queue_drain');
    assert.equal(fetchCalls[1].url, 'https://o456.ingest.us.sentry.io/api/789/store/');
    assert.equal(JSON.parse(fetchCalls[1].init.body).tags.section, 'push_reminder_planner');
  });

  test('daily cron 0 15,16 * * * reports readings_syncer errors to Sentry and still runs trash purge', async () => {
    const origFetch = globalThis.fetch;
    const origConsoleError = console.error;
    const hadServiceAccount = Object.prototype.hasOwnProperty.call(process.env, 'FIREBASE_SERVICE_ACCOUNT');
    const origServiceAccount = process.env.FIREBASE_SERVICE_ACCOUNT;
    const sentryCalls = [];
    const pending = [];

    delete process.env.FIREBASE_SERVICE_ACCOUNT;
    globalThis.fetch = async (url, init) => {
      if (String(url).includes('katameros')) {
        return new Response('down', { status: 503 });
      }
      if (String(url).includes('sentry.io')) {
        sentryCalls.push({ url, body: JSON.parse(init.body) });
        return new Response('{}', { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };
    console.error = () => {};

    try {
      await worker.scheduled(
        { cron: '0 15,16 * * *' },
        { SENTRY_DSN: 'https://pubKey123@o456.ingest.us.sentry.io/789' },
        { waitUntil: (p) => pending.push(p) },
      );
      await Promise.all(pending);
    } finally {
      globalThis.fetch = origFetch;
      console.error = origConsoleError;
      if (hadServiceAccount) {
        process.env.FIREBASE_SERVICE_ACCOUNT = origServiceAccount;
      } else {
        delete process.env.FIREBASE_SERVICE_ACCOUNT;
      }
    }

    assert.equal(sentryCalls.length, 2);
    assert.equal(sentryCalls[0].body.tags.section, 'readings_syncer');
    assert.equal(sentryCalls[1].body.tags.section, 'trash_purge');
  });

  test('daily cron 0 15,16 * * * isolates trash_purge failures and still refreshes grounding', async () => {
    const origFetch = globalThis.fetch;
    const origConsoleError = console.error;
    const hadServiceAccount = Object.prototype.hasOwnProperty.call(process.env, 'FIREBASE_SERVICE_ACCOUNT');
    const origServiceAccount = process.env.FIREBASE_SERVICE_ACCOUNT;
    const sentryCalls = [];
    const kvMap = new Map();
    const pending = [];

    delete process.env.FIREBASE_SERVICE_ACCOUNT;
    globalThis.fetch = async (url, init) => {
      const s = String(url);
      if (s.includes('oauth2.googleapis.com/token')) {
        return new Response(JSON.stringify({ access_token: 'tok', expires_in: 3600 }), { status: 200 });
      }
      if (s.includes(':runQuery')) {
        return new Response('index missing', { status: 500 });
      }
      if (s.includes(':batchGet')) {
        return new Response(JSON.stringify([{ found: { name: 'projects/asafra-church-portal/databases/(default)/documents/settings/church', fields: { nameEn: { stringValue: 'Test Church' } } } }]), { status: 200 });
      }
      if (s.includes('/documents/liturgies')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (s.includes('/documents/')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (s.includes('sentry.io')) {
        sentryCalls.push({ url: s, body: JSON.parse(init.body) });
        return new Response('{}', { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };
    console.error = () => {};

    const sa = { project_id: 'asafra-church-portal', client_email: 'daily@sa.test', private_key: 'unused' };
    const fakeKv = {
      get: async (k, opts) => {
        if (k === 'reading:' + new Date().toISOString().slice(0, 10) || k.startsWith('reading:')) {
          return opts?.type === 'json' ? { sections: [{}] } : JSON.stringify({ sections: [{}] });
        }
        if (k === 'oauth_token_daily@sa.test') {
          const val = { token: 'tok', expiresAt: Date.now() + 3600 * 1000 };
          return opts?.type === 'json' ? val : JSON.stringify(val);
        }
        return kvMap.has(k) ? kvMap.get(k) : null;
      },
      put: async (k, v) => {
        kvMap.set(k, v);
      },
    };

    try {
      await worker.scheduled(
        { cron: '0 15,16 * * *' },
        {
          FIREBASE_SERVICE_ACCOUNT: JSON.stringify(sa),
          PUSH_KV: fakeKv,
          SENTRY_DSN: 'https://pubKey123@o456.ingest.us.sentry.io/789',
        },
        { waitUntil: (p) => pending.push(p) },
      );
      await Promise.all(pending);
    } finally {
      globalThis.fetch = origFetch;
      console.error = origConsoleError;
      if (hadServiceAccount) {
        process.env.FIREBASE_SERVICE_ACCOUNT = origServiceAccount;
      } else {
        delete process.env.FIREBASE_SERVICE_ACCOUNT;
      }
    }

    assert.ok(sentryCalls.some((c) => c.body.tags.section === 'trash_purge'), 'trash_purge failure must be reported');
    assert.ok(kvMap.has('asst:grounding'), 'grounding refresh must still run after trash_purge fails');
  });
});

describe('cf_push_worker fetch', () => {
  test('PR-P1: forwards ExecutionContext ctx to handleAssistantRequest so KV writes use ctx.waitUntil', async () => {
    const {
      DEFAULT_FIREBASE_PROJECT_ID,
      FIREBASE_JWKS_URL,
      _resetAssistantWorkerCachesForTesting,
    } = await import('./assistant_worker.js');
    const { base64UrlEncode, base64UrlFromBytes } = await import('./firestore_rest.js');
    _resetAssistantWorkerCachesForTesting();

    const pair = await crypto.subtle.generateKey(
      { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
      true,
      ['sign', 'verify'],
    );
    const pubJwk = await crypto.subtle.exportKey('jwk', pair.publicKey);
    pubJwk.kid = 'cf-fetch-kid';
    pubJwk.use = 'sig';
    pubJwk.alg = 'RS256';
    const nowSec = Math.floor(Date.now() / 1000);
    const hdr = base64UrlEncode(JSON.stringify({ alg: 'RS256', typ: 'JWT', kid: 'cf-fetch-kid' }));
    const pay = base64UrlEncode(JSON.stringify({
      aud: DEFAULT_FIREBASE_PROJECT_ID,
      iss: `https://securetoken.google.com/${DEFAULT_FIREBASE_PROJECT_ID}`,
      sub: 'uid-cf-fetch',
      iat: nowSec - 10,
      auth_time: nowSec - 10,
      exp: nowSec + 3600,
    }));
    const sig = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', pair.privateKey, new TextEncoder().encode(`${hdr}.${pay}`));
    const jwt = `${hdr}.${pay}.${base64UrlFromBytes(sig)}`;

    const origFetch = globalThis.fetch;
    globalThis.fetch = async (url) => {
      const s = String(url);
      if (s === FIREBASE_JWKS_URL) {
        return new Response(JSON.stringify({ keys: [pubJwk] }), {
          status: 200,
          headers: { 'content-type': 'application/json', 'cache-control': 'public, max-age=3600' },
        });
      }
      if (s.includes('generativelanguage.googleapis.com')) {
        return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: 'ok' }] } }] }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${s}`);
    };

    const pendingPuts = [];
    const kvMap = new Map();
    const fakeKv = {
      get: async (k) => (kvMap.has(k) ? kvMap.get(k) : null),
      put: (k, v) => new Promise((resolve) => {
        pendingPuts.push(() => {
          kvMap.set(k, v);
          resolve();
        });
      }),
    };
    const waitUntilTasks = [];
    const ctx = { waitUntil: (p) => waitUntilTasks.push(p) };

    try {
      const req = new Request('https://worker.example/assistant', {
        method: 'POST',
        headers: { 'content-type': 'application/json', authorization: `Bearer ${jwt}` },
        body: JSON.stringify({ history: [], prompt: 'hello' }),
      });
      const res = await worker.fetch(req, { GEMINI_API_KEY: 'secret', PUSH_KV: fakeKv }, ctx);
      assert.equal(res.status, 200);
      assert.equal(JSON.parse(await res.text()).text, 'ok');
      assert.equal(waitUntilTasks.length, 2, 'JWKS and quota KV puts must be forwarded to ctx.waitUntil');
      assert.equal(pendingPuts.length, 2, 'worker.fetch must not block on KV puts when ctx.waitUntil is provided');

      pendingPuts.forEach((flush) => flush());
      await Promise.all(waitUntilTasks);
      assert.ok(kvMap.has('asst:jwks'));
    } finally {
      globalThis.fetch = origFetch;
      _resetAssistantWorkerCachesForTesting();
    }
  });

  test('routes POST /assistant/refresh to handleAssistantRefreshRequest (401 without token)', async () => {
    const req = new Request('https://worker.example/assistant/refresh', { method: 'POST' });
    const res = await worker.fetch(req, {}, { waitUntil: () => {} });
    assert.equal(res.status, 401);
    assert.equal(JSON.parse(await res.text()).error, 'unauthorized');
  });
});

describe('cf_push_worker scheduled grounding refresh', () => {
  test('populates asst:grounding in PUSH_KV during both 3 2,8,14,20 * * * and 0 15,16 * * * crons', async () => {
    const { _resetL1TokenCacheForTesting } = await import('./firestore_rest.js');
    _resetL1TokenCacheForTesting();
    const sa = { project_id: 'asafra-church-portal', client_email: 'cron@sa.test', private_key: 'unused' };
    const origFetch = globalThis.fetch;

    for (const cron of ['3 2,8,14,20 * * *', '0 15,16 * * *']) {
      _resetL1TokenCacheForTesting();
      const kvMap = new Map([
        [`oauth_token_${sa.client_email}`, JSON.stringify({ token: 'cached-oauth', expiresAt: Date.now() + 3600_000 })],
      ]);
      const fakeKv = {
        async get(k, opts) {
          const val = kvMap.get(k) ?? null;
          return opts?.type === 'json' && typeof val === 'string' ? JSON.parse(val) : val;
        },
        async put(k, v) {
          kvMap.set(k, v);
        },
      };
      globalThis.fetch = async (url, init) => {
        const s = String(url);
        if (s.includes(':batchGet')) {
          const docs = JSON.parse(init.body).documents.map((full) =>
            full.endsWith('settings/church')
              ? { found: { name: full, fields: { nameEn: { stringValue: 'St. Maximus' } } } }
              : { missing: full },
          );
          return new Response(JSON.stringify(docs), { status: 200 });
        }
        if (s.includes(':runQuery')) return new Response(JSON.stringify([]), { status: 200 });
        if (s.includes('firestore.googleapis.com') && init?.method === 'PATCH') {
          return new Response(JSON.stringify({ fields: {} }), { status: 200 });
        }
        if (s.includes('firestore.googleapis.com')) {
          const col = new URL(s).pathname.split('/').pop();
          const documents = col === 'liturgies'
            ? [{
                name: 'projects/asafra-church-portal/databases/(default)/documents/liturgies/fri-1',
                fields: {
                  nameAr: { stringValue: 'قداس الجمعة' },
                  nameEn: { stringValue: 'Friday Liturgy' },
                  weekday: { integerValue: '5' },
                  start: { stringValue: '06:30' },
                  end: { stringValue: '08:30' },
                  visible: { booleanValue: true },
                },
              }]
            : [];
          return new Response(JSON.stringify({ documents }), { status: 200 });
        }
        return new Response(JSON.stringify({ sections: [] }), { status: 200 });
      };

      const pending = [];
      try {
        await worker.scheduled(
          { cron },
          { FIREBASE_SERVICE_ACCOUNT: sa, PUSH_KV: fakeKv },
          { waitUntil: (p) => pending.push(p) },
        );
        await Promise.all(pending);
      } finally {
        globalThis.fetch = origFetch;
      }

      assert.ok(kvMap.has('asst:grounding'), `cron ${cron} must populate asst:grounding in PUSH_KV`);
      const stored = JSON.parse(kvMap.get('asst:grounding'));
      assert.ok(stored.text.includes('Friday Liturgy (قداس الجمعة)'), `cron ${cron} must preserve liturgy nameAr/nameEn`);
      assert.equal(typeof stored.builtAtMs, 'number');
      assert.equal(typeof stored.liturgicalDate, 'string');
    }
  });

  test('0 15,16 * * * skips grounding refresh when purgeExpiredTrash writes (:batchWrite + admin_revisions pageSize=300) and stays <= 45 subrequests', async () => {
    const { _resetL1TokenCacheForTesting } = await import('./firestore_rest.js');
    const { generateKeyPairSync } = await import('node:crypto');
    _resetL1TokenCacheForTesting();
    const { privateKey } = generateKeyPairSync('rsa', {
      modulusLength: 2048,
      privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
      publicKeyEncoding: { type: 'spki', format: 'pem' },
    });
    const sa = JSON.stringify({
      client_email: 'cron4-skip@test.iam.gserviceaccount.com',
      private_key: privateKey,
      project_id: 'test-proj',
    });

    const kvMap = new Map([['oauth_token_cron4-skip@test.iam.gserviceaccount.com', JSON.stringify({ token: 'tok', expiresAt: Date.now() + 3600_000 })]]);
    const fakeKv = {
      get: async (k, opts) => {
        const raw = kvMap.get(k) ?? null;
        if (raw == null) return null;
        return opts?.type === 'json' ? JSON.parse(raw) : raw;
      },
      put: async (k, v) => { kvMap.set(k, v); },
    };

    const urls = [];
    const origFetch = globalThis.fetch;
    globalThis.fetch = async (url, init) => {
      const s = String(url);
      urls.push({ url: s, method: init?.method || 'GET', body: typeof init?.body === 'string' ? init.body : '' });
      if (s.includes('oauth2.googleapis.com/token')) {
        return new Response(JSON.stringify({ access_token: 'tok' }), { status: 200 });
      }
      if (s.includes('api.katameros.bible')) {
        return new Response(JSON.stringify({ readings: [{ title: 'John 3', html: '<p>God so loved</p>' }] }), { status: 200 });
      }
      if (s.includes(':runQuery')) {
        const body = JSON.parse(init?.body || '{}');
        if (body.structuredQuery?.from?.[0]?.collectionId === 'alerts') {
          return new Response(JSON.stringify([
            {
              document: {
                name: 'projects/test-proj/databases/(default)/documents/alerts/old-1',
                fields: {
                  deletedAt: { timestampValue: '2020-01-01T00:00:00Z' },
                  image: { mapValue: { fields: { source: { stringValue: 'inline' }, mediaId: { stringValue: 'm1' } } } },
                },
                updateTime: '2026-01-01T00:00:00Z',
              },
            },
          ]), { status: 200 });
        }
        return new Response(JSON.stringify([]), { status: 200 });
      }
      if (s.includes('/documents/admin_revisions')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (s.includes('/documents/')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (s.includes(':batchWrite')) {
        const reqBody = JSON.parse(init?.body || '{}');
        return new Response(JSON.stringify({ status: (reqBody.writes || []).map(() => ({})) }), { status: 200 });
      }
      if (s.includes(':batchGet')) {
        const reqBody = JSON.parse(init?.body || '{}');
        return new Response(
          JSON.stringify((reqBody.documents || []).map((doc) => ({ missing: doc, readTime: '2026-01-01T00:00:00Z' }))),
          { status: 200 },
        );
      }
      return new Response('{}', { status: 200 });
    };

    const pending = [];
    try {
      await worker.scheduled(
        { cron: '0 15,16 * * *' },
        { FIREBASE_SERVICE_ACCOUNT: sa, PUSH_KV: fakeKv },
        { waitUntil: (p) => pending.push(p) },
      );
      await Promise.all(pending);
    } finally {
      _resetL1TokenCacheForTesting();
      globalThis.fetch = origFetch;
    }

    assert.equal(kvMap.has('asst:grounding'), false, 'grounding refresh must skip after purgeExpiredTrash writes');
    assert.equal(
      urls.some((u) => u.url.includes(':batchGet') && u.body.includes('settings/church')),
      false,
      'grounding :batchGet must not run when trash purge wrote',
    );
    assert.ok(urls.some((u) => u.url.includes('/documents/admin_revisions') && u.url.includes('pageSize=300')), 'admin_revisions must request pageSize=300');
    assert.ok(urls.some((u) => u.url.includes(':batchWrite')), 'purgeExpiredTrash must use :batchWrite');
    assert.equal(urls.some((u) => u.url.includes(':commit')), false, 'purgeExpiredTrash must NEVER switch to :commit');
    assert.ok(urls.length <= 45, `Cron 4 total subrequests (${urls.length}) must stay <= 45`);
  });

  test('0 15,16 * * * skips grounding refresh when Cron 4 remaining budget is insufficient (< 13)', async () => {
    const { _resetL1TokenCacheForTesting } = await import('./firestore_rest.js');
    const { generateKeyPairSync } = await import('node:crypto');
    _resetL1TokenCacheForTesting();
    const { privateKey } = generateKeyPairSync('rsa', {
      modulusLength: 2048,
      privateKeyEncoding: { type: 'pkcs8', format: 'pem' },
      publicKeyEncoding: { type: 'spki', format: 'pem' },
    });
    const sa = JSON.stringify({
      client_email: 'cron4-cap@test.iam.gserviceaccount.com',
      private_key: privateKey,
      project_id: 'test-proj',
    });

    const kvMap = new Map([['oauth_token_cron4-cap@test.iam.gserviceaccount.com', JSON.stringify({ token: 'tok', expiresAt: Date.now() + 3600_000 })]]);
    const fakeKv = {
      get: async (k, opts) => {
        const raw = kvMap.get(k) ?? null;
        if (raw == null) return null;
        return opts?.type === 'json' ? JSON.parse(raw) : raw;
      },
      put: async (k, v) => { kvMap.set(k, v); },
    };

    const urls = [];
    const retryByCol = new Map();
    const origFetch = globalThis.fetch;
    globalThis.fetch = async (url, init) => {
      const s = String(url);
      urls.push(s);
      if (s.includes('oauth2.googleapis.com/token')) {
        return new Response(JSON.stringify({ access_token: 'tok' }), { status: 200 });
      }
      if (s.includes('api.katameros.bible')) {
        return new Response(JSON.stringify({ readings: [{ title: 'John 3', html: '<p>Verse</p>' }] }), { status: 200 });
      }
      if (s.includes(':runQuery')) {
        const body = JSON.parse(init?.body || '{}');
        const col = body.structuredQuery?.from?.[0]?.collectionId || 'unknown';
        const seen = (retryByCol.get(col) || 0) + 1;
        retryByCol.set(col, seen);
        // Transient 503 retries across 11 collections burn 33 subrequests (+ 2 others + readings) leaving < 13
        if (col !== 'custom_pages' && col !== 'custom_categories' && seen <= 2) {
          return new Response('busy', { status: 503 });
        }
        return new Response(JSON.stringify([]), { status: 200 });
      }
      if (s.includes('/documents/')) {
        return new Response(JSON.stringify({ documents: [] }), { status: 200 });
      }
      if (s.includes(':batchGet')) {
        const reqBody = JSON.parse(init?.body || '{}');
        return new Response(
          JSON.stringify((reqBody.documents || []).map((doc) => ({ missing: doc, readTime: '2026-01-01T00:00:00Z' }))),
          { status: 200 },
        );
      }
      return new Response('{}', { status: 200 });
    };

    const pending = [];
    try {
      await worker.scheduled(
        { cron: '0 15,16 * * *' },
        { FIREBASE_SERVICE_ACCOUNT: sa, PUSH_KV: fakeKv },
        { waitUntil: (p) => pending.push(p) },
      );
      await Promise.all(pending);
    } finally {
      _resetL1TokenCacheForTesting();
      globalThis.fetch = origFetch;
    }

    assert.equal(kvMap.has('asst:grounding'), false, 'grounding refresh must skip when ledger budget < 13');
    assert.equal(urls.some((u) => u.includes(':batchGet')), false, 'grounding :batchGet must not run when budget < 13');
    assert.ok(urls.length <= 45, `Cron 4 total subrequests (${urls.length}) must stay <= 45`);
  });
});

describe('PR-15.1: worker Sentry metadata, FCM redaction, cooldown, and fetch 500 fallback', () => {
  test('buildSentryStoreRequest includes environment/release and scrubs 100+ char FCM tokens', () => {
    const fcm = `fcmPrefix:${'A1b2C3d4E5'.repeat(12)}`;
    const req = buildSentryStoreRequest(
      'https://pub@o456.ingest.us.sentry.io/789',
      new Error(`push failed for ${fcm}`),
      'push_queue_http',
      { level: 'error', environment: 'staging', release: 'cf-ver-99' },
    );
    const body = JSON.parse(req.body);
    assert.equal(body.environment, 'staging');
    assert.equal(body.release, 'cf-ver-99');
    assert.equal(body.message.includes(fcm), false);
    assert.ok(body.message.includes('[REDACTED_TOKEN]'));
  });

  test('fetch() catches unhandled exceptions, reports to Sentry via ctx.waitUntil, and returns 500 JSON with CORS', async () => {
    const origFetch = globalThis.fetch;
    const origErr = console.error;
    const sentryCalls = [];
    const pending = [];
    console.error = () => {};
    globalThis.fetch = async (url, init) => {
      sentryCalls.push({ url, body: JSON.parse(init.body) });
      return new Response('{}', { status: 200 });
    };
    try {
      const badReq = {
        url: 'https://worker.example/push-queue',
        get method() { throw new Error('unexpected stream crash'); },
        headers: { get: (k) => (k === 'origin' ? 'https://maximos-domadios-church.web.app' : null) },
      };
      const res = await worker.fetch(
        badReq,
        { SENTRY_DSN: 'https://pub@o456.ingest.us.sentry.io/789', CF_VERSION_METADATA: { id: 'ver-500' } },
        { waitUntil: (p) => pending.push(p) },
      );
      await Promise.all(pending);
      assert.equal(res.status, 500);
      assert.equal(res.headers.get('access-control-allow-origin'), 'https://maximos-domadios-church.web.app');
      assert.equal(JSON.parse(await res.text()).error, 'internal_error');
      assert.equal(sentryCalls.length, 1);
      assert.equal(sentryCalls[0].body.tags.section, 'push_queue_http');
      assert.equal(sentryCalls[0].body.release, 'ver-500');
    } finally {
      globalThis.fetch = origFetch;
      console.error = origErr;
    }
  });
});
