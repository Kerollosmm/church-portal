// Pure Web-API Katameros & Synaxarium daily synchronizer (ADR-063).
// ESM, zero native Node.js dependencies (compatible with workerd and Node 22+).
// Dual-persists daily Katameros readings and Synaxarium commemorations to:
// 1. Firestore REST: readings/<YYYY-MM-DD>
// 2. Cloudflare KV: PUSH_KV under reading:<YYYY-MM-DD> (TTL 7 days)

import { DEFAULT_FETCH_TIMEOUT_MS, fetchWithRetry, getCachedAccessToken, setDocRest } from './firestore_rest.js';

export const BIBLE_BOOKS_EN = {
  1: 'Genesis', 2: 'Exodus', 3: 'Leviticus', 4: 'Numbers', 5: 'Deuteronomy',
  6: 'Joshua', 7: 'Judges', 8: 'Ruth', 9: '1 Samuel', 10: '2 Samuel',
  11: '1 Kings', 12: '2 Kings', 13: '1 Chronicles', 14: '2 Chronicles', 15: 'Ezra',
  16: 'Nehemiah', 17: 'Esther', 18: 'Job', 19: 'Psalms', 20: 'Proverbs',
  21: 'Ecclesiastes', 22: 'Song of Solomon', 23: 'Isaiah', 24: 'Jeremiah', 25: 'Lamentations',
  26: 'Ezekiel', 27: 'Daniel', 28: 'Hosea', 29: 'Joel', 30: 'Amos',
  31: 'Obadiah', 32: 'Jonah', 33: 'Micah', 34: 'Nahum', 35: 'Habakkuk',
  36: 'Zephaniah', 37: 'Haggai', 38: 'Zechariah', 39: 'Malachi',
  40: 'Matthew', 41: 'Mark', 42: 'Luke', 43: 'John', 44: 'Acts',
  45: 'Romans', 46: '1 Corinthians', 47: '2 Corinthians', 48: 'Galatians', 49: 'Ephesians',
  50: 'Philippians', 51: 'Colossians', 52: '1 Thessalonians', 53: '2 Thessalonians', 54: '1 Timothy',
  55: '2 Timothy', 56: 'Titus', 57: 'Philemon', 58: 'Hebrews', 59: 'James',
  60: '1 Peter', 61: '2 Peter', 62: '1 John', 63: '2 John', 64: '3 John',
  65: 'Jude', 66: 'Revelation'
};

export const API_BASE = 'https://api.katameros.app/readings/gregorian';
const KV_TTL_SECONDS = 7 * 86400; // 7 days

const clean = (s) => (typeof s === 'string' ? s.replace(/\s+/g, ' ').trim() : '');
const stripHtml = (s) => (typeof s === 'string' ? s.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim() : '');

/**
 * Calculates the active liturgical Coptic date in YYYY-MM-DD.
 * Liturgical day rollover happens at 6:00 PM Cairo wall-clock time (18:00 Cairo / 16:00 UTC in standard time).
 * At or after 18:00 Cairo time, the liturgical day rolls over to tomorrow's date.
 *
 * @param {Date} [now=new Date()]
 * @returns {string} Target liturgical date in 'YYYY-MM-DD'
 */
export function calculateLiturgicalRolloverDate(now = new Date()) {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Africa/Cairo',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hour12: false,
    hourCycle: 'h23',
  }).formatToParts(now);

  const m = {};
  for (const p of parts) m[p.type] = p.value;

  const year = Number.parseInt(m.year, 10);
  const month = Number.parseInt(m.month, 10);
  const day = Number.parseInt(m.day, 10);
  const parsedHour = Number.parseInt(m.hour, 10);
  const hour = parsedHour === 24 ? 0 : parsedHour;

  if (hour >= 18) {
    const d = new Date(Date.UTC(year, month - 1, day + 1));
    return d.toISOString().slice(0, 10);
  }
  const d = new Date(Date.UTC(year, month - 1, day));
  return d.toISOString().slice(0, 10);
}

/**
 * Converts a YYYY-MM-DD string into dd-MM-yyyy format expected by Katameros API.
 *
 * @param {string} dateIso e.g. "2026-11-12"
 * @returns {string} e.g. "12-11-2026"
 */
export function formatDdMmYyyy(dateIso) {
  const [y, m, d] = dateIso.split('-');
  return `${d}-${m}-${y}`;
}

/**
 * Local Julian Day Number calculation for Coptic calendar date (D/M/YYYY).
 * Fallback when Katameros API returns copticDate: null.
 *
 * @param {string} dateIso 'YYYY-MM-DD'
 * @returns {string} e.g. '2/3/1743'
 */
export function copticDateOfIso(dateIso) {
  const [ys, ms, ds] = dateIso.split('-');
  const y = parseInt(ys, 10);
  const m = parseInt(ms, 10);
  const d = parseInt(ds, 10);

  const a = Math.floor((14 - m) / 12);
  const yy = y + 4800 - a;
  const mm = m + 12 * a - 3;
  const jdn = d + Math.floor((153 * mm + 2) / 5) + 365 * yy + Math.floor(yy / 4) - Math.floor(yy / 100) +
    Math.floor(yy / 400) - 32045;
  const EPOCH = 1825030;
  const year = Math.floor((4 * (jdn - EPOCH) + 1463) / 1461);
  const start = EPOCH - 1 + 365 * (year - 1) + Math.floor(year / 4) + 1;
  const month = Math.floor((jdn - start) / 30) + 1;
  const day = jdn - start - 30 * (month - 1) + 1;
  return `${day}/${month}/${year}`;
}

function isSynaxariumSubSection(sub) {
  return sub?.id === 10 || /سنكسار|synaxar/i.test(sub?.title || '');
}

/**
 * Extracts up to 6 Synaxarium commemoration titles from a raw Katameros payload.
 *
 * @param {object|null|undefined} raw Raw API JSON from Katameros.
 * @returns {string[]}
 */
export function extractSynaxariumTitles(raw) {
  const subs = (raw?.sections || []).flatMap((s) => s.subSections || []).filter(isSynaxariumSubSection);
  const titles = [];
  for (const r of subs.flatMap((sub) => sub.readings || [])) {
    const t = clean(r.title);
    if (t) titles.push(t);
    if (titles.length >= 6) break;
  }
  return titles;
}

const SECTION_RULES = [
  { id: 1, re: /عشية|vespers/i, key: 'vespers', titleEn: 'Vespers' },
  { id: 2, re: /باكر|matins/i, key: 'matins', titleEn: 'Matins' },
  { id: 3, re: /قداس|liturgy/i, key: 'liturgy', titleEn: 'Liturgy' },
];

const SUBSECTION_RULES = [
  { id: 3, re: /بولس|pauline/i, kind: 'pauline', titleAr: 'البولس', titleEn: 'Pauline Epistle' },
  { id: 4, re: /كاثوليكون|catholic/i, kind: 'catholic', titleAr: 'الكاثوليكون', titleEn: 'Catholic Epistle' },
  { id: 5, re: /ابرك|إبرك|acts/i, kind: 'acts', titleAr: 'الإبركسيس', titleEn: 'Acts of the Apostles' },
  { id: 10, re: /سنكسار|synaxar/i, kind: 'synaxarium', titleAr: '', titleEn: 'Synaxarium' },
];

function classifySection(s) {
  const titleAr = clean(s.title);
  const match = SECTION_RULES.find((rule) => s.id === rule.id || rule.re.test(titleAr));
  return {
    key: match ? match.key : 'other',
    titleAr,
    titleEn: match ? match.titleEn : 'Other',
  };
}

function classifyReading(sub, r, hasPsalm) {
  const subTitle = clean(sub.title);
  if (sub.id === 1 || /مزمور.*إنجيل|psalm.*gospel/i.test(subTitle)) {
    return hasPsalm
      ? { kind: 'gospel', titleAr: 'الإنجيل', titleEn: 'Gospel' }
      : { kind: 'psalm', titleAr: 'المزمور', titleEn: 'Psalm' };
  }
  const match = SUBSECTION_RULES.find((rule) => sub.id === rule.id || rule.re.test(subTitle));
  if (!match) {
    return { kind: 'other', titleAr: clean(r.title) || 'Reading', titleEn: 'Reading' };
  }
  const titleAr = match.kind === 'synaxarium' ? clean(r.title) || 'السنكسار' : match.titleAr;
  return { kind: match.kind, titleAr, titleEn: match.titleEn };
}

function formatPassageRef(book, ref) {
  return book || ref ? `${book} ${ref}`.trim() : '';
}

function extractVerseTexts(verses) {
  const texts = [];
  for (const v of verses || []) {
    const vt = clean(v.text);
    if (vt) texts.push(vt);
  }
  return texts;
}

function extractPassagesData(passages, html) {
  const refArParts = [];
  const refEnParts = [];
  const verseTexts = [];

  for (const p of passages || []) {
    const bookAr = clean(p.bookTranslation);
    const bookEn = BIBLE_BOOKS_EN[p.bookId] || bookAr;
    const ref = clean(p.ref);
    const refAr = formatPassageRef(bookAr, ref);
    const refEn = formatPassageRef(bookEn, ref);
    if (refAr) refArParts.push(refAr);
    if (refEn) refEnParts.push(refEn);
    verseTexts.push(...extractVerseTexts(p.verses));
  }

  const textAr = verseTexts.join(' ') || (html ? stripHtml(html) : '');
  return { refAr: refArParts.join('; '), refEn: refEnParts.join('; '), textAr };
}

function parseReadingItem(sub, r, hasPsalm) {
  const meta = classifyReading(sub, r, hasPsalm);
  const { refAr, refEn, textAr } = extractPassagesData(r.passages, r.html);
  return {
    kind: meta.kind,
    titleAr: meta.titleAr || meta.titleEn,
    titleEn: meta.titleEn,
    refAr,
    refEn,
    introAr: clean(r.introduction),
    introEn: '',
    textAr,
    textEn: '',
    conclusionAr: clean(r.conclusion),
    conclusionEn: '',
  };
}

function parseSection(s) {
  const { key, titleAr, titleEn } = classifySection(s);
  const readings = [];
  for (const sub of s.subSections || []) {
    for (const r of sub.readings || []) {
      const hasPsalm = readings.some((x) => x.kind === 'psalm');
      readings.push(parseReadingItem(sub, r, hasPsalm));
    }
  }
  return { key, titleAr, titleEn, readings };
}

/**
 * Normalizes raw Katameros Arabic API response (and optional English response)
 * into canonical DayReadings payload with bilingual commemoration fields.
 *
 * @param {object} raw Raw Arabic API JSON from Katameros (`languageId=3`).
 * @param {string} dateIso 'YYYY-MM-DD'.
 * @param {object|null} [rawEn=null] Optional raw English API JSON (`languageId=2`).
 * @returns {object} Canonical DayReadings JSON with bilingual commemoration fields.
 */
export function parseKatamerosDay(raw, dateIso, rawEn = null) {
  const sections = (raw.sections || []).map(parseSection);
  const feastAr = clean(raw.title);
  const feastEn = clean(rawEn?.title);
  const synaxariumAr = extractSynaxariumTitles(raw);
  const synaxariumEn = rawEn ? extractSynaxariumTitles(rawEn) : [];

  return {
    date: dateIso,
    coptic: clean(raw.copticDate) || copticDateOfIso(dateIso),
    titleAr: feastAr,
    titleEn: feastEn,
    feastAr,
    feastEn,
    synaxariumAr,
    synaxariumEn,
    sections,
    source: 'api.katameros.app',
    bibleAr: 'Van Dyck',
    bibleEn: 'refs-only',
  };
}

/**
 * Counts total readings and synaxarium items in normalized DayReadings payload.
 */
export function countReadingsAndSynaxarium(dayReadings) {
  let readingsCount = 0;
  let synaxariumCount = 0;
  for (const sec of dayReadings.sections || []) {
    for (const r of sec.readings || []) {
      readingsCount++;
      if (r.kind === 'synaxarium') {
        synaxariumCount++;
      }
    }
  }
  return { readingsCount, synaxariumCount };
}

/**
 * Fetches Katameros API for a specific date in ISO format with AbortController timeout and 1 retry.
 *
 * @param {string} dateIso 'YYYY-MM-DD'
 * @param {typeof fetch} [fetchImpl=fetch]
 * @param {{ languageId?: number, timeoutMs?: number, baseDelayMs?: number }} [options={}]
 * @returns {Promise<object>} Raw API JSON
 */
export async function fetchKatamerosRaw(dateIso, fetchImpl = fetch, options = {}) {
  const { languageId = 3, timeoutMs = DEFAULT_FETCH_TIMEOUT_MS, baseDelayMs = 50 } = options;
  const ddmmyyyy = formatDdMmYyyy(dateIso);
  const url = `${API_BASE}/${ddmmyyyy}?languageId=${languageId}`;
  const res = await fetchWithRetry(
    fetchImpl,
    url,
    {
      headers: {
        Accept: 'application/json',
        'User-Agent': 'church-portal (github.com/Kerollosmm/church-portal)',
      },
    },
    { maxRetries: 1, timeoutMs, baseDelayMs },
  );

  if (!res.ok) {
    throw new Error(`Katameros API failed (${res.status}) for ${dateIso}: ${url}`);
  }

  return await res.json();
}

function resolveServiceAccount(env, options) {
  let rawSa = env?.FIREBASE_SERVICE_ACCOUNT || options.serviceAccount;
  if (!rawSa && typeof process !== 'undefined' && process.env?.FIREBASE_SERVICE_ACCOUNT) {
    rawSa = process.env.FIREBASE_SERVICE_ACCOUNT;
  }
  return rawSa || null;
}

async function readExistingKvReadings(env, kvKey, force) {
  if (force || !env?.PUSH_KV?.get) return null;
  try {
    const existing = await env.PUSH_KV.get(kvKey, { type: 'json' });
    if (existing?.sections?.length > 0) return existing;
  } catch (e) {
    console.warn(`[readings_syncer] KV check error for ${kvKey}:`, e);
  }
  return null;
}

async function writeReadingsToFirestore(env, dateIso, dayReadings, options) {
  const rawSa = resolveServiceAccount(env, options);
  if (!rawSa) {
    console.warn(`[readings_syncer] No FIREBASE_SERVICE_ACCOUNT provided; skipping Firestore write.`);
    return;
  }
  const sa = typeof rawSa === 'string' ? JSON.parse(rawSa) : rawSa;
  const projectId = env?.FIREBASE_PROJECT_ID || sa.project_id || 'asafra-church-portal';
  const token = await getCachedAccessToken(sa, env, options.fetchImpl, options.nowMs);
  await setDocRest(projectId, token, `readings/${dateIso}`, dayReadings, options.fetchImpl);
}

function resolveSyncConfig(options) {
  const fetchImpl = options.fetchImpl || fetch;
  const nowMs = options.nowMs || Date.now();
  const dateIso = options.targetDate || calculateLiturgicalRolloverDate(new Date(nowMs));
  const force = Boolean(options.force);
  const fetchOpts = {
    timeoutMs: options.timeoutMs ?? DEFAULT_FETCH_TIMEOUT_MS,
    baseDelayMs: options.baseDelayMs ?? 50,
  };
  return { fetchImpl, nowMs, dateIso, force, fetchOpts };
}

async function writeReadingsToKv(env, kvKey, dayReadings) {
  if (!env?.PUSH_KV?.put) return;
  try {
    await env.PUSH_KV.put(kvKey, JSON.stringify(dayReadings), {
      expirationTtl: KV_TTL_SECONDS,
    });
  } catch (e) {
    console.warn(`[readings_syncer] Failed to write KV for ${kvKey}:`, e);
  }
}

/**
 * Main ingestion routine migrating Katameros and Synaxarium into Cloudflare Worker.
 *
 * @param {object} env Cloudflare Worker environment (contains PUSH_KV, FIREBASE_SERVICE_ACCOUNT, etc.)
 * @param {object} [options={}]
 * @param {string} [options.targetDate] Optional override date (YYYY-MM-DD). Default computed via rollover.
 * @param {boolean} [options.force=false] Force overwrite even if KV/Firestore already has fresh data.
 * @param {typeof fetch} [options.fetchImpl=fetch] Fetch implementation.
 * @param {number} [options.nowMs=Date.now()]
 * @param {number} [options.timeoutMs=DEFAULT_FETCH_TIMEOUT_MS]
 * @param {number} [options.baseDelayMs=50]
 * @returns {Promise<{ date: string, status: 'ok' | 'skipped', readingsCount: number, synaxariumCount: number }>}
 */
export async function syncDailyReadingsAndSynaxarium(env, options = {}) {
  const { fetchImpl, nowMs, dateIso, force, fetchOpts } = resolveSyncConfig(options);

  // 1. Idempotency check via KV
  const kvKey = `reading:${dateIso}`;
  const existing = await readExistingKvReadings(env, kvKey, force);
  if (existing) {
    const { readingsCount, synaxariumCount } = countReadingsAndSynaxarium(existing);
    return { date: dateIso, status: 'skipped', readingsCount, synaxariumCount };
  }

  // 2. Fetch Arabic (languageId=3) and English (languageId=2) from Katameros API; propagate errors to Sentry.
  const rawAr = await fetchKatamerosRaw(dateIso, fetchImpl, { ...fetchOpts, languageId: 3 });
  const rawEn = await fetchKatamerosRaw(dateIso, fetchImpl, { ...fetchOpts, languageId: 2 });

  // 3. Normalize bilingual DayReadings payload
  const dayReadings = parseKatamerosDay(rawAr, dateIso, rawEn);
  const { readingsCount, synaxariumCount } = countReadingsAndSynaxarium(dayReadings);

  // 4. Write to Firestore readings/<date> (propagate errors; never mark KV cached if Firestore fails).
  await writeReadingsToFirestore(env, dateIso, dayReadings, {
    ...options,
    fetchImpl,
    nowMs,
  });

  // 5. Cache in PUSH_KV with 7-day TTL
  await writeReadingsToKv(env, kvKey, dayReadings);

  return {
    date: dateIso,
    status: 'ok',
    readingsCount,
    synaxariumCount,
  };
}
