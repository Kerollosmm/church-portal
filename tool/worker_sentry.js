// Shared PII-scrubbed Sentry store helper for Cloudflare Worker modules (ADR-034).
import { fetchWithTimeout } from './firestore_rest.js';

const DEFAULT_COOLDOWN_MS = 60 * 1000;
const _cooldowns = new Map();

export function _resetWorkerSentryCooldownsForTesting() {
  _cooldowns.clear();
}

export function scrubSentryText(raw) {
  return String(raw || 'Unknown error')
    .replace(
      /-----BEGIN[ A-Z0-9_-]+PRIVATE KEY-----[\s\S]*?(?:-----END[ A-Z0-9_-]+PRIVATE KEY-----|$)/g,
      '[REDACTED_PRIVATE_KEY]',
    )
    .replace(/Bearer\s+\S+/gi, 'Bearer [REDACTED]')
    .replace(/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g, '[REDACTED_JWT]')
    .replace(/(https?:\/\/)[^:\s/@]+(?::[^@\s/]+)?@/gi, '$1[REDACTED]@')
    .replace(/[A-Z0-9_%+-]+(?:\.[A-Z0-9_%+-]+)*@[A-Z0-9-]+(?:\.[A-Z0-9-]+)+/gi, '[REDACTED_EMAIL]')
    .replace(/\b(?:\d{1,3}\.){3}\d{1,3}\b/g, '[REDACTED_IP]')
    .replace(/[A-Za-z0-9:_-]{100,}/g, '[REDACTED_TOKEN]')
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
  const level = options.level || 'error';
  const cooldownMs = typeof options.cooldownMs === 'number' ? options.cooldownMs : DEFAULT_COOLDOWN_MS;
  const nowMs = typeof options.nowMs === 'number' ? options.nowMs : Date.now();
  const key = options.key || `${section}:${level}`;
  if (isCoolingDown(key, nowMs, cooldownMs)) return false;

  const safeDetail = scrubSentryText(err?.message || err);
  logWorkerSentryDetail(options.logPrefix, level, safeDetail);

  const meta = resolveEnvMetadata(env);
  const req = buildSentryStoreRequest(env?.SENTRY_DSN, safeDetail, section, { level, ...meta });
  if (!req) return false;
  try {
    await fetchWithTimeout(options.fetchImpl || fetch, req.url, {
      method: req.method,
      headers: req.headers,
      body: req.body,
    });
    return true;
  } catch (_) {
    return false;
  }
}
