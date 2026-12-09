/**
 * POST /assistant for the sideloaded Android app (Workers Free plan).
 * Web keeps Firebase AI Logic. The device daily limit stays in the app
 * (ADR-031); this only stops a modified client from draining the free
 * Gemini quota. One KV read and one KV write per accepted question, on the
 * existing PUSH_KV namespace. No Durable Objects (those need Workers Paid).
 */
export const ASSISTANT_APP_ID = 'church-portal-android';

export const ASSISTANT_LIMITS = {
  // Decoded request text. The bundled seed instruction is already ~29k chars
  // (47 liturgies, no custom pages). Live pages add up to 20 × 2,500 chars.
  // 150k covers that with margin. 512 KiB fits that instruction plus 20 turns
  // of 8,000 chars (the reply slice below). Workers Free allows ~100 MB bodies.
  maxBodyBytes: 512 * 1024,
  maxInstruction: 150000,
  maxPrompt: 1200,
  maxHistoryTurns: 20,
  /** Same as the reply slice returned below, so the next turn is accepted. */
  maxTurnChars: 8000,
  /** Shared with the push worker's KV writes (free plan: 1,000 writes/day). */
  globalPerDay: 400,
  /** Admin maximum (`perDay` max). The app still enforces the real per-day number first. */
  devicePerDay: 100,
  ipPerDay: 40,
  ipPerMinute: 20,
};

const MODEL_NAME = /^gemini-[a-z0-9][a-z0-9.-]{0,58}$/;

/** Africa/Cairo wall date `yyyymmdd`. UTC+3 from the last Friday of April through the last Thursday of October, else UTC+2. */
export function cairoDayKey(now) {
  const utc = now.getTime();
  const y = now.getUTCFullYear();
  const start = lastWeekdayUtc(y, 3, 5);
  const end = lastWeekdayUtc(y, 9, 4);
  const offsetHours = utc >= start.getTime() && utc < end.getTime() + 24 * 3600 * 1000 ? 3 : 2;
  const c = new Date(utc + offsetHours * 3600 * 1000);
  const p = (n) => String(n).padStart(2, '0');
  return `${c.getUTCFullYear()}${p(c.getUTCMonth() + 1)}${p(c.getUTCDate())}`;
}

function lastWeekdayUtc(year, monthIndex, weekday) {
  const d = new Date(Date.UTC(year, monthIndex + 1, 0));
  d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() - weekday + 7) % 7));
  return d;
}

async function sha12(text) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].slice(0, 6).map((b) => b.toString(16).padStart(2, '0')).join('');
}

function json(status, body) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' },
  });
}

function isNonEmptyStringWithin(value, max) {
  return typeof value === 'string' && value.length > 0 && value.length <= max;
}

function validTurn(turn) {
  if (!turn || typeof turn.user !== 'boolean') return false;
  return typeof turn.text === 'string' && turn.text.length <= ASSISTANT_LIMITS.maxTurnChars;
}

const UTF8_ENCODER = new TextEncoder();

function authorizeRequest(request) {
  const path = new URL(request.url).pathname.replace(/\/$/, '') || '/';
  if (request.method !== 'POST' || path !== '/assistant') return json(404, { error: 'not_found' });
  if (request.headers.get('x-church-app') !== ASSISTANT_APP_ID) return json(403, { error: 'forbidden' });
  const device = request.headers.get('x-church-device') || '';
  return /^[0-9a-f]{32}$/.test(device) ? device : json(400, { error: 'bad_device' });
}

function validBodyBounds(body) {
  for (const [value, max] of [
    [body.instruction, ASSISTANT_LIMITS.maxInstruction],
    [body.prompt, ASSISTANT_LIMITS.maxPrompt],
  ]) {
    if (!isNonEmptyStringWithin(value, max)) return false;
  }
  return Array.isArray(body.history) && body.history.length <= ASSISTANT_LIMITS.maxHistoryTurns;
}

function validAssistantBody(body) {
  if (!body || typeof body !== 'object') return false;
  if (typeof body.model !== 'string' || !MODEL_NAME.test(body.model)) return false;
  return validBodyBounds(body) && body.history.every(validTurn);
}

function parseAssistantBody(raw) {
  if (UTF8_ENCODER.encode(raw).byteLength > ASSISTANT_LIMITS.maxBodyBytes) {
    return { error: json(413, { error: 'too_large' }) };
  }
  try {
    const body = JSON.parse(raw);
    return validAssistantBody(body) ? { body } : { error: json(400, { error: 'bad_request' }) };
  } catch (_) {
    return { error: json(400, { error: 'bad_json' }) };
  }
}

function isPlainObject(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value);
}

function readBucket(stored) {
  const empty = { n: 0, d: {}, i: {}, m: {} };
  if (!stored) return empty;
  try {
    const parsed = JSON.parse(stored);
    if (!isPlainObject(parsed)) return empty;
    return {
      n: typeof parsed.n === 'number' && Number.isFinite(parsed.n) ? parsed.n : 0,
      d: isPlainObject(parsed.d) ? parsed.d : {},
      i: isPlainObject(parsed.i) ? parsed.i : {},
      m: isPlainObject(parsed.m) ? parsed.m : {},
    };
  } catch (_) {
    return empty;
  }
}

function pruneMinuteMap(minuteMap, minute) {
  const next = {};
  for (const [key, entry] of Object.entries(minuteMap)) {
    if (isPlainObject(entry) && entry.t === minute && typeof entry.n === 'number') {
      next[key] = entry;
    }
  }
  return next;
}

function quotaExceededError(bucket, device, ipKey, minute) {
  const minuteBucket = bucket.m[ipKey];
  const minuteCount =
    isPlainObject(minuteBucket) && minuteBucket.t === minute && typeof minuteBucket.n === 'number'
      ? minuteBucket.n
      : 0;
  const checks = [
    [bucket.n >= ASSISTANT_LIMITS.globalPerDay, 'global_cap'],
    [(bucket.d[device] || 0) >= ASSISTANT_LIMITS.devicePerDay, 'device_cap'],
    [(bucket.i[ipKey] || 0) >= ASSISTANT_LIMITS.ipPerDay, 'ip_cap'],
    [minuteCount >= ASSISTANT_LIMITS.ipPerMinute, 'ip_cap'],
  ];
  return checks.find(([hit]) => hit)?.[1] ?? null;
}

async function consumeAssistantQuota(env, device, ip, now) {
  const day = cairoDayKey(now);
  const ipKey = await sha12(`${day}:${ip}`);
  const minute = Math.floor(now.getTime() / 60000);
  const key = `asst:${day}`;
  const bucket = readBucket(await env.PUSH_KV.get(key));
  const cap = quotaExceededError(bucket, device, ipKey, minute);
  if (cap) return json(429, { error: cap });
  // KV remains eventually consistent under concurrent bursts (Durable Objects
  // require Workers Paid). Pruning prior minutes bounds bucket.m to active IPs
  // in the current minute (at most globalPerDay).
  const nextMinuteMap = pruneMinuteMap(bucket.m, minute);
  const prevMin = nextMinuteMap[ipKey]?.n || 0;
  bucket.n += 1;
  bucket.d[device] = (bucket.d[device] || 0) + 1;
  bucket.i[ipKey] = (bucket.i[ipKey] || 0) + 1;
  nextMinuteMap[ipKey] = { t: minute, n: prevMin + 1 };
  bucket.m = nextMinuteMap;
  await env.PUSH_KV.put(key, JSON.stringify(bucket), { expirationTtl: 60 * 60 * 48 });
  return null;
}

function buildGeminiPayload({ instruction, history, prompt }) {
  return JSON.stringify({
    systemInstruction: { parts: [{ text: instruction }] },
    contents: [
      ...history.map((t) => ({ role: t.user ? 'user' : 'model', parts: [{ text: t.text }] })),
      { role: 'user', parts: [{ text: prompt }] },
    ],
    generationConfig: { temperature: 0.2, maxOutputTokens: 1024 },
  });
}

function extractGeminiText(data) {
  const parts = data?.candidates?.[0]?.content?.parts || [];
  return parts.map((p) => p.text || '').join('').trim().slice(0, 8000);
}

async function callGemini(fetchImpl, apiKey, payload) {
  let gemini;
  try {
    gemini = await fetchImpl(
      `https://generativelanguage.googleapis.com/v1beta/models/${payload.model}:generateContent`,
      {
        method: 'POST',
        headers: { 'content-type': 'application/json', 'x-goog-api-key': apiKey },
        body: buildGeminiPayload(payload),
      },
    );
  } catch (_) {
    return json(502, { error: 'model' });
  }
  if (!gemini.ok) return json(gemini.status === 429 ? 429 : 502, { error: 'model' });
  try {
    const text = extractGeminiText(await gemini.json());
    return text ? json(200, { text }) : json(502, { error: 'empty' });
  } catch (_) {
    return json(502, { error: 'model' });
  }
}

function resolveClientIp(request, opts) {
  return opts.ip || request.headers.get('cf-connecting-ip') || '0';
}

function hasAssistantEnv(env) {
  return Boolean(env.GEMINI_API_KEY && env.PUSH_KV);
}

/**
 * @param {Request} request
 * @param {{ GEMINI_API_KEY?: string, PUSH_KV?: { get: Function, put: Function } }} env
 * @param {{ now?: Date, fetchImpl?: typeof fetch, ip?: string }} [opts]
 */
export async function handleAssistantRequest(request, env, opts = {}) {
  const auth = authorizeRequest(request);
  if (typeof auth !== 'string') return auth;

  const parsed = parseAssistantBody(await request.text());
  if (parsed.error) return parsed.error;
  if (!hasAssistantEnv(env)) return json(503, { error: 'unconfigured' });

  const limited = await consumeAssistantQuota(env, auth, resolveClientIp(request, opts), opts.now || new Date());
  if (limited) return limited;

  return callGemini(opts.fetchImpl || fetch, env.GEMINI_API_KEY, parsed.body);
}
