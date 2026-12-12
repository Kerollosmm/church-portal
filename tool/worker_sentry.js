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
    .replace(/[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}/gi, '[REDACTED_EMAIL]')
    .replace(/\b(?:\d{1,3}\.){3}\d{1,3}\b/g, '[REDACTED_IP]')
    .slice(0, 1000);
}

/**
 * Parses a Sentry DSN into a legacy `/api/<projectId>/store/` POST request.
 * Returns `null` when DSN is empty or malformed.
 */
export function buildSentryStoreRequest(dsn, err, section = 'push_worker', level = 'error') {
  if (!dsn || typeof dsn !== 'string' || !dsn.trim()) return null;
  let u;
  try {
    u = new URL(dsn.trim());
  } catch (_) {
    return null;
  }
  if (u.protocol !== 'https:' && u.protocol !== 'http:') return null;

  const publicKey = (u.username || '').trim();
  const segments = u.pathname.replace(/^\/+|\/+$/g, '').split('/').filter(Boolean);
  const projectId = segments.pop() || '';
  if (!publicKey || !projectId) return null;

  const basePath = segments.length > 0 ? `/${segments.join('/')}` : '';
  const url = `${u.protocol}//${u.host}${basePath}/api/${projectId}/store/`;
  const message = scrubSentryText(err?.message || err);

  return {
    url,
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'X-Sentry-Auth': `Sentry sentry_version=7, sentry_client=cf-push-worker/1.0, sentry_key=${publicKey}`,
    },
    body: JSON.stringify({
      message,
      level: level || 'error',
      platform: 'javascript',
      tags: { section: section || 'push_worker' },
    }),
  };
}
