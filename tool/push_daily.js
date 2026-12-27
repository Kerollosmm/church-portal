// Daily Coptic seasons alert evaluator (runs once per Cairo calendar day).
// Standard Web APIs only (compatible with Cloudflare Workers and Node.js 22+).

import {
  GRPC_STATUS_FAILED_PRECONDITION,
  GRPC_STATUS_OK,
  batchGetDocs,
  batchWriteDocs,
  buildDeleteWrite,
  buildPatchWrite,
  isSoftDeleted,
  listCollection,
  listCollectionPage,
  queryExpiredSoftDeletes,
} from './firestore_rest.js';
import { resolveFirebaseAuth } from './push_auth.js';
import { isPushTypeEnabled } from './push_config.js';
import { toCairoIsoDate } from './push_reminders.js';
import { extractSeasonSentState } from './push_season_state.js';

export const TRASH_RETENTION_DAYS = 30;
export const DEFAULT_TRASH_LIMIT_PER_COLLECTION = 20;
export const DEFAULT_TRASH_MAX_SUBREQUESTS = 35;
export const TRASH_QUERY_CONCURRENCY = 6;

const CONTACT_TRASH_SELECT_FIELDS = ['deletedAt'];
const CONTENT_TRASH_SELECT_FIELDS = ['deletedAt', 'image', 'gallery'];
const MEDIA_REFS_MASK_FIELDS = ['refs'];
const BATCH_GET_MAX_DOCS = 100;
const BATCH_WRITE_MAX_WRITES = 500;
const MIN_MEDIA_BATCH_SUBREQUESTS = 3;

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
  hourCycle: 'h23',
});

/**
 * Returns the current date (YYYY-MM-DD) and time (HH:mm) in Africa/Cairo.
 */
export function getCairoNow(now = new Date()) {
  const dateStr = CAIRO_DATE_FORMATTER.format(now);
  const parts = CAIRO_TIME_FORMATTER.formatToParts(now);

  const rawHh = (parts.find((p) => p.type === 'hour')?.value || '00').padStart(2, '0');
  const hh = rawHh === '24' ? '00' : rawHh;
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
  return isPushTypeEnabled(features, 'seasons') ? null : 'seasons_type_disabled';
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
  if (isSoftDeleted(data) || data.active !== true) return null;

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
    const page = await listCollectionPage(ctx.projectId, ctx.token, 'admin_revisions', 300, pageToken, ctx.fetchImpl);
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

function _chunkArray(items, size) {
  const chunks = [];
  for (let i = 0; i < items.length; i += size) {
    chunks.push(items.slice(i, i + size));
  }
  return chunks;
}

function _shouldDeleteMedia(remainingRefs, revisions, mid) {
  if (remainingRefs.length > 0) return false;
  return revisions.isComplete() && !revisions.isHeldByOther(mid);
}

function _resolveCandidateOwnRevision(revisions, ownRevId) {
  if (!ownRevId || !revisions.isLoaded()) return null;
  return revisions.getOwn(ownRevId);
}

function _collectCandidateMediaIds(docMediaIds, ownRevData) {
  if (!ownRevData) return docMediaIds;
  return Array.from(new Set([...docMediaIds, ...extractRevisionInlineMediaIds(ownRevData)]));
}

function _annotateCandidate({ col, doc }) {
  const isContact = col === 'contact_messages';
  return {
    col,
    doc,
    docPath: `${col}/${doc.id}`,
    ownRevId: isContact ? null : `${col}__${doc.id}`,
    docMediaIds: isContact ? [] : extractInlineMediaIds(doc.data),
  };
}

function _computeBatchSubrequests(parentCount, uniqueMediaCount, ownRevCount) {
  const parentChunks = parentCount > 0 ? Math.ceil(parentCount / BATCH_WRITE_MAX_WRITES) : 0;
  const mediaGetChunks = uniqueMediaCount > 0 ? Math.ceil(uniqueMediaCount / BATCH_GET_MAX_DOCS) : 0;
  const cleanupWrites = ownRevCount + uniqueMediaCount;
  const cleanupChunks = cleanupWrites > 0 ? Math.ceil(cleanupWrites / BATCH_WRITE_MAX_WRITES) : 0;
  return parentChunks + mediaGetChunks + cleanupChunks;
}

function _selectCandidatesWithinBudget(annotated, revisions, remainingBudget) {
  const selected = [];
  const uniqueMediaIds = new Set();
  let ownRevCount = 0;
  let capped = false;
  for (const item of annotated) {
    if (item.docMediaIds.length > 0 && !revisions.isLoaded()) {
      capped = true;
      continue;
    }
    const ownRevData = _resolveCandidateOwnRevision(revisions, item.ownRevId);
    const mediaIds = _collectCandidateMediaIds(item.docMediaIds, ownRevData);
    const nextMedia = new Set([...uniqueMediaIds, ...mediaIds]);
    const nextOwnRevs = ownRevCount + (ownRevData ? 1 : 0);
    if (_computeBatchSubrequests(selected.length + 1, nextMedia.size, nextOwnRevs) > remainingBudget) {
      capped = true;
      continue;
    }
    selected.push({ ...item, ownRevData, mediaIds });
    for (const mid of mediaIds) uniqueMediaIds.add(mid);
    ownRevCount = nextOwnRevs;
  }
  return { selected, capped };
}

async function _prepareSelectedCandidates(ctx, state, candidates, revisions) {
  const annotated = candidates.map(_annotateCandidate);
  const remainingBeforeRevs = ctx.maxSubrequests - state.subrequests;
  if (remainingBeforeRevs <= 0) {
    state.capped = true;
    return [];
  }
  if (annotated.some((c) => c.docMediaIds.length > 0)) {
    if (remainingBeforeRevs >= 1 + MIN_MEDIA_BATCH_SUBREQUESTS) await revisions.ensureLoaded();
    else state.capped = true;
  }
  const { selected, capped } = _selectCandidatesWithinBudget(annotated, revisions, ctx.maxSubrequests - state.subrequests);
  if (capped) state.capped = true;
  return selected;
}

function _applyParentDeleteStatus(state, candidate, code, deletedCandidates) {
  if (code === GRPC_STATUS_FAILED_PRECONDITION) {
    state.skippedConflicts++;
    return;
  }
  if (code !== GRPC_STATUS_OK) return;
  state.purgedCount++;
  state.purgedByCollection[candidate.col] = (state.purgedByCollection[candidate.col] || 0) + 1;
  deletedCandidates.push(candidate);
}

function _markBudgetWrite(ctx) {
  if (ctx.subrequestBudget) ctx.subrequestBudget.hadWrites = true;
}

async function _executeParentDeletes(ctx, state, selected) {
  const deletedCandidates = [];
  for (const chunk of _chunkArray(selected, BATCH_WRITE_MAX_WRITES)) {
    _markBudgetWrite(ctx);
    const writes = chunk.map((c) => buildDeleteWrite(ctx.projectId, c.docPath, c.doc.updateTime || null));
    state.subrequests++;
    const { status } = await batchWriteDocs(ctx.projectId, ctx.token, writes, ctx.fetchImpl);
    for (let i = 0; i < chunk.length; i++) {
      _applyParentDeleteStatus(state, chunk[i], status[i]?.code ?? GRPC_STATUS_OK, deletedCandidates);
    }
  }
  return deletedCandidates;
}

function _recordCandidateMediaRefs(deletedDocPathsByMediaId, docPath, mediaIds) {
  for (const mid of mediaIds) {
    let paths = deletedDocPathsByMediaId.get(mid);
    if (!paths) {
      paths = new Set();
      deletedDocPathsByMediaId.set(mid, paths);
    }
    paths.add(docPath);
  }
}

function _collectDeletedMediaRefs(deletedCandidates, revisions) {
  const deletedDocPathsByMediaId = new Map();
  for (const c of deletedCandidates) {
    if (c.ownRevId && c.ownRevData) revisions.releaseOwn(c.ownRevId, c.ownRevData);
    _recordCandidateMediaRefs(deletedDocPathsByMediaId, c.docPath, c.mediaIds);
  }
  return deletedDocPathsByMediaId;
}

async function _fetchMediaRefsBatched(ctx, state, mediaIds) {
  const mediaMap = new Map();
  for (const chunk of _chunkArray(mediaIds, BATCH_GET_MAX_DOCS)) {
    state.subrequests++;
    const chunkMap = await batchGetDocs(ctx.projectId, ctx.token, chunk.map((mid) => `media/${mid}`), ctx.fetchImpl, MEDIA_REFS_MASK_FIELDS);
    for (const [k, v] of chunkMap.entries()) mediaMap.set(k, v);
  }
  return mediaMap;
}

function _buildMediaCleanupOp(ctx, revisions, mid, deletedPaths, info) {
  const data = info?.data;
  if (!Array.isArray(data?.refs)) return null;
  const remainingRefs = data.refs.filter((r) => typeof r === 'string' && !deletedPaths.has(r));
  if (_shouldDeleteMedia(remainingRefs, revisions, mid)) {
    return { kind: 'media_delete', write: buildDeleteWrite(ctx.projectId, `media/${mid}`, info.updateTime || null) };
  }
  if (remainingRefs.length !== data.refs.length) {
    return { kind: 'media_patch', write: buildPatchWrite(ctx.projectId, `media/${mid}`, { refs: remainingRefs }, MEDIA_REFS_MASK_FIELDS, info.updateTime || null) };
  }
  return null;
}

function _buildRevisionDeleteOps(projectId, deletedCandidates) {
  return deletedCandidates
    .filter((c) => c.ownRevId && c.ownRevData)
    .map((c) => ({
      kind: 'revision_delete',
      write: buildDeleteWrite(projectId, `admin_revisions/${c.ownRevId}`),
    }));
}

function _buildMediaCleanupOps(ctx, deletedDocPathsByMediaId, mediaMap, revisions) {
  const ops = [];
  for (const [mid, deletedPaths] of deletedDocPathsByMediaId.entries()) {
    const op = _buildMediaCleanupOp(ctx, revisions, mid, deletedPaths, mediaMap.get(`media/${mid}`));
    if (op) ops.push(op);
  }
  return ops;
}

function _buildCleanupOps(ctx, deletedCandidates, deletedDocPathsByMediaId, mediaMap, revisions) {
  return [
    ..._buildRevisionDeleteOps(ctx.projectId, deletedCandidates),
    ..._buildMediaCleanupOps(ctx, deletedDocPathsByMediaId, mediaMap, revisions),
  ];
}

function _applyCleanupStatus(state, kind, code) {
  if (code === GRPC_STATUS_FAILED_PRECONDITION) {
    if (kind !== 'revision_delete') state.skippedConflicts++;
    return;
  }
  if (code !== GRPC_STATUS_OK) return;
  if (kind === 'media_delete') state.mediaDeletedCount++;
  else if (kind === 'media_patch') state.mediaRefsUpdatedCount++;
}

async function _executeCleanupWrites(ctx, state, cleanupOps) {
  for (const chunk of _chunkArray(cleanupOps, BATCH_WRITE_MAX_WRITES)) {
    _markBudgetWrite(ctx);
    state.subrequests++;
    const { status } = await batchWriteDocs(ctx.projectId, ctx.token, chunk.map((op) => op.write), ctx.fetchImpl);
    for (let i = 0; i < chunk.length; i++) _applyCleanupStatus(state, chunk[i].kind, status[i]?.code ?? GRPC_STATUS_OK);
  }
}

async function _executePostPurgeCleanup(ctx, state, deletedCandidates, revisions) {
  if (deletedCandidates.length === 0) return;
  const deletedDocPathsByMediaId = _collectDeletedMediaRefs(deletedCandidates, revisions);
  const mediaIds = Array.from(deletedDocPathsByMediaId.keys());
  const mediaMap = mediaIds.length > 0 ? await _fetchMediaRefsBatched(ctx, state, mediaIds) : new Map();
  const cleanupOps = _buildCleanupOps(ctx, deletedCandidates, deletedDocPathsByMediaId, mediaMap, revisions);
  if (cleanupOps.length > 0) await _executeCleanupWrites(ctx, state, cleanupOps);
}

function _applyDryRunCounts(ctx, state, candidates) {
  if (state.subrequests >= ctx.maxSubrequests) {
    state.capped = true;
    return;
  }
  for (const { col } of candidates) {
    state.purgedCount++;
    state.purgedByCollection[col] = (state.purgedByCollection[col] || 0) + 1;
  }
}

function _buildPurgeSummary(ctx, state, candidatesCount) {
  return {
    status: 'ok',
    cutoffIso: ctx.cutoffIso,
    candidatesCount,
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
function _effectiveTrashBudgetCap(options) {
  const perCallCap = options.maxSubrequests ?? DEFAULT_TRASH_MAX_SUBREQUESTS;
  const budget = options.subrequestBudget;
  if (!budget) return perCallCap;
  const used = Math.max(budget.count || 0, budget.tracker?.count || 0);
  const remaining = Math.max(0, (budget.max ?? DEFAULT_TRASH_MAX_SUBREQUESTS) - used);
  return Math.min(perCallCap, remaining);
}

function _recordTrashBudgetUsage(budget, stateSubrequests) {
  if (!budget) return;
  if (budget.tracker) {
    budget.count = Math.max(budget.count || 0, budget.tracker.count);
  } else {
    budget.count = (budget.count || 0) + stateSubrequests;
  }
}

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
    maxSubrequests: _effectiveTrashBudgetCap(options),
    subrequestBudget: options.subrequestBudget || null,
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

  try {
    const candidates = await _collectExpiredCandidates(ctx, state);
    if (candidates.length === 0) {
      return _buildPurgeSummary(ctx, state, 0);
    }
    if (ctx.dryRun) {
      _applyDryRunCounts(ctx, state, candidates);
      return _buildPurgeSummary(ctx, state, candidates.length);
    }

    const revisions = _createRevisionsIndex(ctx, state);
    const selected = await _prepareSelectedCandidates(ctx, state, candidates, revisions);
    if (selected.length > 0) {
      const deletedCandidates = await _executeParentDeletes(ctx, state, selected);
      await _executePostPurgeCleanup(ctx, state, deletedCandidates, revisions);
    }

    return _buildPurgeSummary(ctx, state, candidates.length);
  } finally {
    _recordTrashBudgetUsage(options.subrequestBudget, state.subrequests);
  }
}
