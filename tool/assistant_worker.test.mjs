import test from 'node:test';
import assert from 'node:assert/strict';
import { ASSISTANT_APP_ID, ASSISTANT_LIMITS, cairoDayKey, handleAssistantRequest } from './assistant_worker.js';

function kv() {
  const m = new Map();
  return {
    async get(k) {
      return m.has(k) ? m.get(k) : null;
    },
    async put(k, v) {
      m.set(k, v);
    },
  };
}

function call(env, body, { device = 'ab'.repeat(16), headers = {}, now, ip = '203.0.113.5', fetchImpl } = {}) {
  return handleAssistantRequest(
    new Request('https://worker.example/assistant', {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-church-app': ASSISTANT_APP_ID, 'x-church-device': device, ...headers },
      body: JSON.stringify(body),
    }),
    env,
    { now, ip, fetchImpl },
  );
}

const okBody = {
  model: 'gemini-3.1-flash-lite',
  instruction: 'church only',
  history: [],
  prompt: 'متى القداس؟',
};

test('cairo day is yyyymmdd in winter (UTC+2)', () => {
  assert.equal(cairoDayKey(new Date('2026-11-13T22:30:00Z')), '20261114');
  assert.equal(cairoDayKey(new Date('2026-11-13T21:30:00Z')), '20261113');
});

test('rejects a missing app id and a short device id', async () => {
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: kv() };
  const missing = await call(env, okBody, { headers: { 'x-church-app': '' } });
  assert.equal(missing.status, 403);
  const bad = await call(env, okBody, { device: 'nope' });
  assert.equal(bad.status, 400);
});

test('does not call Gemini when the device cap is already reached', async () => {
  let called = 0;
  const store = kv();
  const day = cairoDayKey(new Date('2026-11-13T10:00:00Z'));
  const device = 'cd'.repeat(16);
  await store.put(`asst:${day}`, JSON.stringify({ n: 1, d: { [device]: ASSISTANT_LIMITS.devicePerDay }, i: {}, m: {} }));
  const res = await call(
    { GEMINI_API_KEY: 'secret', PUSH_KV: store },
    okBody,
    {
      device,
      now: new Date('2026-11-13T10:00:00Z'),
      fetchImpl: async () => {
        called += 1;
        return new Response('{}', { status: 200 });
      },
    },
  );
  assert.equal(res.status, 429);
  assert.equal(called, 0);
  assert.equal(JSON.parse(await res.text()).error, 'device_cap');
});

test('returns the model text and counts the question', async () => {
  const store = kv();
  const res = await call(
    { GEMINI_API_KEY: 'secret', PUSH_KV: store },
    okBody,
    {
      now: new Date('2026-11-13T10:00:00Z'),
      fetchImpl: async (_url, init) => {
        assert.equal(init.headers['x-goog-api-key'], 'secret');
        const sent = JSON.parse(init.body);
        assert.equal(sent.systemInstruction.parts[0].text, 'church only');
        assert.equal(sent.generationConfig.temperature, 0.2);
        assert.equal(sent.generationConfig.maxOutputTokens, 1024);
        return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: 'الجمعة ٦ م' }] } }] }), { status: 200 });
      },
    },
  );
  assert.equal(res.status, 200);
  assert.equal(JSON.parse(await res.text()).text, 'الجمعة ٦ م');
  const saved = JSON.parse(await store.get(`asst:${cairoDayKey(new Date('2026-11-13T10:00:00Z'))}`));
  assert.equal(saved.n, 1);
});

test('accepts a grounding instruction the old 24000 cap rejected, and a reply-sized history turn', async () => {
  let called = 0;
  const instruction = 'خ'.repeat(29085);
  const reply = 'ر'.repeat(ASSISTANT_LIMITS.maxTurnChars);
  const res = await call(
    { GEMINI_API_KEY: 'secret', PUSH_KV: kv() },
    {
      model: 'gemini-3.1-flash-lite',
      instruction,
      history: [{ user: false, text: reply }, { user: true, text: 'متى القداس؟' }],
      prompt: '[Current Cairo time: 2026-11-13 14:41 (Friday)]\nمتى القداس؟',
    },
    {
      now: new Date('2026-11-13T12:00:00Z'),
      fetchImpl: async () => {
        called += 1;
        return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: 'الجمعة' }] } }] }), { status: 200 });
      },
    },
  );
  assert.equal(res.status, 200);
  assert.equal(called, 1);
});

test('rejects an instruction past 150000 and a history turn past 8000 without calling Gemini', async () => {
  let called = 0;
  const fetchImpl = async () => {
    called += 1;
    return new Response('{}', { status: 200 });
  };
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: kv() };
  const tooLong = await call(env, { ...okBody, instruction: 'x'.repeat(ASSISTANT_LIMITS.maxInstruction + 1) }, { fetchImpl });
  assert.equal(tooLong.status, 400);
  assert.equal(JSON.parse(await tooLong.text()).error, 'bad_request');
  const turn = await call(
    env,
    { ...okBody, history: [{ user: false, text: 'y'.repeat(ASSISTANT_LIMITS.maxTurnChars + 1) }] },
    { fetchImpl },
  );
  assert.equal(turn.status, 400);
  assert.equal(called, 0);
});

test('returns 413 too_large when multi-byte UTF-8 body exceeds maxBodyBytes even if JS string length does not (#123)', async () => {
  let called = 0;
  // 300,000 Arabic chars -> JS raw.length ~ 300k (< 512 KiB), but UTF-8 byte length ~ 600 KiB (> 512 KiB).
  const arabicPayload = {
    model: 'gemini-3.1-flash-lite',
    instruction: 'خ'.repeat(150000),
    history: [{ user: false, text: 'م'.repeat(150000) }],
    prompt: 'متى القداس؟',
  };
  assert.ok(JSON.stringify(arabicPayload).length < ASSISTANT_LIMITS.maxBodyBytes);
  assert.ok(new TextEncoder().encode(JSON.stringify(arabicPayload)).byteLength > ASSISTANT_LIMITS.maxBodyBytes);
  const res = await call(
    { GEMINI_API_KEY: 'secret', PUSH_KV: kv() },
    arabicPayload,
    {
      fetchImpl: async () => {
        called += 1;
        return new Response('{}', { status: 200 });
      },
    },
  );
  assert.equal(res.status, 413);
  assert.equal(JSON.parse(await res.text()).error, 'too_large');
  assert.equal(called, 0);
});

test('enforces ipPerMinute per IP when two IPs alternate requests in the same minute', async () => {
  let called = 0;
  const store = kv();
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store };
  const now = new Date('2026-11-13T10:00:15Z');
  const fetchImpl = async () => {
    called += 1;
    return new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: 'الجمعة' }] } }] }), { status: 200 });
  };

  for (let i = 0; i < ASSISTANT_LIMITS.ipPerMinute + 5; i += 1) {
    const resA = await call(env, okBody, { ip: '198.51.100.1', device: 'a'.repeat(32), now, fetchImpl });
    const resB = await call(env, okBody, { ip: '198.51.100.2', device: 'b'.repeat(32), now, fetchImpl });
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

  assert.equal(called, ASSISTANT_LIMITS.ipPerMinute * 2);
});

test('prunes per-minute entries from earlier minutes when the minute rolls over', async () => {
  const store = kv();
  const env = { GEMINI_API_KEY: 'secret', PUSH_KV: store };
  const fetchImpl = async () =>
    new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: 'الجمعة' }] } }] }), { status: 200 });

  const minuteOne = new Date('2026-11-13T10:00:15Z');
  const minuteTwo = new Date('2026-11-13T10:01:15Z');
  const key = `asst:${cairoDayKey(minuteOne)}`;

  assert.equal((await call(env, okBody, { ip: '198.51.100.1', device: 'a'.repeat(32), now: minuteOne, fetchImpl })).status, 200);
  assert.equal((await call(env, okBody, { ip: '198.51.100.2', device: 'b'.repeat(32), now: minuteOne, fetchImpl })).status, 200);

  const beforeRollover = JSON.parse(await store.get(key));
  assert.equal(Object.keys(beforeRollover.m).length, 2);

  assert.equal((await call(env, okBody, { ip: '198.51.100.3', device: 'c'.repeat(32), now: minuteTwo, fetchImpl })).status, 200);

  const afterRollover = JSON.parse(await store.get(key));
  const entries = Object.values(afterRollover.m);
  assert.equal(entries.length, 1);
  assert.equal(entries[0].t, Math.floor(minuteTwo.getTime() / 60000));
  assert.equal(entries[0].n, 1);
});

test('recovers safely when stored bucket.m is null or non-object', async () => {
  const now = new Date('2026-11-13T10:00:15Z');
  const key = `asst:${cairoDayKey(now)}`;
  const fetchImpl = async () =>
    new Response(JSON.stringify({ candidates: [{ content: { parts: [{ text: 'الجمعة' }] } }] }), { status: 200 });

  for (const malformedM of [null, [], 'invalid', 42]) {
    const store = kv();
    await store.put(key, JSON.stringify({ n: 2, d: {}, i: {}, m: malformedM }));
    const res = await call({ GEMINI_API_KEY: 'secret', PUSH_KV: store }, okBody, { now, fetchImpl });
    assert.equal(res.status, 200);
    const saved = JSON.parse(await store.get(key));
    assert.equal(saved.n, 3);
    assert.equal(Object.keys(saved.m).length, 1);
  }
});
