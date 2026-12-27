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
import { reportWorkerSentryEvent } from './worker_sentry.js';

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
  'https://maximos-domadios-church.pages.dev',
]);

const PREVIEW_ORIGIN_RE =
  /^https:\/\/(?:maximos-domadios-church--pr-\d+-[a-z0-9-]+\.web\.app|[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.maximos-domadios-church\.pages\.dev)$/;
const TOKEN_RE = /^[A-Za-z0-9:_-]{100,400}$/;
const REM_LIST_RE =
  /^$|^web_rem_(lit|meeting|day|season)-[a-z0-9-]{1,40}(_[0-9]{8})?_(0|5|10|15|30|60|120|180|1440)_(ar|en)(,web_rem_(lit|meeting|day|season)-[a-z0-9-]{1,40}(_[0-9]{8})?_(0|5|10|15|30|60|120|180|1440)_(ar|en)){0,29}$/;

const MAX_REM_LENGTH = 2600;
const KV_TTL_SECONDS = 60 * 60 * 48;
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

function asPlainObject(value) {
  return isPlainObject(value) ? value : {};
}

function asFiniteCount(value) {
  return typeof value === 'number' && Number.isFinite(value) ? value : 0;
}

function resolveExtraOrigins(env) {
  const raw = env ? env.PUSH_QUEUE_ALLOWED_ORIGINS : null;
  if (typeof raw !== 'string') return null;
  const parts = raw.split(',').map((s) => s.trim()).filter(Boolean);
  return parts.length > 0 ? new Set(parts) : null;
}

export function isAllowedOrigin(origin, env) {
  if (typeof origin !== 'string' || !origin) return false;
  if (ALLOWED_HOSTING_ORIGINS.has(origin) || PREVIEW_ORIGIN_RE.test(origin)) {
    return true;
  }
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

function preflightResponse(origin) {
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

function toHex(bytes) {
  return [...bytes].map((b) => b.toString(16).padStart(2, '0')).join('');
}

async function sha12(text) {
  const digest = await crypto.subtle.digest('SHA-256', UTF8_ENCODER.encode(text));
  return toHex(new Uint8Array(digest).slice(0, 6));
}

function emptyBucket() {
  return { n: 0, i: {}, t: {}, m: {} };
}

function getMemQuota(day) {
  if (_memQuota && _memQuota.day === day) return _memQuota;
  _memQuota = {
    day,
    ...emptyBucket(),
    pending: emptyBucket(),
    ipAttempts: {},
    ipMinAttempts: {},
  };
  return _memQuota;
}

function isActiveMinuteEntry(entry, minute) {
  return isPlainObject(entry) && entry.t === minute && typeof entry.n === 'number';
}

function pruneMinuteMap(map, minute) {
  const next = {};
  for (const [k, v] of Object.entries(asPlainObject(map))) {
    if (isActiveMinuteEntry(v, minute)) {
      next[k] = v;
    }
  }
  return next;
}

function parseJsonOrObject(raw) {
  try {
    return typeof raw === 'string' ? JSON.parse(raw) : raw;
  } catch (_) {
    return null;
  }
}

function readKvBucket(raw) {
  if (!raw) return emptyBucket();
  const parsed = parseJsonOrObject(raw);
  if (!isPlainObject(parsed)) return emptyBucket();
  return {
    n: asFiniteCount(parsed.n),
    i: asPlainObject(parsed.i),
    t: asPlainObject(parsed.t),
    m: asPlainObject(parsed.m),
  };
}

function minuteCountFor(minuteMap, ipKey, minute) {
  const entry = minuteMap ? minuteMap[ipKey] : null;
  return isActiveMinuteEntry(entry, minute) ? entry.n : 0;
}

function countFor(map, key) {
  return map[key] || 0;
}

function mergeCountMaps(baseMap, extraMap) {
  const out = { ...asPlainObject(baseMap) };
  for (const [k, v] of Object.entries(asPlainObject(extraMap))) {
    const n = asFiniteCount(v);
    if (n > asFiniteCount(out[k])) out[k] = n;
  }
  return out;
}

function mergeMinuteMaps(baseMap, extraMap, minute) {
  const out = pruneMinuteMap(baseMap, minute);
  for (const [k, v] of Object.entries(asPlainObject(extraMap))) {
    if (!isActiveMinuteEntry(v, minute)) continue;
    const prev = minuteCountFor(out, k, minute);
    if (v.n > prev) out[k] = { t: minute, n: v.n };
  }
  return out;
}

function mergeBuckets(kvBucket, mem, scope) {
  return {
    n: Math.max(asFiniteCount(kvBucket.n), asFiniteCount(mem.n)),
    i: mergeCountMaps(kvBucket.i, mem.i),
    t: mergeCountMaps(kvBucket.t, mem.t),
    m: mergeMinuteMaps(kvBucket.m, mem.m, scope.minute),
  };
}

function bucketWithPending(merged, pending, scope) {
  const { ipKey, tokenKey, minute } = scope;
  const minCount = minuteCountFor(merged.m, ipKey, minute) + minuteCountFor(pending.m, ipKey, minute);
  return {
    n: merged.n + pending.n,
    i: { ...merged.i, [ipKey]: countFor(merged.i, ipKey) + countFor(pending.i, ipKey) },
    t: { ...merged.t, [tokenKey]: countFor(merged.t, tokenKey) + countFor(pending.t, tokenKey) },
    m: minCount > 0 ? { ...merged.m, [ipKey]: { t: minute, n: minCount } } : merged.m,
  };
}

function reservePendingQuota(mem, scope) {
  const { ipKey, tokenKey, minute } = scope;
  const p = mem.pending;
  p.m = pruneMinuteMap(p.m, minute);
  p.n += 1;
  p.i[ipKey] = countFor(p.i, ipKey) + 1;
  p.t[tokenKey] = countFor(p.t, tokenKey) + 1;
  p.m[ipKey] = { t: minute, n: minuteCountFor(p.m, ipKey, minute) + 1 };
}

function decrementCounter(map, key) {
  const next = countFor(map, key) - 1;
  if (next > 0) map[key] = next;
  else delete map[key];
}

function releasePendingQuota(mem, scope) {
  const { ipKey, tokenKey, minute } = scope;
  const p = mem.pending;
  p.n = Math.max(0, p.n - 1);
  decrementCounter(p.i, ipKey);
  decrementCounter(p.t, tokenKey);
  const entry = p.m[ipKey];
  if (isActiveMinuteEntry(entry, minute)) {
    const nextMin = entry.n - 1;
    if (nextMin > 0) p.m[ipKey] = { t: minute, n: nextMin };
    else delete p.m[ipKey];
  }
}

function checkMemAttemptLimits(mem, ipKey, minute) {
  if (minuteCountFor(mem.ipMinAttempts, ipKey, minute) >= PUSH_QUEUE_LIMITS.ipPerMinute) {
    return 'ip_cap';
  }
  if (countFor(mem.ipAttempts, ipKey) >= PUSH_QUEUE_LIMITS.ipPerDay) {
    return 'ip_cap';
  }
  return null;
}

function recordMemAttempt(mem, ipKey, minute) {
  mem.ipMinAttempts = pruneMinuteMap(mem.ipMinAttempts, minute);
  const prevMin = minuteCountFor(mem.ipMinAttempts, ipKey, minute);
  mem.ipMinAttempts[ipKey] = { t: minute, n: prevMin + 1 };
  mem.ipAttempts[ipKey] = countFor(mem.ipAttempts, ipKey) + 1;
}

function checkQuotaCaps(bucket, scope) {
  const { ipKey, tokenKey, minute } = scope;
  if (bucket.n >= PUSH_QUEUE_LIMITS.globalPerDay) return 'global_cap';
  if (countFor(bucket.i, ipKey) >= PUSH_QUEUE_LIMITS.ipPerDay) return 'ip_cap';
  if (minuteCountFor(bucket.m, ipKey, minute) >= PUSH_QUEUE_LIMITS.ipPerMinute) return 'ip_cap';
  if (countFor(bucket.t, tokenKey) >= PUSH_QUEUE_LIMITS.tokenPerDay) return 'token_cap';
  return null;
}

function isValidToken(value) {
  return typeof value === 'string' && TOKEN_RE.test(value);
}

function isValidReminderCsv(value) {
  return typeof value === 'string' && value.length <= MAX_REM_LENGTH && REM_LIST_RE.test(value);
}

function parseRawPayload(rawBody) {
  if (typeof rawBody !== 'string' || rawBody.length === 0) {
    return { error: 'invalid_json' };
  }
  if (UTF8_ENCODER.encode(rawBody).byteLength > PUSH_QUEUE_LIMITS.maxBodyBytes) {
    return { error: 'payload_too_large' };
  }
  try {
    return { parsed: JSON.parse(rawBody) };
  } catch (_) {
    return { error: 'invalid_json' };
  }
}

function hasOnlyAllowedKeys(obj) {
  return Object.keys(obj).every((key) => ALLOWED_PAYLOAD_KEYS.has(key));
}

function validatePrevToken(value) {
  if (value === undefined || value === null) return { value: null };
  if (!isValidToken(value)) return { error: 'invalid_prev_token' };
  return { value };
}

function validateWantTopics(want) {
  if (!Array.isArray(want) || want.length > 2) return false;
  return want.every((topic) => typeof topic === 'string' && FIXED_TOPIC_SET.has(topic));
}

function validateOptionalReminder(value, errorCode) {
  if (value === undefined) return { value: '' };
  if (!isValidReminderCsv(value)) return { error: errorCode };
  return { value };
}

function validateRequiredFields(parsed) {
  if (!isPlainObject(parsed)) return { error: 'invalid_payload' };
  if (!hasOnlyAllowedKeys(parsed)) return { error: 'unknown_field' };
  if (!isValidToken(parsed.token)) return { error: 'invalid_token_format' };
  if (!validateWantTopics(parsed.want)) return { error: 'invalid_want' };
  return null;
}

function validateOptionalFields(parsed) {
  const prev = validatePrevToken(parsed.prevToken);
  if (prev.error) return prev;
  const rem = validateOptionalReminder(parsed.rem, 'invalid_rem');
  if (rem.error) return rem;
  const drop = validateOptionalReminder(parsed.drop, 'invalid_drop');
  if (drop.error) return drop;
  return { prevToken: prev.value, rem: rem.value, drop: drop.value };
}

function validateParsedPayload(parsed) {
  const reqErr = validateRequiredFields(parsed);
  if (reqErr) return reqErr;
  const optional = validateOptionalFields(parsed);
  if (optional.error) return optional;

  return {
    payload: {
      token: parsed.token,
      prevToken: optional.prevToken,
      want: parsed.want,
      rem: optional.rem,
      drop: optional.drop,
    },
  };
}

/**
 * Validates the JSON payload with the same constraints previously enforced by
 * `validPushQueue()` in `firestore.rules`.
 */
export function validatePushQueuePayload(rawBody) {
  const raw = parseRawPayload(rawBody);
  if (raw.error) return raw;
  return validateParsedPayload(raw.parsed);
}

function isExecutionContext(value) {
  return Boolean(value) && typeof value.waitUntil === 'function';
}

function resolveRequestOptions(ctxOrOpts, maybeOpts) {
  if (maybeOpts) return { ctx: ctxOrOpts || null, opts: maybeOpts };
  if (isExecutionContext(ctxOrOpts)) return { ctx: ctxOrOpts, opts: {} };
  const opts = ctxOrOpts || {};
  return { ctx: opts.ctx || null, opts };
}

function scheduleKvWrite(ctx, promise) {
  if (isExecutionContext(ctx)) {
    ctx.waitUntil(promise);
    return Promise.resolve();
  }
  return promise;
}

function selectIidProbe(want) {
  if (want.length > 0) return { op: 'batchAdd', topic: want[0] };
  return { op: 'batchRemove', topic: FIXED_TOPICS[0] };
}

function classifyIidException(err) {
  const isTransient = Boolean(err && err.isTransient) || (err && err.status == null);
  const reason = err && err.message ? err.message : String(err);
  return { ok: false, permanent: !isTransient, reason };
}

async function verifyTokenWithIid(payload, accessToken, fetchImpl) {
  const { op, topic } = selectIidProbe(payload.want);
  try {
    const results = await callIidTopic(op, topic, [payload.token], accessToken, fetchImpl);
    const first = results[0];
    if (!first || !first.error) return { ok: true };
    return { ok: false, permanent: isPermanentIidError(first.error), reason: first.error };
  } catch (err) {
    return classifyIidException(err);
  }
}

function generateQueueId(nowMs) {
  const randBytes = new Uint8Array(6);
  crypto.getRandomValues(randBytes);
  return `q${nowMs}_${toHex(randBytes)}`;
}

function reportPushQueueError(env, ctx, opts = {}, { code, err, level = 'error' } = {}) {
  if (!env || !env.SENTRY_DSN) return;
  const nowMs = opts.now ? opts.now.getTime() : Date.now();
  const detail = err ? `${code}: ${err.message || err}` : code;
  scheduleKvWrite(
    ctx,
    reportWorkerSentryEvent(env, detail, 'push_queue_http', {
      level,
      key: `push_queue_http:${code}`,
      nowMs,
      fetchImpl: opts.fetchImpl || fetch,
    }),
  );
}

async function loadKvBucket(env, kvKey, ctx, opts) {
  const kv = env ? env.PUSH_KV : null;
  if (!kv || typeof kv.get !== 'function') return emptyBucket();
  try {
    return readKvBucket(await kv.get(kvKey));
  } catch (err) {
    reportPushQueueError(env, ctx, opts, { code: 'kv_get_failed', err, level: 'warning' });
    return emptyBucket();
  }
}

async function readLatestKvSilent(kv, kvKey) {
  try {
    return readKvBucket(await kv.get(kvKey));
  } catch (_) {
    return null;
  }
}

async function persistKvQuota(env, kvKey, snapshot, mem, scope, ctx, opts) {
  const kv = env ? env.PUSH_KV : null;
  if (!kv || typeof kv.put !== 'function') return;
  let toWrite = snapshot;
  if (typeof kv.get === 'function') {
    const freshKv = await readLatestKvSilent(kv, kvKey);
    if (freshKv === null) return;
    toWrite = mergeBuckets(freshKv, mergeBuckets(mem, snapshot, scope), scope);
    mem.n = toWrite.n;
    mem.i = { ...toWrite.i };
    mem.t = { ...toWrite.t };
    mem.m = { ...toWrite.m };
  }
  try {
    await kv.put(kvKey, JSON.stringify(toWrite), { expirationTtl: KV_TTL_SECONDS });
  } catch (err) {
    console.warn('[push_queue_http] PUSH_KV.put failed:', err ? err.message : err);
    reportPushQueueError(env, ctx, opts, { code: 'kv_put_failed', err, level: 'warning' });
  }
}

function checkMethodAndOrigin(request, origin, originAllowed) {
  if (request.method === 'OPTIONS') {
    return originAllowed
      ? preflightResponse(origin)
      : jsonResponse(403, { error: 'forbidden_origin' });
  }
  if (request.method !== 'POST') {
    return jsonResponse(405, { error: 'method_not_allowed' }, originAllowed ? origin : null);
  }
  if (!originAllowed) {
    return jsonResponse(403, { error: 'forbidden_origin' });
  }
  return null;
}

function parseContentLength(request) {
  const raw = request?.headers?.get?.('content-length');
  if (raw === null || raw === undefined || raw === '') return null;
  const trimmed = String(raw).trim();
  if (!/^\d+$/.test(trimmed)) return null;
  const parsed = Number.parseInt(trimmed, 10);
  return Number.isSafeInteger(parsed) ? parsed : null;
}

async function readStreamTextWithLimit(body, maxBytes) {
  const reader = body.getReader();
  const decoder = new TextDecoder('utf-8');
  let totalBytes = 0;
  let text = '';
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (!value) continue;
      const chunk = value instanceof Uint8Array ? value : new Uint8Array(value);
      totalBytes += chunk.byteLength;
      if (totalBytes > maxBytes) {
        await reader.cancel().catch(() => {});
        return { tooLarge: true };
      }
      text += decoder.decode(chunk, { stream: true });
    }
    text += decoder.decode();
    return { text };
  } finally {
    reader.releaseLock?.();
  }
}

/**
 * Reads a request body as UTF-8 text while enforcing `maxBytes` without buffering
 * unbounded payloads into Worker memory.
 */
export async function readBodyTextWithLimit(request, maxBytes) {
  const declaredLength = parseContentLength(request);
  if (declaredLength !== null && declaredLength > maxBytes) {
    return { tooLarge: true };
  }
  if (request?.body && typeof request.body.getReader === 'function') {
    return readStreamTextWithLimit(request.body, maxBytes);
  }
  const text = await request.text();
  if (UTF8_ENCODER.encode(text).byteLength > maxBytes) {
    return { tooLarge: true };
  }
  return { text };
}

async function readAndValidateBody(request, origin) {
  let bodyRead;
  try {
    bodyRead = await readBodyTextWithLimit(request, PUSH_QUEUE_LIMITS.maxBodyBytes);
  } catch (_) {
    return { response: jsonResponse(400, { error: 'invalid_json' }, origin) };
  }
  if (bodyRead.tooLarge) {
    return { response: jsonResponse(413, { error: 'payload_too_large' }, origin) };
  }
  const validated = validatePushQueuePayload(bodyRead.text);
  if (validated.error) {
    const status = validated.error === 'payload_too_large' ? 413 : 400;
    return { response: jsonResponse(status, { error: validated.error }, origin) };
  }
  return { payload: validated.payload };
}

function resolveServiceAccount(env, opts) {
  const rawSa = (env && env.FIREBASE_SERVICE_ACCOUNT) || opts.serviceAccount;
  if (!rawSa) return null;
  const parsed = parseJsonOrObject(rawSa);
  return isPlainObject(parsed) ? parsed : null;
}

async function buildQuotaScope(request, payload, opts) {
  const now = opts.now || new Date();
  const nowMs = now.getTime();
  const day = String(getUtcDayInt(now));
  const minute = Math.floor(nowMs / 60000);
  const clientIp = opts.ip || request.headers.get('cf-connecting-ip') || '0';
  const [ipKey, tokenKey] = await Promise.all([
    sha12(`${day}:ip:${clientIp}`),
    sha12(`${day}:tok:${payload.token}`),
  ]);
  return { nowMs, day, minute, kvKey: `pushq:${day}`, ipKey, tokenKey };
}

async function evaluateQuota(env, scope, ctx, opts) {
  const mem = getMemQuota(scope.day);
  const memCap = checkMemAttemptLimits(mem, scope.ipKey, scope.minute);
  if (memCap) return { cap: memCap };
  // Record attempt synchronously before any await so concurrent bursts cannot bypass per-IP limits.
  recordMemAttempt(mem, scope.ipKey, scope.minute);

  const kvBucket = await loadKvBucket(env, scope.kvKey, ctx, opts);
  const merged = mergeBuckets(kvBucket, mem, scope);
  const cap = checkQuotaCaps(bucketWithPending(merged, mem.pending, scope), scope);
  if (cap) return { cap };

  reservePendingQuota(mem, scope);
  return { mem, merged };
}

async function mintAccessToken(params) {
  const { sa, env, ctx, opts, fetchImpl, nowMs } = params;
  try {
    if (opts.mintToken) {
      return await opts.mintToken(sa, fetchImpl, nowMs);
    }
    return await getCachedAccessToken(sa, env, fetchImpl, nowMs, ctx);
  } catch (err) {
    reportPushQueueError(env, ctx, opts, { code: 'auth_unavailable', err });
    return null;
  }
}

function buildQueueDocument(payload, nowMs) {
  const doc = {
    token: payload.token,
    want: payload.want,
    rem: payload.rem,
    drop: payload.drop,
    createdAt: new Date(nowMs),
  };
  if (payload.prevToken) {
    doc.prevToken = payload.prevToken;
  }
  return doc;
}

async function enqueueDocument(params) {
  const { projectId, accessToken, payload, nowMs, fetchImpl, env, ctx, opts } = params;
  const qid = generateQueueId(nowMs);
  try {
    await setDocRest(projectId, accessToken, `push_queue/${qid}`, buildQueueDocument(payload, nowMs), fetchImpl);
    return qid;
  } catch (err) {
    reportPushQueueError(env, ctx, opts, { code: 'enqueue_failed', err });
    return null;
  }
}

function commitQuotaCounters(merged, mem, scope) {
  const { ipKey, tokenKey, minute } = scope;
  releasePendingQuota(mem, scope);
  const base = mergeBuckets(merged, mem, scope);
  const nextMinuteMap = pruneMinuteMap(base.m, minute);
  const prevMin = minuteCountFor(nextMinuteMap, ipKey, minute);
  base.n += 1;
  base.i[ipKey] = countFor(base.i, ipKey) + 1;
  base.t[tokenKey] = countFor(base.t, tokenKey) + 1;
  nextMinuteMap[ipKey] = { t: minute, n: prevMin + 1 };
  base.m = nextMinuteMap;

  mem.n = base.n;
  mem.i = { ...base.i };
  mem.t = { ...base.t };
  mem.m = { ...base.m };
  return base;
}

function resolveProjectId(env, sa) {
  return (env && env.FIREBASE_PROJECT_ID) || sa.project_id || DEFAULT_FIREBASE_PROJECT_ID;
}

function iidErrorResponse(iidCheck, origin) {
  if (iidCheck.permanent) {
    return jsonResponse(400, { error: 'invalid_token' }, origin);
  }
  return jsonResponse(503, { error: 'iid_unavailable' }, origin);
}

async function processValidatedPushQueue(params) {
  const { request, env, ctx, opts, origin, payload, sa } = params;
  const scope = await buildQuotaScope(request, payload, opts);
  const quota = await evaluateQuota(env, scope, ctx, opts);
  if (quota.cap) return jsonResponse(429, { error: quota.cap }, origin);

  let committed = false;
  try {
    const fetchImpl = opts.fetchImpl || fetch;
    const accessToken = await mintAccessToken({ sa, env, ctx, opts, fetchImpl, nowMs: scope.nowMs });
    if (!accessToken) return jsonResponse(503, { error: 'auth_unavailable' }, origin);

    const iidCheck = await verifyTokenWithIid(payload, accessToken, fetchImpl);
    if (!iidCheck.ok) {
      if (!iidCheck.permanent) {
        reportPushQueueError(env, ctx, opts, { code: 'iid_unavailable', err: iidCheck.reason });
      }
      return iidErrorResponse(iidCheck, origin);
    }

    const projectId = resolveProjectId(env, sa);
    const qid = await enqueueDocument({ projectId, accessToken, payload, nowMs: scope.nowMs, fetchImpl, env, ctx, opts });
    if (!qid) return jsonResponse(503, { error: 'enqueue_failed' }, origin);

    committed = true;
    const snapshot = commitQuotaCounters(quota.merged, quota.mem, scope);
    await scheduleKvWrite(ctx, persistKvQuota(env, scope.kvKey, snapshot, quota.mem, scope, ctx, opts));
    return jsonResponse(200, { ok: true, id: qid }, origin);
  } finally {
    if (!committed) {
      releasePendingQuota(quota.mem, scope);
    }
  }
}

/**
 * Handles `POST /push-queue` and `OPTIONS /push-queue` requests on the Cloudflare Worker.
 */
export async function handlePushQueueRequest(request, env, ctxOrOpts = {}, maybeOpts) {
  const { ctx, opts } = resolveRequestOptions(ctxOrOpts, maybeOpts);
  const origin = request.headers.get('origin') || '';
  const originAllowed = isAllowedOrigin(origin, env);

  const gateResponse = checkMethodAndOrigin(request, origin, originAllowed);
  if (gateResponse) return gateResponse;

  const bodyResult = await readAndValidateBody(request, origin);
  if (bodyResult.response) return bodyResult.response;

  const sa = resolveServiceAccount(env, opts);
  if (!sa) {
    reportPushQueueError(env, ctx, opts, { code: 'unconfigured', err: 'FIREBASE_SERVICE_ACCOUNT missing' });
    return jsonResponse(503, { error: 'unconfigured' }, origin);
  }

  return processValidatedPushQueue({
    request,
    env,
    ctx,
    opts,
    origin,
    payload: bodyResult.payload,
    sa,
  });
}
