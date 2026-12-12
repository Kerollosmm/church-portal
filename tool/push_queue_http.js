// Cloudflare Worker HTTP endpoint for Web Push subscription ingestion (POST /push-queue).
// Replaces direct unauthenticated client writes to Firestore push_queue / meta/push_rate /
// push_rate_tokens with server-side CORS checks, schema validation, per-IP throttling
// (in-memory isolate + PUSH_KV), and Google IID token validation before quota consumption.

import {
  getCachedAccessToken,
  setDocRest,
} from './firestore_rest.js';
import {
  FIXED_TOPICS,
  callIidTopic,
  getUtcDayInt,
  isPermanentIidError,
} from './push_queue.js';

export const DEFAULT_FIREBASE_PROJECT_ID = 'asafra-church-portal';

export const PUSH_QUEUE_LIMITS = {
  maxBodyBytes: 16 * 1024,
  /** Shared with POST /assistant on Workers Free (1,000 KV writes/day). */
  globalPerDay: 400,
  ipPerDay: 30,
  ipPerMinute: 10,
  tokenPerDay: 20,
};

const ALLOWED_HOSTING_ORIGINS = new Set([
  'https://maximos-domadios-church.web.app',
  'https://maximos-domadios-church.firebaseapp.com',
  'https://asafra-church-portal.web.app',
]);

const PREVIEW_ORIGIN_RE = /^https:\/\/maximos-domadios-church--pr-\d+-[a-z0-9-]+\.web\.app$/;
const TOKEN_RE = /^[A-Za-z0-9:_-]{100,400}$/;
const REM_LIST_RE =
  /^$|^web_rem_(lit|meeting|day|season)-[a-z0-9-]{1,40}(_[0-9]{8})?_(0|5|10|15|30|60|120|180|1440)_(ar|en)(,web_rem_(lit|meeting|day|season)-[a-z0-9-]{1,40}(_[0-9]{8})?_(0|5|10|15|30|60|120|180|1440)_(ar|en)){0,29}$/;

const FIXED_TOPIC_SET = new Set(FIXED_TOPICS);
const ALLOWED_PAYLOAD_KEYS = new Set(['token', 'prevToken', 'want', 'rem', 'drop']);
const UTF8_ENCODER = new TextEncoder();

// Isolate-local rate-limit state (protects against bursts and invalid-token floods
// without spending Cloudflare Workers Free KV write quota).
let _memQuota = null;

export function _resetPushQueueHttpStateForTesting() {
  _memQuota = null;
}

function isPlainObject(value) {
  return Boolean(value) && typeof value === 'object' && !Array.isArray(value);
}

function resolveExtraOrigins(env) {
  if (typeof env?.PUSH_QUEUE_ALLOWED_ORIGINS !== 'string') return null;
  const set = new Set();
  for (const part of env.PUSH_QUEUE_ALLOWED_ORIGINS.split(',')) {
    const trimmed = part.trim();
    if (trimmed) set.add(trimmed);
  }
  return set.size > 0 ? set : null;
}

export function isAllowedOrigin(origin, env) {
  if (typeof origin !== 'string' || !origin) return false;
  if (ALLOWED_HOSTING_ORIGINS.has(origin)) return true;
  if (PREVIEW_ORIGIN_RE.test(origin)) return true;
  const extra = resolveExtraOrigins(env);
  return Boolean(extra && extra.has(origin));
}

function corsHeaders(origin) {
  const headers = {
    'cache-control': 'no-store',
    vary: 'Origin',
  };
  if (origin) {
    headers['access-control-allow-origin'] = origin;
  }
  return headers;
}

function jsonResponse(status, body, origin = null) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      ...corsHeaders(origin),
    },
  });
}

async function sha12(text) {
  const digest = await crypto.subtle.digest('SHA-256', UTF8_ENCODER.encode(text));
  return [...new Uint8Array(digest)]
    .slice(0, 6)
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

function getMemQuota(day) {
  if (_memQuota && _memQuota.day === day) return _memQuota;
  _memQuota = {
    day,
    n: 0,
    i: {},
    t: {},
    m: {},
    ipAttempts: {},
    ipMinAttempts: {},
  };
  return _memQuota;
}

function pruneMinuteMap(map, minute) {
  const next = {};
  for (const [k, v] of Object.entries(map || {})) {
    if (isPlainObject(v) && v.t === minute && typeof v.n === 'number') {
      next[k] = v;
    }
  }
  return next;
}

function readKvBucket(raw) {
  const empty = { n: 0, i: {}, t: {}, m: {} };
  if (!raw) return empty;
  try {
    const parsed = typeof raw === 'string' ? JSON.parse(raw) : raw;
    if (!isPlainObject(parsed)) return empty;
    return {
      n: typeof parsed.n === 'number' && Number.isFinite(parsed.n) ? parsed.n : 0,
      i: isPlainObject(parsed.i) ? parsed.i : {},
      t: isPlainObject(parsed.t) ? parsed.t : {},
      m: isPlainObject(parsed.m) ? parsed.m : {},
    };
  } catch (_) {
    return empty;
  }
}

function minuteCountFor(minuteMap, ipKey, minute) {
  const entry = minuteMap?.[ipKey];
  if (isPlainObject(entry) && entry.t === minute && typeof entry.n === 'number') {
    return entry.n;
  }
  return 0;
}

function mergeBuckets(kvBucket, mem, ipKey, tokenKey, minute) {
  const merged = {
    n: Math.max(kvBucket.n, mem.n),
    i: { ...kvBucket.i },
    t: { ...kvBucket.t },
    m: { ...kvBucket.m },
  };
  const memIp = mem.i[ipKey] || 0;
  if (memIp > (merged.i[ipKey] || 0)) merged.i[ipKey] = memIp;
  const memTok = mem.t[tokenKey] || 0;
  if (memTok > (merged.t[tokenKey] || 0)) merged.t[tokenKey] = memTok;
  const memMin = minuteCountFor(mem.m, ipKey, minute);
  const kvMin = minuteCountFor(merged.m, ipKey, minute);
  if (memMin > kvMin) merged.m[ipKey] = { t: minute, n: memMin };
  return merged;
}

function checkMemAttemptLimits(mem, ipKey, minute) {
  const minAttempts = minuteCountFor(mem.ipMinAttempts, ipKey, minute);
  if (minAttempts >= PUSH_QUEUE_LIMITS.ipPerMinute) return 'ip_cap';
  if ((mem.ipAttempts[ipKey] || 0) >= PUSH_QUEUE_LIMITS.ipPerDay) return 'ip_cap';
  return null;
}

function recordMemAttempt(mem, ipKey, minute) {
  mem.ipMinAttempts = pruneMinuteMap(mem.ipMinAttempts, minute);
  const prevMin = mem.ipMinAttempts[ipKey]?.n || 0;
  mem.ipMinAttempts[ipKey] = { t: minute, n: prevMin + 1 };
  mem.ipAttempts[ipKey] = (mem.ipAttempts[ipKey] || 0) + 1;
}

function checkQuotaCaps(bucket, ipKey, tokenKey, minute) {
  if (bucket.n >= PUSH_QUEUE_LIMITS.globalPerDay) return 'global_cap';
  if ((bucket.i[ipKey] || 0) >= PUSH_QUEUE_LIMITS.ipPerDay) return 'ip_cap';
  if (minuteCountFor(bucket.m, ipKey, minute) >= PUSH_QUEUE_LIMITS.ipPerMinute) return 'ip_cap';
  if ((bucket.t[tokenKey] || 0) >= PUSH_QUEUE_LIMITS.tokenPerDay) return 'token_cap';
  return null;
}

/**
 * Validates the JSON payload with the same constraints previously enforced by
 * `validPushQueue()` in `firestore.rules`.
 */
export function validatePushQueuePayload(rawBody) {
  if (typeof rawBody !== 'string' || rawBody.length === 0) {
    return { error: 'invalid_json' };
  }
  if (UTF8_ENCODER.encode(rawBody).byteLength > PUSH_QUEUE_LIMITS.maxBodyBytes) {
    return { error: 'payload_too_large' };
  }

  let parsed;
  try {
    parsed = JSON.parse(rawBody);
  } catch (_) {
    return { error: 'invalid_json' };
  }
  if (!isPlainObject(parsed)) {
    return { error: 'invalid_payload' };
  }

  for (const key of Object.keys(parsed)) {
    if (!ALLOWED_PAYLOAD_KEYS.has(key)) {
      return { error: 'unknown_field' };
    }
  }

  if (typeof parsed.token !== 'string' || !TOKEN_RE.test(parsed.token)) {
    return { error: 'invalid_token_format' };
  }

  let prevToken = null;
  if (parsed.prevToken !== undefined && parsed.prevToken !== null) {
    if (typeof parsed.prevToken !== 'string' || !TOKEN_RE.test(parsed.prevToken)) {
      return { error: 'invalid_prev_token' };
    }
    prevToken = parsed.prevToken;
  }

  if (!Array.isArray(parsed.want) || parsed.want.length > 2) {
    return { error: 'invalid_want' };
  }
  for (const topic of parsed.want) {
    if (typeof topic !== 'string' || !FIXED_TOPIC_SET.has(topic)) {
      return { error: 'invalid_want' };
    }
  }

  let rem = '';
  if (parsed.rem !== undefined) {
    if (typeof parsed.rem !== 'string' || parsed.rem.length > 2600 || !REM_LIST_RE.test(parsed.rem)) {
      return { error: 'invalid_rem' };
    }
    rem = parsed.rem;
  }

  let drop = '';
  if (parsed.drop !== undefined) {
    if (typeof parsed.drop !== 'string' || parsed.drop.length > 2600 || !REM_LIST_RE.test(parsed.drop)) {
      return { error: 'invalid_drop' };
    }
    drop = parsed.drop;
  }

  return {
    payload: {
      token: parsed.token,
      prevToken,
      want: parsed.want,
      rem,
      drop,
    },
  };
}

function resolveRequestOptions(ctxOrOpts, maybeOpts) {
  if (maybeOpts) return { ctx: ctxOrOpts || null, opts: maybeOpts };
  if (ctxOrOpts && typeof ctxOrOpts.waitUntil === 'function') {
    return { ctx: ctxOrOpts, opts: {} };
  }
  return { ctx: ctxOrOpts?.ctx || null, opts: ctxOrOpts || {} };
}

function scheduleKvWrite(ctx, promise) {
  if (ctx && typeof ctx.waitUntil === 'function') {
    ctx.waitUntil(promise);
    return Promise.resolve();
  }
  return promise;
}

async function verifyTokenWithIid(payload, accessToken, fetchImpl) {
  const op = payload.want.length > 0 ? 'batchAdd' : 'batchRemove';
  const topic = payload.want.length > 0 ? payload.want[0] : FIXED_TOPICS[0];

  try {
    const results = await callIidTopic(op, topic, [payload.token], accessToken, fetchImpl);
    const err = results[0]?.error;
    if (!err) return { ok: true };
    return { ok: false, permanent: isPermanentIidError(err), reason: err };
  } catch (err) {
    const isTransient = Boolean(err?.isTransient) || err?.status == null;
    return { ok: false, permanent: !isTransient, reason: err?.message || String(err) };
  }
}

function generateQueueId(nowMs) {
  const randBytes = new Uint8Array(6);
  crypto.getRandomValues(randBytes);
  const suffix = [...randBytes].map((b) => b.toString(16).padStart(2, '0')).join('');
  return `q${nowMs}_${suffix}`;
}

async function persistKvQuota(env, kvKey, bucket) {
  try {
    if (!env?.PUSH_KV?.put) return;
    await env.PUSH_KV.put(kvKey, JSON.stringify(bucket), { expirationTtl: 60 * 60 * 48 });
  } catch (err) {
    console.warn('[push_queue_http] PUSH_KV.put failed:', err?.message || err);
  }
}

/**
 * Handles `POST /push-queue` and `OPTIONS /push-queue` requests on the Cloudflare Worker.
 */
export async function handlePushQueueRequest(request, env, ctxOrOpts = {}, maybeOpts) {
  const { ctx, opts } = resolveRequestOptions(ctxOrOpts, maybeOpts);
  const origin = request.headers.get('origin') || '';
  const originAllowed = isAllowedOrigin(origin, env);

  if (request.method === 'OPTIONS') {
    if (!originAllowed) {
      return jsonResponse(403, { error: 'forbidden_origin' });
    }
    return new Response(null, {
      status: 204,
      headers: {
        ...corsHeaders(origin),
        'access-control-allow-methods': 'POST, OPTIONS',
        'access-control-allow-headers': 'Content-Type',
        'access-control-max-age': '86400',
      },
    });
  }

  if (request.method !== 'POST') {
    return jsonResponse(405, { error: 'method_not_allowed' }, originAllowed ? origin : null);
  }

  if (!originAllowed) {
    return jsonResponse(403, { error: 'forbidden_origin' });
  }

  let rawBody;
  try {
    rawBody = await request.text();
  } catch (_) {
    return jsonResponse(400, { error: 'invalid_json' }, origin);
  }

  const validated = validatePushQueuePayload(rawBody);
  if (validated.error) {
    const status = validated.error === 'payload_too_large' ? 413 : 400;
    return jsonResponse(status, { error: validated.error }, origin);
  }
  const { payload } = validated;

  let rawSa = env?.FIREBASE_SERVICE_ACCOUNT || opts.serviceAccount;
  if (!rawSa) {
    return jsonResponse(503, { error: 'unconfigured' }, origin);
  }
  let sa;
  try {
    sa = typeof rawSa === 'string' ? JSON.parse(rawSa) : rawSa;
  } catch (_) {
    return jsonResponse(503, { error: 'unconfigured' }, origin);
  }

  const now = opts.now || new Date();
  const nowMs = now.getTime();
  const day = String(getUtcDayInt(now));
  const minute = Math.floor(nowMs / 60000);
  const clientIp = opts.ip || request.headers.get('cf-connecting-ip') || '0';
  const [ipKey, tokenKey] = await Promise.all([
    sha12(`${day}:ip:${clientIp}`),
    sha12(`${day}:tok:${payload.token}`),
  ]);

  // 1. In-memory isolate IP rate-limit check (0 KV reads/writes, 0 IID calls).
  const mem = getMemQuota(day);
  const memCap = checkMemAttemptLimits(mem, ipKey, minute);
  if (memCap) {
    return jsonResponse(429, { error: memCap }, origin);
  }

  // 2. Read-only KV quota check before calling IID (0 KV writes).
  const kvKey = `pushq:${day}`;
  let kvBucket = { n: 0, i: {}, t: {}, m: {} };
  if (env?.PUSH_KV?.get) {
    try {
      const stored = await env.PUSH_KV.get(kvKey);
      kvBucket = readKvBucket(stored);
    } catch (_) {
      // Fall back to in-memory isolate bucket on KV read failure.
    }
  }
  const merged = mergeBuckets(kvBucket, mem, ipKey, tokenKey, minute);
  const cap = checkQuotaCaps(merged, ipKey, tokenKey, minute);
  if (cap) {
    return jsonResponse(429, { error: cap }, origin);
  }

  // Record this IP attempt in-memory before hitting IID so repeated fabricated-token
  // probes are throttled in-memory without ever spending KV writes.
  recordMemAttempt(mem, ipKey, minute);

  const fetchImpl = opts.fetchImpl || fetch;
  const projectId = env?.FIREBASE_PROJECT_ID || sa.project_id || DEFAULT_FIREBASE_PROJECT_ID;

  let accessToken;
  try {
    if (opts.mintToken) {
      accessToken = await opts.mintToken(sa, fetchImpl, nowMs);
    } else {
      accessToken = await getCachedAccessToken(sa, env, fetchImpl, nowMs, ctx);
    }
  } catch (_) {
    return jsonResponse(503, { error: 'auth_unavailable' }, origin);
  }

  // 3. Validate the FCM registration token against Google IID BEFORE consuming global
  //    daily quota or writing to Firestore.
  const iidCheck = await verifyTokenWithIid(payload, accessToken, fetchImpl);
  if (!iidCheck.ok) {
    if (iidCheck.permanent) {
      return jsonResponse(400, { error: 'invalid_token' }, origin);
    }
    return jsonResponse(503, { error: 'iid_unavailable' }, origin);
  }

  // 4. Enqueue into Firestore push_queue/{id} using the Worker service account.
  const qid = generateQueueId(nowMs);
  const queueDoc = {
    token: payload.token,
    ...(payload.prevToken ? { prevToken: payload.prevToken } : {}),
    want: payload.want,
    rem: payload.rem,
    drop: payload.drop,
    createdAt: new Date(nowMs),
  };

  try {
    await setDocRest(projectId, accessToken, `push_queue/${qid}`, queueDoc, fetchImpl);
  } catch (_) {
    return jsonResponse(503, { error: 'enqueue_failed' }, origin);
  }

  // 5. Commit daily/minute quota counters only after IID validation + enqueue succeed.
  const nextMinuteMap = pruneMinuteMap(merged.m, minute);
  const prevMin = nextMinuteMap[ipKey]?.n || 0;
  merged.n += 1;
  merged.i[ipKey] = (merged.i[ipKey] || 0) + 1;
  merged.t[tokenKey] = (merged.t[tokenKey] || 0) + 1;
  nextMinuteMap[ipKey] = { t: minute, n: prevMin + 1 };
  merged.m = nextMinuteMap;

  mem.n = merged.n;
  mem.i[ipKey] = merged.i[ipKey];
  mem.t[tokenKey] = merged.t[tokenKey];
  mem.m = { ...merged.m };

  await scheduleKvWrite(ctx, persistKvQuota(env, kvKey, merged));
  return jsonResponse(200, { ok: true, id: qid }, origin);
}
