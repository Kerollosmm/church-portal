// Shared notification configuration, template rendering, and ADR-049 time
// formatting parity helpers for Cloudflare push Workers (ADR-162).
// Mirrors lib/domain/push.dart, lib/domain/reminders.dart, and lib/domain/time_format.dart.
// Standard Web APIs only (Cloudflare Workers and Node.js 22+).

export const ALL_REMINDER_SOURCES = ['lit', 'mtg', 'day'];

export const VALID_PUSH_TYPES = [
  'announcements',
  'verse_daily',
  'katameros_daily',
  'seasons',
  'feasts',
  'reminders',
];

const VALID_SOURCES_SET = new Set(ALL_REMINDER_SOURCES);
const VALID_TYPES_SET = new Set(VALID_PUSH_TYPES);

/**
 * Default reminder template spec — matches NotifyTypeSpec.builtInDefaults[NotifyType.reminders].
 */
export const DEFAULT_REMINDERS_SPEC = {
  id: 'reminders',
  time: '',
  daysBefore: 0,
  titleAr: 'تذكير: {event}',
  titleEn: 'Reminder: {event}',
  bodyAr: 'يبدأ الساعة {time} {place}',
  bodyEn: 'Starts at {time} {place}',
  defaultLink: '/mass-schedule',
};

const LEAD_LABELS_AR = {
  0: 'في الموعد',
  5: 'قبل ٥ دقائق',
  10: 'قبل ١٠ دقائق',
  15: 'قبل ١٥ دقيقة',
  30: 'قبل ٣٠ دقيقة',
  60: 'قبل ساعة',
  120: 'قبل ساعتين',
  180: 'قبل ٣ ساعات',
  1440: 'قبل يوم',
};

const LEAD_LABELS_EN = {
  0: 'At event time',
  5: '5 minutes before',
  10: '10 minutes before',
  15: '15 minutes before',
  30: '30 minutes before',
  60: '1 hour before',
  120: '2 hours before',
  180: '3 hours before',
  1440: '1 day before',
};

const SOURCE_PREFIX_ALIASES = new Map([
  ['meeting', 'mtg'],
  ['season', 'lit'],
]);

const LEAD_FORMATTERS = {
  ar: {
    table: LEAD_LABELS_AR,
    hours: (h) => `قبل ${h} ساعات`,
    minutes: (m) => `قبل ${m} دقيقة`,
  },
  en: {
    table: LEAD_LABELS_EN,
    hours: (h) => `${h} hours before`,
    minutes: (m) => `${m} minutes before`,
  },
};

function _normalizeToken(token) {
  return token == null ? '' : String(token).trim();
}

function _rawSourceTokens(rawSources) {
  if (typeof rawSources === 'string') return rawSources.split(',');
  if (Array.isArray(rawSources)) return rawSources;
  return null;
}

function _isExplicitlyEmptySources(rawSources) {
  if (typeof rawSources === 'string') return rawSources.trim() === '';
  return Array.isArray(rawSources) && rawSources.length === 0;
}

function _collectValidSources(tokens) {
  const parsed = new Set();
  for (const token of tokens) {
    const clean = _normalizeToken(token);
    if (VALID_SOURCES_SET.has(clean)) parsed.add(clean);
  }
  return parsed;
}

/**
 * Parses features.reminderSources matching lib/domain/push.dart:325-334.
 * Absent or non-empty with no valid tokens defaults to all three sources;
 * explicit empty string or empty array disables all sources.
 *
 * @param {string | string[] | null | undefined} rawSources
 * @returns {Set<string>}
 */
export function parseReminderSources(rawSources) {
  const tokens = _rawSourceTokens(rawSources);
  if (!tokens) return new Set(ALL_REMINDER_SOURCES);

  const parsed = _collectValidSources(tokens);
  if (parsed.size > 0 || _isExplicitlyEmptySources(rawSources)) return parsed;
  return new Set(ALL_REMINDER_SOURCES);
}

/**
 * Maps an eventKey / tKey prefix to its reminder source ('lit', 'mtg', 'day').
 * Mirrors PushSettings.sourceOf in lib/domain/push.dart:258-261.
 *
 * @param {string} eventKey
 * @returns {string}
 */
export function reminderSourceOf(eventKey) {
  const prefix = String(eventKey ?? '').split('-')[0];
  return SOURCE_PREFIX_ALIASES.get(prefix) ?? prefix;
}

/**
 * Whether reminders for [eventKey] are enabled by features.reminderSources.
 *
 * @param {object} features
 * @param {string} eventKey
 * @returns {boolean}
 */
export function isReminderSourceEnabled(features, eventKey) {
  const sources = parseReminderSources(features?.reminderSources);
  if (sources.size === 0) return false;
  const source = reminderSourceOf(eventKey);
  if (!VALID_SOURCES_SET.has(source)) return sources.size === ALL_REMINDER_SOURCES.length;
  return sources.has(source);
}

/**
 * Whether [type] is enabled by features.pushTypes, matching lib/domain/push.dart:284-299.
 * Absent (not an array) defaults to enabled; explicit [] disables all types;
 * non-empty array with zero valid types falls back to all enabled.
 *
 * @param {object} features
 * @param {string} type
 * @returns {boolean}
 */
export function isPushTypeEnabled(features, type) {
  const rawTypes = features?.pushTypes;
  if (!Array.isArray(rawTypes)) return true;
  if (rawTypes.length === 0) return false;

  const valid = rawTypes.map(_normalizeToken).filter((entry) => VALID_TYPES_SET.has(entry));
  return valid.length === 0 || valid.includes(type);
}

function _parseHmMinutes(hm) {
  if (typeof hm !== 'string') return null;
  const m = /^(\d{1,2}):(\d{2})$/.exec(hm.trim());
  if (!m) return null;
  const h = Number(m[1]);
  const mi = Number(m[2]);
  if (h > 23 || mi > 59) return null;
  return h * 60 + mi;
}

function _format12h(hm, amSuffix, pmSuffix) {
  const mins = _parseHmMinutes(hm);
  if (mins === null) return hm;
  const rawHour = Math.floor(mins / 60);
  const minute = mins % 60;
  const isPm = rawHour >= 12;
  const hour12 = rawHour % 12 || 12;
  const hh = String(hour12).padStart(2, '0');
  const mm = String(minute).padStart(2, '0');
  return `${hh}:${mm} ${isPm ? pmSuffix : amSuffix}`;
}

/**
 * Formats "HH:mm" as ADR-049 Arabic 12-hour time with Western digits ("06:30 ص" / "06:30 م").
 */
export function formatTimeArabic(hm) {
  return _format12h(hm, 'ص', 'م');
}

/**
 * Formats "HH:mm" as English 12-hour time ("06:30 AM" / "06:30 PM").
 */
export function formatTimeLatin(hm) {
  return _format12h(hm, 'AM', 'PM');
}

/**
 * Returns whether an "HH:mm" Cairo time falls inside Worker quiet hours (22:00–05:59).
 */
export function isWorkerQuietHours(hm) {
  const mins = _parseHmMinutes(hm);
  if (mins === null) return false;
  return mins >= 22 * 60 || mins < 6 * 60;
}

function _langKey(lang) {
  return String(lang ?? '').trim().toLowerCase() === 'en' ? 'en' : 'ar';
}

/**
 * Localized display label for reminder lead times (minutes before event).
 * Mirrors leadLabel in lib/domain/reminders.dart:249-277.
 */
export function leadLabel(lead, lang) {
  const fmt = LEAD_FORMATTERS[_langKey(lang)];
  if (Object.hasOwn(fmt.table, lead)) return fmt.table[lead];
  if (lead >= 60 && lead % 60 === 0) return fmt.hours(Math.floor(lead / 60));
  return fmt.minutes(lead);
}

function _strOrDefault(value, fallback) {
  const trimmed = typeof value === 'string' ? value.trim() : '';
  return trimmed || fallback;
}

function _parseRemindersSpecRow(row) {
  if (typeof row !== 'string' || !row.startsWith('reminders\x1f')) return null;
  const parts = row.split('\x1f');
  return {
    id: 'reminders',
    time: '',
    daysBefore: 0,
    titleAr: _strOrDefault(parts[3], DEFAULT_REMINDERS_SPEC.titleAr),
    titleEn: _strOrDefault(parts[4], DEFAULT_REMINDERS_SPEC.titleEn),
    bodyAr: _strOrDefault(parts[5], DEFAULT_REMINDERS_SPEC.bodyAr),
    bodyEn: _strOrDefault(parts[6], DEFAULT_REMINDERS_SPEC.bodyEn),
    defaultLink: DEFAULT_REMINDERS_SPEC.defaultLink,
  };
}

/**
 * Parses the 'reminders' row from features.notifyTypes or returns built-in defaults.
 */
export function getRemindersSpec(features) {
  const rows = Array.isArray(features?.notifyTypes) ? features.notifyTypes : [];
  return rows.map(_parseRemindersSpecRow).find(Boolean) ?? DEFAULT_REMINDERS_SPEC;
}

function _wrapToken(key) {
  return key.startsWith('{') && key.endsWith('}') ? key : `{${key}}`;
}

/**
 * Renders a reminder template and collapses redundant horizontal spaces
 * (e.g. when {place} is empty) while preserving explicit line breaks.
 */
export function renderReminderTemplate(template, vars) {
  let out = String(template ?? '');
  for (const [key, val] of Object.entries(vars ?? {})) {
    out = out.replaceAll(_wrapToken(key), val ?? '');
  }
  return out
    .split('\n')
    .map((line) => line.replace(/[ \t]{2,}/g, ' ').trim())
    .join('\n')
    .trim();
}
