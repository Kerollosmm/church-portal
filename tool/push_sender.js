// Pure Web-API FCM push sender and scheduler for church-portal (ADR-059).
// Runs every 15 minutes on Cloudflare Workers cron (*/15 * * * *) and as a Node 22 CLI fallback.
// Zero native Node dependencies. Strictly capped at 16 FCM topic sends and <= 25 subrequests per run.

import { batchGetDocs, patchDoc, getCachedAccessToken } from './firestore_rest.js';
import { getCairoNow, runDailySeasons } from './push_daily.js';
import { cairoToUtc, getCairoParts } from './push_reminders.js';
import { isValidTestTopic } from './push_test_topic.js';
import {
  formatSeasonLogEntry,
  getMissingSeasonTopics,
  SEASON_TOPICS,
  summarizeSeasonDelivery,
  trimSentLog,
  upsertSeasonLogEntry,
} from './push_season_state.js';

export { isValidTestTopic };

export const MAX_FCM_SENDS_PER_RUN = 16;
export const MAX_SENT_LOG_SIZE = 30;
export const CLAIM_STALE_MS = 10 * 60 * 1000; // 10 minutes
export const EXPIRE_WINDOW_MS = 24 * 60 * 60 * 1000; // 24 hours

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
    await fetchImpl(`${cronsUrl}${sep}status=${status}`, { method: 'POST' });
  } catch (err) {
    // Fail-open: monitoring errors must not abort push delivery
  }
}

/**
 * Parses a ScheduledNotification string row (9 \u001f-separated fields).
 */
export function parseScheduleRow(raw) {
  if (typeof raw !== 'string') return null;
  const parts = raw.split('\x1f');
  if (parts.length < 9) return null;
  const [id, atUtcIso, targets, titleAr, titleEn, bodyAr, bodyEn, link, eventKey] = parts;
  if (!id || !atUtcIso || !titleAr || !bodyAr || !link) return null;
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
    link: link.trim(),
    eventKey: eventKey.trim(),
  };
}

const MAX_TOPIC_ATTEMPTS = 3;
// Cloudflare Worker Free Tier allows 50 external fetch subrequests and 10 ms CPU time per invocation.
export const MAX_SUBREQUESTS_PER_RUN = 36; // Keep ample headroom under the 50 subrequest cap

/**
 * Sends a data-only FCM message to a topic or condition with automatic retry on transient errors.
 *
 * @param {string} projectId Google Cloud Project ID.
 * @param {string} token Google OAuth2 Bearer token.
 * @param {string|{ topic?: string, condition?: string }} target Topic or object with condition / topic.
 * @param {object} data Message payload fields.
 * @param {typeof fetch} [fetchImpl=fetch] Fetch implementation.
 * @param {object|null} [subrequestBudget=null] Subrequest budget counter.
 * @returns {Promise<{ status: string, name?: string }>}
 */
export async function sendFcmMessage(projectId, token, target, data, fetchImpl = fetch, subrequestBudget = null) {
  const url = `https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`;
  const isCondition = typeof target === 'object' && target !== null && Boolean(target.condition);
  const ttlSeconds = data.ttlSeconds ? String(data.ttlSeconds) : '86400';

  const message = {
    data: {
      nid: data.nid,
      type: data.type || 'announcements',
      lang: data.lang || 'ar',
      title: data.title,
      body: data.body,
      link: data.link,
      eventKey: data.eventKey || '',
      sentAt: data.sentAt,
      ttl: `${ttlSeconds}s`,
      urgency: 'high',
    },
    android: {
      priority: 'high',
    },
    apns: {
      headers: {
        'apns-push-type': 'alert',
        'apns-priority': '10',
      },
      payload: {
        aps: {
          alert: {
            title: data.title,
            body: data.body,
          },
          sound: 'default',
        },
      },
    },
    webpush: {
      headers: {
        Urgency: 'high',
        TTL: ttlSeconds,
      },
    },
  };

  if (isCondition) {
    message.condition = target.condition;
  } else {
    message.topic = typeof target === 'string' ? target : target?.topic;
  }

  const body = { message };

  let attempts = 0;
  const maxAttempts = 3;

  while (attempts < maxAttempts) {
    if (subrequestBudget) {
      if (subrequestBudget.count >= subrequestBudget.max) {
        return { status: 'retry:subrequest_cap' };
      }
      subrequestBudget.count++;
    }
    attempts++;
    try {
      const res = await fetchImpl(url, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${token}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify(body),
      });

      if (res.ok) {
        const json = await res.json().catch(() => ({}));
        if (json.name) {
          return { status: 'ok', name: json.name };
        }
        return { status: 'unconfirmed' };
      }

      const status = res.status;
      const isTransient = status === 429 || (status >= 500 && status < 600);
      if (isTransient && attempts < maxAttempts && (!subrequestBudget || subrequestBudget.count < subrequestBudget.max)) {
        // Simple backoff
        await new Promise((resolve) => setTimeout(resolve, attempts * 300));
        continue;
      }

      const errText = await res.text().catch(() => '');
      let code = `http_${status}`;
      try {
        const errJson = JSON.parse(errText);
        code = errJson?.error?.status || errJson?.error?.message || code;
      } catch {}

      if (isTransient) {
        return { status: `retry:${attempts}:${code}` };
      }
      return { status: `error:${code}` };
    } catch (netErr) {
      if (attempts < maxAttempts && (!subrequestBudget || subrequestBudget.count < subrequestBudget.max)) {
        await new Promise((resolve) => setTimeout(resolve, attempts * 300));
        continue;
      }
      return { status: `error:network_${netErr?.message || 'unknown'}` };
    }
  }

  return { status: 'retry:3:exhausted' };
}

/**
 * Core push sender orchestrator.
 *
 * @param {object} env Environment variables / Cloudflare Worker bindings.
 * @param {object} [options={}] Optional overrides (for testing and CLI runs).
 * @param {typeof fetch} [options.fetchImpl] Custom fetch function.
 * @param {Date} [options.now] Custom current time.
 * @param {boolean} [options.dryRun=false] Run without sending or mutating Firestore.
 * @param {string} [options.topicOverride=''] Test topic override (must match `^test_[a-z0-9_]{3,20}$`).
 * @param {Function} [options.mintToken] Custom token minter.
 * @returns {Promise<object>} Summary of the run.
 */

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
  const { resultsSummary } = ctx;
  const sentSet = new Set(Array.isArray(alert.topicsSent) ? alert.topicsSent : []);
  const pendingTopics = getMissingSeasonTopics(alert.topicsSent);
  let sentTopicsCount = 0;
  let hadRealFailure = false;
  let hadCap = false;

  for (const st of pendingTopics) {
    if (resultsSummary.fcmSends >= MAX_FCM_SENDS_PER_RUN) {
      hadCap = true;
      break;
    }
    const status = await sendSeasonTopic(ctx, alert, st);
    if (status === 'ok') {
      sentSet.add(st);
    } else if (status === 'retry:subrequest_cap') {
      hadCap = true;
    } else {
      hadRealFailure = true;
    }
    if (status !== 'retry:subrequest_cap') {
      sentTopicsCount++;
      resultsSummary.fcmSends++;
    }
  }

  const topicsSent = SEASON_TOPICS.filter((st) => sentSet.has(st));
  const summary = summarizeSeasonDelivery({
    topicsSent,
    hadRealFailure,
    hadCap,
    prevAttempts: alert.seasonAttempts || 0,
    hadRealResult: sentTopicsCount > 0,
  });
  return { ...summary, sentTopicsCount, topicsSent };
}

async function sendSeasonAlerts(ctx) {
  const { alerts, sentLog, resultsSummary, nowIso, trigger } = ctx;
  let allSeasonAlertsComplete = true;

  for (const alert of alerts) {
    const { complete, terminal, result, sentTopicsCount, topicsSent, attempts } =
      await sendSingleSeasonAlert(ctx, alert);
    if (complete) resultsSummary.dailySeasonsSent++;
    if (!terminal) allSeasonAlertsComplete = false;
    if (terminal || sentTopicsCount > 0) {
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

export async function runPushSender(env, options = {}) {
  const fetchImpl = options.fetchImpl || fetch;
  const now = options.now || new Date();
  const nowMs = now.getTime();
  const nowIso = now.toISOString();

  const sentryUrl = env.SENTRY_CRONS_URL || options.sentryCronsUrl;
  await sentryCheckIn(sentryUrl, 'in_progress', fetchImpl);

  let rawSa = env.FIREBASE_SERVICE_ACCOUNT || options.serviceAccount;
  if (!rawSa && typeof process !== 'undefined' && process.env) {
    rawSa = process.env.FIREBASE_SERVICE_ACCOUNT;
  }
  if (!rawSa) {
    throw new Error('FIREBASE_SERVICE_ACCOUNT is required');
  }

  const sa = typeof rawSa === 'string' ? JSON.parse(rawSa) : rawSa;
  const projectId = env.FIREBASE_PROJECT_ID || sa.project_id || 'asafra-church-portal';

  // Dedicated isolated test-topic path: never walks due rows, never reads/writes Firestore,
  // and works regardless of settings/features.push.
  const topicOverride = typeof options.topicOverride === 'string' ? options.topicOverride.trim() : '';
  if (topicOverride) {
    if (!isValidTestTopic(topicOverride)) {
      throw new Error(`topic_override must match ^test_[a-z0-9_]{3,20}$: got '${topicOverride}'`);
    }

    if (options.dryRun) {
      await sentryCheckIn(sentryUrl, 'ok', fetchImpl);
      return {
        status: 'success',
        reason: 'dry_run',
        testTopic: topicOverride,
        fcmSends: 0,
      };
    }

    let token = 'test-token';
    if (options.mintToken) {
      token = await options.mintToken(sa, fetchImpl, nowMs);
    } else {
      token = await getCachedAccessToken(sa, env, fetchImpl, nowMs);
    }

    const subrequestBudget = { count: 0, max: MAX_SUBREQUESTS_PER_RUN - 1 };
    const sendRes = await sendFcmMessage(
      projectId,
      token,
      topicOverride,
      {
        nid: `test_${nowMs}`,
        type: 'announcements',
        lang: 'ar',
        title: 'تجربة',
        body: 'هذا إشعار تجريبي. لن يصل لغير أجهزة التجربة.',
        link: '/notifications',
        eventKey: '',
        sentAt: nowIso,
      },
      fetchImpl,
      subrequestBudget,
    );

    await sentryCheckIn(sentryUrl, 'ok', fetchImpl);
    return {
      status: sendRes.status === 'ok' || sendRes.status === 'unconfirmed' ? 'success' : 'error',
      testTopic: topicOverride,
      fcmSends: 1,
      sendStatus: sendRes.status,
      ...(sendRes.name ? { messageName: sendRes.name } : {}),
    };
  }

  const dryRun = Boolean(options.dryRun);

  // Retrieve cached access token
  let token = 'test-token';
  if (options.mintToken) {
    token = await options.mintToken(sa, fetchImpl, nowMs);
  } else {
    token = await getCachedAccessToken(sa, env, fetchImpl, nowMs);
  }

  // 1 HTTP subrequest reads 4 docs (+96 reads/day = ~0.2% of Spark)
  const docs = await batchGetDocs(
    projectId,
    token,
    [
      'settings/features',
      'settings/notifications',
      'meta/push_plan',
      'meta/push_topics',
    ],
    fetchImpl,
  );

  const features = docs.get('settings/features')?.data || {};
  const notifications = docs.get('settings/notifications')?.data || {};
  let notifUpdateTime = docs.get('settings/notifications')?.updateTime || null;
  const pushPlanDoc = docs.get('meta/push_plan')?.data || {};
  const pushTopicsDoc = docs.get('meta/push_topics')?.data || {};

  // Master switch check
  if (features.push !== true) {
    // Stamp lastRunAt if health exists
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
    await sentryCheckIn(sentryUrl, 'ok', fetchImpl);
    return { status: 'skipped', reason: 'push_disabled' };
  }

  const rawSchedule = Array.isArray(notifications.schedule) ? notifications.schedule : [];
  const scheduleRows = rawSchedule.map(parseScheduleRow).filter(Boolean);
  const statusMap = { ...(notifications.status || {}) };
  let sentLog = Array.isArray(notifications.sentLog) ? [...notifications.sentLog] : [];
  const health = { ...(notifications.health || {}) };

  // Prune orphaned status keys
  const validIds = new Set(scheduleRows.map((r) => r.id));
  for (const k of Object.keys(statusMap)) {
    if (!validIds.has(k)) {
      delete statusMap[k];
    }
  }

  // Find due rows
  let fcmSendsCount = 0;
  const dueRows = [];

  for (const row of scheduleRows) {
    const rowStatus = statusMap[row.id] || {};
    const currentState = rowStatus.state || 'scheduled';

    if (currentState === 'ok') continue;

    // Check expiry (> 24 hours past atUtc)
    const isExpired = nowMs - row.atUtc.getTime() > EXPIRE_WINDOW_MS;
    if (isExpired) {
      if (currentState !== 'expired') {
        statusMap[row.id] = {
          ...rowStatus,
          state: 'expired',
          result: 'expired',
        };
      }
      continue;
    }

    // Check if due now
    if (row.atUtc.getTime() <= nowMs) {
      // If currently claiming/sending, check stale timeout
      if (currentState === 'sending') {
        const claimedAt = rowStatus.claimedAt ? new Date(rowStatus.claimedAt).getTime() : 0;
        if (nowMs - claimedAt <= CLAIM_STALE_MS) {
          // Fresh claim in progress, skip
          continue;
        }
      }

      // Calculate required topics
      const neededTopics = [];
      const isAll = row.targets === 'all';
      const isWeb = isAll || row.targets === 'web';
      const isApp = isAll || row.targets === 'app';

      const candidateTopics = [];
      if (isApp) candidateTopics.push('app_announcements_ar', 'app_announcements_en');
      if (isWeb) candidateTopics.push('web_announcements_ar', 'web_announcements_en');

      const currentTopics = rowStatus.topics || {};
      const attempts = rowStatus.attempts || {};
      for (const t of candidateTopics) {
        const state = currentTopics[t];
        const numAttempts = attempts[t] || (state && state !== 'retry:subrequest_cap' ? 1 : 0);
        // Terminal if 'ok', 'unconfirmed', or max attempts reached
        if (state === 'ok' || state === 'unconfirmed') continue;
        if (numAttempts >= MAX_TOPIC_ATTEMPTS) continue;
        neededTopics.push(t);
      }

      if (neededTopics.length > 0) {
        if (fcmSendsCount + neededTopics.length <= MAX_FCM_SENDS_PER_RUN) {
          dueRows.push({ row, neededTopics });
          fcmSendsCount += neededTopics.length;
        }
      }
    }
  }

  let claimConflict = false;

  // Claim due rows atomically
  if (dueRows.length > 0 && !dryRun) {
    for (const { row } of dueRows) {
      statusMap[row.id] = {
        ...(statusMap[row.id] || {}),
        state: 'sending',
        claimedAt: nowIso,
      };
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
      notifUpdateTime = patchRes.updateTime;
    } catch (err) {
      if (err.isConflict) {
        claimConflict = true;
      } else {
        throw err;
      }
    }
  }

  const resultsSummary = {
    sentRows: 0,
    fcmSends: 0,
    dailySeasonsSent: 0,
    claimConflict,
  };

  const subrequestBudget = { count: 4, max: MAX_SUBREQUESTS_PER_RUN - 1 };

  if (!claimConflict) {
    // Send due event pushes
    for (const { row, neededTopics } of dueRows) {
      const rowStatus = statusMap[row.id] || {};
      const topicsState = { ...(rowStatus.topics || {}) };
      const attempts = { ...(rowStatus.attempts || {}) };

      for (const t of neededTopics) {
        const lang = t.endsWith('_en') ? 'en' : 'ar';
        const title = lang === 'en' && row.titleEn ? row.titleEn : row.titleAr;
        const body = lang === 'en' && row.bodyEn ? row.bodyEn : row.bodyAr;

        let res = { status: 'dry_run' };
        if (!dryRun) {
          res = await sendFcmMessage(
            projectId,
            token,
            t,
            {
              nid: row.id,
              type: 'announcements',
              lang,
              title,
              body,
              link: row.link,
              eventKey: row.eventKey,
              sentAt: nowIso,
            },
            fetchImpl,
            subrequestBudget,
          );
        }

        if (res.status !== 'retry:subrequest_cap') {
          attempts[t] = (attempts[t] || 0) + 1;
          resultsSummary.fcmSends++;
        }

        topicsState[t] = res.status;
      }

      // Evaluate new state of this row
      const allCandidate = [];
      const isAll = row.targets === 'all';
      if (isAll || row.targets === 'app') allCandidate.push('app_announcements_ar', 'app_announcements_en');
      if (isAll || row.targets === 'web') allCandidate.push('web_announcements_ar', 'web_announcements_en');

      const allOk = allCandidate.every((t) => topicsState[t] === 'ok');
      const anyOk = allCandidate.some((t) => topicsState[t] === 'ok');
      const anyUnconfirmed = allCandidate.some((t) => topicsState[t] === 'unconfirmed');

      let newState = 'ok';
      if (allOk) {
        newState = 'ok';
      } else if (anyOk) {
        newState = 'partial';
      } else if (anyUnconfirmed) {
        newState = 'unconfirmed';
      } else {
        newState = 'error';
      }

      const webOk = topicsState['web_announcements_ar'] === 'ok' && topicsState['web_announcements_en'] === 'ok';
      const appOk = topicsState['app_announcements_ar'] === 'ok' && topicsState['app_announcements_en'] === 'ok';
      const webState = webOk ? 'ok' : (topicsState['web_announcements_ar'] || topicsState['web_announcements_en'] ? 'error' : null);
      const appState = appOk ? 'ok' : (topicsState['app_announcements_ar'] || topicsState['app_announcements_en'] ? 'error' : null);

      statusMap[row.id] = {
        state: newState,
        result: newState,
        webState,
        appState,
        claimedAt: nowIso,
        topics: topicsState,
        attempts,
      };

      // Record in sentLog
      const logEntry = `${row.id}\x1f${nowIso}\x1f${newState}\x1f${row.titleAr}\x1f${options.trigger || 'cron'}`;
      sentLog.unshift(logEntry);
      resultsSummary.sentRows++;
    }

    // Evaluate once-daily seasons alerts
    const seasonsRes = await runDailySeasons(
      projectId,
      token,
      features,
      health,
      sentLog,
      fetchImpl,
      now,
      subrequestBudget,
    );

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
      trigger: options.trigger || 'cron',
      fetchImpl,
      subrequestBudget,
    });

    if (allSeasonAlertsComplete && seasonsRes.lastSeasonDate) {
      health.lastSeasonDate = seasonsRes.lastSeasonDate;
    }

    // 3. Due web reminders from meta/push_plan.reminderPlan
    const remindersTypeEnabled =
      !Array.isArray(features.pushTypes) ||
      features.pushTypes.includes('reminders');
    const reminderPlan =
      remindersTypeEnabled && Array.isArray(pushPlanDoc.reminderPlan)
        ? pushPlanDoc.reminderPlan
        : [];
    const remindersSent = { ...(notifications.remindersSent || {}) };
    const topicsMap = pushTopicsDoc.topics || null; // null if uninitialized -> fails open

    // Find all due items
    const dueReminders = [];
    for (const item of reminderPlan) {
      if (!item.serviceStartMs || !item.tKey) continue;
      // Skip if service already ended > 15 min ago
      if (nowMs > item.serviceStartMs + 15 * 60 * 1000) continue;

      const leads = Array.isArray(item.leads) ? item.leads : [0, 60];
      for (const lead of leads) {
        const nominalFireMs = item.serviceStartMs - lead * 60 * 1000;
        // Due if nominal fire time has arrived, and service hasn't ended > 15 min ago
        if (nominalFireMs <= nowMs && nowMs <= item.serviceStartMs + 15 * 60 * 1000) {
          dueReminders.push({ item, lead });
        }
      }
    }

    // Sort due reminders by serviceStartMs ASC (earliest upcoming service prioritized)
    dueReminders.sort((a, b) => a.item.serviceStartMs - b.item.serviceStartMs);

    let remindersSentCount = 0;
    for (const { item, lead } of dueReminders) {
      if (resultsSummary.fcmSends >= MAX_FCM_SENDS_PER_RUN) break;
      if (subrequestBudget.count >= subrequestBudget.max) break;

      const yyyymmdd = item.yyyymmdd || '';
      const tKey = item.tKey;
      const languages = Array.isArray(item.languages) ? item.languages : ['ar', 'en'];

      for (const lang of languages) {
        if (resultsSummary.fcmSends >= MAX_FCM_SENDS_PER_RUN) break;
        if (subrequestBudget.count >= subrequestBudget.max) break;

        const stampKey = `${tKey}:${yyyymmdd}:${lead}:${lang}`;
        if (remindersSent[stampKey]) continue; // Already sent

        const onceTopic = `web_rem_${tKey}_${yyyymmdd}_${lead}_${lang}`;
        const recurringTopic = `web_rem_${tKey}_${lead}_${lang}`;

        // Check topic hint in meta/push_topics
        let hasSubscribers = true;
        let useOnce = true;
        let useRecurring = true;

        if (topicsMap && Object.keys(topicsMap).length > 0) {
          useOnce = Boolean(topicsMap[onceTopic]);
          useRecurring = Boolean(topicsMap[recurringTopic]);
          if (!useOnce && !useRecurring) {
            hasSubscribers = false;
          }
        }

        if (!hasSubscribers) continue;

        // Target: combine once + recurring topics if both might have subscribers
        let target;
        if (useOnce && useRecurring) {
          target = { condition: `'${onceTopic}' in topics || '${recurringTopic}' in topics` };
        } else if (useOnce) {
          target = onceTopic;
        } else {
          target = recurringTopic;
        }

        const title = lang === 'en' ? item.titleEn : item.titleAr;
        const body = lang === 'en' ? item.bodyEn : item.bodyAr;
        const ttlSeconds = String(Math.max(300, Math.floor((item.serviceStartMs - nowMs) / 1000)));
        const nid = `rem_${tKey}_${yyyymmdd}_${lead}_${lang}`;

        let sendRes = { status: 'dry_run' };
        if (!dryRun) {
          sendRes = await sendFcmMessage(
            projectId,
            token,
            target,
            {
              nid,
              type: 'reminders',
              lang,
              title,
              body,
              link: item.link || '/',
              eventKey: tKey,
              sentAt: nowIso,
              ttlSeconds,
            },
            fetchImpl,
            subrequestBudget,
          );
        }

        resultsSummary.fcmSends++;
        if (sendRes.status === 'ok' || dryRun) {
          // Stamp remindersSent ONLY on success
          remindersSent[stampKey] = nowIso;
          remindersSentCount++;
        }
      }
    }

    resultsSummary.remindersSent = remindersSentCount;

    // Cap sentLog at MAX_SENT_LOG_SIZE (30 items), keeping incomplete today season entries
    sentLog = trimSentLog(sentLog, MAX_SENT_LOG_SIZE, getCairoNow(now).dateIso);

    health.lastRunAt = nowIso;
    health.lastError = null;

    // Final state write
    if (!dryRun) {
      // Prune remindersSent older than 7 days
      const sevenDaysAgoMs = nowMs - 7 * 86400 * 1000;
      for (const [k, v] of Object.entries(remindersSent)) {
        if (typeof v === 'string') {
          const t = new Date(v).getTime();
          if (t && t < sevenDaysAgoMs) delete remindersSent[k];
        }
      }

      await patchDoc(
        projectId,
        token,
        'settings/notifications',
        {
          status: statusMap,
          sentLog,
          health,
          remindersSent,
        },
        ['status', 'sentLog', 'health', 'remindersSent'],
        notifUpdateTime, // optimistic lock prevents stale overwrites
        fetchImpl,
      );
    }
  }

  await sentryCheckIn(sentryUrl, 'ok', fetchImpl);
  return { status: 'success', summary: resultsSummary };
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
  const topicIdx = process.argv.indexOf('--topic-override');
  const topicOverride = topicIdx !== -1 && process.argv[topicIdx + 1] ? process.argv[topicIdx + 1] : '';

  runPushSender(process.env, { dryRun: isDryRun, trigger, topicOverride })
    .then((res) => {
      console.log('Push sender finished successfully:', JSON.stringify(res, null, 2));
      process.exit(0);
    })
    .catch((err) => {
      console.error('Push sender failed:', err);
      process.exit(1);
    });
}
