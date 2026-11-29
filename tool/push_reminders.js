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

/**
 * Gets date/time parts in Africa/Cairo timezone.
 */
export function getCairoParts(d) {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: 'Africa/Cairo',
    year: 'numeric',
    month: 'numeric',
    day: 'numeric',
    hour: 'numeric',
    minute: 'numeric',
    second: 'numeric',
    hour12: false,
  }).formatToParts(d);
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

  let token = 'test-token';
  if (options.mintToken) {
    token = await options.mintToken(sa, fetchImpl, nowMs);
  } else {
    token = await getCachedAccessToken(sa, env, fetchImpl, nowMs);
  }

  // Read settings/features, liturgies, meetings, and seasons
  const [settingsDocs, liturgies, meetings, seasons] = await Promise.all([
    batchGetDocs(projectId, token, ['settings/features'], fetchImpl),
    listCollection(projectId, token, 'liturgies', fetchImpl),
    listCollection(projectId, token, 'meetings', fetchImpl),
    listCollection(projectId, token, 'seasons', fetchImpl),
  ]);

  const features = settingsDocs.get('settings/features')?.data || {};
  const dayEvents = await decodeDayEvents(features.dayEvents || []);

  const isVisible = (d) => d && !isSoftDeleted(d) && d.hidden !== true && d.visible !== false;

  const isSeasonActiveAtMs = (seasonData, instantMs) => {
    if (!seasonData || seasonData.active !== true || !isVisible(seasonData)) return false;
    if (seasonData.startsAt) {
      const sMs = Date.parse(seasonData.startsAt);
      if (!Number.isNaN(sMs) && instantMs < sMs) return false;
    }
    if (seasonData.endsAt) {
      const eMs = Date.parse(seasonData.endsAt);
      if (!Number.isNaN(eMs) && instantMs > eMs) return false;
    }
    return true;
  };

  const isSeasonActiveOnCairoDay = (seasonData, year, month, day) => {
    if (!seasonData || seasonData.active !== true || !isVisible(seasonData)) return false;
    const dayStartMs = cairoToUtc(year, month, day, 0, 0).getTime();
    const nextDay = new Date(Date.UTC(year, month - 1, day + 1));
    const dayEndMs = cairoToUtc(
      nextDay.getUTCFullYear(),
      nextDay.getUTCMonth() + 1,
      nextDay.getUTCDate(),
      0,
      0,
    ).getTime();
    if (seasonData.startsAt) {
      const sMs = Date.parse(seasonData.startsAt);
      if (!Number.isNaN(sMs) && sMs >= dayEndMs) return false;
    }
    if (seasonData.endsAt) {
      const eMs = Date.parse(seasonData.endsAt);
      if (!Number.isNaN(eMs) && eMs < dayStartMs) return false;
    }
    return true;
  };

  const doesSeasonReplaceOnDay = (seasonData, isoDateStr) => {
    if (seasonData?.replacesRegular !== false) return true;
    return Array.isArray(seasonData?.replaceDates) && seasonData.replaceDates.includes(isoDateStr);
  };

  const seasonKeyOf = (s) => s.data?.key || s.id;

  const computeServiceWindow = (data, year, month, day) => {
    const startStr = (data?.start || '').trim();
    if (!startStr) return null;
    const [sh, sm] = startStr.split(':').map((x) => parseInt(x, 10));
    if (Number.isNaN(sh) || Number.isNaN(sm)) return null;
    const serviceStart = cairoToUtc(year, month, day, sh, sm);
    const serviceStartMs = serviceStart.getTime();
    const [eh, em] = (data.end || '').trim()
      ? data.end.trim().split(':').map((x) => parseInt(x, 10))
      : [Number.NaN, Number.NaN];
    const endMinRaw = !Number.isNaN(eh) && !Number.isNaN(em) ? eh * 60 + em : sh * 60 + sm + 120;
    const startMin = sh * 60 + sm;
    const serviceEndMs = serviceStartMs + ((endMinRaw <= startMin ? endMinRaw + 1440 : endMinRaw) - startMin) * 60000;
    return { startStr, serviceStart, serviceStartMs, serviceEndMs };
  };

  const seasonHasRealServices = (s) => {
    const sKey = seasonKeyOf(s);
    return liturgies.some((l) => {
      const ld = l.data || {};
      if (!isVisible(ld) || ld.seasonKey !== sKey || ld.sample === true) return false;
      if (!(ld.start || '').trim()) return false;
      const lDateIso = toCairoIsoDate(ld.date);
      if (!lDateIso) return true;
      const [ly, lm, lday] = lDateIso.split('-').map((x) => parseInt(x, 10));
      if (!isSeasonActiveOnCairoDay(s.data, ly, lm, lday)) return false;
      const win = computeServiceWindow(ld, ly, lm, lday);
      return win != null && isSeasonActiveAtMs(s.data, win.serviceStartMs);
    });
  };

  const undatedSuppressedOn = (s, data, dataDateIso, isoDateStr, year, month, day, startMs, endMs) => {
    const sKey = seasonKeyOf(s);
    if (data.seasonKey !== sKey) return false;
    if (dataDateIso && data.sample !== true) return false;
    if (data.sample === true && seasonHasRealServices(s)) return true;
    for (const other of liturgies) {
      const od = other.data || {};
      if (!isVisible(od) || od.seasonKey !== sKey || od.sample === true) continue;
      const oDateIso = toCairoIsoDate(od.date);
      if (!oDateIso || oDateIso !== isoDateStr) continue;
      if (!isSeasonActiveOnCairoDay(s.data, year, month, day)) continue;
      const oWin = computeServiceWindow(od, year, month, day);
      if (!oWin || !isSeasonActiveAtMs(s.data, oWin.serviceStartMs)) continue;
      if (doesSeasonReplaceOnDay(s.data, isoDateStr)) return true;
      if (startMs < oWin.serviceEndMs && oWin.serviceStartMs < endMs) return true;
    }
    return false;
  };

  const activeEventKeysSet = new Set();
  const reminderPlan = [];
  const todayCp = getCairoParts(now);
  const todayCairoIso = `${todayCp.year}-${String(todayCp.month).padStart(2, '0')}-${String(todayCp.day).padStart(2, '0')}`;

  // Register all known active event keys (skip hidden or validity-expired docs)
  for (const l of liturgies) {
    const ld = l.data || {};
    if (!isVisible(ld)) continue;
    const isRegularWeekly = !ld.seasonKey && !toCairoIsoDate(ld.date);
    if (isRegularWeekly) {
      const from = toCairoIsoDate(ld.validFrom);
      const until = toCairoIsoDate(ld.validUntil);
      if (until && (until < todayCairoIso || (from && until < from))) continue;
    }
    const t = topicKey(`lit-${l.id}`);
    if (t) activeEventKeysSet.add(t);
  }
  for (const m of meetings) {
    const md = m.data || {};
    if (!isVisible(md)) continue;
    if (md.weekday != null) {
      const from = toCairoIsoDate(md.validFrom);
      const until = toCairoIsoDate(md.validUntil);
      if (until && (until < todayCairoIso || (from && until < from))) continue;
    }
    const t = topicKey(`meeting-${m.id}`);
    if (t) activeEventKeysSet.add(t);
  }
  for (const de of dayEvents) {
    const t = topicKey(`day-${de.id}`);
    if (t) activeEventKeysSet.add(t);
  }

  // Plan upcoming occurrences across the next 3 days (today, tomorrow, day after)
  for (let offset = 0; offset <= 2; offset++) {
    // Current target day in Cairo
    const targetDate = new Date(now.getTime() + offset * 86400 * 1000);
    const cp = getCairoParts(targetDate);
    const year = cp.year;
    const month = cp.month;
    const day = cp.day;
    const yyyymmdd = `${year}${String(month).padStart(2, '0')}${String(day).padStart(2, '0')}`;
    const isoDateStr = `${year}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
    const weekday = new Date(Date.UTC(year, month - 1, day)).getUTCDay() || 7; // ISO 1-7 (Mon-Sun)

    const activeSeasonsOnDay = seasons.filter((s) => isSeasonActiveOnCairoDay(s.data, year, month, day));
    const replacingSeasons = new Set(
      activeSeasonsOnDay.filter((s) => s.data?.replacesRegular !== false && s.data?.startsAt && s.data?.endsAt),
    );
    const additiveSeasonalCandidates = [];

    // 1. Seasonal liturgies active on this day & matching an active season
    for (const lit of liturgies) {
      const data = lit.data || {};
      if (!isVisible(data)) continue;
      if (!data.seasonKey) continue;
      const litDateIso = toCairoIsoDate(data.date);
      if (litDateIso) {
        if (litDateIso !== isoDateStr) continue;
      } else if (data.weekday !== weekday) {
        continue;
      }

      const win = computeServiceWindow(data, year, month, day);
      if (!win) continue;
      const { startStr, serviceStart, serviceStartMs, serviceEndMs } = win;

      const matchingSeasons = activeSeasonsOnDay.filter(
        (s) =>
          seasonKeyOf(s) === data.seasonKey &&
          isSeasonActiveAtMs(s.data, serviceStartMs) &&
          !undatedSuppressedOn(s, data, litDateIso, isoDateStr, year, month, day, serviceStartMs, serviceEndMs),
      );
      if (matchingSeasons.length === 0) continue;

      for (const s of matchingSeasons) {
        if (doesSeasonReplaceOnDay(s.data, isoDateStr)) {
          replacingSeasons.add(s);
        } else {
          additiveSeasonalCandidates.push({
            season: s,
            lit: data,
            startMs: serviceStartMs,
            endMs: serviceEndMs,
          });
        }
      }

      if (serviceStartMs < nowMs - 60000) continue;

      const rawKey = `lit-${lit.id}`;
      const tKey = topicKey(rawKey);
      if (!tKey) continue;

      reminderPlan.push({
        tKey,
        startsAtUtc: serviceStart.toISOString(),
        serviceStartMs,
        leads: [0, 5, 10, 15, 30, 60, 120, 180, 1440],
        languages: ['ar', 'en'],
        titleAr: data.nameAr || 'خدمة موسمية',
        titleEn: data.nameEn || 'Seasonal Service',
        bodyAr: `تبدأ ${data.nameAr || 'الخدمة'} الساعة ${startStr}`,
        bodyEn: `${data.nameEn || 'Service'} starts at ${startStr}`,
        link: '/mass-schedule',
        isRecurring: false,
        yyyymmdd,
      });
    }

    // 2. Regular liturgies matching this date or weekday (unless replaced by active season)
    for (const lit of liturgies) {
      const data = lit.data || {};
      if (!isVisible(data)) continue;
      if (data.seasonKey) continue; // Seasonal liturgies handled above
      const litDateIso = toCairoIsoDate(data.date);
      if (litDateIso) {
        if (litDateIso !== isoDateStr) continue;
      } else {
        if (data.weekday !== weekday) continue;
        if (!isWithinValidity(data, isoDateStr)) continue;
      }
      const win = computeServiceWindow(data, year, month, day);
      if (!win) continue;
      const { startStr, serviceStart, serviceStartMs, serviceEndMs } = win;

      // Skip services in the past
      if (serviceStartMs < nowMs - 60000) continue;

      // Skip regular services superseded by an active overriding season or overlapping additive mass/service
      let superseded = false;
      for (const s of replacingSeasons) {
        if (isSeasonActiveAtMs(s.data, serviceStartMs)) {
          superseded = true;
          break;
        }
      }
      if (!superseded && additiveSeasonalCandidates.length > 0) {
        const litType = data.type || 'mass';
        for (const cand of additiveSeasonalCandidates) {
          if (cand.lit.sample === true && data.sample !== true) continue;
          const overlaps = serviceStartMs < cand.endMs && cand.startMs < serviceEndMs;
          if (litType === 'mass' && isSeasonActiveAtMs(cand.season.data, serviceStartMs)) {
            if (cand.lit.replacesDay === true || ((cand.lit.type || 'mass') === 'mass' && overlaps)) {
              superseded = true;
              break;
            }
          } else if ((litType === 'vespers' || litType === 'praise') && overlaps) {
            superseded = true;
            break;
          }
        }
      }
      if (superseded) continue;

      const rawKey = `lit-${lit.id}`;
      const tKey = topicKey(rawKey);
      if (!tKey) continue;

      reminderPlan.push({
        tKey,
        startsAtUtc: serviceStart.toISOString(),
        serviceStartMs,
        leads: [0, 5, 10, 15, 30, 60, 120, 180, 1440],
        languages: ['ar', 'en'],
        titleAr: data.nameAr || 'القداس الإلهي',
        titleEn: data.nameEn || 'Divine Liturgy',
        bodyAr: `يبدأ ${data.nameAr || 'القداس'} الساعة ${startStr} بكنيسة القديسين`,
        bodyEn: `${data.nameEn || 'Liturgy'} starts at ${startStr} at Saints Church`,
        link: '/mass-schedule',
        isRecurring: !litDateIso,
        yyyymmdd,
      });
    }

    // 3. Weekly meetings matching this weekday
    for (const mtg of meetings) {
      const data = mtg.data || {};
      if (!isVisible(data)) continue;
      if (data.weekday !== weekday) continue;
      if (!isWithinValidity(data, isoDateStr)) continue;
      const startStr = (data.start || '').trim();
      if (!startStr) continue;

      const [sh, sm] = startStr.split(':').map((x) => parseInt(x, 10));
      const serviceStart = cairoToUtc(year, month, day, sh, sm);
      const serviceStartMs = serviceStart.getTime();

      if (serviceStartMs < nowMs - 60000) continue;

      const rawKey = `meeting-${mtg.id}`;
      const tKey = topicKey(rawKey);
      if (!tKey) continue;

      reminderPlan.push({
        tKey,
        startsAtUtc: serviceStart.toISOString(),
        serviceStartMs,
        leads: [0, 5, 10, 15, 30, 60, 120, 180, 1440],
        languages: ['ar', 'en'],
        titleAr: data.nameAr || 'اجتماع الكنيسة',
        titleEn: data.nameEn || 'Church Meeting',
        bodyAr: `يبدأ ${data.nameAr || 'الاجتماع'} الساعة ${startStr}`,
        bodyEn: `${data.nameEn || 'Meeting'} starts at ${startStr}`,
        link: `/church-education/${encodeURIComponent(mtg.id)}`,
        isRecurring: true,
        yyyymmdd,
      });
    }

    // 4. Day events on this date
    for (const de of dayEvents) {
      if (isoDateStr < de.date || isoDateStr > de.endDate) continue;
      const startStr = (de.start || '').trim() || '18:00';
      const [sh, sm] = startStr.split(':').map((x) => parseInt(x, 10));
      const serviceStart = cairoToUtc(year, month, day, sh, sm);
      const serviceStartMs = serviceStart.getTime();

      if (serviceStartMs < nowMs - 60000) continue;

      const rawKey = `day-${de.id}`;
      const tKey = topicKey(rawKey);
      if (!tKey) continue;

      reminderPlan.push({
        tKey,
        startsAtUtc: serviceStart.toISOString(),
        serviceStartMs,
        leads: [0, 5, 10, 15, 30, 60, 120, 180, 1440],
        languages: ['ar', 'en'],
        titleAr: de.titleAr || 'مناسبة كنسية',
        titleEn: de.titleEn || de.titleAr || 'Church Event',
        bodyAr: `تبدأ «${de.titleAr}» الساعة ${startStr}`,
        bodyEn: `"${de.titleEn || de.titleAr}" starts at ${startStr}`,
        link: de.link || '/',
        isRecurring: false,
        yyyymmdd,
      });
    }
  }

  // Sort reminder plan by serviceStartMs ASC
  reminderPlan.sort((a, b) => a.serviceStartMs - b.serviceStartMs);

  const activeEventKeys = Array.from(activeEventKeysSet);

  // Write meta/push_plan as sole writer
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
