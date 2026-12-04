// Shared Firebase service-account & OAuth2 token bootstrap for Worker tools.
// Standard Web APIs only (compatible with Cloudflare Workers and Node.js 22+).

import { getCachedAccessToken } from './firestore_rest.js';

function readRawServiceAccount(env, options) {
  const direct = env?.FIREBASE_SERVICE_ACCOUNT || options?.serviceAccount;
  if (direct) return direct;
  if (typeof process !== 'undefined' && process.env) {
    return process.env.FIREBASE_SERVICE_ACCOUNT;
  }
  return undefined;
}

function parseServiceAccount(rawSa) {
  return typeof rawSa === 'string' ? JSON.parse(rawSa) : rawSa;
}

/**
 * Resolves the Firebase service account, project ID, and OAuth2 Bearer token.
 *
 * @param {object} env Worker environment / secrets.
 * @param {object} [options={}] Optional overrides (`serviceAccount`, `mintToken`).
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation.
 * @param {number} [nowMs=Date.now()] Current epoch milliseconds.
 * @returns {Promise<{ sa: object, projectId: string, token: string }>}
 */
export async function resolveFirebaseAuth(
  env,
  options = {},
  fetchImpl = fetch,
  nowMs = Date.now(),
) {
  const rawSa = readRawServiceAccount(env, options);
  if (!rawSa) {
    throw new Error('FIREBASE_SERVICE_ACCOUNT is required');
  }

  const sa = parseServiceAccount(rawSa);
  const projectId = env?.FIREBASE_PROJECT_ID || sa.project_id || 'asafra-church-portal';
  const mintToken = options?.mintToken;
  const token = mintToken
    ? await mintToken(sa, fetchImpl, nowMs)
    : await getCachedAccessToken(sa, env, fetchImpl, nowMs);

  return { sa, projectId, token };
}
