// Cloudflare Worker cron-only Queue Drain (ADR-060).
// Triggered every 15 minutes at minutes 7, 22, 37, 52 (7,22,37,52 * * * *).
// Drains push_queue, calls Google IID REST for topic subscriptions,
// and acts as the SOLE WRITER of meta/push_topics.

import {
  batchGetDocs,
  commitWrites,
  fetchWithTimeout,
  getCachedAccessToken,
  patchDoc,
  queryCollection,
  setDocRest,
  toFirestoreFields,
} from './firestore_rest.js';
import { getCairoParts } from './push_reminders.js';

export const QUEUE_QUERY_LIMIT = 60;
export const MAX_IID_CALLS_PER_RUN = 20;
export const MAX_RETRY_COUNT = 30;
export const POISON_AGE_MS = 7 * 24 * 60 * 60 * 1000; // 7 days
export const MAX_PUSH_TOPICS = 500;

export const FIXED_TOPICS = [
  'web_announcements_ar',
  'web_announcements_en',
  'web_seasons_ar',
  'web_seasons_en',
];

const FIXED_TOPIC_SET = new Set(FIXED_TOPICS);

const REMINDER_TOPIC_RE =
  /^web_rem_((?:lit|meeting|day|season)-[a-z0-9-]{1,40})(?:_(\d{8}))?_(0|5|10|15|30|60|120|180|1440)_(ar|en)$/;

export function getUtcDayInt(d = new Date()) {
  return d.getUTCFullYear() * 10000 + (d.getUTCMonth() + 1) * 100 + d.getUTCDate();
}

export function getCairoDayStr(d = new Date()) {
  const cp = getCairoParts(d);
  return `${cp.year}${String(cp.month).padStart(2, '0')}${String(cp.day).padStart(2, '0')}`;
}

export function parseReminderTopic(topic) {
  if (!topic || typeof topic !== 'string') return null;
  const m = topic.match(REMINDER_TOPIC_RE);
  if (!m) return null;
  return {
    eventKey: m[1],
    yyyymmdd: m[2] || null,
    lead: Number.parseInt(m[3], 10),
    lang: m[4],
  };
}

function addTrimmedKey(set, value) {
  if (typeof value !== 'string') return;
  const trimmed = value.trim();
  if (trimmed) set.add(trimmed);
}

export function extractActiveEventKeys(pushPlanDoc) {
  const activeEventKeys = new Set();
  if (!pushPlanDoc || typeof pushPlanDoc !== 'object') {
    return { hasPlan: false, activeEventKeys };
  }
  const keys = Array.isArray(pushPlanDoc.activeEventKeys) ? pushPlanDoc.activeEventKeys : [];
  for (const k of keys) {
    addTrimmedKey(activeEventKeys, k);
  }
  const plan = Array.isArray(pushPlanDoc.reminderPlan) ? pushPlanDoc.reminderPlan : [];
  for (const item of plan) {
    addTrimmedKey(activeEventKeys, item?.tKey);
  }
  return {
    hasPlan: activeEventKeys.size > 0,
    activeEventKeys,
  };
}

export function isAllowedReminderTopic(topic, { activeEventKeys, hasPlan, todayCairoStr }) {
  const parsed = parseReminderTopic(topic);
  if (!parsed) return false;
  if (parsed.yyyymmdd && todayCairoStr && parsed.yyyymmdd < todayCairoStr) {
    return false;
  }
  if (hasPlan && (!activeEventKeys || !activeEventKeys.has(parsed.eventKey))) {
    return false;
  }
  return true;
}

function classifyActiveTopic(topic, enabled, opts) {
  if (!enabled) return null;
  if (FIXED_TOPIC_SET.has(topic)) return { kind: 'fixed', topic };
  if (!isAllowedReminderTopic(topic, opts)) return null;
  const parsed = parseReminderTopic(topic);
  return { kind: 'reminder', topic, yyyymmdd: parsed.yyyymmdd };
}

function compareReminderEntries(a, b) {
  if (!a.yyyymmdd && b.yyyymmdd) return -1;
  if (a.yyyymmdd && !b.yyyymmdd) return 1;
  if (a.yyyymmdd && b.yyyymmdd && a.yyyymmdd !== b.yyyymmdd) {
    return a.yyyymmdd < b.yyyymmdd ? -1 : 1;
  }
  if (a.topic < b.topic) return -1;
  if (a.topic > b.topic) return 1;
  return 0;
}

export function prunePushTopics(
  topics,
  { activeEventKeys, hasPlan, todayCairoStr, maxTopics = MAX_PUSH_TOPICS } = {},
) {
  const opts = { activeEventKeys, hasPlan, todayCairoStr };
  const classified = Object.entries(topics || {})
    .map(([topic, enabled]) => classifyActiveTopic(topic, enabled, opts))
    .filter(Boolean);

  const keptFixed = classified.filter((e) => e.kind === 'fixed').map((e) => e.topic);
  const keptReminders = classified
    .filter((e) => e.kind === 'reminder')
    .sort(compareReminderEntries);

  const limit = Math.max(0, maxTopics);
  const selected = [
    ...keptFixed.slice(0, limit),
    ...keptReminders.slice(0, Math.max(0, limit - keptFixed.length)).map((r) => r.topic),
  ];
  return Object.fromEntries(selected.map((t) => [t, true]));
}

/**
 * Executes Google IID batch topic subscription / unsubscription.
 *
 * @param {string} op 'batchAdd' or 'batchRemove'
 * @param {string} topic Topic name without '/topics/' prefix
 * @param {string[]} tokens Registration tokens
 * @param {string} accessToken Bearer access token
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation
 * @returns {Promise<Array<{ error?: string }>>} Array of per-token results
 */
export async function callIidTopic(op, topic, tokens, accessToken, fetchImpl = fetch) {
  if (!tokens || tokens.length === 0) return [];
  const url = `https://iid.googleapis.com/iid/v1:${op}`;

  const res = await fetchWithTimeout(fetchImpl, url, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${accessToken}`,
      access_token_auth: 'true',
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      to: `/topics/${topic}`,
      registration_tokens: tokens,
    }),
  });

  if (!res.ok) {
    const text = await res.text();
    const isTransient = res.status >= 500 || res.status === 429;
    const err = new Error(`IID ${op} failed on ${topic} (${res.status}): ${text}`);
    err.status = res.status;
    err.isTransient = isTransient;
    throw err;
  }

  const json = await res.json().catch(() => ({}));
  return json.results || tokens.map(() => ({}));
}

/**
 * Checks if an IID error string represents a permanent token error.
 */
export function isPermanentIidError(errStr) {
  if (!errStr || typeof errStr !== 'string') return false;
  const s = errStr.toUpperCase();
  return (
    s.includes('INVALID_ARGUMENT') ||
    s.includes('INVALID_REGISTRATION_TOKEN') ||
    s.includes('NOT_REGISTERED') ||
    s.includes('BAD_REQUEST')
  );
}

function _creditSucceededOp(state, tok) {
  state.succeededOps.set(tok, (state.succeededOps.get(tok) || 0) + 1);
}

/**
 * Permanent failure on a rotated-out prevToken finishes cleanup: the old token is
 * unregistered/invalid, so further unsubscribes are unnecessary. Credit the owner once.
 */
function _finishDeadPrevToken(state, tok, prevTokenOwner) {
  const already = state.permanentFailed.has(tok);
  state.permanentFailed.add(tok);
  const owner = prevTokenOwner?.get(tok);
  if (owner && !already) _creditSucceededOp(state, owner);
}

function _recordIidError(state, topic, tok, err, prevTokenOwner) {
  if (isPermanentIidError(err)) {
    if (prevTokenOwner?.has(tok)) {
      _finishDeadPrevToken(state, tok, prevTokenOwner);
      return;
    }
    state.permanentFailed.add(tok);
    return;
  }
  state.failedTransient.add(tok);
  if (FIXED_TOPIC_SET.has(topic)) state.fixedOrPrevPending.add(tok);
}

function _recordIidSuccess(state, op, topic, tok, prevTokenOwner) {
  const owner = prevTokenOwner?.get(tok);
  // prevToken cleanup successes credit the owning queue item so rotation checkpoints.
  if (owner) {
    _creditSucceededOp(state, owner);
    _addToSetMap(state.succeededPrevCleanup, tok, topic);
    return;
  }
  _creditSucceededOp(state, tok);
  if (op === 'batchAdd') {
    state.existingTopics[topic] = true;
    if (parseReminderTopic(topic)) _addToSetMap(state.succeededRem, tok, topic);
    return;
  }
  if (op === 'batchRemove' && parseReminderTopic(topic)) {
    _addToSetMap(state.succeededDrop, tok, topic);
  }
}

function _addToSetMap(map, key, val) {
  if (!map.has(key)) map.set(key, new Set());
  map.get(key).add(val);
}

function _processIidResults(state, op, topic, tokens, results, prevTokenOwner) {
  for (let i = 0; i < tokens.length; i++) {
    const err = results[i]?.error;
    if (err) {
      state.lastIidError = `${op}:${topic}:${err}`;
      _recordIidError(state, topic, tokens[i], err, prevTokenOwner);
    } else {
      _recordIidSuccess(state, op, topic, tokens[i], prevTokenOwner);
    }
  }
}

/** Abort / network errors have no HTTP status — treat as transient so subscriptions are retried. */
function _isTransientIidThrown(err) {
  return Boolean(err?.isTransient) || err?.status == null;
}

async function _runSingleIidOp(state, entry, token, fetchImpl, prevTokenOwner) {
  const { op, topic, tokens } = entry;
  state.iidCallCount++;
  try {
    const results = await callIidTopic(op, topic, tokens, token, fetchImpl);
    _processIidResults(state, op, topic, tokens, results, prevTokenOwner);
  } catch (err) {
    state.lastIidError = `${op}:${topic}:${err.message || String(err)}`;
    for (const t of tokens) {
      if (_isTransientIidThrown(err)) _recordIidError(state, topic, t, 'transient', prevTokenOwner);
      else if (prevTokenOwner?.has(t)) _finishDeadPrevToken(state, t, prevTokenOwner);
      else state.permanentFailed.add(t);
    }
  }
}

async function _executeIidOps(allOps, existingTopics, token, fetchImpl, prevTokenOwner = new Map()) {
  const state = {
    iidCallCount: 0,
    lastIidError: null,
    existingTopics,
    failedTransient: new Set(),
    permanentFailed: new Set(),
    succeededRem: new Map(),
    succeededDrop: new Map(),
    succeededPrevCleanup: new Map(),
    succeededOps: new Map(),
    fixedOrPrevPending: new Set(),
  };

  for (const entry of allOps) {
    // Skip tokens already known dead (e.g. NOT_REGISTERED prevToken) — no further IID spend.
    const tokens = entry.tokens.filter((t) => !state.permanentFailed.has(t));
    if (tokens.length === 0) continue;
    if (state.iidCallCount >= MAX_IID_CALLS_PER_RUN) {
      for (const t of tokens) _recordIidError(state, entry.topic, t, 'cap_rollover', prevTokenOwner);
      continue;
    }
    await _runSingleIidOp(state, { ...entry, tokens }, token, fetchImpl, prevTokenOwner);
  }
  return state;
}

function _remainingPrevCleanup(meta, iidState) {
  const remaining = new Map();
  for (const [pt, planned] of meta.prevCleanupByPrev.entries()) {
    // Unregistered/invalid prevToken: no further unsubscribes needed.
    if (iidState.permanentFailed.has(pt)) continue;
    const done = iidState.succeededPrevCleanup.get(pt) || new Set();
    const left = [...planned].filter((t) => !done.has(t));
    if (left.length > 0) remaining.set(pt, left);
  }
  return remaining;
}

function _checkpointTokenDocs(tok, docs, meta, iidState) {
  const prevRemaining = _remainingPrevCleanup(meta, iidState);
  const hasPrevPending = prevRemaining.size > 0
    || Array.from(meta.prevTokenOwner.keys()).some((pt) => iidState.failedTransient.has(pt));
  const doneRem = iidState.succeededRem.get(tok) || new Set();
  const doneDrop = iidState.succeededDrop.get(tok) || new Set();
  const remLeft = Array.from(meta.remTopics).filter((t) => !doneRem.has(t));
  const dropLeft = Array.from(meta.dropTopics).filter((t) => !doneDrop.has(t));
  const fixedSynced = !iidState.fixedOrPrevPending.has(tok) && !hasPrevPending;
  const newestDoc = docs[docs.length - 1];
  const checkpoint = {
    id: newestDoc.id,
    rem: remLeft.join(','),
    drop: dropLeft.join(','),
    fixedSynced,
  };
  if (meta.prevTokenOwner.size > 0) {
    if (prevRemaining.size === 0) {
      checkpoint.clearPrev = true;
    } else {
      // Persist remaining cleanup topics so the next run does not redo succeeded removes.
      const first = prevRemaining.entries().next().value;
      checkpoint.prevToken = first[0];
      checkpoint.prevCleanup = first[1].join(',');
    }
  }
  return {
    checkpoint,
    staleDocIds: docs.slice(0, -1).map((d) => d.id),
  };
}

function _buildQueueWrites(projectId, deleteList, docsToCheckpoint) {
  return [
    ...deleteList.map((id) => ({
      delete: `projects/${projectId}/databases/(default)/documents/push_queue/${id}`,
    })),
    ...docsToCheckpoint.map((cp) => {
      const fields = { rem: cp.rem, drop: cp.drop, fixedSynced: cp.fixedSynced };
      const fieldPaths = ['rem', 'drop', 'fixedSynced'];
      if (cp.clearPrev) {
        fields.prevToken = null;
        fields.prevCleanup = null;
        fieldPaths.push('prevToken', 'prevCleanup');
      } else if (cp.prevCleanup != null) {
        fields.prevToken = cp.prevToken;
        fields.prevCleanup = cp.prevCleanup;
        fieldPaths.push('prevToken', 'prevCleanup');
      }
      return {
        update: {
          name: `projects/${projectId}/databases/(default)/documents/push_queue/${cp.id}`,
          fields: toFirestoreFields(fields),
        },
        updateMask: { fieldPaths },
      };
    }),
  ];
}

/**
 * Runs the push queue drain job.
 *
 * @param {object} env Cloudflare Worker environment.
 * @param {object} [options={}] Optional test parameters.
 * @returns {Promise<object>} Summary of the drain run.
 */
export async function runPushQueueDrain(env, options = {}) {
  const fetchImpl = options.fetchImpl || fetch;
  const now = options.now || new Date();
  const nowMs = now.getTime();
  const nowIso = now.toISOString();
  const todayUtcInt = getUtcDayInt(now);

  let rawSa = env.FIREBASE_SERVICE_ACCOUNT || options.serviceAccount;
  if (!rawSa && typeof process !== 'undefined' && process.env) {
    rawSa = process.env.FIREBASE_SERVICE_ACCOUNT;
  }
  if (!rawSa) {
    throw new Error('FIREBASE_SERVICE_ACCOUNT is required');
  }

  const sa = typeof rawSa === 'string' ? JSON.parse(rawSa) : rawSa;
  const projectId = env.FIREBASE_PROJECT_ID || sa.project_id || 'asafra-church-portal';

  // Mint / retrieve cached access token
  let token = 'test-token';
  if (options.mintToken) {
    token = await options.mintToken(sa, fetchImpl, nowMs);
  } else {
    token = await getCachedAccessToken(sa, env, fetchImpl, nowMs);
  }

  // 1. Query push_queue docs ordered by createdAt ASC, limit 60
  const query = {
    from: [{ collectionId: 'push_queue' }],
    orderBy: [{ field: { fieldPath: 'createdAt' }, direction: 'ASCENDING' }],
    limit: QUEUE_QUERY_LIMIT,
  };

  const queueDocs = await queryCollection(projectId, token, query, fetchImpl);

  // If queue is empty, stamp idle heartbeat via updateMask (0 batchGet reads on meta/*)
  if (!queueDocs || queueDocs.length === 0) {
    try {
      await patchDoc(
        projectId,
        token,
        'meta/push_topics',
        {
          cronQueue: {
            lastDrainAt: nowIso,
            lastIdleAt: nowIso,
          },
        },
        ['cronQueue.lastDrainAt', 'cronQueue.lastIdleAt'],
        null,
        fetchImpl,
      );
    } catch (err) {
      console.error('Failed to update meta/push_topics on idle:', err);
      throw err;
    }
    return {
      status: 'idle',
      processed: 0,
      failed: 0,
      deleted: 0,
    };
  }

  // 2. Fetch metadata docs (meta/push_topics, meta/push_rate, and meta/push_plan) in one batchGet
  const metaDocs = await batchGetDocs(
    projectId,
    token,
    ['meta/push_topics', 'meta/push_rate', 'meta/push_plan'],
    fetchImpl,
  );

  const topicsDoc = metaDocs.get('meta/push_topics')?.data || {};
  const rateDoc = metaDocs.get('meta/push_rate')?.data || {};
  const planDoc = metaDocs.get('meta/push_plan')?.data || {};
  const todayCairoStr = getCairoDayStr(now);
  const planCtx = { ...extractActiveEventKeys(planDoc), todayCairoStr };

  const existingTopics = { ...(topicsDoc.topics || {}) };
  const retryCounts = { ...(topicsDoc.retryCounts || {}) };
  const cronQueue = { ...(topicsDoc.cronQueue || {}) };

  // Pre-roll meta/push_rate after 00:00 UTC if rateDoc.day is older than today
  const rateDay = typeof rateDoc.day === 'number' ? rateDoc.day : todayUtcInt;
  const rateCount = typeof rateDoc.count === 'number' ? rateDoc.count : 0;
  if (rateDoc.day && rateDoc.day < todayUtcInt) {
    await setDocRest(
      projectId,
      token,
      'meta/push_rate',
      {
        day: todayUtcInt,
        count: 0,
        lastAt: new Date(nowIso),
        lastId: `preroll${todayUtcInt}`,
      },
      fetchImpl,
    ).catch(() => {});
  }

  cronQueue.rateDay = rateDay;
  cronQueue.rateCount = rateCount;
  cronQueue.capReached = rateCount >= 1000;

  const docsToDelete = new Set();
  let queueProcessedCount = cronQueue.queueProcessedCount || 0;
  let queueFailedCount = cronQueue.queueFailedCount || 0;
  let lastIidError = null;

  // 3. Inspect queue docs for poison / age eviction
  const validDocs = [];
  for (const qd of queueDocs) {
    const data = qd.data || {};
    const createdDate = data.createdAt ? new Date(data.createdAt).getTime() : nowMs;
    const isTooOld = nowMs - createdDate > POISON_AGE_MS;
    const currentRetries = retryCounts[qd.id] || 0;

    if (isTooOld || currentRetries >= MAX_RETRY_COUNT) {
      docsToDelete.add(qd.id);
      delete retryCounts[qd.id];
      queueFailedCount++;
      continue;
    }
    validDocs.push(qd);
  }

  // 4. Group valid docs by token
  const tokenGroups = new Map();
  for (const qd of validDocs) {
    const data = qd.data || {};
    const tok = (data.token || '').trim();
    if (!tok) {
      docsToDelete.add(qd.id);
      continue;
    }

    if (!tokenGroups.has(tok)) {
      tokenGroups.set(tok, []);
    }
    tokenGroups.get(tok).push(qd);
  }

  // 5. Build topic diffs per token and aggregate into batch IID calls
  // Map of topic -> Set of tokens to add
  const addMap = new Map();
  // Map of topic -> Set of tokens to remove
  const removeMap = new Map();
  // Map of docId -> Array of topic check keys to mark doc success
  const tokenDocsMap = new Map();

  for (const [tok, docs] of tokenGroups.entries()) {
    // Sort docs by createdAt ASC so newest is last
    docs.sort((a, b) => {
      const ta = a.data?.createdAt ? new Date(a.data.createdAt).getTime() : 0;
      const tb = b.data?.createdAt ? new Date(b.data.createdAt).getTime() : 0;
      return ta - tb;
    });

    const newestDoc = docs[docs.length - 1];
    const wantSet = new Set(Array.isArray(newestDoc.data?.want) ? newestDoc.data.want : []);

    // Union rem, drop, and prevTokens across all docs for this token
    const remTopics = new Set();
    const dropTopics = new Set();
    const prevTokens = new Set();
    const prevCleanupByPrev = new Map();
    const allFixedSynced = docs.every((d) => d.data?.fixedSynced === true);

    for (const d of docs) {
      const data = d.data || {};
      if (typeof data.rem === 'string' && data.rem.trim()) {
        for (const t of data.rem.split(',')) {
          const s = t.trim();
          if (s && isAllowedReminderTopic(s, planCtx)) {
            remTopics.add(s);
            dropTopics.delete(s);
          }
        }
      }
      if (typeof data.drop === 'string' && data.drop.trim()) {
        for (const t of data.drop.split(',')) {
          const s = t.trim();
          if (s && parseReminderTopic(s)) {
            dropTopics.add(s);
            remTopics.delete(s);
          }
        }
      }
      if (typeof data.prevToken === 'string' && data.prevToken.trim()) {
        const pt = data.prevToken.trim();
        prevTokens.add(pt);
        if (typeof data.prevCleanup === 'string' && data.prevCleanup.trim()) {
          if (!prevCleanupByPrev.has(pt)) prevCleanupByPrev.set(pt, new Set());
          for (const t of data.prevCleanup.split(',')) {
            const s = t.trim();
            if (s) prevCleanupByPrev.get(pt).add(s);
          }
        }
      }
    }

    // Subscribe to want fixed topics unless already synced in an earlier checkpointed run
    if (!allFixedSynced) {
      for (const t of FIXED_TOPICS) {
        if (wantSet.has(t)) {
          if (!addMap.has(t)) addMap.set(t, new Set());
          addMap.get(t).add(tok);
        } else {
          if (!removeMap.has(t)) removeMap.set(t, new Set());
          removeMap.get(t).add(tok);
        }
      }
    }

    // Subscribe to rem topics
    for (const t of remTopics) {
      if (!addMap.has(t)) addMap.set(t, new Set());
      addMap.get(t).add(tok);
    }

    // Unsubscribe from drop topics
    for (const t of dropTopics) {
      if (!removeMap.has(t)) removeMap.set(t, new Set());
      removeMap.get(t).add(tok);
    }

    // Unsubscribe prevToken from remaining cleanup topics (or FIXED+rem on first pass)
    const prevTokenOwner = new Map();
    for (const pt of prevTokens) {
      prevTokenOwner.set(pt, tok);
      let cleanup = prevCleanupByPrev.get(pt);
      if (!cleanup || cleanup.size === 0) {
        cleanup = new Set([...FIXED_TOPICS, ...remTopics]);
        prevCleanupByPrev.set(pt, cleanup);
      }
      for (const t of cleanup) {
        if (!removeMap.has(t)) removeMap.set(t, new Set());
        removeMap.get(t).add(pt);
      }
    }

    tokenDocsMap.set(tok, { docs, remTopics, dropTopics, prevTokenOwner, prevCleanupByPrev });
  }

  // 6. Execute IID calls, remove-first, capped at MAX_IID_CALLS_PER_RUN (20)
  const addEntries = Array.from(addMap.entries());
  const removeEntries = Array.from(removeMap.entries());
  const allOps = [
    ...removeEntries.map(([topic, tokens]) => ({ op: 'batchRemove', topic, tokens: Array.from(tokens) })),
    ...addEntries.map(([topic, tokens]) => ({ op: 'batchAdd', topic, tokens: Array.from(tokens) })),
  ];
  const allPrevTokenOwners = new Map();
  for (const meta of tokenDocsMap.values()) {
    for (const [pt, owner] of meta.prevTokenOwner.entries()) {
      allPrevTokenOwners.set(pt, owner);
    }
  }
  const iidState = await _executeIidOps(allOps, existingTopics, token, fetchImpl, allPrevTokenOwners);
  if (iidState.lastIidError) lastIidError = iidState.lastIidError;

  // 7. Decide doc deletion, checkpoint, or retry for each token group
  const docsToCheckpoint = [];
  for (const [tok, docs] of tokenGroups.entries()) {
    const meta = tokenDocsMap.get(tok);
    const prevRemaining = _remainingPrevCleanup(meta, iidState);
    const hasPrevPending = prevRemaining.size > 0
      || Array.from(meta.prevTokenOwner.keys()).some((pt) => iidState.failedTransient.has(pt));
    if (iidState.permanentFailed.has(tok)) {
      for (const d of docs) {
        docsToDelete.add(d.id);
        delete retryCounts[d.id];
      }
      queueFailedCount += docs.length;
    } else if (iidState.failedTransient.has(tok) || hasPrevPending) {
      if ((iidState.succeededOps.get(tok) || 0) > 0) {
        const cp = _checkpointTokenDocs(tok, docs, meta, iidState);
        docsToCheckpoint.push(cp.checkpoint);
        for (const id of cp.staleDocIds) {
          docsToDelete.add(id);
          delete retryCounts[id];
        }
      } else {
        for (const d of docs) {
          const c = (retryCounts[d.id] || 0) + 1;
          retryCounts[d.id] = c;
          if (c >= MAX_RETRY_COUNT) {
            docsToDelete.add(d.id);
            delete retryCounts[d.id];
            queueFailedCount++;
          }
        }
      }
    } else {
      for (const d of docs) {
        docsToDelete.add(d.id);
        delete retryCounts[d.id];
        queueProcessedCount++;
      }
    }
  }

  // 8. Prune expired/stale/excess topics and update meta/push_topics as sole writer
  const prunedTopics = prunePushTopics(existingTopics, planCtx);
  cronQueue.lastDrainAt = nowIso;
  cronQueue.queueProcessedCount = queueProcessedCount;
  cronQueue.queueFailedCount = queueFailedCount;
  cronQueue.lastIidError = lastIidError;

  let metaWriteError = null;
  try {
    await setDocRest(
      projectId,
      token,
      'meta/push_topics',
      {
        topics: prunedTopics,
        retryCounts,
        cronQueue,
      },
      fetchImpl,
    );
  } catch (err) {
    console.error('Failed to update meta/push_topics:', err);
    metaWriteError = err;
  }

  // 9. Batch delete completed/evicted docs and checkpoint partial progress in 1 commitWrites subrequest
  const deleteList = Array.from(docsToDelete);
  const writes = _buildQueueWrites(projectId, deleteList, docsToCheckpoint);
  if (writes.length > 0) {
    await commitWrites(projectId, token, writes, fetchImpl).catch((err) => {
      console.error('Failed to commit push_queue updates/deletes:', err);
    });
  }

  if (metaWriteError) {
    throw metaWriteError;
  }

  return {
    status: 'ok',
    processed: queueProcessedCount,
    failed: queueFailedCount,
    deleted: deleteList.length,
    iidCalls: iidState.iidCallCount,
  };
}
