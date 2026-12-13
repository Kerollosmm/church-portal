// Cloudflare Worker entrypoint for push sender & daily maintenance (ADR-059, ADR-060, ADR-063, ADR-095)
// plus POST /assistant (Workers Free). Cron triggers:
// 1. Delivery Cron: */15 * * * * (runs push_sender.js)
// 2. Queue Drain Cron: 7,22,37,52 * * * * (runs push_queue.js)
// 3. Reminder Planner Cron: 3 2,8,14,20 * * * (runs push_reminders.js)
// 4. Daily Maintenance Cron: 0 15,16 * * * (runs readings_syncer.js + 30-day trash purge across EET/EEST)

import { fetchWithTimeout } from './firestore_rest.js';
import { runPushSender } from './push_sender.js';
import { runPushQueueDrain } from './push_queue.js';
import { runPushReminderPlanner } from './push_reminders.js';
import { purgeExpiredTrash } from './push_daily.js';
import { syncDailyReadingsAndSynaxarium } from './readings_syncer.js';
import { handleAssistantRefreshRequest, handleAssistantRequest } from './assistant_worker.js';
import { refreshAssistantGrounding } from './assistant_grounding.js';
import { handlePushQueueRequest } from './push_queue_http.js';
import { buildSentryStoreRequest } from './worker_sentry.js';

export { buildSentryStoreRequest };

async function reportWorkerError(env, err, section) {
  console.error(`${section} scheduled execution error:`, err);
  const req = buildSentryStoreRequest(env?.SENTRY_DSN, err, section);
  if (req) {
    try {
      await fetchWithTimeout(fetch, req.url, {
        method: req.method,
        headers: req.headers,
        body: req.body,
      });
    } catch (_) {}
  }
}

async function runGroundingRefreshSafe(env) {
  if (!env?.FIREBASE_SERVICE_ACCOUNT || !env?.PUSH_KV) return;
  try {
    await refreshAssistantGrounding(env, {});
  } catch (err) {
    await reportWorkerError(env, err, 'assistant_grounding');
  }
}

async function runReminderPlannerWithGrounding(env) {
  await runPushReminderPlanner(env, {});
  await runGroundingRefreshSafe(env);
}

async function runDailyMaintenance(env) {
  try {
    await syncDailyReadingsAndSynaxarium(env);
  } catch (err) {
    await reportWorkerError(env, err, 'readings_syncer');
  }
  // Runs sequentially after readings sync so the cached OAuth token is reused
  // and readings failures never block daily 30-day trash cleanup (#146).
  await purgeExpiredTrash(env);
  await runGroundingRefreshSafe(env);
}

export default {
  async fetch(request, env, ctx) {
    const path = new URL(request.url).pathname.replace(/\/$/, '') || '/';
    if (path === '/push-queue') {
      return handlePushQueueRequest(request, env, ctx);
    }
    if (path === '/assistant/refresh') {
      return handleAssistantRefreshRequest(request, env, ctx);
    }
    return handleAssistantRequest(request, env, ctx);
  },

  async scheduled(event, env, ctx) {
    const cron = event.cron;
    let runner;
    let section = 'push_worker';

    if (cron === '7,22,37,52 * * * *') {
      // Pass {} options; Workers ExecutionContext (ctx) is not the runner options bag.
      runner = runPushQueueDrain(env, {});
      section = 'push_queue_drain';
    } else if (cron === '3 2,8,14,20 * * *') {
      runner = runReminderPlannerWithGrounding(env);
      section = 'push_reminder_planner';
    } else if (cron === '0 15,16 * * *' || cron === '0 15 * * *' || cron === '0 16 * * *') {
      runner = runDailyMaintenance(env);
      section = 'trash_purge';
    } else {
      // Default to delivery sender: */15 * * * *
      runner = runPushSender(env, { trigger: 'cron' });
      section = 'push_sender';
    }

    ctx.waitUntil(
      runner.catch((err) => reportWorkerError(env, err, section)),
    );
  },
};
