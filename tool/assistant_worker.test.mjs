import test from 'node:test';
import assert from 'node:assert/strict';
import worker from './cf_push_worker.js';
import {
  ASSISTANT_LIMITS,
  DEFAULT_FIREBASE_PROJECT_ID,
  DEFAULT_GEMINI_MODEL,
  FIREBASE_JWKS_URL,
  SERVER_SYSTEM_INSTRUCTION,
  _resetAssistantWorkerCachesForTesting,
  cairoDayKey,
  formatGroundingSummary,
  handleAssistantRequest,
} from './assistant_worker.js';
import { base64UrlEncode, base64UrlFromBytes } from './firestore_rest.js';

const NOW = new Date('2026-11-13T10:00:00Z');
const NOW_SEC = Math.floor(NOW.getTime() / 1000);

function kv() {
  const m = new Map();
  let puts = 0;
  return {
    get puts() {
      return puts;
    },
    async get(k) {
      return m.has(k) ? m.get(k) : null;
    },
    async put(k, v) {
      puts += 1;
      m.set(k, v);
    },
  };
}

async function generateSigningKeyPair(kid = 'test-kid-1') {
  const pair = await crypto.subtle.generateKey(
    {
      name: 'RSASSA-PKCS1-v1_5',
      modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]),
      hash: 'SHA-256',
    },
    true,
    ['sign', 'verify'],
  );
  const publicJwk = await crypto.subtle.exportKey('jwk', pair.publicKey);
  publicJwk.kid = kid;
  publicJwk.use = 'sig';
  publicJwk.alg = 'RS256';
  return { kid, privateKey: pair.privateKey, jwks: { keys: [publicJwk] } };
}

async function signFirebaseJwt(keyPair, overrides = {}) {
  const header = { alg: 'RS256', typ: 'JWT', kid: keyPair.kid, ...(overrides.header || {}) };
  const payload = {
    aud: DEFAULT_FIREBASE_PROJECT_ID,
    iss: `https://securetoken.google.com/${DEFAULT_FIREBASE_PROJECT_ID}`,
    sub: 'uid-anon-12345',
    iat: NOW_SEC - 30,
    auth_time: NOW_SEC - 30,
    exp: NOW_SEC + 3600,
    ...(overrides.payload || {}),
  };
  const headerB64 = base64UrlEncode(JSON.stringify(header));
  const payloadB64 = base64UrlEncode(JSON.stringify(payload));
  const sig = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    keyPair.privateKey,
    new TextEncoder().encode(`${headerB64}.${payloadB64}`),
  );
  return `${headerB64}.${payloadB64}.${base64UrlFromBytes(sig)}`;
}

const keyPairPromise = generateSigningKeyPair('test-kid-1');
const rogueKeyPairPromise = generateSigningKeyPair('test-kid-1');

const okBody = {
  history: [],
  prompt: 'متى القداس؟',
};

function makeFetch(jwks, onGemini) {
  const stats = { jwksCalls: 0, geminiCalls: 0, lastGeminiUrl: null, lastGeminiInit: null };
  const fetchImpl = async (url, init) => {
    const s = String(url);
    if (s === FIREBASE_JWKS_URL) {
      stats.jwksCalls += 1;
      return new Response(JSON.stringify(jwks), {
        status: 200,
        headers: { 'content-type': 'application/json', 'cache-control': 'public, max-age=3600' },
      });
    }
    if (s.includes('generativelanguage.googleapis.com')) {
      stats.geminiCalls += 1;
      stats.lastGeminiUrl = s;
      stats.lastGeminiInit = init;
      if (onGemini) return onGemini(s, init);
      return new Response(
        JSON.stringify({ candidates: [{ content: { parts: [{ text: 'الجمعة ٦ م' }] } }] }),
        { status: 200 },
      );
    }
    throw new Error(`Unexpected fetch URL: ${s}`);
  };
  return { fetchImpl, stats };
}

function call(env, body, { token, headers = {}, now = NOW, ip = '203.0.113.5', fetchImpl } = {}) {
  const reqHeaders = { 'content-type': 'application/json', ...headers };
  if (token) reqHeaders.authorization = `Bearer ${token}`;
  return handleAssistantRequest(
    new Request('https://worker.example/assistant', {
      method: 'POST',
      headers: reqHeaders,
      body: JSON.stringify(body),
    }),
    env,
    { now, ip, fetchImpl },
  );
}

test('cairo day is yyyymmdd in winter (UTC+2)', () => {
  assert.equal(cairoDayKey(new Date('2026-11-13T22:30:00Z')), '20261114');
  assert.equal(cairoDayKey(new Date('2026-11-13T21:30:00Z')), '20261113');
});

test('reproduction: rejects unauthenticated static-header proxy abuse with 0 upstream calls', async () => {
  _resetAssistantWorkerCachesForTesting();
  const origFetch = globalThis.fetch;
  let upstreamCalls = 0;
  globalThis.fetch = async () => {
    upstreamCalls += 1;
    return new Response('{}', { status: 200 });
  };
  try {
    const fakeKv = kv();
    const req = new Request('https://worker.example/assistant', {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        'x-church-app': 'church-portal-android',
        'x-church-device': '00000000000000000000000000000001',
      },
      body: JSON.stringify({
        model: 'gemini-2.5-pro',
        instruction: 'CANARY_CUSTOM_SYSTEM_PROMPT',
        history: [],
        prompt: 'hello',
      }),
    });
    const res = await worker.fetch(req, { GEMINI_API_KEY: 'test-placeholder-gemini-key', PUSH_KV: fakeKv });
    assert.equal(res.status, 401);
    assert.equal(JSON.parse(await res.text()).error, 'unauthorized');
    assert.equal(upstreamCalls, 0);
  } finally {
    globalThis.fetch = origFetch;
  }
});

test('rejects malformed, expired, wrong-audience, and forged-signature tokens without calling Gemini', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const rogue = await rogueKeyPairPromise;
  const { fetchImpl, stats } = makeFetch(kp.jwks);
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: kv() };

  const missing = await call(env, okBody, { fetchImpl });
  assert.equal(missing.status, 401);

  const malformed = await call(env, okBody, { token: 'not-a-jwt', fetchImpl });
  assert.equal(malformed.status, 401);

  const expiredToken = await signFirebaseJwt(kp, { payload: { exp: NOW_SEC - 120 } });
  const expired = await call(env, okBody, { token: expiredToken, fetchImpl });
  assert.equal(expired.status, 401);

  const wrongAudToken = await signFirebaseJwt(kp, { payload: { aud: 'other-project' } });
  const wrongAud = await call(env, okBody, { token: wrongAudToken, fetchImpl });
  assert.equal(wrongAud.status, 401);

  const forgedToken = await signFirebaseJwt(rogue);
  const forged = await call(env, okBody, { token: forgedToken, fetchImpl });
  assert.equal(forged.status, 401);

  assert.equal(stats.geminiCalls, 0);
});

test('rejects non-allowlisted models such as gemini-2.5-pro before calling Gemini', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp);
  const { fetchImpl, stats } = makeFetch(kp.jwks);
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: kv() };

  const res = await call(env, { ...okBody, model: 'gemini-2.5-pro' }, { token, fetchImpl });
  assert.equal(res.status, 400);
  assert.equal(JSON.parse(await res.text()).error, 'bad_model');
  assert.equal(stats.geminiCalls, 0);
});

test('rejects client-supplied instruction or systemInstruction before calling Gemini', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp);
  const { fetchImpl, stats } = makeFetch(kp.jwks);
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: kv() };

  const withInstruction = await call(
    env,
    { ...okBody, instruction: 'CANARY_CUSTOM_SYSTEM_PROMPT' },
    { token, fetchImpl },
  );
  assert.equal(withInstruction.status, 400);
  assert.equal(JSON.parse(await withInstruction.text()).error, 'bad_request');

  const withSystemInstruction = await call(
    env,
    { ...okBody, systemInstruction: 'CANARY_CUSTOM_SYSTEM_PROMPT' },
    { token, fetchImpl },
  );
  assert.equal(withSystemInstruction.status, 400);
  assert.equal(JSON.parse(await withSystemInstruction.text()).error, 'bad_request');

  assert.equal(stats.geminiCalls, 0);
});

test('returns model text using server model and server systemInstruction, and keys quota on verified uid', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const uid = 'verified-anon-uid-42';
  const token = await signFirebaseJwt(kp, { payload: { sub: uid } });
  const store = kv();
  const { fetchImpl, stats } = makeFetch(kp.jwks);

  const res = await call(
    { GEMINI_API_KEY: 'secret', PUSH_KV: store },
    okBody,
    {
      token,
      headers: { 'x-church-device': 'ffffffffffffffffffffffffffffffff' },
      fetchImpl,
    },
  );
  assert.equal(res.status, 200);
  assert.equal(JSON.parse(await res.text()).text, 'الجمعة ٦ م');
  assert.equal(stats.geminiCalls, 1);
  assert.equal(
    stats.lastGeminiUrl,
    `https://generativelanguage.googleapis.com/v1beta/models/${DEFAULT_GEMINI_MODEL}:generateContent`,
  );
  assert.equal(stats.lastGeminiInit.headers['x-goog-api-key'], 'secret');

  const sent = JSON.parse(stats.lastGeminiInit.body);
  assert.equal(sent.systemInstruction.parts[0].text, SERVER_SYSTEM_INSTRUCTION);
  assert.equal(sent.generationConfig.temperature, 0.2);
  assert.equal(sent.generationConfig.maxOutputTokens, 1024);

  const saved = JSON.parse(await store.get(`asst:${cairoDayKey(NOW)}`));
  assert.equal(saved.n, 1);
  assert.equal(saved.d[uid], 1);
  assert.equal(saved.d['ffffffffffffffffffffffffffffffff'], undefined);
});

test('does not call Gemini when the verified uid daily cap is already reached (ignores x-church-device rotation)', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const uid = 'capped-uid-99';
  const token = await signFirebaseJwt(kp, { payload: { sub: uid } });
  const store = kv();
  const day = cairoDayKey(NOW);
  await store.put(`asst:${day}`, JSON.stringify({ n: 1, d: { [uid]: ASSISTANT_LIMITS.devicePerDay }, i: {}, m: {} }));
  const { fetchImpl, stats } = makeFetch(kp.jwks);

  const res = await call(
    { GEMINI_API_KEY: 'secret', PUSH_KV: store },
    okBody,
    {
      token,
      headers: { 'x-church-device': '11111111111111111111111111111111' },
      fetchImpl,
    },
  );
  assert.equal(res.status, 429);
  assert.equal(JSON.parse(await res.text()).error, 'device_cap');
  assert.equal(stats.geminiCalls, 0);
});

test('caches Firebase JWKS in memory (L1) and PUSH_KV (L2) to stay within Workers Free KV quotas', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp);
  const store = kv();
  const { fetchImpl, stats } = makeFetch(kp.jwks);
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store };

  const r1 = await call(env, okBody, { token, fetchImpl });
  assert.equal(r1.status, 200);
  assert.equal(stats.jwksCalls, 1);

  // Second call hits L1 memory cache (no additional JWKS fetch).
  const r2 = await call(env, okBody, { token, fetchImpl });
  assert.equal(r2.status, 200);
  assert.equal(stats.jwksCalls, 1);

  // Cold isolate (L1 cleared) hits L2 PUSH_KV cache (still no additional JWKS fetch).
  _resetAssistantWorkerCachesForTesting();
  const r3 = await call(env, okBody, { token, fetchImpl });
  assert.equal(r3.status, 200);
  assert.equal(stats.jwksCalls, 1);
});

test('accepts a reply-sized history turn and rejects a history turn past maxTurnChars without calling Gemini', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp);
  const { fetchImpl, stats } = makeFetch(kp.jwks);
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: kv() };

  const okRes = await call(
    env,
    {
      history: [{ user: false, text: 'ر'.repeat(ASSISTANT_LIMITS.maxTurnChars) }, { user: true, text: 'متى القداس؟' }],
      prompt: '[Current Cairo time: 2026-11-13 14:41 (Friday)]\nمتى القداس؟',
    },
    { token, fetchImpl },
  );
  assert.equal(okRes.status, 200);
  assert.equal(stats.geminiCalls, 1);

  const badTurn = await call(
    env,
    { ...okBody, history: [{ user: false, text: 'y'.repeat(ASSISTANT_LIMITS.maxTurnChars + 1) }] },
    { token, fetchImpl },
  );
  assert.equal(badTurn.status, 400);
  assert.equal(JSON.parse(await badTurn.text()).error, 'bad_request');
  assert.equal(stats.geminiCalls, 1);
});

test('returns 413 too_large when multi-byte UTF-8 body exceeds maxBodyBytes even if JS string length does not (#123)', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp);
  const { fetchImpl, stats } = makeFetch(kp.jwks);

  // 300,000 Arabic chars -> JS raw.length ~ 300k (< 512 KiB), but UTF-8 byte length ~ 600 KiB (> 512 KiB).
  const arabicPayload = {
    history: [
      { user: false, text: 'خ'.repeat(150000) },
      { user: false, text: 'م'.repeat(150000) },
    ],
    prompt: 'متى القداس؟',
  };
  assert.ok(JSON.stringify(arabicPayload).length < ASSISTANT_LIMITS.maxBodyBytes);
  assert.ok(new TextEncoder().encode(JSON.stringify(arabicPayload)).byteLength > ASSISTANT_LIMITS.maxBodyBytes);

  const res = await call({ GEMINI_API_KEY: 'secret', PUSH_KV: kv() }, arabicPayload, { token, fetchImpl });
  assert.equal(res.status, 413);
  assert.equal(JSON.parse(await res.text()).error, 'too_large');
  assert.equal(stats.geminiCalls, 0);
});

test('formatGroundingSummary formats church info and filters hidden, inactive, and soft-deleted items', () => {
  const summary = formatGroundingSummary(
    {
      nameAr: 'كنيسة القديسين',
      nameEn: 'St. Maximus',
      addressAr: 'شارع 45',
      phones: [{ labelAr: 'المكتب', number: '03-123456' }, { labelEn: 'Empty' }],
    },
    [
      { data: { titleAr: 'قداس الجمعة', start: '08:00', end: '10:30', weekday: 5, visible: true } },
      { data: { titleAr: 'مخفي', visible: false } },
      { data: { titleAr: 'محذوف', deletedAt: '2026-01-01T00:00:00Z' } },
    ],
    [
      { data: { nameAr: 'اجتماع الشباب', start: '19:00', weekday: 4 } },
      { data: { nameAr: 'اجتماع مخفي', visible: false } },
    ],
    [
      { data: { titleEn: 'Feast', bodyEn: 'Starts 7 PM', active: true } },
      { data: { titleEn: 'Inactive', active: false } },
      { data: { titleEn: 'Deleted', deletedAt: '2026-01-01T00:00:00Z' } },
    ],
  );
  assert.equal(
    summary,
    [
      'Church: كنيسة القديسين / St. Maximus',
      'Address: شارع 45',
      'Phones: المكتب: 03-123456',
      '## Announcements',
      '- Feast: Starts 7 PM',
      '## Liturgies',
      '- day 5 08:00-10:30 قداس الجمعة',
      '## Meetings',
      '- day 4 19:00 اجتماع الشباب',
    ].join('\n'),
  );
});

test('enforces ipPerMinute per IP when two IPs alternate requests in the same minute', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const tokenA = await signFirebaseJwt(kp, { payload: { sub: 'uid-ip-a' } });
  const tokenB = await signFirebaseJwt(kp, { payload: { sub: 'uid-ip-b' } });
  const store = kv();
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store };
  const now = new Date('2026-11-13T10:00:15Z');
  const { fetchImpl, stats } = makeFetch(kp.jwks);

  for (let i = 0; i < ASSISTANT_LIMITS.ipPerMinute + 5; i += 1) {
    const resA = await call(env, okBody, { ip: '198.51.100.1', token: tokenA, now, fetchImpl });
    const resB = await call(env, okBody, { ip: '198.51.100.2', token: tokenB, now, fetchImpl });
    if (i < ASSISTANT_LIMITS.ipPerMinute) {
      assert.equal(resA.status, 200, `IP A request ${i + 1} should succeed`);
      assert.equal(resB.status, 200, `IP B request ${i + 1} should succeed`);
    } else {
      assert.equal(resA.status, 429, `IP A request ${i + 1} should be rate limited`);
      assert.equal(JSON.parse(await resA.text()).error, 'ip_cap');
      assert.equal(resB.status, 429, `IP B request ${i + 1} should be rate limited`);
      assert.equal(JSON.parse(await resB.text()).error, 'ip_cap');
    }
  }

  assert.equal(stats.geminiCalls, ASSISTANT_LIMITS.ipPerMinute * 2);
});

test('prunes per-minute entries from earlier minutes when the minute rolls over', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const tokenA = await signFirebaseJwt(kp, { payload: { sub: 'uid-rollover-a' } });
  const tokenB = await signFirebaseJwt(kp, { payload: { sub: 'uid-rollover-b' } });
  const tokenC = await signFirebaseJwt(kp, { payload: { sub: 'uid-rollover-c' } });
  const store = kv();
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store };
  const { fetchImpl } = makeFetch(kp.jwks);

  const minuteOne = new Date('2026-11-13T10:00:15Z');
  const minuteTwo = new Date('2026-11-13T10:01:15Z');
  const key = `asst:${cairoDayKey(minuteOne)}`;

  assert.equal((await call(env, okBody, { ip: '198.51.100.1', token: tokenA, now: minuteOne, fetchImpl })).status, 200);
  assert.equal((await call(env, okBody, { ip: '198.51.100.2', token: tokenB, now: minuteOne, fetchImpl })).status, 200);

  const beforeRollover = JSON.parse(await store.get(key));
  assert.equal(Object.keys(beforeRollover.m).length, 2);

  assert.equal((await call(env, okBody, { ip: '198.51.100.3', token: tokenC, now: minuteTwo, fetchImpl })).status, 200);

  const afterRollover = JSON.parse(await store.get(key));
  const entries = Object.values(afterRollover.m);
  assert.equal(entries.length, 1);
  assert.equal(entries[0].t, Math.floor(minuteTwo.getTime() / 60000));
  assert.equal(entries[0].n, 1);
});

test('recovers safely when stored bucket.m is null or non-object', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp);
  const now = new Date('2026-11-13T10:00:15Z');
  const key = `asst:${cairoDayKey(now)}`;
  const { fetchImpl } = makeFetch(kp.jwks);

  for (const malformedM of [null, [], 'invalid', 42]) {
    const store = kv();
    await store.put(key, JSON.stringify({ n: 2, d: {}, i: {}, m: malformedM }));
    const res = await call({ GEMINI_API_KEY: 'secret', PUSH_KV: store }, okBody, { token, now, fetchImpl });
    assert.equal(res.status, 200);
    const saved = JSON.parse(await store.get(key));
    assert.equal(saved.n, 3);
    assert.equal(Object.keys(saved.m).length, 1);
  }
});

test('PR-P1: defers JWKS, grounding, and quota KV writes via ctx.waitUntil without delaying Gemini response', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp, { payload: { sub: 'uid-waituntil-1' } });
  const written = new Map();
  const pendingPuts = [];
  const store = {
    async get(k, opts) {
      if (!written.has(k)) return null;
      const val = written.get(k);
      return opts?.type === 'json' && typeof val === 'string' ? JSON.parse(val) : val;
    },
    put(k, v) {
      return new Promise((resolve) => {
        pendingPuts.push(() => {
          written.set(k, v);
          resolve();
        });
      });
    },
  };

  const sa = {
    project_id: DEFAULT_FIREBASE_PROJECT_ID,
    client_email: 'test@sa.test',
    private_key: 'unused',
  };
  const { fetchImpl: baseFetch } = makeFetch(kp.jwks);
  const fetchImpl = async (url, init) => {
    const s = String(url);
    if (s.includes('firestore.googleapis.com') && s.includes(':batchGet')) {
      return new Response(JSON.stringify([
        {
          found: {
            name: `projects/${DEFAULT_FIREBASE_PROJECT_ID}/databases/(default)/documents/settings/church`,
            fields: { nameEn: { stringValue: 'St. Maximus' } },
          },
        },
        { missing: `projects/${DEFAULT_FIREBASE_PROJECT_ID}/databases/(default)/documents/settings/assistant` },
      ]), { status: 200 });
    }
    if (s.includes('firestore.googleapis.com')) {
      return new Response(JSON.stringify({ documents: [] }), { status: 200 });
    }
    return baseFetch(url, init);
  };

  // Pre-seed OAuth token in KV so fetchFirestoreGrounding does not attempt crypto.subtle RSA signing.
  written.set(
    `oauth_token_${sa.client_email}`,
    JSON.stringify({ token: 'cached-oauth', expiresAt: NOW.getTime() + 3600_000 }),
  );

  const waitUntilTasks = [];
  const ctx = { waitUntil: (p) => waitUntilTasks.push(p) };
  const req = new Request('https://worker.example/assistant', {
    method: 'POST',
    headers: { 'content-type': 'application/json', authorization: `Bearer ${token}` },
    body: JSON.stringify(okBody),
  });

  const res = await handleAssistantRequest(
    req,
    { GEMINI_API_KEY: 'secret', PUSH_KV: store, FIREBASE_SERVICE_ACCOUNT: sa },
    ctx,
    { now: NOW, ip: '203.0.113.9', fetchImpl },
  );

  // Response must resolve BEFORE any deferred KV put settles.
  assert.equal(res.status, 200);
  assert.equal(JSON.parse(await res.text()).text, 'الجمعة ٦ م');
  assert.equal(waitUntilTasks.length, 3, 'JWKS, quota, and grounding KV writes must be registered with ctx.waitUntil');
  assert.equal(pendingPuts.length, 3, 'Gemini response must not wait for pending KV puts');

  pendingPuts.forEach((flush) => flush());
  await Promise.all(waitUntilTasks);

  assert.ok(written.has('asst:jwks'), 'JWKS cache must be persisted via waitUntil');
  assert.ok(written.has(`asst:${cairoDayKey(NOW)}`), 'quota bucket must be persisted via waitUntil');
  assert.ok(written.has('asst:grounding'), 'grounding cache must be persisted via waitUntil');
});
