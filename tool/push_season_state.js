export const SEASON_TOPICS = [
  'app_seasons_ar',
  'app_seasons_en',
  'web_seasons_ar',
  'web_seasons_en',
];

/**
 * Parses a single \x1f-delimited sentLog entry for season state tracking.
 *
 * @param {string} entry Raw sentLog string.
 * @returns {{ key: string, result: string, isLegacyPartial: boolean, topicsSent: string[] } | null}
 */
export function parseSeasonLogEntry(entry) {
  if (typeof entry !== 'string') return null;
  const parts = entry.split('\x1f');
  const key = parts[0];
  const result = parts[2] || '';
  if (!key) return null;

  const isLegacyPartial = result === 'partial' && parts.length < 6;
  const topicsSent = parts.length >= 6 ? parts[5].split(',').filter(Boolean) : [];
  return { key, result, isLegacyPartial, topicsSent };
}

/**
 * Serializes a 6-field \x1f-delimited season sentLog entry.
 *
 * @param {object} params
 * @param {string} params.logKey
 * @param {string} params.nowIso
 * @param {string} params.result
 * @param {string} params.titleAr
 * @param {string} params.trigger
 * @param {string[]} params.topicsSent
 * @returns {string}
 */
export function formatSeasonLogEntry({ logKey, nowIso, result, titleAr, trigger, topicsSent }) {
  return `${logKey}\x1f${nowIso}\x1f${result}\x1f${titleAr}\x1f${trigger}\x1f${topicsSent.join(',')}`;
}

function isCompletedEntry({ result, isLegacyPartial }) {
  return result === 'complete' || result === 'ok' || isLegacyPartial;
}

function isTrackablePartial({ key, result }, completedKeys, topicsSentByKey) {
  if (result !== 'partial') return false;
  return !completedKeys.has(key) && !topicsSentByKey.has(key);
}

/**
 * Extracts completed season keys and partial topicsSent lists from sentLog.
 *
 * @param {Array<string>} sentLog
 * @returns {{ completedKeys: Set<string>, topicsSentByKey: Map<string, string[]> }}
 */
export function extractSeasonSentState(sentLog) {
  const completedKeys = new Set();
  const topicsSentByKey = new Map();

  for (const raw of sentLog) {
    const parsed = parseSeasonLogEntry(raw);
    if (!parsed) continue;

    // Legacy 'partial' entries written before per-topic topicsSent tracking have no
    // topicsSent field; treat them as done so we never double-send to already-notified topics.
    if (isCompletedEntry(parsed)) {
      completedKeys.add(parsed.key);
    } else if (isTrackablePartial(parsed, completedKeys, topicsSentByKey)) {
      topicsSentByKey.set(parsed.key, parsed.topicsSent);
    }
  }

  return { completedKeys, topicsSentByKey };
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
 * Computes the delivery result status for a season alert.
 *
 * @param {string[]} topicsSent
 * @param {boolean} anyFailed
 * @returns {{ complete: boolean, result: 'complete'|'partial'|'error' }}
 */
export function summarizeSeasonDelivery(topicsSent, anyFailed) {
  const complete = topicsSent.length === SEASON_TOPICS.length && !anyFailed;
  if (complete) return { complete: true, result: 'complete' };
  return { complete: false, result: topicsSent.length > 0 ? 'partial' : 'error' };
}
