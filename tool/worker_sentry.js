// Shared PII-scrubbed Sentry store helper for Cloudflare Worker modules (ADR-034).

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

/**
 * Parses a Sentry DSN into a legacy `/api/<projectId>/store/` POST request.
 * Returns `null` when DSN is empty or malformed.
 */
export function buildSentryStoreRequest(dsn, err, section = 'push_worker', level = 'error') {
  const parsed = parseSentryDsn(dsn);
  if (!parsed) return null;

  const message = scrubSentryText(err?.message || err);

  return {
    url: parsed.url,
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'X-Sentry-Auth': `Sentry sentry_version=7, sentry_client=cf-push-worker/1.0, sentry_key=${parsed.publicKey}`,
    },
    body: JSON.stringify({
      message,
      level: level || 'error',
      platform: 'javascript',
      tags: { section: section || 'push_worker' },
    }),
  };
}
