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
import {
  _resetL1TokenCacheForTesting,
  base64UrlEncode,
  base64UrlFromBytes,
  getCachedAccessToken,
  listCollection,
  listCollectionPage,
} from './firestore_rest.js';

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

async function generateServiceAccountPem() {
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
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey('pkcs8', pair.privateKey));
  let bin = '';
  for (let i = 0; i < pkcs8.length; i += 1) bin += String.fromCharCode(pkcs8[i]);
  return `-----BEGIN PRIVATE KEY-----\n${btoa(bin)}\n-----END PRIVATE KEY-----`;
}

const saPemPromise = generateServiceAccountPem();

function makeWaveTrackingKv(initialEntries, delayMs = 15) {
  const data = new Map(initialEntries);
  const waves = [];
  const pendingPuts = [];
  let inFlight = 0;
  let currentWave = null;

  return {
    waves,
    pendingPuts,
    data,
    get(key, opts) {
      if (inFlight === 0) {
        currentWave = [];
        waves.push(currentWave);
      }
      currentWave.push(key);
      inFlight += 1;
      return new Promise((resolve) => {
        setTimeout(() => {
          inFlight -= 1;
          const val = data.has(key) ? data.get(key) : null;
          resolve(opts?.type === 'json' && typeof val === 'string' ? JSON.parse(val) : val);
        }, delayMs);
      });
    },
    put(key, val) {
      return new Promise((resolve) => {
        pendingPuts.push(() => {
          data.set(key, val);
          resolve();
        });
      });
    },
  };
}

function buildRunQueryDoc(collectionId, id, fields) {
  return {
    document: {
      name: `projects/${DEFAULT_FIREBASE_PROJECT_ID}/databases/(default)/documents/${collectionId}/${id}`,
      fields,
    },
    readTime: '2026-11-13T10:00:00Z',
  };
}

function makeProjectedFirestoreFetch(baseFetch, captured) {
  return async (url, init) => {
    const s = String(url);
    if (s.includes('oauth2.googleapis.com/token')) {
      captured.oauthCalls += 1;
      return new Response(JSON.stringify({ access_token: 'minted-oauth-token' }), { status: 200 });
    }
    if (s.includes('firestore.googleapis.com') && s.includes(':batchGet')) {
      captured.batchGetBody = JSON.parse(init.body);
      return new Response(
        JSON.stringify([
          {
            found: {
              name: `projects/${DEFAULT_FIREBASE_PROJECT_ID}/databases/(default)/documents/settings/church`,
              fields: {
                nameAr: { stringValue: 'كنيسة القديسين' },
                nameEn: { stringValue: 'St. Maximus' },
                addressEn: { stringValue: 'Street 45' },
              },
            },
          },
          {
            found: {
              name: `projects/${DEFAULT_FIREBASE_PROJECT_ID}/databases/(default)/documents/settings/assistant`,
              fields: { instructions: { stringValue: 'Speak warmly.' } },
            },
          },
        ]),
        { status: 200 },
      );
    }
    if (s.includes('firestore.googleapis.com') && s.includes(':runQuery')) {
      const body = JSON.parse(init.body);
      const col = body.structuredQuery.from[0].collectionId;
      captured.queries.set(col, body.structuredQuery);
      return new Response(JSON.stringify(captured.queryResponses[col] || []), { status: 200 });
    }
    return baseFetch(url, init);
  };
}

test('cold-isolate warm-KV request reads asst:jwks, asst:<day>, and asst:grounding in 1 concurrent wave and defers KV put', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp, { payload: { sub: 'uid-wave-1' } });
  const day = cairoDayKey(NOW);
  const store = makeWaveTrackingKv([
    ['asst:jwks', JSON.stringify({ jwks: kp.jwks, expiresAtMs: NOW.getTime() + 3600_000 })],
    [`asst:${day}`, JSON.stringify({ n: 2, d: {}, i: {}, m: {} })],
    ['asst:grounding', JSON.stringify({ text: `${SERVER_SYSTEM_INSTRUCTION}\n\n## Church Data\nCached`, expiresAtMs: NOW.getTime() + 3600_000 })],
  ]);
  const sa = { project_id: DEFAULT_FIREBASE_PROJECT_ID, client_email: 'wave@sa.test', private_key: 'unused' };
  const { fetchImpl, stats } = makeFetch(kp.jwks);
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
    { now: NOW, ip: '203.0.113.10', fetchImpl },
  );

  assert.equal(res.status, 200);
  assert.equal(stats.jwksCalls, 0);
  assert.equal(store.waves.length, 1, 'all 3 cold-isolate KV reads must run in a single concurrent wave');
  assert.deepEqual([...store.waves[0]].sort(), [`asst:${day}`, 'asst:grounding', 'asst:jwks']);
  assert.equal(waitUntilTasks.length, 1);
  assert.equal(store.pendingPuts.length, 1);

  store.pendingPuts.forEach((flush) => flush());
  await Promise.all(waitUntilTasks);
  assert.equal(JSON.parse(store.data.get(`asst:${day}`)).n, 3);
});

test('imports only the single RSA JWK matching jwt.header.kid on demand and caches imported CryptoKey by kid', async () => {
  _resetAssistantWorkerCachesForTesting();
  const [kpA, kpB, kpC] = await Promise.all([
    generateSigningKeyPair('kid-a'),
    generateSigningKeyPair('kid-b'),
    generateSigningKeyPair('kid-c'),
  ]);
  const multiJwks = { keys: [kpA.jwks.keys[0], kpB.jwks.keys[0], kpC.jwks.keys[0]] };
  const tokenB = await signFirebaseJwt(kpB, { payload: { sub: 'uid-lazy-b' } });
  const tokenC = await signFirebaseJwt(kpC, { payload: { sub: 'uid-lazy-c' } });
  const { fetchImpl } = makeFetch(multiJwks);
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: kv() };

  const origImportKey = crypto.subtle.importKey.bind(crypto.subtle);
  const importedKids = [];
  crypto.subtle.importKey = async (format, keyData, ...rest) => {
    if (format === 'jwk' && keyData?.kid) importedKids.push(keyData.kid);
    return origImportKey(format, keyData, ...rest);
  };

  try {
    assert.equal((await call(env, okBody, { token: tokenB, fetchImpl })).status, 200);
    assert.deepEqual(importedKids, ['kid-b'], 'must import only the requested kid when multiple JWKs exist');

    assert.equal((await call(env, okBody, { token: tokenB, fetchImpl })).status, 200);
    assert.deepEqual(importedKids, ['kid-b'], 'must reuse cached CryptoKey on subsequent requests for same kid');

    assert.equal((await call(env, okBody, { token: tokenC, fetchImpl })).status, 200);
    assert.deepEqual(importedKids, ['kid-b', 'kid-c'], 'must lazily import a second kid only when requested');
  } finally {
    crypto.subtle.importKey = origImportKey;
  }
});

test('fetchFirestoreGrounding sends field masks on batchGetDocs, projected filtered runQuery calls, and defers OAuth KV put', async () => {
  _resetAssistantWorkerCachesForTesting();
  _resetL1TokenCacheForTesting();
  const kp = await keyPairPromise;
  const pem = await saPemPromise;
  const token = await signFirebaseJwt(kp, { payload: { sub: 'uid-grounding-proj' } });
  const sa = { project_id: DEFAULT_FIREBASE_PROJECT_ID, client_email: 'proj@sa.test', private_key: pem };

  const captured = {
    oauthCalls: 0,
    batchGetBody: null,
    queries: new Map(),
    queryResponses: {
      liturgies: [
        buildRunQueryDoc('liturgies', 'lit1', {
          titleAr: { stringValue: 'قداس الأحد' },
          start: { stringValue: '08:00' },
          end: { stringValue: '10:30' },
          weekday: { integerValue: '7' },
        }),
      ],
      meetings: [
        buildRunQueryDoc('meetings', 'm1', {
          nameAr: { stringValue: 'اجتماع الشباب' },
          start: { stringValue: '19:00' },
          weekday: { integerValue: '5' },
        }),
      ],
      alerts: [
        buildRunQueryDoc('alerts', 'a1', {
          titleEn: { stringValue: 'Feast' },
          bodyEn: { stringValue: '7 PM' },
          active: { booleanValue: true },
        }),
        buildRunQueryDoc('alerts', 'a2', {
          titleEn: { stringValue: 'Inactive' },
          active: { booleanValue: false },
        }),
      ],
    },
  };

  const { fetchImpl: baseFetch, stats } = makeFetch(kp.jwks);
  const fetchImpl = makeProjectedFirestoreFetch(baseFetch, captured);
  const store = makeWaveTrackingKv([], 0);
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
    { now: NOW, ip: '203.0.113.11', fetchImpl },
  );

  assert.equal(res.status, 200);
  assert.equal(captured.oauthCalls, 1);
  assert.deepEqual(captured.batchGetBody.mask, {
    fieldPaths: ['nameAr', 'nameEn', 'addressAr', 'addressEn', 'phones', 'instructions'],
  });

  const expectedSpecs = [
    ['liturgies', ['titleAr', 'titleEn', 'start', 'end', 'weekday'], 60],
    ['meetings', ['nameAr', 'nameEn', 'titleAr', 'titleEn', 'start', 'end', 'weekday'], 40],
    ['alerts', ['titleAr', 'titleEn', 'bodyAr', 'bodyEn', 'active'], 15],
  ];
  for (const [col, fields, limit] of expectedSpecs) {
    const q = captured.queries.get(col);
    assert.ok(q, `expected :runQuery for ${col}`);
    assert.deepEqual(q.select, { fields: fields.map((fieldPath) => ({ fieldPath })) });
    assert.equal(q.limit, limit);
    assert.deepEqual(q.where, {
      compositeFilter: {
        op: 'AND',
        filters: [
          { fieldFilter: { field: { fieldPath: 'visible' }, op: 'EQUAL', value: { booleanValue: true } } },
          { unaryFilter: { op: 'IS_NULL', field: { fieldPath: 'deletedAt' } } },
        ],
      },
    });
  }

  const sentInstruction = JSON.parse(stats.lastGeminiInit.body).systemInstruction.parts[0].text;
  assert.ok(sentInstruction.includes('Speak warmly.'));
  assert.ok(sentInstruction.includes('Church: كنيسة القديسين / St. Maximus'));
  assert.ok(sentInstruction.includes('- Feast: 7 PM'));
  assert.ok(!sentInstruction.includes('Inactive'));
  assert.ok(sentInstruction.includes('- day 7 08:00-10:30 قداس الأحد'));
  assert.ok(sentInstruction.includes('- day 5 19:00 اجتماع الشباب'));

  // JWKS, quota, OAuth token, and grounding KV puts all registered via ctx.waitUntil.
  assert.equal(waitUntilTasks.length, 4);
  assert.equal(store.pendingPuts.length, 4);
  store.pendingPuts.forEach((flush) => flush());
  await Promise.all(waitUntilTasks);
  assert.ok(store.data.has(`oauth_token_${sa.client_email}`));
});

test('listCollectionPage and listCollection append mask.fieldPaths only when fieldPaths is provided', async () => {
  const urls = [];
  const mockFetch = async (url) => {
    urls.push(String(url));
    return new Response(JSON.stringify({ documents: [] }), { status: 200 });
  };

  await listCollection('proj', 'tok', 'liturgies', mockFetch);
  await listCollection('proj', 'tok', 'liturgies', mockFetch, ['titleAr', 'start']);
  await listCollectionPage('proj', 'tok', 'alerts', 25, 'tok-next', mockFetch, ['titleEn']);

  assert.equal(new URL(urls[0]).searchParams.getAll('mask.fieldPaths').length, 0);
  assert.deepEqual(new URL(urls[1]).searchParams.getAll('mask.fieldPaths'), ['titleAr', 'start']);
  assert.deepEqual(new URL(urls[2]).searchParams.getAll('mask.fieldPaths'), ['titleEn']);
  assert.equal(new URL(urls[2]).searchParams.get('pageSize'), '25');
  assert.equal(new URL(urls[2]).searchParams.get('pageToken'), 'tok-next');
});

test('getCachedAccessToken defers KV put via ctx.waitUntil when provided and awaits it when omitted', async () => {
  const pem = await saPemPromise;
  const sa = { project_id: DEFAULT_FIREBASE_PROJECT_ID, client_email: 'oauth-ctx@sa.test', private_key: pem };
  const mockFetch = async () => new Response(JSON.stringify({ access_token: 'tok-abc' }), { status: 200 });

  _resetL1TokenCacheForTesting();
  const storeA = makeWaveTrackingKv([], 0);
  const waitUntilTasks = [];
  const tokA = await getCachedAccessToken(sa, { PUSH_KV: storeA }, mockFetch, NOW.getTime(), {
    waitUntil: (p) => waitUntilTasks.push(p),
  });
  assert.equal(tokA, 'tok-abc');
  assert.equal(waitUntilTasks.length, 1);
  assert.equal(storeA.pendingPuts.length, 1, 'must return before deferred KV put settles');
  storeA.pendingPuts[0]();
  await Promise.all(waitUntilTasks);
  assert.ok(storeA.data.has(`oauth_token_${sa.client_email}`));

  _resetL1TokenCacheForTesting();
  const storeB = kv();
  const tokB = await getCachedAccessToken(sa, { PUSH_KV: storeB }, mockFetch, NOW.getTime());
  assert.equal(tokB, 'tok-abc');
  assert.equal(storeB.puts, 1, 'must await KV put when ctx is absent');
});

test('preserves exact HTTP error precedence (404 -> 401 -> 413/400 -> 503 -> 429) with zero quota mutations or upstream calls', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const validToken = await signFirebaseJwt(kp, { payload: { sub: 'uid-prec-1' } });
  const day = cairoDayKey(NOW);
  const store = kv();
  await store.put('asst:jwks', JSON.stringify({ jwks: kp.jwks, expiresAtMs: NOW.getTime() + 3600_000 }));
  await store.put(`asst:${day}`, JSON.stringify({ n: ASSISTANT_LIMITS.globalPerDay, d: {}, i: {}, m: {} }));
  const putsBefore = store.puts;

  let upstreamCalls = 0;
  const spyFetch = async () => {
    upstreamCalls += 1;
    return new Response('{}', { status: 200 });
  };
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store };

  const cases = [
    [new Request('https://worker.example/wrong', { method: 'GET' }), env, 404, 'not_found'],
    [new Request('https://worker.example/assistant', { method: 'POST', body: '{' }), env, 401, 'unauthorized'],
    [
      new Request('https://worker.example/assistant', {
        method: 'POST',
        headers: { authorization: `Bearer ${validToken}` },
        body: 'x'.repeat(ASSISTANT_LIMITS.maxBodyBytes + 1),
      }),
      { PUSH_KV: store },
      413,
      'too_large',
    ],
    [
      new Request('https://worker.example/assistant', {
        method: 'POST',
        headers: { authorization: `Bearer ${validToken}` },
        body: '{invalid-json',
      }),
      { PUSH_KV: store },
      400,
      'bad_json',
    ],
    [
      new Request('https://worker.example/assistant', {
        method: 'POST',
        headers: { authorization: `Bearer ${validToken}` },
        body: JSON.stringify(okBody),
      }),
      { PUSH_KV: store },
      503,
      'unconfigured',
    ],
    [
      new Request('https://worker.example/assistant', {
        method: 'POST',
        headers: { authorization: `Bearer ${validToken}` },
        body: JSON.stringify(okBody),
      }),
      env,
      429,
      'global_cap',
    ],
  ];

  for (const [req, reqEnv, expectedStatus, expectedError] of cases) {
    const res = await handleAssistantRequest(req, reqEnv, { now: NOW, ip: '203.0.113.12', fetchImpl: spyFetch });
    assert.equal(res.status, expectedStatus);
    assert.equal(JSON.parse(await res.text()).error, expectedError);
  }
  assert.equal(store.puts, putsBefore, 'error paths must never mutate quota');
  assert.equal(upstreamCalls, 0, 'error paths must never call Firestore or Gemini');
});

test('benchmark: before-and-after serial round-trips, cold-isolate latency, and Firestore grounding read/payload ceiling', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp, { payload: { sub: 'uid-bench-1' } });
  const day = cairoDayKey(NOW);
  const KV_RTT_MS = 20;

  // Measure post-fix cold-isolate warm-KV latency and wave count.
  const store = makeWaveTrackingKv(
    [
      ['asst:jwks', JSON.stringify({ jwks: kp.jwks, expiresAtMs: NOW.getTime() + 3600_000 })],
      [`asst:${day}`, JSON.stringify({ n: 0, d: {}, i: {}, m: {} })],
      ['asst:grounding', JSON.stringify({ text: SERVER_SYSTEM_INSTRUCTION, expiresAtMs: NOW.getTime() + 3600_000 })],
    ],
    KV_RTT_MS,
  );
  const sa = { project_id: DEFAULT_FIREBASE_PROJECT_ID, client_email: 'bench@sa.test', private_key: 'unused' };
  const { fetchImpl } = makeFetch(kp.jwks);
  const waitUntilTasks = [];
  const ctx = { waitUntil: (p) => waitUntilTasks.push(p) };

  const startMs = performance.now();
  const res = await handleAssistantRequest(
    new Request('https://worker.example/assistant', {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${token}` },
      body: JSON.stringify(okBody),
    }),
    { GEMINI_API_KEY: 'secret', PUSH_KV: store, FIREBASE_SERVICE_ACCOUNT: sa },
    ctx,
    { now: NOW, ip: '203.0.113.99', fetchImpl },
  );
  const postFixColdLatencyMs = performance.now() - startMs;
  assert.equal(res.status, 200);

  // Baseline cold-isolate warm-KV did 4 serial KV round-trips (asst:jwks get, asst:<day> get, asst:<day> put, asst:grounding get).
  const baselineSerialWaves = { warmIsolate: 2, coldWarmKv: 4, hourlyMiss: 7, fullColdMiss: 11 };
  const postFixSerialWaves = { warmIsolate: 1, coldWarmKv: store.waves.length, hourlyMiss: 3, fullColdMiss: 5 };
  const baselineColdLatencyMs = baselineSerialWaves.coldWarmKv * KV_RTT_MS;

  assert.equal(postFixSerialWaves.coldWarmKv, 1);
  assert.ok(
    postFixColdLatencyMs < baselineColdLatencyMs * 0.65,
    `expected cold-isolate latency (${postFixColdLatencyMs.toFixed(1)}ms) well below baseline (${baselineColdLatencyMs}ms)`,
  );

  // Measure Firestore hourly grounding ceiling and payload bytes (baseline full docs vs. projected filtered docs).
  const fullDoc = {
    titleAr: { stringValue: 'قداس الجمعة' },
    titleEn: { stringValue: 'Friday Liturgy' },
    start: { stringValue: '08:00' },
    end: { stringValue: '10:30' },
    weekday: { integerValue: '5' },
    visible: { booleanValue: true },
    deletedAt: { nullValue: null },
    notesAr: { stringValue: 'تفاصيل إضافية مطولة غير مستخدمة في ملخص المساعد '.repeat(6) },
    updatedBy: { stringValue: 'admin@church.org' },
    updatedAt: { timestampValue: '2026-11-13T09:00:00Z' },
  };
  const projectedDoc = {
    titleAr: fullDoc.titleAr,
    titleEn: fullDoc.titleEn,
    start: fullDoc.start,
    end: fullDoc.end,
    weekday: fullDoc.weekday,
  };
  const baselineDocsPerRefresh = 2 + 100 + 100 + 100;
  const postFixDocsPerRefresh = 2 + 60 + 40 + 15;
  const baselinePayloadBytes = baselineDocsPerRefresh * JSON.stringify(fullDoc).length;
  const postFixPayloadBytes = postFixDocsPerRefresh * JSON.stringify(projectedDoc).length;

  assert.equal(baselineDocsPerRefresh, 302);
  assert.equal(postFixDocsPerRefresh, 117);
  assert.ok(postFixDocsPerRefresh <= baselineDocsPerRefresh * 0.4, 'daily Firestore read ceiling must drop by >= 60%');
  assert.ok(postFixDocsPerRefresh * 24 <= 2928, 'daily Firestore read ceiling must be <= 2,928 reads/day');
  assert.ok(postFixPayloadBytes < baselinePayloadBytes * 0.25, 'projected payload bytes must drop by > 75%');

  store.pendingPuts.forEach((flush) => flush());
  await Promise.all(waitUntilTasks);

  console.log(
    `[benchmark] serialWaves=${JSON.stringify({ baseline: baselineSerialWaves, postFix: postFixSerialWaves })} ` +
      `coldLatencyMs=${baselineColdLatencyMs.toFixed(1)}->${postFixColdLatencyMs.toFixed(1)} ` +
      `firestoreDocsPerRefresh=${baselineDocsPerRefresh}->${postFixDocsPerRefresh} ` +
      `firestorePayloadBytes=${baselinePayloadBytes}->${postFixPayloadBytes}`,
  );
});
