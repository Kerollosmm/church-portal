import { toCairoIsoDate } from './push_reminders.js';

export const MAX_SEASON_RETRY_TICKS = 3;

export const SEASON_TOPICS = [
  'app_seasons_ar',
  'app_seasons_en',
  'web_seasons_ar',
  'web_seasons_en',
];

function parseAttempts(parts) {
  if (parts.length < 7) return 1;
  const parsed = Number.parseInt(parts[6], 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : 1;
}

/**
 * Parses a single \x1f-delimited sentLog entry for season state tracking.
 *
 * @param {string} entry Raw sentLog string.
 * @returns {{ key: string, sentAtIso: string, result: string, isLegacyPartial: boolean, topicsSent: string[], attempts: number } | null}
 */
export function parseSeasonLogEntry(entry) {
  if (typeof entry !== 'string') return null;
  const parts = entry.split('\x1f');
  const key = parts[0];
  if (!key) return null;

  const sentAtIso = parts[1] || '';
  const result = parts[2] || '';
  const isLegacyPartial = result === 'partial' && parts.length < 6;
  const topicsSent = parts.length >= 6 ? parts[5].split(',').filter(Boolean) : [];
  return { key, sentAtIso, result, isLegacyPartial, topicsSent, attempts: parseAttempts(parts) };
}

/**
 * Serializes a 7-field \x1f-delimited season sentLog entry.
 *
 * @param {object} params
 * @param {string} params.logKey
 * @param {string} params.nowIso
 * @param {string} params.result
 * @param {string} params.titleAr
 * @param {string} params.trigger
 * @param {string[]} params.topicsSent
 * @param {number} [params.attempts=1]
 * @returns {string}
 */
export function formatSeasonLogEntry({
  logKey,
  nowIso,
  result,
  titleAr,
  trigger,
  topicsSent,
  attempts = 1,
}) {
  return `${logKey}\x1f${nowIso}\x1f${result}\x1f${titleAr}\x1f${trigger}\x1f${topicsSent.join(',')}\x1f${attempts}`;
}

function isTerminalSeasonEntry({ result, isLegacyPartial }) {
  return (
    result === 'complete' ||
    result === 'ok' ||
    result === 'failed' ||
    isLegacyPartial
  );
}

function isRetryableSeasonEntry({ key, result }, completedKeys, retryStateByKey) {
  if (result !== 'partial' && result !== 'error') return false;
  return !completedKeys.has(key) && !retryStateByKey.has(key);
}

/**
 * Extracts completed season keys and retryable state (topicsSent + attempts) from sentLog.
 *
 * @param {Array<string>} sentLog
 * @returns {{ completedKeys: Set<string>, retryStateByKey: Map<string, { topicsSent: string[], attempts: number }> }}
 */
export function extractSeasonSentState(sentLog) {
  const completedKeys = new Set();
  const retryStateByKey = new Map();

  for (const raw of sentLog) {
    const parsed = parseSeasonLogEntry(raw);
    if (!parsed) continue;

    // Legacy 'partial' entries written before per-topic topicsSent tracking have no
    // topicsSent field; treat them as done so we never double-send to already-notified topics.
    if (isTerminalSeasonEntry(parsed)) {
      completedKeys.add(parsed.key);
    } else if (isRetryableSeasonEntry(parsed, completedKeys, retryStateByKey)) {
      retryStateByKey.set(parsed.key, {
        topicsSent: parsed.topicsSent,
        attempts: parsed.attempts,
      });
    }
  }

  return { completedKeys, retryStateByKey };
}

/**
 * Returns the subset of SEASON_TOPICS not yet sent for an alert.
 *
 * @param {string[]} [topicsSent=[]]
 * @returns {string[]}
 */
export function getMissingSeasonTopics(topicsSent = []) {
  const sentSet = new Set(Array.isArray(topicsSent) ? topicsSent : []);
  return SEASON_TOPICS.filter((st) => !sentSet.has(st));
}

/**
 * Updates per-alert delivery tracking for a single topic send result.
 *
 * @param {string} status
 * @param {string} topic
 * @param {Set<string>} sentSet
 * @param {{ sentTopicsCount: number, hadRealFailure: boolean, hadCap: boolean }} outcome
 * @returns {boolean} True when a real FCM HTTP attempt was issued.
 */
export function recordSeasonTopicOutcome(status, topic, sentSet, outcome) {
  if (status === 'retry:subrequest_cap') {
    outcome.hadCap = true;
    return false;
  }
  if (status === 'ok') {
    sentSet.add(topic);
  } else {
    outcome.hadRealFailure = true;
  }
  outcome.sentTopicsCount++;
  return true;
}

function isCompleteDelivery(topicsSent, hadRealFailure, hadCap) {
  if (hadRealFailure || hadCap) return false;
  return topicsSent.length === SEASON_TOPICS.length;
}

function isFailedDelivery(hadRealFailure, attempts, maxTicks) {
  if (!hadRealFailure) return false;
  return attempts >= maxTicks;
}

/**
 * Computes the delivery result status, attempt count, and whether the alert is terminal for the day.
 *
 * @param {object} params
 * @param {string[]} params.topicsSent
 * @param {boolean} params.hadRealFailure
 * @param {boolean} [params.hadCap=false]
 * @param {number} [params.prevAttempts=0]
 * @param {boolean} [params.hadRealResult=true]
 * @param {number} [params.maxTicks=MAX_SEASON_RETRY_TICKS]
 * @returns {{ complete: boolean, terminal: boolean, shouldPersist: boolean, result: 'complete'|'partial'|'error'|'failed', attempts: number }}
 */
export function summarizeSeasonDelivery({
  topicsSent,
  hadRealFailure,
  hadCap = false,
  prevAttempts = 0,
  hadRealResult = true,
  maxTicks = MAX_SEASON_RETRY_TICKS,
}) {
  const attempts = hadRealResult ? prevAttempts + 1 : prevAttempts;
  const attemptsChanged = attempts !== prevAttempts;
  if (isCompleteDelivery(topicsSent, hadRealFailure, hadCap)) {
    return { complete: true, terminal: true, shouldPersist: true, result: 'complete', attempts };
  }
  if (isFailedDelivery(hadRealFailure, attempts, maxTicks)) {
    return { complete: false, terminal: true, shouldPersist: true, result: 'failed', attempts };
  }
  return {
    complete: false,
    terminal: false,
    shouldPersist: attemptsChanged,
    result: topicsSent.length > 0 ? 'partial' : 'error',
    attempts,
  };
}

/**
 * Replaces any existing sentLog entry for logKey and prepends the updated entry.
 *
 * @param {Array<string>} sentLog
 * @param {string} logKey
 * @param {string} formattedEntry
 * @returns {Array<string>}
 */
export function upsertSeasonLogEntry(sentLog, logKey, formattedEntry) {
  const filtered = sentLog.filter((entry) => {
    if (typeof entry !== 'string') return true;
    return entry.split('\x1f')[0] !== logKey;
  });
  sentLog.length = 0;
  sentLog.push(formattedEntry, ...filtered);
  return sentLog;
}

function isProtectedTodaySeasonEntry(entry, todayCairoIso) {
  const parsed = parseSeasonLogEntry(entry);
  if (!parsed || !parsed.key.startsWith('season:')) return false;
  return toCairoIsoDate(parsed.sentAtIso) === todayCairoIso;
}

/**
 * Trims sentLog to maxSize while preserving all season entries dated today.
 *
 * @param {Array<string>} sentLog
 * @param {number} maxSize
 * @param {string} todayCairoIso
 * @returns {Array<string>}
 */
export function trimSentLog(sentLog, maxSize, todayCairoIso) {
  if (sentLog.length <= maxSize) return sentLog;

  const head = sentLog.slice(0, maxSize);
  const protectedTail = sentLog
    .slice(maxSize)
    .filter((entry) => isProtectedTodaySeasonEntry(entry, todayCairoIso));

  if (protectedTail.length === 0) return head;

  const trimmedHead = [];
  let slotsToDrop = protectedTail.length;
  for (let i = head.length - 1; i >= 0; i--) {
    const entry = head[i];
    if (slotsToDrop > 0 && !isProtectedTodaySeasonEntry(entry, todayCairoIso)) {
      slotsToDrop--;
      continue;
    }
    trimmedHead.unshift(entry);
  }
  return [...trimmedHead, ...protectedTail].slice(0, maxSize);
}
