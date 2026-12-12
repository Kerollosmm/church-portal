// Daily Coptic seasons alert evaluator (runs once per Cairo calendar day).
// Standard Web APIs only (compatible with Cloudflare Workers and Node.js 22+).

import {
  batchGetDocs,
  deleteDocument,
  isSoftDeleted,
  listCollection,
  listCollectionPage,
  patchDoc,
  queryExpiredSoftDeletes,
} from './firestore_rest.js';
import { resolveFirebaseAuth } from './push_auth.js';
import { toCairoIsoDate } from './push_reminders.js';
import { extractSeasonSentState } from './push_season_state.js';

export const TRASH_RETENTION_DAYS = 30;
export const DEFAULT_TRASH_LIMIT_PER_COLLECTION = 20;
export const DEFAULT_TRASH_MAX_SUBREQUESTS = 35;
export const TRASH_QUERY_CONCURRENCY = 6;

const CONTACT_TRASH_SELECT_FIELDS = ['deletedAt'];
const CONTENT_TRASH_SELECT_FIELDS = ['deletedAt', 'image', 'gallery'];
const MEDIA_REFS_MASK_FIELDS = ['refs'];

/**
 * All 12 content/page collections plus `contact_messages` scanned by the daily
 * 30-day trash purge (#146, ADR-095).
 */
export const TRASH_COLLECTIONS = [
  'contact_messages',
  'alerts',
  'seasons',
  'liturgies',
  'meetings',
  'activities',
  'facilities',
  'priests',
  'milestones',
  'saints',
  'categories',
  'entries',
  'pages',
];

/**
 * Default season template configuration.
 */
export const DEFAULT_SEASONS_SPEC = {
  id: 'seasons',
  time: '09:00',
  daysBefore: 3,
  titleAr: 'موسم كنسي: {season}',
  titleEn: 'Church Season: {season}',
  bodyAr: 'يبدأ {season} بعد {days} أيام — بركة الموسم تشملنا جميعًا',
  bodyEn: 'Season of {season} begins in {days} days',
  // '/seasons' is not a route (404); season pushes open the schedule page.
  defaultLink: '/mass-schedule',
};

const CAIRO_DATE_FORMATTER = new Intl.DateTimeFormat('en-CA', {
  timeZone: 'Africa/Cairo',
  year: 'numeric',
  month: '2-digit',
  day: '2-digit',
});

const CAIRO_TIME_FORMATTER = new Intl.DateTimeFormat('en-GB', {
  timeZone: 'Africa/Cairo',
  hour: '2-digit',
  minute: '2-digit',
  hour12: false,
});

/**
 * Returns the current date (YYYY-MM-DD) and time (HH:mm) in Africa/Cairo.
 */
export function getCairoNow(now = new Date()) {
  const dateStr = CAIRO_DATE_FORMATTER.format(now);
  const parts = CAIRO_TIME_FORMATTER.formatToParts(now);

  const hh = (parts.find((p) => p.type === 'hour')?.value || '00').padStart(2, '0');
  const mm = (parts.find((p) => p.type === 'minute')?.value || '00').padStart(2, '0');
  return { dateIso: dateStr, hhmm: `${hh}:${mm}` };
}

function _strOrDefault(value, fallback) {
  const trimmed = value?.trim();
  return trimmed || fallback;
}

function _parseDaysBefore(raw) {
  if (raw === undefined || raw === '') return DEFAULT_SEASONS_SPEC.daysBefore;
  return parseInt(raw, 10);
}

function _parseSeasonsSpecRow(row) {
  if (typeof row !== 'string' || !row.startsWith('seasons\x1f')) return null;
  const parts = row.split('\x1f');
  return {
    id: 'seasons',
    time: _strOrDefault(parts[1], DEFAULT_SEASONS_SPEC.time),
    daysBefore: _parseDaysBefore(parts[2]),
    titleAr: _strOrDefault(parts[3], DEFAULT_SEASONS_SPEC.titleAr),
    titleEn: _strOrDefault(parts[4], DEFAULT_SEASONS_SPEC.titleEn),
    bodyAr: _strOrDefault(parts[5], DEFAULT_SEASONS_SPEC.bodyAr),
    bodyEn: _strOrDefault(parts[6], DEFAULT_SEASONS_SPEC.bodyEn),
    defaultLink: DEFAULT_SEASONS_SPEC.defaultLink,
  };
}

/**
 * Parses the 'seasons' row from features.notifyTypes (if configured) or returns defaults.
 */
export function getSeasonsSpec(features) {
  const rows = Array.isArray(features?.notifyTypes) ? features.notifyTypes : [];
  for (const row of rows) {
    const parsed = _parseSeasonsSpecRow(row);
    if (parsed) return parsed;
  }
  return DEFAULT_SEASONS_SPEC;
}

/**
 * Renders placeholders ({season}, {days}, {date}) in a template.
 */
export function renderTemplate(template, vars) {
  let res = template;
  for (const [k, v] of Object.entries(vars)) {
    res = res.replaceAll(`{${k}}`, v ?? '');
  }
  return res;
}

function _consumeSubrequestBudget(subrequestBudget) {
  if (!subrequestBudget) return true;
  if (subrequestBudget.count >= subrequestBudget.max) return false;
  subrequestBudget.count++;
  return true;
}

function _readTimestampString(value) {
  if (typeof value === 'string') return value;
  return value?.timestampValue;
}

function _hasSeasonsPushEnabled(features) {
  if (features?.push !== true) return 'push_disabled';
  const pushTypes = Array.isArray(features?.pushTypes) ? features.pushTypes : [];
  return pushTypes.includes('seasons') ? null : 'seasons_type_disabled';
}

function _isQuietHours(hhmm) {
  return hhmm >= '22:00' || hhmm < '06:00';
}

function _checkSeasonTimingGate(cairoNow, seasonsSpec, health) {
  const fallbackDate = health?.lastSeasonDate || null;
  if (cairoNow.hhmm < seasonsSpec.time) return { lastSeasonDate: fallbackDate, skippedReason: 'before_scheduled_time' };
  if (_isQuietHours(cairoNow.hhmm)) return { lastSeasonDate: fallbackDate, skippedReason: 'quiet_hours' };
  if (health?.lastSeasonDate === cairoNow.dateIso) return { lastSeasonDate: health.lastSeasonDate, skippedReason: 'already_run_today' };
  return null;
}

function _checkDailySeasonGate({ features, health, cairoNow, seasonsSpec, subrequestBudget }) {
  const fallbackDate = health?.lastSeasonDate || null;
  const disabledReason = _hasSeasonsPushEnabled(features);
  if (disabledReason) return { lastSeasonDate: fallbackDate, skippedReason: disabledReason };

  const timingGate = _checkSeasonTimingGate(cairoNow, seasonsSpec, health);
  if (timingGate) return timingGate;

  if (!_consumeSubrequestBudget(subrequestBudget)) return { lastSeasonDate: fallbackDate, skippedReason: 'subrequest_cap' };
  return null;
}

function _resolveSeasonDaysRemaining(startDateIso, cairoDateIso, targetDateIso, daysBefore) {
  if (startDateIso === cairoDateIso) return 0;
  if (daysBefore > 0 && startDateIso === targetDateIso) return daysBefore;
  return null;
}

function _isPreSeasonAnnounceReady(data, daysRemaining, now) {
  if (daysRemaining <= 0) return true;
  if (data.announceUpcoming === false) return false;
  const rawAnnounceFrom = _readTimestampString(data.announceFrom);
  if (!rawAnnounceFrom) return true;
  const announceFromMs = Date.parse(rawAnnounceFrom);
  return !Number.isFinite(announceFromMs) || now.getTime() >= announceFromMs;
}

function _buildSeasonBody(daysRemaining, { nameAr, nameEn, varsAr, varsEn, seasonsSpec }) {
  if (daysRemaining === 0) {
    return {
      bodyAr: `يبدأ اليوم ${nameAr} — بركة الموسم تشملنا جميعًا`,
      bodyEn: `${nameEn} begins today — blessed season to all`,
    };
  }
  return {
    bodyAr: renderTemplate(seasonsSpec.bodyAr, varsAr),
    bodyEn: renderTemplate(seasonsSpec.bodyEn, varsEn),
  };
}

function _buildSeasonAlert({ season, daysRemaining, startDateIso, seasonsSpec, retryStateByKey }) {
  const data = season.data || {};
  const nameAr = _strOrDefault(data.nameAr, 'الموسم الكنسي');
  const nameEn = _strOrDefault(data.nameEn, nameAr);
  const varsAr = { season: nameAr, days: String(daysRemaining), date: startDateIso };
  const varsEn = { season: nameEn, days: String(daysRemaining), date: startDateIso };
  const { bodyAr, bodyEn } = _buildSeasonBody(daysRemaining, { nameAr, nameEn, varsAr, varsEn, seasonsSpec });
  const logKey = `season:${season.id}:${startDateIso}:${daysRemaining}`;
  const retryState = retryStateByKey.get(logKey);

  return {
    logKey,
    nid: `season:${season.id}:${startDateIso}:${daysRemaining === 0 ? 'start' : 'upcoming'}`,
    seasonId: season.id,
    daysRemaining,
    titleAr: renderTemplate(seasonsSpec.titleAr, varsAr),
    titleEn: renderTemplate(seasonsSpec.titleEn, varsEn),
    bodyAr,
    bodyEn,
    link: seasonsSpec.defaultLink || '/mass-schedule',
    eventKey: `season-${season.id}`,
    topicsSent: retryState?.topicsSent || [],
    seasonAttempts: retryState?.attempts || 0,
  };
}

function _evaluateSeasonDoc(ctx, season) {
  const data = season.data || {};
  if (isSoftDeleted(data) || data.active === false) return null;

  const startDateIso = toCairoIsoDate(_readTimestampString(data.startsAt));
  if (!startDateIso) return null;

  const daysRemaining = _resolveSeasonDaysRemaining(
    startDateIso,
    ctx.cairoNow.dateIso,
    ctx.targetDateIso,
    ctx.seasonsSpec.daysBefore,
  );
  if (daysRemaining === null) return null;
  if (!_isPreSeasonAnnounceReady(data, daysRemaining, ctx.now)) return null;

  const logKey = `season:${season.id}:${startDateIso}:${daysRemaining}`;
  if (ctx.sentKeys.has(logKey)) return null;

  return _buildSeasonAlert({
    season,
    daysRemaining,
    startDateIso,
    seasonsSpec: ctx.seasonsSpec,
    retryStateByKey: ctx.retryStateByKey,
  });
}

/**
 * Evaluates and sends once-daily season alerts if due.
 *
 * @param {string} projectId Google Cloud Project ID.
 * @param {string} token Google OAuth2 Bearer token.
 * @param {object} features Doc settings/features.
 * @param {object} health Doc settings/notifications.health.
 * @param {Array<string>} sentLog Array of sentLog entries from settings/notifications.
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation.
 * @param {Date} [now=new Date()] Current instant.
 * @param {object|null} [subrequestBudget=null] Subrequest budget counter.
 * @returns {Promise<{ alerts: Array<object>, lastSeasonDate: string|null, skippedReason?: string }>}
 */
export async function runDailySeasons(
  projectId,
  token,
  features,
  health,
  sentLog = [],
  fetchImpl = fetch,
  now = new Date(),
  subrequestBudget = null,
) {
  const cairoNow = getCairoNow(now);
  const seasonsSpec = getSeasonsSpec(features);
  const gated = _checkDailySeasonGate({ features, health, cairoNow, seasonsSpec, subrequestBudget });
  if (gated) return { alerts: [], ...gated };

  // Read seasons collection (~5 documents, performed ONLY once per calendar day)
  const seasons = await listCollection(projectId, token, 'seasons', fetchImpl);
  const { completedKeys: sentKeys, retryStateByKey } = extractSeasonSentState(sentLog);

  const cairoDate = new Date(`${cairoNow.dateIso}T00:00:00Z`);
  const targetDateIso = new Date(cairoDate.getTime() + seasonsSpec.daysBefore * 86400000).toISOString().slice(0, 10);

  const evalCtx = { cairoNow, targetDateIso, seasonsSpec, now, sentKeys, retryStateByKey };
  const alerts = [];
  for (const season of seasons) {
    const alert = _evaluateSeasonDoc(evalCtx, season);
    if (alert) alerts.push(alert);
  }

  return { alerts, lastSeasonDate: cairoNow.dateIso };
}

const VALID_MEDIA_ID_RE = /^[A-Za-z0-9_-]{1,128}$/;

function _isValidInlineMediaEntry(entry) {
  if (!entry || typeof entry !== 'object') return false;
  if (entry.source !== 'inline') return false;
  return typeof entry.mediaId === 'string' && VALID_MEDIA_ID_RE.test(entry.mediaId);
}

/**
 * Extracts deduplicated inline `media/{id}` identifiers from a content
 * document's `image` and `gallery` fields.
 */
export function extractInlineMediaIds(data) {
  if (!data || typeof data !== 'object') return [];
  const ids = new Set();
  const gallery = Array.isArray(data.gallery) ? data.gallery : [];
  for (const entry of [data.image, ...gallery]) {
    if (_isValidInlineMediaEntry(entry)) ids.add(entry.mediaId);
  }
  return Array.from(ids);
}

/**
 * Extracts deduplicated inline `media/{id}` identifiers from an `admin_revisions`
 * document (`previous`, `pendingPreRevert`, or top-level).
 */
export function extractRevisionInlineMediaIds(revData) {
  if (!revData || typeof revData !== 'object') return [];
  const ids = new Set([
    ...extractInlineMediaIds(revData),
    ...extractInlineMediaIds(revData.previous),
    ...extractInlineMediaIds(revData.pendingPreRevert),
  ]);
  return Array.from(ids);
}

async function _collectCollectionCandidates(ctx, col) {
  const selectFields = col === 'contact_messages'
    ? CONTACT_TRASH_SELECT_FIELDS
    : CONTENT_TRASH_SELECT_FIELDS;
  const docs = await queryExpiredSoftDeletes(
    ctx.projectId,
    ctx.token,
    col,
    ctx.cutoffIso,
    ctx.maxPerCollection,
    ctx.fetchImpl,
    selectFields,
  );
  const found = [];
  for (const doc of docs) {
    if (!isSoftDeleted(doc.data)) continue;
    const rawDeletedAt = _readTimestampString(doc.data.deletedAt);
    const deletedAtMs = typeof rawDeletedAt === 'string' ? Date.parse(rawDeletedAt) : NaN;
    if (Number.isNaN(deletedAtMs) || deletedAtMs > ctx.cutoffMs) continue;
    found.push({ col, doc, deletedAtMs });
  }
  return found;
}

function _takeTrashBatch(startIdx, maxSubrequests, usedSubrequests) {
  const remainingBudget = maxSubrequests - usedSubrequests;
  if (remainingBudget <= 0) return { batch: [], capped: true };
  const remainingCols = TRASH_COLLECTIONS.length - startIdx;
  const batchSize = Math.min(TRASH_QUERY_CONCURRENCY, remainingCols, remainingBudget);
  const capped = remainingBudget <= batchSize && startIdx + batchSize < TRASH_COLLECTIONS.length;
  return {
    batch: TRASH_COLLECTIONS.slice(startIdx, startIdx + batchSize),
    capped,
  };
}

async function _collectExpiredCandidates(ctx, state) {
  const candidates = [];
  for (let i = 0; i < TRASH_COLLECTIONS.length; i += TRASH_QUERY_CONCURRENCY) {
    const { batch, capped } = _takeTrashBatch(i, ctx.maxSubrequests, state.subrequests);
    if (capped) state.capped = true;
    if (batch.length === 0) break;

    state.subrequests += batch.length;
    const batchResults = await Promise.all(
      batch.map((col) => _collectCollectionCandidates(ctx, col)),
    );
    for (const found of batchResults) {
      candidates.push(...found);
    }
    if (state.capped) break;
  }
  // Purge oldest expired items first.
  candidates.sort((a, b) => a.deletedAtMs - b.deletedAtMs);
  return candidates;
}

function _indexRevisionDoc(rev, revisionsById, revisionMediaCounts) {
  revisionsById.set(rev.id, rev.data);
  for (const mid of extractRevisionInlineMediaIds(rev.data)) {
    let set = revisionMediaCounts.get(mid);
    if (!set) {
      set = new Set();
      revisionMediaCounts.set(mid, set);
    }
    set.add(rev.id);
  }
}

async function _loadRevisionsPages(ctx, state, revisionsById, revisionMediaCounts) {
  let pageToken = null;
  while (true) {
    if (state.subrequests >= ctx.maxSubrequests) {
      state.capped = true;
      return false;
    }
    state.subrequests++;
    const page = await listCollectionPage(ctx.projectId, ctx.token, 'admin_revisions', 100, pageToken, ctx.fetchImpl);
    for (const r of page.docs) _indexRevisionDoc(r, revisionsById, revisionMediaCounts);
    if (!page.nextPageToken) return true;
    pageToken = page.nextPageToken;
  }
}

function _createRevisionsIndex(ctx, state) {
  let loaded = false;
  let complete = true;
  const revisionsById = new Map();
  const revisionMediaCounts = new Map();

  const ensureLoaded = async () => {
    if (loaded) return;
    loaded = true;
    complete = await _loadRevisionsPages(ctx, state, revisionsById, revisionMediaCounts);
  };

  const releaseOwn = (ownRevId, ownRevData) => {
    revisionsById.delete(ownRevId);
    for (const revMid of extractRevisionInlineMediaIds(ownRevData)) {
      revisionMediaCounts.get(revMid)?.delete(ownRevId);
    }
  };

  return {
    isLoaded: () => loaded,
    isComplete: () => complete,
    ensureLoaded,
    getOwn: (ownRevId) => revisionsById.get(ownRevId) || null,
    isHeldByOther: (mid) => (revisionMediaCounts.get(mid)?.size ?? 0) > 0,
    releaseOwn,
  };
}

async function _deleteMediaDoc(ctx, state, mid, updateTime) {
  state.subrequests++;
  const delRes = await deleteDocument(
    ctx.projectId,
    ctx.token,
    `media/${mid}`,
    ctx.fetchImpl,
    updateTime || null,
  ).catch((err) => (err?.isConflict ? { deleted: false, conflict: true } : { deleted: false }));

  if (delRes.conflict) state.skippedConflicts++;
  else if (delRes.deleted) state.mediaDeletedCount++;
}

async function _patchMediaRefs(ctx, state, { mid, remainingRefs, updateTime }) {
  state.subrequests++;
  try {
    await patchDoc(
      ctx.projectId,
      ctx.token,
      `media/${mid}`,
      { refs: remainingRefs },
      ['refs'],
      updateTime || null,
      ctx.fetchImpl,
    );
    state.mediaRefsUpdatedCount++;
  } catch (err) {
    if (err?.isConflict) state.skippedConflicts++;
  }
}

function _shouldDeleteMedia(remainingRefs, revisions, mid) {
  if (remainingRefs.length > 0) return false;
  return revisions.isComplete() && !revisions.isHeldByOther(mid);
}

async function _reconcileSingleMediaRef(ctx, state, { mid, info, docPath, revisions }) {
  const data = info?.data;
  // Legacy doc without explicit `refs` field: never auto-delete; leave for owner sweep.
  if (!Array.isArray(data?.refs)) return;

  const remainingRefs = data.refs.filter((r) => typeof r === 'string' && r !== docPath);
  if (_shouldDeleteMedia(remainingRefs, revisions, mid)) {
    await _deleteMediaDoc(ctx, state, mid, info.updateTime);
  } else if (remainingRefs.length !== data.refs.length) {
    await _patchMediaRefs(ctx, state, { mid, remainingRefs, updateTime: info.updateTime });
  }
}

async function _reconcileMediaRefs(ctx, state, { mediaIds, docPath, revisions }) {
  state.subrequests++;
  const mediaMap = await batchGetDocs(
    ctx.projectId,
    ctx.token,
    mediaIds.map((mid) => `media/${mid}`),
    ctx.fetchImpl,
    MEDIA_REFS_MASK_FIELDS,
  );
  for (const mid of mediaIds) {
    const info = mediaMap.get(`media/${mid}`);
    await _reconcileSingleMediaRef(ctx, state, { mid, info, docPath, revisions });
  }
}

async function _deleteExpiredParent(ctx, state, { col, doc, mediaCount, hasOwnRev }) {
  // Reserve worst-case subrequests for parent delete, optional own revision delete,
  // media batchGet, and per-media patch/delete before deleting the parent.
  const revDeleteBudget = hasOwnRev ? 1 : 0;
  const mediaBudget = mediaCount > 0 ? 1 + mediaCount : 0;
  if (state.subrequests + 1 + revDeleteBudget + mediaBudget > ctx.maxSubrequests) {
    state.capped = true;
    return false;
  }
  state.subrequests++;
  const res = await deleteDocument(
    ctx.projectId,
    ctx.token,
    `${col}/${doc.id}`,
    ctx.fetchImpl,
    doc.updateTime || null,
  );
  if (res.conflict) {
    state.skippedConflicts++;
    return false;
  }
  return true;
}

async function _ensureRevisionsForCandidate(ctx, state, revisions, docMediaIds) {
  if (ctx.dryRun || docMediaIds.length === 0) return true;
  if (!revisions.isLoaded() && state.subrequests + 3 + docMediaIds.length > ctx.maxSubrequests) {
    state.capped = true;
    return false;
  }
  await revisions.ensureLoaded();
  return true;
}

function _resolveCandidateOwnRevision(revisions, ownRevId) {
  if (!ownRevId || !revisions.isLoaded()) return null;
  return revisions.getOwn(ownRevId);
}

function _collectCandidateMediaIds(docMediaIds, ownRevData) {
  if (!ownRevData) return docMediaIds;
  return Array.from(new Set([...docMediaIds, ...extractRevisionInlineMediaIds(ownRevData)]));
}

async function _cleanupOwnRevision(ctx, state, revisions, { ownRevId, ownRevData }) {
  if (!ownRevData || !ownRevId) return;
  state.subrequests++;
  await deleteDocument(ctx.projectId, ctx.token, `admin_revisions/${ownRevId}`, ctx.fetchImpl).catch(() => {});
  revisions.releaseOwn(ownRevId, ownRevData);
}

async function _postPurgeCleanup(ctx, state, revisions, { ownRevId, ownRevData, mediaIds, docPath }) {
  if (ctx.dryRun) return;
  await _cleanupOwnRevision(ctx, state, revisions, { ownRevId, ownRevData });
  if (mediaIds.length > 0) {
    await _reconcileMediaRefs(ctx, state, { mediaIds, docPath, revisions });
  }
}

async function _purgeSingleCandidate(ctx, state, { col, doc }, revisions) {
  const isContact = col === 'contact_messages';
  const docMediaIds = isContact ? [] : extractInlineMediaIds(doc.data);
  const ownRevId = isContact ? null : `${col}__${doc.id}`;

  const ready = await _ensureRevisionsForCandidate(ctx, state, revisions, docMediaIds);
  if (!ready) return;

  const ownRevData = _resolveCandidateOwnRevision(revisions, ownRevId);
  const mediaIds = _collectCandidateMediaIds(docMediaIds, ownRevData);

  if (!ctx.dryRun) {
    const deleted = await _deleteExpiredParent(ctx, state, {
      col,
      doc,
      mediaCount: mediaIds.length,
      hasOwnRev: Boolean(ownRevData),
    });
    if (!deleted) return;
  }

  state.purgedCount++;
  state.purgedByCollection[col] = (state.purgedByCollection[col] || 0) + 1;
  await _postPurgeCleanup(ctx, state, revisions, {
    ownRevId,
    ownRevData,
    mediaIds,
    docPath: `${col}/${doc.id}`,
  });
}

/**
 * Purges soft-deleted documents older than [TRASH_RETENTION_DAYS] (30 days)
 * across all 12 content/page collections and `contact_messages`, plus ref-safe
 * cleanup of inline `media/{id}` documents for content collections, within
 * Cloudflare's subrequest budget.
 *
 * @param {object} env Worker environment / secrets.
 * @param {object} [options={}]
 * @param {typeof fetch} [options.fetchImpl] Custom fetch implementation.
 * @param {Date} [options.now] Current instant.
 * @param {boolean} [options.dryRun=false] Query without deleting.
 * @param {Function} [options.mintToken] Optional custom token minter.
 * @param {object|string} [options.serviceAccount] Service account override.
 * @param {number} [options.maxPerCollection=20] Per-collection query limit.
 * @param {number} [options.maxSubrequests=35] Subrequest cap for queries + reads + writes/deletes.
 * @returns {Promise<object>} Purge summary.
 */
export async function purgeExpiredTrash(env, options = {}) {
  const fetchImpl = options.fetchImpl || fetch;
  const now = options.now || new Date();
  const nowMs = now.getTime();
  const { projectId, token } = await resolveFirebaseAuth(env, options, fetchImpl, nowMs);

  const cutoffMs = nowMs - TRASH_RETENTION_DAYS * 86400 * 1000;
  const ctx = {
    projectId,
    token,
    fetchImpl,
    cutoffMs,
    cutoffIso: new Date(cutoffMs).toISOString(),
    dryRun: Boolean(options.dryRun),
    maxPerCollection: options.maxPerCollection ?? DEFAULT_TRASH_LIMIT_PER_COLLECTION,
    maxSubrequests: options.maxSubrequests ?? DEFAULT_TRASH_MAX_SUBREQUESTS,
  };
  const state = {
    subrequests: 0,
    capped: false,
    purgedCount: 0,
    mediaDeletedCount: 0,
    mediaRefsUpdatedCount: 0,
    skippedConflicts: 0,
    purgedByCollection: {},
  };

  const candidates = await _collectExpiredCandidates(ctx, state);
  const revisions = _createRevisionsIndex(ctx, state);

  for (const candidate of candidates) {
    if (state.subrequests >= ctx.maxSubrequests) {
      state.capped = true;
      break;
    }
    await _purgeSingleCandidate(ctx, state, candidate, revisions);
  }

  return {
    status: 'ok',
    cutoffIso: ctx.cutoffIso,
    candidatesCount: candidates.length,
    purgedCount: state.purgedCount,
    mediaDeletedCount: state.mediaDeletedCount,
    mediaRefsUpdatedCount: state.mediaRefsUpdatedCount,
    skippedConflicts: state.skippedConflicts,
    purgedByCollection: state.purgedByCollection,
    subrequests: state.subrequests,
    capped: state.capped,
    dryRun: ctx.dryRun,
  };
}
