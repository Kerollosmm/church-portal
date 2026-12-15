/**
 * Shared season-preset evaluation, Home announcement banner formatting,
 * internal route gating, and KV TTL clamping for Cloudflare Worker runtimes
 * (`assistant_grounding.js` and `push_reminders.js`).
 *
 * Mirrors `lib/domain/features.dart` (`effectiveAt`, `showHomeBlock`,
 * `routeEnabled`) and `lib/domain/assistant_notices.dart` (ADR-197).
 */
const CAIRO_FMT = new Intl.DateTimeFormat('en-CA', {
  timeZone: 'Africa/Cairo',
  year: 'numeric',
  month: '2-digit',
  day: '2-digit',
  hour: '2-digit',
  minute: '2-digit',
  hour12: false,
});

function getCairoParts(date) {
  const parts = {};
  for (const p of CAIRO_FMT.formatToParts(date)) {
    if (p.type !== 'literal') parts[p.type] = Number.parseInt(p.value, 10);
  }
  return {
    year: parts.year,
    month: parts.month,
    day: parts.day,
    hour: parts.hour === 24 ? 0 : parts.hour,
    minute: parts.minute,
  };
}

const BANNER_TEXT_CLIP = 300;
const MIN_KV_TTL_SEC = 60;

const ROUTE_SECTIONS = {
  '/mass-schedule': ['schedule'],
  '/church-education': ['meetings'],
  '/church-activities': ['activities'],
  '/public-services': ['services'],
  '/about': ['history', 'saints', 'priests', 'departedPriests', 'milestones'],
  '/contact': ['contactInfo', 'socials', 'contactForm'],
  '/ask': ['assistant'],
  '/search': [
    'schedule', 'meetings', 'activities', 'services', 'priests',
    'departedPriests', 'saints', 'milestones', 'alerts', 'contactInfo',
    'history', 'customSections', 'customPages',
  ],
  '/section': ['customSections'],
  '/page': ['customPages'],
};

const ABOUT_SUB_SECTIONS = {
  priests: ['priests', 'departedPriests'],
  saints: ['saints'],
  milestones: ['milestones'],
};

const ABOUT_BASE_SECTIONS = ['history', 'saints', 'priests', 'departedPriests'];

function str(v) {
  return typeof v === 'string' ? v.trim() : '';
}

function two(n) {
  return String(n).padStart(2, '0');
}

function isObj(v) {
  return v !== null && typeof v === 'object';
}

function asObj(v) {
  return isObj(v) ? v : {};
}

function boolOr(v, fallback) {
  return typeof v === 'boolean' ? v : fallback;
}

function strOr(v, fallback) {
  return typeof v === 'string' ? v : fallback;
}

export function parseMsOrNull(val) {
  if (!val) return null;
  const ms = typeof val === 'number' ? val : Date.parse(val);
  return Number.isFinite(ms) ? ms : null;
}

function getPreset(features) {
  const p = asObj(features).seasonPreset;
  return isObj(p) ? p : null;
}

function isStagedPreset(preset) {
  return isObj(preset) && isObj(preset.staged);
}

function hasPresetOption(preset, opt) {
  return Array.isArray(preset.options) && preset.options.includes(opt);
}

function presetStartMs(preset) {
  return parseMsOrNull(preset.startsAt) ?? parseMsOrNull(preset.appliedAt);
}

/**
 * Evaluates a season preset's three-state phase at `nowMs`:
 * `'beforeStart' | 'running' | 'expired'`.
 */
export function presetPhaseAt(preset, nowMs) {
  const p = asObj(preset);
  const fromMs = presetStartMs(p);
  if (fromMs !== null && nowMs < fromMs) return 'beforeStart';
  const endMs = parseMsOrNull(p.endsAt);
  if (endMs !== null && nowMs >= endMs) return 'expired';
  return 'running';
}

function applyStagedLive(out, preset) {
  const staged = asObj(preset.staged);
  const url = str(staged.liveUrl);
  if (!hasPresetOption(preset, 'live') || !url) return;
  out.liveUrl = url;
  if (staged.liveEndsAt != null) out.liveEndsAt = staged.liveEndsAt;
}

function applyStagedOverlay(features, preset, nowMs) {
  if (presetPhaseAt(preset, nowMs) !== 'running') return features;
  const sections = { ...asObj(features.sections) };
  if (hasPresetOption(preset, 'hideMeetings')) sections.meetings = false;
  const out = { ...features, sections };
  if (hasPresetOption(preset, 'heroMotionOff')) out.heroMotion = false;
  if (hasPresetOption(preset, 'weddingOff')) out.weddingBookingOff = true;
  applyStagedLive(out, preset);
  return out;
}

function applyLegacyLive(out, preset, prev) {
  if (!hasPresetOption(preset, 'live')) return;
  out.liveUrl = strOr(prev.liveUrl, '');
  out.liveEndsAt = prev.liveEndsAt ?? null;
}

function applyLegacyRestore(features, preset) {
  const prev = asObj(preset.previous);
  const sections = { ...asObj(features.sections) };
  if (hasPresetOption(preset, 'hideMeetings')) sections.meetings = boolOr(prev.meetings, true);
  const out = { ...features, sections };
  if (hasPresetOption(preset, 'heroMotionOff')) out.heroMotion = boolOr(prev.heroMotion, true);
  if (hasPresetOption(preset, 'weddingOff')) out.weddingBookingOff = boolOr(prev.weddingBookingOff, false);
  applyLegacyLive(out, preset, prev);
  return out;
}

/**
 * Mirrors `FeatureSettings.effectiveAt(instant)` in `lib/domain/features.dart`.
 */
export function effectiveFeaturesAt(features, nowMs) {
  if (!isObj(features)) return {};
  const preset = getPreset(features);
  if (!preset) return features;
  if (isStagedPreset(preset)) return applyStagedOverlay(features, preset, nowMs);
  return presetPhaseAt(preset, nowMs) === 'expired' ? applyLegacyRestore(features, preset) : features;
}

/**
 * Whether meetings are shown at `instantMs` (delegating to `effectiveFeaturesAt`).
 */
export function effectiveMeetingsAt(features, instantMs) {
  return isSectionOn(effectiveFeaturesAt(features, instantMs), 'meetings');
}

function isSectionOn(features, key) {
  return asObj(asObj(features).sections)[key] !== false;
}

function normalizePath(path) {
  const p = str(path);
  return p.length > 1 && p.endsWith('/') ? p.slice(0, -1) : p;
}

function subRouteSections(parts) {
  if (parts[1] === 'about') return ABOUT_SUB_SECTIONS[parts[2]] ?? ROUTE_SECTIONS['/about'];
  return ROUTE_SECTIONS[`/${parts[1]}`] ?? null;
}

function sectionsForPath(path) {
  const p = normalizePath(path);
  if (ROUTE_SECTIONS[p]) return ROUTE_SECTIONS[p];
  const parts = p.split('/');
  return parts.length >= 3 && parts[0] === '' ? subRouteSections(parts) : null;
}

function isNotificationsPath(p) {
  return p === '/notifications' || p.startsWith('/notifications/');
}

function isAboutRouteEnabled(features) {
  if (ABOUT_BASE_SECTIONS.some((s) => isSectionOn(features, s))) return true;
  return isSectionOn(features, 'milestones') && asObj(features).aboutMilestones !== false;
}

/**
 * Mirrors `FeatureSettings.routeEnabled(path)` in `lib/domain/features.dart`.
 */
export function isInternalRouteEnabled(features, path) {
  const p = normalizePath(path);
  if (isNotificationsPath(p)) return asObj(asObj(features).pushSettings).enabled === true;
  if (p === '/about') return isAboutRouteEnabled(features);
  const sections = sectionsForPath(p);
  return sections == null ? true : sections.some((s) => isSectionOn(features, s));
}

function bi(ar, en, fallback = '') {
  const parts = [str(en), str(ar)].filter(Boolean);
  if (parts.length === 2) return `${parts[0]} (${parts[1]})`;
  return parts[0] ?? fallback;
}

function clip(text, max) {
  const s = str(text);
  return s.length <= max ? s : `${s.slice(0, max).trimEnd()}…`;
}

function isDayBoundary(cp, isStart) {
  return isStart ? cp.hour === 0 && cp.minute === 0 : cp.hour === 23 && cp.minute === 59;
}

function formatBoundMs(ms, isStart) {
  const cp = getCairoParts(new Date(ms));
  const ymd = `${cp.year}-${two(cp.month)}-${two(cp.day)}`;
  return isDayBoundary(cp, isStart) ? ymd : `${ymd} ${two(cp.hour)}:${two(cp.minute)}`;
}

function formatWindow(startMs, endMs) {
  if (startMs === null && endMs === null) return '';
  const s = startMs !== null ? formatBoundMs(startMs, true) : 'open';
  const e = endMs !== null ? formatBoundMs(endMs, false) : 'open';
  return `, ${s} -> ${e}`;
}

function formatResume(endMs) {
  return endMs === null ? '' : ` (resumes ${formatBoundMs(endMs, false)})`;
}

function seasonMatchesKey(season, key) {
  const s = asObj(season);
  return (asObj(s.data).key || s.id) === key;
}

function findSeasonForPreset(seasons, preset) {
  const list = Array.isArray(seasons) ? seasons : [];
  const byId = list.find((s) => asObj(s).id === preset.seasonId);
  if (byId) return byId;
  const key = str(preset.seasonKey);
  return key ? list.find((s) => seasonMatchesKey(s, key)) ?? null : null;
}

function isNoticeablePreset(preset, phase, staged) {
  if (phase === 'expired') return false;
  if (phase === 'beforeStart' && !staged) return false;
  return hasPresetOption(preset, 'hideMeetings') || hasPresetOption(preset, 'weddingOff');
}

/**
 * Resolves a structured `SeasonPresetNotice` object, or `null` when none applies.
 */
export function resolveSeasonPresetNotice(features, seasons, nowMs) {
  const p = getPreset(features);
  if (!p) return null;
  const phase = presetPhaseAt(p, nowMs);
  const staged = isStagedPreset(p);
  if (!isNoticeablePreset(p, phase, staged)) return null;
  const data = asObj(asObj(findSeasonForPreset(seasons, p)).data);
  const seasonKey = str(p.seasonKey);
  return {
    seasonId: str(p.seasonId),
    seasonKey,
    displayName: bi(data.nameAr, data.nameEn, seasonKey),
    phase,
    isStaged: staged,
    hideMeetings: hasPresetOption(p, 'hideMeetings'),
    weddingOff: hasPresetOption(p, 'weddingOff'),
    startsAtMs: parseMsOrNull(p.startsAt),
    endsAtMs: parseMsOrNull(p.endsAt),
  };
}

function upcomingPresetLine(n) {
  const affected = [
    n.hideMeetings ? 'Sunday school & meetings will be paused' : '',
    n.weddingOff ? 'wedding (فرح) hall bookings will be paused' : '',
  ].filter(Boolean).join(' and ');
  const window = formatWindow(n.startsAtMs, n.endsAtMs);
  const resume = formatResume(n.endsAtMs);
  return (
    `Upcoming seasonal schedule change (${n.displayName}${window}): ${affected}${resume}. ` +
    'Until then, current schedules remain active.'
  );
}

/**
 * Builds bilingual assistant grounding lines for an active or upcoming staged
 * season preset, matching `SeasonPresetNotice.promptLines()` in Dart.
 */
export function buildSeasonPresetNoticeLines(features, seasons, nowMs) {
  const n = resolveSeasonPresetNotice(features, seasons, nowMs);
  if (!n) return [];
  if (n.phase === 'beforeStart') return [upcomingPresetLine(n)];
  const resume = formatResume(n.endsAtMs);
  return [
    ...(n.hideMeetings ? [`Sunday school & meetings are currently paused for ${n.displayName}${resume}.`] : []),
    ...(n.weddingOff ? [`Wedding (فرح) hall bookings are currently paused for ${n.displayName}${resume}.`] : []),
  ];
}

/**
 * Concise seasonal wedding-pause explanation for `/contact` when a preset is running.
 */
export function runningWeddingContactNote(features, seasons, nowMs) {
  const n = resolveSeasonPresetNotice(features, seasons, nowMs);
  if (!n || !n.weddingOff) return null;
  if (n.phase !== 'running') return null;
  const until = formatResume(n.endsAtMs);
  const season = n.displayName ? ` during ${n.displayName}` : ' during the current church season';
  return `Wedding (فرح) hall bookings are paused${season}${until}; say so clearly if asked.`;
}

function allowedBannerLink(features, rawLink) {
  const link = str(rawLink);
  if (!link) return '';
  const isInternal = link.startsWith('/') && !link.startsWith('//');
  if (isInternal) return isInternalRouteEnabled(features, link) ? link : '';
  return link;
}

function isBannerHidden(f) {
  const hidden = Array.isArray(f.homeHidden) ? f.homeHidden : [];
  return hidden.includes('banner') || f.bannerEnabled !== true;
}

/**
 * Resolves the Home announcement banner notice (mirroring `resolveHomeBannerNotice`).
 */
export function resolveHomeBannerNotice(features) {
  const f = asObj(features);
  if (isBannerHidden(f)) return null;
  const textAr = clip(f.bannerAr, BANNER_TEXT_CLIP);
  const textEn = clip(f.bannerEn, BANNER_TEXT_CLIP);
  if (!textAr && !textEn) return null;
  return {
    textAr,
    textEn,
    displayText: bi(textAr, textEn),
    link: allowedBannerLink(f, f.bannerLink),
  };
}

/**
 * Builds assistant grounding lines for the Home announcement banner.
 */
export function buildHomeBannerLines(features) {
  const b = resolveHomeBannerNotice(features);
  if (!b) return [];
  const linkSuffix = b.link ? ` Link: ${b.link}` : '';
  return ['', '## Home announcement banner', `- ${b.displayText}${linkSuffix}`];
}

/**
 * Clamps `asst:grounding` KV expiration TTL so cached snapshots never outlive
 * an upcoming `seasonPreset.startsAt` or `seasonPreset.endsAt` transition
 * (respecting Cloudflare KV's 60-second minimum TTL).
 */
export function clampGroundingTtlSec(features, nowMs, defaultTtlSec = 86400) {
  const preset = getPreset(features);
  if (!preset) return defaultTtlSec;
  const candidates = [parseMsOrNull(preset.startsAt), parseMsOrNull(preset.endsAt)]
    .filter((ms) => ms !== null && ms > nowMs);
  if (candidates.length === 0) return defaultTtlSec;
  const diffSec = Math.ceil((Math.min(...candidates) - nowMs) / 1000);
  return diffSec >= defaultTtlSec ? defaultTtlSec : Math.max(MIN_KV_TTL_SEC, diffSec);
}
