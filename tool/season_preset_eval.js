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

const str = (v) => (typeof v === 'string' ? v.trim() : '');
const two = (n) => String(n).padStart(2, '0');

export function parseMsOrNull(val) {
  if (!val) return null;
  const ms = typeof val === 'number' ? val : Date.parse(val);
  return Number.isFinite(ms) ? ms : null;
}

function isStagedPreset(preset) {
  return preset != null && typeof preset === 'object' && preset.staged != null && typeof preset.staged === 'object';
}

function hasPresetOption(preset, opt) {
  return Array.isArray(preset?.options) && preset.options.includes(opt);
}

function presetStartMs(preset) {
  const explicit = parseMsOrNull(preset?.startsAt);
  if (explicit !== null) return explicit;
  return parseMsOrNull(preset?.appliedAt);
}

/**
 * Evaluates a season preset's three-state phase at `nowMs`:
 * `'beforeStart' | 'running' | 'expired'`.
 */
export function presetPhaseAt(preset, nowMs) {
  const fromMs = presetStartMs(preset);
  if (fromMs !== null && nowMs < fromMs) return 'beforeStart';
  const endMs = parseMsOrNull(preset?.endsAt);
  if (endMs !== null && nowMs >= endMs) return 'expired';
  return 'running';
}

function applyStagedOverlay(features, preset, nowMs) {
  if (presetPhaseAt(preset, nowMs) !== 'running') return features;
  const sections = features.sections && typeof features.sections === 'object'
    ? { ...features.sections }
    : {};
  if (hasPresetOption(preset, 'hideMeetings')) sections.meetings = false;
  const out = { ...features, sections };
  if (hasPresetOption(preset, 'heroMotionOff')) out.heroMotion = false;
  if (hasPresetOption(preset, 'weddingOff')) out.weddingBookingOff = true;
  const stagedUrl = str(preset.staged?.liveUrl);
  if (hasPresetOption(preset, 'live') && stagedUrl) {
    out.liveUrl = stagedUrl;
    if (preset.staged?.liveEndsAt != null) out.liveEndsAt = preset.staged.liveEndsAt;
  }
  return out;
}

function applyLegacyRestore(features, preset) {
  const prev = preset.previous && typeof preset.previous === 'object' ? preset.previous : {};
  const sections = features.sections && typeof features.sections === 'object'
    ? { ...features.sections }
    : {};
  if (hasPresetOption(preset, 'hideMeetings')) {
    sections.meetings = typeof prev.meetings === 'boolean' ? prev.meetings : true;
  }
  const out = { ...features, sections };
  if (hasPresetOption(preset, 'heroMotionOff')) {
    out.heroMotion = typeof prev.heroMotion === 'boolean' ? prev.heroMotion : true;
  }
  if (hasPresetOption(preset, 'weddingOff')) {
    out.weddingBookingOff = typeof prev.weddingBookingOff === 'boolean' ? prev.weddingBookingOff : false;
  }
  if (hasPresetOption(preset, 'live')) {
    out.liveUrl = typeof prev.liveUrl === 'string' ? prev.liveUrl : '';
    out.liveEndsAt = prev.liveEndsAt ?? null;
  }
  return out;
}

/**
 * Mirrors `FeatureSettings.effectiveAt(instant)` in `lib/domain/features.dart`.
 */
export function effectiveFeaturesAt(features, nowMs) {
  if (!features || typeof features !== 'object') return {};
  const preset = features.seasonPreset;
  if (!preset || typeof preset !== 'object') return features;
  if (isStagedPreset(preset)) return applyStagedOverlay(features, preset, nowMs);
  if (presetPhaseAt(preset, nowMs) !== 'expired') return features;
  return applyLegacyRestore(features, preset);
}

/**
 * Whether meetings are shown at `instantMs` (delegating to `effectiveFeaturesAt`).
 */
export function effectiveMeetingsAt(features, instantMs) {
  const eff = effectiveFeaturesAt(features, instantMs);
  return eff?.sections?.meetings !== false;
}

function isSectionOn(features, key) {
  const sections = features?.sections;
  if (!sections || typeof sections !== 'object') return true;
  return sections[key] !== false;
}

function normalizePath(path) {
  const p = str(path);
  return p.length > 1 && p.endsWith('/') ? p.slice(0, -1) : p;
}

function sectionsForPath(path) {
  const p = normalizePath(path);
  if (ROUTE_SECTIONS[p]) return ROUTE_SECTIONS[p];
  const parts = p.split('/');
  if (parts.length < 3 || parts[0] !== '') return null;
  if (parts[1] === 'about' && ABOUT_SUB_SECTIONS[parts[2]]) return ABOUT_SUB_SECTIONS[parts[2]];
  return ROUTE_SECTIONS[`/${parts[1]}`] || null;
}

/**
 * Mirrors `FeatureSettings.routeEnabled(path)` in `lib/domain/features.dart`.
 */
export function isInternalRouteEnabled(features, path) {
  const p = normalizePath(path);
  if (p === '/notifications' || p.startsWith('/notifications/')) {
    return features?.pushSettings?.enabled === true;
  }
  if (p === '/about') {
    const showMilestones = isSectionOn(features, 'milestones') && features?.aboutMilestones !== false;
    return (
      isSectionOn(features, 'history') ||
      isSectionOn(features, 'saints') ||
      isSectionOn(features, 'priests') ||
      isSectionOn(features, 'departedPriests') ||
      showMilestones
    );
  }
  const sections = sectionsForPath(p);
  return sections == null ? true : sections.some((s) => isSectionOn(features, s));
}

function bi(ar, en, fallback = '') {
  const a = str(ar);
  const e = str(en);
  if (e && a) return `${e} (${a})`;
  return e || a || fallback;
}

function clip(text, max) {
  const s = str(text);
  return s.length <= max ? s : `${s.slice(0, max).trimEnd()}…`;
}

function formatBoundMs(ms, isStart) {
  const cp = getCairoParts(new Date(ms));
  const ymd = `${cp.year}-${two(cp.month)}-${two(cp.day)}`;
  const isDay = isStart ? cp.hour === 0 && cp.minute === 0 : cp.hour === 23 && cp.minute === 59;
  return isDay ? ymd : `${ymd} ${two(cp.hour)}:${two(cp.minute)}`;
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

function findSeasonForPreset(seasons, preset) {
  const list = Array.isArray(seasons) ? seasons : [];
  const byId = list.find((s) => s?.id === preset.seasonId);
  if (byId) return byId;
  const key = str(preset.seasonKey);
  return key ? list.find((s) => (s?.data?.key || s?.id) === key) || null : null;
}

/**
 * Resolves a structured `SeasonPresetNotice` object, or `null` when none applies.
 */
export function resolveSeasonPresetNotice(features, seasons, nowMs) {
  const p = features?.seasonPreset;
  if (!p || typeof p !== 'object') return null;
  const phase = presetPhaseAt(p, nowMs);
  if (phase === 'expired') return null;
  const hideMeetings = hasPresetOption(p, 'hideMeetings');
  const weddingOff = hasPresetOption(p, 'weddingOff');
  if (!hideMeetings && !weddingOff) return null;
  const staged = isStagedPreset(p);
  if (phase === 'beforeStart' && !staged) return null;
  const matched = findSeasonForPreset(seasons, p);
  const seasonNameAr = str(matched?.data?.nameAr);
  const seasonNameEn = str(matched?.data?.nameEn);
  return {
    seasonId: str(p.seasonId),
    seasonKey: str(p.seasonKey),
    displayName: bi(seasonNameAr, seasonNameEn, str(p.seasonKey)),
    phase,
    isStaged: staged,
    hideMeetings,
    weddingOff,
    startsAtMs: parseMsOrNull(p.startsAt),
    endsAtMs: parseMsOrNull(p.endsAt),
  };
}

/**
 * Builds bilingual assistant grounding lines for an active or upcoming staged
 * season preset, matching `SeasonPresetNotice.promptLines()` in Dart.
 */
export function buildSeasonPresetNoticeLines(features, seasons, nowMs) {
  const n = resolveSeasonPresetNotice(features, seasons, nowMs);
  if (!n) return [];
  if (n.phase === 'beforeStart') {
    const affected = [
      n.hideMeetings ? 'Sunday school & meetings will be paused' : '',
      n.weddingOff ? 'wedding (فرح) hall bookings will be paused' : '',
    ].filter(Boolean).join(' and ');
    const window = formatWindow(n.startsAtMs, n.endsAtMs);
    const resume = formatResume(n.endsAtMs);
    return [
      `Upcoming seasonal schedule change (${n.displayName}${window}): ${affected}${resume}. ` +
      'Until then, current schedules remain active.',
    ];
  }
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
  if (!n || n.phase !== 'running' || !n.weddingOff) return null;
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

/**
 * Resolves the Home announcement banner notice (mirroring `resolveHomeBannerNotice`).
 */
export function resolveHomeBannerNotice(features) {
  const hidden = Array.isArray(features?.homeHidden) ? features.homeHidden : [];
  if (hidden.includes('banner') || features?.bannerEnabled !== true) return null;
  const textAr = clip(features.bannerAr, BANNER_TEXT_CLIP);
  const textEn = clip(features.bannerEn, BANNER_TEXT_CLIP);
  if (!textAr && !textEn) return null;
  return {
    textAr,
    textEn,
    displayText: bi(textAr, textEn),
    link: allowedBannerLink(features, features.bannerLink),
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
  const preset = features?.seasonPreset;
  if (!preset || typeof preset !== 'object') return defaultTtlSec;
  const candidates = [parseMsOrNull(preset.startsAt), parseMsOrNull(preset.endsAt)]
    .filter((ms) => ms !== null && ms > nowMs);
  if (candidates.length === 0) return defaultTtlSec;
  const nextBoundaryMs = Math.min(...candidates);
  const diffSec = Math.ceil((nextBoundaryMs - nowMs) / 1000);
  if (diffSec >= defaultTtlSec) return defaultTtlSec;
  return Math.max(MIN_KV_TTL_SEC, diffSec);
}
