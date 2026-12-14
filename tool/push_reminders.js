// Cloudflare Worker cron-only Occurrence Planner (ADR-060).
// Triggered 4x daily at minute 3 of hours 2, 8, 14, 20 UTC (3 2,8,14,20 * * *).
// Computes upcoming occurrences for liturgies, meetings, day events and seasons
// in Africa/Cairo time, and acts as the SOLE WRITER of meta/push_plan.

import {
  batchGetDocs,
  getCachedAccessToken,
  isSoftDeleted,
  listCollection,
  setDocRest,
} from './firestore_rest.js';
import {
  formatTimeArabic,
  formatTimeLatin,
  getRemindersSpec,
  parseReminderSources,
  renderReminderTemplate,
} from './push_config.js';
import { effectiveMeetingsAt as _effectiveMeetingsAt } from './season_preset_eval.js';

/**
 * Normalizes a raw event key to its canonical topic key.
 * - Lowercases and replaces any char outside [a-z0-9-] with '-'
 * - Validates prefix: (lit|meeting|day|season)-
 * - Truncates ID part after prefix to at most 40 chars
 * Returns empty string if invalid.
 *
 * @param {string} rawEventKey
 * @returns {string} Canonical topic key or ''
 */
export function topicKey(rawEventKey) {
  if (!rawEventKey || typeof rawEventKey !== 'string') return '';
  const s = rawEventKey.trim().toLowerCase().replace(/[^a-z0-9-]/g, '-');
  const m = s.match(/^(lit|meeting|day|season)-([a-z0-9-]{1,40})/);
  if (!m) return '';
  return `${m[1]}-${m[2]}`;
}

/**
 * Maps a canonical eventKey or rawEventKey to its reminderSource ('lit', 'mtg', 'day').
 */
export function reminderSourceOf(rawEventKey) {
  if (rawEventKey.startsWith('lit-') || rawEventKey.startsWith('season-')) {
    return 'lit';
  }
  if (rawEventKey.startsWith('meeting-')) {
    return 'mtg';
  }
  if (rawEventKey.startsWith('day-')) {
    return 'day';
  }
  return '';
}

const CAIRO_PARTS_FORMATTER = new Intl.DateTimeFormat('en-US', {
  timeZone: 'Africa/Cairo',
  year: 'numeric',
  month: 'numeric',
  day: 'numeric',
  hour: 'numeric',
  minute: 'numeric',
  second: 'numeric',
  hour12: false,
});

const formatIsoDate = (year, month, day) =>
  `${year}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`;

/**
 * Gets date/time parts in Africa/Cairo timezone.
 */
export function getCairoParts(d) {
  const parts = CAIRO_PARTS_FORMATTER.formatToParts(d);
  const map = {};
  for (const p of parts) {
    if (p.type !== 'literal') map[p.type] = parseInt(p.value, 10);
  }
  if (map.hour === 24) map.hour = 0;
  return map;
}

/**
 * Normalizes a Firestore date string or UTC timestampValue (Cairo midnight stored as UTC)
 * into a Cairo calendar ISO date ('YYYY-MM-DD').
 */
export function toCairoIsoDate(rawDate) {
  if (typeof rawDate !== 'string') return '';
  const trimmed = rawDate.trim();
  if (!trimmed) return '';
  if (/^\d{4}-\d{2}-\d{2}$/.test(trimmed)) return trimmed;
  const ms = Date.parse(trimmed);
  if (Number.isNaN(ms)) return '';
  const cp = getCairoParts(new Date(ms));
  return `${cp.year}-${String(cp.month).padStart(2, '0')}-${String(cp.day).padStart(2, '0')}`;
}

/**
 * Checks whether a Cairo calendar ISO date ('YYYY-MM-DD') falls within a
 * document's inclusive [validFrom, validUntil] window (absent/null = unbounded).
 *
 * @param {object} doc
 * @param {string} dayIso
 * @returns {boolean}
 */
export function isWithinValidity(doc, dayIso) {
  if (!doc || !dayIso) return true;
  const from = toCairoIsoDate(doc.validFrom);
  if (from && dayIso < from) return false;
  const until = toCairoIsoDate(doc.validUntil);
  if (until && dayIso > until) return false;
  return true;
}

/**
 * Converts Africa/Cairo wall time to a UTC Date object, handling Cairo DST transitions accurately.
 *
 * Egypt DST rules:
 * - Spring forward (last Friday of April, 00:00 -> 01:00 EEST): non-existent wall times
 *   in the 00:xx gap map forward by the transition offset (e.g. 00:30 -> same instant as 01:30 EEST).
 * - Fall back (last Thursday of October, 24:00 -> 23:00 EET): ambiguous 23:xx wall times
 *   resolve to the FIRST occurrence (EEST, UTC+3) so reminders never fire late.
 *
 * @param {number} year
 * @param {number} month 1-12
 * @param {number} day 1-31
 * @param {number} [hour=0]
 * @param {number} [minute=0]
 * @param {number} [second=0]
 * @returns {Date}
 */
export function cairoToUtc(year, month, day, hour = 0, minute = 0, second = 0) {
  const wallMs = Date.UTC(year, month - 1, day, hour, minute, second);
  const offsetAt = (t) => {
    const c = getCairoParts(new Date(t));
    return Date.UTC(c.year, c.month - 1, c.day, c.hour, c.minute, c.second) - t;
  };
  // Sample 3 hours earlier (max Cairo offset, UTC+3) so ambiguous fall-back times hit the first (EEST) occurrence.
  const o1 = offsetAt(wallMs - 3 * 3600000);
  const g1 = wallMs - o1;
  const o2 = offsetAt(g1);
  if (o2 === o1) return new Date(g1);
  // If o2 !== o1, either g1 crossed into a different offset (g2 round-trips)
  // or wallMs is in a spring-forward gap where g1 already maps forward.
  const g2 = wallMs - o2;
  if (offsetAt(g2) === o2) return new Date(g2);
  return new Date(g1);
}

/**
 * Computes 10-hex SHA-1 hash for a DayEvent fallback id.
 */
export async function computeDayEventHashId(date, start, titleAr) {
  const raw = `${date.trim()}\u001f${start.trim()}\u001f${titleAr.trim().normalize('NFC')}`;
  const data = new TextEncoder().encode(raw);
  const hashBuffer = await crypto.subtle.digest('SHA-1', data);
  const hashArray = Array.from(new Uint8Array(hashBuffer));
  return hashArray
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('')
    .slice(0, 10);
}

/**
 * Decodes 17-field dayEvent strings from settings/features.
 */
export async function decodeDayEvents(dayEventStrings = []) {
  const events = [];
  for (const s of dayEventStrings) {
    if (!s || typeof s !== 'string') continue;
    const parts = s.split('\u001f');
    if (parts.length < 13) continue;

    const date = (parts[0] || '').trim();
    let endDate = (parts[1] || '').trim() || date;
    if (endDate < date) endDate = date;
    const start = (parts[2] || '').trim();
    const end = (parts[3] || '').trim();
    const titleAr = (parts[4] || '').trim();
    const titleEn = (parts[5] || '').trim();
    const link = (parts[12] || '').trim();

    // 17th field is persistent ID (ADR-059)
    let id = (parts[16] || '').trim();
    if (!id) {
      id = await computeDayEventHashId(date, start, titleAr);
    }

    events.push({
      id,
      date,
      endDate,
      start,
      end,
      titleAr,
      titleEn,
      link,
    });
  }
  return events;
}

const isDocVisible = (d) => Boolean(d && !isSoftDeleted(d) && d.hidden !== true && d.visible !== false);

const seasonKeyOf = (s) => s.data?.key || s.id;

const isoWeekdayOf = (isoDateStr) => {
  const [year, month, day] = isoDateStr.split('-').map((x) => parseInt(x, 10));
  return new Date(Date.UTC(year, month - 1, day)).getUTCDay() || 7;
};

const doesSeasonReplaceOnDay = (seasonData, isoDateStr, weekday) => {
  if (seasonData?.replacesRegular !== false) return true;
  const isoDay = weekday ?? isoWeekdayOf(isoDateStr);
  if (Array.isArray(seasonData?.replaceWeekdays) && seasonData.replaceWeekdays.includes(isoDay)) return true;
  return Array.isArray(seasonData?.replaceDates) && seasonData.replaceDates.includes(isoDateStr);
};

/**
 * Steps a Cairo calendar date by [offsetDays] using UTC calendar math (DST-safe).
 */
export function stepCairoDate(instant, offsetDays = 0) {
  const cp = getCairoParts(instant);
  const d = new Date(Date.UTC(cp.year, cp.month - 1, cp.day + offsetDays));
  return {
    year: d.getUTCFullYear(),
    month: d.getUTCMonth() + 1,
    day: d.getUTCDate(),
  };
}

const parseMsOrNull = (val) => {
  if (!val) return null;
  const ms = Date.parse(val);
  return Number.isNaN(ms) ? null : ms;
};

function _isFutureSeasonAnnounced(seasonData, nowMs) {
  if (seasonData.announceUpcoming === false) return false;
  const afMs = parseMsOrNull(seasonData.announceFrom);
  return afMs === null || nowMs >= afMs;
}

function _hasEndedBeforeDay(seasonData, dayRef) {
  const eMs = parseMsOrNull(seasonData.endsAt);
  if (eMs === null) return false;
  const dayStartMs = cairoToUtc(dayRef.year, dayRef.month, dayRef.day, 0, 0).getTime();
  return eMs <= dayStartMs;
}

function _hasEndedBeforeToday(seasonData, nowMs) {
  const cp = getCairoParts(new Date(nowMs));
  return _hasEndedBeforeDay(seasonData, cp);
}

/**
 * Whether an active, visible season should be announced to visitors at [nowMs] (ADR-139).
 */
export function isSeasonAnnounced(seasonData, nowMs) {
  if (!seasonData || seasonData.active !== true) return false;
  if (!isDocVisible(seasonData)) return false;
  const sMs = parseMsOrNull(seasonData.startsAt);
  if (sMs !== null && nowMs < sMs) return _isFutureSeasonAnnounced(seasonData, nowMs);
  return !_hasEndedBeforeToday(seasonData, nowMs);
}

/**
 * Seasons eligible for `prevDay` overnight carryover when viewed at `nowMs` (ADR-197):
 * mirrors `carryoverSeasonsForPriorDay` in `lib/domain/season_schedule.dart`.
 */
export function carryoverSeasonsForPriorDay(seasons, prevDay, nowMs) {
  if (!Number.isFinite(nowMs)) return seasons;
  return seasons.filter((s) => {
    const d = s?.data;
    if (!d || d.active !== true || !isDocVisible(d)) return false;
    if (isSeasonAnnounced(d, nowMs)) return true;
    const sMs = parseMsOrNull(d.startsAt);
    return (sMs === null || nowMs >= sMs) && !_hasEndedBeforeDay(d, prevDay);
  });
}

function _announcedSeasonsAt(seasons, nowMs) {
  if (!Number.isFinite(nowMs)) return seasons;
  return seasons.filter((s) => isSeasonAnnounced(s.data, nowMs));
}

/**
 * Half-open [startsAt, endsAt) season check at [instantMs].
 */
export function isSeasonActiveAtMs(seasonData, instantMs) {
  if (!seasonData || seasonData.active !== true || !isDocVisible(seasonData)) return false;
  const sMs = parseMsOrNull(seasonData.startsAt);
  if (sMs !== null && instantMs < sMs) return false;
  const eMs = parseMsOrNull(seasonData.endsAt);
  return eMs === null || instantMs < eMs;
}

function isSeasonActiveInBounds(seasonData, dayStartMs, dayEndMs) {
  if (!seasonData || seasonData.active !== true || !isDocVisible(seasonData)) return false;
  const sMs = parseMsOrNull(seasonData.startsAt);
  if (sMs !== null && sMs >= dayEndMs) return false;
  const eMs = parseMsOrNull(seasonData.endsAt);
  return eMs === null || eMs > dayStartMs;
}

function getCachedDayBounds(dayBoundsCache, year, month, day) {
  const key = formatIsoDate(year, month, day);
  const cached = dayBoundsCache.get(key);
  if (cached) return cached;
  const dayStartMs = cairoToUtc(year, month, day, 0, 0).getTime();
  const next = new Date(Date.UTC(year, month - 1, day + 1));
  const dayEndMs = cairoToUtc(
    next.getUTCFullYear(),
    next.getUTCMonth() + 1,
    next.getUTCDate(),
    0,
    0,
  ).getTime();
  const bounds = { dayStartMs, dayEndMs };
  dayBoundsCache.set(key, bounds);
  return bounds;
}

function isSeasonActiveOnDayCached(index, seasonData, dayRef) {
  if (!seasonData || seasonData.active !== true || !isDocVisible(seasonData)) return false;
  const { dayStartMs, dayEndMs } = getCachedDayBounds(
    index.dayBoundsCache,
    dayRef.year,
    dayRef.month,
    dayRef.day,
  );
  return isSeasonActiveInBounds(seasonData, dayStartMs, dayEndMs);
}

/**
 * Half-open [startsAt, endsAt) season overlap with Cairo day [year-month-day].
 */
export function isSeasonActiveOnCairoDay(seasonData, year, month, day) {
  if (!seasonData || seasonData.active !== true || !isDocVisible(seasonData)) return false;
  const dayStartMs = cairoToUtc(year, month, day, 0, 0).getTime();
  const next = new Date(Date.UTC(year, month - 1, day + 1));
  const dayEndMs = cairoToUtc(
    next.getUTCFullYear(),
    next.getUTCMonth() + 1,
    next.getUTCDate(),
    0,
    0,
  ).getTime();
  return isSeasonActiveInBounds(seasonData, dayStartMs, dayEndMs);
}

/**
 * Computes UTC start/end timestamps for a liturgy on a Cairo calendar date.
 * Overnight end times roll to day + 1 via cairoToUtc (DST-safe).
 */
export function computeServiceWindowUtc(data, year, month, day) {
  const startStr = (data?.start || '').trim();
  if (!startStr) return null;
  const [sh, sm] = startStr.split(':').map((x) => parseInt(x, 10));
  if (Number.isNaN(sh) || Number.isNaN(sm)) return null;
  const serviceStart = cairoToUtc(year, month, day, sh, sm);
  const serviceStartMs = serviceStart.getTime();
  const [eh, em] = (data.end || '').trim()
    ? data.end.trim().split(':').map((x) => parseInt(x, 10))
    : [Number.NaN, Number.NaN];
  let serviceEndMs;
  if (!Number.isNaN(eh) && !Number.isNaN(em)) {
    const endDayOffset = eh * 60 + em <= sh * 60 + sm ? 1 : 0;
    serviceEndMs = cairoToUtc(year, month, day + endDayOffset, eh, em).getTime();
  } else {
    serviceEndMs = cairoToUtc(year, month, day, sh, sm + 120).getTime();
  }
  return { startStr, serviceStart, serviceStartMs, serviceEndMs };
}

/**
 * Returns true if a sample:true candidate is overlapped by any non-sample candidate (cross-season).
 */
export function hasOverlappingRealSeasonService(candidate, allCandidates) {
  if (candidate?.lit?.sample !== true) return false;
  return allCandidates.some(
    (c) => c?.lit?.sample !== true && c.startMs < candidate.endMs && candidate.startMs < c.endMs,
  );
}

function createPlannerIndex(liturgies, seasons, nowMs) {
  const regularLiturgies = [];
  const seasonalByKey = new Map();
  for (const lit of liturgies) {
    const data = lit.data || {};
    if (!isDocVisible(data)) continue;
    const entry = { id: lit.id, data, dateIso: toCairoIsoDate(data.date) };
    if (!data.seasonKey) {
      regularLiturgies.push(entry);
      continue;
    }
    let list = seasonalByKey.get(data.seasonKey);
    if (!list) {
      list = [];
      seasonalByKey.set(data.seasonKey, list);
    }
    list.push(entry);
  }
  return {
    rawSeasons: seasons,
    announceNowMs: nowMs,
    visibleSeasons: _announcedSeasonsAt(seasons, nowMs),
    regularLiturgies,
    seasonalByKey,
    dayBoundsCache: new Map(),
    realServicesCache: new Map(),
    dayCandidatesCache: new Map(),
    carryoverCandidatesCache: new Map(),
  };
}

function isRealSeasonalService(s, entry, index) {
  const ld = entry.data;
  if (ld.sample === true || !(ld.start || '').trim()) return false;
  if (!entry.dateIso) return true;
  const [ly, lm, lday] = entry.dateIso.split('-').map((x) => Number.parseInt(x, 10));
  if (!isSeasonActiveOnDayCached(index, s.data, { year: ly, month: lm, day: lday })) return false;
  const win = computeServiceWindowUtc(ld, ly, lm, lday);
  return win != null && isSeasonActiveAtMs(s.data, win.serviceStartMs);
}

function seasonHasRealServices(s, index) {
  const cached = index.realServicesCache.get(s);
  if (cached !== undefined) return cached;
  const list = index.seasonalByKey.get(seasonKeyOf(s)) || [];
  const result = list.some((entry) => isRealSeasonalService(s, entry, index));
  index.realServicesCache.set(s, result);
  return result;
}

function doesDatedServiceSuppress(s, other, win, dayCtx) {
  const od = other.data;
  if (od.sample === true || other.dateIso !== dayCtx.isoDateStr) return false;
  const oWin = computeServiceWindowUtc(od, dayCtx.year, dayCtx.month, dayCtx.day);
  if (!oWin || !isSeasonActiveAtMs(s.data, oWin.serviceStartMs)) return false;
  if (doesSeasonReplaceOnDay(s.data, dayCtx.isoDateStr)) return true;
  return win.serviceStartMs < oWin.serviceEndMs && oWin.serviceStartMs < win.serviceEndMs;
}

function isUndatedSeasonalSuppressed(s, cand, index, dayCtx) {
  const sKey = seasonKeyOf(s);
  const { data, dataDateIso, win } = cand;
  if (data.seasonKey !== sKey) return false;
  if (dataDateIso && data.sample !== true) return false;
  if (data.sample === true && seasonHasRealServices(s, index)) return true;
  if (!isSeasonActiveOnDayCached(index, s.data, dayCtx)) return false;
  const list = index.seasonalByKey.get(sKey) || [];
  return list.some((other) => doesDatedServiceSuppress(s, other, win, dayCtx));
}

function buildSeasonalCandidate(entry, index, activeSeasons, dayCtx) {
  const { data, dateIso: dataDateIso } = entry;
  if (dataDateIso && dataDateIso !== dayCtx.isoDateStr) return null;
  if (!dataDateIso && data.weekday !== dayCtx.weekday) return null;
  const win = computeServiceWindowUtc(data, dayCtx.year, dayCtx.month, dayCtx.day);
  if (!win) return null;
  const cand = { data, dataDateIso, win };
  const matchingSeasons = activeSeasons.filter(
    (s) =>
      seasonKeyOf(s) === data.seasonKey &&
      isSeasonActiveAtMs(s.data, win.serviceStartMs) &&
      !isUndatedSeasonalSuppressed(s, cand, index, dayCtx),
  );
  if (matchingSeasons.length === 0) return null;
  return {
    id: entry.id,
    lit: data,
    win,
    startMs: win.serviceStartMs,
    endMs: win.serviceEndMs,
    matchingSeasons,
  };
}

function collectSeasonalCandidatesWithSeasons(index, activeSeasons, dayCtx, cache) {
  const cached = cache.get(dayCtx.isoDateStr);
  if (cached) return cached;
  const candidates = [];
  const seenKeys = new Set(activeSeasons.map(seasonKeyOf));
  for (const sKey of seenKeys) {
    for (const entry of index.seasonalByKey.get(sKey) || []) {
      const built = buildSeasonalCandidate(entry, index, activeSeasons, dayCtx);
      if (built) candidates.push(built);
    }
  }
  cache.set(dayCtx.isoDateStr, candidates);
  return candidates;
}

function collectSeasonalCandidatesForDay(index, activeSeasons, dayCtx) {
  return collectSeasonalCandidatesWithSeasons(index, activeSeasons, dayCtx, index.dayCandidatesCache);
}

function compareCodeUnits(a, b) {
  if (a < b) return -1;
  return a > b ? 1 : 0;
}

function compareLatestStartMs(aStart, bStart) {
  if (aStart !== null && bStart !== null) return bStart - aStart;
  if (aStart === null && bStart === null) return 0;
  return aStart !== null ? -1 : 1;
}

function seasonWindowMeta(season) {
  const start = parseMsOrNull(season.data?.startsAt);
  const end = parseMsOrNull(season.data?.endsAt);
  const bounded = start !== null && end !== null;
  return {
    start,
    bounded,
    duration: bounded ? end - start : Infinity,
    key: seasonKeyOf(season),
    id: season.id || '',
  };
}

function compareReplacingSeasonMeta(a, b) {
  if (a.bounded !== b.bounded) return a.bounded ? -1 : 1;
  if (a.bounded && a.duration !== b.duration) return a.duration - b.duration;
  const startCmp = compareLatestStartMs(a.start, b.start);
  if (startCmp !== 0) return startCmp;
  const keyCmp = compareCodeUnits(a.key, b.key);
  return keyCmp !== 0 ? keyCmp : compareCodeUnits(a.id, b.id);
}

/**
 * Deterministic precedence comparator for overlapping replacing seasons:
 * 1. bounded [startsAt, endsAt) before unbounded,
 * 2. shorter duration first (both bounded),
 * 3. latest startsAt next,
 * 4. lexicographic key then id.
 */
function compareReplacingSeasons(a, b) {
  return compareReplacingSeasonMeta(seasonWindowMeta(a), seasonWindowMeta(b));
}

function winningReplacingSeasonAt(replacingSeasons, instantMs) {
  let best = null;
  for (const s of replacingSeasons) {
    if (!isSeasonActiveAtMs(s.data, instantMs)) continue;
    if (best === null || compareReplacingSeasons(s, best) < 0) best = s;
  }
  return best;
}

function addCandidateReplacingSeasons(cand, dayCtx, replacing) {
  for (const s of cand.matchingSeasons) {
    if (doesSeasonReplaceOnDay(s.data, dayCtx.isoDateStr, dayCtx.weekday)) {
      replacing.add(s);
    }
  }
}

function collectReplacingSeasonsForDay(activeSeasonsOnDay, candidates, dayCtx) {
  const replacing = collectReplacingSeasons(activeSeasonsOnDay, dayCtx.isoDateStr, dayCtx.weekday);
  for (const cand of candidates) {
    addCandidateReplacingSeasons(cand, dayCtx, replacing);
  }
  return replacing;
}

function collectRealReplacingSeasonsForDay(candidates, dayCtx) {
  const realReplacing = new Set();
  for (const cand of candidates) {
    if (cand.lit?.sample !== true) addCandidateReplacingSeasons(cand, dayCtx, realReplacing);
  }
  return realReplacing;
}

function filterCandidatesBySeasonPrecedence(candidates, realReplacing) {
  if (candidates.length === 0 || realReplacing.size === 0) return candidates;
  return candidates.filter((cand) => {
    const winner = winningReplacingSeasonAt(realReplacing, cand.startMs);
    return winner === null || cand.matchingSeasons.includes(winner);
  });
}

function collectOvernightCarryover(index, dayCtx) {
  const prev = new Date(Date.UTC(dayCtx.year, dayCtx.month - 1, dayCtx.day - 1));
  const pYear = prev.getUTCFullYear();
  const pMonth = prev.getUTCMonth() + 1;
  const pDay = prev.getUTCDate();
  const prevCtx = {
    year: pYear,
    month: pMonth,
    day: pDay,
    isoDateStr: formatIsoDate(pYear, pMonth, pDay),
    weekday: prev.getUTCDay() || 7,
  };
  let rawPrevCandidates = index.carryoverCandidatesCache.get(prevCtx.isoDateStr);
  if (!rawPrevCandidates) {
    const carryoverSeasons = carryoverSeasonsForPriorDay(index.rawSeasons, prevCtx, index.announceNowMs);
    const prevActive = carryoverSeasons.filter((s) => isSeasonActiveOnDayCached(index, s.data, prevCtx));
    rawPrevCandidates = collectSeasonalCandidatesWithSeasons(index, prevActive, prevCtx, index.carryoverCandidatesCache);
  }
  if (rawPrevCandidates.length === 0) return [];
  const prevRealReplacing = collectRealReplacingSeasonsForDay(rawPrevCandidates, prevCtx);
  const prevCandidates = filterCandidatesBySeasonPrecedence(rawPrevCandidates, prevRealReplacing);
  const { dayStartMs } = getCachedDayBounds(index.dayBoundsCache, dayCtx.year, dayCtx.month, dayCtx.day);
  return prevCandidates.filter(
    (c) => !hasOverlappingRealSeasonService(c, prevCandidates) && c.endMs > dayStartMs,
  );
}

function isEligibleRegularReplacesDayMass(od, targetData) {
  if (!od || !isDocVisible(od) || od.seasonKey) return false;
  if ((od.type || 'mass') !== 'mass' || od.replacesDay !== true) return false;
  return !(od.sample === true && targetData.sample !== true);
}

function matchesEntryOnDay(entry, od, dayCtx) {
  const oDateIso = entry.dateIso !== undefined ? entry.dateIso : toCairoIsoDate(od.date);
  if (oDateIso) return oDateIso === dayCtx.isoDateStr;
  return od.weekday === dayCtx.weekday && isWithinValidity(od, dayCtx.isoDateStr);
}

function matchesRegularReplacesDayOnDay(entry, data, dayCtx) {
  const od = entry?.data;
  if (!isEligibleRegularReplacesDayMass(od, data)) return false;
  if (!matchesEntryOnDay(entry, od, dayCtx)) return false;
  return computeServiceWindowUtc(od, dayCtx.year, dayCtx.month, dayCtx.day) !== null;
}

/**
 * Mirrors Dart `_isSupersededByRegularReplacesDay`: suppresses a regular mass
 * without `replacesDay: true` when another visible regular mass on the same
 * Cairo day has `replacesDay: true`, a valid start time, and passes the
 * real-over-sample guard.
 */
export function isSupersededByRegularReplacesDay(data, regularLiturgies, dayCtx) {
  if (!data || (data.type || 'mass') !== 'mass' || data.replacesDay === true) return false;
  return regularLiturgies.some((entry) => matchesRegularReplacesDayOnDay(entry, data, dayCtx));
}

function isSupersededByAdditiveCandidate(cand, data, litType, win) {
  if (cand.lit.sample === true && data.sample !== true) return false;
  const overlaps = win.serviceStartMs < cand.endMs && cand.startMs < win.serviceEndMs;
  if (litType === 'vespers' || litType === 'praise') return overlaps;
  if (litType !== 'mass' || !isSeasonActiveAtMs(cand.season.data, win.serviceStartMs)) return false;
  return cand.lit.replacesDay === true || ((cand.lit.type || 'mass') === 'mass' && overlaps);
}

function isRegularLiturgySuperseded(data, win, ctx) {
  const { replacingSeasons, additiveSeasonalCandidates, overnightCarryover, regularLiturgies, dayCtx } = ctx;
  const { serviceStartMs, serviceEndMs } = win;
  if (Array.from(replacingSeasons).some((s) => isSeasonActiveAtMs(s.data, serviceStartMs))) return true;
  if (
    overnightCarryover.some(
      (c) => !(c.lit.sample === true && data.sample !== true) && serviceStartMs < c.endMs && c.startMs < serviceEndMs,
    )
  ) {
    return true;
  }
  const litType = data.type || 'mass';
  if (additiveSeasonalCandidates.some((cand) => isSupersededByAdditiveCandidate(cand, data, litType, win))) {
    return true;
  }
  return Boolean(regularLiturgies && dayCtx && isSupersededByRegularReplacesDay(data, regularLiturgies, dayCtx));
}

function applySeasonalCandidateWindows(cand, dayCtx, additiveSeasonalCandidates) {
  if (cand.hidden) return;
  for (const s of cand.matchingSeasons) {
    if (!doesSeasonReplaceOnDay(s.data, dayCtx.isoDateStr, dayCtx.weekday)) {
      additiveSeasonalCandidates.push({
        season: s,
        lit: cand.lit,
        startMs: cand.startMs,
        endMs: cand.endMs,
      });
    }
  }
}

function buildRegularOccurrenceIfActive(entry, dayCtx, supCtx, nowMs) {
  const { data, dateIso: litDateIso } = entry;
  if (litDateIso && litDateIso !== dayCtx.isoDateStr) return null;
  if (!litDateIso && (data.weekday !== dayCtx.weekday || !isWithinValidity(data, dayCtx.isoDateStr))) return null;
  const win = computeServiceWindowUtc(data, dayCtx.year, dayCtx.month, dayCtx.day);
  if (!win || win.serviceStartMs < nowMs - 60000) return null;
  if (isRegularLiturgySuperseded(data, win, supCtx)) return null;
  return { id: entry.id, data, ...win, isSeasonal: false, isRecurring: !litDateIso };
}

function collectReplacingSeasons(activeSeasonsOnDay, isoDateStr, weekday) {
  return new Set(
    activeSeasonsOnDay.filter(
      (s) => doesSeasonReplaceOnDay(s.data, isoDateStr, weekday) && s.data?.startsAt && s.data?.endsAt,
    ),
  );
}

function resolveDayPlanInternal({ liturgies, seasons, year, month, day, announceNowMs, minStartMs, _index }) {
  const isoDateStr = formatIsoDate(year, month, day);
  const weekday = isoWeekdayOf(isoDateStr);
  const dayCtx = { year, month, day, isoDateStr, weekday };
  const index = _index || createPlannerIndex(liturgies, seasons, announceNowMs);
  const activeSeasonsOnDay = index.visibleSeasons.filter((s) => isSeasonActiveOnDayCached(index, s.data, dayCtx));
  const rawCandidates = collectSeasonalCandidatesForDay(index, activeSeasonsOnDay, dayCtx);
  const replacingSeasons = collectReplacingSeasonsForDay(activeSeasonsOnDay, rawCandidates, dayCtx);
  const realReplacingSeasons = collectRealReplacingSeasonsForDay(rawCandidates, dayCtx);
  const candidates = filterCandidatesBySeasonPrecedence(rawCandidates, realReplacingSeasons);
  const overnightCarryover = collectOvernightCarryover(index, dayCtx);
  const additiveSeasonalCandidates = [];
  const occurrences = [];

  for (const cand of candidates) {
    cand.hidden = hasOverlappingRealSeasonService(cand, candidates);
    applySeasonalCandidateWindows(cand, dayCtx, additiveSeasonalCandidates);
    if (!cand.hidden && cand.win.serviceStartMs >= minStartMs) {
      occurrences.push({ id: cand.id, data: cand.lit, ...cand.win, isSeasonal: true, isRecurring: false });
    }
  }

  const supCtx = {
    replacingSeasons,
    additiveSeasonalCandidates,
    overnightCarryover,
    regularLiturgies: index.regularLiturgies,
    dayCtx,
  };
  const supersededRegular = [];
  for (const entry of index.regularLiturgies) {
    const occ = buildRegularOccurrenceIfActive(entry, dayCtx, supCtx, minStartMs);
    if (occ) {
      occurrences.push(occ);
    } else if (isRegularSupersededBySeasonOnDay(entry, dayCtx, supCtx)) {
      supersededRegular.push({ id: entry.id, data: entry.data });
    }
  }

  occurrences.sort((a, b) => a.serviceStartMs - b.serviceStartMs);
  return { occurrences, overnightCarryover, supersededRegular, dayCtx, index };
}

function isRegularSupersededBySeasonOnDay(entry, dayCtx, supCtx) {
  const { data, dateIso: litDateIso } = entry;
  if (litDateIso) return false;
  if (data.weekday !== dayCtx.weekday || !isWithinValidity(data, dayCtx.isoDateStr)) return false;
  const win = computeServiceWindowUtc(data, dayCtx.year, dayCtx.month, dayCtx.day);
  if (!win) return false;
  return isRegularLiturgySuperseded(data, win, { ...supCtx, regularLiturgies: null });
}

/**
 * Plans seasonal and regular liturgy occurrences for one Cairo calendar day.
 */
export function planOccurrencesForCairoDay({ liturgies, seasons, year, month, day, nowMs = -Infinity, _index }) {
  const minStartMs = Number.isFinite(nowMs) ? nowMs - 60000 : -Infinity;
  return resolveDayPlanInternal({
    liturgies,
    seasons,
    year,
    month,
    day,
    announceNowMs: nowMs,
    minStartMs,
    _index,
  }).occurrences;
}

/**
 * Structured day-schedule snapshot mirroring Dart `resolveAssistantDaySchedules`
 * (ADR-197): resolves `occurrences`, `ongoingFromPreviousDay`, and
 * `supersededRegular` from raw `seasons` and `nowMs`.
 */
export function planDayScheduleSnapshot({
  liturgies,
  seasons,
  year,
  month,
  day,
  nowMs = Date.now(),
  offset = 0,
  _index,
}) {
  const plan = resolveDayPlanInternal({
    liturgies,
    seasons,
    year,
    month,
    day,
    announceNowMs: nowMs,
    minStartMs: -Infinity,
    _index,
  });
  const { dayStartMs } = getCachedDayBounds(plan.index.dayBoundsCache, year, month, day);
  const cutoffMs = offset === 0 && Number.isFinite(nowMs) ? Math.max(dayStartMs, nowMs) : dayStartMs;
  const ongoingFromPreviousDay = plan.overnightCarryover
    .filter((c) => c.endMs > cutoffMs)
    .map((c) => ({ id: c.id, data: c.lit, ...c.win, isSeasonal: true, isRecurring: false }));
  return {
    occurrences: plan.occurrences,
    ongoingFromPreviousDay,
    supersededRegular: plan.supersededRegular,
    _index: plan.index,
  };
}

const REMINDER_LEADS = [0, 5, 10, 15, 30, 60, 120, 180, 1440];

function isValidityExpired(data, todayCairoIso) {
  const from = toCairoIsoDate(data.validFrom);
  const until = toCairoIsoDate(data.validUntil);
  return Boolean(until && (until < todayCairoIso || (from && until < from)));
}

function collectActiveEventKeys(liturgies, meetings, dayEvents, todayCairoIso) {
  const keys = new Set();
  for (const l of liturgies) {
    const ld = l.data || {};
    const isRegularWeekly = !ld.seasonKey && !toCairoIsoDate(ld.date);
    if (!isDocVisible(ld) || (isRegularWeekly && isValidityExpired(ld, todayCairoIso))) continue;
    const t = topicKey(`lit-${l.id}`);
    if (t) keys.add(t);
  }
  for (const m of meetings) {
    const md = m.data || {};
    if (!isDocVisible(md) || (md.weekday != null && isValidityExpired(md, todayCairoIso))) continue;
    const t = topicKey(`meeting-${m.id}`);
    if (t) keys.add(t);
  }
  for (const de of dayEvents) {
    const t = topicKey(`day-${de.id}`);
    if (t) keys.add(t);
  }
  return Array.from(keys);
}

function _buildReminderPlanItem(opts) {
  const { tKey, serviceStart, startStr, link, isRecurring, dayCtx, eventAr, eventEn, placeAr, placeEn } = opts;
  const { isoDateStr, yyyymmdd, remindersSpec } = dayCtx;
  const timeAr = formatTimeArabic(startStr);
  const timeEn = formatTimeLatin(startStr);
  const varsAr = { event: eventAr, time: timeAr, place: placeAr, date: isoDateStr };
  const varsEn = { event: eventEn, time: timeEn, place: placeEn, date: isoDateStr };
  return {
    tKey,
    startsAtUtc: serviceStart.toISOString(),
    serviceStartMs: serviceStart.getTime(),
    leads: REMINDER_LEADS,
    languages: ['ar', 'en'],
    titleAr: renderReminderTemplate(remindersSpec.titleAr, varsAr),
    titleEn: renderReminderTemplate(remindersSpec.titleEn, varsEn),
    bodyAr: renderReminderTemplate(remindersSpec.bodyAr, varsAr),
    bodyEn: renderReminderTemplate(remindersSpec.bodyEn, varsEn),
    tplVars: { eventAr, eventEn, timeAr, timeEn, placeAr, placeEn, date: isoDateStr },
    link,
    isRecurring,
    yyyymmdd,
  };
}

function _trimmedOr(val, fallback) {
  const s = typeof val === 'string' ? val.trim() : '';
  return s || fallback;
}

function appendLiturgyReminders(reminderPlan, dayOccurrences, dayCtx) {
  for (const occ of dayOccurrences) {
    const { id, data, startStr, serviceStart, isSeasonal, isRecurring } = occ;
    const tKey = topicKey(`lit-${id}`);
    if (!tKey) continue;
    const placeAr = _trimmedOr(data.placeAr, '');
    reminderPlan.push(
      _buildReminderPlanItem({
        tKey,
        serviceStart,
        startStr,
        link: '/mass-schedule',
        isRecurring,
        dayCtx,
        eventAr: _trimmedOr(data.nameAr, isSeasonal ? 'خدمة موسمية' : 'القداس الإلهي'),
        eventEn: _trimmedOr(data.nameEn, isSeasonal ? 'Seasonal Service' : 'Divine Liturgy'),
        placeAr,
        placeEn: _trimmedOr(data.placeEn, placeAr),
      }),
    );
  }
}

/**
 * Whether meetings are shown at [instantMs] (ADR-141 / ADR-197): delegates to
 * `tool/season_preset_eval.js`.
 */
export function effectiveMeetingsAt(features, instantMs) {
  return _effectiveMeetingsAt(features, instantMs);
}

function formatMeetingReminder(mtgId, data, serviceStart, startStr, dayCtx) {
  const tKey = topicKey(`meeting-${mtgId}`);
  if (!tKey) return null;
  const eventAr = (data.nameAr || '').trim() || 'اجتماع الكنيسة';
  const eventEn = (data.nameEn || '').trim() || 'Church Meeting';
  const placeAr = (data.hallAr || '').trim();
  const placeEn = (data.hallEn || '').trim() || placeAr;
  return _buildReminderPlanItem({
    tKey,
    serviceStart,
    startStr,
    link: `/church-education/${encodeURIComponent(mtgId)}`,
    isRecurring: true,
    dayCtx,
    eventAr,
    eventEn,
    placeAr,
    placeEn,
  });
}

function buildMeetingReminder(mtg, dayCtx, nowMs) {
  const { year, month, day, weekday, isoDateStr, features } = dayCtx;
  const data = mtg.data || {};
  if (!isDocVisible(data) || data.weekday !== weekday) return null;
  if (!isWithinValidity(data, isoDateStr)) return null;
  const startStr = (data.start || '').trim();
  if (!startStr) return null;
  const [sh, sm] = startStr.split(':').map((x) => parseInt(x, 10));
  const serviceStart = cairoToUtc(year, month, day, sh, sm);
  const serviceStartMs = serviceStart.getTime();
  if (serviceStartMs < nowMs - 60000) return null;
  // ADR-141: no reminder while meetings are hidden at this occurrence;
  // collectActiveEventKeys still keeps meeting-{id} (no purge).
  if (!effectiveMeetingsAt(features, serviceStartMs)) return null;
  return formatMeetingReminder(mtg.id, data, serviceStart, startStr, dayCtx);
}

function appendMeetingReminders(reminderPlan, meetings, dayCtx, nowMs) {
  for (const mtg of meetings) {
    const item = buildMeetingReminder(mtg, dayCtx, nowMs);
    if (item) reminderPlan.push(item);
  }
}

function _buildDayEventReminder(de, dayCtx, nowMs) {
  const { year, month, day, isoDateStr } = dayCtx;
  if (isoDateStr < de.date || isoDateStr > de.endDate) return null;
  const startStr = _trimmedOr(de.start, '18:00');
  const [sh, sm] = startStr.split(':').map((x) => parseInt(x, 10));
  const serviceStart = cairoToUtc(year, month, day, sh, sm);
  if (serviceStart.getTime() < nowMs - 60000) return null;
  const tKey = topicKey(`day-${de.id}`);
  if (!tKey) return null;
  const eventAr = _trimmedOr(de.titleAr, 'مناسبة كنسية');
  return _buildReminderPlanItem({
    tKey,
    serviceStart,
    startStr,
    link: _trimmedOr(de.link, '/'),
    isRecurring: false,
    dayCtx,
    eventAr,
    eventEn: _trimmedOr(de.titleEn, eventAr),
    placeAr: '',
    placeEn: '',
  });
}

function appendDayEventReminders(reminderPlan, dayEvents, dayCtx, nowMs) {
  for (const de of dayEvents) {
    const item = _buildDayEventReminder(de, dayCtx, nowMs);
    if (item) reminderPlan.push(item);
  }
}

/**
 * Runs the occurrence planner cron job (Cron 3).
 *
 * @param {object} env Cloudflare Worker environment.
 * @param {object} [options={}] Optional test overrides.
 * @returns {Promise<object>} Summary of the planner run.
 */
export async function runPushReminderPlanner(env, options = {}) {
  const fetchImpl = options.fetchImpl || fetch;
  const now = options.now || new Date();
  const nowMs = now.getTime();
  const nowIso = now.toISOString();

  let rawSa = env.FIREBASE_SERVICE_ACCOUNT || options.serviceAccount;
  if (!rawSa && typeof process !== 'undefined' && process.env) {
    rawSa = process.env.FIREBASE_SERVICE_ACCOUNT;
  }
  if (!rawSa) {
    throw new Error('FIREBASE_SERVICE_ACCOUNT is required');
  }

  const sa = typeof rawSa === 'string' ? JSON.parse(rawSa) : rawSa;
  const projectId = env.FIREBASE_PROJECT_ID || sa.project_id || 'asafra-church-portal';

  const token = options.mintToken
    ? await options.mintToken(sa, fetchImpl, nowMs)
    : await getCachedAccessToken(sa, env, fetchImpl, nowMs);

  const [settingsDocs, liturgies, meetings, seasons] = await Promise.all([
    batchGetDocs(projectId, token, ['settings/features'], fetchImpl),
    listCollection(projectId, token, 'liturgies', fetchImpl),
    listCollection(projectId, token, 'meetings', fetchImpl),
    listCollection(projectId, token, 'seasons', fetchImpl),
  ]);

  const features = settingsDocs.get('settings/features')?.data || {};
  const enabledSources = parseReminderSources(features.reminderSources);
  const remindersSpec = getRemindersSpec(features);
  const dayEvents = await decodeDayEvents(features.dayEvents || []);
  const todayCp = getCairoParts(now);
  const todayCairoIso = `${todayCp.year}-${String(todayCp.month).padStart(2, '0')}-${String(todayCp.day).padStart(2, '0')}`;
  const activeEventKeys = collectActiveEventKeys(liturgies, meetings, dayEvents, todayCairoIso);
  const plannerIndex = enabledSources.has('lit') ? createPlannerIndex(liturgies, seasons, nowMs) : null;
  const reminderPlan = [];

  for (let offset = 0; offset <= 2; offset++) {
    const { year, month, day } = stepCairoDate(now, offset);
    const yyyymmdd = `${year}${String(month).padStart(2, '0')}${String(day).padStart(2, '0')}`;
    const isoDateStr = formatIsoDate(year, month, day);
    const weekday = new Date(Date.UTC(year, month - 1, day)).getUTCDay() || 7;
    const dayCtx = { year, month, day, weekday, isoDateStr, yyyymmdd, features, remindersSpec };

    if (enabledSources.has('lit')) {
      const dayOccurrences = planOccurrencesForCairoDay({
        liturgies,
        seasons,
        year,
        month,
        day,
        nowMs,
        _index: plannerIndex,
      });
      appendLiturgyReminders(reminderPlan, dayOccurrences, dayCtx);
    }
    if (enabledSources.has('mtg')) {
      appendMeetingReminders(reminderPlan, meetings, dayCtx, nowMs);
    }
    if (enabledSources.has('day')) {
      appendDayEventReminders(reminderPlan, dayEvents, dayCtx, nowMs);
    }
  }

  reminderPlan.sort((a, b) => a.serviceStartMs - b.serviceStartMs);

  try {
    await setDocRest(
      projectId,
      token,
      'meta/push_plan',
      {
        reminderPlan,
        activeEventKeys,
        lastPlanAt: nowIso,
      },
      fetchImpl,
    );
  } catch (err) {
    console.error('Failed to write meta/push_plan:', err);
    throw err;
  }

  return {
    status: 'ok',
    plannedCount: reminderPlan.length,
    activeEventKeysCount: activeEventKeys.length,
    lastPlanAt: nowIso,
  };
}
