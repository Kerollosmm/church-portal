// Daily Coptic seasons alert evaluator (runs once per Cairo calendar day).
// Standard Web APIs only (compatible with Cloudflare Workers and Node.js 22+).

import {
  batchGetDocs,
  deleteDocument,
  getCachedAccessToken,
  isSoftDeleted,
  listCollection,
  listCollectionPage,
  patchDoc,
  queryExpiredSoftDeletes,
} from './firestore_rest.js';
import { toCairoIsoDate } from './push_reminders.js';

export const TRASH_RETENTION_DAYS = 30;
export const DEFAULT_TRASH_LIMIT_PER_COLLECTION = 20;
export const DEFAULT_TRASH_MAX_SUBREQUESTS = 35;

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

/**
 * Returns the current date (YYYY-MM-DD) and time (HH:mm) in Africa/Cairo.
 */
export function getCairoNow(now = new Date()) {
  const dateStr = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Africa/Cairo',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(now);

  const parts = new Intl.DateTimeFormat('en-GB', {
    timeZone: 'Africa/Cairo',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  }).formatToParts(now);

  const hh = (parts.find((p) => p.type === 'hour')?.value || '00').padStart(2, '0');
  const mm = (parts.find((p) => p.type === 'minute')?.value || '00').padStart(2, '0');
  return { dateIso: dateStr, hhmm: `${hh}:${mm}` };
}

/**
 * Parses the 'seasons' row from features.notifyTypes (if configured) or returns defaults.
 */
export function getSeasonsSpec(features) {
  const rows = Array.isArray(features?.notifyTypes) ? features.notifyTypes : [];
  for (const r of rows) {
    if (typeof r === 'string' && r.startsWith('seasons\x1f')) {
      const parts = r.split('\x1f');
      return {
        id: 'seasons',
        time: parts[1]?.trim() || DEFAULT_SEASONS_SPEC.time,
        daysBefore: parts[2] !== undefined && parts[2] !== '' ? parseInt(parts[2], 10) : DEFAULT_SEASONS_SPEC.daysBefore,
        titleAr: parts[3]?.trim() || DEFAULT_SEASONS_SPEC.titleAr,
        titleEn: parts[4]?.trim() || DEFAULT_SEASONS_SPEC.titleEn,
        bodyAr: parts[5]?.trim() || DEFAULT_SEASONS_SPEC.bodyAr,
        bodyEn: parts[6]?.trim() || DEFAULT_SEASONS_SPEC.bodyEn,
        defaultLink: DEFAULT_SEASONS_SPEC.defaultLink,
      };
    }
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

function consumeSubrequestBudget(subrequestBudget) {
  if (!subrequestBudget) return true;
  if (subrequestBudget.count >= subrequestBudget.max) return false;
  subrequestBudget.count++;
  return true;
}

function extractSeasonSentState(sentLog) {
  const completedKeys = new Set();
  const topicsSentByKey = new Map();
  for (const entry of sentLog) {
    if (typeof entry !== 'string') continue;
    const parts = entry.split('\x1f');
    const [k, , result] = parts;
    if (!k) continue;
    if (result === 'complete' || result === 'ok') {
      completedKeys.add(k);
    } else if (result === 'partial') {
      if (parts.length < 6) {
        // Legacy 'partial' entries written before per-topic topicsSent tracking have no
        // topicsSent field; treat them as done so we never double-send to already-notified topics.
        completedKeys.add(k);
      } else if (!completedKeys.has(k) && !topicsSentByKey.has(k)) {
        topicsSentByKey.set(k, parts[5].split(',').filter(Boolean));
      }
    }
  }
  return { completedKeys, topicsSentByKey };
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

  if (features?.push !== true) {
    return { alerts: [], lastSeasonDate: health?.lastSeasonDate || null, skippedReason: 'push_disabled' };
  }
  const pushTypes = Array.isArray(features?.pushTypes) ? features.pushTypes : [];
  if (!pushTypes.includes('seasons')) {
    return { alerts: [], lastSeasonDate: health?.lastSeasonDate || null, skippedReason: 'seasons_type_disabled' };
  }
  if (cairoNow.hhmm < seasonsSpec.time) {
    return { alerts: [], lastSeasonDate: health?.lastSeasonDate || null, skippedReason: 'before_scheduled_time' };
  }
  if (cairoNow.hhmm >= '22:00' || cairoNow.hhmm < '06:00') {
    return { alerts: [], lastSeasonDate: health?.lastSeasonDate || null, skippedReason: 'quiet_hours' };
  }
  if (health?.lastSeasonDate === cairoNow.dateIso) {
    return { alerts: [], lastSeasonDate: health.lastSeasonDate, skippedReason: 'already_run_today' };
  }

  if (!consumeSubrequestBudget(subrequestBudget)) {
    return { alerts: [], lastSeasonDate: health?.lastSeasonDate || null, skippedReason: 'subrequest_cap' };
  }

  // Read seasons collection (~5 documents, performed ONLY once per calendar day)
  const seasons = await listCollection(projectId, token, 'seasons', fetchImpl);

  // Extract completed ('complete'/'ok') and partial-with-topicsSent keys from sentLog
  const { completedKeys: sentKeys, topicsSentByKey } = extractSeasonSentState(sentLog);

  // Calculate target date for daysBefore
  const cairoDate = new Date(`${cairoNow.dateIso}T00:00:00Z`);
  const targetDateObj = new Date(cairoDate.getTime() + seasonsSpec.daysBefore * 86400000);
  const targetDateIso = targetDateObj.toISOString().slice(0, 10);

  const alerts = [];

  for (const s of seasons) {
    const data = s.data || {};
    if (isSoftDeleted(data) || data.active === false) continue;

    // Get start date ISO in Africa/Cairo (admin dates are Cairo wall time stored as UTC)
    const rawStartsAt =
      typeof data.startsAt === 'string'
        ? data.startsAt
        : data.startsAt?.timestampValue;
    const startDateIso = toCairoIsoDate(rawStartsAt);
    if (!startDateIso) continue;

    let daysRemaining = null;
    if (startDateIso === cairoNow.dateIso) {
      daysRemaining = 0;
    } else if (seasonsSpec.daysBefore > 0 && startDateIso === targetDateIso) {
      daysRemaining = seasonsSpec.daysBefore;
    }

    if (daysRemaining === null) continue;

    // #142: pre-season alerts (daysRemaining > 0) honor announceUpcoming and
    // announceFrom so draft seasons are not announced early; on startsAt
    // (daysRemaining === 0), an active season activates automatically.
    if (daysRemaining > 0) {
      if (data.announceUpcoming === false) continue;
      const rawAnnounceFrom =
        typeof data.announceFrom === 'string'
          ? data.announceFrom
          : data.announceFrom?.timestampValue;
      if (rawAnnounceFrom) {
        const announceFromMs = Date.parse(rawAnnounceFrom);
        if (Number.isFinite(announceFromMs) && now.getTime() < announceFromMs) {
          continue;
        }
      }
    }

    const logKey = `season:${s.id}:${startDateIso}:${daysRemaining}`;
    if (sentKeys.has(logKey)) continue;

    const nameAr = data.nameAr?.trim() || 'الموسم الكنسي';
    const nameEn = data.nameEn?.trim() || nameAr;

    const varsAr = {
      season: nameAr,
      days: String(daysRemaining),
      date: startDateIso,
    };
    const varsEn = {
      season: nameEn,
      days: String(daysRemaining),
      date: startDateIso,
    };

    let titleAr = renderTemplate(seasonsSpec.titleAr, varsAr);
    let titleEn = renderTemplate(seasonsSpec.titleEn, varsEn);
    let bodyAr = renderTemplate(seasonsSpec.bodyAr, varsAr);
    let bodyEn = renderTemplate(seasonsSpec.bodyEn, varsEn);

    if (daysRemaining === 0) {
      // Starting today override
      bodyAr = `يبدأ اليوم ${nameAr} — بركة الموسم تشملنا جميعًا`;
      bodyEn = `${nameEn} begins today — blessed season to all`;
    }

    const nid = `season:${s.id}:${startDateIso}`;
    const link = seasonsSpec.defaultLink || '/mass-schedule';
    const eventKey = `season-${s.id}`;

    alerts.push({
      logKey,
      nid,
      seasonId: s.id,
      daysRemaining,
      titleAr,
      titleEn,
      bodyAr,
      bodyEn,
      link,
      eventKey,
      topicsSent: topicsSentByKey.get(logKey) || [],
    });
  }

  return {
    alerts,
    lastSeasonDate: cairoNow.dateIso,
  };
}

const VALID_MEDIA_ID_RE = /^[A-Za-z0-9_-]{1,128}$/;

/**
 * Extracts deduplicated inline `media/{id}` identifiers from a content
 * document's `image` and `gallery` fields.
 */
export function extractInlineMediaIds(data) {
  if (!data || typeof data !== 'object') return [];
  const ids = new Set();
  const collect = (entry) => {
    if (
      entry &&
      typeof entry === 'object' &&
      entry.source === 'inline' &&
      typeof entry.mediaId === 'string' &&
      VALID_MEDIA_ID_RE.test(entry.mediaId)
    ) {
      ids.add(entry.mediaId);
    }
  };
  collect(data.image);
  if (Array.isArray(data.gallery)) {
    for (const item of data.gallery) collect(item);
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
  const dryRun = Boolean(options.dryRun);
  const maxPerCollection = options.maxPerCollection ?? DEFAULT_TRASH_LIMIT_PER_COLLECTION;
  const maxSubrequests = options.maxSubrequests ?? DEFAULT_TRASH_MAX_SUBREQUESTS;

  let rawSa = env?.FIREBASE_SERVICE_ACCOUNT || options.serviceAccount;
  if (!rawSa && typeof process !== 'undefined' && process.env) {
    rawSa = process.env.FIREBASE_SERVICE_ACCOUNT;
  }
  if (!rawSa) {
    throw new Error('FIREBASE_SERVICE_ACCOUNT is required');
  }

  const sa = typeof rawSa === 'string' ? JSON.parse(rawSa) : rawSa;
  const projectId = env?.FIREBASE_PROJECT_ID || sa.project_id || 'asafra-church-portal';

  const token = options.mintToken
    ? await options.mintToken(sa, fetchImpl, nowMs)
    : await getCachedAccessToken(sa, env, fetchImpl, nowMs);

  const cutoffMs = nowMs - TRASH_RETENTION_DAYS * 86400 * 1000;
  const cutoffIso = new Date(cutoffMs).toISOString();

  let subrequests = 0;
  let capped = false;
  const candidates = [];

  for (const col of TRASH_COLLECTIONS) {
    if (subrequests >= maxSubrequests) {
      capped = true;
      break;
    }
    subrequests++;
    const docs = await queryExpiredSoftDeletes(
      projectId,
      token,
      col,
      cutoffIso,
      maxPerCollection,
      fetchImpl,
    );
    for (const doc of docs) {
      if (!isSoftDeleted(doc.data)) continue;
      const rawDeletedAt =
        typeof doc.data.deletedAt === 'string'
          ? doc.data.deletedAt
          : doc.data.deletedAt?.timestampValue;
      const deletedAtMs = typeof rawDeletedAt === 'string' ? Date.parse(rawDeletedAt) : NaN;
      if (Number.isNaN(deletedAtMs) || deletedAtMs > cutoffMs) continue;
      candidates.push({ col, doc, deletedAtMs });
    }
  }

  // Purge oldest expired items first.
  candidates.sort((a, b) => a.deletedAtMs - b.deletedAtMs);

  let purgedCount = 0;
  let mediaDeletedCount = 0;
  let mediaRefsUpdatedCount = 0;
  let skippedConflicts = 0;
  const purgedByCollection = {};

  let revisionsLoaded = false;
  let revisionsComplete = true;
  const revisionsById = new Map();
  const revisionMediaCounts = new Map();

  const ensureRevisionsLoaded = async () => {
    if (revisionsLoaded) return;
    revisionsLoaded = true;
    let pageToken = null;
    while (true) {
      if (subrequests >= maxSubrequests) {
        revisionsComplete = false;
        capped = true;
        break;
      }
      subrequests++;
      const page = await listCollectionPage(projectId, token, 'admin_revisions', 100, pageToken, fetchImpl);
      for (const r of page.docs) {
        revisionsById.set(r.id, r.data);
        for (const mid of extractRevisionInlineMediaIds(r.data)) {
          let set = revisionMediaCounts.get(mid);
          if (!set) {
            set = new Set();
            revisionMediaCounts.set(mid, set);
          }
          set.add(r.id);
        }
      }
      if (!page.nextPageToken) break;
      pageToken = page.nextPageToken;
    }
  };

  for (const { col, doc } of candidates) {
    if (subrequests >= maxSubrequests) {
      capped = true;
      break;
    }
    const docMediaIds = col === 'contact_messages' ? [] : extractInlineMediaIds(doc.data);
    const ownRevId = col === 'contact_messages' ? null : `${col}__${doc.id}`;

    if (!dryRun && docMediaIds.length > 0) {
      // Reserve minimum subrequests before reading admin_revisions / deleting parent:
      // 1 (revisions page) + 1 (parent delete) + 1 (media batchGet) + docMediaIds.length (media writes/deletes).
      if (!revisionsLoaded && subrequests + 3 + docMediaIds.length > maxSubrequests) {
        capped = true;
        continue;
      }
      await ensureRevisionsLoaded();
    }

    const ownRevData = ownRevId && revisionsLoaded ? revisionsById.get(ownRevId) || null : null;
    const mediaIds = ownRevData
      ? Array.from(new Set([...docMediaIds, ...extractRevisionInlineMediaIds(ownRevData)]))
      : docMediaIds;

    // Reserve worst-case subrequests for the parent delete, optional own
    // revision delete, media batchGet, and per-media patch/delete before
    // deleting the parent so the cap never leaves media uncleaned.
    if (!dryRun) {
      const revDeleteBudget = ownRevData ? 1 : 0;
      const mediaBudget = mediaIds.length > 0 ? 1 + mediaIds.length : 0;
      if (subrequests + 1 + revDeleteBudget + mediaBudget > maxSubrequests) {
        capped = true;
        continue;
      }
      subrequests++;
      // updateTime precondition: if an admin restored or edited the doc after
      // our query, Firestore rejects the delete and we leave it (and its media)
      // alone instead of hard-deleting a restored doc.
      const res = await deleteDocument(
        projectId,
        token,
        `${col}/${doc.id}`,
        fetchImpl,
        doc.updateTime || null,
      );
      if (res.conflict) {
        skippedConflicts++;
        continue;
      }
    }
    purgedCount++;
    purgedByCollection[col] = (purgedByCollection[col] || 0) + 1;

    if (dryRun) {
      continue;
    }

    if (ownRevData && ownRevId) {
      subrequests++;
      await deleteDocument(projectId, token, `admin_revisions/${ownRevId}`, fetchImpl).catch(() => {});
      revisionsById.delete(ownRevId);
      for (const revMid of extractRevisionInlineMediaIds(ownRevData)) {
        revisionMediaCounts.get(revMid)?.delete(ownRevId);
      }
    }

    if (mediaIds.length === 0) {
      continue;
    }

    subrequests++;
    const mediaMap = await batchGetDocs(
      projectId,
      token,
      mediaIds.map((mid) => `media/${mid}`),
      fetchImpl,
    );
    const docPath = `${col}/${doc.id}`;

    for (const mid of mediaIds) {
      const info = mediaMap.get(`media/${mid}`);
      const data = info?.data;
      if (!data || !Array.isArray(data.refs)) {
        // Legacy doc without explicit `refs` field: never auto-delete; leave for owner sweep.
        continue;
      }
      const remainingRefs = data.refs.filter((r) => typeof r === 'string' && r !== docPath);
      const keptByOtherRevision = !revisionsComplete || (revisionMediaCounts.get(mid)?.size ?? 0) > 0;
      if (remainingRefs.length === 0 && !keptByOtherRevision) {
        subrequests++;
        const delRes = await deleteDocument(
          projectId,
          token,
          `media/${mid}`,
          fetchImpl,
          info.updateTime || null,
        ).catch((err) => {
          if (err?.isConflict) return { deleted: false, conflict: true };
          return { deleted: false };
        });
        if (delRes.conflict) {
          skippedConflicts++;
        } else if (delRes.deleted) {
          mediaDeletedCount++;
        }
      } else if (remainingRefs.length !== data.refs.length) {
        subrequests++;
        try {
          await patchDoc(
            projectId,
            token,
            `media/${mid}`,
            { refs: remainingRefs },
            ['refs'],
            info.updateTime || null,
            fetchImpl,
          );
          mediaRefsUpdatedCount++;
        } catch (err) {
          if (err?.isConflict) {
            skippedConflicts++;
          }
        }
      }
    }
  }

  return {
    status: 'ok',
    cutoffIso,
    candidatesCount: candidates.length,
    purgedCount,
    mediaDeletedCount,
    mediaRefsUpdatedCount,
    skippedConflicts,
    purgedByCollection,
    subrequests,
    capped,
    dryRun,
  };
}
