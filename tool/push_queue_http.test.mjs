// Unit tests for POST /push-queue Cloudflare Worker handler (Node 22+).
// Runs via: node --test tool/push_queue_http.test.mjs

import { beforeEach, describe, test } from 'node:test';
import assert from 'node:assert/strict';

import worker from './cf_push_worker.js';
import {
  PUSH_QUEUE_LIMITS,
  _resetPushQueueHttpStateForTesting,
  handlePushQueueRequest,
  isAllowedOrigin,
  readBodyTextWithLimit,
  validatePushQueuePayload,
} from './push_queue_http.js';

const HOSTING_ORIGIN = 'https://maximos-domadios-church.web.app';
const VALID_TOKEN = 'valid_fcm_token_' + 'a'.repeat(100);
const VALID_PREV_TOKEN = 'prev_fcm_token__' + 'p'.repeat(100);
const FAKE_SA = {
  project_id: 'asafra-church-portal',
  client_email: 'test@asafra-church-portal.iam.gserviceaccount.com',
  private_key: 'unused-in-mocked-mintToken',
};

function makeKv(initial = {}) {
  const store = new Map(Object.entries(initial));
  const puts = [];
  return {
    store,
    puts,
    async get(k) {
      return store.has(k) ? store.get(k) : null;
    },
    async put(k, v, opts) {
      puts.push({ k, v, opts });
      store.set(k, v);
    },
  };
}

function makeRequest(body, { method = 'POST', origin = HOSTING_ORIGIN, ip = '203.0.113.10', url = 'https://worker.example/push-queue' } = {}) {
  const headers = new Headers();
  if (origin !== null) headers.set('origin', origin);
  if (ip !== null) headers.set('cf-connecting-ip', ip);
  if (body !== undefined) headers.set('content-type', 'application/json');
  return new Request(url, {
    method,
    headers,
    body: body === undefined ? undefined : typeof body === 'string' ? body : JSON.stringify(body),
  });
}

describe('push_queue_http CORS & method enforcement', () => {
  beforeEach(() => {
    _resetPushQueueHttpStateForTesting();
  });

  test('allows production Hosting origins, Pages origins, PR preview channels, and configured extra origins', () => {
    assert.equal(isAllowedOrigin('https://maximos-domadios-church.web.app', {}), true);
    assert.equal(isAllowedOrigin('https://maximos-domadios-church.firebaseapp.com', {}), true);
    assert.equal(isAllowedOrigin('https://asafra-church-portal.web.app', {}), true);
    assert.equal(isAllowedOrigin('https://maximos-domadios-church.pages.dev', {}), true);
    assert.equal(isAllowedOrigin('https://pr-42.maximos-domadios-church.pages.dev', {}), true);
    assert.equal(isAllowedOrigin('https://a1b2c3d4.maximos-domadios-church.pages.dev', {}), true);
    assert.equal(isAllowedOrigin('https://maximos-domadios-church--pr-42-abc123.web.app', {}), true);
    assert.equal(isAllowedOrigin('https://evil.example', {}), false);
    assert.equal(isAllowedOrigin('https://maximos-domadios-church.web.app.evil.example', {}), false);
    assert.equal(isAllowedOrigin('https://maximos-domadios-church.pages.dev.evil.example', {}), false);
    assert.equal(isAllowedOrigin('https://evil.sub.maximos-domadios-church.pages.dev', {}), false);
    assert.equal(isAllowedOrigin('https://evil-maximos-domadios-church.pages.dev', {}), false);
    assert.equal(isAllowedOrigin('http://maximos-domadios-church.pages.dev', {}), false);
    assert.equal(isAllowedOrigin('https://-bad.maximos-domadios-church.pages.dev', {}), false);
    assert.equal(
      isAllowedOrigin('https://custom.church.org', { PUSH_QUEUE_ALLOWED_ORIGINS: 'https://custom.church.org' }),
      true,
    );
  });

  test('OPTIONS preflight returns 204 for Cloudflare Pages origin', async () => {
    const pagesOrigin = 'https://maximos-domadios-church.pages.dev';
    const res = await handlePushQueueRequest(
      makeRequest(undefined, { method: 'OPTIONS', origin: pagesOrigin }),
      {},
    );
    assert.equal(res.status, 204);
    assert.equal(res.headers.get('access-control-allow-origin'), pagesOrigin);
    assert.match(res.headers.get('access-control-allow-methods'), /POST/);
  });

  test('OPTIONS preflight returns 204 for allowed origin and 403 for disallowed/missing origin', async () => {
    const okRes = await handlePushQueueRequest(makeRequest(undefined, { method: 'OPTIONS' }), {});
    assert.equal(okRes.status, 204);
    assert.equal(okRes.headers.get('access-control-allow-origin'), HOSTING_ORIGIN);
    assert.match(okRes.headers.get('access-control-allow-methods'), /POST/);

    const badRes = await handlePushQueueRequest(
      makeRequest(undefined, { method: 'OPTIONS', origin: 'https://attacker.example' }),
      {},
    );
    assert.equal(badRes.status, 403);
    assert.equal(badRes.headers.get('access-control-allow-origin'), null);

    const missingRes = await handlePushQueueRequest(makeRequest(undefined, { method: 'OPTIONS', origin: null }), {});
    assert.equal(missingRes.status, 403);
  });

  test('rejects disallowed origin and non-POST methods', async () => {
    const badOrigin = await handlePushQueueRequest(
      makeRequest({ token: VALID_TOKEN, want: ['web_announcements_ar'] }, { origin: 'https://attacker.example' }),
      { FIREBASE_SERVICE_ACCOUNT: FAKE_SA },
    );
    assert.equal(badOrigin.status, 403);
    assert.equal((await badOrigin.json()).error, 'forbidden_origin');

    const getRes = await handlePushQueueRequest(makeRequest(undefined, { method: 'GET' }), {});
    assert.equal(getRes.status, 405);
  });
});

describe('push_queue_http payload validation', () => {
  test('accepts valid payloads with recurring/once-off reminders and optional prevToken', () => {
    const res = validatePushQueuePayload(
      JSON.stringify({
        token: VALID_TOKEN,
        prevToken: VALID_PREV_TOKEN,
        want: ['web_announcements_ar', 'web_seasons_ar'],
        rem: 'web_rem_lit-sun1_60_ar,web_rem_day-5d16df6bbc_20261115_15_ar',
        drop: 'web_rem_season-pascha_1440_ar',
      }),
    );
    assert.equal(res.error, undefined);
    assert.equal(res.payload.token, VALID_TOKEN);
    assert.equal(res.payload.prevToken, VALID_PREV_TOKEN);
    assert.deepEqual(res.payload.want, ['web_announcements_ar', 'web_seasons_ar']);
  });

  test('rejects invalid tokens, unknown fields, illegal topics, and oversized lists', () => {
    assert.equal(validatePushQueuePayload('not-json').error, 'invalid_json');
    assert.equal(validatePushQueuePayload(JSON.stringify({ token: 'short', want: [] })).error, 'invalid_token_format');
    assert.equal(
      validatePushQueuePayload(JSON.stringify({ token: VALID_TOKEN, prevToken: 'bad', want: [] })).error,
      'invalid_prev_token',
    );
    assert.equal(
      validatePushQueuePayload(JSON.stringify({ token: VALID_TOKEN, want: [], extra: 1 })).error,
      'unknown_field',
    );
    assert.equal(
      validatePushQueuePayload(JSON.stringify({ token: VALID_TOKEN, want: ['web_verse_daily_ar'] })).error,
      'invalid_want',
    );
    assert.equal(
      validatePushQueuePayload(JSON.stringify({ token: VALID_TOKEN, want: ['test_kerollos1'] })).error,
      'invalid_want',
    );
    assert.equal(
      validatePushQueuePayload(
        JSON.stringify({
          token: VALID_TOKEN,
          want: ['web_announcements_ar', 'web_seasons_ar', 'web_announcements_en'],
        }),
      ).error,
      'invalid_want',
    );
    assert.equal(
      validatePushQueuePayload(
        JSON.stringify({ token: VALID_TOKEN, want: [], rem: 'web_rem_lit-sun1_7_ar' }),
      ).error,
      'invalid_rem',
    );
    const rem31 = Array.from({ length: 31 }, (_, i) => `web_rem_lit-${i}_60_ar`).join(',');
    assert.equal(
      validatePushQueuePayload(JSON.stringify({ token: VALID_TOKEN, want: [], rem: rem31 })).error,
      'invalid_rem',
    );
    assert.equal(
      validatePushQueuePayload(JSON.stringify({ token: VALID_TOKEN, want: [], drop: 'web_rem_lit-UPPER_60_ar' })).error,
      'invalid_drop',
    );
  });
});

describe('push_queue_http IID validation and throttling', () => {
  beforeEach(() => {
    _resetPushQueueHttpStateForTesting();
  });

  test('validates token via IID, enqueues push_queue doc, and updates KV quota', async () => {
    const kv = makeKv();
    const calls = [];
    const fetchImpl = async (url, init) => {
      calls.push({ url: String(url), method: init?.method, body: init?.body ? JSON.parse(init.body) : null });
      if (String(url).includes('iid.googleapis.com/iid/v1:batchAdd')) {
        return new Response(JSON.stringify({ results: [{}] }), { status: 200 });
      }
      if (String(url).includes('firestore.googleapis.com/v1/projects/asafra-church-portal/databases/(default)/documents/push_queue/')) {
        return new Response(JSON.stringify({ fields: {} }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${url}`);
    };

    const waitUntilTasks = [];
    const res = await handlePushQueueRequest(
      makeRequest({
        token: VALID_TOKEN,
        want: ['web_announcements_ar'],
        rem: 'web_rem_lit-sun1_60_ar',
        drop: '',
      }),
      { FIREBASE_SERVICE_ACCOUNT: FAKE_SA, PUSH_KV: kv },
      { waitUntil: (p) => waitUntilTasks.push(p) },
      {
        fetchImpl,
        mintToken: async () => 'ya29.mock',
        now: new Date('2026-12-12T12:00:00Z'),
      },
    );

    assert.equal(res.status, 200);
    assert.equal(res.headers.get('access-control-allow-origin'), HOSTING_ORIGIN);
    const body = await res.json();
    assert.equal(body.ok, true);
    assert.match(body.id, /^q\d+_[0-9a-f]{12}$/);

    // IID batchAdd called first, then Firestore push_queue write
    assert.equal(calls.length, 2);
    assert.match(calls[0].url, /iid\.googleapis\.com\/iid\/v1:batchAdd$/);
    assert.equal(calls[0].body.to, '/topics/web_announcements_ar');
    assert.deepEqual(calls[0].body.registration_tokens, [VALID_TOKEN]);
    assert.match(calls[1].url, /\/documents\/push_queue\/q/);

    await Promise.all(waitUntilTasks);
    assert.equal(kv.puts.length, 1);
    const saved = JSON.parse(kv.puts[0].v);
    assert.equal(saved.n, 1);
  });

  test('unsubscribe-all (want: []) validates token via IID batchRemove before enqueuing', async () => {
    const kv = makeKv();
    const iidOps = [];
    const fetchImpl = async (url) => {
      if (String(url).includes('iid.googleapis.com')) {
        iidOps.push(String(url));
        return new Response(JSON.stringify({ results: [{}] }), { status: 200 });
      }
      return new Response(JSON.stringify({ fields: {} }), { status: 200 });
    };

    const res = await handlePushQueueRequest(
      makeRequest({ token: VALID_TOKEN, want: [], rem: '', drop: 'web_rem_lit-sun1_60_ar' }),
      { FIREBASE_SERVICE_ACCOUNT: FAKE_SA, PUSH_KV: kv },
      { fetchImpl, mintToken: async () => 'ya29.mock', now: new Date('2026-12-12T12:00:00Z') },
    );

    assert.equal(res.status, 200);
    assert.equal(iidOps.length, 1);
    assert.match(iidOps[0], /iid\/v1:batchRemove$/);
  });

  test('rejects fabricated tokens via IID without writing to Firestore or spending KV writes, and throttles attacker IP without blocking legitimate users', async () => {
    const kv = makeKv();
    let firestoreWrites = 0;
    let iidCalls = 0;

    const fetchImpl = async (url, init) => {
      const s = String(url);
      if (s.includes('iid.googleapis.com')) {
        iidCalls++;
        const payload = JSON.parse(init.body);
        const tok = payload.registration_tokens[0];
        if (tok.startsWith('inert_synthetic_token_')) {
          return new Response(JSON.stringify({ results: [{ error: 'INVALID_REGISTRATION_TOKEN' }] }), { status: 200 });
        }
        return new Response(JSON.stringify({ results: [{}] }), { status: 200 });
      }
      if (s.includes('firestore.googleapis.com')) {
        firestoreWrites++;
        return new Response(JSON.stringify({ fields: {} }), { status: 200 });
      }
      throw new Error(`Unexpected URL: ${s}`);
    };

    const now = new Date('2026-12-12T12:00:00Z');
    const env = { FIREBASE_SERVICE_ACCOUNT: FAKE_SA, PUSH_KV: kv };

    // Attacker rotates fabricated tokens from one IP
    for (let i = 0; i < PUSH_QUEUE_LIMITS.ipPerMinute; i++) {
      const fakeTok = `inert_synthetic_token_${String(i).padStart(2, '0')}_` + '0'.repeat(76);
      const res = await handlePushQueueRequest(
        makeRequest({ token: fakeTok, want: ['web_announcements_ar'] }, { ip: '198.51.100.99' }),
        env,
        { fetchImpl, mintToken: async () => 'ya29.mock', now },
      );
      assert.equal(res.status, 400);
      assert.equal((await res.json()).error, 'invalid_token');
    }

    // Zero Firestore writes and zero KV writes spent on fabricated tokens!
    assert.equal(firestoreWrites, 0);
    assert.equal(kv.puts.length, 0);
    assert.equal(iidCalls, PUSH_QUEUE_LIMITS.ipPerMinute);

    // Next request from the same attacker IP is blocked in-memory with 429 (no IID call!)
    const throttled = await handlePushQueueRequest(
      makeRequest(
        { token: 'inert_synthetic_token_XX_' + '0'.repeat(76), want: ['web_announcements_ar'] },
        { ip: '198.51.100.99' },
      ),
      env,
      { fetchImpl, mintToken: async () => 'ya29.mock', now },
    );
    assert.equal(throttled.status, 429);
    assert.equal((await throttled.json()).error, 'ip_cap');
    assert.equal(iidCalls, PUSH_QUEUE_LIMITS.ipPerMinute, 'throttled IP must not trigger IID call');
    assert.equal(kv.puts.length, 0);

    // Legitimate subscriber from a different IP still succeeds!
    const legitRes = await handlePushQueueRequest(
      makeRequest({ token: VALID_TOKEN, want: ['web_announcements_ar'] }, { ip: '203.0.113.55' }),
      env,
      { fetchImpl, mintToken: async () => 'ya29.mock', now },
    );
    assert.equal(legitRes.status, 200);
    assert.equal(firestoreWrites, 1);
    assert.equal(kv.puts.length, 1);
    assert.equal(JSON.parse(kv.puts[0].v).n, 1);
  });

  test('returns 503 on transient IID failure without writing to Firestore or KV', async () => {
    const kv = makeKv();
    const fetchImpl = async () => new Response('service unavailable', { status: 503 });

    const res = await handlePushQueueRequest(
      makeRequest({ token: VALID_TOKEN, want: ['web_announcements_ar'] }),
      { FIREBASE_SERVICE_ACCOUNT: FAKE_SA, PUSH_KV: kv },
      { fetchImpl, mintToken: async () => 'ya29.mock', now: new Date('2026-12-12T12:00:00Z') },
    );
    assert.equal(res.status, 503);
    assert.equal((await res.json()).error, 'iid_unavailable');
    assert.equal(kv.puts.length, 0);
  });

  test('enforces global daily cap from PUSH_KV before calling IID', async () => {
    const now = new Date('2026-12-12T12:00:00Z');
    const kv = makeKv({
      'pushq:20261212': JSON.stringify({ n: PUSH_QUEUE_LIMITS.globalPerDay, i: {}, t: {}, m: {} }),
    });
    let fetchCalled = false;
    const fetchImpl = async () => {
      fetchCalled = true;
      return new Response('{}', { status: 200 });
    };

    const res = await handlePushQueueRequest(
      makeRequest({ token: VALID_TOKEN, want: ['web_announcements_ar'] }),
      { FIREBASE_SERVICE_ACCOUNT: FAKE_SA, PUSH_KV: kv },
      { fetchImpl, mintToken: async () => 'ya29.mock', now },
    );
    assert.equal(res.status, 429);
    assert.equal((await res.json()).error, 'global_cap');
    assert.equal(fetchCalled, false);
  });

  test('cf_push_worker.fetch routes POST /push-queue to handlePushQueueRequest', async () => {
    const res = await worker.fetch(
      makeRequest({ token: 'short', want: [] }, { origin: HOSTING_ORIGIN }),
      {},
      { waitUntil: () => {} },
    );
    assert.equal(res.status, 400);
    assert.equal((await res.json()).error, 'invalid_token_format');
  });

  test('PR-15.1: reports 503 unconfigured and auth_unavailable to Sentry via ctx.waitUntil with cooldown', async () => {
    const { _resetWorkerSentryCooldownsForTesting } = await import('./worker_sentry.js');
    _resetWorkerSentryCooldownsForTesting();
    const sentryCalls = [];
    const pending = [];
    const fetchImpl = async (url, init) => {
      if (String(url).includes('sentry.io')) {
        sentryCalls.push(JSON.parse(init.body));
        return new Response('{}', { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };
    const makeReq = () =>
      makeRequest({
        token: VALID_TOKEN,
        want: ['web_announcements_ar'],
        rem: '',
        drop: '',
      });
    const env = { SENTRY_DSN: 'https://pub@o1.ingest.sentry.io/99', WORKER_RELEASE: 'pq@1' };
    const ctx = { waitUntil: (p) => pending.push(p) };
    const now = new Date('2026-12-14T10:00:00Z');

    // First unconfigured reports; second within 60s is throttled by cooldown.
    assert.equal((await handlePushQueueRequest(makeReq(), env, ctx, { fetchImpl, now })).status, 503);
    assert.equal((await handlePushQueueRequest(makeReq(), env, ctx, { fetchImpl, now })).status, 503);
    await Promise.all(pending);
    assert.equal(sentryCalls.length, 1);
    assert.equal(sentryCalls[0].tags.section, 'push_queue_http');
    assert.equal(sentryCalls[0].release, 'pq@1');
  });

  test('readBodyTextWithLimit rejects oversized Content-Length, cancels overflowing streams, and decodes split UTF-8', async () => {
    let readerCalled = false;
    const fakeHeaderReq = {
      headers: new Headers({ 'content-length': String(PUSH_QUEUE_LIMITS.maxBodyBytes + 1) }),
      body: {
        getReader() {
          readerCalled = true;
          throw new Error('must not read body when Content-Length exceeds limit');
        },
      },
    };
    assert.deepEqual(await readBodyTextWithLimit(fakeHeaderReq, PUSH_QUEUE_LIMITS.maxBodyBytes), { tooLarge: true });
    assert.equal(readerCalled, false);

    let cancelled = false;
    const overflowing = new ReadableStream({
      pull(controller) {
        controller.enqueue(new Uint8Array(100));
      },
      cancel() {
        cancelled = true;
      },
    });
    const streamReq = new Request('https://worker.example/push-queue', {
      method: 'POST',
      headers: { origin: HOSTING_ORIGIN, 'content-type': 'application/json' },
      body: overflowing,
      duplex: 'half',
    });
    const res = await handlePushQueueRequest(streamReq, {});
    assert.equal(res.status, 413);
    assert.equal((await res.json()).error, 'payload_too_large');
    assert.equal(cancelled, true);

    const bytes = new TextEncoder().encode('كنيسة');
    const splitStream = new ReadableStream({
      start(controller) {
        controller.enqueue(bytes.slice(0, 3));
        controller.enqueue(bytes.slice(3));
        controller.close();
      },
    });
    const utf8Req = new Request('https://worker.example/push-queue', {
      method: 'POST',
      body: splitStream,
      duplex: 'half',
    });
    assert.deepEqual(await readBodyTextWithLimit(utf8Req, 64), { text: 'كنيسة' });
  });

  test('PR-24.7a: enforces mem attempt limit synchronously before loadKvBucket resolves', async () => {
    let releaseKv;
    const kvGate = new Promise((resolve) => {
      releaseKv = resolve;
    });
    const kv = {
      puts: [],
      async get() {
        await kvGate;
        return null;
      },
      async put(k, v) {
        this.puts.push({ k, v });
      },
    };
    let iidCalls = 0;
    const fetchImpl = async (url) => {
      if (String(url).includes('iid.googleapis.com')) {
        iidCalls += 1;
        return new Response(JSON.stringify({ results: [{ error: 'INVALID_REGISTRATION_TOKEN' }] }), { status: 200 });
      }
      return new Response('{}', { status: 200 });
    };
    const now = new Date('2026-12-12T12:00:00Z');
    const env = { FIREBASE_SERVICE_ACCOUNT: FAKE_SA, PUSH_KV: kv };

    // Fire ipPerMinute + 4 concurrent requests from the same IP while KV.get is stalled.
    const promises = Array.from({ length: PUSH_QUEUE_LIMITS.ipPerMinute + 4 }, (_, idx) =>
      handlePushQueueRequest(
        makeRequest(
          { token: `inert_sync_tok_${String(idx).padStart(2, '0')}_` + '0'.repeat(83), want: ['web_announcements_ar'] },
          { ip: '198.51.100.77' },
        ),
        env,
        { fetchImpl, mintToken: async () => 'ya29.mock', now },
      ),
    );
    await new Promise((r) => setTimeout(r, 15));
    releaseKv();
    const responses = await Promise.all(promises);
    const statuses = responses.map((r) => r.status);
    assert.equal(statuses.filter((s) => s === 429).length, 4);
    assert.equal(statuses.filter((s) => s === 400).length, PUSH_QUEUE_LIMITS.ipPerMinute);
    assert.equal(iidCalls, PUSH_QUEUE_LIMITS.ipPerMinute);
  });

  test('PR-24.7a: reserves pending slots before async IID/enqueue, rolls back on failure, and merges monotonically on KV write', async () => {
    const now = new Date('2026-12-12T12:00:00Z');
    const dayKey = 'pushq:20261212';
    const kv = makeKv({
      [dayKey]: JSON.stringify({ n: PUSH_QUEUE_LIMITS.globalPerDay - 1, i: {}, t: {}, m: {} }),
    });
    let releaseIid;
    const iidGate = new Promise((resolve) => {
      releaseIid = resolve;
    });
    let markIidEntered;
    const iidEntered = new Promise((resolve) => {
      markIidEntered = resolve;
    });
    let iidCalls = 0;
    let shouldFailFirstIid = true;
    const fetchImpl = async (url) => {
      if (String(url).includes('iid.googleapis.com')) {
        iidCalls += 1;
        if (shouldFailFirstIid) {
          shouldFailFirstIid = false;
          markIidEntered();
          await iidGate;
          return new Response(JSON.stringify({ results: [{ error: 'INVALID_REGISTRATION_TOKEN' }] }), { status: 200 });
        }
        return new Response(JSON.stringify({ results: [{}] }), { status: 200 });
      }
      return new Response(JSON.stringify({ fields: {} }), { status: 200 });
    };
    const env = { FIREBASE_SERVICE_ACCOUNT: FAKE_SA, PUSH_KV: kv };

    // reqA holds the final global slot inside IID; reqB must be blocked immediately with 429.
    const reqA = handlePushQueueRequest(
      makeRequest({ token: VALID_TOKEN, want: ['web_announcements_ar'] }, { ip: '203.0.113.1' }),
      env,
      { fetchImpl, mintToken: async () => 'ya29.mock', now },
    );
    let resB;
    try {
      await iidEntered;
      resB = await handlePushQueueRequest(
        makeRequest({ token: VALID_PREV_TOKEN, want: ['web_announcements_ar'] }, { ip: '203.0.113.2' }),
        env,
        { fetchImpl, mintToken: async () => 'ya29.mock', now },
      );
    } finally {
      releaseIid();
    }
    assert.equal(resB.status, 429);
    assert.equal((await resB.json()).error, 'global_cap');
    assert.equal(iidCalls, 1);
    const resA = await reqA;
    assert.equal(resA.status, 400);
    assert.equal(kv.puts.length, 0);

    const resC = await handlePushQueueRequest(
      makeRequest({ token: VALID_PREV_TOKEN, want: ['web_announcements_ar'] }, { ip: '203.0.113.3' }),
      env,
      { fetchImpl, mintToken: async () => 'ya29.mock', now },
    );
    assert.equal(resC.status, 200);
    assert.equal(JSON.parse(kv.puts.at(-1).v).n, PUSH_QUEUE_LIMITS.globalPerDay);
  });

  test('PR-24.7a: re-merges monotonically with PUSH_KV updates written during async IID/enqueue', async () => {
    const now = new Date('2026-12-12T12:00:00Z');
    const dayKey = 'pushq:20261212';
    const kv = makeKv({
      [dayKey]: JSON.stringify({ n: 2, i: { other_ip: 2 }, t: { other_tok: 2 }, m: {} }),
    });
    const fetchImpl = async (url) => {
      if (String(url).includes('iid.googleapis.com')) {
        // Simulate another isolate advancing PUSH_KV while IID is in flight.
        kv.store.set(dayKey, JSON.stringify({ n: 10, i: { other_ip: 9 }, t: { other_tok: 8 }, m: {} }));
        return new Response(JSON.stringify({ results: [{}] }), { status: 200 });
      }
      return new Response(JSON.stringify({ fields: {} }), { status: 200 });
    };
    const env = { FIREBASE_SERVICE_ACCOUNT: FAKE_SA, PUSH_KV: kv };

    const res = await handlePushQueueRequest(
      makeRequest({ token: VALID_TOKEN, want: ['web_announcements_ar'] }, { ip: '203.0.113.9' }),
      env,
      { fetchImpl, mintToken: async () => 'ya29.mock', now },
    );
    assert.equal(res.status, 200);
    const saved = JSON.parse(kv.puts.at(-1).v);
    assert.equal(saved.n, 10, 'must not overwrite higher cross-isolate global count downward');
    assert.equal(saved.i.other_ip, 9, 'must preserve other IP counters from KV');
    assert.equal(saved.t.other_tok, 8, 'must preserve other token counters from KV');
  });

  test('PR-24.7a: skips PUSH_KV.put when final re-read throws so higher cross-isolate counts are not overwritten', async () => {
    const now = new Date('2026-12-12T12:00:00Z');
    const dayKey = 'pushq:20261212';
    const stored = new Map([[dayKey, JSON.stringify({ n: 40, i: {}, t: {}, m: {} })]]);
    const puts = [];
    let getCalls = 0;
    const kv = {
      puts,
      async get(k) {
        getCalls += 1;
        if (getCalls === 2) {
          // Simulate another isolate storing n=100 right as our final re-read fails.
          stored.set(dayKey, JSON.stringify({ n: 100, i: {}, t: {}, m: {} }));
          throw new Error('transient KV read failure');
        }
        return stored.has(k) ? stored.get(k) : null;
      },
      async put(k, v) {
        puts.push({ k, v });
        stored.set(k, v);
      },
    };
    const fetchImpl = async (url) => {
      if (String(url).includes('iid.googleapis.com')) {
        return new Response(JSON.stringify({ results: [{}] }), { status: 200 });
      }
      return new Response(JSON.stringify({ fields: {} }), { status: 200 });
    };
    const env = { FIREBASE_SERVICE_ACCOUNT: FAKE_SA, PUSH_KV: kv };

    const res = await handlePushQueueRequest(
      makeRequest({ token: VALID_TOKEN, want: ['web_announcements_ar'] }, { ip: '203.0.113.15' }),
      env,
      { fetchImpl, mintToken: async () => 'ya29.mock', now },
    );
    assert.equal(res.status, 200);
    assert.equal(puts.length, 0, 'must skip kv.put when final re-read throws');
    assert.equal(JSON.parse(stored.get(dayKey)).n, 100);
  });
});
