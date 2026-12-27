// Pure Web-API FCM push sender and scheduler for church-portal (ADR-059).
// Runs every 15 minutes on Cloudflare Workers cron (*/15 * * * *) and as a Node 22 CLI fallback.
// Zero native Node dependencies. Strictly capped at 16 FCM topic sends and <= 25 subrequests per run.

import { runWithConcurrency } from './async_pool.js';
import { batchGetDocs, fetchWithTimeout, isSoftDeleted, patchDoc } from './firestore_rest.js';
import { resolveFirebaseAuth } from './push_auth.js';
import {
  getRemindersSpec,
  isPushTypeEnabled,
  isReminderSourceEnabled,
  leadLabel,
  renderReminderTemplate,
} from './push_config.js';
import { getCairoNow, runDailySeasons } from './push_daily.js';
import { cairoToUtc, getCairoParts } from './push_reminders.js';
import {
  formatSeasonLogEntry,
  getMissingSeasonTopics,
  recordSeasonTopicOutcome,
  SEASON_TOPICS,
  summarizeSeasonDelivery,
  trimSentLog,
  upsertSeasonLogEntry,
} from './push_season_state.js';
import { reportWorkerSentryEvent, scrubSentryText } from './worker_sentry.js';

export const MAX_FCM_SENDS_PER_RUN = 16;
export const FCM_CONCURRENCY = 4;
export const MAX_SENT_LOG_SIZE = 30;
export const CLAIM_STALE_MS = 10 * 60 * 1000; // 10 minutes
export const EXPIRE_WINDOW_MS = 24 * 60 * 60 * 1000; // 24 hours

const MAX_TOPIC_ATTEMPTS = 3;
const MAX_FCM_ATTEMPTS = 3;
// Cloudflare Worker Free Tier allows 50 external fetch subrequests and 10 ms CPU time per invocation.
export const MAX_SUBREQUESTS_PER_RUN = 35; // Strictly <= 35 external subrequests per invocation

/**
 * Calculates remaining seconds until 23:59:59 Africa/Cairo end of day.
 * The end is derived from the start of the next Cairo day minus one second, so
 * the repeated 23:xx hour on the DST fall-back day still counts in full.
 * Floor at 300 seconds (5 minutes).
 */
export function secondsUntilCairoEndOfDay(nowMs) {
  const parts = getCairoParts(new Date(nowMs));
  // Date.UTC normalizes day + 1 across month/year ends.
  const nextDayStartUtc = cairoToUtc(parts.year, parts.month, parts.day + 1, 0, 0, 0);
  const endMs = nextDayStartUtc.getTime() - 1000;
  return Math.max(300, Math.floor((endMs - nowMs) / 1000));
}

/**
 * Checks in with Sentry Crons monitor if URL is configured (fail-open).
 */
export async function sentryCheckIn(cronsUrl, status, fetchImpl = fetch) {
  if (!cronsUrl || typeof cronsUrl !== 'string') return;
  try {
    const sep = cronsUrl.includes('?') ? '&' : '?';
    await fetchWithTimeout(fetchImpl, `${cronsUrl}${sep}status=${status}`, { method: 'POST' });
  } catch {
    // Fail-open: monitoring errors must not abort push delivery
  }
}

/**
 * Sanitizes a notification link to a strictly same-origin relative path.
 * Falls back to '/' for non-relative paths, leading '//', backslashes,
 * control/whitespace/HTML-quote characters, or cross-origin URL resolution.
 */
export function sanitizeNotificationLink(raw) {
  if (!raw || typeof raw !== 'string') return '/';
  const trimmed = raw.trim();
  if (!trimmed.startsWith('/') || trimmed.startsWith('//') || trimmed.includes('\\')) return '/';
  if (/[\x00-\x1f\x7f<>"'\s]/.test(trimmed)) return '/';
  try {
    if (new URL(trimmed, 'https://example.invalid').origin !== 'https://example.invalid') {
      return '/';
    }
  } catch {
    return '/';
  }
  return trimmed;
}

/**
 * Parses a ScheduledNotification string row (9 \u001f-separated fields).
 */
export function parseScheduleRow(raw) {
  if (typeof raw !== 'string') return null;
  const parts = raw.split('\x1f');
  if (parts.length < 9) return null;
  const [id, atUtcIso, targets, titleAr, titleEn, bodyAr, bodyEn, link, eventKey] = parts;
  if (![id, atUtcIso, titleAr, bodyAr, link].every(Boolean)) return null;
  const atUtc = new Date(atUtcIso);
  if (isNaN(atUtc.getTime())) return null;

  return {
    id: id.trim(),
    atUtcIso: atUtcIso.trim(),
    atUtc,
    targets: targets.trim() || 'all',
    titleAr: titleAr.trim(),
    titleEn: titleEn.trim(),
    bodyAr: bodyAr.trim(),
    bodyEn: bodyEn.trim(),
    link: sanitizeNotificationLink(link),
    eventKey: eventKey.trim(),
  };
}

function _buildFcmData(data, ttlSeconds) {
  return {
    nid: data.nid,
    type: data.type || 'announcements',
    lang: data.lang || 'ar',
    title: data.title,
    body: data.body,
    link: sanitizeNotificationLink(data.link),
    eventKey: data.eventKey || '',
    sentAt: data.sentAt,
    ttl: `${ttlSeconds}s`,
    urgency: 'high',
  };
}

function _assignFcmTarget(message, target) {
  if (target?.condition) {
    message.condition = target.condition;
    return;
  }
  message.topic = typeof target === 'string' ? target : target?.topic;
}

function _buildFcmMessagePayload(target, data) {
  const ttlSeconds = data.ttlSeconds ? String(data.ttlSeconds) : '86400';
  const message = {
    data: _buildFcmData(data, ttlSeconds),
    android: { priority: 'high' },
    apns: {
      headers: { 'apns-push-type': 'alert', 'apns-priority': '10' },
      payload: {
        aps: {
          alert: { title: data.title, body: data.body },
          sound: 'default',
        },
      },
    },
    webpush: {
      headers: { Urgency: 'high', TTL: ttlSeconds },
    },
  };
  _assignFcmTarget(message, target);
  return { message };
}

function _extractFcmErrorCode(errText, status) {
  const fallback = `http_${status}`;
  try {
    const err = JSON.parse(errText)?.error;
    return err?.status || err?.message || fallback;
  } catch {
    return fallback;
  }
}

async function _parseFcmError(res, attempts, isTransient) {
  const errText = await res.text().catch(() => '');
  const code = _extractFcmErrorCode(errText, res.status);
  const prefix = isTransient ? `retry:${attempts}` : 'error';
  return { status: `${prefix}:${code}` };
}

function _syncSubrequestCount(subrequestBudget) {
  if (subrequestBudget?.tracker && subrequestBudget.tracker.count > subrequestBudget.count) {
    subrequestBudget.count = subrequestBudget.tracker.count;
  }
}

function _canRetryFcm(attempts, subrequestBudget) {
  if (attempts >= MAX_FCM_ATTEMPTS) return false;
  _syncSubrequestCount(subrequestBudget);
  return !subrequestBudget || subrequestBudget.count < subrequestBudget.max;
}

function _consumeSubrequestSlot(subrequestBudget) {
  if (!subrequestBudget) return true;
  _syncSubrequestCount(subrequestBudget);
  if (subrequestBudget.count >= subrequestBudget.max) return false;
  subrequestBudget.count++;
  return true;
}

function _hasRetryHeadroom(subrequestBudget, inFlight) {
  if (!subrequestBudget || inFlight === 0) return true;
  _syncSubrequestCount(subrequestBudget);
  return subrequestBudget.max - subrequestBudget.count > inFlight * (MAX_FCM_ATTEMPTS - 1);
}

async function _runFcmTasks(items, subrequestBudget, taskFn) {
  let inFlight = 0;
  const waiters = [];
  const acquireSlot = async () => {
    while (!_hasRetryHeadroom(subrequestBudget, inFlight)) {
      await new Promise((resolve) => waiters.push(resolve));
    }
    inFlight++;
  };
  const releaseSlot = () => {
    inFlight--;
    while (waiters.length > 0) waiters.shift()();
  };
  return runWithConcurrency(items, FCM_CONCURRENCY, async (item) => {
    await acquireSlot();
    try {
      return await taskFn(item);
    } finally {
      releaseSlot();
    }
  });
}

async function _handleFcmResponse(res, attempts, subrequestBudget) {
  if (res.ok) {
    const json = await res.json().catch(() => ({}));
    const result = json.name ? { status: 'ok', name: json.name } : { status: 'unconfirmed' };
    return { done: true, result };
  }

  const isTransient = res.status === 429 || (res.status >= 500 && res.status < 600);
  if (isTransient && _canRetryFcm(attempts, subrequestBudget)) {
    await new Promise((resolve) => setTimeout(resolve, attempts * 300));
    return { done: false };
  }
  return { done: true, result: await _parseFcmError(res, attempts, isTransient) };
}

async function _sendFcmAttempt({ url, token, body, fetchImpl, attempts, subrequestBudget }) {
  try {
    const res = await fetchWithTimeout(fetchImpl, url, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${token}`,
        'Content-Type': 'application/json',
      },
      body: JSON.stringify(body),
    });
    return await _handleFcmResponse(res, attempts, subrequestBudget);
  } catch (netErr) {
    if (_canRetryFcm(attempts, subrequestBudget)) {
      await new Promise((resolve) => setTimeout(resolve, attempts * 300));
      return { done: false };
    }
    const msg = netErr?.message || 'unknown';
    return { done: true, result: { status: `error:network_${msg}` } };
  }
}

/**
 * Sends a data-only FCM message to a topic or condition with automatic retry on transient errors.
 * Accepts optional 5th (`fetchImpl`) and 6th (`subrequestBudget`) positional arguments.
 *
 * @param {string} projectId Google Cloud Project ID.
 * @param {string} token Google OAuth2 Bearer token.
 * @param {string|{ topic?: string, condition?: string }} target Topic or object with condition / topic.
 * @param {object} data Message payload fields.
 * @returns {Promise<{ status: string, name?: string }>}
 */
export async function sendFcmMessage(projectId, token, target, data) {
  const fetchImpl = arguments[4] || fetch;
  const subrequestBudget = arguments[5] || null;
  const url = `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`;
  const body = _buildFcmMessagePayload(target, data);

  for (let attempts = 1; attempts <= MAX_FCM_ATTEMPTS; attempts++) {
    if (!_consumeSubrequestSlot(subrequestBudget)) {
      return { status: 'retry:subrequest_cap' };
    }
    const outcome = await _sendFcmAttempt({ url, token, body, fetchImpl, attempts, subrequestBudget });
    if (outcome.done) return outcome.result;
  }

  return { status: 'retry:3:exhausted' };
}

async function sendSeasonTopic(ctx, alert, st) {
  const { projectId, token, dryRun, nowMs, nowIso, fetchImpl, subrequestBudget } = ctx;
  if (dryRun) return 'ok';
  const lang = st.endsWith('_en') ? 'en' : 'ar';
  const res = await sendFcmMessage(
    projectId,
    token,
    st,
    {
      nid: alert.nid,
      type: 'seasons',
      lang,
      title: lang === 'en' ? alert.titleEn : alert.titleAr,
      body: lang === 'en' ? alert.bodyEn : alert.bodyAr,
      link: alert.link,
      eventKey: alert.eventKey,
      sentAt: nowIso,
      ttlSeconds: String(Math.max(300, secondsUntilCairoEndOfDay(nowMs))),
    },
    fetchImpl,
    subrequestBudget,
  );
  return res.status;
}

async function sendSingleSeasonAlert(ctx, alert) {
  const { resultsSummary, subrequestBudget } = ctx;
  const sentSet = new Set(Array.isArray(alert.topicsSent) ? alert.topicsSent : []);
  const pendingTopics = getMissingSeasonTopics(alert.topicsSent);
  const outcome = { sentTopicsCount: 0, hadRealFailure: false, hadCap: false };

  const fcmRemaining = Math.max(0, MAX_FCM_SENDS_PER_RUN - resultsSummary.fcmSends);
  const topicsToSend = pendingTopics.slice(0, fcmRemaining);
  if (topicsToSend.length < pendingTopics.length) outcome.hadCap = true;

  const statuses = await _runFcmTasks(topicsToSend, subrequestBudget, (st) =>
    sendSeasonTopic(ctx, alert, st),
  );
  for (let i = 0; i < topicsToSend.length; i++) {
    if (recordSeasonTopicOutcome(statuses[i], topicsToSend[i], sentSet, outcome)) {
      resultsSummary.fcmSends++;
    }
  }

  const topicsSent = SEASON_TOPICS.filter((st) => sentSet.has(st));
  const hadRealResult = outcome.sentTopicsCount > 0 || outcome.hadRealFailure;
  const summary = summarizeSeasonDelivery({
    topicsSent,
    hadRealFailure: outcome.hadRealFailure,
    hadCap: outcome.hadCap,
    prevAttempts: alert.seasonAttempts || 0,
    hadRealResult,
  });
  return { ...summary, sentTopicsCount: outcome.sentTopicsCount, topicsSent };
}

async function sendSeasonAlerts(ctx) {
  const { alerts, sentLog, resultsSummary, nowIso, trigger } = ctx;
  let allSeasonAlertsComplete = true;

  for (const alert of alerts) {
    const { complete, terminal, shouldPersist, result, topicsSent, attempts } =
      await sendSingleSeasonAlert(ctx, alert);
    if (complete) resultsSummary.dailySeasonsSent++;
    if (!terminal) allSeasonAlertsComplete = false;
    if (shouldPersist) {
      upsertSeasonLogEntry(
        sentLog,
        alert.logKey,
        formatSeasonLogEntry({
          logKey: alert.logKey,
          nowIso,
          result,
          titleAr: alert.titleAr,
          trigger,
          topicsSent,
          attempts,
        }),
      );
    }
  }

  return allSeasonAlertsComplete;
}

function _topicsForTarget(targets) {
  const topics = [];
  if (targets === 'all' || targets === 'app') {
    topics.push('app_announcements_ar', 'app_announcements_en');
  }
  if (targets === 'all' || targets === 'web') {
    topics.push('web_announcements_ar', 'web_announcements_en');
  }
  return topics;
}

async function _handlePushDisabled({ projectId, token, notifications, dryRun, nowIso, sentryUrl, fetchImpl, sentryInProgress }) {
  const health = notifications.health || {};
  if (!dryRun) {
    await patchDoc(
      projectId,
      token,
      'settings/notifications',
      { health: { ...health, lastRunAt: nowIso } },
      ['health.lastRunAt'],
      null,
      fetchImpl,
    ).catch(() => {});
  }
  await sentryInProgress;
  await sentryCheckIn(sentryUrl, 'ok', fetchImpl);
  return { status: 'skipped', reason: 'push_disabled' };
}

function _pruneOrphanedStatuses(statusMap, scheduleRows) {
  const validIds = new Set(scheduleRows.map((r) => r.id));
  for (const k of Object.keys(statusMap)) {
    if (!validIds.has(k)) delete statusMap[k];
  }
}

function _isFreshClaim(rowStatus, nowMs) {
  if (rowStatus.state !== 'sending') return false;
  const claimedAt = rowStatus.claimedAt ? new Date(rowStatus.claimedAt).getTime() : 0;
  return nowMs - claimedAt <= CLAIM_STALE_MS;
}

function _isTopicNeeded(state, attemptsCount) {
  if (state === 'ok' || state === 'unconfirmed') return false;
  const numAttempts = attemptsCount || (state && state !== 'retry:subrequest_cap' ? 1 : 0);
  return numAttempts < MAX_TOPIC_ATTEMPTS;
}

function _neededTopicsForRow(row, rowStatus) {
  const currentTopics = rowStatus.topics || {};
  const attempts = rowStatus.attempts || {};
  return _topicsForTarget(row.targets).filter((t) => _isTopicNeeded(currentTopics[t], attempts[t]));
}

function _markRowExpired(statusMap, rowId, rowStatus) {
  if (rowStatus.state === 'expired') return;
  statusMap[rowId] = { ...rowStatus, state: 'expired', result: 'expired' };
}

function _evaluateScheduleRow(row, statusMap, nowMs) {
  const rowStatus = statusMap[row.id] || {};
  if (rowStatus.state === 'ok') return null;

  if (nowMs - row.atUtc.getTime() > EXPIRE_WINDOW_MS) {
    _markRowExpired(statusMap, row.id, rowStatus);
    return null;
  }

  if (row.atUtc.getTime() > nowMs || _isFreshClaim(rowStatus, nowMs)) return null;
  const neededTopics = _neededTopicsForRow(row, rowStatus);
  return neededTopics.length > 0 ? { row, neededTopics } : null;
}

function _selectDueScheduleRows(scheduleRows, statusMap, nowMs) {
  let fcmSendsCount = 0;
  const dueRows = [];

  for (const row of scheduleRows) {
    const entry = _evaluateScheduleRow(row, statusMap, nowMs);
    if (!entry) continue;
    if (fcmSendsCount + entry.neededTopics.length <= MAX_FCM_SENDS_PER_RUN) {
      dueRows.push(entry);
      fcmSendsCount += entry.neededTopics.length;
    }
  }
  return dueRows;
}

async function _claimDueRows({ projectId, token, dueRows, statusMap, notifUpdateTime, dryRun, nowIso, fetchImpl }) {
  if (dueRows.length === 0 || dryRun) {
    return { claimConflict: false, notifUpdateTime };
  }

  for (const { row } of dueRows) {
    statusMap[row.id] = { ...(statusMap[row.id] || {}), state: 'sending', claimedAt: nowIso };
  }

  try {
    const patchRes = await patchDoc(
      projectId,
      token,
      'settings/notifications',
      { status: statusMap },
      ['status'],
      notifUpdateTime,
      fetchImpl,
    );
    return { claimConflict: false, notifUpdateTime: patchRes.updateTime };
  } catch (err) {
    if (err.isConflict) return { claimConflict: true, notifUpdateTime };
    throw err;
  }
}

function _resolveOverallRowState(allCandidate, topicsState) {
  if (allCandidate.every((t) => topicsState[t] === 'ok')) return 'ok';
  if (allCandidate.some((t) => topicsState[t] === 'ok')) return 'partial';
  if (allCandidate.some((t) => topicsState[t] === 'unconfirmed')) return 'unconfirmed';
  return 'error';
}

function _channelState(topicsState, prefix) {
  const ar = topicsState[`${prefix}_announcements_ar`];
  const en = topicsState[`${prefix}_announcements_en`];
  if (ar === 'ok' && en === 'ok') return 'ok';
  return ar || en ? 'error' : null;
}

function _computeRowState(rowTargets, topicsState) {
  const allCandidate = _topicsForTarget(rowTargets);
  return {
    newState: _resolveOverallRowState(allCandidate, topicsState),
    webState: _channelState(topicsState, 'web'),
    appState: _channelState(topicsState, 'app'),
  };
}

async function _sendScheduledTopic(ctx, row, topic) {
  const { projectId, token, dryRun, nowIso, fetchImpl, subrequestBudget } = ctx;
  if (dryRun) return { status: 'dry_run' };

  const lang = topic.endsWith('_en') ? 'en' : 'ar';
  const title = lang === 'en' && row.titleEn ? row.titleEn : row.titleAr;
  const body = lang === 'en' && row.bodyEn ? row.bodyEn : row.bodyAr;

  return sendFcmMessage(
    projectId,
    token,
    topic,
    { nid: row.id, type: 'announcements', lang, title, body, link: row.link, eventKey: row.eventKey, sentAt: nowIso },
    fetchImpl,
    subrequestBudget,
  );
}

function _applyScheduledRowResults(ctx, { row, neededTopics }, topicResults) {
  const { statusMap, sentLog, resultsSummary, nowIso, trigger } = ctx;
  const rowStatus = statusMap[row.id] || {};
  const topicsState = { ...(rowStatus.topics || {}) };
  const attempts = { ...(rowStatus.attempts || {}) };

  for (const t of neededTopics) {
    const res = topicResults.get(`${row.id}\x1f${t}`);
    if (res.status !== 'retry:subrequest_cap') {
      attempts[t] = (attempts[t] || 0) + 1;
      resultsSummary.fcmSends++;
    }
    topicsState[t] = res.status;
  }

  const { newState, webState, appState } = _computeRowState(row.targets, topicsState);
  statusMap[row.id] = { state: newState, result: newState, webState, appState, claimedAt: nowIso, topics: topicsState, attempts };
  sentLog.unshift(`${row.id}\x1f${nowIso}\x1f${newState}\x1f${row.titleAr}\x1f${trigger}`);
  resultsSummary.sentRows++;
}

async function _dispatchScheduledRows(ctx) {
  if (!isPushTypeEnabled(ctx.features, 'announcements') || ctx.dueRows.length === 0) return;
  const tasks = [];
  for (const entry of ctx.dueRows) {
    for (const topic of entry.neededTopics) {
      tasks.push({ row: entry.row, topic });
    }
  }
  const results = await _runFcmTasks(tasks, ctx.subrequestBudget, ({ row, topic }) =>
    _sendScheduledTopic(ctx, row, topic),
  );
  const topicResults = new Map();
  for (let i = 0; i < tasks.length; i++) {
    topicResults.set(`${tasks[i].row.id}\x1f${tasks[i].topic}`, results[i]);
  }
  for (const entry of ctx.dueRows) {
    _applyScheduledRowResults(ctx, entry, topicResults);
  }
}

async function _dispatchDailySeasons(ctx) {
  const { projectId, token, features, health, sentLog, resultsSummary, dryRun, now, nowMs, nowIso, trigger, fetchImpl, subrequestBudget } = ctx;
  const seasonsRes = await runDailySeasons(projectId, token, features, health, sentLog, fetchImpl, now, subrequestBudget);

  const allSeasonAlertsComplete = await sendSeasonAlerts({
    projectId,
    token,
    alerts: seasonsRes.alerts,
    health,
    sentLog,
    resultsSummary,
    dryRun,
    nowMs,
    nowIso,
    trigger,
    fetchImpl,
    subrequestBudget,
  });

  if (allSeasonAlertsComplete && seasonsRes.lastSeasonDate) {
    health.lastSeasonDate = seasonsRes.lastSeasonDate;
  }
}

function _appendDueLeadsForItem(dueReminders, item, nowMs) {
  if (!item.serviceStartMs || !item.tKey) return;
  if (nowMs > item.serviceStartMs + 15 * 60 * 1000) return;

  const leads = Array.isArray(item.leads) ? item.leads : [0, 60];
  for (const lead of leads) {
    if (item.serviceStartMs - lead * 60 * 1000 <= nowMs) {
      dueReminders.push({ item, lead });
    }
  }
}

function _collectDueReminders(reminderPlan, nowMs) {
  const dueReminders = [];
  for (const item of reminderPlan) {
    _appendDueLeadsForItem(dueReminders, item, nowMs);
  }
  dueReminders.sort((a, b) => a.item.serviceStartMs - b.item.serviceStartMs);
  return dueReminders;
}

function _resolveReminderTarget(topicsMap, onceTopic, recurringTopic) {
  let useOnce = true;
  let useRecurring = true;

  if (topicsMap && Object.keys(topicsMap).length > 0) {
    useOnce = Boolean(topicsMap[onceTopic]);
    useRecurring = Boolean(topicsMap[recurringTopic]);
    if (!useOnce && !useRecurring) return null;
  }

  if (useOnce && useRecurring) {
    return { condition: `'${onceTopic}' in topics || '${recurringTopic}' in topics` };
  }
  return useOnce ? onceTopic : recurringTopic;
}

function _pickLang(isEn, enVal, arVal) {
  return isEn ? enVal : arVal;
}

function _resolveReminderText(item, lead, lang, remindersSpec) {
  const isEn = lang === 'en';
  const leadText = leadLabel(lead, lang);
  const tplVars = item.tplVars;
  if (tplVars && typeof tplVars === 'object') {
    const vars = {
      event: _pickLang(isEn, tplVars.eventEn, tplVars.eventAr),
      time: _pickLang(isEn, tplVars.timeEn, tplVars.timeAr),
      place: _pickLang(isEn, tplVars.placeEn, tplVars.placeAr),
      lead: leadText,
      date: tplVars.date || '',
    };
    return {
      title: renderReminderTemplate(_pickLang(isEn, remindersSpec.titleEn, remindersSpec.titleAr), vars),
      body: renderReminderTemplate(_pickLang(isEn, remindersSpec.bodyEn, remindersSpec.bodyAr), vars),
    };
  }
  const leadVars = { lead: leadText };
  return {
    title: renderReminderTemplate(_pickLang(isEn, item.titleEn, item.titleAr), leadVars),
    body: renderReminderTemplate(_pickLang(isEn, item.bodyEn, item.bodyAr), leadVars),
  };
}

function _buildReminderPayload({ item, lead, lang, nowMs, nowIso, remindersSpec }) {
  const yyyymmdd = item.yyyymmdd || '';
  const { title, body } = _resolveReminderText(item, lead, lang, remindersSpec);
  return {
    nid: `rem_${item.tKey}_${yyyymmdd}_${lead}_${lang}`,
    type: 'reminders',
    lang,
    title,
    body,
    link: item.link || '/',
    eventKey: item.tKey,
    sentAt: nowIso,
    ttlSeconds: String(Math.max(300, Math.floor((item.serviceStartMs - nowMs) / 1000))),
  };
}

function _collectReminderDispatchTasks(dueReminders, topicsMap, remindersSent, maxCount) {
  const tasks = [];
  const seen = new Set();
  for (const { item, lead } of dueReminders) {
    const languages = Array.isArray(item.languages) ? item.languages : ['ar', 'en'];
    const yyyymmdd = item.yyyymmdd || '';
    for (const lang of languages) {
      if (tasks.length >= maxCount) return tasks;
      const stampKey = `${item.tKey}:${yyyymmdd}:${lead}:${lang}`;
      if (remindersSent[stampKey] || seen.has(stampKey)) continue;
      const target = _resolveReminderTarget(
        topicsMap,
        `web_rem_${item.tKey}_${yyyymmdd}_${lead}_${lang}`,
        `web_rem_${item.tKey}_${lead}_${lang}`,
      );
      if (!target) continue;
      seen.add(stampKey);
      tasks.push({ item, lead, lang, stampKey, target });
    }
  }
  return tasks;
}

async function _sendReminderTask(ctx, task) {
  const { projectId, token, dryRun, nowMs, nowIso, fetchImpl, subrequestBudget, remindersSpec } = ctx;
  if (dryRun) return { status: 'dry_run' };
  const payload = _buildReminderPayload({
    item: task.item,
    lead: task.lead,
    lang: task.lang,
    nowMs,
    nowIso,
    remindersSpec,
  });
  return sendFcmMessage(projectId, token, task.target, payload, fetchImpl, subrequestBudget);
}

async function _dispatchDueReminders(ctx) {
  const { features, pushPlanDoc, pushTopicsDoc, notifications, resultsSummary, dryRun, nowMs, nowIso, subrequestBudget } = ctx;
  const remindersTypeEnabled = isPushTypeEnabled(features, 'reminders');
  const remindersSpec = getRemindersSpec(features);
  const rawPlan = remindersTypeEnabled && Array.isArray(pushPlanDoc.reminderPlan) ? pushPlanDoc.reminderPlan : [];
  const reminderPlan = rawPlan.filter((item) => isReminderSourceEnabled(features, item?.tKey));
  const remindersSent = { ...(notifications.remindersSent || {}) };
  const topicsMap = pushTopicsDoc.topics || null;
  const dueReminders = _collectDueReminders(reminderPlan, nowMs);

  const fcmRemaining = Math.max(0, MAX_FCM_SENDS_PER_RUN - resultsSummary.fcmSends);
  const tasks = _collectReminderDispatchTasks(dueReminders, topicsMap, remindersSent, fcmRemaining);
  const reminderCtx = { ...ctx, remindersSpec };
  const results = await _runFcmTasks(tasks, subrequestBudget, (task) => _sendReminderTask(reminderCtx, task));

  let remindersSentCount = 0;
  for (let i = 0; i < tasks.length; i++) {
    const sendRes = results[i];
    if (sendRes.status === 'retry:subrequest_cap') continue;
    resultsSummary.fcmSends++;
    if (sendRes.status === 'ok' || dryRun) {
      remindersSent[tasks[i].stampKey] = nowIso;
      remindersSentCount++;
    }
  }

  resultsSummary.remindersSent = remindersSentCount;
  return remindersSent;
}

function _pruneOldReminders(remindersSent, nowMs) {
  const sevenDaysAgoMs = nowMs - 7 * 86400 * 1000;
  for (const [k, v] of Object.entries(remindersSent)) {
    if (typeof v !== 'string') continue;
    const t = new Date(v).getTime();
    if (t && t < sevenDaysAgoMs) delete remindersSent[k];
  }
}

async function _persistNotificationState(ctx) {
  const { projectId, token, statusMap, health, remindersSent, notifUpdateTime, dryRun, now, nowMs, nowIso, fetchImpl } = ctx;
  const sentLog = trimSentLog(ctx.sentLog, MAX_SENT_LOG_SIZE, getCairoNow(now).dateIso);

  health.lastRunAt = nowIso;
  health.lastError = null;
  if (dryRun) return;

  _pruneOldReminders(remindersSent, nowMs);
  await patchDoc(
    projectId,
    token,
    'settings/notifications',
    { status: statusMap, sentLog, health, remindersSent },
    ['status', 'sentLog', 'health', 'remindersSent'],
    notifUpdateTime,
    fetchImpl,
  );
}

function _extractRunContext(env, options) {
  const fetchImpl = options.fetchImpl || fetch;
  const now = options.now || new Date();
  return {
    fetchImpl,
    now,
    nowMs: now.getTime(),
    nowIso: now.toISOString(),
    sentryUrl: env.SENTRY_CRONS_URL || options.sentryCronsUrl,
    dryRun: Boolean(options.dryRun),
    trigger: options.trigger || 'cron',
  };
}

function _docData(docs, key) {
  return docs.get(key)?.data || {};
}

async function _loadRunDocs(projectId, token, fetchImpl) {
  // 1 HTTP subrequest reads 5 docs (+96 reads/day = ~0.2% of Spark)
  const docs = await batchGetDocs(
    projectId,
    token,
    ['settings/features', 'settings/notifications', 'meta/push_plan', 'meta/push_topics', 'meta/contact_rate'],
    fetchImpl,
  );
  return {
    features: _docData(docs, 'settings/features'),
    notifications: _docData(docs, 'settings/notifications'),
    notifUpdateTime: docs.get('settings/notifications')?.updateTime || null,
    pushPlanDoc: _docData(docs, 'meta/push_plan'),
    pushTopicsDoc: _docData(docs, 'meta/push_topics'),
    contactRateDoc: _docData(docs, 'meta/contact_rate'),
  };
}

function _prepareScheduleState(notifications, nowMs, announcementsEnabled = true) {
  const rawSchedule = Array.isArray(notifications.schedule) ? notifications.schedule : [];
  const scheduleRows = rawSchedule.map(parseScheduleRow).filter(Boolean);
  const statusMap = { ...(notifications.status || {}) };
  const sentLog = Array.isArray(notifications.sentLog) ? [...notifications.sentLog] : [];
  const health = { ...(notifications.health || {}) };

  _pruneOrphanedStatuses(statusMap, scheduleRows);
  const dueRows = announcementsEnabled ? _selectDueScheduleRows(scheduleRows, statusMap, nowMs) : [];
  return { statusMap, sentLog, health, dueRows };
}

/**
 * Core push sender orchestrator.
 *
 * @param {object} env Environment variables / Cloudflare Worker bindings.
 * @param {object} [options={}] Optional overrides (for testing and CLI runs).
 * @param {typeof fetch} [options.fetchImpl] Custom fetch function.
 * @param {Date} [options.now] Custom current time.
 * @param {boolean} [options.dryRun=false] Run without sending or mutating Firestore.
 * @param {Function} [options.mintToken] Custom token minter.
 * @returns {Promise<object>} Summary of the run.
 */
function _buildContactAlertPayload(lastMsgId, isBooking, lang, nowIso) {
  const isAr = lang === 'ar';
  const body = isBooking
    ? (isAr ? 'يوجد طلب حجز قاعة جديد بحاجة للمراجعة' : 'A new hall booking request is awaiting review')
    : (isAr ? 'توجد رسالة تواصل جديدة بحاجة للمراجعة' : 'A new contact message is awaiting review');
  return {
    nid: `contact_${lastMsgId}_${lang}`,
    type: 'contact',
    lang,
    title: isAr ? 'رسالة جديدة في صندوق الكنيسة' : 'New Church Inbox Message',
    body,
    link: '/admin',
    eventKey: 'admin-inbox',
    sentAt: nowIso,
  };
}

/**
 * Sends admin_inbox_{ar,en} alerts for a new contact message.
 * @returns {Promise<boolean>} true only when both language sends succeed (or dry-run).
 */
async function _sendContactAdminAlerts(ctx, lastMsgId, isBooking) {
  const { projectId, token, resultsSummary, dryRun, nowIso, fetchImpl, subrequestBudget } = ctx;
  const langs = ['ar', 'en'];
  _syncSubrequestCount(subrequestBudget);
  if (resultsSummary.fcmSends + langs.length > MAX_FCM_SENDS_PER_RUN) return false;
  if (!dryRun && subrequestBudget.count + langs.length > subrequestBudget.max) return false;
  if (dryRun) {
    resultsSummary.fcmSends += langs.length;
    resultsSummary.contactAlertsSent = (resultsSummary.contactAlertsSent || 0) + 1;
    return true;
  }

  const results = await _runFcmTasks(langs, subrequestBudget, (lang) =>
    sendFcmMessage(
      projectId,
      token,
      `admin_inbox_${lang}`,
      _buildContactAlertPayload(lastMsgId, isBooking, lang, nowIso),
      fetchImpl,
      subrequestBudget,
    ),
  );
  let allOk = true;
  for (const sendRes of results) {
    if (sendRes.status !== 'retry:subrequest_cap') resultsSummary.fcmSends++;
    if (sendRes.status !== 'ok') allOk = false;
  }
  if (!allOk) return false;
  resultsSummary.contactAlertsSent = (resultsSummary.contactAlertsSent || 0) + 1;
  return true;
}

async function _fetchContactMsgData(projectId, token, lastMsgId, fetchImpl) {
  const msgPath = `contact_messages/${lastMsgId}`;
  const msgDocs = await batchGetDocs(projectId, token, [msgPath], fetchImpl);
  return msgDocs.get(msgPath)?.data || null;
}

function _readPendingContactMsgId(contactRateDoc, health) {
  const raw = contactRateDoc?.lastMsgId;
  const lastMsgId = typeof raw === 'string' ? raw.trim() : '';
  if (!lastMsgId || lastMsgId === health.lastContactMsgId) return '';
  return lastMsgId;
}

/**
 * Notifies admins of a new contact message. Advances health.lastContactMsgId only when
 * alerts succeed, or when the message needs no alert (missing / not new / soft-deleted).
 */
async function _notifyNewContactMessage(ctx) {
  const { projectId, token, contactRateDoc, health, fetchImpl, subrequestBudget } = ctx;
  const lastMsgId = _readPendingContactMsgId(contactRateDoc, health);
  _syncSubrequestCount(subrequestBudget);
  if (!lastMsgId || subrequestBudget.count + 3 > subrequestBudget.max) return;

  subrequestBudget.count++;
  const msgData = await _fetchContactMsgData(projectId, token, lastMsgId, fetchImpl);
  _syncSubrequestCount(subrequestBudget);
  if (msgData?.status === 'new' && !isSoftDeleted(msgData)) {
    const ok = await _sendContactAdminAlerts(ctx, lastMsgId, msgData.kind === 'booking');
    if (!ok) return;
  }
  health.lastContactMsgId = lastMsgId;
}

export async function runPushSender(env, options = {}) {
  const run = _extractRunContext(env, options);
  const fetchTracker = { count: 0 };
  const baseFetch = run.fetchImpl;
  run.fetchImpl = (url, init) => {
    fetchTracker.count++;
    return baseFetch(url, init);
  };
  // Overlap startup Sentry check-in with Firebase auth and initial Firestore batchGet.
  const sentryInProgress = sentryCheckIn(run.sentryUrl, 'in_progress', run.fetchImpl);

  try {
    const { projectId, token } = await resolveFirebaseAuth(env, options, run.fetchImpl, run.nowMs);
    const { features, notifications, notifUpdateTime: initialUpdateTime, pushPlanDoc, pushTopicsDoc, contactRateDoc } =
      await _loadRunDocs(projectId, token, run.fetchImpl);

    if (features.push !== true) {
      return await _handlePushDisabled({ projectId, token, notifications, ...run, sentryInProgress });
    }

    const announcementsEnabled = isPushTypeEnabled(features, 'announcements');
    const { statusMap, sentLog, health, dueRows } = _prepareScheduleState(
      notifications,
      run.nowMs,
      announcementsEnabled,
    );
    const claim = await _claimDueRows({
      projectId, token, dueRows, statusMap, notifUpdateTime: initialUpdateTime, ...run,
    });

    const resultsSummary = { sentRows: 0, fcmSends: 0, dailySeasonsSent: 0, claimConflict: claim.claimConflict };
    const reservedTrailing = (run.dryRun ? 0 : 1) + (run.sentryUrl ? 1 : 0);
    const subrequestBudget = {
      count: fetchTracker.count,
      max: Math.max(fetchTracker.count, MAX_SUBREQUESTS_PER_RUN - reservedTrailing),
      tracker: fetchTracker,
    };

    if (!claim.claimConflict) {
      const ctx = {
        projectId, token, features, notifications, pushPlanDoc, pushTopicsDoc, contactRateDoc,
        dueRows, statusMap, sentLog, health, resultsSummary, notifUpdateTime: claim.notifUpdateTime,
        ...run, subrequestBudget,
      };
      await _dispatchScheduledRows(ctx);
      await _dispatchDailySeasons(ctx);
      const remindersSent = await _dispatchDueReminders(ctx);
      // Contact alerts must never block sent-log / health / remindersSent persistence.
      try {
        await _notifyNewContactMessage(ctx);
      } catch (err) {
        const safeErr = scrubSentryText(err?.message || err);
        console.error('Contact admin alert failed (continuing to persist notification state):', safeErr);
        if (fetchTracker.count + reservedTrailing < MAX_SUBREQUESTS_PER_RUN) {
          await reportWorkerSentryEvent(env, err, 'contact_admin_alert', {
            nowMs: run.nowMs,
            fetchImpl: run.fetchImpl,
          });
        }
      }
      await _persistNotificationState({ ...ctx, remindersSent });
    }

    await sentryInProgress;
    await sentryCheckIn(run.sentryUrl, 'ok', run.fetchImpl);
    return { status: 'success', summary: resultsSummary };
  } catch (err) {
    await sentryInProgress;
    try {
      await sentryCheckIn(run.sentryUrl, 'error', run.fetchImpl);
    } catch (_) {}
    throw err;
  } finally {
    await sentryInProgress;
  }
}

// CLI execution (Node.js 22+)
if (
  typeof process !== 'undefined' &&
  process.argv &&
  process.argv[1] &&
  process.argv[1].endsWith('push_sender.js')
) {
  const isDryRun = process.argv.includes('--dry-run');
  const trigger = process.argv.includes('--manual') ? 'manual' : 'cron';

  runPushSender(process.env, { dryRun: isDryRun, trigger })
    .then((res) => {
      console.log('Push sender finished successfully:', JSON.stringify(res, null, 2));
      process.exit(0);
    })
    .catch((err) => {
      console.error('Push sender failed:', err);
      process.exit(1);
    });
}
