// Pure Web-API Firestore REST and Google OAuth2 client (zero native Node dependencies).
// Compatible with both Cloudflare Workers (workerd) and Node.js 22+.

export const DEFAULT_FETCH_TIMEOUT_MS = 8000;

/**
 * Wraps fetch with an AbortSignal timeout.
 */
export async function fetchWithTimeout(fetchImpl, url, init = {}, timeoutMs = DEFAULT_FETCH_TIMEOUT_MS) {
  const controller = typeof AbortController === 'function' ? new AbortController() : null;
  const timer = controller ? setTimeout(() => controller.abort(), timeoutMs) : null;
  try {
    const opts = controller && !init.signal ? { ...init, signal: controller.signal } : init;
    return await fetchImpl(url, opts);
  } finally {
    if (timer) clearTimeout(timer);
  }
}

function _shouldRetryStatus(res) {
  const status = typeof res.status === 'number' ? res.status : (res.ok ? 200 : 500);
  return status === 429 || status >= 500;
}

/**
 * Retries transient 429, 5xx, and network/timeout errors with bounded backoff.
 */
export async function fetchWithRetry(
  fetchImpl,
  url,
  init = {},
  { maxRetries = 2, timeoutMs = DEFAULT_FETCH_TIMEOUT_MS, baseDelayMs = 50 } = {},
) {
  let lastErr;
  for (let attempt = 0; attempt <= maxRetries; attempt++) {
    try {
      const res = await fetchWithTimeout(fetchImpl, url, init, timeoutMs);
      if (!_shouldRetryStatus(res) || attempt === maxRetries) return res;
    } catch (err) {
      lastErr = err;
      if (attempt === maxRetries) throw err;
    }
    await new Promise((r) => setTimeout(r, baseDelayMs * (attempt + 1)));
  }
  throw lastErr;
}

/**
 * Converts a PEM-encoded RSA private key to a binary DER ArrayBuffer.
 * Works with PKCS#8 keys (standard for Google Cloud service accounts).
 */
export function pemToDer(pem) {
  const cleanPem = pem
    .replace(/-----BEGIN[ A-Z0-9_-]+-----/g, '')
    .replace(/-----END[ A-Z0-9_-]+-----/g, '')
    .replace(/\s+/g, '');
  const binaryString = atob(cleanPem);
  const bytes = new Uint8Array(binaryString.length);
  for (let i = 0; i < binaryString.length; i++) {
    bytes[i] = binaryString.charCodeAt(i);
  }
  return bytes.buffer;
}

/**
 * Base64URL-encodes an ArrayBuffer or Uint8Array without padding.
 */
export function base64UrlFromBytes(bytes) {
  const arr = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  let binary = '';
  for (let i = 0; i < arr.length; i++) {
    binary += String.fromCharCode(arr[i]);
  }
  return btoa(binary)
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/, '');
}

/**
 * Base64URL-encodes a UTF-8 string without padding.
 */
export function base64UrlEncode(str) {
  return base64UrlFromBytes(new TextEncoder().encode(str));
}

/**
 * Mints an OAuth2 Google Access Token using standard Web Crypto RS256 signing.
 * Stateless per-run (< 1ms execution, no isolate caching required).
 *
 * @param {object} sa Parsed Google Service Account JSON.
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation.
 * @param {number} [nowMs=Date.now()] Current timestamp in ms.
 * @returns {Promise<string>} Bearer access token.
 */
export async function mintAccessToken(sa, fetchImpl = fetch, nowMs = Date.now()) {
  const tokenUri = sa.token_uri || 'https://oauth2.googleapis.com/token';
  const nowSec = Math.floor(nowMs / 1000);
  const header = { alg: 'RS256', typ: 'JWT' };
  const payload = {
    iss: sa.client_email,
    scope: 'https://www.googleapis.com/auth/datastore https://www.googleapis.com/auth/firebase.messaging',
    aud: tokenUri,
    exp: nowSec + 3600,
    iat: nowSec,
  };

  const headerB64 = base64UrlEncode(JSON.stringify(header));
  const payloadB64 = base64UrlEncode(JSON.stringify(payload));
  const signInput = new TextEncoder().encode(`${headerB64}.${payloadB64}`);

  const derKey = pemToDer(sa.private_key);
  const cryptoKey = await crypto.subtle.importKey(
    'pkcs8',
    derKey,
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );

  const signature = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', cryptoKey, signInput);
  const sigB64 = base64UrlFromBytes(signature);
  const jwt = `${headerB64}.${payloadB64}.${sigB64}`;

  const params = new URLSearchParams();
  params.set('grant_type', 'urn:ietf:params:oauth:grant-type:jwt-bearer');
  params.set('assertion', jwt);

  const res = await fetchWithRetry(fetchImpl, tokenUri, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: params.toString(),
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Failed to mint Google OAuth token (${res.status}): ${text}`);
  }

  const json = await res.json();
  return json.access_token;
}

const _l1TokenCache = new Map();

export function _resetL1TokenCacheForTesting() {
  _l1TokenCache.clear();
}

async function _readAccessTokenFromKv(env, kvKey, nowMs, marginMs) {
  if (!env?.PUSH_KV) return null;
  try {
    const kvVal = await env.PUSH_KV.get(kvKey, { type: 'json' });
    if (kvVal?.token && typeof kvVal.expiresAt === 'number' && nowMs < kvVal.expiresAt - marginMs) {
      return kvVal;
    }
  } catch (_) {
    // Fail-open: KV read error does not block execution
  }
  return null;
}

async function _persistAccessTokenToKv(env, kvKey, payload, ctx) {
  if (!env?.PUSH_KV?.put) return;
  const putPromise = Promise.resolve()
    .then(() => env.PUSH_KV.put(kvKey, JSON.stringify(payload), { expirationTtl: 3300 }))
    .catch(() => {
      // Fail-open: KV write error does not block execution
    });
  if (typeof ctx?.waitUntil === 'function') {
    ctx.waitUntil(putPromise);
  } else {
    await putPromise;
  }
}

/**
 * Two-tier Google OAuth2 access token cache (ADR-060):
 * - L1: In-memory module cache (valid within the same isolate invocation)
 * - L2: Cloudflare Workers KV cache (PUSH_KV binding, 55 min TTL)
 * Fail-open: falls back to minting fresh token if KV errors or is absent.
 *
 * @param {object} sa Parsed Google Service Account JSON.
 * @param {object} [env=null] Cloudflare Workers env (may contain PUSH_KV).
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation.
 * @param {number} [nowMs=Date.now()] Current timestamp in ms.
 * @param {{ waitUntil?: Function }|null} [ctx=null] Optional Workers ExecutionContext for non-blocking KV writes.
 * @returns {Promise<string>} Bearer access token.
 */
export async function getCachedAccessToken(sa, env = null, fetchImpl = fetch, nowMs = Date.now(), ctx = null) {
  const marginMs = 5 * 60 * 1000; // 5 minute safety buffer
  const emailKey = sa?.client_email || 'default';

  // Check L1 cache
  const l1 = _l1TokenCache.get(emailKey);
  if (l1 && nowMs < l1.expiresAt - marginMs) {
    return l1.token;
  }

  const kvKey = `oauth_token_${emailKey}`;

  // Check L2 KV cache if available
  const kvVal = await _readAccessTokenFromKv(env, kvKey, nowMs, marginMs);
  if (kvVal) {
    _l1TokenCache.set(emailKey, { token: kvVal.token, expiresAt: kvVal.expiresAt });
    return kvVal.token;
  }

  // Mint new token
  const token = await mintAccessToken(sa, fetchImpl, nowMs);
  const expiresAt = nowMs + 3600 * 1000;
  _l1TokenCache.set(emailKey, { token, expiresAt });

  // Persist to L2 KV (55 min TTL = 3300s)
  await _persistAccessTokenToKv(env, kvKey, { token, expiresAt }, ctx);

  return token;
}

function _tryPushJsonSlice(items, rawText, start, end) {
  try {
    items.push(JSON.parse(rawText.slice(start, end)));
  } catch {}
}

function _stepJsonStreamChar(state, rawText, i) {
  const ch = rawText[i];
  if (state.inString) {
    const wasEscaped = state.escaped;
    state.escaped = !wasEscaped && ch === '\\';
    state.inString = wasEscaped || ch !== '"';
    return;
  }
  if (ch === '"') {
    state.inString = true;
    return;
  }
  if (ch === '{') {
    state.start = state.depth === 0 ? i : state.start;
    state.depth++;
    return;
  }
  if (ch !== '}' || state.depth <= 0) return;
  state.depth--;
  if (state.depth !== 0 || state.start === -1) return;
  _tryPushJsonSlice(state.items, rawText, state.start, i + 1);
  state.start = -1;
}

function _scanFirestoreStreamObjects(rawText) {
  const state = { items: [], depth: 0, inString: false, escaped: false, start: -1 };
  for (let i = 0; i < rawText.length; i++) {
    _stepJsonStreamChar(state, rawText, i);
  }
  return state.items;
}

function _parseFirestoreStreamJson(rawText) {
  try {
    const parsed = JSON.parse(rawText);
    return Array.isArray(parsed) ? parsed : [parsed];
  } catch {
    return _scanFirestoreStreamObjects(rawText);
  }
}

/**
 * Converts a JS value to a Firestore REST Value object.
 */
export function toFirestoreValue(v) {
  if (v === null || v === undefined) {
    return { nullValue: null };
  }
  if (typeof v === 'boolean') {
    return { booleanValue: v };
  }
  if (typeof v === 'number') {
    if (!Number.isFinite(v)) {
      throw new Error(`toFirestoreValue: non-finite number (${v})`);
    }
    if (Number.isInteger(v)) {
      return { integerValue: String(v) };
    }
    return { doubleValue: v };
  }
  if (typeof v === 'string') {
    return { stringValue: v };
  }
  if (v instanceof Date) {
    return { timestampValue: v.toISOString() };
  }
  if (Array.isArray(v)) {
    return { arrayValue: { values: v.map(toFirestoreValue) } };
  }
  if (typeof v === 'object') {
    return { mapValue: { fields: toFirestoreFields(v) } };
  }
  return { stringValue: String(v) };
}

/**
 * Converts a JS object to a map of Firestore REST field values.
 */
export function toFirestoreFields(obj) {
  const fields = {};
  for (const [k, v] of Object.entries(obj)) {
    if (v !== undefined) {
      fields[k] = toFirestoreValue(v);
    }
  }
  return fields;
}

/**
 * Converts a Firestore REST Value object to a native JS value.
 */
export function fromFirestoreValue(v) {
  if (!v || typeof v !== 'object') return null;
  if ('stringValue' in v) return v.stringValue;
  if ('booleanValue' in v) return v.booleanValue;
  if ('integerValue' in v) return parseInt(v.integerValue, 10);
  if ('doubleValue' in v) return v.doubleValue;
  if ('timestampValue' in v) return v.timestampValue;
  if ('nullValue' in v) return null;
  if ('arrayValue' in v) {
    return (v.arrayValue?.values || []).map(fromFirestoreValue);
  }
  if ('mapValue' in v) {
    return fromFirestoreFields(v.mapValue?.fields || {});
  }
  return null;
}

/**
 * Converts a map of Firestore REST field values to a native JS object.
 */
export function fromFirestoreFields(fields) {
  const obj = {};
  for (const [k, v] of Object.entries(fields || {})) {
    obj[k] = fromFirestoreValue(v);
  }
  return obj;
}

/**
 * Whether a content document is in the soft-delete bin (`deletedAt != null`),
 * mirroring Dart `isSoftDeleted` (handles decoded values and raw REST shapes).
 */
export function isSoftDeleted(data) {
  if (!data) return false;
  const v = data.deletedAt;
  if (v === null || v === undefined) return false;
  if (typeof v === 'object' && 'nullValue' in v) return false;
  return true;
}

/**
 * Batch-gets multiple Firestore documents in a single HTTP subrequest.
 * Consumes exactly 1 read per found document.
 *
 * @param {string} projectId Google Cloud Project ID.
 * @param {string} token Google OAuth2 Bearer token.
 * @param {string[]} docPaths Relative paths, e.g. ['settings/features', 'settings/notifications'].
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation.
 * @param {string[]|null} [maskFieldPaths=null] Optional Firestore field mask paths (e.g. ['refs']).
 * @returns {Promise<Map<string, { data: object|null, updateTime: string|null }>>} Map of docPath -> doc info.
 */
export async function batchGetDocs(projectId, token, docPaths, fetchImpl = fetch, maskFieldPaths = null) {
  const url = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents:batchGet`;
  const prefix = `projects/${projectId}/databases/(default)/documents/`;
  const documents = docPaths.map((p) => `${prefix}${p}`);
  const payload = { documents };
  if (Array.isArray(maskFieldPaths) && maskFieldPaths.length > 0) {
    payload.mask = { fieldPaths: maskFieldPaths };
  }

  const res = await fetchWithRetry(fetchImpl, url, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify(payload),
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Firestore batchGet failed (${res.status}): ${text}`);
  }

  const results = new Map();
  for (const p of docPaths) {
    results.set(p, { data: null, updateTime: null });
  }

  // Response can be a JSON array or a stream of chunked JSON objects
  const rawText = await res.text();
  const items = _parseFirestoreStreamJson(rawText);

  for (const item of items) {
    if (item.found) {
      const fullPath = item.found.name || '';
      const docIdx = fullPath.indexOf('/documents/');
      const relPath = docIdx !== -1 ? fullPath.slice(docIdx + '/documents/'.length) : (fullPath.startsWith(prefix) ? fullPath.slice(prefix.length) : fullPath);
      results.set(relPath, {
        data: fromFirestoreFields(item.found.fields),
        updateTime: item.found.updateTime || null,
      });
    }
  }

  return results;
}

function _isPatchConflict(status, text, currentUpdateTime) {
  if (status === 409 || status === 412) return true;
  return Boolean(currentUpdateTime) && status === 400 && text.includes('FAILED_PRECONDITION');
}

/**
 * Patches a Firestore document with explicit field mask and optional updateTime precondition.
 *
 * @param {string} projectId Google Cloud Project ID.
 * @param {string} token Google OAuth2 Bearer token.
 * @param {string} docPath Relative path, e.g. 'settings/notifications'.
 * @param {object} fields JS object of field values to patch.
 * @param {string[]} maskFields List of field paths to update.
 * @param {string|null} [currentUpdateTime=null] Precondition: document updateTime must match.
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation.
 * @returns {Promise<{ data: object, updateTime: string }>}
 */
export async function patchDoc(
  projectId,
  token,
  docPath,
  fields,
  maskFields,
  currentUpdateTime = null,
  fetchImpl = fetch,
) {
  const query = new URLSearchParams();
  for (const f of maskFields) {
    query.append('updateMask.fieldPaths', f);
  }
  if (currentUpdateTime) {
    query.set('currentDocument.updateTime', currentUpdateTime);
  }

  const url = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents/${docPath}?${query.toString()}`;
  const firestoreFields = toFirestoreFields(fields);

  const res = await fetchWithRetry(fetchImpl, url, {
    method: 'PATCH',
    headers: {
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({ fields: firestoreFields }),
  });

  if (!res.ok) {
    const text = await res.text();
    if (_isPatchConflict(res.status, text, currentUpdateTime)) {
      const err = new Error(`Precondition failed on ${docPath}: ${text}`);
      err.status = res.status;
      err.isConflict = true;
      throw err;
    }
    throw new Error(`Firestore patch failed on ${docPath} (${res.status}): ${text}`);
  }

  const json = await res.json();
  return {
    data: fromFirestoreFields(json.fields),
    updateTime: json.updateTime || null,
  };
}

function _appendFieldMaskParams(qs, fieldPaths) {
  if (!Array.isArray(fieldPaths)) return;
  for (const fp of fieldPaths) {
    if (typeof fp === 'string' && fp.length > 0) {
      qs.append('mask.fieldPaths', fp);
    }
  }
}

/**
 * Lists documents in a Firestore collection (e.g. 'seasons').
 *
 * @param {string} projectId Google Cloud Project ID.
 * @param {string} token Google OAuth2 Bearer token.
 * @param {string} collectionId Collection name.
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation.
 * @returns {Promise<Array<{ id: string, data: object, updateTime: string }>>}
 */
export async function listCollectionPage(
  projectId,
  token,
  collectionId,
  pageSize = 300,
  pageToken = null,
  fetchImpl = fetch,
  fieldPaths = null,
) {
  const qs = new URLSearchParams({ pageSize: String(pageSize) });
  if (pageToken) qs.set('pageToken', pageToken);
  _appendFieldMaskParams(qs, fieldPaths);
  const url = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents/${collectionId}?${qs.toString()}`;

  const res = await fetchWithRetry(fetchImpl, url, {
    method: 'GET',
    headers: {
      Authorization: `Bearer ${token}`,
    },
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Firestore listCollection failed on ${collectionId} (${res.status}): ${text}`);
  }

  const json = await res.json();
  const docs = (json.documents || []).map((d) => {
    const id = d.name.split('/').pop();
    return {
      id,
      data: fromFirestoreFields(d.fields || {}),
      updateTime: d.updateTime || null,
    };
  });
  return { docs, nextPageToken: json.nextPageToken || null };
}

function _consumeCollectionPageBudget(budget, collectionId) {
  if (!budget) return;
  if (budget.tracker && budget.tracker.count > budget.count) {
    budget.count = budget.tracker.count;
  }
  if (budget.count >= budget.max) {
    throw new Error(`Firestore listCollection aborted on ${collectionId}: subrequest budget (${budget.max}) exhausted`);
  }
  budget.count++;
}

export async function listCollection(
  projectId,
  token,
  collectionId,
  fetchImpl = fetch,
  fieldPaths = null,
  options = {},
) {
  let resolvedFieldPaths = fieldPaths;
  let resolvedOpts = options;
  if (fieldPaths && !Array.isArray(fieldPaths) && typeof fieldPaths === 'object') {
    resolvedOpts = fieldPaths;
    resolvedFieldPaths = null;
  }
  const pageSize = resolvedOpts?.pageSize ?? 300;
  const maxPages = resolvedOpts?.maxPages ?? 10;
  const budget = resolvedOpts?.subrequestBudget ?? null;
  const allDocs = [];
  let pageToken = null;
  let pages = 0;

  while (pages < maxPages) {
    _consumeCollectionPageBudget(budget, collectionId);
    const { docs, nextPageToken } = await listCollectionPage(
      projectId,
      token,
      collectionId,
      pageSize,
      pageToken,
      fetchImpl,
      resolvedFieldPaths,
    );
    allDocs.push(...docs);
    pages++;
    if (!nextPageToken || nextPageToken === pageToken) return allDocs;
    pageToken = nextPageToken;
  }
  throw new Error(`Firestore listCollection truncated on ${collectionId}: exceeded maxPages (${maxPages})`);
}

/**
 * Escapes field paths for Firestore updateMask.fieldPaths.
 * Wraps segments containing '-' or other special chars in backticks.
 * e.g. "topics.web_rem_lit-sun1_60_ar" -> "topics.`web_rem_lit-sun1_60_ar`"
 *
 * @param {string} path Field path.
 * @returns {string} Escaped field path.
 */
export function escapeFieldPath(path) {
  return path
    .split('.')
    .map((seg) =>
      /^[a-zA-Z_][a-zA-Z0-9_]*$/.test(seg)
        ? seg
        : `\`${seg.replace(/\\/g, '\\\\').replace(/`/g, '\\`')}\``,
    )
    .join('.');
}

/**
 * Commits a batch of writes atomically via Firestore REST :commit endpoint.
 *
 * @param {string} projectId Google Cloud Project ID.
 * @param {string} token Google OAuth2 Bearer token.
 * @param {Array<object>} writes Firestore Write objects.
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation.
 * @returns {Promise<{ writeResults: Array<object>, commitTime: string }>}
 */
export async function commitWrites(projectId, token, writes, fetchImpl = fetch) {
  const url = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents:commit`;

  const res = await fetchWithRetry(fetchImpl, url, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({ writes }),
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Firestore commit failed (${res.status}): ${text}`);
  }

  return await res.json();
}

export const GRPC_STATUS_OK = 0;
export const GRPC_STATUS_NOT_FOUND = 5;
export const GRPC_STATUS_FAILED_PRECONDITION = 9;

export function firestoreDocName(projectId, docPath) {
  return `projects/${projectId}/databases/(default)/documents/${docPath}`;
}

export function buildDeleteWrite(projectId, docPath, currentUpdateTime = null) {
  const write = { delete: firestoreDocName(projectId, docPath) };
  if (currentUpdateTime) write.currentDocument = { updateTime: currentUpdateTime };
  return write;
}

export function buildPatchWrite(projectId, docPath, fields, maskFields, currentUpdateTime = null) {
  const write = {
    update: { name: firestoreDocName(projectId, docPath), fields: toFirestoreFields(fields) },
    updateMask: { fieldPaths: maskFields },
  };
  if (currentUpdateTime) write.currentDocument = { updateTime: currentUpdateTime };
  return write;
}

/**
 * Applies independent writes via Firestore REST :batchWrite. Per-write errors
 * (e.g. gRPC code 9 FAILED_PRECONDITION, 5 NOT_FOUND) are reported in `status[]`.
 */
export async function batchWriteDocs(projectId, token, writes, fetchImpl = fetch) {
  const url = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents:batchWrite`;
  const res = await fetchWithRetry(fetchImpl, url, {
    method: 'POST',
    headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ writes }),
  });
  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Firestore batchWrite failed (${res.status}): ${text}`);
  }
  const json = await res.json();
  return {
    writeResults: Array.isArray(json?.writeResults) ? json.writeResults : [],
    status: Array.isArray(json?.status) ? json.status : [],
  };
}

/**
 * Runs a structured query against Firestore via :runQuery endpoint.
 *
 * @param {string} projectId Google Cloud Project ID.
 * @param {string} token Google OAuth2 Bearer token.
 * @param {object} structuredQuery Firestore StructuredQuery object.
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation.
 * @returns {Promise<Array<{ id: string, data: object, createTime: string, updateTime: string }>>}
 */
export async function queryCollection(projectId, token, structuredQuery, fetchImpl = fetch) {
  const url = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents:runQuery`;

  const res = await fetchWithRetry(fetchImpl, url, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({ structuredQuery }),
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Firestore runQuery failed (${res.status}): ${text}`);
  }

  const rawText = await res.text();
  const items = _parseFirestoreStreamJson(rawText);

  const results = [];
  for (const item of items) {
    if (item.document) {
      const fullPath = item.document.name || '';
      const id = fullPath.split('/').pop();
      results.push({
        id,
        data: fromFirestoreFields(item.document.fields || {}),
        createTime: item.document.createTime || null,
        updateTime: item.document.updateTime || null,
      });
    }
  }
  return results;
}

/**
 * Sets (creates or overwrites) a document in Firestore.
 *
 * @param {string} projectId Google Cloud Project ID.
 * @param {string} token Google OAuth2 Bearer token.
 * @param {string} docPath Relative document path.
 * @param {object} fields Document data.
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation.
 * @returns {Promise<{ data: object, updateTime: string }>}
 */
export async function setDocRest(projectId, token, docPath, fields, fetchImpl = fetch) {
  const url = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents/${docPath}`;
  const firestoreFields = toFirestoreFields(fields);

  const res = await fetchWithRetry(fetchImpl, url, {
    method: 'PATCH',
    headers: {
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({ fields: firestoreFields }),
  });

  if (!res.ok) {
    const text = await res.text();
    throw new Error(`Firestore setDoc failed on ${docPath} (${res.status}): ${text}`);
  }

  const json = await res.json();
  return {
    data: fromFirestoreFields(json.fields),
    updateTime: json.updateTime || null,
  };
}

/**
 * Deletes a Firestore document by relative path (treats 404 as idempotent).
 *
 * @param {string} projectId Google Cloud Project ID.
 * @param {string} token Google OAuth2 Bearer token.
 * @param {string} docPath Relative document path, e.g. 'contact_messages/abc'.
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation.
 * @param {string|null} [currentUpdateTime=null] Precondition: only delete if the
 *   document's updateTime still matches (a concurrent restore/edit wins).
 * @returns {Promise<{ deleted: boolean, status: number, conflict?: boolean }>}
 */
export async function deleteDocument(projectId, token, docPath, fetchImpl = fetch, currentUpdateTime = null) {
  const qs = currentUpdateTime
    ? `?${new URLSearchParams({ 'currentDocument.updateTime': currentUpdateTime }).toString()}`
    : '';
  const url = `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents/${docPath}${qs}`;

  const res = await fetchWithRetry(fetchImpl, url, {
    method: 'DELETE',
    headers: {
      Authorization: `Bearer ${token}`,
    },
  });

  if (res.status === 404) {
    return { deleted: false, status: 404 };
  }

  if (!res.ok) {
    const text = await res.text();
    // updateTime precondition mismatch: Firestore answers FAILED_PRECONDITION
    // (HTTP 400) or 409/412. The doc changed after we read it, so skip it.
    if (
      currentUpdateTime &&
      (res.status === 409 || res.status === 412 || (res.status === 400 && text.includes('FAILED_PRECONDITION')))
    ) {
      return { deleted: false, status: res.status, conflict: true };
    }
    throw new Error(`Firestore deleteDocument failed on ${docPath} (${res.status}): ${text}`);
  }

  return { deleted: true, status: res.status };
}

/**
 * Queries soft-deleted documents in [collectionId] whose `deletedAt` is at or
 * before [cutoffIso] (single-field index, oldest first, capped at [limit]).
 *
 * @param {string} projectId Google Cloud Project ID.
 * @param {string} token Google OAuth2 Bearer token.
 * @param {string} collectionId Collection name.
 * @param {string} cutoffIso ISO-8601 UTC cutoff timestamp.
 * @param {number} [limit=20] Maximum documents to return.
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation.
 * @param {string[]|null} [selectFields=null] Optional projection field paths.
 * @returns {Promise<Array<{ id: string, data: object, createTime: string, updateTime: string }>>}
 */
export async function queryExpiredSoftDeletes(
  projectId,
  token,
  collectionId,
  cutoffIso,
  limit = 20,
  fetchImpl = fetch,
  selectFields = null,
) {
  const structuredQuery = {
    from: [{ collectionId }],
    where: {
      fieldFilter: {
        field: { fieldPath: 'deletedAt' },
        op: 'LESS_THAN_OR_EQUAL',
        value: { timestampValue: cutoffIso },
      },
    },
    orderBy: [{ field: { fieldPath: 'deletedAt' }, direction: 'ASCENDING' }],
    limit,
  };
  if (Array.isArray(selectFields) && selectFields.length > 0) {
    structuredQuery.select = {
      fields: selectFields.map((fieldPath) => ({ fieldPath })),
    };
  }
  return queryCollection(projectId, token, structuredQuery, fetchImpl);
}

