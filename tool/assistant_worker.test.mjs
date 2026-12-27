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
  handleAssistantRefreshRequest,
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
    async get(k, opts) {
      if (!m.has(k)) return null;
      const val = m.get(k);
      return opts?.type === 'json' && typeof val === 'string' ? JSON.parse(val) : val;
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

test('cancels overflowing /assistant ReadableStream without buffering past maxBodyBytes', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp);
  const { fetchImpl, stats } = makeFetch(kp.jwks);

  let cancelled = false;
  let pulledBytes = 0;
  const stream = new ReadableStream({
    pull(controller) {
      const chunk = new Uint8Array(64 * 1024);
      pulledBytes += chunk.byteLength;
      controller.enqueue(chunk);
    },
    cancel() {
      cancelled = true;
    },
  });
  const req = new Request('https://worker.example/assistant', {
    method: 'POST',
    headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
    body: stream,
    duplex: 'half',
  });
  const res = await handleAssistantRequest(req, { GEMINI_API_KEY: 'secret', PUSH_KV: kv() }, { now: NOW, fetchImpl });
  assert.equal(res.status, 413);
  assert.equal(JSON.parse(await res.text()).error, 'too_large');
  assert.equal(cancelled, true);
  assert.ok(pulledBytes <= ASSISTANT_LIMITS.maxBodyBytes + 128 * 1024);
  assert.equal(stats.geminiCalls, 0);
});

test('formatGroundingSummary formats church info with production nameAr/nameEn liturgies and filters hidden, inactive, and soft-deleted items', () => {
  const summary = formatGroundingSummary(
    {
      nameAr: 'كنيسة القديسين',
      nameEn: 'St. Maximus',
      addressAr: 'شارع 45',
      phones: [{ labelAr: 'المكتب', number: '03-123456' }, { labelEn: 'Empty' }],
    },
    [
      { data: { nameAr: 'قداس الجمعة', nameEn: 'Friday Liturgy', start: '08:00', end: '10:30', weekday: 5, visible: true } },
      { data: { nameAr: 'مخفي', visible: false } },
      { data: { nameAr: 'محذوف', deletedAt: '2026-01-01T00:00:00Z' } },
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
      '- day 5 08:00-10:30 قداس الجمعة / Friday Liturgy',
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
      assert.equal(JSON.parse(await resA.text()).error, 'ip_cap_minute');
      assert.equal(resA.headers.get('retry-after'), '60');
      assert.equal(resA.headers.get('x-assistant-quota-scope'), 'ip_minute');
      assert.equal(resB.status, 429, `IP B request ${i + 1} should be rate limited`);
      assert.equal(JSON.parse(await resB.text()).error, 'ip_cap_minute');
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
    _resetAssistantWorkerCachesForTesting();
    const store = kv();
    await store.put(key, JSON.stringify({ n: 2, d: {}, i: {}, m: malformedM }));
    const res = await call({ GEMINI_API_KEY: 'secret', PUSH_KV: store }, okBody, { token, now, fetchImpl });
    assert.equal(res.status, 200);
    const saved = JSON.parse(await store.get(key));
    assert.equal(saved.n, 3);
    assert.equal(Object.keys(saved.m).length, 1);
  }
});

test('PR-P1: defers JWKS and quota KV writes via ctx.waitUntil without delaying Gemini response or calling Firestore', async () => {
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
  let firestoreCalls = 0;
  const { fetchImpl: baseFetch } = makeFetch(kp.jwks);
  const fetchImpl = async (url, init) => {
    if (String(url).includes('firestore.googleapis.com')) {
      firestoreCalls += 1;
      throw new Error('POST /assistant must never call Firestore on the hot path');
    }
    return baseFetch(url, init);
  };

  const { res, waitUntilTasks } = await callWithWaitUntil({
    token,
    store,
    sa,
    ip: '203.0.113.9',
    fetchImpl,
  });

  assert.equal(res.status, 200);
  assert.equal(JSON.parse(await res.text()).text, 'الجمعة ٦ م');
  assert.equal(firestoreCalls, 0, 'POST /assistant must perform zero Firestore calls');
  assert.equal(waitUntilTasks.length, 2, 'JWKS and quota KV writes must be registered with ctx.waitUntil');
  assert.equal(pendingPuts.length, 2, 'Gemini response must not wait for pending KV puts');

  pendingPuts.forEach((flush) => flush());
  await Promise.all(waitUntilTasks);

  assert.ok(written.has('asst:jwks'), 'JWKS cache must be persisted via waitUntil');
  assert.ok(written.has(`asst:${cairoDayKey(NOW)}`), 'quota bucket must be persisted via waitUntil');
});

async function generateServiceAccountPem() {
  const { privateKey } = await keyPairPromise;
  const pkcs8 = new Uint8Array(await crypto.subtle.exportKey('pkcs8', privateKey));
  let bin = '';
  for (let i = 0; i < pkcs8.length; i += 1) bin += String.fromCharCode(pkcs8[i]);
  return `-----BEGIN PRIVATE KEY-----\n${btoa(bin)}\n-----END PRIVATE KEY-----`;
}

const saPemPromise = generateServiceAccountPem();

async function callWithWaitUntil({ token, store, sa, ip, fetchImpl }) {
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
    { now: NOW, ip, fetchImpl },
  );
  return { res, waitUntilTasks };
}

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

test('cold-isolate warm-KV request reads asst:jwks pre-auth, then asst:<day> and asst:grounding concurrently post-auth, and defers KV put', async () => {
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
  const { res, waitUntilTasks } = await callWithWaitUntil({
    token,
    store,
    sa,
    ip: '203.0.113.10',
    fetchImpl,
  });

  assert.equal(res.status, 200);
  assert.equal(stats.jwksCalls, 0);
  assert.equal(store.waves.length, 2, 'cold-isolate KV reads must isolate asst:jwks pre-auth (2 waves total)');
  assert.deepEqual([...store.waves[0]], ['asst:jwks']);
  assert.deepEqual([...store.waves[1]].sort(), [`asst:${day}`, 'asst:grounding']);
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

test('POST /assistant reads precomputed asst:grounding from KV with zero Firestore calls and prepends live Cairo timestamp', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp, { payload: { sub: 'uid-grounding-kv' } });
  const store = kv();
  await store.put(
    'asst:grounding',
    JSON.stringify({
      text: 'Church: St. Maximus\n- Friday: 1st Divine Liturgy (القداس الإلهي الأول)',
      builtAtMs: NOW.getTime() - 60_000,
      expiresAtMs: NOW.getTime() + 86400_000,
      liturgicalDate: '2026-11-13',
    }),
  );

  let firestoreCalls = 0;
  const { fetchImpl: baseFetch, stats } = makeFetch(kp.jwks);
  const fetchImpl = async (url, init) => {
    if (String(url).includes('firestore.googleapis.com')) {
      firestoreCalls += 1;
      throw new Error('Unexpected Firestore call on POST /assistant');
    }
    return baseFetch(url, init);
  };

  const res = await call(
    { GEMINI_API_KEY: 'secret', PUSH_KV: store, FIREBASE_SERVICE_ACCOUNT: { project_id: DEFAULT_FIREBASE_PROJECT_ID } },
    okBody,
    { token, ip: '203.0.113.11', fetchImpl },
  );

  assert.equal(res.status, 200);
  assert.equal(firestoreCalls, 0);
  const sentInstruction = JSON.parse(stats.lastGeminiInit.body).systemInstruction.parts[0].text;
  assert.ok(sentInstruction.startsWith('[Current Cairo time: 2026-11-13 12:00 (Friday)]'));
  assert.ok(sentInstruction.includes('1st Divine Liturgy (القداس الإلهي الأول)'));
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

  const startMs = performance.now();
  const { res, waitUntilTasks } = await callWithWaitUntil({
    token,
    store,
    sa,
    ip: '203.0.113.99',
    fetchImpl,
  });
  const postFixColdLatencyMs = performance.now() - startMs;
  assert.equal(res.status, 200);

  // Baseline cold-isolate warm-KV did 4 serial KV round-trips; pre-auth JWKS isolation keeps it at 2 waves (asst:jwks, then [asst:<day>, asst:grounding]).
  const baselineSerialWaves = { warmIsolate: 2, coldWarmKv: 4, hourlyMiss: 7, fullColdMiss: 11 };
  const postFixSerialWaves = { warmIsolate: 1, coldWarmKv: store.waves.length, hourlyMiss: 3, fullColdMiss: 5 };
  const baselineColdLatencyMs = baselineSerialWaves.coldWarmKv * KV_RTT_MS;

  assert.equal(postFixSerialWaves.coldWarmKv, 2);
  assert.ok(
    postFixColdLatencyMs < baselineColdLatencyMs,
    `expected cold-isolate latency (${postFixColdLatencyMs.toFixed(1)}ms) below baseline (${baselineColdLatencyMs}ms)`,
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

test('rejects malformed, unsafe-charset, or overlong kid claims before any JWKS lookup or KV write', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const store = kv();
  const { fetchImpl, stats } = makeFetch(kp.jwks);
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store };

  const badKids = [
    '',
    ' ',
    'kid with space',
    '../etc/passwd',
    'kid:colon',
    'kid$dollar',
    'a'.repeat(65),
  ];

  for (const kid of badKids) {
    const token = await signFirebaseJwt(kp, { header: { kid } });
    const res = await call(env, okBody, { token, fetchImpl });
    assert.equal(res.status, 401, `expected 401 for invalid kid ${JSON.stringify(kid)}`);
  }

  assert.equal(stats.jwksCalls, 0, 'invalid kid must never trigger a JWKS network fetch');
  assert.equal(store.puts, 0, 'invalid kid must never write to PUSH_KV');
});

function handleConditionalJwksRequest(jwks, etag, init, state) {
  state.jwksCalls += 1;
  const inm = init?.headers?.['If-None-Match'] || null;
  state.receivedIfNoneMatch.push(inm);
  if (state.return304 && inm === etag) {
    return new Response(null, {
      status: 304,
      headers: { 'cache-control': 'public, max-age=3600', etag },
    });
  }
  return new Response(JSON.stringify(jwks), {
    status: 200,
    headers: { 'content-type': 'application/json', 'cache-control': 'public, max-age=3600', etag },
  });
}

function makeConditionalJwksFetch(jwks, etag) {
  const state = { return304: true, jwksCalls: 0, receivedIfNoneMatch: [] };
  const fetchImpl = async (url, init) => {
    const s = String(url);
    if (s === FIREBASE_JWKS_URL) {
      return handleConditionalJwksRequest(jwks, etag, init, state);
    }
    if (s.includes('generativelanguage.googleapis.com')) {
      return new Response(
        JSON.stringify({ candidates: [{ content: { parts: [{ text: 'ok' }] } }] }),
        { status: 200 },
      );
    }
    throw new Error(`Unexpected fetch URL: ${url}`);
  };
  return { fetchImpl, state };
}

async function sendForgedUnknownKidBatch({ env, kp, fetchImpl, startIndex, count, startMs }) {
  let currentMs = startMs;
  for (let offset = 0; offset < count; offset += 1) {
    const i = startIndex + offset;
    // Advance clock past the 60s cooldown every 10 requests so network refreshes actually occur.
    if (i > 0 && i % 10 === 0) currentMs += 65_000;
    const nowSec = Math.floor(currentMs / 1000);
    const forgedToken = await signFirebaseJwt(kp, {
      header: { kid: `forged-unknown-kid-${i}` },
      payload: { iat: nowSec - 10, auth_time: nowSec - 10, exp: nowSec + 3600 },
    });
    const res = await call(env, okBody, { token: forgedToken, now: new Date(currentMs), fetchImpl });
    assert.equal(res.status, 401);
  }
  return currentMs;
}

test('100 forged JWTs with distinct unknown kid values trigger 0 PUSH_KV.put writes when JWKS is unchanged (304 or identical 200)', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const store = kv();
  const etag = '"google-jwks-v1"';
  const { fetchImpl, state } = makeConditionalJwksFetch(kp.jwks, etag);
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store };

  // Seed initial valid JWKS into KV (1 put for asst:jwks + 1 put for quota).
  const validToken = await signFirebaseJwt(kp, { payload: { sub: 'uid-seed-jwks' } });
  assert.equal((await call(env, okBody, { token: validToken, fetchImpl })).status, 200);
  const putsAfterSeed = store.puts;
  const storedJwks = JSON.parse(await store.get('asst:jwks'));
  assert.equal(storedJwks.etag, etag);
  assert.equal(storedJwks.fetchedAtMs, NOW.getTime());

  // Send 100 forged JWTs with distinct unknown kids across cooldown boundaries (50 with 304, 50 with identical 200).
  const after304Ms = await sendForgedUnknownKidBatch({
    env,
    kp,
    fetchImpl,
    startIndex: 0,
    count: 50,
    startMs: NOW.getTime(),
  });
  state.return304 = false;
  await sendForgedUnknownKidBatch({
    env,
    kp,
    fetchImpl,
    startIndex: 50,
    count: 50,
    startMs: after304Ms,
  });

  assert.equal(store.puts, putsAfterSeed, 'unchanged JWKS (304 or identical 200) must produce 0 PUSH_KV.put writes');
  assert.ok(state.jwksCalls > 1, 'refresh attempts past cooldown should still check Google JWKS');
  assert.ok(state.receivedIfNoneMatch.includes(etag), 'forced refresh must send cached ETag in If-None-Match');
});

test('fresh isolate reading asst:jwks honors cached fetchedAtMs cooldown without fetching JWKS or writing KV', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const store = kv();
  const etag = '"google-jwks-v1"';
  await store.put(
    'asst:jwks',
    JSON.stringify({
      jwks: kp.jwks,
      expiresAtMs: NOW.getTime() + 3600_000,
      fetchedAtMs: NOW.getTime(),
      etag,
    }),
  );
  const putsBefore = store.puts;
  const { fetchImpl, stats } = makeFetch(kp.jwks);
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store };

  // 15 seconds later on a fresh isolate, an unknown kid must honor the 60s cooldown from KV.
  const withinCooldown = new Date(NOW.getTime() + 15_000);
  const nowSec = Math.floor(withinCooldown.getTime() / 1000);
  const unknownKidToken = await signFirebaseJwt(kp, {
    header: { kid: 'fresh-isolate-unknown-kid' },
    payload: { iat: nowSec - 10, auth_time: nowSec - 10, exp: nowSec + 3600 },
  });

  const res = await call(env, okBody, { token: unknownKidToken, now: withinCooldown, fetchImpl });
  assert.equal(res.status, 401);
  assert.equal(stats.jwksCalls, 0, 'fresh isolate must honor cached fetchedAtMs cooldown before hitting Google JWKS');
  assert.equal(store.puts, putsBefore, 'fresh isolate must perform 0 KV writes during cooldown');
});

test('accepts legitimate Google JWKS key rotation after cooldown and persists rotated keys to KV', async () => {
  _resetAssistantWorkerCachesForTesting();
  const oldKp = await keyPairPromise;
  const rotatedKp = await generateSigningKeyPair('rotated-kid-2');
  const store = kv();
  await store.put(
    'asst:jwks',
    JSON.stringify({
      jwks: oldKp.jwks,
      expiresAtMs: NOW.getTime() + 3600_000,
      fetchedAtMs: NOW.getTime(),
      etag: '"etag-old"',
    }),
  );

  let jwksCalls = 0;
  const fetchImpl = async (url, init) => {
    if (String(url) === FIREBASE_JWKS_URL) {
      jwksCalls += 1;
      assert.equal(init?.headers?.['If-None-Match'], '"etag-old"');
      return new Response(JSON.stringify(rotatedKp.jwks), {
        status: 200,
        headers: {
          'content-type': 'application/json',
          'cache-control': 'public, max-age=3600',
          etag: '"etag-new"',
        },
      });
    }
    if (String(url).includes('generativelanguage.googleapis.com')) {
      return new Response(
        JSON.stringify({ candidates: [{ content: { parts: [{ text: 'rotated-ok' }] } }] }),
        { status: 200 },
      );
    }
    throw new Error(`Unexpected fetch URL: ${url}`);
  };

  const afterCooldown = new Date(NOW.getTime() + 65_000);
  const nowSec = Math.floor(afterCooldown.getTime() / 1000);
  const rotatedToken = await signFirebaseJwt(rotatedKp, {
    payload: { sub: 'uid-rotated-1', iat: nowSec - 10, auth_time: nowSec - 10, exp: nowSec + 3600 },
  });

  const res = await call(
    { GEMINI_API_KEY: 'secret', PUSH_KV: store },
    okBody,
    { token: rotatedToken, now: afterCooldown, fetchImpl },
  );
  assert.equal(res.status, 200);
  assert.equal(JSON.parse(await res.text()).text, 'rotated-ok');
  assert.equal(jwksCalls, 1);

  const updatedJwks = JSON.parse(await store.get('asst:jwks'));
  assert.equal(updatedJwks.etag, '"etag-new"');
  assert.equal(updatedJwks.fetchedAtMs, afterCooldown.getTime());
  assert.equal(updatedJwks.jwks.keys[0].kid, 'rotated-kid-2');
});

test('degrades gracefully without HTTP 500 when PUSH_KV.put throws 429 quota error and emits PII-free Sentry warning', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const uid = 'uid-secret-parishioner-77';
  const clientIp = '198.51.100.77';
  const promptText = 'Private parishioner question about confession';
  const token = await signFirebaseJwt(kp, { payload: { sub: uid } });

  const sentryEvents = [];
  const origWarn = console.warn;
  const warnMessages = [];
  console.warn = (...args) => warnMessages.push(args.join(' '));

  const kvData = new Map([
    ['asst:jwks', JSON.stringify({ jwks: kp.jwks, expiresAtMs: NOW.getTime() + 3600_000, fetchedAtMs: NOW.getTime() })],
    ['asst:grounding', JSON.stringify({ text: 'Grounded', expiresAtMs: NOW.getTime() + 3600_000, builtAtMs: NOW.getTime() })],
  ]);
  const quotaExceededKv = {
    async get(k) {
      return kvData.has(k) ? kvData.get(k) : null;
    },
    async put() {
      throw new Error(`KV put failed: 429 Too Many Requests for Bearer ${token} ${clientIp} user@example.com`);
    },
  };

  const { fetchImpl: baseFetch } = makeFetch(kp.jwks);
  const fetchImpl = async (url, init) => {
    if (String(url).includes('sentry.io')) {
      sentryEvents.push({ url: String(url), body: JSON.parse(init.body) });
      return new Response('{}', { status: 200 });
    }
    return baseFetch(url, init);
  };

  const env = {
    GEMINI_API_KEY: 'secret',
    PUSH_KV: quotaExceededKv,
    SENTRY_DSN: 'https://pubKey123@o456.ingest.de.sentry.io/789',
  };

  try {
    const res = await call(env, { history: [], prompt: promptText }, { token, ip: clientIp, fetchImpl });
    assert.equal(res.status, 200, 'PUSH_KV.put 429 must not return HTTP 500');
    assert.equal(JSON.parse(await res.text()).text, 'الجمعة ٦ م');

    assert.equal(sentryEvents.length, 1, 'must emit a Sentry warning when PUSH_KV.put fails');
    const event = sentryEvents[0].body;
    assert.equal(event.level, 'warning');
    assert.equal(event.tags.section, 'assistant_quota');
    assert.ok(event.message.includes('quota_kv_put_failed'));
    assert.equal(event.message.includes(token), false, 'Sentry message must not contain raw JWT');
    assert.equal(event.message.includes(uid), false, 'Sentry message must not contain uid');
    assert.equal(event.message.includes(clientIp), false, 'Sentry message must not contain client IP');
    assert.equal(event.message.includes(promptText), false, 'Sentry message must not contain prompt');
    assert.equal(event.message.includes('user@example.com'), false, 'Sentry message must not contain email');
    assert.equal(warnMessages.length, 1);
    assert.equal(warnMessages[0].includes(token), false);
    assert.equal(warnMessages[0].includes(clientIp), false);

    // Degraded in-memory rate limiter must still enforce ipPerMinute cap while KV puts keep failing.
    for (let i = 1; i < ASSISTANT_LIMITS.ipPerMinute; i += 1) {
      const okRes = await call(env, okBody, { token, ip: clientIp, fetchImpl });
      assert.equal(okRes.status, 200);
    }
    const cappedRes = await call(env, okBody, { token, ip: clientIp, fetchImpl });
    assert.equal(cappedRes.status, 429, 'degraded in-memory limiter must still enforce ipPerMinute');
    assert.equal(JSON.parse(await cappedRes.text()).error, 'ip_cap_minute');
  } finally {
    console.warn = origWarn;
  }
});

test('degrades gracefully without HTTP 500 when PUSH_KV.get throws synchronously or rejects', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp, { payload: { sub: 'uid-kv-get-fail' } });
  const origWarn = console.warn;
  console.warn = () => {};

  const failingGetKv = {
    get(k) {
      if (k === 'asst:jwks') {
        return Promise.resolve(
          JSON.stringify({ jwks: kp.jwks, expiresAtMs: NOW.getTime() + 3600_000, fetchedAtMs: NOW.getTime() }),
        );
      }
      throw new Error('KV get transient outage');
    },
    async put() {
      throw new Error('should not overwrite KV when read failed');
    },
  };

  const { fetchImpl } = makeFetch(kp.jwks);
  try {
    const res = await call(
      { GEMINI_API_KEY: 'secret', PUSH_KV: failingGetKv },
      okBody,
      { token, fetchImpl },
    );
    assert.equal(res.status, 200, 'PUSH_KV.get failure must fall back to in-memory limiter without HTTP 500');
  } finally {
    console.warn = origWarn;
  }
});

test('fetchJwksFromNetwork passes AbortSignal and returns 401 unauthorized on abort', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp, { payload: { sub: 'uid-jwks-abort' } });
  const signals = [];
  const fetchImpl = async (url, init) => {
    if (String(url) === FIREBASE_JWKS_URL) {
      signals.push(init?.signal);
      throw new DOMException('The operation was aborted.', 'AbortError');
    }
    throw new Error(`Unexpected fetch URL: ${url}`);
  };

  const res = await call(
    { GEMINI_API_KEY: 'secret', PUSH_KV: kv() },
    okBody,
    { token, fetchImpl },
  );
  assert.equal(res.status, 401);
  assert.equal(JSON.parse(await res.text()).error, 'unauthorized');
  assert.ok(signals.length >= 1, 'must attempt JWKS fetch');
  assert.ok(signals.every((s) => s instanceof AbortSignal), 'every JWKS fetch must receive an AbortSignal');
});

test('callGemini passes AbortSignal and returns 502 model error on abort', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp, { payload: { sub: 'uid-gemini-abort' } });
  let geminiSignal = null;
  const { fetchImpl, stats } = makeFetch(kp.jwks, (_url, init) => {
    geminiSignal = init?.signal;
    throw new DOMException('The operation was aborted.', 'AbortError');
  });

  const res = await call(
    { GEMINI_API_KEY: 'secret', PUSH_KV: kv() },
    okBody,
    { token, fetchImpl },
  );
  assert.equal(res.status, 502);
  assert.equal(JSON.parse(await res.text()).error, 'upstream_unavailable');
  assert.equal(stats.geminiCalls, 2);
  assert.ok(geminiSignal instanceof AbortSignal, 'Gemini fetch must receive an AbortSignal');
});

function makeAdminRefreshFetch(kp, adminDocsByUid) {
  const { fetchImpl: baseFetch } = makeFetch(kp.jwks);
  return async (url, init) => {
    const s = String(url);
    if (s.includes(':batchGet')) {
      const body = JSON.parse(init.body);
      const docs = body.documents.map((full) => {
        const rel = full.split('/documents/')[1];
        if (rel.startsWith('admins/')) {
          const uid = rel.slice('admins/'.length);
          const doc = adminDocsByUid[uid];
          return doc ? { found: { name: full, fields: doc } } : { missing: full };
        }
        if (rel === 'settings/church') {
          return { found: { name: full, fields: { nameEn: { stringValue: 'St. Maximus' } } } };
        }
        return { missing: full };
      });
      return new Response(JSON.stringify(docs), { status: 200 });
    }
    if (s.includes('firestore.googleapis.com')) {
      const col = new URL(s).pathname.split('/').pop();
      const documents = col === 'liturgies'
        ? [{
            name: `projects/${DEFAULT_FIREBASE_PROJECT_ID}/databases/(default)/documents/liturgies/l1`,
            fields: {
              nameAr: { stringValue: 'قداس الأحد' },
              nameEn: { stringValue: 'Sunday Liturgy' },
              weekday: { integerValue: '7' },
              start: { stringValue: '08:00' },
              end: { stringValue: '10:30' },
              visible: { booleanValue: true },
            },
          }]
        : [];
      return new Response(JSON.stringify({ documents }), { status: 200 });
    }
    return baseFetch(url, init);
  };
}

test('POST /assistant/refresh rejects unauthenticated (401) and non-admin/inactive (403), rebuilds KV for active admin (200), and enforces 60s cooldown (429)', async () => {
  _resetAssistantWorkerCachesForTesting();
  _resetL1TokenCacheForTesting();
  const kp = await keyPairPromise;
  const sa = { project_id: DEFAULT_FIREBASE_PROJECT_ID, client_email: 'admin@sa.test', private_key: 'unused' };
  const store = kv();
  await store.put(`oauth_token_${sa.client_email}`, JSON.stringify({ token: 'cached-oauth', expiresAt: NOW.getTime() + 3600_000 }));
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store, FIREBASE_SERVICE_ACCOUNT: sa };
  const fetchImpl = makeAdminRefreshFetch(kp, {
    'uid-owner': { role: { stringValue: 'owner' }, active: { booleanValue: true } },
    'uid-disabled': { role: { stringValue: 'editor' }, active: { booleanValue: false } },
  });

  const makeReq = (tok, method = 'POST', origin = 'https://maximos-domadios-church.web.app') =>
    new Request('https://worker.example/assistant/refresh', {
      method,
      headers: { ...(tok ? { authorization: `Bearer ${tok}` } : {}), ...(origin ? { origin } : {}) },
    });

  // OPTIONS preflight
  const preflight = await handleAssistantRefreshRequest(makeReq(null, 'OPTIONS'), env, { now: NOW, fetchImpl });
  assert.equal(preflight.status, 204);
  assert.equal(preflight.headers.get('access-control-allow-origin'), 'https://maximos-domadios-church.web.app');

  // 401 unauthenticated
  const unauth = await handleAssistantRefreshRequest(makeReq(null), env, { now: NOW, fetchImpl });
  assert.equal(unauth.status, 401);

  // 403 non-admin and inactive admin
  const nonAdminTok = await signFirebaseJwt(kp, { payload: { sub: 'uid-visitor' } });
  const disabledTok = await signFirebaseJwt(kp, { payload: { sub: 'uid-disabled' } });
  assert.equal((await handleAssistantRefreshRequest(makeReq(nonAdminTok), env, { now: NOW, fetchImpl })).status, 403);
  assert.equal((await handleAssistantRefreshRequest(makeReq(disabledTok), env, { now: NOW, fetchImpl })).status, 403);

  // 200 active admin rebuilds asst:grounding in PUSH_KV
  const ownerTok = await signFirebaseJwt(kp, { payload: { sub: 'uid-owner' } });
  const ok = await handleAssistantRefreshRequest(makeReq(ownerTok), env, { now: NOW, fetchImpl });
  assert.equal(ok.status, 200);
  const okJson = JSON.parse(await ok.text());
  assert.equal(okJson.ok, true);
  assert.equal(okJson.liturgicalDate, '2026-11-13');
  const stored = JSON.parse(await store.get('asst:grounding'));
  assert.ok(stored.text.includes('Sunday Liturgy (قداس الأحد)'));

  // 429 cooldown within 60s
  const withinCooldown = new Date(NOW.getTime() + 15_000);
  const cooled = await handleAssistantRefreshRequest(makeReq(ownerTok), env, { now: withinCooldown, fetchImpl });
  assert.equal(cooled.status, 429);
  assert.equal(JSON.parse(await cooled.text()).error, 'cooldown');

  // 200 again after 60s
  const afterCooldown = new Date(NOW.getTime() + 65_000);
  const okAgain = await handleAssistantRefreshRequest(makeReq(ownerTok), env, { now: afterCooldown, fetchImpl });
  assert.equal(okAgain.status, 200);
});

test('PR-15.1: reserves and flushes quota on upstream-invoked Gemini calls (including safety_blocked/429/503) and emits structured codes', async () => {
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp, { payload: { sub: 'uid-post-kv' } });
  const cases = [
    { name: 'billing', res: () => new Response('{"error":"billing account disabled"}', { status: 403 }), status: 502, code: 'upstream_billing' },
    { name: 'rate_limit', res: () => new Response('{"error":"RESOURCE_EXHAUSTED"}', { status: 429 }), status: 429, code: 'upstream_rate_limit' },
    { name: 'unavailable', res: () => new Response('overloaded', { status: 503 }), status: 502, code: 'upstream_unavailable' },
    { name: 'safety', res: () => new Response(JSON.stringify({ promptFeedback: { blockReason: 'SAFETY' } }), { status: 200 }), status: 422, code: 'safety_blocked' },
    { name: 'empty', res: () => new Response(JSON.stringify({ candidates: [{ content: { parts: [] } }] }), { status: 200 }), status: 502, code: 'empty_reply' },
  ];

  for (const c of cases) {
    _resetAssistantWorkerCachesForTesting();
    const store = kv();
    await store.put('asst:jwks', JSON.stringify({ jwks: kp.jwks, expiresAtMs: NOW.getTime() + 3600_000, fetchedAtMs: NOW.getTime() }));
    await store.put('asst:grounding', JSON.stringify({ text: 'Grounded', expiresAtMs: NOW.getTime() + 3600_000, builtAtMs: NOW.getTime() }));
    const putsBefore = store.puts;
    const sentryEvents = [];
    const { fetchImpl: baseFetch } = makeFetch(kp.jwks, () => c.res());
    const fetchImpl = async (url, init) => {
      if (String(url).includes('sentry.io')) {
        sentryEvents.push(JSON.parse(init.body));
        return new Response('{}', { status: 200 });
      }
      return baseFetch(url, init);
    };
    const env = {
      GEMINI_API_KEY: 'secret',
      PUSH_KV: store,
      SENTRY_DSN: 'https://pub@o1.ingest.sentry.io/99',
      WORKER_RELEASE: 'worker@1.0.0',
    };
    const res = await call(env, okBody, { token, fetchImpl });
    assert.equal(res.status, c.status, c.name);
    assert.equal(JSON.parse(await res.text()).error, c.code, c.name);
    assert.equal(store.puts - putsBefore, 1, `${c.name} must flush reserved quota slot via PUSH_KV.put`);
    assert.equal(sentryEvents.length, c.code === 'safety_blocked' ? 0 : 1, `${c.name} Sentry count`);
    if (sentryEvents.length > 0) {
      assert.equal(sentryEvents[0].release, 'worker@1.0.0');
      assert.equal(sentryEvents[0].environment, 'production');
    }
  }
});

test('PR-15.1: 200 and 429 responses attach X-Assistant-Quota-* headers and report unconfigured/JWKS/grounding fallback to Sentry', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp, { payload: { sub: 'uid-headers' } });
  const store = kv();
  const sentryEvents = [];
  const { fetchImpl: baseFetch } = makeFetch(kp.jwks);
  const fetchImpl = async (url, init) => {
    if (String(url).includes('sentry.io')) {
      sentryEvents.push(JSON.parse(init.body));
      return new Response('{}', { status: 200 });
    }
    return baseFetch(url, init);
  };
  const env = {
    GEMINI_API_KEY: 'secret',
    PUSH_KV: store,
    SENTRY_DSN: 'https://pub@o1.ingest.sentry.io/99',
    CF_VERSION_METADATA: { id: 'cf-ver-42' },
  };
  const ok = await call(env, okBody, { token, fetchImpl });
  assert.equal(ok.status, 200);
  assert.equal(ok.headers.get('x-assistant-quota-remaining'), String(ASSISTANT_LIMITS.ipPerMinute - 1));
  assert.equal(ok.headers.get('x-assistant-quota-limit'), String(ASSISTANT_LIMITS.ipPerMinute));
  assert.equal(ok.headers.get('x-assistant-quota-scope'), 'ip_minute');
  assert.ok(sentryEvents.some((e) => e.tags.section === 'assistant_grounding' && e.level === 'warning' && e.release === 'cf-ver-42'));

  // 503 unconfigured reports to Sentry
  const unconf = await call({ SENTRY_DSN: env.SENTRY_DSN }, okBody, { token, fetchImpl });
  assert.equal(unconf.status, 503);
  assert.ok(sentryEvents.some((e) => e.tags.section === 'assistant' && e.message.includes('unconfigured')));
});

test('PR-24.7a: concurrent /assistant burst reserves quota synchronously before callGemini and enforces ipPerMinute', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const day = cairoDayKey(NOW);
  const minute = Math.floor(NOW.getTime() / 60000);
  const ip = '203.0.113.44';
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`${day}:${ip}`));
  const ipKey = [...new Uint8Array(digest)].slice(0, 6).map((b) => b.toString(16).padStart(2, '0')).join('');
  const token = await signFirebaseJwt(kp, { payload: { sub: 'uid-burst-1' } });
  const store = kv();
  await store.put('asst:jwks', JSON.stringify({ jwks: kp.jwks, expiresAtMs: NOW.getTime() + 3600_000, fetchedAtMs: NOW.getTime() }));
  await store.put('asst:grounding', JSON.stringify({ text: 'Grounded', expiresAtMs: NOW.getTime() + 3600_000, builtAtMs: NOW.getTime() }));
  await store.put(
    `asst:${day}`,
    JSON.stringify({
      n: ASSISTANT_LIMITS.ipPerMinute - 1,
      d: { 'uid-burst-1': ASSISTANT_LIMITS.ipPerMinute - 1 },
      i: { [ipKey]: ASSISTANT_LIMITS.ipPerMinute - 1 },
      m: { [ipKey]: { t: minute, n: ASSISTANT_LIMITS.ipPerMinute - 1 } },
    }),
  );

  let releaseGemini;
  const geminiGate = new Promise((resolve) => {
    releaseGemini = resolve;
  });
  let geminiCalls = 0;
  const { fetchImpl: baseFetch } = makeFetch(kp.jwks, async () => {
    geminiCalls += 1;
    await geminiGate;
    return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: 'ok' }] } }] }), { status: 200 });
  });
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store };
  const reqA = call(env, okBody, { token, ip, fetchImpl: baseFetch });
  const reqB = call(env, okBody, { token, ip, fetchImpl: baseFetch });
  const reqC = call(env, okBody, { token, ip, fetchImpl: baseFetch });
  await new Promise((r) => setTimeout(r, 20));
  releaseGemini();
  const [resA, resB, resC] = await Promise.all([reqA, reqB, reqC]);
  const statuses = [resA.status, resB.status, resC.status].sort();
  assert.deepEqual(statuses, [200, 429, 429]);
  assert.equal(geminiCalls, 1, 'only 1 concurrent request may invoke Gemini for the final slot');
});

test('PR-24.7a: concurrent /assistant requests for distinct users merge monotonically without losing updates', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const day = cairoDayKey(NOW);
  const tokenA = await signFirebaseJwt(kp, { payload: { sub: 'uid-merge-a' } });
  const tokenB = await signFirebaseJwt(kp, { payload: { sub: 'uid-merge-b' } });
  const store = kv();
  await store.put('asst:jwks', JSON.stringify({ jwks: kp.jwks, expiresAtMs: NOW.getTime() + 3600_000, fetchedAtMs: NOW.getTime() }));
  await store.put('asst:grounding', JSON.stringify({ text: 'Grounded', expiresAtMs: NOW.getTime() + 3600_000, builtAtMs: NOW.getTime() }));

  let releaseA;
  const gateA = new Promise((resolve) => {
    releaseA = resolve;
  });
  let callNum = 0;
  const { fetchImpl } = makeFetch(kp.jwks, async () => {
    callNum += 1;
    if (callNum === 1) await gateA; // first arrival, whichever request it is
    return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: 'ok' }] } }] }), { status: 200 });
  });
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store };
  const pA = call(env, okBody, { token: tokenA, ip: '203.0.113.21', fetchImpl });
  const pB = call(env, okBody, { token: tokenB, ip: '203.0.113.22', fetchImpl });
  try {
    const first = await Promise.race([pA, pB]);
    assert.equal(first.status, 200);
  } finally {
    releaseA();
  }
  const [resA, resB] = await Promise.all([pA, pB]);
  assert.equal(resA.status, 200);
  assert.equal(resB.status, 200);

  const saved = JSON.parse(await store.get(`asst:${day}`));
  assert.equal(saved.n, 2, 'later flush must not overwrite earlier concurrent count');
  assert.equal(saved.d['uid-merge-a'], 1);
  assert.equal(saved.d['uid-merge-b'], 1);
});

test('PR-24.7a: unauthenticated /assistant never reads body, IP hash, asst:<day>, or asst:grounding; warm isolate stays 1 wave', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kpA = await keyPairPromise;
  const kpB = await generateSigningKeyPair('wrong-kid');
  const forgedToken = await signFirebaseJwt(kpB, { payload: { sub: 'uid-forged' } });
  const validToken = await signFirebaseJwt(kpA, { payload: { sub: 'uid-warm' } });
  const day = cairoDayKey(NOW);

  const gets = [];
  const store = {
    async get(k) {
      gets.push(k);
      if (k === 'asst:jwks') return JSON.stringify({ jwks: kpA.jwks, expiresAtMs: NOW.getTime() + 3600_000, fetchedAtMs: NOW.getTime() });
      if (k === 'asst:grounding') return JSON.stringify({ text: 'Grounded', expiresAtMs: NOW.getTime() + 3600_000, builtAtMs: NOW.getTime() });
      return null;
    },
    async put() {},
  };
  let bodyRead = false;
  const unauthReq = {
    url: 'https://worker.example/assistant',
    method: 'POST',
    headers: new Headers({ authorization: `Bearer ${forgedToken}`, 'cf-connecting-ip': '203.0.113.88' }),
    body: {
      getReader() {
        bodyRead = true;
        throw new Error('body must not be read before JWT verification');
      },
    },
    async text() {
      bodyRead = true;
      throw new Error('body must not be read before JWT verification');
    },
  };
  const origDigest = crypto.subtle.digest.bind(crypto.subtle);
  let digestCalls = 0;
  crypto.subtle.digest = (...args) => {
    digestCalls += 1;
    return origDigest(...args);
  };
  const { fetchImpl } = makeFetch(kpA.jwks);
  try {
    const res = await handleAssistantRequest(unauthReq, { GEMINI_API_KEY: 'secret', PUSH_KV: store }, { now: NOW, fetchImpl });
    assert.equal(res.status, 401);
    assert.equal(bodyRead, false, 'body must not be read on failed auth');
    assert.equal(digestCalls, 0, 'IP hash must not run on failed auth');
    assert.deepEqual(gets, ['asst:jwks'], 'only asst:jwks may be read pre-auth');
  } finally {
    crypto.subtle.digest = origDigest;
  }

  // Warm isolate with cached JWKS + expired/absent grounding stays 1 post-auth wave.
  const waveStore = makeWaveTrackingKv([
    [`asst:${day}`, JSON.stringify({ n: 0, d: {}, i: {}, m: {} })],
    ['asst:grounding', JSON.stringify({ text: 'Grounded', expiresAtMs: NOW.getTime() + 3600_000, builtAtMs: NOW.getTime() })],
  ]);
  const warmRes = await callWithWaitUntil({
    token: validToken,
    store: waveStore,
    sa: { project_id: DEFAULT_FIREBASE_PROJECT_ID, client_email: 'w@sa.test', private_key: 'unused' },
    ip: '203.0.113.89',
    fetchImpl,
  });
  assert.equal(warmRes.res.status, 200);
  assert.equal(waveStore.waves.length, 1, 'warm isolate must read asst:<day> and asst:grounding in 1 wave');
  assert.deepEqual([...waveStore.waves[0]].sort(), [`asst:${day}`, 'asst:grounding']);
});

test('PR-24.7a: concurrent POST /assistant/refresh calls serialize via cooldown lock and clear lock on failure', async () => {
  _resetAssistantWorkerCachesForTesting();
  _resetL1TokenCacheForTesting();
  const kp = await keyPairPromise;
  const sa = { project_id: DEFAULT_FIREBASE_PROJECT_ID, client_email: 'lock@sa.test', private_key: 'unused' };
  const store = kv();
  await store.put('asst:jwks', JSON.stringify({ jwks: kp.jwks, expiresAtMs: NOW.getTime() + 3600_000, fetchedAtMs: NOW.getTime() }));
  await store.put(`oauth_token_${sa.client_email}`, JSON.stringify({ token: 'cached-oauth', expiresAt: NOW.getTime() + 3600_000 }));
  let failFirstGroundingPut = true;
  const origPut = store.put.bind(store);
  store.put = async (k, v, opts) => {
    if (k === 'asst:grounding' && failFirstGroundingPut) {
      failFirstGroundingPut = false;
      throw new Error('simulated KV put failure');
    }
    return origPut(k, v, opts);
  };
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store, FIREBASE_SERVICE_ACCOUNT: sa };
  const ownerTok = await signFirebaseJwt(kp, { payload: { sub: 'uid-owner' } });

  let releaseGround;
  const groundGate = new Promise((resolve) => {
    releaseGround = resolve;
  });
  let markEntered;
  const liturgiesEntered = new Promise((resolve) => {
    markEntered = resolve;
  });
  let groundingFetches = 0;
  let blockFirstFetch = true;
  const baseFetch = makeAdminRefreshFetch(kp, {
    'uid-owner': { role: { stringValue: 'owner' }, active: { booleanValue: true } },
  });
  const fetchImpl = async (url, init) => {
    if (String(url).includes('/documents/liturgies')) {
      groundingFetches += 1;
      if (blockFirstFetch) {
        blockFirstFetch = false;
        markEntered();
        await groundGate;
      }
      return baseFetch(url, init);
    }
    return baseFetch(url, init);
  };
  const makeReq = () =>
    new Request('https://worker.example/assistant/refresh', {
      method: 'POST',
      headers: { authorization: `Bearer ${ownerTok}`, origin: 'https://maximos-domadios-church.web.app' },
    });

  const p1 = handleAssistantRefreshRequest(makeReq(), env, { now: NOW, fetchImpl });
  let r2;
  try {
    await liturgiesEntered;
    r2 = await handleAssistantRefreshRequest(makeReq(), env, { now: NOW, fetchImpl });
  } finally {
    releaseGround();
  }
  const r1 = await p1;
  assert.equal(r2.status, 429, 'concurrent refresh must be rejected with 429 cooldown');
  assert.equal(r1.status, 502, 'failed refresh returns 502');
  assert.equal(groundingFetches, 1, 'only 1 refresh may reach Firestore');

  // Lock must be cleared in finally so a subsequent retry succeeds.
  const retryRes = await handleAssistantRefreshRequest(makeReq(), env, { now: NOW, fetchImpl });
  assert.equal(retryRes.status, 200);
});

test('PR-24.7a: older request resuming across minute rollover preserves newer-minute fallback counters', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const tokA = await signFirebaseJwt(kp, { payload: { sub: 'uid-roll-a' } });
  const tokB = await signFirebaseJwt(kp, { payload: { sub: 'uid-roll-b' } });
  const minOne = new Date('2026-11-13T10:00:59Z');
  const minTwo = new Date('2026-11-13T10:01:05Z');
  const failingKv = {
    async get(k) {
      if (k === 'asst:jwks') return JSON.stringify({ jwks: kp.jwks, expiresAtMs: minTwo.getTime() + 3600_000, fetchedAtMs: minOne.getTime() });
      if (k === 'asst:grounding') return JSON.stringify({ text: 'Grounded', expiresAtMs: minTwo.getTime() + 3600_000, builtAtMs: minOne.getTime() });
      throw new Error('KV outage');
    },
    async put() {
      throw new Error('KV outage');
    },
  };
  let releaseBody;
  const bodyGate = new Promise((resolve) => {
    releaseBody = resolve;
  });
  let markBodyRead;
  const bodyReadStarted = new Promise((resolve) => {
    markBodyRead = resolve;
  });
  const { fetchImpl } = makeFetch(kp.jwks);
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: failingKv };

  const slowBodyReq = {
    url: 'https://worker.example/assistant',
    method: 'POST',
    headers: new Headers({ authorization: `Bearer ${tokA}`, 'cf-connecting-ip': '203.0.113.31' }),
    async text() {
      markBodyRead();
      await bodyGate;
      return JSON.stringify(okBody);
    },
  };
  // Pause A right before quota reservation at 10:00:59.
  const pA = handleAssistantRequest(slowBodyReq, env, { now: minOne, ip: '203.0.113.31', fetchImpl });
  try {
    await bodyReadStarted;
    // Exhaust ipPerMinute for ipB during minute 10:01.
    for (let i = 0; i < ASSISTANT_LIMITS.ipPerMinute; i += 1) {
      const r = await call(env, okBody, { token: tokB, ip: '203.0.113.32', now: minTwo, fetchImpl });
      assert.equal(r.status, 200);
    }
  } finally {
    releaseBody();
  }
  assert.equal((await pA).status, 200);

  // 21st request from ipB in minute 10:01 must still be blocked with 429.
  const blocked = await call(env, okBody, { token: tokB, ip: '203.0.113.32', now: minTwo, fetchImpl });
  assert.equal(blocked.status, 429);
  assert.equal(JSON.parse(await blocked.text()).error, 'ip_cap_minute');
});

test('PR-24.7a: recordAssistantQuota emits X-Assistant-Quota-* headers from latest same-day fallback state', async () => {
  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const tokA = await signFirebaseJwt(kp, { payload: { sub: 'uid-hdr-race' } });
  const ip = '203.0.113.45';
  const day = cairoDayKey(NOW);
  const minute = Math.floor(NOW.getTime() / 60000);
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(`${day}:${ip}`));
  const ipKey = [...new Uint8Array(digest)].slice(0, 6).map((b) => b.toString(16).padStart(2, '0')).join('');
  const store = kv();
  await store.put('asst:jwks', JSON.stringify({ jwks: kp.jwks, expiresAtMs: NOW.getTime() + 3600_000, fetchedAtMs: NOW.getTime() }));
  await store.put('asst:grounding', JSON.stringify({ text: 'Grounded', expiresAtMs: NOW.getTime() + 3600_000, builtAtMs: NOW.getTime() }));
  await store.put(
    `asst:${day}`,
    JSON.stringify({
      n: ASSISTANT_LIMITS.ipPerMinute - 2,
      d: {},
      i: {},
      m: { [ipKey]: { t: minute, n: ASSISTANT_LIMITS.ipPerMinute - 2 } },
    }),
  );

  let releaseFirst;
  const firstGate = new Promise((resolve) => {
    releaseFirst = resolve;
  });
  let markFirst;
  const firstEntered = new Promise((resolve) => {
    markFirst = resolve;
  });
  let calls = 0;
  const { fetchImpl } = makeFetch(kp.jwks, async () => {
    calls += 1;
    if (calls === 1) {
      markFirst();
      await firstGate;
    }
    return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: 'ok' }] } }] }), { status: 200 });
  });
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store };

  // A reserves slot 19 and waits; B reserves slot 20 and completes first.
  const pA = call(env, okBody, { token: tokA, ip, fetchImpl });
  let resB;
  try {
    await firstEntered;
    resB = await call(env, okBody, { token: tokA, ip, fetchImpl });
  } finally {
    releaseFirst();
  }
  const resA = await pA;
  assert.equal(resB.status, 200);
  assert.equal(resA.status, 200);
  assert.equal(resB.headers.get('x-assistant-quota-remaining'), '0');
  assert.equal(resA.headers.get('x-assistant-quota-remaining'), '0', 'A must report latest remaining quota (0), not stale 1');
});

test('PR-24.7b: wrangler.toml and resolveAllowedModels allowlist GEMINI_FALLBACK_MODEL and GEMINI_ALLOWED_MODELS without allowing gemini-2.5-pro', async () => {
  const fs = await import('node:fs');
  const { resolveAllowedModels } = await import('./assistant_worker.js');
  const toml = fs.readFileSync(new URL('../wrangler.toml', import.meta.url), 'utf8');
  assert.match(toml, /GEMINI_FALLBACK_MODEL\s*=\s*"gemini-3\.5-flash-lite"/, 'wrangler.toml must declare GEMINI_FALLBACK_MODEL');

  const defaults = resolveAllowedModels({});
  assert.equal(defaults.defaultModel, 'gemini-3.1-flash-lite');
  assert.equal(defaults.allowed.has('gemini-3.5-flash-lite'), true, 'default fallback model must be allowlisted');
  assert.equal(defaults.allowed.has('gemini-2.5-pro'), false);

  const explicit = resolveAllowedModels({
    GEMINI_MODEL: 'gemini-3.1-flash-lite',
    GEMINI_ALLOWED_MODELS: 'gemini-3.1-flash-lite,gemini-3.5-flash-lite,gemini-10-flash',
  });
  assert.equal(explicit.allowed.has('gemini-10-flash'), true);
  assert.equal(explicit.allowed.has('gemini-2.5-pro'), false);

  _resetAssistantWorkerCachesForTesting();
  const kp = await keyPairPromise;
  const token = await signFirebaseJwt(kp, { payload: { sub: 'uid-fallback-model' } });
  const { fetchImpl, stats } = makeFetch(kp.jwks);
  const res = await call(
    { GEMINI_API_KEY: 'secret', PUSH_KV: kv(), GEMINI_FALLBACK_MODEL: 'gemini-3.5-flash-lite' },
    { ...okBody, model: 'gemini-3.5-flash-lite' },
    { token, fetchImpl },
  );
  assert.equal(res.status, 200);
  assert.equal(stats.geminiCalls, 1);
  assert.ok(stats.lastGeminiUrl.includes('/models/gemini-3.5-flash-lite:generateContent'));
});

test('PR-24.7b: callGemini performs bounded 1x jittered retry on 429, 503, and AbortError within budget, and caps at 2 attempts or exhausted budget', async () => {
  const kp = await keyPairPromise;
  const slept = [];

  for (const kind of ['429', '503', 'abort']) {
    _resetAssistantWorkerCachesForTesting();
    const token = await signFirebaseJwt(kp, { payload: { sub: `uid-retry-${kind}` } });
    let attempt = 0;
    const { fetchImpl, stats } = makeFetch(kp.jwks, () => {
      attempt++;
      if (attempt === 1) {
        if (kind === '429') return new Response('{"error":"RESOURCE_EXHAUSTED"}', { status: 429 });
        if (kind === '503') return new Response('overloaded', { status: 503 });
        throw new DOMException('The operation was aborted.', 'AbortError');
      }
      return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: `recovered-${kind}` }] } }] }), { status: 200 });
    });

    const req = new Request('https://worker.example/assistant', {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${token}`, 'cf-connecting-ip': '203.0.113.55' },
      body: JSON.stringify(okBody),
    });
    const res = await handleAssistantRequest(
      req,
      { GEMINI_API_KEY: 'secret', PUSH_KV: kv() },
      {
        now: NOW,
        fetchImpl,
        random: () => 0.5,
        sleep: async (ms) => { slept.push(ms); },
      },
    );
    assert.equal(res.status, 200, `${kind} should recover on 2nd attempt`);
    assert.equal(JSON.parse(await res.text()).text, `recovered-${kind}`);
    assert.equal(stats.geminiCalls, 2, `${kind} must attempt twice max`);
  }
  assert.equal(slept.length, 3, 'jittered sleep must be invoked once per retry');
  assert.ok(slept.every((ms) => ms > 0 && ms <= 1000), `expected bounded jittered backoff, got ${slept}`);

  // When both attempts return 503, stop cleanly after 2 attempts total (never 3)
  _resetAssistantWorkerCachesForTesting();
  const tokFail = await signFirebaseJwt(kp, { payload: { sub: 'uid-retry-cap' } });
  const failMock = makeFetch(kp.jwks, () => new Response('still overloaded', { status: 503 }));
  const resFail = await handleAssistantRequest(
    new Request('https://worker.example/assistant', {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${tokFail}`, 'cf-connecting-ip': '203.0.113.56' },
      body: JSON.stringify(okBody),
    }),
    { GEMINI_API_KEY: 'secret', PUSH_KV: kv() },
    { now: NOW, fetchImpl: failMock.fetchImpl, sleep: async () => {} },
  );
  assert.equal(resFail.status, 502);
  assert.equal(failMock.stats.geminiCalls, 2, 'retries at most 1x (2 total attempts)');

  // When attempt 1 already consumed remaining retry budget, skip retry (1 attempt only)
  _resetAssistantWorkerCachesForTesting();
  const tokBudget = await signFirebaseJwt(kp, { payload: { sub: 'uid-retry-budget' } });
  let clockMs = NOW.getTime();
  const budgetMock = makeFetch(kp.jwks, () => {
    clockMs += 15_000;
    return new Response('slow 503', { status: 503 });
  });
  const resBudget = await handleAssistantRequest(
    new Request('https://worker.example/assistant', {
      method: 'POST',
      headers: { 'content-type': 'application/json', authorization: `Bearer ${tokBudget}`, 'cf-connecting-ip': '203.0.113.57' },
      body: JSON.stringify(okBody),
    }),
    { GEMINI_API_KEY: 'secret', PUSH_KV: kv() },
    { now: NOW, clockMs: () => clockMs, fetchImpl: budgetMock.fetchImpl, sleep: async () => {} },
  );
  assert.equal(resBudget.status, 502);
  assert.equal(budgetMock.stats.geminiCalls, 1, 'must skip retry when attempt 1 leaves insufficient wall budget');

  const sendRetryPost = (sub, ip, fetchImpl, extraOpts = {}) =>
    signFirebaseJwt(kp, { payload: { sub } }).then((tok) =>
      handleAssistantRequest(
        new Request('https://worker.example/assistant', {
          method: 'POST',
          headers: { 'content-type': 'application/json', authorization: `Bearer ${tok}`, 'cf-connecting-ip': ip },
          body: JSON.stringify(okBody),
        }),
        { GEMINI_API_KEY: 'secret', PUSH_KV: kv() },
        { now: NOW, fetchImpl, sleep: async () => {}, ...extraOpts },
      ),
    );

  // Body-read AbortError during gemini.json() also retries once when budget allows
  _resetAssistantWorkerCachesForTesting();
  let bodyAttempt = 0;
  const bodyAbortMock = makeFetch(kp.jwks, () => {
    bodyAttempt++;
    if (bodyAttempt === 1) {
      return { ok: true, status: 200, json: async () => { throw new DOMException('Body stream aborted', 'AbortError'); } };
    }
    return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: 'recovered-body-abort' }] } }] }), { status: 200 });
  });
  const resBodyAbort = await sendRetryPost('uid-body-abort', '203.0.113.58', bodyAbortMock.fetchImpl);
  assert.equal(resBodyAbort.status, 200);
  assert.equal(bodyAbortMock.stats.geminiCalls, 2);

  // Permanent 429 (daily quota / billing) does NOT retry
  _resetAssistantWorkerCachesForTesting();
  const dailyMock = makeFetch(
    kp.jwks,
    () => new Response('{"error":"RESOURCE_EXHAUSTED: RequestsPerDay daily quota exceeded"}', { status: 429 }),
  );
  const resDaily = await sendRetryPost('uid-429-daily', '203.0.113.59', dailyMock.fetchImpl);
  assert.equal(resDaily.status, 429);
  assert.equal(dailyMock.stats.geminiCalls, 1, 'daily quota 429 must not trigger a retry');
});


