// Shared PII-scrubbed Sentry store helper for Cloudflare Worker modules (ADR-034).
import { fetchWithTimeout } from './firestore_rest.js';

const DEFAULT_COOLDOWN_MS = 60 * 1000;
const _cooldowns = new Map();

export function _resetWorkerSentryCooldownsForTesting() {
  _cooldowns.clear();
}

const HEX_GROUP_RE = /^[0-9a-f]{1,4}$/i;
const IPV4_TAIL_RE = /^(?:\d{1,3}\.){3}\d{1,3}$/;
const ISO_DATE_RE = /^\d{4}-\d{2}-\d{2}$/;

function isValidIpv6Groups(groups) {
  if (groups.length === 0) return true;
  const last = groups[groups.length - 1];
  const hexGroups = IPV4_TAIL_RE.test(last) ? groups.slice(0, -1) : groups;
  return hexGroups.every((g) => HEX_GROUP_RE.test(g));
}

function isValidIpv6Addr(addr) {
  if (addr.length < 3 || !addr.includes(':')) return false;
  if (addr.includes('::')) {
    const halves = addr.split('::');
    if (halves.length !== 2) return false;
    const left = halves[0] ? halves[0].split(':') : [];
    const right = halves[1] ? halves[1].split(':') : [];
    return left.length + right.length <= 7 && isValidIpv6Groups(left) && isValidIpv6Groups(right);
  }
  const groups = addr.split(':');
  const isFull = groups.length === 8 || (groups.length === 7 && IPV4_TAIL_RE.test(groups[6]));
  return isFull && isValidIpv6Groups(groups);
}

function scrubIpv6Token(candidate) {
  const addr = candidate.split('%')[0];
  if (isValidIpv6Addr(addr)) return '[REDACTED_IP]';
  // Preserve a single label separator colon (e.g. `peer:2001:db8::1` or `peer:::1`).
  if (addr.startsWith(':') && (!addr.startsWith('::') || addr.startsWith(':::'))) {
    if (isValidIpv6Addr(addr.slice(1))) return ':[REDACTED_IP]';
  }
  return candidate;
}

function scrubPhoneToken(candidate) {
  return ISO_DATE_RE.test(candidate.trim()) ? candidate : '[REDACTED_PHONE]';
}

const FCM_TOKEN_RE = /(?:^|:)APA91b[A-Za-z0-9_-]{20,}/;

function scrubTokenRun(candidate) {
  return candidate.length >= 64 || FCM_TOKEN_RE.test(candidate) ? '[REDACTED_TOKEN]' : candidate;
}

export function scrubSentryText(raw) {
  return String(raw || 'Unknown error')
    .replace(
      /-----BEGIN[ A-Z0-9_-]+PRIVATE KEY-----[\s\S]*?(?:-----END[ A-Z0-9_-]+PRIVATE KEY-----|$)/g,
      '[REDACTED_PRIVATE_KEY]',
    )
    .replace(/Bearer\s+\S+/gi, 'Bearer [REDACTED]')
    .replace(/(https?:\/\/)[^:\s/@]+(?::[^@\s/]+)?@/gi, '$1[REDACTED]@')
    .replace(/(https?:\/\/[^\s?#<>'"]+)[?#][^\s<>'")\]]*/gi, '$1')
    .replace(
      /\b(x-goog-api-key|api[_-]?key|(?:access|refresh|id)?[_-]?token|password|passwd|secret|authorization)\s*([:=])\s*(?:(?:Bearer|Basic)\s+)?(?:"[^"]*"|'[^']*'|[^\s,;'"&)}\]]+)/gi,
      '$1$2[REDACTED]',
    )
    .replace(/AIza[A-Za-z0-9_-]{35}/g, '[REDACTED_API_KEY]')
    .replace(/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g, '[REDACTED_JWT]')
    .replace(/(?<![A-Z0-9_%+.-])[A-Z0-9_%+-]+(?:\.[A-Z0-9_%+-]+)*@[A-Z0-9-]+(?:\.[A-Z0-9-]+)+/gi, '[REDACTED_EMAIL]')
    .replace(
      /(?<![0-9a-fA-F:])(?:[0-9a-fA-F]{0,4}:){2,8}(?:[0-9a-fA-F]{1,4}|(?:\d{1,3}\.){3}\d{1,3}|)(?:%[A-Za-z0-9_.-]+)?(?![0-9a-fA-F:])/g,
      scrubIpv6Token,
    )
    .replace(/\b(?:\d{1,3}\.){3}\d{1,3}\b/g, '[REDACTED_IP]')
    .replace(/[A-Za-z0-9:_-]{26,}/g, scrubTokenRun)
    .replace(/(?:\+\s*)?[\d\u0660-\u0669\u06F0-\u06F9](?:[\s().-]*[\d\u0660-\u0669\u06F0-\u06F9]){6,}/g, scrubPhoneToken)
    .slice(0, 1000);
}

function parseUrlSafe(raw) {
  if (typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  if (!trimmed) return null;
  try {
    return new URL(trimmed);
  } catch (_) {
    return null;
  }
}

function parseSentryDsn(dsn) {
  const u = parseUrlSafe(dsn);
  if (!u) return null;
  if (u.protocol !== 'https:' && u.protocol !== 'http:') return null;

  const publicKey = u.username.trim();
  const segments = u.pathname.split('/').filter(Boolean);
  const projectId = segments.pop();
  if (!publicKey || !projectId) return null;

  const basePath = segments.length > 0 ? `/${segments.join('/')}` : '';
  return {
    publicKey,
    url: `${u.protocol}//${u.host}${basePath}/api/${projectId}/store/`,
  };
}

function nonEmptyStr(value, fallback = '') {
  return typeof value === 'string' && value.trim() ? value.trim() : fallback;
}

function resolveEnvMetadata(env) {
  const safeEnv = env || {};
  const environment = nonEmptyStr(safeEnv.SENTRY_ENVIRONMENT, 'production');
  const release = nonEmptyStr(safeEnv.WORKER_RELEASE) || nonEmptyStr(safeEnv.CF_VERSION_METADATA?.id);
  return { environment, release: release || undefined };
}

function isCoolingDown(key, nowMs, cooldownMs) {
  if (cooldownMs <= 0) return false;
  const last = _cooldowns.get(key);
  if (last !== undefined && nowMs - last < cooldownMs) return true;
  _cooldowns.set(key, nowMs);
  return false;
}

function normalizeStoreOptions(levelOrOptions) {
  if (typeof levelOrOptions === 'string') {
    return { level: levelOrOptions || 'error', environment: 'production', release: '' };
  }
  const opts = levelOrOptions || {};
  return {
    level: nonEmptyStr(opts.level, 'error'),
    environment: nonEmptyStr(opts.environment, 'production'),
    release: nonEmptyStr(opts.release),
  };
}

/**
 * Parses a Sentry DSN into a legacy `/api/<projectId>/store/` POST request.
 * Accepts either a level string or `{ level, environment, release }` as the 4th argument.
 * Returns `null` when DSN is empty or malformed.
 */
export function buildSentryStoreRequest(dsn, err, section = 'push_worker', levelOrOptions = 'error') {
  const parsed = parseSentryDsn(dsn);
  if (!parsed) return null;

  const opts = normalizeStoreOptions(levelOrOptions);
  const payload = {
    message: scrubSentryText(err?.message || err),
    level: opts.level,
    platform: 'javascript',
    environment: opts.environment,
    tags: { section: section || 'push_worker' },
  };
  if (opts.release) payload.release = opts.release;

  return {
    url: parsed.url,
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'X-Sentry-Auth': `Sentry sentry_version=7, sentry_client=cf-push-worker/1.0, sentry_key=${parsed.publicKey}`,
    },
    body: JSON.stringify(payload),
  };
}

function logWorkerSentryDetail(logPrefix, level, safeDetail) {
  if (!logPrefix) return;
  const logFn = level === 'warning' ? console.warn : console.error;
  logFn(`${logPrefix}: ${safeDetail}`);
}

/**
 * Sends a cooldown-throttled, PII-scrubbed Sentry event with environment and
 * release metadata. Fail-open: never throws.
 */
export async function reportWorkerSentryEvent(env, err, section, options = {}) {
  const safeDetail = scrubSentryText(err?.message || err);
  const level = options.level || 'error';
  const req = buildSentryStoreRequest(env?.SENTRY_DSN, safeDetail, section, {
    level,
    ...resolveEnvMetadata(env),
  });
  if (!req) {
    logWorkerSentryDetail(options.logPrefix, level, safeDetail);
    return false;
  }

  const cooldownMs = typeof options.cooldownMs === 'number' ? options.cooldownMs : DEFAULT_COOLDOWN_MS;
  const nowMs = typeof options.nowMs === 'number' ? options.nowMs : Date.now();
  const key = options.key || `${section}:${level}`;
  if (isCoolingDown(key, nowMs, cooldownMs)) return false;

  logWorkerSentryDetail(options.logPrefix, level, safeDetail);
  try {
    const res = await fetchWithTimeout(options.fetchImpl || fetch, req.url, {
      method: req.method,
      headers: req.headers,
      body: req.body,
    });
    return Boolean(res?.ok);
  } catch (_) {
    return false;
  }
}
